-- Prueba: los relojes no reescriben una alerta si nada cambió (Parte 0b de la optimización).
-- Se mide con xmin (cambia solo si la fila se escribió). Se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); sh uuid := gen_random_uuid(); a1 uuid := gen_random_uuid();
  r text := ''; x1 text; x2 text; x3 text; n int; uid uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa Relojes');
  foreach uid in array array[sup, g] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup, co, 'supervisor', 'Juan Supervisor', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda1x');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  update public.sites set active = true where id = s;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita');
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh, co, s, g, now() - interval '1 hour', now() + interval '7 hours');
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title, detail, created_at, kind)
  values (a1, co, s, g, 'relief', 'red', 'Puesto sin guarda', 'Se entregó y nadie lo recibió', now() - interval '3 hours', 'puesto_sin_guarda');
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  insert into public.supervisor_activity (user_id, company_id, last_seen_at) values (sup, co, now() - interval '2 hours')
  on conflict (user_id) do update set last_seen_at = now() - interval '2 hours';

  -- R1 "Supervisor sin actividad": la 2.ª y 3.ª corrida no escriben el caso
  perform private.supervisor_idle_tick();
  perform private.supervisor_idle_tick();
  select xmin::text into x1 from public.alerts where company_id = co and title like 'Supervisor sin actividad%';
  perform private.supervisor_idle_tick();
  perform private.supervisor_idle_tick();
  select xmin::text into x2 from public.alerts where company_id = co and title like 'Supervisor sin actividad%';
  r := r || ' | R1 el caso abierto no se reescribe sin cambios: ' || case when x1 = x2 then 'ok' else 'FALLA ' || x1 || ' -> ' || x2 end;
  select count(*) into n from public.alerts where company_id = co and title like 'Supervisor sin actividad%';
  r := r || ' | R2 sigue siendo un solo caso: ' || case when n = 1 then 'ok' else 'FALLA n=' || n end;
  r := r || ' | R3 conserva motivo, sitio y enlace: ' || case when
      (select detail like '%No atendió la alerta Puesto sin guarda en Casa%' and site_id = s and related_alert_id = a1
         from public.alerts where company_id = co and title like 'Supervisor sin actividad%') then 'ok' else 'FALLA' end;

  -- R4 "Sitio sin números de emergencia": una corrida crea o ajusta; las siguientes no escriben
  perform private.emergency_gap_tick();
  select xmin::text into x1 from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia';
  perform private.emergency_gap_tick();
  perform private.emergency_gap_tick();
  select xmin::text into x2 from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia';
  r := r || ' | R4 sitio sin números no se reescribe sin cambios: ' || case when x1 is not null and x1 = x2 then 'ok' else 'FALLA ' || coalesce(x1, 'sin alerta') || ' -> ' || coalesce(x2, 'sin alerta') end;
  -- R5 cuando cambia lo que falta, el detalle sí se actualiza
  insert into public.site_emergency_numbers (site_id, company_id, kind, label, phone, active)
  values (s, co, 'police', 'PNC', '110', true);
  perform private.emergency_gap_tick();
  r := r || ' | R5 al cambiar lo que falta, el detalle se actualiza: ' || case when
      (select detail like '%falta Bomberos.%' from public.alerts where source = 'other' and site_id = s and title = 'Sitio sin números de emergencia') then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
