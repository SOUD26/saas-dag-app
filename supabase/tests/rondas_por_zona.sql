-- Prueba: rondas por zona (puesto). Caso Xelagardens: cada zona con su guarda, sus puntos QR y su horario.
-- Cubre: sitio SIN zonas idéntico a antes (no-regresión), ronda por puesto, QR de otra zona, APK viejo,
-- relevo que hereda la ronda (+10 min), rotación, puesto sin guarda, alerta con zona y responsable,
-- supervisor que cubre, quitar un puesto, pantallas viejas que no borran zonas.
-- Datos propios; se deshace sola (termina en error con el INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/turnos.sql
\ir dos_conexiones/comun/mover_los_hechos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $f$;
create function pg_temp.recibe(u uuid, p uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.le_toca(u, p);
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, 'reception', '[]'::jsonb);
end $f$;
create function pg_temp.entrega(u uuid, p uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, 'delivery', '[]'::jsonb);
end $f$;
create function pg_temp.escanea(u uuid, code text) returns jsonb language plpgsql as $f$
begin
  perform pg_temp.como(u);
  return public.patrol_scan(gen_random_uuid(), code, 14.6, -90.5, now(), null, 8, false);
end $f$;
create function pg_temp.abierta(s uuid, p uuid) returns public.patrol_rounds language sql as $f$
  select * from public.patrol_rounds where site_id = s and post_id is not distinct from p and status = 'pending' limit 1 $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  g1 uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); g3 uuid := gen_random_uuid(); g4 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s0 uuid := gen_random_uuid(); sx uuid := gen_random_uuid();
  f1 uuid := gen_random_uuid(); f2 uuid := gen_random_uuid(); f3 uuid := gen_random_uuid(); gar uuid := gen_random_uuid();
  p0 uuid := gen_random_uuid(); px uuid := gen_random_uuid(); sh uuid := gen_random_uuid();
  sz uuid := gen_random_uuid(); fz uuid := gen_random_uuid();
  uid uuid; r text := ''; j jsonb; n int; x public.patrol_rounds; y record; ok boolean; v uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (co, 'Empresa Zonas');
  insert into public.company_modules (company_id, module, enabled)
  select co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, sup, g1, g2, g3, g4] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin Z', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup Z', sup || '@prueba.invalid', null),
    (g1, co, 'guard', 'Juan', null, 'zona1'), (g2, co, 'guard', 'Ana', null, 'zona2'),
    (g3, co, 'guard', 'Luis', null, 'zona3'), (g4, co, 'guard', 'Pedro', null, 'zona4');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s, co, 'Xela Z', 14.6, -90.5, 300), (s0, co, 'Casa sin zonas', 14.6, -90.5, 300), (sx, co, 'Otro', 14.6, -90.5, 300);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup, s0, co);
  insert into public.guard_sites (guard_id, site_id, company_id)
  select g, st, co from unnest(array[g1, g2, g3, g4]) g, unnest(array[s, s0]) st;
  insert into public.site_posts (id, company_id, site_id, name, sort_order) values
    (f1, co, s, 'Fase 1', 1), (f2, co, s, 'Fase 2', 2), (f3, co, s, 'Fase 3', 3), (gar, co, s, 'Garita', 4),
    (p0, co, s0, 'Garita casa', 1), (px, co, sx, 'Otro puesto', 1);
  insert into public.patrol_points (company_id, site_id, post_id, name, code, sort_order) values
    (co, s, f1, 'Bodega F1', 'ZONAF1PUNTO000001', 1), (co, s, f1, 'Piscina F1', 'ZONAF1PUNTO000002', 2),
    (co, s, f2, 'Parque F2', 'ZONAF2PUNTO000001', 3), (co, s, f3, 'Muro F3', 'ZONAF3PUNTO000001', 4),
    (co, s, null, 'Portón general', 'ZONAGENPUNTO00001', 5),
    (co, s0, null, 'Patio', 'CASAPUNTO00000001', 1), (co, s0, p0, 'Cochera', 'CASAPUNTO00000002', 2);

  -- ===== NO-REGRESIÓN: sitio sin zonas (aunque un punto tenga puesto) =====
  perform pg_temp.recibe(g4, p0);
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s0, '{"enabled": true, "every_minutes": 30, "window_minutes": 10}');
  update public.patrol_settings set enabled_at = now() - interval '2 hours' where site_id = s0;
  update public.post_handovers set created_at = now() - interval '1 hour' where site_id = s0;
  perform private.patrol_schedule(s0);
  select count(*) into n from public.patrol_rounds where site_id = s0 and status = 'pending';
  x := pg_temp.abierta(s0, null);
  r := pg_temp.t(r, 'N1 sin zonas: una sola ronda del sitio con TODOS los puntos (como antes)',
     n = 1 and x.points_total = 2 and not x.zoned and x.post_id is null and x.guard_id = g4);
  perform pg_temp.como(g4);
  j := public.patrol_guard_state(s0);
  r := pg_temp.t(r, 'N2 sin zonas: el guarda ve los 2 puntos y las llaves de siempre',
     jsonb_array_length(j -> 'round' -> 'points') = 2 and j ? 'enabled' and j ? 'server_time' and (j -> 'round') ? 'expires_at');
  j := pg_temp.escanea(g4, 'CASAPUNTO00000001');
  j := pg_temp.escanea(g4, 'CASAPUNTO00000002');
  select * into x from public.patrol_rounds where id = x.id;
  r := pg_temp.t(r, 'N3 sin zonas: dos escaneos cierran la ronda', x.status = 'done' and (j ->> 'done')::boolean);

  -- ===== Zonas encendidas =====
  perform pg_temp.recibe(g1, f1);
  perform pg_temp.recibe(g2, f2);
  update public.post_handovers set created_at = now() - interval '1 hour' where site_id = s;
  perform pg_temp.como(adm);
  perform public.save_patrol_settings(s, '{"enabled": true, "by_zone": true, "every_minutes": 30, "window_minutes": 10}');
  perform public.save_patrol_post_settings(f2, '{"every_minutes": 60, "window_minutes": 20}');
  update public.patrol_settings set enabled_at = now() - interval '2 hours' where site_id = s;
  perform private.patrol_schedule(s);
  x := pg_temp.abierta(s, f1);
  r := pg_temp.t(r, 'Z1 Fase 1 tiene su ronda (2 puntos) a nombre de Juan', x.zoned and x.points_total = 2 and x.guard_id = g1);
  x := pg_temp.abierta(s, f2);
  r := pg_temp.t(r, 'Z2 Fase 2 tiene su ronda con su propio plazo (20 min) a nombre de Ana',
     x.points_total = 1 and x.guard_id = g2 and x.expires_at - x.due_at = interval '20 minutes');
  r := pg_temp.t(r, 'Z3 Fase 3 sin guarda: no hay ronda', pg_temp.abierta(s, f3) is null or (pg_temp.abierta(s, f3)).id is null);
  r := pg_temp.t(r, 'Z4 Garita sin puntos: no hay ronda', (pg_temp.abierta(s, gar)).id is null);
  x := pg_temp.abierta(s, null);
  r := pg_temp.t(r, 'Z5 "Todo el sitio": ronda aparte solo con el punto general', x.zoned and x.points_total = 1);

  perform pg_temp.como(g1);
  j := public.patrol_guard_state(s);
  r := pg_temp.t(r, 'Z6 Juan ve solo su zona (2 puntos, "Fase 1") y conoce los QR de otras zonas',
     jsonb_array_length(j -> 'round' -> 'points') = 2 and j -> 'round' ->> 'post_name' = 'Fase 1'
     and jsonb_array_length(j -> 'round' -> 'others') = 3);
  j := pg_temp.escanea(g1, 'ZONAF2PUNTO000001');
  r := pg_temp.t(r, 'Z7 Juan escanea un QR de Fase 2: se guarda pero NO cuenta y dice la zona',
     j ->> 'other_zone' = 'Fase 2' and not (j ->> 'in_round')::boolean
     and exists (select 1 from public.patrol_scans where guard_id = g1 and round_id is null));
  -- APK viejo: llama patrol_scan con 6 argumentos.
  perform pg_temp.como(g1);
  j := public.patrol_scan(gen_random_uuid(), 'ZONAF1PUNTO000001', 14.6, -90.5, now(), null);
  r := pg_temp.t(r, 'Z8 APK viejo (6 argumentos) escanea su zona y cuenta', (j ->> 'in_round')::boolean and (j ->> 'scanned')::int = 1);

  -- ===== Relevo: Luis recibe Fase 1 con 3 min de plazo: hereda la ronda y se alarga a 10 min =====
  update public.patrol_rounds set due_at = now() - interval '7 minutes', expires_at = now() + interval '3 minutes'
   where id = (pg_temp.abierta(s, f1)).id;
  perform pg_temp.entrega(g1, f1);
  perform pg_temp.recibe(g3, f1);
  x := pg_temp.abierta(s, f1);
  r := pg_temp.t(r, 'R1 relevo: la ronda abierta sigue (no se reinicia) y queda a nombre de Luis',
     x.id is not null and x.guard_id = g3);
  r := pg_temp.t(r, 'R2 relevo con poco plazo: se alarga a 10 min, una sola vez',
     x.extended_min = 10 and x.expires_at >= now() + interval '9 minutes');
  r := pg_temp.t(r, 'R3 lo que escaneó Juan sigue a nombre de Juan',
     exists (select 1 from public.patrol_scans where round_id = x.id and guard_id = g1));
  perform pg_temp.como(g3);
  j := public.patrol_guard_state(s);
  r := pg_temp.t(r, 'R4 Luis ve la ronda heredada con el punto de Juan ya hecho',
     j -> 'round' ->> 'id' = x.id::text
     and (select count(*) from jsonb_array_elements(j -> 'round' -> 'points') e where (e ->> 'done')::boolean) = 1);
  j := pg_temp.escanea(g3, 'ZONAF1PUNTO000002');
  select * into x from public.patrol_rounds where id = x.id;
  r := pg_temp.t(r, 'R5 Luis termina el punto que faltaba: ronda hecha', x.status = 'done' and (j ->> 'done')::boolean);

  -- ===== Vence con relevo: la alerta va a quien tiene el puesto y dice quién escaneó =====
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s, f1, true, g3, now() - interval '40 minutes', now() - interval '20 minutes', 2) returning * into x;
  insert into public.patrol_scans (id, company_id, site_id, round_id, point_id, guard_id, scanned_at)
  select gen_random_uuid(), co, s, x.id, id, g1, now() - interval '35 minutes' from public.patrol_points where code = 'ZONAF1PUNTO000001';
  update public.post_handovers set created_at = now() - interval '30 minutes' where post_id = f1 and actor_id = g3 and kind = 'reception';
  perform private.patrol_tick();
  select * into y from public.alerts where source = 'round' and source_id = x.id;
  r := pg_temp.t(r, 'V1 alerta "Ronda incompleta · Fase 1" a quien tenía el puesto al vencer (Luis)',
     y.title = 'Ronda incompleta · Fase 1' and y.guard_id = g3);
  r := pg_temp.t(r, 'V2 la alerta dice quién escaneó y el relevo (nadie carga la culpa de otro)',
     y.detail like '%escanearon: Juan 1%' and y.detail like '%relevo: Luis recibió%' and y.detail like '%faltan: Piscina F1%');
  -- Dos seguidas en la misma zona: roja con la zona.
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s, f1, true, g3, now() - interval '19 minutes', now() - interval '9 minutes', 2) returning * into x;
  update public.patrol_rounds set status = 'cancelled' where site_id = s and post_id = f1 and status = 'pending' and id <> x.id;
  perform private.patrol_tick();
  -- Desde 2026-12-18 (caso único por guarda y sitio): la segunda se suma al MISMO caso y lo sube a rojo.
  r := pg_temp.t(r, 'V3 dos seguidas sin hacer en la misma zona: el mismo caso pasa a rojo con la zona',
     exists (select 1 from public.alerts where id = y.id and severity = 'red' and title = 'Rondas seguidas sin hacer (2) · Fase 1')
     and (select alert_id from public.patrol_rounds where id = x.id) = y.id
     and not exists (select 1 from public.alerts where source = 'round' and source_id = md5(x.id::text || '|red')::uuid));

  -- ===== Rotación: Ana pasa de Fase 2 a Fase 3; hereda la ronda de Fase 3, no se lleva la de Fase 2 =====
  update public.patrol_rounds set status = 'cancelled' where site_id = s and status = 'pending';
  set local session_replication_role = replica;
  update public.shifts set cancelled = true where guard_id = g2;
  set local session_replication_role = origin;
  insert into public.shifts (id, company_id, site_id, guard_id, post_id, starts_at, ends_at)
  values (v, co, s, g2, f2, now() - interval '3 hours', now() + interval '5 hours');
  perform private.shift_apply(v, 'arrival', 'app', now() - interval '170 minutes', g2);
  perform pg_temp.sigue_en(g2, f3, '0');  -- lo cambia quien manda
  perform pg_temp.como(g2);
  j := public.rotate_post(gen_random_uuid(), f2, '[]'::jsonb, f3, '[]'::jsonb);
  r := pg_temp.t(r, 'T0 Ana cambia de puesto (Fase 2 → Fase 3)', (j ->> 'delivered')::boolean);
  update public.post_handovers set created_at = now() - interval '40 minutes' - case when kind = 'delivery' then interval '1 second' else interval '0' end
   where site_id = s and actor_id = g2 and rotation;
  perform private.patrol_schedule(s);
  x := pg_temp.abierta(s, f3);
  r := pg_temp.t(r, 'T1 rotación: Ana queda a cargo de la ronda de Fase 3', x.id is not null and x.guard_id = g2);
  r := pg_temp.t(r, 'T2 Fase 2 sin nadie: no se crea ronda', (pg_temp.abierta(s, f2)).id is null);
  perform pg_temp.como(g2);
  j := public.patrol_guard_state(s);
  r := pg_temp.t(r, 'T3 Ana ve la ronda de Fase 3', j -> 'round' ->> 'post_name' = 'Fase 3');

  -- ===== Puesto que queda sin guarda: se cancela sin alerta de ronda (tras 15 min sin relevo) =====
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s, f2, true, g2, now() - interval '5 minutes', now() + interval '5 minutes', 1) returning * into x;
  perform private.patrol_tick();
  select * into x from public.patrol_rounds where id = x.id;
  r := pg_temp.t(r, 'S1 puesto sin guarda hace más de 15 min: ronda cancelada sin alerta de ronda',
     x.status = 'cancelled' and not exists (select 1 from public.alerts where source = 'round' and source_id = x.id));
  -- Hueco corto entre entrega y recibo: NO se cancela.
  perform pg_temp.recibe(g4, f2);
  update public.patrol_rounds set status = 'cancelled' where site_id = s and post_id = f2 and status = 'pending';
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s, f2, true, g4, now() - interval '5 minutes', now() + interval '5 minutes', 1) returning * into x;
  perform pg_temp.entrega(g4, f2);
  perform private.patrol_tick();
  select * into x from public.patrol_rounds where id = x.id;
  r := pg_temp.t(r, 'S2 hueco de relevo (entrega hace minutos): la ronda sigue abierta', x.status = 'pending');

  -- ===== Supervisor que cubre Fase 2 hace la ronda con su usuario =====
  update public.post_handovers set created_at = now() - interval '1 hour' + case when kind = 'delivery' then interval '1 second' else interval '0' end where post_id = f2;
  set local session_replication_role = replica;
  update public.shifts set cancelled = true where site_id = s and guard_id in (g2, g4);  -- Fase 2 queda con un solo turno, el que se cubre
  set local session_replication_role = origin;
  insert into public.shifts (id, company_id, site_id, guard_id, post_id, starts_at, ends_at)
  values (sh, co, s, g4, f2, now() - interval '1 hour', now() + interval '6 hours');
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, covered_by,
                                   covered_by_name, cover_from, cover_kind, needs_arrival)
  values (co, s, sh, g4, 'covered', 'app', now() - interval '10 minutes', sup, 'Sup Z', now() - interval '10 minutes', 'supervisor', true)
  returning id into v;
  perform pg_temp.como(sup);
  ok := private.patrol_can_scan(s);
  r := pg_temp.t(r, 'C0 supervisor que dijo "cubro" pero NO ha llegado con GPS: todavía no escanea', not ok);
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, ref_id)
  values (co, s, sh, g4, 'cover_arrived', 'app', now() - interval '5 minutes', v);
  perform private.patrol_tick();
  perform pg_temp.como(sup);
  ok := private.patrol_can_scan(s);
  j := public.patrol_guard_state(s);
  r := pg_temp.t(r, 'C1 el supervisor que cubre ve la ronda de Fase 2', ok and j -> 'round' ->> 'post_name' = 'Fase 2');
  j := public.patrol_scan(gen_random_uuid(), 'ZONAF2PUNTO000001', 14.6, -90.5, now(), null, 8, false);
  select * into x from public.patrol_rounds where id = x.id;
  r := pg_temp.t(r, 'C2 su escaneo cuenta y cierra la ronda; la ronda quedó a su nombre',
     (j ->> 'done')::boolean and x.status = 'done' and x.guard_id = sup);
  perform pg_temp.como(sup);
  ok := false;
  begin perform public.patrol_guard_state(s0); exception when insufficient_privilege then ok := true; end;
  r := pg_temp.t(r, 'C3 un supervisor que NO cubre no escanea en otro sitio', ok);

  -- ===== Quitar un puesto =====
  ok := false;
  begin update public.site_posts set active = false where id = f3;
  exception when sqlstate '22023' then ok := sqlerrm like '%Fase 3%tiene un turno abierto%'; end;
  r := pg_temp.t(r, 'Q1 no se puede quitar un puesto con guarda en turno', ok and (select active from public.site_posts where id = f3));
  update public.site_posts set active = false where id = gar;
  insert into public.patrol_points (company_id, site_id, post_id, name, code) values (co, s, f2, 'Extra F2', 'ZONAF2PUNTO000002');
  update public.post_handovers set created_at = now() - interval '20 days' where post_id = f2;
  delete from public.shift_events where shift_id = sh;
  update public.shifts set cancelled = true where id = sh; -- un puesto con turnos por venir no se quita
  update public.site_posts set active = false where id = f2;
  r := pg_temp.t(r, 'Q2 puesto vacío se quita; sus puntos QR pasan a "Todo el sitio" (no se borran)',
     not exists (select 1 from public.patrol_points where post_id = f2)
     and (select count(*) from public.patrol_points where site_id = s and code like 'ZONAF2%' and post_id is null) = 2);

  -- ===== Pantallas =====
  perform pg_temp.como(adm);
  perform public.save_patrol_points(s, (select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by sort_order)
                                          from public.patrol_points where site_id = s));
  r := pg_temp.t(r, 'P1 pantalla vieja (sin post_id) no borra las zonas',
     (select post_id from public.patrol_points where code = 'ZONAF1PUNTO000001') = f1);
  ok := false;
  begin
    perform public.save_patrol_points(s, jsonb_build_array(jsonb_build_object('name', 'Ajeno', 'post_id', px)));
  exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'P2 no se puede asignar un puesto de otro sitio', ok);
  j := public.patrol_status(s);
  r := pg_temp.t(r, 'P3 resumen: por zona, con zonas y puntos generales',
     (j ->> 'by_zone')::boolean and jsonb_array_length(j -> 'zones') = 2 and (j ->> 'general_points')::int = 3);
  perform pg_temp.como(g1);
  ok := false;
  begin perform public.save_patrol_post_settings(f1, '{"every_minutes": 60}'); exception when insufficient_privilege then ok := true; end;
  r := pg_temp.t(r, 'P4 el guarda no configura zonas', ok);
  perform pg_temp.como(adm);
  ok := false;
  begin perform public.save_patrol_post_settings(f1, '{"every_minutes": 20}'); exception when sqlstate '22023' then ok := true; end;
  r := pg_temp.t(r, 'P5 horario de zona inválido se rechaza', ok);

  -- ===== Apagar zonas: cancela abiertas; vuelve a una sola ronda del sitio =====
  perform private.patrol_schedule(s);
  perform public.save_patrol_settings(s, '{"by_zone": false}');
  r := pg_temp.t(r, 'A1 apagar zonas cancela las rondas abiertas', not exists (
     select 1 from public.patrol_rounds where site_id = s and status = 'pending'));
  r := pg_temp.t(r, 'A2 queda en la bitácora de auditoría', exists (
     select 1 from public.audit_log where company_id = co and action = 'patrol_zone_saved'));

  -- ===== C5 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md: todo sin señal, y entra junto =====
  -- Pedro recibió hace 40 min, tocó sus puntos, entregó hace 20 y ahora entra todo. Ya no tiene el puesto: cuenta por la hora en que lo tuvo.
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (sz, co, 'Sin señal', 14.6, -90.5, 300);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g4, sz, co);
  insert into public.site_posts (id, company_id, site_id, name) values (fz, co, sz, 'Fase Z');
  insert into public.patrol_points (company_id, site_id, post_id, name, code, sort_order, created_at)
  select co, sz, fz, 'Z' || q.i, 'ZONAFZPUNTO00000' || q.i, q.i, now() - interval '1 day' from generate_series(1, 3) q(i);
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone) values (sz, co, true, now() - interval '1 hour', 720, 60, true);
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, due_at, expires_at, points_total)
  values (co, sz, fz, true, now() - interval '50 minutes', now() + interval '10 minutes', 3) returning * into x;
  perform pg_temp.le_toca(g4, fz);
  perform pg_temp.como(g4);
  perform public.record_handover(gen_random_uuid(), fz, 'reception', '[]'::jsonb, p_happened_at => now() - interval '40 minutes', p_clock => '{"age_s": 2400}');
  perform public.record_handover(gen_random_uuid(), fz, 'delivery', '[]'::jsonb, p_happened_at => now() - interval '20 minutes', p_clock => '{"age_s": 1200}');
  j := public.patrol_scan(gen_random_uuid(), 'ZONAFZPUNTO000001', 14.6, -90.5, now() - interval '30 minutes', null, 8, false);
  r := pg_temp.t(r, 'C5 el punto que tocó mientras lo tenía cuenta, aunque su recepción haya entrado después', (j ->> 'in_round')::boolean and j ->> 'other_zone' is null);
  j := public.patrol_scan(gen_random_uuid(), 'ZONAFZPUNTO000002', 14.6, -90.5, now() - interval '44 minutes', null, 8, false);
  r := pg_temp.t(r, 'C5 cuatro minutos antes de recibir también: hay cinco de margen', (j ->> 'in_round')::boolean);
  j := public.patrol_scan(gen_random_uuid(), 'ZONAFZPUNTO000003', 14.6, -90.5, now() - interval '46 minutes', null, 8, false);
  r := pg_temp.t(r, 'C5 seis minutos antes, no', not (j ->> 'in_round')::boolean and j ->> 'other_zone' = 'Fase Z');
  j := public.patrol_scan(gen_random_uuid(), 'ZONAFZPUNTO000003', 14.6, -90.5, now() - interval '15 minutes', null, 8, false);
  r := pg_temp.t(r, 'C5 y después de entregar, tampoco', not (j ->> 'in_round')::boolean and j ->> 'other_zone' = 'Fase Z');

  raise exception 'INFORME rondas por zona:%', r;
end $$;
