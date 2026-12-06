-- Foto del DPI/licencia del visitante y su almacenamiento (como cada rol real). Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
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
  c_company uuid := gen_random_uuid(); s_mine uuid := gen_random_uuid(); s_other uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid;
  e_id uuid := gen_random_uuid(); r text := ''; v text; n int; p text; p_bad text; v_max bigint;
begin
  insert into public.companies (id, name) values (c_company, 'Empresa Fotos Documento');
  perform pg_temp.mods(c_company);
  insert into public.company_modules (company_id, module, enabled) values (c_company, 'ingresos', true) on conflict (company_id, module) do update set enabled = true;
  u_admin := pg_temp.mk('company_admin', c_company, 'Admin Vis');
  u_sup := pg_temp.mk('supervisor', c_company, 'Sup Vis');
  u_guard := pg_temp.mk('guard', c_company, 'Guarda Vis', 'guardavis');
  insert into public.sites (id, company_id, name, lat, lng, visitor_control) values (s_mine, c_company, 'Sitio con garita', 14.6, -90.5, true), (s_other, c_company, 'Sitio sin guarda', 14.7, -90.6, true);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s_mine, c_company);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s_mine, c_company);

  select coalesce(max(id), 0) into v_max from public.audit_log;
  p := c_company::text || '/' || s_mine::text || '/' || e_id::text || '.jpg';
  p_bad := c_company::text || '/' || s_other::text || '/' || e_id::text || '.jpg';

  perform pg_temp.as_user(u_guard);
  perform public.register_entry(e_id, s_mine, null, jsonb_build_object('kind', 'pedestrian', 'person_name', 'Prueba Foto', 'doc_number', '1234567890101', 'doc_kind', 'dpi'), null);
  r := pg_temp.t(r, 'F1a el guarda puede subir a su sitio', private.can_upload_visitor_doc(p));
  r := pg_temp.t(r, 'F1b el guarda no sube a otro sitio', not private.can_upload_visitor_doc(p_bad));
  r := pg_temp.t(r, 'F2 el guarda no puede ver la foto', not private.can_manage_visitor_doc(p));
  begin perform public.set_entry_photo(e_id, 'otra/ruta.jpg'); r := pg_temp.t(r, 'F3 ruta ajena bloqueada', false);
  exception when others then r := pg_temp.t(r, 'F3 ruta ajena bloqueada', true); end;
  perform public.set_entry_photo(e_id, p);
  reset role;
  r := pg_temp.t(r, 'F4 la foto queda anotada', (select doc_photo_path from public.access_entries where id = e_id) = p);

  perform pg_temp.as_user(u_sup);
  r := pg_temp.t(r, 'F5 el supervisor no ve la foto', not private.can_manage_visitor_doc(p));
  begin perform public.clear_entry_photos(array[e_id]); r := pg_temp.t(r, 'F6 el supervisor no borra', false);
  exception when others then r := pg_temp.t(r, 'F6 el supervisor no borra', true); end;
  reset role;

  perform pg_temp.as_user(u_admin);
  r := pg_temp.t(r, 'F7 el admin ve la foto', private.can_manage_visitor_doc(p));
  select doc_photo_path into v from public.access_entries where id = e_id;
  n := public.clear_entry_photos(array[e_id]);
  r := pg_temp.t(r, 'F8 el admin ve la ruta y la quita (1)', v is not null and n = 1);
  reset role;
  select count(*) into n from public.audit_log where action = 'visitor_photos_deleted' and id > v_max;
  r := pg_temp.t(r, 'F9 el borrado queda anotado en la bitácora', n >= 1);

  -- Almacenamiento real (storage.objects) como cada rol.
  perform pg_temp.as_user(u_guard);
  insert into storage.objects (bucket_id, name, owner_id, metadata) values ('visitor_docs', p, u_guard::text, '{"mimetype":"image/jpeg","size":1000}');
  r := pg_temp.t(r, 'S1 el guarda sube a su sitio', true);
  begin
    insert into storage.objects (bucket_id, name, owner_id) values ('visitor_docs', p_bad, u_guard::text);
    r := pg_temp.t(r, 'S2 sitio ajeno bloqueado', false);
  exception when others then r := pg_temp.t(r, 'S2 sitio ajeno bloqueado', true); end;
  select count(*) into n from storage.objects where bucket_id = 'visitor_docs' and name = p;
  r := pg_temp.t(r, 'S3 el guarda no ve la foto (0)', n = 0);
  reset role;
  perform pg_temp.as_user(u_sup);
  select count(*) into n from storage.objects where bucket_id = 'visitor_docs' and name = p;
  r := pg_temp.t(r, 'S4 el supervisor no ve la foto (0)', n = 0);
  reset role;
  perform pg_temp.as_user(u_admin);
  select count(*) into n from storage.objects where bucket_id = 'visitor_docs' and name = p;
  r := pg_temp.t(r, 'S5 el admin ve la foto (1)', n = 1);
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
