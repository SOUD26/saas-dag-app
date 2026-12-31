-- La empresa Demo del staging trabajando sola (supabase/staging/demo-viva.sql): guardas, turnos, relevos, rondas e incidentes inventados.
--   M16 a M16d: el paso a dos sitios, desde la Demo de los tres (replica/demo-viva-2026-12-25.sql) y desde una vacía, a varias horas.
--   V1 a V3: los guardas inventados no pueden entrar, y correr dos veces no repite nada.
--   V4 y V5: a cualquier hora de dos días cada puesto lo tiene un solo guarda, y los dos sitios se ven en orden.
--   V6 a V9: lo que una persona hace o cambia a mano manda sobre el reloj.
--   V10: los relojes de alertas de verdad no le abren ninguna.
--   V11 y V12: las rondas y los incidentes. M5b: guardar el levantamiento cambia `updated_at`, que es con lo que la vista se entera.
-- Se deshace al final: pasa si todas las líneas terminan en "ok" y no hay "FALLA".
begin;
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir dos_conexiones/comun/turnos.sql
-- Lo que la nube trae en auth y la réplica no.
alter table auth.users add column if not exists confirmation_token text, add column if not exists recovery_token text,
  add column if not exists email_change_token_new text, add column if not exists email_change text;
create table if not exists auth.identities (id uuid primary key, user_id uuid, provider_id text, provider text,
  identity_data jsonb, last_sign_in_at timestamptz, created_at timestamptz, updated_at timestamptz);
\set pw clave-inventada-1
\ir ../staging/demo.sql
create temp view retrato as
  select jsonb_build_object(
    'guardas', (select jsonb_object_agg(p.username, jsonb_build_array(p.full_name, sp.name, s.name)) from public.profiles p
                  join public.guard_sites g on g.guard_id = p.id and g.active join public.site_posts sp on sp.id = g.post_id join public.sites s on s.id = g.site_id
                 where p.company_id = c.id and p.username like 'inventado%'),
    'puestos', (select jsonb_agg(jsonb_build_array(sp.id, sp.name, sp.cover_from, sp.cover_to, sp.shift_hours, sp.active) order by sp.id) from public.site_posts sp where sp.company_id = c.id),
    'sitios', (select jsonb_agg(jsonb_build_array(s.name, s.active) order by s.id) from public.sites s where s.company_id = c.id),
    'numeros', (select jsonb_agg(jsonb_build_array(e.site_id, e.kind, e.active) order by e.site_id, e.kind) from public.site_emergency_numbers e where e.company_id = c.id),
    'puntos', (select jsonb_agg(jsonb_build_array(pp.name, pp.active) order by pp.name) from public.patrol_points pp where pp.company_id = c.id)) as todo
    from public.companies c where c.id = 'de300000-0000-4000-8000-000000000001';
create temp view puestos_ahora as -- quién tiene cada puesto, y si es un inventado
  select sp.id as post_id, count(h.guard_id) as guardas, bool_and(p.username like 'inventado%') as inventados
    from public.site_posts sp join public.sites s on s.id = sp.site_id and s.active
    left join lateral (select x.guard_id from private.post_holders(sp.site_id) x where x.post_id = sp.id) h on true
    left join public.profiles p on p.id = h.guard_id
   where sp.company_id = 'de300000-0000-4000-8000-000000000001' and sp.active group by sp.id;
create temp view relevos_mal as -- a quien trabaja 12 h lo releva el otro cuando termina su turno, no días después
  select sp.name || ': ' || coalesce(d.v -> 'relief' ->> 'starts_at', 'nadie') || ', debía ser ' || (d.v -> 'shift' ->> 'ends_at') as que
    from public.sites s cross join lateral private.post_holders(s.id) h join public.site_posts sp on sp.id = h.post_id and sp.shift_hours = 12
    join public.profiles p on p.id = h.guard_id and p.username like 'inventado%'
    cross join lateral (select private.guard_duty(s.id, h.guard_id, h.since) as v) d
   where s.company_id = 'de300000-0000-4000-8000-000000000001' and s.active
     and (d.v -> 'shift' ->> 'starts_at')::timestamptz <= now() -- quien llegó antes de su hora: el turno de su relevo nace al empezar el suyo
     and (d.v -> 'relief' ->> 'starts_at')::timestamptz is distinct from (d.v -> 'shift' ->> 'ends_at')::timestamptz;
create temp table informe (n int generated always as identity, linea text);

-- Desde una Demo vacía.
savepoint vacia;
\ir ../staging/demo-viva.sql
select todo as desde_vacia from retrato \gset
-- Al deshacer, la réplica no lee como sesión el texto vacío: se vuelve a poner.
rollback to savepoint vacia;
select set_config('request.jwt.claims', '{}', true) \g /dev/null
create temp table desde_vacia as select :'desde_vacia'::jsonb as todo;

-- Desde la Demo de los ocho guardas y tres sitios. Su reloj queda aparte, para ponerla como estaba a otra hora.
\ir replica/demo-viva-2026-12-25.sql
do $$ declare f record; begin
  for f in select replace(replace(pg_get_functiondef(p.oid), 'demo.guardas(', 'demo.guardas_antes('), 'demo.poner_al_dia(', 'demo.poner_al_dia_antes(') as sql
             from pg_proc p where p.pronamespace = 'demo'::regnamespace loop execute f.sql; end loop; end $$;

-- Solo las funciones nuevas: se carga el archivo y se deshace lo que hizo con los datos.
savepoint antes2;
\ir ../staging/demo-viva.sql
select string_agg(pg_get_functiondef(p.oid), E';\n' order by p.proname <> 'guardas') as funciones from pg_proc p where p.pronamespace = 'demo'::regnamespace and p.proname not like '%\_antes' \gset
rollback to savepoint antes2;
select set_config('request.jwt.claims', '{}', true) \g /dev/null
drop function demo.guardas();
create table demo.pasos (nombre text primary key, hecho timestamptz not null default now());
:funciones ; -- primero `guardas`, que otra función en SQL nombra

