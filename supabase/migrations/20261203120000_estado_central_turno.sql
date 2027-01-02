-- Tanda 1 (Isaac, 2026-12-03): UN SOLO estado del turno.
-- Antes "¿llegó el guarda?" se calculaba en 4 sitios (site_punctuality, guard_duty, el tablero on_duty y el
-- teléfono). Ahora:
--   * shift_events: registro de hechos del turno (llegada, visto, falta cerrada, entrega). No se edita ni se borra.
--   * private.shift_state(turno): la ÚNICA función que dice en qué estado está un turno. Se calcula leyendo los
--     eventos y la hora, así que el paso del tiempo no puede dejarlo viejo.
--   * private.shift_apply(...): la ÚNICA puerta para anotar un evento (rechaza lo que el estado no permite).
--   * Todo lo demás (puntualidad, detalle del guarda, Turnos del admin, "de turno ahora", teléfono del guarda,
--     aviso "no ha iniciado") LEE ese estado y ya no recalcula.
-- Aditivo e idempotente. No toca pánico, cola del guarda ni permisos. Las funciones viejas de lectura de llegada
-- se reemplazan por lecturas del estado; las tablas viejas (arrival_marks, late_arrival_seen) se quedan como historial.

create table if not exists public.shift_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  shift_id uuid,                                  -- sin llave foránea: el historial sobrevive. Vacío si no había turno cargado.
  guard_id uuid references public.profiles(id) on delete set null,
  event text not null check (event in ('arrival', 'late_seen', 'absence_closed', 'delivered')),
  via text check (via in ('app', 'handover', 'manual')),
  happened_at timestamptz not null,
  actor_id uuid references public.profiles(id) on delete set null,
  actor_name text,
  actor_role text,
  reason text,
  outcome text check (outcome in ('justified', 'fault')),
  source_id uuid,                                 -- fila de origen: evita anotar dos veces lo mismo
  created_at timestamptz not null default now()
);
create unique index if not exists shift_events_source_uq on public.shift_events (event, source_id) where source_id is not null;
create index if not exists shift_events_shift_idx on public.shift_events (shift_id, event);
create index if not exists shift_events_guard_idx on public.shift_events (guard_id, site_id, happened_at);
alter table public.shift_events enable row level security;
revoke all on public.shift_events from anon;
revoke insert, update, delete, truncate, references, trigger on public.shift_events from authenticated;
drop policy if exists shift_events_select on public.shift_events;
create policy shift_events_select on public.shift_events for select to authenticated
  using (
    private.is_admin_of(company_id)
    or (private.user_role() = 'supervisor' and private.sees_site(site_id))
    or private.monitor_company() = company_id);
drop trigger if exists trg_shift_events_fixed on public.shift_events;
create trigger trg_shift_events_fixed before update or delete on public.shift_events
  for each row execute function private.no_edit_log();

-- A qué turno pertenece un hecho (guarda + sitio + hora). Con holgura opcional después del fin (entregas tardías).
create or replace function private.shift_for(p_guard uuid, p_site uuid, p_at timestamptz, p_after interval default interval '0')
returns uuid
language sql stable security definer set search_path = ''
as $$
  select sh.id from public.shifts sh
   where sh.guard_id = p_guard and sh.site_id = p_site and not coalesce(sh.cancelled, false)
     and p_at between sh.starts_at - interval '2 hours' and sh.ends_at + p_after
   order by abs(extract(epoch from (p_at - sh.starts_at))) limit 1
$$;
revoke all on function private.shift_for(uuid, uuid, timestamptz, interval) from public, anon, authenticated;

