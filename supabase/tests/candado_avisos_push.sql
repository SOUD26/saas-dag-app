-- Prueba: el candado de los avisos push. Los disparadores y tareas de la base emiten un boleto de un solo uso y las
-- funciones de servidor lo canjean con la llave de servicio. Sin boleto válido (o con la llave pública) no pasa.
-- Se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); u_guard uuid := gen_random_uuid(); u_adm uuid := gen_random_uuid(); u_adm2 uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  fila uuid;
  e uuid := gen_random_uuid(); e2 uuid := gen_random_uuid(); pid uuid := gen_random_uuid(); t text; t2 text;
  r text := ''; ok boolean; n int; h jsonb;
begin
  -- Grabadora de llamadas HTTP (solo dentro de esta prueba): guarda las cabeceras de cada llamada.
  create temp table llamadas (url text, headers jsonb, body jsonb) on commit drop;
  grant all on llamadas to public;
  create or replace function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
  returns bigint language plpgsql as $f$ begin insert into pg_temp.llamadas values (url, headers, body); return 1; end $f$;

  insert into public.companies (id, name) values (co, 'Empresa Candado');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u_guard, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u_guard || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username) values (u_guard, co, 'guard', 'Guarda Candado', null, 'guardacandado');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u_adm, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u_adm || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email) values (u_adm, co, 'company_admin', 'Admin Candado', u_adm || '@prueba.invalid');
  -- Segundo administrador: es quien atiende en el punto 6 (quien envió el pánico no puede atenderlo), y el primero recibe "atendido".
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u_adm2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u_adm2 || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email) values (u_adm2, co, 'company_admin', 'Admin Candado Dos', u_adm2 || '@prueba.invalid');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio Candado', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);

  -- 1 un pánico real entra a la cola de avisos (2026-12-21: ya no tiene camino propio) y la cola llama a send-push con
  --   boleto, atado a ESA fila de la cola
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.trigger_panic(e, s, null, 14.6, -90.5, now());
  reset role;
  select id into fila from public.push_outbox where kind = 'panic' and subject_id = e and user_id = u_adm;
  select headers into h from pg_temp.llamadas where url like '%/send-push' and body ->> 'id' = fila::text limit 1;
  t := h ->> 'x-push-ticket';
  r := r || ' | 1 el disparador del pánico manda boleto: ' || case when t is not null and h ->> 'Authorization' like 'Bearer %' then 'ok' else 'FALLA ' || coalesce(h::text, 'sin llamada') end;

  -- 2 el boleto solo sirve para ESE evento y ESE tipo: otro evento, otro tipo u otra función no lo canjean (y no se gasta)
  set local role service_role;
  r := r || ' | 2a evento distinto: ' || case when not public.push_ticket_use(t::uuid, 'send-push', e2, 'one') then 'ok' else 'FALLA' end;
  r := r || ' | 2b tipo distinto: ' || case when not public.push_ticket_use(t::uuid, 'send-push', fila, 'flush') then 'ok' else 'FALLA' end;
  r := r || ' | 2c función distinta: ' || case when not public.push_ticket_use(t::uuid, 'send-panic-push', fila, 'one') then 'ok' else 'FALLA' end;
  -- 3 el correcto sirve UNA sola vez
  r := r || ' | 3a boleto correcto con la llave de servicio: ' || case when public.push_ticket_use(t::uuid, 'send-push', fila, 'one') then 'ok' else 'FALLA' end;
  r := r || ' | 3b el mismo boleto otra vez: ' || case when not public.push_ticket_use(t::uuid, 'send-push', fila, 'one') then 'ok' else 'FALLA' end;
  reset role;

  -- 4 vencido a los 5 min
  t2 := private.push_ticket('send-panic-push', e, 'attended');
  update private.push_tickets set created_at = now() - interval '6 minutes' where token = t2::uuid;
  set local role service_role;
  r := r || ' | 4 boleto vencido: ' || case when not public.push_ticket_use(t2::uuid, 'send-panic-push', e, 'attended') then 'ok' else 'FALLA' end;
  r := r || ' | 4b boleto inventado: ' || case when not public.push_ticket_use(gen_random_uuid(), 'send-panic-push', e, 'panic') then 'ok' else 'FALLA' end;
  reset role;

  -- 5 la llave pública y las sesiones de usuario NO pueden canjear ni emitir boletos ni leer la tabla
  t2 := private.push_ticket('send-push', null, 'flush');
  set local role anon;
  begin perform public.push_ticket_use(t2::uuid, 'send-push', null, 'flush'); ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 5a la llave pública no canjea: ' || case when ok then 'ok' else 'FALLA' end;
  begin perform private.push_ticket('send-push', null, 'flush'); ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 5b la llave pública no emite: ' || case when ok then 'ok' else 'FALLA' end;
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin perform public.push_ticket_use(t2::uuid, 'send-push', null, 'flush'); ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 5c un usuario con sesión no canjea: ' || case when ok then 'ok' else 'FALLA' end;
  begin select count(*) into n from private.push_tickets; ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 5d un usuario con sesión no lee los boletos: ' || case when ok then 'ok' else 'FALLA' end;
  reset role;

  -- 6 los demás emisores de la base también mandan boleto: atendido, aviso de trabajo y reintento de la cola
  delete from pg_temp.llamadas;
  -- Lo atiende el otro administrador: quien lo envió no puede figurar como quien lo atiende (la tabla lo rechaza desde el 2026-12-23).
  update public.panic_events set attended_by = u_adm2, attended_name = 'Alguien', attended_at = now() where id = e;
  select count(*) into n from pg_temp.llamadas l join public.push_outbox o on o.id::text = l.body ->> 'id'
   where l.url like '%/send-push' and o.kind = 'panic_attended' and o.subject_id = e and l.headers ? 'x-push-ticket';
  r := r || ' | 6a "atendido" manda boleto: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  delete from pg_temp.llamadas;
  perform private.push_call(pid);
  perform private.push_call(null);
  select count(*) into n from pg_temp.llamadas where url like '%send-push' and headers ? 'x-push-ticket';
  r := r || ' | 6b send-push (uno y reintento de toda la cola) manda boleto: ' || case when n = 2 then 'ok' else 'FALLA ' || n end;
  set local role service_role;
  r := r || ' | 6c el boleto del reintento de la cola solo canjea como "flush" sin id: ' ||
       case when public.push_ticket_use((select (headers ->> 'x-push-ticket')::uuid from pg_temp.llamadas where body = '{}'::jsonb), 'send-push', null, 'flush') then 'ok' else 'FALLA' end;
  reset role;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
