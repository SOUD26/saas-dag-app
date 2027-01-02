-- Cuándo está completa una ronda. Diseño: docs/disenos/ronda-completa.md
-- La ronda guarda sus puntos al ABRIRSE: agregar, quitar o pasar de puesto un punto vale desde la siguiente. Y si le falta alguno, para
-- qué ronda es una lectura y qué rondas hay en curso lo contesta una sola función cada una.

-- Dueña de "qué puntos le tocan a una ronda nueva". Le pregunta solo el disparador, al nacer la ronda.
create or replace function private.patrol_points_for(p_site uuid, p_post uuid, p_zoned boolean) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select p.id from public.patrol_points p
   where p.site_id = p_site and p.active and (not p_zoned or p.post_id is not distinct from p_post)
$$;

-- Dueña de "¿le falta alguno?". Una ronda sin puntos nunca está completa.
create or replace function private.patrol_round_left(p_round uuid, out total int, out faltan int, out nombres text, out completa boolean)
language sql stable security definer set search_path = '' as $$
  select count(*)::int, (count(*) filter (where not q.leido))::int,
         string_agg(q.name || q.nota, ', ' order by q.sort_order, q.created_at, q.id) filter (where not q.leido),
         count(*) > 0 and bool_and(q.leido)
    from (select p.id, p.name, p.sort_order, p.created_at,
                 exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id) as leido,
                 case when not p.active then ' (lo quitaron con la ronda abierta)'
                      when r.zoned and p.post_id is distinct from r.post_id then ' (lo pasaron a otro puesto con la ronda abierta)'
                      else '' end as nota
            from public.patrol_rounds r join public.patrol_points p on p.id in (select private.patrol_round_point_ids(r.id))
           where r.id = p_round) q
$$;

-- Dueña de "¿para qué ronda es esta lectura?": la que estaba en plazo a esa hora y tiene ese punto, si la persona puede hacerla: la tiene,
-- la cubre, o la tenía al leer (con 5 minutos de margen). Si dos sirven (el punto cambió de puesto y ya abrió la otra), gana la del puesto
-- que tenía a la hora EXACTA de la lectura: puede llegar mucho después, con la persona ya en otro puesto.
-- otro_puesto: no hay ronda para esta persona, pero sí la hay en ese puesto.
create or replace function private.patrol_round_for(p_point uuid, p_person uuid, p_at timestamptz, out round_id uuid, out otro_puesto text)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_site uuid;
  v_margen uuid;
  v_exacto uuid;
begin
  select p.site_id into v_site from public.patrol_points p where p.id = p_point;
  select case when h.kind = 'reception' then h.post_id end into v_margen from public.post_handovers h
   where h.site_id = v_site and h.actor_id = p_person and h.kind in ('reception', 'delivery') and h.created_at <= p_at + interval '5 minutes'
   order by h.created_at desc, h.id desc limit 1;
  select case when h.kind = 'reception' then h.post_id end into v_exacto from public.post_handovers h
   where h.site_id = v_site and h.actor_id = p_person and h.kind in ('reception', 'delivery') and h.created_at <= p_at
   order by h.created_at desc, h.id desc limit 1;
  select case when c.puede then c.id end, case when not c.puede then c.puesto end into round_id, otro_puesto
    from (select r.id, r.post_id, r.due_at, sp.name as puesto, a.ahora,
                 not r.zoned or r.post_id is null or a.ahora or coalesce(r.post_id = v_margen, false) as puede
            from public.patrol_rounds r
            left join public.site_posts sp on sp.id = r.post_id
           cross join lateral (select r.post_id is not null and exists (select 1 from private.patrol_people(v_site, r.post_id) x
                                                                         where x.person_id = p_person) as ahora) a
           where r.site_id = v_site and r.status in ('pending', 'missed')
             and r.due_at <= p_at and p_at <= r.expires_at + interval '5 minutes'
             and p_point in (select private.patrol_round_point_ids(r.id))) c
   order by c.puede desc, coalesce(c.post_id = v_exacto, false) desc, c.ahora desc, c.due_at desc, c.id
   limit 1;