-- EL ESTADO DEL TURNO. Una sola función, la lee todo el mundo.
-- Estados: programado, esperando, en_puesto, tarde, tarde_visto, sin_llegada, ausente, falta, falta_justificada,
--          terminado, cancelado. (Va con los permisos de quien llama: ve lo que sus políticas le dejan ver.)
create or replace function private.shift_state(p_shift uuid)
returns jsonb
language sql stable security invoker set search_path = ''
as $f$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', sh.starts_at, 'ends_at', sh.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', arr.happened_at, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'late_min', case when arr.happened_at is not null
                     then greatest(0, floor(extract(epoch from (arr.happened_at - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at,
    'state', case
      when coalesce(sh.cancelled, false) then 'cancelado'
      when arr.happened_at is not null then
        case when arr.happened_at > sh.starts_at + make_interval(mins => sh.grace_minutes) then
               case when seen.id is not null or cl.id is not null or arr.via = 'manual' then 'tarde_visto' else 'tarde' end
             when dl.id is not null or now() > sh.ends_at then 'terminado'
             else 'en_puesto' end
      when cl.id is not null then case cl.outcome when 'fault' then 'falta' else 'falta_justificada' end
      when now() < sh.starts_at then 'programado'
      when now() <= sh.starts_at + make_interval(mins => sh.grace_minutes) then 'esperando'
      when now() <= sh.ends_at then 'sin_llegada'
      else 'ausente' end)
  from public.shifts sh
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between sh.starts_at - interval '2 hours' and sh.ends_at))
     order by case e.via when 'app' then 1 when 'handover' then 2 else 3 end, e.happened_at
     limit 1) arr on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = sh.id
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = sh.id
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between sh.starts_at - interval '2 hours' and sh.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$f$;
revoke all on function private.shift_state(uuid) from public, anon;
grant execute on function private.shift_state(uuid) to authenticated;

-- LA PUERTA ÚNICA para anotar un hecho del turno. Lo que el estado no permite, se rechaza en español.
create or replace function private.shift_apply(
  p_shift uuid, p_event text, p_via text, p_at timestamptz, p_actor uuid default null,
  p_reason text default null, p_outcome text default null, p_source uuid default null,
  p_guard uuid default null, p_site uuid default null, p_actor_name text default null, p_actor_role text default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  sh public.shifts%rowtype;
  v_guard uuid := p_guard;
  v_site uuid := p_site;
  v_company uuid;
  v_state text;
  v_name text := p_actor_name;
  v_role text := p_actor_role;
  v_id uuid;
begin
  if p_shift is not null then
    select * into sh from public.shifts where id = p_shift;
    v_guard := coalesce(sh.guard_id, v_guard);
    v_site := coalesce(sh.site_id, v_site);
    v_company := sh.company_id;
  end if;
  if v_company is null and v_site is not null then
    select company_id into v_company from public.sites where id = v_site;
  end if;
  if v_company is null then
    raise exception 'turno sin sitio' using errcode = '22023';
  end if;

  -- Transiciones que las personas piden a mano: la base las valida.
  if p_shift is not null and (p_via = 'manual' or p_event in ('late_seen', 'absence_closed')) then
    v_state := private.shift_state(p_shift) ->> 'state';
    if p_event = 'arrival' and p_via = 'manual' and v_state not in ('esperando', 'sin_llegada', 'ausente') then
      raise exception 'Este turno ya tiene llegada o no admite marcarla (estado: %).', v_state using errcode = '22023';
    end if;
    if p_event = 'late_seen' and v_state <> 'tarde' then
      raise exception 'Ese aviso ya no está activo.' using errcode = '22023';
    end if;
  end if;

  if v_name is null and p_actor is not null then
    select full_name, role::text into v_name, v_role from public.profiles where id = p_actor;
  end if;

  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at,
                                   actor_id, actor_name, actor_role, reason, outcome, source_id)
  values (v_company, v_site, p_shift, v_guard, p_event, p_via, coalesce(p_at, now()),
          p_actor, v_name, v_role, p_reason, p_outcome, p_source)
  on conflict (event, source_id) where source_id is not null do nothing
  returning id into v_id;
  return v_id;
end $$;
revoke all on function private.shift_apply(uuid, text, text, timestamptz, uuid, text, text, uuid, uuid, uuid, text, text) from public, anon, authenticated;

-- ---------- Los hechos que escribe el guarda llegan al estado por disparadores (nunca deshacen su registro) ----------
create or replace function private.shift_events_from_verification() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_at timestamptz := coalesce(new.happened_at, new.created_at);
begin
  begin
    if new.kind = 'shift_start' then
      perform private.shift_apply(private.shift_for(new.guard_id, new.site_id, v_at), 'arrival', 'app', v_at,
                                  new.guard_id, null, null, new.id, new.guard_id, new.site_id);
    end if;
  exception when others then
    raise warning 'shift_events_from_verification: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.shift_events_from_verification() from public, anon, authenticated;
