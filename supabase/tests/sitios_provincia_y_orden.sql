-- Prueba: provincia del sitio y "Mi orden" de la lista de Sitios (permisos por rol). Se corre DESPUÉS de aplicar
-- 20261212180000. Todo se deshace (INFORME).
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || substr(u::text, 1, 8) end);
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
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid(); sx uuid := gen_random_uuid();
  sp uuid := gen_random_uuid();
  u_admin uuid; u_admin2 uuid; u_sup uuid; u_sup2 uuid; u_guard uuid; u_super uuid;
  r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Orden'), (co2, 'Empresa Ajena Orden');
  u_admin := pg_temp.mk('company_admin', co, 'Admin O');
  u_admin2 := pg_temp.mk('company_admin', co2, 'Admin Ajeno O');
  u_sup := pg_temp.mk('supervisor', co, 'Supervisor O');
  u_sup2 := pg_temp.mk('supervisor', co, 'Otro Supervisor O');
  u_guard := pg_temp.mk('guard', co, 'Guarda O');
  u_super := pg_temp.mk('super_admin', null, 'Super O');
  insert into public.sites (id, company_id, name, lat, lng) values
    (s1, co, 'Sitio A', 14.6, -90.5), (s2, co, 'Sitio B', 14.6, -90.5), (s3, co, 'Sitio C', 14.6, -90.5),
    (sx, co2, 'Sitio Ajeno', 14.6, -90.5);
  insert into public.sites (id, company_id, name, lat, lng, status, proposed_by, active) values
    (sp, co, 'Propuesta', 14.6, -90.5, 'draft', u_sup, false);

  r := pg_temp.t(r, 'P1 columnas nuevas vacías por defecto (no cambian nada)',
       (select bool_and(region is null and list_order is null) from public.sites where company_id = co));

  -- Provincia
  perform pg_temp.as_user(u_admin);
  perform public.set_site_region(s1, '  Sacatepéquez ');
  reset role;
  r := pg_temp.t(r, 'P2 el administrador pone la provincia (sin espacios)', (select region = 'Sacatepéquez' from public.sites where id = s1));

  perform pg_temp.as_user(u_admin);
  perform public.set_site_region(s2, '');
  reset role;
  r := pg_temp.t(r, 'P3 vacía queda como "no se encontró" (no vuelve a buscar)', (select region = '' from public.sites where id = s2));

  perform pg_temp.as_user(u_admin2);
  begin perform public.set_site_region(s1, 'Escuintla'); r := pg_temp.t(r, 'P4 admin de otra empresa NO cambia la provincia', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'P4 admin de otra empresa NO cambia la provincia', true); end;
  reset role;

  perform pg_temp.as_user(u_guard);
  begin perform public.set_site_region(s1, 'Escuintla'); r := pg_temp.t(r, 'P5 el guarda NO cambia la provincia', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'P5 el guarda NO cambia la provincia', true); end;
  reset role;

  perform pg_temp.as_user(u_sup);
  begin perform public.set_site_region(s1, 'Escuintla'); r := pg_temp.t(r, 'P6 el supervisor NO cambia la provincia de un sitio aprobado', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'P6 el supervisor NO cambia la provincia de un sitio aprobado', true); end;
  perform public.set_site_region(sp, 'Guatemala');
  reset role;
  r := pg_temp.t(r, 'P7 el supervisor sí la pone en SU propuesta', (select region = 'Guatemala' from public.sites where id = sp));

  perform pg_temp.as_user(u_sup2);
  begin perform public.set_site_region(sp, 'Escuintla'); r := pg_temp.t(r, 'P8 otro supervisor NO toca la propuesta ajena', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'P8 otro supervisor NO toca la propuesta ajena', true); end;
  reset role;

  perform pg_temp.as_user(u_admin);
  begin perform public.set_site_region(s1, repeat('x', 81)); r := pg_temp.t(r, 'P9 nombre de más de 80 letras se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'P9 nombre de más de 80 letras se rechaza', true); end;
  reset role;

  perform pg_temp.as_user(u_super);
  perform public.set_site_region(s3, 'Escuintla');
  reset role;
  r := pg_temp.t(r, 'P10 el súper admin pone la provincia', (select region = 'Escuintla' from public.sites where id = s3));

  -- Mi orden
  perform pg_temp.as_user(u_admin);
  perform public.set_sites_order(co, array[s3, s1]);
  reset role;
  r := pg_temp.t(r, 'O1 el administrador ordena: C=1, A=2, B sin orden',
       (select list_order = 1 from public.sites where id = s3) and (select list_order = 2 from public.sites where id = s1)
       and (select list_order is null from public.sites where id = s2));

  perform pg_temp.as_user(u_admin);
  perform public.set_sites_order(co, array[s2]);
  reset role;
  r := pg_temp.t(r, 'O2 un orden nuevo reemplaza al anterior (los que no vienen quedan sin orden)',
       (select list_order = 1 from public.sites where id = s2) and (select list_order is null from public.sites where id = s1));

  perform pg_temp.as_user(u_admin);
  begin perform public.set_sites_order(co, array[s1, sx]); r := pg_temp.t(r, 'O3 no se cuela un sitio de otra empresa', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'O3 no se cuela un sitio de otra empresa', true); end;
  reset role;
  r := pg_temp.t(r, 'O4 el sitio ajeno no cambió', (select list_order is null from public.sites where id = sx));

  perform pg_temp.as_user(u_admin2);
  begin perform public.set_sites_order(co, array[s1]); r := pg_temp.t(r, 'O5 admin de otra empresa NO ordena mis sitios', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'O5 admin de otra empresa NO ordena mis sitios', true); end;
  reset role;

  perform pg_temp.as_user(u_sup);
  begin perform public.set_sites_order(co, array[s1]); r := pg_temp.t(r, 'O6 el supervisor NO ordena', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'O6 el supervisor NO ordena', true); end;
  reset role;

  perform pg_temp.as_user(u_guard);
  begin perform public.set_sites_order(co, array[s1]); r := pg_temp.t(r, 'O7 el guarda NO ordena', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'O7 el guarda NO ordena', true); end;
  reset role;

  perform pg_temp.as_user(u_super);
  perform public.set_sites_order(co, array[s1, s2]);
  reset role;
  r := pg_temp.t(r, 'O8 el súper admin ordena', (select list_order = 1 from public.sites where id = s1));

  -- La app lee las columnas como cualquier columna de sites (mismas reglas de lectura).
  perform pg_temp.as_user(u_admin2);
  r := pg_temp.t(r, 'L1 admin ajeno no ve provincia ni orden de mis sitios', not exists (select 1 from public.sites where id = s1));
  reset role;

  raise exception 'INFORME%', r;
end $$;
