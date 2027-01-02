-- Prueba: sin el sitio no hay cobertura (revisión independiente del PR 225, 3.ª vuelta, 24 dic 2026).
-- Contrato: turnos R20 ("nadie figura en un puesto de un sitio al que ya no está asignado, ni de un sitio apagado") y
-- docs/alertas-y-panico.md, "Pánico sin sitio y guarda con puesto" (N1).
--   A. Guarda EN CAMINO y le quitan el sitio: su ida termina, le llega "Ya no vaya", la alerta vuelve a pedir guarda y
--      su "Llegué" ya no cuenta.
--   B. Guarda en camino y apagan el sitio. C. Supervisor en camino y apagan el sitio.
--   D. Guarda que llegó sin recibir y lleva 7 minutos fuera del perímetro: le quitan el sitio, su cobertura termina y
--      al volver a entrar ya no cuenta. E. Lo mismo apagando el sitio. F. Lo mismo con un supervisor.
--   K. Quien fue enviado, recibió y entregó su puesto: quitarle el sitio después no avisa ni mueve ninguna alerta.
--   Todo corre DOS veces, por los dos caminos por los que un guarda enviado tiene el sitio: [fijo] es guarda del sitio, con el
--   inicio estricto apagado (como Seguridad Guatemala), y [temporal] viene de otro sitio, con el inicio estricto encendido.
--   C122. "Llegué" en un turno que la administración canceló: guarda, supervisor y administrador. A, B y C son también C125
--   (docs/disenos/candado-del-puesto.md): se acepta, la cobertura termina y se le avisa, igual que antes del candado nuevo.
--   N. El tercer camino: viene de otro sitio con el inicio estricto apagado. También recibe el sitio por ese turno (entra quien tiene turno).
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir replica/con_telefono.sql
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

-- Un sitio con un puesto, su guarda de turno que no llegó (roja "Puesto sin guarda") y el supervisor asignado.
create function pg_temp.sitio(co uuid, nombre text, puesto text, sup uuid, lat double precision, fijo uuid,
                              out s uuid, out p uuid, out sh uuid, out titular uuid) language plpgsql as $f$
begin
  s := gen_random_uuid(); p := gen_random_uuid(); sh := gen_random_uuid(); titular := gen_random_uuid();
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (titular, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', titular || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username) values (titular, co, 'guard', 'Titular ' || nombre, 'sn' || left(titular::text, 8));
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, nombre, lat, -90.5, 100);
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values (p, co, s, puesto, 1);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (titular, s, co);
  if fijo is not null then insert into public.guard_sites (guard_id, site_id, company_id) values (fijo, s, co); end if;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (sh, co, s, p, titular, now() - interval '1 hour', now() + interval '7 hours');
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s, p, titular, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
end $f$;
-- ¿Sigue abierta la cobertura de esta persona en este turno?
create function pg_temp.cubre(sh uuid, u uuid) returns boolean language sql as $f$
  select exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = sh and e.covered_by = u
                    and private.cover_open(e.id)) $f$;
-- El aviso que le llegó a la persona al terminar su cobertura (título), o nulo.
create function pg_temp.aviso(sh uuid, u uuid) returns text language sql as $f$
  select o.title from public.push_outbox o
   where o.user_id = u and o.dedupe_key in (select 'cover_off:' || e.id from public.shift_events e where e.event = 'covered' and e.shift_id = sh)
   limit 1 $f$;
-- Y lo que dice adentro.
create function pg_temp.aviso_texto(sh uuid, u uuid) returns text language sql as $f$
  select o.body from public.push_outbox o
   where o.user_id = u and o.dedupe_key in (select 'cover_off:' || e.id from public.shift_events e where e.event = 'covered' and e.shift_id = sh)
   limit 1 $f$;
-- Cómo quedó la alerta del puesto: color y estado de cobertura.
create function pg_temp.alerta(p uuid) returns text language sql as $f$
  select a.severity || '/' || coalesce(a.cover_state, '-') from public.alerts a
   where a.post_id = p and a.source = 'relief' order by a.created_at desc limit 1 $f$;
-- Llegó hace una hora (el historial no se cambia por la puerta normal).
create function pg_temp.hace_una_hora(sh uuid) returns void language plpgsql as $f$
begin
  set local session_replication_role = replica;
  update public.shift_events set happened_at = happened_at - interval '1 hour' where shift_id = sh;
  update public.shifts set starts_at = starts_at - interval '1 hour' where id = sh;
  set local session_replication_role = origin;
