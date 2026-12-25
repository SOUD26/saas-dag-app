-- Prueba: un solo caso por guarda y sitio para rondas no hechas, y avisos al guarda solo si le piden algo o lo
-- afectan (Isaac 2026-12-18, tras #292–#298 y "Se cerró el caso #292" en el teléfono del guarda).
-- Datos propios; termina con el INFORME.
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  g2 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid();
  uid uuid; r text := ''; j jsonb; x public.patrol_rounds; x2 public.patrol_rounds; x3 public.patrol_rounds; x4 public.patrol_rounds;
  al public.alerts; inc uuid; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Caso Unico');
  insert into public.company_modules (company_id, module, enabled)
  select co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, sup, g, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin V', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup V', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda V', null, 'rondaunico1'),
    (g2, co, 'guard', 'Guarda V2', null, 'rondaunico2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m, status) values (s, co, 'Sitio Caso Unico', 14.6, -90.5, 100, 'approved');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s, co);
  insert into public.site_posts (id, company_id, site_id, name, sort_order) values (po, co, s, 'Garita', 1);
  insert into public.patrol_points (id, company_id, site_id, name, code, sort_order) values
    (a, co, s, 'Portón', 'UNICOPUNTO0000001', 1), (b, co, s, 'Bodega', 'UNICOPUNTO0000002', 2);
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), po, 'reception', '[]'::jsonb);
  update public.post_handovers set created_at = now() - interval '3 hours' where actor_id = g; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s, '{"enabled": true, "method": "qr", "every_minutes": 30, "window_minutes": 10}');
  update public.patrol_settings set enabled_at = now() - interval '2 hours' where site_id = s;
  perform private.patrol_schedule(s);
  select * into x from public.patrol_rounds where site_id = s and status = 'pending';


  -- ===== Primera ronda no hecha: nace el caso =====
  update public.patrol_rounds set due_at = now() - interval '6 hours', expires_at = now() - interval '5 hours 50 minutes' where id = x.id;
  perform private.patrol_tick();
  select * into al from public.alerts where source = 'round' and source_id = x.id;
  r := pg_temp.t(r, 'U1 la primera ronda no hecha abre el caso naranja "Ronda no hecha"',
     al.severity = 'orange' and al.title = 'Ronda no hecha' and (select alert_id from public.patrol_rounds where id = x.id) = al.id);

  -- ===== Segunda seguida: se suma al MISMO caso y lo sube a rojo =====
  update public.patrol_rounds set status = 'cancelled' where site_id = s and status = 'pending';
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, points_total)
  values (co, s, g, now() - interval '4 hours', now() - interval '3 hours 50 minutes', 2) returning * into x2;
  perform private.patrol_tick();
  select * into al from public.alerts where id = al.id;
  r := pg_temp.t(r, 'U2 dos seguidas: el mismo caso pasa a rojo "Rondas seguidas sin hacer (2)"',
     al.severity = 'red' and al.title = 'Rondas seguidas sin hacer (2)'
     and (select alert_id from public.patrol_rounds where id = x2.id) = al.id);
  r := pg_temp.t(r, 'U3 no se abre ninguna otra alerta de rondas (ni la roja aparte de antes)',
     (select count(*) from public.alerts where company_id = co and source = 'round') = 1);
  r := pg_temp.t(r, 'U4 el supervisor recibe aviso de la ronda que se sumó',
     exists (select 1 from public.push_outbox where user_id = sup and dedupe_key = 'alert:' || al.id || ':ronda:' || x2.id || ':' || sup));
  r := pg_temp.t(r, 'U5 el detalle lleva cada ronda', al.detail like '%Ronda de %|%Ronda de %');

  -- ===== Tercera: sigue siendo el mismo caso =====
  update public.patrol_rounds set status = 'cancelled' where site_id = s and status = 'pending';
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, points_total)
  values (co, s, g, now() - interval '2 hours', now() - interval '1 hour 50 minutes', 2) returning * into x3;
  perform private.patrol_tick();
  select * into al from public.alerts where id = al.id;
  r := pg_temp.t(r, 'U6 tercera: "Rondas seguidas sin hacer (3)", un solo caso',
     al.title = 'Rondas seguidas sin hacer (3)' and (select count(*) from public.alerts where company_id = co and source = 'round') = 1);
  perform pg_temp.como(g);
  j := public.patrol_guard_state(s);
  r := pg_temp.t(r, 'U7 el guarda ve sus 3 rondas no hechas, en rojo',
     jsonb_array_length(j -> 'missed') = 3 and (j -> 'missed' -> 0 ->> 'red')::boolean);
  perform public.patrol_missed_seen(x3.id);
  r := pg_temp.t(r, 'U8 "vio el aviso" se anota en el caso único',
     (select detail from public.alerts where id = al.id) like '%el guarda vio el aviso%');

  -- ===== Al pasar al admin recibe UN número =====
  update public.alerts set created_at = now() - interval '20 minutes' where id = al.id;
  perform private.case_escalate_tick();
  r := pg_temp.t(r, 'U9 sin respuesta pasa al admin: un solo caso escalado',
     (select count(*) from public.alerts where company_id = co and case_state = 'escalated') = 1);

  -- ===== Cerrado (justificado): no avisa al guarda; la siguiente abre otro caso =====
  perform pg_temp.como(adm);
  perform public.case_close(al.id, 'justified', null, 'Pruebas');
  r := pg_temp.t(r, 'G1 cierre justificado: al guarda NO le llega "Se cerró el caso"',
     not exists (select 1 from public.push_outbox where user_id = g and dedupe_key like 'case_closed:' || al.id || '%'));
  perform pg_temp.como(g);
  r := pg_temp.t(r, 'U10 cerrado el caso, el guarda ya no ve rondas no hechas',
     jsonb_array_length(public.patrol_guard_state(s) -> 'missed') = 0);
  update public.patrol_rounds set status = 'cancelled' where site_id = s and status = 'pending';
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, points_total)
  values (co, s, g, now() - interval '40 minutes', now() - interval '30 minutes', 2) returning * into x4;
  perform private.patrol_tick();
  r := pg_temp.t(r, 'U11 después de cerrar, la siguiente ronda no hecha abre OTRO caso (el cerrado no se reabre)',
     (select alert_id from public.patrol_rounds where id = x4.id) is distinct from al.id
     and (select case_state from public.alerts where id = al.id) = 'closed'
     and (select count(*) from public.alerts where company_id = co and source = 'round') = 2);

  -- ===== Falta: sí le llega =====
  perform pg_temp.como(adm);
  perform public.case_close((select alert_id from public.patrol_rounds where id = x4.id), 'fault', 'other', 'Durmió en el turno');
  r := pg_temp.t(r, 'G2 cierre con falta: al guarda le llega "Se registró una falta"',
     exists (select 1 from public.push_outbox where user_id = g and title = 'Se registró una falta en tu historial'
               and dedupe_key like 'case_closed:' || (select alert_id from public.patrol_rounds where id = x4.id) || '%'));

  -- ===== Respuestas rápidas: solo en alertas del guarda =====
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s, g, 'round', gen_random_uuid(), 'orange', 'Ronda no hecha', 'prueba', 'ronda_no_hecha') returning id into inc;
  perform pg_temp.como(sup);
  perform public.alert_respond(inc, 'ack');
  r := pg_temp.t(r, 'G3 "Entendido" en una alerta que el sistema creó sobre él: NO le llega',
     not exists (select 1 from public.push_outbox where user_id = g and dedupe_key like 'alert_resp:' || inc || ':ack:%'));
  perform public.alert_respond(inc, 'text', 'Despiértese y haga la ronda');
  r := pg_temp.t(r, 'G4 un mensaje escrito para él: SÍ le llega',
     exists (select 1 from public.push_outbox where user_id = g and dedupe_key like 'alert_resp:' || inc || ':text:%'));
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s, g, 'other', gen_random_uuid(), 'orange', 'Incidente reportado', 'Ruido en bodega', 'incidente') returning id into inc;
  perform public.alert_respond(inc, 'on_way', null, now() + interval '15 minutes');
  r := pg_temp.t(r, 'G5 "Voy en camino" en el incidente que él reportó: SÍ le llega',
     exists (select 1 from public.push_outbox where user_id = g and dedupe_key like 'alert_resp:' || inc || ':on_way:%'));

  raise exception 'INFORME caso único de rondas y avisos al guarda:%', r;
end $$;
