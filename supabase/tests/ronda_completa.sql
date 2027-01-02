-- Cuándo está completa una ronda (docs/disenos/ronda-completa.md, casos C1 a C15, C17, C20 y C21; C16 en una_regla_un_dueno.sql, C18 en
-- dos_conexiones/ronda_y_puntos.sh, C19 en test/aviso_ronda_en_curso_test.dart).
-- La ronda guarda sus puntos al abrirse: agregar, quitar o pasar de puesto un punto vale desde la siguiente.
-- Cada caso arma su propio sitio: Garita con Beto, Patio con Juan, y los puntos A, B y C de Garita (o del sitio, con una ronda por sitio).
-- Se deshace al final (INFORME). Esperado: todo "ok".
\set QUIET 1
\pset tuples_only on
begin;
\ir dos_conexiones/comun/mover_los_hechos.sql
create temp table informe (n serial, linea text);
create temp table k (co uuid, adm uuid, sup uuid, mon uuid, cli uuid, cliente uuid, beto uuid, juan uuid, otro uuid,
                     s uuid, ga uuid, pa uuid, a uuid, b uuid, c uuid, d uuid, rr uuid, zoned boolean, foto boolean);
create function pg_temp.t(nombre text, cond boolean, vio text default '') returns void language sql as $f$
  insert into informe (linea) select nombre || case when coalesce(cond, false) then ': ok' else ' [' || coalesce(vio, 'nada') || ']: FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '{}' else json_build_object('sub', u, 'role', 'authenticated')::text end, true) $f$;
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_client uuid default null) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username, client_id)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(u::text, 8) end, p_client);
  return u;
end $f$;
create function pg_temp.cod(p uuid) returns text language sql as $f$ select upper(substr(md5(p::text), 1, 16)) $f$;
create function pg_temp.punto(p_name text, p_post uuid, p_orden int) returns uuid language sql as $f$
  with i as (select gen_random_uuid() as id)
  insert into public.patrol_points (id, company_id, site_id, post_id, name, code, sort_order)
  select i.id, k.co, k.s, p_post, p_name, pg_temp.cod(i.id), p_orden from i, k returning id $f$;
create function pg_temp.abre(p_post uuid, p_guard uuid, p_hace interval default '20 minutes', p_falta interval default '10 minutes') returns uuid language sql as $f$
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at)
  select k.co, k.s, p_post, k.zoned, p_guard, now() - p_hace, now() + p_falta from k returning id $f$;
create function pg_temp.recibe(p_post uuid, p_kind text, p_quien uuid, p_hace interval) returns void language sql as $f$
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  select k.co, k.s, p_post, p_kind, p_quien, now() - p_hace, now() - p_hace from k $f$;
-- Un sitio nuevo con su ronda en curso (abrió hace 20 minutos, le quedan 10).
create function pg_temp.nuevo(p_zoned boolean, p_foto boolean default false) returns void language plpgsql as $f$
begin
  perform pg_temp.como(null);
  update public.patrol_settings set enabled = false where site_id = (select s from k);   -- el de antes ya no abre rondas
  update k set s = gen_random_uuid(), ga = gen_random_uuid(), pa = gen_random_uuid(), zoned = p_zoned, foto = p_foto, d = null;
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m, status) select s, co, cliente, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 200, 'approved' from k;
  insert into public.site_posts (id, company_id, site_id, name, sort_order) select ga, co, s, 'Garita', 1 from k union all select pa, co, s, 'Patio', 2 from k;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) select sup, s, co from k;
  insert into public.guard_sites (guard_id, site_id, company_id, post_id) select beto, s, co, ga from k union all select juan, s, co, pa from k;
  update public.post_handovers set created_at = created_at - interval '1 day' where actor_id in (select unnest(array[beto, juan]) from k);  -- los sitios de los casos anteriores ya son de ayer
  perform pg_temp.recibe(pa, 'reception', juan, '6 hours'), pg_temp.recibe(ga, 'reception', beto, '5 hours') from k;
  update k set a = pg_temp.punto('Portón', case when p_zoned then ga end, 1);
  update k set b = pg_temp.punto('Piscina', case when p_zoned then ga end, 2);
  update k set c = pg_temp.punto('Bodega', case when p_zoned then ga end, 3);
  perform pg_temp.punto('Pila', pa, 9) from k where p_zoned;
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, method, gps_mode, client_view)
  select s, co, true, now(), 720, 60, p_zoned, case when p_foto then 'photo' else 'qr' end, 'validate', 'detail' from k;
  update k set rr = pg_temp.abre(case when p_zoned then ga end, beto);
