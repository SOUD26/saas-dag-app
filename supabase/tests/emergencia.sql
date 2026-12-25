-- Números de emergencia, respuesta con texto y parte del incidente. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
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
  u_sup uuid; u_guard uuid;
  pe uuid := gen_random_uuid(); ir uuid := gen_random_uuid();
  a uuid; j jsonb; r text := ''; v text; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Emergencia');
  perform pg_temp.mods(co);
  u_sup := pg_temp.mk('supervisor', co, 'Supervisor Emergencia');
  u_guard := pg_temp.mk('guard', co, 'Guarda Emergencia', 'guardaemerg');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio emergencia', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s, co);
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, co, s, u_guard, 'guard', 'Guarda Emergencia', now());
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, kind)
  values (co, s, u_guard, 'panic', pe, 'red', 'PÁNICO', 'panic') returning id into a;
  perform pg_temp.as_user(u_sup);
  perform public.save_site_emergency(s, '[{"kind":"police","label":"PNC Subestación","phone":"2369-0000"},{"kind":"client","label":"Administración","phone":"5555 1234"}]');
  r := pg_temp.t(r, 'E1 el supervisor guarda los números', (select count(*) from public.site_emergency_numbers where site_id = s and active) = 2);
  begin perform public.alert_respond(a, 'text'); r := pg_temp.t(r, 'T1 pide texto', false);
  exception when others then r := pg_temp.t(r, 'T1 pide texto', true); end;
  perform public.alert_respond(a, 'text', 'No salga de la garita, la PNC va');
  perform pg_temp.as_user(u_guard);
  j := public.guard_context();
  select string_agg(e->>'label' || ' ' || (e->>'phone'), ', ') into v from jsonb_array_elements((select x from jsonb_array_elements(j->'sites') x where (x->>'site_id')::uuid = s) -> 'emergency') e;
  r := pg_temp.t(r, 'E2 el guarda ve los números del sitio', coalesce(v, '') like '%23690000%' and coalesce(v, '') like '%55551234%');
  r := pg_temp.t(r, 'E2b el guarda ve el parte pendiente', (j->'pending_report'->>'panic_id') = pe::text);
  r := pg_temp.t(r, 'T2 el guarda ve el mensaje del supervisor', (j->'responses'->0->>'note') = 'No salga de la garita, la PNC va');
  begin perform public.save_site_emergency(s, '[]'); r := pg_temp.t(r, 'E3 el guarda no edita los números', false);
  exception when others then r := pg_temp.t(r, 'E3 el guarda no edita los números', true); end;
  perform public.submit_incident_report(ir, s, pe, '{"what":"Guarda de bodega 4 me disparó","injured":false,"shots":true,"who":"Guarda empresa X","police_came":true,"case_number":"MP-123"}', now());
  perform public.submit_incident_report(ir, s, pe, '{"what":"repetido"}', now());
  r := pg_temp.t(r, 'I1 el parte se guarda una sola vez', (select count(*) from public.incident_reports where id = ir) = 1);
  reset role;
  -- Un solo número por incidente: el informe se adjunta al caso del pánico (ya rojo), sin tarjeta nueva.
  r := pg_temp.t(r, 'I2 el informe no abre otro caso', not exists (select 1 from public.alerts where source_id = ir));
  select severity into v from public.alerts where id = a;
  r := pg_temp.t(r, 'I3 el caso del pánico sigue rojo', v = 'red');
  r := pg_temp.t(r, 'I4 el informe queda en el caso del pánico',
    exists (select 1 from public.alert_messages where alert_id = a and body like 'Informe del guarda%'));
  raise exception E'\nINFORME:\n%', r;
end $$;