drop trigger if exists trg_shift_events_verification on public.shift_verifications;
create trigger trg_shift_events_verification after insert on public.shift_verifications
  for each row execute function private.shift_events_from_verification();

create or replace function private.shift_events_from_handover() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_at timestamptz := coalesce(new.happened_at, new.created_at);
begin
  begin
    if new.actor_id is not null and new.kind = 'reception' then
      perform private.shift_apply(private.shift_for(new.actor_id, new.site_id, v_at), 'arrival', 'handover', v_at,
                                  new.actor_id, null, null, new.id, new.actor_id, new.site_id);
    elsif new.actor_id is not null and new.kind = 'delivery' then
      perform private.shift_apply(private.shift_for(new.actor_id, new.site_id, v_at, interval '4 hours'), 'delivered', 'handover', v_at,
                                  new.actor_id, null, null, new.id, new.actor_id, new.site_id);
    end if;
  exception when others then
    raise warning 'shift_events_from_handover: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.shift_events_from_handover() from public, anon, authenticated;
drop trigger if exists trg_shift_events_handover on public.post_handovers;
create trigger trg_shift_events_handover after insert on public.post_handovers
  for each row execute function private.shift_events_from_handover();

-- Cuando alguien cierra el caso "no ha iniciado su turno" (justificada o falta), el turno queda con esa decisión.
create or replace function private.shift_events_from_alert() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_shift uuid;
begin
  begin
    if new.source = 'late_start' and new.case_state = 'closed' and old.case_state is distinct from 'closed'
       and coalesce(new.closed_role, '') <> 'system' and new.case_outcome in ('justified', 'fault') then
      select sh.id into v_shift from public.shifts sh
       where sh.site_id = new.site_id and sh.guard_id is not distinct from new.guard_id
         and new.source_id in (md5(sh.id::text || '|late')::uuid, md5(sh.id::text || '|30')::uuid)
       limit 1;
      if v_shift is not null then
        perform private.shift_apply(v_shift, 'absence_closed', null, coalesce(new.closed_at, now()), new.closed_by,
                                    new.case_note, new.case_outcome, new.id, null, null, new.closed_name, new.closed_role);
      end if;
    end if;
  exception when others then
    raise warning 'shift_events_from_alert: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.shift_events_from_alert() from public, anon, authenticated;
drop trigger if exists trg_shift_events_alert on public.alerts;
create trigger trg_shift_events_alert after update of case_state on public.alerts
  for each row execute function private.shift_events_from_alert();

-- ---------- Llenar el estado con lo que ya existe (una sola vez; repetirlo no duplica) ----------
do $backfill$
declare r record;
begin
  for r in select * from public.shift_verifications where kind = 'shift_start' and created_at > now() - interval '60 days' loop
    perform private.shift_apply(private.shift_for(r.guard_id, r.site_id, coalesce(r.happened_at, r.created_at)), 'arrival', 'app',
                                coalesce(r.happened_at, r.created_at), r.guard_id, null, null, r.id, r.guard_id, r.site_id);
  end loop;
  for r in select * from public.post_handovers where kind in ('reception', 'delivery') and actor_id is not null
              and created_at > now() - interval '60 days' loop
    if r.kind = 'reception' then
      perform private.shift_apply(private.shift_for(r.actor_id, r.site_id, coalesce(r.happened_at, r.created_at)), 'arrival', 'handover',
                                  coalesce(r.happened_at, r.created_at), r.actor_id, null, null, r.id, r.actor_id, r.site_id);
    else
      perform private.shift_apply(private.shift_for(r.actor_id, r.site_id, coalesce(r.happened_at, r.created_at), interval '4 hours'), 'delivered', 'handover',
                                  coalesce(r.happened_at, r.created_at), r.actor_id, null, null, r.id, r.actor_id, r.site_id);
    end if;
  end loop;
  for r in select * from public.arrival_marks loop
    perform private.shift_apply(r.shift_id, 'arrival', 'manual', r.arrived_at, r.marked_by, r.reason, null, r.id,
                                null, null, r.marked_name, r.marked_role);
  end loop;
  for r in select * from public.late_arrival_seen loop
    perform private.shift_apply(r.shift_id, 'late_seen', null, r.seen_at, r.seen_by, null, null, r.id,
                                null, null, r.seen_name, r.seen_role);
  end loop;
  for r in select a.*, sh.id as sid from public.alerts a
             join public.shifts sh on sh.site_id = a.site_id and sh.guard_id is not distinct from a.guard_id
              and a.source_id in (md5(sh.id::text || '|late')::uuid, md5(sh.id::text || '|30')::uuid)
            where a.source = 'late_start' and a.case_state = 'closed' and coalesce(a.closed_role, '') <> 'system'
              and a.case_outcome in ('justified', 'fault') loop
    perform private.shift_apply(r.sid, 'absence_closed', null, coalesce(r.closed_at, now()), r.closed_by, r.case_note,
                                r.case_outcome, r.id, null, null, r.closed_name, r.closed_role);
  end loop;
