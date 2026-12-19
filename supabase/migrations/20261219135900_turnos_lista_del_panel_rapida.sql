-- Lista de turnos del panel (vista shift_log): 0,64 s en la base con CERO turnos y 6,5 s con 670 (medido 2026-12-19 en
-- la base real, como administrador). Tres causas, las tres se quitan aquí de raíz:
--
--   1) PERMISOS FILA POR FILA. La política de lectura de `shifts` llamaba private.is_admin_of(company_id) por CADA
--      turno de TODAS las empresas (0,9 ms cada vez): un administrador sin turnos pagaba por los 670 de otra empresa.
--      Ahora la persona, su empresa y sus sitios se calculan UNA vez por consulta (mismo patrón que alertas,
--      20261205120000_permisos_baratos_alertas.sql). Quién ve qué NO cambia. Igual para `shift_events`.
--   2) EL ESTADO SE RECALCULABA TURNO POR TURNO (6,8 ms cada uno: nueve búsquedas en shift_events). Ahora los HECHOS
--      del turno (llegó, lo cubrieron, falta, entregó, reloj) se guardan en private.shift_snapshots en el momento en
--      que ocurren (disparadores sobre shift_events y shifts) y la lista solo los lee.
--      El estado también cambia solo con la hora (programado → esperando → sin llegada → ausente; en puesto →
--      terminado), así que NO se guarda "el estado": se guardan los hechos y la parte de la hora se resuelve al leer.
--      La regla sigue escrita en UN solo lugar: private.shift_facts() (hechos) + private.shift_state_name() (regla).
--      private.shift_state() es la suma de las dos y devuelve exactamente lo mismo que antes.
--   3) EL CONTEO DE ALERTAS DEL TURNO volvía a revisar el permiso del sitio por cada turno (private.sees_site, que
--      pregunta el rol varias veces). Ahora pregunta lo mismo con una sola lectura por llamada.
--
-- No cambia columnas de la vista, ni datos, ni ninguna regla de turnos. No toca alertas ni pánico.

-- ───────────────────────── 1) Permisos de lectura baratos ─────────────────────────
drop policy if exists shifts_select on public.shifts;
create policy shifts_select on public.shifts for select to authenticated using (
  (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or guard_id = (select auth.uid())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
);

drop policy if exists shift_events_select on public.shift_events;
create policy shift_events_select on public.shift_events for select to authenticated using (
  (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
);

-- ───────────────────────── 2) Hechos del turno y regla del estado ─────────────────────────
-- Los HECHOS: lo mismo que devolvía shift_state, sin la llave 'state'. No depende de la hora actual.
create or replace function private.shift_facts(p_shift uuid)
returns jsonb
language sql stable security invoker set search_path = ''
as $f$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', sh.starts_at, 'ends_at', sh.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', att.t, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'phone_at', arr.phone_at, 'server_at', arr.created_at,
    'clock_flag', clk.id is not null, 'clock_reviewed', rv.id is not null, 'clock_decision', rv.decision,
    'clock_note', clk.reason,
    'late_min', case when att.t is not null
                     then greatest(0, floor(extract(epoch from (att.t - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at,
    'covered_by', cov.covered_by, 'covered_by_name', cov.covered_by_name, 'covered_from', cov.cover_from,
    'cover_kind', cov.cover_kind, 'cover_note', cov.reason, 'cover_marked_by', cov.actor_name,
    'cover_event', cov.id, 'cover_at', cov.happened_at, 'cover_arrived_at', cva.happened_at,
    'cover_arrival_note', cva.reason, 'cover_needs_arrival', coalesce(cov.needs_arrival, false))
  from public.shifts sh
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between sh.starts_at - interval '2 hours' and sh.ends_at))
     order by case e.via when 'app' then 1 when 'handover' then 2 else 3 end, e.happened_at
     limit 1) arr on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'clock_flag' and e.ref_id = arr.id
     order by e.happened_at limit 1) clk on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'clock_review' and e.ref_id = arr.id
     order by e.happened_at desc limit 1) rv on true
  -- La hora que vale: la del teléfono, salvo que quien revisó haya elegido la del servidor.
  left join lateral (
    select case when rv.decision = 'adjust' then arr.created_at else arr.happened_at end as t) att on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = sh.id
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = sh.id
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.event in ('covered', 'cover_ended') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = 'covered') cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between sh.starts_at - interval '2 hours' and sh.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$f$;
revoke all on function private.shift_facts(uuid) from public, anon;
grant execute on function private.shift_facts(uuid) to authenticated;

