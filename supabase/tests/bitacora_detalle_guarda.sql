-- Bitácora del guarda (detalle) y mensajes de alertas solo de personas. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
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
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); l uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid; u_other uuid;
  a uuid; a2 uuid; r text := ''; j jsonb; d jsonb;
begin
  insert into public.companies (id, name) values (co, 'Empresa Bitacora');
  perform pg_temp.mods(co);
  u_admin := pg_temp.mk('company_admin', co, 'Admin Bit');
  u_sup := pg_temp.mk('supervisor', co, 'Supervisor Bit');
  u_guard := pg_temp.mk('guard', co, 'Guarda Bit', 'guardabit');
  u_other := pg_temp.mk('guard', co, 'Otro Guarda', 'otroguardabit');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio bitacora', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co), (u_other, s, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s, co);

  perform pg_temp.as_user(u_guard);
  perform public.add_log_entry(l, s, null, 'incidente', 'Prueba: puerta forzada', now(), null);
  d := public.guard_log_detail(l);
  r := pg_temp.t(r, 'D1 el guarda ve el detalle de su anotación', d ->> 'body' = 'Prueba: puerta forzada' and d ->> 'site' = 'Sitio bitacora');
  reset role;
  select id into a from public.alerts where source_id = l;
  -- Un aviso interno de escalera (sistema) en una alerta DEL guarda.
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (co, a, s, 'Sistema', 'system', 'escalated', 'Supervisor sin responder: nadie atendió en 8 minutos.');
  perform pg_temp.as_user(u_guard);
  j := public.guard_alert_threads();
  r := pg_temp.t(r, 'T1 solo avisos de sistema: el guarda no ve ninguna conversación', jsonb_array_length(j) = 0);
  perform pg_temp.as_user(u_sup);
  perform public.alert_respond(a, 'text', 'Voy para allá');
  perform pg_temp.as_user(u_guard);
  j := public.guard_alert_threads();
  r := pg_temp.t(r, 'T2 con un mensaje del supervisor aparece la conversación', jsonb_array_length(j) = 1);
  r := pg_temp.t(r, 'T3 solo trae el mensaje de la persona, sin el aviso de sistema', jsonb_array_length(j -> 0 -> 'messages') = 1 and j -> 0 -> 'messages' -> 0 ->> 'role' = 'supervisor');
  r := pg_temp.t(r, 'T4 el mensaje del supervisor cuenta como sin leer', (j -> 0 ->> 'unread')::boolean);
  raise exception E'\nINFORME:\n%', r;
end $$;
