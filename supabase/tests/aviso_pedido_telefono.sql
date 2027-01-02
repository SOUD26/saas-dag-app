-- Pruebas: aviso al administrador cuando un guarda pide registrar su teléfono (se deshace sola, INFORME).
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
-- true si la llamada falla con ese código
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;


do $$
declare
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid();
  a1 uuid; a1b uuid; a2 uuid; g uuid; sup uuid; adm_off uuid;
  k uuid := gen_random_uuid(); r text := ''; st text; ph uuid;
begin
  insert into public.companies (id, name) values (c1, 'Empresa Aviso Uno'), (c2, 'Empresa Aviso Dos');
  a1 := pg_temp.mk('company_admin', c1, 'Admin Aviso');
  a1b := pg_temp.mk('company_admin', c1, 'Admin Aviso Dos');
  a2 := pg_temp.mk('company_admin', c2, 'Admin Ajeno');
  sup := pg_temp.mk('supervisor', c1, 'Super Aviso');
  g := pg_temp.mk('guard', c1, 'Guarda Aviso', 'guardaaviso');

  perform pg_temp.as_user(g);
  st := public.phone_request(k, null);
  reset role;
  r := pg_temp.t(r, 'A1 el pedido queda pendiente', st = 'pending');
  r := pg_temp.t(r, 'A2 cada administrador de la empresa recibe un aviso',
    (select count(*) from public.push_outbox where kind = 'phone_request' and user_id in (a1, a1b)) = 2);
  r := pg_temp.t(r, 'A3 admin de otra empresa y supervisor no reciben',
    (select count(*) from public.push_outbox where kind = 'phone_request' and user_id in (a2, sup, g)) = 0);

  perform pg_temp.as_user(g);
  st := public.phone_request(k, 'otro nombre');
  reset role;
  r := pg_temp.t(r, 'A4 repetir el pedido pendiente no avisa otra vez',
    (select count(*) from public.push_outbox where kind = 'phone_request' and user_id in (a1, a1b)) = 2);

  select id into ph from public.company_phones where phone_key = k;
  perform pg_temp.as_user(a1);
  perform public.phone_decide(ph, true);
  reset role;
  perform pg_temp.as_user(g);
  st := public.phone_request(k, null);
  reset role;
  r := pg_temp.t(r, 'A5 un teléfono aprobado que pide otra vez no avisa',
    st = 'approved' and (select count(*) from public.push_outbox where kind = 'phone_request' and user_id in (a1, a1b)) = 2);

  perform pg_temp.as_user(a1);
  perform public.phone_decide(ph, false);
  reset role;
  perform pg_temp.as_user(g);
  st := public.phone_request(k, null);
  reset role;
  r := pg_temp.t(r, 'A6 tras una baja, pedir de nuevo sí avisa',
    st = 'pending' and (select count(*) from public.push_outbox where kind = 'phone_request' and user_id in (a1, a1b)) = 4);

  raise exception E'\nINFORME:\n%', r;
end $$;
