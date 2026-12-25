-- SOLO STAGING (nunca va en supabase/migrations, no se aplica a la base real). Corre después de supabase/staging/demo.sql.
-- Que la empresa Demo se vea trabajando: ocho guardas inventados, turnos de 7 a 7 de día y de noche, y sus reportes y rondas.
-- Nada vence: el reloj `demo-viva` (cada 3 min, como el latido del teléfono) hace lo que ya debería haber pasado a esta hora.
--   Residencial Demo: dos guardas a tiempo y rondas leídas (en orden).
--   Bodegas Demo: un guarda a tiempo; le falta el teléfono de los bomberos (amarillo).
--   Oficinas Demo: su guarda llega 18 min tarde en cada turno (naranja).
-- Ninguno en rojo a propósito: "rojo" es actuar ya, y nadie va a actuar en una empresa de ejemplo.
-- Los ocho no pueden entrar a la app: no tienen clave y su cuenta está cerrada.
-- Lo cambiado a mano manda: un puesto que tiene otra persona no se toca, un turno cancelado o cambiado queda así, y un sitio o
-- puesto apagado se deja en paz. Lo que se prepara una sola vez (los guardas, el horario de 24 h y el número que falta) no se repite.
-- Vive en su propio esquema: la API no lo ve y comparar-esquemas no lo mira. Prueba: supabase/tests/demo_viva.sql.
create schema if not exists demo;
revoke all on schema demo from public;

create or replace function demo.guardas() returns table (id uuid, nombre text, post_id uuid, site_id uuid, de_noche boolean, llega interval)
language sql immutable set search_path = '' as $$
  select ('de300000-0000-4000-8000-0000000000' || g.n)::uuid, g.nombre, ('de300000-0000-4000-8000-0000000000' || g.puesto)::uuid,
         ('de300000-0000-4000-8000-0000000000' || g.sitio)::uuid, g.de_noche, g.llega
    from (values
      ('51', 'Ana López',      '21', '11', false, interval '-6 minutes'),
      ('52', 'Luis Pérez',     '22', '11', false, interval '-4 minutes'),
      ('53', 'Rosa Morales',   '23', '12', false, interval '-9 minutes'),
      ('54', 'Carlos Ruiz',    '24', '13', false, interval '18 minutes'),
      ('55', 'Marta Gómez',    '21', '11', true,  interval '-5 minutes'),
      ('56', 'Hugo Castillo',  '22', '11', true,  interval '-7 minutes'),
      ('57', 'Elena Ramos',    '23', '12', true,  interval '-3 minutes'),
      ('58', 'Walter Díaz',    '24', '13', true,  interval '18 minutes')) g(n, nombre, puesto, sitio, de_noche, llega)
$$;

-- `p_ahora` solo lo usa la prueba, para recorrer días enteros: quién tiene el puesto y el reporte del teléfono son siempre los de este momento.
create or replace function demo.poner_al_dia(p_ahora timestamptz default now()) returns void
language plpgsql set search_path = '' as $$
declare
  cid constant uuid := 'de300000-0000-4000-8000-000000000001';
  zona constant text := 'America/Guatemala';
  t record;
  tiene record;
