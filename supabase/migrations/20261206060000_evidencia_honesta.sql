-- EVIDENCIA HONESTA (2026-12-06)
-- 1) La hora del teléfono ya no puede retro-datar más de 2 horas (antes 30 días). El trabajo sin señal de hasta 2 h sigue igual.
-- 2) patrol_scan: un escaneo con hora vieja NO cierra ronda; una ronda ya vencida NO se resuelve sola (queda para un humano).
-- 3) GPS falso (isMocked) y precisión: columnas en latidos y rondas; tabla de evidencia para ingresos, pánico, fotos y llegada.
--    Falso => alerta roja; precisión > 100 m => alerta amarilla (no es prueba de presencia).
-- 4) Pánico: el guarda puede marcar "fue un error" después de enviado; llega como evento y NO frena la alerta.

-- ---------- 1) Hora del teléfono: tope de 2 horas ----------
create or replace function private.device_time(p timestamptz) returns timestamptz
language sql stable set search_path = '' as $$
  select case
    when p is null or p > now() + interval '2 minutes' then now()
    when p < now() - interval '2 hours' then now() - interval '2 hours'
    else p end
$$;

-- ¿La hora que declaró el teléfono es tan vieja que no se le cree (más de 2 h)?
create or replace function private.device_time_stale(p timestamptz) returns boolean
language sql stable set search_path = '' as $$
  select p is not null and p < now() - interval '2 hours'
$$;
revoke all on function private.device_time_stale(timestamptz) from public, anon, authenticated;

-- ---------- 3) Evidencia de ubicación ----------
alter table public.guard_beats
  add column if not exists accuracy_m real,
  add column if not exists is_mocked boolean;

alter table public.patrol_scans
  add column if not exists accuracy_m real,
  add column if not exists is_mocked boolean,
  add column if not exists time_review boolean not null default false;   -- la hora del teléfono no se creyó: por revisar

create table if not exists public.location_evidence (
  id uuid primary key,                        -- creado en el teléfono: si llega dos veces no se duplica
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid references public.sites(id) on delete cascade,
  user_id uuid not null references public.profiles(id),
  kind text not null check (kind in ('entry', 'exit', 'panic', 'photo', 'arrival', 'verification', 'log', 'incident', 'report', 'handover', 'other')),
  ref_id uuid,                                -- el registro al que acompaña (ingreso, pánico, foto…)
  lat double precision,
  lng double precision,
  accuracy_m real,
  is_mocked boolean,
  happened_at timestamptz not null,
  received_at timestamptz not null default now()
);
create index if not exists location_evidence_ref_idx on public.location_evidence (ref_id);
create index if not exists location_evidence_user_idx on public.location_evidence (user_id, happened_at desc);
alter table public.location_evidence enable row level security;
revoke all on public.location_evidence from anon, authenticated;

-- Marcas automáticas. Falso: roja, una por persona y día. Impreciso (>100 m): amarilla, una por persona y hora.
create or replace function private.location_flag(
  p_company uuid, p_site uuid, p_user uuid, p_role text, p_what text,
  p_accuracy real, p_mocked boolean, p_at timestamptz)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_name text;
  v_hm text := to_char(p_at at time zone private.photo_tz(), 'DD/MM HH24:MI');
begin
  if p_site is null then return; end if;
  select full_name into v_name from public.profiles where id = p_user;
  if coalesce(p_mocked, false) then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (p_company, p_site, case when p_role = 'guard' then p_user end, 'other',
            md5('mock|' || p_user::text || '|' || (p_at at time zone private.photo_tz())::date::text)::uuid,
            'red', 'Ubicación falsa detectada',
            coalesce(v_name, 'Un usuario') || ': el teléfono marcó la ubicación como simulada (' || p_what || ') · ' || v_hm ||
            '. No cuenta como prueba de presencia.')
    on conflict (source, source_id) do nothing;
  elsif p_accuracy is not null and p_accuracy > 100 then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (p_company, p_site, case when p_role = 'guard' then p_user end, 'other',
            md5('acc|' || p_user::text || '|' || date_trunc('hour', p_at)::text)::uuid,
            'yellow', 'Ubicación imprecisa',
            coalesce(v_name, 'Un usuario') || ': precisión de ' || round(p_accuracy)::int || ' m (' || p_what || ') · ' || v_hm ||
            '. No cuenta como prueba de presencia.')
    on conflict (source, source_id) do nothing;
  end if;
