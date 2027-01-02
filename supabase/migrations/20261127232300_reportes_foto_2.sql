-- Reportes de punto con foto, fase 1 (2/3): funciones.
-- Aditivo. Hora local de los ajustes (descanso, límite diario): America/Guatemala.
--
-- Ciclo de un aviso programado:
--   el servidor sortea notify_at dentro del intervalo [min_gap, max_gap] (en descanso: [0.75, 1] × rest_gap)
--   → el guarda lo ve desde notify_at (photo_guard_tasks) → tiene response_minutes para la foto
--   → si no la manda, la tarea programada (pg_cron, 3/3) la vence y crea alerta naranja.
-- Un ingreso/salida en curso alarga el plazo una vez (entry_paused). "Posponer" tiene límite por 12 h.

-- ---------- Auxiliares ----------
create or replace function private.photo_tz() returns text
language sql immutable set search_path = '' as $$ select 'America/Guatemala'::text $$;

create or replace function private.photo_in_rest(p public.photo_settings, p_at timestamptz)
returns boolean
language sql stable set search_path = '' as $$
  select coalesce(p.rest_enabled and p.rest_from is not null and p.rest_to is not null and (
    case when p.rest_from < p.rest_to
      then (p_at at time zone private.photo_tz())::time >= p.rest_from
       and (p_at at time zone private.photo_tz())::time <  p.rest_to
      else (p_at at time zone private.photo_tz())::time >= p.rest_from
        or (p_at at time zone private.photo_tz())::time <  p.rest_to
    end), false)
$$;

-- Próximo fin del descanso después de p_at.
create or replace function private.photo_rest_end(p public.photo_settings, p_at timestamptz)
returns timestamptz
language sql stable set search_path = '' as $$
  select case
    when ((p_at at time zone private.photo_tz())::date + p.rest_to) at time zone private.photo_tz() > p_at
      then ((p_at at time zone private.photo_tz())::date + p.rest_to) at time zone private.photo_tz()
    else ((p_at at time zone private.photo_tz())::date + 1 + p.rest_to) at time zone private.photo_tz()
  end
$$;

-- Guarda de turno en el sitio: el último que recibió un puesto y no lo ha entregado.
create or replace function private.photo_duty(p_site uuid)
returns table (guard_id uuid, since timestamptz)
language sql stable security definer set search_path = '' as $$
  select l.actor_id, l.created_at
  from (select distinct on (h.post_id) h.post_id, h.kind, h.actor_id, h.created_at
        from public.post_handovers h
        where h.site_id = p_site and h.kind in ('reception', 'delivery')
          and h.created_at > now() - interval '15 days'
        order by h.post_id, h.created_at desc, h.id desc) l
  join public.site_posts sp on sp.id = l.post_id and sp.active
  where l.kind = 'reception'
  order by l.created_at desc
  limit 1
$$;

-- Punto a pedir: el que lleva más tiempo sin foto (empates al azar).
create or replace function private.photo_pick_point(p_site uuid)
returns uuid
language sql volatile security definer set search_path = '' as $$
  select p.id from public.photo_points p
  where p.site_id = p_site and p.active
  order by (select max(t.done_at) from public.photo_tasks t where t.point_id = p.id and t.status = 'done')
           asc nulls first, random()
  limit 1
$$;

create or replace function private.photo_distance(p_lat1 double precision, p_lng1 double precision,
                                                  p_lat2 double precision, p_lng2 double precision)
returns real
language sql immutable set search_path = '' as $$
  select case when p_lat1 is null or p_lng1 is null or p_lat2 is null or p_lng2 is null then null
  else (2 * 6371000 * asin(sqrt(
          power(sin(radians(p_lat2 - p_lat1) / 2), 2)
        + cos(radians(p_lat1)) * cos(radians(p_lat2)) * power(sin(radians(p_lng2 - p_lng1) / 2), 2))))::real end
$$;

