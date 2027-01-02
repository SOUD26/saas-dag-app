-- Prueba (contrato de turnos v1.9, R18): llegada con QR en sitios sin GPS. Quién ve el QR, llegar a cubrir, iniciar turno, QR
-- equivocado, viejo o dañado, sin internet, app anterior, ubicación falsa o imposible, y los sitios donde nada cambia.
-- Se deshace sola (INFORME). Todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir replica/con_telefono.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
-- La hora con que se decide un turno, y si es de fiar, según la dueña.
create function pg_temp.decide(p_said timestamptz, p_clock jsonb default null) returns record language sql as $f$
  select h.decides_at, h.sure from private.note_hour(p_said, p_clock) h $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
\ir dos_conexiones/comun/turnos.sql
create function pg_temp.sitio(co uuid, sup uuid, p_min int, p_dos boolean, out s uuid, out garita uuid, out porton uuid,
                              out a uuid, out b uuid, out c uuid, out d uuid) language plpgsql as $f$
declare u uuid; t0 timestamptz := now() - make_interval(mins => p_min);
begin
  s := gen_random_uuid(); garita := gen_random_uuid(); porton := gen_random_uuid();
  a := gen_random_uuid(); b := gen_random_uuid(); c := gen_random_uuid(); d := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita');
  if p_dos then insert into public.site_posts (id, company_id, site_id, name) values (porton, co, s, 'Portón'); else porton := null; end if;
  foreach u in array array[a, b, c, d] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    insert into public.profiles (id, company_id, role, full_name, username)
    values (u, co, 'guard', 'Guarda ' || case u when a then 'A' when b then 'B' when c then 'C' else 'D' end, 'g' || left(replace(u::text, '-', ''), 12));
    insert into public.guard_sites (guard_id, site_id, company_id) values (u, s, co);
  end loop;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (co, s, garita, a, t0 - interval '8 hours', t0),
    (co, s, coalesce(porton, garita), b, t0, t0 + interval '8 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, garita, 'reception', a, t0 - interval '8 hours', t0 - interval '8 hours');
end $f$;
create function pg_temp.falta(p_site uuid, p_post uuid, p_guard uuid default null) returns void language sql as $f$
  insert into public.alerts (company_id, site_id, post_id, source, severity, title, detail, kind)
  select s.company_id, s.id, p_post, 'relief', 'red', 'Puesto sin guarda', 'Prueba', 'puesto_sin_guarda' from public.sites s
   where s.id = p_site and not private.cover_allowed(p_site, p_post, p_guard) $f$;
create function pg_temp.cubre(quien uuid, p_shift uuid) returns void language plpgsql as $f$
begin
  -- Todos los sitios de esta prueba están en el mismo punto: lo que dejó "en camino" en otro caso no debe llegar con este.
  update public.shifts set cancelled = true where id in (select w.shift_id from private.cover_on_way(quien) w) and id <> p_shift;
  perform pg_temp.falta(sh.site_id, private.shift_post(sh.id), sh.guard_id) from public.shifts sh where sh.id = p_shift;
  perform pg_temp.como(quien);
  -- Si ya iba otra persona, quien cubre aquí lo hace confirmando el reemplazo ("Cambiar a quien va", 23 dic).
  perform public.shift_cover(p_shift, null, null, 'Voy yo', case when (select starts_at from public.shifts where id = p_shift) <= now() then now() + interval '10 minutes' end, true);
  execute 'reset role';
end $f$;
create function pg_temp.rechaza(quien uuid, q text, p_dice text) returns boolean language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  execute q;
  execute 'reset role';
  return false;
exception when others then
  return sqlerrm like p_dice;
end $f$;
create function pg_temp.turno(s uuid, g uuid) returns uuid language sql as $f$
  select id from public.shifts where site_id = s and guard_id = g and ends_at > now() order by starts_at limit 1 $f$;
create function pg_temp.llego(p_shift uuid) returns boolean language sql as $f$
  select exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.shift_id = p_shift) $f$;
-- La llave del teléfono de quien cubre.
create function pg_temp.llave(quien uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(quien);
  v := public.panic_ticket_issue(gen_random_uuid());
  execute 'reset role';
  update private.panic_tickets set issued_at = issued_at - interval '1 minute' where guard_id = quien;  -- aquí el reloj no avanza
  return v;
end $f$;
-- "Escanear QR de la entrada" (p_entry = lo que manda la app; null = APK anterior con su botón de siempre).
create function pg_temp.escanea(quien uuid, p_shift uuid, p_entry jsonb, p_lat double precision default null, p_app boolean default true, p_falsa boolean default false, p_clock jsonb default null)
returns jsonb language plpgsql as $f$
declare j jsonb; k text := case when p_app then pg_temp.llave(quien) end;
begin
  perform pg_temp.como(quien);
  j := public.shift_cover_arrive(p_shift, p_lat, case when p_lat is not null then -90.5 end, case when p_lat is not null then 10 end, p_falsa, k, p_entry, p_clock);
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.empieza(quien uuid, p_site uuid, p_entry jsonb, p_foto boolean default false, p_lat double precision default null, p_id uuid default gen_random_uuid(),
                                p_at timestamptz default now(), p_clock jsonb default null)
returns public.shift_verifications language plpgsql as $f$
declare v public.shift_verifications; st public.sites;
begin
  select * into st from public.sites where id = p_site;
  perform pg_temp.como(quien);
  perform public.record_verification(p_id, p_site, null, 'shift_start', 'password_fallback', null, null, p_lat, case when p_lat is not null then -90.5 end, null,
    case when p_foto then st.company_id || '/' || st.id || '/' || p_id || '.jpg' end, p_at, null, 10, p_entry, p_clock);
  execute 'reset role';
  select * into v from public.shift_verifications where client_id = p_id;
  return v;
end $f$;
-- Sin GPS: apagada "Guarda sin ubicación" (y, si se pide, "Guarda fuera del puesto").
create function pg_temp.sin_gps(p_site uuid, p_fuera boolean default true) returns void language sql as $f$
  insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled)
  select s.company_id, s.id, k, 60, 600, false from public.sites s, unnest(case when p_fuera then array['gps', 'outside'] else array['gps'] end) k where s.id = p_site $f$;