exception when others then
  null;   -- una marca que falla nunca deshace el registro
end $$;
revoke all on function private.location_flag(uuid, uuid, uuid, text, text, real, boolean, timestamptz) from public, anon, authenticated;

create or replace function public.record_location_evidence(
  p_id uuid, p_kind text, p_ref_id uuid, p_site_id uuid,
  p_lat double precision, p_lng double precision, p_accuracy_m real, p_is_mocked boolean,
  p_happened_at timestamptz default null)
returns boolean
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role text := private.user_role()::text;
  v_company uuid := private.user_company();
  v_site uuid;
  v_at timestamptz := private.device_time(p_happened_at);
  v_n int;
begin
  if v_uid is null or v_company is null or v_role not in ('guard', 'supervisor', 'company_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_id is null or p_kind is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if p_lat is not null and (p_lat not between -90 and 90 or p_lng is null or p_lng not between -180 and 180) then
    p_lat := null; p_lng := null;
  end if;
  select s.id into v_site from public.sites s where s.id = p_site_id and s.company_id = v_company;
  -- Sin sitio explícito (llegadas del supervisor): se toma del turno, la alerta o el pánico al que acompaña.
  if v_site is null and p_ref_id is not null then
    v_site := coalesce((select sh.site_id from public.shifts sh where sh.id = p_ref_id and sh.company_id = v_company),
                       (select a.site_id from public.alerts a where a.id = p_ref_id and a.company_id = v_company),
                       (select pe.site_id from public.panic_events pe where pe.id = p_ref_id and pe.company_id = v_company));
  end if;
  insert into public.location_evidence (id, company_id, site_id, user_id, kind, ref_id, lat, lng, accuracy_m, is_mocked, happened_at)
  values (p_id, v_company, v_site, v_uid,
          case when p_kind in ('entry', 'exit', 'panic', 'photo', 'arrival', 'verification', 'log', 'incident', 'report', 'handover') then p_kind else 'other' end,
          p_ref_id, p_lat, p_lng, p_accuracy_m, p_is_mocked, v_at)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return false; end if;
  perform private.location_flag(v_company, v_site, v_uid, v_role, p_kind, p_accuracy_m, p_is_mocked, v_at);
  return true;
end $$;
revoke all on function public.record_location_evidence(uuid, text, uuid, uuid, double precision, double precision, real, boolean, timestamptz) from public, anon;
grant execute on function public.record_location_evidence(uuid, text, uuid, uuid, double precision, double precision, real, boolean, timestamptz) to authenticated;

-- ---------- Latido: guarda también si el GPS es falso ----------
drop function if exists public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb);
create or replace function public.guard_beat(
  p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb,
  p_is_mocked boolean default null)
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
  v_nogps boolean;
  v_perms jsonb := case when jsonb_typeof(coalesce(p_perms, '{}'::jsonb)) = 'object' then coalesce(p_perms, '{}'::jsonb) else '{}'::jsonb end;