-- La REGLA: de los hechos + el horario del turno + la hora que se pregunta, sale el estado. No lee ninguna tabla.
-- Es la misma regla que estaba dentro de shift_state, con las mismas condiciones y en el mismo orden:
--   hay cobertura  = 'cover_event';  llegó la cobertura = 'cover_arrived_at';  hay llegada = 'server_at';
--   alguien vio la tardanza o cerró la ausencia = 'seen_at';  ausencia cerrada = 'closed_at';  entregó = 'delivered_at'.
create or replace function private.shift_state_name(
  p_facts jsonb, p_cancelled boolean, p_starts timestamptz, p_ends timestamptz, p_grace int, p_now timestamptz)
returns text
language sql immutable set search_path = ''
as $f$
  select case
    when coalesce(p_cancelled, false) then 'cancelado'
    when p_facts ->> 'cover_event' is not null then
      case when (p_facts ->> 'cover_needs_arrival')::boolean and p_facts ->> 'cover_arrived_at' is null
           then 'cubierto_camino' else 'cubierto' end
    when p_facts ->> 'server_at' is not null then
      case when (p_facts ->> 'clock_flag')::boolean and not (p_facts ->> 'clock_reviewed')::boolean then 'reloj_revisar'
           when (p_facts ->> 'arrived_at')::timestamptz > p_starts + make_interval(mins => p_grace) then
             case when p_facts ->> 'seen_at' is not null or p_facts ->> 'via' = 'manual' then 'tarde_visto' else 'tarde' end
           when p_facts ->> 'delivered_at' is not null or p_now > p_ends then 'terminado'
           else 'en_puesto' end
    when p_facts ->> 'closed_at' is not null then
      case p_facts ->> 'closed_outcome' when 'fault' then 'falta' else 'falta_justificada' end
    when p_now < p_starts then 'programado'
    when p_now <= p_starts + make_interval(mins => p_grace) then 'esperando'
    when p_now <= p_ends then 'sin_llegada'
    else 'ausente' end
$f$;
revoke all on function private.shift_state_name(jsonb, boolean, timestamptz, timestamptz, int, timestamptz) from public, anon;
grant execute on function private.shift_state_name(jsonb, boolean, timestamptz, timestamptz, int, timestamptz) to authenticated;

-- El estado del turno sigue siendo la única fuente: hechos + regla. Misma salida que antes (mismas llaves y valores).
create or replace function private.shift_state(p_shift uuid)
returns jsonb
language sql stable security invoker set search_path = ''
as $f$
  select f.facts || jsonb_build_object('state',
           private.shift_state_name(f.facts, sh.cancelled, sh.starts_at, sh.ends_at, sh.grace_minutes, now()))
    from public.shifts sh
   cross join lateral (select private.shift_facts(sh.id) as facts) f
   where sh.id = p_shift
$f$;
revoke all on function private.shift_state(uuid) from public, anon;
grant execute on function private.shift_state(uuid) to authenticated;

-- ───────────────────────── 3) Los hechos, guardados cuando ocurren ─────────────────────────
create table if not exists private.shift_snapshots (
  shift_id   uuid primary key references public.shifts(id) on delete cascade,
  facts      jsonb not null,
  updated_at timestamptz not null default now()
);
comment on table private.shift_snapshots is
  'Hechos de cada turno (private.shift_facts) guardados al ocurrir. Solo los escriben los disparadores; la lista de turnos (shift_log) los lee. Se reconstruye con private.shift_snapshots_rebuild().';

