-- Avisos al supervisor, respuesta al guarda y pánico en la bitácora. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
-- Pruebas del botón de pánico (como cada rol real), con datos propios creados aquí dentro.
-- Se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
\ir replica/con_telefono.sql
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
  u_admin uuid; u_sup uuid; u_guard uuid;
  a uuid; r text := ''; v text; n int; j jsonb; pe uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (co, 'Empresa Avisos');
  perform pg_temp.mods(co);
  u_admin := pg_temp.mk('company_admin', co, 'Admin Avisos');
  u_sup := pg_temp.mk('supervisor', co, 'Supervisor Avisos');
  u_guard := pg_temp.mk('guard', co, 'Guarda Avisos', 'guardaavisos');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio avisos', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s, co);

  perform pg_temp.as_user(u_guard);
  perform public.add_log_entry(l, s, null, 'incidente', 'Prueba: puerta forzada', now(), null);
  reset role;
  select id into a from public.alerts where source_id = l;
  select string_agg(coalesce(p.full_name,'?') || ': ' || o.title, ' | ') into v from public.push_outbox o join public.profiles p on p.id = o.user_id where o.dedupe_key like 'alert:' || a::text || '%';
  r := pg_temp.t(r, 'P1 el incidente avisa al supervisor del sitio', v like '%Supervisor Avisos%');
  perform pg_temp.as_user(u_sup);
  perform public.alert_respond(a, 'on_way', 'Llego en 10 min');
  perform public.alert_respond(a, 'on_way', 'Llego en 10 min');  -- el mismo botón otra vez: no dice nada nuevo
  perform public.alert_respond(a, 'on_way', 'Ya voy saliendo');
  reset role;
  select count(*) into n from public.site_log where site_id = s and category = 'respuesta';
  r := pg_temp.t(r, 'R1a cada respuesta distinta queda en la bitácora (2) y la segunda no le cambia la hora', n = 2
    and (select q.attend_state = 'en_camino' and not q.attend_moved from public.alerts q where q.id = a));
  select count(*) into n from public.push_outbox o where o.dedupe_key like 'alert_resp:' || a::text || ':on_way:%';
  r := pg_temp.t(r, 'R1b el guarda recibe un aviso por respuesta distinta, y uno solo de la repetida', n = 2);
  perform pg_temp.as_user(u_guard);
  j := public.guard_context();
  r := pg_temp.t(r, 'R2 el guarda ve la respuesta del supervisor', (j -> 'responses' -> 0 ->> 'kind') is not null and (j -> 'responses' -> 0 ->> 'name') = 'Supervisor Avisos');
  begin
    perform public.alert_respond(a, 'ack');
    r := pg_temp.t(r, 'R3 el guarda no responde', false);
  exception when others then r := pg_temp.t(r, 'R3 el guarda no responde', true); end;
  reset role;
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, co, s, u_guard, 'guard', 'Guarda Avisos', now() - interval '3 minutes');
  update public.panic_events set attended_by = u_admin, attended_name = 'Admin Avisos', attended_at = now() where id = pe;
  select count(*) into n from public.site_log where site_id = s and category = 'panico';
  r := pg_temp.t(r, 'K1 el pánico activado y atendido queda en la bitácora (2 líneas)', n = 2);
  select count(*) into n from public.push_outbox where kind = 'alert' and title like '%PÁNICO%' and company_id = co;
  r := pg_temp.t(r, 'K2 el pánico insertado a mano no duplica avisos', n = 0);
  raise exception E'\nINFORME:\n%', r;
end $$;
