-- Turnos: inicio estricto (A3 + A9), puesto sin entrega (A4) y guarda de emergencia (contrato de Turnos v1.3, 2026-12-18).
-- TODO detrás de dos interruptores por empresa, APAGADOS por defecto (solo los cambia el súper admin; se encienden primero
-- en "PRUEBA Claude"). Apagados = el sistema se comporta exactamente como hoy. Solo agrega: nada se borra ni se renombra.
--   strict_start (A3 + A9 + guarda de emergencia):
--     * Con "solo registrados" el servidor SIEMPRE valida el teléfono al iniciar turno y al recibir el puesto, también si el
--       registro llega atrasado (antes la hora que mandaba el teléfono lo saltaba).
--     * Iniciar turno exige GPS DENTRO del perímetro del sitio (con el GPS del toque, no el de cuando llegó la señal).
--       Sin GPS: selfie en el puesto; el turno queda "sin ubicación" y avisa al supervisor; con el primer latido con GPS:
--       dentro = se confirma solo, fuera = roja; 10 min sin ninguna ubicación = roja. Sin GPS ni selfie = rechazado.
--     * Guarda enviado de emergencia (cubre a otro): queda asignado al sitio SOLO por ese turno, con quién lo mandó y a qué hora.
--   strict_end (A4): 10 min después del fin del turno sin relevo ni entrega = amarillo al supervisor; si además salió del
--     perímetro o perdió el latido 5 min = roja "Puesto sin guarda" (una sola). Entregar o llegar el relevo cierra ambas.
-- Pánico, login y cierre de sesión NUNCA se bloquean. APK viejos: mismas firmas de funciones; nada nuevo es obligatorio
-- para ellos salvo, con el interruptor encendido, la regla misma (teléfono/ubicación).

-- ───────────────────────── Interruptores por empresa ─────────────────────────
create table if not exists public.company_shift_rules (
  company_id uuid primary key references public.companies(id) on delete cascade,
  strict_start boolean not null default false,
  strict_end boolean not null default false,
  changed_by uuid,
  changed_at timestamptz not null default now(),
  note text
);
alter table public.company_shift_rules enable row level security;
revoke all on public.company_shift_rules from anon, authenticated;
grant select on public.company_shift_rules to authenticated;
drop policy if exists company_shift_rules_select on public.company_shift_rules;
-- Cada persona ve las reglas de SU empresa (la app del guarda necesita saber si debe pedir selfie sin GPS).
create policy company_shift_rules_select on public.company_shift_rules for select to authenticated
  using ((select private.user_role()) = 'super_admin' or company_id = (select private.user_company()));

create or replace function private.shift_rule(p_company uuid, p_rule text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select case p_rule when 'strict_start' then r.strict_start when 'strict_end' then r.strict_end end
                     from public.company_shift_rules r where r.company_id = p_company), false)
$$;
revoke all on function private.shift_rule(uuid, text) from public, anon, authenticated;

create or replace function public.set_company_shift_rules(p_company uuid, p_strict_start boolean, p_strict_end boolean, p_note text default null)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if private.user_role() is distinct from 'super_admin' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not exists (select 1 from public.companies where id = p_company) then
    raise exception 'Esa empresa no existe.' using errcode = '22023';
  end if;
  insert into public.company_shift_rules (company_id, strict_start, strict_end, changed_by, changed_at, note)
  values (p_company, coalesce(p_strict_start, false), coalesce(p_strict_end, false), (select auth.uid()), now(), left(p_note, 300))
  on conflict (company_id) do update
    set strict_start = excluded.strict_start, strict_end = excluded.strict_end,
        changed_by = excluded.changed_by, changed_at = now(), note = excluded.note;
  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, (select auth.uid()), 'shift_rules',
          jsonb_build_object('strict_start', coalesce(p_strict_start, false), 'strict_end', coalesce(p_strict_end, false)));
end $$;
revoke all on function public.set_company_shift_rules(uuid, boolean, boolean, text) from public, anon;
grant execute on function public.set_company_shift_rules(uuid, boolean, boolean, text) to authenticated;

