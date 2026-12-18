-- Rondas no hechas: UN solo caso por guarda y sitio; y al guarda solo le llegan los avisos que le piden algo o lo afectan.
-- Decidido por Isaac (2026-12-18) tras ver #292–#298: cada ronda no hecha abría su alerta y "Dos rondas seguidas"
-- otra más; al pasar al admin cada una sacaba número. Y al guarda le llegaba "Se cerró el caso #292 · Justificada".
-- Causa (SQL): patrol_tick insertaba una alerta por ronda (source_id = ronda) y otra roja aparte (md5(ronda|red)).
-- Corrección:
--   1. private.patrol_missed_alert: si el guarda ya tiene un caso de rondas abierto en ese sitio (y zona), la ronda se
--      SUMA a ese caso (título "Rondas no hechas (N)", detalle con cada ronda) y su supervisor recibe aviso; "dos
--      seguidas" sube ESE caso a rojo (no abre otro). Si no hay caso abierto, nace uno nuevo como siempre.
--      patrol_rounds.alert_id dice en qué caso quedó cada ronda; cerrar el caso cierra todo. Un caso cerrado no se
--      reabre: la siguiente ronda no hecha abre otro (contrato v2, caso 2).
--   2. Avisos al guarda: "Se cerró el caso" solo si el cierre le pone una FALTA (la consecuencia ya le llega aparte);
--      respuestas rápidas ("Entendido", "Voy en camino", "ya llegó") solo en alertas suyas (pánico, incidente, foto que
--      no pudo tomar, o donde él escribió); un mensaje escrito para él le llega siempre. Pánico: sin cambios.
-- Lo viejo no se toca: alertas ya abiertas (#292–#298) siguen como están hasta que alguien las cierre.

alter table public.patrol_rounds
  add column if not exists alert_id uuid references public.alerts(id);   -- el caso donde quedó esta ronda no hecha
create index if not exists patrol_rounds_alert_idx on public.patrol_rounds (alert_id) where alert_id is not null;

-- ---------- 1. Un caso por guarda y sitio ----------
create or replace function private.patrol_missed_alert(p_round uuid, p_none boolean, p_zone text, p_line text, p_red boolean)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  r public.patrol_rounds%rowtype;
  a public.alerts%rowtype;
  v_id uuid;
  v_n int;
  v_red boolean := coalesce(p_red, false);
  v_title text;
  v_site text;
  u uuid;
begin
  select * into r from public.patrol_rounds where id = p_round;
  if not found then return null; end if;
  select x.* into a from public.alerts x
   where x.source = 'round' and x.site_id = r.site_id and x.guard_id is not distinct from r.guard_id
     and x.case_state <> 'closed' and x.resolved_at is null
     and exists (select 1 from public.patrol_rounds pr where pr.alert_id = x.id and pr.post_id is not distinct from r.post_id)
   order by x.created_at desc limit 1
   for update;
  if a.id is null then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (r.company_id, r.site_id, r.guard_id, 'round', r.id, case when v_red then 'red' else 'orange' end,
            case when v_red then 'Dos rondas seguidas sin hacer' when p_none then 'Ronda no hecha' else 'Ronda incompleta' end
              || coalesce(' · ' || p_zone, ''),
            p_line)
    on conflict (source, source_id) do nothing
    returning id into v_id;
    if v_id is null then
      select id into v_id from public.alerts where source = 'round' and source_id = r.id;
    end if;
    update public.patrol_rounds set alert_id = v_id where id = r.id;
    return v_id;
  end if;

  update public.patrol_rounds set alert_id = a.id where id = r.id;
  select count(*) into v_n from public.patrol_rounds where alert_id = a.id;
  v_red := v_red or a.severity = 'red';
  v_title := case when v_red then 'Rondas seguidas sin hacer (' else 'Rondas no hechas (' end || v_n || ')' || coalesce(' · ' || p_zone, '');
  update public.alerts
     set severity = case when v_red then 'red' else severity end,
         title = v_title,
         detail = left(coalesce(detail || ' | ', '') || p_line, 4000)
   where id = a.id;
  -- Quien ve la alerta se entera de que se sumó otra ronda (el guarda no: él tiene su alarma).
  begin
    select s.name into v_site from public.sites s where s.id = r.site_id;
    for u in select * from private.alert_recipients(r.company_id, r.site_id) loop
      if u is distinct from r.guard_id then
        perform private.push_enqueue(u, r.company_id, 'alert',
          case when v_red then '🔴 ' else '🟠 ' end || v_title,
          coalesce(v_site || ' · ', '') || p_line,
          'alert:' || a.id::text || ':ronda:' || r.id::text || ':' || u::text,
          jsonb_build_object('site_id', r.site_id, 'alert_id', a.id), interval '6 hours');
      end if;
    end loop;
  exception when others then
    raise warning 'patrol_missed_alert push: %', sqlerrm;
  end;
  return a.id;
end $$;
revoke execute on function private.patrol_missed_alert(uuid, boolean, text, text, boolean) from public, anon, authenticated;

-- ---------- 2. ¿La alerta es del guarda? (la reportó él o escribió en ella) ----------
create or replace function private.guard_in_alert(a public.alerts)
returns boolean
language sql stable security definer set search_path = '' as $$
  select private.alert_kind(a) in ('panic', 'incidente', 'foto_no_tomada')
      or exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.author_id = a.guard_id)
