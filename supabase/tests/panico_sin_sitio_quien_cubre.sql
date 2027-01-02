-- Prueba: lo que halló la revisión independiente del PR 225 (1.ª vuelta, 24 dic 2026). Contrato: docs/alertas-y-panico.md,
-- "Pánico sin sitio y guarda con puesto" (N1 a N3, N5) y turnos R19 y R20.
--   G. Quien cubre y ya llegó cuenta como "tiene puesto" aunque no haya recibido: el supervisor que cubre (no se apaga el
--      sitio) y el guarda enviado (no se le quita el sitio, no se apaga, y su SOS es el pánico normal de ese sitio).
--   H. Sitio apagado con un turno en curso que aún no recibió: su SOS es el pánico normal de ese sitio (N3).
--   I. El reloj del permiso temporal no revienta contra el candado y no le quita el sitio a quien llegó a cubrir y
--      sigue adentro. Quien llegó, nunca recibió y se fue ya no tiene el puesto: su permiso vence, se le puede quitar el
--      sitio y su SOS no sale como pánico de ese sitio (2.ª vuelta de la revisión).
--   J. La pantalla roja le pregunta al servidor: al supervisor que cubre monitoreo le toca desde el primer segundo.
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

-- Una llamada que devuelve datos, como otra persona; vacío si falló.
create function pg_temp.datos_como(u uuid, q text) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(u);
  j := pg_temp.datos(q);
  reset role;
  return j;
end $f$;

