-- Monitoreo: turnos, relevo por código y aislamiento. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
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

create function pg_temp.mods(p_co uuid) returns void language sql as $f$
  insert into public.company_modules (company_id, module, enabled)
  select p_co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid; u_mon uuid; u_mon2 uuid;
  pe uuid := gen_random_uuid();
  al uuid;
  r text := ''; n int; n2 int; j jsonb; code text; ok boolean;
begin
  insert into public.companies (id, name) values (co, 'Empresa Monitoreo');
  perform pg_temp.mods(co);
  u_admin := pg_temp.mk('company_admin', co, 'Admin M');
  u_sup := pg_temp.mk('supervisor', co, 'Sup M');
  u_guard := pg_temp.mk('guard', co, 'Guarda M', 'guardam');
  u_mon := pg_temp.mk('monitoreo', co, 'Operador Uno', 'mon1');
  u_mon2 := pg_temp.mk('monitoreo', co, 'Operador Dos', 'mon2');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio monitoreo', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s, co);
  -- datos de otra empresa que monitoreo NO debe ver
  insert into public.companies (id, name) values ('00000000-0000-0000-0000-0000000000aa', 'Empresa ajena monitoreo');
  insert into public.sites (company_id, name, lat, lng) values ('00000000-0000-0000-0000-0000000000aa', 'Sitio ajeno monitoreo', 14.7, -90.6);
  al := gen_random_uuid();
  insert into public.alerts (id, company_id, site_id, severity, source, title, kind) values (al, co, s, 'red', 'other', 'Prueba monitoreo', 'otro');

  -- M1 quién puede iniciar turno
  perform pg_temp.as_user(u_guard);
  begin perform public.monitor_start(); r := pg_temp.t(r, 'M1a guarda no inicia turno de monitoreo', false); exception when others then r := pg_temp.t(r, 'M1a guarda no inicia turno de monitoreo', true); end;
  reset role;
  perform pg_temp.as_user(u_admin);
  begin perform public.monitor_start(); r := pg_temp.t(r, 'M1b el admin puede cubrir monitoreo', true); exception when others then r := pg_temp.t(r, 'M1b el admin puede cubrir monitoreo', false); end;
  reset role;
  perform pg_temp.as_user(u_mon);
  perform public.monitor_start();
  j := public.monitor_beat(true, false);
  r := pg_temp.t(r, 'M1c el operador queda de turno (monitor_beat)', (j ->> 'on_duty') is not null and (j ->> 'on_duty') <> 'false');

  -- M2 aislamiento: solo su empresa
  select count(*) into n from public.alerts; select count(*) into n2 from public.sites;
  r := pg_temp.t(r, 'M2a ve la alerta y el sitio de su empresa', n = 1 and n2 = 1);
  select count(*) into n from public.sites where company_id <> co;
  r := pg_temp.t(r, 'M2b no ve sitios de otras empresas', n = 0);
  select count(*) into n from public.staff_records; select count(*) into n2 from public.documents;
  r := pg_temp.t(r, 'M2c no ve fichas de RR.HH. ni documentos', n = 0 and n2 = 0);
  select count(*) into n from public.access_entries;
  r := pg_temp.t(r, 'M2d no ve ingresos de visitantes', n = 0);
  j := public.monitor_code_create(12); code := j ->> 'code';
  r := pg_temp.t(r, 'M3a el operador de turno crea un código de 8+ letras', length(code) >= 8);
  reset role;

  -- M3b operador fuera de turno no crea código
  perform pg_temp.as_user(u_mon2);
  begin perform public.monitor_code_create(12); r := pg_temp.t(r, 'M3b operador sin turno no crea código', false); exception when others then r := pg_temp.t(r, 'M3b operador sin turno no crea código', true); end;
  reset role;

  -- M4 supervisor: no crea código, canjea el del operador, cubre, termina
  perform pg_temp.as_user(u_sup);
  begin perform public.monitor_code_create(12); r := pg_temp.t(r, 'M4a supervisor no crea código', false); exception when others then r := pg_temp.t(r, 'M4a supervisor no crea código', true); end;
  begin perform public.monitor_start(); r := pg_temp.t(r, 'M4b supervisor sin relevo no inicia', false); exception when others then r := pg_temp.t(r, 'M4b supervisor sin relevo no inicia', true); end;
  j := public.monitor_code_redeem('XXXXXXXX');
  r := pg_temp.t(r, 'M4c código malo rechazado', (j ->> 'ok')::boolean is not true);
  j := public.monitor_code_redeem(code);
  r := pg_temp.t(r, 'M4d código bueno aceptado', (j ->> 'ok')::boolean);
  j := public.monitor_code_redeem(code);
  r := pg_temp.t(r, 'M4e el código no se reutiliza', (j ->> 'ok')::boolean is not true);
  perform public.monitor_start();
  select count(*) into n from public.alerts;
  r := pg_temp.t(r, 'M4f cubriendo ve las alertas de la empresa', n = 1);
  select count(*) into n from public.staff_records;
  r := pg_temp.t(r, 'M4g cubriendo no ve fichas de RR.HH.', n = 0);
  perform public.monitor_cover_end();
  begin perform public.monitor_start(); r := pg_temp.t(r, 'M4h terminada la cobertura no inicia', false); exception when others then r := pg_temp.t(r, 'M4h terminada la cobertura no inicia', true); end;
  for n in 1..5 loop j := public.monitor_code_redeem('BADBADBA'); end loop;
  j := public.monitor_code_redeem('BADBADBA');
  r := pg_temp.t(r, 'M5 tras 5 fallos queda bloqueado (' || coalesce(j ->> 'reason', '-') || ')', (j ->> 'ok')::boolean is not true);
  reset role;

  -- M6 la central atiende pánico
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, co, s, u_guard, 'guard', 'Guarda M', now());
  perform pg_temp.as_user(u_mon);
  ok := public.attend_panic(pe);
  r := pg_temp.t(r, 'M6 monitoreo atiende el pánico', ok);
  perform public.alert_respond(al, 'text', 'Monitoreo llamó a PNC');
  r := pg_temp.t(r, 'M6b monitoreo responde la alerta', exists (select 1 from public.alerts where id = al and response_at is not null));
  reset role;

  -- M7 latido viejo = fuera de turno
  update public.monitor_shifts set last_beat_at = now() - interval '3 minutes' where ended_at is null;
  perform pg_temp.as_user(u_admin);
  j := public.monitor_status();
  r := pg_temp.t(r, 'M7 tras 3 min sin latido ya no está de turno', jsonb_array_length(j -> 'on_duty') = 0);
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