-- Los relojes de alertas de verdad, una vuelta: cuántos corrieron, y qué hay abierto en la Demo.
create function pg_temp.relojes() returns int language plpgsql as $$
declare reloj text; n int := 0;
begin
  for reloj in select x.c from (select j.command from cron.job j union all select 'select private.' || s.step || '()' from private.clock_steps s) x(c)
                where x.c ~ '^select private\.\w+_tick\(\)$' order by x.c loop
    execute reloj;
    n := n + 1;
  end loop;
  return n;
end $$;
create function pg_temp.abiertas(p_desde uuid[] default '{}') returns text language sql as $$
  select string_agg(s.name || ': ' || a.title, ', ') from public.alerts a left join public.sites s on s.id = a.site_id
   where a.company_id = 'de300000-0000-4000-8000-000000000001' and a.id <> all (p_desde) $$;

-- La hora de la Demo. Los relojes de alertas solo saben la hora de este momento, así que no se mueve la hora: se mueve la zona de la Demo,
-- para que ahora mismo ahí sea `p_h`.
create function pg_temp.son_las(p_h time) returns void language plpgsql as $$
declare
  f record; zona text;
  utc constant time := date_trunc('second', now() at time zone 'utc')::time;
begin
  zona := '<DEMO>' || case when p_h > utc then '-' else '+' end || to_char(greatest(p_h, utc) - least(p_h, utc), 'HH24:MI:SS');
  for f in select replace(pg_get_functiondef(p.oid), 'America/Guatemala', zona) as sql from pg_proc p
            where p.pronamespace = 'demo'::regnamespace and p.prosrc like '%America/Guatemala%' loop execute f.sql; end loop;
  if to_char(now() at time zone zona, 'HH24:MI') <> to_char(p_h, 'HH24:MI') then raise exception 'no son las %', p_h; end if;
end $$;
-- La Demo de los tres sitios como la dejó su propio reloj, vuelta a vuelta, hasta `p_hasta`.
create function pg_temp.la_de_antes(p_hasta timestamptz) returns void language plpgsql as $$
declare x timestamptz;
begin
  delete from public.post_handovers where company_id = 'de300000-0000-4000-8000-000000000001';
  delete from public.shifts where company_id = 'de300000-0000-4000-8000-000000000001';
  for x in select generate_series(p_hasta - interval '13 hours', p_hasta - interval '90 minutes', interval '30 minutes')
     union all select generate_series(p_hasta - interval '1 hour', p_hasta, interval '3 minutes') loop
    perform demo.poner_al_dia_antes(x);
  end loop;
end $$;
create function pg_temp.dado() returns boolean language sql as $$ select exists (select 1 from demo.pasos where nombre = 'dos-sitios') $$;
-- Qué está mal en los puestos: son cuatro antes del paso y cinco después, cada uno con un solo guarda inventado.
create function pg_temp.puestos_mal() returns text language sql as $$
  select nullif(concat_ws(' ', case when count(*) <> case when pg_temp.dado() then 5 else 4 end then count(*) || ' puestos' end,
           string_agg(p.post_id::text || '=' || p.guardas, ' ') filter (where p.guardas <> 1 or not p.inventados)), '') from puestos_ahora p $$;
-- Vueltas del reloj desde `p_desde` hasta que se da el paso, y un día entero más.
create function pg_temp.seguir(p_desde timestamptz, p_espera interval) returns text language plpgsql as $$
declare x timestamptz := p_desde; que text := ''; i int;
begin
  while not pg_temp.dado() and x < p_desde + p_espera loop
    x := x + interval '3 minutes';
    perform demo.poner_al_dia(x);
    if pg_temp.puestos_mal() is not null then return format(' a los %s: %s', x - p_desde, pg_temp.puestos_mal()); end if;
  end loop;
  if not pg_temp.dado() then return ' nunca se dio'; end if;
  for i in 1..12 loop
    perform demo.poner_al_dia(x + i * interval '2 hours');
    if pg_temp.puestos_mal() is not null then return format(' %s h después: %s', i * 2, pg_temp.puestos_mal()); end if;
  end loop;
  return que;
end $$;

do $$
declare
  demo constant uuid := 'de300000-0000-4000-8000-000000000001';
  id0 constant text := 'de300000-0000-4000-8000-0000000000';
  oficinas constant uuid := (id0 || '13')::uuid;
  garita constant uuid := (id0 || '21')::uuid;
  persona constant uuid := (id0 || '45')::uuid;
  c record; t timestamptz; x timestamptz; mal text := ''; que text;
  antes uuid; alertas uuid[]; igual jsonb;
