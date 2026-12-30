-- El contorno de un sitio: public.save_site_outline, public.site_outline_view, public.site_outline_outside, private.outline_check y
-- private.outline_has. Casos C301 a C308, C310 y C311 de docs/disenos/vista-contorno.md. Los de dos conexiones están en
-- dos_conexiones/editar_contorno.sh y la copia de staging, en dos_conexiones/contorno_anonimizado.sh.
-- Datos propios; termina en error con el INFORME y todo se deshace. Esperado: todo "ok".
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

-- [quien] hace [orden] con sus permisos de verdad. Contesta el error, o vacío.
create function pg_temp.haz(quien uuid, orden text) returns text language plpgsql as $f$
declare e text := '';
begin
  perform pg_temp.as_user(quien);
  begin execute orden; exception when others then e := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return e;
end $f$;
create function pg_temp.guarda(quien uuid, sitio uuid, forma jsonb, puesto boolean, vista text) returns text language sql as $f$
  select pg_temp.haz(quien, format('select public.save_site_outline(%L, %L, %L, %L)', sitio, forma, puesto, vista)) $f$;
create function pg_temp.pide(quien uuid, orden text) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.as_user(quien);
  begin execute orden into j; exception when insufficient_privilege then j := null; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
create function pg_temp.ve(quien uuid, sitio uuid) returns jsonb language sql as $f$ select pg_temp.pide(quien, format('select public.site_outline_view(%L)', sitio)) $f$;
create function pg_temp.fuera(quien uuid, sitio uuid, forma jsonb, puestos jsonb default '[]') returns jsonb language sql as $f$
  select pg_temp.pide(quien, format('select public.site_outline_outside(%L, %L, %L)', sitio, forma, puestos)) $f$;
-- Un lugar a [este] y [norte] metros del centro del sitio, y una forma con varios.
create function pg_temp.lugar(este float8, norte float8) returns jsonb language sql as $f$
  select jsonb_build_array(14.6 + norte / 110540, -90.5 + este / (111320 * cos(radians(14.6)))) $f$;
create function pg_temp.forma(variadic m float8[]) returns jsonb language sql as $f$
  select jsonb_agg(pg_temp.lugar(m[i], m[i + 1]) order by i) from generate_series(1, array_length(m, 1), 2) i $f$;
create function pg_temp.dentro(f jsonb, este float8, norte float8) returns boolean language sql as $f$
  select private.outline_has(f, (pg_temp.lugar(este, norte) ->> 0)::float8, (pg_temp.lugar(este, norte) ->> 1)::float8) $f$;
create function pg_temp.reves(f jsonb) returns jsonb language sql as $f$ select jsonb_agg(c order by n desc) from jsonb_array_elements(f) with ordinality t(c, n) $f$;
-- Contesta "número de esquina · mensaje" si la forma no sirve, o vacío.
create function pg_temp.sirve(f jsonb) returns text language plpgsql as $f$
declare d text;
begin
  perform private.outline_check(f); return '';
exception when others then get stacked diagnostics d = pg_exception_detail; return d || ' · ' || sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.foto(sitio uuid) returns text language sql as $f$
  select md5(coalesce((select o::text from public.site_outlines o where o.site_id = sitio), '')
             || coalesce((select string_agg(c::text, '|' order by c.corner) from public.site_outline_corners c where c.site_id = sitio), '')) $f$;
create function pg_temp.anotado(sitio uuid) returns text language sql as $f$
  select replace(detail, sitio::text, 'sitio') from public.audit_log where action = 'site_outline_saved' and detail like sitio::text || '%' order by id desc limit 1 $f$;

