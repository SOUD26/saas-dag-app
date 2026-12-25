-- Recorridos editados desde el mapa de la vista 3D: agregar, mover, ordenar y quitar puntos con su lugar, todo en un solo envío.
-- Diseño: docs/disenos/vista-editar-recorridos.md
-- El lugar puesto con el dedo (map_lat, map_lng) y el que confirmó un teléfono parado en el punto (lat, lng) se guardan aparte: un dedo se
-- equivoca por varios metros, y exigir 30 m contra él acusaría a quien sí llegó.

-- Con gente adentro: las columnas van vacías y son instantáneas, pero hay que tomar las dos tablas. Se espera 2 segundos por la primera, y la
-- segunda se toma solo si está libre: esperarla con la primera en la mano cruzaría los candados con una lectura de ronda. Si no se puede, se
-- sueltan, se dejan 3 segundos para que entre lo que estaba esperando y se vuelve a intentar, hasta 10 veces.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.patrol_points in access exclusive mode;
      lock table public.patrol_rounds in access exclusive mode nowait;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de puntos o la de rondas está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de puntos o la de rondas siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

alter table public.patrol_points
  add column if not exists map_lat double precision,
  add column if not exists map_lng double precision,
  add column if not exists map_at timestamptz;
alter table public.patrol_points drop constraint if exists patrol_points_map_place;
alter table public.patrol_points add constraint patrol_points_map_place check (
  (map_lat is null) = (map_lng is null) and (map_lat is null) = (map_at is null)
  and map_lat between -90 and 90 and map_lng between -180 and 180);
comment on column public.patrol_points.map_lat is 'Dónde lo pusieron en el mapa, sin confirmar. Dónde está el punto lo contesta private.patrol_point_spot.';
alter table public.patrol_rounds add column if not exists point_spots jsonb;
comment on column public.patrol_rounds.point_spots is 'Dónde estaba cada punto al cerrarse: su id y [lat, lng]. Nulo: sigue abierta, o se cerró antes de que existiera esta columna.';

-- Dueña de "dónde está un punto y si ya lo confirmó un teléfono".
create or replace function private.patrol_point_spot(p public.patrol_points)
returns table (lat double precision, lng double precision, confirmed boolean)
language sql immutable security definer set search_path = '' as $$
  select coalesce(p.lat, p.map_lat), coalesce(p.lng, p.map_lng), p.lat is not null
$$;

-- Dueña de "dónde estaba ese punto en esa ronda". Cerrada: donde quedó anotado. Abierta, o cerrada antes de que se anotara: donde está hoy;
-- [moved] dice que desde que se cerró lo cambiaron de lugar, y que el de hoy puede no ser el de entonces.
create or replace function private.patrol_round_point_spot(p_round uuid, p_point uuid)
returns table (lat double precision, lng double precision, moved boolean)
language sql stable security definer set search_path = '' as $$
  select case when r.point_spots is null then s.lat else (r.point_spots -> p.id::text ->> 0)::double precision end,
         case when r.point_spots is null then s.lng else (r.point_spots -> p.id::text ->> 1)::double precision end,
         r.point_spots is null and r.status <> 'pending' and coalesce(greatest(p.map_at, p.located_at) > r.closed_at, false)
    from public.patrol_rounds r
    join public.patrol_points p on p.id = p_point
   cross join lateral private.patrol_point_spot(p) s
   where r.id = p_round
$$;

-- Dueña de "hasta qué distancia del sitio puede quedar un punto". Nulo: puede quedar ahí. Si no, a cuántos metros está del sitio.
create or replace function private.patrol_check_place(p_site uuid, p_lat double precision, p_lng double precision) returns integer
language plpgsql stable security definer set search_path = '' as $$
declare
  v_far real;
  v_max integer;
begin
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'ubicación inválida' using errcode = '22023';
  end if;
  select private.photo_distance(s.lat, s.lng, p_lat, p_lng), greatest(coalesce(s.radius_m, 100) * 5, 2000) into v_far, v_max
    from public.sites s where s.id = p_site;
  return case when v_far > v_max then round(v_far)::integer end;
end $$;