end $$;

-- Dueña de "qué rondas hay en curso", para avisar a quien va a cambiar el recorrido. guarda: quien la tiene ahora; nulo, nadie en este momento.
create or replace function private.patrol_open_rounds(p_site uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'zoned', r.zoned, 'post_id', r.post_id, 'post', sp.name,
           'guarda', (select pr.full_name from public.profiles pr where pr.id = case
                        when r.post_id is null then (select d.guard_id from private.photo_duty(p_site) d limit 1)
                        else (select x.person_id from private.patrol_people(p_site, r.post_id) x order by x.since desc limit 1) end),
           'leidos', q.total - q.faltan, 'total', q.total, 'vencida', r.expires_at < now())
         order by sp.sort_order, sp.created_at, r.due_at, r.id), '[]'::jsonb)
    from public.patrol_rounds r
    left join public.site_posts sp on sp.id = r.post_id
   cross join lateral private.patrol_round_left(r.id) q
   where r.site_id = p_site and r.status = 'pending'
$$;

revoke all on function private.patrol_points_for(uuid, uuid, boolean), private.patrol_round_left(uuid),
  private.patrol_round_for(uuid, uuid, timestamptz), private.patrol_open_rounds(uuid) from public, anon, authenticated, service_role;

-- barrera: quita líneas de private.trg_patrol_round_points: los puntos se anotan al nacer la ronda y ya no al cerrarla
create or replace function private.trg_patrol_round_points() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.point_ids := array(select private.patrol_points_for(new.site_id, new.post_id, new.zoned));
    new.points_total := cardinality(new.point_ids);
    if new.points_total = 0 then return null; end if;   -- sin puntos no hay ronda
  elsif old.status = 'pending' and new.status <> 'pending' then
    new.point_spots := (select coalesce(jsonb_object_agg(p.id, jsonb_build_array(s.lat, s.lng)), '{}')
                          from public.patrol_points p cross join lateral private.patrol_point_spot(p) s where p.id = any (new.point_ids));
  end if;
  return new;
end $$;

-- barrera: quita líneas de private.patrol_schedule_one: cuáles y cuántos puntos lleva una ronda nueva lo dice private.patrol_points_for, por el disparador
create or replace function private.patrol_schedule_one(p_site uuid, p_post uuid, p_zoned boolean)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  z public.patrol_post_settings%rowtype;
  v_guard uuid;
  v_since timestamptz;
  v_last timestamptz;
  v_base timestamptz;
  v_due timestamptz;
  v_every int;
  v_win int;
  v_id uuid;
  v_len int;
  v_tramo timestamptz;