$$;
revoke execute on function private.guard_in_alert(public.alerts) from public, anon, authenticated;

-- ---------- Tarea programada de rondas (igual que PR 145, con el caso único) ----------

create or replace function private.patrol_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  v_site record;
  v_scanned int;
  v_total int;
  v_missing text;
  v_prev text;
  v_title text;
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
     where a.source = 'presence' and a.guard_id = r.guard_id and a.title like 'Sin señales%'
       and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
     order by a.created_at desc limit 1;
    if v_silent is not null and r.expires_at > now() - interval '12 hours' then
      if r.held_at is null then
        update public.patrol_rounds set held_at = now() where id = r.id;
        update public.alerts
           set detail = coalesce(detail || ' · ', '') || 'Ronda de ' ||
                        to_char(r.due_at at time zone private.photo_tz(), 'HH24:MI') ||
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
    v_when := to_char(r.due_at at time zone private.photo_tz(), 'HH24:MI') || ' a ' ||
              to_char(r.expires_at at time zone private.photo_tz(), 'HH24:MI');
    v_title := case when v_scanned = 0 then 'Ronda no hecha' else 'Ronda incompleta' end;
    v_zone := null; v_by := null; v_relay := null;
    if r.post_id is not null then
      select name into v_zone from public.site_posts where id = r.post_id;
      -- Quién escaneó qué, y si hubo relevo durante la ronda (nadie carga la culpa de otro).
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' ' || k.n, ', ' order by k.n desc) into v_by
        from (select guard_id, count(distinct point_id) n from public.patrol_scans where round_id = r.id group by guard_id) k
        left join public.profiles pr on pr.id = k.guard_id;
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' recibió ' ||
                        to_char(h.created_at at time zone private.photo_tz(), 'HH24:MI'), ', ' order by h.created_at) into v_relay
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


create or replace function private.patrol_my_missed(p_site uuid)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(m order by m ->> 'due_at' desc), '[]'::jsonb)
    from (select jsonb_build_object(
                   'id', r.id, 'due_at', r.due_at, 'expires_at', r.expires_at,
                   'post_name', (select name from public.site_posts where id = r.post_id),
                   'scanned', (select count(distinct x.point_id) from public.patrol_scans x where x.round_id = r.id),
                   'total', r.points_total,
                   'seen', r.alarm_seen_at is not null,
                   'red', a.severity = 'red' or exists (select 1 from public.alerts a2 where a2.source = 'round'
                                    and a2.source_id = md5(r.id::text || '|red')::uuid and a2.case_state <> 'closed'
                                    and a2.resolved_at is null)) as m
            from public.patrol_rounds r
            join public.alerts a on a.id = coalesce(r.alert_id, (select a0.id from public.alerts a0
                                                                  where a0.source = 'round' and a0.source_id = r.id))
           where r.site_id = p_site and r.status = 'missed' and r.guard_id = (select auth.uid())
             and r.expires_at > now() - interval '12 hours'
             and a.case_state <> 'closed' and a.resolved_at is null
           order by r.due_at desc
           limit 5) q