-- Dueña de "¿los puntos de este sitio siguen como los leí?". Cambia con cualquier dato que alguien pueda editar, también en los quitados.
create or replace function private.patrol_points_mark(p_site uuid) returns text
language sql stable security definer set search_path = '' as $$
  select md5(coalesce(string_agg(jsonb_build_array(p.id, p.code, p.name, p.instructions, p.post_id, p.sort_order, p.active,
                                                   p.map_lat, p.map_lng, p.lat, p.lng, p.radius_m)::text, '|' order by p.id), ''))
    from public.patrol_points p where p.site_id = p_site
$$;
revoke all on function private.patrol_point_spot(public.patrol_points), private.patrol_round_point_spot(uuid, uuid),
  private.patrol_check_place(uuid, double precision, double precision), private.patrol_points_mark(uuid) from public, anon, authenticated;

create or replace function private.trg_patrol_round_points() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.point_ids := array(select private.patrol_round_point_ids(new.id));
  new.point_spots := (select coalesce(jsonb_object_agg(p.id, jsonb_build_array(s.lat, s.lng)), '{}')
                        from public.patrol_points p cross join lateral private.patrol_point_spot(p) s where p.id = any (new.point_ids));
  return new;
end $$;

-- barrera: quita líneas de public.patrol_point_locate: la cuenta de la distancia al sitio pasa a private.patrol_check_place
create or replace function public.patrol_point_locate(p_point uuid, p_lat double precision, p_lng double precision,
                                                      p_accuracy_m real default null, p_radius_m integer default null)
returns public.patrol_points
language plpgsql volatile security definer set search_path = '' as $$
declare
  pp public.patrol_points%rowtype;
  v_far integer;
