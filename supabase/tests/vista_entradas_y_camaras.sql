-- Entradas, salidas y cámaras de un sitio: public.save_site_marks, public.site_marks_view y la restricción sites_modelo_sin_marcas.
-- Casos C201 a C207, C209 y C219 a C221 de docs/disenos/vista-entradas-y-camaras.md. Los de dos conexiones están en
-- dos_conexiones/editar_marcas.sh y la mudanza de las que venían en el modelo, en dos_conexiones/mudar_marcas.sh.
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
create function pg_temp.guarda(quien uuid, sitio uuid, lista jsonb, vista text, sin boolean default null) returns text language sql as $f$
  select pg_temp.haz(quien, format('select public.save_site_marks(%L, %L, %L, %L)', sitio, lista, sin, vista)) $f$;
create function pg_temp.ve(quien uuid, sitio uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.as_user(quien);
  begin j := public.site_marks_view(sitio); exception when insufficient_privilege then j := null; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
-- Lo que mandaría la vista sin haber cambiado nada: las activas, en su orden, sin su lugar.
create function pg_temp.lista(sitio uuid) returns jsonb language sql as $f$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'name', name, 'heading', heading, 'range_m', range_m, 'active', true) order by sort_order, id), '[]')
    from public.site_marks where site_id = sitio and active $f$;
create function pg_temp.cambia(l jsonb, marca uuid, mas jsonb) returns jsonb language sql as $f$
  select jsonb_agg(case when e ->> 'id' = marca::text then e || mas else e end order by n) from jsonb_array_elements(l) with ordinality x(e, n) $f$;
-- Una marca a [norte] metros del centro del sitio.
create function pg_temp.pone(clase text, nombre text, norte float, marca uuid default gen_random_uuid(), mira float default 90) returns jsonb language sql as $f$
  select jsonb_build_object('id', marca, 'kind', clase, 'name', nombre, 'heading', mira, 'range_m', case when clase = 'camara' then 25 end, 'active', true)
         || case when norte is null then '{}' else jsonb_build_object('lat', 14.6 + norte / 111194.93, 'lng', -90.5) end $f$;
create function pg_temp.foto(sitio uuid) returns text language sql as $f$
  select md5(coalesce((select string_agg(m::text, '|' order by m.id) from public.site_marks m where m.site_id = sitio), '')
             || coalesce((select h::text from public.site_marks_sheets h where h.site_id = sitio), '')) $f$;
create function pg_temp.anotado(sitio uuid) returns text language sql as $f$
  select detail from public.audit_log where action = 'site_marks_saved' and detail like sitio::text || '%' order by id desc limit 1 $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); sb uuid := gen_random_uuid(); ss uuid := gen_random_uuid(); sm uuid := gen_random_uuid();
  e1 uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); a1 uuid := gen_random_uuid(); c1 uuid := gen_random_uuid(); aj uuid := gen_random_uuid(); ab uuid := gen_random_uuid();
  adm uuid; sup uuid; sup2 uuid; g uuid; mon uuid; cli uuid; res uuid; sa uuid; b_adm uuid; mon2 uuid;
  r text := ''; r2 text; e text; e2 text; j jsonb; l jsonb; m text; f text; n int; n2 int; v uuid; mm public.site_marks%rowtype;
