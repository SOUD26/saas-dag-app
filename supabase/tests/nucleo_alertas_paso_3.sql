-- Paso 3 del núcleo de alertas: con el motor nuevo, el número de caso es solo para casos reales.
-- Datos propios; se deshace sola (termina con el INFORME). Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(replace(u::text, '-', ''), 10) end);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.al(p_co uuid, p_site uuid, p_guard uuid, p_source text, p_sev text, p_title text, p_kind text) returns uuid
language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, kind)
  values (v, p_co, p_site, p_guard, p_source, gen_random_uuid(), p_sev, p_title, p_kind);
  -- El número se da al final de la acción (docs/disenos/numero-de-caso.md): aquí cada orden cuenta como una acción completa.
  set constraints all immediate; set constraints all deferred;
  return v;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); off uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); so uuid := gen_random_uuid();
  adm uuid; sup uuid; mon uuid; g uuid; otro_sup uuid; s9 uuid := gen_random_uuid();
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid; a6 uuid; b1 uuid;
  r text := ''; n int; n2 int; ok boolean;
begin
  insert into public.companies (id, name) values (co, 'Empresa Motor Nuevo'), (off, 'Empresa Motor Apagado');
  -- Desde 2026-12-19 las empresas nacen con el motor nuevo: la de "motor apagado" se apaga a propósito.
  update public.company_alert_engine set new_engine = false where company_id = off;
  insert into public.company_alert_engine (company_id, new_engine) values (co, true)
  on conflict (company_id) do update set new_engine = excluded.new_engine;
  adm := pg_temp.mk('company_admin', co, 'Admin P3'); sup := pg_temp.mk('supervisor', co, 'Sup P3');
  mon := pg_temp.mk('monitoreo', co, 'Mon P3'); g := pg_temp.mk('guard', co, 'Guarda P3');
  otro_sup := pg_temp.mk('supervisor', co, 'Otro Sup P3');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s1, co, 'Casa P3', 14.6, -90.5, 100), (s9, co, 'Ajeno P3', 14.6, -90.5, 100), (so, off, 'Sitio Off P3', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s1, co), (otro_sup, s9, co);
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup, co, 'ficha-' || sup, id from ses;
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), otro_sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select otro_sup, co, 'ficha-' || otro_sup, id from ses;

  a1 := pg_temp.al(co, s1, g, 'presence', 'orange', 'Guarda fuera del puesto', p_kind => 'fuera_del_puesto');
  a2 := pg_temp.al(co, s1, g, 'panic', 'red', 'Pánico', p_kind => 'panic');
  a3 := pg_temp.al(co, s1, g, 'other', 'orange', 'Incidente reportado', p_kind => 'incidente');
  a4 := pg_temp.al(co, s1, g, 'round', 'orange', 'Ronda no hecha', p_kind => 'ronda_no_hecha');
  a5 := pg_temp.al(co, s1, g, 'late_start', 'orange', 'El guarda no ha iniciado su turno', p_kind => 'no_inicio_turno');
  a6 := pg_temp.al(co, s1, g, 'presence', 'orange', 'Sin ubicación', p_kind => 'vieja_presencia');
  b1 := pg_temp.al(off, so, null, 'presence', 'orange', 'Guarda fuera del puesto', p_kind => 'fuera_del_puesto');

  r := pg_temp.t(r, 'N1 aviso suelto nace SIN número', (select case_no is null from public.alerts where id = a1));
  r := pg_temp.t(r, 'N2 pánico nace con número', (select case_no is not null from public.alerts where id = a2));
  r := pg_temp.t(r, 'N3 incidente nace con número', (select case_no is not null from public.alerts where id = a3));
  r := pg_temp.t(r, 'N4 empresa con motor apagado: numera al nacer (como hoy)', (select case_no is not null from public.alerts where id = b1));

  update public.alerts set case_state = 'escalated' where id = a4; set constraints all immediate; set constraints all deferred;
  r := pg_temp.t(r, 'N5 pasar al administrador le da número', (select case_no is not null from public.alerts where id = a4));

  update public.alerts set review_pending = true, resolved_at = now() where id = a5; set constraints all immediate; set constraints all deferred;
  r := pg_temp.t(r, 'N6 una tardanza que termina y queda por decidir le da número', (select case_no is not null from public.alerts where id = a5));

  update public.alerts set case_state = 'closed', closed_at = now() where id = a6; set constraints all immediate; set constraints all deferred;
  r := pg_temp.t(r, 'N7 cerrarse sin falta NO le da número', (select case_no is null from public.alerts where id = a6));

  perform pg_temp.as_user(sup);
  n := public.alert_open_case(a1);
  n2 := public.alert_open_case(a1);
  reset role;
  r := pg_temp.t(r, 'N8 "Abrir caso" da número y repetirlo devuelve el mismo', n is not null and n = n2
                 and (select case_no from public.alerts where id = a1) = n);
  r := pg_temp.t(r, 'N9 queda en la bitácora', exists (select 1 from public.audit_log where action = 'alert_open_case' and actor = sup));

  perform pg_temp.as_user(otro_sup);
  begin perform public.alert_open_case(a6); ok := false; exception when insufficient_privilege then ok := true; end;
  reset role;
  r := pg_temp.t(r, 'N10 supervisor de otro sitio no abre el caso', ok);

  perform pg_temp.as_user(g);
  begin perform public.alert_open_case(a6); ok := false; exception when insufficient_privilege then ok := true; end;
  reset role;
  r := pg_temp.t(r, 'N11 el guarda no abre casos', ok);

  r := pg_temp.t(r, 'N12 números sin repetirse en la empresa',
                 (select count(*) = count(distinct case_no) from public.alerts where company_id = co and case_no is not null));

  raise exception E'\nINFORME:%', r;
end $$;