begin
  perform private.module_require('rondas');
  select * into pp from public.patrol_points where id = p_point;
  if not found or not private.photo_manages_site(pp.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_far := private.patrol_check_place(pp.site_id, p_lat, p_lng);
  if coalesce(p_accuracy_m, 0) > 50 then
    raise exception 'El GPS está impreciso (% m). Salga a un lugar abierto y vuelva a intentar.', round(p_accuracy_m)::int
      using errcode = '22023';
  end if;
  if p_radius_m is not null and p_radius_m not between 10 and 500 then
    raise exception 'el radio del punto va de 10 a 500 m' using errcode = '22023';
  end if;
  if v_far is not null then
    raise exception 'Ese lugar queda a % m del sitio. Márquelo parado en el punto.', v_far using errcode = '22023';
  end if;
  update public.patrol_points
     set lat = p_lat, lng = p_lng, located_accuracy_m = p_accuracy_m, located_at = now(),
         located_by = (select auth.uid()), radius_m = coalesce(p_radius_m, radius_m)
   where id = p_point
  returning * into pp;
  insert into public.audit_log (company_id, actor, action, detail)
  values (pp.company_id, (select auth.uid()), 'patrol_point_located',
          pp.site_id::text || ' · ' || pp.name || ' · radio ' || pp.radius_m || ' m');
  return pp;
end $$;

-- barrera: quita líneas de private.patrol_record: el lugar del punto y si está confirmado los contesta private.patrol_point_spot
create or replace function private.patrol_record(p_id uuid, p_point uuid, p_method text, p_photo text, p_lat double precision, p_lng double precision, p_happened_at timestamp with time zone, p_device_id uuid, p_accuracy_m real, p_is_mocked boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_try uuid;
  v_at timestamptz := private.device_time(p_happened_at);
  v_stale boolean := private.device_time_stale(p_happened_at);
  v_dist real;
  v_pdist real;
  v_spot record;
  v_ref real;
  v_limit int;
  v_outside boolean := false;
  v_reject boolean := false;
  v_validate boolean;
  v_weak boolean := coalesce(p_accuracy_m, 0) > 100;
  v_mocked boolean := coalesce(p_is_mocked, false);
  v_n int;
  v_scanned int := 0;
  v_missing int := 0;
  v_done boolean := false;
  v_review boolean := false;
  v_hm text;
  v_other text;
  v_last_kind text;
  v_last_post uuid;
  v_list text;
  v_cnt int;
  v_key uuid;
  v_text text;
begin
  select * into pp from public.patrol_points where id = p_point;
  select * into v_site from public.sites where id = pp.site_id;
  select * into s from public.patrol_settings where site_id = pp.site_id;
  v_validate := coalesce(s.gps_mode, 'validate') = 'validate';
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  -- R9: confirmado con GPS se mide al punto, con su radio. Puesto con el dedo en el mapa, a lo más cercano entre ese lugar y el centro del
  -- sitio, con el radio del sitio: nunca más estricto que sin lugar. Sin ninguno, al centro (lo de siempre).
  -- v_pdist queda solo si se midió contra el lugar del punto: es lo que se anota y lo que dice la alerta.
  select * into v_spot from private.patrol_point_spot(pp);
  v_pdist := private.photo_distance(v_spot.lat, v_spot.lng, p_lat, p_lng);
  if not v_spot.confirmed and v_dist <= v_pdist then v_pdist := null; end if;
  v_ref := coalesce(v_pdist, v_dist);
  v_limit := case when v_spot.confirmed and v_pdist is not null then pp.radius_m else v_site.radius_m end;
  -- Se descuenta la precisión del GPS (hasta 50 m): solo cuenta como "fuera" lo que de verdad está fuera.
  v_outside := v_ref is not null and v_ref - least(coalesce(p_accuracy_m, 0), 50) > v_limit;
  v_reject := v_outside and v_validate;
  v_hm := private.hora(v_site.company_id, v_at);

  -- Hora vieja (más de 2 h) o ubicación falsa: se guarda, pero no cuenta para ninguna ronda.
  if not v_stale and not v_mocked then
    select * into r from public.patrol_rounds
     where site_id = pp.site_id and status in ('pending', 'missed')
       and due_at <= v_at and v_at <= expires_at + interval '5 minutes'
       and (not zoned or post_id is not distinct from pp.post_id)
     order by due_at desc limit 1 for update;
    -- Zona ajena: no cuenta. Vale si tiene el puesto ahora, lo cubre, o lo tenía cuando escaneó (cola sin señal).
    if r.id is not null and r.zoned and r.post_id is not null
       and not exists (select 1 from private.patrol_people(pp.site_id, r.post_id) x where x.person_id = v_uid) then
      select h.kind, h.post_id into v_last_kind, v_last_post from public.post_handovers h
       where h.site_id = pp.site_id and h.actor_id = v_uid and h.kind in ('reception', 'delivery')
         and h.created_at <= v_at + interval '5 minutes'
       order by h.created_at desc, h.id desc limit 1;
      if v_last_kind is distinct from 'reception' or v_last_post is distinct from r.post_id then
        select name into v_other from public.site_posts where id = r.post_id;
        r := null;
      end if;
    end if;
  end if;
  v_try := r.id;
  -- Con "Validar GPS", fuera del punto no cuenta (queda anotado contra la ronda que intentó).
  if v_reject then r := null; end if;

  insert into public.patrol_scans (id, company_id, site_id, round_id, attempt_round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, point_distance_m, outside, offline, device_id, accuracy_m,
                                   is_mocked, time_review, method, photo_path)
  values (p_id, pp.company_id, pp.site_id, r.id, v_try, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_pdist, v_outside,
          private.is_offline(p_happened_at), p_device_id, p_accuracy_m, p_is_mocked, v_stale, p_method, p_photo)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;

  if v_mocked then
    perform private.alert_open(
      p_kind => 'ronda_ubicacion_falsa', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'red', p_title => 'Ronda escaneada con ubicación falsa',
      p_detail => pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · no cuenta para la ronda');
  elsif v_stale then
    perform private.alert_open(
      p_kind => 'ronda_hora_por_revisar', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'orange', p_title => 'Escaneo de ronda con hora por revisar',
      p_detail => pp.name || ' · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise');
  elsif v_outside and v_validate then
    -- H3: UNA alerta por ronda (o por escaneo si no hubo ronda), con todos los puntos fuera.
    select count(*), string_agg(p.name || ' (' || round(coalesce(x.point_distance_m, x.distance_m))::int || ' m)', ', '
                                order by x.scanned_at)
      into v_cnt, v_list
      from public.patrol_scans x join public.patrol_points p on p.id = x.point_id
     where x.outside and x.round_id is null and ((v_try is not null and x.attempt_round_id = v_try) or x.id = p_id);
    v_key := case when v_try is null then p_id else md5(v_try::text || '|outside')::uuid end;
    v_text := case when v_cnt = 1 then '1 punto' else v_cnt || ' puntos' end || ' fuera del lugar: ' || v_list ||
            ' · límite ' || v_limit || ' m' || case when v_pdist is null then ' del sitio' when v_spot.confirmed then ' del punto' else ' de donde se puso en el mapa' end ||
            ' · no cuentan para la ronda · último ' || v_hm;
    perform private.alert_open(
      p_kind => 'ronda_fuera_del_sitio', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => v_key,
      p_severity => 'orange', p_title => 'Ronda escaneada fuera del sitio',
      p_detail => v_text);
    if not found then  -- la de esta ronda ya existe: su detalle dice todos los puntos que quedaron fuera
      update public.alerts set detail = v_text
       where source = 'round' and source_id = v_key
         and resolved_at is null and reviewed_at is null;
    end if;
  elsif v_validate and v_ref is null then
    perform private.alert_open(
      p_kind => 'ronda_sin_ubicacion', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'yellow', p_title => 'Escaneo de ronda sin ubicación',
      p_detail => pp.name || ' · el teléfono no dio ubicación · ' || v_hm || ' · cuenta, pero queda por revisar');
  elsif v_validate and v_weak then
    perform private.alert_open(
      p_kind => 'ronda_ubicacion_imprecisa', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'yellow', p_title => 'Escaneo de ronda con ubicación imprecisa',
      p_detail => pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm);
  end if;

  if r.id is not null then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_missing from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_missing = 0 then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now()),
               points_total = (select count(*) from private.patrol_round_point_ids(r.id))
         where id = r.id;
      else
        -- La ronda ya estaba vencida: NO se cierra sola con la hora del teléfono.
        -- La alerta sigue abierta y queda anotada para que un supervisor o administrador decida.
        v_review := true;
        update public.alerts
           set detail = case when detail like '%por revisar%' then detail
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || private.hora(alerts.company_id, now()) || ': por revisar' end
         where (id = r.alert_id or (source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid)))
           and resolved_at is null;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside, 'rejected', v_reject,
                            'distance_m', round(v_ref)::int, 'limit_m', v_limit,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing,
                            'done', v_done, 'review', v_review or v_stale, 'mocked', v_mocked,
                            'other_zone', v_other);
