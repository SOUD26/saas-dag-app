-- Prueba: estado único de la alerta en sombra. Se mueve la alerta con las acciones reales (responder, llegar, reloj,
-- cerrar) y se comprueba que el estado y el color derivados dicen lo correcto en cada paso.
-- Corre como cada rol y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid(); adm uuid := gen_random_uuid();
  s uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); a3 uuid := gen_random_uuid();
  r text := ''; uid uuid; st text; col text; od boolean;
begin
  insert into public.companies (id, name) values (co, 'Empresa Estado');
  foreach uid in array array[sup, g, adm] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Juan Supervisor', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda1y');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail, kind) values
    (a1, co, s, g, 'round', gen_random_uuid(), 'orange', 'Ronda no hecha', 'Sin escaneo', 'ronda_no_hecha'),
    (a2, co, s, g, 'photo', gen_random_uuid(), 'red', 'Foto no enviada', 'Falta la foto', 'vieja_foto'),
    (a3, co, s, g, 'round', gen_random_uuid(), 'orange', 'Ronda incompleta', 'x', 'ronda_incompleta');
  delete from public.push_outbox where company_id = co;

  select private.alert_state(a), private.alert_color(a) into st, col from public.alerts a where id = a1;
  r := r || ' | E1 alerta nueva: abierta y con su color: ' || case when st = 'abierta' and col = 'orange' then 'ok' else 'FALLA ' || st || '/' || col end;

  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.alert_respond(a1, 'on_way', null, now() + interval '20 minutes');
  perform public.alert_respond(a3, 'ack');
  reset role;
  select private.alert_state(a), private.alert_color(a) into st, col from public.alerts a where id = a1;
  r := r || ' | E2 "Voy en camino": en_camino y amarillo: ' || case when st = 'en_camino' and col = 'yellow' then 'ok' else 'FALLA ' || st || '/' || col end;
  select private.alert_state(a), private.alert_color(a) into st, col from public.alerts a where id = a3;
  r := r || ' | E3 "Entendido" no la toma: sigue abierta y con su color: ' || case when st = 'abierta' and col = 'orange' then 'ok' else 'FALLA ' || st || '/' || col end;

  set local role authenticated;
  perform public.alert_arrive(a1, 14.6, -90.5);
  reset role;
  select private.alert_state(a), private.alert_color(a) into st, col from public.alerts a where id = a1;
  r := r || ' | E4 "Llegué al sitio" con GPS: en_sitio y amarillo: ' || case when st = 'en_sitio' and col = 'yellow' then 'ok' else 'FALLA ' || st || '/' || col end;

  -- el reloj vence: la MISMA alerta vuelve a abierta, vencida y roja
  set local role authenticated;
  perform public.alert_respond(a2, 'on_way', null, now() + interval '20 minutes');
  reset role;
  update public.alerts set attend_eta = now() - interval '5 minutes' where id = a2;
  perform private.alert_ladder_tick();
  select private.alert_state(a), private.alert_color(a), private.alert_overdue(a) into st, col, od from public.alerts a where id = a2;
  r := r || ' | E5 reloj vencido: abierta, vencida y roja: ' || case when st = 'abierta' and col = 'red' and od then 'ok' else 'FALLA ' || st || '/' || col || '/' || od::text end;

  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.case_close(a1, 'justified', null, 'Ronda hecha en persona');
  reset role;
  select private.alert_state(a), private.alert_color(a) into st, col from public.alerts a where id = a1;
  r := r || ' | E6 caso cerrado por el admin: caso_cerrado y gris: ' || case when st = 'caso_cerrado' and col = 'gray' then 'ok' else 'FALLA ' || st || '/' || col end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
