-- Prueba (contrato de turnos R12 y R17): QUIEN FUE ENVIADO A CUBRIR UN PUESTO SIEMPRE PUEDE IR Y RECIBIRLO.
-- Cómo estaba (24 dic 2026), dos fallas reproducidas:
--   1. El turno de cobertura nace a nombre del enviado y tomaba como suyas la llegada y la salida que esa persona hizo ANTES
--      de que la mandaran (la ventana de 2 h de un turno cargado). Nacía "terminado" y se rechazaba: "Este turno ya no se
--      puede cubrir (estado: terminado)". Pasaba justo con el guarda más a mano: el que acaba de salir.
--   2. El enviado llegaba y no podía recibir ("guarda no asignado a este sitio") con "inicio estricto" apagado, como en
--      Seguridad Guatemala; y si la asignación temporal fallaba, el error se perdía y se le mandaba igual.
-- Dueñas: private.shift_since (desde cuándo son de un turno los hechos de su guarda) y private.cover_temp_assign /
-- private.temp_assign_until (el permiso del enviado y hasta cuándo dura).
-- V9: a quien se le avisó "Ya no vaya" y no había llegado ya no recibe (Isaac, 24 dic 2026).
-- V10-V13: el permiso vale solo para el puesto al que lo mandaron; cancelada la ida o dicho "No puedo llegar", ya no recibe;
-- insistir no vuelve a sonar. V14: la tabla completa de combinaciones. Dueña: private.post_right (¿a este guarda le toca este puesto?).
-- Por rol: administración, supervisor del sitio, monitoreo y guarda. Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.persona(u uuid, co uuid, p_rol text, p_nombre text) returns void language plpgsql as $f$
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (u, co, p_rol::app_role, p_nombre, 'u' || left(replace(u::text, '-', ''), 12), u || '@prueba.invalid');
  -- Tiene dónde oír: si no, toda roja sube al administrador al nacer.
  insert into auth.sessions (id, user_id) values (u, u);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (u, co, 'ficha-' || u, u);
end $f$;
create function pg_temp.vacio(co uuid, sup uuid, sup2 uuid, out s uuid, out garita uuid, out a uuid, out pedro uuid, out juan uuid,
                              out alerta uuid) language plpgsql as $f$
declare u uuid;
begin
  s := gen_random_uuid(); garita := gen_random_uuid(); a := gen_random_uuid(); pedro := gen_random_uuid(); juan := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita');
  foreach u in array array[a, pedro, juan] loop
    perform pg_temp.persona(u, co, 'guard', case u when a then 'Guarda A' when pedro then 'Pedro' else 'Juan' end);
  end loop;
  insert into public.guard_sites (guard_id, site_id, company_id) values (a, s, co);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, garita, a, now() - interval '500 minutes', now() - interval '20 minutes');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, garita, 'reception', a, now() - interval '470 minutes', now() - interval '470 minutes');
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site)
  values (a, s, co, now() - interval '21 minutes', now() - interval '21 minutes', true);
  perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
  select x.id into alerta from public.alerts x where x.site_id = s and x.source in ('relief', 'late_start') and private.relief_case_open(x)
   order by (x.severity = 'red') desc, x.created_at desc limit 1;
end $f$;
create function pg_temp.manda(quien uuid, s uuid, p uuid, p_guarda uuid, p_reemplaza boolean default false) returns text language plpgsql as $f$
declare v_code text; v_hint text; v_msg text;
begin
  perform pg_temp.como(quien);
  begin
    perform public.site_cover_open(p_site => s, p_covered_by => p_guarda, p_until => now() + interval '4 hours', p_note => 'Lo mando yo',
                                   p_eta => now() + interval '10 minutes', p_post => p, p_replace => p_reemplaza);
    execute 'reset role';
    return null;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_hint = pg_exception_hint, v_msg = message_text;
    execute 'reset role';
    return v_code || '|' || coalesce(v_hint, '') || '|' || v_msg;
  end;
end $f$;
create function pg_temp.pendientes(quien uuid, s uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  select coalesce(jsonb_agg(e), '[]'::jsonb) into j from jsonb_array_elements(public.my_cover_pending()) e where e ->> 'site_id' = s::text;
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.no_llego(quien uuid, p_shift uuid, p_motivo text, p_nota text default null) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  begin
    j := public.cover_cant_arrive(p_shift, p_motivo, p_nota);
  exception when others then
    j := jsonb_build_object('error', sqlerrm);
  end;
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.limpia(co uuid) returns void language plpgsql as $f$
begin
  update public.shifts set cancelled = true where company_id = co and notes like 'Cobertura:%' and not cancelled;
end $f$;
-- El guarda inicia turno en el sitio, con GPS dentro. p_hace = hace cuántos minutos lo tocó (sin señal entra tarde).
create function pg_temp.inicia(g uuid, s uuid, p_hace int default 0) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null,
            now() - make_interval(mins => p_hace), null, p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
-- Recibe o entrega el puesto. Devuelve null si se guardó.
create function pg_temp.acta(g uuid, p uuid, k text, p_hace int default 0) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), p, k, '[]'::jsonb, p_happened_at => now() - make_interval(mins => p_hace),
            p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
-- La administración le cierra el turno.
create function pg_temp.cierra(adm uuid, s uuid, g uuid) returns void language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(adm);
  j := public.duty_close_preview(s, g);
  perform public.duty_close_by_admin((j ->> 'reception_id')::uuid, 'Prueba: lo mueven a otro puesto');
  execute 'reset role';
end $f$;
create function pg_temp.puesto(co uuid, s uuid, p_nombre text) returns uuid language sql as $f$
  insert into public.site_posts (id, company_id, site_id, name) values (gen_random_uuid(), co, s, p_nombre) returning id $f$;
create function pg_temp.tiene(p uuid, g uuid) returns boolean language sql as $f$
  select exists (select 1 from private.post_guards(p) x where x.guard_id = g and x.reception_id is not null and x.counts) $f$;
create function pg_temp.asignado(g uuid, s uuid) returns boolean language sql as $f$
  select exists (select 1 from public.guard_sites x where x.guard_id = g and x.site_id = s and x.active) $f$;
create function pg_temp.cobertura(s uuid, g uuid) returns uuid language sql as $f$
  select id from public.shifts where site_id = s and guard_id = g and notes like 'Cobertura:%' and not cancelled order by created_at desc, id limit 1 $f$;
