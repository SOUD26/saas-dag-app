-- Prueba (contrato de turnos R17, reglas del 23 dic): con alguien EN CAMINO a un puesto nadie le pasa por encima sin
-- confirmar; "No puedo llegar" devuelve la roja al instante; monitoreo manda a un guarda pero no va él.
-- Cómo estaba: ganaba el último que tocaba "Voy a cubrir". Con Pedro en camino, otro supervisor mandaba a Juan sin
-- enterarse y a Pedro nadie le avisaba: seguía viendo "Va a cubrir" y a su hora salía "Dijo que cubría y no ha llegado".
-- Quien no podía llegar no tenía cómo decirlo: había que esperar a que venciera su hora. Monitoreo no podía mandar a nadie.
-- Por rol: administración, supervisor del sitio, supervisor de OTRO sitio, monitoreo, monitoreo de otra empresa y guarda.
-- Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.motor(a uuid) returns text language sql as $f$ select private.alert_status(x) from public.alerts x where x.id = a $f$;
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
-- Un sitio con la Garita SIN GUARDA: el turno de A terminó hace 20 min, no entregó y su teléfono calla. Pedro y Juan son
-- guardas de la empresa a quienes se puede mandar. Lo supervisan sup y sup2.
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
-- Manda a p_guarda (null = va quien lo toca) a cubrir el puesto. Devuelve null si guardó; si no, "CÓDIGO|pista|mensaje".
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
create function pg_temp.opciones(quien uuid, s uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  begin
    j := public.site_cover_options(s);
  exception when others then
    j := jsonb_build_object('error', sqlerrm);
  end;
  execute 'reset role';
  return j;
end $f$;
-- Lo que esa persona tiene "Va a cubrir" en este sitio.
create function pg_temp.pendientes(quien uuid, s uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  select coalesce(jsonb_agg(e), '[]'::jsonb) into j from jsonb_array_elements(public.my_cover_pending()) e where e ->> 'site_id' = s::text;
  execute 'reset role';
  return j;
end $f$;
-- "No puedo llegar". Devuelve lo que contesta el servidor o {"error": ...}.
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
create function pg_temp.avisos(quien uuid, p_llave text) returns int language sql as $f$
  select count(*)::int from public.push_outbox o where o.user_id = quien and o.dedupe_key like p_llave $f$;
-- Pasan p_min minutos para lo que alguien cubre en este sitio.
create function pg_temp.pasan(p_site uuid, p_min int) returns void language plpgsql as $f$
begin
  update public.shift_events set happened_at = happened_at - make_interval(mins => p_min), cover_from = cover_from - make_interval(mins => p_min)
   where site_id = p_site and event in ('covered', 'cover_arrived', 'cover_ended');
  update public.shift_cover_eta t set eta = t.eta - make_interval(mins => p_min)
   where t.event_id in (select e.id from public.shift_events e where e.site_id = p_site);
end $f$;

-- Lo que cada quien cubría en los casos anteriores ya terminó (una persona no puede tener dos turnos a la misma hora).
create function pg_temp.limpia(co uuid) returns void language plpgsql as $f$
begin
  update public.shifts set cancelled = true where company_id = co and notes like 'Cobertura:%' and not cancelled;
end $f$;
-- Pasan p_min minutos también para los turnos del sitio (menos el de quien ya se fue): así un turno llega a su fin.
create function pg_temp.adelanta(p_site uuid, p_min int) returns void language plpgsql as $f$
begin
  update public.shifts set starts_at = starts_at - make_interval(mins => p_min), ends_at = ends_at - make_interval(mins => p_min)
   where site_id = p_site and ends_at > now() - interval '10 minutes';
  perform pg_temp.pasan(p_site, p_min);
end $f$;
-- Cuántas veces sonó esa alerta (private.alert_ring) a esa persona.
create function pg_temp.suena(a uuid, quien uuid) returns int language sql as $f$
  select count(*)::int from public.push_outbox o where o.user_id = quien and o.dedupe_key like 'alert_ring:' || a::text || ':%' $f$;
-- Los relojes de cada minuto que miran a quien va en camino.
create function pg_temp.relojes() returns void language plpgsql as $f$
begin
  perform private.cover_alert_tick(); perform private.cover_arrival_tick();
end $f$;
-- La alerta del puesto que pide guarda, como está ahora.
create function pg_temp.roja(p_site uuid) returns public.alerts language sql as $f$
  select a from public.alerts a where a.site_id = p_site and a.source in ('relief', 'late_start') and a.resolved_at is null
     and a.title like 'Puesto sin guarda%' order by a.created_at desc limit 1 $f$;
-- Un relevo B que no llegó: su turno empezó hace p_hace minutos y le quedan p_quedan. Devuelve el turno.
create function pg_temp.relevo(co uuid, p_site uuid, p_post uuid, p_nombre text, p_hace int, p_quedan int) returns uuid language plpgsql as $f$
declare b uuid := gen_random_uuid(); t uuid;
begin
  perform pg_temp.persona(b, co, 'guard', p_nombre);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, p_site, p_post, b, now() - make_interval(mins => p_hace), now() + make_interval(mins => p_quedan)) returning id into t;
  perform private.shift_rules_tick(); perform private.start_tick();
  return t;
end $f$;
-- Cubrir por el TURNO. Devuelve null si guardó; si no, "CÓDIGO|pista|mensaje".
create function pg_temp.manda_turno(quien uuid, p_shift uuid, p_guarda uuid, p_reemplaza boolean default false) returns text language plpgsql as $f$
declare v_code text; v_hint text; v_msg text;
begin
  perform pg_temp.como(quien);
  begin
    perform public.shift_cover(p_shift, p_guarda, null, 'Lo mando yo', now() + interval '10 minutes', p_reemplaza);
    execute 'reset role';
    return null;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_hint = pg_exception_hint, v_msg = message_text;
    execute 'reset role';
    return v_code || '|' || coalesce(v_hint, '') || '|' || v_msg;
  end;
end $f$;
-- "Voy a cubrir yo" de la tarjeta de relevo. Devuelve null si guardó; si no, "CÓDIGO|mensaje".
create function pg_temp.tarjeta(quien uuid, p_post uuid, p_reemplaza boolean default false) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(quien);
  begin
    perform public.relief_decide(p_post, 'supervisor', 'voy yo', p_reemplaza);
    execute 'reset role';
    return null;
  exception when others then
    v := sqlstate || '|' || sqlerrm;
    execute 'reset role';
    return v;
  end;
end $f$;
-- "Llegué al sitio" de quien cubre. Devuelve lo que contesta el servidor o "CÓDIGO|mensaje".
create function pg_temp.llega(quien uuid, p_shift uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(quien);
  begin
    v := public.shift_cover_arrive(p_shift, 14.6, -90.5)::text;
  exception when others then
    v := sqlstate || '|' || sqlerrm;
  end;
  execute 'reset role';
  return v;
end $f$;
-- Un guarda RECIBE el puesto. Devuelve null si guardó; si no, "CÓDIGO|mensaje".
create function pg_temp.recibe(quien uuid, p_post uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  begin
    perform public.record_handover(p_client_id => gen_random_uuid(), p_post_id => p_post, p_kind => 'reception', p_items => '[]'::jsonb);
  exception when others then
    execute 'reset role';
    return sqlstate || '|' || sqlerrm;
  end;
  execute 'reset role';
  return null;
end $f$;
-- Un guarda ENTREGA el puesto. Devuelve null si guardó; si no, "CÓDIGO|mensaje".
create function pg_temp.entrega(quien uuid, p_post uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  begin
    perform public.record_handover(p_client_id => gen_random_uuid(), p_post_id => p_post, p_kind => 'delivery', p_items => '[]'::jsonb);
  exception when others then
    execute 'reset role';
    return sqlstate || '|' || sqlerrm;
  end;
  execute 'reset role';
  return null;
end $f$;
-- Pasan p_min minutos para todo lo del sitio: actas, latidos y coberturas. Después corren los relojes.
-- Un acta se guarda con el reloj real y la prueba mide con la hora en que empezó (now() no avanza en una transacción): primero
-- se pone cada acta recién guardada en esa hora, para que "hace 8 minutos" sean 8 tarde lo que tarde la corrida.
create function pg_temp.atras(p_site uuid, p_min int) returns void language plpgsql as $f$
begin
  update public.post_handovers set created_at = now(), happened_at = least(happened_at, now()) where site_id = p_site and created_at > now();
  update public.post_handovers set created_at = created_at - make_interval(mins => p_min), happened_at = happened_at - make_interval(mins => p_min)
   where site_id = p_site;
  update public.guard_presence set last_beat_at = last_beat_at - make_interval(mins => p_min), happened_at = happened_at - make_interval(mins => p_min),
         outside_since = outside_since - make_interval(mins => p_min)
   where site_id = p_site;
  update private.cover_presence set last_fix_at = last_fix_at - make_interval(mins => p_min), outside_since = outside_since - make_interval(mins => p_min)
   where site_id = p_site;
  perform pg_temp.pasan(p_site, p_min);
  perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick(); perform pg_temp.relojes();
end $f$;
-- Lo que dice el teléfono de quien cubre: lleva p_fuera minutos fuera del sitio (null = está dentro) y p_calla sin reportar.
create function pg_temp.telefono(u uuid, p_site uuid, co uuid, p_sup boolean, p_fuera int, p_calla int) returns void language plpgsql as $f$
begin
  if p_sup then
    update private.cover_presence set last_fix_at = now() - make_interval(mins => p_calla), by_phone = true,
           outside_since = case when p_fuera is not null then now() - make_interval(mins => p_fuera) end
     where user_id = u;
  else
    delete from public.guard_presence where guard_id = u;
    insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site, outside_since)
    values (u, p_site, co, now() - make_interval(mins => p_calla), now() - make_interval(mins => p_calla), p_fuera is null,
            case when p_fuera is not null then now() - make_interval(mins => p_fuera) end);
  end if;
end $f$;
-- Recibe el puesto SIN SEÑAL: el toque fue hace p_min minutos y el registro entra ahora.
create function pg_temp.recibe_tarde(quien uuid, p_post uuid, p_min int) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  begin
    perform public.record_handover(p_client_id => gen_random_uuid(), p_post_id => p_post, p_kind => 'reception', p_items => '[]'::jsonb,
      p_happened_at => now() - make_interval(mins => p_min),
      p_clock => jsonb_build_object('age_s', p_min * 60, 'sent', now()));
  exception when others then
    execute 'reset role';
    return sqlstate || '|' || sqlerrm;
  end;
  execute 'reset role';
  return null;
end $f$;
-- Avisos nuevos (desde pg_temp.marca) a esa persona con ese título. Con quien = null, a cualquiera.
create function pg_temp.marca() returns void language plpgsql as $f$
begin
  create temp table if not exists visto35 (id uuid) on commit drop;
  truncate visto35;
  insert into visto35 select o.id from public.push_outbox o;
end $f$;
create function pg_temp.nuevos(quien uuid, p_titulo text) returns int language plpgsql as $f$
begin
  return (select count(*) from public.push_outbox o
           where o.id not in (select id from visto35) and (quien is null or o.user_id = quien) and o.title like p_titulo);
end $f$;
-- La tarjeta de relevo del sitio, como la ve esa persona: la fila de ese puesto.
create function pg_temp.tarjeta_dice(quien uuid, p_site uuid, p_post uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  begin
    select e into j from jsonb_array_elements(public.relief_status(p_site)) e where e ->> 'post_id' = p_post::text;
  exception when others then
    j := jsonb_build_object('error', sqlerrm);
  end;
  execute 'reset role';
  return j;
end $f$;
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); sup3 uuid := gen_random_uuid();
  mon uuid := gen_random_uuid(); mon2 uuid := gen_random_uuid();
  x record; al public.alerts%rowtype; j jsonb; r text := ''; v text; t1 uuid; t2 uuid; n int;
  y1 record; y2 record; y3 record; ev uuid; c uuid; ok boolean;
  modo int; cam int; det text;
begin
  insert into public.companies (id, name) values (co, 'Empresa En Camino'), (co2, 'Otra Empresa En Camino');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true), (co2, 'monitoreo', true) on conflict do nothing;
  perform pg_temp.persona(adm, co, 'company_admin', 'Admin Camino');
  perform pg_temp.persona(sup, co, 'supervisor', 'Sahir');
  perform pg_temp.persona(sup2, co, 'supervisor', 'Segundo Supervisor');
  perform pg_temp.persona(sup3, co, 'supervisor', 'Supervisor De Otro Sitio');
  perform pg_temp.persona(mon, co, 'monitoreo', 'Mónica Monitoreo');
  perform pg_temp.persona(mon2, co2, 'monitoreo', 'Monitoreo Ajeno');

  -- ===== C1: el supervisor manda a Pedro. Nadie le pasa por encima sin confirmar =====
  x := pg_temp.vacio(co, sup, sup2);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C1a nace la roja "Puesto sin guarda" y el puesto se ofrece sin nadie en camino', al.severity = 'red'
    and pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C1b mandar a Pedro guarda y la alerta queda en camino, a su nombre' || coalesce(' (' || v || ')', ''),
    v is null and al.cover_state = 'en_camino' and al.cover_by = x.pedro and al.severity = 'yellow');
  j := pg_temp.opciones(sup2, x.s) -> 'posts' -> 0 -> 'on_way';
  r := pg_temp.t(r, 'C1c la lista dice quién va, quién lo mandó y que el otro supervisor del sitio puede cambiarlo',
    j ->> 'name' = 'Pedro' and j ->> 'sent_name' = 'Sahir' and (j ->> 'can_replace')::boolean and not (j ->> 'mine')::boolean);
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C1d el segundo que manda sin confirmar es rechazado y se le dice quién va (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|replace|Pedro ya va en camino%' and al.cover_by = x.pedro);
  r := pg_temp.t(r, 'C1e ese rechazo no dejó nada: Juan no va a ningún lado y Pedro sigue yendo',
    pg_temp.pendientes(x.juan, x.s) = '[]'::jsonb and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1
    and not exists (select 1 from public.shifts sh where sh.site_id = x.s and sh.guard_id = x.juan));
  v := pg_temp.manda(adm, x.s, x.garita, null);
  r := pg_temp.t(r, 'C1f tampoco la administración yendo ella misma, sin confirmar', v like 'CV001|replace|Pedro ya va en camino%');
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  r := pg_temp.t(r, 'C1g mandar otra vez al mismo que ya va no lo duplica (' || coalesce(v, 'guardó') || ')',
    v is not null and v not like 'CV001%' and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1);
  r := pg_temp.t(r, 'C1h un supervisor de otro sitio no puede mandar ni preguntar',
    pg_temp.manda(sup3, x.s, x.garita, x.juan, true) like '42501|%' and pg_temp.opciones(sup3, x.s) ->> 'error' like 'no autorizado%');
  r := pg_temp.t(r, 'C1i un guarda tampoco', pg_temp.manda(x.juan, x.s, x.garita, x.juan, true) like '42501|%');

  -- ===== C2: "Cambiar a quien va", confirmado =====
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan, true);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C2a confirmado, guarda: ahora va Juan' || coalesce(' (' || v || ')', ''),
    v is null and al.cover_state = 'en_camino' and al.cover_by = x.juan and al.cover_name = 'Juan');
  r := pg_temp.t(r, 'C2b a Pedro ya no le sale "Va a cubrir" y su turno de cobertura quedó cancelado',
    pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb
    and not exists (select 1 from public.shifts sh where sh.site_id = x.s and sh.guard_id = x.pedro and not sh.cancelled));
  r := pg_temp.t(r, 'C2c a Pedro se le avisa una vez que ya no vaya', pg_temp.avisos(x.pedro, 'cover_off:%') = 1
    and exists (select 1 from public.push_outbox o where o.user_id = x.pedro and o.dedupe_key like 'cover_off:%'
                   and o.title like '%Ya no vaya a%' and o.body like 'Va Juan en su lugar. Lo cambió Segundo Supervisor.%'));
  r := pg_temp.t(r, 'C2d queda escrito en la bitácora del sitio y en la auditoría quién lo cambió',
    exists (select 1 from public.site_log l where l.site_id = x.s and l.body like 'Pedro ya no va a cubrir%Segundo Supervisor mandó a Juan%')
    and exists (select 1 from public.audit_log l where l.action = 'shift_cover_stood_down' and l.target_user = x.pedro and l.actor = sup2));
  r := pg_temp.t(r, 'C2e solo va uno: Juan', (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan
    and jsonb_array_length(pg_temp.pendientes(x.juan, x.s)) = 1);
  -- Pasa la hora de Pedro: no sale ninguna alerta contra él (ya no iba).
  perform pg_temp.pasan(x.s, 70);
  perform private.cover_arrival_tick();
  r := pg_temp.t(r, 'C2f vencida la hora, no sale "Dijo que cubría y no ha llegado" contra Pedro',
    not exists (select 1 from public.alerts a where a.site_id = x.s and a.title = 'Dijo que cubría y no ha llegado'));

  -- ===== C3: quien iba no llegó a su hora: la roja vuelve, el botón vuelve y mandar a otro no pide confirmación =====
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C3a Juan no llegó a su hora: la alerta vuelve a rojo y a sonar', al.severity = 'red' and al.cover_state = 'tarde'
    and pg_temp.motor(al.id) = 'tomada_vencida' and private.alarm_repeats(al));
  r := pg_temp.t(r, 'C3b el puesto se ofrece otra vez sin nadie en camino', pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C3c mandar a otro guarda sin confirmar' || coalesce(' (' || v || ')', ''), v is null and al.cover_by = x.pedro and al.cover_state = 'en_camino');
  r := pg_temp.t(r, 'C3d al que no llegó se le avisa que ya no vaya y deja de salirle "Va a cubrir"',
    pg_temp.avisos(x.juan, 'cover_off:%') = 1 and pg_temp.pendientes(x.juan, x.s) = '[]'::jsonb);

  -- ===== C4: "No puedo llegar" =====
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  t1 := (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid;
  r := pg_temp.t(r, 'C4a otra persona no puede decir "no puedo llegar" por Pedro', pg_temp.no_llego(x.juan, t1, 'averia') ->> 'error' like 'Usted no va en camino%');
  r := pg_temp.t(r, 'C4b "otro" sin escribir el motivo no se acepta', pg_temp.no_llego(x.pedro, t1, 'otro') ->> 'error' like 'Diga por qué%'
    and pg_temp.no_llego(x.pedro, t1, 'cualquiera') ->> 'error' like 'Diga por qué%');
  n := (select count(*) from public.alerts a where a.site_id = x.s);
  j := pg_temp.no_llego(x.pedro, t1, 'averia');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C4c Pedro avisa: la alerta vuelve a rojo al instante, sin esperar su hora (' || j::text || ')',
    (j ->> 'ok')::boolean and al.severity = 'red' and al.cover_state = 'tarde' and pg_temp.motor(al.id) = 'tomada_vencida' and private.alarm_repeats(al));
  r := pg_temp.t(r, 'C4d suena con el motivo a los supervisores de ese sitio, no al de otro sitio',
    exists (select 1 from public.push_outbox o where o.user_id = sup and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
               and o.title like '%Pedro no puede llegar: Accidente o avería%')
    and exists (select 1 from public.push_outbox o where o.user_id = sup2 and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
                   and o.title like '%Pedro no puede llegar%')
    and pg_temp.avisos(sup3, '%' || x.alerta || '%') = 0 and pg_temp.avisos(sup3, 'cover%') = 0);
  r := pg_temp.t(r, 'C4e queda escrito en el caso y en la bitácora, con el motivo',
    exists (select 1 from public.alert_messages m where m.alert_id = x.alerta and m.body like '%Pedro avisó%no puede llegar%Accidente o avería%')
    and exists (select 1 from public.site_log l where l.site_id = x.s and l.body like 'Pedro avisó%no puede llegar%'));
  r := pg_temp.t(r, 'C4f no es una falta automática: no nace ninguna alerta ni falta contra Pedro',
    (select count(*) from public.alerts a where a.site_id = x.s) = n
    and not exists (select 1 from public.shift_events e where e.site_id = x.s and e.outcome = 'fault'));
  r := pg_temp.t(r, 'C4g a Pedro ya no le sale "Va a cubrir" y el puesto se ofrece otra vez',
    pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb and pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  n := (select count(*) from public.push_outbox);
  j := pg_temp.no_llego(x.pedro, t1, 'averia');
  r := pg_temp.t(r, 'C4h repetirlo (sale de la cola sin señal) no hace nada ni vuelve a sonar', (j ->> 'already')::boolean
    and (select count(*) from public.push_outbox) = n);
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C4i se manda a otro sin confirmar nada' || coalesce(' (' || v || ')', ''), v is null
    and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan);
  r := pg_temp.t(r, 'C4j a Pedro, que ya había avisado, no se le manda "ya no vaya"', pg_temp.avisos(x.pedro, 'cover_off:%') = 0);
  -- Juan llega: ya no puede decir "no puedo llegar".
  t1 := (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid;
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, ref_id)
  select e.company_id, e.site_id, e.shift_id, e.guard_id, 'cover_arrived', 'app', now(), e.id
    from public.shift_events e where e.shift_id = t1 and e.event = 'covered';
  r := pg_temp.t(r, 'C4k quien ya llegó no puede decir "no puedo llegar": se le dice que use "Me voy"',
    pg_temp.no_llego(x.juan, t1, 'emergencia') ->> 'error' like 'Usted ya marcó su llegada%');

  -- El supervisor iba él mismo y no puede llegar: le suena al otro supervisor del sitio.
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, null);
  t1 := (pg_temp.pendientes(sup, x.s) -> 0 ->> 'shift_id')::uuid;
  j := pg_temp.no_llego(sup, t1, 'otro', 'Se me ponchó la llanta');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C4l el supervisor que iba él mismo avisa: roja otra vez y le suena al otro supervisor, con su motivo (' || j::text || ')',
    al.severity = 'red' and al.cover_state = 'tarde'
    and exists (select 1 from public.push_outbox o where o.user_id = sup2 and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
                   and o.title like '%Sahir no puede llegar: Se me ponchó la llanta%'));

  -- ===== C5: monitoreo manda a un guarda, no va él =====
  x := pg_temp.vacio(co, sup, sup2);
  j := pg_temp.opciones(mon, x.s);
  r := pg_temp.t(r, 'C5a monitoreo ve qué se puede cubrir en un sitio de su empresa y la lista de guardas',
    j ->> 'sender' = 'monitor' and jsonb_array_length(j -> 'posts') = 1);
  perform pg_temp.como(mon);
  n := jsonb_array_length(public.site_cover_candidates(x.s));
  reset role;
  perform pg_temp.como(sup);
  r := pg_temp.t(r, 'C5b es la misma lista de guardas que ve el supervisor', n = jsonb_array_length(public.site_cover_candidates(x.s)) and n >= 3);
  reset role;
  v := pg_temp.manda(mon, x.s, x.garita, null);
  r := pg_temp.t(r, 'C5c monitoreo no puede ir él mismo (' || coalesce(v, 'guardó') || ')', v like '%Monitoreo no cubre en persona%');
  v := pg_temp.manda(mon, x.s, x.garita, x.pedro);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C5d monitoreo manda a Pedro: guarda, en camino, y queda anotado quién lo mandó' || coalesce(' (' || v || ')', ''),
    v is null and al.cover_state = 'en_camino' and al.cover_by = x.pedro and al.response_name = 'Mónica Monitoreo'
    and exists (select 1 from public.shift_events e where e.site_id = x.s and e.event = 'covered' and e.covered_by = x.pedro
                   and e.actor_id = mon and e.actor_role = 'monitor'));
  perform pg_temp.como(sup);
  r := pg_temp.t(r, 'C5e el supervisor del sitio lo ve en su fila: en camino, Pedro',
    exists (select 1 from public.alerts a where a.id = x.alerta and a.cover_state = 'en_camino' and a.cover_name = 'Pedro'));
  reset role;
  v := pg_temp.manda(sup, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C5f gana el primero: al supervisor que manda después se le dice quién va', v like 'CV001|replace|Pedro ya va en camino%');
  v := pg_temp.manda(mon, x.s, x.garita, x.juan, true);
  r := pg_temp.t(r, 'C5g monitoreo puede cambiar al que mandó monitoreo' || coalesce(' (' || v || ')', ''), v is null
    and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro, true);
  r := pg_temp.t(r, 'C5h el supervisor del sitio puede cambiar al que mandó monitoreo' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.manda(mon, x.s, x.garita, x.juan, true);
  r := pg_temp.t(r, 'C5i monitoreo NO puede quitar al que mandó el supervisor, ni confirmando (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|no|Pedro ya va en camino%lo mandó Sahir%' and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.pedro);
  r := pg_temp.t(r, 'C5j y la lista se lo dice: no puede cambiarlo',
    not (pg_temp.opciones(mon, x.s) -> 'posts' -> 0 -> 'on_way' ->> 'can_replace')::boolean);
  -- Pedro no puede llegar: monitoreo ya puede mandar a otro.
  t1 := (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid;
  j := pg_temp.no_llego(x.pedro, t1, 'emergencia');
  v := pg_temp.manda(mon, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C5k si quien va avisa que no puede llegar, monitoreo manda a otro' || coalesce(' (' || v || ')', ''), v is null);
  -- A quien mandó monitoreo y no puede llegar: monitoreo se entera (ahora la alerta misma le suena: el caso sube al instante).
  t1 := (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid;
  j := pg_temp.no_llego(x.juan, t1, 'averia');
  r := pg_temp.t(r, 'C5l si no puede llegar a quien mandó monitoreo, monitoreo recibe el aviso',
    pg_temp.avisos(mon, 'cover_cant:%') + pg_temp.suena(x.alerta, mon) >= 1);
  r := pg_temp.t(r, 'C5m monitoreo de otra empresa no puede mandar ni preguntar',
    pg_temp.manda(mon2, x.s, x.garita, x.pedro) like '42501|%' and pg_temp.opciones(mon2, x.s) ->> 'error' like 'no autorizado%');
  update public.company_modules set enabled = false where company_id = co and module = 'monitoreo';
  r := pg_temp.t(r, 'C5n con el módulo de monitoreo apagado, monitoreo no manda', pg_temp.manda(mon, x.s, x.garita, x.pedro) like '42501|%');
  update public.company_modules set enabled = true where company_id = co and module = 'monitoreo';

  -- ===== C6: cubrir el TURNO que corre (no el puesto) sigue las mismas reglas =====
  x := pg_temp.vacio(co, sup, sup2);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.a, now() - interval '20 minutes', now() + interval '460 minutes') returning id into t1;
  perform private.shift_rules_tick(); perform private.start_tick();
  perform pg_temp.como(sup);
  perform public.shift_cover(t1, x.pedro, null, 'Lo mando yo', now() + interval '10 minutes');
  reset role;
  perform pg_temp.pasan(x.s, 1);  -- lo mandaron hace un minuto (en la prueba todo ocurre en el mismo instante)
  perform pg_temp.como(sup2);
  begin
    perform public.shift_cover(t1, x.juan, null, 'Lo mando yo', now() + interval '10 minutes');
    v := 'guardó';
  exception when others then
    v := sqlstate || '|' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C6a cubrir el turno con Pedro en camino, sin confirmar: rechazado (' || v || ')', v like 'CV001|Pedro ya va en camino%');
  perform pg_temp.como(sup2);
  perform public.shift_cover(t1, x.juan, null, 'Lo mando yo', now() + interval '10 minutes', true);
  reset role;
  r := pg_temp.t(r, 'C6b confirmado: va Juan, el turno queda cubierto por él y a Pedro se le avisa',
    (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan and private.shift_state(t1) ->> 'state' = 'cubierto_camino'
    and private.shift_facts(t1) ->> 'covered_by' = x.juan::text
    and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb and pg_temp.avisos(x.pedro, 'cover_off:%') >= 1
    and exists (select 1 from public.audit_log l where l.action = 'shift_cover_stood_down' and l.target_user = x.pedro and l.actor = sup2));
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'C6c la lista de turnos también dice quién va', j -> 'shifts' -> 0 -> 'on_way' ->> 'name' = 'Juan');

  -- ===== C7 a C11: tercera vuelta del revisor (PR 213). Cada una fallaba con el commit 26c64d5. =====

  -- C7: "No puedo llegar" entra cuando su hora YA venció (se accidentó sin señal): igual suena con el motivo y queda en el caso.
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  t1 := (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid;
  perform pg_temp.pasan(x.s, 70);
  perform private.cover_arrival_tick();
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C7a pasó su hora: la alerta ya está en rojo "no llegó"', al.severity = 'red' and al.cover_state = 'tarde');
  j := pg_temp.no_llego(x.pedro, t1, 'averia', 'choqué');
  r := pg_temp.t(r, 'C7b el aviso que entra tarde suena con el motivo a los supervisores del sitio (' || j::text || ')',
    (j ->> 'ok')::boolean and j ->> 'already' is null
    and exists (select 1 from public.push_outbox o where o.user_id = sup2 and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
                   and o.title like '%Pedro no puede llegar: Accidente o avería%'));
  r := pg_temp.t(r, 'C7c y el motivo queda en el caso, no solo en la bitácora',
    exists (select 1 from public.alert_messages m where m.alert_id = x.alerta and m.body like '%Pedro avisó%no puede llegar%choqué%')
    and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb);

  -- C8: puesto de DOS guardas, vacío (R6): se manda a los dos sin quitar a nadie; con el cupo lleno, el tercero pide confirmar.
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  r := pg_temp.t(r, 'C8a con un lugar libre, la lista no pide cambiar a nadie', v is null
    and pg_temp.opciones(sup2, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  perform pg_temp.pasan(x.s, 1);
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C8b puesto de dos: mandar al segundo no quita al primero' || coalesce(' (' || v || ')', ''), v is null
    and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1 and jsonb_array_length(pg_temp.pendientes(x.juan, x.s)) = 1
    and pg_temp.avisos(x.pedro, 'cover_off:%') = 0 and (select count(*) from private.post_on_way(x.s, x.garita)) = 2);
  perform pg_temp.pasan(x.s, 1);
  v := pg_temp.manda(sup, x.s, x.garita, null);
  r := pg_temp.t(r, 'C8c cupo lleno: el tercero no entra sin confirmar y se le dice quién va (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|replace|Juan ya va en camino%' and (select count(*) from private.post_on_way(x.s, x.garita)) = 2);
  v := pg_temp.manda(sup, x.s, x.garita, null, true);
  r := pg_temp.t(r, 'C8d confirmado: sale el último que mandaron y el otro sigue' || coalesce(' (' || v || ')', ''), v is null
    and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1 and pg_temp.pendientes(x.juan, x.s) = '[]'::jsonb
    and pg_temp.avisos(x.juan, 'cover_off:%') = 1 and pg_temp.avisos(x.pedro, 'cover_off:%') = 0
    and (select count(*) from private.post_on_way(x.s, x.garita)) = 2);

  -- C9: tarjeta de relevo, dos personas tocan "Voy a cubrir yo": a la segunda se le dice quién va; confirmando, la reemplaza.
  x := pg_temp.vacio(co, sup, sup2);
  perform pg_temp.como(adm);
  perform public.relief_decide(x.garita, 'supervisor', 'voy yo');
  reset role;
  perform pg_temp.pasan(x.s, 1);
  perform pg_temp.como(sup2);
  begin
    perform public.relief_decide(x.garita, 'supervisor', 'voy yo');
    v := 'guardó';
  exception when others then
    v := sqlstate || '|' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C9a relevo: al segundo que toca "Voy a cubrir yo" se le dice quién va (' || v || ')',
    v like 'CV001|Admin Camino ya va en camino%' and (select o.user_id from private.post_on_way(x.s, x.garita) o) = adm);
  r := pg_temp.t(r, 'C9b y la bitácora no dice que el segundo va a cubrir',
    not exists (select 1 from public.site_log l where l.site_id = x.s and l.body like '%Segundo Supervisor va a cubrir el puesto%'));
  perform pg_temp.como(sup2);
  begin
    perform public.relief_decide(x.garita, 'supervisor', 'voy yo', true);
    v := 'guardó';
  exception when others then
    v := sqlstate || '|' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C9c confirmando, la segunda persona reemplaza a la primera y a esta se le avisa (' || v || ')',
    v = 'guardó' and (select o.user_id from private.post_on_way(x.s, x.garita) o) = sup2 and pg_temp.avisos(adm, 'cover_off:%') = 1
    and (select array_agg(c.covering_id) from public.shift_coverages c where c.post_id = x.garita and c.kind = 'supervisor' and c.ended_at is null) = array[sup2]);

  -- C10: un "No puedo llegar" guardado sin señal entra después de que lo cambiaron y lo VOLVIERON a mandar: no tumba el envío nuevo.
  x := pg_temp.vacio(co, sup, sup2);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.a, now() - interval '20 minutes', now() + interval '460 minutes') returning id into t1;
  perform private.shift_rules_tick(); perform private.start_tick();
  perform pg_temp.como(sup); perform public.shift_cover(t1, x.pedro, null, 'Lo mando yo', now() + interval '10 minutes'); reset role;
  perform pg_temp.pasan(x.s, 30);
  perform pg_temp.como(sup); perform public.shift_cover(t1, x.juan, null, 'Lo mando yo', now() + interval '10 minutes', true); reset role;
  perform pg_temp.pasan(x.s, 5);
  perform pg_temp.como(sup); perform public.shift_cover(t1, x.pedro, null, 'Lo mando yo', now() + interval '10 minutes', true); reset role;
  perform pg_temp.pasan(x.s, 1);
  perform pg_temp.como(x.pedro);
  j := public.cover_cant_arrive(t1, 'averia', null, now() - interval '20 minutes');
  reset role;
  r := pg_temp.t(r, 'C10a el aviso de hace 20 min era del envío anterior: no tumba el de ahora (' || j::text || ')',
    (j ->> 'already')::boolean and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.pedro);
  perform pg_temp.como(x.pedro);
  -- (la hora real de este instante: en una sola petición now() se queda en el inicio, antes del último envío)
  j := public.cover_cant_arrive(t1, 'averia', null, clock_timestamp());
  reset role;
  r := pg_temp.t(r, 'C10b uno de ahora sí cuenta (' || j::text || ')',
    j ->> 'already' is null and not exists (select 1 from private.post_on_way(x.s, x.garita)));

  -- ══════════ 4.ª vuelta del revisor: un turno, una cobertura; la alerta se calcula de quienes van en camino ══════════

  -- C12: puesto de DOS guardas, por el mismo TURNO. Un turno admite una cobertura: mandar a otro por ese turno es un
  -- cambio (antes el segundo quitaba al primero callado, sin confirmar y sin "Ya no vaya").
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo B', 20, 460);
  v := pg_temp.manda_turno(sup, t1, x.pedro);
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.opciones(sup2, x.s);
  r := pg_temp.t(r, 'C12a la lista dice que por ese turno va Pedro y que al puesto todavía le cabe otro', v is null
    and (select e -> 'on_way' ->> 'name' from jsonb_array_elements(j -> 'shifts') e where e ->> 'shift_id' = t1::text) = 'Pedro'
    and j -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  v := pg_temp.manda_turno(sup2, t1, x.juan);
  r := pg_temp.t(r, 'C12b por el mismo turno, sin confirmar, no entra: se le dice quién va (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|replace|Pedro ya va en camino%' and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1
    and pg_temp.avisos(x.pedro, 'cover_off:%') = 0 and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Pedro');
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C12c por el PUESTO sí entra el segundo: van los dos y a Pedro nadie lo quita' || coalesce(' (' || v || ')', ''), v is null
    and (select count(*) from private.post_on_way(x.s, x.garita)) = 2 and pg_temp.avisos(x.pedro, 'cover_off:%') = 0
    and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1 and jsonb_array_length(pg_temp.pendientes(x.juan, x.s)) = 1);
  perform pg_temp.pasan(x.s, 1);
  v := pg_temp.manda_turno(sup2, t1, null, true);
  r := pg_temp.t(r, 'C12d confirmado por el turno: sale Pedro CON su aviso y Juan sigue' || coalesce(' (' || v || ')', ''), v is null
    and pg_temp.avisos(x.pedro, 'cover_off:%') = 1 and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb
    and pg_temp.avisos(x.juan, 'cover_off:%') = 0
    and (select string_agg(o.name, ',' order by o.name) from private.post_on_way(x.s, x.garita) o) = 'Juan,Segundo Supervisor');

  -- C13: puesto de DOS guardas, por la TARJETA DE RELEVO: el segundo que toca "Voy a cubrir yo" va también (cabe);
  -- el tercero ya no entra sin confirmar.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  n := pg_temp.avisos(adm, 'cover_off:%');
  v := pg_temp.tarjeta(adm, x.garita);
  perform pg_temp.pasan(x.s, 1);
  r := pg_temp.t(r, 'C13a tarjeta de relevo: va el primero' || coalesce(' (' || v || ')', ''), v is null
    and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Admin Camino');
  v := pg_temp.tarjeta(sup2, x.garita);
  perform pg_temp.pasan(x.s, 1);
  r := pg_temp.t(r, 'C13b puesto de dos: el segundo va también y al primero nadie lo quita' || coalesce(' (' || v || ')', ''), v is null
    and (select count(*) from private.post_on_way(x.s, x.garita)) = 2 and pg_temp.avisos(adm, 'cover_off:%') = n
    and (select array_agg(c.covering_id) from public.shift_coverages c where c.post_id = x.garita and c.ended_at is null) = array[adm]);
  select o.event_id into t2 from private.post_on_way(x.s, x.garita) o where o.user_id = sup2;
  v := pg_temp.tarjeta(sup, x.garita);
  r := pg_temp.t(r, 'C13c cupo lleno: al tercero se le dice quién va (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|%ya va en camino%' and (select count(*) from private.post_on_way(x.s, x.garita)) = 2);
  v := pg_temp.tarjeta(sup, x.garita, true);
  r := pg_temp.t(r, 'C13d confirmando, sale el último que mandaron (con su aviso) y el primero sigue' || coalesce(' (' || v || ')', ''), v is null
    and pg_temp.avisos(sup2, 'cover_off:' || t2::text) = 1 and pg_temp.avisos(adm, 'cover_off:%') = n
    and (select string_agg(o.name, ',' order by o.name) from private.post_on_way(x.s, x.garita) o) = 'Admin Camino,Sahir');

  -- C14: el guarda que ya terminó y se quedó esperando relevo NO ocupa el lugar de los relevos que faltan: en un
  -- puesto de dos al que le faltan los dos relevos, se puede mandar a dos.
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  update public.guard_presence set last_beat_at = now(), happened_at = now() where guard_id = x.a and site_id = x.s;
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  perform pg_temp.pasan(x.s, 1);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup2, x.s, x.garita, x.juan), '');
  r := pg_temp.t(r, 'C14 el guarda que se quedó esperando relevo no ocupa cupo: se manda a los dos' || coalesce(' (' || nullif(v, '') || ')', ''),
    v = '' and (select bool_or(g.counts) from private.post_guards(x.garita) g where g.guard_id = x.a)
    and (select count(*) from private.post_on_way(x.s, x.garita)) = 2 and pg_temp.avisos(x.pedro, 'cover_off:%') = 0);

  -- C15: se cambia a quien iba cuando el turno que cubría está por terminar. La lista dice antes de guardar hasta
  -- cuándo cubre; al terminar ese turno sin que nadie llegara, la alerta NO se queda amarilla "en camino": vuelve a
  -- rojo, suena, y a quien iba se le avisa que su ida ya no cuenta.
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo B', 400, 3);
  v := pg_temp.manda_turno(sup, t1, x.pedro);
  perform pg_temp.pasan(x.s, 70); perform pg_temp.relojes();
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'C15a Pedro no llegó a su hora: la lista dice que mandar a otro cubre hasta el fin de ese turno',
    v is null and (j -> 'posts' -> 0 ->> 'covers_until')::timestamptz = (select ends_at from public.shifts where id = t1));
  v := pg_temp.manda(sup, x.s, x.garita, x.juan);
  al := pg_temp.roja(x.s);
  r := pg_temp.t(r, 'C15b se manda a Juan: la alerta queda amarilla con Juan en camino' || coalesce(' (' || v || ')', ''), v is null
    and al.severity = 'yellow' and al.cover_state = 'en_camino' and al.cover_name = 'Juan');
  n := pg_temp.suena(al.id, sup2);
  perform pg_temp.adelanta(x.s, 5); perform pg_temp.relojes();
  al := pg_temp.roja(x.s);
  r := pg_temp.t(r, 'C15c el turno terminó y Juan no llegó: la alerta vuelve a rojo y suena (' || al.severity || ' ' || coalesce(al.cover_state, '-') || ')',
    al.severity = 'red' and al.cover_state = 'tarde' and pg_temp.suena(al.id, sup2) = n + 1
    and al.case_state = 'escalated' and pg_temp.suena(al.id, adm) > 0 and pg_temp.suena(al.id, mon) > 0
    and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.body like 'Vuelve a rojo: ya nadie va en camino%'));
  r := pg_temp.t(r, 'C15d a Juan se le avisa que su ida ya no cuenta, una sola vez', pg_temp.avisos(x.juan, 'cover_lapsed:%') = 1);
  perform pg_temp.relojes();
  r := pg_temp.t(r, 'C15e el reloj no la vuelve a sonar cada minuto por lo mismo', pg_temp.suena(al.id, sup2) = n + 1
    and pg_temp.avisos(x.juan, 'cover_lapsed:%') = 1);
  r := pg_temp.t(r, 'C15f y el puesto se ofrece otra vez sin nadie en camino',
    pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb and pg_temp.opciones(sup, x.s) -> 'posts' -> 0 ->> 'covers_until' is null);

  -- C16: cambio de quien iba por el PUESTO pidiendo otra hora "hasta": el turno de cobertura se alarga hasta ahí.
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  perform pg_temp.pasan(x.s, 1);
  perform pg_temp.como(sup);
  t1 := public.site_cover_open(p_site => x.s, p_covered_by => x.juan, p_until => now() + interval '7 hours', p_note => 'Va Juan',
                               p_eta => now() + interval '10 minutes', p_post => x.garita, p_replace => true);
  reset role;
  r := pg_temp.t(r, 'C16 al cambiar a quien iba por el puesto vale la hora "hasta" que se pidió',
    (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan
    and (select t.ends_at from public.shifts t where t.id = t1) > now() + interval '6 hours 59 minutes');

  -- C17: van DOS (puesto de dos) y uno avisa "No puedo llegar". Antes, si no era el anotado en la alerta, no sonaba ni
  -- quedaba en el caso. Ahora suena y queda escrito; la alerta sigue amarilla con el que sigue en camino.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  v := pg_temp.manda(sup, x.s, x.garita, null);
  perform pg_temp.pasan(x.s, 1);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup2, x.s, x.garita, x.juan), '');
  perform pg_temp.pasan(x.s, 1);
  n := pg_temp.suena(x.alerta, sup2);
  j := pg_temp.no_llego(sup, (pg_temp.pendientes(sup, x.s) -> 0 ->> 'shift_id')::uuid, 'averia', 'choqué');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C17a van dos y avisa el que NO está anotado en la alerta: suena y queda en el caso (' || j::text || ')',
    v = '' and j ->> 'error' is null and pg_temp.suena(x.alerta, sup2) = n + 1
    -- (24 dic) Juan sigue yendo a tiempo: hay un compromiso vigente, así que no sube a monitoreo ni al administrador.
    -- Pero la caída de Sahir sí queda contada: si Juan tampoco llega, es la segunda (C17c)
    and pg_temp.suena(x.alerta, adm) = 0 and pg_temp.suena(x.alerta, mon) = 0
    and (select a.case_state = 'open' and a.monitor_at is null and a.hold_fails = 1 from public.alerts a where a.id = x.alerta)
    and exists (select 1 from public.alert_messages m where m.alert_id = x.alerta and m.body like '%Sahir avisó%no puede llegar%choqué%Sigue en camino Juan%'));
  r := pg_temp.t(r, 'C17b [C238] la alerta sigue amarilla con quien sigue en camino (' || al.severity || ' ' || al.cover_state || ' ' || al.cover_name || ')',
    al.severity = 'yellow' and al.cover_state = 'en_camino' and al.cover_name = 'Juan'
    and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Juan');
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.no_llego(x.juan, (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid, 'emergencia');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C17c avisa también el otro: ya no va nadie, vuelve a rojo y suena (' || al.severity || ' ' || al.cover_state || ')',
    al.severity = 'red' and al.cover_state = 'tarde' and pg_temp.suena(x.alerta, sup2) = n + 2
    and pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  r := pg_temp.t(r, 'C17e [C240] la nota con el motivo queda a nombre de quien avisó, que es lo que la muestra como mensaje nuevo',
    (select count(*) from public.alert_messages m where m.alert_id = x.alerta and m.author_id = x.juan and m.author_role = 'guard'
        and m.body like 'Vuelve a rojo%no puede llegar%') = 1);
  r := pg_temp.t(r, 'C17d [C239] es la segunda caída de la misma alerta: le suena al administrador de una vez (caídas: ' || al.hold_fails || ')',
    al.hold_fails = 2 and al.case_state = 'escalated' and pg_temp.suena(x.alerta, adm) = 1);

  -- C18: van dos, el anotado en la alerta es el que avisa: la alerta pasa a mostrar al que sigue en camino.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  perform pg_temp.pasan(x.s, 1);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup2, x.s, x.garita, x.juan), '');
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.no_llego(x.juan, (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid, 'averia');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C18 avisa el anotado y queda otro en camino: la alerta sigue amarilla y muestra al que va (' || al.severity || ' ' || al.cover_name || ')',
    v = '' and al.severity = 'yellow' and al.cover_state = 'en_camino' and al.cover_name = 'Pedro'
    and al.cover_event = (select o.event_id from private.post_on_way(x.s, x.garita) o));

  -- C19: van dos, uno YA NO LLEGÓ a su hora (tiene su caso "Dijo que cubría y no ha llegado") y avisa tarde: el motivo
  -- queda en su caso y en el del puesto, y suena.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  perform pg_temp.pasan(x.s, 70);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup2, x.s, x.garita, x.juan), '');
  perform pg_temp.relojes();
  n := pg_temp.suena(x.alerta, sup2);
  j := pg_temp.no_llego(x.pedro, (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid, 'averia', 'choqué');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C19a quien ya iba tarde avisa: queda en su caso y en el del puesto, y suena (' || j::text || ')',
    v = '' and j ->> 'error' is null and pg_temp.suena(x.alerta, sup2) = n + 1
    and exists (select 1 from public.alerts a join public.alert_messages m on m.alert_id = a.id
                 where a.site_id = x.s and a.title = 'Dijo que cubría y no ha llegado' and m.body like '%Pedro avisó%no puede llegar%')
    and exists (select 1 from public.alert_messages m where m.alert_id = x.alerta and m.body like '%Pedro avisó%no puede llegar%Sigue en camino Juan%'));
  r := pg_temp.t(r, 'C19b y la alerta del puesto sigue con Juan en camino', al.severity = 'yellow' and al.cover_state = 'en_camino' and al.cover_name = 'Juan');

  -- C20: quien iba avisa "No puedo llegar" y EN EL MISMO INSTANTE se manda a otro por ese turno. La cobertura nueva
  -- se anota después del aviso (la hora se toma al guardar, no al empezar la petición): antes nacía anulada y la
  -- alerta quedaba amarilla "en camino: Juan" sin nadie yendo. Aquí todo corre en una sola petición, que es el caso límite.
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo B', 20, 460);
  v := pg_temp.manda_turno(sup, t1, x.pedro);
  j := pg_temp.no_llego(x.pedro, t1, 'averia');
  v := coalesce(v, '') || coalesce(pg_temp.manda_turno(sup, t1, x.juan), '');
  al := pg_temp.roja(x.s);
  r := pg_temp.t(r, 'C20 mandar a otro justo después de un "No puedo llegar": el envío cuenta' || coalesce(' (' || nullif(v, '') || ')', ''),
    v = '' and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Juan'
    and al.cover_state = 'en_camino' and al.cover_name = 'Juan' and jsonb_array_length(pg_temp.pendientes(x.juan, x.s)) = 1);

  -- C21: cancelan el turno que alguien iba a cubrir: la alerta no se queda "en camino", vuelve a rojo y se le avisa.
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo B', 20, 460);
  v := pg_temp.manda_turno(sup, t1, x.pedro);
  update public.shifts set cancelled = true where id = t1;
  perform pg_temp.relojes();
  al := pg_temp.roja(x.s);
  r := pg_temp.t(r, 'C21 cancelan el turno que Pedro iba a cubrir: vuelve a rojo y a Pedro se le avisa (' || al.severity || ' ' || coalesce(al.cover_state, '-') || ')',
    v is null and al.severity = 'red' and al.cover_state = 'tarde' and pg_temp.avisos(x.pedro, 'cover_lapsed:%') = 1);

  -- C22: la regla general, sobre todo lo que dejó esta prueba: ninguna alerta dice "en camino" sin alguien yendo a tiempo.
  perform pg_temp.relojes();
  select count(*) into n from public.alerts a
   where a.company_id = co and a.cover_state = 'en_camino' and a.resolved_at is null and a.case_state <> 'closed'
     and not exists (select 1 from private.post_on_way(a.site_id, a.post_id) o where not o.late);
  r := pg_temp.t(r, 'C22 ninguna alerta queda "en camino" sin alguien yendo a tiempo (' || n || ')', n = 0);

  -- C23 (Isaac, 23 dic): "No puedo llegar" suena de inmediato y a la vez a los supervisores del sitio, a monitoreo y a
  -- la administración, y el caso pasa al administrador ahí mismo. Antes se quedaba con los supervisores para siempre.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  perform pg_temp.pasan(x.s, 1);
  select * into al from public.alerts where id = x.alerta;
  n := pg_temp.suena(x.alerta, adm) + pg_temp.suena(x.alerta, mon) + pg_temp.suena(x.alerta, sup2);
  r := pg_temp.t(r, 'C23a con Pedro en camino el caso sigue con los supervisores (' || al.case_state || ')', v is null and al.case_state = 'open');
  j := pg_temp.no_llego(x.pedro, (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid, 'averia');
  select * into al from public.alerts where id = x.alerta;
  -- (Isaac, 24 dic) La primera vez que un compromiso se cae suena a los supervisores del sitio y a monitoreo; al
  -- administrador, solo si nadie se compromete en el tiempo de monitoreo. La segunda vez en la misma alerta, de una vez.
  r := pg_temp.t(r, 'C23b [C237] "No puedo llegar": suena al instante al supervisor y a monitoreo, todavía no a la administración',
    pg_temp.suena(x.alerta, adm) + pg_temp.suena(x.alerta, mon) + pg_temp.suena(x.alerta, sup2) = n + 2
    and pg_temp.suena(x.alerta, adm) = 0
    and pg_temp.suena(x.alerta, sup3) = 0 and pg_temp.suena(x.alerta, mon2) = 0);
  r := pg_temp.t(r, 'C23c el caso pasa a monitoreo, con el motivo y el tiempo que queda escritos en el caso (' || al.case_state || ')',
    al.case_state = 'open' and al.monitor_at is not null and al.hold_fails = 1 and al.severity = 'red'
    and exists (select 1 from public.alert_messages m where m.alert_id = x.alerta
                 and m.body like 'Vuelve a rojo: Pedro avisó%no puede llegar%Si nadie se compromete en 10 minutos, pasa al administrador.'));
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.no_llego(x.juan, (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid, 'averia');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C23d segunda vez en la misma alerta (Juan tampoco puede): pasa al administrador de una vez y le suena (' || al.case_state || ')',
    v is null and al.case_state = 'escalated' and al.hold_fails = 2 and pg_temp.suena(x.alerta, adm) = 1
    and exists (select 1 from public.alert_case_events e where e.alert_id = x.alerta and e.kind = 'auto_escalated'
                 and e.note like '%Juan avisó%no puede llegar%Es la segunda vez%'));
  -- Regla general: ninguna roja de "ya no va nadie" se queda sin subir.
  perform pg_temp.relojes();
  select count(*) into n from public.alerts a
   where a.company_id = co and a.cover_state = 'tarde' and a.resolved_at is null and a.case_state = 'open'
     and (a.monitor_at is null or a.hold_fails >= 2) and not private.alert_cause_over(a);
  r := pg_temp.t(r, 'C24 ninguna roja de "ya no va nadie" se queda solo con los supervisores (' || n || ')', n = 0);

  -- C25 (R19, 5.ª vuelta): el turno que Pedro iba a cubrir termina y a esa hora el puesto ya no pide guarda (cerró). No hay
  -- a quién mandar: la alerta deja de decir "en camino", no vuelve a rojo, no suena a nadie y queda la nota en el caso.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C25', 60, 5);
  v := pg_temp.manda_turno(sup, t1, x.pedro);
  update public.site_posts set cover_from = ((now() + interval '3 hours') at time zone private.photo_tz())::time,
                               cover_to = ((now() + interval '4 hours') at time zone private.photo_tz())::time where id = x.garita;
  perform pg_temp.adelanta(x.s, 6);
  select * into al from public.alerts a where a.site_id = x.s and a.cover_by = x.pedro and a.resolved_at is null;
  n := pg_temp.suena(al.id, adm) + pg_temp.suena(al.id, mon) + pg_temp.suena(al.id, sup) + pg_temp.suena(al.id, sup2);
  perform pg_temp.relojes();
  r := pg_temp.t(r, 'C25a el puesto ya no pide guarda a esa hora', v is null and al.id is not null and not private.post_needs_guard(x.garita));
  select * into al from public.alerts a where a.id = al.id;
  r := pg_temp.t(r, 'C25b la alerta deja de decir "en camino" y no vuelve a rojo ni sube (' || coalesce(al.severity, '?') || ' ' || coalesce(al.cover_state, '-') || ' ' || coalesce(al.case_state, '?') || ')',
    al.cover_state is null and al.severity <> 'red' and al.case_state = 'open');
  r := pg_temp.t(r, 'C25c no le suena a nadie',
    pg_temp.suena(al.id, adm) + pg_temp.suena(al.id, mon) + pg_temp.suena(al.id, sup) + pg_temp.suena(al.id, sup2) = n);
  r := pg_temp.t(r, 'C25d y queda escrito en el caso por qué',
    exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.body like '%ya no pide guarda%'));

  -- C26 (R19, 5.ª vuelta): Guarda A sigue en el puesto esperando a su relevo. Pedro iba a relevarlo y avisa "No puedo
  -- llegar". Suena a todos, pero NO dice "el puesto sigue sin guarda": dice que A sigue ahí y que falta su relevo.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  -- El sitio empieza limpio y el teléfono de A sí reporta: A está ahí.
  delete from public.alert_messages m using public.alerts a where a.id = m.alert_id and a.site_id = x.s;
  delete from public.alert_case_events m using public.alerts a where a.id = m.alert_id and a.site_id = x.s;
  delete from public.alerts where site_id = x.s;
  update public.guard_presence set last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null where guard_id = x.a;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C26', 35, 300);
  perform private.relief_tick(); perform private.shift_rules_tick();
  select * into al from public.alerts a where a.site_id = x.s and a.source in ('relief', 'late_start') and a.resolved_at is null
     and a.title like 'El relevo no llegó%sigue en el puesto%' limit 1;
  v := pg_temp.manda_turno(sup, t1, x.pedro);
  r := pg_temp.t(r, 'C26a hay una alerta "El relevo no llegó: Guarda A sigue en el puesto" y Pedro va a relevarlo',
    al.id is not null and v is null and exists (select 1 from private.post_guards(x.garita) g where g.counts and g.guard_id = x.a));
  create temp table c26 on commit drop as select o.id from public.push_outbox o;
  j := pg_temp.no_llego(x.pedro, t1, 'averia');
  select * into al from public.alerts a where a.id = al.id;
  r := pg_temp.t(r, 'C26b "No puedo llegar" suena a supervisores y monitoreo; a la administración todavía no (' || coalesce(al.severity, '?') || ' ' || coalesce(al.case_state, '?') || ')',
    al.severity = 'red' and al.case_state = 'open' and al.monitor_at is not null
    and (select string_agg(distinct p.full_name, ',' order by p.full_name) from public.push_outbox o join public.profiles p on p.id = o.user_id
          where o.id not in (select id from c26) and o.user_id in (sup, sup2, mon, adm) and o.title like '%Pedro no puede llegar%')
        = (select string_agg(p.full_name, ',' order by p.full_name) from public.profiles p where p.id in (sup, sup2, mon)));
  r := pg_temp.t(r, 'C26c el aviso y el caso dicen que Guarda A sigue en el puesto, no "sin guarda"',
    not exists (select 1 from public.push_outbox o where o.id not in (select id from c26) and o.body ilike '%sin guarda%')
    and exists (select 1 from public.push_outbox o where o.id not in (select id from c26)
                   and o.body like '% · Guarda A sigue en el puesto y su relevo no ha llegado. Mande a otra persona.')
    and exists (select 1 from public.alert_messages m where m.alert_id = al.id
                   and m.body like 'Vuelve a rojo:%. Guarda A sigue en el puesto y su relevo no ha llegado. Mande a otra persona.%')
    and not exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.body like 'Vuelve a rojo:%sin guarda%'));

  -- C27 (6.ª vuelta, punto 3): lo que se dice del puesto cuando deja de ir quien iba, palabra por palabra, con cupo 1, 2
  -- y 3 y con el guarda anterior ausente, presente pasado de su hora, y presente EN SU PROPIO TURNO. Antes, con que
  -- hubiera alguien decía "sigue en el puesto y su relevo no ha llegado": en un puesto de dos, del guarda que está en su
  -- turno decía que esperaba un relevo que no existe.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  r := pg_temp.t(r, 'C27a sin puesto conocido: "' || private.cover_gap_text(null) || '"',
    private.cover_gap_text(null) = 'Falta quien cubra el puesto. Mande a otra persona.');
  ok := true; v := '';
  for n in 1..3 loop
    update public.site_posts set guards_on_duty = n, guards_required = n where id = x.garita;
    ok := ok and private.cover_gap_text(x.garita) = 'El puesto sigue sin guarda. Mande a otra persona.';
    v := v || ' · cupo ' || n || ': ' || private.cover_gap_text(x.garita);
  end loop;
  r := pg_temp.t(r, 'C27b el anterior se fue, cupo 1, 2 y 3' || v, ok);
  -- El anterior sigue ahí pasado de su hora (su teléfono reporta desde el sitio).
  update public.guard_presence set last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null where guard_id = x.a;
  ok := true; v := '';
  for n in 1..3 loop
    update public.site_posts set guards_on_duty = n, guards_required = n where id = x.garita;
    ok := ok and private.cover_gap_text(x.garita) = 'Guarda A sigue en el puesto y su relevo no ha llegado. Mande a otra persona.';
    v := v || ' · cupo ' || n || ': ' || private.cover_gap_text(x.garita);
  end loop;
  r := pg_temp.t(r, 'C27c el anterior sigue ahí pasado de su hora, cupo 1, 2 y 3' || v, ok);
  -- Con cupo 2, además hay otro guarda en su propio turno: se dice de cada uno lo suyo.
  c := gen_random_uuid();
  perform pg_temp.persona(c, co, 'guard', 'Guarda C');
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, c, now() - interval '100 minutes', now() + interval '300 minutes');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, x.s, x.garita, 'reception', c, now() - interval '95 minutes', now() - interval '95 minutes');
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site)
  values (c, x.s, co, now(), now(), true);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  r := pg_temp.t(r, 'C27d cupo 2, uno pasado de su hora y otro en su turno: "' || private.cover_gap_text(x.garita) || '"',
    private.cover_gap_text(x.garita) = 'Guarda A sigue en el puesto y su relevo no ha llegado; Guarda C está en su turno. Mande a otra persona.');
  -- El anterior está EN SU PROPIO TURNO (le quedan 5 horas).
  x := pg_temp.vacio(co, sup, sup2);
  update public.shifts set ends_at = now() + interval '300 minutes' where guard_id = x.a and site_id = x.s;
  update public.guard_presence set last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null where guard_id = x.a;
  r := pg_temp.t(r, 'C27e cupo 1, el guarda está en su turno: "' || private.cover_gap_text(x.garita) || '"',
    private.cover_gap_text(x.garita) = 'Guarda A está en el puesto. Revise el caso antes de mandar a otra persona.');
  update public.site_posts set guards_on_duty = 3, guards_required = 3 where id = x.garita;
  r := pg_temp.t(r, 'C27f cupo 3, uno en su turno: "' || private.cover_gap_text(x.garita) || '"',
    private.cover_gap_text(x.garita) = 'Guarda A está en el puesto y faltan 2 guardas. Mande a otra persona.');
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  r := pg_temp.t(r, 'C27g cupo 2, uno en su turno: "' || private.cover_gap_text(x.garita) || '"',
    private.cover_gap_text(x.garita) = 'Guarda A está en el puesto y falta otro guarda. Mande a otra persona.');
  -- Y de punta a punta (caso 3 del revisor): puesto de dos, A en su turno, el segundo no llegó, Pedro iba y avisa que no puede.
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C27', 35, 300);
  perform private.relief_tick(); perform private.post_short_tick();
  v := pg_temp.manda_turno(sup, t1, x.pedro);
  create temp table c27 on commit drop as select o.id from public.push_outbox o;
  j := pg_temp.no_llego(x.pedro, t1, 'averia');
  select count(distinct o.user_id), min(o.body) into n, v from (select 1) z
    left join public.push_outbox o on o.id not in (select id from c27) and o.user_id in (sup, sup2, mon, adm) and o.title like '%Pedro no puede llegar%';
  r := pg_temp.t(r, 'C27h puesto de dos, "No puedo llegar": a supervisores y monitoreo les dice que A está y falta otro ("' || coalesce(v, '-') || '")',
    (j ->> 'ok')::boolean and n = 3 and v like '% · Guarda A está en el puesto y falta otro guarda. Mande a otra persona.'
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from c27) and (o.body like '%relevo no ha llegado%' or o.body ilike '%sin guarda%'))
    and exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id where a.site_id = x.s
                   and m.body like 'Vuelve a rojo:%. Guarda A está en el puesto y falta otro guarda. Mande a otra persona.%'));

  -- C28 (6.ª vuelta, punto 2): el reloj de cada minuto. Un fallo en UN sitio no puede callar a los demás, en ningún sentido.
  perform pg_temp.limpia(co);
  create temp table c28_malo (site_id uuid) on commit drop;
  create function pg_temp.c28_falla() returns trigger language plpgsql as $f$
  begin
    if exists (select 1 from c28_malo z where z.site_id = new.site_id) then raise exception 'fallo provocado en la prueba'; end if;
    return new;
  end $f$;
  create trigger c28_falla before insert on public.alert_messages for each row execute function pg_temp.c28_falla();
  -- a) Falla el repaso ("poner al día") de y1; en y2 y y3 quien iba no llegó a su hora.
  y1 := pg_temp.vacio(co, sup, sup2); v := pg_temp.manda(sup, y1.s, y1.garita, y1.pedro);
  y2 := pg_temp.vacio(co, sup, sup2); v := coalesce(v, '') || coalesce(pg_temp.manda(sup, y2.s, y2.garita, y2.pedro), '');
  y3 := pg_temp.vacio(co, sup, sup2); v := v || coalesce(pg_temp.manda(sup, y3.s, y3.garita, y3.pedro), '');
  update public.shifts sh set cancelled = true from private.post_on_way(y1.s, y1.garita) o where sh.id = o.shift_id;
  perform pg_temp.pasan(y2.s, 120); perform pg_temp.pasan(y3.s, 120);
  insert into c28_malo values (y1.s);
  n := (select count(*) from public.app_errors e where e.area = 'cover_alert_tick');
  perform private.cover_arrival_tick();
  r := pg_temp.t(r, 'C28a falla el repaso de un sitio: en los otros dos sale igual la roja "no ha llegado" y sube a monitoreo',
    v = '' and (select count(*) from public.alerts a where a.site_id in (y2.s, y3.s) and a.source in ('relief', 'late_start')
                   and a.severity = 'red' and a.cover_state = 'tarde' and a.case_state = 'open' and a.monitor_at is not null) = 2);
  r := pg_temp.t(r, 'C28b el sitio que falló queda como estaba (nada a medias) y el fallo queda anotado con su sitio',
    (select a.cover_state = 'en_camino' and a.severity = 'yellow' from public.alerts a where a.id = y1.alerta)
    and (select count(*) from public.app_errors e where e.area = 'cover_alert_tick' and e.message like 'sitio ' || y1.s || ':%fallo provocado%') = 1
    and (select count(*) from public.app_errors e where e.area = 'cover_alert_tick') = n + 1);
  -- Corregido el fallo, el minuto siguiente lo alcanza.
  delete from c28_malo;
  perform private.cover_arrival_tick();
  r := pg_temp.t(r, 'C28c corregido el fallo, el minuto siguiente pone al día ese sitio (vuelve a rojo)',
    (select a.cover_state = 'tarde' and a.severity = 'red' and a.case_state = 'open' and a.monitor_at is not null from public.alerts a where a.id = y1.alerta));
  -- b) Al revés: falla "no ha llegado" de y2; y3 suena igual y el repaso de y1 también corre.
  perform pg_temp.limpia(co);
  y1 := pg_temp.vacio(co, sup, sup2); v := pg_temp.manda(sup, y1.s, y1.garita, y1.pedro);
  y2 := pg_temp.vacio(co, sup, sup2); v := coalesce(v, '') || coalesce(pg_temp.manda(sup, y2.s, y2.garita, y2.pedro), '');
  y3 := pg_temp.vacio(co, sup, sup2); v := v || coalesce(pg_temp.manda(sup, y3.s, y3.garita, y3.pedro), '');
  update public.shifts sh set cancelled = true from private.post_on_way(y1.s, y1.garita) o where sh.id = o.shift_id;
  perform pg_temp.pasan(y2.s, 120); perform pg_temp.pasan(y3.s, 120);
  insert into c28_malo values (y2.s);
  n := (select count(*) from public.app_errors e where e.area = 'cover_arrival_tick');
  perform private.cover_arrival_tick();
  r := pg_temp.t(r, 'C28d [C244] falla "no ha llegado" de un sitio: el otro suena igual y el repaso del tercero también corre',
    v = '' and (select a.cover_state = 'tarde' and a.severity = 'red' and a.case_state = 'open' and a.monitor_at is not null from public.alerts a where a.id = y3.alerta)
    and (select a.cover_state = 'tarde' and a.severity = 'red' and a.case_state = 'open' and a.monitor_at is not null from public.alerts a where a.id = y1.alerta));
  r := pg_temp.t(r, 'C28e el que falló queda como estaba y anotado con su sitio',
    (select a.cover_state = 'en_camino' and a.severity = 'yellow' and a.case_state = 'open' from public.alerts a where a.id = y2.alerta)
    and (select count(*) from public.app_errors e where e.area = 'cover_arrival_tick' and e.message like 'sitio ' || y2.s || ':%fallo provocado%') = 1
    and (select count(*) from public.app_errors e where e.area = 'cover_arrival_tick') = n + 1);
  drop trigger c28_falla on public.alert_messages;

  -- C29 (6.ª vuelta, punto 1): la llegada decide con el candado en la mano. A Sahir lo cambiaron por Juan; una llegada que
  -- leyó ANTES del cambio (la suya o la que marca solo su teléfono) llega a marcar DESPUÉS: no marca nada. Aquí se llama
  -- a la función que marca con la cobertura vieja, que es lo que pasaba al cruzarse (con dos conexiones: D7).
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C29', 20, 400);
  v := pg_temp.manda_turno(sup, t1, null);
  select o.event_id into ev from private.post_on_way(x.s, x.garita) o where o.user_id = sup;
  v := coalesce(v, '') || coalesce(pg_temp.manda_turno(sup2, t1, x.juan, true), '');
  select * into al from public.alerts a where a.site_id = x.s and a.cover_state = 'en_camino' and a.resolved_at is null limit 1;
  r := pg_temp.t(r, 'C29a Sahir iba, lo cambiaron por Juan: su cobertura ya no está en pie',
    v = '' and ev is not null and not private.cover_open(ev) and al.cover_name = 'Juan');
  ok := private.cover_arrive_do(sup, t1, ev, 5, false, true);
  r := pg_temp.t(r, 'C29b su "Llegué" que venía en camino no marca nada',
    not ok and not exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = ev));
  ok := private.cover_arrive_do(sup, t1, ev, 5, true, true);
  r := pg_temp.t(r, 'C29c la llegada que marca solo el teléfono tampoco, y no revienta (el latido sigue)',
    not ok and not exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = ev));
  r := pg_temp.t(r, 'C29d Sahir no cuenta en el puesto, sigue yendo Juan y el caso sigue abierto en amarillo',
    not exists (select 1 from private.post_guards(x.garita) g where g.counts and g.guard_id = sup)
    and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Juan'
    and (select a.cover_state = 'en_camino' and a.severity = 'yellow' and a.case_state = 'open' and a.resolved_at is null
           from public.alerts a where a.id = al.id));
  r := pg_temp.t(r, 'C29e y si lo toca él, lo lee en palabras',
    pg_temp.llega(sup, t1) like '42501|%Usted no está cubriendo este turno.%');

  -- C30 (Isaac, 23 dic: en un puesto de UN guarda nunca van dos). Por los tres caminos (turno, puesto, tarjeta) y
  -- cruzándolos, con el guarda anterior ausente (modo 0) o todavía ahí pasado de su hora (modo 1): el segundo envío
  -- se rechaza con "ya va en camino" (hay que confirmar el cambio) y nunca quedan dos yendo. Cuando el relevo recibe
  -- el puesto, el guarda anterior sale y solo queda el relevo.
  ok := true; det := '';
  for modo in 0..1 loop
    for cam in 1..3 loop
      perform pg_temp.limpia(co);
      x := pg_temp.vacio(co, sup, sup2);
      if modo = 1 then
        update public.guard_presence set last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null where guard_id = x.a;
      end if;
      t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C30', 20, 400);
      select sh.guard_id into c from public.shifts sh where sh.id = t1;
      insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co) on conflict do nothing;
      v := case cam when 1 then pg_temp.manda_turno(sup, t1, x.pedro) when 2 then pg_temp.manda(sup, x.s, x.garita, x.pedro)
                    else pg_temp.tarjeta(sup, x.garita) end;
      if v is not null
         or coalesce(pg_temp.manda_turno(sup2, t1, x.juan), '') not like 'CV001|%ya va en camino%'
         or coalesce(pg_temp.manda(sup2, x.s, x.garita, x.juan), '') not like 'CV001|%ya va en camino%'
         or coalesce(pg_temp.tarjeta(sup2, x.garita), '') not like 'CV001|%ya va en camino%'
         or (select count(*) from private.post_on_way(x.s, x.garita)) <> 1
         or (modo = 1) is distinct from exists (select 1 from private.post_guards(x.garita) g where g.counts and g.guard_id = x.a) then
        ok := false; det := det || format(' [anterior %s, camino %s: 1.º=%s, van %s]', modo, cam, coalesce(v, 'ok'),
                                          (select count(*) from private.post_on_way(x.s, x.garita)));
      end if;
      v := pg_temp.recibe(c, x.garita);
      if v is not null
         or (select string_agg(g.guard_id::text, ',') from private.post_guards(x.garita) g where g.counts) is distinct from c::text then
        ok := false; det := det || format(' [anterior %s, camino %s: al recibir el relevo (%s) quedan %s en el puesto]', modo, cam, coalesce(v, 'ok'),
                                          (select count(*) from private.post_guards(x.garita) g where g.counts));
      end if;
    end loop;
  end loop;
  r := pg_temp.t(r, 'C30 puesto de uno: nunca van dos por ningún camino, y al recibir el relevo sale el anterior' || det, ok);

  -- C31 (Isaac, 23 dic, letra O): en un puesto de DOS, la tarjeta de relevo muestra a todos los que van, no solo a uno.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  update public.guard_presence set last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null where guard_id = x.a;
  perform private.relief_tick();
  v := pg_temp.tarjeta(sup, x.garita);
  j := pg_temp.tarjeta_dice(sup2, x.s, x.garita);
  r := pg_temp.t(r, 'C31a va uno (Sahir) y queda lugar: la tarjeta lo nombra y no pide cambiar a nadie (' || coalesce(j ->> 'going', j::text) || ')',
    v is null and jsonb_array_length(j -> 'going') = 1 and j -> 'going' -> 0 ->> 'name' = 'Sahir' and (j -> 'going' -> 0 ->> 'late')::boolean = false
    and j -> 'on_way' = 'null'::jsonb);
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  j := pg_temp.tarjeta_dice(sup2, x.s, x.garita);
  r := pg_temp.t(r, 'C31b van dos: la tarjeta nombra a los DOS, en el orden en que los mandaron (' || coalesce(j ->> 'going', j::text) || ')',
    v is null and jsonb_array_length(j -> 'going') = 2 and j -> 'going' -> 0 ->> 'name' = 'Sahir' and j -> 'going' -> 1 ->> 'name' = 'Juan'
    and j -> 'on_way' ->> 'name' is not null);
  r := pg_temp.t(r, 'C31c un supervisor de otro sitio no la ve',
    pg_temp.tarjeta_dice(sup3, x.s, x.garita) ? 'error');

  -- C32 (letra C, también en puesto de dos): Pedro va y se le pasa la hora; Juan va a tiempo. Suena la roja "Dijo que
  -- cubría y no ha llegado" por Pedro, y al mandar a un tercero sale Pedro SIN pedir confirmar; Juan sigue yendo.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  perform pg_temp.pasan(x.s, 120);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup2, x.s, x.garita, x.juan), '');
  create temp table c32 on commit drop as select o.id from public.push_outbox o;
  perform pg_temp.relojes();
  j := pg_temp.tarjeta_dice(sup, x.s, x.garita);
  r := pg_temp.t(r, 'C32a Pedro pasó su hora con Juan yendo a tiempo: suena la roja "no ha llegado" a supervisores y monitoreo, todavía no a la administración',
    v = '' and (select count(distinct o.user_id) from public.push_outbox o where o.id not in (select id from c32) and o.user_id in (sup, sup2, mon)
                   and o.title like '🔴%no ha llegado%') = 3
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from c32) and o.user_id = adm and o.title like '🔴%no ha llegado%'));
  r := pg_temp.t(r, 'C32b la tarjeta dice quién va tarde (' || coalesce(j ->> 'going', j::text) || ')',
    (select count(*) from jsonb_array_elements(j -> 'going') g where g ->> 'name' = 'Pedro' and (g ->> 'late')::boolean) = 1
    and (select count(*) from jsonb_array_elements(j -> 'going') g where g ->> 'name' = 'Juan' and not (g ->> 'late')::boolean) = 1);
  c := gen_random_uuid();
  perform pg_temp.persona(c, co, 'guard', 'Mario');
  v := pg_temp.manda(sup, x.s, x.garita, c);
  r := pg_temp.t(r, 'C32c mandar a Mario no pide confirmar: sale Pedro (el que no llegó), le llega "Ya no vaya" y siguen Juan y Mario (' || coalesce(v, 'ok') || ')',
    v is null and (select string_agg(o.name, ',' order by o.name) from private.post_on_way(x.s, x.garita) o) = 'Juan,Mario'
    and exists (select 1 from public.push_outbox o where o.id not in (select id from c32) and o.user_id = x.pedro and o.title like '%Ya no vaya%')
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from c32) and o.user_id = x.juan and o.title like '%Ya no vaya%'));

  -- C33 (Isaac, 23 dic 19:09Z): mandaron a un GUARDA y el relevo recibe el puesto antes de que llegue. Se le avisa "Ya no
  -- vaya", queda libre y quien lo mandó lo ve en el caso. Antes seguía con "Va a cubrir" y nadie le decía nada.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C33', 20, 400);
  select sh.guard_id into c from public.shifts sh where sh.id = t1;
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select o.event_id into ev from private.post_on_way(x.s, x.garita) o where o.user_id = x.pedro;
  create temp table c33 on commit drop as select o.id from public.push_outbox o;
  v := coalesce(v, '') || coalesce(pg_temp.recibe(c, x.garita), '');
  r := pg_temp.t(r, 'C33a el relevo recibe antes de que llegue Pedro: Pedro deja de ir y su ida queda terminada (' || v || ')',
    v = '' and ev is not null and not private.cover_open(ev)
    and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb);
  r := pg_temp.t(r, 'C33b a Pedro le llega "Ya no vaya" con el motivo, y solo a él',
    (select count(*) from public.push_outbox o where o.id not in (select id from c33) and o.title like '✋ Ya no vaya a %'
        and o.user_id = x.pedro and o.body like 'El puesto ya tiene guarda: Relevo C33 recibió Garita a las %. Usted queda libre.') = 1
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from c33) and o.title like '✋ Ya no vaya%' and o.user_id <> x.pedro));
  r := pg_temp.t(r, 'C33c quien lo mandó lo lee en el caso, y no queda ninguna alerta ABIERTA diciendo que Pedro va',
    exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
             where a.cover_event = ev and m.kind = 'timeline'
               and m.body like 'Pedro ya no va a cubrir Garita: Relevo C33 recibió el puesto a las %antes de que llegara%')
    and not exists (select 1 from public.alerts a where a.cover_event = ev and a.cover_state in ('en_camino', 'tarde')
                       and a.resolved_at is null and a.case_state <> 'closed'));
  select count(*) into n from public.push_outbox;
  v := pg_temp.llega(x.pedro, (select e.shift_id from public.shift_events e where e.id = ev));
  r := pg_temp.t(r, 'C33d si Pedro igual marca "Llegué", no cuenta y se le dice (' || coalesce(v, 'se guardó') || ')',
    v like '%no está cubriendo%' and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = ev));
  perform pg_temp.relojes();
  r := pg_temp.t(r, 'C33e el reloj no lo vuelve a subir ni suena "no ha llegado" por él',
    not exists (select 1 from public.alerts a where a.site_id = x.s and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null));

  -- C33f: con un SUPERVISOR en camino sigue valiendo la regla de siempre (queda libre) y no recibe dos avisos.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C33f', 20, 400);
  select sh.guard_id into c from public.shifts sh where sh.id = t1;
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, null);
  create temp table c33f on commit drop as select o.id from public.push_outbox o;
  v := coalesce(v, '') || coalesce(pg_temp.recibe(c, x.garita), '');
  r := pg_temp.t(r, 'C33f supervisor en camino y el relevo recibe: queda libre como antes, sin "Ya no vaya" doble (' || v || ')',
    v = '' and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and (select count(*) from public.push_outbox o where o.id not in (select id from c33f) and o.user_id = sup and o.title like '✅%') = 1
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from c33f) and o.title like '✋ Ya no vaya%'));

  -- C33g: puesto de DOS al que le faltan dos, con dos guardas en camino. Recibe UN relevo: todavía cabe uno, sale solo el
  -- último que mandaron (Juan) y Pedro sigue yendo. Recibe el segundo: sale Pedro.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Uno', 20, 400);
  t2 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Dos', 20, 400);
  insert into public.guard_sites (guard_id, site_id, company_id) select sh.guard_id, x.s, co from public.shifts sh where sh.id in (t1, t2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup2, x.s, x.garita, x.juan), '');
  create temp table c33g on commit drop as select o.id from public.push_outbox o;
  det := (select string_agg(o.name, ',' order by o.name) from private.post_on_way(x.s, x.garita) o);
  v := v || coalesce(pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t1), x.garita), '');
  r := pg_temp.t(r, 'C33g puesto de dos, iban dos (' || coalesce(det, 'nadie') || ') y recibe un relevo: sale solo el último que mandaron, Juan; sigue '
                    || coalesce((select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o), 'nadie') || ' (' || v || ')',
    v = '' and det = 'Juan,Pedro' and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Pedro'
    and exists (select 1 from public.push_outbox o where o.id not in (select id from c33g) and o.user_id = x.juan and o.title like '✋ Ya no vaya%')
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from c33g) and o.user_id = x.pedro and o.title like '✋ Ya no vaya%'));
  v := pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t2), x.garita);
  r := pg_temp.t(r, 'C33h recibe el segundo relevo: ya no cabe nadie, sale Pedro con su aviso (' || coalesce(v, 'ok') || ')',
    v is null and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and exists (select 1 from public.push_outbox o where o.id not in (select id from c33g) and o.user_id = x.pedro and o.title like '✋ Ya no vaya%'));

  -- C33i: puesto de dos al que le faltan dos y va UNO. Recibe un relevo: todavía cabe, Pedro sigue yendo y nadie le avisa nada.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Uno', 20, 400);
  select sh.guard_id into c from public.shifts sh where sh.id = t1;
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  create temp table c33i on commit drop as select o.id from public.push_outbox o;
  v := coalesce(v, '') || coalesce(pg_temp.recibe(c, x.garita), '');
  r := pg_temp.t(r, 'C33i puesto de dos, faltan dos y va uno: recibe un relevo y Pedro sigue yendo, sin aviso (' || v || ')',
    v = '' and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Pedro'
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from c33i) and o.title like '✋ Ya no vaya%'));

  -- ===== C35: lo que halló la revisión independiente del PR 221 (1.ª vuelta). Una sola pregunta para todos: ¿esta recepción
  -- releva a esta cobertura? (private.cover_relieved_by), y quien ya recibió el puesto se cuenta una sola vez. =====
  -- C35a: Ana terminó su turno hace 40 min y sigue en el puesto porque su relevo no llegó. Mandan a Pedro. Ana toca "Recibir"
  -- otra vez (y otra): ella no es el relevo de nadie, Pedro sigue yendo y a nadie le llega "Ya no vaya".
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.shifts set ends_at = now() - interval '40 minutes' where site_id = x.s and guard_id = x.a;
  update public.guard_presence set last_beat_at = now(), happened_at = now(), inside_site = true where guard_id = x.a and site_id = x.s;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Beto', 40, 680);
  perform private.relief_tick(); perform private.start_tick();
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select o.event_id into ev from private.post_on_way(x.s, x.garita) o where o.user_id = x.pedro;
  perform pg_temp.marca();
  v := coalesce(v, '') || coalesce(pg_temp.recibe(x.a, x.garita), '') || coalesce(pg_temp.recibe(x.a, x.garita), '');
  perform pg_temp.relojes();
  r := pg_temp.t(r, 'C35a quien se quedó esperando a su relevo recibe otra vez (dos veces): Pedro sigue yendo, sin "Ya no vaya" y sin roja nueva (' || v || ')',
    v = '' and ev is not null and private.cover_open(ev)
    and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Pedro'
    and pg_temp.nuevos(x.pedro, '✋%') = 0
    and not exists (select 1 from public.alerts a where a.cover_event = ev and a.cover_state = 'tarde'));
  -- Y cuando recibe quien SÍ es el relevo (Beto), Pedro queda libre.
  select sh.guard_id into c from public.shifts sh where sh.id = t1;
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  v := pg_temp.recibe(c, x.garita);
  r := pg_temp.t(r, 'C35b después recibe el relevo de verdad: ahora sí Pedro queda libre con su aviso (' || coalesce(v, 'ok') || ')',
    v is null and not private.cover_open(ev) and pg_temp.nuevos(x.pedro, '✋ Ya no vaya a %') = 1);

  -- C35c: puesto de DOS al que le faltan dos; van Pedro y Juan. Pedro recibe el puesto SIN marcar "Llegué": Pedro se cuenta
  -- una sola vez, queda un lugar y Juan sigue yendo.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Uno', 20, 400);
  t2 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Dos', 20, 400);
  insert into public.guard_sites (guard_id, site_id, company_id) select sh.guard_id, x.s, co from public.shifts sh where sh.id in (t1, t2);
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co), (x.juan, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup, x.s, x.garita, x.juan), '');
  select o.event_id into ev from private.post_on_way(x.s, x.garita) o where o.user_id = x.juan;
  perform pg_temp.marca();
  v := v || coalesce(pg_temp.recibe(x.pedro, x.garita), '');
  r := pg_temp.t(r, 'C35c puesto de dos, van Pedro y Juan, Pedro recibe sin marcar "Llegué": queda un lugar y Juan sigue yendo (' || v || ')',
    v = '' and ev is not null and private.cover_open(ev) and pg_temp.nuevos(null, '✋%') = 0);
  v := pg_temp.recibe(x.pedro, x.garita);
  r := pg_temp.t(r, 'C35d Pedro repite "Recibir": Juan sigue yendo (' || coalesce(v, 'ok') || ')',
    v is null and private.cover_open(ev) and pg_temp.nuevos(null, '✋%') = 0);
  v := pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t1), x.garita);
  r := pg_temp.t(r, 'C35e recibe un relevo y el puesto queda completo (Pedro y él): ahora sí Juan queda libre (' || coalesce(v, 'ok') || ')',
    v is null and not private.cover_open(ev) and pg_temp.nuevos(x.juan, '✋ Ya no vaya a %') = 1 and pg_temp.nuevos(x.pedro, '✋%') = 0);

  -- C35f: puesto de TRES al que le faltan tres; van Pedro y Juan. Reciben dos relevos, uno tras otro: con el primero caben
  -- todos; con el segundo sobra uno y sale el último que mandaron (Juan).
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 3, guards_required = 3 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Uno', 20, 400);
  t2 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Dos', 20, 400);
  c := pg_temp.relevo(co, x.s, x.garita, 'Relevo Tres', 20, 400);
  insert into public.guard_sites (guard_id, site_id, company_id) select sh.guard_id, x.s, co from public.shifts sh where sh.id in (t1, t2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup, x.s, x.garita, x.juan), '');
  perform pg_temp.marca();
  v := v || coalesce(pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t1), x.garita), '');
  det := (select string_agg(o.name, ',' order by o.name) from private.post_on_way(x.s, x.garita) o);
  v := v || coalesce(pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t2), x.garita), '');
  r := pg_temp.t(r, 'C35f puesto de tres, van dos: con el primer relevo caben todos (' || coalesce(det, 'nadie') || '); con el segundo sale solo Juan (' || v || ')',
    v = '' and det = 'Juan,Pedro' and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Pedro'
    and pg_temp.nuevos(x.juan, '✋ Ya no vaya a %') = 1 and pg_temp.nuevos(x.pedro, '✋%') = 0);

  -- C35g: el relevo recibió SIN SEÑAL hace 50 min y el registro entra ahora. La hora que leen Pedro y el caso es la del toque.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Sin Señal', 60, 400);
  select sh.guard_id into c from public.shifts sh where sh.id = t1;
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select o.event_id into ev from private.post_on_way(x.s, x.garita) o where o.user_id = x.pedro;
  perform pg_temp.marca();
  v := coalesce(v, '') || coalesce(pg_temp.recibe_tarde(c, x.garita, 50), '');
  det := private.hora(co, now() - interval '50 minutes');
  r := pg_temp.t(r, 'C35g recepción sin señal de hace 50 min: el aviso a Pedro y el caso dicen la hora del toque, ' || det || ' (' || v || ')',
    v = '' and det <> private.hora(co, now())
    and exists (select 1 from public.push_outbox o where o.id not in (select id from visto35) and o.user_id = x.pedro
                 and o.body = 'El puesto ya tiene guarda: Relevo Sin Señal recibió Garita a las ' || det || '. Usted queda libre.')
    and exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
                 where a.cover_event = ev and m.kind = 'timeline'
                   and m.body like 'Pedro ya no va a cubrir Garita: Relevo Sin Señal recibió el puesto a las ' || det || ', antes de que llegara.%'));

  -- C35h: Pedro YA LLEGÓ a cubrir y no ha recibido el puesto. Recibe el relevo: en un puesto de uno no pueden quedar dos
  -- (Isaac, 23 dic 18:57Z). Pedro queda libre y se le avisa con un texto para quien ya está ahí.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C35', 20, 400);
  select sh.guard_id into c from public.shifts sh where sh.id = t1;
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select o.event_id, o.shift_id into ev, t2 from private.post_on_way(x.s, x.garita) o where o.user_id = x.pedro;
  det := pg_temp.llega(x.pedro, t2);
  perform pg_temp.marca();
  v := coalesce(v, '') || coalesce(pg_temp.recibe(c, x.garita), '');
  r := pg_temp.t(r, 'C35h Pedro ya había llegado y recibe el relevo: Pedro queda libre, su cobertura termina y deja de salirle (' || v || ' · llegada ' || coalesce(det, '') || ')',
    v = '' and det like '%"ok": true%' and not private.cover_open(ev) and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb
    and not exists (select 1 from private.post_guards(x.garita) g where g.guard_id = x.pedro and g.counts));
  r := pg_temp.t(r, 'C35i le llega "Garita ya tiene guarda" (no "Ya no vaya") y queda escrito en el caso',
    (select count(*) from public.push_outbox o where o.id not in (select id from visto35) and o.user_id = x.pedro
        and o.title = '✋ Garita ya tiene guarda'
        and o.body like 'Relevo C35 recibió Garita a las %. Usted ya no cubre este puesto y queda libre.') = 1
    and pg_temp.nuevos(null, '✋ Ya no vaya%') = 0
    and exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
                 where a.cover_event = ev and m.kind = 'timeline'
                   and m.body like 'Pedro ya no cubre Garita: Relevo C35 recibió el puesto a las %. Pedro había llegado a las % y no había recibido el puesto. Se le avisó que queda libre.'));
  n := (select count(*) from public.push_outbox);
  v := pg_temp.recibe(c, x.garita);
  perform pg_temp.relojes();
  r := pg_temp.t(r, 'C35j el relevo repite "Recibir" y pasan los relojes: ningún aviso más a Pedro ni roja por él',
    v is null and pg_temp.nuevos(x.pedro, '✋%') = 1
    and not exists (select 1 from public.alerts a where a.site_id = x.s and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null));

  -- C35k: puesto de DOS al que le faltan dos. Pedro ya llegó y Juan va en camino. Recibe UN relevo: sale Juan (primero quien
  -- todavía viene) y Pedro, que ya está ahí, sigue cubriendo.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Uno', 20, 400);
  t2 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Dos', 20, 400);
  select sh.guard_id into c from public.shifts sh where sh.id = t1;
  insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select o.event_id, o.shift_id into ev, t2 from private.post_on_way(x.s, x.garita) o where o.user_id = x.pedro;
  det := pg_temp.llega(x.pedro, t2);
  v := coalesce(v, '') || coalesce(pg_temp.manda(sup, x.s, x.garita, x.juan), '');
  perform pg_temp.marca();
  v := v || coalesce(pg_temp.recibe(c, x.garita), '');
  r := pg_temp.t(r, 'C35k puesto de dos, Pedro ya llegó y Juan viene, recibe un relevo: sale Juan y Pedro sigue cubriendo (' || v || ')',
    v = '' and det like '%"ok": true%' and private.cover_open(ev) and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and pg_temp.nuevos(x.juan, '✋ Ya no vaya a %') = 1 and pg_temp.nuevos(x.pedro, '✋%') = 0);

  -- C35l (Isaac, 23 dic 23:19Z): faltan la Garita y el Parqueo; Pedro va a la Garita y Juan al Parqueo. Recibe el relevo de la
  -- Garita: "Ya no vaya" solo a Pedro; Juan sigue para el Parqueo. En los dos órdenes de envío.
  for modo in 1..2 loop
    perform pg_temp.limpia(co);
    x := pg_temp.vacio(co, sup, sup2);
    t2 := gen_random_uuid(); c := gen_random_uuid();
    insert into public.site_posts (id, company_id, site_id, name) values (t2, co, x.s, 'Parqueo');
    perform pg_temp.persona(c, co, 'guard', 'Guarda Del Parqueo');
    insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (co, x.s, t2, c, now() - interval '500 minutes', now() - interval '20 minutes');
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
    values (co, x.s, t2, 'reception', c, now() - interval '470 minutes', now() - interval '470 minutes');
    insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site)
    values (c, x.s, co, now() - interval '21 minutes', now() - interval '21 minutes', true);
    perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
    t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Garita', 20, 400);
    select sh.guard_id into c from public.shifts sh where sh.id = t1;
    insert into public.guard_sites (guard_id, site_id, company_id) values (c, x.s, co);
    if modo = 1 then
      v := concat(pg_temp.manda(sup, x.s, x.garita, x.pedro), pg_temp.manda(sup, x.s, t2, x.juan));
    else
      v := concat(pg_temp.manda(sup, x.s, t2, x.juan), pg_temp.manda(sup, x.s, x.garita, x.pedro));
    end if;
    select o.event_id into ev from private.post_on_way(x.s, t2) o where o.user_id = x.juan;
    perform pg_temp.marca();
    v := v || coalesce(pg_temp.recibe(c, x.garita), '');
    perform pg_temp.relojes();
    r := pg_temp.t(r, 'C35l.' || modo || ' dos puestos, uno enviado a cada uno, recibe el relevo de la Garita: solo Pedro deja de ir; Juan sigue para el Parqueo (' || v || ')',
      v = '' and ev is not null and private.cover_open(ev)
      and not exists (select 1 from private.post_on_way(x.s, x.garita))
      and (select string_agg(o.name, ',') from private.post_on_way(x.s, t2) o) = 'Juan'
      and pg_temp.nuevos(x.pedro, '✋ Ya no vaya a %') = 1 and pg_temp.nuevos(x.juan, '✋%') = 0);
  end loop;

  -- ===== C36: recibir el puesto ES llegar. A quien mandaron a cubrir y recibe el puesto sin tocar "Llegué" se le marca la
  -- llegada ahí mismo: deja de salir "en camino" y nunca sale "no llegó a su hora". =====
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select o.event_id into ev from private.post_on_way(x.s, x.garita) o where o.user_id = x.pedro;
  perform pg_temp.marca();
  v := coalesce(v, '') || coalesce(pg_temp.recibe(x.pedro, x.garita), '');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C36a Pedro recibe el puesto sin tocar "Llegué": su llegada queda marcada, ya no sale "en camino" y la alerta dice cubierto (' || v || ')',
    v = '' and ev is not null and private.cover_open(ev)
    and (select count(*) from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = ev) = 1
    and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb
    and al.cover_state is distinct from 'en_camino' and al.cover_state is distinct from 'tarde');
  v := pg_temp.recibe(x.pedro, x.garita);
  perform pg_temp.pasan(x.s, 45);
  perform pg_temp.relojes();
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C36b repite "Recibir" y pasan 45 min: una sola llegada, ninguna roja "no ha llegado" y la tarjeta no dice que va tarde (' || coalesce(v, 'ok') || ')',
    v is null and (select count(*) from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = ev) = 1
    and not exists (select 1 from public.alerts a where a.site_id = x.s and a.title = 'Dijo que cubría y no ha llegado')
    and al.cover_state is distinct from 'tarde' and al.severity <> 'red'
    and not exists (select 1 from private.post_on_way(x.s, x.garita)));

  -- ===== C37 (Isaac, 23 dic 23:31Z: "si un puesto tiene 2 guardas, debe recibir 2"): la cuenta vale igual para el supervisor.
  -- Puesto de dos al que le faltan dos; el supervisor va a cubrir. Recibe UN relevo: todavía falta uno, el supervisor sigue. =====
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Uno', 20, 400);
  t2 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Dos', 20, 400);
  insert into public.guard_sites (guard_id, site_id, company_id) select sh.guard_id, x.s, co from public.shifts sh where sh.id in (t1, t2);
  v := pg_temp.manda(sup, x.s, x.garita, null);
  select o.event_id into ev from private.post_on_way(x.s, x.garita) o where o.user_id = sup;
  perform pg_temp.marca();
  v := coalesce(v, '') || coalesce(pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t1), x.garita), '');
  r := pg_temp.t(r, 'C37a puesto de dos, faltan dos, el supervisor va en camino y recibe UN relevo: el supervisor sigue yendo (' || v || ')',
    v = '' and ev is not null and private.cover_open(ev)
    and (select string_agg(o.name, ',') from private.post_on_way(x.s, x.garita) o) = 'Sahir'
    and pg_temp.nuevos(sup, '✅%queda libre%') = 0
    and not exists (select 1 from public.push_outbox o where o.id not in (select id from visto35) and o.user_id = sup and o.body like '%queda libre%'));
  v := pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t1), x.garita);
  r := pg_temp.t(r, 'C37b el mismo relevo repite "Recibir": el supervisor sigue yendo (' || coalesce(v, 'ok') || ')',
    v is null and private.cover_open(ev));
  v := pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t2), x.garita);
  r := pg_temp.t(r, 'C37c recibe el segundo relevo: el puesto queda completo y el supervisor queda libre con su aviso (' || coalesce(v, 'ok') || ')',
    v is null and not private.cover_open(ev) and not exists (select 1 from private.post_on_way(x.s, x.garita))
    and exists (select 1 from public.push_outbox o where o.id not in (select id from visto35) and o.user_id = sup and o.body like '%Sahir queda libre.'));

  -- C37d: lo mismo con el supervisor YA en el sitio cubriendo: con un relevo en un puesto de dos sigue cubriendo; con el segundo, libre.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Uno', 20, 400);
  t2 := pg_temp.relevo(co, x.s, x.garita, 'Relevo Dos', 20, 400);
  insert into public.guard_sites (guard_id, site_id, company_id) select sh.guard_id, x.s, co from public.shifts sh where sh.id in (t1, t2);
  v := pg_temp.manda(sup, x.s, x.garita, null);
  select o.event_id, o.shift_id into ev, c from private.post_on_way(x.s, x.garita) o where o.user_id = sup;
  det := pg_temp.llega(sup, c);
  v := coalesce(v, '') || coalesce(pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t1), x.garita), '');
  ok := private.cover_open(ev);
  v := v || coalesce(pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = t2), x.garita), '');
  r := pg_temp.t(r, 'C37d supervisor ya en el sitio cubriendo un puesto de dos: con un relevo sigue cubriendo (' || ok || '); con el segundo queda libre (' || v || ')',
    v = '' and det like '%"ok": true%' and ok and not private.cover_open(ev));

  -- ===== C38 (revisión, 2.ª vuelta, N1): quien ya no está en el puesto no ocupa lugar. Un puesto de dos pide dos: si quien
  -- cubría ya recibió y entregó, rotó a otro puesto o se fue del sitio, el que mandan después sigue haciendo falta.
  declare
    i int; b1 uuid; p2 uuid; sh2 uuid; caso text; pasos text;
  begin
    for i in 1..6 loop
      perform pg_temp.limpia(co);
      x := pg_temp.vacio(co, sup, sup2);
      if i <> 5 then update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita; end if;
      t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C38', 20, 400);
      select sh.guard_id into b1 from public.shifts sh where sh.id = t1;
      insert into public.guard_sites (guard_id, site_id, company_id) values (b1, x.s, co), (x.pedro, x.s, co), (x.juan, x.s, co)
        on conflict do nothing;
      pasos := coalesce(pg_temp.manda(sup, x.s, x.garita, case when i = 3 then null else x.pedro end), '');
      select o.event_id, o.shift_id into ev, sh2 from private.post_on_way(x.s, x.garita) o;
      case i
        when 1 then caso := 'a puesto de dos: Pedro, enviado, recibe, entrega y se va';
          pasos := pasos || coalesce(pg_temp.recibe(x.pedro, x.garita), ''); perform pg_temp.atras(x.s, 30);
          pasos := pasos || coalesce(pg_temp.entrega(x.pedro, x.garita), ''); perform pg_temp.atras(x.s, 8);
        when 2 then caso := 'b puesto de dos: Pedro marcó "Llegué", no recibió y su teléfono dice que está fuera hace 20 min';
          pasos := pasos || case when pg_temp.llega(x.pedro, sh2) like '%"ok": true%' then '' else 'no llegó' end;
          perform pg_temp.atras(x.s, 25);
          insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site, outside_since)
          values (x.pedro, x.s, co, now(), now(), false, now() - interval '20 minutes');
        when 3 then caso := 'c puesto de dos: el supervisor llegó a cubrir y salió del sitio hace 19 min';
          pasos := pasos || case when pg_temp.llega(sup, sh2) like '%"ok": true%' then '' else 'no llegó' end;
          perform pg_temp.atras(x.s, 20);
          update private.cover_presence set outside_since = now() - interval '19 minutes', last_fix_at = now() where user_id = sup and site_id = x.s;
        when 4 then caso := 'd puesto de dos: Pedro, enviado, recibió la Garita y después rotó al Parqueo';
          p2 := gen_random_uuid();
          insert into public.site_posts (id, company_id, site_id, name) values (p2, co, x.s, 'Parqueo');
          pasos := pasos || coalesce(pg_temp.recibe(x.pedro, x.garita), ''); perform pg_temp.atras(x.s, 30);
          pasos := pasos || coalesce(pg_temp.recibe(x.pedro, p2), ''); perform pg_temp.atras(x.s, 15);
        when 5 then caso := 'e puesto de uno: Pedro, enviado, recibió y entregó bien';
          pasos := pasos || coalesce(pg_temp.recibe(x.pedro, x.garita), ''); perform pg_temp.atras(x.s, 30);
          pasos := pasos || coalesce(pg_temp.entrega(x.pedro, x.garita), ''); perform pg_temp.atras(x.s, 8);
        else caso := 'f puesto de dos: Pedro marcó "Llegué" hace 3 h, no recibió y su teléfono no ha dicho nada';
          pasos := pasos || case when pg_temp.llega(x.pedro, sh2) like '%"ok": true%' then '' else 'no llegó' end;
          perform pg_temp.atras(x.s, 180);
      end case;
      perform pg_temp.atras(x.s, 0);
      if i <> 5 then pasos := pasos || coalesce(pg_temp.manda(case when i = 3 then sup2 else sup end, x.s, x.garita, x.juan), ''); end if;
      perform pg_temp.marca();
      pasos := pasos || coalesce(pg_temp.recibe(b1, x.garita), '');
      if i = 5 then
        r := pg_temp.t(r, 'C38' || caso || '. Recibe el relevo: a Pedro, que ya cumplió, no le llega ningún aviso (' || pasos || ')',
          pasos = '' and pg_temp.nuevos(x.pedro, '%') = 0);
      else
        r := pg_temp.t(r, 'C38' || caso || '. Mandan a Juan y recibe UN relevo: falta uno, Juan sigue yendo y no recibe "Ya no vaya" (' || pasos || ')',
          pasos = '' and exists (select 1 from private.post_on_way(x.s, x.garita) o where o.user_id = x.juan)
          and pg_temp.nuevos(x.juan, '✋%') = 0);
      end if;
    end loop;
  end;

  -- ===== C39 (Isaac, 24 dic 03:13Z): "Pedro ya está en…" le llega a monitoreo y a quien lo mandó. A la administración ya
  -- no le suena el teléfono por eso, salvo que lo haya mandado ella.
  declare
    i int; sh2 uuid; pasos text; quien uuid;
  begin
    for i in 1..4 loop
      perform pg_temp.limpia(co);
      x := pg_temp.vacio(co, sup, sup2);
      insert into public.guard_sites (guard_id, site_id, company_id) values (x.pedro, x.s, co) on conflict do nothing;
      quien := case i when 1 then mon when 2 then sup when 3 then adm else sup end;
      pasos := coalesce(pg_temp.manda(quien, x.s, x.garita, x.pedro), '');
      select o.shift_id into sh2 from private.post_on_way(x.s, x.garita) o where o.user_id = x.pedro;
      perform pg_temp.marca();
      if i = 4 then pasos := pasos || coalesce(pg_temp.recibe(x.pedro, x.garita), '');
      else pasos := pasos || case when pg_temp.llega(x.pedro, sh2) like '%"ok": true%' then '' else 'no llegó' end; end if;
      r := pg_temp.t(r, 'C39' || (array['a manda monitoreo y Pedro toca "Llegué": le llega a monitoreo; a la administración y a los supervisores, no',
          'b manda el supervisor: le llega a él y a monitoreo; a la administración y al otro supervisor, no',
          'c manda la administración: le llega a ella, porque lo mandó, y a monitoreo',
          'd manda el supervisor y Pedro recibe el puesto sin tocar "Llegué": igual, a él y a monitoreo; a la administración, no'])[i]
          || ' (' || pasos || ')',
        pasos = '' and pg_temp.nuevos(mon, '✅ Pedro ya está en %') = 1
        and pg_temp.nuevos(adm, '✅ Pedro ya está en %') = case when i = 3 then 1 else 0 end
        and pg_temp.nuevos(sup, '✅ Pedro ya está en %') = case when i in (2, 4) then 1 else 0 end
        and pg_temp.nuevos(sup2, '✅ Pedro ya está en %') = 0 and pg_temp.nuevos(x.pedro, '✅ Pedro ya está en %') = 0);
    end loop;
  end;

  -- ===== C40 (revisión, 3.ª vuelta, V1): quien llegó a cubrir y en ese momento no está (salió un rato o su teléfono calló)
  -- no ocupa lugar, PERO cuando el relevo recibe y el puesto queda completo su cobertura termina (R17: "si un guarda recibe ESE
  -- puesto después de él"). Si no, al volver contaba como segundo guarda en un puesto de uno, y cuando el relevo se iba la roja
  -- "Puesto sin guarda" no sonaba. Se sigue hasta que suena la roja, con supervisor y con guarda.
  declare
    i int; b1 uuid; sh2 uuid; pasos text; q uuid; es_sup boolean; libre boolean; avisado boolean; cuentan int; n int; roja boolean;
  begin
    for i in 1..6 loop
      perform pg_temp.limpia(co);
      x := pg_temp.vacio(co, sup, sup2);
      es_sup := i in (2, 4, 6);
      q := case when es_sup then sup else x.pedro end;
      t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C40', 20, 400);
      select sh.guard_id into b1 from public.shifts sh where sh.id = t1;
      insert into public.guard_sites (guard_id, site_id, company_id) values (b1, x.s, co), (x.pedro, x.s, co) on conflict do nothing;
      pasos := coalesce(pg_temp.manda(sup, x.s, x.garita, case when es_sup then null else x.pedro end), '');
      select o.event_id, o.shift_id into ev, sh2 from private.post_on_way(x.s, x.garita) o;
      pasos := pasos || case when pg_temp.llega(q, sh2) like '%"ok": true%' then '' else 'no llegó' end;
      perform pg_temp.atras(x.s, 70);
      perform pg_temp.telefono(q, x.s, co, es_sup, case when i not in (3, 4) then 7 end, case when i in (3, 4) then 32 else 0 end);
      -- e, f: salió y VOLVIÓ antes de que el relevo reciba: vuelve a contar y queda libre como cualquiera que ya está ahí.
      if i > 4 then perform pg_temp.telefono(q, x.s, co, es_sup, null, 0); end if;
      perform pg_temp.marca();
      pasos := pasos || coalesce(pg_temp.recibe(b1, x.garita), '');
      libre := not private.cover_open(ev);
      avisado := pg_temp.nuevos(q, '%') >= 1;
      -- Quien cubría vuelve al sitio; el relevo trabaja 10 minutos, entrega y se va.
      perform pg_temp.telefono(q, x.s, co, es_sup, null, 0);
      perform pg_temp.atras(x.s, 10);
      perform pg_temp.telefono(q, x.s, co, es_sup, null, 0);
      select count(distinct g.guard_id) into cuentan from private.post_guards(x.garita) g where g.counts;
      pasos := pasos || coalesce(pg_temp.entrega(b1, x.garita), '');
      for n in 1..4 loop
        perform pg_temp.telefono(q, x.s, co, es_sup, null, 0);
        delete from public.guard_presence where guard_id = b1;
        perform pg_temp.atras(x.s, 3);
      end loop;
      roja := exists (select 1 from public.alerts a where a.site_id = x.s and a.title like 'Puesto sin guarda%' and a.resolved_at is null and a.severity = 'red');
      r := pg_temp.t(r, 'C40' || (array['a puesto de uno: Pedro llegó a cubrir y salió del sitio hace 7 min', 'b puesto de uno: el supervisor llegó a cubrir y salió del sitio hace 7 min',
          'c puesto de uno: Pedro llegó a cubrir y su teléfono lleva 32 min callado', 'd puesto de uno: el supervisor llegó a cubrir y su teléfono lleva 32 min callado',
          'e puesto de uno: Pedro llegó a cubrir, salió 7 min y ya volvió', 'f puesto de uno: el supervisor llegó a cubrir, salió 7 min y ya volvió'])[i]
          || '. Recibe el relevo: quien cubría queda libre (' || libre || ') y avisado (' || avisado || '); al volver cuenta uno solo en el puesto (' || cuentan
          || '); el relevo entrega y se va: suena la roja "Puesto sin guarda" a los 12 min (' || roja || ') (' || pasos || ')',
        pasos = '' and libre and avisado and cuentan = 1 and roja);
    end loop;
  end;

  -- C40g, h: puesto de DOS. Quien llegó a cubrir salió un rato. Recibe UN relevo: todavía falta uno, así que su cobertura sigue
  -- abierta (puede volver y hace falta). Recibe el SEGUNDO: el puesto quedó completo sin él y su cobertura termina.
  declare
    i int; b1 uuid; b2 uuid; t2 uuid; sh2 uuid; pasos text; q uuid; es_sup boolean; sigue boolean; libre boolean;
  begin
    for i in 1..2 loop
      perform pg_temp.limpia(co);
      x := pg_temp.vacio(co, sup, sup2);
      update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
      es_sup := i = 2;
      q := case when es_sup then sup else x.pedro end;
      t1 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C40 uno', 20, 400);
      t2 := pg_temp.relevo(co, x.s, x.garita, 'Relevo C40 dos', 20, 400);
      select sh.guard_id into b1 from public.shifts sh where sh.id = t1;
      select sh.guard_id into b2 from public.shifts sh where sh.id = t2;
      insert into public.guard_sites (guard_id, site_id, company_id) values (b1, x.s, co), (b2, x.s, co), (x.pedro, x.s, co) on conflict do nothing;
      pasos := coalesce(pg_temp.manda(sup, x.s, x.garita, case when es_sup then null else x.pedro end), '');
      select o.event_id, o.shift_id into ev, sh2 from private.post_on_way(x.s, x.garita) o;
      pasos := pasos || case when pg_temp.llega(q, sh2) like '%"ok": true%' then '' else 'no llegó' end;
      perform pg_temp.atras(x.s, 70);
      perform pg_temp.telefono(q, x.s, co, es_sup, 7, 0);
      pasos := pasos || coalesce(pg_temp.recibe(b1, x.garita), '');
      sigue := private.cover_open(ev);
      pasos := pasos || coalesce(pg_temp.recibe(b2, x.garita), '');
      libre := not private.cover_open(ev);
      r := pg_temp.t(r, 'C40' || (array['g puesto de dos: Pedro llegó a cubrir y salió del sitio hace 7 min', 'h puesto de dos: el supervisor llegó a cubrir y salió del sitio hace 7 min'])[i]
          || '. Recibe un relevo y falta otro: su cobertura sigue abierta (' || sigue || '); recibe el segundo: termina (' || libre || ') (' || pasos || ')',
        pasos = '' and sigue and libre);
    end loop;
  end;

  -- C34 (Isaac, 23 dic 19:09Z): cuando manda monitoreo o la administración, a los supervisores DEL SITIO les llega una
  -- notificación normal con quién mandó, a quién, a qué puesto y a qué hora llega. Si manda un supervisor, no.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  create temp table c34 on commit drop as select o.id from public.push_outbox o;
  v := pg_temp.manda(mon, x.s, x.garita, x.pedro);
  r := pg_temp.t(r, 'C34a manda monitoreo: a los dos supervisores del sitio les llega quién mandó, a quién, el puesto y la hora (' || coalesce(v, 'ok') || ')',
    v is null and (select count(distinct o.user_id) from public.push_outbox o where o.id not in (select id from c34) and o.user_id in (sup, sup2)
        and o.kind = 'alert' and o.dedupe_key like 'cover_sent:%' and o.title like '🚗 Pedro va a cubrir %'
        and o.body like 'Mónica Monitoreo (Monitoreo) mandó a Pedro a cubrir Garita. Llega a las %') = 2);
  r := pg_temp.t(r, 'C34b no le llega al supervisor de otro sitio, ni a monitoreo de otra empresa, ni dos veces a nadie',
    not exists (select 1 from public.push_outbox o where o.id not in (select id from c34) and o.dedupe_key like 'cover_sent:%' and o.user_id not in (sup, sup2))
    and (select count(*) from public.push_outbox o where o.id not in (select id from c34) and o.dedupe_key like 'cover_sent:%') = 2);
  r := pg_temp.t(r, 'C34c es un aviso, no una alarma: no abre ni hace sonar ninguna alerta',
    not exists (select 1 from public.push_outbox o where o.id not in (select id from c34) and o.dedupe_key like 'cover_sent:%' and o.kind <> 'alert'));
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  create temp table c34d on commit drop as select o.id from public.push_outbox o;
  v := pg_temp.manda(adm, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C34d manda la administración: también les llega (' || coalesce(v, 'ok') || ')',
    v is null and (select count(distinct o.user_id) from public.push_outbox o where o.id not in (select id from c34d) and o.user_id in (sup, sup2)
        and o.dedupe_key like 'cover_sent:%' and o.body like 'Admin Camino (Administración) mandó a Juan a cubrir Garita. Llega a las %') = 2);
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  create temp table c34e on commit drop as select o.id from public.push_outbox o;
  v := pg_temp.manda(adm, x.s, x.garita, null);
  r := pg_temp.t(r, 'C34e va la administración en persona: les llega que va ella (' || coalesce(v, 'ok') || ')',
    v is null and (select count(distinct o.user_id) from public.push_outbox o where o.id not in (select id from c34e) and o.user_id in (sup, sup2)
        and o.dedupe_key like 'cover_sent:%' and o.body like 'Admin Camino (Administración) va a cubrir Garita. Llega a las %') = 2);
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  create temp table c34f on commit drop as select o.id from public.push_outbox o;
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  r := pg_temp.t(r, 'C34f manda un supervisor del sitio: no hay aviso nuevo a los demás supervisores (lo ven en la fila) (' || coalesce(v, 'ok') || ')',
    v is null and not exists (select 1 from public.push_outbox o where o.id not in (select id from c34f) and o.dedupe_key like 'cover_sent:%'));

  -- C41 (24 dic): Pedro va, el puesto cierra y Pedro deja de ir. Al volver a pedir guarda sigue vacío: esa vuelta a rojo la
  -- hace private.post_empty_check, y es un compromiso caído como los demás: la primera vez a supervisores y monitoreo, no
  -- al administrador; si el siguiente tampoco llega, al administrador de una vez.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  create temp table c41 on commit drop as select sp.cover_from, sp.cover_to from public.site_posts sp where sp.id = x.garita;
  update public.site_posts set cover_from = ((now() + interval '3 hours') at time zone private.photo_tz())::time,
                               cover_to = ((now() + interval '4 hours') at time zone private.photo_tz())::time where id = x.garita;
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.pedro;
  perform pg_temp.relojes(); perform private.relief_tick();
  select * into al from public.alerts a where a.id = x.alerta;
  r := pg_temp.t(r, 'C41a [C241] con el puesto cerrado queda abierta, callada y sin contar caída (' || al.severity || ')',
    v is null and private.case_left_alone(al) and al.hold_fails = 0 and pg_temp.suena(x.alerta, mon) = 0);
  n := pg_temp.suena(x.alerta, sup2);
  update public.site_posts sp set cover_from = z.cover_from, cover_to = z.cover_to from c41 z where sp.id = x.garita;
  perform private.relief_tick(); perform private.relief_tick();
  select * into al from public.alerts a where a.id = x.alerta;
  r := pg_temp.t(r, 'C41b [C242] el puesto vuelve a pedir guarda y sigue vacío: roja a supervisores y monitoreo, todavía no al administrador ('
                    || al.severity || ' ' || al.case_state || ', caídas ' || al.hold_fails || ')',
    al.severity = 'red' and al.case_state = 'open' and al.monitor_at is not null and al.hold_fails = 1
    and pg_temp.suena(x.alerta, sup2) = n + 1 and pg_temp.suena(x.alerta, mon) = 1 and pg_temp.suena(x.alerta, adm) = 0);
  v := pg_temp.manda(sup, x.s, x.garita, x.juan);
  j := pg_temp.no_llego(x.juan, (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid, 'averia');
  select * into al from public.alerts a where a.id = x.alerta;
  r := pg_temp.t(r, 'C41c [C243] mandan a Juan y tampoco puede: segunda caída, al administrador de una vez (caídas ' || al.hold_fails || ')',
    v is null and j ->> 'error' is null and al.hold_fails = 2 and al.case_state = 'escalated' and pg_temp.suena(x.alerta, adm) = 1);

  -- C42: primera caída con motivo. El supervisor y monitoreo la tienen como mensaje nuevo (public.alert_unread cuenta lo que
  -- escribe un guarda), una sola vez, y la nota dice en cuánto pasa al administrador.
  perform pg_temp.limpia(co);
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  j := pg_temp.no_llego(x.pedro, (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid, 'averia');
  select count(*) into n from public.alert_messages m where m.alert_id = x.alerta and m.body like '%no puede llegar%';
  r := pg_temp.t(r, 'C42 la primera caída queda escrita una vez, a nombre del guarda, con su motivo y el tiempo que falta (' || n || ')',
    v is null and j ->> 'error' is null and n = 1 and exists (select 1 from public.alert_messages m where m.alert_id = x.alerta
      and m.author_id = x.pedro and m.author_role = 'guard' and m.body like 'Vuelve a rojo%no puede llegar%Si nadie se compromete en % minutos, pasa al administrador.'));

  -- C11: guardar una cobertura no queda abierto a cualquiera (al cambiarle la firma había perdido el cierre de permisos).
  r := pg_temp.t(r, 'C11 private.shift_cover_do no la puede llamar un usuario directamente',
    not has_function_privilege('authenticated', 'private.shift_cover_do(uuid,uuid,timestamptz,text,boolean,timestamptz,boolean)', 'execute')
    and not has_function_privilege('anon', 'private.shift_cover_do(uuid,uuid,timestamptz,text,boolean,timestamptz,boolean)', 'execute'));

  raise exception E'\nINFORME:%', r;
end $$;
