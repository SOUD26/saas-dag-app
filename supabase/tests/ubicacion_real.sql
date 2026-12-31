-- La ubicación real del guarda: private.track_*, private.zone_quality, private.place_advice, public.guard_track_send, public.guard_place y
-- public.round_path. Casos C501 a C555 de docs/disenos/ubicacion-real-del-guarda.md; los de dos conexiones están en
-- dos_conexiones/ubicacion_dos_envios.sh y los del teléfono, en Kotlin.
-- Datos propios; termina en error con el INFORME y todo se deshace. Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
create type pg_temp.escena as (co uuid, s uuid, p uuid, g uuid, tel uuid, llave text);

create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_client uuid default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username, client_id)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(u::text, 8) end, p_client);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.pide(quien uuid, orden text) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.as_user(quien);
  begin execute orden into j; exception when insufficient_privilege then j := '"no"'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;

create function pg_temp.guarda(e pg_temp.escena, nombre text default 'Beto', sitio uuid default null) returns pg_temp.escena language plpgsql as $f$
begin
  e.g := pg_temp.mk('guard', e.co, nombre); e.tel := gen_random_uuid(); e.llave := 'llave-' || e.g;
  insert into public.guard_sites (guard_id, site_id, company_id) values (e.g, coalesce(sitio, e.s), e.co);
  insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key) values (encode(extensions.digest(e.llave, 'sha256'), 'hex'), e.g, e.co, e.tel);
  insert into private.guard_track_notice (guard_id, version, accepted_at) values (e.g, 1, now());
  return e;
end $f$;
create function pg_temp.nueva(modulo boolean default true) returns pg_temp.escena language plpgsql as $f$
declare e pg_temp.escena;
begin
  e.co := gen_random_uuid(); e.s := gen_random_uuid(); e.p := gen_random_uuid();
  insert into public.companies (id, name) values (e.co, 'Ubica ' || left(e.co::text, 8));
  insert into public.company_modules (company_id, module, enabled) select e.co, k.key, k.key <> 'ubicacion' or modulo from public.modules k where not k.always_on
    on conflict (company_id, module) do update set enabled = excluded.enabled;
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (e.s, e.co, 'Sitio', 14.6, -90.5, 100);
  insert into public.site_posts (id, company_id, site_id, name) values (e.p, e.co, e.s, 'Garita');
  return pg_temp.guarda(e, 'Marvin');
end $f$;
-- Recibe o entrega a la hora del toque; [llego] es cuando lo supo la base.
create function pg_temp.releva(e pg_temp.escena, clase text, toque interval, llego interval default null, puesto uuid default null) returns uuid language sql as $f$
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, result, happened_at, created_at, offline)
  values (gen_random_uuid(), e.co, e.s, coalesce(puesto, e.p), clase, e.g, 'ok', now() - toque, now() - coalesce(llego, toque), llego is not null) returning id $f$;
create function pg_temp.turno(e pg_temp.escena, de interval, a interval) returns uuid language sql as $f$
  insert into public.shifts (id, company_id, site_id, guard_id, post_id, starts_at, ends_at) values (gen_random_uuid(), e.co, e.s, e.g, e.p, now() - de, now() - a) returning id $f$;
create function pg_temp.late(e pg_temp.escena, hace interval, tel uuid default null) returns void language sql as $f$
  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, phone_key, perms) values (gen_random_uuid(), e.g, e.co, e.s, now() - hace, coalesce(tel, e.tel), '{}') $f$;
create function pg_temp.presente(e pg_temp.escena, hace interval) returns void language sql as $f$
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, perms) values (e.g, e.co, e.s, now() - hace, now() - hace, '{}')
  on conflict (guard_id) do update set happened_at = excluded.happened_at, last_beat_at = excluded.last_beat_at $f$;
-- Una lectura a [n] metros al norte y [o] al este del centro del sitio, tomada hace [hace]. Sin n, el GPS no dio ubicación.
create function pg_temp.lee(hace interval, n float, o float default 0, margen float default 10, mas jsonb default '{}') returns jsonb language sql volatile as $f$
  select jsonb_build_object('id', gen_random_uuid(), 'at', now() - hace, 'age_s', extract(epoch from hace), 'net', 'con', 'carrier', 'Tigo', 'bars', 4)
      || case when n is null then '{}' else jsonb_build_object('lat', 14.6 + n / 111194.93, 'lng', -90.5 + o / (111194.93 * cos(radians(14.6))), 'acc', margen) end || mas $f$;
create function pg_temp.manda(e pg_temp.escena, l jsonb) returns jsonb language sql as $f$
  select public.guard_track_send(e.llave, 1, case jsonb_typeof(l) when 'array' then l else jsonb_build_array(l) end, now()) $f$;
-- Lo que contestó de cada una, en orden de hora.
create function pg_temp.dice(e pg_temp.escena, variadic l jsonb[]) returns text language plpgsql as $f$
declare j jsonb := pg_temp.manda(e, to_jsonb(l)) -> 'lecturas';
begin return (select string_agg(j ->> (x ->> 'id'), ',' order by n) from unnest(l) with ordinality y(x, n)); end $f$;
create function pg_temp.hay(e pg_temp.escena) returns bigint language sql as $f$ select count(*) from private.guard_track g where g.guard_id = e.g $f$;
create function pg_temp.orden(e pg_temp.escena) returns jsonb language sql as $f$ select private.track_mode(e.g) $f$;
create function pg_temp.min_de(j jsonb) returns numeric language sql as $f$ select round(extract(epoch from (j ->> 'hasta')::timestamptz - now()) / 60) $f$;
-- Dos puntos sin lugar: la base no abre una ronda sin puntos (PR 268).
create function pg_temp.puntos(e pg_temp.escena, puesto uuid) returns void language sql as $f$
  insert into public.patrol_points (company_id, site_id, post_id, name, code, sort_order) select e.co, e.s, puesto, 'Punto ' || i, 'DAG1:' || gen_random_uuid(), i from generate_series(1, 2) i
   where not exists (select 1 from private.patrol_points_for(e.s, puesto, puesto is not null)) $f$;
create function pg_temp.ronda(e pg_temp.escena, desde interval, hasta interval, puesto uuid) returns uuid language sql as $f$
  select pg_temp.puntos(e, puesto);
  insert into public.patrol_rounds (id, company_id, site_id, post_id, zoned, due_at, expires_at, points_total, status)
  values (gen_random_uuid(), e.co, e.s, puesto, puesto is not null, now() - desde, now() - hasta, 2, 'pending') returning id $f$;
create function pg_temp.lugar(e pg_temp.escena, adm uuid) returns jsonb language sql as $f$ select pg_temp.pide(adm, format('select public.guard_place(%L, %L)', e.g, e.s)) $f$;
create function pg_temp.camino(adm uuid, ronda uuid) returns jsonb language sql as $f$ select pg_temp.pide(adm, format('select public.round_path(%L)', ronda)) $f$;
-- [cuantas] lecturas de otro guarda en un lugar, repartidas en [dias] días; las primeras [malas] fallan.
create function pg_temp.zona(e pg_temp.escena, n float, cuantas int, dias int, malas_gps int, malas_net int, compania text default 'Tigo') returns void language plpgsql as $f$
declare o pg_temp.escena := e; h uuid;
begin
  o := pg_temp.guarda(e, 'De la zona');
  h := gen_random_uuid();
  insert into public.site_posts (id, company_id, site_id, name) values (h, e.co, e.s, 'Zona ' || left(h::text, 6));
  h := pg_temp.releva(o, 'reception', interval '25 days', null, h);
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, happened_at, lat, lng, accuracy_m, net, carrier)
  select gen_random_uuid(), o.g, e.co, e.s, h, now() - make_interval(days => 5 + i % dias, mins => i), 14.6 + n / 111194.93, -90.5,
         case when i < malas_gps then 80 else 10 end, case when i < malas_net then 'no_llega' else 'con' end, compania
    from generate_series(0, cuantas - 1) i;
  -- Ya se fue: no se mezcla con el de turno.
  insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at)
  select e.co, e.s, x.post_id, x.id, o.g, 'admin_closed', now() - interval '2 days' from public.post_handovers x where x.id = h;
end $f$;

