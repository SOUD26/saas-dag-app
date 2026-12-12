-- Pruebas del historial del cliente, licencia (posponer), términos y país, como cada rol real.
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
create function pg_temp.mkc(p_role text, p_co uuid, p_client uuid, p_name text) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, client_id, role, full_name, email)
  values (u, p_co, p_client, p_role::public.app_role, p_name, u || '@prueba.invalid');
  return u;
end $f$;
-- Pruebas: historial de visitas del cliente, posponer licencia, términos de uso, país y documentos por país.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
do $$
declare
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); c3 uuid := gen_random_uuid();
  cl1 uuid := gen_random_uuid(); cl2 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s1b uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid();
  u_admin uuid; u_admin2 uuid; u_client uuid; u_client2 uuid; u_res uuid; u_guard uuid; u_other_admin uuid; u_super uuid; u_ec uuid; u_sup uuid; u_mon uuid;
  r text := ''; n bigint; v record; t_lic uuid; d date; msg text;
begin
  insert into public.companies (id, name) values (c1, 'Empresa Cliente Historial'), (c2, 'Otra Empresa Historial');
  perform pg_temp.mods(c1); perform pg_temp.mods(c2);
  insert into public.company_modules (company_id, module, enabled) values (c1, 'ingresos', true), (c2, 'ingresos', true)
    on conflict (company_id, module) do update set enabled = true;
  insert into public.clients (id, company_id, name) values (cl1, c1, 'Residencial Uno'), (cl2, c1, 'Residencial Dos');
  u_admin := pg_temp.mk('company_admin', c1, 'Admin Uno');
  u_admin2 := pg_temp.mk('company_admin', c1, 'Admin Uno B');
  u_other_admin := pg_temp.mk('company_admin', c2, 'Admin Dos');
  u_guard := pg_temp.mk('guard', c1, 'Guarda Uno', 'guardacli');
  u_sup := pg_temp.mk('supervisor', c1, 'Supervisor Uno');
  u_mon := pg_temp.mk('monitoreo', c1, 'Monitoreo Uno');
  u_super := pg_temp.mk('super_admin', null, 'Super');
  u_res := pg_temp.mkc('resident', c1, cl1, 'Condomino Uno');
  u_client := pg_temp.mkc('client', c1, cl1, 'Cliente Uno');
  u_client2 := pg_temp.mkc('client', c1, cl2, 'Cliente Dos');
  insert into public.sites (id, company_id, name, lat, lng, visitor_control, client_id, status)
  values (s1, c1, 'Sitio Uno', 14.6, -90.5, true, cl1, 'approved'),
         (s1b, c1, 'Sitio Uno B', 14.6, -90.5, true, cl1, 'approved'),
         (s2, c1, 'Sitio Dos', 14.6, -90.5, true, cl2, 'approved'),
         (s3, c2, 'Sitio Ajeno', 14.6, -90.5, true, null, 'approved');
  insert into public.access_entries (id, company_id, site_id, kind, plate, person_name, doc_kind, doc_number, destination, entered_at)
  values (gen_random_uuid(), c1, s1, 'vehicle', 'P111AAA', 'José Pérez', 'dpi', '2567 41839 0101', 'Casa 5', now()),
         (gen_random_uuid(), c1, s1b, 'pedestrian', null, 'Ana López', 'dpi', '1234567890101', 'Casa 9', now()),
         (gen_random_uuid(), c1, s2, 'vehicle', 'P222BBB', 'Visita de Dos', 'dpi', '9999 88888 0202', 'Casa 1', now()),
         (gen_random_uuid(), c2, s3, 'vehicle', 'P333CCC', 'Visita Ajena', 'dpi', '7777 66666 0303', 'Casa 2', now());

  -- ===== 1. Historial del cliente =====
  perform pg_temp.as_user(u_client);
  select count(*) into n from public.client_visits();
  r := pg_temp.t(r, 'C1 el cliente ve las visitas de sus 2 sitios (2)', n = 2);
  select count(*) into n from public.client_visits() where site_name in ('Sitio Dos', 'Sitio Ajeno') or person_name in ('Visita de Dos', 'Visita Ajena');
  r := pg_temp.t(r, 'C2 no ve otro cliente ni otra empresa (0)', n = 0);
  select count(*) into n from public.client_visits(s2);
  r := pg_temp.t(r, 'C3 pedir el sitio de otro cliente no devuelve nada (0)', n = 0);
  select count(*) into n from public.client_visits(s3);
  r := pg_temp.t(r, 'C4 pedir un sitio de otra empresa no devuelve nada (0)', n = 0);
  select * into v from public.client_visits(s1) limit 1;
  r := pg_temp.t(r, 'C5 documento recortado a los últimos 4', v.doc_last4 = '0101' and length(v.doc_last4) = 4);
  select count(*) into n from public.client_visits() where doc_last4 is null or doc_last4 !~ '^[A-Za-z0-9]{1,4}$';
  r := pg_temp.t(r, 'C6 nunca sale el número completo (0)', n = 0);
  select count(*) into n from public.client_visits(p_q => 'P111');
  r := pg_temp.t(r, 'C7 busca por placa (1)', n = 1);
  select count(*) into n from public.client_visits(p_q => 'jose perez');
  r := pg_temp.t(r, 'C8 busca por nombre sin tildes (1)', n = 1);
  select count(*) into n from public.client_visits(p_q => '2567 41839');
  r := pg_temp.t(r, 'C9 no se busca por número de documento (0)', n = 0);
  begin
    perform 1 from public.access_entries limit 1;
    r := pg_temp.t(r, 'C10 el cliente no lee access_entries directo', not exists (select 1 from public.access_entries));
  exception when others then r := pg_temp.t(r, 'C10 el cliente no lee access_entries directo', true); end;
  begin
    update public.access_entries set person_name = 'x';
    r := pg_temp.t(r, 'C11 el cliente no escribe visitas', false);
  exception when others then r := pg_temp.t(r, 'C11 el cliente no escribe visitas', true); end;
  reset role;

  perform pg_temp.as_user(u_client2);
  select count(*) into n from public.client_visits();
  r := pg_temp.t(r, 'C12 el otro cliente solo ve lo suyo (1)', n = 1);
  reset role;

  foreach msg in array array['resident', 'guard', 'admin'] loop
    perform pg_temp.as_user(case msg when 'resident' then u_res when 'guard' then u_guard else u_admin end);
    begin
      perform count(*) from public.client_visits();
      r := pg_temp.t(r, 'C13 ' || msg || ' no usa client_visits', false);
    exception when others then r := pg_temp.t(r, 'C13 ' || msg || ' no usa client_visits', sqlstate = '42501'); end;
    reset role;
  end loop;

  update public.company_modules set enabled = false where company_id = c1 and module = 'ingresos';
  perform pg_temp.as_user(u_client);
  begin
    perform count(*) from public.client_visits();
    r := pg_temp.t(r, 'C14 sin módulo de visitas no hay historial', false);
  exception when others then r := pg_temp.t(r, 'C14 sin módulo de visitas no hay historial', sqlstate = '42501'); end;
  reset role;
  update public.company_modules set enabled = true where company_id = c1 and module = 'ingresos';

  -- ===== 2. Licencia: posponer =====
  select t.id into t_lic from public.document_types t where t.company_id = c1 and t.key = 'digessp_license';
  r := pg_temp.t(r, 'L0 la empresa nueva tiene el tipo de licencia', t_lic is not null);
  insert into public.documents (company_id, type_id, number, expires_on) values (c1, t_lic, 'LIC-1', current_date + 20);

  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.document_alerts(c1, 30) where owner_kind = 'company' and type_key = 'digessp_license';
  r := pg_temp.t(r, 'L1 la licencia por vencer sale en los avisos (1)', n = 1);
  begin
    perform public.snooze_document_alert(c1, t_lic, 30, 'ab');
    r := pg_temp.t(r, 'L2 sin nota no se pospone', false);
  exception when others then r := pg_temp.t(r, 'L2 sin nota no se pospone', sqlstate = '22023'); end;
  begin
    perform public.snooze_document_alert(c1, t_lic, 45, 'Esperando la resolución');
    r := pg_temp.t(r, 'L3 solo 30, 60 o 90 días', false);
  exception when others then r := pg_temp.t(r, 'L3 solo 30, 60 o 90 días', sqlstate = '22023'); end;
  d := public.snooze_document_alert(c1, t_lic, 90, 'Esperando la resolución de la renovación');
  r := pg_temp.t(r, 'L4 pide 90 días pero se ajusta a una semana antes del vencimiento', d = current_date + 13);
  select count(*) into n from public.document_alerts(c1, 30) where owner_kind = 'company' and type_key = 'digessp_license';
  r := pg_temp.t(r, 'L5 con aplazo vigente el aviso no sale (0)', n = 0);
  select count(*) into n from public.document_snoozes where company_id = c1 and length(note) >= 5 and created_by = u_admin and kind = 'snooze';
  r := pg_temp.t(r, 'L6 el aplazo queda guardado con quién y por qué (1)', n = 1);
  begin
    insert into public.document_snoozes (company_id, type_id, document_id, days, until, note)
    values (c1, t_lic, (select id from public.documents where company_id = c1 limit 1), 30, current_date + 5, 'directo no');
    r := pg_temp.t(r, 'L7 no se escribe aplazo por fuera de la función', false);
  exception when others then r := pg_temp.t(r, 'L7 no se escribe aplazo por fuera de la función', true); end;
  begin
    perform public.snooze_document_alert(c1, t_lic, 30, 'Quiero no renovar', 'no_renew');
    r := pg_temp.t(r, 'L7b no renovar solo después de vencida', false);
  exception when others then r := pg_temp.t(r, 'L7b no renovar solo después de vencida', sqlstate = '22023'); end;
  reset role;

  perform pg_temp.as_user(u_other_admin);
  begin
    perform public.snooze_document_alert(c1, t_lic, 30, 'Intento de otra empresa');
    r := pg_temp.t(r, 'L8 otra empresa no pospone', false);
  exception when others then r := pg_temp.t(r, 'L8 otra empresa no pospone', sqlstate = '42501'); end;
  select count(*) into n from public.document_snoozes;
  r := pg_temp.t(r, 'L9 otra empresa no ve aplazos ajenos (0)', n = 0);
  reset role;

  -- el aplazo terminado hace volver el aviso
  update public.document_snoozes set until = current_date - 1 where company_id = c1;
  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.document_alerts(c1, 30) where owner_kind = 'company' and type_key = 'digessp_license';
  r := pg_temp.t(r, 'L10 al terminar el aplazo el aviso vuelve (1)', n = 1);
  reset role;

  -- faltan 7 días o menos: no se pospone
  update public.documents set expires_on = current_date + 5 where company_id = c1 and type_id = t_lic;
  perform pg_temp.as_user(u_admin);
  begin
    perform public.snooze_document_alert(c1, t_lic, 30, 'Intento a una semana de vencer');
    r := pg_temp.t(r, 'L11 a 7 días o menos no se pospone', false);
  exception when others then r := pg_temp.t(r, 'L11 a 7 días o menos no se pospone', sqlstate = '22023'); end;
  reset role;

  -- vencida: se puede posponer el aviso, y el estado sigue vencido
  update public.documents set expires_on = current_date - 3 where company_id = c1 and type_id = t_lic;
  perform pg_temp.as_user(u_admin);
  d := public.snooze_document_alert(c1, t_lic, 30, 'Renovación en trámite, vencida');
  r := pg_temp.t(r, 'L12 vencida: se pospone el aviso 30 días', d = current_date + 30);
  select count(*) into n from public.document_alerts(c1, 30) where owner_kind = 'company' and type_key = 'digessp_license';
  r := pg_temp.t(r, 'L13 vencida pospuesta: el aviso no sale (0)', n = 0);
  select count(*) into n from public.documents where company_id = c1 and type_id = t_lic and expires_on < current_date;
  r := pg_temp.t(r, 'L14 la licencia sigue figurando vencida (1)', n = 1);
  -- renovación: documento nuevo, el aplazo del viejo no lo esconde
  reset role;
  insert into public.documents (company_id, type_id, number, expires_on) values (c1, t_lic, 'LIC-2', current_date + 10);
  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.document_alerts(c1, 30) where owner_kind = 'company' and type_key = 'digessp_license';
  r := pg_temp.t(r, 'L15 la renovación nueva avisa por su cuenta (1)', n = 1);
  reset role;
  -- no renovar tras vencida
  update public.documents set expires_on = current_date - 1 where company_id = c1 and number = 'LIC-2';
  perform pg_temp.as_user(u_admin);
  d := public.snooze_document_alert(c1, t_lic, null, 'Decidimos no renovar esta licencia', 'no_renew');
  select count(*) into n from public.document_alerts(c1, 30) where owner_kind = 'company' and type_key = 'digessp_license';
  r := pg_temp.t(r, 'L16 no renovar cierra el aviso (0)', n = 0 and d = 'infinity'::date);
  begin
    perform public.snooze_document_alert(c1, t_lic, 30, 'ab');
    r := pg_temp.t(r, 'L2b sin nota (de nuevo) no se pospone', false);
  exception when others then r := pg_temp.t(r, 'L2b sin nota (de nuevo) no se pospone', sqlstate = '22023'); end;
  reset role;

  -- ===== 3. Términos de uso =====
  perform pg_temp.as_user(u_admin);
  r := pg_temp.t(r, 'T1 el administrador nuevo debe aceptar', (public.my_terms_status() ->> 'needed')::boolean);
  begin
    perform public.accept_terms('otra-version');
    r := pg_temp.t(r, 'T2 solo se acepta la versión vigente', false);
  exception when others then r := pg_temp.t(r, 'T2 solo se acepta la versión vigente', sqlstate = '22023'); end;
  perform public.accept_terms(public.my_terms_status() ->> 'version');
  perform public.accept_terms(public.my_terms_status() ->> 'version');
  r := pg_temp.t(r, 'T3 tras aceptar ya no pide (y aceptar dos veces no falla)', not (public.my_terms_status() ->> 'needed')::boolean);
  select count(*) into n from public.terms_acceptances where user_id = u_admin;
  r := pg_temp.t(r, 'T4 queda una sola aceptación guardada (1)', n = 1);
  reset role;
  perform pg_temp.as_user(u_admin2);
  r := pg_temp.t(r, 'T5 otro administrador debe aceptar por su cuenta', (public.my_terms_status() ->> 'needed')::boolean);
  select count(*) into n from public.terms_acceptances;
  r := pg_temp.t(r, 'T6 solo ve las aceptaciones de su empresa (1)', n = 1);
  reset role;
  perform pg_temp.as_user(u_other_admin);
  select count(*) into n from public.terms_acceptances;
  r := pg_temp.t(r, 'T7 otra empresa no ve aceptaciones ajenas (0)', n = 0);
  reset role;
  -- todos los roles con empresa aceptan, cada uno con su rol guardado
  foreach msg in array array['guard', 'client', 'resident'] loop
    perform pg_temp.as_user(case msg when 'guard' then u_guard when 'client' then u_client else u_res end);
    r := pg_temp.t(r, 'T8 ' || msg || ' debe aceptar al entrar', (public.my_terms_status() ->> 'needed')::boolean);
    perform public.accept_terms(public.my_terms_status() ->> 'version');
    r := pg_temp.t(r, 'T9 ' || msg || ' ya aceptó y no se le vuelve a pedir', not (public.my_terms_status() ->> 'needed')::boolean);
    reset role;
    r := pg_temp.t(r, 'T10 ' || msg || ' queda guardado con su rol',
      exists (select 1 from public.terms_acceptances where role = msg::public.app_role
              and user_id = case msg when 'guard' then u_guard when 'client' then u_client else u_res end));
  end loop;
  perform pg_temp.as_user(u_other_admin);
  r := pg_temp.t(r, 'T11 el admin de otra empresa también debe aceptar', (public.my_terms_status() ->> 'needed')::boolean);
  reset role;
  perform pg_temp.as_user(u_sup);
  r := pg_temp.t(r, 'T12 supervisor debe aceptar', (public.my_terms_status() ->> 'needed')::boolean);
  reset role;
  perform pg_temp.as_user(u_mon);
  r := pg_temp.t(r, 'T13 monitoreo debe aceptar', (public.my_terms_status() ->> 'needed')::boolean);
  reset role;
  r := pg_temp.t(r, 'T14 los textos son por rol: se guardaron 4 roles distintos', (select count(distinct role) from public.terms_acceptances where company_id = c1) = 4);
  perform pg_temp.as_user(u_super);
  r := pg_temp.t(r, 'T15 el súper admin nunca debe aceptar', not (public.my_terms_status() ->> 'needed')::boolean);
  reset role;

  -- ===== 4. País =====
  perform set_config('request.jwt.claims', '{}', true);
  r := pg_temp.t(r, 'P1 Guatemala: 502 y 8 dígitos', exists (select 1 from public.countries where code = 'GT' and dial_code = '502' and phone_digits = 8));
  r := pg_temp.t(r, 'P3 la empresa nueva sin país queda en Guatemala', (select country_code from public.companies where id = c1) = 'GT');
  r := pg_temp.t(r, 'P4 empresa GT: tiene tarjeta de salud',
    exists (select 1 from public.document_types where company_id = c1 and key = 'health_card'));
  insert into public.countries (code, name, dial_code, phone_digits) values ('EC', 'Ecuador (prueba)', '593', 9);
  insert into public.companies (id, name, country_code) values (c3, 'Empresa otro país', 'EC');
  r := pg_temp.t(r, 'P4b empresa de otro país: sin tipos propios de Guatemala',
    not exists (select 1 from public.document_types where company_id = c3 and key in ('health_card', 'digessp_license', 'rtu'))
    and exists (select 1 from public.document_types where company_id = c3 and key = 'dpi'));
  u_ec := pg_temp.mk('guard', c3, 'Guarda otro país', 'guardaec');
  perform pg_temp.as_user(u_ec);
  r := pg_temp.t(r, 'P4d el guarda de una empresa de otro país recibe su código (+593) y largo (9)',
    (public.my_country() ->> 'dial_code') = '593' and (public.my_country() ->> 'phone_digits')::int = 9);
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  update public.companies set country_code = 'EC' where id = c1;
  r := pg_temp.t(r, 'P4c al cambiar de país no se borra ningún tipo',
    exists (select 1 from public.document_types where company_id = c1 and key = 'digessp_license'));
  update public.companies set country_code = 'GT' where id = c1;
  r := pg_temp.t(r, 'P5 los tipos propios de Guatemala quedan marcados GT',
    (select count(*) from public.document_types where company_id = c1 and key in ('digessp_license', 'rtu', 'digecam_authorization') and country_code = 'GT') = 3);
  raise exception E'\nINFORME:\n%', r;
end $$;
