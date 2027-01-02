-- Prueba: umbral de "Sin señales" a 10 min y alert_guard_location (ubicación, batería y teléfono del guarda). Se corre DESPUÉS de aplicar 20261212000700. Todo se deshace (INFORME).
-- Pruebas del botón de pánico (como cada rol real), con datos propios creados aquí dentro.
-- Se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;

create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.mods(p_co uuid) returns void language sql as $f$
  insert into public.company_modules (company_id, module, enabled)
  select p_co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true $f$;
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  u_admin uuid; u_admin2 uuid; u_guard uuid; al uuid;
  rr record; n int; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Sin Reporte'), (co2, 'Empresa Ajena SR');
  u_admin := pg_temp.mk('company_admin', co, 'Admin SR');
  u_admin2 := pg_temp.mk('company_admin', co2, 'Admin Ajeno SR');
  u_guard := pg_temp.mk('guard', co, 'Guarda SR', 'guardasr');
  update public.profiles set phone = '55512345' where id = u_guard;
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio SR', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct)
  values (u_guard, co, s, now(), now(), 14.61, -90.51, 77);
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s, u_guard, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'prueba', 'sin_senales') returning id into al;

  r := pg_temp.t(r, 'S1 sin señales salta a los 6 min (por defecto) y es roja a los 30',
       (select orange_s = 360 and red_s = 1800 from private.presence_rule('silent')));
  perform pg_temp.as_user(u_admin);
  select * into rr from public.alert_guard_location(al);
  r := pg_temp.t(r, 'S2 el administrador ve ubicación, batería y teléfono', rr.lat = 14.61 and rr.battery_pct = 77 and rr.phone = '55512345');
  perform pg_temp.as_user(u_admin2);
  begin
    perform * from public.alert_guard_location(al);
    r := pg_temp.t(r, 'S3 un administrador ajeno no la ve', false);
  exception when sqlstate '42501' then
    r := pg_temp.t(r, 'S3 un administrador ajeno no la ve', true);
  end;
  perform pg_temp.as_user(u_guard);
  begin
    perform * from public.alert_guard_location(al);
    r := pg_temp.t(r, 'S4 el guarda no la pide', false);
  exception when sqlstate '42501' then
    r := pg_temp.t(r, 'S4 el guarda no la pide', true);
  end;
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
