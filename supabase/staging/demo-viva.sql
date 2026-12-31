-- SOLO STAGING (nunca va en supabase/migrations, no se aplica a la base real). Corre después de supabase/staging/demo.sql.
-- Que la empresa Demo se vea trabajando: diez guardas inventados, sus turnos, reportes, rondas e incidentes.
-- Nada vence: el reloj `demo-viva` (cada 3 min, como el latido del teléfono) hace lo que ya debería haber pasado a esta hora.
--   Primer sitio: Garita y Fase 1 a 3, un guarda de día y otro de noche en cada puesto, todos a tiempo.
--   Segundo sitio: Portón, con dos guardas que se alternan en estadías de 7 días.
--   Tercer sitio: apagado.
-- Los diez no pueden entrar a la app: no tienen clave y su cuenta está cerrada.
-- Lo cambiado a mano manda: un puesto que tiene otra persona no se toca, un turno cancelado o cambiado queda así, un sitio o puesto
-- apagado se deja en paz, y cada guarda está en el puesto que diga `guard_sites`. Lo que se prepara una sola vez queda anotado en
-- `demo.pasos` y no se repite.
-- Vive en su propio esquema: la API no lo ve y comparar-esquemas no lo mira. Prueba: supabase/tests/demo_viva.sql.
-- Diseño: docs/disenos/vista-sitios-modelados.md.
create schema if not exists demo;
revoke all on schema demo from public;
create table if not exists demo.pasos (nombre text primary key, hecho timestamptz not null default now());

-- Quiénes son y cómo trabajan. Dónde está cada uno lo dice su asignación: es lo que se cambia a mano. Los del Portón trabajan 12 h, de día
-- y de noche, hasta que se da el paso a dos sitios; desde ahí se alternan por estadías.
drop function if exists demo.guardas();
create function demo.guardas() returns table (id uuid, post_id uuid, site_id uuid, de_noche boolean, estadia boolean, llega interval)
language sql stable set search_path = '' as $$
  select distinct on (gs.guard_id) gs.guard_id, gs.post_id, gs.site_id, g.de_noche,
         g.estadia and exists (select 1 from demo.pasos p where p.nombre = 'dos-sitios'), g.llega
    from (values
      ('51', false, false, interval '-6 minutes'), ('55', true, false, interval '-5 minutes'),
      ('52', false, false, interval '-4 minutes'), ('56', true, false, interval '-7 minutes'),
      ('54', false, false, interval '-2 minutes'), ('58', true, false, interval '-3 minutes'),
      ('59', false, false, interval '-8 minutes'), ('60', true, false, interval '-6 minutes'),
      ('53', false, true,  interval '-9 minutes'), ('57', true, true, interval '-3 minutes')) g(n, de_noche, estadia, llega)
    join public.guard_sites gs on gs.guard_id = ('de300000-0000-4000-8000-0000000000' || g.n)::uuid and gs.active and gs.post_id is not null
   order by gs.guard_id, gs.site_id
$$;

-- Las estadías: el que está se queda 7 días seguidos y entonces entra el otro. Van en turnos de 24 h, que es el tope de la base.
-- Sigue el patrón que encuentra: el turno siguiente empieza donde termina el último, así que el día y la hora del cambio salen de los
-- turnos que haya. Con 9 días por delante siempre existe el primer turno de quien releva, y la app da sola la fecha del cambio.
create or replace function demo.estadias(p_ahora timestamptz) returns void
language plpgsql set search_path = '' as $$
declare
  puesto record;
  ultimo record;
  turno record;
  quienes uuid[];
  quien uuid;
  desde timestamptz; -- cuándo empezó la estadía de `quien`
  sigue timestamptz;
