-- Rondas con puntos QR (primera versión). Solo aditivo. Diseño: `plan-rondas-qr-y-sin-senal` (Project Saas-DAG).
--   patrol_points:   puntos de ronda del sitio, cada uno con su código QR (automático, regenerable). Se desactivan, nunca se borran.
--   patrol_settings: por sitio, apagado por defecto: cada cuántos minutos hay ronda y cuánto plazo tiene.
--   patrol_rounds:   cada ronda (la crea el servidor cada 5 min con pg_cron, o al abrir la pantalla del guarda).
--   patrol_scans:    cada escaneo del guarda (hora del teléfono, ubicación, distancia al sitio). Idempotente por id.
-- Alertas (source 'round', ya existente): ronda no hecha o incompleta (naranja; roja si son dos seguidas) y
-- escaneo fuera del sitio (naranja; amarilla si no hubo ubicación). No se bloquea nada. El aviso al supervisor
-- sale solo por private.alert_notify (la conversación y "Marcar resuelta" son las de alert_*).
-- La app solo lee estas tablas (admin y supervisor del sitio); el guarda usa funciones y nunca ve los códigos:
-- recibe el md5 de cada código para validar sin señal.

create table public.patrol_points (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  name text not null check (length(btrim(name)) between 2 and 80),
  instructions text check (instructions is null or length(instructions) <= 300),
  code text not null check (length(code) >= 16),
  sort_order smallint not null default 0,
  active boolean not null default true,
  code_changed_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create unique index patrol_points_code_uq on public.patrol_points (code);
create index patrol_points_site_idx on public.patrol_points (site_id) where active;

create table public.patrol_settings (
  site_id uuid primary key references public.sites(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  enabled boolean not null default false,
  enabled_at timestamptz,
  every_minutes smallint not null default 120 check (every_minutes between 30 and 720),
  window_minutes smallint not null default 30 check (window_minutes between 10 and 120),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null,
  constraint patrol_settings_window_ck check (window_minutes <= every_minutes)
);

create table public.patrol_rounds (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  guard_id uuid references public.profiles(id) on delete set null,
  due_at timestamptz not null,
  expires_at timestamptz not null,
  status text not null default 'pending' check (status in ('pending', 'done', 'missed', 'cancelled')),
  points_total smallint not null default 0,
  done_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint patrol_rounds_window_ck check (expires_at > due_at)
);
-- Una sola ronda abierta por sitio: hace idempotente a la tarea programada.
create unique index patrol_rounds_one_open_uq on public.patrol_rounds (site_id) where status = 'pending';
create index patrol_rounds_site_idx on public.patrol_rounds (site_id, due_at desc);
create index patrol_rounds_open_idx on public.patrol_rounds (expires_at) where status = 'pending';

create table public.patrol_scans (
  id uuid primary key,                       -- id creado en el teléfono: si llega dos veces no se duplica
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  round_id uuid references public.patrol_rounds(id) on delete set null,
  point_id uuid not null references public.patrol_points(id) on delete cascade,
  guard_id uuid references public.profiles(id) on delete set null,
  scanned_at timestamptz not null,
  lat double precision,
  lng double precision,
  distance_m real,
  outside boolean not null default false,
  offline boolean not null default false,
  device_id uuid references public.devices(id) on delete set null,
  created_at timestamptz not null default now()
);
create index patrol_scans_round_idx on public.patrol_scans (round_id);
create index patrol_scans_site_idx on public.patrol_scans (site_id, scanned_at desc);

alter table public.patrol_points enable row level security;
alter table public.patrol_settings enable row level security;
alter table public.patrol_rounds enable row level security;
alter table public.patrol_scans enable row level security;

-- Leen: admin de la empresa (y súper admin) y supervisor del sitio. El guarda usa funciones.
create policy patrol_points_select on public.patrol_points for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));
create policy patrol_settings_select on public.patrol_settings for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));
create policy patrol_rounds_select on public.patrol_rounds for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));
create policy patrol_scans_select on public.patrol_scans for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));

revoke all on public.patrol_points, public.patrol_settings, public.patrol_rounds, public.patrol_scans from anon;
revoke insert, update, delete, truncate, references, trigger
  on public.patrol_points, public.patrol_settings, public.patrol_rounds, public.patrol_scans from authenticated;

