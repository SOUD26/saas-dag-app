-- Prueba: latido del teléfono del guarda. Solo guarda durante el turno, sin coordenadas en el historial,
-- idempotente, un latido viejo no pisa al nuevo, y cada rol ve solo lo suyo. Se deshace al final.
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  b1 uuid := gen_random_uuid(); b2 uuid := gen_random_uuid(); b3 uuid := gen_random_uuid(); b4 uuid := gen_random_uuid();
  r text := ''; uid uuid; j jsonb; n int; n2 int; x record; ok boolean;
begin
  insert into public.companies (id, name) values (co, 'Empresa Latido'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, sup, sup2, g, g2, adm2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin Latido', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup Con Sitio', sup || '@prueba.invalid', null),
    (sup2, co, 'supervisor', 'Sup Sin Sitio', sup2 || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'latido1'),
    (g2, co, 'guard', 'Guarda Dos', null, 'latido2'),
    (adm2, co2, 'company_admin', 'Admin Otra', adm2 || '@prueba.invalid', null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100), (s2, co2, 'Otra', 14.7, -90.6, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s, co);
  -- g tiene turno ahora; g2 no tiene ninguno
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at)
  values (co, s, g, now() - interval '1 hour', now() + interval '6 hours');

  -- E1 guarda con turno, dentro del perímetro: se guarda
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_beat(b1, now(), 14.6001, -90.5001, 12, 80, false, '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}');
  reset role;
  r := r || ' | E1 con turno se guarda: ' || case when (j ->> 'stored')::boolean then 'ok' else 'FALLA ' || j::text end;
  select * into x from public.guard_presence where guard_id = g;
  r := r || ' | E2 dentro del perímetro y batería: ' || case when x.inside_site and x.battery_pct = 80 and x.site_id = s then 'ok' else 'FALLA' end;

  -- E3 el historial NO guarda coordenadas (la tabla ni tiene columnas de lat/lng)
  select count(*) into n from information_schema.columns
   where table_schema = 'public' and table_name = 'guard_beats' and column_name in ('lat', 'lng');
  r := r || ' | E3 historial sin coordenadas: ' || case when n = 0 then 'ok' else 'FALLA' end;

  -- E4 idempotente: el mismo id no duplica
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_beat(b1, now(), 14.6001, -90.5001, 12, 80, false, '{}');
  reset role;
  select count(*) into n from public.guard_beats where id = b1;
  r := r || ' | E4 mismo id no se duplica: ' || case when n = 1 and (j ->> 'already')::boolean then 'ok' else 'FALLA' end;

  -- E5 fuera del perímetro, permisos faltantes
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_beat(b2, now() + interval '1 second', 14.7, -90.5, 30, 15, false, '{"location":"denied","gps_on":true,"notifications":false,"battery_ok":false}');
  reset role;
  select * into x from public.guard_presence where guard_id = g;
  r := r || ' | E5 fuera del perímetro: ' || case when x.inside_site = false and x.distance_m > 1000 and x.battery_pct = 15 then 'ok' else 'FALLA' end;

  -- E6 un latido viejo que llega tarde no pisa al nuevo
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_beat(b3, now() - interval '20 minutes', 14.6, -90.5, 5, 99, false, '{}');
  reset role;
  select * into x from public.guard_presence where guard_id = g;
  r := r || ' | E6 latido viejo no pisa al nuevo: ' || case when x.battery_pct = 15 then 'ok' else 'FALLA ' || x.battery_pct end;

  -- E7 guarda sin turno: no se guarda nada (ni ubicación)
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_beat(b4, now(), 14.6, -90.5, 5, 50, false, '{}');
  reset role;
  select count(*) into n from public.guard_presence where guard_id = g2;
  select count(*) into n2 from public.guard_beats where guard_id = g2;
  r := r || ' | E7 sin turno no se guarda nada: ' || case when n = 0 and n2 = 0 and (j ->> 'off_turn')::boolean then 'ok' else 'FALLA ' || j::text end;

  -- E8 el teléfono no puede leer ni escribir las tablas directo
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin perform 1 from public.guard_presence; ok := false; exception when insufficient_privilege then ok := true; end;
  begin delete from public.guard_beats; ok := ok and false; exception when insufficient_privilege then ok := ok and true; end;
  reset role;
  r := r || ' | E8 tablas cerradas al teléfono: ' || case when ok then 'ok' else 'FALLA' end;

  -- E9 tablero: admin y supervisor del sitio ven; los "faltantes" salen en texto
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.site_guard_presence(s);
  reset role;
  r := r || ' | E9 admin ve el latido y qué permisos faltan: ' || case when jsonb_array_length(j) = 1 and j -> 0 -> 'missing' = '["ubicación","avisos","batería sin límite"]'::jsonb then 'ok' else 'FALLA ' || j::text end;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.site_guard_presence(s);
  reset role;
  r := r || ' | E10 supervisor del sitio lo ve: ' || case when jsonb_array_length(j) = 1 then 'ok' else 'FALLA' end;

  -- E11 supervisor de otro sitio, admin de otra empresa y guarda NO lo ven
  ok := true;
  foreach uid in array array[sup2, adm2, g] loop
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin perform public.site_guard_presence(s); ok := false; exception when insufficient_privilege then null; end;
    reset role;
  end loop;
  r := r || ' | E11 sin permiso no lo ve (otro supervisor, otra empresa, guarda): ' || case when ok then 'ok' else 'FALLA' end;

  raise exception 'INFORME latido guarda:%', r;
end $$;
