-- Pruebas del modo garita (como cada rol real). Todo se deshace: termina con "RESULTADOS: ...".
do $$
declare
  c_company uuid := (select id from public.companies where code = 'C2193E');
  u_admin uuid := (select id from public.profiles where email = 'admin@dag.test');
  u_sup uuid := (select id from public.profiles where email = 'supervisor@dag.test');
  u_guard uuid := (select id from public.profiles where username = 'guarda' and role = 'guard' limit 1);
  u_gate uuid := gen_random_uuid();
  u_gate2 uuid := gen_random_uuid();
  b_company uuid := gen_random_uuid();
  b_admin uuid := gen_random_uuid();
  s_site uuid;
  s_other uuid;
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
  select gs.site_id into s_site from public.guard_sites gs
    join public.sites s on s.id = gs.site_id and s.visitor_control and s.active
   where gs.guard_id = u_guard and gs.active limit 1;
  select s.id into s_other from public.sites s where s.company_id = c_company and s.active and s.id <> s_site limit 1;
  update public.sites set vehicle_doc_rule = 'license' where id = s_site;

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
  r := r || format('A2 el admin lee los nombres de porteros=%s (esperado 2, sin PIN); ', n);
  j := public.gate_link_create(s_site, 'Garita principal');
  code := j ->> 'code';
  r := r || format('A3 código de %s letras; ', length(code));

  -- ===== El supervisor del sitio también vincula (está presente); otra empresa no =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  begin
    j := public.gate_link_create(s_site, 'Garita principal');
    code := j ->> 'code';  -- reemplaza al del admin (un código vivo por sitio)
    r := r || 'S1 supervisor del sitio genera código (esperado); ';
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
  r := r || format('L1 código válido para "%s"; ', j ->> 'label');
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
  r := r || format('G2 lectura directa ingresos=%s sitios=%s (esperado 0 y 0); ', n, m);
  begin
    perform public.gate_register_entry(e1, jsonb_build_object('kind', 'vehicle', 'plate', 'P111AAA'), gen_random_uuid());
    r := r || 'G3 FALLA: registró sin portero; ';
  exception when others then r := r || 'G3 ok pide portero; '; end;
  j := public.gate_start(k_ana, '0000');
  r := r || format('G4 PIN malo: %s; ', j ->> 'error');
  j := public.gate_start(k_ana, '4817');
  ses := (j -> 'session' ->> 'id')::uuid;
  r := r || format('G5 PIN bueno ok=%s portero=%s; ', j ->> 'ok', j -> 'session' ->> 'gatekeeper_name');
  perform public.gate_register_entry(e1, jsonb_build_object(
    'kind', 'vehicle', 'plate', 'p-111 aaa', 'person_name', 'Visita Uno', 'doc_kind', 'dpi', 'doc_number', '1234567890101',
    'exception_by', 'Admin del condominio', 'exception_reason', 'Visita sin licencia'), ses, now() - interval '20 minutes');
  perform public.gate_register_entry(e1, jsonb_build_object('kind', 'vehicle', 'plate', 'P111AAA'), ses);
  select count(*) into n from public.gate_inside();
  select plate || ' · ' || doc_last4 || ' · ' || entered_by_name into v from public.gate_inside() where id = e1;
  r := r || format('G6 dentro=%s: %s; ', n, v);
  j := public.gate_recognize_plate('P111AAA');
  r := r || format('G7 placa conocida: %s visitas=%s; ', j ->> 'person_name', j ->> 'visits');
  begin
    perform public.gate_set_entry_photo(e1, c_company::text || '/' || s_site::text || '/' || e1::text || '.jpg');
    r := r || 'G8 foto del documento guardada; ';
  exception when others then r := r || 'G8 FALLÓ ' || sqlerrm || '; '; end;
  select private.can_upload_visitor_doc(c_company::text || '/' || s_site::text || '/x.jpg')::text
      || '/' || private.can_upload_visitor_doc(c_company::text || '/' || s_other::text || '/x.jpg')::text into v;
  r := r || format('G9 puede subir a su sitio/otro sitio=%s (esperado true/false); ', v);
  perform public.gate_register_exit(e1, ses, now());
  select count(*) into n from public.gate_inside() where id = e1;
  r := r || format('G10 salida (dentro=%s, esperado 0); ', n);
  j := public.gate_start(k_beto, '5930');
  r := r || format('G11 cambio de portero: %s; ', j -> 'session' ->> 'gatekeeper_name');

  -- ===== El guarda sigue funcionando igual (misma lógica de ingreso) =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  begin
    perform public.register_entry(g1, s_site, null, jsonb_build_object('kind', 'motorcycle', 'plate', 'M222BBB',
      'doc_kind', 'license', 'doc_number', '9876543210', 'person_name', 'Moto Dos'), now());
    perform public.register_entry(g1, s_site, null, jsonb_build_object('kind', 'motorcycle', 'plate', 'M222BBB'), now());
    r := r || 'R1 guarda registra (sin duplicar); ';
  exception when others then r := r || 'R1 FALLÓ ' || sqlerrm || '; '; end;
  begin
    perform public.register_entry(gen_random_uuid(), s_site, null, jsonb_build_object('kind', 'pedestrian'), now());
    r := r || 'R2 FALLA: peatón vacío; ';
  exception when others then r := r || 'R2 ok bloqueado; '; end;
  select plate || ' · ' || coalesce(entered_by_name, '?') into v from public.site_inside(s_site) where id = g1;
  r := r || format('R3 guarda ve dentro: %s; ', v);

  -- ===== Admin ve todo y revoca =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated')::text, true);
  select doc_number || ' · portero ' || (select full_name from public.gatekeepers where id = entry_gatekeeper_id) into v
    from public.access_entries where id = e1;
  r := r || format('D1 admin ve: %s; ', v);
  select count(*) into n from public.alerts where source_id = e1 and severity = 'orange';
  select detail into v from public.alerts where source_id = e1;
  r := r || format('D2 alerta de excepción=%s (%s); ', n, v);
  select count(*) into n from public.gate_devices_list(s_site) where active;
  select gatekeeper_name into v from public.gate_devices_list(s_site) where active limit 1;
  r := r || format('D3 garitas activas=%s con %s; ', n, v);
  perform public.gate_device_revoke((select id from public.devices where auth_user_id = u_gate));
  perform set_config('request.jwt.claims', json_build_object('sub', u_gate, 'role', 'authenticated')::text, true);
  r := r || format('D4 garita revocada: contexto=%s; ', coalesce(public.gate_context()::text, 'null'));
  begin
    perform public.gate_register_entry(e2, jsonb_build_object('kind', 'pedestrian', 'person_name', 'X'), ses);
    r := r || 'D5 FALLA: garita revocada registró; ';
  exception when others then r := r || 'D5 ok bloqueada; '; end;
  execute 'reset role';

  raise exception 'RESULTADOS: %', r;
end $$;
