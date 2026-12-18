-- Prueba: cambiar la clave sube el número de sesión de ESA persona (y de nadie más), avisa al guarda y no deja leer ajeno.
-- Datos propios creados aquí dentro; se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', 'clave-vieja', now(), now(), now(), '{}', '{}');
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
  co uuid := gen_random_uuid();
  g uuid; g2 uuid; adm uuid;
  e0 int; e1 int; e2 int; other int; n int; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Clave Cambiada');
  g := pg_temp.mk('guard', co, 'Guarda Clave', 'gclave1');
  g2 := pg_temp.mk('guard', co, 'Guarda Otro', 'gclave2');
  adm := pg_temp.mk('company_admin', co, 'Admin Clave');

  perform pg_temp.as_user(g);
  e0 := public.my_session_epoch();
  r := pg_temp.t(r, 'sin cambios el número es 0', e0 = 0);
  reset role;

  -- La clave del guarda cambia (como lo hace la función de administración con la llave de servicio).
  update auth.users set encrypted_password = 'clave-nueva-1' where id = g;
  perform pg_temp.as_user(g);
  e1 := public.my_session_epoch();
  r := pg_temp.t(r, 'al cambiar la clave el número sube a 1', e1 = 1);
  reset role;

  -- Cambiar otra cosa del usuario NO sube el número.
  update auth.users set updated_at = now() where id = g;
  perform pg_temp.as_user(g);
  r := pg_temp.t(r, 'otro cambio del usuario no lo sube', public.my_session_epoch() = 1);
  reset role;

  -- La misma clave otra vez (sin cambio real) tampoco.
  update auth.users set encrypted_password = 'clave-nueva-1' where id = g;
  perform pg_temp.as_user(g);
  r := pg_temp.t(r, 'misma clave no lo sube', public.my_session_epoch() = 1);
  reset role;

  update auth.users set encrypted_password = 'clave-nueva-2' where id = g;
  perform pg_temp.as_user(g);
  e2 := public.my_session_epoch();
  r := pg_temp.t(r, 'segundo cambio real sube a 2', e2 = 2);

  -- El otro guarda no se entera.
  reset role;
  perform pg_temp.as_user(g2);
  other := public.my_session_epoch();
  r := pg_temp.t(r, 'el otro guarda sigue en 0', other = 0);

  -- La tabla no se lee directo (ni siquiera la propia fila).
  begin
    select count(*) into n from public.session_epochs;
    r := pg_temp.t(r, 'tabla sin lectura directa', false);
  exception when insufficient_privilege then
    r := pg_temp.t(r, 'tabla sin lectura directa', true);
  end;
  reset role;

  -- Aviso de datos al guarda (una vez por cambio) y nada al administrador; la bitácora anota el hecho sin la clave.
  r := pg_temp.t(r, 'aviso wake al guarda por cada cambio (2)',
                 (select count(*) from public.push_outbox where user_id = g and kind = 'wake' and dedupe_key like 'session-epoch:%') = 2);
  update auth.users set encrypted_password = 'clave-admin-nueva' where id = adm;
  r := pg_temp.t(r, 'al administrador no se le manda wake',
                 (select count(*) from public.push_outbox where user_id = adm) = 0);
  r := pg_temp.t(r, 'bitácora anota password_changed sin la clave',
                 (select count(*) from public.audit_log where target_user = g and action = 'password_changed'
                    and detail not like '%clave-nueva%') = 2);

  -- Sin sesión (anon) la función no existe para él.
  begin
    set local role anon;
    perform public.my_session_epoch();
    r := pg_temp.t(r, 'anon no puede llamarla', false);
  exception when insufficient_privilege then
    r := pg_temp.t(r, 'anon no puede llamarla', true);
  end;
  reset role;

  raise exception E'INFORME\n%', r;
end $$;