end $f$;
-- Una lectura como la manda el teléfono, hecha hace p_hace. Devuelve lo que contestó la base, o el rechazo.
create function pg_temp.lee(p_quien uuid, p_punto uuid, p_hace interval default '0', p_lat double precision default 14.6, p_falsa boolean default false) returns jsonb language plpgsql as $f$
declare j jsonb; f uuid := gen_random_uuid();
begin
  perform pg_temp.como(p_quien);
  begin
    if (select foto from k) then
      insert into storage.objects (bucket_id, name) select 'patrol_photos', co || '/' || s || '/' || f || '.jpg' from k;
      j := public.patrol_photo(f, p_punto, p_lat, -90.5, now() - p_hace, null, 8, p_falsa);
    else
      j := public.patrol_scan(f, (select code from public.patrol_points where id = p_punto), p_lat, -90.5, now() - p_hace, null, 8, p_falsa);
    end if;
  exception when others then j := jsonb_build_object('rechazo', sqlstate || ' ' || sqlerrm);
  end;
  perform pg_temp.como(null);
  return j;
end $f$;
create function pg_temp.quita(variadic p uuid[]) returns void language sql as $f$ update public.patrol_points set active = false where id = any (p) $f$;
create function pg_temp.vence(p uuid default null) returns void language plpgsql as $f$
begin
  update public.patrol_rounds set due_at = due_at - interval '1 hour', expires_at = now() - interval '6 minutes'
   where id = coalesce(p, (select rr from k)) and status = 'pending';
  perform private.patrol_tick();
end $f$;
-- Cómo quedó la ronda y qué alerta de ronda hay en el sitio, en un renglón.
create function pg_temp.quedo(p uuid default null) returns text language sql as $f$
  select r.status || ' de ' || r.points_total || ' | ' || coalesce((select string_agg(a.title || ' | ' || regexp_replace(a.detail, '^Ronda de .*? · ', ''), ' + ' order by a.created_at, a.title)
           from public.alerts a where a.site_id = r.site_id and a.source = 'round'), 'sin alerta')
    from public.patrol_rounds r where r.id = coalesce(p, (select rr from k)) $f$;

do $$
declare co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (co, 'Empresa Ronda Completa'), (co2, 'Otra empresa');
  insert into public.company_modules (company_id, module, enabled)
  select x, key, true from public.modules, unnest(array[co, co2]) x where not always_on on conflict (company_id, module) do update set enabled = true;
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente Uno');
  insert into k (co, adm, sup, mon, cliente, beto, juan, otro) values (co, pg_temp.mk('company_admin', co, 'Ana Admin'), pg_temp.mk('supervisor', co, 'Sahir Sup'),
    pg_temp.mk('monitoreo', co, 'Marta Monitoreo'), cl, pg_temp.mk('guard', co, 'Beto'), pg_temp.mk('guard', co, 'Juan'), pg_temp.mk('company_admin', co2, 'Admin de otra'));
  update k set cli = pg_temp.mk('client', k.co, 'Carla Cliente', k.cliente);
end $$;