do $$
declare
  co uuid := gen_random_uuid();
  portal uuid := gen_random_uuid(); bodega uuid := gen_random_uuid(); norte uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); porton uuid := gen_random_uuid(); caseta uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup1 uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  viejo uuid := gen_random_uuid();  -- tenía el turno de Garita y no llegó
  beto uuid := gen_random_uuid();   -- lo mandan a cubrir Garita
  falta uuid := gen_random_uuid();  -- tenía el turno de Portón y no llegó (lo cubre el supervisor)
  carlos uuid := gen_random_uuid(); -- turno en curso en Norte, sin recibir
  ana uuid := gen_random_uuid();    -- sin sitio: no está de turno
  sh_garita uuid := gen_random_uuid(); sh_porton uuid := gen_random_uuid();
  p uuid; uid uuid; r text := ''; v text; e public.panic_events%rowtype; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Quien Cubre');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true)
    on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, sup1, sup2, mon, viejo, beto, falta, carlos, ana] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email, phone) values
    (adm, co, 'company_admin', 'Admin Uno', null, adm || '@prueba.invalid', '50211120001'),
    (sup1, co, 'supervisor', 'Sahir', null, sup1 || '@prueba.invalid', '50211120002'),
    (sup2, co, 'supervisor', 'Marta', null, sup2 || '@prueba.invalid', '50211120003'),
    (mon, co, 'monitoreo', 'Monica', null, mon || '@prueba.invalid', '50211120004'),
    (viejo, co, 'guard', 'Viejo', 'qcviejo', null, null),
    (beto, co, 'guard', 'Beto', 'qcbeto', null, null),
    (falta, co, 'guard', 'Falta', 'qcfalta', null, null),
    (carlos, co, 'guard', 'Carlos', 'qccarlos', null, null),
    (ana, co, 'guard', 'Ana', 'qcana', null, null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (portal, co, 'Portal', 14.6, -90.5, 100), (bodega, co, 'Bodega', 14.7, -90.6, 100), (norte, co, 'Norte', 14.8, -90.7, 100);
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values
    (garita, co, portal, 'Garita', 1), (porton, co, bodega, 'Porton', 1), (caseta, co, norte, 'Caseta', 1);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values
    (sup1, portal, co), (sup1, bodega, co), (sup1, norte, co), (sup2, portal, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values
    (viejo, portal, co), (falta, bodega, co), (carlos, norte, co);
  foreach uid in array array[adm, sup1, sup2, mon] loop
    insert into auth.sessions (id, user_id) values (uid, uid);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (uid, co, 'ficha-' || uid, uid);
  end loop;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (sh_garita, co, portal, garita, viejo, now() - interval '1 hour', now() + interval '7 hours'),
    (sh_porton, co, bodega, porton, falta, now() - interval '1 hour', now() + interval '7 hours');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values
    (co, norte, carlos, now() - interval '5 minutes', now() + interval '8 hours');
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind) values
    (co, portal, garita, viejo, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda'),
    (co, bodega, porton, falta, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');

  -- ══════════ G. Quien cubre y ya llegó cuenta como "tiene puesto" (R19, R20, N1 a N3) ══════════
  -- El supervisor cubre Portón y ya está adentro.
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', sh_porton, sup1, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(sup1, format('select public.shift_cover_arrive(%L, 14.7, -90.6)', sh_porton));
  r := pg_temp.t(r, 'G0 preparación: Sahir cubre Portón y ya llegó; cuenta en el puesto sin acta  [' || v || ']',
    exists (select 1 from private.post_guards(porton) g where g.guard_id = sup1 and g.reception_id is null));
  v := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', bodega));
  r := pg_temp.t(r, 'G1 apagar el sitio con el supervisor cubriendo adentro: no deja, y dice quién y dónde  [' || v || ']',
    v = '22023: Sahir está cubriendo Porton. Debe terminar la cobertura antes de apagar el sitio. Termina cuando el relevo recibe el puesto; si cubre un supervisor, también cuando toca "Me voy".'
    and (select active from public.sites where id = bodega));

  -- A Beto lo mandan a cubrir Garita; llega y todavía no toca "Recibir".
  -- Beto es de otro sitio: el permiso temporal que miran G3 e I lo da el inicio estricto (hasta que el PR 224 lo dé siempre).
  insert into public.company_shift_rules (company_id, strict_start, strict_end) values (co, true, true)
    on conflict (company_id) do update set strict_start = true;
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', sh_garita, beto, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.6, -90.5)', sh_garita));
  update public.company_shift_rules set strict_start = false where company_id = co;  -- lo demás, como Seguridad Guatemala
  r := pg_temp.t(r, 'G2 preparación: Beto llegó a cubrir Garita; cuenta en el puesto sin acta  [' || v || ']',
    exists (select 1 from private.post_guards(garita) g where g.guard_id = beto and g.reception_id is null and g.counts));
  v := pg_temp.dice_como(adm, format('select public.set_site_guards(%L, %L::jsonb)', portal,
         jsonb_build_array(jsonb_build_object('guard_id', viejo, 'post_id', null))));
  r := pg_temp.t(r, 'G3 quitar del sitio a Beto, que llegó a cubrir y no ha recibido: no deja  [' || v || ']',
    v = '22023: Beto llegó a cubrir Garita. No se le puede quitar el sitio mientras cubre ese puesto. Espere a que otro guarda reciba el puesto, o a que lo reciba él y cierre su turno.'
    and exists (select 1 from public.guard_sites gs where gs.guard_id = beto and gs.site_id = portal and gs.active));
  v := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', portal));
  r := pg_temp.t(r, 'G4 apagar el sitio con Beto cubriendo adentro: no deja  [' || v || ']',
    v = '22023: Beto está cubriendo Garita. Debe terminar la cobertura antes de apagar el sitio. Termina cuando el relevo recibe el puesto; si cubre un supervisor, también cuando toca "Me voy".'
    and (select active from public.sites where id = portal));
  -- Datos anteriores al candado: Beto quedó sin asignación mientras cubría.
  set local session_replication_role = replica;
  update public.guard_sites set active = false where guard_id = beto;
  set local session_replication_role = origin;
  p := gen_random_uuid();
  v := pg_temp.dice_como(beto, format('select public.trigger_panic(%L, null, null, 14.6, -90.5)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'G5 SOS de Beto, que llegó a cubrir Garita y ya no tiene la asignación: pánico normal de Portal, suena a su supervisor  [' || v || ']',
    v = 'sin error' and e.site_id = portal and pg_temp.sono(p, sup2)
    and not exists (select 1 from public.alerts a where a.source = 'panic' and a.source_id = p and a.title like '%no está de turno%'));

  -- ══════════ I. El reloj del permiso temporal y el candado preguntan lo mismo ══════════
  set local session_replication_role = replica;  -- devolverle su permiso temporal tal como estaba
  update public.guard_sites set active = true where guard_id = beto and site_id = portal;
  set local session_replication_role = origin;
  set local session_replication_role = replica;  -- envejecer el permiso (su historial no se cambia por la puerta normal)
  update public.guard_temp_assignments set valid_until = now() - interval '3 hours' where guard_id = beto and ended_at is null;
  set local session_replication_role = origin;
  update public.shifts set ends_at = now() - interval '150 minutes', starts_at = now() - interval '10 hours' where id = sh_garita;
  n := (select count(*) from public.guard_temp_assignments where guard_id = beto and ended_at is null);
  v := pg_temp.dice('select private.temp_assign_tick()');
  r := pg_temp.t(r, 'I1 permiso temporal vencido con Beto todavía adentro y contando en Garita: el reloj no revienta y no le quita el sitio  [' || v || ', permisos ' || n || ']',
    v = 'sin error' and n = 1
    and exists (select 1 from private.post_guards(garita) g where g.guard_id = beto and g.counts)
    and exists (select 1 from public.guard_sites gs where gs.guard_id = beto and gs.site_id = portal and gs.active)
    and exists (select 1 from public.guard_temp_assignments a where a.guard_id = beto and a.ended_at is null));

  -- Lo vuelven a mandar mientras vence el permiso anterior: el vencido se cierra y el nuevo sigue valiendo.
  begin
    insert into public.guard_temp_assignments (company_id, site_id, guard_id, valid_until) values (co, portal, beto, now() + interval '3 hours');
    set local session_replication_role = replica;
    update public.shift_events set happened_at = now() - interval '3 hours' where event = 'cover_arrived' and shift_id = sh_garita and actor_id = beto;
    set local session_replication_role = origin;
    v := pg_temp.dice('select private.temp_assign_tick()');
    v := v || ' / ' || (select count(*) from public.guard_temp_assignments a where a.guard_id = beto and a.ended_at is null)
           || ' / ' || (select active from public.guard_sites gs where gs.guard_id = beto and gs.site_id = portal);
    raise exception using errcode = 'P0098', message = v;
  exception when sqlstate 'P0098' then v := sqlerrm; end;
  r := pg_temp.t(r, 'I1b con otro envío vigente, vence solo el permiso viejo y Beto conserva el sitio  [' || v || ']', v = 'sin error / 1 / true');

  -- Beto se fue hace rato sin haber recibido nunca: llegó hace 3 horas y su teléfono no reporta desde entonces.
  set local session_replication_role = replica;  -- envejecer su llegada (el historial no se cambia por la puerta normal)
  update public.shift_events set happened_at = now() - interval '3 hours'
   where event = 'cover_arrived' and shift_id = sh_garita and actor_id = beto;
  set local session_replication_role = origin;
  r := pg_temp.t(r, 'I2 preparación: Beto llegó a cubrir, nunca recibió y se fue; el tablero ya no lo cuenta en Garita',
    not exists (select 1 from private.post_guards(garita) g where g.guard_id = beto and g.counts));
  r := pg_temp.t(r, 'I3 quien se fue sin recibir ya no "tiene el puesto"',
    not exists (select 1 from private.guard_post_held(beto)));
  v := pg_temp.dice('select private.temp_assign_tick()');
  r := pg_temp.t(r, 'I4 su permiso temporal vence 2 horas después del turno, como dice R12  [' || v || ']',
    v = 'sin error'
    and not exists (select 1 from public.guard_temp_assignments a where a.guard_id = beto and a.ended_at is null)
    and not exists (select 1 from public.guard_sites gs where gs.guard_id = beto and gs.site_id = portal and gs.active));
  p := gen_random_uuid();
  v := pg_temp.dice_como(beto, format('select public.trigger_panic(%L, null, null, 14.9, -90.9)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'I5 su SOS desde la casa ya no sale como pánico de Portal  [' || v || ']', v = 'sin error' and e.site_id is null);
  v := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', portal));
  r := pg_temp.t(r, 'I6 y el sitio se puede apagar: nadie cuenta ya en sus puestos  [' || v || ']',
    v = 'sin error' and not (select active from public.sites where id = portal));

  -- ══════════ H. Sitio apagado con un turno en curso que aún no recibió (N3) ══════════
  set local session_replication_role = replica;
  update public.sites set active = false where id = norte;
  set local session_replication_role = origin;
  p := gen_random_uuid();
  v := pg_temp.dice_como(carlos, format('select public.trigger_panic(%L, %L, null, 14.8, -90.7)', p, norte));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'H1 SOS de Carlos, con turno en curso en un sitio apagado y sin recibir: pánico normal de Norte, suena a su supervisor  [' || v || ']',
    v = 'sin error' and e.site_id = norte and pg_temp.sono(p, sup1));

  -- ══════════ J. La pantalla roja le pregunta al servidor (N5) ══════════
  insert into public.monitor_covers (user_id, company_id, granted_by, expires_at) values (sup2, co, adm, now() + interval '5 hours');
  v := pg_temp.dice_como(sup2, 'select public.monitor_start()');
  p := gen_random_uuid();
  v := v || ' / ' || pg_temp.dice_como(ana, format('select public.trigger_panic(%L, null, null, 14.9, -90.9)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, 'J0 preparación: Marta (supervisora) cubre monitoreo; el SOS de Ana, sin sitio, le suena solo a ella  [' || v || ']',
    e.site_id is null and e.supervisors_at is null and pg_temp.sono(p, sup2) and not pg_temp.sono(p, sup1)
    and not pg_temp.sono(p, adm) and not pg_temp.sono(p, mon));
  v := (pg_temp.datos_como(sup2, 'select to_jsonb(array(select public.panic_off_duty_mine()))'))::text;
  r := pg_temp.t(r, 'J1 a la supervisora que cubre monitoreo el servidor le dice que ese SOS le toca  [' || coalesce(v, 'error') || ']',
    v is not null and v::jsonb ? p::text);
  v := (pg_temp.datos_como(sup1, 'select to_jsonb(array(select public.panic_off_duty_mine()))'))::text;
  r := pg_temp.t(r, 'J2 al otro supervisor todavía no le toca (no ha subido a los supervisores)  [' || coalesce(v, 'error') || ']', v = '[]');
  v := (pg_temp.datos_como(adm, 'select to_jsonb(array(select public.panic_off_duty_mine()))'))::text;
  r := pg_temp.t(r, 'J3 al administrador tampoco  [' || coalesce(v, 'error') || ']', v = '[]');
  -- Marta deja de tener dónde oír: ya no hay monitoreo y el SOS pasa a los supervisores (con monitoreo conectado no pasa por tiempo).
  delete from public.device_tokens where user_id in (select m.user_id from public.panic_monitor_ids(co) m);
  delete from public.web_listeners where user_id in (select m.user_id from public.panic_monitor_ids(co) m);
  perform private.panic_ring(p, 'escalate');
  v := (pg_temp.datos_como(sup1, 'select to_jsonb(array(select public.panic_off_duty_mine()))'))::text;
  r := pg_temp.t(r, 'J4 sin monitoreo que pueda oír sube: al otro supervisor ya le toca  [' || coalesce(v, 'error') || ']',
    v is not null and v::jsonb ? p::text);
  perform pg_temp.anon();
  v := pg_temp.dice('select public.panic_off_duty_mine()');
  reset role;
  r := pg_temp.t(r, 'J5 sin sesión no se puede preguntar  [' || v || ']', v like '42501%');

  raise exception E'\nINFORME:\n%', r;
end $$;