begin
  -- Los turnos de ayer a pasado mañana. Uno que ya existe no se toca: ni el cancelado ni el que se movió a mano.
  insert into public.shifts (id, company_id, site_id, guard_id, post_id, starts_at, ends_at)
  select md5('demo|' || g.id || '|' || d.dia)::uuid, cid, g.site_id, g.id, g.post_id, h.empieza at time zone zona, (h.empieza + interval '12 hours') at time zone zona
    from demo.guardas() g
    join public.site_posts sp on sp.id = g.post_id and sp.active
    join public.sites s on s.id = g.site_id and s.active
    join public.profiles p on p.id = g.id and p.active
   cross join lateral (select ((p_ahora at time zone zona)::date + n) as dia from generate_series(-1, 2) n) d
   cross join lateral (select d.dia + case when g.de_noche then time '19:00' else time '07:00' end as empieza) h
  on conflict do nothing;

  -- El relevo: a su hora, el que entra recibe el puesto y el que estaba lo entrega.
  for t in
    select g.id as guarda, sh.id as turno, sh.site_id, sh.post_id,
           -- Si una persona tuvo el puesto y ya lo entregó, entra después de ella.
           greatest(sh.starts_at + g.llega, (select max(x.created_at) + interval '2 minutes' from public.post_handovers x where x.post_id = sh.post_id)) as llego
      from demo.guardas() g
      join public.shifts sh on sh.guard_id = g.id and sh.post_id = g.post_id and not sh.cancelled
       and sh.starts_at + g.llega <= p_ahora and sh.ends_at - interval '10 minutes' > p_ahora
      join public.site_posts sp on sp.id = sh.post_id and sp.active
      join public.sites s on s.id = sh.site_id and s.active
      join public.profiles p on p.id = g.id and p.active
     where not exists (select 1 from public.post_handovers r where r.id = md5('demo-recibe|' || sh.id)::uuid)
     order by llego
  loop
    select h.guard_id as id, h.stale, exists (select 1 from demo.guardas() g where g.id = h.guard_id) as inventado into tiene
      from private.post_holders(t.site_id) h where h.post_id = t.post_id order by h.since desc limit 1;
    if found and tiene.id <> t.guarda then
      continue when not tiene.inventado and not tiene.stale; -- lo tiene una persona: es suyo hasta que lo entregue
      if tiene.inventado then
        insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
        values (cid, t.site_id, t.post_id, 'delivery', tiene.id, t.llego - interval '1 minute', t.llego - interval '1 minute');
      end if;
    end if;
    insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, shift_id, created_at, happened_at)
    values (md5('demo-recibe|' || t.turno)::uuid, cid, t.site_id, t.post_id, 'reception', t.guarda, t.turno, t.llego, t.llego);
  end loop;

  -- El teléfono de quien está de turno reporta desde adentro del sitio; la batería baja con las horas.
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, accuracy_m, inside_site, distance_m, battery_pct, charging)
  select g.id, cid, s.id, now(), now(), s.lat + .00012, s.lng + .0001, 9, true, 17,
         greatest(20, 97 - (extract(epoch from now() - h.since) / 3600 * 5)::int), false
    from demo.guardas() g
    join public.sites s on s.id = g.site_id and s.active
    join lateral private.post_holders(s.id) h on h.guard_id = g.id and h.post_id = g.post_id
  on conflict (guard_id) do update
    set site_id = excluded.site_id, happened_at = excluded.happened_at, last_beat_at = excluded.last_beat_at, lat = excluded.lat, lng = excluded.lng,
        accuracy_m = excluded.accuracy_m, inside_site = true, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
        charging = false, no_gps_since = null, outside_since = null;

  -- La ronda de quien tiene Recorrido: a la hora de haber entrado y cada tres horas, un punto cada 4 minutos.
  insert into public.patrol_scans (id, company_id, site_id, point_id, guard_id, scanned_at, lat, lng, distance_m, created_at)
  select md5('demo-ronda|' || h.guard_id || '|' || h.since || '|' || v.n || '|' || pp.id)::uuid, cid, pp.site_id, pp.id, h.guard_id, c.leido, pp.lat, pp.lng, 3, c.leido
    from demo.guardas() g
    join lateral private.post_holders(g.site_id) h on h.guard_id = g.id and h.post_id = g.post_id
    join public.patrol_points pp on pp.site_id = g.site_id and pp.active and pp.lat is not null
   cross join generate_series(0, 3) v(n)
   cross join lateral (select h.since + interval '1 hour' + v.n * interval '3 hours' + pp.sort_order * interval '4 minutes' as leido) c
   where g.post_id = 'de300000-0000-4000-8000-000000000022' and c.leido <= p_ahora
  on conflict do nothing;
end $$;
revoke all on all functions in schema demo from public;

do $$
declare
  cid constant uuid := 'de300000-0000-4000-8000-000000000001';
begin
  if not exists (select 1 from public.companies where id = cid) then raise exception 'La empresa Demo no existe: primero va demo.sql'; end if;
  if not exists (select 1 from public.profiles p join demo.guardas() g on g.id = p.id) then
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change, banned_until)
    select '00000000-0000-0000-0000-000000000000', g.id, 'authenticated', 'authenticated', 'inventado-' || right(g.id::text, 2) || '@demo.guardas.invalid', '',
           '{}', '{}', now(), now(), '', '', '', '', '2999-01-01'
      from demo.guardas() g on conflict (id) do nothing;
    insert into public.profiles (id, company_id, role, full_name, username)
    select g.id, cid, 'guard', g.nombre, 'inventado' || right(g.id::text, 2) from demo.guardas() g;
    insert into public.guard_sites (guard_id, site_id, company_id, post_id)
    select g.id, g.site_id, cid, g.post_id from demo.guardas() g
      join public.site_posts sp on sp.id = g.post_id and sp.site_id = g.site_id;
    -- El horario con que nació la Demo, de 7 a 19, pasa a día y noche; si ya se cambió a mano, se queda.
    update public.site_posts set cover_to = '07:00'
     where company_id = cid and id in (select post_id from demo.guardas()) and cover_from = '07:00' and cover_to = '19:00';
    update public.site_emergency_numbers set active = false
     where company_id = cid and site_id = 'de300000-0000-4000-8000-000000000012' and kind = 'fire' and phone = '122';
  end if;
  perform demo.poner_al_dia();
  if not exists (select 1 from cron.job where jobname = 'demo-viva') then
    perform cron.schedule('demo-viva', '*/3 * * * *', 'select demo.poner_al_dia()');
  end if;
end $$;