-- C1, C2, C3, C6, C8, C10 y C11, por puesto y con una ronda por sitio.
do $$
declare x k; z boolean; m text; v text; w text; j jsonb; n int; r2 uuid;
begin
  foreach z in array array[true, false] loop
    m := case when z then ' (por puesto)' else ' (por sitio)' end;
    -- El reloj escribe quién leyó solo con ronda por puesto.
    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b); perform pg_temp.quita(x.a); perform pg_temp.vence();
    v := pg_temp.quedo();
    perform pg_temp.t('C1 leyó A y B, quitan A: falta C' || m, v = 'missed de 3 | Ronda incompleta' || case when z then ' · Garita' else '' end || ' | 2 de 3 puntos · faltan: Bodega' || case when z then ' · escanearon: Beto 2' else '' end, v);

    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b); perform pg_temp.quita(x.c); perform pg_temp.vence();
    v := pg_temp.quedo();
    perform pg_temp.t('C2 leyó A y B, quitan C: no se da por hecha y dice que lo quitaron' || m,
      v like 'missed de 3 | Ronda incompleta% | 2 de 3 puntos · faltan: Bodega (lo quitaron con la ronda abierta)%', v);
    perform pg_temp.nuevo(z); select * into x from k;
    update public.patrol_points set post_id = x.pa where id = x.c; perform pg_temp.vence();
    v := pg_temp.quedo();
    perform pg_temp.t('C2 "lo pasaron a otro puesto" sale por puesto y no por sitio' || m, (v like '%Portón, Piscina, Bodega (lo pasaron a otro puesto con la ronda abierta)%') = z
      and (z or v like '%faltan: Portón, Piscina, Bodega'), v);

    -- C6
    perform pg_temp.nuevo(z); select * into x from k;
    update k set d = pg_temp.punto('Azotea', case when z then x.ga end, 4); select * into x from k;
    perform pg_temp.como(x.beto); j := public.patrol_guard_state(x.s); perform pg_temp.como(null);
    perform pg_temp.t('C6 agregan D: no está en la lista del guarda, y la app le dirá "de la próxima ronda"' || m,
      jsonb_array_length(j -> 'round' -> 'points') = 3 and (select o ->> 'post' from jsonb_array_elements(j -> 'round' -> 'others') o where o ->> 'h' = md5(pg_temp.cod(x.d))) = 'la próxima ronda', j -> 'round' ->> 'others');
    if z then perform pg_temp.t('C6 el punto de otro puesto se sigue llamando por su puesto', (j -> 'round' -> 'others') @> '[{"post": "Patio"}]', j -> 'round' ->> 'others'); end if;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b); j := pg_temp.lee(x.beto, x.d);
    perform pg_temp.t('C6 leer D se guarda, no cuenta y no la completa' || m, not (j ->> 'in_round')::boolean and pg_temp.quedo() = 'pending de 3 | sin alerta', j || pg_temp.quedo());
    j := pg_temp.lee(x.beto, x.c);
    perform pg_temp.t('C6 con A, B y C queda hecha, sin D' || m, (j ->> 'done')::boolean and pg_temp.quedo() = 'done de 3 | sin alerta', j || pg_temp.quedo());
    r2 := pg_temp.abre(case when z then x.ga end, x.beto, '1 minute');
    perform pg_temp.t('C6 la siguiente sí trae D' || m, (select points_total = 4 and x.d = any (point_ids) from public.patrol_rounds where id = r2));

    -- C8
    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.lee(x.beto, x.a); perform pg_temp.quita(x.a, x.b, x.c); perform pg_temp.vence(); v := pg_temp.quedo();
    perform pg_temp.t('C8 leyó uno y quitan todos: incompleta, 1 de 3' || m, v like 'missed de 3 | Ronda incompleta% | 1 de 3 puntos%' and v not like '%de 0%', v);
    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.quita(x.a, x.b, x.c); perform pg_temp.vence(); v := pg_temp.quedo();
    perform pg_temp.t('C8 no leyó nada y quitan todos: no hecha, 0 de 3' || m, v like 'missed de 3 | Ronda no hecha% | 0 de 3 puntos%' and v not like '%de 0%', v);
    select string_agg(title || ' ' || body, ' / ') into w from public.push_outbox where user_id = x.beto and data ->> 'round_id' = x.rr::text;
    perform pg_temp.t('C8 al guarda tampoco le dice "de 0"' || m, w like '%0 de 3%' and w not like '%de 0%', w);

    -- C9
    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.vence(); update public.patrol_rounds set due_at = due_at - interval '1 hour' where id = x.rr;
    r2 := pg_temp.abre(case when z then x.ga end, x.beto); perform pg_temp.quita(x.a, x.b, x.c); perform pg_temp.vence(r2);
    perform pg_temp.t('C9 segunda seguida sin hacer, con todo quitado: sube a roja' || m, exists (select 1 from public.alerts where site_id = x.s and source = 'round' and severity = 'red'), pg_temp.quedo(r2));
    delete from public.patrol_settings where site_id = x.s;
    insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, method) values (x.s, x.co, true, now() - interval '9 hours', 60, 30, z, 'qr');
    select count(*) into n from public.patrol_rounds where site_id = x.s;
    perform private.patrol_schedule_one(x.s, case when z then x.ga end, z);
    perform pg_temp.t('C9 con el recorrido vacío no nace otra' || m, n = (select count(*) from public.patrol_rounds where site_id = x.s));
    update public.patrol_points set active = true where id in (x.a, x.b);
    r2 := private.patrol_schedule_one(x.s, case when z then x.ga end, z);
    perform pg_temp.t('C9 al volver a poner dos puntos, nace con esos dos' || m, (select points_total = 2 and point_ids @> array[x.a, x.b] from public.patrol_rounds where id = r2));

    -- C10
    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.lee(x.beto, x.a); perform pg_temp.quita(x.a); perform private.patrol_tick();
    select title || ' / ' || body || ' / ' || kind into w from public.push_outbox where dedupe_key = 'patrol:' || x.rr || ':mitad';
    perform pg_temp.t('C10 leyó uno que quitaron: a la mitad le faltan 2, sin alarma' || m, w like 'Ronda: quedan 10 min% / Faltan 2 puntos. / patrol', w);
    perform pg_temp.nuevo(z); select * into x from k;
    perform private.patrol_tick();
    select title || ' / ' || body || ' / ' || kind into w from public.push_outbox where dedupe_key = 'patrol:' || x.rr || ':mitad';
    perform pg_temp.t('C10 sin leer nada: la alarma de siempre' || m, w like 'RONDA SIN EMPEZAR% / No ha marcado ningún punto.% / patrol_alarm', w);

    -- C11
    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b), pg_temp.lee(x.beto, x.c);
    perform pg_temp.t('C11 nadie cambia nada: los tres, hecha' || m, pg_temp.quedo() = 'done de 3 | sin alerta' and (select done_at = now() from public.patrol_rounds where id = x.rr), pg_temp.quedo());
    perform pg_temp.nuevo(z); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.c); perform pg_temp.vence(); v := pg_temp.quedo();
    perform pg_temp.t('C11 dos de tres: incompleta' || m, v like 'missed de 3 | Ronda incompleta% | 2 de 3 puntos · faltan: Piscina%', v);
    perform pg_temp.nuevo(z); select * into x from k;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, kind, title, severity) values (x.co, x.s, x.beto, 'presence', gen_random_uuid(), 'sin_senales', 'Sin señales', 'orange');
    perform pg_temp.quita(x.a); perform pg_temp.vence();
    perform pg_temp.t('C11 con "Sin señales" espera, y conserva sus tres puntos' || m, (select status = 'pending' and held_at is not null and points_total = 3 from public.patrol_rounds where id = x.rr), pg_temp.quedo());
    update public.alerts set reviewed_at = now(), review_note = 'volvió' where site_id = x.s and kind = 'sin_senales';
    insert into public.patrol_scans (id, company_id, site_id, round_id, point_id, guard_id, scanned_at) select gen_random_uuid(), x.co, x.s, x.rr, p, x.beto, now() - interval '8 minutes' from unnest(array[x.a, x.b, x.c]) p;
    perform private.patrol_tick();
    perform pg_temp.t('C11 al volver con las tres lecturas: hecha, a la hora en que leyó' || m, (select status = 'done' and done_at = now() - interval '8 minutes' from public.patrol_rounds where id = x.rr), pg_temp.quedo());
  end loop;
