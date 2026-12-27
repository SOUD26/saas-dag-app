-- Prueba Tanda A: ningún aviso queda colgado (segundo reloj, "Llegué al sitio" en toda alerta, pánico que vuelve a sonar).
-- Corre como cada rol y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  s uuid := gen_random_uuid();
  a_round uuid := gen_random_uuid(); a_photo uuid := gen_random_uuid(); a_idle uuid := gen_random_uuid(); a_cov uuid := gen_random_uuid();
  pe uuid := gen_random_uuid();
  r text := ''; n int; j jsonb; uid uuid; t text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Tanda A');
  foreach uid in array array[adm, sup, mon, g] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Juan Supervisor', sup || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Moni Toreo', mon || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda1');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (a_round, co, s, g, 'round', gen_random_uuid(), 'red', 'Ronda no hecha', 'Sin escaneo', 'ronda_no_hecha'),
         (a_photo, co, s, g, 'photo', gen_random_uuid(), 'orange', 'Foto no enviada', 'Falta la foto', 'vieja_foto'),
         (a_idle, co, null, null, 'other', gen_random_uuid(), 'orange', 'Supervisor sin actividad: Juan', 'x', 'supervisor_sin_actividad');
  delete from public.push_outbox where company_id = co;

  -- A1 el supervisor dice "Voy en camino" con hora: amarillo, en camino, con reloj
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.alert_respond(a_round, 'on_way', null, now() + interval '20 minutes');
  reset role;
  r := r || ' | A1 "Voy en camino": amarillo, en camino, con hora: ' ||
       case when (select private.alert_color(a) = 'yellow' and a.severity = 'red' and a.attend_state = 'en_camino' and a.attend_eta > now() and a.attend_name = 'Juan Supervisor' and private.alert_hold(a) = a.attend_eta from public.alerts a where a.id = a_round) then 'ok' else 'FALLA' end;
  r := r || ' | A1b queda en la conversación: ' ||
       case when exists (select 1 from public.alert_messages where alert_id = a_round and body like '%va en camino · llega a las%') then 'ok' else 'FALLA' end;

  -- A2 hora fuera del límite se rechaza
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.alert_respond(a_photo, 'on_way', null, now() + interval '5 hours');
    r := r || ' | A2 hora lejana rechazada: FALLA';
  exception when others then r := r || ' | A2 hora lejana rechazada: ok'; end;
  reset role;

  -- A3 no llegó a su hora: la MISMA alerta vuelve a su color y le suena al siguiente (monitoreo), no todavía a la administración
  delete from public.push_outbox where company_id = co;
  perform pg_temp.pasa(a_round, 21);
  n := private.alert_ladder_tick();
  r := r || ' | A3 vuelve a su color y sube un paso (1 aviso): ' ||
       case when n = 1 and (select private.alert_color(a) = 'red' and a.case_state = 'open' and a.step = 2 and a.attend_state = 'tarde' and private.alert_unattended(a) from public.alerts a where a.id = a_round) then 'ok' else 'FALLA n=' || n end;
  r := r || ' | A3b le suena al supervisor y a monitoreo, y a la administración no: ' ||
       case when (select array_agg(distinct o.user_id order by o.user_id) from public.push_outbox o where o.data ->> 'alert_id' = a_round::text) = (select array_agg(u order by u) from unnest(array[sup, mon]) u) then 'ok' else 'FALLA' end;
  r := r || ' | A3c queda en la conversación del caso quién no llegó y a quién le toca: ' ||
       case when exists (select 1 from public.alert_messages where alert_id = a_round and body like 'Juan Supervisor dijo que llegaba a las % y no llegó. Le toca a monitoreo.') then 'ok' else 'FALLA' end;
  n := private.alert_ladder_tick();
  r := r || ' | A4 otra vuelta del reloj no repite: ' || case when n = 0 then 'ok' else 'FALLA n=' || n end;

  -- A5 "Entendido" no se hace cargo: la alerta sigue sonando. Decir a qué hora llega, sí
  perform pg_temp.pasa(a_round, 1);
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.alert_respond(a_round, 'ack');
  reset role;
  r := r || ' | A5 "Entendido" no calla la alerta para los demás: ' ||
       case when (select a.attend_state = 'tarde' and private.alert_unattended(a) and private.alert_hold(a, adm) is not null and private.alert_hold(a, sup) is null from public.alerts a where a.id = a_round) then 'ok' else 'FALLA' end;
  set local role authenticated;
  perform public.alert_respond(a_round, 'on_way', null, now() + interval '15 minutes');
  reset role;
  r := r || ' | A5b decir la hora sí: amarilla y callada hasta esa hora: ' ||
       case when (select private.alert_color(a) = 'yellow' and a.attend_state = 'en_camino' and a.attend_by = adm and private.alert_hold(a) = a.attend_eta from public.alerts a where a.id = a_round) then 'ok' else 'FALLA' end;

  -- A6 llegada fuera del radio rechazada, dentro aceptada
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.alert_arrive(a_round, 14.7, -90.6);
  reset role;
  r := r || ' | A6 llegada lejos rechazada y anotada: ' ||
       case when (j->>'ok')::boolean = false and (select attend_state from public.alerts where id = a_round) = 'en_camino'
                 and exists (select 1 from public.alert_messages where alert_id = a_round and body like '%no se aceptó%') then 'ok' else 'FALLA ' || j::text end;
  set local role authenticated;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  j := public.alert_arrive(a_round, 14.6, -90.5);
  reset role;
  r := r || ' | A7 llegada dentro del radio: en sitio: ' ||
       case when (j->>'ok')::boolean and (select attend_state = 'en_sitio' and attend_arrived_at is not null and attend_eta > now() from public.alerts where id = a_round) then 'ok' else 'FALLA ' || j::text end;
  -- el guarda no puede usar "Llegué"
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin perform public.alert_arrive(a_round, 14.6, -90.5); r := r || ' | A8 guarda no marca llegada: FALLA';
  exception when others then r := r || ' | A8 guarda no marca llegada: ok'; end;
  reset role;
  -- monitoreo tampoco
  perform set_config('request.jwt.claims', json_build_object('sub', mon, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin perform public.alert_arrive(a_round, 14.6, -90.5); r := r || ' | A8b monitoreo no marca llegada: FALLA';
  exception when others then r := r || ' | A8b monitoreo no marca llegada: ok'; end;
  reset role;

  -- A9 en sitio y sin resolver a tiempo: vuelve a su color y sube
  perform pg_temp.pasa(a_round, 16);
  n := private.alert_ladder_tick();
  r := r || ' | A9 en sitio sin resolver: vuelve a sonar y llega a la administración: ' ||
       case when n = 1 and (select private.alert_color(a) = 'red' and a.attend_state = 'tarde' and a.step = 3 and a.case_state = 'escalated' from public.alerts a where a.id = a_round) then 'ok' else 'FALLA' end;

  -- A10 resolver deja verde y el reloj no la toca
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.alert_respond(a_round, 'on_way', 'Sigo aquí', now() + interval '10 minutes');
  perform public.case_close(a_round, 'justified', null, 'Ronda hecha en persona');
  reset role;
  update public.alerts set attend_eta = now() - interval '1 minute' where id = a_round;
  n := private.alert_ladder_tick();
  r := r || ' | A10 resuelta no vuelve a rojo: ' ||
       case when n = 0 and (select resolved_at is not null and attend_state is not null from public.alerts where id = a_round) then 'ok' else 'FALLA n=' || n end;

  -- A11 alerta sin presencia (foto) + "Voy en camino" = tomada, no en camino
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.alert_respond(a_photo, 'on_way');
  reset role;
  r := r || ' | A11 alerta de foto: tomada (no pide llegada): ' ||
       case when (select attend_state = 'tomada' from public.alerts where id = a_photo) then 'ok' else 'FALLA' end;

  -- A12 monitoreo no sale de su puesto: su "Voy en camino" solo calla su teléfono
  update public.alerts set attend_state = null, severity = 'red', attend_eta = null where id = a_photo;
  perform pg_temp.pasa(a_photo, 1);
  perform set_config('request.jwt.claims', json_build_object('sub', mon, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.alert_respond(a_photo, 'on_way');
  reset role;
  r := r || ' | A12 monitoreo no "va en camino" ni la calla para los demás: ' ||
       case when (select a.attend_state is null and private.alert_unattended(a) and private.alert_hold(a, mon) is not null from public.alerts a where a.id = a_photo) then 'ok' else 'FALLA' end;

  -- A13 "Supervisor sin actividad" queda fuera del segundo reloj
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.alert_respond(a_idle, 'ack');
  reset role;
  r := r || ' | A13 "Supervisor sin actividad" no entra al reloj: ' ||
       case when (select attend_state is null and severity = 'orange' from public.alerts where id = a_idle) then 'ok' else 'FALLA' end;

  -- P1 pánico: el supervisor atiende = ayuda en camino con hora; el guarda recibe aviso
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.trigger_panic(pe, s, null, 14.6, -90.5, now());
  reset role;
  delete from public.push_outbox where company_id = co;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.attend_panic(pe);
  reset role;
  r := r || ' | P1 atender = ayuda en camino con hora y alerta sigue roja hasta la llegada: ' ||
       case when (select help_eta > now() and attended_by = sup from public.panic_events where id = pe)
                 and (select attend_state = 'en_camino' and severity = 'red' from public.alerts where source = 'panic' and source_id = pe) then 'ok' else 'FALLA' end;
  r := r || ' | P1b aviso "Ayuda en camino" al guarda: ' ||
       case when exists (select 1 from public.push_outbox where user_id = g and title like '%Ayuda en camino%') then 'ok' else 'FALLA' end;

  -- P2 nadie llega a la hora: vuelve a sonar y la alerta a rojo
  update public.panic_events set help_eta = now() - interval '1 minute' where id = pe;
  n := private.panic_help_tick();
  r := r || ' | P2 vuelve a sonar a todos (sin atender, vuelta 1): ' ||
       case when n = 1 and (select attended_at is null and reopen_count = 1 and escalated_at is not null from public.panic_events where id = pe)
                 and (select severity = 'red' and attend_state = 'tarde' and case_state = 'escalated' from public.alerts where source = 'panic' and source_id = pe) then 'ok' else 'FALLA n=' || n end;

  -- P3 se atiende otra vez; llegada lejos rechazada; dentro aceptada y ya no vuelve a sonar
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.attend_panic(pe, now() + interval '8 minutes');
  j := public.panic_arrive(pe, 14.9, -90.9);
  reset role;
  r := r || ' | P3 llegada lejos rechazada: ' ||
       case when (j->>'ok')::boolean = false and (select help_arrived_at is null from public.panic_events where id = pe) then 'ok' else 'FALLA ' || j::text end;
  set local role authenticated;
  j := public.panic_arrive(pe, 14.6, -90.5);
  reset role;
  r := r || ' | P4 la ayuda llegó con GPS: ' ||
       case when (j->>'ok')::boolean and (select help_arrived_at is not null and help_arrived_by = adm from public.panic_events where id = pe)
                 and (select attend_state = 'en_sitio' and resolved_at is null from public.alerts where source = 'panic' and source_id = pe) then 'ok' else 'FALLA ' || j::text end;
  update public.panic_events set help_eta = now() - interval '1 minute' where id = pe;
  n := private.panic_help_tick();
  r := r || ' | P5 con ayuda ya en el sitio no vuelve a sonar: ' || case when n = 0 then 'ok' else 'FALLA' end;
  r := r || ' | P5b el guarda sabe que llegó la ayuda: ' ||
       case when exists (select 1 from public.push_outbox where user_id = g and title like '%La ayuda llegó%') then 'ok' else 'FALLA' end;

  -- P6 el guarda no puede marcar llegada del pánico
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin perform public.panic_arrive(pe, 14.6, -90.5); r := r || ' | P6 guarda no marca llegada de ayuda: FALLA';
  exception when others then r := r || ' | P6 guarda no marca llegada de ayuda: ok'; end;
  reset role;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
