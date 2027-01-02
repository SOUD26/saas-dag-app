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
  -- 2026-12-22 (Isaac): el teléfono reporta cada 3 min; con menos de 2 latidos la alerta salta por un solo latido tarde.
  perform public.set_site_alert_timing(s, 'outside', 360, 660);
  r := pg_temp.t(r, 'F1 fuera del puesto acepta naranja a 6 minutos (2 latidos)', (select orange_s = 360 and red_s = 660 from public.site_alert_timings(s) where kind = 'outside'));
  begin perform public.set_site_alert_timing(s, 'outside', 60, 660); r := pg_temp.t(r, 'F2 menos de 2 latidos se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F2 menos de 2 latidos se rechaza', true); end;
  begin perform public.set_site_alert_timing(s, 'outside', 600, 720); r := pg_temp.t(r, 'F3 el rojo va al menos un latido (3 min) después del naranja', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F3 el rojo va al menos un latido (3 min) después del naranja', true); end;
  begin perform public.set_site_alert_timing(s, 'silent', 300, 660); r := pg_temp.t(r, 'F4 sin señales tampoco baja de 2 latidos', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F4 sin señales tampoco baja de 2 latidos', true); end;
  perform public.set_site_alert_timing(s, 'gps', 30, 600);
  r := pg_temp.t(r, 'F4b sin ubicación NO cambia: sigue aceptando 30 s', (select orange_s = 30 from public.site_alert_timings(s) where kind = 'gps'));
  begin perform public.set_site_alert_timing(s, 'gps', 20, 600); r := pg_temp.t(r, 'F5 GPS conserva su mínimo de 30 s', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'F5 GPS conserva su mínimo de 30 s', true); end;
  reset role;
  r := pg_temp.t(r, 'F6 el normal de fuera del puesto es 6/10 min', (select def_orange = 360 and def_red = 600 from private.presence_limits('outside')));
  raise exception E'\nINFORME:\n%', r;
end $$;
