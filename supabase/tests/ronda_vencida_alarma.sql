-- Prueba: ronda vencida (Isaac 2026-12-18: avisos de ronda, admin en rojo, guarda con pantalla tranquila).
-- El guarda ve la ronda no hecha mientras su alerta siga abierta; a la mitad sin ningún punto y al vencer sale el
-- aviso tipo alarma 'patrol_alarm'; "vio el aviso" queda en la alerta sin contar como respuesta; la alerta llega
-- al supervisor y, sin respuesta, pasa al admin (escalera de siempre). Datos propios; termina con el INFORME.
\ir dos_conexiones/comun/turnos.sql
\ir dos_conexiones/comun/mover_los_hechos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  g2 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid();
  uid uuid; r text := ''; j jsonb; x public.patrol_rounds; x2 public.patrol_rounds; al public.alerts;
begin
  insert into public.companies (id, name) values (co, 'Empresa Ronda Vencida');
  insert into public.company_modules (company_id, module, enabled)
  select co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, sup, g, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin V', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup V', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda V', null, 'rondavenc1'),
    (g2, co, 'guard', 'Guarda V2', null, 'rondavenc2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m, status) values (s, co, 'Sitio Vencida', 14.6, -90.5, 100, 'approved');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup, co, 'ficha-' || sup, id from ses;
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s, co);
  insert into public.site_posts (id, company_id, site_id, name, sort_order) values (po, co, s, 'Garita', 1);
  insert into public.patrol_points (id, company_id, site_id, name, code, sort_order) values
    (a, co, s, 'Portón', 'VENCIDAPUNTO00001', 1), (b, co, s, 'Bodega', 'VENCIDAPUNTO00002', 2);
  perform pg_temp.le_toca(g, po);
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), po, 'reception', '[]'::jsonb);
  update public.post_handovers set created_at = now() - interval '3 hours' where actor_id = g;
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s, '{"enabled": true, "method": "qr", "every_minutes": 30, "window_minutes": 10}');
  update public.patrol_settings set enabled_at = now() - interval '2 hours' where site_id = s;
  perform private.patrol_schedule(s);
  select * into x from public.patrol_rounds where site_id = s and status = 'pending';

  -- ===== Mitad del plazo sin ningún punto: alarma =====
  update public.patrol_rounds set due_at = now() - interval '6 minutes', expires_at = now() + interval '4 minutes' where id = x.id;
  perform private.patrol_tick();
  r := pg_temp.t(r, 'A1 a la mitad sin ningún punto: aviso tipo ALARMA "Ronda sin empezar" al guarda',
     exists (select 1 from public.push_outbox where user_id = g and dedupe_key = 'patrol:' || x.id || ':mitad'
               and kind = 'patrol_alarm' and title like 'RONDA SIN EMPEZAR%'));
  r := pg_temp.t(r, 'A2 el guarda ve la ronda abierta y nada "no hecho"',
     (select (j0 -> 'round' ->> 'id')::uuid = x.id and jsonb_array_length(j0 -> 'missed') = 0
        from (select public.patrol_guard_state(s) j0 from (select pg_temp.como(g)) z) q));

  -- ===== Vence sin hacer =====
  update public.patrol_rounds set due_at = now() - interval '30 minutes', expires_at = now() - interval '20 minutes' where id = x.id;
  perform private.patrol_tick();
  select * into al from public.alerts where source = 'round' and source_id = x.id;
  r := pg_temp.t(r, 'V1 la ronda queda no hecha y nace la alerta naranja (la que ve el admin)',
     (select status from public.patrol_rounds where id = x.id) = 'missed' and al.severity = 'orange' and al.title like 'Ronda no hecha%');
  r := pg_temp.t(r, 'V2 al guarda le sale la alarma "RONDA NO HECHA" (una sola)',
     (select count(*) from public.push_outbox where user_id = g and kind = 'patrol_alarm'
        and dedupe_key = 'patrol:' || x.id || ':vencida' and title like 'RONDA NO HECHA%') = 1);
  r := pg_temp.t(r, 'V3 el supervisor recibe la alerta al nacer (escalera de siempre)',
     exists (select 1 from public.push_outbox where user_id = sup and dedupe_key = 'alert:' || al.id || ':' || sup));
  perform pg_temp.como(g);
  j := public.patrol_guard_state(s);
  r := pg_temp.t(r, 'V4 COHERENCIA: el guarda ve la misma ronda no hecha que el admin',
     jsonb_array_length(j -> 'missed') = 1 and (j -> 'missed' -> 0 ->> 'id')::uuid = x.id
     and (j -> 'missed' -> 0 ->> 'scanned')::int = 0 and (j -> 'missed' -> 0 ->> 'total')::int = 2
     and not (j -> 'missed' -> 0 ->> 'seen')::boolean);
  perform pg_temp.como(g2);
  r := pg_temp.t(r, 'V5 otro guarda del sitio no la ve como suya',
     jsonb_array_length(public.patrol_guard_state(s) -> 'missed') = 0);

  -- ===== El guarda abre la app =====
  perform pg_temp.como(g2);
  r := pg_temp.t(r, 'S1 otro guarda no puede marcarla como vista', not public.patrol_missed_seen(x.id));
  perform pg_temp.como(g);
  r := pg_temp.t(r, 'S2 el guarda la marca como vista (una vez)', public.patrol_missed_seen(x.id) and not public.patrol_missed_seen(x.id));
  select * into al from public.alerts where id = al.id;
  r := pg_temp.t(r, 'S3 la alerta dice "el guarda vio el aviso" y sigue sin respuesta (no frena la escalera)',
     al.detail like '%el guarda vio el aviso%' and al.first_response_at is null and al.case_state = 'open'
     and not exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.author_role = 'guard'));

  -- ===== Nadie responde: pasa al admin =====
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), adm) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select adm, co, 'ficha-' || adm, id from ses;
  update public.alerts set step_since = now() - interval '16 minutes' where id = al.id;
  perform private.alert_ladder_tick();
  r := pg_temp.t(r, 'E1 sin respuesta en los minutos del supervisor, y sin nadie en monitoreo, pasa a la administración',
     (select case_state from public.alerts where id = al.id) = 'escalated'
     and exists (select 1 from public.push_outbox where user_id = adm and subject_id = al.id and title like '⏱ Nadie la atendió: %'));

  -- ===== Cerrada por el supervisor/admin: sale de la pantalla del guarda =====
  update public.alerts set case_state = 'closed', closed_at = now(), resolved_at = now() where id = al.id;
  perform pg_temp.como(g);
  r := pg_temp.t(r, 'C1 cerrada la alerta, el guarda ya no la ve', jsonb_array_length(public.patrol_guard_state(s) -> 'missed') = 0);

  -- ===== Con algún punto marcado: recordatorio normal (no alarma) =====
  perform private.patrol_schedule(s);
  select * into x2 from public.patrol_rounds where site_id = s and status = 'pending';
  if x2.id is null then
    update public.patrol_rounds set due_at = due_at - interval '2 hours', expires_at = expires_at - interval '2 hours' where id = x.id;
    perform private.patrol_schedule(s);
    select * into x2 from public.patrol_rounds where site_id = s and status = 'pending';
  end if;
  perform pg_temp.como(g);
  perform public.patrol_scan(gen_random_uuid(), 'VENCIDAPUNTO00001', 14.6, -90.5, now(), null, 8, false);
  update public.patrol_rounds set due_at = now() - interval '6 minutes', expires_at = now() + interval '4 minutes' where id = x2.id;
  perform private.patrol_tick();
  r := pg_temp.t(r, 'N1 con un punto marcado, a la mitad sale el recordatorio normal (sin alarma)',
     exists (select 1 from public.push_outbox where dedupe_key = 'patrol:' || x2.id || ':mitad' and kind = 'patrol'));

  -- ===== Guarda que ya entregó: no se le despierta =====
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), po, 'delivery', '[]'::jsonb);
  update public.patrol_rounds set due_at = now() - interval '30 minutes', expires_at = now() - interval '20 minutes',
         status = 'pending' where id = x2.id;
  perform private.patrol_alarm_missed(x2.id, '00:00 a 00:10', 1, 2);
  r := pg_temp.t(r, 'N2 si ya entregó el puesto, no le suena la alarma de ronda',
     not exists (select 1 from public.push_outbox where dedupe_key = 'patrol:' || x2.id || ':vencida'));

  raise exception 'INFORME ronda vencida con alarma al guarda:%', r;
end $$;
