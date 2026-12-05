-- Lista de turnos rápida (hallazgo de la prueba de carga, 2026-12-05).
-- Problema: shift_log cuenta las verificaciones de cada turno con coalesce(happened_at, created_at); la base no puede usar
-- un índice por hora con esa fórmula y revisa TODAS las verificaciones del guarda en el sitio, una por una, con permisos por fila.
-- Con 1 año de historial: 3 días de turnos tardan 30 s; ±30 días (lo que pide el panel) tardan minutos.
-- Arreglo: happened_at nunca queda vacío (valor por defecto + relleno de lo viejo), la vista usa happened_at directo
-- y hay un índice (guard_id, site_id, happened_at). Mismo resultado, mismas columnas, mismos permisos.
alter table public.shift_verifications alter column happened_at set default now();
update public.shift_verifications set happened_at = created_at where happened_at is null;
create index if not exists shift_verifications_guard_site_happened_idx
  on public.shift_verifications (guard_id, site_id, happened_at);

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
     cross join lateral (select private.shift_state(s.id) as st) q
     left join lateral ( select count(*) as checks,
            count(*) filter (where sv.flagged) as flags
           from public.shift_verifications sv
          where sv.guard_id = s.guard_id and sv.site_id = s.site_id
            and sv.happened_at >= (s.starts_at - '02:00:00'::interval)
            and sv.happened_at <= s.ends_at) v on true
     left join lateral ( select count(*) as n from public.alerts x
          where x.guard_id = s.guard_id and x.site_id = s.site_id
            and x.created_at >= s.starts_at and x.created_at <= s.ends_at) al on true;