begin
  insert into public.companies (id, name) values (co, 'Marcas A'), (co2, 'Marcas B');
  -- La empresa A tiene todo encendido menos Rondas (C221).
  insert into public.company_modules (company_id, module, enabled)
    select x, k.key, k.key <> 'rondas' from unnest(array[co, co2]) x, public.modules k where not k.always_on on conflict (company_id, module) do update set enabled = excluded.enabled;
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente');
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m, survey) values
    (s, co, cl, 'Sitio uno', 14.6, -90.5, 100, '{"tipo": "residencial", "modelo": {"version": 1}}'), (s2, co, null, 'Sitio dos', 14.6, -90.5, 100, '{}'), (sb, co2, null, 'Sitio B', 14.6, -90.5, 100, '{}'),
    (ss, co, null, 'Sin cámaras', 14.6, -90.5, 100, '{}'), (sm, co, null, 'Se muda', 14.6, -90.5, 100, '{}');
  sa := pg_temp.mk('super_admin', null, 'Super'); adm := pg_temp.mk('company_admin', co, 'Admin'); b_adm := pg_temp.mk('company_admin', co2, 'Admin B');
  sup := pg_temp.mk('supervisor', co, 'Supervisor uno'); sup2 := pg_temp.mk('supervisor', co, 'Supervisor dos');
  g := pg_temp.mk('guard', co, 'Guarda'); mon := pg_temp.mk('monitoreo', co, 'Operador'); mon2 := pg_temp.mk('monitoreo', co2, 'Operador B');
  cli := pg_temp.mk('client', co, 'Cliente', cl); res := pg_temp.mk('resident', co, 'Condomino', cl);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s2, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_marks (id, company_id, site_id, kind, name, lat, lng, heading) values (aj, co, s2, 'entrada', 'Del sitio dos', 14.6, -90.5, 0), (ab, co2, sb, 'entrada', 'De la empresa B', 14.6, -90.5, 0);

  -- ===== C201 y C221 =====
  l := jsonb_build_array(pg_temp.pone('entrada', 'Entrada', 40, e1, 0), pg_temp.pone('salida', 'Salida', -40, s1, 180), pg_temp.pone('ambas', ' Portón ', 60, a1, 359.5), pg_temp.pone('camara', 'Cámara patio', 10, c1, 270) || '{"range_m": 48}');
  l := pg_temp.cambia(l, e1, '{"range_m": 25}'); -- el alcance de una entrada no dice nada: no se guarda
  e := pg_temp.guarda(sup, s, l, pg_temp.ve(sup, s) ->> 'marca');
  j := pg_temp.ve(sup, s);
  r := pg_temp.t(r, 'C201 C221 una de cada clase, en una empresa sin Rondas ' || e, e = '' and j -> 'marcas' = jsonb_build_array(
    jsonb_build_object('id', e1, 'kind', 'entrada', 'name', 'Entrada', 'lat', (14.6 + 40 / 111194.93)::float8, 'lng', -90.5, 'heading', 0, 'range_m', null, 'active', true),
    jsonb_build_object('id', s1, 'kind', 'salida', 'name', 'Salida', 'lat', (14.6 - 40 / 111194.93)::float8, 'lng', -90.5, 'heading', 180, 'range_m', null, 'active', true),
    jsonb_build_object('id', a1, 'kind', 'ambas', 'name', 'Portón', 'lat', (14.6 + 60 / 111194.93)::float8, 'lng', -90.5, 'heading', 359.5, 'range_m', null, 'active', true),
    jsonb_build_object('id', c1, 'kind', 'camara', 'name', 'Cámara patio', 'lat', (14.6 + 10 / 111194.93)::float8, 'lng', -90.5, 'heading', 270, 'range_m', 48, 'active', true))
    and not (j ->> 'sin_camaras')::boolean and (j ->> 'puede')::boolean);
  r := pg_temp.t(r, 'C209 queda escrito quién las puso, sin nombres ni lugares: ' || coalesce(replace(pg_temp.anotado(s), s::text, 'sitio'), ''),
    pg_temp.anotado(s) = s::text || ' · 4 entradas y cámaras · puestas 4' and (select actor = sup from public.audit_log where action = 'site_marks_saved' and company_id = co));

  -- ===== C202 =====
  f := pg_temp.foto(s); select count(*) into n from public.audit_log where company_id = co;
  e := pg_temp.guarda(sup, s, l, md5('')); -- la marca de quien las mandó la primera vez: el sitio vacío
  select count(*) into n2 from public.audit_log where company_id = co;
  r := pg_temp.t(r, 'C202 el mismo envío otra vez contesta que sí, sin repetir ni anotar ' || e, e = '' and pg_temp.foto(s) = f and n = n2);

  -- El orden es el de la lista, también el de las que ya estaban.
  e := pg_temp.guarda(sup, s, (select jsonb_agg(x order by k desc) from jsonb_array_elements(pg_temp.lista(s)) with ordinality q(x, k)), pg_temp.ve(sup, s) ->> 'marca');
  r := pg_temp.t(r, 'C201 al revés: quedan en el orden en que se mandaron ' || e,
    e = '' and (select jsonb_agg(x -> 'id' order by k) from jsonb_array_elements(pg_temp.ve(sup, s) -> 'marcas') with ordinality q(x, k)) = jsonb_build_array(c1, a1, s1, e1));
  e := pg_temp.guarda(sup, s, (select jsonb_agg(x order by k desc) from jsonb_array_elements(pg_temp.lista(s)) with ordinality q(x, k)), pg_temp.ve(sup, s) ->> 'marca');

  -- ===== C203: todo o nada =====
  r2 := '';
  for e, l in
    select * from (values
      ('nombre corto', jsonb_build_array(pg_temp.pone('entrada', ' x ', 0))),
      ('nombre largo', jsonb_build_array(pg_temp.pone('entrada', repeat('n', 41), 0))),
      ('sin nombre', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0) - 'name')),
      ('clase', jsonb_build_array(pg_temp.pone('porton', 'Dos', 0))),
      ('sin clase', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0) - 'kind')),
      ('sin rumbo', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0) - 'heading')),
      ('rumbo de 360', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0, gen_random_uuid(), 360))),
      ('rumbo negativo', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0, gen_random_uuid(), -1))),
      ('cámara sin alcance', jsonb_build_array(pg_temp.pone('camara', 'Dos', 0) - 'range_m')),
      ('alcance de 2', jsonb_build_array(pg_temp.pone('camara', 'Dos', 0) || '{"range_m": 2}')),
      ('alcance de 151', jsonb_build_array(pg_temp.pone('camara', 'Dos', 0) || '{"range_m": 151}')),
      ('media coordenada', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0) - 'lng')),
      ('sin lugar', jsonb_build_array(pg_temp.pone('entrada', 'Dos', null))),
      ('coordenada imposible', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0) || '{"lat": 91}')),
      ('muy lejos', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 2400))),
      ('sin id', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0) - 'id')),
      ('de otro sitio', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0, aj))),
      ('de otra empresa', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0, ab))),
      ('repetida', jsonb_build_array(pg_temp.pone('entrada', 'Dos', 0, c1)))) x
  loop
    f := pg_temp.foto(s) || pg_temp.foto(s2) || pg_temp.foto(sb);
    m := pg_temp.guarda(sa, s, pg_temp.lista(s) || pg_temp.pone('entrada', 'Nueva', 0) || l, pg_temp.ve(sa, s) ->> 'marca');
    if m not like '22023%' or f <> pg_temp.foto(s) || pg_temp.foto(s2) || pg_temp.foto(sb) or (e not in ('nombre corto', 'nombre largo', 'sin nombre', 'media coordenada', 'coordenada imposible', 'muy lejos') and m not like '%«Dos»%')
    then r2 := r2 || ' [' || e || ': ' || m || ']'; end if;
    if e = 'muy lejos' then e2 := m; end if;
  end loop;
  r := pg_temp.t(r, 'C203 con una mal en la lista no se guarda ninguna, y dice cuál' || r2, r2 = '');
  r := pg_temp.t(r, 'C203 la que queda muy lejos dice a cuánto: ' || e2, e2 = '22023 Ese lugar queda a 2,400 m del sitio. Póngalo más cerca.');
  r := pg_temp.t(r, 'C203 una lista que no es lista, o de más de 500, no entra', pg_temp.guarda(adm, s, '{}', null) like '22023%' and pg_temp.guarda(adm, s, null, null) like '22023%'
    and pg_temp.guarda(adm, s, (select jsonb_agg(1) from generate_series(1, 501)), null) like '22023%');

  -- ===== C204 =====
  e := pg_temp.guarda(adm, s, pg_temp.cambia(pg_temp.lista(s), s1, '{"active": false}'), pg_temp.ve(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C204 quitar es apagar: sigue en la base, y monitoreo ya no la ve ' || e, e = '' and exists (select 1 from public.site_marks where id = s1 and not active)
    and pg_temp.ve(adm, s)::text like '%' || s1 || '%' and pg_temp.ve(mon, s)::text not like '%' || s1 || '%' and pg_temp.anotado(s) like '%· 3 entradas y cámaras · quitadas 1');
  e := pg_temp.guarda(adm, s, pg_temp.lista(s) || (pg_temp.pone('salida', 'Salida', null, s1, 180)), pg_temp.ve(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C204 volver a ponerla: en el mismo lugar ' || e, e = '' and (select active and lat = (14.6 - 40 / 111194.93)::float8 from public.site_marks where id = s1));
  l := (select jsonb_agg(pg_temp.pone('entrada', 'Entrada ' || k, 0)) from generate_series(1, 57) k);
  f := pg_temp.foto(s);
  e := pg_temp.guarda(adm, s, pg_temp.lista(s) || l, pg_temp.ve(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C204 con 61 no entra ninguna: ' || e, e = '22023 Un sitio puede tener hasta 60 entradas y cámaras.' and pg_temp.foto(s) = f);
  e := pg_temp.guarda(adm, s, pg_temp.lista(s) || (l - 0), pg_temp.ve(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C204 y 60 sí ' || e, e = '' and jsonb_array_length(pg_temp.lista(s)) = 60);
  delete from public.site_marks where site_id = s and id not in (e1, s1, a1, c1);

  -- ===== C205 =====
  r := pg_temp.t(r, 'C205 sin marcar no es lo mismo que no tener', not (pg_temp.ve(adm, ss) ->> 'sin_camaras')::boolean);
  e := pg_temp.guarda(adm, ss, '[]', pg_temp.ve(adm, ss) ->> 'marca', true);
  r := pg_temp.t(r, 'C205 C209 decir que no tiene cámaras queda dicho, con quién ' || e, e = '' and (pg_temp.ve(adm, ss) ->> 'sin_camaras')::boolean
    and (select said_by = adm from public.site_marks_sheets where site_id = ss) and pg_temp.anotado(ss) = ss::text || ' · 0 entradas y cámaras · dijo que no hay cámaras');
  e := pg_temp.guarda(adm, ss, jsonb_build_array(pg_temp.pone('entrada', 'Portón', 0)), pg_temp.ve(adm, ss) ->> 'marca');
  r := pg_temp.t(r, 'C205 poner una entrada no lo quita ' || e, e = '' and (pg_temp.ve(adm, ss) ->> 'sin_camaras')::boolean);
  f := pg_temp.foto(ss);
  e := pg_temp.guarda(adm, ss, pg_temp.lista(ss) || pg_temp.pone('camara', 'Cámara 1', 0), pg_temp.ve(adm, ss) ->> 'marca', true);
  r := pg_temp.t(r, 'C205 con una cámara puesta se rechaza: ' || e, e = '22023 Este sitio tiene cámaras puestas. Quítelas antes de decir que no tiene.' and pg_temp.foto(ss) = f);
  e := pg_temp.guarda(adm, ss, pg_temp.lista(ss) || pg_temp.pone('camara', 'Cámara 1', 0), pg_temp.ve(adm, ss) ->> 'marca');
  r := pg_temp.t(r, 'C205 C209 poner una cámara lo quita, y queda escrito ' || e, e = '' and not (pg_temp.ve(adm, ss) ->> 'sin_camaras')::boolean and pg_temp.anotado(ss) like '%· puestas 1 · ya no dice que no hay cámaras');

  -- ===== C206: quién las ve, cuenta por cuenta =====
  -- La lista está escrita a mano a propósito: si private.can_see_rounds se abre a alguien más, esto tiene que ponerse en rojo.
  r2 := '';
  insert into public.monitor_covers (company_id, user_id, expires_at) values (co, sup2, now() + interval '4 hours');
  for v, e, e2 in select * from (values (sa, 'súper admin', 'cambia'), (adm, 'administrador', 'cambia'), (sup, 'supervisor del sitio', 'cambia'), (mon, 'monitoreo', 've'), (sup2, 'supervisor que cubre monitoreo', 've'),
      (g, 'guarda', 'nada'), (cli, 'cliente', 'nada'), (res, 'residente', 'nada'), (b_adm, 'administrador de otra empresa', 'nada'), (mon2, 'monitoreo de otra empresa', 'nada')) x loop
    j := pg_temp.ve(v, s); m := pg_temp.guarda(v, s, pg_temp.lista(s), null);
    if (case when j is null then 'nada' when m = '' and (j ->> 'puede')::boolean then 'cambia' when m like '42501%' and not (j ->> 'puede')::boolean then 've' else 'raro' end) <> e2
       or (e2 = 'nada' and m not like '42501%') then r2 := r2 || ' [' || e || ': ' || m || ']'; end if;
  end loop;
  delete from public.monitor_covers where user_id = sup2;
  if pg_temp.ve(sup2, s) is not null or pg_temp.guarda(sup2, s, '[]', null) not like '42501%' then r2 := r2 || ' [supervisor de otro sitio]'; end if;
  r := pg_temp.t(r, 'C206 ven y cambian súper admin, administrador y supervisor del sitio; monitoreo y quien lo cubre solo ven; los demás, nada' || r2, r2 = '');
  r2 := '';
  foreach v in array array[sa, adm, sup, mon, g, cli, res] loop
    foreach e in array array['select id from public.site_marks', 'select site_id from public.site_marks_sheets', 'delete from public.site_marks', 'update public.site_marks set active = false',
                             'update public.site_marks_sheets set no_cameras = true', 'insert into public.site_marks_sheets (site_id, company_id, no_cameras) select id, company_id, true from public.sites'] loop
      if pg_temp.haz(v, e) not like '42501%' then r2 := r2 || ' [' || e || ']'; end if;
    end loop;
  end loop;
  r := pg_temp.t(r, 'C206 nadie lee ni escribe las tablas directo' || r2, r2 = '');
  r := pg_temp.t(r, 'C206 sin sesión, nada', not has_function_privilege('anon', 'public.site_marks_view(uuid)', 'execute') and not has_function_privilege('anon', 'public.save_site_marks(uuid, jsonb, boolean, text)', 'execute')
    and not has_table_privilege('anon', 'public.site_marks', 'select') and not has_function_privilege('authenticated', 'private.site_marks_stamp(uuid)', 'execute')
    and (select bool_and(relrowsecurity) from pg_class where oid in ('public.site_marks'::regclass, 'public.site_marks_sheets'::regclass)));

  -- ===== C207 =====
  r2 := '';
  for e, e2 in
    select * from (values
      ('agregó', 'insert into public.site_marks (company_id, site_id, kind, name, lat, lng, heading) select company_id, site_id, kind, name, lat, lng, heading from public.site_marks where id = %1$L'),
      ('movió', 'update public.site_marks set lat = lat + 0.0001 where id = %1$L'),
      ('giró', 'update public.site_marks set heading = 12 where id = %1$L'),
      ('renombró', 'update public.site_marks set name = ''Otra'' where id = %1$L'),
      ('cambió la clase', 'update public.site_marks set kind = ''salida'' where id = %1$L'),
      ('cambió un alcance', 'update public.site_marks set range_m = range_m + 1 where kind = ''camara'' and site_id = (select site_id from public.site_marks where id = %1$L)'),
      ('ordenó', 'update public.site_marks set sort_order = 9 where id = %1$L'),
      ('quitó', 'update public.site_marks set active = false where id = %1$L'),
      ('dijo que no hay cámaras', 'insert into public.site_marks_sheets (site_id, company_id, no_cameras) select site_id, company_id, true from public.site_marks where id = %1$L')) x
  loop
    m := pg_temp.ve(adm, s) ->> 'marca'; l := pg_temp.lista(s);
    execute format(e2, e1); f := pg_temp.foto(s);
    m := pg_temp.guarda(adm, s, l || pg_temp.pone('entrada', 'Lo mío', 7), m);
    if m <> 'RP001 Otra persona cambió las entradas y cámaras de este sitio mientras usted editaba.' or f <> pg_temp.foto(s) then r2 := r2 || ' [' || e || ': ' || m || ']'; end if;
    delete from public.site_marks where site_id = s and id not in (e1, s1, a1, c1); delete from public.site_marks_sheets where site_id = s;
    update public.site_marks set active = true where id = e1;
  end loop;
  r := pg_temp.t(r, 'C207 otra persona cambió algo: no se guarda nada y se dice' || r2, r2 = '');
  r := pg_temp.t(r, 'C207 y sin decir qué se leyó tampoco se guarda', pg_temp.guarda(adm, s, pg_temp.lista(s) || pg_temp.pone('entrada', 'Lo mío', 7), null) like 'RP001%');

  -- ===== C209 =====
  l := pg_temp.cambia(pg_temp.cambia(pg_temp.lista(s), c1, '{"heading": 45}'), a1, pg_temp.pone('ambas', 'Portón', 61, a1, 359.5) - 'range_m');
  e := pg_temp.guarda(adm, s, l, pg_temp.ve(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C209 dice cuántas movió y cuántas cambió: ' || coalesce(replace(pg_temp.anotado(s), s::text, 'sitio'), ''), e = '' and pg_temp.anotado(s) = s::text || ' · 4 entradas y cámaras · movidas 1 · cambiadas 1');
  r := pg_temp.t(r, 'C209 ningún renglón trae nombres ni coordenadas', not exists (select 1 from public.audit_log a, public.site_marks k where a.action = 'site_marks_saved' and a.company_id = co and k.company_id = co
    and (strpos(a.detail, k.name) > 0 or a.detail ~ '14\.[56]|90\.5')));
  e := pg_temp.guarda(adm, s, pg_temp.cambia(pg_temp.lista(s), c1, '{"kind": "entrada"}'), pg_temp.ve(adm, s) ->> 'marca');
  r := pg_temp.t(r, 'C201 una cámara que pasa a ser entrada pierde su alcance ' || e, e = '' and (select kind = 'entrada' and range_m is null from public.site_marks where id = c1));

  -- ===== C220 =====
  e := pg_temp.guarda(adm, sm, jsonb_build_array(pg_temp.pone('camara', 'Cámara 1', 0), pg_temp.pone('entrada', 'Portón', 5)), pg_temp.ve(adm, sm) ->> 'marca');
  update public.sites set lat = 14.7 where id = sm;
  select * into mm from public.site_marks where site_id = sm and kind = 'camara';
  e := e || pg_temp.guarda(adm, sm, pg_temp.cambia(pg_temp.lista(sm), mm.id, '{"name": "Cámara vieja", "heading": 10}'), pg_temp.ve(adm, sm) ->> 'marca');
  r := pg_temp.t(r, 'C220 el sitio cambió de ubicación: renombrar y girar entran, y se queda donde estaba ' || e, e = '' and (select name = 'Cámara vieja' and heading = 10 and lat = mm.lat from public.site_marks where id = mm.id));
  e := pg_temp.guarda(adm, sm, pg_temp.cambia(pg_temp.lista(sm), mm.id, '{"lat": 14.6001, "lng": -90.5}'), pg_temp.ve(adm, sm) ->> 'marca');
  r := pg_temp.t(r, 'C220 moverla a un lugar muy lejos no: ' || e, e like '22023 Ese lugar queda a 11,%');
  e := pg_temp.guarda(adm, sm, pg_temp.cambia(pg_temp.lista(sm), mm.id, '{"active": false}'), pg_temp.ve(adm, sm) ->> 'marca');
  r := pg_temp.t(r, 'C220 quitarla sí ' || e, e = '' and not (select active from public.site_marks where id = mm.id));

  -- ===== C219 =====
  r2 := '';
  foreach l in array array['{"marcas": []}', '{"camaras": "no tiene"}', '{"version": 1, "marcas": [{"tipo": "camara"}]}']::jsonb[] loop
    begin
      update public.sites set survey = survey || jsonb_build_object('modelo', l) where id = s;
      r2 := r2 || ' [' || l::text || ']';
    exception when check_violation then null; end;
  end loop;
  r := pg_temp.t(r, 'C219 un modelo que traiga marcas o diga de cámaras se rechaza' || r2, r2 = '');
  update public.sites set survey = survey || '{"modelo": {"version": 1, "calles": []}, "camaras": "4 en el portón"}' where id = s;
  r := pg_temp.t(r, 'C219 uno sin ellas entra, y lo que el levantamiento escribe de cámaras no estorba', (select survey ->> 'camaras' = '4 en el portón' from public.sites where id = s));

  raise exception 'INFORME: %', r;
end $$;
