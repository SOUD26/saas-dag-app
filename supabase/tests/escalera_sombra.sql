-- Prueba: escalera única en sombra. La alarma pasa supervisor -> monitoreo -> administración con los tiempos del
-- contrato, salta los niveles que no existen, respeta tiempos propios del sitio, no hay alarma si está resuelta,
-- y el reloj único solo anota (nunca cambia la alerta). Se deshace al final.
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  adm2 uuid := gen_random_uuid(); g2 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid(); s4 uuid := gen_random_uuid();
  a uuid; r text := ''; uid uuid; p record; n int; sev_before text; sev_after text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Escalera'), (co2, 'Empresa Sin Monitoreo');
  foreach uid in array array[adm, sup, mon, g, adm2, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup', sup || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Monitor', mon || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda', null, 'esc1'),
    (adm2, co2, 'company_admin', 'Admin2', adm2 || '@prueba.invalid', null),
    (g2, co2, 'guard', 'Guarda2', null, 'esc2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s1, co, 'Con todo', 14.6, -90.5, 100), (s2, co, 'Sin supervisor', 14.6, -90.5, 100),
    (s3, co2, 'Sin monitoreo', 14.6, -90.5, 100), (s4, co, 'Tiempos propios', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s1, co), (sup, s4, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) select adm2, s3, co2 where false;

  -- E1 puesto solo en sitio completo: recién nacida -> supervisor, paso 1
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s1, g, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'x', 'puesto_sin_guarda') returning id into a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E1 recién nacida: suena al supervisor: ' || case when p.step = 1 and p.audience = 'supervisor' then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;

  -- E2 a los 16 min: monitoreo
  update public.alerts set created_at = now() - interval '16 minutes' where id = a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E2 a los 16 min pasa a monitoreo: ' || case when p.step = 2 and p.audience = 'monitoreo' then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;

  -- E3 a los 26 min: administración, sin fin
  update public.alerts set created_at = now() - interval '26 minutes' where id = a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E3 a los 26 min pasa a administración: ' || case when p.step = 3 and p.audience = 'admin' and p.due_at is null then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;

  -- E4 sitio sin supervisor: empieza en monitoreo
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s2, g, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'x', 'puesto_sin_guarda') returning id into a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E4 sin supervisor empieza en monitoreo: ' || case when p.audience = 'monitoreo' then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;
  update public.alerts set created_at = now() - interval '11 minutes' where id = a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E5 sin supervisor, a los 11 min pasa a administración: ' || case when p.audience = 'admin' then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;

  -- E6 empresa sin monitoreo ni supervisor: directo a administración
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co2, s3, g2, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'x', 'puesto_sin_guarda') returning id into a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E6 sin supervisor ni monitoreo va a administración: ' || case when p.audience = 'admin' then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;

  -- E7 tiempos propios del sitio: supervisor 5 min en vez de 15
  insert into public.site_alert_timing (site_id, kind, step, minutes) values (s4, 'puesto_sin_guarda', 1, 5);
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  values (co, s4, g, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'x', now() - interval '6 minutes', 'puesto_sin_guarda') returning id into a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E7 tiempo propio del sitio (5 min): ' || case when p.audience = 'monitoreo' then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;

  -- E8 pánico (tiempos reales desde 2026-12-17): supervisor y monitoreo al instante, administración a los 2 min
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  values (co, s1, g, 'panic', gen_random_uuid(), 'red', 'Pánico', 'x', now() - interval '1 minute', 'panic') returning id into a;
  select string_agg(x.audience, ',' order by x.step) into sev_before from private.alert_alarm_plan(a) x;
  r := r || ' | E8 pánico al minuto: supervisor y monitoreo a la vez: ' || case when sev_before = 'supervisor,monitoreo' then 'ok' else 'FALLA ' || coalesce(sev_before, 'nada') end;
  update public.alerts set created_at = now() - interval '5 minutes' where id = a;
  select * into p from private.alert_alarm_plan(a);
  r := r || ' | E9 pánico a los 5 min: administración: ' || case when p.audience = 'admin' then 'ok' else 'FALLA ' || coalesce(p.audience, 'nada') end;

  -- E10 resuelta: no hay alarma
  update public.alerts set resolved_at = now() where id = a;
  select count(*) into n from private.alert_alarm_plan(a);
  r := r || ' | E10 resuelta no tiene alarma: ' || case when n = 0 then 'ok' else 'FALLA' end;

  -- E11 el reloj único solo anota: no cambia ninguna alerta y no repite
  select string_agg(id::text || severity || coalesce(attend_state, '') || coalesce(case_state, ''), ',' order by id) into sev_before from public.alerts where company_id in (co, co2);
  perform private.alert_ladder_tick();
  perform private.alert_ladder_tick();
  select string_agg(id::text || severity || coalesce(attend_state, '') || coalesce(case_state, ''), ',' order by id) into sev_after from public.alerts where company_id in (co, co2);
  select count(*) into n from public.alert_ladder_shadow where alert_id in (select id from public.alerts where company_id in (co, co2));
  r := r || ' | E11 el reloj anota sin tocar alertas ni repetir: ' || case when sev_before = sev_after and n = 4 then 'ok' else 'FALLA n=' || n end;

  -- E12 los teléfonos no leen ni escriben las tablas de la escalera
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin perform 1 from public.alert_rules; n := 1; exception when insufficient_privilege then n := 0; end;
  begin perform 1 from public.alert_ladder_shadow; n := n + 1; exception when insufficient_privilege then null; end;
  reset role;
  r := r || ' | E12 tablas cerradas a la app: ' || case when n = 0 then 'ok' else 'FALLA' end;

  raise exception 'INFORME escalera sombra:%', r;
end $$;