begin
  -- La Demo de antes se publica a las `sale` y los relojes de alertas corren a las `son`. Cuando es la misma hora, la publicación fue hace 3
  -- minutos y los relojes corren antes y después de la vuelta siguiente; si no, con el cambio de turno siguiente recién pasado.
  for c in select * from (values
      ('03:00'::time, '03:00'::time, true), ('06:25', '06:25', true), ('07:35', '07:35', true), ('12:00', '12:00', true), ('18:25', '18:25', true),
      ('19:35', '19:35', true), ('23:59', '23:59', true), ('06:25', '07:12', true), ('18:25', '19:12', true),
      ('06:35', '06:35', false), ('06:50', '06:50', false), ('06:57', '06:57', false), ('07:01', '07:01', false), ('07:10', '07:10', false),
      ('07:25', '07:25', false), ('18:50', '18:50', false), ('18:58', '18:58', false), ('19:10', '19:10', false)) v(sale, son, calma) loop
    begin
      que := '';
      perform pg_temp.son_las(c.son);
      t := now() - greatest(c.son - c.sale, interval '3 minutes');
      perform pg_temp.la_de_antes(t);
      select coalesce(array_agg(id), '{}') into alertas from public.alerts where company_id = demo;
      select sh.id into antes from public.shifts sh where sh.site_id = oficinas and not sh.cancelled and sh.starts_at <= t and sh.ends_at > t;
      perform demo.poner_al_dia(t);
      if pg_temp.dado() <> c.calma then que := que || case when c.calma then ' no se dio' else ' se dio' end; end if;
      que := que || coalesce(' recién publicada: ' || pg_temp.puestos_mal(), '');
      if c.sale = c.son then
        if pg_temp.relojes() < 10 then que := que || ' faltan relojes'; end if;
        que := que || coalesce(' antes de la vuelta siguiente abrió ' || pg_temp.abiertas(alertas), '');
      end if;
      for x in select generate_series(t + interval '3 minutes', now() - interval '1 second', interval '3 minutes') union all select now() loop
        perform demo.poner_al_dia(x);
      end loop;
      perform pg_temp.relojes();
      que := que || coalesce(' ' || pg_temp.puestos_mal(), '') || coalesce(' abrió ' || pg_temp.abiertas(alertas), '');
      if c.calma then
        if exists (select 1 from private.post_holders(oficinas)) or (select active from public.sites where id = oficinas) then que := que || ' el tercer sitio sigue'; end if;
        if not exists (select 1 from public.shifts sh where sh.id = antes and sh.post_id = (id0 || '25')::uuid and not sh.cancelled) then que := que || ' el turno en curso no se mudó'; end if;
      end if;
      if c.sale = '12:00' then
        select todo into igual from retrato;
        if not exists (select 1 from public.shifts where notes = demo.despues()) then que := que || ' no guardó los turnos de más adelante'; end if;
        if exists (select 1 from relevos_mal) then que := que || ' relevo ' || (select string_agg(r.que, '; ') from relevos_mal r); end if;
      end if;
      que := que || pg_temp.seguir(now(), interval '67 minutes');
      raise exception using errcode = 'P0001', message = 'deshacer';
    exception when raise_exception then
      if sqlerrm <> 'deshacer' then que := que || ' ' || sqlerrm; end if;
      if que <> '' then mal := mal || format(' %s/%s:', to_char(c.sale, 'HH24:MI'), to_char(c.son, 'HH24:MI')) || que; end if;
    end;
  end loop;
  insert into informe (linea) values ('M16 el paso espera a que no haya un cambio de turno: siempre hay un guarda en cada puesto, el turno en curso sigue y los relojes no abren nada: ' || case when mal = '' then 'ok' else 'FALLA' || left(mal, 1500) end);
  insert into informe (linea) select 'M16 desde la Demo de antes y desde una vacía se llega a lo mismo: ' || case when igual = v.todo then 'ok' else 'FALLA ' || coalesce(igual::text, '-') || ' <> ' || v.todo::text end from desde_vacia v;

  -- Las 12:00, con algo fuera de lo normal.
  mal := '';
  perform set_config('request.jwt.claims', '{}', true); -- al deshacer, la réplica no lee como sesión el texto vacío
  begin -- una persona tiene la Garita: no se espera, y sigue siendo de ella
    perform pg_temp.son_las('12:00'), pg_temp.la_de_antes(now() - interval '3 minutes');
    perform pg_temp.pasa_turno((select sh.id from public.shifts sh where sh.post_id = garita and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now()), persona);
    perform set_config('request.jwt.claims', json_build_object('sub', persona, 'role', 'authenticated')::text, true);
    perform public.record_handover(gen_random_uuid(), garita, 'reception', '[]', null, null, null, true, 14.6418, -90.5133);
    perform demo.poner_al_dia(now());
    if not pg_temp.dado() then mal := mal || ' con una persona no se dio'; end if;
    perform demo.poner_al_dia(now() + interval '3 minutes');
    if (select array_agg(h.guard_id) from private.post_holders((id0 || '11')::uuid) h where h.post_id = garita) is distinct from array[persona]
       or (select count(*) from puestos_ahora p where p.guardas = 1 and p.inventados) <> 4 then mal := mal || ' con una persona, los puestos'; end if;
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  begin -- el turno en curso de la Garita se canceló a mano: espera a que ese guarda salga
    perform pg_temp.son_las('12:00'), pg_temp.la_de_antes(now() - interval '3 minutes');
    update public.shifts set cancelled = true where post_id = garita and starts_at <= now() and ends_at > now();
    perform demo.poner_al_dia(now());
    if pg_temp.dado() then mal := mal || ' con el turno cancelado se dio'; end if;
    mal := mal || pg_temp.seguir(now(), interval '8 hours');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  begin -- alguien cerró el turno de la Garita hace un minuto: el puesto está vacío hasta que el inventado vuelva
    perform pg_temp.son_las('12:00'), pg_temp.la_de_antes(now() - interval '3 minutes');
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
    select demo, (id0 || '11')::uuid, garita, 'delivery', h.guard_id, now() - interval '1 minute', now() - interval '1 minute'
      from private.post_holders((id0 || '11')::uuid) h where h.post_id = garita;
    perform demo.poner_al_dia(now());
    if pg_temp.dado() then mal := mal || ' con el puesto vacío se dio'; end if;
    mal := mal || pg_temp.seguir(now(), interval '9 minutes');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  begin -- el reloj estuvo parado desde las 6: la publicación pasa el relevo, y la vuelta siguiente da el paso
    perform pg_temp.son_las('12:00'), pg_temp.la_de_antes(now() - interval '6 hours');
    select coalesce(array_agg(id), '{}') into alertas from public.alerts where company_id = demo;
    perform demo.poner_al_dia(now() - interval '3 minutes');
    if pg_temp.dado() or pg_temp.puestos_mal() is not null then mal := mal || ' con el reloj parado, al publicar: ' || coalesce(pg_temp.puestos_mal(), 'se dio'); end if;
    perform demo.poner_al_dia(now()), pg_temp.relojes();
    if not pg_temp.dado() then mal := mal || ' con el reloj parado no se dio'; end if;
    mal := mal || coalesce(' con el reloj parado abrió ' || pg_temp.abiertas(alertas), '') || pg_temp.seguir(now(), interval '3 minutes');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  insert into informe (linea) values ('M16 el paso con una persona en un puesto, un turno cancelado a mano, un puesto vacío o el reloj parado: ' || case when mal = '' then 'ok' else 'FALLA' || left(mal, 900) end);

  -- Lo cambiado a mano antes del paso.
  mal := '';
  begin
    update public.profiles set full_name = 'Otra persona' where id = (id0 || '52')::uuid;
    update public.sites set name = 'Oficinas del cliente' where id = oficinas;
    -- Un horario no se acorta con turnos por venir afuera: primero se cancelan los de la noche.
    update public.shifts set cancelled = true where post_id = (id0 || '21')::uuid and ends_at > now() and (starts_at at time zone 'America/Guatemala')::time = '19:00';
    update public.site_posts set name = 'Entrada norte', cover_to = '19:00' where id = (id0 || '21')::uuid;
    update public.patrol_points set name = 'Portón azul' where id = (id0 || '32')::uuid;
    select sh.id into antes from public.shifts sh where sh.post_id = (id0 || '23')::uuid and sh.starts_at > now() order by sh.starts_at desc limit 1;
    update public.shifts set starts_at = starts_at + interval '1 hour', ends_at = ends_at + interval '1 hour' where id = antes;
    insert into demo.pasos (nombre) values ('dos-sitios');
    perform demo.paso_dos_sitios(), demo.poner_al_dia(now() + interval '3 minutes');
    if (select full_name from public.profiles where id = (id0 || '52')::uuid) <> 'Otra persona' then mal := mal || ' el nombre'; end if;
    if not exists (select 1 from public.sites where id = oficinas and active) or exists (select 1 from public.site_posts where id = (id0 || '25')::uuid)
       or 2 <> (select count(*) from public.guard_sites where post_id = (id0 || '24')::uuid) then mal := mal || ' el tercer sitio'; end if;
    if not exists (select 1 from public.site_posts where id = (id0 || '21')::uuid and name = 'Entrada norte' and cover_to = '19:00') then mal := mal || ' el puesto'; end if;
    if not (select active from public.patrol_points where id = (id0 || '32')::uuid) then mal := mal || ' el punto'; end if;
    if (select cancelled from public.shifts where id = antes) then mal := mal || ' el turno movido'; end if;
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  insert into informe (linea) values ('M16b lo cambiado a mano antes del paso se respeta: ' || case when mal = '' then 'ok' else 'FALLA' || mal end);
end $$;

