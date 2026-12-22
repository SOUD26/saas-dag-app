-- Alerta roja de sitio sin Policía/Bomberos. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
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
  r text := ''; n int; sev text; v text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Sin Emergencia');
  perform pg_temp.mods(co);
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio sin emergencia', 14.6, -90.5);
  perform private.emergency_gap_tick();
  select count(*), max(severity) into n, sev from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia' and reviewed_at is null;
  r := pg_temp.t(r, 'E1 sin números: una alerta abierta naranja (aviso de configuración)', n = 1 and sev = 'orange');
  perform private.emergency_gap_tick();
  select count(*) into n from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia';
  r := pg_temp.t(r, 'E2 repetir el reloj no duplica la alerta', n = 1);
  insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone) values (co, s, 'police', 'PNC', '110'), (co, s, 'fire', 'Bomberos', '122');
  perform private.emergency_gap_tick();
  select count(*) into n from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia' and reviewed_at is null and case_state <> 'closed';
  r := pg_temp.t(r, 'E3 con Policía y Bomberos la alerta se cierra', n = 0);
  update public.site_emergency_numbers set active = false where site_id = s and kind = 'fire';
  perform private.emergency_gap_tick();
  select count(*) into n from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia' and reviewed_at is null;
  r := pg_temp.t(r, 'E4 si falta de nuevo uno, hay una alerta abierta otra vez', n = 1);
  -- H-25 (2026-12-21): no revive la alerta ya revisada ni le cambia la fecha; abre una NUEVA y la vieja queda como estaba.
  select count(*) into n from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia';
  r := pg_temp.t(r, 'E4b es una alerta nueva: la anterior sigue revisada (2 en total)', n = 2
    and (select count(*) from public.alerts where site_id = s and title = 'Sitio sin números de emergencia' and reviewed_at is not null and review_note = 'Se cargaron los números de emergencia.') = 1);
  select case_state into v from public.alerts where site_id = s and title = 'Sitio sin números de emergencia' and reviewed_at is null;
  r := pg_temp.t(r, 'E4c la nueva nace abierta (ya no queda "closed" como al revivir la vieja)', v = 'open' or v = 'escalated');
  raise exception E'\nINFORME:\n%', r;
end $$;