end $$;

create or replace function private.patrol_tick()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  v_site record;
  v_scanned int;
  v_total int;
  v_missing text;
  v_prev text;
  v_when text;
  v_zone text;
  v_by text;
  v_relay text;
  v_silent uuid;
  v_created int := 0;
  v_missed int := 0;
  v_cancelled int := 0;
  v_held int := 0;
  v_n int;
begin
  -- Rondas abiertas de sitios apagados o sin guarda de turno: se cancelan sin alerta.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from private.photo_duty(pr.site_id)));
  get diagnostics v_cancelled = row_count;
  -- Rondas de zona: sitio apagado, zonas apagadas, puesto quitado, o puesto sin nadie hace 15 min (sin alerta de
  -- ronda: ya existe la de "Puesto sin guarda"). Los 15 min evitan cancelar en el hueco entre entrega y recibo.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is not null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and ps.by_zone
                        and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from public.site_posts sp where sp.id = pr.post_id and sp.active)
          or (not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
              and not exists (select 1 from public.post_handovers h
                               where h.post_id = pr.post_id and h.created_at > now() - interval '15 minutes')));
  get diagnostics v_n = row_count;
  v_cancelled := v_cancelled + v_n;
  -- Le quitaron todos sus puntos: no hay nada que hacer. Va antes de mirar las vencidas, así que no abre "Ronda no hecha · 0 de 0 puntos".
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and not exists (select 1 from private.patrol_round_point_ids(pr.id));
  get diagnostics v_n = row_count;
  v_cancelled := v_cancelled + v_n;
  -- Quien cubre o recibió el puesto queda a cargo (la alerta va a quien lo tiene al vencer).
  update public.patrol_rounds pr
     set guard_id = (select x.person_id from private.patrol_people(pr.site_id, pr.post_id) x order by x.since desc limit 1)
   where pr.status = 'pending' and pr.post_id is not null
     and exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
     and not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id) x where x.person_id = pr.guard_id);

  -- Recordatorio a la mitad del plazo (una vez por ronda).
  for r in
    select id from public.patrol_rounds
     where status = 'pending' and reminded_at is null and due_at <= now()
       and now() >= due_at + (expires_at - due_at) / 2 and now() < expires_at
  loop
    perform private.patrol_notify(r.id, true);
  end loop;

  -- Vencidas (5 min de margen para escaneos que llegan tarde por falta de señal).
  for r in
    select * from public.patrol_rounds
     where status = 'pending' and expires_at + interval '5 minutes' < now()
     order by expires_at for update skip locked
  loop
    -- R10: el teléfono del guarda a cargo está "Sin señales": la ronda espera (no se suma otra alerta). Al volver,
    -- sus escaneos guardados llegan con su hora y la ronda se evalúa. Tope de 12 h para no dejarla abierta para siempre.
    select a.id into v_silent from public.alerts a
     where a.source = 'presence' and a.guard_id = r.guard_id and a.kind = 'sin_senales'
       and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
     order by a.created_at desc limit 1;
    if v_silent is not null and r.expires_at > now() - interval '12 hours' then
      if r.held_at is null then
        update public.patrol_rounds set held_at = now() where id = r.id;
        update public.alerts
           set detail = coalesce(detail || ' · ', '') || 'Ronda de ' ||
                        private.hora(r.company_id, r.due_at) ||
                        ' en espera: se revisa cuando el teléfono vuelva a reportar'
         where id = v_silent and coalesce(detail, '') not like '%Ronda de % en espera%';
      end if;
      v_held := v_held + 1;
      continue;
    end if;
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_total from private.patrol_round_point_ids(r.id);
    select string_agg(p.name, ', ' order by p.sort_order) into v_missing
      from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_total > 0 and v_scanned >= v_total then
      -- Todo llegó (p. ej. escaneos sin señal que subieron mientras esperaba): hecha, sin alerta.
      update public.patrol_rounds
         set status = 'done', closed_at = now(), points_total = v_total,
             done_at = (select max(scanned_at) from public.patrol_scans where round_id = r.id)
       where id = r.id;
      continue;
    end if;
    update public.patrol_rounds set status = 'missed', closed_at = now(), points_total = v_total where id = r.id;
    v_when := private.hora(r.company_id, r.due_at) || ' a ' ||
              private.hora(r.company_id, r.expires_at);
    v_zone := null; v_by := null; v_relay := null;
    if r.post_id is not null then
      select name into v_zone from public.site_posts where id = r.post_id;
      -- Quién escaneó qué, y si hubo relevo durante la ronda (nadie carga la culpa de otro).
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' ' || k.n, ', ' order by k.n desc) into v_by
        from (select guard_id, count(distinct point_id) n from public.patrol_scans where round_id = r.id group by guard_id) k
        left join public.profiles pr on pr.id = k.guard_id;
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' recibió ' ||
                        private.hora(r.company_id, h.created_at), ', ' order by h.created_at) into v_relay
        from public.post_handovers h left join public.profiles pr on pr.id = h.actor_id
       where h.post_id = r.post_id and h.kind = 'reception' and h.created_at between r.due_at and r.expires_at;
    end if;
    -- Dos rondas seguidas sin hacer en la misma zona: el MISMO caso sube a rojo (no se abre otro).
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and post_id is not distinct from r.post_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    -- Un solo caso abierto por guarda y sitio (y zona): cada ronda que falta se suma a él.
    perform private.patrol_missed_alert(r.id, v_scanned = 0, v_zone,
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, '') ||
            coalesce(' · escanearon: ' || v_by, '') ||
            coalesce(' · relevo: ' || v_relay, '') ||
            case when r.extended_min > 0 then ' · plazo alargado ' || r.extended_min || ' min por relevo' else '' end ||
            case when r.held_at is not null then ' · esperó a que el teléfono volviera a reportar' else '' end,
            v_prev = 'missed');
    v_missed := v_missed + 1;
    -- Al guarda a cargo: alarma "Ronda no hecha" que suena hasta que abra la app (su supervisor ya tiene la alerta).
    perform private.patrol_alarm_missed(r.id, v_when, v_scanned, v_total);
  end loop;

  -- Nuevas rondas.
  for v_site in
    select ps.site_id from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
     where ps.enabled and private.module_on(st.company_id, 'rondas')
  loop
    if private.patrol_schedule(v_site.site_id) is not null then v_created := v_created + 1; end if;
  end loop;
  return jsonb_build_object('created', v_created, 'missed', v_missed, 'cancelled', v_cancelled, 'held', v_held);