exception when others then
  raise warning 'backfill estado del turno: %', sqlerrm;
end $backfill$;

-- ---------- Lectura 1: puntualidad del sitio (tablero de supervisor, monitoreo y admin) ----------
-- 'status' conserva los nombres de siempre para los teléfonos viejos; 'state' trae el estado nuevo.
create or replace function private.site_punctuality(p_site uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $f$
  select jsonb_build_object(
    'shift_id', sh.id,
    'name', p.full_name,
    'scheduled', sh.starts_at,
    'grace', sh.grace_minutes,
    'started_at', x.st -> 'arrived_at',
    'via', x.st -> 'via',
    'arrival_reason', x.st -> 'arrival_reason',
    'late_min', x.st -> 'late_min',
    'seen_by', coalesce(x.st ->> 'seen_by', case when x.st ->> 'via' = 'manual' then x.st ->> 'arrival_by' end),
    'seen_at', coalesce(x.st ->> 'seen_at', case when x.st ->> 'via' = 'manual' then x.st ->> 'arrived_at' end),
    'state', x.st ->> 'state',
    'closed_outcome', x.st -> 'closed_outcome',
    'status', case x.st ->> 'state'
      when 'esperando' then 'waiting'
      when 'programado' then 'waiting'
      when 'sin_llegada' then 'missing'
      when 'ausente' then 'missing'
      when 'tarde' then 'late'
      when 'tarde_visto' then 'late_seen'
      when 'falta' then 'closed'
      when 'falta_justificada' then 'closed'
      else 'on_time' end)
  from public.shifts sh
  left join public.profiles p on p.id = sh.guard_id
  cross join lateral (select private.shift_state(sh.id) as st) x
  where sh.site_id = p_site and not coalesce(sh.cancelled, false)
    and sh.starts_at <= now() and sh.starts_at > now() - interval '24 hours'
  order by sh.starts_at desc
  limit 1
$f$;
revoke all on function private.site_punctuality(uuid) from public, anon, authenticated;

-- ---------- Lectura 2: detalle del guarda de turno (la hora de llegada sale del estado) ----------
create or replace function private.guard_duty(p_site uuid, p_guard uuid, p_since timestamptz)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  cur public.shifts%rowtype;
  v_started timestamptz;
  v_block_end timestamptz;
  v_block_days int;
  v_relief jsonb;
begin
  select * into cur from public.shifts sh
   where sh.site_id = p_site and sh.guard_id = p_guard and not coalesce(sh.cancelled, false)
     and sh.starts_at <= now() + interval '2 hours' and sh.ends_at > now() - interval '24 hours'
   order by (now() between sh.starts_at and sh.ends_at) desc, sh.starts_at desc
   limit 1;

  if cur.id is not null then
    v_started := (private.shift_state(cur.id) ->> 'arrived_at')::timestamptz;

    with recursive b as (
      select cur.ends_at as e, 1 as n
      union all
      select sh.ends_at, b.n + 1
        from b
        join lateral (select s2.ends_at from public.shifts s2
                       where s2.site_id = p_site and s2.guard_id = p_guard and not coalesce(s2.cancelled, false)
                         and s2.starts_at > b.e - interval '1 hour' and s2.starts_at <= b.e + interval '18 hours'
                       order by s2.starts_at limit 1) sh on true
       where b.n < 21
    )
    select max(e), max(n) into v_block_end, v_block_days from b;

    select jsonb_build_object('name', p.full_name, 'phone', p.phone, 'starts_at', sh.starts_at)
      into v_relief
      from public.shifts sh
      left join public.profiles p on p.id = sh.guard_id
     where sh.site_id = p_site and sh.guard_id <> p_guard and not coalesce(sh.cancelled, false)
       and sh.starts_at >= v_block_end - interval '3 hours'
       and (cur.post_id is null or sh.post_id is null or sh.post_id = cur.post_id)
     order by sh.starts_at
     limit 1;
  end if;

  return jsonb_build_object(
    'on_post_since', p_since,
    'shift', case when cur.id is null then null else jsonb_build_object(
      'starts_at', cur.starts_at,
      'ends_at', cur.ends_at,
      'grace', cur.grace_minutes,
      'started_at', v_started,
      'state', private.shift_state(cur.id) ->> 'state',
      'diff_min', case when v_started is null then null
                       else floor(extract(epoch from (v_started - cur.starts_at)) / 60)::int end,
      'block_end', v_block_end,
      'block_days', v_block_days) end,
    'relief', v_relief);
end $$;
revoke all on function private.guard_duty(uuid, uuid, timestamptz) from public, anon, authenticated;

-- ---------- Lectura 3: quién tiene el puesto AHORA (una sola regla para tablero y teléfono) ----------
-- El que recibió el puesto y no lo entregó sigue de turno, pero solo si fue hace poco (un turno dura menos de
-- 14 horas) o si tiene un turno programado que cubre ahora. Una recepción vieja no es un turno.
create or replace function private.post_holders(p_site uuid)
returns table (post_id uuid, post_name text, guard_id uuid, since timestamptz, stale boolean)
language sql stable security definer set search_path = ''
as $$
  select l.post_id, sp.name, l.actor_id, l.created_at,
         (l.created_at <= now() - interval '14 hours'
          and not exists (select 1 from public.shifts sh
                           where sh.guard_id = l.actor_id and sh.site_id = p_site and not coalesce(sh.cancelled, false)
                             and now() between sh.starts_at and sh.ends_at))
    from (select distinct on (h.post_id) h.post_id, h.kind, h.actor_id, h.created_at
            from public.post_handovers h
           where h.site_id = p_site and h.kind in ('reception', 'delivery')
             and h.created_at > now() - interval '15 days'
           order by h.post_id, h.created_at desc, h.id desc) l
    join public.site_posts sp on sp.id = l.post_id and sp.active
   where l.kind = 'reception'
$$;
revoke all on function private.post_holders(uuid) from public, anon, authenticated;

create or replace function private.site_on_duty(p_site uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'post', h.post_name, 'guard_id', h.guard_id, 'name', p.full_name, 'phone', p.phone,
           'since', h.since, 'duty', private.guard_duty(p_site, h.guard_id, h.since),
           'shift_state', private.shift_state(private.shift_for(h.guard_id, p_site, now())) ->> 'state')
         order by h.post_name), '[]'::jsonb)
    from private.post_holders(p_site) h
    left join public.profiles p on p.id = h.guard_id
   where not h.stale