-- Solo la empresa de pruebas de las máquinas arranca encendida (en la base real y en staging; si no existe, no hace nada).
insert into public.company_shift_rules (company_id, strict_start, strict_end, note)
select c.id, true, true, 'Encendido solo en la empresa de pruebas de máquinas (2026-12-18)'
  from public.companies c where c.name = 'PRUEBA Claude (borrar)'
on conflict (company_id) do nothing;

-- ───────────────────────── A9: inicio con ubicación / selfie ─────────────────────────
alter table public.shift_verifications
  add column if not exists location_state text check (location_state in ('pending', 'confirmed', 'outside', 'timeout'));
comment on column public.shift_verifications.location_state is
  'Solo inicios "sin ubicación" (selfie): pending = esperando el primer latido con GPS; confirmed = dentro; outside = fuera; timeout = 10 min sin ubicación.';

-- La selfie va al mismo bucket privado de fotos de incidente (lo ven supervisor, administrador y monitoreo con el aviso).
-- Ruta: <empresa>/<sitio>/<id del inicio de turno>.jpg. Solo el guarda dueño de ese inicio de turno la sube.
create or replace function private.can_upload_incident_photo(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select l.author_id = (select auth.uid())
       and l.category = 'incidente'
       and private.user_role() = 'guard'
       and p_name = l.company_id::text || '/' || l.site_id::text || '/' || l.id::text || '.jpg'
       and exists (select 1 from public.guard_sites gs
                   where gs.site_id = l.site_id and gs.guard_id = (select auth.uid()) and gs.active)
    from public.site_log l
    where l.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))), false)
  or coalesce((
    select true
    from public.shift_verifications v
    where v.client_id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))
      and v.guard_id = (select auth.uid())
      and v.kind = 'shift_start'
      and v.photo_path = p_name
      and private.user_role() = 'guard'), false)
$$;

-- ───────────────────────── Inicio de turno (A3 + A9) ─────────────────────────
-- Misma firma de siempre. Interruptor apagado = idéntico a la versión anterior.
-- Se reemplaza la firma anterior por una con un parámetro más AL FINAL y con valor por defecto (precisión del GPS en metros):
-- los APK viejos siguen llamando con los 13 de antes y funcionan igual.
drop function if exists public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid);
create or replace function public.record_verification(
  p_client_id uuid, p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real,
  p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text,
  p_photo_path text, p_happened_at timestamptz default null, p_phone_key uuid default null,
  p_accuracy_m real default null)
returns table (r_id uuid, r_within boolean, r_flagged boolean, r_reason text)
language plpgsql security definer set search_path = '' as $$
declare
  v_lat double precision := p_lat;
  v_lng double precision := p_lng;
  v public.shift_verifications%rowtype;
  rec record;
  v_co uuid;
  v_strict boolean := false;
  v_site public.sites%rowtype;
  v_dist double precision;
  v_nogps boolean := false;
