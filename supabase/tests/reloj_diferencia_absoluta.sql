-- Prueba: el servidor compara la hora del teléfono con la suya (guard_clock_check). Se deshace al final.
-- Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); g uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); sh uuid := gen_random_uuid(); arr uuid;
  r text := ''; j jsonb; n int; st text; uid uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa Reloj');
  foreach uid in array array[g, sup] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (g, co, 'guard', 'Guarda Reloj', null, 'guardareloj'),
    (sup, co, 'supervisor', 'Super Reloj', sup || '@prueba.invalid', null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita');
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh, co, s, g, now() - interval '1 hour', now() + interval '7 hours');
  -- llegada hecha con la app, con la hora del teléfono 20 min atrás (reloj atrasado a propósito)
  arr := private.shift_apply(sh, 'arrival', 'app', now() - interval '20 minutes', g);
  r := 'R0 llegada creada: ' || case when arr is not null then 'ok' else 'FALLA' end;

  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;

  -- R1 reloj bien (diferencia 30 s, y un registro viejo que tardó en subir): no marca
  j := public.guard_clock_check(now() + interval '30 seconds');
  r := r || ' | R1 reloj bien no marca: ' || case when (j ->> 'wrong')::boolean = false and (j ->> 'flagged')::int = 0 then 'ok' else 'FALLA ' || j::text end;
  reset role;
  st := private.shift_state(sh) ->> 'state';
  r := r || ' | R2 el turno no queda por revisar: ' || case when st <> 'reloj_revisar' then 'ok' else 'FALLA ' || st end;

  -- R3 reloj atrasado 20 min: marca la llegada
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_clock_check(now() - interval '20 minutes');
  reset role;
  r := r || ' | R3 reloj atrasado marca 1 llegada: ' || case when (j ->> 'wrong')::boolean and (j ->> 'flagged')::int = 1 and (j ->> 'skew_s')::int < -1100 then 'ok' else 'FALLA ' || j::text end;
  st := private.shift_state(sh) ->> 'state';
  r := r || ' | R4 el turno queda "Hora por revisar": ' || case when st = 'reloj_revisar' then 'ok' else 'FALLA ' || st end;

  -- R5 repetir no duplica
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_clock_check(now() - interval '20 minutes');
  reset role;
  select count(*) into n from public.shift_events where shift_id = sh and event = 'clock_flag';
  r := r || ' | R5 repetir no duplica la marca: ' || case when n = 1 then 'ok' else 'FALLA n=' || n end;

  -- R6 reloj adelantado también se detecta; hora nula no rompe
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_clock_check(now() + interval '1 hour');
  r := r || ' | R6 reloj adelantado detectado: ' || case when (j ->> 'wrong')::boolean then 'ok' else 'FALLA' end;
  j := public.guard_clock_check(null);
  r := r || ' | R7 hora nula no rompe: ' || case when (j ->> 'ok')::boolean = false then 'ok' else 'FALLA' end;
  reset role;

  -- R8 solo el guarda lo usa
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.guard_clock_check(now());
    r := r || ' | R8 el supervisor no puede: FALLA';
  exception when insufficient_privilege then
    r := r || ' | R8 el supervisor no puede: ok';
  end;
  reset role;
  r := r || ' | R9 la rutina interna no se llama desde la app: ' ||
       case when not has_function_privilege('authenticated', 'private.flag_clock_arrivals(uuid, timestamptz, integer)', 'execute') then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
