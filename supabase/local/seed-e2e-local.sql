-- SOLO BASE LOCAL DE PRUEBA (la que levanta `supabase start` dentro del CI en cada corrida; nunca staging ni la real).
-- Crea desde cero la empresa "PRUEBA Claude (borrar)" con los mismos ids, nombres y correos que usan las pruebas de
-- punta a punta (e2e/api.js, e2e/setup.js). Las cuentas de acceso (auth.users) las crea antes ci/sembrar-e2e-local.sh
-- por la API de administración, con estos mismos ids; aquí solo se completa lo de la aplicación.
-- Sin contraseñas ni datos reales. Idempotente.
do $$
declare
  cid constant uuid := '969fe61c-7167-4dab-b902-1d6c5cb23841';
  sitio_b constant uuid := '95cafbd7-8e09-4a7d-a210-52185cd5c954';
  sitio_a constant uuid := 'b7ceab2d-c350-43a2-ac98-d08eaa755104';
  cliente constant uuid := '8218ef49-2eb3-4417-bc56-986b7d94de0e';
  casa constant uuid := '846e7087-1d6f-4d89-bdb5-51053564dfda';
  u record;
  m text;
begin
  for u in select id from (values
      ('53d73eaf-1a27-4030-91e2-6d118a792ad8'::uuid), ('4684f5b2-cf09-4768-a6a5-67a213e2d01e'::uuid),
      ('fad0adb4-2fab-4f96-9026-60cf11889264'::uuid), ('4e392aaf-dd98-4ae4-82cc-33dc55688577'::uuid),
      ('14166633-a63f-487a-bb33-9e5e507b8bf1'::uuid), ('c04d0e6f-8e6d-44fc-b87d-1e24a844395a'::uuid)) t(id)
  loop
    if not exists (select 1 from auth.users where id = u.id) then
      raise exception 'Falta la cuenta % en auth.users: ci/sembrar-e2e-local.sh las crea antes', u.id;
    end if;
  end loop;

  insert into public.companies (id, name, code, time_format, country_code)
  values (cid, 'PRUEBA Claude (borrar)', 'AB3F3C', '12h', 'GT')
  on conflict (id) do update set name = excluded.name, code = excluded.code, time_format = excluded.time_format;
  -- Como "todo encendido": motor nuevo e inicio/fin estrictos.
  update public.company_alert_engine set new_engine = true where company_id = cid;
  update public.company_shift_rules set strict_start = true, strict_end = true where company_id = cid;
  foreach m in array array['turnos','alertas','panico','fotos','monitoreo','ingresos','condominos','rondas'] loop
    insert into public.company_modules (company_id, module, enabled) values (cid, m, true)
    on conflict (company_id, module) do update set enabled = true;
  end loop;

  insert into public.clients (id, company_id, name) values (cliente, cid, 'PRUEBA Cliente Condominio')
  on conflict (id) do nothing;
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m, status) values
    (sitio_b, cid, cliente, 'PRUEBA Sitio B', 14.6407, -90.5133, 100, 'approved'),
    (sitio_a, cid, null, 'PRUEBA Sitio A', 14.6350, -90.5069, 100, 'approved')
  on conflict (id) do nothing;
  insert into public.site_posts (id, company_id, site_id, name, shift_hours, guards_required)
  values ('78119ec6-3bfc-4de5-975e-1d39af1f0ee4', cid, sitio_b, 'Garita principal', 24, 1)
  on conflict (id) do nothing;
  insert into public.site_units (id, company_id, site_id, label) values (casa, cid, sitio_b, 'Casa 1')
  on conflict (id) do nothing;

  insert into public.profiles (id, company_id, client_id, role, full_name, email, username) values
    ('53d73eaf-1a27-4030-91e2-6d118a792ad8', cid, null,    'company_admin', 'PRUEBA Claude (admin de prueba)', 'claude.prueba@example.com', null),
    ('4684f5b2-cf09-4768-a6a5-67a213e2d01e', cid, null,    'supervisor',    'PRUEBA Supervisor',  'claude.supervisor@example.com', null),
    ('fad0adb4-2fab-4f96-9026-60cf11889264', cid, null,    'monitoreo',     'PRUEBA Monitoreo',   'claude.monitoreo@example.com', null),
    ('4e392aaf-dd98-4ae4-82cc-33dc55688577', cid, cliente, 'client',        'PRUEBA Cliente Admin','claude.cliente@example.com', null),
    ('14166633-a63f-487a-bb33-9e5e507b8bf1', cid, cliente, 'resident',      'PRUEBA Condomino',   'claude.condomino@example.com', null),
    ('c04d0e6f-8e6d-44fc-b87d-1e24a844395a', cid, null,    'guard',         'E2E Guarda',         null, 'e2eguarda')
  on conflict (id) do update set company_id = excluded.company_id, client_id = excluded.client_id, role = excluded.role,
    full_name = excluded.full_name, email = excluded.email, username = excluded.username;

  insert into public.unit_members (id, company_id, site_id, unit_id, profile_id, full_name, is_holder)
  values ('07e6999e-ab2d-4867-ac24-68c39362351b', cid, sitio_b, casa, '14166633-a63f-487a-bb33-9e5e507b8bf1', 'PRUEBA Condomino', true)
  on conflict (id) do nothing;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id)
  values ('4684f5b2-cf09-4768-a6a5-67a213e2d01e', sitio_b, cid), ('4684f5b2-cf09-4768-a6a5-67a213e2d01e', sitio_a, cid)
  on conflict do nothing;
  insert into public.guard_sites (guard_id, site_id, company_id, post_id)
  values ('c04d0e6f-8e6d-44fc-b87d-1e24a844395a', sitio_b, cid, '78119ec6-3bfc-4de5-975e-1d39af1f0ee4')
  on conflict do nothing;
  -- Números de emergencia de prueba (110 y 122 no son de nadie): sin ellos nace "Sitio sin números de emergencia" y se
  -- cuela como alerta extra en el Sitio B y el A (el simulacro espera exactamente 1 alerta abierta en el Sitio B).
  insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone)
  select cid, s.id, k.kind, k.label, k.phone
    from (values (sitio_b), (sitio_a)) s(id)
   cross join (values ('police', 'Policía de prueba', '110'), ('fire', 'Bomberos de prueba', '122')) k(kind, label, phone)
   where not exists (select 1 from public.site_emergency_numbers e where e.site_id = s.id and e.kind = k.kind);
  -- Como en staging, el supervisor ya tiene actividad reciente: sin ella, "Supervisor sin actividad" nace antes de que su
  -- pantalla abra y se cuela como 2.ª alerta en el Sitio B (el simulacro espera exactamente 1).
  insert into public.supervisor_activity (user_id, company_id, last_seen_at)
  values ('4684f5b2-cf09-4768-a6a5-67a213e2d01e', cid, now())
  on conflict (user_id) do update set last_seen_at = now();
  raise notice 'Empresa de prueba local lista (PRUEBA Claude, 6 cuentas)';
end $$;