begin
  if p_client_id is not null then
    select * into v from public.shift_verifications where client_id = p_client_id;
    if found then
      if v.guard_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select v.id, v.within_perimeter, v.flagged, v.flag_reason;
      return;
    end if;
  end if;
  select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
  v_strict := p_kind = 'shift_start' and private.shift_rule(v_co, 'strict_start');

  -- Candado de teléfonos. Estricto: SIEMPRE se valida (un registro atrasado ya no lo salta).
  if p_kind = 'shift_start' and (v_strict or not private.is_offline(p_happened_at)) then
    if private.phones_required_for(v_co, p_site_id)
       and not exists (select 1 from public.company_phones f
                        where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved')
       and not private.phone_grant_ok(v_co, (select auth.uid()), true) then
      raise exception 'teléfono no registrado' using errcode = '22023';
    end if;
  end if;

  -- Ubicación del toque (el GPS y la hora que mandó el teléfono, no los de cuando llegó la señal).
  if v_strict then
    select s.* into v_site
      from public.sites s join public.guard_sites gs on gs.site_id = s.id
     where s.id = p_site_id and s.active and gs.guard_id = (select auth.uid()) and gs.active;
    if found then   -- si no está asignado, register_verification lo rechaza con su mensaje de siempre
      -- Precisión del GPS (en metros) peor que 100 = no sirve: se trata como "sin GPS" (selfie).
      if v_lat is null or v_lng is null or coalesce(p_accuracy_m, 0) > 100 then
        v_nogps := true;
        v_lat := null;
        v_lng := null;
        if p_photo_path is null or p_client_id is null
           or p_photo_path <> v_site.company_id::text || '/' || p_site_id::text || '/' || p_client_id::text || '.jpg' then
          raise exception 'sin ubicación: tome una selfie en el puesto para iniciar el turno' using errcode = '22023';
        end if;
      else
        v_dist := 6371000 * 2 * asin(least(1, sqrt(
            power(sin(radians(v_lat - v_site.lat) / 2), 2)
            + cos(radians(v_site.lat)) * cos(radians(v_lat)) * power(sin(radians(v_lng - v_site.lng) / 2), 2))));
        -- Se descuenta la precisión que reporta el propio GPS: un error de unos metros no deja el puesto sin abrir.
        if v_dist - greatest(coalesce(p_accuracy_m, 0), 0) > v_site.radius_m then
          raise exception 'fuera del perímetro del sitio (a % m): debe estar en el puesto para iniciar el turno', round(v_dist)
            using errcode = '22023';
        end if;
      end if;
    end if;
  end if;

  select * into rec from public.register_verification(p_site_id, p_device_id, p_kind, p_method, p_face_score,
                                                     p_matched_guard_id, v_lat, v_lng, p_fallback_reason, p_photo_path);
  update public.shift_verifications
     set client_id = p_client_id, happened_at = private.device_time(p_happened_at), offline = private.is_offline(p_happened_at),
         location_state = case when v_nogps then 'pending' end
   where id = rec.r_id;
  if v_nogps then
    update public.alerts
       set photo_path = p_photo_path,
           detail = 'Inició turno SIN ubicación (GPS apagado, sin señal o muy impreciso), con selfie en el puesto. Se confirma con su primera ubicación; '
                    || 'si pasan 10 minutos sin ubicación pasa a roja.'
     where source = 'verification' and source_id = rec.r_id;
  end if;
  return query select rec.r_id, rec.r_within, rec.r_flagged, rec.r_reason;
end $$;
revoke all on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid, real) from public, anon;
grant execute on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid, real) to authenticated;

-- Recibir el puesto (A3): estricto = siempre se valida el teléfono (atrasado o sin llave también). Cambiar de puesto
-- (rotate_post) no se revisa, como siempre: el guarda ya está en turno.
create or replace function public.record_handover(
  p_client_id uuid, p_post_id uuid, p_kind text, p_items jsonb, p_note text default null,
  p_device_id uuid default null, p_shift_id uuid default null, p_orders_seen boolean default false,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null,
  p_phone_key uuid default null)
returns table (r_id uuid, r_result text, r_severity text, r_detail text)
language plpgsql security definer set search_path = '' as $$
declare
  h public.post_handovers%rowtype;
  rec record;
  v_co uuid;
  v_site uuid;
  v_strict boolean;
begin
  if p_client_id is not null then
    select * into h from public.post_handovers where client_id = p_client_id;
    if found then
      if h.actor_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select h.id, h.result, h.severity,
        (select a.detail from public.alerts a where a.source = 'handover' and a.source_id = h.id);
      return;
    end if;
  end if;
  if p_kind = 'reception' then
    select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
    v_strict := private.shift_rule(v_co, 'strict_start')
                and coalesce(current_setting('app.rotation', true), 'off') <> 'on';
    if v_strict or (p_phone_key is not null and not private.is_offline(p_happened_at)) then
      select sp.site_id into v_site from public.site_posts sp where sp.id = p_post_id;
      -- Estricto: recibir el puesto exige haber iniciado turno (llegada aceptada, no rechazada ni fuera/sin ubicación).
      if v_strict and private.user_role() = 'guard' and v_site is not null
         and not exists (select 1 from public.shift_verifications v
                          where v.guard_id = (select auth.uid()) and v.site_id = v_site and v.kind = 'shift_start'
                            and v.created_at > now() - interval '14 hours'
                            and (v.location_state is null or v.location_state in ('pending', 'confirmed'))) then
        raise exception 'primero inicie su turno en el puesto: falta su llegada aceptada' using errcode = '22023';
      end if;
      if v_site is not null and private.phones_required_for(v_co, v_site)
         and not exists (select 1 from public.company_phones f
                          where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved')
         and not private.phone_grant_ok(v_co, (select auth.uid()), true) then
        raise exception 'teléfono no registrado' using errcode = '22023';
      end if;
    end if;
  end if;
  select * into rec from public.submit_handover(p_post_id, p_kind, p_items, p_note, p_device_id, p_shift_id,
                                               p_orders_seen, p_lat, p_lng);
  update public.post_handovers
     set client_id = p_client_id, happened_at = private.device_time(p_happened_at), offline = private.is_offline(p_happened_at)
   where id = rec.r_id;
  return query select rec.r_id, rec.r_result, rec.r_severity, rec.r_detail;
end $$;
revoke all on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid) from public, anon;
grant execute on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid) to authenticated;