begin
  select * into s from public.patrol_settings where site_id = p_site and enabled;
  if not found then return null; end if;
  if exists (select 1 from public.patrol_rounds where site_id = p_site and status = 'pending'
              and post_id is not distinct from p_post) then return null; end if;
  v_every := s.every_minutes;
  v_win := s.window_minutes;
  if p_post is null then
    select d.guard_id, d.since into v_guard, v_since from private.photo_duty(p_site) d;
    if v_guard is null then return null; end if;
  else
    select * into z from public.patrol_post_settings where post_id = p_post;
    v_every := coalesce(z.every_minutes, v_every);
    v_win := least(coalesce(z.window_minutes, v_win), v_every);
    select min(x.since) into v_since from private.patrol_people(p_site, p_post) x;
    if v_since is null then return null; end if;
    select x.person_id into v_guard from private.patrol_people(p_site, p_post) x order by x.since desc limit 1;
  end if;
  select max(due_at) into v_last from public.patrol_rounds
   where site_id = p_site and status <> 'cancelled' and post_id is not distinct from p_post and zoned = p_zoned;

  if s.schedule_mode = 'random' and coalesce(s.min_rounds_per_shift, 0) > 0 then
    -- Aleatorio: una ronda sorteada en cada tramo del turno.
    v_len := floor(s.shift_hours * 60.0 / s.min_rounds_per_shift)::int;
    v_win := least(v_win, v_len);
    v_tramo := private.patrol_tramo_start(now(), s.shift_hours, s.min_rounds_per_shift);
    if v_last is not null and v_last >= v_tramo then return null; end if;   -- este tramo ya tuvo su ronda
    v_due := private.patrol_random_slot(s.random_seed, p_post, v_tramo, v_len, v_win, coalesce(s.min_gap_minutes, 10), v_last);
    v_due := greatest(v_due, coalesce(s.enabled_at, v_due));
    if v_due > now() then return null; end if;
    if v_due + make_interval(mins => v_win) < now() then v_due := now(); end if;
  else
    if p_post is null then
      v_base := greatest(v_since, coalesce(s.enabled_at, v_since), coalesce(v_last, '-infinity'::timestamptz));
    else
      -- La ronda sigue al puesto: un relevo no reinicia el reloj (se cuenta desde la última ronda del puesto).
      v_base := case when v_last is not null and v_last >= v_since - make_interval(mins => v_every) then v_last else v_since end;
      v_base := greatest(v_base, coalesce(s.enabled_at, v_base));
    end if;
    v_due := v_base + make_interval(mins => v_every);
    if v_due > now() then return null; end if;
    -- La tarea llegó tarde (o el guarda recién entró): la ronda arranca ya y conserva su plazo completo.
    if v_due + make_interval(mins => v_win) < now() then v_due := now(); end if;
  end if;

  -- Los puntos los anota el disparador patrol_round_points al nacer; si no hay ninguno, la ronda no nace.
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at)
  values (s.company_id, p_site, p_post, p_zoned, v_guard, v_due, v_due + make_interval(mins => v_win))
  on conflict (site_id, coalesce(post_id, '00000000-0000-0000-0000-000000000000'::uuid)) where status = 'pending' do nothing
  returning id into v_id;
  if v_id is not null then
    perform private.patrol_notify(v_id, false);
  end if;
  return v_id;
end $$;

-- barrera: quita líneas de private.patrol_notify: cuántos faltan lo dice private.patrol_round_left
create or replace function private.patrol_notify(p_round uuid, p_half boolean)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  r public.patrol_rounds%rowtype;
  v_zone text;
  v_left int;
  v_mins int;
  v_method text;
  u uuid;
  v_total int;
  v_alarm boolean := false;
begin
  begin
    select * into r from public.patrol_rounds where id = p_round and status = 'pending';
    if not found then return; end if;
    select name into v_zone from public.site_posts where id = r.post_id;
    select coalesce(method, 'qr') into v_method from public.patrol_settings where site_id = r.site_id;
    v_mins := greatest(1, ceil(extract(epoch from r.expires_at - now()) / 60)::int);
    select q.total, q.faltan into v_total, v_left from private.patrol_round_left(r.id) q;
    if v_left = 0 then return; end if;
    -- A la mitad del plazo SIN ningún punto marcado: suena como alarma (el guarda puede estar dormido).
    v_alarm := p_half and v_left >= v_total;
    for u in
      select r.guard_id where not r.zoned or r.post_id is null
      union
      select x.person_id from private.patrol_people(r.site_id, r.post_id) x where r.zoned and r.post_id is not null
    loop
      perform private.push_enqueue(u, r.company_id, case when v_alarm then 'patrol_alarm' else 'patrol' end,
        case when v_alarm then 'RONDA SIN EMPEZAR: quedan ' || v_mins || ' min'
             when p_half then 'Ronda: quedan ' || v_mins || ' min' else 'Toca la ronda' end || coalesce(' · ' || v_zone, ''),
        case when v_alarm then 'No ha marcado ningún punto. Haga la ronda ya o su supervisor recibirá la alerta.'
             when p_half then 'Faltan ' || v_left || case when v_left = 1 then ' punto.' else ' puntos.' end
             else 'Tiene ' || v_mins || ' min para ' || v_left || case when v_left = 1 then ' punto' else ' puntos' end
                  || case when v_method = 'photo' then ' (foto en cada punto).' else ' (QR en cada punto).' end end,
        'patrol:' || r.id || case when p_half then ':mitad' else '' end,
        jsonb_build_object('site_id', r.site_id, 'round_id', r.id), make_interval(mins => v_mins));
    end loop;
    if p_half then
      update public.patrol_rounds set reminded_at = now() where id = r.id;
    else
      update public.patrol_rounds set notified_at = now() where id = r.id;
    end if;
  exception when others then
    raise warning 'patrol_notify: %', sqlerrm;   -- un aviso que no sale nunca impide la ronda
  end;
