-- Prueba: perfil incompleto y plazo por empresa. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
-- Se corre DESPUÉS de aplicar la migración 20261212000500_perfil_incompleto.
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null, p_created timestamptz default now()) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username, created_at)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user, p_created);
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
  adm uuid; adm2 uuid; nuevo uuid; viejo uuid; completo uuid;
  n int; ok boolean; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Perfil'), (co2, 'Empresa Ajena Perfil');
  adm := pg_temp.mk('company_admin', co, 'Admin Perfil');
  adm2 := pg_temp.mk('company_admin', co2, 'Admin Ajeno');
  nuevo := pg_temp.mk('guard', co, 'Guarda Nuevo', 'guardanuevo');
  viejo := pg_temp.mk('guard', co, 'Guarda Viejo', 'guardaviejo', now() - interval '10 days');
  completo := pg_temp.mk('guard', co, 'Guarda Completo', 'guardacompleto');
  update public.profiles set phone = '55512345', avatar_path = completo::text || '/foto.jpg' where id = completo;
  insert into public.staff_records (profile_id, company_id, first_names, last_names, dpi, birth_date, address,
                                    emergency_contact_name, emergency_contact_phone)
  values (completo, co, 'Guarda', 'Completo', '1234567890101', date '1990-01-01', 'Zona 1',
          'Madre', '55598765');

  perform pg_temp.as_user(adm);
  r := pg_temp.t(r, 'V1 plazo por defecto es 7 días', (select profile_grace_days from public.companies where id = co) = 7);
  r := pg_temp.t(r, 'V2 el nuevo sale incompleto, con días por delante y sin vencer',
    exists (select 1 from public.profile_gaps(co) g
             where g.profile_id = nuevo and not g.overdue and g.days_left between 6 and 7
               and 'DPI' = any (g.missing) and 'foto' = any (g.missing) and 'teléfono' = any (g.missing)));
  r := pg_temp.t(r, 'V3 el de 10 días atrás sale vencido', exists (select 1 from public.profile_gaps(co) g where g.profile_id = viejo and g.overdue));
  r := pg_temp.t(r, 'V4 el completo no sale', not exists (select 1 from public.profile_gaps(co) g where g.profile_id = completo));
  r := pg_temp.t(r, 'V5 los vencidos van primero', (select g.profile_id from public.profile_gaps(co) g limit 1) = viejo);

  perform public.set_profile_grace(co, 15);
  r := pg_temp.t(r, 'V6 con 15 días el de 10 días ya no está vencido',
    exists (select 1 from public.profile_gaps(co) g where g.profile_id = viejo and not g.overdue));
  ok := false;
  begin perform public.set_profile_grace(co, 0); exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'V7 plazo 0 se rechaza', ok);

  -- Otra empresa no puede ver ni cambiar.
  perform pg_temp.as_user(adm2);
  ok := false;
  begin perform * from public.profile_gaps(co); exception when sqlstate '42501' then ok := true; end;
  r := pg_temp.t(r, 'V8 un administrador ajeno no ve los perfiles', ok);
  ok := false;
  begin perform public.set_profile_grace(co, 3); exception when sqlstate '42501' then ok := true; end;
  r := pg_temp.t(r, 'V9 un administrador ajeno no cambia el plazo', ok);

  -- El guarda no los ve.
  perform pg_temp.as_user(nuevo);
  ok := false;
  begin perform * from public.profile_gaps(co); exception when sqlstate '42501' then ok := true; end;
  r := pg_temp.t(r, 'V10 el guarda no ve la lista', ok);

  raise exception E'\nINFORME:\n%', r;
end $$;
