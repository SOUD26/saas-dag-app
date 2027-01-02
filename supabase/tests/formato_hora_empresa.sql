-- Pruebas: formato de hora por empresa (12 h / 24 h). Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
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

do $$
declare
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid();
  u_admin uuid; u_admin2 uuid; u_guard uuid; u_sup uuid; u_super uuid;
  r text := ''; fmt text; ok boolean;
begin
  insert into public.companies (id, name) values (c1, 'Empresa Hora Uno'), (c2, 'Empresa Hora Dos');
  u_admin := pg_temp.mk('company_admin', c1, 'Admin Hora');
  u_admin2 := pg_temp.mk('company_admin', c2, 'Admin Hora Ajeno');
  u_guard := pg_temp.mk('guard', c1, 'Guarda Hora', 'guardahora');
  u_sup := pg_temp.mk('supervisor', c1, 'Supervisor Hora');
  u_super := pg_temp.mk('super_admin', null, 'Super Hora');

  r := pg_temp.t(r, 'H1 la empresa nueva queda en 12 h', (select time_format from public.companies where id = c1) = '12h');

  perform pg_temp.as_user(u_admin);
  perform public.set_time_format(c1, '24h');
  reset role;
  r := pg_temp.t(r, 'H2 el admin de la empresa cambia a 24 h', (select time_format from public.companies where id = c1) = '24h');
  r := pg_temp.t(r, 'H2b el cambio queda en la bitácora',
    exists (select 1 from public.audit_log where company_id = c1 and action = 'time_format_set' and detail = '24h'));

  -- Todos los roles de la empresa leen el formato (viene con su ficha).
  foreach fmt in array array['guard', 'supervisor'] loop
    perform pg_temp.as_user(case fmt when 'guard' then u_guard else u_sup end);
    r := pg_temp.t(r, 'H3 ' || fmt || ' lee el formato de su empresa',
      (select time_format from public.companies where id = c1) = '24h');
    reset role;
  end loop;

  -- Quien no es admin no lo cambia.
  perform pg_temp.as_user(u_guard);
  begin
    perform public.set_time_format(c1, '12h'); ok := false;
  exception when others then ok := sqlstate = '42501'; end;
  reset role;
  r := pg_temp.t(r, 'H4 el guarda no puede cambiarlo', ok);
  perform pg_temp.as_user(u_sup);
  begin
    perform public.set_time_format(c1, '12h'); ok := false;
  exception when others then ok := sqlstate = '42501'; end;
  reset role;
  r := pg_temp.t(r, 'H5 el supervisor no puede cambiarlo', ok);

  -- El admin de otra empresa tampoco.
  perform pg_temp.as_user(u_admin2);
  begin
    perform public.set_time_format(c1, '12h'); ok := false;
  exception when others then ok := sqlstate = '42501'; end;
  reset role;
  r := pg_temp.t(r, 'H6 el admin de otra empresa no puede cambiarlo', ok);
  r := pg_temp.t(r, 'H6b sigue en 24 h', (select time_format from public.companies where id = c1) = '24h');

  -- Valor inválido.
  perform pg_temp.as_user(u_admin);
  begin
    perform public.set_time_format(c1, '13h'); ok := false;
  exception when others then ok := sqlstate = '22023'; end;
  reset role;
  r := pg_temp.t(r, 'H7 un formato inválido se rechaza', ok);

  -- El súper admin sí.
  perform pg_temp.as_user(u_super);
  perform public.set_time_format(c1, '12h');
  reset role;
  r := pg_temp.t(r, 'H8 el súper admin lo cambia', (select time_format from public.companies where id = c1) = '12h');

  -- Dejarlo igual no genera bitácora de más.
  perform pg_temp.as_user(u_admin);
  perform public.set_time_format(c1, '12h');
  reset role;
  r := pg_temp.t(r, 'H9 dejarlo igual no repite la bitácora',
    (select count(*) from public.audit_log where company_id = c1 and action = 'time_format_set') = 2);

  -- Sin sesión no se puede.
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  execute 'set local role anon';
  begin
    perform public.set_time_format(c1, '24h'); ok := false;
  exception when others then ok := true; end;
  reset role;
  r := pg_temp.t(r, 'H10 anónimo no puede llamarla', ok);

  raise exception E'\nINFORME:\n%', r;
end $$;