-- Una jornada con de todo: dos fuera del sitio, uno callado, uno que terminó su horario sin entregar, una ronda vencida y un turno que cierra la
-- administración. Contesta todo lo que nació, sonó y se cerró. [con] guarda además el recorrido y pregunta por él.
create function pg_temp.jornada(con boolean) returns jsonb language plpgsql as $f$
declare e pg_temp.escena := pg_temp.nueva(con); f pg_temp.escena; q uuid; adm uuid; i int; h uuid[]; j jsonb;
begin
  insert into public.patrol_settings (site_id, company_id, enabled, by_zone, every_minutes, window_minutes) values (e.s, e.co, true, true, 240, 20);
  adm := pg_temp.mk('company_admin', e.co, 'Admin'); q := pg_temp.mk('supervisor', e.co, 'Súper'); perform pg_temp.mk('monitoreo', e.co, 'Moni');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (q, e.s, e.co);
  for i in 1..5 loop
    f := case when i = 1 then e else pg_temp.guarda(e, 'Guarda ' || i) end;
    if i > 1 then f.p := gen_random_uuid(); insert into public.site_posts (id, company_id, site_id, name) values (f.p, e.co, e.s, 'Puesto ' || i); end if;
    insert into public.shifts (company_id, site_id, guard_id, post_id, starts_at, ends_at) values (e.co, e.s, f.g, f.p, now() - interval '9 hours', now() + case when i = 3 then interval '-1 hour' else interval '3 hours' end);
    h[i] := pg_temp.releva(f, 'reception', '9 hours'); perform pg_temp.late(f, '8 hours');
    insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, perms, lat, lng, accuracy_m, inside_site, distance_m, outside_since)
    select f.g, e.co, e.s, t, t, '{"location": "ok", "gps_on": true}', 14.6 + m / 111194.93, -90.5, 10, m < 100, m, case when m > 100 then now() - case when i = 5 then interval '7 min' else interval '12 min' end end
      from (select now() - case when i = 2 then interval '25 min' else interval '20 seconds' end as t, case when i in (1, 3, 5) then 400 else 0 end as m) y;
    perform pg_temp.ronda(f, '50 min', '30 min', f.p);
    if con then
      perform pg_temp.dice(f, pg_temp.lee('90 min', 0), pg_temp.lee('12 min', 400), pg_temp.lee('9 min', 420, 0, 10, '{"mocked": true}'), pg_temp.lee('6 min', null, 0, 0, '{"net": "sin"}'), pg_temp.lee('1 min', 500));
      perform pg_temp.orden(f), pg_temp.lugar(f, adm);
    end if;
  end loop;
  for i in 1..2 loop
    perform private.presence_tick(); perform private.patrol_tick(); perform private.relief_tick(); perform private.start_tick(); perform private.shift_rules_tick();
    perform private.post_absent_tick(); perform private.alert_ladder_tick(); perform private.track_cleanup_tick();
    if i = 1 then
      if con and (select count(*) from private.guard_track g where g.company_id = e.co) < 15 then raise exception 'la jornada con recorrido no guardó lecturas'; end if;
      perform private.duty_end(h[4], 'admin_closed', adm, now(), 'Cerrado por la administración', 'lo cerró la administración');
    end if;
  end loop;
  select jsonb_build_object(
    'alertas', (select jsonb_agg(jsonb_build_array(a.kind, a.severity, a.title, a.detail, private.alert_status(a), a.case_state) order by a.kind collate "C", a.title collate "C", a.detail collate "C") from public.alerts a where a.company_id = e.co),
    'avisos', (select jsonb_agg(jsonb_build_array(p.role, p.full_name, o.kind, o.title, o.body) order by p.full_name collate "C", o.kind collate "C", o.title collate "C", o.body collate "C") from public.push_outbox o join public.profiles p on p.id = o.user_id where o.company_id = e.co),
    'cierres', (select jsonb_agg(jsonb_build_array(p.full_name, x.reason) order by p.full_name collate "C") from public.post_holder_ends x join public.profiles p on p.id = x.guard_id where x.company_id = e.co),
    'rondas', (select jsonb_agg(x.status order by x.status) from public.patrol_rounds x where x.company_id = e.co)) into j;
  return j;
end $f$;

do $$
declare
  r text := ''; e pg_temp.escena; f pg_temp.escena; o pg_temp.escena; h uuid; h2 uuid; q uuid; adm uuid; j jsonb; k jsonb; a jsonb; b jsonb; v text; w text; n bigint; x record;
  i int; c text;