-- El paso de verdad, y desde aquí la Demo nueva.
drop table demo.pasos;
\ir ../staging/demo-viva.sql
-- Si esta prueba corre en un cambio de turno, el paso queda pendiente: se repiten las vueltas del reloj desde hace 13 horas y lo da él.
do $$
declare t timestamptz;
begin
  if pg_temp.dado() then return; end if;
  delete from public.post_handovers where company_id = 'de300000-0000-4000-8000-000000000001';
  delete from public.shifts where company_id = 'de300000-0000-4000-8000-000000000001';
  for t in select generate_series(now() - interval '13 hours', now(), interval '3 minutes') loop perform demo.poner_al_dia(t); end loop;
end $$;
create temp view conteo as
  select (select count(*) from public.profiles where company_id = c.id) personas, (select count(*) from public.shifts where company_id = c.id) turnos,
         (select count(*) from public.post_handovers where company_id = c.id) relevos, (select count(*) from public.patrol_scans where company_id = c.id) lecturas,
         (select count(*) from public.site_log where company_id = c.id) bitacora, (select count(*) from demo.pasos) pasos,
         (select count(*) from cron.job where jobname = 'demo-viva') relojes
    from public.companies c where c.id = 'de300000-0000-4000-8000-000000000001';
create temp table primera as select * from conteo;
-- Tal como nace: al reloj de los números de emergencia no le queda nada que avisar.
select private.emergency_gap_tick() \g /dev/null
create temp table al_nacer as select (select string_agg(que, '; ') from relevos_mal) as relevos,
  count(*) as alertas from public.alerts where company_id = 'de300000-0000-4000-8000-000000000001';
-- Entre una publicación y otra, a mano: un nombre, un horario, el tercer sitio prendido otra vez y dado de baja el guarda inventado de la
-- Fase 3 que ahora no está de turno: dar de baja al que sí está deja el puesto vacío, y la app abre su alerta con razón.
create temp table de_baja as
  select g.id from demo.guardas() g
   where g.post_id = 'de300000-0000-4000-8000-000000000026' and g.id not in (select h.guard_id from private.post_holders(g.site_id) h);
update public.site_posts set cover_from = '06:00', cover_to = '06:00' where id = 'de300000-0000-4000-8000-000000000026';
update public.profiles set full_name = 'Iván Pérez' where username = 'inventado51';
update public.sites set active = true where id = 'de300000-0000-4000-8000-000000000013';
update public.profiles set active = false where id in (select id from de_baja);
\ir ../staging/demo.sql
\ir ../staging/demo-viva.sql

do $$
declare
  demo constant uuid := 'de300000-0000-4000-8000-000000000001';
  residencial constant uuid := 'de300000-0000-4000-8000-000000000011';
  bodegas constant uuid := 'de300000-0000-4000-8000-000000000012';
  garita constant uuid := 'de300000-0000-4000-8000-000000000021';
  porton constant uuid := 'de300000-0000-4000-8000-000000000023';
  persona constant uuid := 'de300000-0000-4000-8000-000000000045';
  toca record;
  turno uuid;
  n bigint;
  mal text := '';
  leyo_mal text;
  x jsonb;
  t timestamptz;
  inicio timestamptz;
  relojes int := 0;
  abiertas text;
  de_antes uuid[];
  de_relleno uuid[]; -- las rondas que pone la prueba para que ya toque otra: no las lee nadie
  parado interval;
  prendidos boolean;
  puestos constant uuid[] := array['de300000-0000-4000-8000-000000000022', 'de300000-0000-4000-8000-000000000025']::uuid[];
  r text := '';