$$;


create or replace function public.patrol_missed_seen(p_round uuid)
returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_n int;
begin
  update public.patrol_rounds set alarm_seen_at = now()
   where id = p_round and status = 'missed' and guard_id = (select auth.uid()) and alarm_seen_at is null;
  get diagnostics v_n = row_count;
  if v_n = 0 then return false; end if;
  update public.alerts
     set detail = coalesce(detail || ' · ', '') || 'el guarda vio el aviso ' ||
                  to_char(now() at time zone private.photo_tz(), 'HH24:MI')
   where id = coalesce((select alert_id from public.patrol_rounds where id = p_round),
                       (select a0.id from public.alerts a0 where a0.source = 'round' and a0.source_id = p_round))
     and case_state <> 'closed' and resolved_at is null;
  return true;
end $$;


create or replace function private.patrol_record(p_id uuid, p_point uuid, p_method text, p_photo text,
                                                 p_lat double precision, p_lng double precision,
                                                 p_happened_at timestamptz, p_device_id uuid,
                                                 p_accuracy_m real, p_is_mocked boolean)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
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
begin
  select * into pp from public.patrol_points where id = p_point;
  select * into v_site from public.sites where id = pp.site_id;
  select * into s from public.patrol_settings where site_id = pp.site_id;
  v_validate := coalesce(s.gps_mode, 'validate') = 'validate';
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_pdist := private.photo_distance(pp.lat, pp.lng, p_lat, p_lng);
  -- R9: con el lugar del punto marcado se mide al punto; si no, al centro del sitio (lo de siempre).
  v_ref := coalesce(v_pdist, v_dist);
  v_limit := case when v_pdist is not null then pp.radius_m else v_site.radius_m end;
  -- Se descuenta la precisión del GPS (hasta 50 m): solo cuenta como "fuera" lo que de verdad está fuera.
  v_outside := v_ref is not null and v_ref - least(coalesce(p_accuracy_m, 0), 50) > v_limit;
  v_reject := v_outside and v_validate;
  v_hm := to_char(v_at at time zone private.photo_tz(), 'DD/MM HH24:MI');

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
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'red', 'Ronda escaneada con ubicación falsa',
            pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · no cuenta para la ronda')
    on conflict (source, source_id) do nothing;
  elsif v_stale then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Escaneo de ronda con hora por revisar',
            pp.name || ' · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise')
    on conflict (source, source_id) do nothing;
  elsif v_outside and v_validate then
    -- H3: UNA alerta por ronda (o por escaneo si no hubo ronda), con todos los puntos fuera.
    select count(*), string_agg(p.name || ' (' || round(coalesce(x.point_distance_m, x.distance_m))::int || ' m)', ', '
                                order by x.scanned_at)
      into v_cnt, v_list
      from public.patrol_scans x join public.patrol_points p on p.id = x.point_id
     where x.outside and x.round_id is null and ((v_try is not null and x.attempt_round_id = v_try) or x.id = p_id);
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round',
            case when v_try is null then p_id else md5(v_try::text || '|outside')::uuid end, 'orange',
            'Ronda escaneada fuera del sitio',
            case when v_cnt = 1 then '1 punto' else v_cnt || ' puntos' end || ' fuera del lugar: ' || v_list ||
            ' · límite ' || v_limit || ' m' || case when v_pdist is not null then ' del punto' else ' del sitio' end ||
            ' · no cuentan para la ronda · último ' || v_hm)
    on conflict (source, source_id) do update
      set detail = excluded.detail
      where public.alerts.resolved_at is null and public.alerts.reviewed_at is null;
  elsif v_validate and v_ref is null then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda sin ubicación',
            pp.name || ' · el teléfono no dio ubicación · ' || v_hm || ' · cuenta, pero queda por revisar')
    on conflict (source, source_id) do nothing;
  elsif v_validate and v_weak then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda con ubicación imprecisa',
            pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm)
    on conflict (source, source_id) do nothing;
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
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || to_char(now() at time zone private.photo_tz(), 'DD/MM HH24:MI') || ': por revisar' end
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