-- Confirmación del inicio "sin ubicación" con el primer latido que traiga GPS (corre cada minuto).
create or replace function private.shift_location_tick() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  v record;
  b record;
  v_n int := 0;
  v_at timestamptz;
  v_name text;
  v_sname text;
  v_hm text;
begin
  for v in select * from public.shift_verifications where location_state = 'pending' and created_at > now() - interval '2 days' loop
    v_at := coalesce(v.happened_at, v.created_at);
    select g.full_name, s.name into v_name, v_sname
      from public.profiles g, public.sites s where g.id = v.guard_id and s.id = v.site_id;
    select * into b from public.guard_beats x
     where x.guard_id = v.guard_id and x.site_id = v.site_id and x.happened_at >= v_at and x.inside_site is not null
     order by x.happened_at limit 1;
    if found and b.inside_site then
      v_hm := to_char(b.happened_at at time zone private.photo_tz(), 'HH24:MI');
      update public.shift_verifications set location_state = 'confirmed', within_perimeter = true where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Confirmado solo: la primera ubicación del guarda (' || v_hm || ') está dentro del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      v_n := v_n + 1;
    elsif found then
      v_hm := to_char(b.happened_at at time zone private.photo_tz(), 'HH24:MI');
      update public.shift_verifications set location_state = 'outside' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: su primera ubicación (' || v_hm || ') está fuera del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
      values (v.company_id, v.site_id, v.guard_id, 'verification', md5(v.id::text || '|fuera')::uuid, 'red',
              'Inicio de turno fuera del perímetro',
              coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS; su primera ubicación (' || v_hm
              || ') quedó a ' || coalesce(round(b.distance_m)::text, '?') || ' m, fuera del perímetro.', v.photo_path)
      on conflict (source, source_id) do nothing;
      v_n := v_n + 1;
    elsif now() - v_at >= interval '10 minutes' then
      update public.shift_verifications set location_state = 'timeout' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: pasaron 10 minutos sin ninguna ubicación del guarda.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
      values (v.company_id, v.site_id, v.guard_id, 'verification', md5(v.id::text || '|sinubicacion')::uuid, 'red',
              'Inicio de turno sin ubicación (10 min)',
              coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS, y en 10 minutos '
              || 'no mandó ninguna ubicación. No se sabe si está en el puesto.', v.photo_path)
      on conflict (source, source_id) do nothing;
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.shift_location_tick() from public, anon, authenticated;

-- ───────────────────────── Guarda de emergencia: asignación temporal ─────────────────────────
-- Cuando el supervisor/administrador pone a un guarda a cubrir un turno de OTRO sitio (shift_cover con un guarda), ese guarda
-- queda asignado al sitio SOLO por ese turno. Sin esto el servidor lo rechaza ("guarda no asignado a este sitio").
-- Se usa la misma asignación de siempre (guard_sites) marcada como temporal; cualquier cambio manual del administrador
-- a esa fila la vuelve normal. Todo queda en una bitácora que no se borra: quién lo mandó, a qué hora y hasta cuándo.
alter table public.guard_sites add column if not exists temp boolean not null default false;

create table if not exists public.guard_temp_assignments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  guard_id uuid not null references public.profiles(id) on delete cascade,
  shift_id uuid,
  cover_event_id uuid,
  assigned_by uuid references public.profiles(id) on delete set null,
  assigned_by_name text,
  assigned_by_role text,
  assigned_at timestamptz not null default now(),
  valid_until timestamptz not null,
  ended_at timestamptz,
  was_active boolean not null default false
);
create unique index if not exists guard_temp_assignments_event_uq on public.guard_temp_assignments (cover_event_id) where cover_event_id is not null;
create index if not exists guard_temp_assignments_open_idx on public.guard_temp_assignments (valid_until) where ended_at is null;
alter table public.guard_temp_assignments enable row level security;
revoke all on public.guard_temp_assignments from anon, authenticated;
grant select on public.guard_temp_assignments to authenticated;
drop policy if exists guard_temp_assignments_select on public.guard_temp_assignments;
create policy guard_temp_assignments_select on public.guard_temp_assignments for select to authenticated
  using (private.is_admin_of(company_id)
         or (private.user_role() = 'supervisor' and private.sees_site(site_id))
         or private.monitor_company() = company_id);