end $$;

-- C3, C4 y C5, con QR y con foto.
do $$
declare x k; f boolean; m text; j jsonb; v text; n int; d interval;
begin
  foreach f in array array[false, true] loop
    m := case when f then ' (foto)' else ' (QR)' end;
    perform pg_temp.nuevo(true, f); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b); perform pg_temp.quita(x.c); j := pg_temp.lee(x.beto, x.c);
    perform pg_temp.t('C3 quitan C y lo lee antes de vencer: se acepta y queda hecha' || m, (j ->> 'done')::boolean and pg_temp.quedo() = 'done de 3 | sin alerta', j || pg_temp.quedo());

    perform pg_temp.nuevo(true, f); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b); perform pg_temp.quita(x.c); j := pg_temp.lee(x.beto, x.c, '15 minutes');
    perform pg_temp.t('C4 leyó C sin señal, lo quitan y llega con la ronda en curso: la completa' || m, (j ->> 'done')::boolean, j::text);
    perform pg_temp.nuevo(true, f); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b); perform pg_temp.quita(x.c); perform pg_temp.vence(); j := pg_temp.lee(x.beto, x.c, '15 minutes'); v := pg_temp.quedo();
    perform pg_temp.t('C4 llega con la ronda ya vencida: "por revisar" y la alerta sigue abierta' || m, (j ->> 'review')::boolean and v like 'missed de 3 | Ronda incompleta%por revisar'
      and exists (select 1 from public.alerts where site_id = x.s and source = 'round' and resolved_at is null), j || v);

    foreach d in array array['25 hours', '10 days']::interval[] loop
      perform pg_temp.nuevo(true, f); select * into x from k;
      update public.patrol_rounds set due_at = now() - d - interval '30 minutes', expires_at = now() - d, status = 'missed' where id = x.rr;
      perform pg_temp.quita(x.c); v := pg_temp.lee(x.beto, x.c, d + interval '10 minutes')::text;
      perform pg_temp.t('C5 una ronda lo tuvo y la lectura llega ' || d || ' después: se guarda y pide revisión' || m, (v::jsonb ->> 'status') = 'ok' and not (v::jsonb ->> 'in_round')::boolean
        and (select count(*) from public.patrol_scans where point_id = x.c) = 1
        and (select array_agg(title || ' ' || severity) from public.alerts where site_id = x.s and source = 'round') = array['Escaneo de ronda con hora por revisar orange'], v || pg_temp.quedo());
    end loop;
    perform pg_temp.nuevo(true, f); select * into x from k;
    perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b), pg_temp.lee(x.beto, x.c); perform pg_temp.quita(x.c);
    update public.patrol_rounds set due_at = due_at - interval '1 hour', expires_at = expires_at - interval '1 hour' where id = x.rr;
    update k set rr = pg_temp.abre(x.ga, x.beto, '5 minutes'); j := pg_temp.lee(x.beto, x.c);
    perform pg_temp.t('C5 en la ronda siguiente ya no está: leerlo se guarda y no cuenta' || m, not (j ->> 'in_round')::boolean and pg_temp.quedo() = 'pending de 2 | sin alerta', j || pg_temp.quedo());
    update k set d = pg_temp.punto('Nunca', x.ga, 5); select * into x from k; perform pg_temp.quita(x.d); j := pg_temp.lee(x.beto, x.d);
    perform pg_temp.t('C5 un punto quitado que ninguna ronda tuvo: se rechaza como hoy' || m, j ->> 'rechazo' = '22023 este punto está desactivado' and not exists (select 1 from public.patrol_scans where point_id = x.d), j::text);
  end loop;
