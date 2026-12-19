-- Prueba: "Fuera del puesto" acepta 1 minuto; "Sin señales" y GPS conservan sus mínimos. Se corre DESPUÉS de 20261212170000. Todo se deshace (INFORME).
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email)
  values (u, p_co, p_role::public.app_role, p_name, u || '@prueba.invalid');
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); u_admin uuid; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa 1 min');
  u_admin := pg_temp.mk('company_admin', co, 'Admin 1m');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio 1m', 14.6, -90.5);
  perform pg_temp.as_user(u_admin);
  perform public.set_site_alert_timing(s, 'outside', 60, 420);
  r := pg_temp.t(r, 'F1 fuera del puesto acepta naranja a 1 minuto', (select orange_s = 60 and red_s = 420 from public.site_alert_timings(s) where kind = 'outside'));
  begin perform public.set_site_alert_timing(s, 'outside', 30, 420); r := pg_temp.t(r, 'F2 menos de 1 minuto se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F2 menos de 1 minuto se rechaza', true); end;
  begin perform public.set_site_alert_timing(s, 'outside', 60, 300); r := pg_temp.t(r, 'F3 el rojo sigue 5 min después del naranja', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F3 el rojo sigue 5 min después del naranja', true); end;
  -- 2026-12-15: sin señales ahora baja hasta 1 minuto (antes 10); menos de 1 minuto se sigue rechazando.
  begin perform public.set_site_alert_timing(s, 'silent', 30, 420); r := pg_temp.t(r, 'F4 sin señales no baja de 1 min', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F4 sin señales no baja de 1 min', true); end;
  begin perform public.set_site_alert_timing(s, 'gps', 20, 600); r := pg_temp.t(r, 'F5 GPS conserva su mínimo de 30 s', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F5 GPS conserva su mínimo de 30 s', true); end;
  reset role;
  r := pg_temp.t(r, 'F6 el normal de fuera del puesto sigue 10/20 min', (select def_orange = 600 and def_red = 1200 from private.presence_limits('outside')));
  raise exception E'\nINFORME:\n%', r;
end $$;