-- Lo ve quien ve el turno: la regla de permisos vive en `shifts`, aquí no se repite.
alter table private.shift_snapshots enable row level security;
drop policy if exists shift_snapshots_select on private.shift_snapshots;
create policy shift_snapshots_select on private.shift_snapshots for select to authenticated using (
  exists (select 1 from public.shifts s where s.id = shift_snapshots.shift_id)
);
revoke all on private.shift_snapshots from public, anon, authenticated;
grant select on private.shift_snapshots to authenticated;

create or replace function private.shift_snapshot_refresh(p_shift uuid)
returns void
language sql security definer set search_path = ''
as $f$
  insert into private.shift_snapshots as t (shift_id, facts, updated_at)
  select s.id, private.shift_facts(s.id), now() from public.shifts s where s.id = p_shift
  on conflict (shift_id) do update set facts = excluded.facts, updated_at = excluded.updated_at
   where t.facts is distinct from excluded.facts
$f$;
revoke all on function private.shift_snapshot_refresh(uuid) from public, anon, authenticated;

-- Un hecho nuevo (shift_events solo recibe filas nuevas: no se edita ni se borra) refresca los turnos que puede tocar:
-- el suyo, los del mismo guarda y sitio en la ventana en que shift_facts acepta llegadas y entregas sin turno
-- (2 h antes del inicio a 4 h después del fin), y los del hecho al que apunta (reloj, llegada de quien cubre).
create or replace function private.shift_event_snapshot()
returns trigger
language plpgsql security definer set search_path = ''
as $f$
begin
  perform private.shift_snapshot_refresh(x.id)
     from (select new.shift_id as id
           union
           select s.id from public.shifts s
            where s.guard_id = new.guard_id and s.site_id = new.site_id
              and new.happened_at between s.starts_at - interval '2 hours' and s.ends_at + interval '4 hours'
           union
           select r.shift_id from public.shift_events r where r.id = new.ref_id
           union
           select s.id from public.shift_events r
             join public.shifts s on s.guard_id = r.guard_id and s.site_id = r.site_id
              and r.happened_at between s.starts_at - interval '2 hours' and s.ends_at + interval '4 hours'
            where r.id = new.ref_id) x
    where x.id is not null;
  return null;
end $f$;
drop trigger if exists trg_shift_event_snapshot on public.shift_events;
create trigger trg_shift_event_snapshot after insert on public.shift_events
  for each row execute function private.shift_event_snapshot();

-- Un turno nuevo o al que le cambian el horario, el guarda o el sitio: sus hechos se vuelven a leer.
create or replace function private.shift_row_snapshot()
returns trigger
language plpgsql security definer set search_path = ''
as $f$
begin
  perform private.shift_snapshot_refresh(new.id);
  return null;
end $f$;
drop trigger if exists trg_shift_row_snapshot_ins on public.shifts;
create trigger trg_shift_row_snapshot_ins after insert on public.shifts
  for each row execute function private.shift_row_snapshot();
drop trigger if exists trg_shift_row_snapshot_upd on public.shifts;
create trigger trg_shift_row_snapshot_upd after update of site_id, guard_id, starts_at, ends_at, grace_minutes on public.shifts
  for each row execute function private.shift_row_snapshot();

-- Reconstruir todo (primera carga, o después de cargar datos con los disparadores apagados, p. ej. la copia de staging).
create or replace function private.shift_snapshots_rebuild()
returns int
language sql security definer set search_path = ''
as $f$
  with r as (select private.shift_snapshot_refresh(s.id) from public.shifts s)
  select count(*)::int from r
$f$;
revoke all on function private.shift_snapshots_rebuild() from public, anon, authenticated;

select private.shift_snapshots_rebuild();

