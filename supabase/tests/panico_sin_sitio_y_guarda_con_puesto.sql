-- Prueba: ningún SOS de una cuenta activa se rechaza por no tener sitio, y nadie saca del sitio a un guarda que tiene un
-- puesto (fallas F1 y F4 del diagnóstico del 24 dic 2026). Contrato: docs/alertas-y-panico.md, "Pánico sin sitio y guarda
-- con puesto" (N1 a N9).
-- Antes: (F4) quitar al guarda del sitio o apagar el sitio con el puesto en la mano lo dejaba "en Garita" sin asignación;
-- (F1) el pánico de un guarda sin ningún sitio activo asignado se RECHAZABA por las dos puertas (sesión y llave).
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.anon() returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  execute 'set local role anon';
end $f$;
-- Corre algo y dice qué pasó: 'sin error' o 'código: mensaje'.
create function pg_temp.dice(q text) returns text language plpgsql as $f$
begin execute q; return 'sin error';
exception when others then return sqlstate || ': ' || sqlerrm; end $f$;
-- Una llamada que devuelve datos; vacío si falló.
create function pg_temp.datos(q text) returns jsonb language plpgsql as $f$
declare j jsonb;
begin execute q into j; return j;
exception when others then return null; end $f$;
-- Lo mismo, como otra persona.
create function pg_temp.dice_como(u uuid, q text) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(u);
  v := pg_temp.dice(q);
  reset role;
  return v;
end $f$;
-- ¿Le sonó este pánico a esta persona?
create function pg_temp.sono(ev uuid, u uuid) returns boolean language sql as $f$
  select exists (select 1 from public.push_outbox o where o.subject_id = ev and o.kind = 'panic' and o.user_id = u) $f$;
create function pg_temp.veces(ev uuid, u uuid) returns int language sql as $f$
  select count(*)::int from public.push_outbox o where o.subject_id = ev and o.kind = 'panic' and o.user_id = u $f$;
-- Frase 5 del diagnóstico: nadie figura en un puesto de un sitio al que ya no está asignado, ni de un sitio apagado.
create function pg_temp.fantasmas(co uuid) returns text language sql as $f$
  select string_agg(pr.full_name || ' en ' || sp.name, ', ')
    from public.site_posts sp
    join public.sites s on s.id = sp.site_id
    cross join lateral private.post_guards(sp.id) g
    join public.profiles pr on pr.id = g.guard_id
   where s.company_id = co and sp.active and g.reception_id is not null
     and (not s.active or not exists (select 1 from public.guard_sites gs
                                       where gs.guard_id = g.guard_id and gs.site_id = sp.site_id and gs.active)) $f$;

do $$
declare
  co uuid := gen_random_uuid();
  portal uuid := gen_random_uuid(); bodega uuid := gen_random_uuid(); resid uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); fase1 uuid := gen_random_uuid(); bod1 uuid := gen_random_uuid(); res1 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup1 uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  beto uuid := gen_random_uuid();   -- tiene Garita en Portal
  ana uuid := gen_random_uuid();    -- sin ningún sitio: no está trabajando
  carlos uuid := gen_random_uuid(); -- turno cargado en Bodega, sin asignación
  dani uuid := gen_random_uuid();   -- asignado a Portal, fuera de turno (no cambia)
  eva uuid := gen_random_uuid();    -- tiene el puesto de Residencial
  fito uuid := gen_random_uuid();   -- otro sin sitio
  gil uuid := gen_random_uuid();    -- otro sin sitio
  hugo uuid := gen_random_uuid();   -- otro sin sitio
  ivan uuid := gen_random_uuid();   -- sin sitio, con un turno que empieza más tarde
  sh_ivan uuid := gen_random_uuid();
  baja uuid := gen_random_uuid();   -- cuenta desactivada
  tk_beto text := 'llave-prueba-beto'; tk_ana text := 'llave-prueba-ana'; tk_carlos text := 'llave-prueba-carlos';
  tk_eva text := 'llave-prueba-eva';
  p uuid; p_ana uuid := gen_random_uuid(); p_fito uuid := gen_random_uuid(); p_gil uuid := gen_random_uuid();
  p_hugo uuid := gen_random_uuid();
  rec uuid; uid uuid; r text := ''; v text; j jsonb; e public.panic_events%rowtype; n int; ok boolean; ok_b boolean; ok_d boolean;