end $$;

-- barrera: quita líneas de public.site_rounds: el lugar de cada punto lo contestan private.patrol_point_spot y private.patrol_round_point_spot
create or replace function public.site_rounds(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_company uuid;
  v_desde constant timestamptz := now() - interval '24 hours';
begin
  if not private.can_see_rounds(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  if not private.module_on(v_company, 'rondas') then
    return jsonb_build_object('estado', 'sin_modulo', 'by_post', false, 'manages', private.photo_manages_site(p_site), 'puntos', '[]'::jsonb, 'rondas', '[]'::jsonb, 'lecturas', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'estado', case when exists (select 1 from public.patrol_settings ps where ps.site_id = p_site and ps.enabled)
                   then 'encendidas' else 'apagadas' end,
    'by_post', private.patrol_zoned(p_site),
    'manages', private.photo_manages_site(p_site),
    'puntos', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'post_id', p.post_id, 'lat', l.lat, 'lng', l.lng)
                       order by p.sort_order, p.created_at, p.id)
        from public.patrol_points p cross join lateral private.patrol_point_spot(p) l where p.site_id = p_site and p.active), '[]'::jsonb),
    'rondas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id, 'post_id', r.post_id, 'post', (select sp.name from public.site_posts sp where sp.id = r.post_id), 'guard_id', r.guard_id, 'due_at', r.due_at, 'expires_at', r.expires_at,
               'status', r.status, 'held', r.status = 'pending' and r.held_at is not null,
               'total', case when r.status = 'pending' then jsonb_array_length(x.puntos) else r.points_total end,
               'alert_open', (select private.alert_status(a) not in ('cerrada', 'resuelta') from public.alerts a where a.id = r.alert_id),
               'points', x.puntos)
             order by r.due_at desc, r.id)
        from (select pr.*, row_number() over (partition by pr.post_id order by pr.due_at desc, pr.id) as n
                from public.patrol_rounds pr
               where pr.site_id = p_site and pr.status <> 'cancelled' and (pr.due_at > v_desde or pr.status = 'pending')) r
       cross join lateral (
         select coalesce(jsonb_agg(jsonb_build_object(
                  'id', p.id, 'name', p.name, 'lat', d.lat, 'lng', d.lng, 'moved', d.moved,
                  'at', l.scanned_at, 'by', l.guard_id, 'method', l.method, 'late', coalesce(l.offline, false), 'far', coalesce(l.outside, false),
                  'attempt', f.intento)
                order by p.sort_order, p.created_at, p.id), '[]'::jsonb) as puntos
           from public.patrol_points p
          cross join lateral private.patrol_round_point_spot(r.id, p.id) d
           left join lateral (select s.scanned_at, s.guard_id, s.method, s.offline, s.outside from public.patrol_scans s
                               where s.round_id = r.id and s.point_id = p.id order by s.scanned_at, s.id limit 1) l on true
           -- La última lectura que no contó, y por qué. private.patrol_record ya lo decidió al recibirla: aquí solo se lee lo que anotó.
           left join lateral (
             select jsonb_build_object('at', s.scanned_at, 'by', s.guard_id, 'why', y.why) as intento
               from public.patrol_scans s
              cross join lateral (select case
                      when s.is_mocked then 'ubicacion_falsa' when s.time_review then 'hora_vieja'
                      when s.attempt_round_id = r.id then 'lejos' when s.attempt_round_id is null then 'otro_puesto' end as why) y
              where s.site_id = p_site and s.round_id is null and s.point_id = p.id and y.why is not null
                and s.scanned_at >= r.due_at and s.created_at >= r.created_at
                -- De una con hora vieja no se sabe la hora, solo que fue antes de la anotada: puede ser de cualquiera que ya había empezado.
                and s.scanned_at <= r.expires_at + case y.why when 'hora_vieja' then interval '12 hours' else interval '5 minutes' end
              order by s.scanned_at desc, s.id limit 1) f on l.scanned_at is null
          where p.id in (select private.patrol_round_point_ids(r.id))) x
       where r.n <= 12), '[]'::jsonb),
    'lecturas', coalesce((
      select jsonb_agg(jsonb_build_object('guard_id', s.guard_id, 'name', p.name, 'scanned_at', s.scanned_at, 'lat', s.lat, 'lng', s.lng)
                       order by s.scanned_at desc, s.id)
        from (select * from public.patrol_scans ps where ps.site_id = p_site and ps.scanned_at >= v_desde
               order by ps.scanned_at desc, ps.id limit 500) s
        join public.patrol_points p on p.id = s.point_id), '[]'::jsonb));
