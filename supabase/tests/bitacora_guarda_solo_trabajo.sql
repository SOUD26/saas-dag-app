-- Bitácora del guarda: solo anotaciones de trabajo, nunca notas de cierre del admin, pánico ni avisos del sistema
-- (Isaac 2026-12-19). Datos propios; se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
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
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid;
  l_trabajo uuid := gen_random_uuid(); l_cierre uuid := gen_random_uuid();
  r text := ''; n int; d jsonb;
begin
  insert into public.companies (id, name) values (co, 'Empresa Bitacora Trabajo');
  perform pg_temp.mods(co);
  u_admin := pg_temp.mk('company_admin', co, 'Admin BT');
  u_sup := pg_temp.mk('supervisor', co, 'Supervisor BT');
  u_guard := pg_temp.mk('guard', co, 'Guarda BT', 'guardabt');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio BT', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s, co);

  -- Lo que se ve en la captura de Isaac (cierres del admin, pánico, sistema, "Voy en camino") y las de trabajo.
  insert into public.site_log (id, company_id, site_id, author_id, author_name, author_label, category, body, happened_at) values
    (l_trabajo, co, s, u_guard, 'Guarda BT', null, 'novedad', 'Portón lento', now()),
    (gen_random_uuid(), co, s, u_guard, 'Guarda BT', null, 'sin_novedad', null, now()),
    (gen_random_uuid(), co, s, u_guard, 'Guarda BT', null, 'incidente', 'Carro no se detuvo', now()),
    (gen_random_uuid(), co, s, u_guard, 'Guarda BT', null, 'mantenimiento', 'Foco quemado', now()),
    (gen_random_uuid(), co, s, null, null, null, 'relevo', 'Guarda BT recibió Garita', now()),
    (gen_random_uuid(), co, s, u_sup, 'Supervisor BT', null, 'visita_supervisor', 'Visita de rutina', now()),
    (l_cierre, co, s, u_admin, 'Admin BT', 'Administración', 'respuesta', 'Sin señales del guarda · RESUELTA: Falta · descuento', now()),
    (gen_random_uuid(), co, s, u_sup, 'Supervisor BT', 'Supervisor', 'respuesta', 'Voy en camino · Ronda no hecha', now()),
    (gen_random_uuid(), co, s, null, 'Sistema', 'Sistema', 'respuesta', 'PÁNICO · Vuelve a rojo', now()),
    (gen_random_uuid(), co, s, null, null, null, 'panico', 'Pánico atendido por Supervisor BT', now());

  perform pg_temp.as_user(u_guard);
  select count(*) into n from public.site_log where site_id = s;
  r := pg_temp.t(r, 'G1 el guarda ve las 6 anotaciones de trabajo', n = 6);
  r := pg_temp.t(r, 'G2 el guarda NO ve notas de cierre del admin', not exists (select 1 from public.site_log where body like '%RESUELTA%'));
  r := pg_temp.t(r, 'G3 el guarda NO ve respuestas, pánico ni avisos del sistema',
    not exists (select 1 from public.site_log where category in ('respuesta', 'panico')));
  d := public.guard_log_detail(l_trabajo);
  r := pg_temp.t(r, 'G4 el detalle de una anotación de trabajo se abre', d ->> 'body' = 'Portón lento');
  d := public.guard_log_detail(l_cierre);
  r := pg_temp.t(r, 'G5 el detalle de una nota de cierre NO se abre aunque conozca el id', d is null);
  reset role;

  perform pg_temp.as_user(u_sup);
  select count(*) into n from public.site_log where site_id = s;
  r := pg_temp.t(r, 'S1 el supervisor sigue viendo todo el cuaderno', n = 10);
  reset role;
  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.site_log where site_id = s;
  r := pg_temp.t(r, 'A1 el admin sigue viendo todo el cuaderno', n = 10);
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
