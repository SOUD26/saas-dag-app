-- Entrar sin "No molestar" avisa al administrador. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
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
  co uuid := gen_random_uuid(); u_guard uuid; r text := ''; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Permisos');
  perform pg_temp.mods(co);
  u_guard := pg_temp.mk('guard', co, 'Guarda Permisos', 'guardapermisos');

  perform pg_temp.as_user(u_guard);
  perform public.report_phone_setup(false);
  perform public.report_phone_setup(false);
  reset role;
  select count(*) into n from public.alerts where company_id = co and guard_id = u_guard and severity = 'yellow';
  r := pg_temp.t(r, 'D1 una sola alerta amarilla por persona', n = 1);

  perform pg_temp.as_user(u_guard);
  perform public.report_phone_setup(true);
  reset role;
  r := pg_temp.t(r, 'D2 al dar el permiso se cierra sola',
    exists (select 1 from public.alerts where company_id = co and guard_id = u_guard and case_state = 'closed'));

  perform pg_temp.as_user(u_guard);
  perform public.report_phone_setup(false);
  reset role;
  select count(*) into n from public.alerts where company_id = co and guard_id = u_guard;
  r := pg_temp.t(r, 'D3 no repite dentro de 24 h', n = 1);
  r := pg_temp.t(r, 'D4 sin sesión no se puede llamar', not has_function_privilege('anon', 'public.report_phone_setup(boolean)', 'execute'));
  raise exception E'\nINFORME:\n%', r;
end $$;