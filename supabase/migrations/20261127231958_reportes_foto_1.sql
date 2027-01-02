-- Reportes de punto con foto, fase 1 (1/3): tablas, permisos y almacenamiento.
-- Aditivo. Diseño en `plan-reportes-foto` (Project Saas-DAG).
--   photo_settings: ajustes por sitio (apagado por defecto).
--   photo_points:   puntos que el guarda fotografía (entrada, parqueo, patio...). Se desactivan, nunca se borran.
--   photo_tasks:    cada aviso (programado por el servidor al azar o solicitado por el cliente) y su resultado.
-- La app solo lee estas tablas; todo cambio pasa por funciones del servidor.

create table public.photo_settings (
  site_id uuid primary key references public.sites(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  enabled boolean not null default false,
  enabled_at timestamptz,
  min_gap_minutes smallint not null default 150 check (min_gap_minutes between 15 and 1440),
  max_gap_minutes smallint not null default 240 check (max_gap_minutes between 15 and 1440),
  response_minutes smallint not null default 10 check (response_minutes between 3 and 60),
  postpone_minutes smallint not null default 10 check (postpone_minutes between 5 and 30),
  postpones_per_12h smallint not null default 2 check (postpones_per_12h between 0 and 10),
  rest_enabled boolean not null default false,
  rest_from time,
  rest_to time,
  rest_gap_minutes smallint not null default 180 check (rest_gap_minutes between 30 and 720),
  rest_wake_allowed boolean not null default false,
  requests_per_day smallint not null default 3 check (requests_per_day between 0 and 50),
  request_minutes smallint not null default 15 check (request_minutes between 5 and 60),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null,
  constraint photo_settings_gap_ck check (min_gap_minutes <= max_gap_minutes),
  constraint photo_settings_rest_ck check (not rest_enabled or (rest_from is not null and rest_to is not null and rest_from <> rest_to))
);

create table public.photo_points (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  name text not null check (length(btrim(name)) between 2 and 80),
  instructions text check (instructions is null or length(instructions) <= 300),
  sort_order smallint not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index photo_points_site_idx on public.photo_points (site_id) where active;

create table public.photo_tasks (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  point_id uuid not null references public.photo_points(id) on delete cascade,
  kind text not null check (kind in ('scheduled', 'request')),
  status text not null default 'pending' check (status in ('pending', 'done', 'expired', 'cannot_leave', 'cancelled')),
  guard_id uuid references public.profiles(id) on delete set null,   -- guarda de turno cuando se creó
  notify_at timestamptz not null,
  expires_at timestamptz not null,
  postponed_count smallint not null default 0,
  entry_paused boolean not null default false,                       -- se alargó por un ingreso/salida en curso
  in_rest boolean not null default false,                            -- se creó en horas de descanso
  note text check (note is null or length(note) <= 300),             -- lo que pide el cliente ("que se vea el candado")
  requested_by uuid references public.profiles(id) on delete set null,
  requested_for uuid references public.site_contacts(id) on delete set null,
  done_at timestamptz,
  done_by uuid references public.profiles(id) on delete set null,
  response_note text check (response_note is null or length(response_note) <= 500),
  photo_path text,
  photo_lat double precision,
  photo_lng double precision,
  photo_distance_m real,
  offline boolean not null default false,
  device_id uuid references public.devices(id) on delete set null,
  log_id uuid references public.site_log(id) on delete set null,     -- novedad ligada: la foto no se borra
  keep boolean not null default false,
  photo_deleted_at timestamptz,
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  constraint photo_tasks_window_ck check (expires_at > notify_at)
);
-- Un solo aviso programado abierto por sitio: hace idempotente a la tarea programada.
create unique index photo_tasks_one_scheduled_uq on public.photo_tasks (site_id)
  where kind = 'scheduled' and status = 'pending';
create index photo_tasks_site_idx on public.photo_tasks (site_id, notify_at desc);
create index photo_tasks_pending_idx on public.photo_tasks (expires_at) where status = 'pending';
create index photo_tasks_cleanup_idx on public.photo_tasks (closed_at)
  where photo_path is not null and photo_deleted_at is null and not keep;

alter table public.photo_settings enable row level security;
alter table public.photo_points enable row level security;
alter table public.photo_tasks enable row level security;

-- Leen: admin de la empresa (y súper admin) y supervisor del sitio. El guarda usa funciones.
create policy photo_settings_select on public.photo_settings for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));
create policy photo_points_select on public.photo_points for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() in ('supervisor', 'guard') and private.sees_site(site_id)));
create policy photo_tasks_select on public.photo_tasks for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));

revoke all on public.photo_settings, public.photo_points, public.photo_tasks from anon;
revoke insert, update, delete, truncate, references, trigger
  on public.photo_settings, public.photo_points, public.photo_tasks from authenticated;

-- Alertas de reportes con foto en la bandeja única.
alter table public.alerts drop constraint alerts_source_check;
alter table public.alerts add constraint alerts_source_check check (source = any (array[
  'verification', 'handover', 'round', 'panic', 'document', 'other', 'photo', 'photo_gap']));

-- ---------- Almacenamiento: bucket privado photo_reports ----------
-- Ruta: <empresa>/<sitio>/<tarea>.jpg. El guarda sube solo la foto de una tarea abierta de su sitio
-- (no la ve después). Admin y supervisor del sitio la ven. El borrado lo hace el servidor (30 días).
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photo_reports', 'photo_reports', false, 1048576, array['image/jpeg'])
on conflict (id) do nothing;

create or replace function private.can_upload_photo_report(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select private.user_role() = 'guard'
       and t.status = 'pending'
       and t.company_id = private.try_uuid((storage.foldername(p_name))[1])
       and t.site_id = private.try_uuid((storage.foldername(p_name))[2])
       and p_name = t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg'
       and exists (select 1 from public.guard_sites gs
                   where gs.site_id = t.site_id and gs.guard_id = (select auth.uid()) and gs.active)
    from public.photo_tasks t
    where t.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))), false)
$$;

create or replace function private.can_view_photo_report(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    private.is_admin_of(private.try_uuid((storage.foldername(p_name))[1]))
    or (private.user_role() = 'supervisor'
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]),
                            private.try_uuid((storage.foldername(p_name))[1]))
        and private.sees_site(private.try_uuid((storage.foldername(p_name))[2]))),
    false)
$$;

create policy "photo_reports: subir" on storage.objects for insert to authenticated
  with check (bucket_id = 'photo_reports' and private.can_upload_photo_report(name));
-- Reintentos del teléfono (upsert) mientras la tarea siga abierta.
create policy "photo_reports: reemplazar" on storage.objects for update to authenticated
  using (bucket_id = 'photo_reports' and private.can_upload_photo_report(name))
  with check (bucket_id = 'photo_reports' and private.can_upload_photo_report(name));
create policy "photo_reports: ver" on storage.objects for select to authenticated
  using (bucket_id = 'photo_reports'
         and (private.can_view_photo_report(name) or private.can_upload_photo_report(name)));