-- Crea el próximo aviso programado del sitio si toca. Idempotente (índice único parcial).
create or replace function private.photo_schedule(p_site uuid)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.photo_settings%rowtype;
  v_guard uuid;
  v_point uuid;
  v_rest boolean;
  v_gap double precision;
  v_notify timestamptz;
  v_id uuid;
begin
  select ps.* into s from public.photo_settings ps
  join public.sites st on st.id = ps.site_id and st.active
  where ps.site_id = p_site and ps.enabled;
  if not found then return null; end if;
  if exists (select 1 from public.photo_tasks t
             where t.site_id = p_site and t.kind = 'scheduled' and t.status = 'pending') then
    return null;
  end if;
  select d.guard_id into v_guard from private.photo_duty(p_site) d;
  if v_guard is null then return null; end if;
  v_point := private.photo_pick_point(p_site);
  if v_point is null then return null; end if;

  v_rest := private.photo_in_rest(s, now());
  if v_rest then
    v_gap := s.rest_gap_minutes * (0.75 + random() * 0.25);
  else
    v_gap := s.min_gap_minutes + random() * (s.max_gap_minutes - s.min_gap_minutes);
  end if;
  v_notify := now() + make_interval(secs => v_gap * 60);

  insert into public.photo_tasks (company_id, site_id, point_id, kind, guard_id, notify_at, expires_at, in_rest)
  values (s.company_id, p_site, v_point, 'scheduled', v_guard, v_notify,
          v_notify + make_interval(mins => s.response_minutes),
          private.photo_in_rest(s, v_notify))
  on conflict (site_id) where kind = 'scheduled' and status = 'pending' do nothing
  returning id into v_id;
  return v_id;
end $$;

-- ---------- Guarda ----------
create or replace function private.photo_guard_site(p_site uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(private.user_role() = 'guard' and exists (
    select 1 from public.guard_sites gs join public.sites s on s.id = gs.site_id and s.active
    where gs.site_id = p_site and gs.guard_id = (select auth.uid()) and gs.active), false)
$$;

create or replace function private.photo_postpones_left(s public.photo_settings)
returns integer
language sql stable security definer set search_path = '' as $$
  select greatest(0, s.postpones_per_12h - coalesce((
    select sum(t.postponed_count)::int from public.photo_tasks t
    where t.site_id = s.site_id and t.notify_at > now() - interval '12 hours'), 0))
$$;

-- Avisos que el guarda debe atender ahora. No revela cuándo llega el siguiente.
create or replace function public.photo_guard_tasks(p_site uuid)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.photo_settings%rowtype;
begin
  if not private.photo_guard_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.photo_settings where site_id = p_site;
  if not found or not s.enabled then
    -- Las solicitudes del cliente pueden llegar aunque los avisos programados estén apagados.
    if not exists (select 1 from public.photo_tasks t where t.site_id = p_site and t.status = 'pending') then
      return jsonb_build_object('enabled', false, 'server_time', now(), 'tasks', '[]'::jsonb);
    end if;
  else
    perform private.photo_schedule(p_site);   -- respaldo si la tarea programada no corrió
  end if;
  return jsonb_build_object(
    'enabled', coalesce(s.enabled, false),
    'server_time', now(),
    'in_rest', case when s.site_id is null then false else private.photo_in_rest(s, now()) end,
    'postpones_left', case when s.site_id is null then 0 else private.photo_postpones_left(s) end,
    'postpone_minutes', coalesce(s.postpone_minutes, 10),
    'tasks', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id, 'kind', t.kind, 'point_id', t.point_id, 'point', p.name,
        'instructions', p.instructions, 'note', t.note,
        'requested_by', c.full_name,
        'notify_at', t.notify_at, 'expires_at', t.expires_at,
        'postponed_count', t.postponed_count,
        'path', t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg')
        order by t.expires_at)
      from public.photo_tasks t
      join public.photo_points p on p.id = t.point_id
      left join public.site_contacts c on c.id = t.requested_for
      where t.site_id = p_site and t.status = 'pending' and t.notify_at <= now()), '[]'::jsonb));
end $$;