create function pg_temp.qr(adm uuid, p_site uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(adm);
  v := public.site_entry_qr_new(p_site) ->> 'code';
  execute 'reset role';
  update private.site_entry_qr set created_at = created_at - interval '1 day', replaced_at = replaced_at - interval '10 minutes' where site_id = p_site;
  return v;
end $f$;
create function pg_temp.alertas(p_site uuid, p_title text) returns int language sql as $f$
  select count(*)::int from public.alerts where site_id = p_site and title = p_title $f$;
create function pg_temp.avisos(quien uuid, p_site uuid, p_title text) returns int language sql as $f$
  select count(*)::int from public.push_outbox where user_id = quien and data ->> 'site_id' = p_site::text and title like '%' || p_title $f$;

savepoint inicio;
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); ajeno uuid := gen_random_uuid();
  uid uuid; x record; y record; j jsonb; r text := ''; c text; c2 text; t uuid; v public.shift_verifications; e uuid; al public.alerts; b boolean; b2 boolean; c3 text; ck jsonb; k uuid; n int; sup2 uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (co, 'Empresa QR'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, sup, sup2, ajeno] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values (adm, co, 'company_admin', 'Josselyn', adm || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Sahir', sup || '@prueba.invalid'), (sup2, co, 'supervisor', 'Otro', sup2 || '@prueba.invalid'), (ajeno, co2, 'company_admin', 'Ajeno', ajeno || '@prueba.invalid');

  -- ═══ Quién ve el QR ═══
  x := pg_temp.sitio(co, sup, 20, true);
  r := pg_temp.t(r, 'Q1 en un sitio con GPS no se puede crear', pg_temp.rechaza(adm, format('select public.site_entry_qr_new(%L)', x.s), '%marca la llegada con GPS%'));
  perform pg_temp.sin_gps(x.s);
  c := pg_temp.qr(adm, x.s);
  perform pg_temp.como(adm);
  j := public.site_entry_qr(x.s);
  execute 'reset role';
  r := pg_temp.t(r, 'Q2 el administrador lo crea y lo ve', length(c) >= 16 and j ->> 'code' = c and j ->> 'by' = 'Josselyn');
  r := pg_temp.t(r, 'Q3 el supervisor no lo ve ni lo cambia', pg_temp.rechaza(sup, format('select public.site_entry_qr(%L)', x.s), 'no autorizado')
    and pg_temp.rechaza(sup, format('select public.site_entry_qr_new(%L)', x.s), 'no autorizado') and pg_temp.rechaza(sup, 'select * from private.site_entry_qr', '%denied%'));
  r := pg_temp.t(r, 'Q4 el guarda y otra empresa tampoco', pg_temp.rechaza(x.a, format('select public.site_entry_qr(%L)', x.s), 'no autorizado')
    and pg_temp.rechaza(ajeno, format('select public.site_entry_qr(%L)', x.s), 'no autorizado') and pg_temp.rechaza(ajeno, format('select public.site_entry_qr_new(%L)', x.s), 'no autorizado'));
  perform pg_temp.como(x.b); j := public.my_entry_qr(); execute 'reset role';
  r := pg_temp.t(r, 'Q5 el teléfono del guarda recibe solo el md5', j = jsonb_build_object(x.s, md5(c)));
  perform pg_temp.como(sup); j := public.my_entry_qr(); execute 'reset role';
  r := pg_temp.t(r, 'Q6 el supervisor que no va a cubrir no recibe nada', j = '{}');
  t := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, t);
  perform pg_temp.como(sup); j := public.my_entry_qr(); execute 'reset role';
  r := pg_temp.t(r, 'Q7 y cuando va a cubrir, el de ese sitio', j = jsonb_build_object(x.s, md5(c)));

  -- ═══ Llegar a cubrir ═══
  e := gen_random_uuid();
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', 'ABCDEF0123456789ABCD'));
  r := pg_temp.t(r, 'C1 un QR que no es el de la entrada no vale, y queda anotado', j ->> 'ok' = 'false' and j ->> 'message' like 'Este QR no es el de la entrada%' and not pg_temp.llego(t)
    and exists (select 1 from public.shift_events where shift_id = t and event = 'cover_arrival_failed' and reason like 'Escaneó un QR%'));
  j := pg_temp.escanea(sup, t, '{"ask":true}');
  r := pg_temp.t(r, 'C1b la app pregunta: aquí hay que escanear, y no marca nada', j ->> 'need_qr' = 'true' and j ->> 'h' = md5(c) and not pg_temp.llego(t));
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c), null, false);
  r := pg_temp.t(r, 'C2 desde la web no vale ni con el QR', j ->> 'ok' = 'false' and not pg_temp.llego(t));
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c), null, true, true);
  r := pg_temp.t(r, 'C3 con ubicación falsa no vale', j ->> 'message' like '%ubicación falsa%' and not pg_temp.llego(t));
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'code', lower(c), 'at', now(), 'last', jsonb_build_object('lat', 14.603, 'lng', -90.5, 'acc', 20, 'at', now() - interval '4 minutes')));
  r := pg_temp.t(r, 'C4 con el QR llega', j ->> 'ok' = 'true' and pg_temp.llego(t));
  r := pg_temp.t(r, 'C5 cuenta como el guarda del puesto y la roja termina', exists (select 1 from private.post_people(private.shift_post(t)) p where p.event_id is not null and p.guard_id = sup)
    and not exists (select 1 from public.alerts a where a.site_id = x.s and private.alert_unattended(a)));
  perform pg_temp.como(adm); j := public.shift_entry_scans(t); execute 'reset role';
  r := pg_temp.t(r, 'C6 el administrador ve cómo llegó y su última ubicación', j -> 0 ->> 'mode' = 'qr' and j -> 0 ->> 'name' = 'Sahir' and j -> 0 ->> 'place' like 'última ubicación a 33% m, hace 4 min');
  r := pg_temp.t(r, 'C7 otra empresa no lo ve', pg_temp.rechaza(ajeno, format('select public.shift_entry_scans(%L)', t), 'no autorizado'));
  r := pg_temp.t(r, 'C8 con el QR bueno no sale ninguna naranja', pg_temp.alertas(x.s, 'Llegó sin leer el QR') + pg_temp.alertas(x.s, 'La llegada no cuadra') = 0);
  r := pg_temp.t(r, 'C9 el caso dice que fue con el QR', exists (select 1 from public.alert_messages where site_id = x.s and body like '%escaneó el QR de la entrada%'));
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'code', c));
  r := pg_temp.t(r, 'C10 repetir el envío no lo anota dos veces', j ->> 'already' = 'true' and (select count(*) from private.site_entry_scans where site_id = x.s) = 1);

  -- QR cambiado
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s); c2 := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now()));
  r := pg_temp.t(r, 'V1 el QR anterior ya no vale', c <> c2 and j ->> 'bad_qr' = 'true' and not pg_temp.llego(t));
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '15 minutes'), null, true, false, '{"age_s":900}');
  r := pg_temp.t(r, 'V2 escaneado antes del cambio y enviado después, sí', j ->> 'ok' = 'true' and pg_temp.llego(t));

  -- No puedo leer el QR
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t); e := gen_random_uuid();
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'photo', true));
  select * into al from public.alerts where site_id = x.s and title = 'Llegó sin leer el QR';
  r := pg_temp.t(r, 'N1 la llegada vale y dice dónde subir la foto', j ->> 'ok' = 'true' and pg_temp.llego(t) and j ->> 'photo_path' = co || '/' || x.s || '/' || e || '.jpg');
  r := pg_temp.t(r, 'N2 naranja con la foto, sin escalera', al.severity = 'orange' and al.photo_path = j ->> 'photo_path' and (select count(distinct q.grp) = 1 and min(q.audience) = 'admin' from private.alert_alarm_plan(al.id) q) and al.detail like 'Sahir llegó a cubrir a las%');
  r := pg_temp.t(r, 'N3 avisa al administrador, no al supervisor que llegó', pg_temp.avisos(adm, x.s, 'Llegó sin leer el QR') = 1 and pg_temp.avisos(sup, x.s, 'Llegó sin leer el QR') = 0);
  r := pg_temp.t(r, 'N4 el supervisor no la puede cerrar', pg_temp.rechaza(sup, format('select public.case_close(%L, %L, null, %L)', al.id, 'justified', 'todo bien'), '%solo lo cierra el administrador%'));
  perform pg_temp.como(sup); b := private.can_upload_incident_photo(j ->> 'photo_path'); execute 'reset role';
  perform pg_temp.como(x.a); b := b and not private.can_upload_incident_photo(j ->> 'photo_path'); execute 'reset role';
  r := pg_temp.t(r, 'N5 solo quien llegó sube esa foto', b);
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'photo', true));
  r := pg_temp.t(r, 'N6 si se cortó antes de subirla, al repetir la vuelve a pedir', j ->> 'already' = 'true' and j ->> 'photo_path' like '%' || e || '.jpg');
  perform pg_temp.le_toca(x.c, x.garita);
  v := pg_temp.empieza(x.c, x.s, '{}'::jsonb);
  select * into al from public.alerts where id = al.id;
  r := pg_temp.t(r, 'N7 otra llegada con el mismo QR dañado se suma a la abierta', v.within_perimeter and al.repeat_count = 1 and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 1
    and exists (select 1 from public.alert_messages where alert_id = al.id and body like 'Otra vez: Guarda C inició turno%no hay foto%'));
  perform pg_temp.como(adm); perform public.case_close(al.id, 'justified', null, 'QR cambiado'); execute 'reset role';
  perform pg_temp.le_toca(x.d, x.porton);
  v := pg_temp.empieza(x.d, x.s, '{}'::jsonb, true);
  r := pg_temp.t(r, 'N8 cerrada por el administrador, la siguiente abre otra y avisa también al supervisor (es un guarda)',
    pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 2 and pg_temp.avisos(sup, x.s, 'Llegó sin leer el QR') = 1 and pg_temp.avisos(adm, x.s, 'Llegó sin leer el QR') = 2);

  -- APK anterior: su botón vale, con naranja
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  j := pg_temp.escanea(sup, t, null);
  r := pg_temp.t(r, 'A1 app anterior: llega y el administrador se entera', pg_temp.llego(t) and (select detail like '%no sabe escanear%' from public.alerts where site_id = x.s and title = 'Llegó sin leer el QR'));

  -- Ubicación que contradice
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'last', jsonb_build_object('lat', 14.8, 'lng', -90.5, 'acc', 10, 'at', now() - interval '5 minutes')));
  r := pg_temp.t(r, 'U1 a 22 km hace 5 min: vale, pero sale "La llegada no cuadra"', pg_temp.llego(t)
    and (select severity = 'orange' and detail like '%última ubicación a 22.% km, hace 5 min%' from public.alerts where site_id = x.s and title = 'La llegada no cuadra'));
  perform pg_temp.le_toca(x.c, x.garita);
  v := pg_temp.empieza(x.c, x.s, jsonb_build_object('code', c, 'last', jsonb_build_object('lat', 14.8, 'lng', -90.5, 'acc', 10, 'at', now() - interval '40 minutes')));
  r := pg_temp.t(r, 'U2 la misma distancia hace 40 min sí se recorre', v.within_perimeter and pg_temp.alertas(x.s, 'La llegada no cuadra') = 1);
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s, false); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c), 14.8);
  r := pg_temp.t(r, 'U3 con "Guarda fuera del puesto" encendida, una buena y lejos no vale ni con el QR (R17)', j ->> 'message' like 'Está a %' and not pg_temp.llego(t));
  j := pg_temp.escanea(sup, t, '{"ask":true}', 14.6);
  r := pg_temp.t(r, 'U4 si el GPS lo ubica dentro, llega sin escanear y sin naranja', pg_temp.llego(t) and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 0);

  -- Sin internet
  x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '40 minutes'));
  k := (select id from private.site_entry_scans where shift_id = t);
  r := pg_temp.t(r, 'S1 vale la hora del escaneo', (select happened_at = now() - interval '40 minutes' and via = 'qr' from public.shift_events where shift_id = t and event = 'cover_arrived'));
  perform private.cover_left_check(private.shift_post(t));
  r := pg_temp.t(r, 'S2 y los 40 min sin internet no lo dan por ido: su teléfono acaba de hablar', exists (select 1 from private.post_people(private.shift_post(t)) p where p.event_id is not null and p.guard_id = sup and p.gone_since is null));
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, ref_id)
  select co, x.s, t, x.b, 'cover_ended', 'app', now(), id from public.shift_events where shift_id = t and event = 'covered';
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', k, 'code', c, 'at', now() - interval '40 minutes'), null, false);
  r := pg_temp.t(r, 'S4 repetir ese envío cuando ya terminó no lo cuenta como tarde', j ->> 'already' = 'true' and j ->> 'late' is null);
  x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, ref_id)
  select co, x.s, t, x.b, 'cover_ended', 'app', now(), id from public.shift_events where shift_id = t and event = 'covered';
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '40 minutes'), null, false);  -- ya no cubre: su teléfono no puede pedir otra llave
  r := pg_temp.t(r, 'S3 si la cobertura terminó antes del envío, no se pierde: queda con su hora y dice por qué no contó', j ->> 'late' = 'true'
    and exists (select 1 from private.site_entry_scans where shift_id = t and happened_at = now() - interval '40 minutes' and late = 'la cobertura ya había terminado'));

  -- Mandaron a otro mientras no tenía señal, y llegó DESPUÉS de eso: no cuenta, pero queda
  x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup2, x.s, co);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
  c2 := pg_temp.llave(sup); perform pg_temp.cubre(sup2, t); e := gen_random_uuid();
  update public.shift_events set happened_at = happened_at - interval '45 minutes' where shift_id = t and event = 'covered' and covered_by = sup2;
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'photo', true, 'at', now() - interval '40 minutes'), null, false);
  r := pg_temp.t(r, 'L1 ya cubría otro: la llegada se guarda, se le explica y pide su foto', j ->> 'late' = 'true' and j ->> 'message' like '%ya cubría Otro%' and j ->> 'photo_path' like '%' || e || '.jpg');
  perform pg_temp.como(adm); j := public.shift_entry_scans(t); execute 'reset role';
  r := pg_temp.t(r, 'L2 el administrador la ve en el turno: a qué hora fue, cuándo entró y por qué no contó', jsonb_array_length(j) = 1 and j -> 0 ->> 'late' = 'ya cubría Otro'
    and (j -> 0 ->> 'at')::timestamptz = now() - interval '40 minutes' and (j -> 0 ->> 'received_at')::timestamptz = now());
  r := pg_temp.t(r, 'L3 y en la conversación del caso', exists (select 1 from public.alert_messages where site_id = x.s and body like 'Sahir marcó su llegada en la entrada a las %cuando ya cubría Otro.'));
  r := pg_temp.t(r, 'L4 quien cubre sigue siendo el otro', not pg_temp.llego(t) and exists (select 1 from private.cover_on_way(sup2) w where w.shift_id = t));
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'photo', true, 'at', now() - interval '40 minutes'), null, false);
  r := pg_temp.t(r, 'L5 repetir ese envío no lo duplica', j ->> 'already' = 'true' and j ->> 'photo_path' is not null and (select count(*) from private.site_entry_scans where shift_id = t) = 1);
  r := pg_temp.t(r, 'L6 quien nunca dijo que cubría sigue sin poder marcar', pg_temp.rechaza(adm, format('select public.shift_cover_arrive(%L, null, null, null, null, null, %L)', t,
    jsonb_build_object('code', c, 'at', now())), '%no está cubriendo%'));

  -- Llegó ANTES de que mandaran a otro (R17: cuenta desde que llega; R18: vale la hora del escaneo). El otro va en camino.
  -- caso: 'primero' cuenta · 'llego' el otro ya llegó · 'recibio' un guarda recibió · 'reloj' su hora no se puede comprobar · 'cancelado' después de llegar (no cuenta) · 'otro' ya llegó a cubrir otro sitio
  foreach c3 in array array['primero', 'tarde', 'cancelado', 'llego', 'recibio', 'reloj', 'otro'] loop
    update public.shift_events set happened_at = happened_at - interval '1 day' where event = 'cover_arrived' and actor_id = sup;  -- los casos anteriores ya pasaron
    x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
    insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup2, x.s, co);
    t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
    update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
    c2 := pg_temp.llave(sup);  -- su teléfono la tiene desde que dijo que cubría
    perform pg_temp.cubre(sup2, t);
    update public.shift_events set happened_at = happened_at - interval '30 minutes' where shift_id = t and event = 'covered' and covered_by = sup2;
    k := private.shift_post(t); n := 40;
    if c3 = 'tarde' then
      update public.shift_cover_eta set eta = now() - interval '5 minutes' where event_id in (select id from public.shift_events where shift_id = t);
      perform private.alert_ladder_tick();
      r := pg_temp.t(r, 'P0 el otro no llegó a su hora: el caso ya estaba en rojo', exists (select 1 from public.alerts where site_id = x.s and cover_state = 'tarde' and cover_failed and private.alert_unattended(alerts)));
    elsif c3 = 'cancelado' then update public.shifts set cancelled = true where id = t;
    elsif c3 = 'llego' then j := pg_temp.escanea(sup2, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now()));
    elsif c3 = 'recibio' then
      perform pg_temp.como(x.b); perform public.record_handover(gen_random_uuid(), x.porton, 'reception', '[]'::jsonb); execute 'reset role';
    elsif c3 = 'otro' then
      y := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(y.s); uid := pg_temp.turno(y.s, y.b);
      perform pg_temp.falta(y.s, private.shift_post(uid), y.b); perform pg_temp.como(sup);
      perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes'); execute 'reset role';
      j := pg_temp.escanea(sup, uid, null); c2 := pg_temp.llave(sup);
    end if;
    perform pg_temp.como(sup);
    j := public.shift_cover_arrive(t, null, null, null, false, c2, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - make_interval(mins => n)),
           jsonb_build_object('sent', now()) || case when c3 = 'reloj' then jsonb_build_object('good_at', now() - interval '20 minutes') else jsonb_build_object('age_s', n * 60) end);
    execute 'reset role';
    b := j ->> 'ok' = 'true' and j ->> 'late' is null and exists (select 1 from private.post_people(k) p where p.event_id is not null and p.guard_id = sup and p.since = now() - interval '40 minutes' and p.gone_since is null)
         and not exists (select 1 from private.cover_on_way(sup2) w where w.shift_id = t);
    if c3 in ('primero', 'tarde') then
      r := pg_temp.t(r, 'P1 llegó antes de que mandaran a otro: cubre desde su escaneo y el otro ya no va (' || c3 || ')', b);
      update public.shift_events set happened_at = happened_at - interval '2 hours' where shift_id = t and event = 'covered' and covered_by = sup2;
      perform private.alert_ladder_tick();
      r := pg_temp.t(r, 'P2 el caso queda cubierto a su nombre y no suena por el otro (' || c3 || ')', not exists (select 1 from public.alerts where site_id = x.s and resolved_at is null
             and (title = 'Dijo que cubría y no ha llegado' or cover_state in ('en_camino', 'tarde') or private.alert_unattended(alerts)))
        and exists (select 1 from public.alerts where site_id = x.s and cover_state = 'cubierto' and cover_name = 'Sahir'));
      r := pg_temp.t(r, 'P3 al otro se le avisa que ya no tiene que ir, y queda en el caso (' || c3 || ')', exists (select 1 from public.push_outbox where user_id = sup2 and title like '%Ya no vaya a%' and body like '%ya llegó Sahir. Usted queda libre.%' and data ->> 'site_id' = x.s::text)
        and exists (select 1 from public.alert_messages where site_id = x.s and body like 'Sahir ya estaba en el puesto desde las %'));
      if c3 = 'primero' then
        r := pg_temp.t(r, 'P4 como con señal: el otro ya no lo puede tomar', pg_temp.rechaza(sup2, format('select public.shift_cover(%L, null, null, %L, now() + interval %L)', t, 'Voy yo', '10 minutes'), 'Este turno ya no se puede cubrir%'));
        perform pg_temp.como(x.b); perform public.record_handover(gen_random_uuid(), x.porton, 'reception', '[]'::jsonb); execute 'reset role';
        r := pg_temp.t(r, 'P5 y cuando un guarda recibe el puesto, lo releva', not exists (select 1 from private.post_people(k) where event_id is not null));
      end if;
    else
      r := pg_temp.t(r, 'P6 no cuenta, pero queda con el porqué (' || c3 || ')', not b and j ->> 'late' = 'true' and exists (select 1 from private.site_entry_scans where shift_id = t and user_id = sup and late is not null)
        and case c3 when 'llego' then exists (select 1 from private.post_people(k) p where p.event_id is not null and p.guard_id = sup2)
                    when 'recibio' then not exists (select 1 from private.post_people(k) where event_id is not null)
                    when 'cancelado' then not exists (select 1 from private.post_people(k) where event_id is not null) and not exists (select 1 from private.cover_on_way(sup2) w where w.shift_id = t)
                    when 'otro' then exists (select 1 from private.post_people(private.shift_post(uid)) p where p.event_id is not null and p.guard_id = sup) and exists (select 1 from private.cover_on_way(sup2) w where w.shift_id = t)
                    else exists (select 1 from private.cover_on_way(sup2) w where w.shift_id = t) end);
    end if;
  end loop;

  -- Cancelaron el turno mientras no tenía señal
  foreach b in array array[true, false] loop
    x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
    t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
    update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
    c2 := pg_temp.llave(sup);  -- su teléfono la tiene desde que dijo que cubría
    update public.shifts set cancelled = true, updated_at = now() - interval '9 hours' where id = t;  -- la hora del navegador no decide
    update private.shift_cancellations set cancelled_at = now() - case when b then interval '10 minutes' else interval '45 minutes' end where shift_id = t;
    update public.shifts set notes = 'otra cosa', updated_at = now() where id = t;
    k := private.shift_post(t);
    perform pg_temp.como(sup);
    j := public.shift_cover_arrive(t, null, null, null, false, c2, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '40 minutes'), jsonb_build_object('sent', now()));
    execute 'reset role';
    r := pg_temp.t(r, case when b then 'L7 escaneó antes de que lo cancelaran' else 'L8 escaneó después de la cancelación' end || ': no cuenta, pero queda y se ve',
      j ->> 'late' = 'true' and not pg_temp.llego(t) and not exists (select 1 from private.post_people(k) where event_id is not null)
      and exists (select 1 from private.site_entry_scans where shift_id = t and late = 'el turno ya estaba cancelado' and happened_at = now() - interval '40 minutes'));
  end loop;

  -- El GPS lo marcó antes de que entrara el escaneo
  x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  j := pg_temp.escanea(sup, t, '{"ask":true}', 14.6);
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '40 minutes'));
  r := pg_temp.t(r, 'L9 si el GPS lo marcó antes, el escaneo también se guarda', j ->> 'already' = 'true' and exists (select 1 from private.site_entry_scans where shift_id = t and late is null));

  -- Reloj del teléfono 30 min atrasado
  x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '35 minutes', 'last', jsonb_build_object('lat', 14.65, 'lng', -90.5, 'acc', 10, 'at', now() - interval '15 minutes')),
    null, true, false, jsonb_build_object('sent', now() - interval '30 minutes'));
  r := pg_temp.t(r, 'R1 un reloj atrasado se corrige: escaneó hace 5 min', (select happened_at = now() - interval '5 minutes' from public.shift_events where shift_id = t and event = 'cover_arrived'));
  r := pg_temp.t(r, 'R2 y no sale "La llegada no cuadra" por culpa del reloj', pg_temp.alertas(x.s, 'La llegada no cuadra') = 0);
  r := pg_temp.t(r, 'R3 una sola regla: ni recortada ni del futuro; con el contador vale lo que pasó; un reloj equivocado al enviar se corrige',
    pg_temp.decide(now() - interval '3 days', jsonb_build_object('age_s', 259200)) = (now() - interval '3 days', true)
    and pg_temp.decide(now() + interval '1 hour') = (now(), false)
    and pg_temp.decide(now() - interval '20 hours', '{"age_s":600}') = (now() - interval '10 minutes', true)
    and pg_temp.decide(now() + interval '9 hours', '{"age_s":600}') = (now() - interval '10 minutes', true)
    and pg_temp.decide(now() - interval '3 hours', '{"age_s":10805}') = (now() - interval '3 hours', true)
    and pg_temp.decide(now() - interval '30 minutes', jsonb_build_object('sent', now() - interval '30 minutes')) = (now(), true));
  r := pg_temp.t(r, 'R4 sin contador: vale si es después de la última vez que se vio bien su reloj; si no, la hora en que llegó y "por revisar"',
    pg_temp.decide(now() - interval '5 hours', jsonb_build_object('sent', now(), 'good_at', now() - interval '6 hours')) = (now() - interval '5 hours', true)
    and pg_temp.decide(now() - interval '5 hours', jsonb_build_object('sent', now(), 'good_at', now() - interval '4 hours')) = (now(), false)
    and pg_temp.decide(now() - interval '100 minutes') = (now() - interval '100 minutes', true) and pg_temp.decide(now() - interval '3 hours') = (now(), false));

  -- Cubrir: tocó hace 10 min con el reloj 3 h o 20 h atrasado, y Android lo corrigió antes de enviar
  foreach n in array array[3, 20] loop
    foreach b in array array[true, false] loop
      x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
      t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
      update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
      j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - make_interval(hours => n, mins => 10),
             'last', jsonb_build_object('lat', 14.8, 'lng', -90.5, 'acc', 10, 'at', now() - make_interval(hours => n, mins => 11))),
             null, true, false, jsonb_build_object('sent', now()) || case when b then '{"age_s":600}'::jsonb else '{}' end);
      r := pg_temp.t(r, 'R5 cubrir con el reloj ' || n || ' h atrás, ya corregido' || case when b then ': la hora es la del toque' else ' y el teléfono reiniciado: la hora en que llegó, marcada' end,
        (select happened_at = now() - case when b then interval '10 minutes' else interval '0' end from public.shift_events where shift_id = t and event = 'cover_arrived')
        and (select clock_bad = not b from private.site_entry_scans where shift_id = t) and pg_temp.alertas(x.s, 'La llegada no cuadra') = 0);
    end loop;
  end loop;

  -- ═══ Iniciar turno ═══
  foreach b in array array[false, true] loop
    insert into public.company_shift_rules (company_id, strict_start, strict_end) values (co, b, true)
      on conflict (company_id) do update set strict_start = excluded.strict_start;
    c2 := case when b then ' (inicio estricto)' else ' (inicio normal)' end;
    x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
    r := pg_temp.t(r, 'I1 un QR equivocado no inicia' || c2, pg_temp.rechaza(x.b, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, null, null, null, null, now(), null, null, %L)',
      x.s, 'shift_start', 'password_fallback', '{"code":"ABCDEF0123456789ABCD"}'), '%no es el de la entrada%'));
    v := pg_temp.empieza(x.b, x.s, jsonb_build_object('code', c));
    r := pg_temp.t(r, 'I2 con el QR inicia sin selfie, sin GPS y sin observación' || c2, v.within_perimeter and not v.flagged and v.location_state is null);
    update public.shift_verifications set happened_at = now() - interval '11 minutes' where id = v.id;
    perform private.shift_location_tick();
    r := pg_temp.t(r, 'I3 a los 11 min no hay ninguna alerta del inicio' || c2, not exists (select 1 from public.alerts where site_id = x.s and guard_id = x.b and source in ('verification', 'other')));
    perform pg_temp.como(adm); j := public.shift_entry_scans(pg_temp.turno(x.s, x.b)); execute 'reset role';
    r := pg_temp.t(r, 'I4 el administrador lo ve en el turno' || c2, j -> 0 ->> 'what' = 'start' and j -> 0 ->> 'place' = 'sin ubicación');
    perform pg_temp.como(x.b); perform public.record_handover(gen_random_uuid(), x.porton, 'reception', '[]'::jsonb); execute 'reset role';
    r := pg_temp.t(r, 'I5 y C24 (docs/disenos/entra-quien-tiene-turno.md) con el QR en vez del GPS, recibe el puesto de su turno' || c2, private.guard_duty_now(x.b) ->> 'post_id' = x.porton::text);
    r := pg_temp.t(r, 'I6 "Sigo en el puesto" sin GPS y sin foto no se acepta: no hay prueba' || c2,
      pg_temp.rechaza(x.b, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, null, null, null, null, now())', x.s, 'shift_start', 'password_fallback'), 'sin ubicación: tome una selfie%')
      and pg_temp.rechaza(x.b, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, 14.7, -90.5, null, null, now(), null, 10)', x.s, 'shift_start', 'password_fallback'), 'sin ubicación: tome una selfie%'));
    v := pg_temp.empieza(x.b, x.s, jsonb_build_object('stay', true, 'last', jsonb_build_object('lat', 14.7, 'lng', -90.5, 'acc', 10, 'at', now() - interval '3 minutes')), true);
    select * into al from public.alerts where source = 'verification' and source_id = v.id;
    r := pg_temp.t(r, 'I10 con su foto vale sin pedir QR, queda "sin ubicación" y avisa con la foto y la última ubicación' || c2, not v.within_perimeter and v.location_state = 'pending'
      and al.severity = 'orange' and al.photo_path = v.photo_path and al.detail like '%última ubicación a 11.% km, hace 3 min%revise la foto%' and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 0);
    v := pg_temp.empieza(x.b, x.s, null, true, 14.7);
    r := pg_temp.t(r, 'I11 una ubicación lejana que no dice nada se conserva: distancia guardada, sin decir que estaba dentro' || c2, not v.within_perimeter and v.distance_m > 11000 and v.flag_reason like 'sin GPS%');
    perform pg_temp.le_toca(x.c, x.garita);
    v := pg_temp.empieza(x.c, x.s, null, true);
    r := pg_temp.t(r, 'I7 app anterior: inicia con la naranja de "no sabe escanear", una sola' || c2, v.within_perimeter and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 1
      and not exists (select 1 from public.alerts where source_id = v.id));
    r := pg_temp.t(r, 'I8 con ubicación falsa no inicia' || c2, pg_temp.rechaza(x.d, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, null, null, null, null, now(), null, null, %L)',
      x.s, 'shift_start', 'password_fallback', jsonb_build_object('code', c, 'mocked', true)), '%ubicación falsa%'));
    perform pg_temp.le_toca(x.d, x.porton);
    v := pg_temp.empieza(x.d, x.s, null, false, 14.6);
    r := pg_temp.t(r, 'I9 con el GPS adentro no hace falta escanear' || c2, v.within_perimeter and v.distance_m is not null and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 1);

    -- Una buena y lejos, con "Guarda fuera del puesto" encendida
    x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s, false); c := pg_temp.qr(adm, x.s);
    r := pg_temp.t(r, 'I12 buena y a 22 km no inicia ni con el QR bueno (R18)' || c2, pg_temp.rechaza(x.b, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, 14.8, -90.5, null, null, now(), null, 10, %L)',
      x.s, 'shift_start', 'password_fallback', jsonb_build_object('code', c)), 'fuera del perímetro del sitio (a 22%'));

    -- Sin internet: la hora del turno es la del escaneo
    x := pg_temp.sitio(co, sup, 60, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s); t := pg_temp.turno(x.s, x.b);
    perform private.start_tick();
    n := (select count(*) from public.alerts where site_id = x.s and guard_id = x.b and source = 'late_start' and resolved_at is null);
    v := pg_temp.empieza(x.b, x.s, jsonb_build_object('code', c), false, null, gen_random_uuid(), now() - interval '55 minutes');
    j := private.shift_facts(t);
    r := pg_temp.t(r, 'I13 escaneó a tiempo y se envió 55 min después: el turno dice la hora del escaneo y no lo da por tarde' || c2, (j ->> 'arrived_at')::timestamptz = now() - interval '55 minutes'
      and j ->> 'late_min' = '0' and v.offline and v.happened_at = now() - interval '55 minutes' and (select happened_at from private.site_entry_scans where user_id = x.b) = v.happened_at);
    r := pg_temp.t(r, 'I14 y los avisos de que no había iniciado, que nacieron mientras tanto, terminan' || c2, n > 0
      and (select count(*) from public.alerts a where a.site_id = x.s and a.guard_id = x.b and a.source = 'late_start' and a.resolved_at is null and not (a.post_id is not null and private.case_post_empty(a))) = 0);
    perform pg_temp.le_toca(x.c, x.garita);
    v := pg_temp.empieza(x.c, x.s, jsonb_build_object('photo', true), true);
    perform pg_temp.como(adm); j := public.site_entry_scans(x.s); execute 'reset role';
    r := pg_temp.t(r, 'I15 quien inició con foto se ve en la tarjeta del sitio, con su turno: ya nadie inicia sin uno' || c2, exists (select 1 from jsonb_array_elements(j) q
      where q ->> 'name' = 'Guarda C' and q ->> 'no_shift' = 'false' and q ->> 'photo_path' = v.photo_path));
    r := pg_temp.t(r, 'I16 esa lista es solo del administrador' || c2, pg_temp.rechaza(sup, format('select public.site_entry_scans(%L)', x.s), 'no autorizado')
      and pg_temp.rechaza(ajeno, format('select public.site_entry_scans(%L)', x.s), 'no autorizado'));

    -- El reloj del teléfono iba n horas atrás al iniciar y Android lo corrigió antes de enviar. Turno que empezó hace 40 min.
    foreach n in array array[3, 20] loop
      foreach b2 in array array[true, false] loop   -- con el contador del teléfono, o reiniciado (sin él)
        c3 := ' · reloj ' || n || ' h atrás' || case when b2 then '' else ', teléfono reiniciado' end || c2;
        ck := jsonb_build_object('sent', now(), 'good_at', now() - interval '2 hours') || case when b2 then '{"age_s":60}'::jsonb else '{}' end;
        -- a) sitio sin puestos
        x := pg_temp.sitio(co, sup, 40, true);
        -- Un turno viejo, de antes de que la base exigiera el puesto.
        set local session_replication_role = replica; update public.shifts set post_id = null where site_id = x.s; set local session_replication_role = origin;
        delete from public.post_handovers where site_id = x.s; delete from public.site_posts where site_id = x.s;
        t := pg_temp.turno(x.s, x.b); perform private.start_tick();
        r := pg_temp.t(r, 'K1 sin puestos nadie inicia: no hay turno de ningún puesto, y se le dice a quién llamar' || c3, pg_temp.rechaza(x.b,
          format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, 14.6, -90.5, null, null, %L, null, 10, null, %L)', x.s, 'shift_start', 'password_fallback',
            now() - make_interval(hours => n, mins => 1), ck), 'No tiene turnos asignados en Sitio %. Por favor llame a su supervisor.')
          and not exists (select 1 from public.shift_verifications where guard_id = x.b) and private.shift_facts(t) ->> 'arrived_at' is null);
        -- b) turno doble: "Sigo en el puesto"
        x := pg_temp.sitio(co, sup, 40, true);
        insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.garita, x.a, now() - interval '40 minutes', now() + interval '7 hours') returning id into t;
        perform private.start_tick();
        v := pg_temp.empieza(x.a, x.s, null, false, 14.6, gen_random_uuid(), now() - make_interval(hours => n, mins => 1), ck);
        if not b2 then  -- esa hora sin comprobar cae en su primer turno: el segundo lo sigue pidiendo, y con el reloj ya bueno cuenta
          r := pg_temp.t(r, 'K3 turno doble: una hora sin comprobar de su primer turno no inicia el segundo' || c3, private.shift_state(t) ->> 'arrived_at' is null);
          v := pg_temp.empieza(x.a, x.s, null, false, 14.6, gen_random_uuid(), now(), jsonb_build_object('sent', now(), 'good_at', now()));
        end if;
        perform private.start_tick(); j := private.shift_state(t);
        r := pg_temp.t(r, 'K3 turno doble: cuenta para el segundo turno, sin avisos abiertos' || c3, (j ->> 'arrived_at')::timestamptz >= now() - interval '1 minute' and not exists (
          select 1 from public.alerts where site_id = x.s and guard_id = x.a and source = 'late_start' and resolved_at is null and reviewed_at is null));
        -- c) inicia y recibe el puesto
        x := pg_temp.sitio(co, sup, 40, true); t := pg_temp.turno(x.s, x.b); perform private.start_tick();
        -- Una hora que no se puede comprobar decide si entra (entra quien tiene turno): esa cae antes de su turno. El reloj ya se corrigió: toca otra vez y entra.
        if not b2 then
          r := pg_temp.t(r, 'K2 hora sin comprobar de antes de su turno: no entra' || c3, pg_temp.rechaza(x.b,
            format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, 14.6, -90.5, null, null, %L, null, 10, null, %L)', x.s, 'shift_start', 'password_fallback',
              now() - make_interval(hours => n, mins => 1), ck), 'Su turno en Portón empieza a la%'));  -- "a la" de 1:00 a 1:59, "a las" el resto del día
          ck := jsonb_build_object('sent', now(), 'good_at', now());
        end if;
        v := pg_temp.empieza(x.b, x.s, null, false, 14.6, gen_random_uuid(), now() - case when b2 then make_interval(hours => n, mins => 1) else '0' end, ck); j := private.shift_state(t);
        r := pg_temp.t(r, 'K2 entra, y sin "Reloj por revisar"' || c3, not (j ->> 'clock_flag')::boolean and (j ->> 'state') <> 'reloj_revisar');
        perform pg_temp.como(x.b); perform public.record_handover(p_client_id => gen_random_uuid(), p_post_id => x.porton, p_kind => 'reception', p_items => '[]'::jsonb,
          p_orders_seen => true, p_lat => 14.6, p_lng => -90.5, p_happened_at => now() - case when b2 then make_interval(hours => n) else '0' end, p_clock => ck); execute 'reset role';
        perform private.start_tick(); j := private.shift_state(t);
        r := pg_temp.t(r, 'K4 con puesto y recepción: también' || c3, (j ->> 'arrived_at')::timestamptz >= now() - interval '1 minute' and not exists (
          select 1 from public.alerts where site_id = x.s and guard_id = x.b and source = 'late_start' and resolved_at is null and reviewed_at is null));
      end loop;
    end loop;
    -- El inicio de verdad de ayer, que llega hoy, es de ayer: el aviso de hoy no se toca. Con el contador, y reiniciado con el reloj visto bien antes.
    foreach b2 in array array[true, false] loop
      x := pg_temp.sitio(co, sup, 40, true); t := pg_temp.turno(x.s, x.b);
      insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.porton, x.b, now() - interval '20 hours', now() - interval '12 hours') returning id into k;
      perform private.start_tick();
      n := (select count(*) from public.alerts where site_id = x.s and guard_id = x.b and source = 'late_start' and resolved_at is null);
      v := pg_temp.empieza(x.b, x.s, null, false, 14.6, gen_random_uuid(), now() - interval '20 hours',
        jsonb_build_object('sent', now(), 'good_at', now() - interval '21 hours') || case when b2 then '{"age_s":72000}'::jsonb else '{}' end);
      r := pg_temp.t(r, 'K5 el inicio de ayer que llega hoy queda en el turno de ayer' || case when b2 then '' else ' (reiniciado)' end || c2,
        (private.shift_facts(k) ->> 'arrived_at')::timestamptz = now() - interval '20 hours' and private.shift_facts(t) ->> 'arrived_at' is null
        and n > 0 and exists (select 1 from public.alerts where site_id = x.s and guard_id = x.b and source = 'late_start' and resolved_at is null));
    end loop;
  end loop;

  -- ═══ Donde nada cambia, y el hueco de los 10 minutos (sigue el inicio estricto) ═══
  x := pg_temp.sitio(co, sup, 20, true);
  v := pg_temp.empieza(x.b, x.s, null, true);
  update public.shift_verifications set happened_at = now() - interval '11 minutes' where id = v.id;
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'H1 sitio con GPS: la selfie sin ubicación sigue dando la roja a los 10 min', pg_temp.alertas(x.s, 'Inicio de turno sin ubicación (10 min)') = 1);
  -- Con GPS y solo "Guarda fuera del puesto" apagada: la roja de "fuera" del inicio (R5) sigue.
  x := pg_temp.sitio(co, sup, 20, true);
  insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values (co, x.s, 'outside', 60, 600, false);
  v := pg_temp.empieza(x.b, x.s, null, true);
  update public.shift_verifications set happened_at = now() - interval '30 minutes' where id = v.id;
  insert into public.guard_beats (id, company_id, guard_id, site_id, happened_at, inside_site, distance_m) values (gen_random_uuid(), co, x.b, x.s, now() - interval '25 minutes', false, 5000);
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'H6 sitio con GPS: su primera ubicación a 5 km sigue dando la roja', pg_temp.alertas(x.s, 'Inicio de turno fuera del perímetro') = 1);
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s);
  v := pg_temp.empieza(x.b, x.s, null, true);
  update public.shift_verifications set happened_at = now() - interval '11 minutes' where id = v.id;
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'H2 sitio sin GPS y sin QR: la selfie ya no da la roja', v.location_state = 'pending' and pg_temp.alertas(x.s, 'Inicio de turno sin ubicación (10 min)') = 0);
  insert into public.guard_beats (id, company_id, guard_id, site_id, happened_at, inside_site, distance_m) values
    (gen_random_uuid(), co, x.b, x.s, now() - interval '9 minutes', false, 5000);
  perform private.shift_location_tick();
  b := pg_temp.alertas(x.s, 'Inicio de turno fuera del perímetro') = 0;
  insert into public.guard_beats (id, company_id, guard_id, site_id, happened_at, inside_site, distance_m) values (gen_random_uuid(), co, x.b, x.s, now() - interval '5 minutes', true, 10);
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'H5 ahí una ubicación lejana no dice nada, y la primera que lo pone adentro confirma el turno', b and (select location_state from public.shift_verifications where id = v.id) = 'confirmed');
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  j := pg_temp.escanea(sup, t, null);
  r := pg_temp.t(r, 'H3 sin QR creado, el botón de siempre vale sin naranja', pg_temp.llego(t) and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 0
    and (select via = 'manual' from public.shift_events where shift_id = t and event = 'cover_arrived'));
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  update public.site_presence_timing set enabled = true where site_id = x.s and kind = 'gps';
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t);
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c));
  perform pg_temp.como(x.b); 
  r := pg_temp.t(r, 'H4 si vuelven a encender la alerta de GPS, el QR deja de servir', j ->> 'message' like '%exige GPS%' and public.my_entry_qr() = '{}');
  execute 'reset role';
  raise exception E'\nINFORME:%', r;