end $$;

-- C7, C12, C13 y C14.
do $$
declare x k; j jsonb; j2 jsonb; v text; r2 uuid;
begin
  perform pg_temp.nuevo(true); select * into x from k;
  r2 := pg_temp.abre(x.pa, x.juan); update public.patrol_points set post_id = x.pa where id = x.a;
  j := pg_temp.lee(x.juan, x.a, '3 minutes'); j2 := pg_temp.lee(x.beto, x.a, '2 minutes');
  perform pg_temp.t('C7 pasan A a Patio: sigue en la ronda de Garita y no en la de Patio', not (j ->> 'in_round')::boolean and j ->> 'other_zone' = 'Garita' and (j2 ->> 'in_round')::boolean
    and (select points_total = 1 from public.patrol_rounds where id = r2), j::text || j2);
  update public.patrol_rounds set status = 'cancelled' where id in (x.rr, r2);
  update k set rr = pg_temp.abre(x.ga, x.beto, '1 minute'); r2 := pg_temp.abre(x.pa, x.juan, '1 minute'); select * into x from k;
  perform pg_temp.t('C7 en las siguientes, al revés', (select not x.a = any (point_ids) from public.patrol_rounds where id = x.rr) and (select x.a = any (point_ids) from public.patrol_rounds where id = r2));

  perform pg_temp.nuevo(true); select * into x from k;
  update public.patrol_points set post_id = x.pa where id = x.a; r2 := pg_temp.abre(x.pa, x.juan, '15 minutes');
  perform pg_temp.lee(x.juan, x.a, '3 minutes'), pg_temp.lee(x.beto, x.a, '2 minutes');
  perform pg_temp.t('C7 con A en las dos abiertas, la lectura de cada uno cuenta en su puesto',
    (select round_id from public.patrol_scans where guard_id = x.juan and site_id = x.s) = r2 and (select round_id from public.patrol_scans where guard_id = x.beto and site_id = x.s) = x.rr);

  -- Beto lee en Garita sin señal; pasa a Patio (hace 5 minutos o hace 12, dentro del margen de la lectura) y Juan recibe Garita.
  perform pg_temp.nuevo(true); select * into x from k;
  update public.patrol_points set post_id = x.pa where id = x.a; r2 := pg_temp.abre(x.pa, x.juan, '18 minutes');
  perform pg_temp.recibe(x.pa, 'reception', x.beto, '5 minutes'), pg_temp.recibe(x.ga, 'reception', x.juan, '5 minutes');
  perform pg_temp.lee(x.beto, x.a, '15 minutes'), pg_temp.lee(x.beto, x.b, '14 minutes'), pg_temp.lee(x.beto, x.c, '13 minutes');
  v := pg_temp.quedo();
  perform pg_temp.t('C7 la lectura sin señal de Beto cuenta en Garita, donde estaba: hecha, y nada en Patio ni a nombre de Juan', v = 'done de 3 | sin alerta'
    and not exists (select 1 from public.patrol_scans where round_id = r2), v);
  perform pg_temp.nuevo(true); select * into x from k;
  update public.patrol_points set post_id = x.pa where id = x.a; r2 := pg_temp.abre(x.pa, x.juan, '18 minutes');
  perform pg_temp.recibe(x.pa, 'reception', x.beto, '12 minutes'), pg_temp.recibe(x.ga, 'reception', x.juan, '12 minutes');
  perform pg_temp.lee(x.beto, x.a, '11 minutes');
  perform pg_temp.t('C7 si ya estaba en Patio al leer, cuenta en Patio', (select round_id from public.patrol_scans where guard_id = x.beto and site_id = x.s) = r2);

  -- Los 5 minutos de margen después de vencer.
  perform pg_temp.nuevo(true); select * into x from k;
  update public.patrol_rounds set due_at = now() - interval '40 minutes', expires_at = now() - interval '4 minutes' where id = x.rr;
  j := pg_temp.lee(x.beto, x.a, '1 minute');
  perform pg_temp.t('C4 leído 3 minutos después de vencer: todavía cuenta', (j ->> 'in_round')::boolean, j::text);
  update public.patrol_rounds set expires_at = now() - interval '7 minutes' where id = x.rr; j := pg_temp.lee(x.beto, x.b, '1 minute');
  perform pg_temp.t('C4 leído 6 minutos después de vencer: se guarda y ya no cuenta', j ->> 'status' = 'ok' and not (j ->> 'in_round')::boolean, j::text);
  perform pg_temp.nuevo(true); select * into x from k;
  perform pg_temp.lee(x.beto, x.a, '15 minutes'), pg_temp.lee(x.beto, x.b, '14 minutes'), pg_temp.lee(x.beto, x.c, '13 minutes');
  perform pg_temp.t('C4 las tres llegan juntas y sin señal: hecha a la hora en que leyó la última, no a la que llegó',
    (select status = 'done' and done_at = now() - interval '13 minutes' from public.patrol_rounds where id = x.rr), (select done_at::text from public.patrol_rounds where id = x.rr));

  -- El lugar de los puntos se anota al cerrar, también el del que quitaron.
  perform pg_temp.nuevo(true); select * into x from k;
  update public.patrol_points set lat = 14.6001, lng = -90.5002 where id = x.c; perform pg_temp.quita(x.c); perform pg_temp.vence();
  perform pg_temp.t('C2 la ronda cerrada guarda el lugar de sus tres puntos, también el del que quitaron',
    (select point_spots -> x.c::text = '[14.6001, -90.5002]' and (select count(*) from jsonb_object_keys(point_spots)) = 3 from public.patrol_rounds where id = x.rr), (select point_spots::text from public.patrol_rounds where id = x.rr));

  -- C12
  perform pg_temp.nuevo(true); select * into x from k;
  perform pg_temp.lee(x.beto, x.a, '15 minutes'); perform pg_temp.vence(); perform pg_temp.lee(x.beto, x.b, '14 minutes'); v := pg_temp.quedo();
  perform pg_temp.como(x.sup); j := public.patrol_status(x.s); perform pg_temp.como(null);
  perform pg_temp.t('C12 llega una de las dos: la alerta conserva "1 de 3" y la pantalla dice 2 de 3', v like '%1 de 3 puntos · faltan: Piscina, Bodega%' and v not like '%por revisar%'
    and (select (z ->> 'last_scanned') || (z ->> 'last_total') from jsonb_array_elements(j -> 'zones') z where z ->> 'name' = 'Garita') = '23', v || (j ->> 'zones'));
  perform pg_temp.lee(x.beto, x.c, '13 minutes');
  perform pg_temp.t('C12 llegan todas: "por revisar"', pg_temp.quedo() like 'missed%por revisar', pg_temp.quedo());

  -- C13
  perform pg_temp.nuevo(true); select * into x from k;
  perform pg_temp.lee(x.beto, x.a, '1 minute'), pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b, '0', 14.7), pg_temp.lee(x.beto, x.b, '0', 14.6, true), pg_temp.lee(x.beto, x.b, '3 hours'), pg_temp.lee(x.juan, x.b);
  perform pg_temp.t('C13 lejos, falsa, vieja, de otro puesto o repetida no suman', (select total - faltan = 1 and nombres = 'Piscina, Bodega' and not completa from private.patrol_round_left(x.rr)), private.patrol_round_left(x.rr)::text);

  -- C14
  perform pg_temp.nuevo(true); select * into x from k;
  perform pg_temp.lee(x.beto, x.a, '15 minutes'); perform pg_temp.recibe(x.ga, 'reception', x.juan, '10 minutes'); perform pg_temp.lee(x.juan, x.c); perform pg_temp.quita(x.a);
  update public.patrol_rounds set due_at = now() - interval '40 minutes', expires_at = now() - interval '6 minutes' where id = x.rr; perform private.patrol_tick(); v := pg_temp.quedo();
  perform pg_temp.t('C14 con relevo, cada uno con lo suyo: falta B', v like 'missed de 3%2 de 3 puntos · faltan: Piscina%' and (v like '%escanearon: Beto 1, Juan 1%' or v like '%escanearon: Juan 1, Beto 1%'), v);
