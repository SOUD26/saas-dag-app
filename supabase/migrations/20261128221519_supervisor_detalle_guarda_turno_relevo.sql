-- Detalle del guarda de turno para el supervisor: turno programado de hoy, a qué hora inició
-- (antes o después, en minutos), horas en el puesto, cuándo termina su turno y su bloque de
-- días seguidos (7×7), y quién lo releva y cuándo. Todo sale de `shifts` (pestaña Turnos):
-- sin turnos cargados, 'shift' viene vacío y la app lo dice.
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
  -- Turno actual: el que cubre ahora; si no, el último que empezó (máx. 24 h atrás).
  select * into cur from public.shifts sh
   where sh.site_id = p_site and sh.guard_id = p_guard and not coalesce(sh.cancelled, false)
     and sh.starts_at <= now() + interval '2 hours' and sh.ends_at > now() - interval '24 hours'
   order by (now() between sh.starts_at and sh.ends_at) desc, sh.starts_at desc
   limit 1;

  if cur.id is not null then
    select min(coalesce(sv.happened_at, sv.created_at)) into v_started
      from public.shift_verifications sv
     where sv.guard_id = p_guard and sv.site_id = p_site and sv.kind = 'shift_start'
       and coalesce(sv.happened_at, sv.created_at) between cur.starts_at - interval '3 hours' and cur.ends_at;

    -- Bloque de turnos seguidos (hueco menor a 18 h entre uno y otro, hasta 21 días).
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

    -- Relevo: el primer turno de otro guarda en el sitio (mismo puesto si hay) que empiece cerca del fin.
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
      -- negativo = llegó antes; positivo = tarde (sin restar la tolerancia).
      'diff_min', case when v_started is null then null
                       else floor(extract(epoch from (v_started - cur.starts_at)) / 60)::int end,
      'block_end', v_block_end,
      'block_days', v_block_days) end,
    'relief', v_relief);
end $$;
revoke all on function private.guard_duty(uuid, uuid, timestamptz) from public, anon, authenticated;

-- El resumen del supervisor lleva el detalle en cada guarda de turno.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.supervisor_overview()'::regprocedure);
  if position('''since'', l.created_at)' in d) = 0 then
    raise exception 'supervisor_overview cambió: revisar a mano';
  end if;
  d := replace(d, '''since'', l.created_at)',
                  '''since'', l.created_at, ''duty'', private.guard_duty(s.id, l.actor_id, l.created_at))');
  execute d;
end $mig$;