create function pg_temp.estricto(co uuid, p_on boolean) returns void language sql as $f$
  insert into public.company_shift_rules (company_id, strict_start) values (co, p_on) on conflict (company_id) do update set strict_start = p_on $f$;
-- Pasan p_min minutos para los permisos temporales y los turnos de este sitio.
create function pg_temp.envejece(s uuid, p_min int) returns void language plpgsql as $f$
begin
  set local session_replication_role = replica;
  update public.guard_temp_assignments set assigned_at = assigned_at - make_interval(mins => p_min), valid_until = valid_until - make_interval(mins => p_min) where site_id = s;
  update public.shifts set starts_at = starts_at - make_interval(mins => p_min), ends_at = ends_at - make_interval(mins => p_min) where site_id = s;
  update public.shift_events set happened_at = happened_at - make_interval(mins => p_min) where site_id = s;
  update private.shift_cancellations c set cancelled_at = c.cancelled_at - make_interval(mins => p_min) from public.shifts sh where sh.id = c.shift_id and sh.site_id = s;
  set local session_replication_role = origin;
end $f$;

-- Pedro va en camino a la Garita y se le avisa "Ya no vaya" hace 10 min. p_como: 'relevo' (Juan, con turno ahí, recibe) o
-- 'cambio' (mandan a Juan en su lugar y todavía no llega). p_fijo: Pedro ya era del sitio.
-- p_llego: había iniciado turno 5 min antes del aviso (p_lejos: fuera del sitio).
create function pg_temp.avisado(co uuid, sup uuid, sup2 uuid, p_como text, p_fijo boolean, p_llego boolean default false, p_lejos boolean default false,
                                out s uuid, out garita uuid, out porton uuid, out pedro uuid, out juan uuid, out err text) language plpgsql as $f$
declare x record;
begin
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  s := x.s; garita := x.garita; pedro := x.pedro; juan := x.juan;
  porton := pg_temp.puesto(co, s, 'Portón');
  if p_fijo then insert into public.guard_sites (guard_id, site_id, company_id) values (pedro, s, co); end if;
  err := pg_temp.manda(sup, s, garita, pedro);
  perform pg_temp.envejece(s, 10);
  update public.shift_cover_eta set eta = now() + interval '10 minutes' where event_id in (select id from public.shift_events where site_id = s);
  if p_llego then err := coalesce(err, pg_temp.inicia(pedro, s, 5)); end if;
  if p_como = 'relevo' then
    insert into public.guard_sites (guard_id, site_id, company_id) values (juan, s, co);
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (co, s, garita, juan, now() - interval '5 minutes', now() + interval '5 hours');
    err := coalesce(err, pg_temp.inicia(juan, s), pg_temp.acta(juan, garita, 'reception'));
  else
    err := coalesce(err, pg_temp.manda(sup, s, garita, juan, true));
  end if;
  perform pg_temp.envejece(s, 10);
  set local session_replication_role = replica;
  update public.shift_verifications v set happened_at = happened_at - interval '10 minutes', within_perimeter = not p_lejos where v.guard_id = pedro;
  set local session_replication_role = origin;
end $f$;

-- Portón con Ana en su turno.
create function pg_temp.con_ana(co uuid, s uuid, porton uuid) returns uuid language plpgsql as $f$
declare ana uuid := gen_random_uuid(); e text;
begin
  perform pg_temp.persona(ana, co, 'guard', 'Ana');
  insert into public.guard_sites (guard_id, site_id, company_id) values (ana, s, co);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, porton, ana, now() - interval '60 minutes', now() + interval '6 hours');
  e := coalesce(pg_temp.inicia(ana, s, 60), pg_temp.acta(ana, porton, 'reception', 59));
  if e is not null then raise exception 'con_ana: %', e; end if;
  return ana;
end $f$;
-- El guarda cambia de puesto dentro del sitio. Devuelve null si se guardó.
create function pg_temp.rota(g uuid, p_de uuid, p_a uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.rotate_post(gen_random_uuid(), p_de, '[]'::jsonb, p_a, '[]'::jsonb);
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
-- Juan, con su turno en ese puesto, llega y lo recibe.
create function pg_temp.juan_recibe(co uuid, s uuid, p uuid, juan uuid) returns text language plpgsql as $f$
begin
  insert into public.guard_sites (guard_id, site_id, company_id) values (juan, s, co) on conflict do nothing;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, p, juan, now() - interval '5 minutes', now() + interval '5 hours');
  return coalesce(pg_temp.inicia(juan, s), pg_temp.acta(juan, p, 'reception'));
end $f$;

-- Pasan p_min minutos para TODO lo de este sitio, también lo que se recibió y se entregó.
create function pg_temp.pasa(s uuid, p_min int) returns void language plpgsql as $f$
declare d interval := make_interval(mins => p_min);
begin
  perform pg_temp.envejece(s, p_min);
  set local session_replication_role = replica;
  update public.post_handovers set created_at = created_at - d, happened_at = happened_at - d where site_id = s; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
  update public.post_stays set ended_at = ended_at - d where site_id = s;
  update public.shift_verifications set created_at = created_at - d, happened_at = happened_at - d where site_id = s;
  update public.guard_presence set last_beat_at = last_beat_at - d, happened_at = happened_at - d where site_id = s;
  update public.shift_cover_eta t set eta = t.eta - d from public.shift_events e where e.id = t.event_id and e.site_id = s;
  set local session_replication_role = origin;
end $f$;
create function pg_temp.cubre_turno(quien uuid, p_t uuid, g uuid, p_rep boolean default false) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  perform public.shift_cover(p_shift => p_t, p_covered_by => g, p_from => null, p_note => 'No llegó', p_eta => now() + interval '10 minutes', p_replace => p_rep);
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
-- Toca "Llegué al sitio" con GPS dentro.
create function pg_temp.llega(g uuid, p_t uuid) returns text language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(g);
  j := public.shift_cover_arrive(p_t, 14.6, -90.5, 5);
  execute 'reset role';
  return case when (j ->> 'ok')::boolean and not coalesce((j ->> 'late')::boolean, false) then 'llegó' else j::text end;
exception when others then execute 'reset role'; return sqlerrm;
end $f$;
-- Una fila de la tabla: mandan a Pedro a Garita (por el turno del titular o por el puesto) y ese envío queda como dice p_como.
-- Al final el puesto está vacío. t = el turno que cubría.
create function pg_temp.fila(co uuid, sup uuid, sup2 uuid, p_como text, p_fijo boolean, p_por_turno boolean,
                             out s uuid, out garita uuid, out pedro uuid, out juan uuid, out t uuid, out err text) language plpgsql as $f$
