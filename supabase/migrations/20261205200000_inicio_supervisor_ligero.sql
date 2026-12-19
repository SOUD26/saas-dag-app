-- Aligerar el inicio del supervisor (2026-12-05).
-- Causa medida (réplica local): private.site_punctuality calculaba el estado del turno (private.shift_state, ~1 ms y ~50
-- bloques de lectura cada vez) UNA VEZ POR CADA COLUMNA que usa: 20 cálculos por sitio y por consulta (3 turnos en 24 h).
-- Lo mismo pasa en la vista shift_log (≈9 por turno). supervisor_overview llama site_punctuality por cada sitio, y la app
-- la pide en cada cambio de alertas, así que bajo carga se acumulaba hasta pasar los 8 s.
-- Arreglo sin cambiar lo que devuelve: elegir primero el turno y calcular el estado UNA vez ("offset 0" impide que la base
-- repita la llamada). guard_duty también lo calculaba dos veces. Mismas columnas, mismos permisos.

CREATE OR REPLACE FUNCTION private.site_punctuality(p_site uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    'covered_by', x.st ->> 'covered_by_name',
    'covered_from', x.st -> 'covered_from',
    'cover_note', x.st ->> 'cover_note',
    'cover_kind', x.st ->> 'cover_kind',
    'cover_arrived_at', x.st -> 'cover_arrived_at',
    'cover_at', x.st -> 'cover_at',
    'clock_note', x.st ->> 'clock_note',
    'phone_at', x.st -> 'phone_at',
    'server_at', x.st -> 'server_at',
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
      when 'cubierto' then 'covered'
      when 'cubierto_camino' then 'covered_way'
      when 'reloj_revisar' then 'clock'
      else 'on_time' end)
  from (select s0.id, s0.starts_at, s0.grace_minutes, s0.guard_id
          from public.shifts s0
         where s0.site_id = p_site and not coalesce(s0.cancelled, false)
           and s0.starts_at <= now() and s0.starts_at > now() - interval '24 hours'
         order by s0.starts_at desc
         limit 1) sh
  left join public.profiles p on p.id = sh.guard_id
  -- "offset 0" evita que la base copie la llamada en cada columna que usa x.st (eran ~19 cálculos del estado por consulta).
  cross join lateral (select private.shift_state(sh.id) as st offset 0) x
$function$;

CREATE OR REPLACE FUNCTION private.guard_duty(p_site uuid, p_guard uuid, p_since timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  cur public.shifts%rowtype;
  v_started timestamptz;
  v_block_end timestamptz;
  v_block_days int;
  v_relief jsonb;
  v_state jsonb;
begin
  select * into cur from public.shifts sh
   where sh.site_id = p_site and sh.guard_id = p_guard and not coalesce(sh.cancelled, false)
     and sh.starts_at <= now() + interval '2 hours' and sh.ends_at > now() - interval '24 hours'
     and sh.ends_at > p_since - interval '2 hours'
   order by (now() between sh.starts_at and sh.ends_at) desc, sh.starts_at desc
   limit 1;

  if cur.id is not null then
    v_state := private.shift_state(cur.id);  -- una sola vez (antes se calculaba dos veces)
    v_started := (v_state ->> 'arrived_at')::timestamptz;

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
    'on_post_since', p_since, 'covering', private.guard_covering(p_guard, p_site),
    'shift', case when cur.id is null then null else jsonb_build_object(
      'starts_at', cur.starts_at,
      'ends_at', cur.ends_at,
      'grace', cur.grace_minutes,
      'started_at', v_started,
      'state', v_state ->> 'state',
      'diff_min', case when v_started is null then null
                       else floor(extract(epoch from (v_started - cur.starts_at)) / 60)::int end,
      'block_end', v_block_end,
      'block_days', v_block_days) end,
    'relief', v_relief);
end $function$;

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
     cross join lateral (select private.shift_state(s.id) as st offset 0) q
     left join lateral ( select count(*) as checks,
            count(*) filter (where sv.flagged) as flags
           from public.shift_verifications sv
          where sv.guard_id = s.guard_id and sv.site_id = s.site_id
            and sv.happened_at >= (s.starts_at - '02:00:00'::interval)
            and sv.happened_at <= s.ends_at) v on true
     left join lateral ( select count(*) as n from public.alerts x
          where x.guard_id = s.guard_id and x.site_id = s.site_id
            and x.created_at >= s.starts_at and x.created_at <= s.ends_at) al on true;