begin
  for puesto in
    select g.post_id, g.site_id, sp.company_id, array_agg(g.id order by g.id) as guardas
      from demo.guardas() g
      join public.site_posts sp on sp.id = g.post_id and sp.active
      join public.sites s on s.id = g.site_id and s.active
      join public.profiles p on p.id = g.id and p.active
     where g.estadia group by g.post_id, g.site_id, sp.company_id
  loop
    quienes := puesto.guardas;
    ultimo := null; desde := null;
    -- Hacia atrás, mientras sea el mismo guarda sin un hueco de más de 18 h (lo mismo que `private.guard_duty` llama una estadía).
    -- Uno de 24 h cancelado a mano cuenta: ahí queda su hueco.
    for turno in
      select sh.guard_id, sh.starts_at, sh.ends_at from public.shifts sh
       where sh.post_id = puesto.post_id and (not sh.cancelled or sh.ends_at - sh.starts_at = interval '24 hours')
       order by sh.starts_at desc
    loop
      if ultimo is null then ultimo := turno;
      elsif turno.guard_id <> ultimo.guard_id or turno.ends_at < desde - interval '18 hours' then exit;
      end if;
      desde := turno.starts_at;
    end loop;
    if ultimo is null then
      quien := quienes[1];
      sigue := ((p_ahora at time zone 'America/Guatemala')::date - 1 + time '07:00') at time zone 'America/Guatemala';
      desde := sigue;
    else
      quien := ultimo.guard_id;
      sigue := ultimo.ends_at;
    end if;
    while sigue < p_ahora + interval '9 days' loop
      if sigue + interval '24 hours' - desde > interval '7 days' or quien <> all (quienes) then
        quien := coalesce((select x from unnest(quienes) x where x <> quien order by x limit 1), quien);
        desde := sigue;
      end if;
      if sigue + interval '48 hours' > p_ahora -- si el reloj estuvo parado, no se inventa el pasado
         and private.post_hours(puesto.post_id, sigue, sigue + interval '24 hours') @> tstzrange(sigue, sigue + interval '24 hours') then
        insert into public.shifts (id, company_id, site_id, guard_id, post_id, starts_at, ends_at)
        select md5('demo-estadia|' || puesto.post_id || '|' || sigue)::uuid, puesto.company_id, puesto.site_id, quien, puesto.post_id, sigue, sigue + interval '24 hours'
         where not exists (select 1 from public.shift_clash(quien, puesto.post_id, sigue, sigue + interval '24 hours', null)) -- lo que cargó una persona manda
        on conflict (id) do nothing;
      end if;
      sigue := sigue + interval '24 hours';
    end loop;
  end loop;
end $$;

-- La nota del turno que el paso canceló solo porque se creó con demasiada anticipación: se crea otra vez cuando le toca.
create or replace function demo.despues() returns text language sql immutable set search_path = '' as $$ select 'Demo: se crea 12 horas antes de empezar' $$;

-- Lo único que decide si ya se puede dar el paso: que no haya un cambio de turno cerca ni a medias. Una Demo vacía está en calma.
create or replace function demo.en_calma(p_ahora timestamptz) returns boolean
language sql stable set search_path = '' as $$
  with turnos as (
    select sh.guard_id, sh.site_id, sh.post_id, sh.starts_at, sh.ends_at
      from demo.guardas() g
      join public.shifts sh on sh.guard_id = g.id and sh.post_id = g.post_id and not sh.cancelled
      join public.site_posts sp on sp.id = sh.post_id and sp.active
      join public.sites s on s.id = sh.site_id and s.active
      join public.profiles p on p.id = g.id and p.active),
  en_curso as (select * from turnos where starts_at <= p_ahora and ends_at > p_ahora),
  tienen as (
    select h.guard_id, h.post_id, h.stale, h.guard_id in (select g.id from demo.guardas() g) as inventado
      from (select distinct g.site_id from demo.guardas() g) s cross join lateral private.post_holders(s.site_id) h)
  -- Ningún turno empieza ni termina cerca.
  select not exists (select 1 from turnos t where t.starts_at between p_ahora - interval '30 minutes' and p_ahora + interval '30 minutes'
                                               or t.ends_at between p_ahora - interval '30 minutes' and p_ahora + interval '30 minutes')
     -- Quien lleva el turno en curso tiene su puesto, salvo que lo tenga una persona.
     and not exists (select 1 from en_curso t where not exists (select 1 from tienen h
                      where h.post_id = t.post_id and (h.guard_id = t.guard_id or not h.inventado and not h.stale)))
     -- Y ningún inventado se quedó en un puesto sin su turno.
     and not exists (select 1 from tienen h where h.inventado and not exists (select 1 from en_curso t where t.guard_id = h.guard_id and t.post_id = h.post_id))
$$;

-- `p_ahora` solo lo usa la prueba, para recorrer días enteros: quién tiene el puesto y el reporte del teléfono son siempre los de este momento.
create or replace function demo.poner_al_dia(p_ahora timestamptz default now()) returns void
language plpgsql set search_path = '' as $$
declare
  cid constant uuid := 'de300000-0000-4000-8000-000000000001';
  zona constant text := 'America/Guatemala';
  t record;
  tiene record;
  sesion text;