-- ---------- Auxiliares ----------
create or replace function private.patrol_new_code()
returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  v text;
begin
  loop
    v := upper(left(replace(gen_random_uuid()::text, '-', ''), 20));
    exit when not exists (select 1 from public.patrol_points where code = v);
  end loop;
  return v;
end $$;

-- Crea la próxima ronda del sitio si toca. Idempotente (índice único parcial).
create or replace function private.patrol_schedule(p_site uuid)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  d record;
  v_last timestamptz;
  v_base timestamptz;
  v_due timestamptz;
  v_total int;
  v_id uuid;
begin
  select * into s from public.patrol_settings where site_id = p_site and enabled;
  if not found then return null; end if;
  select count(*) into v_total from public.patrol_points where site_id = p_site and active;
  if v_total = 0 then return null; end if;
  select * into d from private.photo_duty(p_site);
  if not found then return null; end if;
  if exists (select 1 from public.patrol_rounds where site_id = p_site and status = 'pending') then return null; end if;
  select max(due_at) into v_last from public.patrol_rounds where site_id = p_site and status <> 'cancelled';
  v_base := greatest(d.since, coalesce(s.enabled_at, d.since), coalesce(v_last, '-infinity'::timestamptz));
  v_due := v_base + make_interval(mins => s.every_minutes);
  if v_due > now() then return null; end if;
  -- La tarea llegó tarde (o el guarda recién entró): la ronda arranca ya y conserva su plazo completo.
  if v_due + make_interval(mins => s.window_minutes) < now() then v_due := now(); end if;
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, points_total)
  values (s.company_id, p_site, d.guard_id, v_due, v_due + make_interval(mins => s.window_minutes), v_total)
  on conflict (site_id) where status = 'pending' do nothing
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function private.patrol_new_code(), private.patrol_schedule(uuid) from public, anon, authenticated;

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
  v_created int := 0;
  v_missed int := 0;
  v_cancelled int := 0;
begin
  -- Rondas abiertas de sitios apagados o sin guarda de turno: se cancelan sin alerta.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending'
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled)
          or not exists (select 1 from private.photo_duty(pr.site_id)));
  get diagnostics v_cancelled = row_count;

  -- Vencidas (5 min de margen para escaneos que llegan tarde por falta de señal).
  for r in
    select * from public.patrol_rounds
     where status = 'pending' and expires_at + interval '5 minutes' < now()
     order by expires_at for update skip locked
  loop
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_total from public.patrol_points where site_id = r.site_id and active;
    select string_agg(p.name, ', ' order by p.sort_order) into v_missing
      from public.patrol_points p
     where p.site_id = r.site_id and p.active
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    update public.patrol_rounds set status = 'missed', closed_at = now(), points_total = v_total where id = r.id;
    v_when := to_char(r.due_at at time zone private.photo_tz(), 'HH24:MI') || ' a ' ||
              to_char(r.expires_at at time zone private.photo_tz(), 'HH24:MI');
    v_title := case when v_scanned = 0 then 'Ronda no hecha' else 'Ronda incompleta' end;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (r.company_id, r.site_id, r.guard_id, 'round', r.id, 'orange', v_title,
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, ''))
    on conflict (source, source_id) do nothing;
    v_missed := v_missed + 1;
    -- Dos rondas seguidas sin hacer: roja.
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    if v_prev = 'missed' then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (r.company_id, r.site_id, r.guard_id, 'round', md5(r.id::text || '|red')::uuid, 'red',
              'Dos rondas seguidas sin hacer',
              'Última ronda: ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos')
      on conflict (source, source_id) do nothing;
    end if;
  end loop;

  -- Nuevas rondas.
  for v_site in
    select ps.site_id from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
     where ps.enabled
  loop
    if private.patrol_schedule(v_site.site_id) is not null then v_created := v_created + 1; end if;
  end loop;
  return jsonb_build_object('created', v_created, 'missed', v_missed, 'cancelled', v_cancelled);
end $$;
revoke execute on function private.patrol_tick() from public, anon, authenticated;

select cron.unschedule('patrol-tick') where exists (select 1 from cron.job where jobname = 'patrol-tick');
select cron.schedule('patrol-tick', '*/5 * * * *', 'select private.patrol_tick()');