create or replace function public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text default null,
                                              p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_note text := left(private.norm_text(p_note), 300);
  v_ft text := p_fault_type;
  v_text text;
  v_site text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué se cierra así' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if a.case_state = 'escalated' and not a.escalated_auto and not private.is_admin_of(a.company_id) then
    raise exception 'este caso lo cierra el administrador' using errcode = '42501';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda: no se le puede registrar una falta' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_text := case when p_outcome = 'fault' then 'Falta del guarda: ' || private.fault_label(v_ft) else 'Justificada' end;

  update public.alerts
     set case_state = 'closed', case_outcome = p_outcome, fault_type = v_ft, case_note = v_note,
         closed_at = now(), closed_by = v_uid, closed_name = v_name, closed_role = v_role,
         review_pending = false,
         resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note,
         reviewed_at = now(), reviewed_by = v_uid, review_note = v_note,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set reviewed_by = v_uid, reviewed_at = now(),
           review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'closed', v_uid, v_name, v_role, p_outcome, v_ft, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'resolved',
          left('Caso cerrado · ' || v_text || ' · ' || v_note, 600));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category,
                                 body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · RESUELTA: ' || v_text || ' · ' || v_note, 2000), now());
  end if;
  -- Al guarda solo le llega el cierre que lo afecta: una FALTA en su historial (Isaac 2026-12-18). Un cierre
  -- justificado no le pide nada; la consecuencia, si la hay, le llega aparte ("Tienes una consecuencia por firmar").
  if a.guard_id is not null and a.guard_id <> v_uid and p_outcome = 'fault' then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        case when p_outcome = 'fault' then 'Se registró una falta en tu historial'
             else 'Se cerró el caso #' || coalesce(a.case_no::text, '') end,
        a.title || coalesce(' · ' || v_site, '') || ' · cerrado por ' || v_who || ' · ' || v_text || ' · ' || v_note,
        'case_closed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_close push: %', sqlerrm;
    end;
  end if;
end $$;


create or replace function public.alert_respond(p_alert_id uuid, p_kind text, p_note text default null, p_eta timestamptz default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_note text := left(private.norm_text(p_note), 300);
  v_label text;
  v_cover int;
  v_esc int;
  v_mins int;
  v_state text;
  v_deadline timestamptz;
  v_hm text;
  v_text text;
begin
  if p_kind not in ('ack', 'calling', 'help', 'on_way', 'text') then
    raise exception 'respuesta inválida' using errcode = '22023';
  end if;
  if p_kind = 'text' and v_note is null then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.response_kind = p_kind and a.response_note is not distinct from v_note and p_kind <> 'on_way' then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, p_kind, coalesce(v_note, v_label));
  -- quien responde ya leyó la conversación
  insert into public.alert_staff_reads (alert_id, user_id, read_at) values (a.id, v_uid, now())
  on conflict (alert_id, user_id) do update set read_at = now();
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · ' || coalesce(v_note, v_label), 2000), now());
  end if;
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and (p_kind = 'text' or private.guard_in_alert(a)) then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      v_who || ': ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || md5(coalesce(v_note, '')),
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;

  -- ---- Segundo reloj: la respuesta NO apaga el seguimiento ----
  if p_kind <> 'text' and private.attend_applies(a)
     and (a.severity in ('red', 'orange') or a.attend_state is not null) then
    select c.cover_arrival_minutes, c.alert_escalation_minutes into v_cover, v_esc
      from public.companies c where c.id = a.company_id;
    v_hm := null;
    if p_kind = 'on_way' and p_eta is not null
       and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_cover)) then
      raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_cover using errcode = '22023';
    end if;
    if a.attend_state = 'en_sitio' and p_kind <> 'on_way' then
      -- Ya está en el sitio: un "Entendido" más no cambia nada, el reloj de resolución sigue.
      return;
    end if;
    if p_kind = 'on_way' and v_role <> 'monitor' and private.attend_needs_presence(a) then
      v_state := 'en_camino';
      v_deadline := coalesce(p_eta, now() + make_interval(mins => v_cover));
      v_hm := to_char(v_deadline at time zone private.photo_tz(), 'HH24:MI');
      v_text := coalesce(v_name, 'Alguien') || ' va en camino · llega a las ' || v_hm
                || '. Si no marca "Llegué al sitio" a esa hora, la alerta vuelve a rojo y sube al administrador.';
    else
      v_state := 'tomada';
      v_mins := case when coalesce(a.attend_orig_sev, a.severity) = 'red' then greatest(5, ceil(v_esc / 2.0)::int) else v_esc end;
      v_deadline := now() + make_interval(mins => v_mins);
      v_hm := to_char(v_deadline at time zone private.photo_tz(), 'HH24:MI');
      v_text := coalesce(v_name, 'Alguien') || ' la tomó (' || v_label || '). Debe resolverse antes de las ' || v_hm
                || ' o vuelve a rojo y sube al administrador.';
    end if;
    update public.alerts
       set attend_orig_sev = coalesce(attend_orig_sev, a.severity), severity = 'yellow', attend_state = v_state, attend_by = v_uid, attend_name = v_name,
           attend_eta = v_deadline, attend_since = now(), attend_arrived_at = null
     where id = a.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_text);
  end if;
