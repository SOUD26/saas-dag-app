-- Pedir foto en cualquier sitio, sin depender de los puntos de las rondas con foto.
-- El límite por día aplica solo a solicitudes en nombre del cliente.
-- Quién puede pedirla: administrador, supervisor del sitio (con su propio usuario) o, en nombre del
-- cliente, un contacto autorizado (opcional). Queda registrado quién la pidió.
-- El lugar puede ser un punto existente o texto libre ("de X lugar"): el texto libre crea un punto
-- "suelto" (adhoc, inactivo) para no tocar el resto de las funciones; nunca entra en los avisos al azar
-- ni en la lista de puntos del sitio. Un sitio sin ajustes de fotos también puede recibir solicitudes.

alter table public.photo_points add column if not exists adhoc boolean not null default false;

-- Quién la pidió, para el guarda, la bitácora y los avisos.
create or replace function private.photo_asker_name(p_task uuid)
returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(c.full_name, pr.full_name)
  from public.photo_tasks t
  left join public.site_contacts c on c.id = t.requested_for
  left join public.profiles pr on pr.id = t.requested_by
  where t.id = p_task and t.kind = 'request'
$$;

create or replace function private.photo_asker(p_task uuid)
returns text
language sql stable security definer set search_path = '' as $$
  select 'solicitud de ' || coalesce(
           case when t.requested_for is not null then c.full_name || ' (cliente)' end,
           pr.full_name || ' (' || case pr.role when 'supervisor' then 'supervisor'
                                                 when 'monitoreo' then 'monitoreo'
                                                 else 'administrador' end || ')',
           'la central')
  from public.photo_tasks t
  left join public.site_contacts c on c.id = t.requested_for
  left join public.profiles pr on pr.id = t.requested_by
  where t.id = p_task and t.kind = 'request'
$$;

-- Funciones con el texto "quién la pidió" (copias de la definición vigente + cambios mínimos).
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
   where p.id = t.point_id and t.site_id = p_site and not p.active and not p.adhoc
     and t.status = 'pending' and t.notify_at > now();
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'photo_points_saved', p_site::text || ' · ' || v_i::text || ' puntos');
  return query select * from public.photo_points where site_id = p_site and not adhoc order by sort_order, created_at;
end $$;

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
        'requested_by', private.photo_asker_name(t.id),
        'notify_at', t.notify_at, 'expires_at', t.expires_at,
        'postponed_count', t.postponed_count,
        'path', t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg')
        order by t.expires_at)
      from public.photo_tasks t
      join public.photo_points p on p.id = t.point_id
      left join public.site_contacts c on c.id = t.requested_for
      where t.site_id = p_site and t.status = 'pending' and t.notify_at <= now()), '[]'::jsonb));
end $$;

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
  v_dist real;
  v_far boolean;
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

  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_far := v_dist is not null and v_dist > greatest(coalesce(v_site.radius_m, 100) * 2, 300);
  -- Todo reporte queda en la bitácora (reemplaza al grupo de WhatsApp); con novedad, la foto se conserva.
  v_log := gen_random_uuid();
  insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at, offline, device_id)
  values (v_log, t.company_id, t.site_id, v_uid, case when v_issue is null then 'sin_novedad' else 'novedad' end,
          left('Reporte con foto · ' || v_point ||
               case when t.kind = 'request' then ' (' || coalesce(private.photo_asker(t.id), 'solicitud') || ')' else '' end ||
               case when v_issue is null then ' · sin novedad' else ': ' || v_issue end ||
               case when v_far then ' · tomada a ' || private.photo_dist_text(v_dist) || ' del sitio' else '' end, 2000),
          v_at, private.is_offline(p_happened_at), p_device_id);
  if v_far then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (t.company_id, t.site_id, v_uid, 'photo', md5(p_task::text || '|far')::uuid, 'orange',
            'Foto tomada fuera del sitio',
            v_point || ' · a ' || private.photo_dist_text(v_dist) || ' del sitio (perímetro ' || coalesce(v_site.radius_m, 100) || ' m)')
    on conflict (source, source_id) do nothing;
  end if;

  update public.photo_tasks
     set status = 'done', done_at = v_at, done_by = v_uid, photo_path = v_path,
         photo_lat = p_lat, photo_lng = p_lng,
         photo_distance_m = v_dist,
         offline = private.is_offline(p_happened_at), device_id = p_device_id,
         log_id = coalesce(v_log, log_id), keep = keep or v_issue is not null,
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

create or replace function private.photo_task_log() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_point text;
begin
  if new.status is not distinct from old.status or new.status not in ('expired', 'cannot_leave') then
    return null;
  end if;
  select name into v_point from public.photo_points where id = new.point_id;
  insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at)
  values (gen_random_uuid(), new.company_id, new.site_id,
          case when new.status = 'cannot_leave' then new.done_by end, 'novedad',
          left('Reporte con foto · ' || coalesce(v_point, 'punto') ||
               case when new.kind = 'request' then ' (' || coalesce(private.photo_asker(new.id), 'solicitud') || ')' else '' end ||
               case when new.status = 'expired' then ': no se envió a tiempo'
                    else ': no pudo salir' || coalesce(' — ' || new.response_note, '') end, 2000),
          coalesce(case when new.status = 'cannot_leave' then new.done_at end, now()));
  return null;
end $$;