-- Historial: solo se cierra (ended_at); nunca se borra.
create or replace function private.guard_temp_assignments_fixed() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'el historial no se borra' using errcode = '42501'; end if;
  if row(new.company_id, new.site_id, new.guard_id, new.assigned_by, new.assigned_at, new.valid_until, new.was_active)
     is distinct from row(old.company_id, old.site_id, old.guard_id, old.assigned_by, old.assigned_at, old.valid_until, old.was_active) then
    raise exception 'el historial no se cambia' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_temp_assignments_fixed on public.guard_temp_assignments;
create trigger trg_guard_temp_assignments_fixed before update or delete on public.guard_temp_assignments
  for each row execute function private.guard_temp_assignments_fixed();

-- Cualquier escritura manual sobre guard_sites quita la marca temporal (el administrador decidió algo).
create or replace function private.guard_sites_temp_clear() returns trigger
language plpgsql set search_path = '' as $$
begin
  if coalesce(current_setting('app.temp_assign', true), 'off') <> 'on' then
    new.temp := false;
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_sites_temp_clear on public.guard_sites;
create trigger trg_guard_sites_temp_clear before insert or update on public.guard_sites
  for each row execute function private.guard_sites_temp_clear();

create or replace function private.cover_temp_assign() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  sh public.shifts%rowtype;
  gs public.guard_sites%rowtype;
  v_by text;
  v_had boolean;
begin
  if new.event <> 'covered' or new.cover_kind is distinct from 'guard' or new.covered_by is null or new.shift_id is null then
    return null;
  end if;
  if not private.shift_rule(new.company_id, 'strict_start') then return null; end if;
  select * into sh from public.shifts where id = new.shift_id;
  if sh.id is null then return null; end if;
  select * into gs from public.guard_sites where guard_id = new.covered_by and site_id = sh.site_id;
  v_had := found;
  if v_had and gs.active and not gs.temp then return null; end if;   -- ya está asignado de verdad
  perform set_config('app.temp_assign', 'on', true);
  if v_had then
    update public.guard_sites set active = true, temp = true, post_id = coalesce(sh.post_id, post_id)
     where guard_id = new.covered_by and site_id = sh.site_id;
  else
    insert into public.guard_sites (guard_id, site_id, company_id, active, post_id, temp)
    values (new.covered_by, sh.site_id, new.company_id, true, sh.post_id, true);
  end if;
  perform set_config('app.temp_assign', 'off', true);
  select full_name into v_by from public.profiles where id = new.actor_id;
  insert into public.guard_temp_assignments (company_id, site_id, guard_id, shift_id, cover_event_id, assigned_by, assigned_by_name,
                                             assigned_by_role, assigned_at, valid_until, was_active)
  values (new.company_id, sh.site_id, new.covered_by, sh.id, new.id, new.actor_id, coalesce(v_by, new.actor_name), new.actor_role,
          now(), sh.ends_at + interval '2 hours', coalesce(v_had and gs.active, false))
  on conflict do nothing;
  return null;
