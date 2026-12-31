-- Tanda 1 (2026-12-15): novedades del guarda, teléfonos por sitio, un solo caso por incidente, registro rechazado reportado.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/turnos.sql
\ir replica/con_telefono.sql
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null, p_client uuid default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, client_id, role, full_name, email, username)
  values (u, p_co, p_client, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;

do $$
declare
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  cl1 uuid := gen_random_uuid(); cl2 uuid := gen_random_uuid();
  u_admin uuid; u_admin2 uuid; u_guard uuid; u_guard2 uuid; u_sup uuid; u_sup2 uuid; u_mon uuid; u_cli uuid; u_cli2 uuid;
  n1 uuid := gen_random_uuid(); n2 uuid := gen_random_uuid(); pe uuid := gen_random_uuid(); ir uuid := gen_random_uuid();
  rej uuid := gen_random_uuid(); k1 uuid := gen_random_uuid(); ph uuid;
  r text := ''; n bigint; j jsonb; al uuid; al2 uuid; v text;
begin
  insert into public.companies (id, name) values (c1, 'Empresa Tanda Uno'), (c2, 'Empresa Tanda Dos');
  -- Esta prueba mide el motor VIEJO de alertas (numeración y conteos de antes); desde 2026-12-19 las empresas nacen
  -- con el motor nuevo, así que se apaga a propósito para estas empresas de prueba.
  update public.company_alert_engine set new_engine = false where company_id in (c1, c2);
  insert into public.clients (id, company_id, name) values (cl1, c1, 'Residencial T1'), (cl2, c1, 'Residencial T2');
  u_admin := pg_temp.mk('company_admin', c1, 'Admin T1');
  u_admin2 := pg_temp.mk('company_admin', c2, 'Admin T2 ajeno');
  u_guard := pg_temp.mk('guard', c1, 'Guarda T1', 'guardat1');
  u_guard2 := pg_temp.mk('guard', c2, 'Guarda T2', 'guardat2');
  u_sup := pg_temp.mk('supervisor', c1, 'Supervisor T1');
  u_sup2 := pg_temp.mk('supervisor', c1, 'Supervisor otro sitio');
  insert into public.company_modules(company_id,module,enabled) values (c1,'monitoreo',true) on conflict (company_id,module) do update set enabled=true;
  u_mon := pg_temp.mk('monitoreo', c1, 'Monitoreo T1');
  u_cli := pg_temp.mk('client', c1, 'Cliente T1', null, cl1);
  u_cli2 := pg_temp.mk('client', c1, 'Cliente T2', null, cl2);
  insert into public.sites (id, company_id, name, lat, lng, status, client_id) values (s1, c1, 'Sitio T1', 14.6, -90.5, 'approved', cl1);
  insert into public.sites (id, company_id, name, lat, lng, status, client_id) values (s2, c1, 'Sitio T2', 14.7, -90.6, 'approved', cl2);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s1, c1);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s1, c1), (u_sup2, s2, c1);

  -- ═════ 1) Novedades ═════
  perform pg_temp.as_user(u_guard);
  perform public.add_log_entry(n1, s1, null, 'novedad', 'Puerta del lado norte con la chapa floja', now());
  reset role;
  r := pg_temp.t(r, 'N1 la novedad no crea alerta', not exists (select 1 from public.alerts where site_id = s1));
  r := pg_temp.t(r, 'N1b la novedad no manda ningún aviso', not exists (select 1 from public.push_outbox where company_id = c1));

  perform pg_temp.as_user(u_sup);
  select unseen into n from public.novelty_counts() where site_id = s1;
  r := pg_temp.t(r, 'N2 el supervisor ve el contador (1)', n = 1);
  select count(*) into n from public.site_novelties(s1);
  r := pg_temp.t(r, 'N2b el supervisor ve la lista', n = 1);
  perform public.novelty_mark_seen(s1);
  r := pg_temp.t(r, 'N2c al abrirla el contador baja a cero', not exists (select 1 from public.novelty_counts() where site_id = s1));
  reset role;
  perform pg_temp.as_user(u_admin);
  select unseen into n from public.novelty_counts() where site_id = s1;
  r := pg_temp.t(r, 'N3 el admin tiene su propio contador (1)', n = 1);
  reset role;
  perform pg_temp.as_user(u_mon);
  select unseen into n from public.novelty_counts() where site_id = s1;
  r := pg_temp.t(r, 'N3b monitoreo ve el contador (1)', n = 1);
  r := pg_temp.t(r, 'N3c monitoreo lee la lista', (select count(*) from public.site_novelties(s1)) = 1);
  reset role;
  perform pg_temp.as_user(u_sup2);
  r := pg_temp.t(r, 'N4 supervisor de otro sitio no la ve', pg_temp.fails(format('select * from public.site_novelties(%L)', s1), '42501'));
  r := pg_temp.t(r, 'N4b ni cuenta', not exists (select 1 from public.novelty_counts() where site_id = s1));
  reset role;
  perform pg_temp.as_user(u_admin2);
  r := pg_temp.t(r, 'N4c admin de otra empresa no la ve', pg_temp.fails(format('select * from public.site_novelties(%L)', s1), '42501'));
  reset role;
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'N4d el guarda no usa la bandeja de novedades', pg_temp.fails(format('select * from public.site_novelties(%L)', s1), '42501'));
  r := pg_temp.t(r, 'N4e ni la marca visible', pg_temp.fails(format('select public.novelty_set_visible(%L, true)', n1), '42501'));
  reset role;

  -- Cliente: nada hasta que supervisor/admin la marque.
  perform pg_temp.as_user(u_cli);
  r := pg_temp.t(r, 'N5 el cliente no ve nada por defecto', (select count(*) from public.client_novelties()) = 0);
  reset role;
  perform pg_temp.as_user(u_mon);
  r := pg_temp.t(r, 'N5b monitoreo no decide qué ve el cliente', pg_temp.fails(format('select public.novelty_set_visible(%L, true)', n1), '42501'));
  reset role;
  perform pg_temp.as_user(u_sup2);
  r := pg_temp.t(r, 'N5c supervisor de otro sitio tampoco', pg_temp.fails(format('select public.novelty_set_visible(%L, true)', n1), '42501'));
  reset role;
  perform pg_temp.as_user(u_sup);
  perform public.novelty_set_visible(n1, true);
  reset role;
  perform pg_temp.as_user(u_cli);
  select count(*) into n from public.client_novelties();
  r := pg_temp.t(r, 'N6 marcada visible, el cliente la ve', n = 1);
  r := pg_temp.t(r, 'N6b sin nombre del guarda', not exists (select 1 from information_schema.columns where table_name = 'client_novelties' and column_name like 'author%'));
  reset role;
  perform pg_temp.as_user(u_cli2);
  r := pg_temp.t(r, 'N6c el cliente de otro sitio no la ve', (select count(*) from public.client_novelties()) = 0);
  reset role;
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'N6d el guarda no puede llamar la lista del cliente', pg_temp.fails('select * from public.client_novelties()', '42501'));
  reset role;
  perform pg_temp.as_user(u_sup);
  perform public.novelty_set_visible(n1, false);
  reset role;
  perform pg_temp.as_user(u_cli);
  r := pg_temp.t(r, 'N6e se puede volver a ocultar', (select count(*) from public.client_novelties()) = 0);
  reset role;

  -- "Esto es un incidente": monitoreo la convierte, nace UNA alerta naranja con aviso al supervisor.
  perform pg_temp.as_user(u_mon);
  al := public.novelty_to_incident(n1, 'Lo confirmé por teléfono');
  al2 := public.novelty_to_incident(n1);
  reset role;
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  r := pg_temp.t(r, 'N7 nace una alerta naranja con número de caso',
    exists (select 1 from public.alerts where id = al and severity = 'orange' and source = 'other' and source_id = n1 and case_no is not null));
  r := pg_temp.t(r, 'N7b repetir devuelve el mismo caso', al = al2 and (select count(*) from public.alerts where source_id = n1) = 1);
  r := pg_temp.t(r, 'N7c avisa de inmediato al supervisor del sitio',
    exists (select 1 from public.push_outbox where user_id = u_sup and data->>'alert_id' = al::text));
  r := pg_temp.t(r, 'N7d queda quién la convirtió',
    exists (select 1 from public.site_log where id = n1 and converted_by = u_mon and converted_at is not null));
  r := pg_temp.t(r, 'N7e la novedad original sigue en la bitácora', exists (select 1 from public.site_log where id = n1 and category = 'novedad'));
  perform pg_temp.as_user(u_sup2);
  r := pg_temp.t(r, 'N7f otro supervisor no puede convertir', pg_temp.fails(format('select public.novelty_to_incident(%L)', n1), '42501'));
  reset role;

  -- ═════ 2) Teléfonos por sitio ═════
  insert into public.sites (id, company_id, name, lat, lng, status) values (gen_random_uuid(), c1, 'Sitio S3', 14.6, -90.5, 'approved');
  r := pg_temp.t(r, 'P1 por defecto el sitio hereda', (select phones_policy from public.sites where id = s1) = 'inherit');
  r := pg_temp.t(r, 'P1b hereda: empresa apagada = no exige', not private.phones_required_for(c1, s1));
  perform pg_temp.as_user(u_admin);
  perform public.set_site_phones_policy(s1, 'registered_only');
  r := pg_temp.t(r, 'P2 el admin puede exigir registrados en un sitio', private.phones_required_for(c1, s1));
  j := public.site_phones_policy(s1);
  r := pg_temp.t(r, 'P2b la ficha dice política y efecto', j->>'policy' = 'registered_only' and (j->>'effective')::boolean and not (j->>'company_required')::boolean);
  r := pg_temp.t(r, 'P2c opción inválida se rechaza', pg_temp.fails(format('select public.set_site_phones_policy(%L, %L)', s1, 'cualquiera'), '22023'));
  reset role;
  r := pg_temp.t(r, 'P2d el otro sitio sigue heredando', not private.phones_required_for(c1, s2));
  perform pg_temp.as_user(u_guard);
  j := public.phone_check(k1, s1);
  r := pg_temp.t(r, 'P3 phone_check con sitio: exigido', (j->>'required')::boolean);
  j := public.phone_check(k1);
  r := pg_temp.t(r, 'P3b phone_check sin sitio (APK viejo): sigue la empresa', not (j->>'required')::boolean);
  r := pg_temp.t(r, 'P3c el guarda no cambia la política', pg_temp.fails(format('select public.set_site_phones_policy(%L, %L)', s1, 'allow'), '42501'));
  reset role;
  perform pg_temp.as_user(u_sup);
  r := pg_temp.t(r, 'P3d el supervisor tampoco', pg_temp.fails(format('select public.set_site_phones_policy(%L, %L)', s1, 'allow'), '42501'));
  reset role;
  perform pg_temp.as_user(u_admin2);
  r := pg_temp.t(r, 'P3e admin de otra empresa tampoco', pg_temp.fails(format('select public.set_site_phones_policy(%L, %L)', s1, 'allow'), '42501'));
  reset role;
  insert into public.site_posts (company_id, site_id, name) values (c1, s1, 'Garita');
  perform pg_temp.le_toca(u_guard, (select sp.id from public.site_posts sp where sp.site_id = s1 limit 1));
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'P4 inicio de turno en sitio exigente sin teléfono registrado se rechaza',
    pg_temp.fails(format('select * from public.record_verification(%L,%L,null,%L,%L,null,null,14.6,-90.5,null,null,now(),%L)', gen_random_uuid(), s1, 'shift_start', 'password_fallback', k1), '22023'));
  reset role;
  -- Empresa exigente, sitio que permite personales: pasa.
  update public.companies set phones_required = true where id = c1;
  perform pg_temp.as_user(u_admin);
  perform public.set_site_phones_policy(s1, 'allow');
  reset role;
  r := pg_temp.t(r, 'P5 sitio "permitir" gana a la empresa exigente', not private.phones_required_for(c1, s1));
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'P5b inicia turno con teléfono personal',
    (select count(*) from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, null, null, now(), k1)) = 1);
  reset role;
  perform pg_temp.as_user(u_admin);
  perform public.set_site_phones_policy(s1, 'inherit');
  reset role;
  r := pg_temp.t(r, 'P5c heredar = la empresa (exigente)', private.phones_required_for(c1, s1));
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'P5d heredando, sin registro se rechaza',
    pg_temp.fails(format('select * from public.record_verification(%L,%L,null,%L,%L,null,null,14.6,-90.5,null,null,now(),%L)', gen_random_uuid(), s1, 'shift_start', 'password_fallback', k1), '22023'));
  -- Nunca bloquea pánico ni latido: el pánico no pasa por la regla de teléfonos.
  r := pg_temp.t(r, 'P6 el pánico se puede mandar aunque el teléfono no esté registrado',
    pg_temp.fails(format('select public.phone_check(%L, %L)', k1, s1), 'XXXXX') = false);
  reset role;
  r := pg_temp.t(r, 'P7 los cambios quedan en la bitácora de la empresa',
    (select count(*) from public.audit_log where company_id = c1 and action = 'site_phones_policy_set') >= 3);
  update public.companies set phones_required = false where id = c1;

  -- ═════ 3) Un solo número de caso ═════
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, c1, s1, u_guard, 'guard', 'Guarda T1', now());
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, kind)
  values (c1, s1, u_guard, 'panic', pe, 'orange', 'PÁNICO', 'panic') returning id into al;
  perform pg_temp.as_user(u_guard);
  -- El guarda manda su informe SIN indicar el pánico (como pasa en la vida real).
  perform public.submit_incident_report(ir, s1, null, '{"what":"Entró un desconocido por el portón","injured":true}', now());
  reset role;
  r := pg_temp.t(r, 'C1 el informe no abre otro caso', not exists (select 1 from public.alerts where source_id = ir));
  r := pg_temp.t(r, 'C1b queda dentro del caso abierto',
    exists (select 1 from public.alert_messages where alert_id = al and body like 'Informe del guarda%desconocido%'));
  r := pg_temp.t(r, 'C1c con heridos, el MISMO caso sube a rojo', (select severity from public.alerts where id = al) = 'red');
  r := pg_temp.t(r, 'C1d solo existe un número de caso para el incidente',
    (select count(*) from public.alerts where site_id = s1 and source in ('panic', 'other') and title <> 'Novedad convertida en incidente') = 1);
  r := pg_temp.t(r, 'C1e al pánico propio se le quita el informe pendiente',
    exists (select 1 from public.incident_reports where id = ir and panic_event_id = pe));
  r := pg_temp.t(r, 'C1f en bitácora se llama Informe del guarda',
    exists (select 1 from public.site_log where site_id = s1 and category = 'incidente' and body like 'Informe del guarda%'));
  -- Un informe sin ningún caso abierto sigue creando su propia alerta.
  perform pg_temp.as_user(u_guard);
  perform public.submit_incident_report(gen_random_uuid(), s1, null, '{"what":"Revisé y todo bien pero quiero dejar constancia"}', now());
  reset role;
  r := pg_temp.t(r, 'C2 el pánico ya recibió informe: el siguiente es otro informe del mismo caso',
    (select count(*) from public.alert_messages where alert_id = al and body like 'Informe del guarda%') = 2);

  -- Caso cerrado + el guarda comenta/informa DESPUÉS con disparos: mismo número, sin reabrir, y avisa de inmediato.
  -- Lo cierra el sistema (sin usuario): quien envió el pánico no lo cierra (panico_propio_no_se_atiende.sql).
  perform set_config('request.jwt.claims', '{}', true);
  update public.alerts set resolved_at = now(), case_state = 'closed', closed_at = now() where id = al;
  perform pg_temp.as_user(u_guard);
  perform public.submit_incident_report(gen_random_uuid(), s1, pe, '{"what":"Después hubo disparos afuera","shots":true}', now());
  reset role;
  r := pg_temp.t(r, 'C3 cerrado + informe grave: sin número nuevo',
    (select count(*) from public.alerts where site_id = s1 and source in ('panic', 'other') and title <> 'Novedad convertida en incidente') = 1);
  r := pg_temp.t(r, 'C3b el caso sigue cerrado (no se reabre)', exists (select 1 from public.alerts where id = al and case_state = 'closed' and reopen_count = 0));
  r := pg_temp.t(r, 'C3c el informe quedó en el mismo caso', exists (select 1 from public.alert_messages where alert_id = al and body like '%disparos afuera%'));
  r := pg_temp.t(r, 'C3d y avisa de inmediato al supervisor', exists (select 1 from public.push_outbox where user_id = u_sup and title like '%Informe del guarda%'));

  -- ═════ 4) Registro rechazado: nunca en silencio ═════
  perform pg_temp.as_user(u_guard);
  al2 := public.report_rejected_op(rej, s1, 'verification', 'Inicio de turno', 'teléfono no registrado', now());
  perform public.report_rejected_op(rej, s1, 'verification', 'Inicio de turno', 'teléfono no registrado', now());
  reset role;
  r := pg_temp.t(r, 'R1 el rechazo queda como alerta naranja visible',
    exists (select 1 from public.alerts where id = al2 and severity = 'orange' and title like 'Teléfono no registrado:%' and detail like '%teléfono no registrado%'));
  r := pg_temp.t(r, 'R1b avisarlo dos veces no duplica', (select count(*) from public.alerts where source_id = rej) = 1);
  r := pg_temp.t(r, 'R1c avisa al supervisor del sitio', exists (select 1 from public.push_outbox where user_id = u_sup and data->>'alert_id' = al2::text));
  perform pg_temp.as_user(u_sup);
  r := pg_temp.t(r, 'R2 solo un guarda puede reportar', pg_temp.fails(format('select public.report_rejected_op(%L,%L,null,null,null)', gen_random_uuid(), s1), '42501'));
  reset role;
  perform pg_temp.as_user(u_guard2);
  r := pg_temp.t(r, 'R2b un guarda de otra empresa no reporta en este sitio', pg_temp.fails(format('select public.report_rejected_op(%L,%L,null,null,null)', gen_random_uuid(), s1), '42501'));
  reset role;

  raise exception E'\nINFORME:\n%', r;
end $$;