end $f$;

do $$
declare
  co uuid; adm uuid; sup1 uuid; mon uuid; beto uuid; modo text; fijo uuid; e public.panic_events%rowtype; p uuid;
  x record; uid uuid; r text := ''; v text; w text; n int;
begin
  foreach modo in array array['fijo', 'temporal', 'sin permiso'] loop
  co := gen_random_uuid(); adm := gen_random_uuid(); sup1 := gen_random_uuid(); mon := gen_random_uuid(); beto := gen_random_uuid();
  fijo := case when modo = 'fijo' then beto end;
  insert into public.companies (id, name) values (co, 'Empresa Sin Sitio No Cubre');
  insert into public.company_shift_rules (company_id, strict_start, strict_end) values (co, modo = 'temporal', true)
    on conflict (company_id) do update set strict_start = excluded.strict_start;
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true)
    on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, sup1, mon, beto] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email, phone) values
    (adm, co, 'company_admin', 'Admin Uno', null, adm || '@prueba.invalid', '50211130001'),
    (sup1, co, 'supervisor', 'Sahir', null, sup1 || '@prueba.invalid', '50211130002'),
    (mon, co, 'monitoreo', 'Monica', null, mon || '@prueba.invalid', '50211130004'),
    (beto, co, 'guard', 'Beto', 'sn' || left(replace(beto::text, '-', ''), 12), null, null);
  if modo <> 'sin permiso' then

  -- ══════════ A. Guarda en camino y le quitan el sitio ══════════
  x := pg_temp.sitio(co, 'Portal', 'Garita', sup1, 14.60, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'voy'));
  r := pg_temp.t(r, '[' || modo || '] ' || 'A0 preparación: mandan a Beto a cubrir Garita; va en camino y la alerta lo dice  [' || v || ', ' || pg_temp.alerta(x.p) || ']',
    pg_temp.cubre(x.sh, beto) and pg_temp.alerta(x.p) = 'red/en_camino'
    and exists (select 1 from public.guard_sites g where g.guard_id = beto and g.site_id = x.s and g.active));
  v := pg_temp.dice_como(adm, format('select public.set_site_guards(%L, %L::jsonb)', x.s,
         jsonb_build_array(jsonb_build_object('guard_id', x.titular, 'post_id', null))));
  r := pg_temp.t(r, '[' || modo || '] ' || 'A1 (C125) quitarle el sitio a Beto mientras va en camino: se acepta y su ida termina  [' || v || ']',
    v = 'sin error' and not pg_temp.cubre(x.sh, beto)
    and not exists (select 1 from public.guard_sites g where g.guard_id = beto and g.site_id = x.s and g.active));
  r := pg_temp.t(r, '[' || modo || '] ' || 'A2 a Beto le llega "Ya no vaya"  [' || coalesce(pg_temp.aviso(x.sh, beto), 'nada') || ']',
    pg_temp.aviso(x.sh, beto) = '✋ Ya no vaya a Garita');
  r := pg_temp.t(r, '[' || modo || '] ' || 'A2b dice por qué no va y a quién llamar  [' || coalesce(pg_temp.aviso_texto(x.sh, beto), 'nada') || ']',
    pg_temp.aviso_texto(x.sh, beto) = 'Ya no vaya a Garita: usted ya no tiene asignado el sitio Portal. Llame a su supervisor para nuevas instrucciones.');
  r := pg_temp.t(r, '[' || modo || '] ' || 'A3 Garita vuelve a pedir guarda: la alerta vuelve a rojo y lo dice en el caso  [' || pg_temp.alerta(x.p) || ']',
    pg_temp.alerta(x.p) = 'red/tarde'
    and exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
                 where a.post_id = x.p and m.body like 'Beto ya no va a cubrir Garita: la administración le quitó este sitio%'));
  v := pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.60, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] ' || 'A4 Beto llega y toca "Llegué": no se marca, no cuenta en Garita, y lee por qué y a quién llamar  [' || v || ']',
    v = '42501: Usted no está cubriendo este turno. Usted ya no tiene asignado el sitio Portal: ya no le toca cubrir Garita, Portal. Llame a su supervisor para recibir nuevas instrucciones.'
    and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = beto)
    and not exists (select 1 from private.guard_post_held(beto)));
  r := pg_temp.t(r, '[' || modo || '] ' || 'A5 queda en la bitácora del sitio y en el registro',
    exists (select 1 from public.site_log l where l.site_id = x.s and l.body like 'Beto ya no va a cubrir Garita%')
    and exists (select 1 from public.audit_log l where l.company_id = co and l.action = 'shift_cover_stood_down' and l.target_user = beto));

  -- ══════════ B. Guarda en camino y apagan el sitio ══════════
  x := pg_temp.sitio(co, 'Bodega', 'Porton', sup1, 14.61, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'voy'));
  w := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', x.s));
  r := pg_temp.t(r, '[' || modo || '] ' || 'B1 (C125) apagar el sitio con Beto en camino: se acepta, su ida termina y le llega "Ya no vaya"  [' || v || ' / ' || w || ', ' || coalesce(pg_temp.aviso(x.sh, beto), 'nada') || ']',
    v = 'sin error' and w = 'sin error' and not (select active from public.sites where id = x.s)
    and not pg_temp.cubre(x.sh, beto) and pg_temp.aviso(x.sh, beto) = '✋ Ya no vaya a Porton');
  r := pg_temp.t(r, '[' || modo || '] ' || 'B1b dice por qué no va y a quién llamar  [' || coalesce(pg_temp.aviso_texto(x.sh, beto), 'nada') || ']',
    pg_temp.aviso_texto(x.sh, beto) = 'Ya no vaya a Porton: el sitio Bodega fue desactivado. Llame a su supervisor para nuevas instrucciones.');
  v := pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.61, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] ' || 'B2 su "Llegué" en el sitio apagado no se marca y dice que el sitio fue desactivado  [' || v || ']',
    v like '42501: Usted no está cubriendo este turno. El sitio Bodega fue desactivado: %Llame a su supervisor para recibir nuevas instrucciones.'
    and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = beto));

  -- ══════════ C. Supervisor en camino y apagan el sitio ══════════
  x := pg_temp.sitio(co, 'Norte', 'Caseta', sup1, 14.62, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, sup1, 'voy'));
  w := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', x.s));
  r := pg_temp.t(r, '[' || modo || '] ' || 'C1 (C125) apagar el sitio con el supervisor en camino: se acepta, su ida termina y le llega "Ya no vaya"  [' || v || ' / ' || w || ', ' || coalesce(pg_temp.aviso(x.sh, sup1), 'nada') || ']',
    v = 'sin error' and w = 'sin error' and not pg_temp.cubre(x.sh, sup1) and pg_temp.aviso(x.sh, sup1) = '✋ Ya no vaya a Caseta');
  r := pg_temp.t(r, '[' || modo || '] ' || 'C1b dice por qué no va y a quién llamar  [' || coalesce(pg_temp.aviso_texto(x.sh, sup1), 'nada') || ']',
    pg_temp.aviso_texto(x.sh, sup1) = 'Ya no vaya a Caseta: el sitio Norte fue desactivado. Llame a la administración para nuevas instrucciones.');
  v := pg_temp.dice_como(sup1, format('select public.shift_cover_arrive(%L, 14.62, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] ' || 'C2 su "Llegué" no se marca  [' || v || ']',
    v like '42501: Usted no está cubriendo este turno.%'
    and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = sup1));

  -- ══════════ D. Guarda que llegó sin recibir, 7 minutos fuera, y le quitan el sitio ══════════
  x := pg_temp.sitio(co, 'Sur', 'Entrada', sup1, 14.63, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.63, -90.5)', x.sh));
  perform pg_temp.hace_una_hora(x.sh);
  delete from public.guard_presence where guard_id = beto;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, outside_since, lat, lng)
  values (beto, co, x.s, now(), now(), now() - interval '7 minutes', 14.9, -90.5);
  r := pg_temp.t(r, '[' || modo || '] ' || 'D0 preparación: Beto llegó a cubrir Entrada, no recibió y lleva 7 minutos fuera: no cuenta  [' || v || ']',
    pg_temp.cubre(x.sh, beto) and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = beto and g.counts));
  v := pg_temp.dice_como(adm, format('select public.set_site_guards(%L, %L::jsonb)', x.s,
         jsonb_build_array(jsonb_build_object('guard_id', x.titular, 'post_id', null))));
  r := pg_temp.t(r, '[' || modo || '] ' || 'D1 quitarle el sitio: se acepta, su cobertura termina y se le avisa  [' || v || ', ' || coalesce(pg_temp.aviso(x.sh, beto), 'nada') || ']',
    v = 'sin error' and not pg_temp.cubre(x.sh, beto) and pg_temp.aviso(x.sh, beto) = '✋ Usted ya no cubre Entrada');
  update public.guard_presence set outside_since = null, last_beat_at = now() where guard_id = beto;
  r := pg_temp.t(r, '[' || modo || '] ' || 'D2 Beto vuelve a entrar al perímetro: ya no cuenta en Entrada ni "tiene el puesto"',
    not exists (select 1 from private.post_guards(x.p) g where g.guard_id = beto)
    and not exists (select 1 from private.guard_post_held(beto)));
  -- (La alerta anterior, "cubierto", y la roja nueva nacen en la misma transacción, con la misma hora: se busca la roja, no "la última".)
  r := pg_temp.t(r, '[' || modo || '] ' || 'D3 Entrada vuelve a pedir guarda: roja "Puesto sin guarda" que dice que Beto lo cubría y ya no está',
    exists (select 1 from public.alerts a where a.post_id = x.p and a.severity = 'red' and a.resolved_at is null
                   and a.detail like 'Entrada: Beto lo cubría y ya no está desde las %'));
  r := pg_temp.t(r, '[' || modo || '] ' || 'D4 en el registro queda quién le quitó el sitio',
    exists (select 1 from public.audit_log l where l.company_id = co and l.action = 'shift_cover_ended_without_site'
               and l.actor = adm and l.target_user = beto and l.detail like 'Sur · Beto dejó de cubrir Entrada%'));

  -- ══════════ C15 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md: se fue sin decirlo y el sistema lo da por ido ══════════
  x := pg_temp.sitio(co, 'Loma', 'Verja', sup1, 14.67, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.67, -90.5)', x.sh));
  perform pg_temp.hace_una_hora(x.sh);
  delete from public.guard_presence where guard_id = beto;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, outside_since, lat, lng)
  values (beto, co, x.s, now(), now(), now() - interval '50 minutes', 14.9, -90.5);
  perform private.relief_tick();
  r := pg_temp.t(r, '[' || modo || '] ' || 'C15 salió hace 50 minutos y se le da por ido: sus horas cuentan hasta que salió, y la roja nace en esa misma vuelta, sin sumarle otra espera  [' || v || ']',
    not pg_temp.cubre(x.sh, beto)
    and exists (select 1 from public.post_stays t where t.post_id = x.p and t.guard_id = beto and t.ended_at = now() - interval '50 minutes' and t.known_end = now())
    and exists (select 1 from public.alerts a where a.post_id = x.p and a.severity = 'red' and a.resolved_at is null
                   and a.detail like 'Verja: Beto lo cubría y ya no está desde las ' || private.hora(co, now() - interval '50 minutes') || '%'));

  -- ══════════ E. Lo mismo, apagando el sitio ══════════
  x := pg_temp.sitio(co, 'Este', 'Reja', sup1, 14.64, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.64, -90.5)', x.sh));
  perform pg_temp.hace_una_hora(x.sh);
  delete from public.guard_presence where guard_id = beto;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, outside_since, lat, lng)
  values (beto, co, x.s, now(), now(), now() - interval '7 minutes', 14.9, -90.5);
  w := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', x.s));
  update public.guard_presence set outside_since = null, last_beat_at = now() where guard_id = beto;
  r := pg_temp.t(r, '[' || modo || '] ' || 'E1 apagar el sitio con Beto 7 minutos fuera: se acepta, su cobertura termina y al volver no cuenta  [' || v || ' / ' || w || ']',
    w = 'sin error' and not pg_temp.cubre(x.sh, beto)
    and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = beto));

  -- ══════════ F. Lo mismo con un supervisor ══════════
  x := pg_temp.sitio(co, 'Oeste', 'Torre', sup1, 14.65, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, sup1, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(sup1, format('select public.shift_cover_arrive(%L, 14.65, -90.5)', x.sh));
  perform pg_temp.hace_una_hora(x.sh);
  update private.cover_presence set last_fix_at = now(), outside_since = now() - interval '7 minutes' where user_id = sup1 and site_id = x.s;
  r := pg_temp.t(r, '[' || modo || '] ' || 'F0 preparación: Sahir llegó a cubrir Torre y lleva 7 minutos fuera  [' || v || ']',
    pg_temp.cubre(x.sh, sup1) and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = sup1 and g.counts));
  w := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', x.s));
  update private.cover_presence set outside_since = null, last_fix_at = now() where user_id = sup1 and site_id = x.s;
  r := pg_temp.t(r, '[' || modo || '] ' || 'F1 apagar el sitio: se acepta, su cobertura termina y al volver no cuenta  [' || w || ']',
    w = 'sin error' and not pg_temp.cubre(x.sh, sup1)
    and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = sup1));

  -- ══════════ K. Quien fue enviado, recibió y entregó: quitarle el sitio después no avisa ni mueve nada ══════════
  x := pg_temp.sitio(co, 'Centro', 'Lobby', sup1, 14.66, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.66, -90.5)', x.sh));
  -- El envío se anota con la hora verdadera y la prueba va en una sola transacción: sin esto quedaría después de recibir.
  set local session_replication_role = replica; update public.shift_events set happened_at = now() where shift_id = x.sh; set local session_replication_role = origin;
  if modo = 'temporal' then  -- con inicio estricto, primero inicia su turno
    perform pg_temp.dice_como(beto, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, 14.66, -90.5, %L, null, now())', x.s, 'shift_start', 'password_fallback', 'x'));
  end if;
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.record_handover(gen_random_uuid(), %L, %L, %L::jsonb)', x.p, 'reception', '[]'));
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.record_handover(gen_random_uuid(), %L, %L, %L::jsonb)', x.p, 'delivery', '[]'));
  n := (select count(*) from public.alerts a where a.post_id = x.p);
  w := pg_temp.dice_como(adm, format('select public.set_site_guards(%L, %L::jsonb)', x.s,
         jsonb_build_array(jsonb_build_object('guard_id', x.titular, 'post_id', null))));
  r := pg_temp.t(r, '[' || modo || '] ' || 'K1 Beto fue enviado, recibió y entregó Lobby; después le quitan el sitio: se acepta, sin aviso de cobertura y sin alerta nueva  [' || v || ' / ' || w || ', ' || coalesce(pg_temp.aviso(x.sh, beto), 'sin aviso') || ']',
    v = 'sin error / sin error / sin error / sin error' and w = 'sin error' and pg_temp.aviso(x.sh, beto) is null
    and n = (select count(*) from public.alerts a where a.post_id = x.p)
    and not exists (select 1 from public.audit_log l where l.company_id = co and l.action = 'shift_cover_ended_without_site' and l.detail like 'Centro%'));

  -- ── El supervisor al que le quitan el sitio (4.ª vuelta de la revisión): la misma regla que el guarda ──
  x := pg_temp.sitio(co, 'Lago', 'Muelle', sup1, 14.67, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, sup1, 'voy'));
  w := pg_temp.dice_como(adm, format('select public.set_site_supervisors(%L, %L::uuid[])', x.s, '{}'));
  r := pg_temp.t(r, '[' || modo || '] ' || 'S1 a Sahir, que va en camino a cubrir Muelle, le quitan Lago de sus sitios: se acepta, su ida termina y le llega "Ya no vaya"  [' || v || ' / ' || w || ', ' || coalesce(pg_temp.aviso(x.sh, sup1), 'nada') || ']',
    v = 'sin error' and w = 'sin error' and not pg_temp.cubre(x.sh, sup1) and pg_temp.aviso(x.sh, sup1) = '✋ Ya no vaya a Muelle');
  r := pg_temp.t(r, '[' || modo || '] ' || 'S2 Muelle vuelve a pedir guarda: la alerta vuelve a rojo  [' || pg_temp.alerta(x.p) || ']', pg_temp.alerta(x.p) = 'red/tarde');
  v := pg_temp.dice_como(sup1, format('select public.shift_cover_arrive(%L, 14.67, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] ' || 'S3 su "Llegué" no se marca y no cuenta en Muelle  [' || v || ']',
    v = '42501: Usted no está cubriendo este turno. Usted ya no tiene asignado el sitio Lago: ya no le toca cubrir Muelle, Lago. Llame a la administración para recibir nuevas instrucciones.'
    and not exists (select 1 from private.post_guards(x.p) g where g.guard_id = sup1));

  x := pg_temp.sitio(co, 'Cerro', 'Antena', sup1, 14.68, fijo);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, sup1, 'voy'));
  v := v || ' / ' || pg_temp.dice_como(sup1, format('select public.shift_cover_arrive(%L, 14.68, -90.5)', x.sh));
  w := pg_temp.dice_como(adm, format('select public.set_site_supervisors(%L, %L::uuid[])', x.s, '{}'));
  r := pg_temp.t(r, '[' || modo || '] ' || 'S4 Sahir ya llegó y cubre Antena: no se le puede quitar Cerro por "Supervisores del sitio" y sigue cubriendo  [' || v || ' / ' || w || ']',
    v = 'sin error / sin error' and w like '%Sahir está cubriendo Antena%' and pg_temp.cubre(x.sh, sup1)
    and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = sup1 and ss.site_id = x.s));
  w := pg_temp.dice_como(adm, format('select public.set_supervisor_sites(%L, %L::uuid[])', sup1, '{}'));
  r := pg_temp.t(r, '[' || modo || '] ' || 'S5 tampoco por "Sitios que supervisa" ni borrando la fila  [' || w || ' / ' || pg_temp.dice(format('delete from public.supervisor_sites where supervisor_id = %L and site_id = %L', sup1, x.s)) || ']',
    w like '%Sahir está cubriendo Antena%'
    and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = sup1 and ss.site_id = x.s));

  -- ── "Llegué" y "Me voy" cuando ya no le toca: siempre dicen por qué y qué hacer (6.ª vuelta de la revisión) ──
  x := pg_temp.sitio(co, 'Valle', 'Portón', sup1, 14.69, fijo);
  v := pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.69, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] ' || 'T1 a quien nadie mandó  [' || v || ']',
    v = '42501: Usted no está cubriendo este turno. Nadie lo mandó a cubrirlo. Llame a su supervisor para recibir nuevas instrucciones.');
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'va él'));
  v := v || ' / ' || pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'', true)', x.sh, sup1, 'voy yo'));
  update public.guard_sites set active = true where guard_id = beto and site_id = x.s;
  w := pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.69, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] ' || 'T2 a quien cambiaron por otra persona: dice quién va ahora  [' || v || ' / ' || w || ']',
    v = 'sin error / sin error'
    and w = '42501: Usted no está cubriendo este turno. Ahora Portón, Valle le toca a Sahir: usted ya no tiene que ir. Llame a su supervisor para recibir nuevas instrucciones.');
  v := pg_temp.dice_como(sup1, format('select public.shift_cover_arrive(%L, 14.69, -90.5)', x.sh));
  v := v || ' / ' || pg_temp.dice_como(sup1, format('select public.shift_cover_leave(%L)', x.sh));
  w := pg_temp.dice_como(sup1, format('select public.shift_cover_arrive(%L, 14.69, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] ' || 'T3 a quien ya se había ido: a qué hora dejó de cubrir y cómo volver  [' || v || ' / ' || w || ']',
    v = 'sin error / sin error'
    and w ~ '^42501: Usted no está cubriendo este turno\. Usted dejó de cubrir Portón, Valle a las .+\. Si el puesto necesita guarda, tóquelo en la alerta con "Voy a cubrir" o llame a la administración\.$');

  -- ── El turno que cancelaron (C122): cada rol lee su texto, palabra por palabra ──
  foreach uid in array array[beto, sup1, adm] loop
    x := pg_temp.sitio(co, 'Patio ' || left(uid::text, 4), 'Garita', sup1, 14.74, fijo);
    v := pg_temp.dice_como(case when uid = adm then adm else sup1 end, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, uid, 'va él'));
    v := v || ' / ' || pg_temp.dice_como(adm, format('update public.shifts set cancelled = true where id = %L', x.sh));
    w := pg_temp.dice_como(uid, format('select public.shift_cover_arrive(%L, 14.74, -90.5)', x.sh));
    r := pg_temp.t(r, '[' || modo || '] C122 "Llegué" en un turno cancelado, ' || (select p2.role::text from public.profiles p2 where p2.id = uid) || '  [' || v || ' / ' || w || ']',
      v = 'sin error / sin error' and w = '22023: Usted no está cubriendo este turno. La administración canceló el turno de Garita, Patio ' || left(uid::text, 4)
        || ': ya no hay que cubrirlo. ' || case uid when beto then 'Llame a su supervisor para recibir nuevas instrucciones.'
             when sup1 then 'Si el puesto necesita guarda, tóquelo en la alerta con "Voy a cubrir" o llame a la administración.'
             else 'Si el puesto necesita guarda, mande a alguien desde la alerta.' end);
  end loop;

  else
  -- ══════════ N. Guarda de otro sitio, con el inicio estricto apagado: no es del sitio y lo recibe por ese turno ══════════
  x := pg_temp.sitio(co, 'Valle', 'Portón', sup1, 14.70, null);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'va él'));
  r := pg_temp.t(r, '[' || modo || '] N0 al mandarlo recibe el sitio por ese turno, aunque el inicio estricto esté apagado  [' || v || ']',
    v = 'sin error' and pg_temp.cubre(x.sh, beto) and exists (select 1 from public.guard_sites g where g.guard_id = beto and g.site_id = x.s and g.active and g.temp));
  p := gen_random_uuid();
  v := pg_temp.dice_como(beto, format('select public.trigger_panic(%L, null, null, 14.9, -90.9)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, '[' || modo || '] N1 su SOS en el camino sale con el sitio al que va, con su GPS, y le suena a su supervisor y a monitoreo  [' || v || ']',
    v = 'sin error' and e.site_id = x.s and e.lat is not null and pg_temp.sono(p, mon) and pg_temp.sono(p, sup1));
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'', true)', x.sh, sup1, 'voy yo'));
  w := pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.70, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] N2 lo cambian por Sahir: "Llegué" le dice quién va, no que le quitaron un sitio que nunca tuvo  [' || v || ' / ' || w || ']',
    v = 'sin error'
    and w = '42501: Usted no está cubriendo este turno. Ahora Portón, Valle le toca a Sahir: usted ya no tiene que ir. Llame a su supervisor para recibir nuevas instrucciones.');

  x := pg_temp.sitio(co, 'Loma', 'Mirador', sup1, 14.71, null);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'va él'));
  v := v || ' / ' || pg_temp.dice_como(x.titular, format('select public.record_handover(gen_random_uuid(), %L, %L, %L::jsonb)', x.p, 'reception', '[]'));
  w := pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.71, -90.5)', x.sh));
  r := pg_temp.t(r, '[' || modo || '] N3 el titular recibió antes: "Llegué" le dice que su cobertura terminó y a qué hora  [' || v || ' / ' || w || ']',
    v = 'sin error / sin error'
    and w ~ '^42501: Usted no está cubriendo este turno\. Su cobertura de Mirador, Loma terminó a las .+: ya no le toca ir\. Llame a su supervisor para recibir nuevas instrucciones\.$');

  x := pg_temp.sitio(co, 'Vega', 'Muro', sup1, 14.72, null);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'va él'));
  w := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', x.s));
  r := pg_temp.t(r, '[' || modo || '] N4 apagan el sitio y va en camino: su ida termina y le llega "Ya no vaya" con el motivo  [' || v || ' / ' || w || ', ' || coalesce(pg_temp.aviso(x.sh, beto), 'nada') || ']',
    v = 'sin error' and w = 'sin error' and not pg_temp.cubre(x.sh, beto) and pg_temp.aviso(x.sh, beto) = '✋ Ya no vaya a Muro'
    and pg_temp.aviso_texto(x.sh, beto) = 'Ya no vaya a Muro: el sitio Vega fue desactivado. Llame a su supervisor para nuevas instrucciones.');

  x := pg_temp.sitio(co, 'Pinar', 'Portal', sup1, 14.73, null);
  v := pg_temp.dice_como(sup1, format('select public.shift_cover(%L, %L, null, %L, now() + interval ''10 minutes'')', x.sh, beto, 'va él'));
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.shift_cover_arrive(%L, 14.73, -90.5)', x.sh));
  p := gen_random_uuid();
  v := v || ' / ' || pg_temp.dice_como(beto, format('select public.trigger_panic(%L, null, null, 14.73, -90.5)', p));
  select * into e from public.panic_events where id = p;
  r := pg_temp.t(r, '[' || modo || '] N5 ya llegó: su SOS es pánico normal del sitio  [' || v || ']',
    v = 'sin error / sin error / sin error' and e.site_id = x.s);
  w := pg_temp.dice_como(adm, format('update public.sites set active = false where id = %L', x.s));
  r := pg_temp.t(r, '[' || modo || '] N6 y con él adentro el sitio no se puede apagar  [' || w || ']',
    w like '22023: Beto está cubriendo Portal.%' and (select active from public.sites where id = x.s));
  end if;
  end loop;

  raise exception E'\nINFORME:\n%', r;
end $$;