end $$;

-- barrera: quita líneas de private.patrol_record: para qué ronda es la lectura lo dice private.patrol_round_for, y si falta alguno private.patrol_round_left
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
  v_round uuid;
  v_total int;
  v_complete boolean;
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
    select q.round_id, q.otro_puesto into v_round, v_other from private.patrol_round_for(pp.id, v_uid, v_at) q;
    select * into r from public.patrol_rounds where id = v_round and status in ('pending', 'missed') for update;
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
    select q.total, q.faltan, q.completa into v_total, v_missing, v_complete from private.patrol_round_left(r.id) q;
    v_scanned := v_total - v_missing;
    if v_complete then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now())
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

-- barrera: quita líneas de private.patrol_tick: comparaba cantidades y daba por hecha una ronda incompleta; ahora pregunta a private.patrol_round_left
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
  v_complete boolean;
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
    select q.total, q.total - q.faltan, q.nombres, q.completa into v_total, v_scanned, v_missing, v_complete
      from private.patrol_round_left(r.id) q;
    if v_complete then
      -- Todo llegó (p. ej. escaneos sin señal que subieron mientras esperaba): hecha, sin alerta.
      update public.patrol_rounds
         set status = 'done', closed_at = now(),
             done_at = (select max(scanned_at) from public.patrol_scans where round_id = r.id)
       where id = r.id;
      continue;
    end if;
    update public.patrol_rounds set status = 'missed', closed_at = now() where id = r.id;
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