create or replace function private.photo_notify_one(p_task uuid)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_guard uuid;
  v_mins int;
begin
  select pt.*, pp.name as point_name, pp.instructions, sc.full_name as contact_name
    into t
    from public.photo_tasks pt
    join public.photo_points pp on pp.id = pt.point_id
    left join public.site_contacts sc on sc.id = pt.requested_for
   where pt.id = p_task and pt.status = 'pending' and pt.notify_at <= now() and pt.notified_at is null
   for update of pt;
  if not found then return; end if;
  select d.guard_id into v_guard from private.photo_duty(t.site_id) d;
  v_guard := coalesce(v_guard, t.guard_id);
  v_mins := greatest(1, ceil(extract(epoch from t.expires_at - now()) / 60)::int);
  if t.kind = 'request' then
    perform private.push_enqueue(v_guard, t.company_id, 'photo_request', 'Piden foto: ' || t.point_name,
      coalesce(private.photo_asker_name(t.id), 'La central') || coalesce(': "' || t.note || '"', '') || ' · tiene ' || v_mins || ' min',
      'photo:' || t.id, jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
  else
    perform private.push_enqueue(v_guard, t.company_id, 'photo', 'Foto: ' || t.point_name,
      'Tiene ' || v_mins || ' min.' || coalesce(' ' || t.instructions, ''),
      'photo:' || t.id, jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
  end if;
  update public.photo_tasks set notified_at = now() where id = p_task;
end $$;

-- Solicitud de foto. p_point = punto existente, o p_place = lugar libre. p_contact solo si la pide
-- el cliente (opcional). Quien la crea es el usuario con sesión (administrador o supervisor).
drop function if exists public.photo_request(uuid, uuid, uuid, text);
create or replace function public.photo_request(p_site uuid, p_point uuid default null, p_place text default null,
                                                p_contact uuid default null, p_note text default null)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.photo_settings%rowtype;
  v_company uuid;
  v_guard uuid;
  v_today int;
  v_notify timestamptz := now();
  v_rest boolean := false;
  v_id uuid;
  v_point uuid := p_point;
  v_place text := left(nullif(btrim(coalesce(p_place, '')), ''), 80);
  v_limit int;
  v_minutes int;
  v_has boolean;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site and active;
  if v_company is null then
    raise exception 'sitio inválido' using errcode = '22023';
  end if;
  select * into s from public.photo_settings where site_id = p_site;
  v_has := found;
  if v_has then
    v_limit := s.requests_per_day; v_minutes := s.request_minutes;
  else
    v_limit := 3; v_minutes := 15;     -- valores por defecto de photo_settings
  end if;
  -- El límite diario protege al guarda de pedidos del cliente; administrador y supervisor no tienen tope.
  if p_contact is not null and v_limit = 0 then
    raise exception 'este sitio no acepta solicitudes del cliente (Reportes con foto > Ajustes)' using errcode = '22023';
  end if;
  if p_contact is not null and not exists (
       select 1 from public.site_contacts where id = p_contact and site_id = p_site and active) then
    raise exception 'ese contacto no está autorizado en este sitio' using errcode = '42501';
  end if;
  if v_point is not null then
    if not exists (select 1 from public.photo_points where id = v_point and site_id = p_site and (active or adhoc)) then
      raise exception 'punto inválido' using errcode = '22023';
    end if;
  else
    if v_place is null or length(v_place) < 2 then
      raise exception 'escribe el lugar a fotografiar (mínimo 2 letras)' using errcode = '22023';
    end if;
    select id into v_point from public.photo_points
     where site_id = p_site and adhoc and lower(name) = lower(v_place) limit 1;
    if v_point is null then
      insert into public.photo_points (company_id, site_id, name, active, adhoc, sort_order)
      values (v_company, p_site, v_place, false, true, 0) returning id into v_point;
    end if;
  end if;
  select count(*) into v_today from public.photo_tasks
   where site_id = p_site and kind = 'request'
     and (created_at at time zone private.photo_tz())::date = (now() at time zone private.photo_tz())::date;
  if p_contact is not null and v_today >= v_limit then
    raise exception 'se alcanzó el límite de % solicitudes por día en este sitio', v_limit using errcode = '22023';
  end if;
  select d.guard_id into v_guard from private.photo_duty(p_site) d;
  if v_guard is null then
    raise exception 'no hay guarda de turno en este sitio ahora; la solicitud no tendría a quién llegar' using errcode = '22023';
  end if;
  if v_has and private.photo_in_rest(s, now()) and not s.rest_wake_allowed then
    v_rest := true;
    v_notify := private.photo_rest_end(s, now());
  end if;
  insert into public.photo_tasks (company_id, site_id, point_id, kind, guard_id, notify_at, expires_at,
                                  in_rest, note, requested_by, requested_for)
  values (v_company, p_site, v_point, 'request', v_guard, v_notify,
          v_notify + make_interval(mins => v_minutes), v_rest,
          left(nullif(btrim(coalesce(p_note, '')), ''), 300), (select auth.uid()), p_contact)
  returning id into v_id;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'photo_requested',
          p_site::text || ' · ' || v_id::text || coalesce(' · ' || v_place, ''));
  return v_id;
end $$;

revoke execute on function public.photo_request(uuid, uuid, text, uuid, text) from public, anon;
grant execute on function public.photo_request(uuid, uuid, text, uuid, text) to authenticated;
