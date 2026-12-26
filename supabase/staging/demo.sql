-- SOLO STAGING (nunca va en supabase/migrations, no se aplica a la base real).
-- Empresa "Demo" para que Isaac entre a mirar con usuarios fáciles: una cuenta por rol, todas con la misma clave.
--   admin@demo.test, supervisor@demo.test, monitoreo@demo.test, cliente@demo.test, y el guarda: empresa DEMO, usuario guarda.
-- Sin súper admin A PROPÓSITO: una clave fácil en una dirección pública no puede abrir todas las empresas.
-- Todo es inventado; los sitios caen en lugares públicos de Ciudad de Guatemala.
-- La clave llega por variable (psql -v pw=...) desde el secreto STAGING_DEMO_PASSWORD: no está escrita aquí.
-- Se corre con cada publicación, con UNA sola regla: si la empresa Demo no existe, se crea completa; si ya existe, solo se
-- repone el acceso de las cinco cuentas (clave, correo o usuario, y activa) y el contorno del primer sitio nace si nunca tuvo. Todo lo demás es de quien la use: lo que se
-- cambie, mueva o borre a mano queda como lo dejó.
-- Prueba: supabase/tests/demo_staging.sql.
select set_config('demo.pw', :'pw', false) \gset

do $$
declare
  cid constant uuid := 'de300000-0000-4000-8000-000000000001';
  cliente constant uuid := 'de300000-0000-4000-8000-000000000002';
  v_pw constant text := current_setting('demo.pw', true);
  v_lat constant double precision := 14.6418;
  v_lng constant double precision := -90.5133;
  n int;
