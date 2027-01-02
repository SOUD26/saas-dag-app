-- Una recepción vieja vence según las horas del puesto. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
create function pg_temp.mk(p_co uuid, p_name text, p_user text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username) values (u, p_co, 'guard', p_name, p_user);
  return u;
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  g uuid; g2 uuid; largo uuid := gen_random_uuid(); normal uuid := gen_random_uuid(); r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Turno Largo');
  g := pg_temp.mk(co, 'Guarda Largo', 'guardalargo');
  g2 := pg_temp.mk(co, 'Guarda Normal', 'guardanormal');  -- un guarda tiene un solo puesto a la vez
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio largo', 14.6, -90.5);
  insert into public.site_posts (id, company_id, site_id, name, shift_hours)
  values (largo, co, s, 'Puesto 24 h', 24), (normal, co, s, 'Puesto 8 h', 8);
  insert into public.post_handovers (company_id, site_id, post_id, actor_id, kind, result, created_at, happened_at, client_id)
  select co, s, x.p, x.g, 'reception', 'ok', now() - interval '20 hours', now() - interval '20 hours', gen_random_uuid()
    from (values (largo, g), (normal, g2)) x(p, g);

  r := pg_temp.t(r, 'V1 puesto de 24 h: a las 20 h sigue de turno',
    exists (select 1 from private.post_holders(s) where post_id = largo and not stale));
  r := pg_temp.t(r, 'V2 puesto de 8 h: a las 20 h ya venció',
    exists (select 1 from private.post_holders(s) where post_id = normal and stale));
  raise exception E'\nINFORME:\n%', r;
end $$;