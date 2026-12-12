-- Reportes con foto: bitácora completa, foto lejos del sitio y recordatorio (Isaac, 2026-11-27). Aditivo.
-- * Todo reporte queda en la bitácora del sitio: hecho (sin novedad / con novedad), "no pudo salir" y vencido.
--   Solo con novedad la foto se conserva más allá del plazo.
-- * Foto tomada a más de 300 m (o al doble del perímetro) del sitio: alerta naranja "Foto tomada fuera del sitio".
-- * Recordatorio al guarda cuando faltan 5 min o menos para que venza el aviso (una sola vez).

create or replace function private.photo_dist_text(p real)
returns text
language sql immutable set search_path = '' as $$
  select case when p is null then '?' when p >= 1000 then round((p / 1000)::numeric, 1)::text || ' km'
              else round(p)::text || ' m' end
$$;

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
               case when t.kind = 'request' then ' (solicitud del cliente)' else '' end ||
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

-- Vencido o "no pudo salir": también a la bitácora.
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
               case when new.kind = 'request' then ' (solicitud del cliente)' else '' end ||
               case when new.status = 'expired' then ': no se envió a tiempo'
                    else ': no pudo salir' || coalesce(' — ' || new.response_note, '') end, 2000),
          coalesce(case when new.status = 'cannot_leave' then new.done_at end, now()));
  return null;
end $$;

create trigger trg_photo_task_log after update of status on public.photo_tasks
  for each row execute function private.photo_task_log();

alter table public.photo_tasks add column if not exists reminded_at timestamptz;

create or replace function private.photo_remind_due()
returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_guard uuid;
  v_n int := 0;
  v_mins int;
begin
  for t in
    select pt.id, pt.site_id, pt.company_id, pt.guard_id, pt.expires_at, pt.kind, pp.name as point_name
      from public.photo_tasks pt join public.photo_points pp on pp.id = pt.point_id
     where pt.status = 'pending' and pt.notified_at is not null and pt.reminded_at is null
       and pt.expires_at > now() and pt.expires_at <= now() + interval '5 minutes'
       and pt.notified_at < now() - interval '2 minutes'
     for update of pt skip locked
  loop
    select d.guard_id into v_guard from private.photo_duty(t.site_id) d;
    v_mins := greatest(1, ceil(extract(epoch from t.expires_at - now()) / 60)::int);
    perform private.push_enqueue(coalesce(v_guard, t.guard_id), t.company_id, case when t.kind = 'request' then 'photo_request' else 'photo' end,
      'Le quedan ' || v_mins || ' min: ' || t.point_name,
      'Todavía no ha enviado la foto. Si no puede salir, márquelo en la app.',
      'photo:' || t.id || ':remind', jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
    update public.photo_tasks set reminded_at = now() where id = t.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function private.push_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_photos int := 0;
  v_relief int;
  v_remind int;
begin
  for t in
    select id from public.photo_tasks
     where status = 'pending' and notified_at is null and notify_at <= now()
       and notify_at > now() - interval '6 hours'
  loop
    perform private.photo_notify_one(t.id);
    v_photos := v_photos + 1;
  end loop;
  v_remind := private.photo_remind_due();
  v_relief := private.relief_notify_due();
  if exists (select 1 from public.push_outbox
              where sent_at is null and tries < 3 and expires_at > now()
                and created_at < now() - interval '50 seconds'
                and (claimed_at is null or claimed_at < now() - interval '50 seconds')) then
    perform private.push_call(null);
  end if;
  return jsonb_build_object('photos', v_photos, 'reminders', v_remind, 'relief_checked', v_relief);
end $$;

revoke execute on function private.photo_remind_due(), private.push_tick() from public, anon, authenticated;
