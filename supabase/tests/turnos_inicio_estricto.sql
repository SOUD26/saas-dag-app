-- Pruebas: Turnos A3 (candado sin excepción), A9 (inicio con GPS dentro / selfie), A4 (puesto sin entrega) y guarda de
-- emergencia (asignación temporal). Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/turnos.sql
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir replica/con_telefono.sql
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;

do $$
declare
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_super uuid; g1 uuid; g2 uuid; g3 uuid; g4 uuid; gc uuid;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid();
  ph uuid; post1 uuid; post2 uuid; h record; r text := ''; v_id uuid; v_cid uuid; v_path text; al record; sh uuid; n int; ev uuid;
  rec1 uuid; j jsonb;
begin
  insert into public.companies (id, name, phones_required) values (c1, 'Empresa Turnos Estricta', true), (c2, 'Empresa Turnos Suelta', true);
  u_admin := pg_temp.mk('company_admin', c1, 'Admin Estricta');
  u_sup := pg_temp.mk('supervisor', c1, 'Supervisor Estricta');
  u_super := pg_temp.mk('super_admin', null, 'Super Turnos');
  g1 := pg_temp.mk('guard', c1, 'Guarda Uno', 'gturno1');
  g2 := pg_temp.mk('guard', c1, 'Guarda Dos', 'gturno2');
  g3 := pg_temp.mk('guard', c1, 'Guarda Tres', 'gturno3');
  g4 := pg_temp.mk('guard', c2, 'Guarda Suelta', 'gturno4');
  gc := pg_temp.mk('guard', c1, 'Guarda Emergencia', 'gturnoe');
  insert into public.sites (id, company_id, name, lat, lng, radius_m, status) values
    (s1, c1, 'Sitio Estricto', 14.6, -90.5, 100, 'approved'), (s2, c2, 'Sitio Suelto', 14.6, -90.5, 100, 'approved');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s1, c1);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g1, s1, c1), (g2, s1, c1), (g3, s1, c1), (g4, s2, c2);
  select id into post1 from public.site_posts where site_id = s1 limit 1;
  if post1 is null then insert into public.site_posts (company_id, site_id, name, shift_hours) values (c1, s1, 'Garita', 8) returning id into post1; end if;
  select id into post2 from public.site_posts where site_id = s2 limit 1;
  if post2 is null then insert into public.site_posts (company_id, site_id, name, shift_hours) values (c2, s2, 'Garita', 8) returning id into post2; end if;
  insert into public.company_phones (company_id, phone_key, status, label) values (c1, k1, 'approved', 'Teléfono Garita');

  -- Interruptores: apagados por defecto; solo el súper admin los cambia.
  -- Desde 2026-12-19 la empresa nueva nace con fin de turno estricto encendido e inicio estricto apagado (trg_company_birth_rules).
  r := pg_temp.t(r, 'R1 al nacer: inicio estricto apagado, fin de turno estricto encendido', not private.shift_rule(c1, 'strict_start') and private.shift_rule(c1, 'strict_end'));
  perform pg_temp.as_user(u_admin);
  r := pg_temp.t(r, 'R2 el administrador no los cambia', pg_temp.fails(format('select public.set_company_shift_rules(%L, true, true)', c1), '42501'));
  reset role;
  perform pg_temp.as_user(u_super);
  perform public.set_company_shift_rules(c1, true, true, 'prueba');
  reset role;
  r := pg_temp.t(r, 'R3 el súper admin los enciende y queda en bitácora',
    private.shift_rule(c1, 'strict_start') and private.shift_rule(c1, 'strict_end')
    and exists (select 1 from public.audit_log where company_id = c1 and action = 'shift_rules'));

  perform pg_temp.le_toca(g1, post1);
  -- A3: candado sin excepción de atraso. A9: perímetro.
  perform pg_temp.le_toca(g1, post1);
  perform pg_temp.as_user(g1);
  r := pg_temp.t(r, 'A3a teléfono NO registrado y registro atrasado 40 min: rechazado (22023)',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now() - interval '40 minutes', %L)$q$,
      gen_random_uuid(), s1, k2), '22023'));
  r := pg_temp.t(r, 'A3b sin llave de teléfono (APK viejo) y atrasado: rechazado',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now() - interval '40 minutes')$q$,
      gen_random_uuid(), s1), '22023'));
  r := pg_temp.t(r, 'A9a teléfono registrado pero FUERA del perímetro (~1,1 km): rechazado (22023)',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, 14.61, -90.5, 'x', null, now(), %L)$q$,
      gen_random_uuid(), s1, k1), '22023'));
  r := pg_temp.t(r, 'A9b sin GPS y sin selfie: rechazado (22023), ni por SQL',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, null, null, 'x', null, now(), %L)$q$,
      gen_random_uuid(), s1, k1), '22023'));
  v_cid := gen_random_uuid();
  r := pg_temp.t(r, 'A9c sin GPS con una selfie que no es de este inicio: rechazado',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, null, null, 'x', %L, now(), %L)$q$,
      v_cid, s1, c1::text || '/' || s1::text || '/otra.jpg', k1), '22023'));
  r := pg_temp.t(r, 'A9a2 a ~120 m con precisión de 5 m: fuera, rechazado',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, 14.60108, -90.5, 'x', null, now(), %L, 5)$q$,
      gen_random_uuid(), s1, k1), '22023'));
  r := pg_temp.t(r, 'A9a3 a ~120 m pero el GPS dice ±50 m: distancia menos precisión cae dentro del radio, se acepta',
    (select r_id from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, 14.60108, -90.5, 'x', null, now(), k1, 50)) is not null);
  r := pg_temp.t(r, 'A9a4 precisión peor que 100 m sin selfie: cuenta como sin GPS y se rechaza',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now(), %L, 150)$q$,
      gen_random_uuid(), s1, k1), '22023'));
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now() - interval '3 minutes', k1);
  r := pg_temp.t(r, 'A9d registrado y dentro del perímetro: inicia', h.r_id is not null and h.r_within);
  reset role;
  r := pg_temp.t(r, 'A9e un inicio normal no queda "sin ubicación"', (select location_state from public.shift_verifications where id = h.r_id) is null);

  -- A9: sin GPS con selfie (guarda 2).
  v_cid := gen_random_uuid();
  v_path := c1::text || '/' || s1::text || '/' || v_cid::text || '.jpg';
  perform pg_temp.le_toca(g2, post1);
  perform pg_temp.as_user(g2);
  select * into h from public.record_verification(v_cid, s1, null, 'shift_start', 'password_fallback', null, null, null, null, 'x', v_path, now(), k1);
  reset role;
  v_id := h.r_id;
  select * into al from public.alerts where source = 'verification' and source_id = v_id;
  r := pg_temp.t(r, 'A9f sin GPS + selfie: inicia "sin ubicación" y avisa (alerta naranja con la selfie)',
    (select location_state from public.shift_verifications where id = v_id) = 'pending' and al.severity = 'orange' and al.photo_path = v_path);
  perform pg_temp.le_toca(g2, post1);
  perform pg_temp.as_user(g2);
  r := pg_temp.t(r, 'A9g el mismo registro repetido por la cola no duplica',
    (select r_id from public.record_verification(v_cid, s1, null, 'shift_start', 'password_fallback', null, null, null, null, 'x', v_path, now(), k1)) = v_id);
  reset role;
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'A9h sin ningún latido todavía: sigue pendiente', (select location_state from public.shift_verifications where id = v_id) = 'pending');
  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m)
  values (gen_random_uuid(), g2, c1, s1, now() + interval '1 minute', true, 20);
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'A9i primer latido dentro del perímetro: se confirma solo y cierra el aviso',
    (select location_state from public.shift_verifications where id = v_id) = 'confirmed'
    and (select reviewed_at is not null from public.alerts where source = 'verification' and source_id = v_id));

  -- A9: precisión peor que 100 m + selfie = "sin ubicación" (se guarda sin coordenadas).
  v_cid := gen_random_uuid(); v_path := c1::text || '/' || s1::text || '/' || v_cid::text || '.jpg';
  perform pg_temp.as_user(g4);
  reset role;
  update public.guard_sites set active = true where guard_id = g3;
  perform pg_temp.le_toca(g3, post1);
  perform pg_temp.as_user(g3);
  select * into h from public.record_verification(v_cid, s1, null, 'shift_start', 'password_fallback', null, null, 14.9, -90.9, 'x', v_path, now(), k1, 400);
  reset role;
  r := pg_temp.t(r, 'A9l precisión de 400 m + selfie: queda "sin ubicación" sin coordenadas malas',
    (select location_state from public.shift_verifications where id = h.r_id) = 'pending'
    and (select lat from public.shift_verifications where id = h.r_id) is null);
  delete from public.shift_verifications where id = h.r_id;

  -- A9: primer latido FUERA = roja.
  v_cid := gen_random_uuid(); v_path := c1::text || '/' || s1::text || '/' || v_cid::text || '.jpg';
  perform pg_temp.le_toca(g3, post1);
  perform pg_temp.as_user(g3);
  select * into h from public.record_verification(v_cid, s1, null, 'shift_start', 'password_fallback', null, null, null, null, 'x', v_path, now(), k1);
  reset role;
  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m)
  values (gen_random_uuid(), g3, c1, s1, now() + interval '1 minute', false, 900);
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'A9j primer latido fuera: queda "outside" y nace una alerta ROJA',
    (select location_state from public.shift_verifications where id = h.r_id) = 'outside'
    and exists (select 1 from public.alerts where source = 'verification' and guard_id = g3 and severity = 'red' and title like '%fuera del perímetro%'));

  -- A9: 10 minutos sin ubicación = roja.
  update public.shift_verifications set location_state = null where guard_id = g1;
  v_cid := gen_random_uuid(); v_path := c1::text || '/' || s1::text || '/' || v_cid::text || '.jpg';
  perform pg_temp.le_toca(g1, post1);
  perform pg_temp.as_user(g1);
  select * into h from public.record_verification(v_cid, s1, null, 'shift_start', 'password_fallback', null, null, null, null, 'x', v_path, now() - interval '11 minutes', k1);
  reset role;
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'A9k 11 min sin ninguna ubicación: pasa a roja',
    (select location_state from public.shift_verifications where id = h.r_id) = 'timeout'
    and exists (select 1 from public.alerts where source = 'verification' and guard_id = g1 and severity = 'red' and title like '%sin ubicación (10 min)%'));

  -- Recibir el puesto con el candado (A3): sin llave, aun con interruptor de empresa y llegada atrasada.
  perform pg_temp.le_toca(g4, post2);
  perform pg_temp.as_user(g4);
  r := pg_temp.t(r, 'A3z (apagado) recibir sin haber iniciado turno sigue permitido como hoy',
    (select r_id from public.record_handover(gen_random_uuid(), post2, 'reception', '[]'::jsonb)) is not null);
  reset role;
  perform pg_temp.le_toca(g3, post1);
  perform pg_temp.as_user(g3);
  r := pg_temp.t(r, 'A3c recibir puesto sin llave de teléfono: rechazado (22023)',
    pg_temp.fails(format($q$select * from public.record_handover(%L, %L, 'reception', '[]'::jsonb)$q$, gen_random_uuid(), post1), '22023'));
  r := pg_temp.t(r, 'A3d recibir puesto con teléfono NO registrado y atrasado: rechazado (22023)',
    pg_temp.fails(format($q$select * from public.record_handover(%L, %L, 'reception', '[]'::jsonb, null, null, null, false, null, null, now() - interval '40 minutes', %L)$q$,
      gen_random_uuid(), post1, k2), '22023'));
  r := pg_temp.t(r, 'A3f guarda 3 inició FUERA del perímetro (no aceptado): no puede recibir el puesto (22023)',
    pg_temp.fails(format($q$select * from public.record_handover(%L, %L, 'reception', '[]'::jsonb, null, null, null, false, null, null, now(), %L)$q$,
      gen_random_uuid(), post1, k1), '22023'));
  reset role;
  perform pg_temp.le_toca(g2, post1);
  perform pg_temp.as_user(g2);
  select * into h from public.record_handover(gen_random_uuid(), post1, 'reception', '[]'::jsonb, null, null, null, false, null, null, now(), k1);
  r := pg_temp.t(r, 'A3e inició turno aceptado + teléfono registrado: recibe el puesto', h.r_id is not null);
  reset role;

  -- Título claro cuando el rechazo es por el teléfono; otros rechazos conservan "No se guardó:".
  perform pg_temp.as_user(g1);
  v_cid := gen_random_uuid();
  perform public.report_rejected_op(v_cid, s1, 'verification', 'Recepción · Garita principal', 'teléfono no registrado', now());
  perform public.report_rejected_op(gen_random_uuid(), s1, 'verification', 'Inicio de turno', 'fuera del perímetro', now());
  reset role;
  r := pg_temp.t(r, 'T1 rechazo por teléfono: el título lo dice ("Teléfono no registrado: …")',
    (select title from public.alerts where source = 'other' and source_id = v_cid) = 'Teléfono no registrado: Recepción · Garita principal de Guarda Uno');
  r := pg_temp.t(r, 'T2 otro rechazo sigue como "No se guardó: …"',
    exists (select 1 from public.alerts where source = 'other' and guard_id = g1 and title like 'No se guardó: Inicio de turno%'));
  perform pg_temp.as_user(u_admin);
  j := public.phone_grant_info((select id from public.alerts where source = 'other' and source_id = v_cid));
  reset role;
  r := pg_temp.t(r, 'T3 el administrador aún puede aprobar el teléfono desde esa alerta', (j ->> 'applies') = 'true');

  -- Interruptor APAGADO (empresa suelta): todo como hoy.
  perform pg_temp.le_toca(g4, post2);
  perform pg_temp.as_user(g4);
  select * into h from public.record_verification(gen_random_uuid(), s2, null, 'shift_start', 'password_fallback', null, null, 14.61, -90.5, 'x', null, now() - interval '40 minutes', k2);
  r := pg_temp.t(r, 'A0 apagado: teléfono no registrado, atrasado y lejos: se acepta como siempre (sin cambios)', h.r_id is not null);
  reset role;

  -- Guarda de emergencia.
  perform pg_temp.as_user(gc);
  r := pg_temp.t(r, 'E1 guarda sin asignar al sitio: NO inicia (42501)',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now(), %L)$q$,
      gen_random_uuid(), s1, k1), '42501'));
  reset role;
  set local session_replication_role = replica;
  update public.shifts set cancelled = true where site_id = s1;  -- los de arriba ya se midieron: queda solo el que se va a cubrir
  set local session_replication_role = origin;
  sh := gen_random_uuid();
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh, c1, s1, g3, now() - interval '30 minutes', now() + interval '6 hours');
  -- Se manda a cubrir desde la alerta (contrato de turnos, R17).
  insert into public.alerts (company_id, site_id, guard_id, source, severity, title, detail, kind)
  values (c1, s1, g3, 'late_start', 'orange', 'El guarda no ha iniciado su turno', 'Prueba', 'no_inicio_turno');
  perform pg_temp.as_user(u_sup);
  perform public.shift_cover(sh, gc, null, 'Se enfermó el guarda del turno');
  reset role;
  r := pg_temp.t(r, 'E2 el supervisor lo manda a cubrir: queda asignado al sitio solo por ese turno',
    exists (select 1 from public.guard_sites where guard_id = gc and site_id = s1 and active and temp)
    and (select valid_until from public.guard_temp_assignments where guard_id = gc and site_id = s1) > now() + interval '6 hours');
  r := pg_temp.t(r, 'E3 queda registrado quién lo mandó y a qué hora',
    (select assigned_by from public.guard_temp_assignments where guard_id = gc and site_id = s1) = u_sup
    and (select assigned_by_name from public.guard_temp_assignments where guard_id = gc and site_id = s1) = 'Supervisor Estricta'
    and (select assigned_at from public.guard_temp_assignments where guard_id = gc and site_id = s1) > now() - interval '1 minute');
  update public.shift_events set happened_at = now() where covered_by = gc;  -- en una sola transacción, el envío quedaba después del toque
  perform pg_temp.as_user(gc);
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now(), k1);
  r := pg_temp.t(r, 'E4 ya asignado, con el teléfono del sitio y dentro del perímetro: inicia', h.r_id is not null);
  r := pg_temp.t(r, 'E5 lejos del perímetro no inicia aunque esté asignado',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, 14.61, -90.5, 'x', null, now(), %L)$q$,
      gen_random_uuid(), s1, k1), '22023'));
  reset role;
  -- Vence: terminado el turno (+2 h) y sin el puesto en la mano.
  alter table public.guard_temp_assignments disable trigger trg_guard_temp_assignments_fixed;
  update public.guard_temp_assignments set valid_until = now() - interval '1 minute' where guard_id = gc;
  alter table public.guard_temp_assignments enable trigger trg_guard_temp_assignments_fixed;
  perform private.temp_assign_tick();
  r := pg_temp.t(r, 'E6 vencida: el guarda deja de estar asignado y el historial queda',
    not exists (select 1 from public.guard_sites where guard_id = gc and site_id = s1 and active)
    and (select ended_at is not null from public.guard_temp_assignments where guard_id = gc and site_id = s1));
  r := pg_temp.t(r, 'E7 el historial de asignaciones no se borra',
    pg_temp.fails(format('delete from public.guard_temp_assignments where guard_id = %L', gc), '42501'));
  -- Una asignación fija hecha por el administrador no se deshace sola.
  update public.guard_sites set active = true where guard_id = g2 and site_id = s1;
  r := pg_temp.t(r, 'E8 con el interruptor apagado el cubrir no asigna nada',
    (select count(*) from public.guard_temp_assignments a where a.company_id = c2) = 0);

  -- A4: puesto sin entrega. g1 recibió hace 9 h; su turno terminó hace 20 min.
  delete from public.post_handovers where site_id = s1;
  update public.shifts set cancelled = true where site_id = s1;
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (gen_random_uuid(), c1, s1, g1, now() - interval '9 hours', now() - interval '20 minutes');
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), c1, s1, post1, 'reception', g1, now() - interval '9 hours') returning id into rec1;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m) values (g1, c1, s1, now(), now(), 14.6, -90.5, true, 0) on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null;
  perform private.shift_end_tick();
  r := pg_temp.t(r, 'F1 20 min después del fin sin entrega: UN aviso amarillo al supervisor',
    (select count(*) from public.alerts where source = 'relief' and guard_id = g1 and title = 'No entregó el puesto' and severity = 'yellow') = 1);
  perform private.shift_end_tick();
  r := pg_temp.t(r, 'F2 repetir el reloj no duplica', (select count(*) from public.alerts where source = 'relief' and guard_id = g1 and title = 'No entregó el puesto') = 1);
  r := pg_temp.t(r, 'F3 todavía en el perímetro y reportando: no hay roja',
    not exists (select 1 from public.alerts where source = 'relief' and guard_id = g1 and title = 'Puesto sin guarda'));
  r := pg_temp.t(r, 'F3b el aviso amarillo es del tipo "puesto_no_entregado"',
    (select private.alert_kind(a) from public.alerts a where a.source = 'relief' and a.guard_id = g1 limit 1) = 'puesto_no_entregado');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, outside_since, distance_m)
  values (g1, c1, s1, now(), now(), 14.7, -90.5, false, now() - interval '6 minutes', 900)
  on conflict (guard_id) do update set outside_since = excluded.outside_since, last_beat_at = excluded.last_beat_at, inside_site = false;
  perform private.shift_end_tick();
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, outside_since, distance_m)
  values (g1, c1, s1, now(), now(), 14.7, -90.5, false, now() - interval '6 minutes', 900)
  on conflict (guard_id) do update set outside_since = excluded.outside_since, last_beat_at = excluded.last_beat_at, inside_site = false;
  perform private.shift_end_tick();
  r := pg_temp.t(r, 'F4 salió del perímetro hace 6 min: el MISMO caso sube a roja "Puesto sin guarda" (no se duplica)',
    (select count(*) from public.alerts where source = 'relief' and guard_id = g1 and reviewed_at is null) = 1
    and (select severity || title from public.alerts where source = 'relief' and guard_id = g1) = 'redPuesto sin guarda');
  perform private.shift_end_tick();
  r := pg_temp.t(r, 'F5 repetir no duplica', (select count(*) from public.alerts where source = 'relief' and guard_id = g1) = 1);
  r := pg_temp.t(r, 'F6 ese caso se reconoce como "sitio_sin_guarda": no queda ningún guarda en el sitio',
    (select private.alert_kind(a) from public.alerts a where a.source = 'relief' and a.guard_id = g1) = 'sitio_sin_guarda');
  -- Entregar un puesto que ya estaba solo no lo llena (R19): la roja sigue.
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), c1, s1, post1, 'delivery', g1, now());
  r := pg_temp.t(r, 'F7 entregar un puesto que ya estaba solo no cierra la roja',
    (select private.relief_case_open(a) and a.severity = 'red' from public.alerts a where a.source = 'relief' and a.guard_id = g1));

  -- Relevo que llega cierra el aviso: otro guarda (g2) recibió hace 8 h, su turno terminó hace 30 min, no entregó.
  delete from public.post_handovers where site_id = s1;
  update public.shifts set cancelled = true where site_id = s1;
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (gen_random_uuid(), c1, s1, g2, now() - interval '9 hours', now() - interval '30 minutes');
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), c1, s1, post1, 'reception', g2, now() - interval '8 hours') returning id into rec1;
  perform private.shift_end_tick();
  r := pg_temp.t(r, 'F8 nueva recepción sin entregar: nuevo aviso amarillo',
    (select count(*) from public.alerts where source_id = md5(rec1::text || '|noentrego')::uuid and reviewed_at is null) = 1);
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id)
  values (gen_random_uuid(), c1, s1, post1, 'reception', g3);
  r := pg_temp.t(r, 'F9 llega el relevo y cierra el aviso',
    (select reviewed_at is not null from public.alerts where source_id = md5(rec1::text || '|noentrego')::uuid));
  -- Interruptor apagado: el reloj no toca esa empresa.
  perform pg_temp.as_user(u_super);
  perform public.set_company_shift_rules(c1, true, false);
  reset role;
  update public.alerts set reviewed_at = now(), review_outcome = 'justified' where source = 'relief' and company_id = c1 and reviewed_at is null;
  delete from public.alerts where source = 'relief' and company_id = c1 and title = 'No entregó el puesto';
  perform private.shift_end_tick();
  r := pg_temp.t(r, 'F10 con strict_end apagado no nacen avisos nuevos',
    not exists (select 1 from public.alerts where source = 'relief' and company_id = c1 and title = 'No entregó el puesto'));

  raise exception E'\nINFORME:%', r;
end $$;