end $$;

-- C15 y C20: qué lee cada rol, y quién ve las rondas en curso.
create function pg_temp.cuentas() returns text language plpgsql as $f$
declare x k; j jsonb; r text := '';
begin
  select * into x from k;
  perform pg_temp.como(x.sup); j := public.patrol_status(x.s);
  r := r || ' sup ' || (select concat_ws('/', z ->> 'last_scanned', z ->> 'last_total') from jsonb_array_elements(j -> 'zones') z where z ->> 'name' = 'Garita');
  perform pg_temp.como(x.adm); j := public.patrol_status(x.s);
  r := r || ' adm ' || (select concat_ws('/', z ->> 'last_scanned', z ->> 'last_total') from jsonb_array_elements(j -> 'zones') z where z ->> 'name' = 'Garita');
  perform pg_temp.como(x.mon); j := public.site_rounds(x.s);
  r := r || ' mon ' || (select (select count(*) from jsonb_array_elements(o -> 'points') p where p ->> 'at' is not null) || '/' || (o ->> 'total') from jsonb_array_elements(j -> 'rondas') o where o ->> 'id' = x.rr::text);
  perform pg_temp.como(x.beto); j := public.patrol_guard_state(x.s);
  r := r || ' guarda ' || case when jsonb_typeof(j -> 'round') = 'object' then (select count(*) filter (where (p ->> 'done')::boolean) || '/' || count(*) from jsonb_array_elements(j -> 'round' -> 'points') p)
    else (select concat_ws('/', o ->> 'scanned', o ->> 'total') from jsonb_array_elements(j -> 'missed') o where o ->> 'id' = x.rr::text) end;
  perform pg_temp.como(x.cli);
  r := r || ' cliente ' || (select jsonb_array_length(o -> 'points') || '/' || (o ->> 'total') from public.patrol_rounds q cross join lateral jsonb_array_elements(public.client_patrol_day(x.s, (q.due_at at time zone private.photo_tz())::date) -> 'rounds') o where q.id = x.rr and o ->> 'id' = x.rr::text);
  perform pg_temp.como(null);
  return r;
