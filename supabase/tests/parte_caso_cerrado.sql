-- El parte del guarda no reabre un pánico cerrado. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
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
  u_guard uuid;
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid();
  r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid(); r3 uuid := gen_random_uuid();
  a1 uuid; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Parte');
  perform pg_temp.mods(co);
  u_guard := pg_temp.mk('guard', co, 'Guarda Parte', 'guardaparte');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio parte', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  select x, co, s, u_guard, 'guard', 'Guarda Parte', now() from unnest(array[p1, p2, p3]) x;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, kind)
  select co, s, u_guard, 'panic', x, 'red', 'PÁNICO', 'panic' from unnest(array[p1, p2, p3]) x;
  update public.alerts set resolved_at = now() where source_id in (p1, p2);
  select id into a1 from public.alerts where source_id = p1;

  perform pg_temp.as_user(u_guard);
  perform public.submit_incident_report(r1, s, p1, '{"what":"Fue una falsa alarma","injured":false}', now());
  perform public.submit_incident_report(r2, s, p2, '{"what":"Me dispararon","shots":true}', now());
  perform public.submit_incident_report(r3, s, p3, '{"what":"Sigo revisando","injured":false}', now());
  reset role;

  r := pg_temp.t(r, 'C1 caso cerrado: no nace alerta nueva', not exists (select 1 from public.alerts where source_id = r1));
  r := pg_temp.t(r, 'C2 caso cerrado: el parte queda en el expediente',
    exists (select 1 from public.alert_messages where alert_id = a1 and author_role = 'guard' and body like '%falsa alarma%'));
  r := pg_temp.t(r, 'C3 el caso sigue cerrado', exists (select 1 from public.alerts where id = a1 and resolved_at is not null));
  -- Isaac 2026-12-15: nunca otro número ni reabrir, ni siquiera con disparos: se adjunta al MISMO caso.
  r := pg_temp.t(r, 'C4 con disparos tampoco nace otro número de caso', not exists (select 1 from public.alerts where source_id = r2));
  r := pg_temp.t(r, 'C4b el informe con disparos queda en el mismo caso cerrado',
    exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
             where a.source_id = p2 and m.body like '%Me dispararon%') and
    exists (select 1 from public.alerts where source_id = p2 and resolved_at is not null));
  r := pg_temp.t(r, 'C5 caso abierto: el informe se adjunta, no nace otra alerta',
    not exists (select 1 from public.alerts where source_id = r3)
    and exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
                 where a.source_id = p3 and m.body like '%Sigo revisando%'));
  raise exception E'\nINFORME:\n%', r;
end $$;