end $$;


create or replace function public.alert_arrive(p_alert_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  s public.sites%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_dist real;
  v_radius int;
  v_esc int;
  v_deadline timestamptz;
  v_hm text := to_char(now() at time zone private.photo_tz(), 'HH24:MI');
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.site_id is null or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(a.site_id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.resolved_at is not null or a.case_state = 'closed' then
    return jsonb_build_object('ok', false, 'message', 'Esta alerta ya está resuelta.');
  end if;
  if a.cover_event is not null then
    return jsonb_build_object('ok', false, 'message', 'Esta alerta se atiende con "Voy a cubrir": marque llegada desde ahí.');
  end if;
  if a.attend_state = 'en_sitio' and a.attend_by = v_uid then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  select * into s from public.sites where id = a.site_id;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(s.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, s.lat, s.lng);
  if v_dist is null or v_dist > v_radius then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline',
            case when v_dist is null then 'Intentó marcar "Llegué al sitio" sin GPS: no se aceptó.'
                 else 'Intentó marcar "Llegué al sitio" a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.' end);
    return jsonb_build_object('ok', false,
      'message', case when v_dist is null
        then 'No se pudo leer su ubicación. Active el GPS, salga a un lugar abierto e intente de nuevo.'
        else 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.' end);
  end if;
  select alert_escalation_minutes into v_esc from public.companies where id = a.company_id;
  v_deadline := now() + make_interval(mins => greatest(15, v_esc));
  update public.alerts
     set attend_orig_sev = coalesce(attend_orig_sev, a.severity), severity = 'yellow', attend_state = 'en_sitio',
         attend_by = v_uid, attend_name = v_name, attend_since = now(), attend_arrived_at = now(), attend_eta = v_deadline,
         response_kind = coalesce(response_kind, 'on_way'), response_by = coalesce(response_by, v_uid),
         response_name = coalesce(response_name, v_name), response_at = coalesce(response_at, now())
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline',
          coalesce(v_name, 'Alguien') || ' llegó al sitio a las ' || v_hm || ' (GPS a ' || round(v_dist) || ' m del punto). '
          || 'Debe resolver la alerta antes de las ' || to_char(v_deadline at time zone private.photo_tz(), 'HH24:MI') || '.');
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
          left(a.title || ' · Llegó al sitio a las ' || v_hm, 2000), now());
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and private.guard_in_alert(a) then
    perform private.push_enqueue(a.guard_id, a.company_id, 'alert_response',
      v_who || ': ya llegó al sitio', coalesce(v_name || ' · ', '') || a.title,
      'alert_arrive:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $$;

revoke all on function public.case_close(uuid, text, text, text) from public, anon;
grant execute on function public.case_close(uuid, text, text, text) to authenticated;