begin
  select company_id into v_company from public.profiles where id = v_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if length(v_perms::text) > 600 then v_perms := '{}'::jsonb; end if;
  -- Un reloj adelantado no inventa un "visto" del futuro ni uno atrasado más de 2 h.
  v_at := least(private.device_time(p_at), now());

  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(v_uid, v_at);
  if v_site is null then return jsonb_build_object('ok', true, 'stored', false, 'off_turn', true); end if;
  select * into v_s from public.sites where id = v_site;

  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180 then
    v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
    -- Con ubicación falsa o muy imprecisa no se afirma que estuvo dentro del perímetro.
    v_inside := case when coalesce(p_is_mocked, false) or coalesce(p_accuracy_m, 0) > 100 then null
                     else v_dist <= coalesce(v_s.radius_m, 100) end;
  end if;
  v_nogps := coalesce(v_perms ->> 'location', 'ok') <> 'ok' or coalesce((v_perms ->> 'gps_on')::boolean, true) = false;

  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms,
                                  accuracy_m, is_mocked)
  values (p_id, v_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms, p_accuracy_m, p_is_mocked);

  insert into public.guard_presence as gp (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m,
                                           inside_site, distance_m, battery_pct, charging, perms, no_gps_since, outside_since)
  values (v_uid, v_company, v_site, v_at, p_lat, p_lng, p_accuracy_m, v_inside, v_dist, p_battery, p_charging, v_perms,
          case when v_nogps then v_at end, case when v_inside is false then v_at end)
  on conflict (guard_id) do update
     set company_id = excluded.company_id, site_id = excluded.site_id, happened_at = excluded.happened_at,
         last_beat_at = now(), lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
         charging = excluded.charging, perms = excluded.perms,
         no_gps_since = case when v_nogps then coalesce(case when gp.site_id = excluded.site_id then gp.no_gps_since end, excluded.happened_at) end,
         outside_since = case when v_inside is false then coalesce(case when gp.site_id = excluded.site_id then gp.outside_since end, excluded.happened_at)
                              when v_inside is true then null
                              else case when gp.site_id = excluded.site_id then gp.outside_since end end
   where gp.happened_at <= excluded.happened_at;

  perform private.location_flag(v_company, v_site, v_uid, 'guard', 'latido', p_accuracy_m, p_is_mocked, v_at);
  return jsonb_build_object('ok', true, 'stored', true);
end $$;
revoke all on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean) from public, anon;
grant execute on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean) to authenticated;

-- ---------- 2) Rondas: hora vieja no cierra nada; ronda vencida no se resuelve sola ----------
drop function if exists public.patrol_scan(uuid, text, double precision, double precision, timestamptz, uuid);
create or replace function public.patrol_scan(p_id uuid, p_code text, p_lat double precision default null,
                                              p_lng double precision default null,
                                              p_happened_at timestamptz default null, p_device_id uuid default null,
                                              p_accuracy_m real default null, p_is_mocked boolean default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_code text := upper(btrim(coalesce(p_code, '')));
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  r public.patrol_rounds%rowtype;
  v_at timestamptz := private.device_time(p_happened_at);
  v_stale boolean := private.device_time_stale(p_happened_at);
  v_dist real;
  v_outside boolean := false;
  v_weak boolean := coalesce(p_accuracy_m, 0) > 100;
  v_mocked boolean := coalesce(p_is_mocked, false);
  v_n int;
  v_scanned int := 0;
  v_missing int := 0;
  v_done boolean := false;
  v_review boolean := false;
  v_hm text;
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
  v_hm := to_char(v_at at time zone private.photo_tz(), 'DD/MM HH24:MI');

  -- Hora vieja (más de 2 h) o ubicación falsa: el escaneo se guarda, pero no cuenta para ninguna ronda.
  if not v_stale and not v_mocked then
    select * into r from public.patrol_rounds
     where site_id = pp.site_id and status in ('pending', 'missed')
       and due_at <= v_at and v_at <= expires_at + interval '5 minutes'
     order by due_at desc limit 1 for update;
  end if;

  insert into public.patrol_scans (id, company_id, site_id, round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, outside, offline, device_id, accuracy_m, is_mocked, time_review)
  values (p_id, pp.company_id, pp.site_id, r.id, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_outside,
          private.is_offline(p_happened_at), p_device_id, p_accuracy_m, p_is_mocked, v_stale)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;

  if v_mocked then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'red', 'Ronda escaneada con ubicación falsa',
            pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · el escaneo no cuenta para la ronda')
    on conflict (source, source_id) do nothing;
  elsif v_stale then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Escaneo de ronda con hora por revisar',
            pp.name || ' · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise')
    on conflict (source, source_id) do nothing;
  elsif v_outside then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Ronda escaneada fuera del sitio',
            pp.name || ' · a ' || round(v_dist)::int || ' m del sitio (límite ' || v_site.radius_m || ' m) · ' || v_hm)
    on conflict (source, source_id) do nothing;
  elsif v_dist is null then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda sin ubicación',
            pp.name || ' · el teléfono no dio ubicación · ' || v_hm)
    on conflict (source, source_id) do nothing;
  elsif v_weak then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda con ubicación imprecisa',
            pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm)
    on conflict (source, source_id) do nothing;
  end if;

  if r.id is not null then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_missing from public.patrol_points p
     where p.site_id = pp.site_id and p.active
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_missing = 0 then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now()),
               points_total = (select count(*) from public.patrol_points where site_id = pp.site_id and active)
         where id = r.id;
      else
        -- La ronda ya estaba vencida: NO se cierra sola con la hora del teléfono.
        -- La alerta sigue abierta y queda anotada para que un supervisor o administrador decida.
        v_review := true;
        update public.alerts
           set detail = case when detail like '%por revisar%' then detail
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || to_char(now() at time zone private.photo_tz(), 'DD/MM HH24:MI') || ': por revisar' end
         where source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid) and resolved_at is null;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing,
                            'done', v_done, 'review', v_review or v_stale, 'mocked', v_mocked);