exception when others then
  perform set_config('app.temp_assign', 'off', true);
  raise warning 'cover_temp_assign: %', sqlerrm;
  return null;
end $$;
revoke all on function private.cover_temp_assign() from public, anon, authenticated;
drop trigger if exists trg_cover_temp_assign on public.shift_events;
create trigger trg_cover_temp_assign after insert on public.shift_events
  for each row execute function private.cover_temp_assign();

-- Vence al terminar el turno (+2 h) y solo si el guarda ya no tiene el puesto.
create or replace function private.temp_assign_tick() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_n int := 0;
begin
  for t in select * from public.guard_temp_assignments a
            where a.ended_at is null and a.valid_until <= now()
  loop
    if exists (select 1 from public.site_posts sp, lateral private.post_occupants(sp.id) o
                where sp.site_id = t.site_id and o.guard_id = t.guard_id) then
      continue;  -- sigue en el puesto: no se le quita la asignación a media guardia
    end if;
    perform set_config('app.temp_assign', 'on', true);
    update public.guard_sites set active = false
     where guard_id = t.guard_id and site_id = t.site_id and temp;
    perform set_config('app.temp_assign', 'off', true);
    update public.guard_temp_assignments set ended_at = now() where id = t.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.temp_assign_tick() from public, anon, authenticated;

-- ───────────────────────── A4: puesto sin entrega ─────────────────────────
insert into public.alert_rules
  (kind, label, seen_by, born_after_min, alarm, enabled, level, can_disable, timer_label, today_min, floor_min, super_floor_min, max_min, sort)
values
  ('puesto_no_entregado', 'El guarda no entregó el puesto', array['supervisor','monitoreo','admin'], 10, false, true, 'yellow', true,
   'Minutos después del fin del turno sin relevo ni entrega', 10, 5, 1, 60, 21)
on conflict (kind) do nothing;

