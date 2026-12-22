-- Prueba (contrato de turnos v1.9, R18): llegada con QR en sitios sin GPS. Quién ve el QR, llegar a cubrir, iniciar turno, QR
-- equivocado, viejo o dañado, sin internet, app anterior, ubicación falsa o imposible, y los sitios donde nada cambia.
-- Se deshace sola (INFORME). Todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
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
  insert into public.alerts (company_id, site_id, post_id, source, severity, title, detail)
  select s.company_id, s.id, p_post, 'relief', 'red', 'Puesto sin guarda', 'Prueba' from public.sites s
   where s.id = p_site and not private.cover_allowed(p_site, p_post, p_guard) $f$;
create function pg_temp.cubre(quien uuid, p_shift uuid) returns void language plpgsql as $f$
begin
  -- Todos los sitios de esta prueba están en el mismo punto: lo que dejó "en camino" en otro caso no debe llegar con este.
  update public.shifts set cancelled = true where id in (select w.shift_id from private.cover_on_way(quien) w) and id <> p_shift;
  perform pg_temp.falta(sh.site_id, private.shift_post(sh.id), sh.guard_id) from public.shifts sh where sh.id = p_shift;
  perform pg_temp.como(quien);
  perform public.shift_cover(p_shift, null, null, 'Voy yo', case when (select starts_at from public.shifts where id = p_shift) <= now() then now() + interval '10 minutes' end);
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
create function pg_temp.escanea(quien uuid, p_shift uuid, p_entry jsonb, p_lat double precision default null, p_app boolean default true, p_falsa boolean default false)
returns jsonb language plpgsql as $f$
declare j jsonb; k text := case when p_app then pg_temp.llave(quien) end;
begin
  perform pg_temp.como(quien);
  j := public.shift_cover_arrive(p_shift, p_lat, case when p_lat is not null then -90.5 end, case when p_lat is not null then 10 end, p_falsa, k, p_entry);
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.empieza(quien uuid, p_site uuid, p_entry jsonb, p_foto boolean default false, p_lat double precision default null, p_id uuid default gen_random_uuid())
returns public.shift_verifications language plpgsql as $f$
declare v public.shift_verifications; st public.sites;
begin
  select * into st from public.sites where id = p_site;
  perform pg_temp.como(quien);
  perform public.record_verification(p_id, p_site, null, 'shift_start', 'password_fallback', null, null, p_lat, case when p_lat is not null then -90.5 end, null,
    case when p_foto then st.company_id || '/' || st.id || '/' || p_id || '.jpg' end, now(), null, 10, p_entry);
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

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); ajeno uuid := gen_random_uuid();
  uid uuid; x record; y record; j jsonb; r text := ''; c text; c2 text; t uuid; v public.shift_verifications; e uuid; al public.alerts; b boolean; k uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa QR'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, sup, ajeno] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values (adm, co, 'company_admin', 'Josselyn', adm || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Sahir', sup || '@prueba.invalid'), (ajeno, co2, 'company_admin', 'Ajeno', ajeno || '@prueba.invalid');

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
  r := pg_temp.t(r, 'C5 cuenta como el guarda del puesto y la roja termina', exists (select 1 from private.post_cover(private.shift_post(t)) p where p.user_id = sup)
    and not exists (select 1 from public.alerts a where a.site_id = x.s and a.severity = 'red' and private.relief_case_open(a)));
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
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', gen_random_uuid(), 'code', c, 'at', now() - interval '15 minutes'));
  r := pg_temp.t(r, 'V2 escaneado antes del cambio y enviado después, sí', j ->> 'ok' = 'true' and pg_temp.llego(t));

  -- No puedo leer el QR
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s); c := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b); perform pg_temp.cubre(sup, t); e := gen_random_uuid();
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'photo', true));
  select * into al from public.alerts where site_id = x.s and title = 'Llegó sin leer el QR';
  r := pg_temp.t(r, 'N1 la llegada vale y dice dónde subir la foto', j ->> 'ok' = 'true' and pg_temp.llego(t) and j ->> 'photo_path' = co || '/' || x.s || '/' || e || '.jpg');
  r := pg_temp.t(r, 'N2 naranja con la foto, sin escalera', al.severity = 'orange' and al.photo_path = j ->> 'photo_path' and private.alert_once(al) and al.detail like 'Sahir llegó a cubrir a las%');
  r := pg_temp.t(r, 'N3 avisa al administrador, no al supervisor que llegó', pg_temp.avisos(adm, x.s, 'Llegó sin leer el QR') = 1 and pg_temp.avisos(sup, x.s, 'Llegó sin leer el QR') = 0);
  r := pg_temp.t(r, 'N4 el supervisor no la puede cerrar', pg_temp.rechaza(sup, format('select public.case_close(%L, %L, null, %L)', al.id, 'justified', 'todo bien'), '%solo lo cierra el administrador%'));
  perform pg_temp.como(sup); b := private.can_upload_incident_photo(j ->> 'photo_path'); execute 'reset role';
  perform pg_temp.como(x.a); b := b and not private.can_upload_incident_photo(j ->> 'photo_path'); execute 'reset role';
  r := pg_temp.t(r, 'N5 solo quien llegó sube esa foto', b);
  j := pg_temp.escanea(sup, t, jsonb_build_object('id', e, 'photo', true));
  r := pg_temp.t(r, 'N6 si se cortó antes de subirla, al repetir la vuelve a pedir', j ->> 'already' = 'true' and j ->> 'photo_path' like '%' || e || '.jpg');
  v := pg_temp.empieza(x.c, x.s, '{}'::jsonb);
  select * into al from public.alerts where id = al.id;
  r := pg_temp.t(r, 'N7 otra llegada con el mismo QR dañado se suma a la abierta', v.within_perimeter and al.repeat_count = 1 and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 1
    and exists (select 1 from public.alert_messages where alert_id = al.id and body like 'Otra vez: Guarda C inició turno%no hay foto%'));
  perform pg_temp.como(adm); perform public.case_close(al.id, 'justified', null, 'QR cambiado'); execute 'reset role';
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
  r := pg_temp.t(r, 'S2 y los 40 min sin internet no lo dan por ido: su teléfono acaba de hablar', exists (select 1 from private.post_cover(private.shift_post(t)) p where p.user_id = sup and p.left_at is null));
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
  r := pg_temp.t(r, 'S3 si la cobertura terminó antes del envío, no se pierde: queda en el historial', j ->> 'late' = 'true'
    and exists (select 1 from public.shift_events where shift_id = t and event = 'cover_arrival_failed' and reason like 'Marcó la llegada en la entrada%'));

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
    r := pg_temp.t(r, 'I5 recibe el puesto' || c2, private.guard_duty_now(x.b) ->> 'post_id' = x.porton::text);
    v := pg_temp.empieza(x.b, x.s, null, true);
    r := pg_temp.t(r, 'I6 "Sigo en el puesto" no pide QR: ya estaba adentro' || c2, v.within_perimeter and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 0);
    v := pg_temp.empieza(x.c, x.s, null, true);
    r := pg_temp.t(r, 'I7 app anterior: inicia con la naranja de "no sabe escanear", una sola' || c2, v.within_perimeter and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 1
      and not exists (select 1 from public.alerts where source_id = v.id));
    r := pg_temp.t(r, 'I8 con ubicación falsa no inicia' || c2, pg_temp.rechaza(x.d, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, null, null, null, null, now(), null, null, %L)',
      x.s, 'shift_start', 'password_fallback', jsonb_build_object('code', c, 'mocked', true)), '%ubicación falsa%'));
    v := pg_temp.empieza(x.d, x.s, null, false, 14.6);
    r := pg_temp.t(r, 'I9 con el GPS adentro no hace falta escanear' || c2, v.within_perimeter and v.distance_m is not null and pg_temp.alertas(x.s, 'Llegó sin leer el QR') = 1);
  end loop;

  -- ═══ Donde nada cambia, y el hueco de los 10 minutos (sigue el inicio estricto) ═══
  x := pg_temp.sitio(co, sup, 20, true);
  v := pg_temp.empieza(x.b, x.s, null, true);
  update public.shift_verifications set happened_at = now() - interval '11 minutes' where id = v.id;
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'H1 sitio con GPS: la selfie sin ubicación sigue dando la roja a los 10 min', pg_temp.alertas(x.s, 'Inicio de turno sin ubicación (10 min)') = 1);
  x := pg_temp.sitio(co, sup, 20, true); perform pg_temp.sin_gps(x.s);
  v := pg_temp.empieza(x.b, x.s, null, true);
  update public.shift_verifications set happened_at = now() - interval '11 minutes' where id = v.id;
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'H2 sitio sin GPS y sin QR: la selfie ya no da la roja', v.location_state = 'pending' and pg_temp.alertas(x.s, 'Inicio de turno sin ubicación (10 min)') = 0);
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
