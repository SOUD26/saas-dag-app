-- Prueba AL AZAR de "quién va en camino a un puesto" (contrato de turnos R17, 5.ª vuelta del revisor del PR 213).
-- Por qué existe: tres vueltas seguidas cada arreglo de un caso abrió otro, porque los casos se probaban de uno en uno.
-- Aquí se mezclan al azar, en puestos de 1 y de 2 guardas: mandar por el puesto, por el turno y por la tarjeta de
-- relevo (con y sin confirmar el cambio), "No puedo llegar" (de ahora y guardado sin señal), llegar (ahora y con el
-- aviso atrasado, de quien sigue yendo y de quien ya fue cambiado), que venza la hora,
-- que termine o cancelen el turno que se cubría, que el relevo RECIBA el puesto y que el puesto deje de pedir guarda
-- a esa hora (5.ª vuelta). Después de CADA paso corren los relojes y se comprueba SIEMPRE:
--   I1. ninguna alerta dice "en camino" sin alguien yendo a tiempo a ese puesto;
--   I2. nadie deja de ir sin enterarse: o llegó, o lo avisó él mismo, o recibió su aviso ("Ya no vaya", "ya está otro",
--       "su ida ya no cuenta");
--   I3. ninguna roja de "ya no va nadie" se queda callada: nadie la tiene frenada y está en un paso con quien la oiga
--       (cuánto tarda en subir lo mira escalera_de_alertas.sql);
--   I4. nunca van más personas en camino que el cupo del puesto;
--   I5. lo que dice el puesto (private.post_on_way) y lo que ve cada persona en su pantalla (private.cover_on_way) coinciden;
--   I6. ningún paso revienta con un error que no sea un rechazo dicho en palabras;
--   I7. con un guarda que recibió el puesto y está en su turno, ninguna alerta queda roja "ya no va nadie";
--   I8. en un puesto que a esa hora ya no pide guarda (R19), nada vuelve a rojo;
--   I9. nada dice "el puesto sigue sin guarda" con un guarda todavía en el puesto.
-- La semilla es fija: si falla, el informe dice la ronda y el paso, y se repite igual. Las dos conexiones a la vez
-- están en supabase/tests/dos_conexiones/cubrir_a_la_vez.sh. Se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir dos_conexiones/comun/cupo_de_dos.sql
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
  update public.alerts set attend_eta = attend_eta - make_interval(mins => p_min), step_since = step_since - make_interval(mins => p_min)
   where site_id = p_site and resolved_at is null and case_state <> 'closed';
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
  perform private.alert_ladder_tick(); perform private.cover_arrival_tick();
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
-- "Llegué al sitio" (GPS dentro). Devuelve null si guardó; si no, "CÓDIGO|mensaje".
create function pg_temp.llega(quien uuid, p_shift uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(quien);
  begin
    perform public.shift_cover_arrive(p_shift, 14.6, -90.5);
    execute 'reset role';
    return null;
  exception when others then
    v := sqlstate || '|' || sqlerrm;
    execute 'reset role';
    return v;
  end;
end $f$;
-- El guarda recibe el puesto. Devuelve null si guardó; si no, "CÓDIGO|mensaje".
create function pg_temp.recibe(quien uuid, p_post uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  begin
    perform public.record_handover(p_client_id => gen_random_uuid(), p_post_id => p_post, p_kind => 'reception', p_items => '[]'::jsonb);
  exception when others then
    reset role;
    return sqlstate || '|' || sqlerrm;
  end;
  reset role;
  return null;
end $f$;
-- Quiénes van en camino a ese puesto, con su evento.
create function pg_temp.van(p_site uuid, p_post uuid) returns table (ev uuid, u uuid, sh uuid, late boolean) language sql as $f$
  select o.event_id, o.user_id, o.shift_id, o.late from private.post_on_way(p_site, p_post) o $f$;

do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  x record; r text := ''; v text; j jsonb; q record; a record;
  v_cupo int; v_ronda int; v_paso int; v_act int; v_quien uuid; v_guarda uuid; v_rep boolean; v_turno uuid;
  v_antes jsonb; v_log text; v_mal text; v_n int; v_pasos int := 0; v_rondas int := 0;
  manda uuid[]; gente uuid[]; v_rojas int; v_dicen int;
begin
  perform setseed(0.213);
  insert into public.companies (id, name) values (co, 'Empresa Al Azar');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true) on conflict do nothing;
  perform pg_temp.persona(adm, co, 'company_admin', 'Admin Azar');
  perform pg_temp.persona(sup, co, 'supervisor', 'Sahir');
  perform pg_temp.persona(sup2, co, 'supervisor', 'Segundo');
  perform pg_temp.persona(mon, co, 'monitoreo', 'Moni');
  manda := array[sup, sup2, adm, mon];

  for v_cupo in 1..2 loop
    v_mal := null;
    for v_ronda in 1..12 loop
      perform pg_temp.limpia(co);
      x := pg_temp.vacio(co, sup, sup2);
      update public.site_posts set guards_on_duty = v_cupo, guards_required = v_cupo where id = x.garita;
      -- En la mitad de las rondas hay además un relevo que no llegó: se puede cubrir también por su TURNO.
      v_turno := case when random() < 0.5 then pg_temp.relevo(co, x.s, x.garita, 'Relevo ' || v_ronda, 20, 30 + (random() * 400)::int) end;
      gente := array[sup, sup2, adm, x.pedro, x.juan];
      v_log := '';
      for v_paso in 1..14 loop
        select coalesce(jsonb_agg(jsonb_build_object('ev', w.ev, 'u', w.u)), '[]'::jsonb) into v_antes from pg_temp.van(x.s, x.garita) w;
        select count(*) filter (where m.body like 'Vuelve a rojo:%'), count(*) filter (where m.body like '%sigue sin guarda%')
          into v_rojas, v_dicen from public.alert_messages m where m.site_id = x.s;
        v_act := 1 + floor(random() * 12)::int;
        v_quien := manda[1 + floor(random() * 4)::int];
        v_guarda := (array[x.pedro, x.juan, null])[1 + floor(random() * 3)::int];
        v_rep := random() < 0.5;
        v := null;
        if v_act in (1, 2) then
          v := pg_temp.manda(v_quien, x.s, x.garita, v_guarda, v_rep);
          v_log := v_log || format(' %s:puesto(%s)', v_paso, coalesce(left(v, 5), 'ok'));
        elsif v_act in (3, 4) and v_turno is not null then
          v := pg_temp.manda_turno(v_quien, v_turno, v_guarda, v_rep);
          v_log := v_log || format(' %s:turno(%s)', v_paso, coalesce(left(v, 5), 'ok'));
        elsif v_act = 5 then
          v := pg_temp.tarjeta(manda[1 + floor(random() * 3)::int], x.garita, v_rep);
          v_log := v_log || format(' %s:tarjeta(%s)', v_paso, coalesce(left(v, 5), 'ok'));
        elsif v_act in (6, 7) then
          -- "No puedo llegar" de alguien que va (de ahora, o guardado sin señal hace 20 min)
          select w.* into q from pg_temp.van(x.s, x.garita) w order by random() limit 1;
          if q.u is not null then
            perform pg_temp.como(q.u);
            begin
              j := public.cover_cant_arrive(q.sh, 'averia', null, case when v_act = 7 then clock_timestamp() - interval '20 minutes' end);
            exception when others then
              v := sqlstate || '|' || sqlerrm;
            end;
            reset role;
            v_log := v_log || format(' %s:nopuedo%s(%s)', v_paso, case when v_act = 7 then '-viejo' else '' end, coalesce(left(v, 5), 'ok'));
          end if;
        elsif v_act = 8 then
          if random() < 0.5 then
            select w.* into q from pg_temp.van(x.s, x.garita) w order by random() limit 1;
            if q.u is not null then
              v := pg_temp.llega(q.u, q.sh);
              v_log := v_log || format(' %s:llega(%s)', v_paso, coalesce(left(v, 5), 'ok'));
            end if;
          else
            -- aviso de llegada ATRASADO: alguien a quien mandaron (siga yendo o ya lo hayan cambiado) marcó "Llegué"
            -- hace 15 min sin señal y el aviso entra ahora
            select e.covered_by as u, e.shift_id as sh into q from public.shift_events e
             where e.site_id = x.s and e.event = 'covered' order by random() limit 1;
            if q.u is not null then
              perform pg_temp.como(q.u);
              begin
                j := public.shift_cover_arrive(q.sh, 14.6, -90.5, 10, false, null,
                       jsonb_build_object('id', gen_random_uuid(), 'at', clock_timestamp() - interval '15 minutes'),
                       jsonb_build_object('sent', clock_timestamp()));
              exception when others then
                v := sqlstate || '|' || sqlerrm;
              end;
              reset role;
              v_log := v_log || format(' %s:llegó-atrasado(%s)', v_paso, coalesce(left(v, 5), 'ok'));
            end if;
          end if;
        elsif v_act = 11 then
          -- el relevo recibe el puesto (si hay relevo en esta ronda)
          if v_turno is not null then
            insert into public.guard_sites (guard_id, site_id, company_id)
            select sh.guard_id, x.s, co from public.shifts sh where sh.id = v_turno on conflict do nothing;
            v := pg_temp.recibe((select sh.guard_id from public.shifts sh where sh.id = v_turno), x.garita);
            v_log := v_log || format(' %s:recibe(%s)', v_paso, coalesce(left(v, 5), 'ok'));
          end if;
        elsif v_act = 12 then
          -- el puesto deja de pedir guarda a esta hora (su horario es más tarde); con turnos por venir la base no lo deja
          if not exists (select 1 from public.shifts sh where sh.post_id = x.garita and not sh.cancelled and sh.ends_at > now() and coalesce(sh.notes, '') not like 'Cobertura:%') then
            update public.site_posts set cover_from = ((now() + interval '3 hours') at time zone private.photo_tz())::time,
                                         cover_to = ((now() + interval '4 hours') at time zone private.photo_tz())::time where id = x.garita;
            v_log := v_log || format(' %s:cierra', v_paso);
          end if;
        elsif v_act = 9 then
          -- pasa el tiempo: poco, o lo bastante para que venza la hora de llegada
          perform pg_temp.pasan(x.s, (array[1, 20, 70])[1 + floor(random() * 3)::int]);
          v_log := v_log || format(' %s:pasan', v_paso);
        else
          -- termina (o cancelan) el turno que alguien iba a cubrir
          select w.* into q from pg_temp.van(x.s, x.garita) w order by random() limit 1;
          if q.sh is not null then
            if random() < 0.5 then
              update public.shifts set cancelled = true where id = q.sh;
              v_log := v_log || format(' %s:cancelan', v_paso);
            else
              begin
                update public.shifts set starts_at = least(starts_at, now() - interval '2 minutes'), ends_at = now() - interval '1 minute' where id = q.sh;
                v_log := v_log || format(' %s:termina', v_paso);
              exception when exclusion_violation then
                -- esa persona ya tiene otro turno terminado a esa misma hora en esta prueba: se cancela
                update public.shifts set cancelled = true where id = q.sh;
                v_log := v_log || format(' %s:cancelan', v_paso);
              end;
            end if;
          end if;
        end if;
        v_pasos := v_pasos + 1;
        -- I6: un rechazo se dice en palabras (dato inválido, sin permiso, "ya va alguien"); cualquier otro error es una falla.
        if v is not null and left(v, 5) not in ('22023', '42501', 'CV001', 'P0001') then
          v_mal := coalesce(v_mal, format('I6 ronda %s paso %s: %s ·%s', v_ronda, v_paso, v, v_log));
        end if;
        perform pg_temp.relojes();
        perform pg_temp.pasan(x.s, 1);
        -- I1
        select count(*) into v_n from public.alerts al
         where al.site_id = x.s and al.attend_state = 'en_camino' and al.attend_how = 'cubre' and al.resolved_at is null and al.case_state <> 'closed'
           and not private.alert_cause_over(al)
           and not exists (select 1 from private.post_on_way(al.site_id, al.post_id) o where not o.late);
        if v_n > 0 then v_mal := coalesce(v_mal, format('I1 ronda %s paso %s: alerta "en camino" sin nadie yendo ·%s', v_ronda, v_paso, v_log)); end if;
        -- I2
        for a in select (e ->> 'ev')::uuid as ev, (e ->> 'u')::uuid as u from jsonb_array_elements(v_antes) e loop
          if not exists (select 1 from pg_temp.van(x.s, x.garita) w where w.ev = a.ev)
             and not exists (select 1 from public.shift_events ar where ar.event = 'cover_arrived' and ar.ref_id = a.ev)
             and not exists (select 1 from public.shift_events ce where ce.event = 'cover_ended' and ce.ref_id = a.ev and ce.actor_id = a.u)
             and not exists (select 1 from public.push_outbox o where o.user_id = a.u
                               and (o.dedupe_key = 'cover_off:' || a.ev::text or o.dedupe_key = 'cover_lapsed:' || a.ev::text
                                    or o.dedupe_key like 'cover_kept:' || a.ev::text || ':%'
                                    -- un guarda recibió el puesto y lo liberó: "✅ X ya está en el sitio… queda libre"
                                    or o.title like '✅ % ya está en %' and o.body like '%queda libre%')) then
            v_mal := coalesce(v_mal, format('I2 ronda %s paso %s: %s dejó de ir sin aviso ·%s', v_ronda, v_paso,
                       (select full_name from public.profiles where id = a.u), v_log));
          end if;
        end loop;
        -- I3
        select count(*) into v_n from public.alerts al
         where al.site_id = x.s and al.source in ('relief', 'late_start') and al.attend_state = 'tarde' and al.resolved_at is null
           and al.case_state <> 'closed' and not private.alert_cause_over(al)
           and (al.step is null or private.alert_hold(al) is not null and private.post_needs_guard(al.post_id));
        if v_n > 0 then v_mal := coalesce(v_mal, format('I3 ronda %s paso %s: roja de "ya no va nadie" callada ·%s', v_ronda, v_paso, v_log)); end if;
        -- I4
        select count(*) into v_n from pg_temp.van(x.s, x.garita);
        if v_n > v_cupo then v_mal := coalesce(v_mal, format('I4 ronda %s paso %s: van %s y el cupo es %s ·%s', v_ronda, v_paso, v_n, v_cupo, v_log)); end if;
        -- I5
        select count(*) into v_n from unnest(gente) g
         where exists (select 1 from pg_temp.van(x.s, x.garita) w where w.u = g)
               is distinct from exists (select 1 from private.cover_on_way(g) c where c.site_id = x.s);
        if v_n > 0 then v_mal := coalesce(v_mal, format('I5 ronda %s paso %s: el puesto y la pantalla de la persona no dicen lo mismo ·%s', v_ronda, v_paso, v_log)); end if;
        -- I7
        select count(*) into v_n from public.alerts al
         where al.site_id = x.s and al.source in ('relief', 'late_start') and al.cover_state = 'tarde' and al.resolved_at is null
           and al.case_state <> 'closed'
           and exists (select 1 from private.post_guards(x.garita) g where g.counts and (g.ends_at is null or g.ends_at > now()));
        if v_n > 0 then v_mal := coalesce(v_mal, format('I7 ronda %s paso %s: roja "ya no va nadie" con un guarda que recibió el puesto ·%s', v_ronda, v_paso, v_log)); end if;
        -- I8
        if not private.post_needs_guard(x.garita)
           and (select count(*) from public.alert_messages m where m.site_id = x.s and m.body like 'Vuelve a rojo:%') > v_rojas then
          v_mal := coalesce(v_mal, format('I8 ronda %s paso %s: volvió a rojo un puesto que ya no pide guarda ·%s', v_ronda, v_paso, v_log));
        end if;
        -- I9
        if exists (select 1 from private.post_guards(x.garita) g where g.counts)
           and (select count(*) from public.alert_messages m where m.site_id = x.s and m.body like '%sigue sin guarda%') > v_dicen then
          v_mal := coalesce(v_mal, format('I9 ronda %s paso %s: dice "sigue sin guarda" con un guarda en el puesto ·%s', v_ronda, v_paso, v_log));
        end if;
      end loop;
      v_rondas := v_rondas + 1;
    end loop;
    r := pg_temp.t(r, format('AZ puesto de %s: 12 rondas de 14 pasos al azar, las 9 reglas se cumplen después de cada paso%s', v_cupo,
                             coalesce(' (' || v_mal || ')', '')), v_mal is null);
  end loop;
  r := pg_temp.t(r, format('AZ se corrieron %s pasos en %s rondas', v_pasos, v_rondas), v_pasos = 336);
  raise exception E'\nINFORME:%', r;
end $$;
