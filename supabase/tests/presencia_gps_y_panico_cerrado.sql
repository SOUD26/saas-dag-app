-- Prueba: alertas de presencia del guarda (GPS apagado, fuera del perímetro, sin señales) con su ciclo completo
-- sin duplicar, y pánico que se cierra junto con su caso. Se deshace al final. Esperado: todo "ok".
\ir dos_conexiones/comun/cupo_de_dos.sql
do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  otro uuid := gen_random_uuid(); pe uuid := gen_random_uuid(); pe2 uuid := gen_random_uuid();
  r text := ''; n int; uid uuid; x record; a record; nalerts int;
  ok_perms text := '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}';
  off_perms text := '{"location":"denied","gps_on":false,"notifications":true,"battery_ok":true}';
begin
  insert into public.companies (id, name) values (co, 'Empresa Presencia');
  foreach uid in array array[adm, sup, g, otro] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin P', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup P', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda P', null, 'presencia1'),
    (otro, co, 'guard', 'Guarda Otro P', null, 'presencia2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  -- El supervisor tiene dónde oír: si no, la alerta sube al administrador al nacer y entonces solo la cierra una persona.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita P');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '1 hour', now() + interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '1 hour');
  delete from public.push_outbox where company_id = co;
  -- G1..G9 mueven el reloj a mano: el disparador de cada latido se apaga aquí y se prueba aparte (I1..I4)
  alter table public.guard_presence disable trigger trg_presence_on_beat;

  -- G1 GPS apagado: el servidor anota desde cuándo; a los 6 min nace UNA alerta naranja
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(gen_random_uuid(), now(), null, null, null, 70, false, off_perms::jsonb);
  reset role;
  update public.guard_presence set no_gps_since = now() - interval '6 minutes', last_beat_at = now() - interval '1 minute' where guard_id = g;
  n := private.presence_tick();
  select count(*) into nalerts from public.alerts where source = 'presence' and guard_id = g;
  r := r || ' | G1 GPS apagado 6 min: una alerta naranja: ' ||
       case when n = 1 and nalerts = 1 and (select severity = 'orange' and title = 'Guarda sin ubicación' from public.alerts where source = 'presence' and guard_id = g)
            then 'ok' else 'FALLA n=' || n end;
  r := r || ' | G1b el supervisor la recibe por aviso: ' ||
       case when exists (select 1 from public.push_outbox where company_id = co and user_id = sup) then 'ok' else 'FALLA' end;

  -- G2 el reloj corre otra vez: no se duplica
  n := private.presence_tick();
  select count(*) into nalerts from public.alerts where source = 'presence' and guard_id = g;
  r := r || ' | G2 sin duplicar: ' || case when n = 0 and nalerts = 1 then 'ok' else 'FALLA n=' || n || ' alertas=' || nalerts end;

  -- G3 a los 11 min sube a roja la MISMA alerta
  update public.guard_presence set no_gps_since = now() - interval '11 minutes' where guard_id = g;
  -- (el tiempo no avanza dentro de la prueba: se mueve el inicio y la llave de la misma alerta)
  update public.alerts set source_id = md5('presence|gps|' || g::text || '|' || extract(epoch from (select no_gps_since from public.guard_presence where guard_id = g))::bigint::text)::uuid where source = 'presence' and guard_id = g and title = 'Guarda sin ubicación';
  delete from public.push_outbox where company_id = co;
  n := private.presence_tick();
  select count(*) into nalerts from public.alerts where source = 'presence' and guard_id = g;
  r := r || ' | G3 sube a roja la misma alerta: ' ||
       case when nalerts = 1 and (select severity = 'red' from public.alerts where source = 'presence' and guard_id = g)
                 and exists (select 1 from public.push_outbox where company_id = co and user_id = sup) then 'ok' else 'FALLA' end;
  delete from public.push_outbox where company_id = co;
  n := private.presence_tick();
  r := r || ' | G3b roja no avisa dos veces: ' || case when not exists (select 1 from public.push_outbox where company_id = co) then 'ok' else 'FALLA' end;

  -- G4 vuelve el GPS: la alerta se cierra sola con nota
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(gen_random_uuid(), now() + interval '1 second', 14.6001, -90.5001, 10, 70, false, ok_perms::jsonb);
  reset role;
  n := private.presence_tick();
  r := r || ' | G4 al volver el GPS se cierra sola: ' ||
       case when (select reviewed_at is not null and review_note is not null from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda sin ubicación')
            and (select no_gps_since is null from public.guard_presence where guard_id = g) then 'ok' else 'FALLA' end;

  -- Otro guarda sigue en el puesto: aquí se prueba la alerta de este guarda. Si quedara vacío sería "Puesto sin guarda" (R19).
  update public.site_posts set guards_required = 2, guards_on_duty = 2 where id = po;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', otro, now() - interval '1 hour');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, perms)
  values (otro, co, s, now(), now(), 14.6, -90.5, 80, true, ok_perms::jsonb);
  -- G5 fuera del perímetro (latido a 11 km): a los 7 min naranja, a los 11 roja
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(gen_random_uuid(), now() + interval '2 seconds', 14.7, -90.6, 10, 70, false, ok_perms::jsonb);
  reset role;
  n := private.presence_tick();
  r := r || ' | G5a recién salió: todavía sin alerta: ' || case when not exists (select 1 from public.alerts where source = 'presence' and title = 'Guarda fuera del puesto') then 'ok' else 'FALLA' end;
  update public.guard_presence set outside_since = now() - interval '7 minutes', last_beat_at = now() - interval '1 minute' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | G5b 7 min afuera: naranja: ' || case when (select severity = 'orange' from public.alerts where source = 'presence' and title = 'Guarda fuera del puesto') then 'ok' else 'FALLA' end;
  update public.guard_presence set outside_since = now() - interval '11 minutes' where guard_id = g;
  -- (el tiempo no avanza dentro de la prueba: se mueve el inicio y la llave de la misma alerta)
  update public.alerts set source_id = md5('presence|outside|' || g::text || '|' || extract(epoch from (select outside_since from public.guard_presence where guard_id = g))::bigint::text)::uuid where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto';
  n := private.presence_tick();
  select count(*) into nalerts from public.alerts where source = 'presence' and title = 'Guarda fuera del puesto';
  r := r || ' | G5c 11 min afuera: la misma sube a roja: ' || case when nalerts = 1 and (select severity = 'red' from public.alerts where source = 'presence' and title = 'Guarda fuera del puesto') then 'ok' else 'FALLA' end;

  -- G6 regresa al sitio: se cierra
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(gen_random_uuid(), now() + interval '3 seconds', 14.6, -90.5, 10, 70, false, ok_perms::jsonb);
  reset role;
  n := private.presence_tick();
  r := r || ' | G6 regresa al sitio: se cierra: ' || case when (select reviewed_at is not null from public.alerts where source = 'presence' and title = 'Guarda fuera del puesto') then 'ok' else 'FALLA' end;

  -- G7 sin señales: 16 min naranja, 31 min roja, un latido nuevo la cierra
  update public.guard_presence set last_beat_at = now() - interval '16 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | G7a 16 min sin latido: naranja: ' || case when (select severity = 'orange' and reviewed_at is null from public.alerts where source = 'presence' and title = 'Sin señales del guarda') then 'ok' else 'FALLA' end;
  update public.guard_presence set last_beat_at = now() - interval '31 minutes' where guard_id = g;
  -- (el tiempo no avanza dentro de la prueba: se mueve el inicio y la llave de la misma alerta)
  update public.alerts set source_id = md5('presence|silent|' || g::text || '|' || extract(epoch from (select last_beat_at from public.guard_presence where guard_id = g))::bigint::text)::uuid where source = 'presence' and guard_id = g and title = 'Sin señales del guarda';
  n := private.presence_tick();
  select count(*) into nalerts from public.alerts where source = 'presence' and title = 'Sin señales del guarda';
  r := r || ' | G7b 31 min: la misma sube a roja: ' || case when nalerts = 1 and (select severity = 'red' from public.alerts where source = 'presence' and title = 'Sin señales del guarda') then 'ok' else 'FALLA' end;
  update public.guard_presence set last_beat_at = now() where guard_id = g;
  n := private.presence_tick();
  r := r || ' | G7c vuelve la señal: se cierra: ' || case when (select reviewed_at is not null from public.alerts where source = 'presence' and title = 'Sin señales del guarda') then 'ok' else 'FALLA' end;

  -- G8 entrega el puesto: ya no está de turno, la alerta de silencio abierta se cierra y no nace otra
  delete from public.alerts where source = 'presence';
  update public.guard_presence set last_beat_at = now() - interval '20 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | G8a calla 20 min: alerta: ' || case when (select count(*) = 1 and bool_and(reviewed_at is null) from public.alerts where source = 'presence' and title = 'Sin señales del guarda') then 'ok' else 'FALLA' end;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'delivery', g, now());
  update public.guard_presence set last_beat_at = now() - interval '50 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | G8b entregó el puesto: se cierra y no nace otra: ' ||
       case when (select count(*) = 1 and bool_and(reviewed_at is not null) from public.alerts where source = 'presence' and title = 'Sin señales del guarda') then 'ok' else 'FALLA' end;

  -- G9 recepción reciente: lo que pasó ANTES de recibir el puesto no genera alerta
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '2 minutes');
  update public.guard_presence set last_beat_at = now() - interval '50 minutes', no_gps_since = now() - interval '50 minutes' where guard_id = g;
  delete from public.alerts where source = 'presence';
  n := private.presence_tick();
  r := r || ' | G9 recién recibió el puesto: nada que reclamar: ' || case when not exists (select 1 from public.alerts where source = 'presence') then 'ok' else 'FALLA' end;

  -- I1..I4 GPS apagado inmediato: el disparador de cada latido revisa al instante
  alter table public.guard_presence enable trigger trg_presence_on_beat;
  delete from public.post_handovers where kind = 'delivery' and actor_id = g;   -- vuelve a estar de turno
  update public.post_handovers set created_at = now() - interval '1 hour' where kind = 'reception' and actor_id = g; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
  delete from public.alerts where source = 'presence';
  delete from public.guard_presence where guard_id = g;
  delete from public.guard_beats where guard_id = g;
  delete from public.push_outbox where company_id = co;
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(gen_random_uuid(), now(), null, null, null, 70, false, off_perms::jsonb);
  reset role;
  r := r || ' | I1 apenas se apaga (<30 s) no hay alerta aún: ' || case when not exists (select 1 from public.alerts where source = 'presence') then 'ok' else 'FALLA' end;
  -- el latido de confirmación llega ~35 s después, con el GPS todavía apagado
  update public.guard_presence set no_gps_since = now() - interval '35 seconds' where guard_id = g;
  r := r || ' | I2 a los 35 s nace la alerta naranja sin esperar el reloj, y avisa al supervisor: ' ||
       case when (select count(*) = 1 and bool_and(severity = 'orange' and title = 'Guarda sin ubicación') from public.alerts where source = 'presence' and guard_id = g)
                 and exists (select 1 from public.push_outbox where company_id = co and user_id = sup) then 'ok' else 'FALLA' end;
  -- el guarda reactiva la ubicación: la alerta se cierra en el mismo latido
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 5, 69, false, ok_perms::jsonb);
  reset role;
  r := r || ' | I3 al reactivar, la alerta se quita al instante con nota de hora: ' ||
       case when exists (select 1 from public.alerts where source = 'presence' and guard_id = g and reviewed_at is not null
                          and review_note like 'Resuelta sola: sin ubicación de % a % (%)%') then 'ok' else 'FALLA' end;
  r := r || ' | I4 sin duplicados y sin alerta abierta: ' ||
       case when (select count(*) from public.alerts where source = 'presence' and guard_id = g) = 1
                 and not exists (select 1 from public.alerts where source = 'presence' and guard_id = g and reviewed_at is null) then 'ok' else 'FALLA' end;
  alter table public.guard_presence disable trigger trg_presence_on_beat;

  -- P1 pánico: atender, vuelve a sonar sin llegada, el admin cierra el caso => el pánico se cierra y no suena más
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.trigger_panic(pe, s, null, 14.6, -90.5, now());
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.attend_panic(pe, now() + interval '5 minutes');
  reset role;
  update public.panic_events set help_eta = now() - interval '1 minute' where id = pe;
  n := private.panic_help_tick();
  r := r || ' | P1 sin llegada vuelve a sonar (reapertura): ' ||
       case when n = 1 and (select reopen_count = 1 and attended_at is null and closed_at is null from public.panic_events where id = pe) then 'ok' else 'FALLA n=' || n end;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.case_close((select id from public.alerts where source = 'panic' and source_id = pe), 'justified', null, 'Falsa alarma');
  reset role;
  r := r || ' | P2 el admin cierra el caso: el pánico queda cerrado: ' ||
       case when (select closed_at is not null from public.panic_events where id = pe) then 'ok' else 'FALLA' end;
  update public.panic_events set attended_at = now(), attended_by = sup, attended_name = 'Sup P', help_eta = now() - interval '5 minutes', help_arrived_at = null where id = pe;
  n := private.panic_help_tick();
  r := r || ' | P3 cerrado no vuelve a sonar: ' || case when n = 0 and (select attended_at is not null and reopen_count = 1 from public.panic_events where id = pe) then 'ok' else 'FALLA n=' || n end;
  update public.panic_events set attended_at = null, attended_by = null, attended_name = null, escalated_at = null, created_at = now() - interval '5 minutes', happened_at = now() - interval '5 minutes' where id = pe;
  n := private.panic_admin_tick();
  r := r || ' | P4 cerrado no escala a la administración: ' || case when n = 0 then 'ok' else 'FALLA n=' || n end;

  -- P5 otro camino de cierre (marcar la alerta resuelta) también cierra el pánico
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.trigger_panic(pe2, s, null, 14.6, -90.5, now());
  reset role;
  -- Lo resuelve el administrador: quien envió el pánico no lo cierra (panico_propio_no_se_atiende.sql).
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  update public.alerts set resolved_at = now(), resolved_by = adm where source = 'panic' and source_id = pe2;
  r := r || ' | P5 cualquier camino de cierre cierra el pánico: ' || case when (select closed_at is not null from public.panic_events where id = pe2) then 'ok' else 'FALLA' end;

  raise exception 'INFORME presencia y pánico:%', r;
end $$;
