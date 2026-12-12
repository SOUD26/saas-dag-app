-- Latido del teléfono del guarda (Entrega 1 de la escalera única de alertas).
-- Mientras el guarda está de turno, su teléfono avisa cada 5 min: batería, permisos y ubicación aproximada.
-- Solo se GUARDA y se MUESTRA. Todavía no genera ninguna alerta (eso llega en entregas posteriores).
--   * guard_presence: lo último que se sabe de cada guarda (una fila por guarda; la ubicación se sobrescribe).
--   * guard_beats: historial solo-agregar, SIN coordenadas (solo si estaba dentro del perímetro y a qué distancia).
--   * La ubicación solo se acepta durante el turno: el servidor lo decide, no el teléfono.

create table if not exists public.guard_presence (
  guard_id uuid primary key references public.profiles(id) on delete cascade,
  company_id uuid not null references public.companies(id),
  site_id uuid not null references public.sites(id),
  happened_at timestamptz not null,           -- hora del teléfono del último latido
  last_beat_at timestamptz not null default now(), -- hora del servidor: la que cuenta para "visto hace"
  lat double precision,
  lng double precision,
  accuracy_m real,
  inside_site boolean,
  distance_m real,
  battery_pct int check (battery_pct between 0 and 100),
  charging boolean,
  perms jsonb not null default '{}'::jsonb
);
alter table public.guard_presence enable row level security;
revoke all on public.guard_presence from anon, authenticated;

create table if not exists public.guard_beats (
  id uuid primary key,                         -- creado en el teléfono: un latido que llega dos veces no se duplica
  guard_id uuid not null references public.profiles(id),
  company_id uuid not null references public.companies(id),
  site_id uuid not null references public.sites(id),
  happened_at timestamptz not null,
  received_at timestamptz not null default now(),
  inside_site boolean,
  distance_m real,
  battery_pct int,
  charging boolean,
  perms jsonb not null default '{}'::jsonb
);
create index if not exists guard_beats_guard_idx on public.guard_beats (guard_id, happened_at desc);
alter table public.guard_beats enable row level security;
revoke all on public.guard_beats from anon, authenticated;

-- ¿En qué sitio está de turno el guarda a esa hora? (turno programado ±30 min, puesto recibido, o turno que cubre)
create or replace function private.guard_turn_site(p_guard uuid, p_at timestamptz)
returns uuid
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select sh.site_id from public.shifts sh
      where sh.guard_id = p_guard and not coalesce(sh.cancelled, false)
        and p_at between sh.starts_at - interval '30 minutes' and sh.ends_at + interval '30 minutes'
      order by (p_at between sh.starts_at and sh.ends_at) desc, sh.starts_at
      limit 1),
    (select sh.site_id from public.shift_events e
       join public.shifts sh on sh.id = e.shift_id
      where e.event = 'covered' and e.covered_by = p_guard
        and p_at between coalesce(e.cover_from, sh.starts_at) and sh.ends_at + interval '30 minutes'
      order by e.happened_at desc
      limit 1),
    (select (d ->> 'site_id')::uuid
       from (select private.guard_duty_now(p_guard) as d) x
      where d is not null and coalesce((d ->> 'stale')::boolean, false) = false
        and p_at > now() - interval '15 minutes'))
$$;
revoke all on function private.guard_turn_site(uuid, timestamptz) from public, anon, authenticated;

-- El teléfono avisa. Idempotente por p_id. Fuera de turno no guarda nada (devuelve stored=false).
create or replace function public.guard_beat(
  p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
  v_site uuid;
  v_at timestamptz;
  v_s public.sites%rowtype;
  v_dist real;
  v_inside boolean;
  v_perms jsonb := case when jsonb_typeof(coalesce(p_perms, '{}'::jsonb)) = 'object' then coalesce(p_perms, '{}'::jsonb) else '{}'::jsonb end;
begin
  select company_id into v_company from public.profiles where id = v_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if length(v_perms::text) > 600 then v_perms := '{}'::jsonb; end if;
  -- Un reloj del teléfono adelantado no puede inventar un "visto" del futuro.
  v_at := least(p_at, now());

  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(v_uid, v_at);
  if v_site is null then return jsonb_build_object('ok', true, 'stored', false, 'off_turn', true); end if;
  select * into v_s from public.sites where id = v_site;

  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180 then
    v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
    v_inside := v_dist <= coalesce(v_s.radius_m, 100);
  end if;

  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms)
  values (p_id, v_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms);

  insert into public.guard_presence as gp (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m,
                                           inside_site, distance_m, battery_pct, charging, perms)
  values (v_uid, v_company, v_site, v_at, p_lat, p_lng, p_accuracy_m, v_inside, v_dist, p_battery, p_charging, v_perms)
  on conflict (guard_id) do update
     set company_id = excluded.company_id, site_id = excluded.site_id, happened_at = excluded.happened_at,
         last_beat_at = now(), lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
         charging = excluded.charging, perms = excluded.perms
   where gp.happened_at <= excluded.happened_at;   -- un latido viejo que llega tarde no pisa a uno más nuevo

  return jsonb_build_object('ok', true, 'stored', true);
end $$;
revoke all on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb) from public, anon;
grant execute on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb) to authenticated;

-- Qué permisos faltan según el último latido (texto para el tablero).
create or replace function private.guard_perms_missing(p jsonb)
returns text[]
language sql immutable set search_path = ''
as $$
  select coalesce(array_remove(array[
    case when coalesce(p ->> 'location', 'ok') <> 'ok' or coalesce((p ->> 'gps_on')::boolean, true) = false then 'ubicación' end,
    case when coalesce((p ->> 'notifications')::boolean, true) = false then 'avisos' end,
    case when coalesce((p ->> 'battery_ok')::boolean, true) = false then 'batería sin límite' end
  ], null), '{}'::text[])
$$;

-- Lo que ve el tablero al abrir un guarda: último latido de cada guarda en ESTE sitio (últimas 24 h).
-- Lo leen el administrador de la empresa, los supervisores del sitio y monitoreo; nadie más.
create or replace function public.site_guard_presence(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_company uuid;
begin
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not coalesce(
       (select private.user_role()) = 'super_admin'
       or v_company = (select private.my_admin_company())
       or p_site = any (((select private.my_supervised_sites()))::uuid[])
       or v_company = (select private.monitor_company()), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'guard_id', gp.guard_id,
             'seen_at', gp.last_beat_at,
             'battery', gp.battery_pct,
             'charging', gp.charging,
             'inside_site', gp.inside_site,
             'distance_m', round(gp.distance_m),
             'missing', to_jsonb(private.guard_perms_missing(gp.perms))))
      from public.guard_presence gp
     where gp.site_id = p_site and gp.last_beat_at > now() - interval '24 hours'), '[]'::jsonb);
end $$;
revoke all on function public.site_guard_presence(uuid) from public, anon;
grant execute on function public.site_guard_presence(uuid) to authenticated;
revoke all on function private.guard_perms_missing(jsonb) from public, anon, authenticated;