end $$;
revoke execute on function public.patrol_scan(uuid, text, double precision, double precision, timestamptz, uuid, real, boolean) from public, anon;
grant execute on function public.patrol_scan(uuid, text, double precision, double precision, timestamptz, uuid, real, boolean) to authenticated;

-- ---------- 4) Pánico: "fue un error" llega como evento; la alerta ya enviada NO se frena ----------
alter table public.panic_events add column if not exists guard_cancel_at timestamptz;

create or replace function public.panic_guard_cancel(p_id uuid)
returns boolean
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  e public.panic_events%rowtype;
  v_secs int;
begin
  select * into e from public.panic_events where id = p_id for update;
  if not found or e.sender_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if e.guard_cancel_at is not null then return true; end if;
  update public.panic_events set guard_cancel_at = now() where id = p_id;
  v_secs := greatest(0, round(extract(epoch from (now() - e.created_at)))::int);
  -- La alerta sigue abierta y roja: solo se anota qué dijo quien la envió. Atender y cerrar sigue siendo de una persona.
  update public.alerts
     set detail = coalesce(detail || ' · ', '') || 'Quien la envió marcó "fue un error" a los ' || v_secs || ' s: confirme con una llamada.'
   where source = 'panic' and source_id = p_id and resolved_at is null;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_sender_cancel', v_uid, p_id::text);
  return true;
end $$;
revoke all on function public.panic_guard_cancel(uuid) from public, anon;
grant execute on function public.panic_guard_cancel(uuid) to authenticated;