begin
  perform pg_advisory_xact_lock(hashtext('demo-viva')); -- una vuelta a la vez: la del reloj y la de una publicación pueden coincidir

  -- El paso a dos sitios, una sola vez y sin un cambio de turno cerca. Mientras no se pueda, esta misma vuelta atiende la Demo de antes.
  if not exists (select 1 from demo.pasos where nombre = 'dos-sitios') and demo.en_calma(p_ahora) then
    insert into demo.pasos (nombre) values ('dos-sitios');
    perform demo.paso_dos_sitios(p_ahora);
  end if;

  -- Los turnos de 12 h, desde los de ayer. Uno que ya existe no se toca: ni el cancelado ni el que se movió a mano.
  -- Cada uno se crea 12 h antes de empezar, y no con días de anticipación: la base junta los turnos de un guarda separados por menos de
  -- 18 h y los llama una estadía (`private.guard_duty`), así que con el de mañana ya creado el relevo de hoy sale con la fecha de pasado
  -- mañana. Se puede volver a dar más días con el arreglo de turnos que lo corrige.
  -- No se inventa el pasado: tampoco uno cuyo relevo ya llegó, porque nadie lo recibiría y la base diría que ese guarda faltó.
  insert into public.shifts (id, company_id, site_id, guard_id, post_id, starts_at, ends_at)
  select md5('demo-12h|' || g.id || '|' || d.dia)::uuid, cid, g.site_id, g.id, g.post_id, h.empieza at time zone zona, (h.empieza + interval '12 hours') at time zone zona
    from demo.guardas() g
    join public.site_posts sp on sp.id = g.post_id and sp.active
    join public.sites s on s.id = g.site_id and s.active
    join public.profiles p on p.id = g.id and p.active
   cross join lateral (select ((p_ahora at time zone zona)::date + n) as dia from generate_series(-1, 1) n) d
   cross join lateral (select d.dia + case when g.de_noche then time '19:00' else time '07:00' end as empieza) h
   where not g.estadia and h.empieza at time zone zona <= p_ahora + interval '12 hours'
     and private.post_hours(g.post_id, h.empieza at time zone zona, (h.empieza + interval '12 hours') at time zone zona)
         @> tstzrange(h.empieza at time zone zona, (h.empieza + interval '12 hours') at time zone zona) -- el horario del puesto también manda
     and not exists (select 1 from demo.guardas() o where o.post_id = g.post_id and o.id <> g.id and not o.estadia
                        and (h.empieza + interval '12 hours') at time zone zona + o.llega <= p_ahora)
     -- Uno de antes del paso que canceló una persona sigue cancelado.
     and not exists (select 1 from public.shifts x where x.id = md5('demo|' || g.id || '|' || d.dia)::uuid and x.cancelled and x.notes is distinct from demo.despues())
     -- Lo que cargó una persona manda.
     and not exists (select 1 from public.shift_clash(g.id, g.post_id, h.empieza at time zone zona, (h.empieza + interval '12 hours') at time zone zona, null))
  on conflict (id) do nothing;
  perform demo.estadias(p_ahora);

  -- El relevo. Manda quién tiene el puesto ahora, no lo que ya se anotó: a cada puesto le toca el inventado del último turno que ya
  -- llegó. Si lo tiene, nada. Si está vacío o lo tiene el inventado anterior, lo recibe. Si lo tiene una persona, es de ella.
  for t in
    select distinct on (sh.post_id) g.id as guarda, sh.id as turno, sh.starts_at, sh.site_id, sh.post_id,
           -- Dos minutos después de lo último que pasó en el puesto (una persona lo tuvo y lo entregó) o de lo último que hizo él.
           greatest(sh.starts_at + e.llega, (select max(x.created_at) + interval '2 minutes' from public.post_handovers x
                                              where x.post_id = sh.post_id or x.actor_id = g.id)) as llego
      from demo.guardas() g
      join public.shifts sh on sh.guard_id = g.id and sh.post_id = g.post_id and not sh.cancelled
       and sh.ends_at + interval '30 minutes' > p_ahora -- el que sale responde hasta que llega el que entra
      -- En una estadía, quien sigue al día siguiente recibe otra vez el puesto al empezar cada turno. Esa entrega diaria no es de la vida
      -- real: hoy la base busca la llegada por turno, no por estadía, y sin ella abre "El guarda no ha iniciado su turno" desde el segundo
      -- día. SE QUITA con el arreglo de turnos que lo corrige. Es a la hora del turno: antes, la base se lo cuenta al que termina.
      join lateral (select case when g.estadia and exists (select 1 from public.shifts x where x.guard_id = g.id and x.post_id = sh.post_id
                                                              and not x.cancelled and x.ends_at = sh.starts_at)
                                then interval '1 minute' else g.llega end as llega) e on sh.starts_at + e.llega <= p_ahora
      join public.site_posts sp on sp.id = sh.post_id and sp.active
      join public.sites s on s.id = sh.site_id and s.active
      join public.profiles p on p.id = g.id and p.active
     order by sh.post_id, sh.starts_at desc
  loop
    continue when t.llego > p_ahora; -- todavía no entra: en la próxima vuelta
    select h.guard_id as id, h.since, h.stale, exists (select 1 from demo.guardas() g where g.id = h.guard_id) as inventado into tiene
      from private.post_holders(t.site_id) h where h.post_id = t.post_id order by h.since desc limit 1;
    if found then
      continue when tiene.id = t.guarda and tiene.since >= t.starts_at - interval '1 hour'; -- ya lo tiene, desde este turno
      continue when not tiene.inventado and not tiene.stale;
      if tiene.inventado and tiene.id <> t.guarda then
        insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
        values (cid, t.site_id, t.post_id, 'delivery', tiene.id, t.llego - interval '1 minute', t.llego - interval '1 minute');
      end if;
    end if;
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, shift_id, created_at, happened_at)
    values (cid, t.site_id, t.post_id, 'reception', t.guarda, t.turno, t.llego, t.llego);
  end loop;

  -- Supervisor Demo cuenta como activo: nadie lo cuida, y sin esto la app avisa "Supervisor sin actividad" con razón.
  insert into public.supervisor_activity (user_id, company_id, last_seen_at)
  select p.id, cid, now() from public.profiles p where p.id = 'de300000-0000-4000-8000-000000000042' and p.company_id = cid and p.active
  on conflict (user_id) do update set last_seen_at = greatest(supervisor_activity.last_seen_at, excluded.last_seen_at);

  -- El teléfono de quien está de turno reporta desde adentro del sitio; la batería baja con las horas.
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, accuracy_m, inside_site, distance_m, battery_pct, charging)
  select g.id, cid, s.id, now(), now(), s.lat + .00012, s.lng + .0001, 9, true, 17,
         least(97, greatest(20, 97 - (extract(epoch from p_ahora - h.since) / 3600 * 5)::int)), false
    from demo.guardas() g
    join public.sites s on s.id = g.site_id and s.active
    join lateral private.post_holders(s.id) h on h.guard_id = g.id and h.post_id = g.post_id
  on conflict (guard_id) do update
    set site_id = excluded.site_id, happened_at = excluded.happened_at, last_beat_at = excluded.last_beat_at, lat = excluded.lat, lng = excluded.lng,
        accuracy_m = excluded.accuracy_m, inside_site = true, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
        charging = false, no_gps_since = null, outside_since = null;

  -- Las rondas del primer sitio, por puesto y cada tres horas. En staging el reloj de rondas (`private.patrol_tick`) casi siempre está
  -- apagado y recorre todas las empresas: aquí se le pide la ronda a `private.patrol_schedule`, la misma función, solo para los sitios de
  -- Demo. El guarda inventado que tiene el puesto lee sus puntos, uno cada 4 minutos, por donde los manda el teléfono, parado donde el punto
  -- está en el mapa y con foto o QR según el sitio. Si esto estuvo parado, lee de una vez lo atrasado con la hora que le tocaba, y nunca de
  -- hace más de 2 horas: la base las daría por dudosas. La ronda de
  -- una persona es de ella: nadie la lee en su lugar. Si las apagan a mano, quedan apagadas.
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, method)
  select s.id, cid, true, now() - interval '3 hours', 180, 120, true, 'qr' from public.sites s
   where s.id = 'de300000-0000-4000-8000-000000000011' and s.active
  on conflict (site_id) do nothing;
  -- La que venció hace más de 10 minutos y sigue abierta es que no hay reloj que la cierre: se cancela, sin alerta, para que el puesto tenga
  -- otra. Con el reloj prendido no llega aquí: él la cierra a los 5, y si faltó algo abre su alerta, como en cualquier empresa.
  update public.patrol_rounds set status = 'cancelled', closed_at = now()
   where company_id = cid and status = 'pending' and held_at is null and expires_at < now() - interval '10 minutes';
  perform private.patrol_schedule(s.id) from public.sites s where s.company_id = cid and s.active and private.module_on(cid, 'rondas');
  sesion := coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}');
  for t in
    select md5('demo-lee|' || r.id || '|' || pp.id)::uuid as id, pp.id as punto, h.guard_id as guarda, coalesce(pp.en_lat, s.lat) as lat, coalesce(pp.en_lng, s.lng) as lng, c.leido,
           coalesce((select ps.method from public.patrol_settings ps where ps.site_id = r.site_id), 'qr') as como
      from public.patrol_rounds r
      join public.sites s on s.id = r.site_id
      join lateral private.post_holders(r.site_id) h on h.post_id = r.post_id
      join demo.guardas() g on g.id = h.guard_id
      join lateral (select x.id, l.lat as en_lat, l.lng as en_lng, row_number() over (order by x.sort_order, x.created_at, x.id) - 1 as orden
                      from public.patrol_points x cross join lateral private.patrol_point_spot(x) l
                     where x.id in (select private.patrol_round_point_ids(r.id))) pp on true
     cross join lateral (select greatest(r.due_at + interval '3 minutes' + pp.orden * interval '4 minutes', h.since + (pp.orden + 1) * interval '1 minute',
                                         now() - interval '110 minutes' + pp.orden * interval '1 minute') as leido) c
     where r.company_id = cid and r.status = 'pending' and c.leido <= least(now(), r.expires_at)
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = pp.id)
     order by r.id, pp.orden
  loop
    perform set_config('request.jwt.claims', json_build_object('sub', t.guarda, 'role', 'authenticated')::text, true);
    perform private.patrol_record(t.id, t.punto, t.como, null, t.lat, t.lng, t.leido, null, 8, false);
  end loop;
  perform set_config('request.jwt.claims', sesion, true);

  -- Por dónde caminan. Como el teléfono: cada 20 segundos en la ronda y cada 3 minutos el resto del turno, por la misma puerta que usa el
  -- envío (`private.track_store`). El módulo se enciende una sola vez: si lo apagan a mano, queda apagado. Solo la vuelta de esta hora camina.
  insert into public.company_modules (company_id, module, enabled) values (cid, 'ubicacion', true) on conflict (company_id, module) do nothing;
  if p_ahora > now() - interval '5 minutes' and private.module_on(cid, 'ubicacion') then
    for t in
      select g.id as guarda, md5('demo-telefono|' || g.id)::uuid as telefono, h.since, s.id as sitio, sp.id as puesto,
             coalesce(casa.lat, s.lat + .00012) as casa_lat, coalesce(casa.lng, s.lng + .0001) as casa_lng,
             greatest(h.since, now() - interval '10 minutes', (select max(x.happened_at) + interval '1 second' from private.guard_track x where x.guard_id = g.id)) as desde
        from demo.guardas() g
        join public.sites s on s.id = g.site_id and s.active
        join public.site_posts sp on sp.id = g.post_id
        join lateral private.post_holders(s.id) h on h.guard_id = g.id and h.post_id = g.post_id
        left join lateral (select l.lat, l.lng from public.patrol_points x cross join lateral private.patrol_point_spot(x) l
                            where x.post_id = g.post_id and x.active and l.lat is not null order by x.sort_order, x.created_at, x.id limit 1) casa on true
    loop
      insert into private.guard_track_notice (guard_id, version, accepted_at)
      select t.guarda, l.notice_version, now() from private.track_limits() l on conflict do nothing;
      -- El latido que dice qué teléfono lleva el turno: con uno por turno alcanza.
      insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, phone_key)
      select gen_random_uuid(), t.guarda, cid, t.sitio, now(), true, t.telefono
       where not exists (select 1 from public.guard_beats b where b.guard_id = t.guarda and b.site_id = t.sitio and b.happened_at >= t.since);
      perform private.track_store(t.guarda, t.telefono, coalesce((
        with instantes as (
          select to_timestamp(e) as cuando, e % 180 = 0 as latido
            from generate_series((ceil(extract(epoch from t.desde) / 20) * 20)::bigint, extract(epoch from now())::bigint, 20) e),
        pasos as ( -- por dónde pasa y cuándo: los puntos que ya leyó y el que sigue
          select x.scanned_at as hora, l.lat, l.lng from public.patrol_scans x
            join public.patrol_points pp on pp.id = x.point_id cross join lateral private.patrol_point_spot(pp) l
           where x.guard_id = t.guarda and x.scanned_at > now() - interval '30 minutes' and l.lat is not null
          union all
          (select greatest(r.due_at + interval '3 minutes' + pp.orden * interval '4 minutes', now()), pp.lat, pp.lng
             from public.patrol_rounds r
             join lateral (select x.id, l.lat, l.lng, row_number() over (order by x.sort_order, x.created_at, x.id) - 1 as orden
                             from public.patrol_points x cross join lateral private.patrol_point_spot(x) l
                            where x.id in (select private.patrol_round_point_ids(r.id))) pp on pp.lat is not null
            where r.post_id = t.puesto and r.status = 'pending' and r.due_at <= now()
              and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = pp.id)
            order by r.due_at desc, pp.orden limit 1)),
        tramos as (
          select i.cuando, i.latido, a.hora is null and b.hora is null as en_casa,
                 coalesce(a.lat, t.casa_lat) as lat, coalesce(a.lng, t.casa_lng) as lng,
                 coalesce(b.lat, t.casa_lat) - coalesce(a.lat, t.casa_lat) as dlat, coalesce(b.lng, t.casa_lng) - coalesce(a.lng, t.casa_lng) as dlng,
                 least(1, greatest(0, extract(epoch from i.cuando - coalesce(a.hora, b.hora - interval '3 minutes'))
                   / greatest(1, extract(epoch from coalesce(b.hora, a.hora + interval '3 minutes') - coalesce(a.hora, b.hora - interval '3 minutes'))))) as f,
                 ('x' || left(md5(t.guarda || i.cuando::text), 6))::bit(24)::int as azar
            from instantes i
            left join lateral (select * from pasos p where p.hora <= i.cuando and (p.hora > i.cuando - interval '3 minutes' or exists (select 1 from pasos q where q.hora > i.cuando))
                                order by p.hora desc limit 1) a on true
            left join lateral (select * from pasos p where p.hora > i.cuando and p.hora < i.cuando + interval '10 minutes' order by p.hora limit 1) b on true)
        select jsonb_agg(jsonb_build_object('id', md5('demo-paso|' || t.guarda || '|' || c.cuando)::uuid, 'at', c.cuando, 'age_s', extract(epoch from now() - c.cuando), 'good_at', now(),
                 -- Dobla un poco entre punto y punto, y el GPS baila un par de metros.
                 'lat', c.lat + c.dlat * c.f + sin(pi() * c.f) * c.dlng * .15 + (c.azar % 7 - 3) * .000004,
                 'lng', c.lng + c.dlng * c.f - sin(pi() * c.f) * c.dlat * .15 + (c.azar % 5 - 2) * .000004,
                 'acc', case when c.azar % 41 = 0 then 55 else 6 + c.azar % 9 end, 'mocked', false,
                 'net', case when c.azar % 37 = 0 then 'sin' else 'con' end, 'bars', 2 + c.azar % 3, 'carrier', 'Compañía Demo'))
          from tramos c where c.latido or not c.en_casa), '[]'::jsonb), now());
    end loop;
  end if;
  -- El reloj que borra lo viejo está apagado aquí, y esto es inventado: con un mes alcanza para saber dónde falla la señal.
  delete from private.guard_track where company_id = cid and happened_at < now() - interval '32 days';

  -- Tres incidentes al día en la bitácora, a nombre de quien tenía el turno a esa hora.
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, created_at, client_visible)
  select md5('demo-incidente|' || i.puesto || '|' || d.dia)::uuid, cid, sh.site_id, sh.post_id, sh.guard_id, 'incidente', i.texto, c.hora, c.hora, true
    from (values
      ('21', time '14:10', 'Visita sin documento, no se le dio paso'),
      ('22', time '11:35', 'Portón de una casa abierto, se avisó al dueño'),
      ('25', time '13:20', 'Lámpara apagada en la calle alta')) i(puesto, hora, texto)
   cross join lateral (select ((p_ahora at time zone zona)::date - n) as dia from generate_series(0, 1) n) d
   cross join lateral (select (d.dia + i.hora) at time zone zona as hora) c
    join public.shifts sh on sh.post_id = ('de300000-0000-4000-8000-0000000000' || i.puesto)::uuid and not sh.cancelled
     and sh.starts_at <= c.hora and sh.ends_at > c.hora
    join demo.guardas() g on g.id = sh.guard_id
    join public.sites s on s.id = sh.site_id and s.active
   where c.hora <= p_ahora
  on conflict do nothing;
