-- Lista de turnos del administrador (vista shift_log): tardaba 8,7 s con solo 262 turnos y la base la corta a los 8 s.
-- Medido 2026-12-13: como súper usuario 0,16 s; como administrador 8,7 s. La causa: por cada turno, las dos
-- cuentas de abajo (verificaciones y alertas del turno) volvían a revisar permisos fila por fila (miles de
-- llamadas a is_admin_of / sees_site). El turno ya pasó la revisión de permisos de `shifts` (la vista es
-- security_invoker), así que contar lo de ESE turno con una función de servidor no deja ver nada nuevo:
-- solo devuelve dos números del turno que la persona ya puede ver.

-- Defensa extra: aunque `private` no está expuesto en la API, solo cuenta si quien pregunta ve el sitio
-- (admin, supervisor del sitio, guarda del sitio, cliente) o es el guarda del turno. Es UNA revisión por turno,
-- no una por cada verificación o alerta.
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
   where p_guard = (select auth.uid()) or private.sees_site(p_site)
$$;
revoke all on function private.shift_log_counts(uuid, uuid, timestamptz, timestamptz) from public, anon;
grant execute on function private.shift_log_counts(uuid, uuid, timestamptz, timestamptz) to authenticated;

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
        case q.st ->> 'state'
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
     cross join lateral (select private.shift_state(s.id) as st offset 0) q
     left join lateral private.shift_log_counts(s.guard_id, s.site_id, s.starts_at, s.ends_at) c on true;