end $$;

-- Guarda la lista de puntos de un sitio: crea, cambia, ordena y quita, todo o nada. [p_seen]: la marca que dio public.patrol_editor. Con ella,
-- si otra persona cambió algo mientras tanto no se guarda nada y se dice; y repetir un envío que ya entró contesta que sí. Sin ella (la app de
-- siempre) manda lo último que llega.
-- Los candados van siempre en este orden: el sitio, sus puestos y sus puntos. Quien quita un puesto toma el puesto y después sus puntos.
-- barrera: quita líneas de public.save_patrol_points: si el punto sigue activo se lee una sola vez al empezar cada punto (v_active), y no dos
drop function if exists public.save_patrol_points(uuid, jsonb);
create or replace function public.save_patrol_points(p_site uuid, p_points jsonb, p_seen text default null)
returns setof public.patrol_points
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  v_item jsonb;
  v_i int := 0;
  v_id uuid;
  v_name text;
  v_post uuid;
  v_active boolean;
  v_lat double precision;
  v_lng double precision;
  v_far integer;
  old public.patrol_points%rowtype;
  v_seen_ids uuid[] := '{}';
  v_before text;
  v_after text;
  v_had int;
  v_has int;
  v_new int := 0;
  v_moved int := 0;
  v_off int := 0;