end $$;

-- Tercera vuelta del revisor del PR 213: quien iba a cubrir por el PUESTO (sin turno cargado) y llegó sin señal ANTES de
-- que lo cambiaran conserva el puesto, igual que quien cubría un turno (L4, P0 a P6). Con el commit 26c64d5 se le decía
-- "el turno ya estaba cancelado: usted no está cubriendo".
rollback to savepoint inicio;
do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); uid uuid;
  x record; j jsonb; r text := ''; c text; c2 text; t uuid; t2 uuid;
begin
  perform set_config('request.jwt.claims', '{}', true);  -- el bloque anterior terminó hablando como otra persona
  insert into public.companies (id, name) values (co, 'Empresa QR por puesto');
  foreach uid in array array[adm, sup, sup2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values (adm, co, 'company_admin', 'Josselyn', adm || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Sahir', sup || '@prueba.invalid'), (sup2, co, 'supervisor', 'Otro', sup2 || '@prueba.invalid');
  x := pg_temp.sitio(co, sup, 60, false); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup2, x.s, co);
  update public.shifts set cancelled = true where site_id = x.s;  -- solo queda el puesto vacío, sin turno
  perform pg_temp.falta(x.s, x.garita);
  perform pg_temp.como(sup);
  t := public.site_cover_open(x.s, null, now() + interval '4 hours', 'Voy yo', now() + interval '10 minutes', x.garita);
  execute 'reset role';
  update public.shifts set starts_at = starts_at - interval '50 minutes' where id = t;
  update public.shift_events set happened_at = happened_at - interval '50 minutes', cover_from = cover_from - interval '50 minutes'
   where shift_id = t and event = 'covered';
  update public.shift_cover_eta set eta = now() + interval '5 minutes' where event_id in (select id from public.shift_events where shift_id = t);
  c2 := pg_temp.llave(sup);
  -- Sahir escaneó hace 40 min sin señal; hace un momento el otro supervisor lo cambia por él mismo.
  perform pg_temp.como(sup2);
  t2 := public.site_cover_open(x.s, null, now() + interval '4 hours', 'Voy yo', now() + interval '10 minutes', x.garita, true);
  execute 'reset role';
  r := pg_temp.t(r, 'P7a cambiar a quien iba por el puesto no abre otro turno: el de cobertura pasa a quien va ahora',
    t2 = t and (select guard_id from public.shifts where id = t) = sup2 and exists (select 1 from private.cover_on_way(sup2) w where w.shift_id = t)
    and (select count(*) from public.push_outbox o where o.user_id = sup and o.dedupe_key like 'cover_off:%') = 1);
  perform pg_temp.como(sup);
  j := public.shift_cover_arrive(t, null, null, null, false, c2, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '40 minutes'),
                                 jsonb_build_object('sent', now(), 'age_s', 2400));
  execute 'reset role';
  r := pg_temp.t(r, 'P7b entra el escaneo de quien había llegado antes del cambio: se queda él (' || j::text || ')',
    (j ->> 'ok')::boolean and j ->> 'late' is null and exists (select 1 from private.post_people(x.garita) p where p.event_id is not null and p.guard_id = sup));
  r := pg_temp.t(r, 'P7c al otro se le avisa que ya no tiene que ir, deja de salirle y el turno de cobertura vuelve a quien se queda',
    not exists (select 1 from private.cover_on_way(sup2))
    and (select count(*) from public.push_outbox o where o.user_id = sup2 and o.dedupe_key like 'cover_off:%') = 1
    and (select guard_id from public.shifts where id = t) = sup);
  raise exception E'\nINFORME:%', r;
end $$;

