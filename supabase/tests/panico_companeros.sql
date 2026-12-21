-- Prueba: pánico que avisa a los compañeros del mismo sitio. Se deshace sola (termina en error con el INFORME).
-- Esperado: todo "ok". Cubre: quién recibe, quién no, "Voy" y que la escalera NO se detiene, cierre.
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid(); sup_adm uuid := gen_random_uuid();
  g1 uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); g3 uuid := gen_random_uuid(); g4 uuid := gen_random_uuid();
  g5 uuid := gen_random_uuid(); g6 uuid := gen_random_uuid(); g7 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid(); p4 uuid := gen_random_uuid();
  p5 uuid := gen_random_uuid(); p6 uuid := gen_random_uuid(); p7 uuid := gen_random_uuid();
  e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid(); e3 uuid := gen_random_uuid();
  r text := ''; n int; uid uuid; res jsonb; ev public.panic_events%rowtype; sev text; cs text; al uuid; esc timestamptz; ok boolean;
begin
  insert into public.companies (id, name) values (co, 'Empresa Compañeros'), (co2, 'Empresa Ajena Compañeros');
  foreach uid in array array[adm, sup, mon, g1, g2, g3, g4, g5, g6, g7] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin C', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup C', sup || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Moni C', mon || '@prueba.invalid', null),
    (g1, co, 'guard', 'Guarda Uno', null, 'comp1'),   -- quien activa el pánico
    (g2, co, 'guard', 'Guarda Dos', null, 'comp2'),   -- compañero en turno (otro puesto)
    (g3, co, 'guard', 'Guarda Tres', null, 'comp3'),  -- compañero en turno (otro puesto)
    (g4, co, 'guard', 'Guarda Cuatro', null, 'comp4'),-- del sitio pero SIN puesto recibido (no está de turno)
    (g5, co, 'guard', 'Guarda Cinco', null, 'comp5'), -- turno activo pero en OTRO sitio
    (g6, co, 'guard', 'Guarda Seis', null, 'comp6'),  -- entregó su puesto
    (g7, co, 'guard', 'Guarda Siete', null, 'comp7'); -- desactivado
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Centro comercial', 14.6, -90.5, 100), (s2, co, 'Otro sitio', 14.7, -90.6, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values
    (g1, s, co), (g2, s, co), (g3, s, co), (g4, s, co), (g6, s, co), (g7, s, co), (g5, s2, co);
  insert into public.site_posts (id, company_id, site_id, name) values
    (p1, co, s, 'Entrada'), (p2, co, s, 'Parqueo'), (p3, co, s, 'Bodega'), (p4, co, s, 'Azotea'),
    (p5, co, s2, 'Otro puesto'), (p6, co, s, 'Garita 6'), (p7, co, s, 'Garita 7');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values
    (co, s, p1, 'reception', g1, now() - interval '1 hour'),
    (co, s, p2, 'reception', g2, now() - interval '1 hour'),
    (co, s, p3, 'reception', g3, now() - interval '1 hour'),
    (co, s2, p5, 'reception', g5, now() - interval '1 hour'),
    (co, s, p6, 'reception', g6, now() - interval '2 hours'),
    (co, s, p6, 'delivery', g6, now() - interval '30 minutes'),
    (co, s, p7, 'reception', g7, now() - interval '1 hour');
  update public.profiles set active = false where id = g7;

  -- El guarda 1 activa el pánico
  perform pg_temp.as_user(g1);
  perform public.trigger_panic(e1, s, p1, 14.6, -90.5, now());
  reset role;

  -- Q1 quién recibe: solo g2 y g3 (de turno, mismo sitio, activos)
  r := r || 'Q1 reciben exactamente los compañeros de turno del mismo sitio (g2, g3): ' ||
       case when (select array_agg(user_id order by user_id) from public.panic_peer_ids(e1)) = (select array_agg(x order by x) from unnest(array[g2, g3]) x) then 'ok' else 'FALLA' end;
  r := r || E'\nQ2 no recibe quien lo activó: ' || case when not exists (select 1 from public.panic_peer_ids(e1) where user_id = g1) then 'ok' else 'FALLA' end;
  r := r || E'\nQ3 no recibe el guarda de otro sitio: ' || case when not exists (select 1 from public.panic_peer_ids(e1) where user_id = g5) then 'ok' else 'FALLA' end;
  r := r || E'\nQ4 no recibe quien no está de turno (sin puesto recibido): ' || case when not exists (select 1 from public.panic_peer_ids(e1) where user_id = g4) then 'ok' else 'FALLA' end;
  r := r || E'\nQ5 no recibe quien ya entregó su puesto: ' || case when not exists (select 1 from public.panic_peer_ids(e1) where user_id = g6) then 'ok' else 'FALLA' end;
  r := r || E'\nQ6 no recibe un guarda desactivado: ' || case when not exists (select 1 from public.panic_peer_ids(e1) where user_id = g7) then 'ok' else 'FALLA' end;

  -- Q7 un pánico del supervisor NO se manda a los guardas (solo cuando lo activa un guarda)
  perform pg_temp.as_user(sup);
  perform public.trigger_panic(e3, s, null, null, null, now());
  reset role;
  r := r || E'\nQ7 pánico de un supervisor no avisa a guardas: ' || case when not exists (select 1 from public.panic_peer_ids(e3)) then 'ok' else 'FALLA' end;

  -- Q8 la lista de destinatarios solo la lee la función de servidor
  perform pg_temp.as_user(g2);
  begin perform * from public.panic_peer_ids(e1); r := r || E'\nQ8 un guarda no puede pedir la lista de destinatarios: FALLA';
  exception when others then r := r || E'\nQ8 un guarda no puede pedir la lista de destinatarios: ok'; end;
  reset role;

  -- Estado antes de "Voy" (para probar que la escalera no se mueve)
  select * into ev from public.panic_events where id = e1;
  select a.id, a.severity, a.case_state into al, sev, cs from public.alerts a where a.source = 'panic' and a.source_id = e1;
  esc := ev.escalated_at;

  -- V1 el compañero dice "Voy"
  perform pg_temp.as_user(g2);
  res := public.panic_coming(e1);
  r := r || E'\nV1 compañero de turno dice Voy y recibe nombre, puesto y ubicación: ' ||
       case when (res ->> 'ok')::boolean and res ->> 'sender_name' = 'Guarda Uno' and res ->> 'post_name' = 'Entrada' and (res ->> 'lat')::float is not null then 'ok' else 'FALLA ' || res::text end;
  res := public.panic_coming(e1);
  reset role;
  r := r || E'\nV2 repetir Voy no duplica (1 fila, 1 línea en el caso): ' ||
       case when (select count(*) from public.panic_responders where event_id = e1) = 1
             and (select count(*) from public.alert_case_events where alert_id = al and kind = 'peer_coming') = 1 then 'ok' else 'FALLA' end;
  r := r || E'\nV3 queda con hora en el historial: ' ||
       case when exists (select 1 from public.alert_case_events where alert_id = al and kind = 'peer_coming' and actor_id = g2 and created_at is not null)
             and exists (select 1 from public.panic_responders where event_id = e1 and user_id = g2 and responded_at is not null) then 'ok' else 'FALLA' end;

  -- Escalera: "Voy" no atiende, no escala, no baja la alerta ni cambia su caso
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nE1 Voy no marca el pánico como atendido: ' || case when ev.attended_at is null and ev.attended_by is null then 'ok' else 'FALLA' end;
  r := r || E'\nE2 Voy no cambia la hora de escalamiento a administración: ' || case when ev.escalated_at is not distinct from esc then 'ok' else 'FALLA' end;
  r := r || E'\nE3 la alerta sigue igual (misma severidad y estado, sin resolver): ' ||
       case when exists (select 1 from public.alerts a where a.id = al and a.severity = sev and a.case_state = cs and a.resolved_at is null) and sev = 'red' then 'ok' else 'FALLA' end;
  -- el reloj de la administración (a los 2 min) sigue tomándolo
  -- (2026-12-21) el mismo reloj es el que repite la alarma cada 5 min mientras nadie atienda
  update public.panic_events set created_at = now() - interval '6 minutes', happened_at = now() - interval '6 minutes' where id = e1;
  update private.alarm_rings set last_ring_at = now() - interval '6 minutes' where subject_id = e1;
  r := r || E'\nE4 el reloj del pánico (sube a la administración y repite) sigue viendo el pánico: ' || case when private.panic_admin_tick() >= 1 then 'ok' else 'FALLA' end;

  -- Rechazos
  perform pg_temp.as_user(g1);
  begin perform public.panic_coming(e1); r := r || E'\nR1 quien lo activó no dice Voy a su propio pánico: FALLA';
  exception when others then r := r || E'\nR1 quien lo activó no dice Voy a su propio pánico: ok'; end;
  reset role;
  perform pg_temp.as_user(g5);
  begin perform public.panic_coming(e1); r := r || E'\nR2 guarda de otro sitio no puede decir Voy: FALLA';
  exception when others then r := r || E'\nR2 guarda de otro sitio no puede decir Voy: ok'; end;
  reset role;
  perform pg_temp.as_user(g4);
  begin perform public.panic_coming(e1); r := r || E'\nR3 guarda que no está de turno no puede decir Voy: FALLA';
  exception when others then r := r || E'\nR3 guarda que no está de turno no puede decir Voy: ok'; end;
  reset role;
  perform pg_temp.as_user(sup);
  begin perform public.panic_coming(e1); r := r || E'\nR4 el supervisor no usa el Voy de compañeros: FALLA';
  exception when others then r := r || E'\nR4 el supervisor no usa el Voy de compañeros: ok'; end;
  reset role;

  -- Quién ve el "Voy"
  perform pg_temp.as_user(sup);
  select count(*) into n from public.panic_responders where event_id = e1;
  r := r || E'\nL1 el supervisor del sitio ve quién dijo Voy: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  select count(*) into n from public.alert_case_events where alert_id = al and kind = 'peer_coming';
  r := r || E'\nL2 el supervisor lo ve en el historial del caso: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  reset role;
  perform pg_temp.as_user(adm);
  select count(*) into n from public.panic_responders where event_id = e1;
  r := r || E'\nL3 el administrador lo ve: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  reset role;
  perform pg_temp.as_user(mon);
  select count(*) into n from public.panic_responders where event_id = e1;
  r := r || E'\nL4 monitoreo lo ve: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  reset role;
  perform pg_temp.as_user(g5);
  select count(*) into n from public.panic_responders where event_id = e1;
  r := r || E'\nL5 un guarda de otro sitio no ve nada: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  reset role;

  -- Atender sigue siendo de supervisor/administración y no depende del compañero
  perform pg_temp.as_user(sup);
  ok := public.attend_panic(e1, null);
  reset role;
  r := r || E'\nA1 el supervisor atiende aunque un compañero dijo Voy: ' || case when ok then 'ok' else 'FALLA' end;

  -- Cierre: se cierra la alerta → se cierra el pánico y ya no se acepta Voy de nuevos compañeros
  update public.alerts set case_state = 'closed', resolved_at = now() where id = al;
  r := r || E'\nC1 al cerrar el caso se cierra el pánico: ' || case when (select closed_at is not null from public.panic_events where id = e1) then 'ok' else 'FALLA' end;
  perform pg_temp.as_user(g3);
  res := public.panic_coming(e1);
  reset role;
  r := r || E'\nC2 con el pánico cerrado un compañero nuevo ya no puede decir Voy: ' ||
       case when (res ->> 'ok')::boolean is false and (res ->> 'closed')::boolean then 'ok' else 'FALLA ' || res::text end;
  perform pg_temp.as_user(g2);
  res := public.panic_coming(e1);
  reset role;
  r := r || E'\nC3 quien ya dijo Voy puede reintentar sin error tras el cierre: ' || case when (res ->> 'ok')::boolean then 'ok' else 'FALLA' end;
  r := r || E'\nC4 el disparador de cierre existe: ' ||
       case when exists (select 1 from pg_trigger where tgname = 'trg_panic_closed_push' and tgrelid = 'public.panic_events'::regclass) then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', r;
end $$;