-- ---------- Admin y supervisor: configurar ----------
create or replace function public.save_patrol_points(p_site uuid, p_points jsonb)
returns setof public.patrol_points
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
    if v_id is not null and exists (select 1 from public.patrol_points where id = v_id and site_id = p_site) then
      update public.patrol_points
         set name = left(v_name, 80),
             instructions = left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300),
             active = coalesce((v_item->>'active')::boolean, true),
             sort_order = v_i
       where id = v_id;
    else
      -- Punto nuevo: el código se asigna solo.
      insert into public.patrol_points (company_id, site_id, name, instructions, code, sort_order, active)
      values (v_company, p_site, left(v_name, 80),
              left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300),
              private.patrol_new_code(), v_i, coalesce((v_item->>'active')::boolean, true));
    end if;
  end loop;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'patrol_points_saved', p_site::text || ' · ' || v_i::text || ' puntos');
  return query select * from public.patrol_points where site_id = p_site order by sort_order, created_at;
end $$;

-- Cambia el código de un punto (QR dañado o robado): el QR impreso anterior deja de servir.
create or replace function public.patrol_regenerate_code(p_point uuid)
returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  pp public.patrol_points%rowtype;
  v_code text;
begin
  select * into pp from public.patrol_points where id = p_point for update;
  if not found or not private.photo_manages_site(pp.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_code := private.patrol_new_code();
  update public.patrol_points set code = v_code, code_changed_at = now() where id = p_point;
  insert into public.audit_log (company_id, actor, action, detail)
  values (pp.company_id, (select auth.uid()), 'patrol_code_regenerated', pp.site_id::text || ' · ' || pp.name);
  return v_code;
end $$;

create or replace function public.save_patrol_settings(p_site uuid, p_data jsonb)
returns public.patrol_settings
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  old public.patrol_settings%rowtype;
  s public.patrol_settings%rowtype;
  v_en boolean;
  v_every int;
  v_win int;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  select * into old from public.patrol_settings where site_id = p_site;
  v_en := coalesce((p_data->>'enabled')::boolean, old.enabled, false);
  v_every := coalesce((p_data->>'every_minutes')::int, old.every_minutes, 120);
  v_win := coalesce((p_data->>'window_minutes')::int, old.window_minutes, 30);
  if v_every < 30 or v_every > 720 or v_win < 10 or v_win > 120 or v_win > v_every then
    raise exception 'horario de rondas inválido' using errcode = '22023';
  end if;
  if v_en and not exists (select 1 from public.patrol_points where site_id = p_site and active) then
    raise exception 'agregue al menos un punto antes de encender las rondas' using errcode = '22023';
  end if;
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, updated_by)
  values (p_site, v_company, v_en, case when v_en then now() end, v_every, v_win, (select auth.uid()))
  on conflict (site_id) do update
    set enabled = excluded.enabled,
        enabled_at = case when excluded.enabled and not public.patrol_settings.enabled then now()
                          when not excluded.enabled then null else public.patrol_settings.enabled_at end,
        every_minutes = excluded.every_minutes, window_minutes = excluded.window_minutes,
        updated_at = now(), updated_by = excluded.updated_by
  returning * into s;
  if not v_en then
    update public.patrol_rounds set status = 'cancelled', closed_at = now() where site_id = p_site and status = 'pending';
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'patrol_settings_saved',
          p_site::text || ' · ' || case when v_en then 'encendidas' else 'apagadas' end || ' · cada ' || v_every || ' min · plazo ' || v_win || ' min');
  return s;
end $$;

-- Resumen para la tarjeta del sitio.
create or replace function public.patrol_status(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_points int;
  v_scanned int := 0;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  select count(*) into v_points from public.patrol_points where site_id = p_site and active;
  select * into r from public.patrol_rounds where site_id = p_site and status <> 'cancelled' order by due_at desc limit 1;
  if found then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
  end if;
  return jsonb_build_object(
    'enabled', coalesce(s.enabled, false), 'points', v_points,
    'every_minutes', coalesce(s.every_minutes, 120), 'window_minutes', coalesce(s.window_minutes, 30),
    'last_status', r.status, 'last_due_at', r.due_at, 'last_expires_at', r.expires_at,
    'last_scanned', v_scanned, 'last_total', r.points_total);
end $$;

-- ---------- Guarda ----------
create or replace function public.patrol_guard_state(p_site uuid)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
begin
  if not private.photo_guard_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  if not found or not s.enabled then
    return jsonb_build_object('enabled', false, 'server_time', now(), 'round', null);
  end if;
  perform private.patrol_schedule(p_site);   -- respaldo si la tarea programada no corrió
  select * into r from public.patrol_rounds
   where site_id = p_site and status = 'pending' and due_at <= now() order by due_at desc limit 1;
  if not found then
    return jsonb_build_object('enabled', true, 'server_time', now(), 'round', null);
  end if;
  return jsonb_build_object('enabled', true, 'server_time', now(), 'round', jsonb_build_object(
    'id', r.id, 'due_at', r.due_at, 'expires_at', r.expires_at,
    'points', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'instructions', p.instructions, 'h', md5(p.code),
        'done', exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id))
        order by p.sort_order, p.created_at)
      from public.patrol_points p where p.site_id = p_site and p.active), '[]'::jsonb)));
