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
-- Pruebas del modo garita (como cada rol real). Datos propios; todo se deshace: termina con el INFORME.
do $$
declare
  c_company uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid;
  u_gate uuid := gen_random_uuid();
  u_gate2 uuid := gen_random_uuid();
  b_company uuid := gen_random_uuid();
  b_admin uuid := gen_random_uuid();
  s_site uuid := gen_random_uuid();
  s_other uuid := gen_random_uuid();
  code text; code2 text;
  j jsonb;
  k_ana uuid; k_beto uuid;
  ses uuid;
  e1 uuid := gen_random_uuid();
  e2 uuid := gen_random_uuid();
  g1 uuid := gen_random_uuid();
  r text := '';
  n int; m int;
  v text;
begin
  insert into public.companies (id, name, kind) values (c_company, 'Condominio Garita', 'condominium');
  perform pg_temp.mods(c_company);
  insert into public.company_modules (company_id, module, enabled) values (c_company, 'ingresos', true) on conflict (company_id, module) do update set enabled = true;
  u_admin := pg_temp.mk('company_admin', c_company, 'Admin Garita');
  u_sup := pg_temp.mk('supervisor', c_company, 'Sup Garita');
  u_guard := pg_temp.mk('guard', c_company, 'Guarda Garita', 'guardagarita');
  insert into public.sites (id, company_id, name, lat, lng, visitor_control, vehicle_doc_rule)
  values (s_site, c_company, 'Garita principal', 14.6, -90.5, true, 'license'), (s_other, c_company, 'Otro sitio', 14.7, -90.6, false, 'license');
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s_site, c_company);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s_site, c_company);

  insert into public.companies (id, name, kind) values (b_company, 'Condominio Prueba B', 'condominium');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (b_admin, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'adminb@prueba.invalid', '', now(), now(), now(), '{}', '{}'),
         (u_gate, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'gate1@garitas.invalid', '', now(), now(), now(), '{}', '{}'),
         (u_gate2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'gate2@garitas.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email) values (b_admin, b_company, 'company_admin', 'Admin B', 'adminb@prueba.invalid');

  -- ===== Admin crea porteros y código =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  k_ana := public.gatekeeper_save(s_site, null, 'Ana  Portera', '4817', true);
  k_beto := public.gatekeeper_save(s_site, null, 'Beto Portero', '5930', true);
  begin
    perform public.gatekeeper_save(s_site, null, 'Fácil', '1234', true);
    r := r || 'A1 FALLA: aceptó PIN 1234; ';
  exception when others then r := r || 'A1 ok PIN fácil bloqueado; '; end;
  select count(*) into n from public.gatekeepers;
  r := r || 'A2 el admin lee los 2 porteros: ' || case when n = 2 then 'ok' else 'FALLA ' || n end || '; ';
  j := public.gate_link_create(s_site, 'Garita principal');
  code := j ->> 'code';
  r := r || 'A3 código de 8 letras: ' || case when length(code) = 8 then 'ok' else 'FALLA' end || '; ';

  -- ===== El supervisor del sitio también vincula (está presente); otra empresa no =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  begin
    j := public.gate_link_create(s_site, 'Garita principal');
    code := j ->> 'code';  -- reemplaza al del admin (un código vivo por sitio)
    r := r || 'S1 supervisor del sitio genera código: ok; ';
  exception when others then r := r || 'S1 FALLÓ ' || sqlerrm || '; '; end;
  begin
    perform public.gatekeeper_save(s_site, null, 'Otro Portero', '7391', true);
    r := r || 'S2 FALLA: el supervisor creó un portero; ';
  exception when others then r := r || 'S2 ok el portero lo crea el admin; '; end;
  perform set_config('request.jwt.claims', json_build_object('sub', b_admin, 'role', 'authenticated')::text, true);
  begin
    perform public.gatekeepers_list(s_site);
    r := r || 'B1 FALLA: otra empresa vio porteros; ';
  exception when others then r := r || 'B1 ok bloqueado; '; end;
  begin
    perform public.gate_link_claim(code, u_gate);
    r := r || 'B2 FALLA: un usuario normal reclamó el código; ';
  exception when others then r := r || 'B2 ok solo el servidor reclama; '; end;

  -- ===== El servidor (Edge Function) vincula =====
  execute 'reset role';
  execute 'set local role service_role';
  j := public.gate_link_check(code);
  r := r || 'L1 código válido: ' || case when j ->> 'label' = 'Garita principal' then 'ok' else 'FALLA' end || '; ';
  j := public.gate_link_claim(code, u_gate);
  begin
    perform public.gate_link_claim(code, u_gate2);
    r := r || 'L2 FALLA: el código se usó dos veces; ';
  exception when others then r := r || 'L2 ok un solo uso; '; end;
  execute 'reset role';

  -- ===== La garita =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_gate, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.gate_context();
  r := r || format('G1 contexto: sitio ok=%s porteros=%s sesión=%s; ',
                   (j -> 'site' ->> 'id')::uuid = s_site, jsonb_array_length(j -> 'gatekeepers'), coalesce(j ->> 'session', 'ninguna'));
  select count(*) into n from public.access_entries;
  select count(*) into m from public.sites;
  r := r || 'G2 la garita no lee ingresos ni sitios directo: ' || case when n = 0 and m = 0 then 'ok' else 'FALLA ' || n || '/' || m end || '; ';
  begin
    perform public.gate_register_entry(e1, jsonb_build_object('kind', 'vehicle', 'plate', 'P111AAA'), gen_random_uuid());
    r := r || 'G3 FALLA: registró sin portero; ';
  exception when others then r := r || 'G3 ok pide portero; '; end;
  j := public.gate_start(k_ana, '0000');
  r := r || 'G4 PIN malo rechazado: ' || case when j ->> 'error' is not null then 'ok' else 'FALLA' end || '; ';
  j := public.gate_start(k_ana, '4817');
  ses := (j -> 'session' ->> 'id')::uuid;
  r := r || 'G5 PIN bueno inicia sesión: ' || case when j ->> 'ok' = 'true' and j -> 'session' ->> 'gatekeeper_name' = 'Ana Portera' then 'ok' else 'FALLA' end || '; ';
  perform public.gate_register_entry(e1, jsonb_build_object(
    'kind', 'vehicle', 'plate', 'p-111 aaa', 'person_name', 'Visita Uno', 'doc_kind', 'dpi', 'doc_number', '1234567890101',
    'exception_by', 'Admin del condominio', 'exception_reason', 'Visita sin licencia'), ses, now() - interval '20 minutes');
  perform public.gate_register_entry(e1, jsonb_build_object('kind', 'vehicle', 'plate', 'P111AAA'), ses);
  select count(*) into n from public.gate_inside();
  select plate || ' · ' || doc_last4 || ' · ' || entered_by_name into v from public.gate_inside() where id = e1;
  r := r || 'G6 el vehículo queda dentro con su portero: ' || case when n = 1 and v like '%Ana Portera' then 'ok' else 'FALLA ' || v end || '; ';
  j := public.gate_recognize_plate('P111AAA');
  r := r || format('G7 placa conocida: %s visitas=%s; ', j ->> 'person_name', j ->> 'visits');
  begin
    perform public.gate_set_entry_photo(e1, c_company::text || '/' || s_site::text || '/' || e1::text || '.jpg');
    r := r || 'G8 foto del documento guardada: ok; ';
  exception when others then r := r || 'G8 FALLÓ ' || sqlerrm || '; '; end;
  select private.can_upload_visitor_doc(c_company::text || '/' || s_site::text || '/x.jpg')::text
      || '/' || private.can_upload_visitor_doc(c_company::text || '/' || s_other::text || '/x.jpg')::text into v;
  r := r || 'G9 sube fotos solo a su sitio: ' || case when v = 'true/false' then 'ok' else 'FALLA ' || v end || '; ';
  perform public.gate_register_exit(e1, ses, now());
  select count(*) into n from public.gate_inside() where id = e1;
  r := r || 'G10 la salida lo saca de dentro: ' || case when n = 0 then 'ok' else 'FALLA ' || n end || '; ';
  j := public.gate_start(k_beto, '5930');
  r := r || 'G11 cambio de portero: ' || case when j -> 'session' ->> 'gatekeeper_name' = 'Beto Portero' then 'ok' else 'FALLA' end || '; ';

  -- ===== El guarda sigue funcionando igual (misma lógica de ingreso) =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  begin
    perform public.register_entry(g1, s_site, null, jsonb_build_object('kind', 'motorcycle', 'plate', 'M222BBB',
      'doc_kind', 'license', 'doc_number', '9876543210', 'person_name', 'Moto Dos'), now());
    perform public.register_entry(g1, s_site, null, jsonb_build_object('kind', 'motorcycle', 'plate', 'M222BBB'), now());
    r := r || 'R1 guarda registra sin duplicar: ok; ';
  exception when others then r := r || 'R1 FALLÓ ' || sqlerrm || '; '; end;
  begin
    perform public.register_entry(gen_random_uuid(), s_site, null, jsonb_build_object('kind', 'pedestrian'), now());
    r := r || 'R2 FALLA: peatón vacío; ';
  exception when others then r := r || 'R2 ok bloqueado; '; end;
  select plate || ' · ' || coalesce(entered_by_name, '?') into v from public.site_inside(s_site) where id = g1;
  r := r || 'R3 guarda ve dentro lo que registró: ' || case when v like 'M222BBB%' then 'ok' else 'FALLA ' || coalesce(v,'-') end || '; ';

  -- ===== Admin ve todo y revoca =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated')::text, true);
  select doc_number || ' · portero ' || (select full_name from public.gatekeepers where id = entry_gatekeeper_id) into v
    from public.access_entries where id = e1;
  r := r || format('D1 admin ve: %s; ', v);
  select count(*) into n from public.alerts where source_id = e1 and severity = 'orange';
  select detail into v from public.alerts where source_id = e1;
  r := r || 'D2 la excepción deja una alerta naranja: ' || case when n = 1 and v like '%Autorizó%' then 'ok' else 'FALLA ' || n end || '; ';
  select count(*) into n from public.gate_devices_list(s_site) where active;
  select gatekeeper_name into v from public.gate_devices_list(s_site) where active limit 1;
  r := r || format('D3 garitas activas=%s con %s; ', n, v);
  perform public.gate_device_revoke((select id from public.devices where auth_user_id = u_gate));
  perform set_config('request.jwt.claims', json_build_object('sub', u_gate, 'role', 'authenticated')::text, true);
  r := r || 'D4 la garita revocada no tiene contexto: ' || case when public.gate_context() is null then 'ok' else 'FALLA' end || '; ';
  begin
    perform public.gate_register_entry(e2, jsonb_build_object('kind', 'pedestrian', 'person_name', 'X'), ses);
    r := r || 'D5 FALLA: garita revocada registró; ';
  exception when others then r := r || 'D5 ok bloqueada; '; end;
  execute 'reset role';

  raise exception E'\nINFORME:\n%', replace(r, '; ', E'\n');
end $$;
