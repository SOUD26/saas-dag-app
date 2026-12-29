-- Prueba: "Voy a cubrir" desde la alerta (hora estimada, alerta amarilla En camino, vuelve a rojo si no llega, Cubierto al llegar).
-- Corre como cada rol y se deshace al final.
-- Esperado: todo "ok".
\ir replica/con_telefono.sql
do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); g3 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid();
  sh uuid := gen_random_uuid(); sh3 uuid := gen_random_uuid(); sh2 uuid; a2 uuid := gen_random_uuid(); a3 uuid := gen_random_uuid(); ev uuid;
  a1 uuid := gen_random_uuid();
  r text := ''; n int; st text; j jsonb; uid uuid; k int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cubrir');
  foreach uid in array array[adm, sup, mon, g, g2, g3] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Juan Supervisor', sup || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Moni Toreo', mon || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda1'),
    (g2, co, 'guard', 'Guarda Dos', null, 'guarda2'),
    (g3, co, 'guard', 'Guarda Tres', null, 'guarda3');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s, co, 'Casa', 14.6, -90.5, 100), (s2, co, 'Sitio sin turnos', 14.7, -90.6, 100), (s3, co, 'Otro', 14.8, -90.7, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup, s2, co), (sup, s3, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh, co, s, g, now() - interval '1 hour', now() + interval '7 hours');
  r := '';
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh3, co, s3, g3, now() - interval '1 hour', now() + interval '7 hours');
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title, detail, created_at, kind)
  values (a1, co, s, g, 'relief', 'red', 'Puesto sin guarda', 'Se entregó y nadie lo recibió', now() - interval '20 minutes', 'puesto_sin_guarda');
  -- El aviso de que él no inició su turno, junto al caso como lo deja la base cuando el puesto ya tiene alerta.
  insert into public.alert_merged (source, source_id, case_alert, title) values ('late_start', md5(sh || '|late')::uuid, a1, 'El guarda no ha iniciado su turno');
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  values (a3, co, s3, g3, 'late_start', gen_random_uuid(), 'red', 'El guarda no ha iniciado su turno', 'Debía entrar hace una hora', now() - interval '20 minutes', 'no_inicio_turno');

  -- V1 la hora estimada se pasa de la empresa (45 min): se rechaza
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.shift_cover(sh, null, null, 'El guarda no llegó', now() + interval '90 minutes');
    r := r || ' | V1 hora estimada muy lejana rechazada: FALLA';
  exception when others then
    r := r || ' | V1 hora estimada muy lejana rechazada: ' || case when sqlerrm like '%próximos 45 minutos%' then 'ok' else 'FALLA ' || sqlerrm end;
  end;
  -- V2 "Voy a cubrir" con llegada en 20 min
  perform public.shift_cover(sh, null, null, 'El guarda no llegó', now() + interval '20 minutes');
  reset role;
  r := r || ' | V2 la alerta baja a amarillo En camino y sigue abierta: ' ||
       case when (select private.alert_color(alerts) = 'yellow' and cover_state = 'en_camino' and resolved_at is null and case_state <> 'closed'
                         and cover_name = 'Juan Supervisor' and cover_eta > now() + interval '19 minutes' and response_kind = 'on_way'
                    from public.alerts where id = a1) then 'ok' else 'FALLA' end;
  r := r || ' | V3 queda en la conversación (con la hora) y en la bitácora: ' ||
       case when exists (select 1 from public.alert_messages where alert_id = a1 and kind = 'on_way' and body like '%va en camino a cubrir%llega a las%')
             and exists (select 1 from public.site_log where site_id = s and category = 'respuesta' and body like 'Puesto sin guarda%') then 'ok' else 'FALLA' end;
  select count(*) into n from public.push_outbox where user_id in (adm, mon) and body like '%Llega a las%';
  r := r || ' | V4 a administración y monitoreo no les llega otro aviso (se ve en la alerta): ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  r := r || ' | V5 la alerta del guarda de otro sitio sigue roja: ' ||
       case when (select severity = 'red' and cover_state is null from public.alerts where id = a3) then 'ok' else 'FALLA' end;

  -- V6 el mismo supervisor toca otra vez con otra hora: no se duplica el cubrir, cambia la hora
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.shift_cover(sh, null, null, 'El guarda no llegó', now() + interval '30 minutes');
  reset role;
  select count(*) into n from public.shift_events where shift_id = sh and event = 'covered';
  r := r || ' | V6 sin cubrir duplicado y con hora nueva: ' ||
       case when n = 1 and (select cover_eta > now() + interval '29 minutes' from public.alerts where id = a1) then 'ok' else 'FALLA n=' || n end;

  -- V7 el aviso "no ha iniciado su turno" también se queda abierto al cubrir
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.shift_cover(sh3, null, null, 'El guarda no llegó', now() + interval '15 minutes');
  reset role;
  r := r || ' | V7 aviso de turno sin iniciar queda abierto y amarillo: ' ||
       case when (select resolved_at is null and private.alert_color(alerts) = 'yellow' and cover_state = 'en_camino' from public.alerts where id = a3) then 'ok' else 'FALLA' end;

  -- V8 pasa la hora estimada del sitio 1 sin llegar: la MISMA alerta vuelve a rojo y le suena al siguiente, sin caso nuevo
  update public.shift_cover_eta set eta = now() - interval '1 minute'
   where event_id = (select id from public.shift_events where shift_id = sh and event = 'covered');
  perform private.alert_ladder_tick();
  perform private.alert_ladder_tick();
  r := r || ' | V8 vuelve a rojo y sube un paso, a monitoreo: ' ||
       case when (select private.alert_color(alerts) = 'red' and cover_state = 'tarde' and case_state = 'open' and step = 2 and private.alert_unattended(alerts) from public.alerts where id = a1) then 'ok' else 'FALLA' end;
  select count(*) into n from public.alerts where company_id = co and title = 'Dijo que cubría y no ha llegado' and shift_id = sh;
  r := r || ' | V9 sin caso duplicado: ' || case when n = 0 then 'ok' else 'FALLA n=' || n end;
  select count(*) into n from public.alert_messages where alert_id = a1 and body like 'Juan Supervisor iba a llegar a % y no llegó. % Le toca a monitoreo.';
  r := r || ' | V10 avisa una sola vez en la conversación: ' || case when n = 1 then 'ok' else 'FALLA n=' || n end;

  -- V12 llega al sitio con GPS: Cubierto, sigue abierta
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.shift_cover_arrive(sh, 14.6, -90.5);
  reset role;
  r := r || ' | V12 al llegar queda Cubierto y el caso sigue abierto: ' ||
       case when (j ->> 'ok')::boolean and (select cover_state = 'cubierto' and private.alert_color(alerts) = 'yellow' and private.alert_hold(alerts) = 'infinity' and resolved_at is null and case_state <> 'closed' from public.alerts where id = a1) then 'ok' else 'FALLA ' || j::text end;
  r := r || ' | V12b sale de "por atender" del supervisor (pasa al administrador) y queda la ausencia por decidir: ' ||
       case when (select case_state = 'escalated' and suggested_fault = 'absent' and review_pending and guard_id = g from public.alerts where id = a1) then 'ok' else 'FALLA' end;
  select count(*) into n from public.push_outbox where user_id = adm and title like '%falta por decidir%';
  r := r || ' | V12c aviso al administrador, no a monitoreo: ' ||
       case when n >= 1 and not exists (select 1 from public.push_outbox where user_id = mon and title like '%falta por decidir%') then 'ok' else 'FALLA ' || n end;
  -- el administrador puede cerrarla como falta de tipo "ausencia"
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.case_close(a1, 'fault', 'absent', 'No llegó a su turno y no avisó');
    reset role;
    r := r || ' | V12d el administrador cierra como falta de ausencia: ' ||
         case when (select case_state = 'closed' and case_outcome = 'fault' and fault_type = 'absent' from public.alerts where id = a1) then 'ok' else 'FALLA' end;
  exception when others then
    reset role;
    r := r || ' | V12d el administrador cierra como falta de ausencia: FALLA ' || sqlerrm;
  end;
  r := r || ' | V13 la llegada queda en la conversación: ' ||
       case when exists (select 1 from public.alert_messages where alert_id = a1 and body like 'Cubierto:%llegó al sitio%') then 'ok' else 'FALLA' end;
  perform private.alert_ladder_tick();
  select count(*) into n from public.alerts where company_id = co and title = 'Dijo que cubría y no ha llegado';
  r := r || ' | V14 ya llegó: ningún aviso nuevo: ' || case when n = 0 then 'ok' else 'FALLA n=' || n end;

  -- V15 sitio sin turnos con alerta "Puesto sin guarda": turno de cobertura y la alerta se liga
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title, detail, created_at, kind)
  values (a2, co, s2, null, 'relief', 'red', 'Puesto sin guarda', 'Nadie recibió', now() - interval '10 minutes', 'puesto_sin_guarda');
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.site_cover_open(s2, g2, now() + interval '4 hours', 'Nadie llegó al puesto', now() + interval '25 minutes');
  reset role;
  r := r || ' | V15 sitio sin turnos: turno de cobertura y alerta en camino con su hora: ' ||
       case when (select private.alert_color(alerts) = 'yellow' and cover_state = 'en_camino' and cover_name = 'Guarda Dos' and cover_eta is not null from public.alerts where id = a2)
                 and (select count(*) from public.shifts where site_id = s2) = 1 then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
