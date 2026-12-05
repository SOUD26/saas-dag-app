-- Pruebas del historial de visitas (como cada rol real). Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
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
  c_company uuid := gen_random_uuid(); c_other uuid := gen_random_uuid(); s_mine uuid := gen_random_uuid(); s_other uuid := gen_random_uuid(); s_foreign uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid;
  r text := ''; n bigint; v record;
  e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid(); e3 uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (c_company, 'Empresa Historial');
  perform pg_temp.mods(c_company);
  insert into public.company_modules (company_id, module, enabled) values (c_company, 'ingresos', true) on conflict (company_id, module) do update set enabled = true;
  u_admin := pg_temp.mk('company_admin', c_company, 'Admin Vis');
  u_sup := pg_temp.mk('supervisor', c_company, 'Sup Vis');
  u_guard := pg_temp.mk('guard', c_company, 'Guarda Vis', 'guardavis');
  insert into public.sites (id, company_id, name, lat, lng, visitor_control) values (s_mine, c_company, 'Sitio con garita', 14.6, -90.5, true), (s_other, c_company, 'Sitio sin guarda', 14.7, -90.6, true);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s_mine, c_company);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s_mine, c_company);

  -- Otra empresa con un ingreso de la misma placa (no debe aparecer en la búsqueda de la empresa de prueba).
  insert into public.companies (id, name) values (c_other, 'Empresa Aislamiento Historial');
  insert into public.sites (id, company_id, name, lat, lng) values (s_foreign, c_other, 'Sitio ajeno', 14.6, -90.5);
  insert into public.access_entries (id, company_id, site_id, kind, plate, person_name, entered_at)
  values (gen_random_uuid(), c_other, s_foreign, 'vehicle', 'P321XYZ', 'Ajeno', now());

  perform pg_temp.as_user(u_guard);
  perform public.register_entry(e1, s_mine, null, jsonb_build_object('kind', 'vehicle', 'plate', 'P-321XYZ',
    'person_name', 'José Pérez', 'doc_kind', 'dpi', 'doc_number', '2567 41839 0101',
    'visitor_company_text', 'Jardinería López', 'destination', 'Casa 12'), null);
  perform public.register_entry(e2, s_mine, null, jsonb_build_object('kind', 'pedestrian',
    'person_name', 'Jose Perez', 'doc_kind', 'dpi', 'doc_number', '2567418390101',
    'visitor_company_text', 'Otra SA', 'destination', 'Oficina 3'), null);
  perform public.register_entry(e3, s_mine, null, jsonb_build_object('kind', 'vehicle', 'plate', 'p321xyz',
    'person_name', 'María Gómez'), null);
  select count(*) into n from public.search_visits('P-321');
  r := pg_temp.t(r, 'H1 el guarda no ve historial', n = 0);
  reset role;

  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.search_visits('P-321', c_company);
  r := pg_temp.t(r, 'H2 admin busca por placa (2)', n = 2);
  select count(*) into n from public.search_visits('P-321');
  r := pg_temp.t(r, 'H3 admin sin filtro no ve la empresa ajena (2)', n = 2);
  select total_visits, total_people, total_vehicles into v from public.search_visits('P-321', c_company) limit 1;
  r := pg_temp.t(r, 'H4 resumen de la placa 2 visitas / 2 personas / 1 vehículo', v.total_visits = 2 and v.total_people = 2 and v.total_vehicles = 1);
  select count(*) into n from public.search_visits('7418390', c_company) where id in (e1, e2, e3);
  r := pg_temp.t(r, 'H5 por parte del DPI (2)', n = 2);
  select count(*) into n from public.search_visits('jose perez', c_company) where id in (e1, e2, e3);
  r := pg_temp.t(r, 'H6 nombre sin tildes (2)', n = 2);
  select count(*) into n from public.search_visits('JARDINERIA', c_company) where id in (e1, e2, e3);
  r := pg_temp.t(r, 'H7 empresa de donde viene (1)', n = 1);
  select count(*) into n from public.search_visits('oficina 3', c_company) where id in (e1, e2, e3);
  r := pg_temp.t(r, 'H8 a donde va (1)', n = 1);
  select count(*) into n from public.search_visits('P-321', c_company, s_mine, now() - interval '1 hour', now() + interval '1 hour');
  r := pg_temp.t(r, 'H9 con sitio y período (2)', n = 2);
  select count(*) into n from public.search_visits('P-321', c_company, null, now() + interval '1 day');
  r := pg_temp.t(r, 'H10 período sin visitas (0)', n = 0);
  reset role;

  perform pg_temp.as_user(u_sup);
  select count(*) into n from public.search_visits('P-321', c_company);
  r := pg_temp.t(r, 'H11 supervisor del sitio ve las visitas de su sitio (2)', private.sees_site(s_mine) and n = 2);
  select count(*) into n from public.search_visits('Ajeno');
  r := pg_temp.t(r, 'H12 supervisor no ve otra empresa (0)', n = 0);
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