-- ---------- Pánico de supervisor/administrador: a quién mandar SMS de respaldo ----------
create or replace function public.panic_sms_contacts(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role text := private.user_role()::text;
  v_company uuid := private.user_company();
  v_s public.sites%rowtype;
begin
  select * into v_s from public.sites where id = p_site and company_id = v_company and active;
  if not found or v_role not in ('supervisor', 'company_admin')
     or (v_role = 'supervisor' and not exists (select 1 from public.supervisor_sites ss where ss.site_id = p_site and ss.supervisor_id = v_uid)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Ola 1: los demás supervisores del sitio; ola 2: administradores. Nunca quien lo envía.
  return coalesce((
    select jsonb_agg(jsonb_build_object('name', c.full_name, 'phone', c.phone, 'wave', c.wave) order by c.wave, c.full_name)
      from (select sp.full_name, sp.phone, 1 as wave
              from public.supervisor_sites ss2
              join public.profiles sp on sp.id = ss2.supervisor_id and sp.active and sp.role = 'supervisor'
             where ss2.site_id = p_site and sp.phone is not null and sp.id <> v_uid
            union all
            select ad.full_name, ad.phone, 2
              from public.profiles ad
             where ad.company_id = v_s.company_id and ad.active and ad.role = 'company_admin'
               and ad.phone is not null and ad.id <> v_uid) c), '[]'::jsonb);
end $$;
revoke all on function public.panic_sms_contacts(uuid) from public, anon;
grant execute on function public.panic_sms_contacts(uuid) to authenticated;

-- ---------- Fallos de la app, guardados aquí (sin servicio externo) ----------
-- Solo lo técnico: versión, plataforma, empresa, rol y el error. Nunca nombres, documentos ni ubicación.
create table if not exists public.app_errors (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  company_id uuid references public.companies(id) on delete cascade,
  user_id uuid,
  role text,
  build text,
  platform text,
  area text,
  fp text not null,            -- huella del mensaje: agrupa el mismo fallo
  message text not null,
  stack text
);
create index if not exists app_errors_created_idx on public.app_errors (created_at desc);
create index if not exists app_errors_fp_idx on public.app_errors (fp, created_at desc);
alter table public.app_errors enable row level security;
revoke all on public.app_errors from anon, authenticated;

create or replace function public.report_app_error(
  p_build text, p_platform text, p_area text, p_message text, p_stack text default null)
returns boolean
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_msg text := left(btrim(coalesce(p_message, '')), 400);
begin
  if v_uid is null or v_msg = '' then return false; end if;
  -- Tope por persona: un fallo en bucle no llena la base.
  if (select count(*) from public.app_errors where user_id = v_uid and created_at > now() - interval '1 hour') >= 40 then
    return false;
  end if;
  insert into public.app_errors (company_id, user_id, role, build, platform, area, fp, message, stack)
  values (private.user_company(), v_uid, private.user_role()::text, left(p_build, 40), left(p_platform, 20), left(p_area, 60),
          md5(v_msg), v_msg, left(p_stack, 2500));
  return true;
exception when others then
  return false;   -- el reporte nunca debe causar otro fallo
end $$;
revoke all on function public.report_app_error(text, text, text, text, text) from public, anon;
grant execute on function public.report_app_error(text, text, text, text, text) to authenticated;

-- Pantalla del administrador (su empresa) y del súper admin (todas): agrupado por mensaje.
create or replace function public.app_errors_overview(p_days int default 30)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_role text := private.user_role()::text;
  v_company uuid := private.user_company();
begin
  if v_role not in ('super_admin', 'company_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(g order by (g ->> 'last_at') desc)
      from (select jsonb_build_object(
                     'fp', e.fp, 'message', max(e.message), 'area', max(e.area), 'n', count(*),
                     'first_at', min(e.created_at), 'last_at', max(e.created_at),
                     'builds', (select jsonb_agg(distinct x.build) from public.app_errors x where x.fp = e.fp and x.created_at > now() - make_interval(days => least(greatest(p_days, 1), 30))
                                  and (v_role = 'super_admin' or x.company_id = v_company)),
                     'users', count(distinct e.user_id),
                     'stack', (array_agg(e.stack order by e.created_at desc))[1]) as g
              from public.app_errors e
             where e.created_at > now() - make_interval(days => least(greatest(p_days, 1), 30))
               and (v_role = 'super_admin' or e.company_id = v_company)
             group by e.fp
             order by max(e.created_at) desc
             limit 100) t), '[]'::jsonb);
end $$;
revoke all on function public.app_errors_overview(int) from public, anon;
grant execute on function public.app_errors_overview(int) to authenticated;

-- Se borran solos a los 30 días.
create or replace function private.app_errors_cleanup() returns int
language plpgsql volatile security definer set search_path = ''
as $$
declare v_n int;
begin
  delete from public.app_errors where created_at < now() - interval '30 days';
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function private.app_errors_cleanup() from public, anon, authenticated;

do $mig$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('app-errors-cleanup') where exists (select 1 from cron.job where jobname = 'app-errors-cleanup');
    perform cron.schedule('app-errors-cleanup', '17 9 * * *', 'select private.app_errors_cleanup()');
  end if;
end $mig$;