begin
  if coalesce(length(v_pw), 0) < 6 then
    raise exception 'Falta la clave de la empresa Demo (secreto STAGING_DEMO_PASSWORD, mínimo 6 caracteres)';
  end if;

  create temp table cuentas on commit drop as
  select * from (values
    ('de300000-0000-4000-8000-000000000041'::uuid, 'company_admin', 'Admin Demo',      'admin@demo.test',              null::uuid, null),
    ('de300000-0000-4000-8000-000000000042'::uuid, 'supervisor',    'Supervisor Demo', 'supervisor@demo.test',         null,       null),
    ('de300000-0000-4000-8000-000000000043'::uuid, 'monitoreo',     'Monitoreo Demo',  'monitoreo@demo.test',          null,       null),
    ('de300000-0000-4000-8000-000000000044'::uuid, 'client',        'Cliente Demo',    'cliente@demo.test',            cliente,    null),
    ('de300000-0000-4000-8000-000000000045'::uuid, 'guard',         'Guarda Demo',     'guarda@demo.guardas.invalid',  null,       'guarda')
  ) t(id, rol, nombre, correo, cliente_id, usuario);

  if not exists (select 1 from public.companies where id = cid) then
    insert into public.companies (id, name, code, time_format, country_code)
    values (cid, 'Demo', 'DEMO', '12h', 'GT');
    insert into public.company_modules (company_id, module, enabled)
    select cid, m, true from unnest(array['turnos', 'alertas', 'panico', 'fotos', 'monitoreo', 'ingresos', 'rondas']) m;
    insert into public.clients (id, company_id, name) values (cliente, cid, 'Cliente Demo');

    insert into public.sites (id, company_id, client_id, name, address, lat, lng, radius_m) values
      ('de300000-0000-4000-8000-000000000011', cid, cliente, 'Residencial Demo', 'Dirección inventada 1', v_lat, v_lng, 120),
      ('de300000-0000-4000-8000-000000000012', cid, null, 'Bodegas Demo', 'Dirección inventada 2', v_lat + 0.0060, v_lng + 0.0050, 100),
      ('de300000-0000-4000-8000-000000000013', cid, null, 'Oficinas Demo', 'Dirección inventada 3', v_lat - 0.0062, v_lng - 0.0058, 80);

    -- Un turno de 12 horas al día, de 7:00 a 19:00.
    insert into public.site_posts (id, company_id, site_id, name, cover_from, cover_to, shift_hours, sort_order) values
      ('de300000-0000-4000-8000-000000000021', cid, 'de300000-0000-4000-8000-000000000011', 'Garita principal', '07:00', '19:00', 12, 0),
      ('de300000-0000-4000-8000-000000000022', cid, 'de300000-0000-4000-8000-000000000011', 'Recorrido', '07:00', '19:00', 12, 1),
      ('de300000-0000-4000-8000-000000000023', cid, 'de300000-0000-4000-8000-000000000012', 'Portón', '07:00', '19:00', 12, 0),
      ('de300000-0000-4000-8000-000000000024', cid, 'de300000-0000-4000-8000-000000000013', 'Recepción', '07:00', '19:00', 12, 0);
    insert into public.patrol_points (id, company_id, site_id, name, code, sort_order, lat, lng, located_at)
    select p.id, cid, 'de300000-0000-4000-8000-000000000011', p.nombre, private.patrol_new_code(), p.n, v_lat + p.dlat, v_lng + p.dlng, now()
      from (values
        ('de300000-0000-4000-8000-000000000031'::uuid, 'Entrada',        0,  0.0006,  0.0000),
        ('de300000-0000-4000-8000-000000000032'::uuid, 'Parqueo',        1,  0.0002,  0.0006),
        ('de300000-0000-4000-8000-000000000033'::uuid, 'Muro del fondo', 2, -0.0006,  0.0003),
        ('de300000-0000-4000-8000-000000000034'::uuid, 'Área verde',     3, -0.0002, -0.0006)) p(id, nombre, n, dlat, dlng);
    -- Números de prueba, los mismos que usa la empresa de las pruebas automáticas.
    insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone)
    select cid, s.id, k.kind, k.label, k.phone
      from public.sites s
     cross join (values ('police', 'Policía de prueba', '110'), ('fire', 'Bomberos de prueba', '122')) k(kind, label, phone)
     where s.company_id = cid;

    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change)
    select '00000000-0000-0000-0000-000000000000', c.id, 'authenticated', 'authenticated', c.correo, '', now(),
           '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', ''
      from cuentas c;
    insert into auth.identities (id, user_id, provider_id, provider, identity_data, last_sign_in_at, created_at, updated_at)
    select gen_random_uuid(), c.id, c.id::text, 'email', jsonb_build_object('sub', c.id::text, 'email', c.correo, 'email_verified', true),
           now(), now(), now()
      from cuentas c;
    insert into public.profiles (id, company_id, client_id, role, full_name, email, username)
    select c.id, cid, c.cliente_id, c.rol::public.app_role, c.nombre, case when c.usuario is null then c.correo end, c.usuario from cuentas c;

    insert into public.supervisor_sites (supervisor_id, site_id, company_id)
    select 'de300000-0000-4000-8000-000000000042', s.id, cid from public.sites s where s.company_id = cid;
    insert into public.guard_sites (guard_id, site_id, company_id, post_id)
    values ('de300000-0000-4000-8000-000000000045', 'de300000-0000-4000-8000-000000000011', cid, 'de300000-0000-4000-8000-000000000021');
    raise notice 'Empresa Demo creada (3 sitios, 5 cuentas)';
  end if;

  -- El contorno del primer sitio, una sola vez: si ya tuvo uno, puesto o quitado, es de quien lo use.
  if exists (select 1 from public.sites where id = 'de300000-0000-4000-8000-000000000011' and company_id = cid)
     and not exists (select 1 from public.site_outlines where site_id = 'de300000-0000-4000-8000-000000000011') then
    insert into public.site_outlines (site_id, company_id) values ('de300000-0000-4000-8000-000000000011', cid);
    insert into public.site_outline_corners (site_id, corner, lat, lng)
    select 'de300000-0000-4000-8000-000000000011', e.n, v_lat + e.dlat, v_lng + e.dlng
      from (values (1, 0.0008, -0.0004), (2, 0.0008, 0.0005), (3, 0.0003, 0.0008), (4, -0.0008, 0.0006), (5, -0.0008, -0.0003), (6, -0.0003, -0.0008)) e(n, dlat, dlng);
  end if;

  -- El acceso, siempre.
  update auth.users a
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')), email = c.correo, banned_until = null, updated_at = now()
    from cuentas c where a.id = c.id;
  update auth.identities i set identity_data = i.identity_data || jsonb_build_object('email', c.correo)
    from cuentas c where i.user_id = c.id and i.provider = 'email';
  update public.profiles p set active = true, email = case when c.usuario is null then c.correo end, username = c.usuario
    from cuentas c where p.id = c.id and p.company_id = cid;
  get diagnostics n = row_count;
  if n <> 5 then raise exception 'La empresa Demo tiene % de sus 5 cuentas', n; end if;
  drop table cuentas;
end $$;
