-- Llegada tarde: aviso que se cierra con "Visto" (Isaac, 2026-12-02).
-- Antes la tarjeta del sitio quedaba naranja ("Guarda llegó tarde") todo el turno y nadie podía quitarla.
-- Ahora el supervisor del sitio o el administrador la marcan "Visto": la tarjeta vuelve a verde, y la
-- llegada tarde queda guardada para siempre (quién la vio y cuándo). Monitoreo la ve pero no la cierra.
-- Aditivo e idempotente. El historial no se borra ni se edita.

create table if not exists public.late_arrival_seen (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  shift_id uuid not null unique,                 -- un solo "Visto" por turno (sin llave foránea: el historial sobrevive)
  guard_id uuid references public.profiles(id) on delete set null,
  guard_name text,
  scheduled_at timestamptz not null,             -- a qué hora le tocaba
  started_at timestamptz not null,               -- a qué hora inició de verdad
  late_min int not null,                         -- minutos tarde (sin contar la tolerancia)
  seen_by uuid references public.profiles(id) on delete set null,
  seen_name text,
  seen_role text,
  seen_at timestamptz not null default now()
);
create index if not exists late_arrival_seen_guard_idx on public.late_arrival_seen (guard_id, seen_at desc);
create index if not exists late_arrival_seen_site_idx on public.late_arrival_seen (site_id, seen_at desc);
alter table public.late_arrival_seen enable row level security;
revoke all on public.late_arrival_seen from anon;
revoke insert, update, delete, truncate, references, trigger on public.late_arrival_seen from authenticated;
drop policy if exists late_arrival_seen_select on public.late_arrival_seen;
create policy late_arrival_seen_select on public.late_arrival_seen for select to authenticated
  using (
    private.is_admin_of(company_id)
    or (private.user_role() = 'supervisor' and private.sees_site(site_id))
    or private.monitor_company() = company_id);

-- Lo que se registra no se cambia ni se borra.
drop trigger if exists trg_late_arrival_seen_fixed on public.late_arrival_seen;
create trigger trg_late_arrival_seen_fixed before update or delete on public.late_arrival_seen
  for each row execute function private.no_edit_log();

-- Puntualidad del sitio: ahora trae el id del turno y, si ya se marcó "Visto", quién y cuándo.
-- El estado pasa de 'late' a 'late_seen' (los teléfonos con la versión vieja ya no lo ven naranja).
create or replace function private.site_punctuality(p_site uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $f$
  select jsonb_build_object(
    'shift_id', sh.id,
    'name', p.full_name,
    'scheduled', sh.starts_at,
    'grace', sh.grace_minutes,
    'started_at', v.started,
    'late_min', case when v.started is not null
                     then greatest(0, floor(extract(epoch from (v.started - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', seen.seen_name,
    'seen_at', seen.seen_at,
    'status', case
      when v.started is null and now() > sh.starts_at + make_interval(mins => sh.grace_minutes) then 'missing'
      when v.started is null then 'waiting'
      when v.started > sh.starts_at + make_interval(mins => sh.grace_minutes) then
        case when seen.id is not null then 'late_seen' else 'late' end
      else 'on_time' end)
  from public.shifts sh
  left join public.profiles p on p.id = sh.guard_id
  left join lateral (
    select min(coalesce(sv.happened_at, sv.created_at)) as started
      from public.shift_verifications sv
     where sv.guard_id = sh.guard_id and sv.site_id = sh.site_id and sv.kind = 'shift_start'
       and coalesce(sv.happened_at, sv.created_at) between sh.starts_at - interval '2 hours' and sh.ends_at
  ) v on true
  left join public.late_arrival_seen seen on seen.shift_id = sh.id
  where sh.site_id = p_site and not coalesce(sh.cancelled, false)
    and sh.starts_at <= now() and sh.starts_at > now() - interval '24 hours'
  order by sh.starts_at desc
  limit 1
$f$;
revoke all on function private.site_punctuality(uuid) from public, anon, authenticated;

-- "Visto": solo supervisor del sitio y administradores (monitoreo no cierra). Repetirlo no hace nada.
create or replace function public.mark_late_seen(p_shift uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_p jsonb;
  v_name text;
  v_role text := private.user_role()::text;
  v_guard uuid;
begin
  select s.* into v_site from public.shifts sh join public.sites s on s.id = sh.site_id where sh.id = p_shift;
  if v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if exists (select 1 from public.late_arrival_seen where shift_id = p_shift) then
    return;  -- ya estaba visto
  end if;
  v_p := private.site_punctuality(v_site.id);
  if v_p is null or v_p ->> 'shift_id' <> p_shift::text or v_p ->> 'status' <> 'late' then
    raise exception 'Ese aviso ya no está activo.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select guard_id into v_guard from public.shifts where id = p_shift;
  insert into public.late_arrival_seen
    (company_id, site_id, shift_id, guard_id, guard_name, scheduled_at, started_at, late_min, seen_by, seen_name, seen_role)
  values (v_site.company_id, v_site.id, p_shift, v_guard, v_p ->> 'name',
          (v_p ->> 'scheduled')::timestamptz, (v_p ->> 'started_at')::timestamptz,
          coalesce((v_p ->> 'late_min')::int, 0), v_uid, v_name,
          case when v_role = 'supervisor' then 'supervisor' else 'admin' end)
  on conflict (shift_id) do nothing;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'late_arrival_seen', v_guard,
          v_site.name || ' · ' || coalesce(v_p ->> 'name', '') || ' · ' || coalesce(v_p ->> 'late_min', '0') || ' min tarde');
end $$;
revoke all on function public.mark_late_seen(uuid) from public, anon;
grant execute on function public.mark_late_seen(uuid) to authenticated;
