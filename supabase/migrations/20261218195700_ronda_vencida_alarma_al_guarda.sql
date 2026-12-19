-- Ronda vencida: el guarda la VE en su pantalla y su teléfono SUENA como alarma (distinta del pánico).
-- Falla vista por Isaac (2026-12-18 madrugada, Seguridad Guatemala): llegaban avisos "Toca la ronda", el admin veía
-- "Ronda no hecha" en rojo/naranja, pero la pantalla del guarda estaba tranquila.
-- Causa real: patrol_guard_state solo devolvía la ronda ABIERTA (status 'pending'). Cuando patrol_tick la marca
-- 'missed' (plazo + 5 min) el guarda deja de verla; la siguiente no abre hasta la hora que toca. Y los avisos de
-- ronda eran notificaciones normales (suenan una vez), que no despiertan a nadie.
-- Qué cambia (contrato de Rondas v1.2, P3 y H4; sin reglas de escalera nuevas):
--   1. patrol_guard_state devuelve también 'missed': rondas NO HECHAS del guarda en las últimas 12 h cuya alerta
--      sigue abierta (la misma alerta que ve el admin). Se quitan de su pantalla cuando el supervisor/admin la cierra.
--   2. Aviso push tipo 'patrol_alarm' (la app nueva lo hace sonar como alarma hasta que se abre; un APK viejo lo
--      muestra como aviso normal):
--        a) a la MITAD del plazo, solo si no ha marcado NINGÚN punto ("Ronda sin empezar"); con algún punto sigue el
--           recordatorio normal de siempre;
--        b) al vencer: "Ronda no hecha", solo al guarda que sigue a cargo (si ya entregó, no se le despierta).
--   3. public.patrol_missed_seen: al abrir la app con la ronda no hecha a la vista, queda anotado en la alerta
--      "el guarda vio el aviso HH:MM", para que el supervisor sepa si ya despertó. NO es una respuesta: no detiene
--      ni reinicia la escalera.
-- Escalera (sin cambios, ya existía): la alerta "Ronda no hecha" llega al supervisor del sitio al nacer
-- (alert_notify) y si nadie la toma en alert_escalation_minutes (15 de fábrica) pasa al admin y a monitoreo
-- (case_escalate_tick). Dos seguidas = roja. No toca pánico, turnos, ni el núcleo de alertas.

alter table public.patrol_rounds
  add column if not exists alarm_seen_at timestamptz;   -- el guarda abrió la app con la ronda no hecha a la vista

-- ---------- Alarma al guarda cuando la ronda vence sin hacer ----------
create or replace function private.patrol_alarm_missed(p_round uuid, p_when text, p_scanned int, p_total int)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  r public.patrol_rounds%rowtype;
  v_zone text;
  u uuid;
begin
  begin
    select * into r from public.patrol_rounds where id = p_round;
    if not found then return; end if;
    select name into v_zone from public.site_posts where id = r.post_id;
    for u in
      -- Sitio sin zonas: el guarda de la ronda, solo si sigue con un puesto del sitio (no despertar a quien ya salió).
      select h.guard_id from private.post_holders(r.site_id) h
       where (not r.zoned or r.post_id is null) and h.guard_id = r.guard_id and not h.stale
      union
      select x.person_id from private.patrol_people(r.site_id, r.post_id) x where r.zoned and r.post_id is not null
    loop
      perform private.push_enqueue(u, r.company_id, 'patrol_alarm',
        'RONDA NO HECHA' || coalesce(' · ' || v_zone, ''),
        'Ronda de ' || p_when || ' · ' || p_scanned || ' de ' || p_total || ' puntos. Su supervisor ya recibió la alerta. Abra la app.',
        'patrol:' || r.id || ':vencida',
        jsonb_build_object('site_id', r.site_id, 'round_id', r.id), interval '30 minutes');
    end loop;
  exception when others then
    raise warning 'patrol_alarm_missed: %', sqlerrm;   -- un aviso que no sale nunca impide cerrar la ronda
  end;
