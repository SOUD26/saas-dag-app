-- Prueba: avisos de cierre claros y cierre solo de "Ubicación imprecisa". Datos propios; todo se deshace (INFORME). Esperado: todo "ok". Se corre DESPUÉS de aplicar 20261212000600.
-- Pruebas del botón de pánico (como cada rol real), con datos propios creados aquí dentro.
-- Se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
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
  u_admin uuid; u_guard uuid;
  y uuid; o uuid; n int; v text; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Cierre');
  perform pg_temp.mods(co);
  u_admin := pg_temp.mk('company_admin', co, 'Admin Cierre');
  u_guard := pg_temp.mk('guard', co, 'Guarda Cierre', 'guardacierre');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio Cierre', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);

  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  values (co, s, u_guard, 'other', gen_random_uuid(), 'yellow', 'Ubicación imprecisa', 'precisión 300 m', now() - interval '30 hours', 'ubicacion_imprecisa') returning id into y;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  values (co, s, u_guard, 'other', gen_random_uuid(), 'orange', 'Parte del incidente', 'algo pasó', now(), 'incidente') returning id into o;

  perform pg_temp.as_user(u_admin);
  perform public.case_close(y, 'justified', null, 'revisada por administración');
  perform public.case_close(o, 'justified', null, 'todo en orden');
  reset role;
  select count(*) into n from public.push_outbox where dedupe_key like 'case_closed:' || y::text || '%';
  r := pg_temp.t(r, 'C1 cerrar una marca amarilla no avisa al guarda', n = 0);
  select title || ' | ' || body into v from public.push_outbox where dedupe_key like 'case_closed:' || o::text || '%';
  -- Desde 2026-12-18 (Isaac): un cierre justificado no le pide nada al guarda: no se le avisa.
  r := pg_temp.t(r, 'C2 cerrar un caso naranja justificado NO avisa al guarda', v is null);

  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  values (co, s, u_guard, 'other', gen_random_uuid(), 'yellow', 'Ubicación imprecisa', 'vieja', now() - interval '30 hours', 'ubicacion_imprecisa') returning id into y;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  values (co, s, u_guard, 'other', gen_random_uuid(), 'yellow', 'Ubicación imprecisa', 'reciente', now() - interval '2 hours', 'ubicacion_imprecisa') returning id into o;
  perform private.location_marks_tick();
  r := pg_temp.t(r, 'C3 la marca de más de 24 h se cierra sola', (select case_state from public.alerts where id = y) = 'closed'
                  and (select closed_role from public.alerts where id = y) = 'system');
  r := pg_temp.t(r, 'C4 la marca reciente sigue abierta', (select case_state from public.alerts where id = o) = 'open');
  select count(*) into n from public.alert_case_events where alert_id = y and kind = 'auto_closed';
  r := pg_temp.t(r, 'C5 queda anotado en el expediente', n = 1);
  raise exception E'\nINFORME:\n%', r;
end $$;