-- ───────────────────────── 4) Conteo de alertas del turno con una sola lectura de permiso ─────────────────────────
-- Misma regla que private.sees_site (admin de la empresa del sitio o súper admin, supervisor del sitio, guarda
-- asignado activo, cliente del sitio) o el guarda del turno; se pregunta el rol UNA vez por llamada en vez de cuatro.
create or replace function private.shift_log_counts(p_guard uuid, p_site uuid, p_from timestamptz, p_to timestamptz)
returns table (checks bigint, flags bigint, alerts bigint)
language sql stable security definer set search_path = '' as $$
  select v.checks, v.flags,
         (select count(*) from public.alerts x
           where x.guard_id = p_guard and x.site_id = p_site and x.created_at >= p_from and x.created_at <= p_to)
    from (select count(*) as checks, count(*) filter (where sv.flagged) as flags
            from public.shift_verifications sv
           where sv.guard_id = p_guard and sv.site_id = p_site
             and sv.happened_at >= p_from - interval '2 hours' and sv.happened_at <= p_to) v
   where p_guard = (select auth.uid())
      or exists (
        select 1
          from public.profiles p
          left join public.companies c on c.id = p.company_id
          join public.sites s on s.id = p_site
         where p.id = (select auth.uid()) and p.active and (p.company_id is null or c.active)
           and (p.role = 'super_admin'
                or (p.role = 'company_admin' and p.company_id = s.company_id)
                or (p.role = 'supervisor' and exists (
                      select 1 from public.supervisor_sites ss where ss.site_id = s.id and ss.supervisor_id = p.id))
                or (p.role = 'guard' and exists (
                      select 1 from public.guard_sites gs where gs.site_id = s.id and gs.guard_id = p.id and gs.active))
                or (p.role = 'client' and s.client_id is not null and s.client_id = p.client_id)))
$$;
revoke all on function private.shift_log_counts(uuid, uuid, timestamptz, timestamptz) from public, anon;
grant execute on function private.shift_log_counts(uuid, uuid, timestamptz, timestamptz) to authenticated;

-- ───────────────────────── 5) La lista lee los hechos guardados ─────────────────────────
-- Mismas columnas y mismos valores. Si a un turno le faltara su fila guardada (no debería), se calcula en el momento:
-- nunca sale un estado inventado.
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
            when (q.st ->> 'arrived_at') is null then null::integer
            else greatest(0::numeric, ceil(extract(epoch from ((q.st ->> 'arrived_at')::timestamptz) - s.starts_at) / 60::numeric))::integer
        end as late_minutes,
    coalesce(c.checks, 0::bigint) as checks,
    greatest(coalesce(c.flags, 0::bigint), coalesce(c.alerts, 0::bigint)) as flags,
        case private.shift_state_name(q.st, s.cancelled, s.starts_at, s.ends_at, s.grace_minutes, now())
            when 'cancelado' then 'cancelado'
            when 'programado' then 'programado'
            when 'esperando' then 'por_iniciar'
            when 'sin_llegada' then 'sin_llegada'
            when 'ausente' then 'ausente'
            when 'falta' then 'falta'
            when 'falta_justificada' then 'falta_justificada'
            when 'cubierto' then 'cubierto'
            when 'cubierto_camino' then 'cubierto_camino'
            when 'reloj_revisar' then 'reloj_revisar'
            when 'tarde' then 'tarde'
            when 'tarde_visto' then 'tarde'
            else 'a_tiempo'
        end as status,
    q.st ->> 'covered_by_name' as covered_by_name,
    (q.st ->> 'covered_from')::timestamptz as covered_from,
    q.st ->> 'cover_note' as cover_note,
    (q.st ->> 'cover_arrived_at')::timestamptz as cover_arrived_at
   from public.shifts s
     left join private.shift_snapshots n on n.shift_id = s.id
     cross join lateral (select coalesce(n.facts, private.shift_facts(s.id)) as st offset 0) q
     left join lateral private.shift_log_counts(s.guard_id, s.site_id, s.starts_at, s.ends_at) c on true;
