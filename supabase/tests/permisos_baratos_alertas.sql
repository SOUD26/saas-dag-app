-- Prueba: permisos de lectura de alertas (Parte 0 de la optimización). Cada rol ve SOLO lo que debe, igual que antes.
-- Corre como cada rol y se deshace al final. Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  sa uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid();
  sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); sup_off uuid := gen_random_uuid();
  mon uuid := gen_random_uuid(); g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); pe uuid := gen_random_uuid();
  r text := ''; uid uuid; n int; m int; e int; p int;
begin
  insert into public.companies (id, name) values (co, 'Empresa A'), (co2, 'Empresa B');
  foreach uid in array array[sa, adm, adm2, sup, sup2, sup_off, mon, g, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username, active) values
    (sa, null, 'super_admin', 'Super', sa || '@prueba.invalid', null, true),
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null, true),
    (adm2, co2, 'company_admin', 'Admin B', adm2 || '@prueba.invalid', null, true),
    (sup, co, 'supervisor', 'Sup con sitio', sup || '@prueba.invalid', null, true),
    (sup2, co, 'supervisor', 'Sup sin sitio', sup2 || '@prueba.invalid', null, true),
    (sup_off, co, 'supervisor', 'Sup desactivado', sup_off || '@prueba.invalid', null, false),
    (mon, co, 'monitoreo', 'Monitoreo', mon || '@prueba.invalid', null, true),
    (g, co, 'guard', 'Guarda Uno', null, 'g1x', true),
    (g2, co, 'guard', 'Guarda Dos', null, 'g2x', true);
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio A', 14.6, -90.5), (s2, co2, 'Sitio B', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup_off, s, co);
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), adm2) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select adm2, co2, 'ficha-' || adm2, id from ses;
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup, co, 'ficha-' || sup, id from ses;
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title) values
    (a1, co, s, g, 'other', 'orange', 'Alerta A'), (a2, co2, s2, null, 'other', 'orange', 'Alerta B');
  insert into public.alert_messages (company_id, site_id, alert_id, author_role, kind, body) values
    (co, s, a1, 'guard', 'text', 'hola'), (co2, s2, a2, 'guard', 'text', 'hola B');
  insert into public.alert_case_events (company_id, site_id, alert_id, kind) values (co, s, a1, 'changed'), (co2, s2, a2, 'changed');
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, co, s, g, 'guard', 'Guarda Uno', now());

  -- cuántas filas de MIS dos empresas ve cada rol: alertas / mensajes / eventos / pánicos
  -- (se cuentan solo las filas de esta prueba)
  foreach uid in array array[sa, adm, adm2, sup, sup2, sup_off, mon, g, g2] loop
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    set local role authenticated;
    select count(*) into n from public.alerts where id in (a1, a2);
    -- Solo lo que puso esta prueba: el sitio B no tiene supervisor ni monitoreo y su alerta nace con el administrador
    -- (un paso sin nadie se salta), con la nota y el evento del sistema que lo dicen.
    select count(*) into m from public.alert_messages where alert_id in (a1, a2) and author_role = 'guard';
    select count(*) into e from public.alert_case_events where alert_id in (a1, a2) and kind = 'changed';
    select count(*) into p from public.panic_events where id = pe;
    reset role;
    r := r || ' | ' || (select full_name from public.profiles where id = uid) || ': ' ||
      case
        when uid = sa then case when n = 2 and m = 2 and e = 2 and p = 0 then 'ok' else format('FALLA %s/%s/%s/%s', n, m, e, p) end  -- el súper admin no ve pánicos (igual que antes)
        when uid in (adm, sup, mon) then case when n = 1 and m = 1 and e = 1 and p = 1 then 'ok' else format('FALLA %s/%s/%s/%s', n, m, e, p) end
        when uid = adm2 then case when n = 1 and m = 1 and e = 1 and p = 0 then 'ok' else format('FALLA %s/%s/%s/%s', n, m, e, p) end
        else case when n = 0 and m = 0 and e = 0 and p = (case when uid = g then 1 else 0 end) then 'ok' else format('FALLA %s/%s/%s/%s', n, m, e, p) end
      end;
  end loop;
  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