declare x record; tit uuid := gen_random_uuid();
begin
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  s := x.s; garita := x.garita; pedro := x.pedro; juan := x.juan;
  if p_fijo then insert into public.guard_sites (guard_id, site_id, company_id) values (pedro, s, co); end if;
  if p_por_turno then
    perform pg_temp.persona(tit, co, 'guard', 'Titular');
    insert into public.guard_sites (guard_id, site_id, company_id) values (tit, s, co);
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (co, s, garita, tit, now() - interval '15 minutes', now() + interval '5 hours') returning id into t;
    err := pg_temp.cubre_turno(sup, t, pedro);
  else
    err := pg_temp.manda(sup, s, garita, pedro); t := pg_temp.cobertura(s, pedro);
  end if;
  perform pg_temp.pasa(s, 3);
  if p_como = 'cancelado' then
    update public.shifts set cancelled = true where id = t;
  elsif p_como = 'no puedo llegar' then
    err := coalesce(err, pg_temp.no_llego(pedro, t, 'averia') ->> 'error');
  elsif p_como = 'avisado' then
    err := coalesce(err, pg_temp.juan_recibe(co, s, garita, juan));
    perform pg_temp.pasa(s, 3);
    err := coalesce(err, pg_temp.acta(juan, garita, 'delivery'));
  elsif p_como = 'reemplazado' then
    err := coalesce(err, case when p_por_turno then pg_temp.cubre_turno(sup, t, juan, true) else pg_temp.manda(sup, s, garita, juan, true) end);
    perform pg_temp.pasa(s, 3);
    err := coalesce(err, pg_temp.no_llego(juan, t, 'averia') ->> 'error');
  elsif p_como = 'cumplido' then
    err := coalesce(err, pg_temp.acta(pedro, garita, 'reception'));
    perform pg_temp.pasa(s, 3);
    err := coalesce(err, pg_temp.acta(pedro, garita, 'delivery'));
  end if;
  perform pg_temp.pasa(s, case when p_como = 'vigente' then 1 else 8 end);
end $f$;