end $$;

-- Escaneo de un QR. Idempotente por p_id. Fuera del sitio no se bloquea: se registra y avisa al supervisor.
create or replace function public.patrol_scan(p_id uuid, p_code text, p_lat double precision default null,
                                              p_lng double precision default null,
                                              p_happened_at timestamptz default null, p_device_id uuid default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_code text := upper(btrim(coalesce(p_code, '')));
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  r public.patrol_rounds%rowtype;
  v_at timestamptz := private.device_time(p_happened_at);
  v_dist real;
  v_outside boolean := false;
  v_n int;
  v_scanned int := 0;
  v_missing int := 0;
  v_done boolean := false;
begin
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
  if not private.photo_guard_site(pp.site_id) then
    raise exception 'este código no es de su sitio' using errcode = '42501';
  end if;
  if not pp.active then
    raise exception 'este punto está desactivado' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = pp.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = pp.site_id;
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_outside := v_dist is not null and v_dist > v_site.radius_m;

  select * into r from public.patrol_rounds
   where site_id = pp.site_id and status in ('pending', 'missed')
     and due_at <= v_at and v_at <= expires_at + interval '5 minutes'
   order by due_at desc limit 1 for update;

  insert into public.patrol_scans (id, company_id, site_id, round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, outside, offline, device_id)
  values (p_id, pp.company_id, pp.site_id, r.id, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_outside,
          private.is_offline(p_happened_at), p_device_id)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;

  if v_outside then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Ronda escaneada fuera del sitio',
            pp.name || ' · a ' || round(v_dist)::int || ' m del sitio (límite ' || v_site.radius_m || ' m) · ' ||
            to_char(v_at at time zone private.photo_tz(), 'DD/MM HH24:MI'))
    on conflict (source, source_id) do nothing;
  elsif v_dist is null then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda sin ubicación',
            pp.name || ' · el teléfono no dio ubicación · ' ||
            to_char(v_at at time zone private.photo_tz(), 'DD/MM HH24:MI'))
    on conflict (source, source_id) do nothing;
  end if;

  if r.id is not null then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_missing from public.patrol_points p
     where p.site_id = pp.site_id and p.active
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_missing = 0 then
      v_done := true;
      update public.patrol_rounds
         set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now()),
             points_total = (select count(*) from public.patrol_points where site_id = pp.site_id and active)
       where id = r.id;
      -- La ronda ya estaba vencida y se completó a tiempo con escaneos que llegaron tarde (sin señal).
      if r.status = 'missed' then
        update public.alerts
           set resolved_at = now(), resolved_name = 'Sistema',
               resolved_note = 'La ronda se hizo a tiempo y los escaneos llegaron tarde (sin señal).'
         where source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid) and resolved_at is null;
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        select a.company_id, a.id, a.site_id, 'Sistema', 'staff', 'resolved',
               'Caso resuelto · La ronda se hizo a tiempo y los escaneos llegaron tarde (sin señal).'
          from public.alerts a
         where a.source = 'round' and a.source_id in (r.id, md5(r.id::text || '|red')::uuid)
           and a.resolved_name = 'Sistema' and a.resolved_at >= now() - interval '1 minute';
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing, 'done', v_done);
end $$;

revoke execute on function public.save_patrol_points(uuid, jsonb), public.patrol_regenerate_code(uuid),
  public.save_patrol_settings(uuid, jsonb), public.patrol_status(uuid), public.patrol_guard_state(uuid),
  public.patrol_scan(uuid, text, double precision, double precision, timestamptz, uuid)
  from public, anon;
grant execute on function public.save_patrol_points(uuid, jsonb), public.patrol_regenerate_code(uuid),
  public.save_patrol_settings(uuid, jsonb), public.patrol_status(uuid), public.patrol_guard_state(uuid),
  public.patrol_scan(uuid, text, double precision, double precision, timestamptz, uuid)
  to authenticated;