end $f$;
do $$
declare x k; v text; j jsonb; j2 jsonb; e text;
begin
  perform pg_temp.nuevo(true); select * into x from k;
  perform pg_temp.lee(x.beto, x.a), pg_temp.lee(x.beto, x.b); perform pg_temp.quita(x.a, x.c); perform pg_temp.punto('Azotea', x.ga, 4);
  v := pg_temp.cuentas();
  perform pg_temp.t('C15 en curso, con dos quitados y uno agregado: los cinco roles leen 2 de 3', v = ' sup 2/3 adm 2/3 mon 2/3 guarda 2/3 cliente 2/3', v);
  perform pg_temp.vence(); v := pg_temp.cuentas();
  perform pg_temp.t('C15 al vencer: los cinco leen 2 de 3', v = ' sup 2/3 adm 2/3 mon 2/3 guarda 2/3 cliente 2/3', v);

  perform pg_temp.nuevo(true); select * into x from k;
  perform pg_temp.lee(x.beto, x.a, '12 minutes'); perform pg_temp.quita(x.a);
  perform pg_temp.como(x.sup); j := public.patrol_status(x.s) -> 'en_curso'; j2 := public.patrol_editor(x.s) -> 'ajustes' -> 'en_curso'; perform pg_temp.como(null);
  perform pg_temp.t('C20 dice quién la tiene y cuántos lleva, igual en la ficha y en la vista', j = j2 and jsonb_array_length(j) = 1
    and j -> 0 @> jsonb_build_object('id', x.rr, 'zoned', true, 'post_id', x.ga, 'post', 'Garita', 'guarda', 'Beto', 'leidos', 1, 'total', 3, 'vencida', false), j::text);
  perform pg_temp.recibe(x.ga, 'reception', x.juan, '10 minutes');
  perform pg_temp.t('C20 tras el relevo, a quien la tiene ahora', private.patrol_open_rounds(x.s) -> 0 ->> 'guarda' = 'Juan', private.patrol_open_rounds(x.s)::text);
  perform pg_temp.recibe(x.ga, 'delivery', x.juan, '1 minute');
  perform pg_temp.t('C20 entre entrega y recibo, a nadie', jsonb_typeof(private.patrol_open_rounds(x.s) -> 0 -> 'guarda') = 'null', private.patrol_open_rounds(x.s)::text);
  e := '';
  foreach v in array array[x.otro, x.beto, x.cli, x.mon]::text[] loop
    perform pg_temp.como(v::uuid);
    begin perform public.patrol_status(x.s); e := e || ' ve'; exception when insufficient_privilege then e := e || ' no'; end;
  end loop;
  perform pg_temp.como(null);
  perform pg_temp.t('C20 nadie de otra empresa, ni el guarda, el cliente o monitoreo, que no editan', e = ' no no no no', e);
  perform pg_temp.nuevo(true); select * into x from k; update public.patrol_rounds set due_at = now() - interval '40 minutes', expires_at = now() - interval '3 minutes' where id = x.rr;
  perform pg_temp.t('C20 la que ya venció y espera al teléfono del guarda lo dice', private.patrol_open_rounds(x.s) -> 0 @> '{"vencida": true, "guarda": "Beto"}', private.patrol_open_rounds(x.s)::text);
  perform pg_temp.nuevo(false); select * into x from k;
  perform pg_temp.t('C20 con una ronda por sitio, sin puesto y con quien está de turno', private.patrol_open_rounds(x.s) -> 0 @> '{"zoned": false, "post": null, "guarda": "Beto", "leidos": 0, "total": 3}', private.patrol_open_rounds(x.s)::text);
