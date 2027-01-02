-- SOLO STAGING (nunca va en supabase/migrations, no se aplica a la base real).
-- Datos mínimos: una empresa de prueba, un súper admin y un admin de empresa.
-- La contraseña llega por variable (psql -v pw=...) desde un secreto de GitHub: no está escrita aquí.
-- Idempotente: se puede correr varias veces.
select set_config('staging.pw', :'pw', false) \gset
with emp as (
  insert into public.companies (name)
  select 'STAGING Seguridad (prueba)'
  where not exists (select 1 from public.companies where name = 'STAGING Seguridad (prueba)')
  returning id
), empresa as (
  select id from emp union all select id from public.companies where name = 'STAGING Seguridad (prueba)' limit 1
)
select set_config('staging.company_id', (select id::text from empresa), false);

do $$
declare
  u record;
  uid uuid;
  cid uuid := current_setting('staging.company_id')::uuid;
begin
  for u in
    select * from (values
      ('super@staging.example.com',  'super_admin',   'Super Admin STAGING', null::uuid),
      ('admin@staging.example.com',  'company_admin', 'Admin STAGING',       cid)
    ) as t(email, rol, nombre, company)
  loop
    select id into uid from auth.users where email = u.email;
    if uid is null then
      uid := gen_random_uuid();
      insert into auth.users (
        instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
        raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
        confirmation_token, recovery_token, email_change_token_new, email_change)
      values (
        '00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', u.email,
        extensions.crypt(current_setting('staging.pw'), extensions.gen_salt('bf')), now(),
        '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', '');
      insert into auth.identities (id, user_id, provider_id, provider, identity_data, last_sign_in_at, created_at, updated_at)
      values (gen_random_uuid(), uid, uid::text, 'email',
              jsonb_build_object('sub', uid::text, 'email', u.email, 'email_verified', true), now(), now(), now());
    end if;
    insert into public.profiles (id, company_id, role, full_name, email)
    values (uid, u.company, u.rol::public.app_role, u.nombre, u.email)
    on conflict (id) do nothing;
  end loop;
end $$;