-- Foto enviada. Idempotente por tarea. La foto debe estar ya en el almacenamiento.
-- p_issue: si el guarda ve algo raro en el punto, queda como novedad y la foto se conserva.
create or replace function public.photo_submit(p_task uuid, p_lat double precision default null,
                                               p_lng double precision default null, p_issue text default null,
                                               p_happened_at timestamptz default null, p_device_id uuid default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  t public.photo_tasks%rowtype;
  v_site public.sites%rowtype;
  v_point text;
  v_path text;
  v_at timestamptz := private.device_time(p_happened_at);
  v_issue text := nullif(btrim(coalesce(p_issue, '')), '');
  v_log uuid;
begin
  select * into t from public.photo_tasks where id = p_task for update;
  if not found or not private.photo_guard_site(t.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if t.status = 'done' then
    return jsonb_build_object('status', 'done', 'late', t.done_at > t.expires_at);
  end if;
  v_path := t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg';
  if not exists (select 1 from storage.objects o where o.bucket_id = 'photo_reports' and o.name = v_path) then
    raise exception 'la foto no se ha subido' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = t.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = t.site_id;
  select name into v_point from public.photo_points where id = t.point_id;

  if v_issue is not null then
    v_log := gen_random_uuid();
    insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at, offline, device_id)
    values (v_log, t.company_id, t.site_id, v_uid, 'novedad',
            left('Reporte con foto · ' || v_point || ': ' || v_issue, 2000),
            v_at, private.is_offline(p_happened_at), p_device_id);
  end if;

  update public.photo_tasks
     set status = 'done', done_at = v_at, done_by = v_uid, photo_path = v_path,
         photo_lat = p_lat, photo_lng = p_lng,
         photo_distance_m = private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng),
         offline = private.is_offline(p_happened_at), device_id = p_device_id,
         log_id = coalesce(v_log, log_id), keep = keep or v_log is not null,
         response_note = coalesce(left(v_issue, 500), response_note),
         closed_at = now()
   where id = p_task;

  -- Se tomó a tiempo pero llegó tarde por falta de señal: la alerta queda resuelta sola.
  if t.status = 'expired' and v_at <= t.expires_at then
    update public.alerts
       set reviewed_at = now(), review_outcome = 'justified',
           review_note = 'La foto se tomó a tiempo y llegó tarde (sin señal).'
     where source = 'photo' and source_id = p_task and reviewed_at is null;
  end if;
  return jsonb_build_object('status', 'done', 'late', v_at > t.expires_at);
end $$;

-- "Estoy atendiendo, posponer". p_count = cuántas veces la había visto pospuesta el teléfono
-- (si la cola reenvía, no se pospone dos veces).
create or replace function public.photo_postpone(p_task uuid, p_count smallint default 0)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  t public.photo_tasks%rowtype;
  s public.photo_settings%rowtype;
