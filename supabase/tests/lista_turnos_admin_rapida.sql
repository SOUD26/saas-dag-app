-- Prueba: la vista shift_log (lista de turnos del administrador) cuenta verificaciones y alertas del turno
-- con private.shift_log_counts y devuelve lo mismo que antes, sin dejar ver nada de otra empresa.
-- Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); sh uuid := gen_random_uuid();
  r text := ''; n int; c1 bigint; c2 bigint; c3 bigint;
begin
  insert into public.companies (id, name) values (co, 'Empresa Turnos A'), (co2, 'Empresa Turnos B');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
    from unnest(array[adm, adm2, g]) u;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null),
    (adm2, co2, 'company_admin', 'Admin B', adm2 || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Turnos', null, 'guardaturnos');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio Turnos', 14.6, -90.5, 100);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita');
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh, co, s, g, now() - interval '3 hours', now() + interval '5 hours');
  -- 3 verificaciones dentro de la ventana (1 con alerta), 1 fuera (antes de las 2 h previas)
  insert into public.shift_verifications (company_id, guard_id, site_id, kind, method, within_perimeter, flagged, flag_reason, happened_at) values
    (co, g, s, 'shift_start', 'face', true, false, null, now() - interval '3 hours'),
    (co, g, s, 'random_check', 'password_fallback', true, true, 'Cámara falló', now() - interval '1 hour'),
    (co, g, s, 'random_check', 'face', true, false, null, now() - interval '4 hours'),
    (co, g, s, 'random_check', 'face', true, false, null, now() - interval '6 hours');
  -- 2 alertas en el turno y 1 de antes (la verificación marcada abre una 3.ª, ahora mismo)
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind) values
    (co, s, g, 'other', gen_random_uuid(), 'yellow', 'A1', 'prueba', now() - interval '2 hours', 'otro'),
    (co, s, g, 'other', gen_random_uuid(), 'yellow', 'A2', 'prueba', now() - interval '1 hour', 'otro'),
    (co, s, g, 'other', gen_random_uuid(), 'yellow', 'A0', 'prueba', now() - interval '5 hours', 'otro');

  -- 1 admin de la empresa: mismos números que la vista vieja (checks 3; flags = mayor entre 1 verificación marcada y 3 alertas)
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*), max(checks), max(flags) into n, c1, c2 from public.shift_log where shift_id = sh;
  reset role;
  r := r || ' | 1 admin ve el turno con checks=' || coalesce(c1::text,'-') || ' flags=' || coalesce(c2::text,'-') || ': ' ||
       case when n = 1 and c1 = 3 and c2 = 3 then 'ok' else 'FALLA' end;

  -- 2 la vista conserva sus columnas
  select count(*) into n from information_schema.columns where table_schema = 'public' and table_name = 'shift_log'
     and column_name in ('shift_id','company_id','site_id','guard_id','starts_at','ends_at','grace_minutes','cancelled','notes',
                         'arrived_at','late_minutes','checks','flags','status','covered_by_name','covered_from','cover_note','cover_arrived_at');
  r := r || ' | 2 la vista conserva sus 18 columnas: ' || case when n = 18 then 'ok' else 'FALLA ' || n end;

  -- 3 admin de OTRA empresa: no ve el turno ni puede contar llamando la función directo
  perform set_config('request.jwt.claims', json_build_object('sub', adm2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.shift_log where shift_id = sh;
  select count(*) into c3 from private.shift_log_counts(g, s, now() - interval '3 hours', now() + interval '5 hours');
  reset role;
  r := r || ' | 3 otra empresa no ve el turno (' || n || ') ni sus números (' || c3 || '): ' ||
       case when n = 0 and c3 = 0 then 'ok' else 'FALLA' end;

  -- 4 el guarda ve su propio turno con sus números
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*), max(checks) into n, c1 from public.shift_log where shift_id = sh;
  reset role;
  r := r || ' | 4 el guarda ve su turno (checks=' || coalesce(c1::text,'-') || '): ' || case when n = 1 and c1 = 3 then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