-- barrera: quita líneas de public.patrol_scan: el rechazo del punto quitado mira si alguna ronda lo tuvo
create or replace function public.patrol_scan(p_id uuid, p_code text, p_lat double precision default null,
                                              p_lng double precision default null,
                                              p_happened_at timestamptz default null, p_device_id uuid default null,
                                              p_accuracy_m real default null, p_is_mocked boolean default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  pp public.patrol_points%rowtype;
begin
  perform private.module_require('rondas');
  if p_id is null then
    raise exception 'falta el id del escaneo' using errcode = '22023';
  end if;
  if exists (select 1 from public.patrol_scans where id = p_id) then
    return jsonb_build_object('status', 'duplicate');
  end if;
  select * into pp from public.patrol_points where code = v_code;
  if not found then
    raise exception 'código no reconocido' using errcode = '22023';
  end if;
  if not private.patrol_can_scan(pp.site_id) then
    raise exception 'este código no es de su sitio' using errcode = '42501';
  end if;
  -- Un punto quitado se sigue recibiendo si alguna ronda lo tuvo: si cuenta o no, lo dice private.patrol_round_for.
  if not pp.active and not exists (select 1 from public.patrol_rounds q where q.site_id = pp.site_id and pp.id = any (q.point_ids)) then
    raise exception 'este punto está desactivado' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = pp.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  return private.patrol_record(p_id, pp.id, 'qr', null, p_lat, p_lng, p_happened_at, p_device_id, p_accuracy_m, p_is_mocked);
end $$;

-- barrera: quita líneas de public.patrol_photo: el rechazo del punto quitado mira si alguna ronda lo tuvo
create or replace function public.patrol_photo(p_id uuid, p_point uuid, p_lat double precision default null,
                                               p_lng double precision default null,
                                               p_happened_at timestamptz default null, p_device_id uuid default null,
                                               p_accuracy_m real default null, p_is_mocked boolean default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  pp public.patrol_points%rowtype;
  v_path text;
begin
  perform private.module_require('rondas');
  if p_id is null or p_point is null then
    raise exception 'falta el id de la foto o del punto' using errcode = '22023';
  end if;
  if exists (select 1 from public.patrol_scans where id = p_id) then
    return jsonb_build_object('status', 'duplicate');
  end if;
  select * into pp from public.patrol_points where id = p_point;
  if not found or not private.patrol_can_scan(pp.site_id) then
    raise exception 'este punto no es de su sitio' using errcode = '42501';
  end if;
  -- Un punto quitado se sigue recibiendo si alguna ronda lo tuvo: si cuenta o no, lo dice private.patrol_round_for.
  if not pp.active and not exists (select 1 from public.patrol_rounds q where q.site_id = pp.site_id and pp.id = any (q.point_ids)) then
    raise exception 'este punto está desactivado' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = pp.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  v_path := pp.company_id::text || '/' || pp.site_id::text || '/' || p_id::text || '.jpg';
  if not exists (select 1 from storage.objects o where o.bucket_id = 'patrol_photos' and o.name = v_path) then
    raise exception 'la foto no se ha subido' using errcode = '22023';
  end if;
  return private.patrol_record(p_id, pp.id, 'photo', v_path, p_lat, p_lng, p_happened_at, p_device_id, p_accuracy_m, p_is_mocked);
end $$;

-- barrera: quita líneas de public.patrol_guard_state: la lista de puntos ajenos sale también con una ronda por sitio
create or replace function public.patrol_guard_state(p_site uuid)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_post uuid;
  v_missed jsonb;
begin
  perform private.module_require('rondas');
  if not private.patrol_can_scan(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  if not found or not s.enabled then
    return jsonb_build_object('enabled', false, 'server_time', now(), 'round', null);
  end if;
  perform private.patrol_schedule(p_site);   -- respaldo si la tarea programada no corrió
  v_missed := private.patrol_my_missed(p_site);
  if s.by_zone then
    v_post := private.patrol_my_post(p_site);
    if v_post is not null then
      select * into r from public.patrol_rounds
       where site_id = p_site and post_id = v_post and zoned and status = 'pending' and due_at <= now()
       order by due_at desc limit 1;
    end if;
    if r.id is null then
      select * into r from public.patrol_rounds
       where site_id = p_site and post_id is null and zoned and status = 'pending' and due_at <= now()
       order by due_at desc limit 1;
    end if;
  else
    select * into r from public.patrol_rounds
     where site_id = p_site and status = 'pending' and due_at <= now() order by due_at desc limit 1;
  end if;
  if r.id is null then
    return jsonb_build_object('enabled', true, 'server_time', now(), 'round', null, 'missed', v_missed,
                              'method', coalesce(s.method, 'qr'), 'gps_mode', s.gps_mode,
                              'photo_prefix', s.company_id::text || '/' || p_site::text);
  end if;
  return jsonb_build_object('enabled', true, 'server_time', now(), 'missed', v_missed,
    'method', coalesce(s.method, 'qr'), 'gps_mode', s.gps_mode,
    'photo_prefix', s.company_id::text || '/' || p_site::text,
    'round', jsonb_build_object(
    'id', r.id, 'due_at', r.due_at, 'expires_at', r.expires_at,
    'post_name', (select name from public.site_posts where id = r.post_id),
    'points', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'instructions', p.instructions, 'h', md5(p.code),
        'lat', p.lat, 'lng', p.lng, 'radius_m', p.radius_m,
        'done', exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id),
        'retry', not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id)
                 and exists (select 1 from public.patrol_scans x
                              where x.attempt_round_id = r.id and x.point_id = p.id and x.round_id is null and x.outside))
        order by p.sort_order, p.created_at)
      from public.patrol_points p where p.id in (select private.patrol_round_point_ids(r.id))), '[]'::jsonb),
    -- Los que no son de esta ronda: de otro puesto, o agregados con la ronda abierta. La app dice "Ese punto es de …".
    'others', coalesce((
      select jsonb_agg(jsonb_build_object('h', md5(p.code), 'post',
                         case when r.zoned and p.post_id is distinct from r.post_id then coalesce(sp.name, 'Todo el sitio')
                              else 'la próxima ronda' end))
        from public.patrol_points p left join public.site_posts sp on sp.id = p.post_id
       where p.site_id = p_site and p.active and p.id not in (select private.patrol_round_point_ids(r.id))), '[]'::jsonb)));