begin
  select * into t from public.photo_tasks where id = p_task for update;
  if not found or not private.photo_guard_site(t.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if t.status <> 'pending' then
    raise exception 'este aviso ya se cerró' using errcode = '22023';
  end if;
  if t.postponed_count > coalesce(p_count, 0) then
    return jsonb_build_object('expires_at', t.expires_at, 'postponed_count', t.postponed_count);
  end if;
  select * into s from public.photo_settings where site_id = t.site_id;
  if not found then
    s.postpone_minutes := 10; s.postpones_per_12h := 2; s.site_id := t.site_id;
  end if;
  if private.photo_postpones_left(s) <= 0 then
    raise exception 'ya no puedes posponer más en este turno' using errcode = '22023';
  end if;
  update public.photo_tasks
     set expires_at = greatest(expires_at, now()) + make_interval(mins => s.postpone_minutes),
         postponed_count = postponed_count + 1
   where id = p_task
   returning * into t;
  return jsonb_build_object('expires_at', t.expires_at, 'postponed_count', t.postponed_count);
end $$;

-- "No puedo salir ahora (solo en garita)". Queda registrado; en avisos programados, alerta amarilla.
create or replace function public.photo_cannot_leave(p_task uuid, p_note text default null,
                                                     p_happened_at timestamptz default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  t public.photo_tasks%rowtype;
  v_point text;
begin
  select * into t from public.photo_tasks where id = p_task for update;
  if not found or not private.photo_guard_site(t.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if t.status in ('cannot_leave', 'done') then
    return jsonb_build_object('status', t.status);
  end if;
  if t.status <> 'pending' then
    raise exception 'este aviso ya se cerró' using errcode = '22023';
  end if;
  update public.photo_tasks
     set status = 'cannot_leave', done_by = v_uid, done_at = private.device_time(p_happened_at),
         response_note = coalesce(left(nullif(btrim(coalesce(p_note, '')), ''), 500), 'No puedo salir ahora (solo en garita)'),
         offline = private.is_offline(p_happened_at), closed_at = now()
   where id = p_task;
  select name into v_point from public.photo_points where id = t.point_id;
  if t.kind = 'scheduled' then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (t.company_id, t.site_id, v_uid, 'photo', p_task, 'yellow', 'No pudo salir a tomar la foto',
            v_point || coalesce(' · ' || nullif(btrim(coalesce(p_note, '')), ''), ''))
    on conflict (source, source_id) do nothing;
  end if;
  return jsonb_build_object('status', 'cannot_leave');
end $$;

-- ---------- Admin / supervisor ----------
create or replace function private.photo_manages_site(p_site uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select private.is_admin_of(s.company_id)
                       or (private.user_role() = 'supervisor' and private.sees_site(s.id))
                   from public.sites s where s.id = p_site), false)
$$;

create or replace function public.save_photo_settings(p_site uuid, p_data jsonb)
returns public.photo_settings
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  old public.photo_settings%rowtype;
  s public.photo_settings%rowtype;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  insert into public.photo_settings (site_id, company_id) values (p_site, v_company)
  on conflict (site_id) do nothing;
  select * into old from public.photo_settings where site_id = p_site for update;
  p_data := coalesce(p_data, '{}'::jsonb);

  update public.photo_settings set
    enabled = coalesce((p_data->>'enabled')::boolean, enabled),
    min_gap_minutes = coalesce((p_data->>'min_gap_minutes')::smallint, min_gap_minutes),
    max_gap_minutes = coalesce((p_data->>'max_gap_minutes')::smallint, max_gap_minutes),
    response_minutes = coalesce((p_data->>'response_minutes')::smallint, response_minutes),
    postpone_minutes = coalesce((p_data->>'postpone_minutes')::smallint, postpone_minutes),
    postpones_per_12h = coalesce((p_data->>'postpones_per_12h')::smallint, postpones_per_12h),
    rest_enabled = coalesce((p_data->>'rest_enabled')::boolean, rest_enabled),
    rest_from = case when p_data ? 'rest_from' then (p_data->>'rest_from')::time else rest_from end,
    rest_to = case when p_data ? 'rest_to' then (p_data->>'rest_to')::time else rest_to end,
    rest_gap_minutes = coalesce((p_data->>'rest_gap_minutes')::smallint, rest_gap_minutes),
    rest_wake_allowed = coalesce((p_data->>'rest_wake_allowed')::boolean, rest_wake_allowed),
    requests_per_day = coalesce((p_data->>'requests_per_day')::smallint, requests_per_day),
    request_minutes = coalesce((p_data->>'request_minutes')::smallint, request_minutes),
    updated_at = now(), updated_by = (select auth.uid())
  where site_id = p_site
  returning * into s;

  if s.enabled and not old.enabled then
    update public.photo_settings set enabled_at = now() where site_id = p_site returning * into s;
  end if;
  -- Cambió el horario: el aviso programado que aún no sale se vuelve a sortear.
  if not s.enabled or s.min_gap_minutes <> old.min_gap_minutes or s.max_gap_minutes <> old.max_gap_minutes
     or s.rest_enabled <> old.rest_enabled or s.rest_from is distinct from old.rest_from
     or s.rest_to is distinct from old.rest_to or s.rest_gap_minutes <> old.rest_gap_minutes then
    update public.photo_tasks set status = 'cancelled', closed_at = now()
     where site_id = p_site and kind = 'scheduled' and status = 'pending' and notify_at > now();
  end if;
  if s.enabled then
    perform private.photo_schedule(p_site);
  end if;

  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'photo_settings_saved',
          p_site::text || ' · ' || case when s.enabled then 'activado' else 'apagado' end);
  return s;
exception when check_violation then
  raise exception 'ajustes inválidos: revisa los minutos y el horario de descanso' using errcode = '22023';
end $$;

-- p_points: [{id?, name, instructions?, active?}] en el orden que se muestran. Nunca se borra un punto.
create or replace function public.save_photo_points(p_site uuid, p_points jsonb)
returns setof public.photo_points
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  v_item jsonb;
  v_i int := 0;
  v_id uuid;
  v_name text;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_points, 'null'::jsonb)) <> 'array' or jsonb_array_length(p_points) > 30 then
    raise exception 'lista de puntos inválida (máximo 30)' using errcode = '22023';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  for v_item in select * from jsonb_array_elements(p_points) loop
    v_i := v_i + 1;
    v_name := nullif(btrim(coalesce(v_item->>'name', '')), '');
    if v_name is null or length(v_name) < 2 then
      raise exception 'cada punto necesita un nombre' using errcode = '22023';
    end if;
    v_id := private.try_uuid(v_item->>'id');
    if v_id is not null and exists (select 1 from public.photo_points where id = v_id and site_id = p_site) then
      update public.photo_points
         set name = left(v_name, 80),
             instructions = left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300),
             active = coalesce((v_item->>'active')::boolean, true),
             sort_order = v_i
       where id = v_id;
    else
      insert into public.photo_points (company_id, site_id, name, instructions, sort_order, active)
      values (v_company, p_site, left(v_name, 80),
              left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300), v_i,
              coalesce((v_item->>'active')::boolean, true));
    end if;
  end loop;
  -- Un aviso abierto sobre un punto desactivado se cancela (salvo que ya esté a la vista del guarda).
  update public.photo_tasks t set status = 'cancelled', closed_at = now()
   from public.photo_points p
   where p.id = t.point_id and t.site_id = p_site and not p.active
     and t.status = 'pending' and t.notify_at > now();
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'photo_points_saved', p_site::text || ' · ' || v_i::text || ' puntos');
  return query select * from public.photo_points where site_id = p_site order by sort_order, created_at;