-- C311: un guarda marca su llegada, reporta y lee un punto de ronda en [este, norte]. Contesta todo lo que quedó escrito que dependa del lugar.
create function pg_temp.trabaja(sitio uuid, guarda uuid, este float8, norte float8) returns text language plpgsql as $f$
declare la float8 := (pg_temp.lugar(este, norte) ->> 0)::float8; lo float8 := (pg_temp.lugar(este, norte) ->> 1)::float8; e text;
begin
  e := pg_temp.haz(guarda, format('select public.record_verification(gen_random_uuid(), %L, null, ''shift_start'', ''password_fallback'', null, null, %s, %s, ''x'', null, now(), null, 5)', sitio, la, lo))
    || pg_temp.haz(guarda, format('select public.guard_beat(gen_random_uuid(), now(), %s, %s, 5, 60, false, ''{"location":"ok","gps_on":true}'', false)', la, lo))
    || pg_temp.haz(guarda, format('select public.patrol_scan(gen_random_uuid(), %L, %s, %s, now(), null, 5, false)', upper(left(replace(sitio::text, '-', ''), 18)), la, lo));

  return e || ' llegada ' || coalesce((select string_agg(concat_ws(',', round(distance_m::numeric, 1), within_perimeter, flagged, flag_reason), ';' order by happened_at) from public.shift_verifications where guard_id = guarda), '-')
    || ' reporte ' || coalesce((select string_agg(concat_ws(',', round(distance_m::numeric, 1), inside_site), ';' order by happened_at) from public.guard_beats where guard_id = guarda), '-')
    || ' presencia ' || coalesce((select concat_ws(',', inside_site, outside_since is not null) from public.guard_presence where guard_id = guarda), '-')
    || ' punto ' || coalesce((select string_agg(concat_ws(',', round(distance_m::numeric, 1), outside), ';' order by scanned_at) from public.patrol_scans where guard_id = guarda), '-')
    || ' alertas ' || coalesce((select string_agg(title || ',' || severity, ';' order by title) from public.alerts where guard_id = guarda), '-');
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); sb uuid := gen_random_uuid(); sm uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid(); k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  adm uuid; sup uuid; sup2 uuid; g uuid; mon uuid; cli uuid; res uuid; sa uuid; b_adm uuid; mon2 uuid;
  cuadro jsonb := pg_temp.forma(-50, -50, 50, -50, 50, 50, -50, 50);
  ele jsonb := pg_temp.forma(-50, -50, 50, -50, 50, 0, 0, 0, 0, 50, -50, 50);       -- el hueco es la esquina noreste
  rombo jsonb := pg_temp.forma(0, -50, 80, 0, 0, 50, -80, 0);
  r text := ''; r2 text; e text; e2 text; j jsonb; l jsonb; m text; f text; n int; n2 int; v uuid; a uuid; b uuid; todo text := ''; x float8; y float8;
