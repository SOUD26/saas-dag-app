-- Prueba: rondas según el contrato v1.2 (PR 1 + 3 + 4). Arreglos: una alerta por ronda fuera del sitio, aviso push
-- al abrir y a la mitad, la ronda espera si el teléfono está "Sin señales". Nuevo: método foto o QR, horario
-- aleatorio con garantía, validar o solo registrar GPS (medido al punto), vista del cliente resumen/detalle,
-- fotos de ronda con conservación propia, rondas apagadas al crear un sitio.
-- Datos propios; se deshace sola (termina en error con el INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $f$;
create function pg_temp.abierta(s uuid) returns public.patrol_rounds language sql as $f$
  select * from public.patrol_rounds where site_id = s and status = 'pending' limit 1 $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  cli uuid := gen_random_uuid(); cl uuid := gen_random_uuid(); g2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); snew uuid := gen_random_uuid();
  po uuid := gen_random_uuid(); po2 uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid(); d uuid := gen_random_uuid();
  ph uuid := gen_random_uuid(); ph2 uuid := gen_random_uuid(); sil uuid := gen_random_uuid();
  uid uuid; r text := ''; j jsonb; n int; x public.patrol_rounds; y record; ok boolean; t0 timestamptz; t1 timestamptz;
  v_last timestamptz; v_min int; v_bad int := 0; v_k int; v_seed uuid; v_cnt int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Rondas v1.2');
  insert into public.company_modules (company_id, module, enabled)
  select co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, sup, g, g2, cli] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.clients (id, company_id, name) values (cl, co, 'Condominio Prueba');
  insert into public.profiles (id, company_id, role, full_name, email, username, client_id) values
    (adm, co, 'company_admin', 'Admin R', adm || '@prueba.invalid', null, null),
    (sup, co, 'supervisor', 'Sup R', sup || '@prueba.invalid', null, null),
    (g, co, 'guard', 'Guarda R', null, 'rondav12a', null),
    (g2, co, 'guard', 'Guarda R2', null, 'rondav12b', null),
    (cli, co, 'client', 'Cliente R', cli || '@prueba.invalid', null, cl);
  insert into public.sites (id, company_id, name, lat, lng, radius_m, client_id, status) values
    (s, co, 'Sitio Rondas', 14.6, -90.5, 100, cl, 'approved'),
    (s2, co, 'Sitio Fotos', 14.6, -90.5, 100, cl, 'approved'),
    (snew, co, 'Sitio Nuevo', 14.6, -90.5, 100, cl, 'approved');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup, s2, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g, s2, co), (g2, s, co);
  insert into public.site_posts (id, company_id, site_id, name, sort_order) values (po, co, s, 'Garita', 1), (po2, co, s2, 'Garita F', 1);
  insert into public.patrol_points (id, company_id, site_id, name, code, sort_order) values
    (a, co, s, 'Portón', 'CONTRATOPUNTO0001', 1), (b, co, s, 'Bodega', 'CONTRATOPUNTO0002', 2),
    (c, co, s2, 'Piscina', 'CONTRATOPUNTO0003', 1), (d, co, s2, 'Parqueo', 'CONTRATOPUNTO0004', 2);
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), po, 'reception', '[]'::jsonb);
  update public.post_handovers set created_at = now() - interval '3 hours' where actor_id = g; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;

  -- ===== R7: un sitio nuevo viene sin rondas =====
  perform pg_temp.como(adm);
  j := public.patrol_status(snew);
  r := pg_temp.t(r, 'R7 sitio nuevo: rondas apagadas y sin método', not (j ->> 'enabled')::boolean and j ->> 'method' is null);

  -- ===== Configuración =====
  perform public.save_patrol_settings(s, '{"enabled": true, "method": "qr", "every_minutes": 30, "window_minutes": 10}');
  select * into y from public.patrol_settings where site_id = s;
  r := pg_temp.t(r, 'K1 encender con QR: valores por defecto (fijo, validar GPS, cliente resumen, fotos 30 días)',
     y.method = 'qr' and y.schedule_mode = 'fixed' and y.gps_mode = 'validate' and y.client_view = 'summary'
     and y.photo_retention_days = 30);
  perform public.save_patrol_settings(snew, '{"enabled": false}');
  insert into public.patrol_points (company_id, site_id, name, code) values (co, snew, 'Punto X', 'CONTRATOPUNTO0009');
  perform public.save_patrol_settings(snew, '{"enabled": true}');
  r := pg_temp.t(r, 'K2 pantalla vieja que enciende sin método: queda en QR (lo de antes)',
     (select method from public.patrol_settings where site_id = snew) = 'qr');
  ok := false;
  begin perform public.save_patrol_settings(s, '{"method": "nfc"}'); exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'K3 NFC reservado: todavía no se puede elegir', ok);
  ok := false;
  begin perform public.save_patrol_settings(s, '{"schedule_mode": "random", "min_rounds_per_shift": 6, "min_gap_minutes": 200}');
  exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'K4 aleatorio: separación que no cabe (6 rondas en 12 h, 200 min) se rechaza', ok);
  ok := false;
  begin perform public.save_patrol_settings(s, '{"schedule_mode": "random"}'); exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'K5 aleatorio sin mínimo de rondas se rechaza', ok);
  perform pg_temp.como(sup);
  ok := false;
  begin perform public.save_patrol_settings(s, '{"client_view": "detail"}'); exception when insufficient_privilege then ok := true; end;
  r := pg_temp.t(r, 'K6 el supervisor NO cambia lo que ve el cliente', ok);
  perform public.save_patrol_settings(s, '{"every_minutes": 60}');
  r := pg_temp.t(r, 'K7 el supervisor sí cambia el horario', (select every_minutes from public.patrol_settings where site_id = s) = 60);
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s, '{"every_minutes": 30}');

  -- ===== Aleatorio con garantía: 300 semillas × 2 turnos de 12 h, 6 rondas mínimo, 60 min de separación =====
  for v_k in 1..300 loop
    v_seed := gen_random_uuid(); v_last := null; v_cnt := 0;
    t0 := '2026-12-18 06:00:00-06'::timestamptz;
    for n in 0..11 loop
      t1 := private.patrol_random_slot(v_seed, null, t0 + make_interval(mins => n * 120), 120, 20, 60, v_last);
      if t1 < t0 + make_interval(mins => n * 120) or t1 > t0 + make_interval(mins => n * 120 + 100)
         or (v_last is not null and t1 < v_last + interval '60 minutes') then
        v_bad := v_bad + 1;
      end if;
      v_last := t1;
    end loop;
  end loop;
  r := pg_temp.t(r, 'H1 aleatorio: siempre una ronda dentro de cada tramo, con su plazo, y nunca a menos de 60 min', v_bad = 0);
  r := pg_temp.t(r, 'H2 aleatorio: semillas distintas dan horas distintas (el guarda no las predice)',
     (select count(distinct private.patrol_random_slot(gen_random_uuid(), null, t0, 120, 20, 60, null)) from generate_series(1, 50)) > 10);
  r := pg_temp.t(r, 'H3 tramos desde las 06:00 de Guatemala',
     private.patrol_tramo_start('2026-12-18 09:30:00-06', 12, 6) = '2026-12-18 08:00:00-06'::timestamptz
     and private.patrol_tramo_start('2026-12-18 03:00:00-06', 12, 6) = '2026-12-18 02:00:00-06'::timestamptz);

  -- ===== H4: aviso push al abrir la ronda =====
  update public.patrol_settings set enabled_at = now() - interval '2 hours' where site_id = s;
  perform private.patrol_schedule(s);
  x := pg_temp.abierta(s);
  r := pg_temp.t(r, 'P1 al abrir la ronda sale un aviso push "Toca la ronda" al guarda',
     x.id is not null and x.notified_at is not null and exists (
       select 1 from public.push_outbox where user_id = g and kind = 'patrol' and dedupe_key = 'patrol:' || x.id
         and title like 'Toca la ronda%'));
  update public.patrol_rounds set due_at = now() - interval '6 minutes', expires_at = now() + interval '4 minutes' where id = x.id;
  perform private.patrol_tick();
  r := pg_temp.t(r, 'P2 a la mitad del plazo sale el recordatorio (una vez)',
     (select count(*) from public.push_outbox where dedupe_key = 'patrol:' || x.id || ':mitad') = 1
     and (select reminded_at from public.patrol_rounds where id = x.id) is not null);

  -- ===== H3: una sola alerta por ronda fuera del sitio (validar GPS) =====
  perform pg_temp.como(g);
  j := public.patrol_scan(gen_random_uuid(), 'CONTRATOPUNTO0001', 14.61, -90.5, now(), null, 8, false);   -- ~1,1 km
  j := public.patrol_scan(gen_random_uuid(), 'CONTRATOPUNTO0002', 14.612, -90.5, now(), null, 8, false);
  select count(*) into n from public.alerts where source = 'round' and site_id = s and title = 'Ronda escaneada fuera del sitio';
  r := pg_temp.t(r, 'F1 dos puntos fuera = UNA alerta con los dos puntos', n = 1 and exists (
     select 1 from public.alerts where source = 'round' and source_id = md5(x.id::text || '|outside')::uuid
       and detail like '2 puntos fuera%' and detail like '%Portón%' and detail like '%Bodega%'));
  r := pg_temp.t(r, 'F2 con "validar GPS" fuera no cuenta para la ronda', (j ->> 'rejected')::boolean
     and not exists (select 1 from public.patrol_scans where round_id = x.id) and (pg_temp.abierta(s)).id is not null);
  j := public.patrol_guard_state(s);
  r := pg_temp.t(r, 'F3 el guarda ve "repita" en esos puntos y la ubicación del punto viene en la ronda',
     (select bool_and((e ->> 'retry')::boolean) from jsonb_array_elements(j -> 'round' -> 'points') e)
     and (j ->> 'method') = 'qr' and (j -> 'round' -> 'points' -> 0) ? 'radius_m');
  -- R9: punto con su lugar marcado a 400 m del centro: parado en el punto cuenta.
  perform pg_temp.como(adm);
  perform public.patrol_point_locate(a, 14.6036, -90.5, 6, 30);
  perform pg_temp.como(g);
  j := public.patrol_scan(gen_random_uuid(), 'CONTRATOPUNTO0001', 14.6036, -90.5, now(), null, 8, false);
  r := pg_temp.t(r, 'F4 punto marcado lejos del centro: parado en el punto cuenta (se mide al punto)',
     not (j ->> 'outside')::boolean and (j ->> 'in_round')::boolean);
  ok := false;
  perform pg_temp.como(g);
  begin perform public.patrol_point_locate(b, 14.6, -90.5, 5, 30); exception when insufficient_privilege then ok := true; end;
  r := pg_temp.t(r, 'F5 el guarda no marca lugares', ok);
  perform pg_temp.como(adm);
  ok := false;
  begin perform public.patrol_point_locate(b, 14.6, -90.5, 80, 30); exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'F6 marcar con GPS impreciso (80 m) se rechaza', ok);

  -- ===== "Solo registrar" GPS: cuenta, guarda la ubicación, sin alerta de distancia =====
  perform public.save_patrol_settings(s, '{"gps_mode": "record"}');
  perform pg_temp.como(g);
  j := public.patrol_scan(gen_random_uuid(), 'CONTRATOPUNTO0002', 14.612, -90.5, now(), null, 8, false);
  r := pg_temp.t(r, 'G1 solo registrar: fuera igual cuenta y cierra la ronda', (j ->> 'done')::boolean
     and (select status from public.patrol_rounds where id = x.id) = 'done');
  r := pg_temp.t(r, 'G2 solo registrar: la ubicación queda guardada y no hay alerta nueva',
     exists (select 1 from public.patrol_scans where round_id = x.id and point_id = b and lat = 14.612 and outside)
     and (select count(*) from public.alerts where source = 'round' and site_id = s) = 1);

  -- ===== R10: la ronda vencida espera si el teléfono está "Sin señales" =====
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s, '{"gps_mode": "validate"}');
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, points_total)
  values (co, s, g, now() - interval '40 minutes', now() - interval '20 minutes', 2) returning * into x;
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (sil, co, s, g, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'Sitio Rondas: Guarda R', 'sin_senales');
  perform private.patrol_tick();
  select * into x from public.patrol_rounds where id = x.id;
  r := pg_temp.t(r, 'S1 con "Sin señales" abierta la ronda vencida espera (sin "Ronda no hecha")',
     x.status = 'pending' and x.held_at is not null and not exists (select 1 from public.alerts where source = 'round' and source_id = x.id));
  r := pg_temp.t(r, 'S2 se anota una vez en la alerta "Sin señales"',
     (select detail from public.alerts where id = sil) like '%en espera%');
  perform private.patrol_tick();
  r := pg_temp.t(r, 'S3 sin repetir la nota', (select length(detail) - length(replace(detail, 'en espera', ''))
     from public.alerts where id = sil) = length('en espera'));
  -- El teléfono vuelve: los escaneos guardados sin señal llegan con su hora y completan la ronda.
  perform pg_temp.como(g);
  perform public.patrol_scan(gen_random_uuid(), 'CONTRATOPUNTO0001', 14.6036, -90.5, now() - interval '30 minutes', null, 8, false);
  perform public.patrol_scan(gen_random_uuid(), 'CONTRATOPUNTO0002', 14.6, -90.5, now() - interval '28 minutes', null, 8, false);
  update public.alerts set reviewed_at = now(), review_note = 'volvió' where id = sil;
  select * into x from public.patrol_rounds where id = x.id;
  r := pg_temp.t(r, 'S4 al volver: la ronda queda hecha con los escaneos de su hora, sin alerta',
     x.status = 'done' and not exists (select 1 from public.alerts where source = 'round' and source_id = x.id));
  -- Otra que espera y al volver no tiene escaneos: sale la alerta normal y dice que esperó.
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, points_total, held_at)
  values (co, s, g, now() - interval '40 minutes', now() - interval '20 minutes', 2, now()) returning * into x;
  perform private.patrol_tick();
  r := pg_temp.t(r, 'S5 sin "Sin señales": la ronda vencida da su alerta y dice que esperó',
     exists (select 1 from public.alerts where source = 'round' and source_id = x.id and title = 'Ronda no hecha'
               and detail like '%esperó%'));

  -- ===== Método foto =====
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s2, '{"enabled": true, "method": "photo", "every_minutes": 30, "window_minutes": 10, "client_view": "summary"}');
  update public.patrol_settings set enabled_at = now() - interval '2 hours' where site_id = s2;
  -- Pasa al otro sitio: una persona, un puesto.
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), po2, 'reception', '[]'::jsonb);
  reset role;
  update public.post_handovers set created_at = now() - interval '3 hours' where actor_id = g; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
  perform private.patrol_schedule(s2);
  x := pg_temp.abierta(s2);
  perform pg_temp.como(g);
  j := public.patrol_guard_state(s2);
  r := pg_temp.t(r, 'M1 el guarda recibe método foto y la carpeta de las fotos',
     j ->> 'method' = 'photo' and j ->> 'photo_prefix' = co::text || '/' || s2::text
     and exists (select 1 from public.push_outbox where user_id = g and dedupe_key = 'patrol:' || x.id and body like '%foto en cada punto%'));
  r := pg_temp.t(r, 'M2 el guarda puede subir la foto de su sitio',
     private.can_upload_patrol_photo(co || '/' || s2 || '/' || ph || '.jpg'));
  r := pg_temp.t(r, 'M3 nadie sube a la carpeta de otro sitio o empresa',
     not private.can_upload_patrol_photo(gen_random_uuid() || '/' || s2 || '/' || ph || '.jpg'));
  ok := false;
  begin perform public.patrol_photo(ph, c, 14.6, -90.5, now(), null, 6, false); exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'M4 sin la foto subida no se registra', ok);
  insert into storage.objects (bucket_id, name) values ('patrol_photos', co || '/' || s2 || '/' || ph || '.jpg'),
                                                       ('patrol_photos', co || '/' || s2 || '/' || ph2 || '.jpg');
  j := public.patrol_photo(ph, c, 14.6, -90.5, now(), null, 6, false);
  r := pg_temp.t(r, 'M5 foto en el punto cuenta para la ronda', (j ->> 'in_round')::boolean and exists (
     select 1 from public.patrol_scans where id = ph and method = 'photo' and round_id = x.id
       and photo_path = co || '/' || s2 || '/' || ph || '.jpg'));
  r := pg_temp.t(r, 'M6 repetida (cola) no se duplica', public.patrol_photo(ph, c, 14.6, -90.5, now(), null, 6, false) ->> 'status' = 'duplicate');
  r := pg_temp.t(r, 'M7 una foto registrada ya no se puede reemplazar',
     not private.can_upload_patrol_photo(co || '/' || s2 || '/' || ph || '.jpg'));
  j := public.patrol_photo(ph2, d, 14.6, -90.5, now(), null, 6, false);
  r := pg_temp.t(r, 'M8 la segunda foto completa la ronda', (j ->> 'done')::boolean);
  perform pg_temp.como(g2);
  ok := false;
  begin perform public.patrol_photo(gen_random_uuid(), c, 14.6, -90.5, now(), null, 6, false); exception when insufficient_privilege then ok := true; end;
  r := pg_temp.t(r, 'M9 un guarda de otro sitio no registra fotos aquí', ok);

  -- ===== Cliente: resumen y detalle =====
  perform pg_temp.como(cli);
  j := public.client_patrol_day(s2);
  r := pg_temp.t(r, 'C1 resumen: cuántas se hicieron, sin detalle', (j ->> 'done')::int = 1 and j ->> 'view' = 'summary'
     and jsonb_array_length(j -> 'rounds') = 0);
  r := pg_temp.t(r, 'C2 con resumen el cliente NO ve las fotos', not private.can_view_patrol_photo(co || '/' || s2 || '/' || ph || '.jpg'));
  perform pg_temp.como(sup);
  ok := false;
  begin perform public.save_patrol_settings(s2, '{"client_view": "detail"}'); exception when insufficient_privilege then ok := true; end;
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s2, '{"client_view": "detail"}');
  perform pg_temp.como(cli);
  j := public.client_patrol_day(s2);
  r := pg_temp.t(r, 'C3 detalle: hora, punto y foto de cada ronda, sin nombre del guarda',
     ok and jsonb_array_length(j -> 'rounds') = 1 and jsonb_array_length(j -> 'rounds' -> 0 -> 'points') = 2
     and (j -> 'rounds' -> 0 -> 'points' -> 0 ->> 'photo') is not null and j::text not like '%Guarda R%');
  r := pg_temp.t(r, 'C4 con detalle el cliente ve las fotos de su sitio', private.can_view_patrol_photo(co || '/' || s2 || '/' || ph || '.jpg'));
  perform pg_temp.como(g);
  ok := false;
  begin perform public.client_patrol_day(s2); exception when insufficient_privilege then ok := true; end;
  r := pg_temp.t(r, 'C5 el guarda no usa la vista del cliente', ok);
  r := pg_temp.t(r, 'C6 el guarda no ve fotos de ronda ya registradas', not private.can_view_patrol_photo(co || '/' || s2 || '/' || ph || '.jpg'));

  -- ===== Conservación de fotos (30 días) =====
  update public.patrol_scans set created_at = now() - interval '31 days' where id = ph;
  r := pg_temp.t(r, 'D1 la foto de ronda de hace 31 días entra al lote de borrado; la de hoy no',
     exists (select 1 from public.photo_cleanup_batch(500) b where b.kind = 'patrol' and b.id = ph and b.bucket = 'patrol_photos')
     and not exists (select 1 from public.photo_cleanup_batch(500) b where b.id = ph2));
  perform public.photo_cleanup_done('{}', '{}', array[ph]);
  r := pg_temp.t(r, 'D2 al borrarla queda marcada; el escaneo y su ubicación se conservan',
     exists (select 1 from public.patrol_scans where id = ph and photo_deleted_at is not null and lat is not null));
  r := pg_temp.t(r, 'D3 la función de borrado vieja (dos listas) sigue funcionando', public.photo_cleanup_done('{}', '{}') = 0);
  r := pg_temp.t(r, 'D4 el módulo se llama "Rondas"', (select name from public.modules where key = 'rondas') = 'Rondas');

  raise exception 'INFORME rondas según contrato:%', r;
end $$;