create or replace function private.alert_kind(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case
    when a.source = 'panic' then 'panic'
    when a.source = 'relief' and a.title = 'Puesto sin guarda' then 'puesto_sin_guarda'
    when a.source = 'relief' and a.title = 'No entregó el puesto' then 'puesto_no_entregado'
    when a.source = 'relief' then 'relevo_no_llego'
    when a.source = 'late_start' and a.title like 'El puesto sigue sin guarda%' then 'puesto_sigue_sin_guarda'
    when a.source = 'late_start' then 'no_inicio_turno'
    when a.source = 'presence' and a.title = 'Sin señales del guarda' then 'sin_senales'
    when a.source = 'presence' and a.title = 'Guarda fuera del puesto' then 'fuera_del_puesto'
    when a.source = 'presence' then 'sin_ubicacion'
    when a.source = 'handover' then 'relevo_sin_entrega'
    when a.source = 'photo' and a.title like 'Foto pedida%' then 'foto_pedida'
    when a.source = 'photo' then 'foto_no_tomada'
    when a.source = 'verification' then 'verificacion_inicio'
    when a.source = 'works' then 'permiso_obra'
    when a.title like 'Registro no aceptado%' or a.title like 'Teléfono no registrado:%' then 'registro_no_aceptado'
    when a.title like 'Incidente reportado%' or a.title like 'Parte del incidente%' then 'incidente'
    when a.title like 'Supervisor sin actividad%' then 'supervisor_sin_actividad'
    when a.title = 'Sin monitoreo' then 'sin_monitoreo'
    when a.title = 'Sitio sin números de emergencia' then 'sitio_sin_emergencia'
    when a.title = 'Ubicación imprecisa' then 'ubicacion_imprecisa'
    when a.title like 'Teléfono sin permiso%' then 'telefono_no_molestar'
    else 'otro'
  end
$$;
revoke all on function private.alert_kind(public.alerts) from public, anon, authenticated;

-- Cada minuto, solo empresas con strict_end. Una sola alerta por recepción y por tipo (la llave lleva el id de la recepción).
create or replace function private.shift_end_tick() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  p record;
  o record;
  v_end timestamptz;
  v_start timestamptz;
  g public.guard_presence%rowtype;
  v_name text;
  v_hm text;
  v_yellow int := 0;
  v_red int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, sp.shift_hours, st.company_id
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
      join public.company_shift_rules r on r.company_id = st.company_id and r.strict_end
     where sp.active
  loop
    for o in select * from private.post_occupants(p.id) loop
      -- Fin del turno de este guarda: el turno programado que terminó después de recibir; si no hay turnos, las horas del puesto.
      if exists (select 1 from public.shifts x
                  where x.guard_id = o.guard_id and x.site_id = p.site_id and not x.cancelled
                    and (x.post_id is null or x.post_id = p.id) and x.starts_at <= now() and x.ends_at > now()) then
        continue;  -- tiene un turno vigente: no ha terminado
      end if;
      select x.ends_at into v_end from public.shifts x
       where x.guard_id = o.guard_id and x.site_id = p.site_id and not x.cancelled
         and (x.post_id is null or x.post_id = p.id) and x.ends_at <= now() and x.ends_at > o.since
         and x.ends_at > now() - interval '3 days'
       order by x.ends_at desc limit 1;
      if v_end is null then
        if exists (select 1 from public.shifts x where x.guard_id = o.guard_id and x.site_id = p.site_id and not x.cancelled
                    and x.starts_at <= o.since + interval '1 hour' and x.ends_at > o.since - interval '1 hour') then
          continue;  -- su turno existe pero no terminó después de recibir: no se mide con las horas del puesto
        end if;
        v_end := o.since + make_interval(hours => p.shift_hours);
      end if;
      if v_end > now() - interval '10 minutes' then continue; end if;

      select full_name into v_name from public.profiles where id = o.guard_id;
      v_hm := to_char(v_end at time zone private.photo_tz(), 'HH24:MI');
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|noentrego')::uuid, 'yellow',
              'No entregó el puesto',
              p.name || ': ' || coalesce(v_name, 'El guarda') || ' debía terminar a las ' || v_hm || ' y sigue sin entregar el puesto ni llegó el relevo.')
      on conflict (source, source_id) do nothing;
      if found then v_yellow := v_yellow + 1; end if;

      -- Roja: salió del perímetro o perdió el latido 5 min, y no queda otro guarda en el puesto.
      if exists (select 1 from private.post_occupants(p.id) o2 where o2.guard_id <> o.guard_id) then continue; end if;
      select * into g from public.guard_presence where guard_id = o.guard_id and site_id = p.site_id;
      if not found then continue; end if;
      v_start := null;
      if g.outside_since is not null then
        v_start := greatest(v_end, g.outside_since);
      elsif g.last_beat_at < now() - interval '5 minutes' then
        v_start := greatest(v_end, g.last_beat_at);
      end if;
      if v_start is not null and now() - v_start >= interval '5 minutes' then
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|left')::uuid, 'red',
                'Puesto sin guarda',
                p.name || ': terminó el turno de ' || coalesce(v_name, 'el guarda') || ' (' || v_hm || '), no entregó y '
                || case when g.outside_since is not null then 'salió del perímetro' else 'dejó de reportar' end
                || '. Nadie tiene el puesto.')
        on conflict (source, source_id) do nothing;
        -- Si el aviso amarillo sigue abierto, la regla de "un caso por hecho" (alert_one_case) NO crea otra fila: sube ese mismo
        -- caso a roja con el título "Puesto sin guarda". Por eso no hay duplicado.
        if found then v_red := v_red + 1; end if;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('amarillas', v_yellow, 'rojas', v_red);
end $$;
revoke all on function private.shift_end_tick() from public, anon, authenticated;

-- Entregar o llegar el relevo cierra las dos (solo las de esta función: llaves con el id de la recepción).
create or replace function private.shift_end_close() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = case when new.kind = 'delivery' then 'Resuelta: el guarda entregó el puesto.' else 'Resuelta: llegó el relevo.' end
   where a.source = 'relief' and a.reviewed_at is null and a.post_id = new.post_id
     and a.title in ('No entregó el puesto', 'Puesto sin guarda')
     and a.source_id in (select md5(h.id::text || '|noentrego')::uuid from public.post_handovers h
                          where h.post_id = new.post_id and h.kind = 'reception' and h.created_at > now() - interval '3 days'
                         union all
                         select md5(h.id::text || '|left')::uuid from public.post_handovers h
                          where h.post_id = new.post_id and h.kind = 'reception' and h.created_at > now() - interval '3 days')
     and ((new.kind = 'delivery' and a.guard_id = new.actor_id) or (new.kind = 'reception' and a.guard_id is distinct from new.actor_id));
  return null;