$$;
revoke all on function private.site_on_duty(uuid) from public, anon, authenticated;

-- Lo que el teléfono del guarda debe creer: dónde está de turno (o si su recepción quedó vieja).
create or replace function private.guard_duty_now(p_guard uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select case
    when h.post_id is null then null
    else jsonb_build_object('post_id', h.post_id, 'site_id', h.site_id, 'since', h.since,
                            'stale', h.stale,
                            'shift_state', private.shift_state(private.shift_for(p_guard, h.site_id, now())) ->> 'state')
  end
  from (select 1) o
  left join lateral (
    select x.post_id, gs.site_id, x.since, x.stale
      from public.guard_sites gs
      join public.sites s on s.id = gs.site_id and s.active
      cross join lateral private.post_holders(gs.site_id) x
     where gs.guard_id = p_guard and gs.active and x.guard_id = p_guard
     order by x.since desc
     limit 1) h on true
$$;
revoke all on function private.guard_duty_now(uuid) from public, anon, authenticated;

-- El tablero ("de turno ahora") y el contexto del guarda leen esa misma regla.
do $mig$
declare d text; p1 int; p2 int; m2 text := 'where l.kind = ''reception''), ''[]''::jsonb),';
begin
  d := pg_get_functiondef('public.supervisor_overview()'::regprocedure);
  if position('private.site_on_duty(s.id)' in d) = 0 then
    p1 := position('''on_duty'', coalesce((' in d);
    p2 := position(m2 in d);
    if p1 = 0 or p2 = 0 then raise exception 'supervisor_overview cambió: revisar a mano'; end if;
    d := substr(d, 1, p1 - 1) || '''on_duty'', private.site_on_duty(s.id),' || substr(d, p2 + length(m2));
    execute d;
  end if;

  d := pg_get_functiondef('public.guard_context()'::regprocedure);
  if position('private.guard_duty_now' in d) = 0 then
    if position('''server_time'', now(),' in d) = 0 then raise exception 'guard_context cambió: revisar a mano'; end if;
    d := replace(d, '''server_time'', now(),', '''server_time'', now(), ''duty'', private.guard_duty_now(v_uid),');
    execute d;
  end if;
end $mig$;

-- ---------- Lectura 4: Turnos del admin (shift_log) ----------
create or replace view public.shift_log with (security_invoker = true) as
 select s.id as shift_id,
    s.company_id,
    s.site_id,
    s.guard_id,
    s.starts_at,
    s.ends_at,
    s.grace_minutes,
    s.cancelled,
    s.notes,
    (q.st ->> 'arrived_at')::timestamptz as arrived_at,
        case
            when q.st ->> 'arrived_at' is null then null::integer
            else greatest(0::numeric, ceil(extract(epoch from (q.st ->> 'arrived_at')::timestamptz - s.starts_at) / 60::numeric))::integer
        end as late_minutes,
    coalesce(v.checks, 0::bigint) as checks,
    greatest(coalesce(v.flags, 0::bigint), coalesce(al.n, 0::bigint)) as flags,
        case q.st ->> 'state'
            when 'cancelado' then 'cancelado'
            when 'programado' then 'programado'
            when 'esperando' then 'por_iniciar'
            when 'sin_llegada' then 'sin_llegada'
            when 'ausente' then 'ausente'
            when 'falta' then 'falta'
            when 'falta_justificada' then 'falta_justificada'
            when 'tarde' then 'tarde'
            when 'tarde_visto' then 'tarde'
            else 'a_tiempo'
        end as status
   from public.shifts s
     cross join lateral (select private.shift_state(s.id) as st) q
     left join lateral ( select count(*) as checks,
            count(*) filter (where sv.flagged) as flags
           from public.shift_verifications sv
          where sv.guard_id = s.guard_id and sv.site_id = s.site_id
            and coalesce(sv.happened_at, sv.created_at) >= (s.starts_at - '02:00:00'::interval)
            and coalesce(sv.happened_at, sv.created_at) <= s.ends_at) v on true
     left join lateral ( select count(*) as n from public.alerts x
          where x.guard_id = s.guard_id and x.site_id = s.site_id
            and x.created_at >= s.starts_at and x.created_at <= s.ends_at) al on true;

-- ---------- Lectura 5: el aviso "no ha iniciado su turno" nace del estado ----------
create or replace function private.start_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  sh record;
  v_n int;
  v_alerts int := 0;
  v_late int;
begin
  for sh in
    select x.id, x.company_id, x.site_id, x.guard_id, x.starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     where not x.cancelled
       and x.starts_at + make_interval(mins => x.grace_minutes) <= now()
       and x.ends_at > now()
       and x.starts_at > now() - interval '24 hours'
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
  loop
    v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
            'El guarda no ha iniciado su turno',
            sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
            to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') || ' y no ha iniciado turno.')
    on conflict (source, source_id) do nothing;
    get diagnostics v_n = row_count;
    v_alerts := v_alerts + v_n;
    if v_late >= 30 then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
              'El puesto sigue sin guarda (30 min)',
              sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
              to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') ||
              '. Confirme si viene o mande a alguien.')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_alerts := v_alerts + v_n;
    end if;
  end loop;
  return jsonb_build_object('late_start_alerts', v_alerts);
end $$;
revoke execute on function private.start_tick() from public, anon, authenticated;

-- ---------- Las acciones de personas pasan por la puerta única ----------
create or replace function public.mark_arrival(p_shift uuid, p_reason text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_gname text;
  v_reason text := left(btrim(coalesce(p_reason, '')), 300);
  v_role text := private.alert_actor_role();
  v_mark uuid;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null
     or not (private.photo_manages_site(v_site.id) or private.monitor_company() = v_site.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if length(v_reason) < 3 then
    raise exception 'Escribe el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if exists (select 1 from public.arrival_marks where shift_id = p_shift) then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  -- La puerta única valida que el estado lo permita (si no, rechaza en español) y anota el hecho.
  insert into public.arrival_marks (company_id, site_id, shift_id, guard_id, guard_name, reason, marked_by, marked_name, marked_role)
  values (v_site.company_id, v_site.id, p_shift, sh.guard_id, v_gname, v_reason, v_uid, v_name, v_role)
  on conflict (shift_id) do nothing
  returning id into v_mark;
  perform private.shift_apply(p_shift, 'arrival', 'manual', now(), v_uid, v_reason, null, v_mark, null, null, v_name, v_role);
  perform private.late_start_close(sh.guard_id, sh.site_id, now());
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'arrival_marked', sh.guard_id,
          v_site.name || ' · ' || coalesce(v_gname, '') || ' · ' || v_reason);
end $$;
revoke all on function public.mark_arrival(uuid, text) from public, anon;
grant execute on function public.mark_arrival(uuid, text) to authenticated;

create or replace function public.mark_late_seen(p_shift uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_st jsonb;
  v_name text;
  v_role text := private.user_role()::text;
  v_guard uuid;
  v_seen uuid;
  v_gname text;
begin
  select s.* into v_site from public.shifts sh join public.sites s on s.id = sh.site_id where sh.id = p_shift;
  if v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if exists (select 1 from public.late_arrival_seen where shift_id = p_shift) then
    return;  -- ya estaba visto
  end if;
  v_st := private.shift_state(p_shift);
  if v_st ->> 'state' <> 'tarde' then
    raise exception 'Ese aviso ya no está activo.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select sh.guard_id, p.full_name into v_guard, v_gname
    from public.shifts sh left join public.profiles p on p.id = sh.guard_id where sh.id = p_shift;
  insert into public.late_arrival_seen
    (company_id, site_id, shift_id, guard_id, guard_name, scheduled_at, started_at, late_min, seen_by, seen_name, seen_role)
  values (v_site.company_id, v_site.id, p_shift, v_guard, v_gname,
          (v_st ->> 'scheduled')::timestamptz, (v_st ->> 'arrived_at')::timestamptz,
          coalesce((v_st ->> 'late_min')::int, 0), v_uid, v_name,
          case when v_role = 'supervisor' then 'supervisor' else 'admin' end)
  on conflict (shift_id) do nothing
  returning id into v_seen;
  perform private.shift_apply(p_shift, 'late_seen', null, now(), v_uid, null, null, v_seen, null, null, v_name,
                              case when v_role = 'supervisor' then 'supervisor' else 'admin' end);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'late_arrival_seen', v_guard,
          v_site.name || ' · ' || coalesce(v_gname, '') || ' · ' || coalesce(v_st ->> 'late_min', '0') || ' min tarde');
end $$;
revoke all on function public.mark_late_seen(uuid) from public, anon;
grant execute on function public.mark_late_seen(uuid) to authenticated;