end $$;

-- C21
do $$
declare v text;
begin
  select string_agg(p.proname || ' ' || q.rol, ', ') into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace, unnest(array['anon', 'authenticated', 'service_role']) q(rol)
   where n.nspname = 'private' and p.proname in ('patrol_points_for', 'patrol_round_left', 'patrol_round_for', 'patrol_open_rounds', 'trg_patrol_round_points') and has_function_privilege(q.rol, p.oid, 'execute')
     and not (p.proname = 'trg_patrol_round_points' and q.rol = 'service_role');
  perform pg_temp.t('C21 nadie llama a las dueñas desde fuera', v is null and (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname in ('patrol_points_for', 'patrol_round_left', 'patrol_round_for', 'patrol_open_rounds')) = 4, v);
end $$;

-- C17: la base como estaba antes de publicar (la ronda en curso sin sus puntos anotados), y se aplica la migración de verdad. Va al final:
-- vuelve a poner el texto de las funciones de ese día.
create temp table antes (id uuid, que text, fila jsonb);
do $$
declare x k; v uuid;
begin
  perform pg_temp.nuevo(true); select * into x from k;
  alter table public.patrol_rounds disable trigger patrol_round_points;
  perform pg_temp.lee(x.beto, x.a, '10 minutes');
  update public.patrol_rounds set point_ids = null, points_total = 3 where id = x.rr; perform pg_temp.quita(x.a);
  insert into antes values (x.rr, 'en curso', null);
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, status, points_total, point_ids)
  values (x.co, x.s, x.ga, true, x.beto, now() - interval '9 hours', now() - interval '8 hours', 'done', 7, null) returning id into v;
  insert into antes select v, 'cerrada', to_jsonb(r) from public.patrol_rounds r where r.id = v;
  alter table public.patrol_rounds enable trigger patrol_round_points;
end $$;
\ir ../migrations/20261226064100_ronda_completa.sql
do $$
declare x k; r public.patrol_rounds; v text; n text;
begin
  select * into x from k;
  select * into r from public.patrol_rounds where id = x.rr;
  perform pg_temp.t('C17 la que estaba en curso queda con A, ya leído y quitado, y con B y C', r.points_total = 3 and r.point_ids @> array[x.a, x.b, x.c] and cardinality(r.point_ids) = 3, r.point_ids::text);
  perform pg_temp.t('C17 las cerradas no cambian', (select a.fila = to_jsonb(q) from antes a join public.patrol_rounds q on q.id = a.id where a.que = 'cerrada'));
  perform pg_temp.vence(); v := pg_temp.quedo();
  perform pg_temp.t('C17 y no se completa sola', v like 'missed de 3 | Ronda incompleta%1 de 3 puntos · faltan: Piscina, Bodega%', v);
  select string_agg(linea, E'\n' order by i.n) into n from informe i;
  raise exception E'INFORME ronda completa:\n%', n;
end $$;
rollback;