begin
  select count(*) into n from public.profiles p join auth.users a on a.id = p.id
   where p.company_id = demo and p.username like 'inventado%' and p.role = 'guard' and a.banned_until > now() + interval '100 years' and a.encrypted_password = '';
  r := r || E'\nV1 diez guardas inventados, ninguno puede entrar: ' || case when n = 10 then 'ok' else 'FALLA ' || n end;
  r := r || E'\nV2 correr dos veces no repite nada: ' || case when (select p = c from primera p, conteo c) then 'ok'
         else 'FALLA ' || (select row(p.*)::text || row(c.*)::text from primera p, conteo c) end;
  select count(*) into n from public.site_posts sp, public.sites s, public.profiles i, public.profiles p
   where sp.id = 'de300000-0000-4000-8000-000000000026' and sp.cover_to = '06:00' and s.id = 'de300000-0000-4000-8000-000000000013' and s.active
     and i.username = 'inventado51' and i.full_name = 'Iván Pérez' and p.id = (select id from de_baja) and not p.active;
  r := r || E'\nV3 lo cambiado a mano sigue igual tras publicar otra vez: ' || case when n = 1 then 'ok' else 'FALLA' end;
  update public.profiles set active = true where id = (select id from de_baja);
  update public.site_posts set cover_from = '07:00', cover_to = '07:00' where id = 'de300000-0000-4000-8000-000000000026';
  update public.sites set active = false where id = 'de300000-0000-4000-8000-000000000013';

  -- Dos puestos con puntos de ronda, cada uno con los suyos.
  insert into public.patrol_points (company_id, site_id, post_id, name, code, sort_order, lat, lng, located_at)
  select demo, residencial, p.post, p.nombre || ' ' || k, private.patrol_new_code(), k, 14.6418 + k * .0001, -90.5133, now()
    from (values ('de300000-0000-4000-8000-000000000022'::uuid, 'Uno'), ('de300000-0000-4000-8000-000000000025'::uuid, 'Dos')) p(post, nombre), generate_series(1, 7) k;

  -- Dos días completos, minuto a minuto del reloj.
  delete from public.post_handovers where company_id = demo;
  delete from public.shifts where company_id = demo;
  delete from public.site_log where company_id = demo;
  for t in select generate_series(now() - interval '2 days', now(), interval '3 minutes') loop
    perform demo.poner_al_dia(t);
    select count(*) into n
      from (select distinct on (h.actor_id) h.post_id, h.kind from public.post_handovers h
             where h.company_id = demo order by h.actor_id, h.created_at desc) u where u.kind = 'reception';
    if n <> 5 or exists (select 1 from public.post_handovers h where h.company_id = demo and h.created_at > t)
       or exists (select 1 from public.site_log l where l.company_id = demo and l.happened_at > t) then mal := mal || format(' %s: %s', t, n); end if;
  end loop;
  r := r || E'\nV4 en dos días, siempre un guarda en cada puesto y nada con hora futura: ' || case when mal = '' then 'ok' else 'FALLA' || left(mal, 300) end;

  perform set_config('request.jwt.claims', '{"sub":"de300000-0000-4000-8000-000000000041","role":"authenticated"}', true);
  select jsonb_object_agg(o ->> 'name', jsonb_build_object('guardas', jsonb_array_length(o -> 'on_duty'), 'llegada', o -> 'punctuality' ->> 'status',
           'falta', o ->> 'missing_emergency', 'alertas', (o ->> 'pending_alerts')::int)) into x
    from jsonb_array_elements(public.supervisor_overview()) o where (o ->> 'active')::boolean;
  r := r || E'\nV5 los dos sitios, y solo ellos, en orden: ' || case when x = '{"Residencial Demo": {"guardas": 4, "llegada": "on_time", "falta": null, "alertas": 0},
    "Bodegas Demo": {"guardas": 1, "llegada": "on_time", "falta": null, "alertas": 0}}' then 'ok' else 'FALLA ' || x::text end;

  r := r || E'\nM16d a quien trabaja 12 h lo releva el otro ese mismo día, recién dado el paso y dos días después: ' ||
    case when (select relevos from al_nacer) is null and not exists (select 1 from relevos_mal)
         then 'ok' else 'FALLA ' || left(concat_ws(' / ', (select relevos from al_nacer), (select string_agg(que, '; ') from relevos_mal)), 400) end;

  -- Las rondas. La base solo sabe la hora de este momento: en vez de adelantar la hora, la ronda y sus lecturas se mueven 3 minutos atrás en
  -- cada vuelta. En la vuelta 5 todo puede haber estado parado un rato. `prendidos`: los demás relojes también corren, como en las pruebas
  -- de noche; si no, solo `demo-viva`, que es lo de siempre en staging.
  -- A las 7:00 y a las 19:00 entra otro guarda, y nadie lee por el que se fue: con el relevo recién hecho, la ronda de antes se cancela, como
  -- debe ser. Aquí el turno empezó hace rato: si el relevo fue hace menos de 6 horas, turnos y relevos del sitio se corren 6 horas atrás.
  -- Cerca de esas horas unos ya relevaron y otros no (cada guarda llega unos minutos antes o después de su hora): correrlo así deja turnos terminados hace 6
  -- horas sin su relevo, y la base avisa con razón. Por eso primero termina el cambio de turno, con la hora de media hora después.
  if exists (select 1 from public.post_handovers where site_id = residencial and kind = 'reception' and created_at > now() - interval '6 hours') then
    perform demo.poner_al_dia(now() + interval '30 minutes');
    -- De uno en uno, del más viejo al más nuevo: los turnos de un puesto van pegados y la base no deja que dos se encimen ni un momento.
    for turno in select id from public.shifts where site_id = residencial order by starts_at loop
      update public.shifts set starts_at = starts_at - interval '6 hours', ends_at = ends_at - interval '6 hours' where id = turno;
    end loop;
    update public.post_handovers set created_at = created_at - interval '6 hours', happened_at = happened_at - interval '6 hours' where site_id = residencial;
    -- Correr las horas es de la prueba, no un cambio que alguien hizo ahora: sin esto la base recuerda, con razón, que hasta este momento los turnos eran
    -- los de antes, y a quien toma un puesto en esta misma transacción le contesta con aquellos.
    delete from private.shift_was where site_id = residencial and until_at >= now();
  end if;
  mal := '';
  select coalesce(array_agg(a.id), '{}') into de_antes from public.alerts a where a.company_id = demo;
  for prendidos, parado in select * from unnest(array[false, false, false, true, true], array['3 minutes', '1 hour', '3 hours', '3 minutes', '1 hour']::interval[]) loop
    begin
      delete from public.patrol_scans where company_id = demo;
      delete from public.patrol_rounds where company_id = demo;
      -- La anterior fue hace tres horas: ya toca otra, tenga el puesto quien lo tenga desde hace poco.
      with i as (insert into public.patrol_rounds (company_id, site_id, post_id, zoned, due_at, expires_at, status, closed_at)
        select demo, residencial, p, true, now() - interval '3 hours', now() - interval '1 hour', 'done', now() - interval '2 hours' from unnest(puestos) p returning id)
      select array_agg(id) into de_relleno from i;
      for i in 1..17 loop
        if prendidos then perform pg_temp.relojes(); end if;
        perform demo.poner_al_dia();
        if i = 5 and exists (select 1 from public.patrol_rounds where company_id = demo and id <> all (de_relleno) and status <> 'pending') then
          mal := mal || ' terminó antes de tiempo'; end if;
        update public.patrol_rounds r set due_at = r.due_at - m.mueve, expires_at = r.expires_at - m.mueve, closed_at = r.closed_at - m.mueve
          from (select case when i = 5 then parado else interval '3 minutes' end as mueve) m where r.company_id = demo;
        update public.patrol_scans x set scanned_at = x.scanned_at - case when i = 5 then parado else interval '3 minutes' end where x.company_id = demo;
      end loop;
      select count(*) filter (where v.leidos is distinct from array[1, 2, 3, 4, 5, 6, 7]::smallint[] or not v.suyos or v.status <> 'done' or v.done_at > v.expires_at), count(*) into n, relojes
        from (select r.id, r.status, r.done_at, r.expires_at, array_agg(pp.sort_order order by x.scanned_at) as leidos,
                     bool_and(pp.post_id = r.post_id and p.username like 'inventado%') as suyos
                from public.patrol_rounds r
                left join public.patrol_scans x on x.round_id = r.id left join public.patrol_points pp on pp.id = x.point_id
                left join public.profiles p on p.id = x.guard_id
               where r.company_id = demo and r.id <> all (de_relleno) and r.status <> 'cancelled' group by r.id) v;
      if n <> 0 or relojes <> 2 then mal := mal || format(' %s, %s de %s mal', case when prendidos then 'con todos los relojes' else 'solo' end || ' y parado ' || parado, n, relojes); end if;
      if exists (select 1 from public.patrol_scans where company_id = demo and (round_id is null or time_review)) then mal := mal || ' lecturas que no cuentan'; end if;
      mal := mal || coalesce(' abrió ' || pg_temp.abiertas(de_antes), '');
      raise exception using errcode = 'P0001', message = 'deshacer';
    exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
    end;
    perform set_config('request.jwt.claims', '{}', true);
  end loop;
  -- Una persona entra como guarda, toma un puesto y no hace la ronda: es suya, nadie la lee por ella, y al vencer el puesto vuelve a tener otra.
  begin
    delete from public.patrol_scans where company_id = demo;
    delete from public.patrol_rounds where company_id = demo;
    insert into public.patrol_rounds (company_id, site_id, post_id, zoned, due_at, expires_at, status, closed_at)
    select demo, residencial, puestos[1], true, now() - interval '3 hours', now() - interval '1 hour', 'done', now() - interval '2 hours';
    perform pg_temp.dale_turno(persona, puestos[1]);
    perform set_config('request.jwt.claims', json_build_object('sub', persona, 'role', 'authenticated')::text, true);
    perform public.record_handover(gen_random_uuid(), puestos[1], 'reception', '[]', null, null, null, true, 14.6418, -90.5133);
    perform set_config('request.jwt.claims', '{}', true);
    -- La app lo anota con la hora del reloj, que va delante de la de esta transacción.
    update public.post_handovers set created_at = now() where actor_id = persona and created_at > now();
    -- Tomar un puesto sin que se lo entreguen abre su aviso, como en cualquier empresa: aquí se miran solo los de la ronda.
    select coalesce(array_agg(a.id), '{}') into de_antes from public.alerts a where a.company_id = demo;
    perform demo.poner_al_dia();
    select r.id into turno from public.patrol_rounds r where r.company_id = demo and r.post_id = puestos[1] and r.status = 'pending' and r.guard_id = persona;
    if turno is null then mal := mal || ' la persona no tuvo su ronda'; end if;
    update public.patrol_rounds set due_at = due_at - interval '1 hour', expires_at = expires_at - interval '1 hour' where id = turno;
    perform demo.poner_al_dia();
    if exists (select 1 from public.patrol_scans where round_id = turno) then mal := mal || ' leyeron por la persona'; end if;
    update public.patrol_rounds set due_at = due_at - interval '2 hours', expires_at = expires_at - interval '2 hours' where id = turno;
    perform demo.poner_al_dia();
    if (select status from public.patrol_rounds where id = turno) <> 'cancelled'
       or not exists (select 1 from public.patrol_rounds where company_id = demo and post_id = puestos[1] and status = 'pending' and id <> turno) then mal := mal || ' su puesto se quedó sin otra ronda'; end if;
    mal := mal || coalesce(' con la persona abrió ' || pg_temp.abiertas(de_antes), '');
    -- Vencida hace rato pero en espera, porque el teléfono no reporta: no se cancela. Al soltarla, sí.
    select r.id into turno from public.patrol_rounds r where r.company_id = demo and r.post_id = puestos[1] and r.status = 'pending' and r.guard_id = persona;
    update public.patrol_rounds set due_at = due_at - interval '3 hours', expires_at = expires_at - interval '3 hours', held_at = now() where id = turno;
    perform demo.poner_al_dia();
    if (select status from public.patrol_rounds where id = turno) is distinct from 'pending' then mal := mal || ' canceló la que está en espera'; end if;
    update public.patrol_rounds set held_at = null where id = turno;
    perform demo.poner_al_dia();
    if (select status from public.patrol_rounds where id = turno) is distinct from 'cancelled' then mal := mal || ' no canceló la que dejó de esperar'; end if;
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  perform set_config('request.jwt.claims', '{}', true);
  -- Si alguien las apaga, no se vuelven a encender.
  begin
    update public.patrol_settings set enabled = false where site_id = residencial;
    perform demo.poner_al_dia();
    if (select enabled from public.patrol_settings where site_id = residencial) then mal := mal || ' las encendió otra vez'; end if;
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  r := r || E'\nV11 y C21 de las rondas: cada guarda lee los siete puntos de su puesto, en orden, a tiempo y sin abrir alertas, con los relojes apagados o prendidos, también si todo estuvo parado; la de una persona es de ella, y la que está en espera no se cancela: ' ||
    case when mal = '' then 'ok' else 'FALLA' || left(mal, 400) end;
  -- C123 de docs/disenos/vista-editar-recorridos.md: alguien edita el recorrido en el mapa. Pone un punto lejos del centro, sin confirmar, le
  -- quita el lugar a otro, vuelve a poner uno de los cuatro puntos viejos y pasa el sitio a foto.
  mal := '';
  select coalesce(array_agg(a.id), '{}') into de_antes from public.alerts a where a.company_id = demo;
  begin
    delete from public.patrol_scans where company_id = demo;
    delete from public.patrol_rounds where company_id = demo;
    update public.patrol_points set lat = null, lng = null, located_at = null, map_lat = 14.6418 + .0036, map_lng = -90.5133, map_at = now() where post_id = puestos[1] and sort_order = 3;
    update public.patrol_points set lat = null, lng = null, located_at = null where post_id = puestos[1] and sort_order = 4;
    update public.patrol_points set active = true, post_id = puestos[1], sort_order = 8 where id = 'de300000-0000-4000-8000-000000000031' and not active;
    if not found then mal := mal || ' el punto viejo no estaba quitado'; end if;
    update public.patrol_settings set method = 'photo' where site_id = residencial;
    select jsonb_agg(to_jsonb(p) order by p.id) into x from public.patrol_points p where p.company_id = demo;
    insert into public.patrol_rounds (company_id, site_id, post_id, zoned, due_at, expires_at, status, closed_at)
    select demo, residencial, puestos[1], true, now() - interval '3 hours', now() - interval '1 hour', 'done', now() - interval '2 hours';
    for i in 1..17 loop
      perform demo.poner_al_dia();
      update public.patrol_rounds r set due_at = r.due_at - interval '3 minutes', expires_at = r.expires_at - interval '3 minutes', closed_at = r.closed_at - interval '3 minutes' where r.company_id = demo;
      update public.patrol_scans c set scanned_at = c.scanned_at - interval '3 minutes' where c.company_id = demo;
    end loop;
    select r.id into turno from public.patrol_rounds r where r.company_id = demo and r.post_id = puestos[1] and r.status = 'done' and r.done_at is not null;
    if turno is null then mal := mal || ' no terminó la ronda'; end if;
    select string_agg(format('punto %s: %s, %s m, fuera %s', p.sort_order, c.method, c.point_distance_m, c.outside), '; ') into leyo_mal from public.patrol_scans c join public.patrol_points p on p.id = c.point_id
     where c.round_id = turno and (c.method <> 'photo' or c.outside or (p.sort_order = 3 and coalesce(c.point_distance_m, 1000) > 1));
    mal := mal || coalesce(' ' || leyo_mal, '');
    if (select count(*) from public.patrol_scans where round_id = turno) <> 8 then mal := mal || ' no leyó los ocho'; end if;
    if x is distinct from (select jsonb_agg(to_jsonb(p) order by p.id) from public.patrol_points p where p.company_id = demo) then mal := mal || ' el reloj deshizo lo editado'; end if;
    if (select method from public.patrol_settings where site_id = residencial) <> 'photo' then mal := mal || ' volvió a QR'; end if;
    mal := mal || coalesce(' abrió ' || pg_temp.abiertas(de_antes), '');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  perform set_config('request.jwt.claims', '{}', true);
  r := r || E'\nC123 el recorrido editado en el mapa se queda como lo dejaron, y el guarda lee cada punto en su lugar y con foto: ' || case when mal = '' then 'ok' else 'FALLA' || left(mal, 400) end;
  relojes := 0;
  select count(*) filter (where p.username is null or l.category <> 'incidente'), count(*) into n, relojes from public.site_log l
    left join public.profiles p on p.id = l.author_id and p.username like 'inventado%' where l.company_id = demo;
  mal := case when n <> 0 or relojes not between 6 and 12 or exists (select 1 from public.site_log l where l.company_id = demo
            group by l.post_id, (l.happened_at at time zone 'America/Guatemala')::date having count(*) > 1) then format(' %s de %s', n, relojes) else '' end;
  relojes := 0;
  r := r || E'\nV12 tres incidentes al día, uno por puesto y sin repetirse: ' || case when mal = '' then 'ok' else 'FALLA' || mal end;

  -- La estadía. En cada uno de sus siete días la app da al otro guarda y la fecha del cambio, y ese día el cambio ocurre.
  mal := '';
  for dia in 0..7 loop -- el día en que el cambio ya está ocurriendo (quien releva llega unos minutos antes) no cuenta
    begin
      delete from public.post_handovers where post_id = porton;
      delete from public.shifts where post_id = porton;
      perform demo.estadias(now() - make_interval(days => dia - 1)); -- empezó hace `dia` días, a las 7
      select min(sh.starts_at) into inicio from public.shifts sh where sh.post_id = porton;
      if inicio > now() or inicio + interval '7 days' <= now() + interval '10 minutes' then raise exception using errcode = 'P0001', message = 'deshacer'; end if;
      perform demo.poner_al_dia();
      select h.guard_id, private.guard_duty(bodegas, h.guard_id, h.since) as duty into toca from private.post_holders(bodegas) h where h.post_id = porton;
      if (toca.duty -> 'relief' ->> 'starts_at')::timestamptz is distinct from inicio + interval '7 days'
         or toca.duty -> 'relief' ->> 'name' is distinct from (select p.full_name from public.profiles p join demo.guardas() g on g.id = p.id where g.post_id = porton and g.id <> toca.guard_id)
         or (toca.duty -> 'shift' ->> 'block_end')::timestamptz <> inicio + interval '7 days' then mal := mal || format(' día %s: %s', dia, toca.duty -> 'relief'); end if;
      perform demo.poner_al_dia(inicio + interval '6 days 23 hours');
      if not exists (select 1 from private.post_holders(bodegas) h where h.post_id = porton and h.guard_id = toca.guard_id) then mal := mal || format(' día %s: se fue antes', dia); end if;
      perform demo.poner_al_dia(inicio + interval '7 days 3 minutes');
      if (select array_agg(h.guard_id) from private.post_holders(bodegas) h where h.post_id = porton) is distinct from
         (select array_agg(g.id) from demo.guardas() g where g.post_id = porton and g.id <> toca.guard_id) then mal := mal || format(' día %s: no cambió', dia); end if;
      raise exception using errcode = 'P0001', message = 'deshacer';
    exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
    end;
  end loop;
  -- Si alguien mueve los turnos a otra hora, el patrón sigue desde ahí.
  begin
    delete from public.shifts where post_id = porton and starts_at > now() + interval '3 days';
    update public.shifts set ends_at = ends_at - interval '2 hours' where id = (select id from public.shifts where post_id = porton order by starts_at desc limit 1) returning ends_at into t;
    perform demo.poner_al_dia();
    if not exists (select 1 from public.shifts where post_id = porton and starts_at = t) then mal := mal || ' no siguió la hora movida'; end if;
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then mal := mal || ' ' || sqlerrm; end if;
  end;
  r := r || E'\nM16c en cada día de la estadía se sabe quién releva y cuándo, y el cambio ocurre: ' || case when mal = '' then 'ok' else 'FALLA' || left(mal, 400) end;

  -- Una persona recibe la Garita con el inventado de turno, y después la entrega: por la función de la app, sin borrar nada.
  perform pg_temp.dale_turno(persona, garita);
  perform set_config('request.jwt.claims', json_build_object('sub', persona, 'role', 'authenticated')::text, true);
  perform public.record_handover(gen_random_uuid(), garita, 'reception', '[]', null, null, null, true, 14.6418, -90.5133);
  mal := '';
  for i in 0..10 loop
    perform demo.poner_al_dia(clock_timestamp() + i * interval '3 minutes');
    if (select array_agg(h.guard_id) from private.post_holders(residencial) h where h.post_id = garita) is distinct from array[persona] then mal := mal || ' ' || i * 3; end if;
  end loop;
  r := r || E'\nV6 el puesto que recibió una persona es suyo media hora después: ' || case when mal = '' then 'ok' else 'FALLA, a los' || mal || ' min' end;
  perform public.record_handover(gen_random_uuid(), garita, 'delivery', '[]', null, null, null, true, 14.6418, -90.5133);
  select h.created_at into t from public.post_handovers h where h.post_id = garita order by h.created_at desc limit 1;
  -- Solo la Garita: cerca de un cambio de turno, V6 ya hizo pasar el relevo de los otros puestos.
  perform demo.poner_al_dia(t + interval '20 seconds');
  mal := case when exists (select 1 from public.post_handovers h where h.post_id = garita and h.created_at > t) then ' anotó una hora futura' else '' end;
  -- Vuelve quien toca a esa hora: si justo entonces llega el del turno siguiente, es él, a su hora.
  select g.id, greatest(sh.starts_at + g.llega, t + interval '2 minutes') as desde into toca
    from demo.guardas() g join public.shifts sh on sh.guard_id = g.id
   where g.post_id = garita and sh.starts_at + g.llega <= t + interval '3 minutes' order by sh.starts_at desc limit 1;
  for i in 1..2 loop -- la segunda vuelta no repite nada
    perform demo.poner_al_dia(t + interval '3 minutes');
  end loop;
  select count(*) into n from private.post_holders(residencial) h where h.post_id = garita and h.guard_id = toca.id and h.since = toca.desde;
  if n <> 1 or (select count(*) from public.post_handovers h where h.post_id = garita and h.created_at > t) <> 1 then mal := mal || ' no volvió'; end if;
  r := r || E'\nV7 cuando la persona lo entrega, el inventado vuelve a los 2 minutos, una sola vez: ' || case when mal = '' then 'ok' else 'FALLA' || mal end;

  -- Los relojes de alertas de verdad, dos veces, con la Demo como queda después de todo lo anterior.
  relojes := pg_temp.relojes() + pg_temp.relojes();
  select count(*), string_agg(s.name || ': ' || a.title, ', ') into n, abiertas from public.alerts a join public.sites s on s.id = a.site_id
   where a.company_id = demo
     -- La persona recibió la Garita sin que el de turno se la entregara: la app avisa, como con cualquier guarda.
     and a.title <> 'Relevo sin entrega · Garita';
  r := r || E'\nV10 con los relojes de alertas corriendo no se abre ninguna: ' || case when n = 0 and relojes >= 20 and (select alertas from al_nacer) = 0 then 'ok' else format('FALLA (%s relojes) ', relojes) || coalesce(abiertas, '') end;

  select id into turno from public.shifts where company_id = demo and starts_at < now() and ends_at > now() order by starts_at limit 1;
  update public.shifts set cancelled = true where id = turno;
  select id into turno from public.shifts where company_id = demo and site_id = residencial and starts_at > now() order by starts_at limit 1;
  update public.shifts set cancelled = true where id = turno;
  -- Con alguien en un puesto el sitio no se apaga (turnos R20): primero se cierra su turno, como lo pide la app.
  perform private.duty_end(g.reception_id, 'admin_closed', (select p.id from public.profiles p where p.company_id = demo and p.role = 'company_admin' order by p.id limit 1),
      now(), 'Cierre de la prueba', 'se cerró su turno para apagar el sitio')
     from public.site_posts sp cross join lateral private.post_guards(sp.id) g
    where sp.site_id = bodegas and g.reception_id is not null;
  update public.sites set active = false where id = bodegas;
  delete from public.shifts where site_id = bodegas and starts_at > now();
  perform demo.poner_al_dia();
  r := r || E'\nV8 un turno cancelado sigue cancelado: ' || case when (select cancelled from public.shifts where id = turno) then 'ok' else 'FALLA' end;
  select count(*) into n from public.shifts where site_id = bodegas and starts_at > now();
  r := r || E'\nV9 un sitio apagado no recibe turnos nuevos: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;

  -- El botón Levantamiento de la app de siempre borra el modelo, y la vista lo nota por `updated_at`.
  set local session_replication_role = replica;
  update public.sites set survey = '{"tipo":"residencial","modelo":{"version":1}}', updated_at = now() - interval '1 day' where id = residencial;
  set local session_replication_role = origin;
  perform set_config('request.jwt.claims', '{"sub":"de300000-0000-4000-8000-000000000041","role":"authenticated"}', true);
  perform public.save_site_survey(residencial, '{"tipo":"residencial"}');
  select count(*) into n from public.sites where id = residencial and updated_at = now() and not survey ? 'modelo';
  r := r || E'\nM5b guardar el levantamiento borra el modelo y cambia `updated_at`: ' || case when n = 1 then 'ok' else 'FALLA' end;
  raise exception 'INFORME%', (select string_agg(E'\n' || linea, '' order by i.n) from informe i) || r;
end $$;
rollback;
