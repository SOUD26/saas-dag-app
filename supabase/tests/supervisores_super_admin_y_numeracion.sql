-- Prueba: supervisors_status para el súper admin, apagar la exigencia de monitoreo cierra el hueco y la alerta,
-- y la numeración de casos no gasta números en avisos repetidos. Se deshace al final (INFORME). Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email)
  values (u, p_co, p_role::public.app_role, p_name, u || '@prueba.invalid');
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  u_super uuid; u_admin uuid; u_sup uuid;
  site uuid := gen_random_uuid(); unit uuid := gen_random_uuid(); wp uuid := gen_random_uuid(); rv timestamptz;
  j jsonb; n1 int; n2 int; src uuid := gen_random_uuid(); a1 uuid; k int; st text;
  r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Uno'), (co2, 'Empresa Dos');
  -- Esta prueba mide el motor VIEJO de alertas (numeración y conteos de antes); desde 2026-12-19 las empresas nacen
  -- con el motor nuevo, así que se apaga a propósito para estas empresas de prueba.
  update public.company_alert_engine set new_engine = false where company_id in (co, co2);
  insert into public.company_modules (company_id, module, enabled)
  select c, key, true from public.modules, unnest(array[co, co2]) c where not always_on
  on conflict (company_id, module) do update set enabled = true;
  u_super := pg_temp.mk('super_admin', null, 'Super');
  u_admin := pg_temp.mk('company_admin', co, 'Admin Uno');
  u_sup := pg_temp.mk('supervisor', co, 'Supervisor Uno');

  -- S1 el súper admin ve los supervisores de la empresa elegida
  perform pg_temp.as_user(u_super);
  j := public.supervisors_status(co);
  r := r || 'S1 súper admin con empresa elegida ve 1 supervisor: ' ||
       case when jsonb_array_length(j -> 'supervisors') = 1 then 'ok' else 'FALLA ' || j::text end;
  begin
    perform public.supervisors_status();
    r := r || E'\nS2 súper admin sin elegir empresa: FALLA (debía negarse)';
  exception when insufficient_privilege then
    r := r || E'\nS2 súper admin sin elegir empresa se niega: ok';
  end;
  reset role;

  -- S3 el administrador de otra empresa no puede mirar otra empresa pidiéndola
  perform pg_temp.as_user(u_admin);
  j := public.supervisors_status(co2);
  r := r || E'\nS3 el admin con otra empresa en el parámetro sigue viendo la suya (1 supervisor): ' ||
       case when jsonb_array_length(j -> 'supervisors') = 1 then 'ok' else 'FALLA ' || j::text end;
  j := public.supervisors_status();
  r := r || E'\nS4 el admin sin parámetro sigue funcionando: ' ||
       case when jsonb_array_length(j -> 'supervisors') = 1 then 'ok' else 'FALLA' end;
  reset role;

  -- M1 apagar la exigencia cierra el hueco y la alerta "Sin monitoreo" (y solo esa)
  update public.companies set monitoring_required = true where id = co;
  insert into public.monitor_gaps (company_id) values (co);
  insert into public.alerts (id, company_id, source, source_id, severity, title, kind)
  values (gen_random_uuid(), co, 'other', (select id from public.monitor_gaps where company_id = co and ended_at is null), 'red', 'Sin monitoreo', 'sin_monitoreo');
  insert into public.alerts (company_id, source, source_id, severity, title, kind)
  values (co, 'other', gen_random_uuid(), 'red', 'Otra alerta roja', 'otro');
  perform pg_temp.as_user(u_admin);
  perform public.set_monitoring(co, false, 20);
  reset role;
  r := r || E'\nM1 el hueco queda cerrado: ' ||
       case when not exists (select 1 from public.monitor_gaps where company_id = co and ended_at is null) then 'ok' else 'FALLA' end;
  select case_state into st from public.alerts where company_id = co and title = 'Sin monitoreo';
  r := r || E'\nM2 la alerta "Sin monitoreo" queda cerrada con nota: ' ||
       case when st = 'closed' and (select case_note from public.alerts where company_id = co and title = 'Sin monitoreo') is not null then 'ok' else 'FALLA ' || coalesce(st, '?') end;
  select case_state into st from public.alerts where company_id = co and title = 'Otra alerta roja';
  r := r || E'\nM3 otra alerta no se toca: ' || case when st <> 'closed' then 'ok' else 'FALLA' end;

  -- M4 encender la exigencia no cierra nada
  insert into public.alerts (company_id, source, source_id, severity, title, kind)
  values (co, 'other', gen_random_uuid(), 'red', 'Sin monitoreo', 'sin_monitoreo');
  perform pg_temp.as_user(u_admin);
  perform public.set_monitoring(co, true, 20);
  reset role;
  select count(*) into k from public.alerts where company_id = co and title = 'Sin monitoreo' and case_state <> 'closed';
  r := r || E'\nM4 encender la exigencia no cierra avisos: ' || case when k = 1 then 'ok' else 'FALLA k=' || k end;

  -- N1 numeración: un aviso repetido que se descarta no gasta número
  insert into public.alerts (company_id, source, source_id, severity, title, kind)
  values (co2, 'other', src, 'yellow', 'Aviso repetido', 'otro') returning id into a1;
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  select last_no into n1 from public.company_case_counter where company_id = co2;
  for k in 1..5 loop
    insert into public.alerts (company_id, source, source_id, severity, title, kind)
    values (co2, 'other', src, 'yellow', 'Aviso repetido', 'otro') on conflict (source, source_id) do nothing;
  end loop;
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  select last_no into n2 from public.company_case_counter where company_id = co2;
  r := r || E'\nN1 5 intentos repetidos no gastan números (' || n1 || ' → ' || n2 || '): ' || case when n1 = n2 then 'ok' else 'FALLA' end;
  select count(*) into k from public.alerts where company_id = co2 and title = 'Aviso repetido';
  r := r || E'\nN2 sigue habiendo un solo aviso: ' || case when k = 1 then 'ok' else 'FALLA k=' || k end;
  insert into public.alerts (company_id, source, source_id, severity, title, kind)
  values (co2, 'other', gen_random_uuid(), 'yellow', 'Aviso nuevo', 'otro');
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  select last_no into n2 from public.company_case_counter where company_id = co2;
  r := r || E'\nN3 un aviso nuevo sí toma el siguiente número (' || n1 || ' → ' || n2 || '): ' || case when n2 = n1 + 1 then 'ok' else 'FALLA' end;

  -- C1 cancelar un permiso de obra cierra el aviso del admin
  insert into public.sites (id, company_id, name, lat, lng) values (site, co, 'Sitio obra', 14.6, -90.5);
  insert into public.site_units (id, company_id, site_id, label) values (unit, co, site, 'Casa 1');
  insert into public.works_permits (id, company_id, site_id, unit_id, description, starts_on, ends_on)
  values (wp, co, site, unit, 'Pintura', current_date, current_date + 3);
  insert into public.alerts (company_id, site_id, source, source_id, severity, title, kind)
  values (co, site, 'works', wp, 'yellow', 'Permiso de obra por aprobar', 'permiso_obra');
  perform pg_temp.as_user(u_admin);
  perform public.cancel_works_permit(wp);
  reset role;
  select reviewed_at into rv from public.alerts where source = 'works' and source_id = wp;
  r := r || E'\nC1 cancelar el permiso cierra su aviso: ' || case when rv is not null then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', r;
end $$;