end $$;

create or replace function public.patrol_status(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_points int;
  v_scanned int := 0;
  v_zoned boolean;
begin
  perform private.module_require('rondas');
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  v_zoned := coalesce(s.by_zone, false);
  select count(*) into v_points from public.patrol_points where site_id = p_site and active;
  select * into r from public.patrol_rounds
   where site_id = p_site and status <> 'cancelled' and (not v_zoned or post_id is null)
   order by due_at desc limit 1;
  if found then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
  end if;
  return jsonb_build_object(
    'enabled', coalesce(s.enabled, false), 'points', v_points, 'by_zone', v_zoned,
    'every_minutes', coalesce(s.every_minutes, 120), 'window_minutes', coalesce(s.window_minutes, 30),
    'method', s.method, 'schedule_mode', coalesce(s.schedule_mode, 'fixed'),
    'min_rounds_per_shift', s.min_rounds_per_shift, 'min_gap_minutes', s.min_gap_minutes,
    'shift_hours', coalesce(s.shift_hours, 12), 'gps_mode', coalesce(s.gps_mode, 'validate'),
    'client_view', coalesce(s.client_view, 'summary'), 'photo_retention_days', coalesce(s.photo_retention_days, 30),
    'last_status', r.status, 'last_due_at', r.due_at, 'last_expires_at', r.expires_at,
    'last_scanned', v_scanned, 'last_total', r.points_total,
    'en_curso', private.patrol_open_rounds(p_site),
    'general_points', (select count(*) from public.patrol_points where site_id = p_site and active and post_id is null),
    'zones', coalesce((
      select jsonb_agg(jsonb_build_object(
               'post_id', sp.id, 'name', sp.name,
               'points', (select count(*) from public.patrol_points p where p.post_id = sp.id and p.active),
               'every_minutes', z.every_minutes, 'window_minutes', z.window_minutes,
               'last_status', lr.status, 'last_due_at', lr.due_at, 'last_expires_at', lr.expires_at,
               'last_total', lr.points_total,
               'last_scanned', (select count(distinct x.point_id) from public.patrol_scans x where x.round_id = lr.id),
               'guard_name', (select full_name from public.profiles where id = lr.guard_id))
             order by sp.sort_order, sp.created_at)
        from public.site_posts sp
        left join public.patrol_post_settings z on z.post_id = sp.id
        left join lateral (select * from public.patrol_rounds x
                            where x.post_id = sp.id and x.zoned and x.status <> 'cancelled'
                            order by x.due_at desc limit 1) lr on true
       where sp.site_id = p_site and sp.active), '[]'::jsonb));
end $$;

-- Con gente adentro: lo de abajo toma la tabla de rondas, y va al final para tenerla lo menos posible. Se espera 2 segundos por ella; si no
-- se puede, se suelta la fila, se dejan 3 segundos para que entre lo que estaba esperando y se vuelve a intentar, hasta 10 veces.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.patrol_rounds in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de rondas está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de rondas siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
drop trigger if exists patrol_round_points on public.patrol_rounds;
create trigger patrol_round_points before insert or update of status on public.patrol_rounds
  for each row execute function private.trg_patrol_round_points();
comment on column public.patrol_rounds.point_ids is 'Los puntos de la ronda, anotados al abrirse. Nulo: se cerró antes del 25 de diciembre de 2026.';

-- Las que están en curso ahora: los puntos de hoy y los que ya se leyeron en ellas, aunque los hayan quitado. Las cerradas no se tocan.
update public.patrol_rounds r set point_ids = q.puntos, points_total = cardinality(q.puntos)
  from (select r2.id, array(select private.patrol_points_for(r2.site_id, r2.post_id, r2.zoned)
                            union select x.point_id from public.patrol_scans x where x.round_id = r2.id) as puntos
          from public.patrol_rounds r2 where r2.status = 'pending') q
 where r.id = q.id;