end $$;

-- Solicitud de foto en nombre de un contacto autorizado del cliente (site_contacts).
create or replace function public.photo_request(p_site uuid, p_point uuid, p_contact uuid, p_note text default null)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.photo_settings%rowtype;
  v_guard uuid;
  v_today int;
  v_notify timestamptz := now();
  v_rest boolean := false;
  v_id uuid;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.photo_settings where site_id = p_site;
  if not found or s.requests_per_day = 0 then
    raise exception 'este sitio no acepta solicitudes de foto' using errcode = '22023';
  end if;
  if not exists (select 1 from public.photo_points where id = p_point and site_id = p_site and active) then
    raise exception 'punto inválido' using errcode = '22023';
  end if;
  if not exists (select 1 from public.site_contacts where id = p_contact and site_id = p_site and active) then
    raise exception 'solo un contacto autorizado del sitio puede pedir fotos' using errcode = '42501';
  end if;
  select count(*) into v_today from public.photo_tasks
   where site_id = p_site and kind = 'request'
     and (created_at at time zone private.photo_tz())::date = (now() at time zone private.photo_tz())::date;
  if v_today >= s.requests_per_day then
    raise exception 'se alcanzó el límite de % solicitudes por día en este sitio', s.requests_per_day using errcode = '22023';
  end if;
  select d.guard_id into v_guard from private.photo_duty(p_site) d;
  if v_guard is null then
    raise exception 'no hay guarda de turno en este sitio' using errcode = '22023';
  end if;
  if private.photo_in_rest(s, now()) and not s.rest_wake_allowed then
    v_rest := true;
    v_notify := private.photo_rest_end(s, now());
  end if;
  insert into public.photo_tasks (company_id, site_id, point_id, kind, guard_id, notify_at, expires_at,
                                  in_rest, note, requested_by, requested_for)
  values (s.company_id, p_site, p_point, 'request', v_guard, v_notify,
          v_notify + make_interval(mins => s.request_minutes), v_rest,
          left(nullif(btrim(coalesce(p_note, '')), ''), 300), (select auth.uid()), p_contact)
  returning id into v_id;
  insert into public.audit_log (company_id, actor, action, detail)
  values (s.company_id, (select auth.uid()), 'photo_requested', p_site::text || ' · ' || v_id::text);
  return v_id;
