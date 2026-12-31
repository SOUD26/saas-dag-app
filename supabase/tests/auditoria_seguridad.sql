-- Pruebas de regresión de auditoría de seguridad (puntos a, b, c, d, e).
-- Se deshace al final: termina con excepción INFORME; pasa si todas las líneas terminan en "ok" y no hay "FALLA".
\ir dos_conexiones/comun/turnos.sql
do $$
declare
  co_a uuid := gen_random_uuid();
  co_b uuid := gen_random_uuid();
  cl_a uuid := gen_random_uuid();
  cl_b uuid := gen_random_uuid();
  s_a1 uuid := gen_random_uuid();
  s_a2 uuid := gen_random_uuid();
  u_admin_a uuid := gen_random_uuid();
  u_admin_a2 uuid := gen_random_uuid();
  u_sup_a uuid := gen_random_uuid();
  u_guard_a uuid := gen_random_uuid();
  u_client_a uuid := gen_random_uuid();
  uid uuid;
  n int;
  v_role public.app_role;
  v_active boolean;
  v_client uuid;
  p_a2 uuid := gen_random_uuid();
  rec record;
  r text := '';
begin
  -- ===== Preparación =====
  insert into public.companies (id, name) values (co_a, 'Empresa Audit A'), (co_b, 'Empresa Audit B');
  insert into public.clients (id, company_id, name) values (cl_a, co_a, 'Cliente A'), (cl_b, co_b, 'Cliente B');
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s_a1, co_a, cl_a, 'Sitio A1', 14.6, -90.5, 100),
    (s_a2, co_a, null, 'Sitio A2', 14.6, -90.5, 100);

  foreach uid in array array[u_admin_a, u_admin_a2, u_sup_a, u_guard_a, u_client_a] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;

  insert into public.profiles (id, company_id, client_id, role, full_name, email, username) values
    (u_admin_a,  co_a, null, 'company_admin', 'Admin A1',  u_admin_a  || '@prueba.invalid', null),
    (u_admin_a2, co_a, null, 'company_admin', 'Admin A2',  u_admin_a2 || '@prueba.invalid', null),
    (u_sup_a,    co_a, null, 'supervisor',    'Sup A',     u_sup_a    || '@prueba.invalid', null),
    (u_guard_a,  co_a, null, 'guard',         'Guarda A',  null,                           'guarda_audit_a'),
    (u_client_a, co_a, cl_a, 'client',        'Cliente A', u_client_a || '@prueba.invalid', null);

  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup_a, s_a1, co_a);
  insert into public.guard_sites (guard_id, site_id, company_id) values
    (u_guard_a, s_a1, co_a),
    (u_guard_a, s_a2, co_a);

  -- El guarda tiene su turno en A2: sin él no puede iniciar (E1 y E2).
  insert into public.site_posts (id, company_id, site_id, name) values (p_a2, co_a, s_a2, 'Garita');
  perform pg_temp.con_turno(u_guard_a, p_a2);

  -- ===== Punto a) company_admin no puede asignar client_id de otra empresa =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    update public.profiles set client_id = cl_b where id = u_client_a;
    r := r || E'\nA1 FALLA: company_admin pudo asignar client_id de otra empresa';
  exception when others then
    r := r || E'\nA1 company_admin bloqueado al cambiar client_id: ok';
  end;
  execute 'reset role';
  select client_id into v_client from public.profiles where id = u_client_a;
  r := r || E'\nA2 client_id sin cambios: ' || case when v_client = cl_a then 'ok' else 'FALLA' end;

  -- ===== Punto b) company_admin no puede cambiar rol ni desactivar a otro admin =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    update public.profiles set role = 'guard' where id = u_admin_a2;
    r := r || E'\nB1 FALLA: company_admin cambió rol de otro admin';
  exception when others then
    r := r || E'\nB1 company_admin bloqueado al cambiar rol de otro admin: ok';
  end;
  begin
    update public.profiles set active = false where id = u_admin_a2;
    r := r || E'\nB2 FALLA: company_admin desactivó a otro admin';
  exception when others then
    r := r || E'\nB2 company_admin bloqueado al desactivar otro admin: ok';
  end;
  execute 'reset role';
  select role, active into v_role, v_active from public.profiles where id = u_admin_a2;
  r := r || E'\nB3 otro admin intacto: ' || case when v_role = 'company_admin' and v_active then 'ok' else 'FALLA' end;

  -- ===== Punto c) private.user_client() exige active = true en clients y companies =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_client_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.sites where id = s_a1;
  r := r || E'\nC1 cliente activo ve su sitio: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;
  execute 'reset role';

  update public.clients set active = false where id = cl_a;
  perform set_config('request.jwt.claims', json_build_object('sub', u_client_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.sites where id = s_a1;
  r := r || E'\nC2 cliente inactivo no ve sitios: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  select count(*) into n from public.clients where id = cl_a;
  r := r || E'\nC3 cliente inactivo no ve su registro de cliente: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  execute 'reset role';

  update public.clients set active = true where id = cl_a;
  perform set_config('request.jwt.claims', json_build_object('sub', u_client_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.sites where id = s_a1;
  r := r || E'\nC4 cliente reactivado recupera acceso a su sitio: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);

  update public.companies set active = false where id = co_a;
  perform set_config('request.jwt.claims', json_build_object('sub', u_client_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.sites where id = s_a1;
  r := r || E'\nC5 empresa inactiva bloquea acceso del cliente: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  update public.companies set active = true where id = co_a;

  -- ===== Punto d) private.supervises_guard() filtra gs.active = true =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.profiles where id = u_guard_a;
  r := r || E'\nD1 supervisor ve a su guarda asignado: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;
  execute 'reset role';

  update public.guard_sites set active = false where guard_id = u_guard_a and site_id = s_a1;
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.profiles where id = u_guard_a;
  r := r || E'\nD2 al desasignar guarda, supervisor deja de verlo: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  execute 'reset role';

  -- ===== Punto e) register_verification marca p_device_id nulo solo si el sitio tiene dispositivos activos =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select * into rec from public.register_verification(
    s_a2, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'sin cara', null);
  r := r || E'\nE1 sitio sin dispositivos + device_id null no marca: ' ||
       case when not rec.r_flagged and rec.r_reason is null then 'ok' else 'FALLA (' || coalesce(rec.r_reason, 'flagged') || ')' end;
  execute 'reset role';

  insert into public.devices (company_id, site_id, label, active) values (co_a, s_a2, 'Teléfono Garita', true);
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select * into rec from public.register_verification(
    s_a2, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'sin cara', null);
  r := r || E'\nE2 sitio con dispositivo activo + device_id null sí marca: ' ||
       case when rec.r_flagged and rec.r_reason like '%sin dispositivo registrado%' then 'ok' else 'FALLA (' || coalesce(rec.r_reason, 'null') || ')' end;
  execute 'reset role';

  raise exception 'INFORME:%', r;
end $$;