begin
  insert into public.companies (id, name) values (co, 'Empresa Sin Sitio');
  foreach uid in array array[adm, sup1, sup2, mon, beto, ana, carlos, dani, eva, fito, gil, hugo, ivan, baja] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email, phone) values
    (adm, co, 'company_admin', 'Admin Uno', null, adm || '@prueba.invalid', '50211110001'),
    (sup1, co, 'supervisor', 'Sahir Sup', null, sup1 || '@prueba.invalid', '50211110002'),
    (sup2, co, 'supervisor', 'Marta Sup', null, sup2 || '@prueba.invalid', '50211110003'),
    (mon, co, 'monitoreo', 'Monica Mon', null, mon || '@prueba.invalid', '50211110004'),
    (beto, co, 'guard', 'Beto', 'ssbeto', null, '50211110005'),
    (ana, co, 'guard', 'Ana', 'ssana', null, '50211110006'),
    (carlos, co, 'guard', 'Carlos', 'sscarlos', null, null),
    (dani, co, 'guard', 'Dani', 'ssdani', null, null),
    (eva, co, 'guard', 'Eva', 'sseva', null, null),
    (fito, co, 'guard', 'Fito', 'ssfito', null, null),
    (gil, co, 'guard', 'Gil', 'ssgil', null, null),
    (hugo, co, 'guard', 'Hugo', 'sshugo', null, null),
    (ivan, co, 'guard', 'Ivan', 'ssivan', null, null),
    (baja, co, 'guard', 'Baja', 'ssbaja', null, null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (portal, co, 'Portal', 14.6, -90.5, 100), (bodega, co, 'Bodega', 14.7, -90.6, 100), (resid, co, 'Residencial', 14.8, -90.7, 100);
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values
    (garita, co, portal, 'Garita', 1), (fase1, co, portal, 'Fase 1', 1), (bod1, co, bodega, 'Porton', 1), (res1, co, resid, 'Entrada', 1);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup1, portal, co), (sup1, bodega, co), (sup1, resid, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (beto, portal, co), (dani, portal, co), (eva, resid, co), (baja, portal, co);
  -- Todos con un teléfono donde puede sonar.
  foreach uid in array array[adm, sup1, sup2, mon] loop
    insert into auth.sessions (id, user_id) values (uid, uid);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (uid, co, 'ficha-' || uid, uid);
  end loop;
  insert into private.panic_tickets (token_hash, guard_id, company_id) values
    (encode(extensions.digest(tk_beto, 'sha256'), 'hex'), beto, co),
    (encode(extensions.digest(tk_ana, 'sha256'), 'hex'), ana, co),
    (encode(extensions.digest(tk_carlos, 'sha256'), 'hex'), carlos, co),
    (encode(extensions.digest(tk_eva, 'sha256'), 'hex'), eva, co);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (co, portal, garita, beto, now() - interval '1 hour', now() + interval '7 hours'),
    (co, bodega, bod1, carlos, now() - interval '1 hour', now() + interval '1 hour 45 minutes'),
    (co, resid, res1, eva, now() - interval '1 hour', now() + interval '7 hours');
  perform pg_temp.como(beto);
  perform public.record_handover(gen_random_uuid(), garita, 'reception', '[]'::jsonb);
  reset role;
  perform pg_temp.como(eva);
  perform public.record_handover(gen_random_uuid(), res1, 'reception', '[]'::jsonb);
  reset role;
  select h.id into rec from public.post_handovers h where h.actor_id = beto and h.kind = 'reception';

  -- ══════════ A. Con un puesto en la mano no se le quita el sitio ni se apaga el sitio (N1, N2) ══════════
  v := pg_temp.dice_como(adm, format('select public.set_site_guards(%L, %L::jsonb)', portal,
         jsonb_build_array(jsonb_build_object('guard_id', dani, 'post_id', null))));
  r := pg_temp.t(r, 'A1 quitar a Beto del sitio desde el sitio (set_site_guards): no deja, y dice quién y dónde  [' || v || ']',
    v = '22023: Beto está en Garita. Cámbielo de puesto o cierre su turno primero.');
  v := pg_temp.dice_como(adm, format('select public.set_guard_sites(%L, %L::jsonb)', beto, '[]'));
  r := pg_temp.t(r, 'A2 quitarle todos los sitios desde su ficha (set_guard_sites): no deja  [' || v || ']',
    v = '22023: Beto está en Garita. Cámbielo de puesto o cierre su turno primero.');
  v := pg_temp.dice_como(adm, format('update public.guard_sites set active = false where guard_id = %L and site_id = %L', beto, portal));
  r := pg_temp.t(r, 'A3 escritura directa de la asignación (panel, sin función): no deja  [' || v || ']',
    v like '22023: Beto está en Garita.%');
  v := pg_temp.dice_como(adm, format('delete from public.guard_sites where guard_id = %L and site_id = %L', beto, portal));
  r := pg_temp.t(r, 'A4 borrar la asignación: no deja  [' || v || ']', v like '22023: Beto está en Garita.%');
  v := pg_temp.dice_como(adm, format('select public.save_site(%L, %L::jsonb, false)', portal, jsonb_build_object(
         'name', 'Portal', 'lat', 14.6, 'lng', -90.5, 'radius_m', 100, 'assign_guards', true,
         'posts', jsonb_build_array(
           jsonb_build_object('id', garita, 'name', 'Garita', 'cover_from', '06:00', 'shift_hours', 12, 'guards_required', 1, 'guards', '[]'::jsonb),
           jsonb_build_object('id', fase1, 'name', 'Fase 1', 'cover_from', '06:00', 'shift_hours', 12, 'guards_required', 1,
                              'guards', jsonb_build_array(dani))))));
  r := pg_temp.t(r, 'A5 guardar el sitio sin Beto entre sus guardas (save_site): no deja  [' || v || ']',
    v like '22023: Beto está en Garita.%');
  v := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', portal));
  r := pg_temp.t(r, 'A6 apagar el sitio con Beto en Garita: no deja, y dice qué hacer  [' || v || ']',
    v = '22023: Beto está en Garita. Cierre su turno antes de apagar el sitio.');
  r := pg_temp.t(r, 'A7 nada cambió a medias: Beto y Dani siguen en Portal y el sitio sigue encendido',
    (select count(*) from public.guard_sites where site_id = portal and active and guard_id in (beto, dani)) = 2
    and (select active from public.sites where id = portal));
  -- Otro guarda del mismo sitio, sin puesto, sí se puede quitar; y cambiar a Beto de puesto asignado también.
  v := pg_temp.dice_como(adm, format('select public.set_site_guards(%L, %L::jsonb)', portal,
         jsonb_build_array(jsonb_build_object('guard_id', beto, 'post_id', fase1))));
  r := pg_temp.t(r, 'A8 quitar a quien NO tiene puesto (Dani) y cambiarle a Beto el puesto asignado: sí deja  [' || v || ']',
    v = 'sin error' and not (select active from public.guard_sites where guard_id = dani and site_id = portal)
    and (select post_id from public.guard_sites where guard_id = beto and site_id = portal) = fase1);
  perform pg_temp.dice_como(adm, format('select public.set_site_guards(%L, %L::jsonb)', portal,
    jsonb_build_array(jsonb_build_object('guard_id', beto, 'post_id', garita), jsonb_build_object('guard_id', dani, 'post_id', null))));

  -- ══════════ B. El pánico de quien tiene un puesto o un turno en curso va a ESE sitio (N3) ══════════
  -- Datos anteriores al candado (o lo que pasaba antes): la asignación ya no está y el puesto sigue en su mano.
  set local session_replication_role = replica;
  update public.guard_sites set active = false where guard_id = beto and site_id = portal;
  update public.sites set active = false where id = resid;
  set local session_replication_role = origin;

  p := gen_random_uuid();
  v := pg_temp.dice_como(beto, format('select public.trigger_panic(%L, null, null, 14.6, -90.5)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'B1 por la app: a Beto le quitaron el sitio con Garita en la mano; su pánico sale, y es el de Portal  [' || v || ']',
    v = 'sin error' and e.site_id = portal and pg_temp.sono(p, sup1) and pg_temp.sono(p, mon));
  r := pg_temp.t(r, 'B1b es el pánico normal: no suena a la administración todavía, ni a supervisores de otros sitios',
    not pg_temp.sono(p, adm) and not pg_temp.sono(p, sup2) and e.escalated_at is null);
  n := (select count(*) from public.alerts where source = 'panic' and source_id = p);
  v := pg_temp.dice_como(beto, format('select public.trigger_panic(%L, null, null, 14.6, -90.5)', p));
  perform pg_temp.anon();
  j := pg_temp.datos(format('select public.panic_lane(%L, %L, null, null, 14.6, -90.5, now(), false)', tk_beto, p));
  reset role;
  r := pg_temp.t(r, 'B2 reintento del mismo pánico (por la app y por la llave): "ya estaba", una sola alerta  [' || v || ']',
    v = 'sin error' and (j ->> 'id')::uuid = p and n = 1
    and (select count(*) from public.alerts where source = 'panic' and source_id = p) = 1
    and (select count(*) from public.panic_events where sender_id = beto) = 1);

  p := gen_random_uuid();
  perform pg_temp.anon();
  v := pg_temp.dice(format('select public.panic_lane(%L, %L, null, null, null, null, %L, true)', tk_beto, p, now() - interval '10 minutes'));
  reset role;
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'B3 teléfono bloqueado y sin señal (llave, sin sesión, apretado hace 10 min): sale, es de Portal y dice que llegó tarde  [' || v || ']',
    v = 'sin error' and e.site_id = portal and e.offline and e.late_reason = 'sesion_cerrada' and pg_temp.sono(p, sup1));

  p := gen_random_uuid();
  perform pg_temp.anon();
  v := pg_temp.dice(format('select public.panic_lane(%L, %L, %L, null, 14.8, -90.7, now(), false)', tk_eva, p, resid));
  reset role;
  r := pg_temp.t(r, 'B4 sitio apagado con Eva adentro: su pánico sale y es el de Residencial  [' || v || ']',
    v = 'sin error' and (select site_id from public.panic_events where id = p) = resid and pg_temp.sono(p, sup1));

  p := gen_random_uuid();
  v := pg_temp.dice_como(carlos, format('select public.trigger_panic(%L, null)', p));
  r := pg_temp.t(r, 'B5 turno en curso en Bodega sin la asignación (por la app): sale y es el de Bodega  [' || v || ']',
    v = 'sin error' and (select site_id from public.panic_events where id = p) = bodega and pg_temp.sono(p, sup1));
  p := gen_random_uuid();
  perform pg_temp.anon();
  v := pg_temp.dice(format('select public.panic_lane(%L, %L)', tk_carlos, p));
  reset role;
  r := pg_temp.t(r, 'B5b lo mismo con el teléfono bloqueado (llave)  [' || v || ']',
    v = 'sin error' and (select site_id from public.panic_events where id = p) = bodega);

  p := gen_random_uuid();
  v := pg_temp.dice_como(dani, format('select public.trigger_panic(%L, null)', p));
  r := pg_temp.t(r, 'B6 NO cambia: Dani, fuera de turno pero con Portal asignado, sigue saliendo como pánico de Portal  [' || v || ']',
    v = 'sin error' and (select site_id from public.panic_events where id = p) = portal and pg_temp.sono(p, sup1));

  -- Un turno MÁS TARDE no es estar de turno (Isaac, 24 dic): por la persona, con su GPS del momento.
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh_ivan, co, bodega, ivan, now() + interval '1 hour 50 minutes', now() + interval '10 hours');
  p := gen_random_uuid();
  v := pg_temp.dice_como(ivan, format('select public.trigger_panic(%L, null, null, 14.9, -90.9)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'B7 Ivan, sin sitio y con un turno en Bodega que empieza en 1 h 50 min: va por la persona, con su GPS, y suena a monitoreo, no al supervisor de Bodega  [' || v || ']',
    v = 'sin error' and e.id is not null and e.site_id is null and e.lat = 14.9 and e.lng = -90.9
    and pg_temp.sono(p, mon) and not pg_temp.sono(p, sup1));
  perform private.shift_apply(sh_ivan, 'arrival', 'app', now(), ivan);
  p := gen_random_uuid();
  v := pg_temp.dice_como(ivan, format('select public.trigger_panic(%L, null)', p));
  r := pg_temp.t(r, 'B8 Ivan llegó antes y ya inició ese turno: ahora sí es el pánico normal de Bodega  [' || v || ']',
    v = 'sin error' and (select site_id from public.panic_events where id = p) = bodega and pg_temp.sono(p, sup1));

  -- ══════════ C. Sin sitio y sin estar trabajando: se acepta y no suena a todos (N4 a N8) ══════════
  -- Ana trabajó ayer en Portal: su teléfono dejó una última ubicación.
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m)
  values (ana, co, portal, now() - interval '3 hours', 14.61, -90.51, 25);
  v := pg_temp.dice_como(ana, format('select public.trigger_panic(%L, null)', p_ana));
  select * into e from public.panic_events where id = p_ana;
  r := pg_temp.t(r, 'C1 (C124) por la app: Ana no tiene ningún sitio ni turno; su SOS se ACEPTA y va por la persona (sin sitio)  [' || v || ']',
    v = 'sin error' and e.id is not null and e.site_id is null and e.sender_role = 'guard' and e.company_id = co);
  r := pg_temp.t(r, 'C2 (C124) suena solo a monitoreo: ni supervisores ni administración',
    pg_temp.sono(p_ana, mon) and not pg_temp.sono(p_ana, sup1) and not pg_temp.sono(p_ana, sup2) and not pg_temp.sono(p_ana, adm)
    and (to_jsonb(e) ->> 'supervisors_at') is null and e.escalated_at is null);
  r := pg_temp.t(r, 'C3 el aviso dice "Ana pidió ayuda, no está de turno"',
    (select o.title from public.push_outbox o where o.subject_id = p_ana and o.user_id = mon) = '🚨 Ana pidió ayuda, no está de turno'
    and (select o.data ->> 'site_name' from public.push_outbox o where o.subject_id = p_ana and o.user_id = mon) = 'No está de turno');
  r := pg_temp.t(r, 'C4 sin GPS al apretar: lleva la última ubicación que mandó su teléfono, con su hora',
    e.pos_lat = 14.61 and e.pos_lng = -90.51 and e.pos_at < now() - interval '2 hours' and e.lat is null);
  r := pg_temp.t(r, 'C5 una alerta roja con su caso, a nombre de Ana y sin sitio; lo dice el detalle',
    (select count(*) from public.alerts a where a.source = 'panic' and a.source_id = p_ana and a.severity = 'red'
        and a.site_id is null and a.guard_id = ana and a.detail like 'Ana pidió ayuda, no está de turno%última%') = 1);
  perform pg_temp.como(sup1);
  n := (select count(*) from public.alerts a where a.source_id = p_ana) + (select count(*) from public.panic_events x where x.id = p_ana);
  reset role;
  perform pg_temp.como(dani);
  n := n * 10 + (select count(*) from public.alerts a where a.source_id = p_ana) + (select count(*) from public.panic_events x where x.id = p_ana);
  reset role;
  r := pg_temp.t(r, 'C6 la alerta la ven los supervisores aunque no les suene; otro guarda no la ve  [' || n || ']', n = 20);
  v := pg_temp.dice_como(ana, format('select public.trigger_panic(%L, null)', p_ana));
  perform pg_temp.anon();
  j := pg_temp.datos(format('select public.panic_lane(%L, %L, null, null, 14.5, -90.4, now(), false)', tk_ana, p_ana));
  reset role;
  r := pg_temp.t(r, 'C7 reintento (app y llave): "ya estaba", un pánico, una alerta, y no vuelve a sonar  [' || v || ']',
    v = 'sin error' and (j ->> 'id')::uuid = p_ana and j ->> 'site_id' is null
    and (select count(*) from public.alerts where source = 'panic' and source_id = p_ana) = 1
    and (select count(*) from public.push_outbox o where o.subject_id = p_ana and o.kind = 'panic') = 1);

  -- C143. Ana no tiene supervisor asignado: suena a monitoreo y, a los 5 minutos sin atender, a la administración. No hay paso a los
  -- supervisores por tiempo (Isaac, 25 dic).
  update public.panic_events set created_at = now() - interval '4 minutes', happened_at = now() - interval '4 minutes' where id = p_ana;
  perform private.panic_admin_tick();
  perform private.panic_admin_tick();
  select * into e from public.panic_events where id = p_ana;
  r := pg_temp.t(r, 'C8 a los 4 minutos sin atender, con monitoreo conectado, no le ha sonado ni a los supervisores ni a la administración (C143)',
    e.escalated_at is null and (to_jsonb(e) ->> 'supervisors_at') is null
    and not pg_temp.sono(p_ana, sup1) and not pg_temp.sono(p_ana, sup2) and not pg_temp.sono(p_ana, adm)
    and pg_temp.veces(p_ana, mon) = 1);
  -- C144. Monitoreo se desconecta con el SOS abierto: los supervisores entran en la siguiente pasada del reloj, y leen por qué.
  begin
    delete from public.device_tokens where user_id = mon;
    perform private.panic_admin_tick();
    perform private.panic_admin_tick();
    ok := pg_temp.veces(p_ana, sup1) = 1 and pg_temp.veces(p_ana, sup2) = 1 and not pg_temp.sono(p_ana, adm)
      and (select o.body from public.push_outbox o where o.subject_id = p_ana and o.kind = 'panic' and o.user_id = sup1)
          = 'Nadie lo ha atendido y no hay nadie de monitoreo conectado. Abra la app.';
    raise exception 'deshacer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C8c si monitoreo se desconecta con el SOS abierto, suena a los supervisores una vez y les dice por qué; a la administración todavía no (C144)', ok);
  begin
    delete from public.device_tokens where user_id in (mon, sup1, sup2);
    perform private.panic_admin_tick();
    perform private.panic_admin_tick();
    ok := pg_temp.veces(p_ana, adm) = 1 and (select x.escalated_at is not null from public.panic_events x where x.id = p_ana);
    raise exception 'deshacer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C8d y si tampoco queda ningún supervisor conectado, a la administración le suena de una vez, sin esperar los 5 minutos (C144)', ok);
  update public.panic_events set created_at = now() - interval '6 minutes', happened_at = now() - interval '6 minutes' where id = p_ana;
  begin
    -- La repetición de los 5 minutos cae en la misma pasada: un solo aviso para la administración.
    update private.alarm_rings set last_ring_at = now() - interval '6 minutes' where subject_id = p_ana;
    perform private.panic_admin_tick();
    perform private.panic_admin_tick();
    ok := (select count(*) from public.push_outbox o where o.subject_id = p_ana and o.kind = 'panic' and o.user_id = adm) = 1
      and (select x.escalated_at from public.panic_events x where x.id = p_ana) is not null;
    raise exception 'deshacer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C8b si a los 5 minutos también toca repetir, a la administración le llega un solo aviso', ok);
  perform private.panic_admin_tick();
  perform private.panic_admin_tick();
  select * into e from public.panic_events where id = p_ana;
  r := pg_temp.t(r, 'C8a a los 5 minutos sin que nadie atienda suena a la administración, una vez, aunque haya gente conectada',
    e.escalated_at is not null
    and (select count(*) from public.push_outbox o where o.subject_id = p_ana and o.kind = 'panic' and o.user_id = adm) = 1
    and (select o.body from public.push_outbox o where o.subject_id = p_ana and o.kind = 'panic' and o.user_id = adm) = 'Nadie lo atendió en 5 minutos. Abra la app.'
    and not pg_temp.sono(p_ana, sup1) and not pg_temp.sono(p_ana, sup2));
  -- Monitoreo lo atiende: deja de sonar.
  v := pg_temp.dice_como(mon, format('select public.attend_panic(%L)', p_ana));
  n := (select count(*) from public.push_outbox o where o.subject_id = p_ana and o.kind = 'panic');
  update private.alarm_rings set last_ring_at = now() - interval '1 hour' where subject_id = p_ana;
  perform private.panic_admin_tick();
  r := pg_temp.t(r, 'C9 monitoreo lo atiende y ya no suena a nadie más  [' || v || ']',
    v = 'sin error' and (select attended_by from public.panic_events where id = p_ana) = mon
    and (select count(*) from public.push_outbox o where o.subject_id = p_ana and o.kind = 'panic') = n);

  -- Alguien dijo que lo atendía y a la hora nadie marcó llegada (Isaac, 24 dic: "Primero sin Josselyn").
  begin
    declare
      a1 int; a2 int; a3 int; s1 int; m1 int; caso1 text; caso2 text; ok1 boolean; ok2 boolean; ok4 boolean;
    begin
      a1 := pg_temp.veces(p_ana, adm); s1 := pg_temp.veces(p_ana, sup1); m1 := pg_temp.veces(p_ana, mon);
      update public.panic_events set help_eta = now() - interval '1 minute' where id = p_ana;
      perform private.panic_help_tick();
      perform private.panic_admin_tick();
      select a.case_state into caso1 from public.alerts a where a.source = 'panic' and a.source_id = p_ana;
      ok1 := pg_temp.veces(p_ana, sup1) = s1 + 1 and pg_temp.veces(p_ana, mon) = m1 + 1 and pg_temp.veces(p_ana, adm) = a1
        and (select x.escalated_at is null and x.attended_at is null from public.panic_events x where x.id = p_ana) and caso1 <> 'escalated';
      ok4 := exists (select 1 from public.alert_messages am join public.alerts a on a.id = am.alert_id
                      where a.source_id = p_ana and am.body like 'El pánico vuelve a sonar:%nadie había marcado "Llegué".');
      -- A los 4 minutos todavía no; a los 6, sí, una vez, y ahí el caso pasa a la administración.
      update public.panic_events set reopened_at = now() - interval '4 minutes' where id = p_ana;
      perform private.panic_admin_tick();
      a2 := pg_temp.veces(p_ana, adm);
      update public.panic_events set reopened_at = now() - interval '6 minutes' where id = p_ana;
      update private.alarm_rings set last_ring_at = now() - interval '6 minutes' where subject_id = p_ana;
      perform private.panic_admin_tick();
      perform private.panic_admin_tick();
      a3 := pg_temp.veces(p_ana, adm);
      select a.case_state into caso2 from public.alerts a where a.source = 'panic' and a.source_id = p_ana;
      ok2 := a2 = a1 and a3 = a1 + 1 and caso2 = 'escalated'
        and exists (select 1 from public.push_outbox o where o.subject_id = p_ana and o.user_id = adm
                     and o.body = 'La ayuda no marcó llegada y nadie más lo atendió en 5 minutos. Abra la app.');
      ok := ok1; ok_b := ok2; ok_d := ok4;
      raise exception 'deshacer' using errcode = 'P0099';
    end;
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C9a dijo que lo atendía y nadie marcó llegada: vuelve a sonar a supervisores y monitoreo, todavía no a la administración, y el caso no dice que subió', ok);
  r := pg_temp.t(r, 'C9b cinco minutos después sin que nadie atienda: suena a la administración una vez, le dice por qué, y el caso pasa a ella', ok_b);
  r := pg_temp.t(r, 'C9c el caso dice que nadie marcó "Llegué" (el botón que ve quien va por la persona)', ok_d);
  begin
    delete from public.device_tokens where user_id in (mon, sup1, sup2);
    n := pg_temp.veces(p_ana, adm);
    update public.panic_events set help_eta = now() - interval '1 minute' where id = p_ana;
    perform private.panic_help_tick();
    ok := pg_temp.veces(p_ana, adm) = n + 1 and (select x.escalated_at is not null from public.panic_events x where x.id = p_ana)
      and exists (select 1 from public.alerts a where a.source_id = p_ana and a.case_state = 'escalated');
    raise exception 'deshacer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C9d si en ese momento no hay supervisores ni monitoreo conectados, a la administración le suena de una vez', ok);
  begin
    -- El mismo caso en un pánico de sitio no cambia: vuelve a sonar a todos de una vez, también a la administración.
    update public.panic_events set site_id = (select x.id from public.sites x where x.company_id = co order by x.id limit 1), help_eta = now() - interval '1 minute' where id = p_ana;
    n := pg_temp.veces(p_ana, adm);
    perform private.panic_help_tick();
    ok := pg_temp.veces(p_ana, adm) = n + 1
      and exists (select 1 from public.alerts a where a.source_id = p_ana and a.case_state = 'escalated');
    raise exception 'deshacer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C9e el pánico de un sitio sigue igual: vuelve a sonar a todos de una vez', ok);

  -- Por la llave, con el teléfono bloqueado y sin señal, con GPS al apretar.
  perform pg_temp.anon();
  v := pg_temp.dice(format('select public.panic_lane(%L, %L, null, null, 14.55, -90.45, %L, true)', tk_ana, gen_random_uuid(), now() - interval '10 minutes'));
  reset role;
  select * into e from public.panic_events where sender_id = ana and id <> p_ana;
  r := pg_temp.t(r, 'C10 teléfono bloqueado y sin señal (llave): el SOS de Ana se acepta; lleva dónde apretó y que llegó tarde  [' || v || ']',
    v = 'sin error' and e.site_id is null and e.offline and e.via = 'llave' and e.pos_lat = 14.55 and e.lat = 14.55
    and pg_temp.sono(e.id, mon) and not pg_temp.sono(e.id, sup1));
  begin
    perform private.panic_admin_tick();
    ok := not pg_temp.sono(e.id, sup1) and not pg_temp.sono(e.id, adm);
    update public.panic_events set created_at = now() - interval '6 minutes' where id = e.id;
    perform private.panic_admin_tick();
    ok := ok and pg_temp.veces(e.id, adm) = 1;
    raise exception 'deshacer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C10b si llegó tarde por falta de señal, los 5 minutos de la administración corren desde que llegó', ok);

  -- "No hay monitoreo": nadie de monitoreo tiene dónde sonar → supervisores de una vez; administración todavía no.
  delete from public.device_tokens where user_id = mon;
  v := pg_temp.dice_como(fito, format('select public.trigger_panic(%L, null, null, 14.6, -90.5)', p_fito));
  select * into e from public.panic_events where id = p_fito;
  r := pg_temp.t(r, 'C11 sin monitoreo que pueda oír: suena de una vez a los supervisores de la empresa, no a la administración  [' || v || ']',
    v = 'sin error' and e.site_id is null and (to_jsonb(e) ->> 'supervisors_at') is not null and e.escalated_at is null
    and pg_temp.sono(p_fito, sup1) and pg_temp.sono(p_fito, sup2) and not pg_temp.sono(p_fito, adm));
  -- La empresa exige monitoreo y nadie abrió turno: igual va a los supervisores, no a la administración.
  update public.companies set monitoring_required = true where id = co;
  v := pg_temp.dice_como(gil, format('select public.trigger_panic(%L, null)', p_gil));
  select * into e from public.panic_events where id = p_gil;
  r := pg_temp.t(r, 'C12 la empresa exige monitoreo y no hay nadie de turno: supervisores sí, administración no  [' || v || ']',
    v = 'sin error' and (to_jsonb(e) ->> 'supervisors_at') is not null and e.escalated_at is null
    and pg_temp.sono(p_gil, sup1) and not pg_temp.sono(p_gil, adm));
  update public.companies set monitoring_required = false where id = co;
  -- Nadie de la cadena puede oír: la administración entra al primer segundo (red de seguridad de siempre).
  delete from public.device_tokens where user_id in (sup1, sup2);
  v := pg_temp.dice_como(hugo, format('select public.trigger_panic(%L, null)', p_hugo));
  select * into e from public.panic_events where id = p_hugo;
  r := pg_temp.t(r, 'C13 ni monitoreo ni supervisores pueden oír: la administración entra al primer segundo  [' || v || ']',
    v = 'sin error' and e.escalated_at is not null and pg_temp.sono(p_hugo, adm));
  foreach uid in array array[sup1, sup2, mon] loop
    insert into public.device_tokens (user_id, company_id, token, session_id) values (uid, co, 'ficha2-' || uid, uid);
  end loop;

  -- El SMS de respaldo va a la misma gente (N8).
  perform pg_temp.como(ana);
  j := public.panic_lane_info(null);
  reset role;
  r := pg_temp.t(r, 'C14 SMS de Ana: a monitoreo y supervisores; la administración no está en la lista, porque ellos tienen teléfono',
    j ->> 'site_id' is null and (j ->> 'off_duty')::boolean
    and (select string_agg(c ->> 'name' || '=' || (c ->> 'wave'), ',' order by c ->> 'name') from jsonb_array_elements(j -> 'contacts') c)
        = 'Marta Sup=1,Monica Mon=1,Sahir Sup=1');
  update public.profiles set phone = null where id = mon;
  perform pg_temp.como(ana);
  j := public.panic_lane_info(null);
  reset role;
  r := pg_temp.t(r, 'C15 si nadie de monitoreo tiene teléfono anotado, el SMS va a los supervisores y sigue sin ir a la administración',
    (select string_agg(c ->> 'name' || '=' || (c ->> 'wave'), ',' order by c ->> 'name') from jsonb_array_elements(j -> 'contacts') c)
        = 'Marta Sup=1,Sahir Sup=1');
  begin
    update public.profiles set phone = '  ' where id in (sup1, sup2);
    perform pg_temp.como(ana);
    j := public.panic_lane_info(null);
    reset role;
    ok := (select string_agg(c ->> 'name', ',' order by c ->> 'name') from jsonb_array_elements(j -> 'contacts') c) = 'Admin Uno';
    raise exception 'deshacer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := pg_temp.t(r, 'C15b si ni monitoreo ni supervisores tienen teléfono anotado, el SMS va a la administración', ok);
  perform pg_temp.como(dani);
  j := public.panic_lane_info(null);
  reset role;
  r := pg_temp.t(r, 'C16 a quien sí tiene sitio (Dani) el teléfono le sigue guardando su sitio', j ->> 'site_id' = portal::text and not coalesce((j ->> 'off_duty')::boolean, false));

  -- ══════════ D. Lo que no cambia ══════════
  p := gen_random_uuid();
  v := pg_temp.dice_como(sup2, format('select public.trigger_panic(%L, null, null, 14.6, -90.5)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'D1 SOS en ruta del supervisor: igual que antes (suena ya a los otros supervisores y a la administración)  [' || v || ']',
    v = 'sin error' and e.site_id is null and e.escalated_at is not null and (to_jsonb(e) ->> 'supervisors_at') is null
    and pg_temp.sono(p, sup1) and pg_temp.sono(p, adm) and pg_temp.sono(p, mon)
    and (select o.title from public.push_outbox o where o.subject_id = p and o.user_id = sup1) = '🚨 SOS del supervisor Marta Sup · En ruta');
  update public.profiles set active = false where id = baja;
  v := pg_temp.dice_como(baja, format('select public.trigger_panic(%L, null)', gen_random_uuid()));
  r := pg_temp.t(r, 'D2 cuenta desactivada: se sigue rechazando  [' || left(v, 5) || ']', v like '42501%');
  r := pg_temp.t(r, 'D3 el pánico de dos tiempos sigue: cada pánico de esta prueba dejó anotado su segundo tiempo o ya lo terminó',
    not exists (select 1 from public.panic_events x where x.company_id = co and x.push_sent_at is null));

  -- ══════════ C123. Qué lee la administración de un pánico de sitio que nadie atendió ══════════
  -- Dice los minutos que de verdad pasaron: "llegó hasta ahora" solo si entró con 2 minutos o más de atraso.
  for n in select unnest(array[0, 2, 20, 45, 119, 120, 600]) loop
    begin
      p := gen_random_uuid();
      if n = 0 then
        v := pg_temp.dice_como(dani, format('select public.trigger_panic(%L, %L)', p, portal));
        -- Pasan los 2 minutos sin que nadie lo atienda.
        update public.panic_events set created_at = created_at - interval '121 seconds', happened_at = happened_at - interval '121 seconds' where id = p;
      else
        v := pg_temp.dice_como(dani, format('select public.trigger_panic(%L, %L, null, null, null, %L)', p, portal, now() - make_interval(secs => n)));
        -- El SOS entró hace un momento; ya van 2 minutos desde que lo apretó.
        update public.panic_events set created_at = created_at - make_interval(secs => greatest(0, 121 - n)),
               happened_at = happened_at - make_interval(secs => greatest(0, 121 - n)) where id = p;
      end if;
      select * into e from public.panic_events where id = p;
      perform private.panic_admin_tick();
      select string_agg(distinct o.body, ' // ') into v from public.push_outbox o where o.subject_id = p and o.user_id = adm;
      ok := v = case when n = 0 then 'Nadie lo atendió en 2 minutos. Abra la app.'
                     when n < 120 then 'Lo apretó a las ' || private.hora(co, e.happened_at) || ' y nadie lo ha atendido. Abra la app.'
                     else 'Lo apretó a las ' || private.hora(co, e.happened_at) || ' y llegó hasta ahora. Abra la app.' end;
      raise exception 'deshacer' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
    r := pg_temp.t(r, 'C123 SOS que entra con ' || n || ' segundos de atraso y nadie atiende  [' || coalesce(v, 'nada') || ']', ok);
  end loop;

  -- ══════════ E. Las dos frases del diagnóstico ══════════
  -- Frase 1: ningún pánico de una cuenta activa se rechaza, tenga o no sitio asignado. Todos los guardas activos, por las
  -- dos puertas del guarda con sesión (la de la llave ya se probó arriba).
  v := null;
  for uid in select id from public.profiles where company_id = co and role = 'guard' and active loop
    v := nullif(concat_ws(' | ', v, nullif(pg_temp.dice_como(uid, format('select public.trigger_panic(%L, null)', gen_random_uuid())), 'sin error')), '');
  end loop;
  r := pg_temp.t(r, 'E1 frase 1: ningún pánico de una cuenta activa se rechaza, tenga o no sitio' || coalesce('  [' || v || ']', ''), v is null);

  -- Frase 5: se cierra el turno y entonces sí se puede quitar el sitio y apagarlo; nadie queda figurando.
  set local session_replication_role = replica;
  update public.guard_sites set active = true where guard_id = beto and site_id = portal;
  update public.sites set active = true where id = resid;
  set local session_replication_role = origin;
  -- Vencido también cuenta: el turno se cierra primero.
  update public.post_handovers set created_at = now() - interval '30 hours' where id = rec;
  update public.shifts set starts_at = now() - interval '40 hours', ends_at = now() - interval '28 hours' where guard_id = beto;
  v := pg_temp.dice_como(adm, format('select public.set_guard_sites(%L, %L::jsonb)', beto, '[]'));
  r := pg_temp.t(r, 'E2 puesto vencido (30 h sin entregar): tampoco deja quitarlo sin cerrar su turno  [' || v || ']',
    v like '22023: Beto está en Garita.%');
  v := pg_temp.dice_como(adm, format('select public.duty_close_by_admin(%L, %L)', rec, 'Se fue sin entregar'));
  r := pg_temp.t(r, 'E3 la administración cierra su turno  [' || v || ']', v = 'sin error');
  v := pg_temp.dice_como(adm, format('select public.set_guard_sites(%L, %L::jsonb)', beto, '[]'))
       || ' / ' || pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', portal));
  r := pg_temp.t(r, 'E4 con el turno cerrado sí deja quitarle el sitio y apagar el sitio  [' || v || ']',
    v = 'sin error / sin error' and not (select active from public.sites where id = portal)
    and not exists (select 1 from public.guard_sites where guard_id = beto and active));
  v := pg_temp.fantasmas(co);
  r := pg_temp.t(r, 'E5 frase 5: nadie figura en un puesto de un sitio al que ya no está asignado, ni de un sitio apagado' || coalesce('  [' || v || ']', ''),
    v is null);
  -- Beto quedó sin sitio y sin puesto: ahora su SOS es el de quien no está de turno.
  p := gen_random_uuid();
  v := pg_temp.dice_como(beto, format('select public.trigger_panic(%L, null)', p));
  r := pg_temp.t(r, 'E6 Beto, ya sin sitio ni puesto: su SOS se acepta y va a monitoreo como "no está de turno"  [' || v || ']',
    v = 'sin error' and (select site_id from public.panic_events where id = p) is null and pg_temp.sono(p, mon) and not pg_temp.sono(p, sup1));

  -- ══════════ F. Una regla, un lugar ══════════
  select string_agg(n2.nspname || '.' || pr.proname, ', ' order by 1) into v
    from pg_proc pr join pg_namespace n2 on n2.oid = pr.pronamespace
   where n2.nspname in ('public', 'private') and pr.prosrc ~ '\msupervisors_at\M'
     and n2.nspname || '.' || pr.proname not in ('private.panic_ring', 'private.panic_audience');
  r := pg_temp.t(r, 'F1 solo panic_ring decide cuándo sube a los supervisores y solo panic_audience lo lee' || coalesce(' (' || v || ')', ''), v is null);
  select string_agg(n2.nspname || '.' || pr.proname, ', ' order by 1) into v
    from pg_proc pr join pg_namespace n2 on n2.oid = pr.pronamespace
   where n2.nspname in ('public', 'private') and pr.prosrc ~ 'ning.n sitio asignado: llame';
  r := pg_temp.t(r, 'F2 ninguna función rechaza ya un pánico por no tener sitio' || coalesce(' (' || v || ')', ''), v is null);

  raise exception E'\nINFORME:\n%', r;
end $$;