begin
  insert into public.companies (id, name) values (co, 'Contorno A'), (co2, 'Contorno B');
  insert into public.company_modules (company_id, module, enabled)
    select c, k.key, true from unnest(array[co, co2]) c, public.modules k where not k.always_on on conflict (company_id, module) do update set enabled = true;
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente');
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s, co, cl, 'Sitio uno', 14.6, -90.5, 100), (s2, co, null, 'Sitio dos', 14.6, -90.5, 100), (sb, co2, null, 'Sitio B', 14.6, -90.5, 100), (sm, co, null, 'Se mueve', 14.6, -90.5, 100);
  sa := pg_temp.mk('super_admin', null, 'Super'); adm := pg_temp.mk('company_admin', co, 'Admin'); b_adm := pg_temp.mk('company_admin', co2, 'Admin B');
  sup := pg_temp.mk('supervisor', co, 'Supervisor uno'); sup2 := pg_temp.mk('supervisor', co, 'Supervisor dos');
  g := pg_temp.mk('guard', co, 'Guarda'); mon := pg_temp.mk('monitoreo', co, 'Operador'); mon2 := pg_temp.mk('monitoreo', co2, 'Operador B');
  cli := pg_temp.mk('client', co, 'Cliente', cl); res := pg_temp.mk('resident', co, 'Condomino', cl);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s2, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);

  -- ===== C301 y C310 =====
  r := pg_temp.t(r, 'C301 sin dibujar: no hay contorno, y lo puede dibujar', (select v1 - 'marca' = '{"puede": true, "activo": false, "esquinas": []}' from pg_temp.ve(sup, s) v1));
  e := pg_temp.guarda(sup, s, ele, true, pg_temp.ve(sup, s) ->> 'marca');
  j := pg_temp.ve(sup, s);
  r := pg_temp.t(r, 'C301 queda con sus esquinas en orden, puesto, con quién y cuándo ' || e, e = '' and j -> 'esquinas' = ele and (j ->> 'activo')::boolean
    and (select updated_by = sup and updated_at = now() and active from public.site_outlines where site_id = s)
    and (select string_agg(corner::text, ',' order by corner) from public.site_outline_corners where site_id = s) = '1,2,3,4,5,6');
  r := pg_temp.t(r, 'C310 queda escrito: ' || coalesce(pg_temp.anotado(s), ''), pg_temp.anotado(s) = 'sitio · contorno dibujado · 6 esquinas'
    and (select actor = sup from public.audit_log where action = 'site_outline_saved' and company_id = co));

  -- ===== C302 =====
  f := pg_temp.foto(s); select count(*) into n from public.audit_log where company_id = co;
  e := pg_temp.guarda(sup, s, ele, true, md5('')) || pg_temp.guarda(sup, s, null, true, 'otra cosa') || pg_temp.guarda(sup, s2, null, false, null) || pg_temp.guarda(adm, s2, null, false, null);
  select count(*) into n2 from public.audit_log where company_id = co;
  r := pg_temp.t(r, 'C302 el mismo envío otra vez, o quitar lo que no hay: sí, sin cambiar ni anotar nada ' || e, e = '42501 no autorizado' and f = pg_temp.foto(s) and n = n2
    and not exists (select 1 from public.site_outlines where site_id = s2));

  -- ===== C303 =====
  r2 := '';
  for e, l, m in
    select * from (values
      ('dos esquinas', pg_temp.forma(0, 0, 50, 0), '22023 El contorno necesita al menos 3 esquinas.'),
      ('ninguna', '[]', '22023 El contorno necesita al menos 3 esquinas.'),
      ('101', (select jsonb_agg(pg_temp.lugar(100 * cos(k * pi() / 50.5), 100 * sin(k * pi() / 50.5))) from generate_series(1, 101) k), '22023 Ya tiene 100 esquinas, que es el máximo. Quite una para agregar otra.'),
      ('no es lista', '{}', '22023 contorno inválido'),
      ('se cruza', pg_temp.forma(-50, -50, 50, 50, 50, -50, -50, 50), '4 · 22023 La línea se cruza. Mueva la esquina marcada en rojo.'),
      ('se cruza al cerrar', pg_temp.forma(0, 0, 100, 0, 100, 100, 50, -50), '4 · 22023 La línea se cruza. Mueva la esquina marcada en rojo.'),
      ('juntas', pg_temp.forma(-50, -50, 50, -50, 50, 50, 50.5, 50.5), '4 · 22023 Hay dos esquinas en el mismo lugar. Quite una.'),
      ('primera repetida', pg_temp.forma(-50, -50, 50, -50, 50, 50, -50, -50), '4 · 22023 Hay dos esquinas en el mismo lugar. Quite una.'),
      ('punta sin ancho', pg_temp.forma(-50, -50, 50, -50, 90, -50, 50, -50.05, 50, 50, -50, 50), '4 · 22023 Hay dos esquinas en el mismo lugar. Quite una.'),
      ('se devuelve', pg_temp.forma(-50, -50, 90, -50, 50, -50, 50, 50, -50, 50), '3 · 22023 La esquina 3 cae sobre otro lado. Muévala o quítela.'),
      ('se devuelve en diagonal', pg_temp.forma(-50, -50, 90, 90, 20, 20, 0, 80), '3 · 22023 La esquina 3 cae sobre otro lado. Muévala o quítela.'),
      ('sobre otro lado', pg_temp.forma(-50, -50, 50, -50, 50, 50, 0, -50, -50, 50), '4 · 22023 La esquina 4 cae sobre otro lado. Muévala o quítela.'),
      ('en línea', pg_temp.forma(0, 0, 50, 50, 100, 100, 20, 20), '3 · 22023 Las esquinas están en línea recta y no encierran nada. Mueva la esquina 3.'),
      ('99 m²', pg_temp.forma(0, 0, 11, 0, 11, 9, 0, 9), '22023 Es muy pequeño para ser un sitio. Aléjelo o agregue esquinas.'),
      ('coordenada de 91', jsonb_set(cuadro, '{1,0}', '91'), '2 · 22023 La esquina 2 no trae bien su lugar.'),
      ('coordenada a medias', jsonb_set(cuadro, '{2}', '[14.6]'), '3 · 22023 La esquina 3 no trae bien su lugar.'),
      ('coordenada nula', jsonb_set(cuadro, '{0,1}', 'null'), '1 · 22023 La esquina 1 no trae bien su lugar.'),
      ('coordenada en letras', jsonb_set(cuadro, '{0,1}', '"-90.5"'), '1 · 22023 La esquina 1 no trae bien su lugar.')) q
  loop
    f := pg_temp.foto(s);
    e2 := pg_temp.guarda(adm, s, l, true, pg_temp.ve(adm, s) ->> 'marca');
    if ltrim(pg_temp.sirve(l), ' ·') <> m or m not like '%' || e2 or e2 = '' or f <> pg_temp.foto(s) then r2 := r2 || ' [' || e || ': ' || pg_temp.sirve(l) || ' | ' || e2 || ']'; end if;
  end loop;
  r := pg_temp.t(r, 'C303 las que no sirven dicen por qué y cuál esquina, y no se guarda nada' || r2, r2 = '');
  r2 := pg_temp.sirve(pg_temp.forma(-50, -50, 0, -50, 50, -50, 50, 50, -50, 50)) || pg_temp.sirve(pg_temp.forma(0, 0, 11, 0, 11, 10, 0, 10)) || pg_temp.sirve(pg_temp.forma(0, 0, 60, 0, 0, 60))
    || pg_temp.sirve((select jsonb_agg(pg_temp.lugar(100 * cos(k * pi() / 50), 100 * sin(k * pi() / 50))) from generate_series(1, 100) k)) || pg_temp.sirve(pg_temp.reves(ele));
  r := pg_temp.t(r, 'C303 sí entran: un lado recto con una esquina de más, 110 m², un triángulo, 100 esquinas y la L al revés ' || r2, r2 = '');
  e := pg_temp.guarda(adm, s, pg_temp.forma(-50, -50, 50, -50, 0, 2400), true, pg_temp.ve(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C303 una esquina muy lejos: ' || e, e like '22023 Ese lugar queda a 2,4__ m del sitio. Póngalo más cerca.');
  r := pg_temp.t(r, 'C303 un sitio sin ubicación no existe en la base: no hay desde dónde medir mal',
    (select bool_and(attnotnull) from pg_attribute where attrelid = 'public.sites'::regclass and attname in ('lat', 'lng')));
  r := pg_temp.t(r, 'C303 sin decir si queda puesto, tampoco', pg_temp.guarda(adm, s, cuadro, null, pg_temp.ve(adm, s) ->> 'marca') like '22023%');

  -- ===== C304 =====
  r2 := '';
  foreach l in array array[ele, pg_temp.reves(ele), (ele - 0) || jsonb_build_array(ele -> 0)] loop
    for e, x, y, n in select * from (values ('en la pata', -25, 25, 1), ('en el hueco', 25, 25, 0), ('abajo', 25, -25, 1), ('lejos', 0, 300, 0), ('en una esquina', 50, -50, 1), ('en la esquina de adentro', 0, 0, 1),
        ('a la altura de una esquina, a la derecha', 60, 0, 0), ('a la altura de una esquina, a la izquierda', -60, 0, 0), ('a esa altura, adentro', -25, 0, 1), ('a la altura de arriba, afuera', 25, 50, 0),
        ('5 cm fuera de un lado', 50.05, -25, 1), ('20 cm fuera', 50.2, -25, 0), ('sobre un lado', 50, -25, 1), ('en la prolongación de un lado', 80, -50, 0)) q loop
      if pg_temp.dentro(l, x, y) <> (n = 1) then r2 := r2 || ' [' || e || ']'; end if;
    end loop;
  end loop;
  r := pg_temp.t(r, 'C304 dentro y fuera de una L, en cualquier sentido y desde cualquier esquina' || r2, r2 = '' and ((14.6 + 25 / 110540.0) is not null));
  -- El lado inclinado del rombo va de (0, -50) a (80, 0). Hacia afuera es (50, -80) / 94.34.
  r2 := '';
  for e, x, n in select * from (values ('encima', 0, 1), ('5 cm fuera', 0.05, 1), ('20 cm fuera', 0.2, 0), ('20 cm dentro', -0.2, 1)) q loop
    for i in 1..9 loop
      if pg_temp.dentro(rombo, 8 * i + x * 50 / sqrt(8900), -50 + 5 * i - x * 80 / sqrt(8900)) <> (n = 1) then r2 := r2 || ' [' || e || ' ' || i || ']'; end if;
    end loop;
  end loop;
  r := pg_temp.t(r, 'C304 sobre un lado inclinado no decide el azar' || r2, r2 = '');
  l := jsonb_build_array(pg_temp.lugar(0, 45) , pg_temp.lugar(45, 45));
  j := pg_temp.fuera(adm, s, ele, jsonb_build_array(jsonb_build_object('id', 'a', 'lat', l -> 0 -> 0, 'lng', l -> 0 -> 1), jsonb_build_object('id', 'b', 'lat', l -> 1 -> 0, 'lng', l -> 1 -> 1)));
  update public.sites set lat = 14.601, lng = -90.499 where id = s;
  r := pg_temp.t(r, 'C304 mover el pin del sitio no cambia ninguna respuesta', j = '[{"id": "b", "que": "puesto"}]'
    and (select jsonb_agg(q) from jsonb_array_elements(pg_temp.fuera(adm, s, ele, jsonb_build_array(jsonb_build_object('id', 'a', 'lat', l -> 0 -> 0, 'lng', l -> 0 -> 1), jsonb_build_object('id', 'b', 'lat', l -> 1 -> 0, 'lng', l -> 1 -> 1)))) q where q ->> 'que' = 'puesto') = j);
  update public.sites set lat = 14.6, lng = -90.5 where id = s;

  -- ===== C305 =====
  insert into public.patrol_points (id, company_id, site_id, name, code, lat, lng, active) values
    (p1, co, s, 'Adentro', 'CONTORNOPUNTO00001', 14.6, -90.5, true), (p2, co, s, 'En el hueco', 'CONTORNOPUNTO00002', (pg_temp.lugar(25, 25) ->> 0)::float8, (pg_temp.lugar(25, 25) ->> 1)::float8, true),
    (p3, co, s, 'Quitado', 'CONTORNOPUNTO00003', 14.7, -90.5, false), (gen_random_uuid(), co, s, 'Sin lugar', 'CONTORNOPUNTO00004', null, null, true);
  insert into public.site_marks (id, company_id, site_id, kind, name, lat, lng, heading, range_m, active) values
    (k1, co, s, 'ambas', 'Portón', (pg_temp.lugar(0, 60) ->> 0)::float8, -90.5, 0, null, true), (k2, co, s, 'camara', 'Cámara', (pg_temp.lugar(0, 70) ->> 0)::float8, -90.5, 0, 25, true),
    (k3, co, s, 'entrada', 'Quitada', 14.7, -90.5, 0, null, false);
  j := pg_temp.fuera(sup, s, ele);
  r := pg_temp.t(r, 'C305 encuentra solo los puntos, las entradas y las cámaras que quedan fuera; los quitados no cuentan ' || replace(replace(replace(j::text, p2::text, 'p2'), k1::text, 'k1'), k2::text, 'k2'),
    j = jsonb_build_array(jsonb_build_object('que', 'camara', 'id', k2), jsonb_build_object('que', 'entrada', 'id', k1), jsonb_build_object('que', 'punto', 'id', p2)));
  insert into public.patrol_points (id, company_id, site_id, name, code, map_lat, map_lng, map_at) values (gen_random_uuid(), co, s, 'Recién puesto', 'CONTORNOPUNTO00005', 14.601, -90.5, now());
  r := pg_temp.t(r, 'C305 también uno que otra persona puso hace un instante, sin confirmar todavía', jsonb_array_length(pg_temp.fuera(sup, s, ele)) = 4);
  r := pg_temp.t(r, 'C305 y la ubicación del sitio', pg_temp.fuera(adm, s, pg_temp.forma(20, 20, 60, 20, 60, 60, 20, 60)) @> jsonb_build_array(jsonb_build_object('que', 'sitio', 'id', s)));
  r := pg_temp.t(r, 'C305 si la forma no sirve, lo dice: no contesta que todo quedó dentro', pg_temp.haz(adm, format('select public.site_outline_outside(%L, %L)', s, pg_temp.forma(0, 0, 50, 0))) like '22023 El contorno necesita%'
    and pg_temp.haz(adm, format('select public.site_outline_outside(%L, %L, %L)', s, ele, '{}')) like '22023%');
  r := pg_temp.t(r, 'C305 mirar no guarda nada', pg_temp.ve(adm, s) -> 'esquinas' = ele);

  -- ===== C306: quién lo ve, cuenta por cuenta =====
  -- La lista está escrita a mano a propósito: si private.can_see_rounds se abre a alguien más, esto tiene que ponerse en rojo.
  r2 := '';
  insert into public.monitor_covers (company_id, user_id, expires_at) values (co, sup2, now() + interval '4 hours');
  for v, e, e2 in select * from (values (sa, 'súper admin', 'cambia'), (adm, 'administrador', 'cambia'), (sup, 'supervisor del sitio', 'cambia'), (mon, 'monitoreo', 've'), (sup2, 'supervisor que cubre monitoreo', 've'),
      (g, 'guarda', 'nada'), (cli, 'cliente', 'nada'), (res, 'residente', 'nada'), (b_adm, 'administrador de otra empresa', 'nada'), (mon2, 'monitoreo de otra empresa', 'nada')) q loop
    j := pg_temp.ve(v, s); m := pg_temp.guarda(v, s, ele, true, null);
    if (case when j is null then 'nada' when j -> 'esquinas' <> ele then 'raro' when m = '' and (j ->> 'puede')::boolean then 'cambia' when m like '42501%' and not (j ->> 'puede')::boolean then 've' else 'raro' end) <> e2
       or (e2 = 'nada' and m not like '42501%') or (pg_temp.fuera(v, s, ele) is null) = (e2 = 'cambia') then r2 := r2 || ' [' || e || ': ' || m || ']'; end if;
  end loop;
  delete from public.monitor_covers where user_id = sup2;
  if pg_temp.ve(sup2, s) is not null or pg_temp.guarda(sup2, s, ele, true, null) not like '42501%' then r2 := r2 || ' [supervisor de otro sitio]'; end if;
  r := pg_temp.t(r, 'C306 ven y cambian súper admin, administrador y supervisor del sitio; monitoreo y quien lo cubre solo ven; los demás, nada' || r2, r2 = '');
  r2 := '';
  foreach v in array array[sa, adm, sup, mon, g, cli, res] loop
    foreach e in array array['select site_id from public.site_outlines', 'select lat from public.site_outline_corners', 'delete from public.site_outline_corners', 'update public.site_outlines set active = false',
                             'update public.site_outline_corners set lat = 1', 'insert into public.site_outlines (site_id, company_id) select id, company_id from public.sites'] loop
      if pg_temp.haz(v, e) not like '42501%' then r2 := r2 || ' [' || e || ']'; end if;
    end loop;
  end loop;
  r := pg_temp.t(r, 'C306 nadie lee ni escribe las tablas directo' || r2, r2 = '');
  select string_agg(p.oid::regprocedure::text, ', ') into r2 from pg_proc p where p.oid in ('public.site_outline_view(uuid)'::regprocedure, 'public.site_outline_outside(uuid,jsonb,jsonb)'::regprocedure,
    'public.save_site_outline(uuid,jsonb,boolean,text)'::regprocedure, 'private.outline_has(jsonb,double precision,double precision)'::regprocedure, 'private.outline_check(jsonb)'::regprocedure)
    and (has_function_privilege('anon', p.oid, 'execute') or (p.pronamespace = 'private'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute')));
  r := pg_temp.t(r, 'C306 sin sesión, nada ' || coalesce(r2, ''), r2 is null and not has_table_privilege('anon', 'public.site_outlines', 'select') and not has_table_privilege('anon', 'public.site_outline_corners', 'select')
    and (select bool_and(relrowsecurity) from pg_class where oid in ('public.site_outlines'::regclass, 'public.site_outline_corners'::regclass)));

  -- ===== C307 =====
  e := pg_temp.guarda(adm, sm, cuadro, true, pg_temp.ve(adm, sm) ->> 'marca') || pg_temp.guarda(adm, sm, null, false, pg_temp.ve(adm, sm) ->> 'marca');
  j := pg_temp.ve(adm, sm);
  r := pg_temp.t(r, 'C307 quitarlo es apagarlo: la forma sigue, quien edita la ve y monitoreo no ' || e, e = '' and not (j ->> 'activo')::boolean and j -> 'esquinas' = cuadro
    and pg_temp.ve(mon, sm) - 'marca' = '{"puede": false, "activo": false, "esquinas": []}');
  r := pg_temp.t(r, 'C310 y queda escrito: ' || coalesce(pg_temp.anotado(sm), ''), pg_temp.anotado(sm) = 'sitio · contorno quitado · 4 esquinas');
  update public.sites set lat = 14.65 where id = sm;  -- a más de 5 km
  r := pg_temp.t(r, 'C307 si movieron el sitio, antes de volver a ponerlo dice que su ubicación queda fuera', pg_temp.fuera(adm, sm, cuadro) = jsonb_build_array(jsonb_build_object('que', 'sitio', 'id', sm)));
  e := pg_temp.guarda(adm, sm, cuadro, true, pg_temp.ve(adm, sm) ->> 'marca');
  r := pg_temp.t(r, 'C307 y se puede volver a poner, igual que estaba ' || e, e = '' and (pg_temp.ve(adm, sm) ->> 'activo')::boolean and pg_temp.ve(adm, sm) -> 'esquinas' = cuadro and pg_temp.anotado(sm) = 'sitio · contorno puesto otra vez · 4 esquinas');
  f := pg_temp.foto(sm);
  e := pg_temp.guarda(adm, sm, jsonb_set(cuadro, '{2}', pg_temp.lugar(60, 60)), true, pg_temp.ve(adm, sm) ->> 'marca');
  r := pg_temp.t(r, 'C307 con el sitio movido, una esquina a un lugar muy lejos no entra: ' || e, e like '22023 Ese lugar queda a 5,%' and f = pg_temp.foto(sm));
  update public.sites set lat = 14.617 where id = sm;  -- a unos 1.9 km: las viejas de abajo ya quedan muy lejos, una de arriba no
  e := pg_temp.guarda(adm, sm, jsonb_set(cuadro, '{2}', pg_temp.lugar(60, 60)), true, pg_temp.ve(adm, sm) ->> 'marca');
  r := pg_temp.t(r, 'C307 y corregir una sola esquina sí ' || e, e = '' and pg_temp.ve(adm, sm) -> 'esquinas' -> 2 = pg_temp.lugar(60, 60) and pg_temp.anotado(sm) = 'sitio · contorno cambiado · 4 esquinas');

  -- ===== C308 =====
  r2 := '';
  for e, e2 in select * from (values
      ('movió una esquina', 'update public.site_outline_corners set lat = lat + 0.0001 where corner = 2 and site_id = %L'),
      ('quitó una esquina', 'delete from public.site_outline_corners where corner = 4 and site_id = %L'),
      ('lo quitó', 'update public.site_outlines set active = false where site_id = %L')) q
  loop
    m := pg_temp.ve(adm, sm) ->> 'marca';
    execute format(e2, sm); f := pg_temp.foto(sm);
    if pg_temp.guarda(adm, sm, ele, true, m) <> 'RP001 Otra persona cambió el contorno de este sitio mientras usted editaba.' or f <> pg_temp.foto(sm) then r2 := r2 || ' [' || e || ']'; end if;
    if e <> 'lo quitó' and pg_temp.guarda(adm, sm, null, false, m) not like 'RP001%' then r2 := r2 || ' [quitar, y otro ' || e || ']'; end if;
  end loop;
  r := pg_temp.t(r, 'C308 otra persona lo cambió o lo quitó: no se guarda nada y se dice' || r2, r2 = '');
  r := pg_temp.t(r, 'C308 y sin decir qué se leyó tampoco se guarda', pg_temp.guarda(adm, sm, ele, true, null) like 'RP001%');
  r := pg_temp.t(r, 'C310 ningún renglón trae coordenadas', not exists (select 1 from public.audit_log where action = 'site_outline_saved' and company_id = co and detail ~ '14\.|90\.'));

  -- ===== C311: dos sitios iguales, uno con contorno y otro sin él =====
  -- El contorno va corrido al norte, de 60 a 300 m: el centro del sitio queda fuera de la línea y dentro del círculo, y a 200 m es al revés.
  r2 := '';
  for x, y in select * from (values (0, 0), (0, 80), (0, 200), (0, 400)) q loop
    a := gen_random_uuid(); b := gen_random_uuid();
    insert into public.sites (id, company_id, name, lat, lng, radius_m) values (a, co, 'Gemelo', 14.6, -90.5, 100), (b, co, 'Gemelo', 14.6, -90.5, 100);
    insert into public.patrol_settings (site_id, company_id, enabled) values (a, co, true), (b, co, true) on conflict (site_id) do update set enabled = true;
    insert into public.patrol_points (company_id, site_id, name, code, lat, lng) select co, q, 'Punto', upper(left(replace(q::text, '-', ''), 18)), 14.6, -90.5 from unnest(array[a, b]) q;
    v := pg_temp.mk('guard', co, 'Gemelo A'); g := pg_temp.mk('guard', co, 'Gemelo A');
    insert into public.guard_sites (guard_id, site_id, company_id) values (v, a, co), (g, b, co);
    insert into public.site_posts (company_id, site_id, name) select co, q, 'Garita' from unnest(array[a, b]) q where not exists (select 1 from public.site_posts where site_id = q);
    insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, a, v, now() - interval '5 minutes', now() + interval '6 hours'), (co, b, g, now() - interval '5 minutes', now() + interval '6 hours');
    perform pg_temp.guarda(adm, a, pg_temp.forma(-120, 60, 120, 60, 120, 300, -120, 300), true, pg_temp.ve(adm, a) ->> 'marca');
    if not (pg_temp.ve(adm, a) ->> 'activo')::boolean then r2 := r2 || ' [no se dibujó]'; end if;
    m := pg_temp.trabaja(a, v, x, y); e := pg_temp.trabaja(b, g, x, y);
    if m <> e then r2 := r2 || ' [a ' || y || ' m: ' || m || ' <> ' || e || ']'; end if;
    if e not like '%llegada _%' or e like '%llegada -%' or e like '%reporte -%' or e like '%punto -%' then r2 := r2 || ' [a ' || y || ' m no trabajó: ' || e || ']'; end if;
    todo := todo || e || E'\n';
  end loop;
  r := pg_temp.t(r, 'C311 y sí se midió: el latido marcó la salida del círculo con el guarda dentro del contorno, y no al revés', todo ~ 'presencia f,t' and todo ~ 'presencia t');
  r := pg_temp.t(r, 'C311 con contorno, llegar, reportar y leer un punto dan lo mismo que sin él, a 0, 80, 200 y 400 metros' || r2, r2 = '');

  raise exception 'INFORME: %', r;
end $$;
