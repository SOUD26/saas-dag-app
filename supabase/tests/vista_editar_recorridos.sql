-- Editar los recorridos desde el mapa de la vista 3D: public.patrol_editor y public.save_patrol_points con su marca, contra qué se mide un punto
-- puesto con el dedo (private.patrol_record), la ronda que se queda sin puntos (private.patrol_tick) y dónde estaban los de una cerrada.
-- Casos C101 a C110 y C113 a C121 de docs/disenos/vista-editar-recorridos.md. Los de dos conexiones están en dos_conexiones/editar_recorrido.sh.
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
create function pg_temp.guarda(quien uuid, sitio uuid, lista jsonb, vista text) returns text language sql as $f$
  select pg_temp.haz(quien, format('select public.save_patrol_points(%L, %L, %L)', sitio, lista, vista)) $f$;
create function pg_temp.abre(quien uuid, sitio uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.as_user(quien);
  begin j := public.patrol_editor(sitio); exception when insufficient_privilege then j := null; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
-- Lo que mandaría la vista sin haber cambiado nada: los activos, en su orden, con sus datos como llegaron.
create function pg_temp.lista(sitio uuid) returns jsonb language sql as $f$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'instructions', instructions, 'post_id', post_id, 'active', true) order by sort_order, id), '[]')
    from public.patrol_points where site_id = sitio and active $f$;
create function pg_temp.cambia(l jsonb, punto uuid, mas jsonb) returns jsonb language sql as $f$
  select jsonb_agg(case when e ->> 'id' = punto::text then e || mas else e end order by n) from jsonb_array_elements(l) with ordinality x(e, n) $f$;
create function pg_temp.pone(nombre text, norte float, id uuid default null, puesto uuid default null) returns jsonb language sql as $f$
  select jsonb_strip_nulls(jsonb_build_object('id', id, 'name', nombre, 'post_id', puesto, 'active', true, 'map_lat', 14.6 + norte / 111194.93, 'map_lng', -90.5)) $f$;
create function pg_temp.foto(sitio uuid) returns text language sql as $f$
  select md5(coalesce(string_agg(p::text, '|' order by p.id), '')) from public.patrol_points p where p.site_id = sitio $f$;
-- [quien] lee ese punto parado a [norte] metros del centro del sitio.
create function pg_temp.lee(quien uuid, punto uuid, norte float) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', quien, 'role', 'authenticated')::text, true);
  j := private.patrol_record(gen_random_uuid(), punto, 'qr', null, 14.6 + norte / 111194.93, -90.5, now(), null, 8, false);
  perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); sb uuid := gen_random_uuid(); vacio uuid := gen_random_uuid(); uno uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); patio uuid := gen_random_uuid(); quitado uuid := gen_random_uuid(); px uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid(); aj uuid := gen_random_uuid(); ab uuid := gen_random_uuid();
  adm uuid; sup uuid; sup2 uuid; g uuid; mon uuid; cli uuid; res uuid; sa uuid; b_adm uuid;
  r text := ''; r2 text; e text; e2 text; j jsonb; l jsonb; m text; f text; n int; n2 int; v uuid; rr uuid; r1 uuid; pp public.patrol_points%rowtype; cod text;
