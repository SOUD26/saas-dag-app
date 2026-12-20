-- SOLO STAGING (nunca va en supabase/migrations, no se aplica a la base real).
-- Deja lista la empresa "PRUEBA Claude (borrar)" para las pruebas de punta a punta (simulacro, Maestro, rondas-zona).
-- La copia anonimizada (staging-datos) trae esa empresa con los MISMOS ids que en la real, pero con nombres,
-- correos y código cambiados. Las pruebas buscan textos fijos ("PRUEBA Sitio B", "E2E Guarda", "Garita principal")
-- y entran con correos fijos: aquí se les devuelven sus valores de prueba (no son datos de personas reales).
-- La contraseña llega por variable (psql -v pw=...) desde el secreto STAGING_TEST_PASSWORD: no está escrita aquí.
-- Idempotente: se corre antes de cada prueba de punta a punta y después de cargar la copia.
select set_config('staging.pw', :'pw', false) \gset

do $$
declare
  cid constant uuid := '969fe61c-7167-4dab-b902-1d6c5cb23841';
  u record;
  v_dlat double precision;
  v_dlng double precision;
begin
  if current_setting('staging.pw', true) is null or length(current_setting('staging.pw')) < 6 then
    raise exception 'Falta la contraseña de prueba (secreto STAGING_TEST_PASSWORD)';
  end if;
  if not exists (select 1 from public.companies where id = cid) then
    raise exception 'El staging no tiene la empresa de prueba %: relanzar la copia (workflow staging-datos)', cid;
  end if;

  -- Empresa: nombre y código (el código entra en el correo del guarda: e2eguarda@ab3f3c.guardas.invalid)
  update public.companies set code = 'X' || substr(md5(id::text), 1, 5) where code = 'AB3F3C' and id <> cid;
  update public.companies set name = 'PRUEBA Claude (borrar)', code = 'AB3F3C' where id = cid;

  -- Coordenadas: la copia mueve TODAS con un mismo desplazamiento al azar. Las pruebas mandan el GPS real de sus
  -- sitios (Sitio B 14.6407,-90.5133): fuera del perímetro, el inicio de turno, la llegada y las rondas no cuentan.
  -- Se mide el desplazamiento en el Sitio B y se deshace en los sitios y puntos de ronda de la empresa de prueba.
  select lat - 14.6407, lng - (-90.5133) into v_dlat, v_dlng
    from public.sites where id = '95cafbd7-8e09-4a7d-a210-52185cd5c954' and company_id = cid;
  if v_dlat is not null and (abs(v_dlat) > 1e-6 or abs(v_dlng) > 1e-6) then
    update public.patrol_points set lat = lat - v_dlat, lng = lng - v_dlng
     where lat is not null and site_id in (select id from public.sites where company_id = cid);
    update public.sites set lat = lat - v_dlat, lng = lng - v_dlng where company_id = cid and lat is not null;
  end if;

  -- Sitios, puestos, cliente y casa
  update public.sites set name = v.n from (values
    ('95cafbd7-8e09-4a7d-a210-52185cd5c954'::uuid, 'PRUEBA Sitio B'),
    ('b7ceab2d-c350-43a2-ac98-d08eaa755104'::uuid, 'PRUEBA Sitio A'),
    ('6e42cb02-d902-4412-a444-ed0aa9d95a21'::uuid, 'PRUEBA Rondas por zona')) v(id, n)
  where sites.id = v.id and sites.company_id = cid;
  update public.site_posts set name = v.n from (values
    ('78119ec6-3bfc-4de5-975e-1d39af1f0ee4'::uuid, 'Garita principal'),
    ('8719d89e-09da-47cc-acfb-9d42a3ab948d'::uuid, 'E2E Zona 1'),
    ('f52d12fc-d981-42c1-b82e-95b051ece551'::uuid, 'E2E Zona 2')) v(id, n)
  where site_posts.id = v.id;
  update public.clients set name = 'PRUEBA Cliente Condominio' where id = '8218ef49-2eb3-4417-bc56-986b7d94de0e' and company_id = cid;
  update public.site_units set label = 'Casa 1' where id = '846e7087-1d6f-4d89-bdb5-51053564dfda';
  update public.unit_members set full_name = 'PRUEBA Condomino' where id = '07e6999e-ab2d-4867-ac24-68c39362351b';

  -- Cuentas de prueba: nombre, correo, usuario y clave
  for u in
    select * from (values
      ('53d73eaf-1a27-4030-91e2-6d118a792ad8'::uuid, 'PRUEBA Claude (admin de prueba)', 'claude.prueba@example.com',      null),
      ('4684f5b2-cf09-4768-a6a5-67a213e2d01e'::uuid, 'PRUEBA Supervisor',               'claude.supervisor@example.com',  null),
      ('fad0adb4-2fab-4f96-9026-60cf11889264'::uuid, 'PRUEBA Monitoreo',                'claude.monitoreo@example.com',   null),
      ('4e392aaf-dd98-4ae4-82cc-33dc55688577'::uuid, 'PRUEBA Cliente Admin',            'claude.cliente@example.com',     null),
      ('14166633-a63f-487a-bb33-9e5e507b8bf1'::uuid, 'PRUEBA Condomino',                'claude.condomino@example.com',   null),
      ('c04d0e6f-8e6d-44fc-b87d-1e24a844395a'::uuid, 'E2E Guarda',                      'e2eguarda@ab3f3c.guardas.invalid',    'e2eguarda'),
      ('f50ef987-4634-4eab-ae5b-f063b41db38f'::uuid, 'PRUEBA Guarda',                   'pruebaguarda@ab3f3c.guardas.invalid', 'pruebaguarda')
    ) t(id, nombre, email, usuario)
  loop
    if not exists (select 1 from auth.users where id = u.id) then
      raise exception 'Falta la cuenta de prueba % (%) en el staging: relanzar la copia (staging-datos)', u.email, u.id;
    end if;
    update auth.users set email = 'x' || substr(md5(id::text), 1, 10) || '@staging.example.com'
      where lower(email) = u.email and id <> u.id;
    update auth.users set email = u.email,
           encrypted_password = extensions.crypt(current_setting('staging.pw'), extensions.gen_salt('bf')),
           email_confirmed_at = coalesce(email_confirmed_at, now()), banned_until = null
     where id = u.id;
    update auth.identities set identity_data = identity_data || jsonb_build_object('email', u.email)
     where user_id = u.id and provider = 'email';
    update public.profiles set full_name = u.nombre, email = u.email, username = coalesce(u.usuario, username)
     where id = u.id;
  end loop;
  raise notice 'Empresa de prueba lista en el staging (PRUEBA Claude, 7 cuentas)';
end $$;