end $$;
revoke all on function private.shift_end_close() from public, anon, authenticated;
drop trigger if exists trg_shift_end_close on public.post_handovers;
create trigger trg_shift_end_close after insert on public.post_handovers
  for each row execute function private.shift_end_close();

-- ───────────────────────── Tarea programada (cada minuto, una sola) ─────────────────────────
create or replace function private.shift_rules_tick() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_loc int; v_tmp int; v_end jsonb;
begin
  v_loc := private.shift_location_tick();
  v_tmp := private.temp_assign_tick();
  v_end := private.shift_end_tick();
  return jsonb_build_object('ubicacion', v_loc, 'temporales', v_tmp, 'fin_de_turno', v_end);
end $$;
revoke all on function private.shift_rules_tick() from public, anon, authenticated;

do $mig$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('shift-rules-tick') where exists (select 1 from cron.job where jobname = 'shift-rules-tick');
    perform cron.schedule('shift-rules-tick', '55 seconds', 'select private.shift_rules_tick()');
  end if;
end $mig$;

-- ───────────────────────── Título claro cuando el rechazo es por el teléfono ─────────────────────────
-- Antes: "No se guardó: Recepción · Garita principal de X". Ahora, si el motivo es "teléfono no registrado":
-- "Teléfono no registrado: Recepción · Garita principal de X". Los demás rechazos conservan "No se guardó: …".
-- Las alertas viejas no se tocan (el historial no se reescribe); las funciones que reconocen estas alertas aceptan ambos títulos.
create or replace function public.report_rejected_op(p_id uuid, p_site_id uuid, p_kind text, p_label text, p_error text, p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_alert uuid;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
  if v_alert is not null then
    return v_alert;
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.active and gs.guard_id = v_uid and gs.active and (p_site_id is null or s.id = p_site_id)
   order by (s.id = p_site_id) desc nulls last
   limit 1;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, v_site.id, v_uid, 'other', p_id, 'orange',
          left(case when coalesce(p_error, '') like '%teléfono no registrado%' then 'Teléfono no registrado: ' else 'No se guardó: ' end
               || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro'))
               || ' de ' || coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'un guarda'), 120),
          left('El teléfono del guarda lo envió pero no quedó guardado. Motivo: ' || coalesce(nullif(btrim(p_error), ''), 'sin motivo')
               || coalesce('. Hora del teléfono: ' || to_char(p_happened_at at time zone 'America/Guatemala', 'HH24:MI'), '')
               || '. Llame al guarda para confirmar qué pasó.', 500))
  on conflict (source, source_id) do nothing
  returning id into v_alert;
  return v_alert;
end $$;
revoke all on function public.report_rejected_op(uuid, uuid, text, text, text, timestamptz) from public, anon;
grant execute on function public.report_rejected_op(uuid, uuid, text, text, text, timestamptz) to authenticated;

-- Las funciones de "aprobar el teléfono desde la alerta" reconocen también el título nuevo (reemplazo exacto del texto actual).
do $mig$
declare
  f record;
  d text;
  v_n int := 0;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public', 'private') and p.prosrc like '%No se guardó:%' and p.proname <> 'report_rejected_op'
  loop
    d := pg_get_functiondef(f.oid);
    if position('Teléfono no registrado:%' in d) > 0 then v_n := v_n + 1; continue; end if;
    d := replace(d, 'a.title not like ''No se guardó:%''', 'a.title not like ''Teléfono no registrado:%'' and a.title not like ''No se guardó:%''');
    d := replace(d, 'a.title like ''No se guardó:%''', 'a.title like ''Teléfono no registrado:%'' or a.title like ''No se guardó:%''');
    execute d;
    v_n := v_n + 1;
  end loop;
  if v_n < 2 then raise exception 'se esperaban al menos 2 funciones de aprobar teléfono, hubo %', v_n; end if;
end $mig$;
