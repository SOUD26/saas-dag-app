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
do $$
declare
  c_company uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid;
  b_company uuid := gen_random_uuid();
  b_admin uuid;
  s_mine uuid := gen_random_uuid();
  s_other uuid := gen_random_uuid();
  p_mine uuid := gen_random_uuid();
  ctx jsonb;
  v_id uuid := gen_random_uuid();
  e_id uuid := gen_random_uuid();
  e2_id uuid := gen_random_uuid();
  l_id uuid := gen_random_uuid();
  h_id uuid := gen_random_uuid();
  r text := '';
  n int; m int;
  v text;
  h record;
begin
  insert into public.companies (id, name) values (c_company, 'Empresa Turno Ingresos');
  perform pg_temp.mods(c_company);
  insert into public.company_modules (company_id, module, enabled) values (c_company, 'ingresos', true) on conflict (company_id, module) do update set enabled = true;
  u_admin := pg_temp.mk('company_admin', c_company, 'Admin TI');
  u_sup := pg_temp.mk('supervisor', c_company, 'Sup TI');
  u_guard := pg_temp.mk('guard', c_company, 'Guarda TI', 'guardati');
  insert into public.sites (id, company_id, name, lat, lng, visitor_control) values (s_mine, c_company, 'Sitio TI', 14.6, -90.5, true), (s_other, c_company, 'Sitio ajeno al guarda', 14.7, -90.6, true);
  insert into public.site_posts (id, company_id, site_id, name) values (p_mine, c_company, s_mine, 'Garita');
  insert into public.guard_sites (guard_id, site_id, company_id, post_id) values (u_guard, s_mine, c_company, p_mine);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s_mine, c_company);
  insert into public.companies (id, name) values (b_company, 'Empresa Prueba B');
  b_admin := pg_temp.mk('company_admin', b_company, 'Admin B');
  select count(*) into n from public.visitor_companies where company_id = b_company;
  r := pg_temp.t(r, 'P1 empresa nueva trae empresas visitantes (17)', n = 17);
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at, post_id)
  values (c_company, s_mine, u_guard, now() - interval '1 hour', now() + interval '11 hours', p_mine);

  -- ===== Guarda =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';

  ctx := public.guard_context();
  r := pg_temp.t(r, 'G1 contexto: 1 sitio, 1 supervisor, 1 turno', jsonb_array_length(ctx -> 'sites') = 1 and jsonb_array_length(ctx -> 'sites' -> 0 -> 'supervisors') = 1 and jsonb_array_length(ctx -> 'shifts') = 1);

  select * into h from public.record_verification(v_id, s_mine, null, 'shift_start', 'password_fallback', null, null,
                        (select lat from public.sites where id = s_mine), (select lng from public.sites where id = s_mine),
                        'reconocimiento facial no instalado', null, now() - interval '50 minutes');
  select * into h from public.record_verification(v_id, s_mine, null, 'shift_start', 'password_fallback', null, null,
                        (select lat from public.sites where id = s_mine), (select lng from public.sites where id = s_mine),
                        'reconocimiento facial no instalado', null, now() - interval '50 minutes');
  r := pg_temp.t(r, 'G2 inicio de turno con contraseña + GPS no levanta alerta', h.r_flagged is not true);

  begin
    perform public.register_entry(e_id, s_mine, p_mine, jsonb_build_object(
      'kind', 'vehicle', 'plate', 'p-123 abc', 'person_name', 'Juan  Pérez', 'doc_kind', 'dpi',
      'doc_number', '1234 56789 0101', 'visitor_company_id',
      (select id from public.visitor_companies where company_id = c_company and name = 'DHL'),
      'destination', 'Casa 12'), now() - interval '10 minutes');
    perform public.register_entry(e_id, s_mine, p_mine, jsonb_build_object('kind', 'vehicle', 'plate', 'P123ABC'), null);
    r := pg_temp.t(r, 'G3 ingreso guardado y repetido sin duplicar', (select count(*) from public.site_inside(s_mine) where id = e_id) = 1);
  exception when others then r := r || 'G3 FALLÓ ' || sqlerrm || '; '; end;
  begin
    perform public.register_entry(e2_id, s_mine, p_mine, jsonb_build_object('kind', 'pedestrian'), null);
    r := r || 'G4 FALLA: aceptó un peatón sin nombre ni documento; ';
  exception when others then r := r || 'G4 ok bloqueado (' || sqlerrm || '); '; end;
  begin
    perform public.register_entry(gen_random_uuid(), s_other, null, jsonb_build_object('kind', 'vehicle', 'plate', 'P555XYZ'), null);
    r := r || 'G5 FALLA: registró ingreso en un sitio ajeno; ';
  exception when others then r := r || 'G5 ok bloqueado; '; end;

  select count(*) into n from public.site_inside(s_mine);
  select plate || ' / ' || coalesce(doc_last4, '-') || ' / ' || coalesce(company_name, '-') into v
    from public.site_inside(s_mine) where id = e_id;
  select count(*) into m from public.access_entries;
  r := pg_temp.t(r, 'G6a dentro aparece con placa y documento (' || coalesce(v, '-') || ')', n = 1 and v like 'P123ABC / 0101%');
  r := pg_temp.t(r, 'G6b el guarda no lee ingresos directo (0)', m = 0);

  begin
    perform public.register_exit(e_id, now() - interval '1 hour', null);
    perform public.register_exit(e_id, now(), null);
    select count(*) into n from public.site_inside(s_mine) where id = e_id;
    r := pg_temp.t(r, 'G7 la salida lo saca de dentro', n = 0);
  exception when others then r := r || 'G7 FALLÓ ' || sqlerrm || '; '; end;

  begin
    perform public.add_log_entry(l_id, s_mine, p_mine, 'incidente', 'Se fue la luz en la garita', now(), null);
    perform public.add_log_entry(l_id, s_mine, p_mine, 'incidente', 'Se fue la luz en la garita', now(), null);
    r := pg_temp.t(r, 'G8 incidente en bitácora sin duplicar', (select count(*) from public.site_log where id = l_id) = 1);
  exception when others then r := r || 'G8 FALLÓ ' || sqlerrm || '; '; end;
  begin
    perform public.add_log_entry(gen_random_uuid(), s_mine, p_mine, 'novedad', '  ', now(), null);
    r := r || 'G9 FALLA: aceptó una novedad vacía; ';
  exception when others then r := r || 'G9 ok bloqueado; '; end;
  select count(*) into n from public.site_log where site_id = s_mine;
  r := pg_temp.t(r, 'G10 el guarda lee la bitácora del sitio', n >= 1);

  begin
    select * into h from public.record_handover(h_id, p_mine, 'reception',
      (select coalesce(jsonb_agg(jsonb_build_object('implement_id', c.implement_id, 'status', 'ok',
                                 'counted', case when c.tracking = 'count' then 3 end)), '[]'::jsonb)
         from public.post_checklist(p_mine) c), null, null, null, true, null, null, now());
    select * into h from public.record_handover(h_id, p_mine, 'reception', '[]'::jsonb);
    select count(*) into n from public.post_handovers where client_id = h_id;
    r := pg_temp.t(r, 'G11 recepción desde el teléfono sin duplicar', n = 1);
  exception when others then r := r || 'G11 FALLÓ ' || sqlerrm || '; '; end;

  select private.can_view_person(u_sup)::text into v;
  r := pg_temp.t(r, 'G12 el guarda ve la foto de su supervisor', v = 'true');
  select private.can_view_person(u_admin)::text into v;
  r := pg_temp.t(r, 'G13 el guarda no ve la foto del administrador', v = 'false');

  -- ===== Supervisor y administrador =====
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  select coalesce(doc_number, '-') into v from public.access_entries where id = e_id;
  select count(*) into n from public.alerts where source = 'other' and source_id = l_id;
  r := pg_temp.t(r, 'S1 el supervisor ve el documento completo y la alerta del incidente', v = '1234567890101' and n = 1);
  begin
    insert into public.visitor_companies (company_id, name) values (c_company, 'Jardinería López');
    r := pg_temp.t(r, 'S2 el supervisor agrega empresa visitante', true);
  exception when others then r := r || 'S2 FALLÓ ' || sqlerrm || '; '; end;

  perform set_config('request.jwt.claims', json_build_object('sub', b_admin, 'role', 'authenticated')::text, true);
  select count(*) into n from public.access_entries where company_id = c_company;
  select count(*) into m from public.site_log where company_id = c_company;
  r := pg_temp.t(r, 'B1 otra empresa no ve ingresos ni bitácora', n = 0 and m = 0);
  begin
    perform public.site_inside(s_mine);
    r := r || 'B2 FALLA: otra empresa vio quién está dentro; ';
  exception when others then r := r || 'B2 ok bloqueado; '; end;
  execute 'reset role';

  select status || ' · llegada ' || to_char(arrived_at at time zone 'America/Guatemala', 'HH24:MI')
    into v from public.shift_log where guard_id = u_guard and site_id = s_mine order by starts_at desc limit 1;
  r := pg_temp.t(r, 'T1 la llegada usa la hora del teléfono (hace 50 min): ' || coalesce(v, '-'), v is not null);
  select offline::text || '/' || flagged::text into v from public.shift_verifications where client_id = v_id;
  r := pg_temp.t(r, 'T2 verificación sin conexión y sin alerta', v = 'true/false');
  select plate || ' · ' || doc_number || ' · ' || person_name || ' · offline=' || entry_offline::text into v
    from public.access_entries where id = e_id;
  r := pg_temp.t(r, 'T3 ingreso normalizado (' || coalesce(v, '-') || ')', v like 'P123ABC · 1234567890101 · Juan Pérez · offline=true');
  select (exited_at >= entered_at)::text into v from public.access_entries where id = e_id;
  r := pg_temp.t(r, 'T4 la salida nunca es antes del ingreso', v = 'true');

  raise exception E'\nINFORME:\n%', replace(r, '; ', E'\n');
end $$;