do $$
declare
  ana uuid; fijo boolean; por_turno boolean; i int; op uuid; op2 uuid;
  r text := '';
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  x record; y record; porton uuid; torre uuid; v text; w text; t uuid; t2 uuid; q uuid; pasado text; estr boolean; n int := 0; malos text := ''; f jsonb; quien uuid; hora timestamptz;
begin
  insert into public.companies (id, name) values (co, 'Empresa Enviados');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
  perform pg_temp.persona(adm, co, 'company_admin', 'Admin'); perform pg_temp.persona(sup, co, 'supervisor', 'Sahir');
  perform pg_temp.persona(sup2, co, 'supervisor', 'Segundo'); perform pg_temp.persona(mon, co, 'monitoreo', 'Moni');

  -- V1. TODAS las combinaciones: quién manda (3) x qué hizo antes el enviado (6) x "inicio estricto" apagado o encendido.
  -- En todas: se acepta, le sale "Va a cubrir", llega, inicia, recibe ESE puesto y cuenta en él.
  foreach estr in array array[false, true] loop
    perform pg_temp.estricto(co, estr);
    foreach quien in array array[sup, adm, mon] loop
      foreach pasado in array array['no trabajó hoy', 'entregó otro puesto del sitio', 'la administración le cerró el turno', 'inició turno y no recibió',
                                    'entregó un puesto de otro sitio', 'nunca fue de este sitio'] loop
        perform pg_temp.limpia(co);
        select * into x from pg_temp.vacio(co, sup, sup2);
        porton := pg_temp.puesto(co, x.s, 'Portón');
        w := null;
        if pasado not in ('entregó un puesto de otro sitio', 'nunca fue de este sitio') then
          insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
        end if;
        if pasado = 'entregó otro puesto del sitio' then
          w := coalesce(pg_temp.inicia(x.pedro, x.s, 50), pg_temp.acta(x.pedro, porton, 'reception', 48), pg_temp.acta(x.pedro, porton, 'delivery', 1));
        elsif pasado = 'la administración le cerró el turno' then
          w := coalesce(pg_temp.inicia(x.pedro, x.s, 50), pg_temp.acta(x.pedro, porton, 'reception', 48));
          perform pg_temp.cierra(adm, x.s, x.pedro);
        elsif pasado = 'inició turno y no recibió' then
          w := pg_temp.inicia(x.pedro, x.s, 5);
        elsif pasado = 'entregó un puesto de otro sitio' then
          select * into y from pg_temp.vacio(co, sup, sup2);
          insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, y.s, co);
          w := coalesce(pg_temp.inicia(x.pedro, y.s, 50), pg_temp.acta(x.pedro, y.garita, 'reception', 48), pg_temp.acta(x.pedro, y.garita, 'delivery', 1));
        end if;
        v := coalesce('preparar: ' || w, 'mandar: ' || pg_temp.manda(quien, x.s, x.garita, x.pedro));
        if v is null and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) <> 1 then v := 'no le sale "Va a cubrir"'; end if;
        v := coalesce(v, 'iniciar: ' || pg_temp.inicia(x.pedro, x.s), 'recibir: ' || pg_temp.acta(x.pedro, x.garita, 'reception'));
        if v is null and not pg_temp.tiene(x.garita, x.pedro) then v := 'recibió y no cuenta en el puesto'; end if;
        n := n + 1;
        if v is not null then
          malos := malos || E'\n     ' || case when estr then 'estricto' else 'sin estricto' end || ' · manda ' || (select full_name from public.profiles where id = quien) || ' · ' || pasado || ' -> ' || v;
        end if;
      end loop;
    end loop;
  end loop;
  r := pg_temp.t(r, 'V1 las ' || n || ' combinaciones: se le puede mandar, llega y recibe el puesto' || malos, malos = '' and n = 36);
  perform pg_temp.estricto(co, false);

  -- V2. La cobertura no toma como suyo lo que el enviado hizo antes de que lo mandaran.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  porton := pg_temp.puesto(co, x.s, 'Portón');
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
  w := coalesce(pg_temp.inicia(x.pedro, x.s, 50), pg_temp.acta(x.pedro, porton, 'reception', 48), pg_temp.acta(x.pedro, porton, 'delivery', 5));
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  t := pg_temp.cobertura(x.s, x.pedro);
  f := private.shift_facts(t);
  r := pg_temp.t(r, 'V2a recién mandado: sin llegada ni salida, "en camino" (' || coalesce(v, w, 'ok') || ')',
    coalesce(v, w) is null and f ->> 'server_at' is null and f ->> 'delivered_at' is null and private.shift_state(t) ->> 'state' = 'cubierto_camino');
  r := pg_temp.t(r, 'V2b la lista del administrador (foto guardada del turno) dice lo mismo',
    (select s.facts from private.shift_snapshots s where s.shift_id = t) ->> 'server_at' is null);
  -- Avisos de su turno anterior que entran tarde, por falta de señal: tampoco son de la cobertura.
  w := coalesce(pg_temp.inicia(x.pedro, x.s, 40), pg_temp.acta(x.pedro, porton, 'delivery', 3));
  f := private.shift_facts(t);
  r := pg_temp.t(r, 'V2c una llegada y una salida de antes que entran después de mandarlo no se le cargan a la cobertura (' || coalesce(w, 'ok') || ')',
    w is null and f ->> 'server_at' is null and f ->> 'delivered_at' is null
    and not exists (select 1 from public.shift_events e where e.shift_id = t and e.event in ('arrival', 'delivered')));
  w := pg_temp.acta(x.pedro, x.garita, 'reception');
  f := private.shift_facts(t);
  r := pg_temp.t(r, 'V2d recibe: esa sí es la llegada de la cobertura (' || coalesce(w, 'ok') || ')',
    w is null and (f ->> 'arrived_at')::timestamptz >= (select starts_at from public.shifts where id = t) and private.shift_state(t) ->> 'state' = 'cubierto');

  -- V3. Avisa que no puede llegar y lo vuelven a mandar.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  porton := pg_temp.puesto(co, x.s, 'Portón');
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
  w := coalesce(pg_temp.inicia(x.pedro, x.s, 50), pg_temp.acta(x.pedro, porton, 'reception', 48), pg_temp.acta(x.pedro, porton, 'delivery', 5));
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  f := pg_temp.no_llego(x.pedro, pg_temp.cobertura(x.s, x.pedro), 'averia');
  v := coalesce(v, f ->> 'error', pg_temp.manda(sup, x.s, x.garita, x.pedro), pg_temp.acta(x.pedro, x.garita, 'reception'));
  r := pg_temp.t(r, 'V3 no pudo llegar, lo mandan otra vez y recibe (' || coalesce(v, w, 'ok') || ')', coalesce(v, w) is null and pg_temp.tiene(x.garita, x.pedro));

  -- V4. Iba Juan y lo cambian por Pedro, que estuvo en el sitio DESPUÉS de que mandaran a Juan: lo de Pedro no es de la cobertura hasta que lo mandan a él.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  porton := pg_temp.puesto(co, x.s, 'Portón');
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.juan);
  t := pg_temp.cobertura(x.s, x.juan);
  perform pg_temp.envejece(x.s, 30);
  update public.shift_cover_eta set eta = now() + interval '10 minutes' where event_id in (select id from public.shift_events where shift_id = t);
  w := coalesce(pg_temp.inicia(x.pedro, x.s, 20), pg_temp.acta(x.pedro, porton, 'reception', 18), pg_temp.acta(x.pedro, porton, 'delivery', 5));
  v := coalesce(v, w, pg_temp.manda(sup, x.s, x.garita, x.pedro, true));
  f := private.shift_facts(t);
  r := pg_temp.t(r, 'V4a cambiar a Juan por Pedro: la cobertura no hereda lo que Pedro hizo antes del cambio (' || coalesce(v, 'ok') || ')',
    v is null and (select guard_id from public.shifts where id = t) = x.pedro and f ->> 'server_at' is null and f ->> 'delivered_at' is null);
  w := pg_temp.acta(x.pedro, x.garita, 'reception');
  r := pg_temp.t(r, 'V4b y Pedro, que no tenía permiso aparte, recibe (' || coalesce(w, 'ok') || ')', w is null and pg_temp.tiene(x.garita, x.pedro));

  -- V5. Mandado por el TURNO de quien no llegó (la otra puerta), sin ser del sitio y con "inicio estricto" apagado.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.juan, now() - interval '15 minutes', now() + interval '5 hours') returning id into t;
  perform pg_temp.como(sup);
  begin perform public.shift_cover(t, x.pedro, null, 'No llegó', now() + interval '10 minutes'); v := null; exception when others then v := sqlerrm; end;
  reset role;
  v := coalesce(v, pg_temp.inicia(x.pedro, x.s), pg_temp.acta(x.pedro, x.garita, 'reception'));
  r := pg_temp.t(r, 'V5 enviado por el turno de quien no llegó: inicia y recibe (' || coalesce(v, 'ok') || ')', v is null and pg_temp.tiene(x.garita, x.pedro));
  r := pg_temp.t(r, 'V5b queda quién lo mandó y su permiso es temporal',
    exists (select 1 from public.guard_temp_assignments a where a.guard_id = x.pedro and a.site_id = x.s and a.assigned_by = sup and a.assigned_by_name = 'Sahir' and a.ended_at is null)
    and (select temp from public.guard_sites where guard_id = x.pedro and site_id = x.s));

  -- V6. Si no se le puede dar el permiso, no se le manda: se dice y no queda nada a medias. Antes salía "en camino" y no podía recibir.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  execute format('create function pg_temp.rompe() returns trigger language plpgsql as $q$ begin if new.guard_id = %L then raise exception ''falla de prueba''; end if; return new; end $q$', x.pedro);
  create trigger zz_rompe before insert or update on public.guard_sites for each row execute function pg_temp.rompe();
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  drop trigger zz_rompe on public.guard_sites;
  r := pg_temp.t(r, 'V6 falla el permiso: el envío se rechaza y la alerta sigue en rojo (' || coalesce(v, 'se aceptó') || ')',
    v is not null and pg_temp.cobertura(x.s, x.pedro) is null and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and (select a.severity from public.alerts a where a.id = x.alerta) = 'red');
  r := pg_temp.t(r, 'V6b y a quien manda se le dice con palabras qué pasó y qué hacer, sin el error de la base',
    v like '22023||No se mandó a Pedro: el sistema no le pudo dar permiso para recibir puestos en Sitio %. Nada cambió%mande a otro guarda.' and v not like '%falla de prueba%');

  -- V7. El permiso dura lo que dura la cobertura MÁS LARGA (y 2 h más), no la primera.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  f := pg_temp.no_llego(x.pedro, pg_temp.cobertura(x.s, x.pedro), 'averia');
  perform pg_temp.envejece(x.s, 330);  -- la primera (4 h) terminó hace hora y media
  v := coalesce(v, pg_temp.manda(sup, x.s, x.garita, x.pedro));
  perform pg_temp.envejece(x.s, 60);   -- ya pasaron 2 h y media de la primera; la segunda va por la mitad
  perform private.temp_assign_tick();
  v := coalesce(v, pg_temp.acta(x.pedro, x.garita, 'reception'));
  r := pg_temp.t(r, 'V7a vence el permiso de un envío anterior: no le quita el del envío vigente (' || coalesce(v, 'ok') || ')', v is null and pg_temp.asignado(x.pedro, x.s));
  -- Alargan la cobertura: el permiso se alarga con ella.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  update public.shifts set ends_at = ends_at + interval '6 hours' where id = pg_temp.cobertura(x.s, x.pedro);
  perform pg_temp.envejece(x.s, 420);
  perform private.temp_assign_tick();
  r := pg_temp.t(r, 'V7b alargaron la cobertura: 7 h después sigue pudiendo recibir (' || coalesce(v, 'ok') || ')', v is null and pg_temp.asignado(x.pedro, x.s));
  perform pg_temp.envejece(x.s, 320);
  perform private.temp_assign_tick();
  r := pg_temp.t(r, 'V7c y vence 2 h después de que terminó: deja de ser del sitio y el historial queda cerrado',
    not pg_temp.asignado(x.pedro, x.s) and not exists (select 1 from public.guard_temp_assignments a where a.guard_id = x.pedro and a.site_id = x.s and a.ended_at is null));
  -- Mientras tenga el puesto no se le quita.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  v := coalesce(pg_temp.manda(sup, x.s, x.garita, x.pedro), pg_temp.acta(x.pedro, x.garita, 'reception'));
  perform pg_temp.envejece(x.s, 400);
  perform private.temp_assign_tick();
  r := pg_temp.t(r, 'V7d con el puesto en la mano el permiso no vence (' || coalesce(v, 'ok') || ')', v is null and pg_temp.asignado(x.pedro, x.s));
  v := pg_temp.acta(x.pedro, x.garita, 'delivery');
  perform private.temp_assign_tick();
  r := pg_temp.t(r, 'V7e y puede entregarlo; después sí vence (' || coalesce(v, 'ok') || ')', v is null and not pg_temp.asignado(x.pedro, x.s));

  -- V8. Lo que NO cambia.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  r := pg_temp.t(r, 'V8a a quien nadie mandó y no es del sitio se le sigue rechazando', pg_temp.acta(x.juan, x.garita, 'reception') like '42501%');
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  r := pg_temp.t(r, 'V8b al que ya es del sitio no se le toca su asignación fija (' || coalesce(v, 'ok') || ')',
    v is null and not (select temp from public.guard_sites where guard_id = x.pedro and site_id = x.s)
    and not exists (select 1 from public.guard_temp_assignments where guard_id = x.pedro and site_id = x.s));
  v := pg_temp.manda(sup, x.s, x.garita, null, true);
  r := pg_temp.t(r, 'V8c cuando va el supervisor en persona no se asigna a nadie (' || coalesce(v, 'ok') || ')',
    v is null and not pg_temp.asignado(sup, x.s));
  -- Un turno cargado sigue aceptando a quien llega hasta 2 h antes, también si lo cargan cuando ya llegó.
  select * into x from pg_temp.vacio(co, sup, sup2);
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
  w := pg_temp.inicia(x.pedro, x.s, 90);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.pedro, now() - interval '5 minutes', now() + interval '8 hours') returning id into t;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.juan, now() + interval '100 minutes', now() + interval '8 hours') returning id into t2;
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.juan, x.s, co);
  w := coalesce(w, pg_temp.inicia(x.juan, x.s));
  r := pg_temp.t(r, 'V8d turno cargado: vale la llegada de hasta 2 h antes, antes o después de cargarlo (' || coalesce(w, 'ok') || ')',
    w is null and private.shift_state(t) ->> 'state' = 'en_puesto' and private.shift_state(t2) ->> 'state' = 'en_puesto');

  -- V9. A quien se le avisó "Ya no vaya" y no había llegado: si llega igual, no recibe ni saca al que está.
  malos := ''; n := 0;
  foreach estr in array array[false, true] loop
    foreach pasado in array array['relevo', 'cambio'] loop
      select * into x from pg_temp.avisado(co, sup, sup2, pasado, estr);
      v := pg_temp.acta(x.pedro, x.garita, 'reception');
      n := n + 1;
      if x.err is not null or v is null or v not like '22023 No puede recibir Garita: a las % se le avisó que ya no fuera a cubrir ese puesto. Si lo necesitan ahí, su supervisor tiene que mandarlo otra vez%'
         or pg_temp.tiene(x.garita, x.pedro) or pasado = 'relevo' and not pg_temp.tiene(x.garita, x.juan)
         or exists (select 1 from public.post_handovers h where h.actor_id = x.pedro) then
        malos := malos || E'\n     ' || pasado || case when estr then ' · del sitio' else ' · de otro sitio' end || ' -> ' || coalesce(x.err, v, 'recibió');
      end if;
      -- Que sea porque iba tarde no cambia quién sigue: Juan, el que mandaron en su lugar, llega y recibe.
      if pasado = 'cambio' then
        v := pg_temp.acta(x.juan, x.garita, 'reception');
        if v is not null or not pg_temp.tiene(x.garita, x.juan) then malos := malos || E'\n     Juan no pudo recibir: ' || coalesce(v, '?'); end if;
      end if;
    end loop;
  end loop;
  r := pg_temp.t(r, 'V9a le avisaron (recibió el relevo o mandaron a otro; del sitio o de otro sitio): no recibe y sigue quien estaba' || malos, malos = '' and n = 4);

  select * into x from pg_temp.avisado(co, sup, sup2, 'relevo', false);
  v := pg_temp.acta(x.pedro, x.garita, 'reception');
  r := pg_temp.t(r, 'V9b vino de otro sitio: sigue sin poder después de la hora del turno, mientras le dure el permiso (' || coalesce(v, 'recibió') || ')',
    x.err is null and v like '22023 No puede recibir %' and private.post_right_text(x.pedro, x.garita, now() + interval '5 hours') is not null);
  t := gen_random_uuid();
  perform pg_temp.como(x.pedro);
  perform public.report_rejected_op(t, x.s, 'handover', 'Recepción · Garita', substr(v, 7), now());
  reset role;
  r := pg_temp.t(r, 'V9c el intento queda anotado para el sitio, con el motivo',
    exists (select 1 from public.alerts a where a.source_id = t and a.site_id = x.s and a.guard_id = x.pedro and a.title like 'No se guardó: Recepción%' and a.detail like '%ya no fuera a cubrir%'));
  select * into x from pg_temp.avisado(co, sup, sup2, 'cambio', false);
  v := coalesce(x.err, pg_temp.manda(sup, x.s, x.garita, x.pedro, true));
  w := pg_temp.acta(x.pedro, x.garita, 'reception');
  r := pg_temp.t(r, 'V9d si lo mandan otra vez, recibe (' || coalesce(v, w, 'ok') || ')', coalesce(v, w) is null and pg_temp.tiene(x.garita, x.pedro));

  -- Ya había llegado cuando le avisaron.
  select * into x from pg_temp.avisado(co, sup, sup2, 'cambio', false, true);
  v := pg_temp.acta(x.pedro, x.garita, 'reception');
  r := pg_temp.t(r, 'V9e ya había iniciado turno en el sitio cuando le avisaron: recibe (' || coalesce(x.err, v, 'ok') || ')', coalesce(x.err, v) is null and pg_temp.tiene(x.garita, x.pedro));
  select * into x from pg_temp.avisado(co, sup, sup2, 'cambio', false, true, true);
  r := pg_temp.t(r, 'V9e2 iniciar turno lejos del sitio no es haber llegado: no recibe', x.err is null and pg_temp.acta(x.pedro, x.garita, 'reception') like '22023 No puede recibir %');
  select * into x from pg_temp.avisado(co, sup, sup2, 'cambio', false);
  v := pg_temp.acta(x.pedro, x.garita, 'reception', 14);
  r := pg_temp.t(r, 'V9f recibió sin señal ANTES del aviso y entra después: vale (' || coalesce(x.err, v, 'ok') || ')', coalesce(x.err, v) is null and pg_temp.tiene(x.garita, x.pedro));

  -- Guarda del sitio: el aviso es de ese puesto y dura lo que dure ese turno.
  select * into x from pg_temp.avisado(co, sup, sup2, 'relevo', true);
  r := pg_temp.t(r, 'V9g guarda del sitio: no le quita los demás puestos ni los turnos siguientes',
    x.err is null and private.post_right_text(x.pedro, x.garita, now()) is not null and private.post_right_text(x.pedro, x.porton, now()) is null
    and private.post_right_text(x.pedro, x.garita, now() + interval '5 hours') is null);
  v := coalesce(pg_temp.inicia(x.pedro, x.s), pg_temp.acta(x.pedro, x.porton, 'reception'));
  perform pg_temp.como(x.pedro);
  begin perform public.rotate_post(gen_random_uuid(), x.porton, '[]'::jsonb, x.garita, '[]'::jsonb); w := null; exception when others then w := sqlerrm; end;
  reset role;
  r := pg_temp.t(r, 'V9h tampoco entra por "Cambiar de puesto", y conserva el suyo (' || coalesce(v, w, 'cambió') || ')',
    v is null and w like 'No puede recibir % se le avisó%' and pg_temp.tiene(x.porton, x.pedro) and pg_temp.tiene(x.garita, x.juan));
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.pedro, now() + interval '30 minutes', now() + interval '8 hours');
  r := pg_temp.t(r, 'V9i si tiene su propio turno cargado ahí, es su turno: puede recibir', private.post_right_text(x.pedro, x.garita, now()) is null);

  -- "No puedo llegar": ese envío ya no vale, aunque nadie haya ido por él.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  f := pg_temp.no_llego(x.pedro, pg_temp.cobertura(x.s, x.pedro), 'averia');
  perform pg_temp.envejece(x.s, 10);
  w := pg_temp.acta(x.pedro, x.garita, 'reception');
  r := pg_temp.t(r, 'V9j dijo "No puedo llegar" y al final llegó, sin que mandaran a otro: no recibe hasta que lo manden otra vez (' || coalesce(v, f ->> 'error', w, 'recibió') || ')',
    coalesce(v, f ->> 'error') is null and w like '22023 No puede recibir Garita: a las % usted avisó que no podía llegar. Si lo necesitan ahí, su supervisor tiene que mandarlo otra vez%');

  -- V10. El permiso del enviado vale solo para el puesto al que lo mandaron: no saca a Ana de Portón.
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  porton := pg_temp.puesto(co, x.s, 'Portón'); ana := pg_temp.con_ana(co, x.s, porton);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  w := pg_temp.acta(x.pedro, porton, 'reception');
  r := pg_temp.t(r, 'V10a enviado a Garita, recibe Portón: rechazado, dice por qué y qué hacer, y Ana sigue (' || coalesce(v, w, 'recibió') || ')',
    v is null and w like '22023 No puede recibir Portón: en este sitio lo mandaron a cubrir solo Garita. Para tomar este puesto, su supervisor tiene que mandarlo ahí%'
    and pg_temp.tiene(porton, ana) and not pg_temp.tiene(porton, x.pedro));
  v := pg_temp.acta(x.pedro, x.garita, 'reception');
  w := pg_temp.rota(x.pedro, x.garita, porton);
  r := pg_temp.t(r, 'V10b recibe Garita, y tampoco pasa a Portón por "Cambiar de puesto" (' || coalesce(v, w, 'cambió') || ')',
    v is null and w like '%No puede recibir Portón: en este sitio lo mandaron a cubrir solo Garita%' and pg_temp.tiene(x.garita, x.pedro) and pg_temp.tiene(porton, ana));
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, porton, x.pedro, now() + interval '5 hours', now() + interval '9 hours');
  r := pg_temp.t(r, 'V10c si el supervisor le carga un turno en Portón, a esa hora sí puede',
    private.post_right_text(x.pedro, porton, now() + interval '5 hours') is null and private.post_right_text(x.pedro, porton, now()) is not null);
  select * into x from pg_temp.avisado(co, sup, sup2, 'cambio', false);
  ana := pg_temp.con_ana(co, x.s, x.porton);
  v := pg_temp.acta(x.pedro, x.porton, 'reception');
  r := pg_temp.t(r, 'V10d después de "Ya no vaya" a Garita tampoco recibe Portón (' || coalesce(x.err, v, 'recibió') || ')',
    x.err is null and v like '22023 No puede recibir Portón: no lo mandaron a cubrir ese puesto.%' and pg_temp.tiene(x.porton, ana));

  -- V11. Le cancelan la ida: ya no recibe ni saca a Juan; sabe por qué; y si es de otro sitio, el permiso se cierra.
  foreach fijo in array array[false, true] loop
    perform pg_temp.limpia(co);
    select * into x from pg_temp.vacio(co, sup, sup2);
    if fijo then insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co); end if;
    v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
    t := pg_temp.cobertura(x.s, x.pedro);
    perform pg_temp.envejece(x.s, 10);
    perform pg_temp.como(adm); update public.shifts set cancelled = true where id = t; reset role;
    perform pg_temp.envejece(x.s, 5);
    v := coalesce(v, pg_temp.juan_recibe(co, x.s, x.garita, x.juan));
    w := pg_temp.acta(x.pedro, x.garita, 'reception');
    r := pg_temp.t(r, 'V11a cancelada, ' || case when fijo then 'guarda del sitio' else 'de otro sitio' end || ': no recibe y Juan sigue (' || coalesce(v, w, 'recibió') || ')',
      v is null and w like '22023 No puede recibir Garita: a las % se canceló su ida a cubrir ese puesto. Si lo necesitan ahí, su supervisor tiene que mandarlo otra vez%'
      and pg_temp.tiene(x.garita, x.juan) and not pg_temp.tiene(x.garita, x.pedro));
    perform private.cover_arrival_tick(); perform private.temp_assign_tick();
    w := pg_temp.acta(x.pedro, x.garita, 'reception');
    r := pg_temp.t(r, 'V11b un minuto después: ' || case when fijo then 'sigue siendo del sitio' else 'su permiso está cerrado' end || ', se le avisó al teléfono y lee el mismo motivo (' || coalesce(w, 'recibió') || ')',
      pg_temp.asignado(x.pedro, x.s) = fijo and w like '22023 No puede recibir Garita: a las % se canceló su ida%'
      and exists (select 1 from public.push_outbox p where p.user_id = x.pedro and p.title like '✋ Su ida a cubrir % ya no cuenta'));
  end loop;
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  perform pg_temp.envejece(x.s, 10);
  v := coalesce(v, pg_temp.inicia(x.pedro, x.s, 5));
  update public.shifts set cancelled = true where id = pg_temp.cobertura(x.s, x.pedro);
  perform private.temp_assign_tick();
  v := coalesce(v, pg_temp.acta(x.pedro, x.garita, 'reception'));
  r := pg_temp.t(r, 'V11c ya había llegado cuando la cancelaron: recibe (' || coalesce(v, 'ok') || ')', v is null and pg_temp.tiene(x.garita, x.pedro));

  -- V12. "No puedo llegar", mandan a Juan, y Pedro al final llega: la misma respuesta por turno que por puesto, del sitio o de otro.
  foreach fijo in array array[true, false] loop
    foreach por_turno in array array[true, false] loop
      perform pg_temp.limpia(co);
      select * into x from pg_temp.vacio(co, sup, sup2);
      if fijo then insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co); end if;
      if por_turno then
        ana := gen_random_uuid(); perform pg_temp.persona(ana, co, 'guard', 'Titular');
        insert into public.guard_sites (guard_id, site_id, company_id) values (ana, x.s, co);
        insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (co, x.s, x.garita, ana, now() - interval '15 minutes', now() + interval '5 hours') returning id into t;
        perform pg_temp.como(sup); perform public.shift_cover(t, x.pedro, null, 'No llegó', now() + interval '10 minutes'); reset role;
        v := null;
      else
        v := pg_temp.manda(sup, x.s, x.garita, x.pedro); t := pg_temp.cobertura(x.s, x.pedro);
      end if;
      v := coalesce(v, pg_temp.no_llego(x.pedro, t, 'averia') ->> 'error');
      perform pg_temp.envejece(x.s, 5);
      if por_turno then
        perform pg_temp.como(sup); perform public.shift_cover(t, x.juan, null, 'Va Juan', now() + interval '10 minutes'); reset role;
      else
        v := coalesce(v, pg_temp.manda(sup, x.s, x.garita, x.juan));
      end if;
      perform pg_temp.envejece(x.s, 5);
      w := pg_temp.acta(x.pedro, x.garita, 'reception');
      r := pg_temp.t(r, 'V12 ' || case when fijo then 'guarda del sitio' else 'de otro sitio' end || ', ' || case when por_turno then 'por turno' else 'por puesto' end || ' (' || coalesce(v, w, 'recibe') || ')',
        v is null and w like '22023 No puede recibir Garita: a las % usted avisó que no podía llegar.%' and not pg_temp.tiene(x.garita, x.pedro));
    end loop;
  end loop;

  -- V13. Insiste en recibir: un solo aviso y una sola vez suena; lo demás queda anotado en ese aviso.
  select * into x from pg_temp.avisado(co, sup, sup2, 'relevo', false);
  for i in 1 .. 3 loop
    v := pg_temp.acta(x.pedro, x.garita, 'reception');
    op := gen_random_uuid();
    perform pg_temp.como(x.pedro);
    t := public.report_rejected_op(op, x.s, 'handover', 'Recepción · Garita', substr(v, 7), now());
    if i = 3 then t2 := public.report_rejected_op(op, x.s, 'handover', 'Recepción · Garita', substr(v, 7), now()); end if;  -- el teléfono lo reenvía
    reset role;
  end loop;
  r := pg_temp.t(r, 'V13a tres intentos: una naranja, un aviso a cada supervisor y dos notas',
    (select count(*) from public.alerts a where a.site_id = x.s and a.title like 'No se guardó%') = 1 and t = t2
    and (select max(c) from (select count(*) c from public.push_outbox p where p.data ->> 'alert_id' = t::text group by p.user_id) q) = 1
    and (select count(*) from public.alert_messages m where m.alert_id = t and m.body like 'Pedro volvió a tocar "Recibir" a las % por el mismo motivo.') = 2);
  r := pg_temp.t(r, 'V13b el motivo sale sin doble punto', (select a.detail from public.alerts a where a.id = t) like '%entonces podrá recibirlo. Hora del teléfono: %' );
  perform pg_temp.como(x.pedro);
  op2 := public.report_rejected_op(gen_random_uuid(), x.s, 'handover', 'Recepción · Portón', 'No puede recibir Portón: no lo mandaron a cubrir ese puesto.', now());
  op := public.report_rejected_op(gen_random_uuid(), x.s, 'log', 'Novedad', 'dato inválido', now());
  ana := public.report_rejected_op(gen_random_uuid(), x.s, 'log', 'Novedad', 'dato inválido', now());
  reset role;
  r := pg_temp.t(r, 'V13c otro puesto es otro aviso; y los demás registros rechazados siguen avisando uno por uno', op2 <> t and op <> ana);

  -- V14. LA TABLA COMPLETA: cómo está el envío (6) x mandado por turno o por puesto x guarda del sitio o de otro sitio, con el puesto
  -- vacío. Con el envío vigente recibe. Si dejó de valer: no recibe ni marca su llegada, la roja del puesto vacío sigue abierta y
  -- sonando, y si lo mandan otra vez recibe de una vez. Si tiene su propio turno ahí, un envío caído no se lo quita.
  malos := ''; n := 0;
  foreach pasado in array array['vigente', 'cancelado', 'avisado', 'no puedo llegar', 'reemplazado', 'cumplido'] loop
    foreach fijo in array array[true, false] loop
      foreach por_turno in array array[true, false] loop
        x := pg_temp.fila(co, sup, sup2, pasado, fijo, por_turno);
        n := n + 1;
        v := coalesce('preparar: ' || x.err, '');
        select q.ok, q.why into y from private.post_right(x.pedro, x.s, x.garita, clock_timestamp()) q;
        if pasado = 'vigente' then
          if y.ok is not true or y.why <> 'enviado' then v := v || ' dueña: ' || coalesce(y.why, '?'); end if;
          v := v || coalesce(' recibir: ' || pg_temp.acta(x.pedro, x.garita, 'reception'), '');
          if not pg_temp.tiene(x.garita, x.pedro) then v := v || ' no lo tiene'; end if;
        else
          w := case pasado when 'cancelado' then 'cancelada' when 'no puedo llegar' then 'no_puede' when 'cumplido' then 'cumplida' else 'avisado' end;
          if y.ok is not false or y.why <> w then v := v || ' dueña: ' || coalesce(y.why, '?'); end if;
          w := pg_temp.acta(x.pedro, x.garita, 'reception');
          if w is null or w not like '22023 No puede recibir Garita: a las % su supervisor tiene que mandarlo otra vez y entonces podrá recibirlo.' then v := v || ' recibir: ' || coalesce(w, 'recibió'); end if;
          if pasado <> 'cumplido' and (pg_temp.llega(x.pedro, x.t) = 'llegó'
               or exists (select 1 from public.shift_events e where e.site_id = x.s and e.event = 'cover_arrived' and e.actor_id = x.pedro)) then v := v || ' marcó la llegada'; end if;
          if exists (select 1 from private.post_guards(x.garita) g where g.counts) then v := v || ' el puesto no está vacío'; end if;
          perform private.cover_arrival_tick(); perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
          if not exists (select 1 from public.alerts a where a.site_id = x.s and a.source in ('relief', 'late_start') and a.severity = 'red' and private.relief_case_open(a)
                            and a.cover_state is distinct from 'en_camino' and a.cover_state is distinct from 'cubierto') then
            v := v || ' sin roja: ' || coalesce((select string_agg(a.title || '/' || a.severity || '/' || a.case_state || '/' || coalesce(a.cover_state, '-'), ', ') from public.alerts a where a.site_id = x.s), 'ninguna');
          end if;
          w := pg_temp.manda(sup, x.s, x.garita, x.pedro);
          if w is null then w := pg_temp.acta(x.pedro, x.garita, 'reception'); end if;
          if w is not null or not pg_temp.tiene(x.garita, x.pedro) then v := v || ' mandarlo otra vez: ' || coalesce(w, 'no lo tiene'); end if;
        end if;
        if v <> '' then malos := malos || E'\n     ' || pasado || case when fijo then ' · del sitio' else ' · de otro sitio' end || case when por_turno then ' · por turno' else ' · por puesto' end || ' -> ' || v; end if;
      end loop;
    end loop;
  end loop;
  r := pg_temp.t(r, 'V14a las ' || n || ' combinaciones de la tabla' || malos, malos = '' and n = 24);

  malos := ''; n := 0;
  foreach pasado in array array['cancelado', 'avisado', 'no puedo llegar', 'reemplazado', 'cumplido'] loop
    foreach fijo in array array[true, false] loop
      x := pg_temp.fila(co, sup, sup2, pasado, fijo, false);
      n := n + 1;
      insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co) on conflict (guard_id, site_id) do update set active = true;
      update public.shifts set cancelled = true where site_id = x.s and guard_id = x.pedro and not cancelled;
      insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
      values (co, x.s, x.garita, x.pedro, now() - interval '5 minutes', now() + interval '6 hours');
      v := coalesce(x.err, pg_temp.acta(x.pedro, x.garita, 'reception'));
      if v is not null or not pg_temp.tiene(x.garita, x.pedro) then malos := malos || E'\n     ' || pasado || case when fijo then ' · del sitio' else ' · de otro sitio' end || ' -> ' || coalesce(v, 'no lo tiene'); end if;
    end loop;
  end loop;
  r := pg_temp.t(r, 'V14b con su propio turno cargado en Garita a esa hora, un envío caído no se lo quita (' || n || ')' || malos, malos = '' and n = 10);

  -- A quien nadie mandó: igual que siempre. El guarda del sitio recibe; el que no es del sitio, no (V8a).
  perform pg_temp.limpia(co);
  select * into x from pg_temp.vacio(co, sup, sup2);
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
  select q.ok, q.why into y from private.post_right(x.pedro, x.s, x.garita, clock_timestamp()) q;
  v := pg_temp.acta(x.pedro, x.garita, 'reception');
  r := pg_temp.t(r, 'V14c guarda del sitio a quien nadie mandó: la dueña no decide y recibe como siempre (' || coalesce(v, 'ok') || ')', y.ok is null and y.why = 'nadie_lo_mando' and v is null);

  raise exception E'\nINFORME:%', r;
end $$;