end $$;
revoke execute on function private.patrol_alarm_missed(uuid, text, int, int) from public, anon, authenticated;

-- ---------- Rondas no hechas que el guarda debe ver (misma alerta que ve el admin) ----------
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
                   'red', exists (select 1 from public.alerts a2 where a2.source = 'round'
                                    and a2.source_id = md5(r.id::text || '|red')::uuid and a2.case_state <> 'closed'
                                    and a2.resolved_at is null)) as m
            from public.patrol_rounds r
            join public.alerts a on a.source = 'round' and a.source_id = r.id
           where r.site_id = p_site and r.status = 'missed' and r.guard_id = (select auth.uid())
             and r.expires_at > now() - interval '12 hours'
             and a.case_state <> 'closed' and a.resolved_at is null
           order by r.due_at desc
           limit 5) q
$$;
revoke execute on function private.patrol_my_missed(uuid) from public, anon, authenticated;

-- ---------- El guarda vio la ronda no hecha (se anota; no cuenta como respuesta) ----------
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
   where source = 'round' and source_id = p_round and case_state <> 'closed' and resolved_at is null;
  return true;
end $$;
revoke execute on function public.patrol_missed_seen(uuid) from public, anon;
grant execute on function public.patrol_missed_seen(uuid) to authenticated;

-- ---------- Aviso push al guarda: a la mitad, sin ningún punto, suena como alarma ----------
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
    select count(*) into v_left from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_left = 0 then return; end if;
    -- A la mitad del plazo SIN ningún punto marcado: suena como alarma (el guarda puede estar dormido).
    select count(*) into v_total from private.patrol_round_point_ids(r.id);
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
revoke execute on function private.patrol_schedule_one(uuid, uuid, boolean), private.patrol_notify(uuid, boolean)
  from public, anon, authenticated;

-- ---------- Tarea programada: igual que PR 140 + alarma al guarda al vencer ----------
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
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (r.company_id, r.site_id, r.guard_id, 'round', r.id, 'orange',
            v_title || coalesce(' · ' || v_zone, ''),
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, '') ||
            coalesce(' · escanearon: ' || v_by, '') ||
            coalesce(' · relevo: ' || v_relay, '') ||
            case when r.extended_min > 0 then ' · plazo alargado ' || r.extended_min || ' min por relevo' else '' end ||
            case when r.held_at is not null then ' · esperó a que el teléfono volviera a reportar' else '' end)
    on conflict (source, source_id) do nothing;
    v_missed := v_missed + 1;
    -- Al guarda a cargo: alarma "Ronda no hecha" que suena hasta que abra la app (su supervisor ya tiene la alerta).
    perform private.patrol_alarm_missed(r.id, v_when, v_scanned, v_total);
    -- Dos rondas seguidas sin hacer en la misma zona: roja.
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and post_id is not distinct from r.post_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    if v_prev = 'missed' then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (r.company_id, r.site_id, r.guard_id, 'round', md5(r.id::text || '|red')::uuid, 'red',
              'Dos rondas seguidas sin hacer' || coalesce(' · ' || v_zone, ''),
              'Última ronda: ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos')
      on conflict (source, source_id) do nothing;
    end if;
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
revoke execute on function private.patrol_tick() from public, anon, authenticated;


-- ---------- Guarda: ronda abierta + rondas no hechas con su alerta abierta ----------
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
    'others', case when r.zoned then coalesce((
      select jsonb_agg(jsonb_build_object('h', md5(p.code), 'post', coalesce(sp.name, 'Todo el sitio')))
        from public.patrol_points p left join public.site_posts sp on sp.id = p.post_id
       where p.site_id = p_site and p.active and p.id not in (select private.patrol_round_point_ids(r.id))), '[]'::jsonb)
      else '[]'::jsonb end));
end $$;