end $$;

-- Estado por sitio para el panel: "último reporte hace X", calculado al leer (respaldo si el cron falla).
create or replace function public.photo_overview(p_company uuid default null)
returns table (site_id uuid, site_name text, enabled boolean, on_duty boolean, guard_name text,
               last_report_at timestamptz, minutes_since integer, limit_minutes integer,
               level text, in_rest boolean, pending integer, points integer)
language sql stable security definer set search_path = '' as $$
  with base as (
    select st.id, st.name, ps, d.guard_id, d.since,
           (select max(t.done_at) from public.photo_tasks t where t.site_id = st.id and t.status = 'done') as last_done
    from public.photo_settings ps
    join public.sites st on st.id = ps.site_id and st.active
    left join lateral private.photo_duty(st.id) d on true
    where st.company_id = coalesce(p_company, private.user_company())
      and private.photo_manages_site(st.id)
  )
  select b.id, b.name, (b.ps).enabled, b.guard_id is not null, g.full_name,
         b.last_done,
         case when b.guard_id is null then null else
           (extract(epoch from now() - greatest(b.last_done, (b.ps).enabled_at, b.since)) / 60)::int end,
         (case when private.photo_in_rest(b.ps, now()) then (b.ps).rest_gap_minutes else (b.ps).max_gap_minutes end
          + (b.ps).response_minutes)::int,
         case
           when not (b.ps).enabled or b.guard_id is null then 'off'
           when now() - greatest(b.last_done, (b.ps).enabled_at, b.since)
                > make_interval(mins => 2 * (case when private.photo_in_rest(b.ps, now()) then (b.ps).rest_gap_minutes
                                                  else (b.ps).max_gap_minutes end) + (b.ps).response_minutes) then 'red'
           when now() - greatest(b.last_done, (b.ps).enabled_at, b.since)
                > make_interval(mins => (case when private.photo_in_rest(b.ps, now()) then (b.ps).rest_gap_minutes
                                              else (b.ps).max_gap_minutes end) + (b.ps).response_minutes) then 'orange'
           else 'ok' end,
         private.photo_in_rest(b.ps, now()),
         (select count(*)::int from public.photo_tasks t
           where t.site_id = b.id and t.status = 'pending' and t.notify_at <= now()),
         (select count(*)::int from public.photo_points p where p.site_id = b.id and p.active)
  from base b
  left join public.profiles g on g.id = b.guard_id
  order by b.name
$$;

-- ---------- Permisos de ejecución ----------
revoke execute on function public.photo_guard_tasks(uuid), public.photo_submit(uuid, double precision, double precision, text, timestamptz, uuid),
  public.photo_postpone(uuid, smallint), public.photo_cannot_leave(uuid, text, timestamptz),
  public.save_photo_settings(uuid, jsonb), public.save_photo_points(uuid, jsonb),
  public.photo_request(uuid, uuid, uuid, text), public.photo_overview(uuid)
  from public, anon;
grant execute on function public.photo_guard_tasks(uuid), public.photo_submit(uuid, double precision, double precision, text, timestamptz, uuid),
  public.photo_postpone(uuid, smallint), public.photo_cannot_leave(uuid, text, timestamptz),
  public.save_photo_settings(uuid, jsonb), public.save_photo_points(uuid, jsonb),
  public.photo_request(uuid, uuid, uuid, text), public.photo_overview(uuid)
  to authenticated;