begin
  -- C531: ninguna alerta, aviso ni cierre cambia porque haya recorrido
  j := pg_temp.jornada(false); k := pg_temp.jornada(true);
  r := pg_temp.t(r, 'C531 la misma jornada con y sin recorrido: ' || jsonb_array_length(j -> 'alertas') || ' alertas, ' || jsonb_array_length(j -> 'avisos') || ' avisos y ' || jsonb_array_length(j -> 'cierres') || ' cierres iguales',
    j = k and jsonb_array_length(j -> 'alertas') >= 6 and jsonb_array_length(j -> 'avisos') >= 4 and jsonb_array_length(j -> 'cierres') >= 1);
  r := pg_temp.t(r, 'C531 hay uno fuera, uno callado, un puesto sin guarda y una ronda vencida  [' || (select string_agg(distinct y ->> 0, ', ') from jsonb_array_elements(j -> 'alertas') y) || ']',
    (select count(distinct y ->> 0) from jsonb_array_elements(j -> 'alertas') y) >= 4);

  -- C501: apagado
  e := pg_temp.nueva(false); perform pg_temp.releva(e, 'reception', '2 hours'); perform pg_temp.late(e, '1 hour');
  a := pg_temp.lee('5 min', 0); j := pg_temp.manda(e, a);
  r := pg_temp.t(r, 'C501 módulo apagado: contesta apagado, descarta y no guarda nada', j #>> '{orden,modo}' = 'apagado' and j -> 'lecturas' ->> (a ->> 'id') = 'descartada' and pg_temp.hay(e) = 0);

  -- C502 a C506: cuándo seguir
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '3 hours'); perform pg_temp.late(e, '170 min');
  r := pg_temp.t(r, 'C502 de turno, sin ronda y dentro: solo el latido', pg_temp.manda(e, pg_temp.lee('1 min', 0)) #>> '{orden,modo}' = 'latido');
  q := pg_temp.ronda(e, '10 min', '-20 min', e.p); j := pg_temp.orden(e);
  r := pg_temp.t(r, 'C503 ronda abierta: seguir hasta que cierra', j ->> 'modo' = 'seguir' and j ->> 'motivo' = 'ronda' and pg_temp.min_de(j) = 20 and (j ->> 'por_s')::int = 1200);
  select * into x from private.track_limits();
  r := pg_temp.t(r, 'C503 la orden lleva todos los números, y son los de private.track_limits',
    (j ->> 'leer_s')::int = x.read_s and (j ->> 'mandar_s')::int = x.send_s and (j ->> 'quieto_s')::int = x.still_s and (j ->> 'sin_sensor_s')::int = x.no_sensor_s
    and (j ->> 'reintento_s')::int = x.retry_s and (j ->> 'bateria_min')::int = x.battery_min and (j ->> 'cola_max')::int = x.queue_max and (j ->> 'envio_max')::int = x.batch_max);
  update public.patrol_rounds set status = 'done', done_at = now() - interval '1 second' where id = q;
  r := pg_temp.t(r, 'C503 leído el último punto: latido', pg_temp.orden(e) ->> 'modo' = 'latido');
  f := pg_temp.guarda(e, 'Otro'); q := gen_random_uuid();
  insert into public.site_posts (id, company_id, site_id, name) values (q, e.co, e.s, 'Fase 2');
  perform pg_temp.releva(f, 'reception', '3 hours', null, q); perform pg_temp.ronda(e, '10 min', '-20 min', e.p);
  r := pg_temp.t(r, 'C504 la ronda del puesto de otro no lo sigue a él, y sí al del puesto', pg_temp.orden(f) ->> 'modo' = 'latido' and pg_temp.orden(e) ->> 'modo' = 'seguir');

  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '3 hours'); perform pg_temp.late(e, '170 min');
  perform pg_temp.dice(e, pg_temp.lee('12 min', 0), pg_temp.lee('10 min', 150), pg_temp.lee('1 min', 300)); j := pg_temp.orden(e);
  r := pg_temp.t(r, 'C505 salió hace 10 min: seguir 20 más', j ->> 'motivo' = 'fuera' and pg_temp.min_de(j) = 20);
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '3 hours'); perform pg_temp.late(e, '170 min');
  perform pg_temp.dice(e, pg_temp.lee('50 min', 0), pg_temp.lee('31 min', 150), pg_temp.lee('1 min', 300));
  r := pg_temp.t(r, 'C505 a los 30 min seguidos afuera: latido', pg_temp.orden(e) ->> 'modo' = 'latido');
  perform pg_temp.dice(e, pg_temp.lee('50 seconds', 0), pg_temp.lee('10 seconds', 300)); j := pg_temp.orden(e);
  r := pg_temp.t(r, 'C505 entró y volvió a salir: seguir otra vez', j ->> 'motivo' = 'fuera' and pg_temp.min_de(j) = 30);
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '3 hours'); perform pg_temp.late(e, '170 min');
  v := pg_temp.dice(e, pg_temp.lee('3 min', 900, 0, 101), pg_temp.lee('2 min', 900, 0, 10, '{"mocked": true}'));
  r := pg_temp.t(r, 'C506 con margen de más de 100 m o falsa se guarda, pero no dice que salió', v = 'guardada,guardada' and pg_temp.orden(e) ->> 'modo' = 'latido');

  -- C513 a C517: repetir, llegar tarde, la hora
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '20 hours'); perform pg_temp.late(e, '19 hours'); adm := pg_temp.mk('company_admin', e.co, 'Admin');
  a := pg_temp.lee('6 hours', 10); v := pg_temp.dice(e, a); w := pg_temp.dice(e, a);
  r := pg_temp.t(r, 'C513 el mismo envío dos veces: contesta igual y queda una', v = 'guardada' and w = 'guardada' and pg_temp.hay(e) = 1);
  select * into x from private.guard_track where id = (a ->> 'id')::uuid;
  r := pg_temp.t(r, 'C514 seis horas sin señal: con su hora', x.happened_at = now() - interval '6 hours' and x.received_at = now());
  r := pg_temp.t(r, 'C514 y marcada como llegada tarde', pg_temp.lugar(e, adm) #>> '{ultima,tarde}' = 'true');
  a := pg_temp.lee('10 min', 10) || jsonb_build_object('at', now() + interval '3 hours');
  b := pg_temp.lee('20 min', 10) || jsonb_build_object('at', now() - interval '9 days');
  v := pg_temp.dice(e, a, b);
  r := pg_temp.t(r, 'C515 reloj adelantado o atrasado: la hora sale bien', v = 'guardada,guardada'
    and (select happened_at from private.guard_track where id = (a ->> 'id')::uuid) = now() - interval '10 min'
    and (select happened_at from private.guard_track where id = (b ->> 'id')::uuid) = now() - interval '20 min');
  n := pg_temp.hay(e);
  w := pg_temp.dice(e, (pg_temp.lee('5 hours', 10) - 'age_s') || jsonb_build_object('good_at', now() - interval '1 hour'));
  r := pg_temp.t(r, 'C515 reinicio sin volver a saber la hora: no entra', w = 'descartada' and pg_temp.hay(e) = n);
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '40 hours'); perform pg_temp.late(e, '39 hours');
  v := pg_temp.dice(e, pg_temp.lee('23:59:00', 10), pg_temp.lee('24:00:01', 10), pg_temp.lee('5 days', 10), (pg_temp.lee('30 hours', 10) - 'age_s') || jsonb_build_object('good_at', now() - interval '35 hours'),
    (pg_temp.lee('-10 min', 10) - 'age_s'));
  r := pg_temp.t(r, 'C516 de 23:59 entra con su hora; más vieja o del futuro, no  [' || v || ']', v = 'guardada,descartada,descartada,descartada,descartada'
    and pg_temp.hay(e) = 1 and (select min(happened_at) from private.guard_track where guard_id = e.g) = now() - interval '23:59:00');
  r := pg_temp.t(r, 'C516 datos imposibles se descartan y no frenan a las demás', pg_temp.dice(e, pg_temp.lee('9 min', 10) || '{"lat": 99}', pg_temp.lee('8 min', 10) || '{"at": "ayer"}',
    pg_temp.lee('7 min', 10) || '{"net": "quizas"}', pg_temp.lee('6 min', 10) || '{"acc": null}', pg_temp.lee('5 min', 10)) = 'descartada,descartada,descartada,descartada,guardada');

  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); perform pg_temp.releva(e, 'delivery', '1 hour');
  v := pg_temp.dice(e, pg_temp.lee('61 min', 0), pg_temp.lee('59 min', 0));
  r := pg_temp.t(r, 'C517 antes de entregar entra aunque llegue tarde; después, no  [' || v || ']', v = 'guardada,todavia_no' and pg_temp.hay(e) = 1);
  e := pg_temp.nueva(); perform pg_temp.turno(e, '-20 min', '-12 hours');
  w := pg_temp.dice(e, pg_temp.lee('1 min', 2000));
  r := pg_temp.t(r, 'C518 camino a su trabajo, sin haber recibido: no entra, aunque el latido ya cuente',
    private.guard_turn_site(e.g, now()) = e.s and w = 'todavia_no' and pg_temp.hay(e) = 0);
  e := pg_temp.nueva(); perform pg_temp.turno(e, '12 hours', '10 min'); perform pg_temp.releva(e, 'reception', '12 hours'); perform pg_temp.late(e, '11 hours'); perform pg_temp.releva(e, 'delivery', '10 min');
  w := pg_temp.dice(e, pg_temp.lee('1 min', 2000));
  r := pg_temp.t(r, 'C518 camino a su casa, ya entregado: no entra, aunque el latido cuente',
    private.guard_turn_site(e.g, now() - interval '1 min') = e.s and w = 'todavia_no' and pg_temp.hay(e) = 0);

  -- C519: el teléfono del turno
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); f := e; f.tel := gen_random_uuid(); f.llave := 'otra-' || e.g;
  insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key) values (encode(extensions.digest(f.llave, 'sha256'), 'hex'), e.g, e.co, f.tel);
  r := pg_temp.t(r, 'C519 otro teléfono: descarta y no abre ninguna alerta', pg_temp.dice(f, pg_temp.lee('1 min', 0)) = 'descartada' and not exists (select 1 from public.alerts where company_id = e.co));
  perform pg_temp.late(e, '1 hour', f.tel);
  r := pg_temp.t(r, 'C519 el turno pasó de un teléfono a otro: del primero entra lo de antes y no lo de después',
    pg_temp.dice(e, pg_temp.lee('61 min', 0), pg_temp.lee('59 min', 0)) = 'guardada,descartada' and pg_temp.dice(f, pg_temp.lee('61 min', 0), pg_temp.lee('59 min', 0)) = 'descartada,guardada');

  -- C520: la llave
  for i in 1..4 loop
    e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
    if i = 1 then update private.panic_tickets set issued_at = now() - interval '31 days' where guard_id = e.g;
    elsif i = 2 then e.llave := 'inventada'; elsif i = 3 then e.llave := null;
    else update public.profiles set active = false where id = e.g; end if;
    begin v := pg_temp.dice(e, pg_temp.lee('1 min', 0)); exception when insufficient_privilege then v := sqlerrm; end;
    r := pg_temp.t(r, 'C520 llave ' || (array['vencida', 'inventada', 'vacía', 'de cuenta desactivada'])[i] || ': no autorizado', v = 'no autorizado' and pg_temp.hay(e) = 0);
  end loop;

  -- C521 a C525: la última y hacia dónde iba
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); adm := pg_temp.mk('company_admin', e.co, 'Admin');
  perform pg_temp.dice(e, pg_temp.lee('1 min', 0)); perform pg_temp.dice(e, pg_temp.lee('3 min', 50)); j := pg_temp.lugar(e, adm);
  r := pg_temp.t(r, 'C521 una tardía más vieja no reemplaza a la última', (j #>> '{ultima,a}')::timestamptz = now() - interval '1 min' and (j #>> '{lugar,lat}')::float = 14.6 and jsonb_array_length(j -> 'antes') = 1);
  r := pg_temp.t(r, 'C522 pareja separada por más que sus márgenes: 180 grados, hacia el sur', (j ->> 'rumbo')::int = 180 and j ->> 'hacia' = 'hacia el sur');
  for i in 0..7 loop
    e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
    perform pg_temp.dice(e, pg_temp.lee('2 min', 0), pg_temp.lee('1 min', 60 * cos(radians(i * 45)), 60 * sin(radians(i * 45))));
    select * into x from private.track_heading(h);
    r := pg_temp.t(r, 'C522 rumbo de ' || i * 45 || ' grados  [' || coalesce(round(x.degrees) || ' ' || x.toward, 'nada') || ']', 180 - abs(180 - abs(x.degrees - i * 45)) < 1
      and x.toward = 'hacia el ' || (array['norte', 'noreste', 'este', 'sureste', 'sur', 'suroeste', 'oeste', 'noroeste'])[i + 1]);
  end loop;
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); adm := pg_temp.mk('company_admin', e.co, 'Admin');
  perform pg_temp.dice(e, pg_temp.lee('7 min', 0)); j := pg_temp.lugar(e, adm);
  r := pg_temp.t(r, 'C523 una sola lectura: dirección desconocida', j ->> 'estado' = 'ok' and j -> 'rumbo' = 'null' and j -> 'hacia' = 'null');
  perform pg_temp.dice(e, pg_temp.lee('6 min', 19)); select * into x from private.track_heading(h);
  r := pg_temp.t(r, 'C523 se movió menos que los dos márgenes: desconocida', x.degrees is null);
  perform pg_temp.dice(e, pg_temp.lee('30 seconds', 80)); select * into x from private.track_heading(h);
  r := pg_temp.t(r, 'C523 la pareja tiene más de 5 min: desconocida', x.degrees is null);
  perform pg_temp.dice(e, pg_temp.lee('3 min', 0, 0, 10, '{"mocked": true}'), pg_temp.lee('2 min', 0, 0, 41)); select * into x from private.track_heading(h);
  r := pg_temp.t(r, 'C523 con una falsa o una floja no se hace pareja', x.degrees is null);
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
  perform pg_temp.dice(e, pg_temp.lee('4 min', 0), pg_temp.lee('3 min', 90), pg_temp.lee('2 min', 60), pg_temp.lee('1 min', 30)); select * into x from private.track_heading(h);
  r := pg_temp.t(r, 'C524 fue y volvió: hacia dónde iba al final', round(x.degrees) = 180);
  insert into public.patrol_points (company_id, site_id, name, code, lat, lng) values
    (e.co, e.s, 'Atrás', 'DAG1:' || gen_random_uuid(), 14.6 + 100 / 111194.93, -90.5), (e.co, e.s, 'Lejos', 'DAG1:' || gen_random_uuid(), 14.6 - 125 / 111194.93, -90.5),
    (e.co, e.s, 'De lado', 'DAG1:' || gen_random_uuid(), 14.6, -90.5 + 30 / (111194.93 * cos(radians(14.6))));
  select * into x from private.track_heading(h);
  r := pg_temp.t(r, 'C525 puntos detrás, a más de 150 m o de lado: el rumbo  [' || coalesce(x.toward, '') || ']', x.toward = 'hacia el sur');
  insert into public.patrol_points (company_id, site_id, name, code, lat, lng) values (e.co, e.s, 'Bodega', 'DAG1:' || gen_random_uuid(), 14.6 - 100 / 111194.93, -90.5);
  select * into x from private.track_heading(h); v := x.toward;
  insert into public.site_marks (company_id, site_id, kind, name, lat, lng, heading, range_m) values (e.co, e.s, 'entrada', 'Portón sur', 14.6 - 40 / 111194.93, -90.5, 0, null), (e.co, e.s, 'camara', 'Cámara 1', 14.6, -90.5, 0, 25);
  select * into x from private.track_heading(h);
  r := pg_temp.t(r, 'C525 punto de ronda delante: su nombre; una entrada más cerca, la suya; una cámara, nunca  [' || v || ', ' || x.toward || ']', v = 'hacia Bodega' and x.toward = 'hacia Portón sur');

  -- C526 a C529: la zona
  for x in select * from (values (19, 5, 0, 0, 'sin_datos', 'sin_datos', '19 lecturas'), (200, 1, 0, 0, 'sin_datos', 'sin_datos', '200 del mismo día'), (20, 3, 0, 0, 'casi_nunca', 'casi_nunca', '20 de 3 días'),
      (100, 5, 4, 4, 'casi_nunca', 'casi_nunca', '4 %'), (100, 5, 5, 5, 'a_veces', 'a_veces', '5 %'), (100, 5, 20, 20, 'a_veces', 'a_veces', '20 %'), (100, 5, 21, 21, 'seguido', 'seguido', '21 %')) y(cuantas, dias, mg, mn, gps, net, que) loop
    e := pg_temp.nueva(); perform pg_temp.zona(e, 0, x.cuantas, x.dias, x.mg, x.mn);
    select z.gps || ' ' || z.net into v from private.zone_quality(e.s, 14.6, -90.5, 'Tigo') z;
    r := pg_temp.t(r, 'C526 ' || x.que || ': ' || v, v = x.gps || ' ' || x.net);
  end loop;
  select z.gps into v from private.zone_quality(e.s, 14.6 + 26 / 111194.93, -90.5, 'Tigo') z;
  r := pg_temp.t(r, 'C526 a 26 m ya es otro lugar', v = 'sin_datos');
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '20 days');
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, happened_at, lat, lng, accuracy_m, net, carrier)
  select gen_random_uuid(), e.g, e.co, e.s, h, now() - make_interval(days => 1 + ii / 4 % 4, mins => ii) + case when m = 0 then interval '0' else interval '1 min' * m end,
         case when m = 0 then 14.6 end, case when m = 0 then -90.5 end, case when m = 0 then 10 end, 'apagado', 'Tigo' from generate_series(0, 36, 4) ii, unnest(array[0, 1, 2, 3]) m;
  select z.gps, z.net into x from private.zone_quality(e.s, 14.6, -90.5, 'Tigo') z;
  r := pg_temp.t(r, 'C527 donde el GPS no da ubicación, falla; no es "sin datos"', x.gps = 'seguido');
  r := pg_temp.t(r, 'C528 internet apagado a mano: no cuenta contra la zona', x.net = 'sin_datos');
  e := pg_temp.nueva(); perform pg_temp.zona(e, 0, 40, 4, 0, 0, 'Tigo'); perform pg_temp.zona(e, 0, 40, 4, 0, 20, 'Claro');
  select string_agg(c2 || '=' || z.net, ' ' order by c2) into v from unnest(array['Claro', 'Movistar', 'Tigo']) c2, private.zone_quality(e.s, 14.6, -90.5, c2) z;
  r := pg_temp.t(r, 'C529 cada compañía por su lado  [' || v || ']', v = 'Claro=seguido Movistar=sin_datos Tigo=casi_nunca');

  -- C530: la frase. Se recorren todas las combinaciones y se compara con la tabla del diseño, escrita aquí renglón por renglón.
  n := 0; c := null;
  for x in
    select d.over, d.sil, d.ult, d.floja, d.ante, g.gps, z.net as zn, i2.net,
           private.place_advice(e.co, d.over, d.sil, d.ult, d.floja, d.ante, now(), g.gps, z.net, i2.net) as dice
      from (select o1.over, s1.sil, u.ult, f1.floja, a1.ante
              from unnest(array[null, now()]) o1(over), unnest(array[true, false]) s1(sil), unnest(array['falsa', 'sin', 'dentro', 'fuera', 'no_se_sabe']) u(ult),
                   unnest(array[true, false]) f1(floja), unnest(array[null, 'dentro', 'fuera', 'no_se_sabe']) a1(ante)
             where u.ult in ('falsa', 'sin') or a1.ante is not distinct from u.ult) d,  -- con ubicación, la anterior con ubicación es ella misma
           unnest(array['casi_nunca', 'a_veces', 'seguido', 'sin_datos']) g(gps), unnest(array['casi_nunca', 'a_veces', 'seguido', 'sin_datos']) z(net),
           unnest(array['con', 'sin', 'apagado', 'no_llega', null]) i2(net)
  loop
    n := n + 1;
    w := private.hora(e.co, now());
    v := case
      when x.over is not null then 'Su turno terminó a las ' || w || ' y no ha entregado el puesto. Si salió del sitio, ya no se guarda dónde está. Llámelo.'
      when x.ult = 'falsa' then 'El teléfono manda una ubicación falsa. Llámelo.'
      when x.sil then case x.zn when 'casi_nunca' then 'Aquí el internet casi nunca falla y dejó de reportar. Llámelo ya.'
        when 'a_veces' then 'Dejó de reportar, y aquí el internet a veces falla. Confírmelo con una llamada.'
        when 'seguido' then 'Dejó de reportar, y aquí el internet falla seguido. Confírmelo con una llamada.'
        else 'Dejó de reportar, y de esta zona faltan datos de internet. Confírmelo con una llamada.' end
      when x.ult = 'sin' then case x.ante when 'dentro' then 'Ahora el GPS no da su ubicación. A las ' || w || ' estaba dentro del sitio.'
        when 'fuera' then 'Ahora el GPS no da su ubicación. A las ' || w || ' estaba fuera del sitio. Confírmelo con una llamada.'
        when 'no_se_sabe' then 'Ahora el GPS no da su ubicación. A las ' || w || ' estaba en la orilla del sitio. Confírmelo con una llamada.'
        else 'El GPS no ha dado una ubicación confiable en este turno. Llámelo.' end
      when x.ult = 'dentro' then 'Está dentro del sitio, contando el margen de error.'
      when x.ult = 'no_se_sabe' then 'El margen de error cruza la orilla del sitio: puede estar dentro o fuera. Confírmelo con una llamada.'
      when x.gps = 'a_veces' then 'Aquí el GPS a veces falla. Confírmelo con una llamada.'
      when x.gps = 'seguido' then 'Aquí el GPS falla seguido. Confírmelo con una llamada.'
      when x.gps = 'sin_datos' then 'Faltan datos del GPS en esta zona. Confírmelo con una llamada.'
      when x.floja then 'Esta lectura es floja, aunque aquí el GPS casi nunca falla. Espere la siguiente o llámelo.'
      when x.net = 'con' and x.zn = 'casi_nunca' then 'GPS bueno y señal buena, y aquí casi nunca fallan. Es probable que sí esté fuera.'
      else 'GPS bueno, y aquí casi nunca falla. Es probable que sí esté fuera.' end;
    if x.dice is distinct from v or (x.dice like '%señal buena%' and (x.net is distinct from 'con' or x.zn <> 'casi_nunca'))
       or (x.dice like 'Está dentro%' and x.ult <> 'dentro') then c := coalesce(c, to_jsonb(x)::text); end if;
  end loop;
  r := pg_temp.t(r, 'C530 ' || n || ' combinaciones: siempre hay una frase y es la de la tabla' || coalesce('  [' || c || ']', ''), c is null and n > 3000);
  -- Con datos de verdad, por la puerta de la ficha.
  for x in select * from (values
      ('dentro', 20, 10, 'con', 'Está dentro del sitio, contando el margen de error.'), ('la orilla', 95, 10, 'con', 'El margen de error cruza la orilla%'),
      ('fuera sin datos', 400, 10, 'con', 'Faltan datos del GPS%'), ('fuera, todo bueno', 200, 10, 'con', 'GPS bueno y señal buena%'),
      ('fuera, sin internet', 200, 10, 'sin', 'GPS bueno, y aquí casi nunca falla.%'), ('fuera, floja', 200, 41, 'con', 'Esta lectura es floja%')) y(que, m, margen, net, frase) loop
    e := pg_temp.nueva(); perform pg_temp.zona(e, 200, 40, 4, 0, 0); adm := pg_temp.mk('company_admin', e.co, 'Admin');
    perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); perform pg_temp.presente(e, '30 seconds');
    perform pg_temp.dice(e, pg_temp.lee('1 min', x.m, 0, x.margen, jsonb_build_object('net', x.net))); j := pg_temp.lugar(e, adm);
    r := pg_temp.t(r, 'C530 en la ficha, ' || x.que || ': ' || coalesce(j ->> 'frase', 'nada'), j ->> 'frase' like x.frase);
  end loop;
  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); perform pg_temp.presente(e, '30 seconds');
  perform pg_temp.dice(e, pg_temp.lee('3 min', 500, 0, 10, '{"mocked": true}'), pg_temp.lee('1 min', null)); j := pg_temp.lugar(e, adm);
  r := pg_temp.t(r, 'C530 solo hubo falsas: el renglón 5, sin lugar', j ->> 'frase' = 'El GPS no ha dado una ubicación confiable en este turno. Llámelo.' and j -> 'lugar' = 'null');
  perform pg_temp.dice(e, pg_temp.lee('4 min', 0)); j := pg_temp.lugar(e, adm);
  r := pg_temp.t(r, 'C530 la anterior falsa se salta y habla de la buena de antes', j ->> 'frase' = 'Ahora el GPS no da su ubicación. A las ' || private.hora(e.co, now() - interval '4 min') || ' estaba dentro del sitio.');

  -- C532: quién ve
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); q := pg_temp.ronda(e, '10 min', '-20 min', e.p); perform pg_temp.dice(e, pg_temp.lee('1 min', 0));
  f := pg_temp.nueva();
  insert into public.clients (id, company_id, name) values (e.s, e.co, 'Cliente'); update public.sites set client_id = e.s where id = e.s;
  h := pg_temp.mk('supervisor', e.co, 'Suyo'); insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (h, e.s, e.co);
  for x in select * from (values ('administrador', pg_temp.mk('company_admin', e.co, 'A'), true), ('súper admin', pg_temp.mk('super_admin', null, 'S'), true), ('supervisor del sitio', h, true),
      ('monitoreo', pg_temp.mk('monitoreo', e.co, 'M'), true), ('supervisor de otro sitio', pg_temp.mk('supervisor', e.co, 'O'), false), ('administrador de otra empresa', pg_temp.mk('company_admin', f.co, 'B'), false),
      ('el guarda', e.g, false), ('cliente', pg_temp.mk('client', e.co, 'C', e.s), false), ('condómino', pg_temp.mk('resident', e.co, 'R', e.s), false)) y(que, quien, ve) loop
    j := pg_temp.lugar(e, x.quien); k := pg_temp.camino(x.quien, q);
    r := pg_temp.t(r, 'C532 ' || x.que || case when x.ve then ' ve la ubicación y el camino' else ' no ve nada' end,
      case when x.ve then j ->> 'estado' = 'ok' and jsonb_array_length(k) = 1 else j = '"no"' and k = '"no"' end);
  end loop;
  -- C533: nadie directo
  select string_agg(tb || ' ' || rl || ' ' || pv, ', ') into v from unnest(array['private.guard_track', 'private.site_track_month', 'private.guard_track_notice']) tb,
    unnest(array['anon', 'authenticated']) rl, unnest(array['select', 'insert', 'update', 'delete']) pv where has_table_privilege(rl, tb, pv);
  select string_agg(p.proname || ' ' || rl, ', ') into w from pg_proc p, unnest(array['anon', 'authenticated']) rl
   where p.pronamespace = 'private'::regnamespace and (p.proname like 'track\_%' or p.proname in ('zone_quality', 'place_advice')) and has_function_privilege(rl, p.oid, 'execute');
  r := pg_temp.t(r, 'C533 nadie con sesión lee ni escribe las tablas ni llama a las dueñas' || coalesce('  [' || v || w || ']', ''), v is null and w is null);
  r := pg_temp.t(r, 'C533 sin sesión no se lee ninguna ubicación', not has_function_privilege('anon', 'public.guard_place(uuid, uuid)', 'execute') and not has_function_privilege('anon', 'public.round_path(uuid)', 'execute'));

  -- C534, C535, C550 a C552, C555: lo que se borra
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '100 days'); perform pg_temp.releva(e, 'delivery', '80 days');
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, happened_at, lat, lng, accuracy_m, net)
  select gen_random_uuid(), e.g, e.co, e.s, h, (date_trunc('day', now() at time zone private.photo_tz()) - make_interval(days => d) + interval '12 hours') at time zone private.photo_tz(), 14.6, -90.5, 10, 'sin' from unnest(array[90, 91, 92]) d;
  begin
    create function pg_temp.falla() returns trigger language plpgsql as $x$ begin raise exception 'a mitad'; end $x$;
    create trigger zz_falla before insert on private.site_track_month for each row execute function pg_temp.falla();
    begin perform private.track_cleanup_tick(); exception when raise_exception then null; end;
    drop trigger zz_falla on private.site_track_month;
    r := pg_temp.t(r, 'C534 si falla a mitad, ni suma ni borra', pg_temp.hay(e) = 3 and not exists (select 1 from private.site_track_month where site_id = e.s));
  end;
  update public.company_modules set enabled = false where company_id = e.co; update public.companies set active = false where id = e.co;
  perform private.track_cleanup_tick(); perform private.track_cleanup_tick();
  select sum(reads) as reads, sum(no_net) as no_net, count(*) as filas into x from private.site_track_month where site_id = e.s;
  r := pg_temp.t(r, 'C534 el día 90 sigue; el 91 y el 92 pasan una sola vez, con el módulo apagado y la empresa inactiva  [' || pg_temp.hay(e) || ' quedan, ' || coalesce(x.reads, 0) || ' sumadas]', pg_temp.hay(e) = 1 and x.reads = 2 and x.no_net = 2);
  r := pg_temp.t(r, 'C535 el resumen no guarda a nadie', not exists (select 1 from pg_attribute where attrelid = 'private.site_track_month'::regclass and attnum > 0
    and (attname ~ 'guard|name|user|profile|reception|phone|carrier' or (atttypid = 'uuid'::regtype and attname <> 'site_id'))));

  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '100 days');
  q := gen_random_uuid();
  perform pg_temp.puntos(e, e.p);
  insert into public.patrol_rounds (id, company_id, site_id, post_id, zoned, due_at, expires_at, points_total, status, closed_at)
  select q, e.co, e.s, e.p, true, d, d + interval '20 min', 2, 'done', d + interval '20 min'
    from (select (date_trunc('month', (now() at time zone private.photo_tz()) - interval '4 months') + interval '1 month' - interval '10 min') at time zone private.photo_tz() as d) y;
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, round_id, happened_at, lat, lng, accuracy_m, net)
  select gen_random_uuid(), e.g, e.co, e.s, h, q, p2.due_at + make_interval(mins => m), 14.6, -90.5, 10, 'con' from public.patrol_rounds p2, generate_series(1, 19) m where p2.id = q;
  update public.post_handovers set happened_at = now() - interval '200 days', created_at = now() - interval '200 days' where id = h;
  perform private.track_cleanup_tick();
  select count(*) as filas, sum(reads) as reads, sum(rounds) as rounds, min(month) as mes into x from private.site_track_month where site_id = e.s;
  r := pg_temp.t(r, 'C550 ronda de 11:50 PM a 12:10 AM, de un mes a otro: una vez, en el día en que se abrió', x.filas = 1 and x.reads = 19 and x.rounds = 1
    and x.mes = (date_trunc('month', (now() at time zone private.photo_tz()) - interval '4 months'))::date);
  -- C551: el pin se mueve
  update public.sites set lat = 14.6007, lng = -90.5003 where id = e.s;
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, happened_at, lat, lng, accuracy_m, net)
  select gen_random_uuid(), e.g, e.co, e.s, h, (select due_at from public.patrol_rounds where id = q), 14.6, -90.5, 10, 'con';
  perform private.track_cleanup_tick();
  select count(*) as filas, sum(reads) as reads into x from private.site_track_month where site_id = e.s;
  r := pg_temp.t(r, 'C551 mueven el pin: el mismo lugar cae en el mismo cuadro', x.filas = 1 and x.reads = 20);

  for i in 1..2 loop
    e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '95 days'); perform pg_temp.releva(e, 'delivery', '94 days');
    insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, happened_at, lat, lng, accuracy_m, net) values (gen_random_uuid(), e.g, e.co, e.s, h, now() - interval '94 days 5 hours', 14.6, -90.5, 10, 'con');
    if i = 1 then
      insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at) values (gen_random_uuid(), e.co, e.s, e.g, 'guard', 'Marvin', now() - interval '94 days 6 hours') returning id into q;
    else
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, kind, created_at) values (e.co, e.s, e.g, 'other', gen_random_uuid(), 'red', 'Caso', 'puesto_sin_guarda', now() - interval '94 days 6 hours') returning id into q;
    end if;
    perform private.track_cleanup_tick(); n := pg_temp.hay(e);
    if i = 1 then update public.panic_events set closed_at = now() where id = q;
    else update public.alerts set case_state = 'closed', case_outcome = 'justified', closed_at = now(), reviewed_at = now(), review_outcome = 'justified' where id = q; end if;
    perform private.track_cleanup_tick();
    r := pg_temp.t(r, 'C552 ' || (array['pánico', 'caso'])[i] || ' abierto: se queda; al cerrarlo, pasa al resumen y se borra', n = 1 and pg_temp.hay(e) = 0 and (select reads from private.site_track_month where site_id = e.s) = 1);
  end loop;

  -- C555: relevo a mitad de ronda y solo uno con el caso
  e := pg_temp.nueva(); f := pg_temp.guarda(e, 'Beto'); h := pg_temp.releva(e, 'reception', '95 days'); h2 := pg_temp.releva(f, 'reception', '94 days'); perform pg_temp.releva(f, 'delivery', '93 days');
  perform pg_temp.puntos(e, e.p);
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, due_at, expires_at, points_total, status, closed_at)
  select e.co, e.s, e.p, true, now() - d - interval '10 min', now() - d + interval '10 min', 2, 'done', now() - d + interval '10 min' from unnest(array[interval '94 days', interval '93 days 12 hours']) d;
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, round_id, happened_at, lat, lng, accuracy_m, net)
  select gen_random_uuid(), case when p2.due_at + make_interval(mins => m) < now() - interval '94 days' then e.g else f.g end, e.co, e.s, case when p2.due_at + make_interval(mins => m) < now() - interval '94 days' then h else h2 end,
         p2.id, p2.due_at + make_interval(mins => m), 14.6, -90.5, 10, 'con' from public.patrol_rounds p2, generate_series(1, 19) m where p2.site_id = e.s;
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at) values (gen_random_uuid(), e.co, null, e.g, 'guard', 'Marvin', now() - interval '94 days 6 hours') returning id into q;
  perform private.track_cleanup_tick();
  select coalesce(sum(rounds), 0) into n from private.site_track_month where site_id = e.s;
  r := pg_temp.t(r, 'C555 con el caso de uno abierto se queda la ronda entera, y la otra ronda del que no tiene caso sí pasa  [' || pg_temp.hay(e) || ' y ' || pg_temp.hay(f) || ']', pg_temp.hay(e) = 9 and pg_temp.hay(f) = 10 and n = 1);
  update public.panic_events set closed_at = now() where id = q; perform private.track_cleanup_tick(); perform private.track_cleanup_tick();
  select sum(rounds) as rounds, sum(reads) as reads into x from private.site_track_month where site_id = e.s;
  r := pg_temp.t(r, 'C555 al cerrar el caso cuenta una vez', pg_temp.hay(e) + pg_temp.hay(f) = 0 and x.rounds = 2 and x.reads = 38);

  -- C540: el aviso (la parte de la base)
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); adm := pg_temp.mk('company_admin', e.co, 'Admin');
  delete from private.guard_track_notice where guard_id = e.g;
  r := pg_temp.t(r, 'C540 un teléfono con la versión vieja: se dice', pg_temp.lugar(e, adm) ->> 'estado' = 'sin_version');
  a := pg_temp.lee('1 min', 0); j := public.guard_track_send(e.llave, 0, jsonb_build_array(a), now());
  r := pg_temp.t(r, 'C540 sin "Entendido" no se guarda nada y el supervisor lee por qué', j #>> '{orden,modo}' = 'aviso' and (j ->> 'aviso')::int = 1 and pg_temp.hay(e) = 0 and pg_temp.lugar(e, adm) ->> 'estado' = 'sin_aviso');
  j := pg_temp.manda(e, '[]');
  r := pg_temp.t(r, 'C540 con "Entendido" y sin lecturas todavía', j #>> '{orden,modo}' = 'latido' and pg_temp.lugar(e, adm) ->> 'estado' = 'sin_lecturas');
  j := public.guard_track_send(e.llave, 0, jsonb_build_array(pg_temp.lee('1 min', 0)), now());
  r := pg_temp.t(r, 'C540 ya aceptado, no se le pide otra vez', j #>> '{orden,modo}' = 'latido' and pg_temp.hay(e) = 1);

  -- C541: de qué ronda es
  e := pg_temp.nueva(); f := pg_temp.guarda(e, 'Beto'); q := gen_random_uuid(); insert into public.site_posts (id, company_id, site_id, name) values (q, e.co, e.s, 'Fase 2');
  h := pg_temp.releva(e, 'reception', '5 hours'); h2 := pg_temp.releva(f, 'reception', '4 hours', null, q); perform pg_temp.late(e, '4 hours'); perform pg_temp.late(f, '3 hours');
  i := 0; c := null;
  for x in select pg_temp.ronda(e, '10 min', '-10 min', y.p) as id, y.p from unnest(array[e.p, q]) y(p) loop
    select string_agg(distinct p.person_id::text, ',') into v from private.patrol_people(e.s, x.p) p;
    select string_agg(t.guard_id::text, ',') into w from unnest(array[h, h2]) y2(h), private.track_turn(null, now(), y2.h) t where private.track_round(y2.h, now()) = x.id;
    if v is distinct from w or v is null then c := coalesce(v, 'nadie') || ' y ' || coalesce(w, 'nadie'); end if;
  end loop;
  r := pg_temp.t(r, 'C541 con ronda por puesto dice lo mismo que private.patrol_people' || coalesce('  [' || c || ']', ''), c is null);
  update public.patrol_rounds set status = 'missed', closed_at = now() - interval '8 min' where site_id = e.s; q := pg_temp.ronda(e, '5 min', '-10 min', null);
  select d.guard_id::text into v from private.photo_duty(e.s) d;
  select string_agg(t.guard_id::text, ',') into w from unnest(array[h, h2]) y2(h), private.track_turn(null, now(), y2.h) t where private.track_round(y2.h, now()) = q;
  r := pg_temp.t(r, 'C541 con una ronda para todo el sitio, la de quien recibió de último', v = w and w = f.g::text);
  r := pg_temp.t(r, 'C541 a la hora de la ronda anterior, la anterior; antes de todas, ninguna', (select due_at from public.patrol_rounds where id = private.track_round(h, now() - interval '9 min')) = now() - interval '10 min'
    and private.track_round(h, now() - interval '30 min') is null);

  -- C542 y C543: el relevo
  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); f := pg_temp.guarda(e, 'Beto'); q := pg_temp.ronda(e, '30 min', '-10 min', e.p);
  perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
  perform pg_temp.dice(e, pg_temp.lee('20 min', 0), pg_temp.lee('19 min', 20), pg_temp.lee('16 min', 40));
  perform pg_temp.releva(f, 'reception', '15 min'); perform pg_temp.late(f, '14 min'); perform pg_temp.dice(f, pg_temp.lee('10 min', 60), pg_temp.lee('9 min', 80));
  j := pg_temp.camino(adm, q);
  r := pg_temp.t(r, 'C542 relevo a mitad de ronda: dos tramos, cada uno con su persona, su hora y su hueco', jsonb_array_length(j) = 2 and j #>> '{0,nombre}' = 'Marvin' and j #>> '{1,nombre}' = 'Beto'
    and jsonb_array_length(j #> '{0,puntos}') = 3 and jsonb_array_length(j #> '{1,puntos}') = 2 and (j #>> '{1,desde}')::timestamptz = now() - interval '15 min'
    and j #>> '{0,puntos,1,hueco}' = 'false' and j #>> '{0,puntos,2,hueco}' = 'true' and j #>> '{1,puntos,0,hueco}' = 'false');

  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); f := pg_temp.guarda(e, 'Beto'); h := pg_temp.releva(e, 'reception', '10 hours'); perform pg_temp.late(e, '9 hours');
  q := pg_temp.ronda(e, '3 hours', '-10 min', e.p);
  perform pg_temp.dice(e, pg_temp.lee('121 min', 0), pg_temp.lee('119 min', 80), pg_temp.lee('118 min', 500)); n := pg_temp.hay(e);
  select degrees into x from private.track_heading(h); v := x.degrees::text;
  perform pg_temp.releva(f, 'reception', '2 hours', '0');
  j := pg_temp.camino(adm, q); select degrees into x from private.track_heading(h);
  r := pg_temp.t(r, 'C543 (y C3 de la-estancia-guarda-la-hora-del-toque) el relevo se supo tarde: lo del anterior ya no se ve, ni en el camino ni en la flecha', n = 3 and v is not null and jsonb_array_length(j) = 1 and jsonb_array_length(j #> '{0,puntos}') = 1 and x.degrees is null
    and pg_temp.lugar(e, adm) ->> 'estado' = 'fuera_de_turno');
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, happened_at, lat, lng, accuracy_m, net)
  select gen_random_uuid(), e.g, e.co, e.s, h, now() - interval '118 min' + make_interval(secs => i2), 14.6 + 500 / 111194.93, -90.5, 80, 'con' from generate_series(1, 50) i2;
  select z.gps into v from private.zone_quality(e.s, 14.6 + 500 / 111194.93, -90.5, null) z;
  perform private.track_cleanup_tick();
  r := pg_temp.t(r, 'C543 ni en las zonas, y en la vuelta de cada hora se borra sin pasar al resumen', v = 'sin_datos' and pg_temp.hay(e) = 1 and not exists (select 1 from private.site_track_month where site_id = e.s));
  e := pg_temp.nueva(); f := pg_temp.guarda(e, 'Beto'); perform pg_temp.releva(e, 'reception', '3 hours'); perform pg_temp.late(e, '170 min'); perform pg_temp.dice(e, pg_temp.lee('100 min', 0), pg_temp.lee('50 min', 0));
  perform pg_temp.releva(f, 'reception', '4 hours', '1 hour'); perform private.track_cleanup_tick();
  r := pg_temp.t(r, 'C543 (y C4 de la-estancia-guarda-la-hora-del-toque) el toque del otro es anterior al suyo: el que lo tiene es él, y lo suyo se queda', pg_temp.hay(e) = 2
    and exists (select 1 from public.post_stays s2 where s2.guard_id = e.g and s2.ended_at is null) and not exists (select 1 from public.post_stays s2 where s2.guard_id = f.g and s2.ended_at is null));

  -- C544: la lectura llega antes que su recibo
  e := pg_temp.nueva(); a := pg_temp.lee('50 min', 0); v := pg_temp.dice(e, a); n := pg_temp.hay(e);
  perform pg_temp.releva(e, 'reception', '1 hour', '0'); perform pg_temp.late(e, '10 seconds'); w := pg_temp.dice(e, a);
  r := pg_temp.t(r, 'C544 espera a su recibo y entra con su hora', v = 'todavia_no' and n = 0 and w = 'guardada' and (select happened_at from private.guard_track where id = (a ->> 'id')::uuid) = now() - interval '50 min');
  e := pg_temp.nueva();
  r := pg_temp.t(r, 'C544 si nunca llega, a las 24 h se descarta', pg_temp.dice(e, pg_temp.lee('24:00:01', 0)) = 'descartada');

  -- C548: cubre sin recibir
  for x in select * from unnest(array['guard', 'supervisor', 'company_admin']) y(rol) loop
    e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); f := e; f.g := pg_temp.mk(x.rol, e.co, 'Quien cubre'); f.llave := 'cubre-' || f.g; f.tel := gen_random_uuid();
    insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key) values (encode(extensions.digest(f.llave, 'sha256'), 'hex'), f.g, e.co, f.tel);
    h := pg_temp.turno(e, '1 hour', '-5 hours');
    insert into public.shift_events (company_id, site_id, shift_id, event, via, covered_by, happened_at) values (e.co, e.s, h, 'covered', 'manual', f.g, now() - interval '30 min');
    j := pg_temp.manda(f, pg_temp.lee('1 min', 0));
    r := pg_temp.t(r, 'C548 cubre ' || x.rol || ' sin recibir: no se le sigue, no se guarda y se dice', j #>> '{orden,modo}' = 'no' and pg_temp.hay(f) = 0 and pg_temp.lugar(f, adm) ->> 'estado' = 'cubre');
    if x.rol = 'guard' then
      perform pg_temp.releva(f, 'reception', '20 min'); perform pg_temp.late(f, '19 min');
      r := pg_temp.t(r, 'C548 si recibe el puesto, se le sigue, con el fin del turno que cubre', pg_temp.manda(f, pg_temp.lee('1 min', 400)) #>> '{orden,motivo}' = 'fuera'
        and (select t.shift_end from private.track_turn(f.g, now()) t) = now() + interval '5 hours');
    end if;
  end loop;

  -- C549: desde cuándo está callado
  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
  insert into public.site_presence_timing (site_id, company_id, kind, orange_s, red_s, enabled) values (e.s, e.co, 'silent', 600, 1200, false);
  perform pg_temp.dice(e, pg_temp.lee('11 min', 0)); update private.guard_track set received_at = happened_at where guard_id = e.g;
  perform pg_temp.presente(e, '7 min'); v := pg_temp.lugar(e, adm) ->> 'frase'; perform pg_temp.presente(e, '11 min'); w := pg_temp.lugar(e, adm) ->> 'frase';
  r := pg_temp.t(r, 'C549 "Sin señales" en 10 min y apagada: a los 7 no lo da por callado; a los 11, sí', v = 'Está dentro del sitio, contando el margen de error.' and w like 'Dejó de reportar, y de esta zona faltan datos%');

  -- C553: terminó su horario y no ha entregado
  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); perform pg_temp.turno(e, '13 hours', '1 hour'); h := pg_temp.releva(e, 'reception', '13 hours'); perform pg_temp.late(e, '12 hours');
  v := pg_temp.dice(e, pg_temp.lee('61 min', 400), pg_temp.lee('59 min', 400), pg_temp.lee('58 min', 95), pg_temp.lee('57 min', null), pg_temp.lee('56 min', 0));
  r := pg_temp.t(r, 'C553 después de su horario solo entra lo de dentro  [' || v || ']', v = 'guardada,descartada,descartada,descartada,guardada');
  perform pg_temp.presente(e, '55 min');
  r := pg_temp.t(r, 'C553 latido recién llegado con su lectura en camino: no sale el renglón 0', pg_temp.lugar(e, adm) ->> 'frase' not like 'Su turno terminó%');
  perform pg_temp.presente(e, '10 seconds'); j := pg_temp.lugar(e, adm);
  r := pg_temp.t(r, 'C553 siguió reportando sin lecturas: "Su turno terminó", nunca "Está dentro"', j ->> 'frase' = 'Su turno terminó a las ' || private.hora(e.co, now() - interval '1 hour') || ' y no ha entregado el puesto. Si salió del sitio, ya no se guarda dónde está. Llámelo.');
  delete from private.guard_track where guard_id = e.g; j := pg_temp.lugar(e, adm);
  r := pg_temp.t(r, 'C553 lo mismo si no hay ni una lectura', j ->> 'estado' = 'sin_lecturas' and j ->> 'frase' like 'Su turno terminó%');
  insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at) values (e.co, e.s, e.p, h, e.g, 'admin_closed', now() - interval '5 min');
  v := pg_temp.dice(e, pg_temp.lee('30 min', 400), pg_temp.lee('29 min', 0));
  r := pg_temp.t(r, 'C553 administración le cierra el turno después: nada cambia  [' || v || ']', v = 'descartada,guardada');

  e := pg_temp.nueva(); perform pg_temp.turno(e, '13 hours', '1 hour'); perform pg_temp.turno(e, '1 hour', '-11 hours'); perform pg_temp.releva(e, 'reception', '13 hours'); perform pg_temp.late(e, '12 hours');
  v := pg_temp.dice(e, pg_temp.lee('10 min', 400));
  r := pg_temp.t(r, 'C553 con otro turno pegado, se sigue', v = 'guardada' and pg_temp.min_de(pg_temp.orden(e)) = 20);
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '30 hours'); perform pg_temp.late(e, '29 hours');
  w := pg_temp.dice(e, pg_temp.lee('10 min', 400));
  r := pg_temp.t(r, 'C553 sin turno cargado: hasta que deja el puesto', w = 'guardada' and pg_temp.orden(e) ->> 'modo' = 'seguir');
  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); perform pg_temp.turno(e, '24 hours', '12 hours'); perform pg_temp.turno(e, '-15 min', '-12 hours'); perform pg_temp.releva(e, 'reception', '5 min'); perform pg_temp.late(e, '4 min'); perform pg_temp.presente(e, '10 seconds');
  v := pg_temp.dice(e, pg_temp.lee('3 min', 95));
  r := pg_temp.t(r, 'C553 recibe antes de su hora: no carga con el turno de ayer', v = 'guardada' and pg_temp.lugar(e, adm) ->> 'frase' not like 'Su turno terminó%');
  e := pg_temp.nueva(); perform pg_temp.turno(e, '24 hours', '12 hours'); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
  r := pg_temp.t(r, 'C553 ayer tuvo turno y hoy recibe sin turno cargado: todo el día', pg_temp.dice(e, pg_temp.lee('10 min', 400)) = 'guardada');
  e := pg_temp.nueva(); perform pg_temp.turno(e, '12 hours', '1 min'); perform pg_temp.releva(e, 'reception', '12 hours'); perform pg_temp.late(e, '11 hours'); perform pg_temp.dice(e, pg_temp.lee('2 min', 400)); perform pg_temp.ronda(e, '10 min', '-20 min', e.p);
  r := pg_temp.t(r, 'C553 ronda abierta al fin del horario y él fuera: latido', pg_temp.orden(e) ->> 'modo' = 'latido');
  perform pg_temp.dice(e, pg_temp.lee('10 seconds', 0));
  r := pg_temp.t(r, 'C553 y si está dentro, la ronda sigue', pg_temp.orden(e) ->> 'motivo' = 'ronda');
  for x in select * from (values (60, 30), (10, 10)) y(falta, sigue) loop
    e := pg_temp.nueva(); perform pg_temp.turno(e, '11 hours', make_interval(mins => -x.falta)); perform pg_temp.releva(e, 'reception', '11 hours'); perform pg_temp.late(e, '10 hours'); perform pg_temp.dice(e, pg_temp.lee('1 second', 400));
    r := pg_temp.t(r, 'C553 se va ' || x.falta || ' min antes: se sigue ' || x.sigue || ' min', pg_temp.min_de(pg_temp.orden(e)) = x.sigue);
  end loop;

  -- C554: un turno entero sin internet
  e := pg_temp.nueva(); f := e; f.tel := gen_random_uuid(); f.llave := 'segundo-' || e.g;
  insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key) values (encode(extensions.digest(f.llave, 'sha256'), 'hex'), e.g, e.co, f.tel);
  a := pg_temp.lee('5 hours', 0); perform pg_temp.releva(e, 'reception', '8 hours', '1 min'); v := pg_temp.dice(e, a);
  perform pg_temp.releva(e, 'delivery', '1 hour', '0'); w := pg_temp.dice(e, a);
  r := pg_temp.t(r, 'C554 con el recibo abierto espera; ya cerrado, entra sin ningún latido  [' || v || ', ' || w || ']', v = 'todavia_no' and w = 'guardada');
  r := pg_temp.t(r, 'C554 un segundo teléfono del mismo recibo se descarta', pg_temp.dice(f, pg_temp.lee('4 hours', 0)) = 'descartada');
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '8 hours', '1 min'); perform pg_temp.late(e, '7 hours', gen_random_uuid()); perform pg_temp.releva(e, 'delivery', '1 hour', '0');
  r := pg_temp.t(r, 'C554 con latidos de otro teléfono, manda ese', pg_temp.dice(e, pg_temp.lee('5 hours', 0)) = 'descartada');

  -- C501: apagar el módulo con lecturas ya guardadas, y lo que no se dibuja del camino de una ronda
  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
  q := pg_temp.ronda(e, '10 min', '-20 min', e.p);
  perform pg_temp.dice(e, pg_temp.lee('8 min', 20), pg_temp.lee('6 min', 30, 0, 10, '{"mocked": true}'), pg_temp.lee('5 min', 40), pg_temp.lee('1 min', 60));
  r := pg_temp.t(r, 'C538 el camino no dibuja la falsa', jsonb_array_length(pg_temp.camino(adm, q) -> 0 -> 'puntos') = 3);
  update public.patrol_rounds set status = 'done', done_at = now() - interval '3 min', closed_at = now() where id = q;
  r := pg_temp.t(r, 'C538 ni lo que caminó después de leer el último punto', jsonb_array_length(pg_temp.camino(adm, q) -> 0 -> 'puntos') = 2);
  update public.company_modules set enabled = false where company_id = e.co and module = 'ubicacion';
  r := pg_temp.t(r, 'C501 módulo apagado con lecturas guardadas: ni la ficha ni el camino las muestran', pg_temp.lugar(e, adm) = '{"estado": "apagado"}' and pg_temp.camino(adm, q) = '[]');

  -- C503: rondas que ya no están abiertas
  for x in select * from (values ('cancelled', interval '-20 min', 'cancelada'), ('pending', interval '1 min', 'vencida, antes de que el reloj la cierre')) y(estado, cierra, que) loop
    e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '3 hours'); perform pg_temp.late(e, '170 min'); q := pg_temp.ronda(e, '10 min', x.cierra, e.p);
    update public.patrol_rounds set status = x.estado, closed_at = case when x.estado = 'cancelled' then now() end where id = q;
    r := pg_temp.t(r, 'C503 ronda ' || x.que || ': no se sigue', pg_temp.orden(e) ->> 'modo' = 'latido');
  end loop;
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '3 hours'); q := pg_temp.ronda(e, '10 min', '-20 min', e.p);
  v := (private.track_round(h, now()) = q)::text;
  update public.patrol_rounds set status = 'cancelled' where id = q;
  r := pg_temp.t(r, 'C541 una ronda cancelada no se queda con ninguna lectura', v = 'true' and private.track_round(h, now()) is null);

  -- C519: qué latidos dicen qué teléfono lleva el turno
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '6 hours', gen_random_uuid());
  r := pg_temp.t(r, 'C519 un latido de antes de recibir no decide el teléfono', pg_temp.dice(e, pg_temp.lee('1 min', 0)) = 'todavia_no');
  h := gen_random_uuid(); insert into public.sites (id, company_id, name, lat, lng, radius_m) values (h, e.co, 'Otro sitio', 14.7, -90.6, 100);
  f := e; f.s := h; perform pg_temp.late(f, '4 hours');
  r := pg_temp.t(r, 'C519 ni uno de otro sitio', pg_temp.dice(e, pg_temp.lee('1 min', 0)) = 'todavia_no');
  perform pg_temp.late(e, '4 hours');
  r := pg_temp.t(r, 'C519 y con el del turno, entra', pg_temp.dice(e, pg_temp.lee('1 min', 0)) = 'guardada');
  update private.panic_tickets set phone_key = null where guard_id = e.g;
  v := pg_temp.dice(e, pg_temp.lee('30 seconds', 0));
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '8 hours', '1 min'); perform pg_temp.releva(e, 'delivery', '1 hour', '0');
  update private.panic_tickets set phone_key = null where guard_id = e.g;
  r := pg_temp.t(r, 'C519 una llave que no dice de qué teléfono es: descarta, también en un turno entero sin latidos', v = 'descartada' and pg_temp.dice(e, pg_temp.lee('5 hours', 0)) = 'descartada');

  -- C516 y C520: lo que no cabe, y la empresa inactiva
  e := pg_temp.nueva(); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours');
  v := pg_temp.dice(e, pg_temp.lee('2 min', 0, 0, 10, jsonb_build_object('carrier', repeat('x', 60))));
  r := pg_temp.t(r, 'C516 una compañía de nombre larguísimo se recorta, no se pierde la lectura', v = 'guardada'
    and (select length(g.carrier) from private.guard_track g where g.guard_id = e.g) = 40);
  begin perform pg_temp.manda(e, (select jsonb_agg(pg_temp.lee('1 min', 0)) from private.track_limits() l, generate_series(1, l.batch_max + 1))); v := 'entró';
  exception when invalid_parameter_value then v := sqlerrm; end;
  r := pg_temp.t(r, 'C516 más lecturas que el tope de un envío: se rechaza entero', v = 'Demasiadas lecturas en un envío.' and pg_temp.hay(e) = 1);
  update public.companies set active = false where id = e.co;
  begin v := pg_temp.dice(e, pg_temp.lee('1 min', 0)); exception when insufficient_privilege then v := sqlerrm; end;
  r := pg_temp.t(r, 'C520 empresa inactiva: no autorizado', v = 'no autorizado' and pg_temp.hay(e) = 1);

  -- C525: lo apagado no da nombre
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); perform pg_temp.dice(e, pg_temp.lee('2 min', 60), pg_temp.lee('1 min', 0));
  insert into public.patrol_points (company_id, site_id, name, code, lat, lng) values (e.co, e.s, 'Bodega', 'DAG1:' || gen_random_uuid(), 14.6 - 100 / 111194.93, -90.5);
  insert into public.site_marks (company_id, site_id, kind, name, lat, lng, heading, range_m) values (e.co, e.s, 'entrada', 'Portón sur', 14.6 - 40 / 111194.93, -90.5, 0, null);
  select t.toward into v from private.track_heading(h) t; update public.site_marks set active = false where site_id = e.s;
  select t.toward into w from private.track_heading(h) t; update public.patrol_points set active = false where site_id = e.s;
  select t.toward into c from private.track_heading(h) t;
  r := pg_temp.t(r, 'C525 una entrada o un punto que ya quitaron no da nombre  [' || concat_ws(', ', v, w, c) || ']', v = 'hacia Portón sur' and w = 'hacia Bodega' and c = 'hacia el sur');

  -- C526: qué lecturas cuentan en la zona, y cuántas veces se pregunta por cada recibo
  e := pg_temp.nueva(); perform pg_temp.zona(e, 0, 40, 4, 0, 0);
  update private.guard_track set is_mocked = true, accuracy_m = 80 where id in (select g.id from private.guard_track g where g.company_id = e.co limit 20);
  select z.gps into v from private.zone_quality(e.s, 14.6, -90.5, 'Tigo') z;
  r := pg_temp.t(r, 'C526 las falsas no cuentan contra la zona', v = 'casi_nunca');
  update private.guard_track set is_mocked = false, happened_at = happened_at - interval '40 days' where company_id = e.co;
  update public.post_handovers set happened_at = happened_at - interval '60 days' where company_id = e.co;
  select z.gps into v from private.zone_quality(e.s, 14.6, -90.5, 'Tigo') z;
  r := pg_temp.t(r, 'C526 las de más de 30 días tampoco', v = 'sin_datos');
  e := pg_temp.nueva(); for i in 1..3 loop perform pg_temp.zona(e, 0, 2000, 4, 0, 0); end loop;
  -- La de verdad sigue contestando; la de encima cuenta. Declarada igual (stable), para que Postgres la trate igual.
  create sequence private.zz_preguntas;
  alter function private.track_turn(uuid, timestamptz, uuid) rename to zz_track_turn;
  create function private.track_turn(p_guard uuid, p_at timestamptz, p_reception uuid default null)
    returns table(reception_id uuid, guard_id uuid, company_id uuid, site_id uuid, post_id uuid, since timestamptz, until timestamptz, shift_end timestamptz)
    language plpgsql stable security definer set search_path to '' rows 1 as $f$
    begin perform nextval('private.zz_preguntas'); return query select * from private.zz_track_turn(p_guard, p_at, p_reception); end $f$;
  select z.gps into v from private.zone_quality(e.s, 14.6, -90.5, 'Tigo') z;
  select case when s.is_called then s.last_value else 0 end into n from private.zz_preguntas s;
  drop function private.track_turn(uuid, timestamptz, uuid);
  alter function private.zz_track_turn(uuid, timestamptz, uuid) rename to track_turn;
  r := pg_temp.t(r, 'C526 seis mil lecturas de 3 recibos: se pregunta una vez por recibo  [' || n || ']', v = 'casi_nunca' and n = 3);

  -- C534: qué va al resumen del mes
  e := pg_temp.nueva(); h := pg_temp.releva(e, 'reception', '100 days');
  insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, happened_at, lat, lng, accuracy_m, is_mocked, net)
  select gen_random_uuid(), e.g, e.co, e.s, h, now() - interval '95 days' + make_interval(secs => ii * 30), case when ii <> 2 then 14.6 end, case when ii <> 2 then -90.5 end,
         case when ii <> 2 then 10 end, ii = 3, 'con' from generate_series(1, 3) ii;
  perform private.track_cleanup_tick();
  r := pg_temp.t(r, 'C534 al resumen van la buena y la que no dio ubicación, no la falsa; las tres se borran', pg_temp.hay(e) = 0
    and (select sum(m.reads) || '/' || sum(m.bad_gps) from private.site_track_month m where m.site_id = e.s) = '2/1');

  -- C548: con el puesto de su sitio recibido, cubre en otro sin recibirlo allá
  e := pg_temp.nueva(); adm := pg_temp.mk('company_admin', e.co, 'Admin'); perform pg_temp.releva(e, 'reception', '5 hours'); perform pg_temp.late(e, '4 hours'); perform pg_temp.dice(e, pg_temp.lee('1 min', 0));
  f := e; f.s := gen_random_uuid(); f.p := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (f.s, e.co, 'Sitio B', 14.7, -90.6, 100);
  insert into public.site_posts (id, company_id, site_id, name) values (f.p, e.co, f.s, 'Garita B');
  j := pg_temp.lugar(f, adm);
  r := pg_temp.t(r, 'C548 pedido desde la ficha de un sitio donde no está: no dice dónde está', j = '{"estado": "fuera_de_turno"}');
  f.g := (pg_temp.guarda(e, 'Titular B', f.s)).g; h := pg_temp.turno(f, '1 hour', '-6 hours'); f.g := e.g;
  insert into public.shift_events (company_id, site_id, shift_id, event, via, covered_by, happened_at) values (e.co, f.s, h, 'covered', 'manual', e.g, now() - interval '20 min');
  r := pg_temp.t(r, 'C548 tiene el puesto del sitio A y cubre en B sin recibir: B lo dice, y A lo sigue mostrando',
    pg_temp.lugar(f, adm) = '{"estado": "cubre"}' and pg_temp.lugar(e, adm) ->> 'estado' = 'ok');

  -- C553: un turno cancelado no pone hora de salida
  e := pg_temp.nueva(); h := pg_temp.turno(e, '13 hours', '1 hour'); perform pg_temp.releva(e, 'reception', '13 hours'); perform pg_temp.late(e, '12 hours');
  v := pg_temp.dice(e, pg_temp.lee('10 min', 400)); update public.shifts set cancelled = true where id = h;
  w := pg_temp.dice(e, pg_temp.lee('9 min', 400));
  r := pg_temp.t(r, 'C553 un turno cancelado no cuenta como su horario  [' || v || ', ' || w || ']', v = 'descartada' and w = 'guardada');

  raise exception E'\nINFORME:%', r;
end $$;