end $$;

-- De la Demo que haya (recién creada, o la de los ocho guardas y tres sitios) a la de dos sitios. Cuándo se da lo decide
-- `demo.en_calma`; quien está de turno sigue con su mismo turno. Cada renglón toca solo lo que sigue como lo creó la Demo. `p_ahora`, solo para la prueba.
create or replace function demo.paso_dos_sitios(p_ahora timestamptz default now()) returns void
language plpgsql set search_path = '' as $$
declare
  cid constant uuid := 'de300000-0000-4000-8000-000000000001';
  id0 constant text := 'de300000-0000-4000-8000-0000000000';
  nueva constant boolean := not exists (select 1 from public.profiles where id = (id0 || '51')::uuid);
  muda boolean; -- el tercer sitio sigue como nació y nadie de verdad está ahí: sus dos guardas pasan al primero
begin
  create temp table inventados on commit drop as
  select (id0 || t.n)::uuid as id, t.n, t.antes, t.nombre, (id0 || t.puesto)::uuid as post_id, (id0 || t.sitio)::uuid as site_id
    from (values
      ('51', 'Ana López',     'Iván',    '21', '11'), ('55', 'Marta Gómez',   'Byron',   '21', '11'),
      ('52', 'Luis Pérez',    'Sofía',   '22', '11'), ('56', 'Hugo Castillo', 'Karla',   '22', '11'),
      ('54', 'Carlos Ruiz',   'Marvin',  '25', '11'), ('58', 'Walter Díaz',   'Rudy',    '25', '11'),
      ('59', null,            'Delmy',   '26', '11'), ('60', null,            'Aníbal',  '26', '11'),
      ('53', 'Rosa Morales',  'Abel',    '23', '12'), ('57', 'Elena Ramos',   'Rolando', '23', '12')) t(n, antes, nombre, puesto, sitio);

  muda := exists (select 1 from public.sites where id = (id0 || '13')::uuid and name = 'Oficinas Demo' and active)
    and not exists (select 1 from private.post_holders((id0 || '13')::uuid) h where h.guard_id not in (select id from inventados))
    and (nueva or 2 = (select count(*) from public.guard_sites where guard_id in ((id0 || '54')::uuid, (id0 || '58')::uuid) and post_id = (id0 || '24')::uuid));
  if not muda then
    update inventados set post_id = (id0 || '24')::uuid, site_id = (id0 || '13')::uuid where n in ('54', '58');
  end if;

  -- Los puestos.
  update public.site_posts p set name = t.nuevo
    from (values ('21', 'Garita principal', 'Garita'), ('22', 'Recorrido', 'Fase 1')) t(n, antes, nuevo)
   where p.id = (id0 || t.n)::uuid and p.name = t.antes;
  insert into public.site_posts (id, company_id, site_id, name, cover_from, cover_to, shift_hours, sort_order)
  select (id0 || t.n)::uuid, cid, (id0 || '11')::uuid, t.nombre, '07:00', '07:00', 12, t.orden
    from (values ('25', 'Fase 2', 2), ('26', 'Fase 3', 3)) t(n, nombre, orden)
   where t.n = '26' or muda
  on conflict (id) do nothing;
  if nueva then -- nace de 7 a 19: pasa a día y noche
    update public.site_posts set cover_to = '07:00' where company_id = cid and cover_from = '07:00' and cover_to = '19:00';
  end if;
  update public.site_posts set shift_hours = 24 where id = (id0 || '23')::uuid and shift_hours = 12 and cover_from = cover_to;
  update public.site_emergency_numbers set active = true
   where company_id = cid and site_id = (id0 || '12')::uuid and kind = 'fire' and phone = '122' and not active;
  update public.patrol_points p set active = false
    from (values ('31', 'Entrada'), ('32', 'Parqueo'), ('33', 'Muro del fondo'), ('34', 'Área verde')) t(n, nombre)
   where p.id = (id0 || t.n)::uuid and p.name = t.nombre and p.post_id is null;

  -- Los guardas.
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, recovery_token, email_change_token_new, email_change, banned_until)
  select '00000000-0000-0000-0000-000000000000', i.id, 'authenticated', 'authenticated', 'inventado-' || i.n || '@demo.guardas.invalid', '',
         '{}', '{}', now(), now(), '', '', '', '', '2999-01-01'
    from inventados i on conflict (id) do nothing;
  update public.profiles p set full_name = i.nombre from inventados i where p.id = i.id and p.full_name = i.antes;
  with nuevos as (
    insert into public.profiles (id, company_id, role, full_name, username)
    select i.id, cid, 'guard', i.nombre, 'inventado' || i.n from inventados i on conflict (id) do nothing returning id)
  insert into public.guard_sites (guard_id, site_id, company_id, post_id)
  select i.id, i.site_id, cid, i.post_id from inventados i join nuevos using (id);

  -- El tercer sitio: sus turnos sin terminar se mudan con el mismo id, y quien lo tiene lo entrega y recibe enseguida su puesto nuevo. Las
  -- dos cosas van aquí: si lo recibiera la vuelta siguiente del reloj, en ese hueco la base vería la Fase 2 sin guarda y lo avisaría. Se
  -- apaga al final, cuando ya no hay nadie.
  if muda then
    create temp table mudados on commit drop as select h.guard_id, h.post_id from private.post_holders((id0 || '13')::uuid) h;
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
    select cid, (id0 || '13')::uuid, m.post_id, 'delivery', m.guard_id, p_ahora - interval '1 second', p_ahora - interval '1 second' from mudados m;
    update public.guard_sites g set site_id = i.site_id, post_id = i.post_id
      from inventados i where g.guard_id = i.id and i.n in ('54', '58') and g.post_id = (id0 || '24')::uuid;
    update public.shifts sh set site_id = i.site_id, post_id = i.post_id
      from inventados i where sh.guard_id = i.id and i.n in ('54', '58') and sh.post_id = (id0 || '24')::uuid and sh.ends_at > p_ahora;
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, shift_id, created_at, happened_at)
    select cid, i.site_id, i.post_id, 'reception', i.id, t.id, p_ahora, p_ahora
      from mudados m join inventados i on i.id = m.guard_id and i.n in ('54', '58')
      -- Su turno: el que está en curso, o el que empieza ya si llegó unos minutos antes.
      left join lateral (select sh.id from public.shifts sh where sh.guard_id = i.id and sh.post_id = i.post_id and not sh.cancelled
                            and sh.ends_at > p_ahora and sh.starts_at < p_ahora + interval '1 hour' order by sh.starts_at limit 1) t on true;
    update public.sites set active = false where id = (id0 || '13')::uuid;
  end if;

  -- Los de 12 h creados con más anticipación de la que hoy se usa, si siguen a su hora.
  update public.shifts sh set cancelled = true, notes = demo.despues()
    from inventados i
   where sh.guard_id = i.id and i.site_id <> (id0 || '12')::uuid and not sh.cancelled and sh.starts_at > p_ahora + interval '12 hours'
     and sh.ends_at - sh.starts_at = interval '12 hours' and (sh.starts_at at time zone 'America/Guatemala')::time in ('07:00', '19:00')
     and sh.id = md5('demo|' || sh.guard_id || '|' || (sh.starts_at at time zone 'America/Guatemala')::date)::uuid;

  -- El segundo sitio: el turno en curso termina a su hora; los de 12 h que no habían empezado los reemplazan los de 24.
  update public.shifts set cancelled = true
   where post_id = (id0 || '23')::uuid and not cancelled and starts_at > p_ahora and ends_at - starts_at = interval '12 hours'
     and (guard_id, (starts_at at time zone 'America/Guatemala')::time) in (((id0 || '53')::uuid, '07:00'), ((id0 || '57')::uuid, '19:00'));
end $$;
revoke all on all functions in schema demo from public;

do $$
begin
  if not exists (select 1 from public.companies where id = 'de300000-0000-4000-8000-000000000001') then
    raise exception 'La empresa Demo no existe: primero va demo.sql';
  end if;
  perform demo.poner_al_dia();
  if not exists (select 1 from cron.job where jobname = 'demo-viva') then
    perform cron.schedule('demo-viva', '*/3 * * * *', 'select demo.poner_al_dia()');
  end if;
  raise notice 'Demo, paso a dos sitios: %', case when exists (select 1 from demo.pasos where nombre = 'dos-sitios') then 'dado'
    else 'PENDIENTE. Hay un cambio de turno cerca o un puesto cambiado a mano: lo da el reloj demo-viva cuando termine' end;
end $$;