begin
  perform private.module_require('rondas');
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_points, 'null'::jsonb)) <> 'array' or jsonb_array_length(p_points) > 500 then
    raise exception 'lista de puntos inválida' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('patrol-points:' || p_site::text, 0));
  perform private.posts_lock(array(select id from public.site_posts where site_id = p_site));
  perform 1 from public.patrol_points where site_id = p_site order by id for no key update;
  select company_id into v_company from public.sites where id = p_site;
  v_before := private.patrol_points_mark(p_site);
  select count(*) into v_had from public.patrol_points where site_id = p_site and active;

  for v_item in select * from jsonb_array_elements(p_points) loop
    v_i := v_i + 1;
    v_name := nullif(btrim(coalesce(v_item->>'name', '')), '');
    if v_name is null or length(v_name) < 2 then
      raise exception 'cada punto necesita un nombre' using errcode = '22023';
    end if;
    v_post := private.try_uuid(v_item->>'post_id');
    if v_post is not null and not exists (select 1 from public.site_posts where id = v_post and site_id = p_site and active) then
      raise exception 'el puesto del punto «%» no es de este sitio', v_name using errcode = '22023';
    end if;
    v_active := coalesce((v_item->>'active')::boolean, true);
    v_lat := (v_item->>'map_lat')::double precision;
    v_lng := (v_item->>'map_lng')::double precision;
    if v_lat is not null or v_lng is not null then
      v_far := private.patrol_check_place(p_site, v_lat, v_lng);
      if v_far is not null then
        raise exception 'Ese lugar queda a % m del sitio. Póngalo más cerca.', to_char(v_far, 'FM999,999,999') using errcode = '22023', detail = coalesce(v_item->>'id', '');
      end if;
    end if;
    -- Quien crea un punto puede traer su id: guardar dos veces lo mismo no lo repite.
    v_id := private.try_uuid(v_item->>'id');
    if v_id = any (v_seen_ids) then
      raise exception 'el punto «%» viene dos veces en la lista', v_name using errcode = '22023';
    end if;
    v_seen_ids := v_seen_ids || v_id;
    select * into old from public.patrol_points where id = v_id;
    if old.site_id <> p_site then
      raise exception 'el punto «%» no es de este sitio', v_name using errcode = '22023';
    end if;
    if old.id is not null then
      update public.patrol_points
         set name = left(v_name, 80),
             instructions = left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300),
             active = v_active,
             post_id = case when v_item ? 'post_id' then v_post else post_id end,
             sort_order = v_i
       where id = v_id;
      if old.active and not v_active then v_off := v_off + 1; end if;
      -- Se movió en el mapa: deja de estar confirmado hasta que un teléfono lo vuelva a marcar ahí.
      if v_lat is not null and (old.lat is not null or old.map_lat is distinct from v_lat or old.map_lng is distinct from v_lng) then
        update public.patrol_points
           set map_lat = v_lat, map_lng = v_lng, map_at = now(),
               lat = null, lng = null, located_at = null, located_by = null, located_accuracy_m = null
         where id = v_id;
        v_moved := v_moved + 1;
      end if;
    else
      -- Punto nuevo: el código se asigna solo.
      insert into public.patrol_points (id, company_id, site_id, post_id, name, instructions, code, sort_order, active, map_lat, map_lng, map_at)
      values (coalesce(v_id, gen_random_uuid()), v_company, p_site, v_post, left(v_name, 80),
              left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300),
              private.patrol_new_code(), v_i, v_active, v_lat, v_lng, case when v_lat is not null then now() end);
      v_new := v_new + 1;
    end if;
  end loop;

  select count(*) into v_has from public.patrol_points where site_id = p_site and active;
  if v_has > 60 and v_has > v_had then
    raise exception 'Un sitio puede tener hasta 60 puntos.' using errcode = '22023';
  end if;
  v_after := private.patrol_points_mark(p_site);
  if v_after <> v_before and p_seen <> v_before then
    raise exception 'Otra persona cambió los puntos de este sitio mientras usted editaba.' using errcode = 'RP001';
  end if;
  if v_after <> v_before or p_seen is null then
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_company, (select auth.uid()), 'patrol_points_saved', p_site::text || ' · ' || v_i::text || ' puntos'
            || case when v_new > 0 then ' · nuevos ' || v_new else '' end
            || case when v_moved > 0 then ' · movidos en el mapa ' || v_moved else '' end
            || case when v_off > 0 then ' · quitados ' || v_off else '' end);
  end if;
  return query select * from public.patrol_points where site_id = p_site order by sort_order, created_at;
end $$;
revoke all on function public.save_patrol_points(uuid, jsonb, text) from public, anon;
grant execute on function public.save_patrol_points(uuid, jsonb, text) to authenticated;

-- Todo lo que hace falta para editar los recorridos de un sitio. Solo lee, y solo a quien puede guardarlos: aquí sí va el código de cada QR.
-- Es `stable`: los puntos y la marca salen de la misma foto de la base.
create or replace function public.patrol_editor(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'ajustes', public.patrol_status(p_site),
    'marca', private.patrol_points_mark(p_site),
    'puntos', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'instructions', p.instructions, 'post_id', p.post_id, 'active', p.active,
                                          'code', p.code, 'lat', s.lat, 'lng', s.lng, 'confirmed', s.confirmed, 'radius_m', p.radius_m)
                       order by p.sort_order, p.created_at, p.id)
        from public.patrol_points p cross join lateral private.patrol_point_spot(p) s where p.site_id = p_site), '[]'::jsonb));
end $$;
revoke all on function public.patrol_editor(uuid) from public, anon;
grant execute on function public.patrol_editor(uuid) to authenticated;
