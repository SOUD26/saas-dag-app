-- Prueba: evidencia honesta. Hora del teléfono que no se puede comprobar, ronda que no se cierra con hora vieja,
-- GPS falso (roja) e impreciso (amarilla), evidencia de ingresos/pánico, y "fue un error" del pánico.
-- Se deshace al final.
do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid(); sa uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); pt uuid := gen_random_uuid(); rd uuid := gen_random_uuid(); rd2 uuid := gen_random_uuid();
  sc1 uuid := gen_random_uuid(); sc2 uuid := gen_random_uuid(); sc3 uuid := gen_random_uuid(); sc4 uuid := gen_random_uuid();
  pe uuid := gen_random_uuid(); ev1 uuid := gen_random_uuid(); ev2 uuid := gen_random_uuid(); ev3 uuid := gen_random_uuid();
  b1 uuid := gen_random_uuid();
  r text := ''; uid uuid; j jsonb; n int; x record; t timestamptz; ok boolean;
begin
  insert into public.companies (id, name) values (co, 'Empresa Evidencia');
  insert into public.company_modules (company_id, module, enabled)
  select co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, sup, g, sa] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin Ev', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup Ev', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Ev', null, 'evid1'),
    (sa, null, 'super_admin', 'Super Ev', sa || '@prueba.invalid', null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa Ev', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '1 hour', now() + interval '6 hours');
  insert into public.patrol_points (id, company_id, site_id, name, code) values (pt, co, s, 'Portón', 'CODIGOPRUEBA00001');
  insert into public.patrol_rounds (id, company_id, site_id, due_at, expires_at, status)
  values (rd, co, s, now() - interval '30 minutes', now() + interval '30 minutes', 'pending');

  -- E1 la hora del teléfono no se inventa (docs/disenos/la-hora-del-toque.md)
  select h.at into t from private.note_hour(now() - interval '3 hours') h where not h.sure;
  r := r || ' | E1 hora de hace 3 h se conserva, sin comprobar: ' || case when t = now() - interval '3 hours' then 'ok' else 'FALLA ' || coalesce(t::text, 'segura') end;
  r := r || ' | E2 hora de hace 1 h se respeta: ' || case when (select h.sure and h.at = now() - interval '1 hour' from private.note_hour(now() - interval '1 hour') h) then 'ok' else 'FALLA' end;

  -- E3 escaneo con hora de hace 3 h: no cierra la ronda, queda por revisar
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.patrol_scan(sc1, 'CODIGOPRUEBA00001', 14.6, -90.5, now() - interval '3 hours', null, 10, false);
  reset role;
  select * into x from public.patrol_rounds where id = rd;
  r := r || ' | E3 hora vieja no cierra la ronda: ' || case when x.status = 'pending' and (j ->> 'review')::boolean then 'ok' else 'FALLA ' || x.status end;
  select count(*) into n from public.alerts where source = 'round' and source_id = sc1 and severity = 'orange' and title like '%hora por revisar%';
  r := r || ' | E4 queda alerta naranja por revisar: ' || case when n = 1 then 'ok' else 'FALLA' end;

  -- E5 escaneo con GPS falso: roja y no cuenta
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.patrol_scan(sc2, 'CODIGOPRUEBA00001', 14.6, -90.5, now(), null, 5, true);
  reset role;
  select * into x from public.patrol_rounds where id = rd;
  select count(*) into n from public.alerts where source = 'round' and source_id = sc2 and severity = 'red';
  r := r || ' | E5 GPS falso: roja y la ronda sigue abierta: ' || case when n = 1 and x.status = 'pending' then 'ok' else 'FALLA' end;

  -- E6 escaneo imprecisa: amarilla; escaneo bueno a tiempo cierra
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.patrol_scan(sc3, 'CODIGOPRUEBA00001', 14.6, -90.5, now(), null, 250, false);
  reset role;
  select count(*) into n from public.alerts where source = 'round' and source_id = sc3 and severity = 'yellow';
  select * into x from public.patrol_rounds where id = rd;
  r := r || ' | E6 imprecisa (>100 m): amarilla: ' || case when n = 1 then 'ok' else 'FALLA' end;
  r := r || ' | E7 escaneo a tiempo (aun impreciso) cierra la ronda pendiente: ' || case when x.status = 'done' then 'ok' else 'FALLA ' || x.status end;

  -- E8 ronda ya vencida: escaneo completo tardío NO resuelve la alerta ni escribe "Sistema"
  insert into public.patrol_rounds (id, company_id, site_id, due_at, expires_at, status, closed_at)
  values (rd2, co, s, now() - interval '90 minutes', now() - interval '60 minutes', 'missed', now());
  insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, kind)
  values (co, s, 'round', rd2, 'orange', 'Ronda no hecha', 'Ronda de prueba', 'ronda_no_hecha');
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.patrol_scan(sc4, 'CODIGOPRUEBA00001', 14.6, -90.5, now() - interval '70 minutes', null, 8, false);
  reset role;
  select * into x from public.alerts where source = 'round' and source_id = rd2;
  r := r || ' | E8 ronda vencida: alerta sigue abierta, sin "Sistema", por revisar: ' ||
       case when x.resolved_at is null and coalesce(x.resolved_name, '') <> 'Sistema' and x.detail like '%por revisar%' then 'ok' else 'FALLA' end;
  select * into x from public.patrol_rounds where id = rd2;
  r := r || ' | E9 la ronda vencida sigue vencida: ' || case when x.status = 'missed' then 'ok' else 'FALLA ' || x.status end;

  -- E10 evidencia de un ingreso con GPS falso: roja visible; y mismo id no duplica
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  ok := public.record_location_evidence(ev1, 'entry', gen_random_uuid(), s, 14.6, -90.5, 8, true, now());
  reset role;
  select count(*) into n from public.alerts where source = 'other' and site_id = s and severity = 'red' and title = 'Ubicación falsa detectada';
  r := r || ' | E10 ingreso con GPS falso: alerta roja: ' || case when ok and n = 1 then 'ok' else 'FALLA' end;
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  ok := public.record_location_evidence(ev1, 'entry', null, s, 14.6, -90.5, 8, true, now());
  reset role;
  select count(*) into n from public.location_evidence where id = ev1;
  r := r || ' | E11 mismo id no se duplica: ' || case when not ok and n = 1 then 'ok' else 'FALLA' end;

  -- E12 precisión mala: amarilla; precisión buena: nada
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.record_location_evidence(ev2, 'photo', null, s, 14.6, -90.5, 300, false, now());
  perform public.record_location_evidence(ev3, 'arrival', null, s, 14.6, -90.5, 12, false, now());
  reset role;
  select count(*) into n from public.alerts where source = 'other' and site_id = s and severity = 'yellow' and title = 'Ubicación imprecisa';
  r := r || ' | E12 precisión >100 m: una amarilla: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;

  -- E13 el latido guarda isMocked y precisión; con GPS falso no afirma "dentro del perímetro"
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(b1, now(), 14.6, -90.5, 6, 50, false, '{"location":"ok","gps_on":true}', true);
  reset role;
  select * into x from public.guard_beats where id = b1;
  r := r || ' | E13 latido guarda GPS falso y precisión: ' || case when x.is_mocked and x.accuracy_m = 6 and x.inside_site is null then 'ok' else 'FALLA' end;

  -- E14 un latido que dice ser de hace 5 h cuenta como de ahora: quien acaba de hablar está vivo
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.guard_beat(gen_random_uuid(), now() - interval '5 hours', 14.6, -90.5, 6, 50, false, '{}');
  reset role;
  select count(*) into n from public.guard_beats where happened_at < now();
  r := r || ' | E14 latido retro-datado vale la hora de entrada: ' || case when n = 0 then 'ok' else 'FALLA' end;

  -- E15 pánico: "fue un error" se anota y NO cierra ni baja la alerta
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.trigger_panic(pe, s, null, 14.6, -90.5, now());
  ok := public.panic_guard_cancel(pe);
  reset role;
  select * into x from public.alerts where source = 'panic' and source_id = pe;
  r := r || ' | E15 pánico cancelado: alerta sigue roja y abierta con nota: ' ||
       case when ok and x.severity = 'red' and x.resolved_at is null and x.detail like '%fue un error%' then 'ok' else 'FALLA' end;
  select * into x from public.panic_events where id = pe;
  r := r || ' | E16 el evento de cancelación queda anotado: ' || case when x.guard_cancel_at is not null and x.closed_at is null then 'ok' else 'FALLA' end;

  -- E17 solo quien lo envió puede marcar "fue un error"
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  ok := true;
  begin perform public.panic_guard_cancel(pe); ok := false; exception when insufficient_privilege then null; end;
  reset role;
  r := r || ' | E17 otro usuario no puede cancelar: ' || case when ok then 'ok' else 'FALLA' end;

  -- E18 contactos de SMS del pánico: el supervisor recibe a los administradores, no a sí mismo
  update public.profiles set phone = '55501111' where id = adm;
  update public.profiles set phone = '55502222' where id = sup;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.panic_sms_contacts(s);
  reset role;
  r := r || ' | E18 contactos SMS sin quien envía: ' || case when jsonb_array_length(j) = 1 and j -> 0 ->> 'phone' = '55501111' then 'ok' else 'FALLA ' || j::text end;

  -- E19 fallos de la app: se guardan agrupados, con tope, y el guarda no los puede leer
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.report_app_error('abc1234', 'android', 'panico', 'Bad state: algo', 'stack1');
  perform public.report_app_error('abc1234', 'android', 'panico', 'Bad state: algo', 'stack2');
  ok := true;
  begin perform public.app_errors_overview(); ok := false; exception when insufficient_privilege then null; end;
  reset role;
  r := r || ' | E19 el guarda no ve los fallos: ' || case when ok then 'ok' else 'FALLA' end;
  -- La tarjeta "Fallos de la app" es herramienta técnica del súper admin: el administrador de la empresa ya no la ve.
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  ok := true;
  begin perform public.app_errors_overview(); ok := false; exception when insufficient_privilege then null; end;
  reset role;
  r := r || ' | E20a el admin de la empresa ya no ve los fallos: ' || case when ok then 'ok' else 'FALLA' end;
  perform set_config('request.jwt.claims', json_build_object('sub', sa, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.app_errors_overview();
  reset role;
  select (e ->> 'n')::int into n from jsonb_array_elements(j) e where e ->> 'message' = 'Bad state: algo' and e ->> 'area' = 'panico' limit 1;
  r := r || ' | E20 súper admin ve el fallo agrupado (2 veces): ' || case when n = 2 then 'ok' else 'FALLA ' || j::text end;
  insert into public.app_errors (company_id, user_id, fp, message, created_at) values (co, g, 'x', 'viejo', now() - interval '31 days');
  perform private.app_errors_cleanup();
  select count(*) into n from public.app_errors where fp = 'x';
  r := r || ' | E21 a los 30 días se borran: ' || case when n = 0 then 'ok' else 'FALLA' end;

  raise exception 'INFORME evidencia honesta:%', r;
end $$;