begin
  insert into public.companies (id, name) values (co, 'Editar A'), (co2, 'Editar B');
  insert into public.company_modules (company_id, module, enabled)
    select x, k.key, true from unnest(array[co, co2]) x, public.modules k where not k.always_on on conflict (company_id, module) do update set enabled = true;
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente');
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s, co, cl, 'Sitio uno', 14.6, -90.5, 100), (s2, co, null, 'Sitio dos', 14.6, -90.5, 100), (sb, co2, null, 'Sitio B', 14.6, -90.5, 100),
    (vacio, co, null, 'Sitio vacío', 14.6, -90.5, 100), (uno, co, null, 'Sitio de una ronda', 14.6, -90.5, 100);
  sa := pg_temp.mk('super_admin', null, 'Super'); adm := pg_temp.mk('company_admin', co, 'Admin'); b_adm := pg_temp.mk('company_admin', co2, 'Admin B');
  sup := pg_temp.mk('supervisor', co, 'Supervisor uno'); sup2 := pg_temp.mk('supervisor', co, 'Supervisor dos');
  g := pg_temp.mk('guard', co, 'Guarda'); mon := pg_temp.mk('monitoreo', co, 'Operador');
  cli := pg_temp.mk('client', co, 'Cliente', cl); res := pg_temp.mk('resident', co, 'Condomino', cl);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s2, co);
  insert into public.site_posts (id, company_id, site_id, name, sort_order, active) values
    (garita, co, s, 'Garita', 1, true), (patio, co, s, 'Patio', 2, true), (quitado, co, s, 'Quitado', 3, false), (px, co, s2, 'Ajeno', 1, true);
  insert into public.guard_sites (guard_id, site_id, company_id, post_id) values (g, s, co, garita);
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, garita, 'reception', g, now() - interval '5 hours', now() - interval '5 hours');
  insert into public.patrol_points (id, company_id, site_id, name, code, sort_order) values (aj, co, s2, 'Del sitio dos', 'EDITARPRUEBA0001', 1), (ab, co2, sb, 'De la empresa B', 'EDITARPRUEBA0002', 1);

  -- ===== C101 =====
  l := jsonb_build_array(pg_temp.pone('Portón', 300, a, garita), pg_temp.pone('Cisterna', 10, b, garita));
  e := pg_temp.guarda(sup, s, l, pg_temp.abre(sup, s) ->> 'marca');
  select * into pp from public.patrol_points where id = a;
  r := pg_temp.t(r, 'C101 un punto nuevo queda con su id, su puesto, un código y su lugar del mapa, y sin confirmar ' || e, e = '' and pp.site_id = s and pp.post_id = garita
    and pp.code <> '' and abs(pp.map_lat - 14.6 - 300 / 111194.93) < 1e-9 and pp.map_lng = -90.5 and pp.map_at is not null and pp.lat is null and pp.lng is null and pp.located_at is null);
  j := pg_temp.abre(sup, s) -> 'puntos' -> 0;
  r := pg_temp.t(r, 'C101 y así lo da patrol_editor, con su código', j ->> 'id' = a::text and j ->> 'code' = pp.code and not (j ->> 'confirmed')::boolean and (j ->> 'lat')::float8 = pp.map_lat);

  -- ===== C102 =====
  m := md5(''); f := pg_temp.foto(s); -- la marca que traía quien mandó esa lista: la del sitio sin puntos
  select count(*) into n from public.audit_log where company_id = co;
  e := pg_temp.guarda(sup, s, l, m);
  select count(*) into n2 from public.audit_log where company_id = co;
  r := pg_temp.t(r, 'C102 el mismo envío otra vez, con la marca de la primera: contesta que sí, sin repetir puntos ni anotar nada ' || e, e = '' and pg_temp.foto(s) = f and n2 = n);
  l := pg_temp.cambia(pg_temp.lista(s), b, jsonb_build_object('name', '  ' || repeat('n', 90) || ' ', 'instructions', '  ' || repeat('i', 400) || '  '));
  m := pg_temp.abre(adm, s) ->> 'marca';
  e := pg_temp.guarda(adm, s, l, m); f := pg_temp.foto(s);
  select count(*) into n from public.audit_log where company_id = co;
  e2 := pg_temp.guarda(adm, s, l, m);
  select count(*) into n2 from public.audit_log where company_id = co;
  r := pg_temp.t(r, 'C102 también con espacios de más y textos más largos que el tope', e = '' and e2 = '' and pg_temp.foto(s) = f and n2 = n
    and (select length(name) = 80 and length(instructions) = 300 from public.patrol_points where id = b));

  -- ===== C103 =====
  e := pg_temp.guarda(sup, s, pg_temp.cambia(pg_temp.lista(s), b, '{"name": "Cisterna", "instructions": "Mirar la tapa"}'), pg_temp.abre(sup, s) ->> 'marca');
  e2 := pg_temp.guarda(sup, s, pg_temp.cambia(pg_temp.lista(s), a, '{"name": "Portón azul"}'), pg_temp.abre(sup, s) ->> 'marca');
  r := pg_temp.t(r, 'C103 guardar, volver a leer y guardar otro cambio: entran los dos', e || e2 = ''
    and (select string_agg(name, ',' order by sort_order) from public.patrol_points where site_id = s) = 'Portón azul,Cisterna');

  -- ===== C104 y C105: todo o nada =====
  r2 := '';
  for e, l in
    select * from (values
      ('de otro sitio', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone('Robado', 0, aj))),
      ('de otra empresa', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone('Robado', 0, ab))),
      ('repetido', jsonb_build_array(pg_temp.pone('Nuevo', 0, c), pg_temp.pone('Otra vez', 0, c))),
      ('sin nombre', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone(' x ', 0))),
      ('puesto ajeno', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone('Dos', 0, null, px))),
      ('puesto quitado', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone('Dos', 0, null, quitado))),
      ('muy lejos', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone('Dos', 2400))),
      ('una sola coordenada', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone('Dos', 0) - 'map_lng')),
      ('coordenada imposible', jsonb_build_array(pg_temp.pone('Nuevo', 0), pg_temp.pone('Dos', 0) || '{"map_lat": 91}'))) x
  loop
    f := pg_temp.foto(s) || pg_temp.foto(s2) || pg_temp.foto(sb);
    m := pg_temp.guarda(sa, s, pg_temp.lista(s) || l, pg_temp.abre(sa, s) ->> 'marca');
    if m not like '22023%' or f <> pg_temp.foto(s) || pg_temp.foto(s2) || pg_temp.foto(sb) then r2 := r2 || ' [' || e || ': ' || m || ']'; end if;
    if e = 'muy lejos' then e2 := m; end if;
  end loop;
  r := pg_temp.t(r, 'C104 C105 con uno mal en la lista no se guarda ninguno, y el de otro sitio no cambia' || r2, r2 = '');
  r := pg_temp.t(r, 'C105 el que queda muy lejos dice a cuánto: ' || e2, e2 = '22023 Ese lugar queda a 2,400 m del sitio. Póngalo más cerca.');

  f := pg_temp.foto(s);
  e := pg_temp.haz(sup, format('select public.patrol_point_locate(%L, %s, -90.5, 5)', b, 14.6 + 2400 / 111194.93));
  r := pg_temp.t(r, 'C105 y confirmarlo parado muy lejos tampoco se puede: ' || e, e like '22023 Ese lugar queda a 2400 m del sitio.%' and pg_temp.foto(s) = f);

  -- ===== C106 =====
  select code into cod from public.patrol_points where id = b;
  e := pg_temp.haz(sup, format('select public.patrol_point_locate(%L, %s, -90.5, 5)', b, 14.6 + 20 / 111194.93));
  j := pg_temp.abre(sup, s) -> 'puntos' -> 1;
  r := pg_temp.t(r, 'C106 confirmado con GPS se dibuja donde dio el GPS ' || e, e = '' and (j ->> 'confirmed')::boolean and abs((j ->> 'lat')::float8 - 14.6 - 20 / 111194.93) < 1e-9);
  l := jsonb_build_array(pg_temp.lista(s) -> 1 || '{"name": "Cisterna vieja"}', pg_temp.lista(s) -> 0);
  e := pg_temp.guarda(sup, s, l, pg_temp.abre(sup, s) ->> 'marca');
  select * into pp from public.patrol_points where id = b;
  r := pg_temp.t(r, 'C106 cambiarle el nombre o el orden no le quita lo confirmado', e = '' and pp.lat is not null and pp.sort_order = 1 and pp.name = 'Cisterna vieja');
  e := pg_temp.guarda(sup, s, pg_temp.cambia(pg_temp.lista(s), b, pg_temp.pone('Cisterna', 40) - 'name' - 'active'), pg_temp.abre(sup, s) ->> 'marca');
  select * into pp from public.patrol_points where id = b;
  r := pg_temp.t(r, 'C106 moverlo en el mapa sí, y el código es el mismo', e = '' and pp.lat is null and pp.located_at is null and abs(pp.map_lat - 14.6 - 40 / 111194.93) < 1e-9 and pp.code = cod);

  -- ===== C107 a C109: contra qué se mide =====
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, method) values (s, co, true, now(), 720, 60, true, 'qr');
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s, garita, true, g, now() - interval '20 minutes', now() + interval '40 minutes', 2) returning id into rr;
  j := pg_temp.lee(g, a, 300);
  r := pg_temp.t(r, 'C107 a 300 m del centro, sin confirmar y leído ahí: cuenta y no abre alerta ' || j::text, (j ->> 'in_round')::boolean and not (j ->> 'outside')::boolean
    and not exists (select 1 from public.alerts where site_id = s));
  j := pg_temp.lee(g, a, -300);
  select detail into e from public.alerts where site_id = s and kind = 'ronda_fuera_del_sitio';
  r := pg_temp.t(r, 'C107 leído a 300 m del otro lado no cuenta, y la alerta dice lo que se midió: ' || coalesce(e, ''), (j ->> 'rejected')::boolean and not (j ->> 'in_round')::boolean
    and e like '%(300 m)%límite 100 m del sitio%');
  delete from public.alerts where site_id = s;
  j := pg_temp.lee(g, a, 450); -- 150 m más allá de donde se puso, y a 450 del centro
  select detail into e from public.alerts where site_id = s and kind = 'ronda_fuera_del_sitio';
  r := pg_temp.t(r, 'C107 y si lo más cercano es donde se puso, dice eso: ' || coalesce(e, ''), e like '%(150 m)%límite 100 m de donde se puso en el mapa%');
  delete from public.alerts where site_id = s;
  j := pg_temp.lee(g, b, 20);
  r := pg_temp.t(r, 'C108 confirmado y después movido 20 m en el mapa: leído donde estaba, cuenta', (j ->> 'in_round')::boolean and not (j ->> 'outside')::boolean);
  perform pg_temp.haz(sup, format('select public.patrol_point_locate(%L, 14.6, -90.5, 5)', b));
  j := pg_temp.lee(g, b, 60);
  select detail into e from public.alerts where site_id = s and kind = 'ronda_fuera_del_sitio';
  r := pg_temp.t(r, 'C108 confirmado y sin mover, leído a 60 m: no cuenta, como hoy: ' || coalesce(e, ''), (j ->> 'rejected')::boolean and e like '%(60 m)%límite 30 m del punto%');
  delete from public.alerts where site_id = s;
  insert into public.patrol_points (id, company_id, site_id, post_id, name, code, sort_order) values (c, co, s, garita, 'Sin lugar', 'EDITARPRUEBA0003', 3);
  j := pg_temp.lee(g, c, 90); r2 := j ->> 'outside';
  j := pg_temp.lee(g, c, 160);
  select detail into e from public.alerts where site_id = s and kind = 'ronda_fuera_del_sitio';
  r := pg_temp.t(r, 'C109 sin ningún lugar se mide al centro del sitio, como hoy: ' || coalesce(e, ''), r2 = 'false' and (j ->> 'rejected')::boolean and e like '%(160 m)%límite 100 m del sitio%');
  delete from public.alerts where site_id = s;
  j := (select x from jsonb_array_elements(pg_temp.abre(adm, s) -> 'puntos') x where x ->> 'id' = c::text);
  r := pg_temp.t(r, 'C109 y no se dibuja', j ->> 'lat' is null and not (j ->> 'confirmed')::boolean);

  -- ===== C116: dónde estaba cada punto =====
  update public.patrol_rounds set status = 'cancelled', closed_at = now() where id = rr; -- la de los tres puntos sale de en medio
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s, garita, true, g, now() - interval '15 minutes', now() + interval '40 minutes', 3) returning id into rr;
  perform pg_temp.lee(g, a, 300); perform pg_temp.lee(g, b, 0); perform pg_temp.lee(g, c, 0);
  r := pg_temp.t(r, 'C116 al cerrarse anota dónde estaba cada punto, también el que no tenía lugar', (select status = 'done' and point_spots ->> b::text = '[14.6, -90.5]'
    and point_spots ->> c::text = '[null, null]' and point_spots ? a::text from public.patrol_rounds where id = rr));
  r := pg_temp.t(r, 'C116 y el que solo se puso en el mapa, donde se puso', (select p.lat is null and pr.point_spots -> a::text = jsonb_build_array(p.map_lat, p.map_lng) and p.map_lat is not null
    from public.patrol_rounds pr, public.patrol_points p where pr.id = rr and p.id = a));
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total, status, closed_at, point_ids)
  values (co, s, garita, true, g, now() - interval '90 minutes', now() - interval '60 minutes', 3, 'missed', now() - interval '55 minutes', array[a, b, c]) returning id into r1;
  update public.patrol_points set map_at = now() - interval '2 hours', located_at = case when located_at is not null then now() - interval '2 hours' end where site_id = s and map_at is not null;
  perform pg_temp.haz(adm, format('select public.site_rounds(%L)', s));
  perform pg_temp.guarda(adm, s, pg_temp.cambia(pg_temp.lista(s), b, pg_temp.pone('Cisterna', 80) - 'name' - 'active'), pg_temp.abre(adm, s) ->> 'marca');
  perform pg_temp.as_user(mon); j := public.site_rounds(s); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  select x -> 'points' into l from jsonb_array_elements(j -> 'rondas') x where x ->> 'id' = rr::text;
  r := pg_temp.t(r, 'C116 se mueve un punto: la ronda cerrada lo da donde estaba', (select (x ->> 'lat')::float8 = 14.6 and not (x ->> 'moved')::boolean from jsonb_array_elements(l) x where x ->> 'id' = b::text));
  select x -> 'points' into l from jsonb_array_elements(j -> 'rondas') x where x ->> 'id' = r1::text;
  r := pg_temp.t(r, 'C116 una cerrada antes de este cambio lo da donde está hoy, y dice que se movió; el que no se movió, no',
    (select (x ->> 'lat')::float8 > 14.6 and (x ->> 'moved')::boolean from jsonb_array_elements(l) x where x ->> 'id' = b::text)
    and (select not (x ->> 'moved')::boolean from jsonb_array_elements(l) x where x ->> 'id' = a::text));

  -- ===== C115 =====
  r := pg_temp.t(r, 'C115 site_rounds da el lugar del mapa del que no está confirmado',
    (select (x ->> 'lat')::float8 = (select map_lat from public.patrol_points where id = a) from jsonb_array_elements(j -> 'puntos') x where x ->> 'id' = a::text));
  perform pg_temp.haz(sup, format('select public.patrol_point_locate(%L, %s, -90.5, 5)', a, 14.6 + 290 / 111194.93));
  r2 := '';
  foreach v in array array[sa, adm, sup, mon] loop
    perform pg_temp.as_user(v); j := public.site_rounds(s); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
    if (select abs((x ->> 'lat')::float8 - 14.6 - 290 / 111194.93) > 1e-9 from jsonb_array_elements(j -> 'puntos') x where x ->> 'id' = a::text) then r2 := r2 || ' lugar'; end if;
    if j::text like '%"code"%' or exists (select 1 from public.patrol_points where site_id = s and strpos(j::text, code) > 0) then r2 := r2 || ' código'; end if;
  end loop;
  r := pg_temp.t(r, 'C115 y el del GPS cuando lo hay; nunca el código, a ningún rol' || r2, r2 = '');

  -- ===== C117 =====
  select code into cod from public.patrol_points where id = c;
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s, garita, true, g, now() - interval '5 minutes', now() + interval '40 minutes', 3) returning id into rr;
  l := pg_temp.cambia(pg_temp.lista(s), c, '{"active": false}');
  select count(*) into n from public.patrol_scans where point_id = c;
  e := pg_temp.guarda(sup, s, l, pg_temp.abre(sup, s) ->> 'marca');
  e2 := pg_temp.haz(g, format('select public.patrol_scan(gen_random_uuid(), %L, 14.6, -90.5)', cod));
  r := pg_temp.t(r, 'C117 quitar uno: la ronda en curso lo conserva y su QR sirve para terminarla; sus lecturas siguen (' || e2 || ')', e = '' and e2 = '' and n > 0
    and c in (select private.patrol_round_point_ids(rr)) and n + 1 = (select count(*) from public.patrol_scans where point_id = c)
    and (select not (x ->> 'active')::boolean from jsonb_array_elements(pg_temp.abre(sup, s) -> 'puntos') x where x ->> 'id' = c::text));
  e := pg_temp.guarda(sup, s, pg_temp.lista(s) || jsonb_build_array(jsonb_build_object('id', c, 'name', 'Sin lugar', 'post_id', garita, 'active', true)), pg_temp.abre(sup, s) ->> 'marca');
  r := pg_temp.t(r, 'C117 volver a ponerlo: el mismo código', e = '' and (select active and code = cod from public.patrol_points where id = c) and c in (select private.patrol_round_point_ids(rr)));

  -- ===== C118 =====
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, method) values (uno, co, true, now(), 720, 60, false, 'qr');
  insert into public.site_posts (company_id, site_id, name, sort_order) values (co, uno, 'Único', 1) returning id into v;
  select count(*) into n from public.alerts where company_id = co;
  update public.patrol_points set active = false where site_id = s and id <> a;
  perform private.patrol_tick();
  r := pg_temp.t(r, 'C118 si queda un punto, la ronda sigue', (select status from public.patrol_rounds where id = rr) = 'pending');
  e := pg_temp.guarda(sup, s, pg_temp.cambia(pg_temp.lista(s), a, '{"active": false}'), pg_temp.abre(sup, s) ->> 'marca');
  update public.patrol_rounds set due_at = due_at - interval '3 hours', expires_at = expires_at - interval '3 hours' where id = rr; -- y ya había vencido
  perform private.patrol_tick();
  r := pg_temp.t(r, 'C118 sin puntos no se cancela: conserva los suyos, y al vencer sale como no hecha, con su alerta (por puesto) ' || e, e = '' and (select count(*) from private.patrol_round_point_ids(rr)) > 1 and (select status from public.patrol_rounds where id = rr) = 'missed'
    and (select count(*) from public.alerts where company_id = co) = n + 1);
  r := pg_temp.t(r, 'C118 queda escrito quién quitó los puntos y cuándo', exists (select 1 from public.audit_log
    where company_id = co and actor = sup and action = 'patrol_points_saved' and detail like s::text || '%quitados 1%' and at is not null));
  -- Con una sola ronda por sitio hace falta alguien de turno, o se cancelaría por eso.
  g := pg_temp.mk('guard', co, 'Guarda del único');
  insert into public.guard_sites (guard_id, site_id, company_id, post_id) values (g, uno, co, v);
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at) values (co, uno, v, 'reception', g, now() - interval '5 hours', now() - interval '5 hours');
  insert into public.patrol_points (id, company_id, site_id, name, code, sort_order) values (gen_random_uuid(), co, uno, 'Solo', 'EDITARPRUEBA0004', 1);
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, points_total) values (co, uno, g, now() - interval '3 hours', now() + interval '10 minutes', 1) returning id into rr;
  select count(*) into n from public.alerts where company_id = co;
  perform private.patrol_tick(); e := (select status from public.patrol_rounds where id = rr);
  update public.patrol_points set active = false where site_id = uno;
  update public.patrol_rounds set expires_at = now() - interval '2 hours' where id = rr;
  perform private.patrol_tick();
  r := pg_temp.t(r, 'C118 lo mismo con una sola ronda por sitio (antes ' || e || ')', e = 'pending' and (select status from public.patrol_rounds where id = rr) = 'missed'
    and (select count(*) from public.alerts where company_id = co) = n + 1);

  -- ===== C110: la marca =====
  r2 := '';
  e := pg_temp.guarda(adm, vacio, jsonb_build_array(pg_temp.pone('El primero', 5)), pg_temp.abre(adm, vacio) ->> 'marca');
  e2 := pg_temp.guarda(adm, vacio, jsonb_build_array(pg_temp.pone('También el primero', 6)), md5(''));
  r := pg_temp.t(r, 'C110 los dos empezaron con la lista vacía: entra uno, y al otro se le dice: ' || e2, e = '' and e2 = 'RP001 Otra persona cambió los puntos de este sitio mientras usted editaba.'
    and (select count(*) from public.patrol_points where site_id = vacio) = 1);
  insert into public.patrol_points (id, company_id, site_id, name, code, sort_order) values (gen_random_uuid(), co, vacio, 'El segundo', 'EDITARPRUEBA0005', 2) returning id into v;
  insert into public.site_posts (company_id, site_id, name) values (co, vacio, 'Caseta');
  for e, e2 in
    select * from (values
      ('agregó', 'insert into public.patrol_points (company_id, site_id, name, code, sort_order) select company_id, site_id, ''Otro'', private.patrol_new_code(), 9 from public.patrol_points where id = %L'),
      ('renombró', 'update public.patrol_points set name = name || ''!'' where id = %L'),
      ('cambió qué revisar', 'update public.patrol_points set instructions = ''Otra cosa'' where id = %L'),
      ('movió', 'update public.patrol_points set map_lat = 14.6001, map_lng = -90.5, map_at = now() where id = %L'),
      ('ordenó', 'update public.patrol_points set sort_order = 7 where id = %L'),
      ('cambió de puesto', 'update public.patrol_points p set post_id = (select sp.id from public.site_posts sp where sp.site_id = p.site_id) where id = %L'),
      ('cambió el radio', 'update public.patrol_points set radius_m = radius_m + 5 where id = %L'),
      ('confirmó', 'update public.patrol_points set lat = 14.6, lng = -90.5 where id = %L'),
      ('cambió un código', 'update public.patrol_points set code = private.patrol_new_code() where id = %L'),
      ('quitó', 'update public.patrol_points set active = false where id = %L')) x
  loop
    j := pg_temp.abre(adm, vacio); l := pg_temp.lista(vacio);
    execute format(e2, v); f := pg_temp.foto(vacio);
    m := pg_temp.guarda(adm, vacio, l || jsonb_build_array(pg_temp.pone('Lo mío', 7)), j ->> 'marca');
    if m not like 'RP001%' or f <> pg_temp.foto(vacio) then r2 := r2 || ' [' || e || ': ' || m || ']'; end if;
  end loop;
  r := pg_temp.t(r, 'C110 otra persona cambió algo y lo enviado también: no se guarda nada' || r2, r2 = '');

  -- ===== C113: la app de siempre =====
  update public.patrol_points set map_lat = 14.6001, map_lng = -90.5, map_at = now(), lat = null, lng = null where id = v;
  select count(*) into n from public.patrol_points where site_id = vacio;
  e := pg_temp.haz(adm, format('select public.save_patrol_points(%L, %L)', vacio, pg_temp.cambia(pg_temp.lista(vacio), v, '{"name": "Con dos"}') || '[{"name": "Sin id"}]'));
  select count(*) into n2 from public.patrol_points where site_id = vacio;
  r := pg_temp.t(r, 'C113 con dos parámetros guarda como hoy, crea el que no trae id y no toca el lugar ' || e, e = '' and n2 = n + 1
    and (select map_lat = 14.6001 from public.patrol_points where id = v));
  select count(*) into n from public.audit_log where company_id = co and action = 'patrol_points_saved';
  e := pg_temp.haz(adm, format('select public.save_patrol_points(%L, %L)', vacio, pg_temp.lista(vacio)));
  r := pg_temp.t(r, 'C113 y sigue anotándolo cada vez', e = '' and (select count(*) from public.audit_log where company_id = co and action = 'patrol_points_saved') = n + 1);

  -- ===== C114 =====
  r2 := '';
  for v, e in select * from (values (sa, 'súper'), (adm, 'admin'), (sup, 'supervisor')) x loop
    if pg_temp.abre(v, s) is null or pg_temp.guarda(v, s, pg_temp.lista(s), null) <> '' then r2 := r2 || ' ' || e; end if;
  end loop;
  r := pg_temp.t(r, 'C114 editan el súper admin, el administrador y el supervisor del sitio' || r2, r2 = '');
  insert into public.monitor_covers (company_id, user_id, expires_at) values (co, sup2, now() + interval '4 hours');
  r2 := '';
  for v, e in select * from (values (mon, 'monitoreo'), (sup2, 'supervisor de otro sitio que cubre monitoreo'), (g, 'guarda'), (cli, 'cliente'), (res, 'residente'), (b_adm, 'otra empresa')) x loop
    if pg_temp.abre(v, s) is not null or pg_temp.guarda(v, s, '[]', null) not like '42501%' then r2 := r2 || ' ' || e; end if;
  end loop;
  r := pg_temp.t(r, 'C114 ni leen ni guardan los demás' || r2, r2 = '');
  r := pg_temp.t(r, 'C114 sin sesión no se puede llamar ninguna de las dos', not has_function_privilege('anon', 'public.patrol_editor(uuid)', 'execute')
    and not has_function_privilege('anon', 'public.save_patrol_points(uuid, jsonb, text)', 'execute')
    and (select count(*) from pg_proc where proname = 'save_patrol_points') = 1);

  -- ===== C119 =====
  delete from public.patrol_rounds where company_id = co;
  update public.patrol_points set active = false where site_id = s;
  l := (select jsonb_agg(jsonb_build_object('name', 'Punto ' || k, 'post_id', garita)) from generate_series(1, 60) k);
  e := pg_temp.guarda(adm, s, l, pg_temp.abre(adm, s) ->> 'marca');
  f := pg_temp.foto(s); m := pg_temp.abre(adm, s) ->> 'marca'; l := pg_temp.lista(s);
  e2 := pg_temp.guarda(adm, s, l || '[{"name": "Uno más"}]', m);
  r := pg_temp.t(r, 'C119 con 60, agregar uno se rechaza: ' || e2, e = '' and e2 = '22023 Un sitio puede tener hasta 60 puntos.' and pg_temp.foto(s) = f);
  e2 := pg_temp.guarda(adm, s, l || jsonb_build_array(jsonb_build_object('id', a, 'name', 'Portón', 'active', true)), m);
  r := pg_temp.t(r, 'C119 volver a poner uno quitado también', e2 like '22023%' and pg_temp.foto(s) = f);
  e2 := pg_temp.guarda(adm, s, jsonb_set(l, '{0,active}', 'false') || '[{"name": "El cambio"}]', m);
  r := pg_temp.t(r, 'C119 y quitar uno y agregar otro sí entra ' || e2, e2 = '' and (select count(*) from public.patrol_points where site_id = s and active) = 60);

  update public.patrol_points set active = true where site_id = s;
  select count(*) into n from public.patrol_points where site_id = s and active;
  l := pg_temp.lista(s);
  e := pg_temp.guarda(adm, s, jsonb_set(l, '{0,name}', '"Corregido"'), pg_temp.abre(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C119 un sitio que ya tenía ' || n || ' puede corregir un nombre ' || e, n > 60 and e = '' and exists (select 1 from public.patrol_points where site_id = s and name = 'Corregido'));
  l := pg_temp.lista(s); f := pg_temp.foto(s);
  e := pg_temp.guarda(adm, s, l || '[{"name": "Uno más"}]', pg_temp.abre(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C119 pero no agregar', e = '22023 Un sitio puede tener hasta 60 puntos.' and pg_temp.foto(s) = f);
  update public.patrol_points set active = false where site_id = s and id in (select id from public.patrol_points where site_id = s and active order by sort_order desc, id limit n - 60);

  -- ===== C121 =====
  l := pg_temp.cambia(pg_temp.lista(s), (pg_temp.lista(s) -> 3 ->> 'id')::uuid, pg_temp.pone('Movido', 9) - 'active');
  l := jsonb_set(l, '{5,active}', 'false') || jsonb_build_array(pg_temp.pone('Nuevo de hoy', 12));
  delete from public.audit_log where company_id = co and action = 'patrol_points_saved';
  e2 := pg_temp.guarda(adm, s, l, pg_temp.abre(adm, s) ->> 'marca');
  select detail into e from public.audit_log where company_id = co and action = 'patrol_points_saved';
  r := pg_temp.t(r, 'C121 queda anotado cuántos se crearon, movieron y quitaron, sin coordenadas: ' || coalesce(replace(e, s::text, 'sitio'), '') || e2,
    e = s || ' · 61 puntos · nuevos 1 · movidos en el mapa 1 · quitados 1');

  -- ===== C120 =====
  update public.company_modules set enabled = false where company_id = co and module = 'rondas';
  e := pg_temp.haz(adm, format('select public.patrol_editor(%L)', s)); e2 := pg_temp.guarda(adm, s, pg_temp.lista(s), null);
  r := pg_temp.t(r, 'C120 con el módulo apagado no abre ni guarda, y lo dice: ' || e, e like '42501 Este módulo no está activo%' and e2 = e);

  raise exception E'\nINFORME:%', r;
end $$;
