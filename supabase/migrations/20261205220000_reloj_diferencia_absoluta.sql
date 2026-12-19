-- Reloj del teléfono: ahora también se detecta un reloj que YA estaba mal (no solo uno que cambia de golpe),
-- y la comparación la hace el servidor con SU hora, sin depender de lo que la app calcule.
--   guard_clock_check(p_device_now): el teléfono manda su hora ACTUAL en el momento de la llamada; el servidor la
--   compara con la suya. Si la diferencia pasa de 3 minutos, las llegadas hechas con la app en los últimos 3 días
--   quedan en "Hora por revisar" (sin puntualidad automática hasta que un supervisor/admin decida).
--   Una llegada que solo tardó en subir por falta de señal NO se marca: lo que se compara es la hora de ahora, no la del registro.

create or replace function private.flag_clock_arrivals(p_guard uuid, p_since timestamptz, p_offset_s integer)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  r record;
  v_n int := 0;
  v_id uuid;
begin
  for r in
    select e.id, e.shift_id, e.site_id from public.shift_events e
     where e.event = 'arrival' and e.guard_id = p_guard and e.via in ('app', 'handover')
       and coalesce(e.phone_at, e.happened_at) >= greatest(p_since, now() - interval '3 days') - interval '1 minute'
  loop
    v_id := private.shift_apply(r.shift_id, 'clock_flag', 'app', now(), p_guard,
                                'El reloj del teléfono está mal (' || coalesce(p_offset_s, 0) || ' s de diferencia con el servidor).',
                                null, r.id, p_guard, r.site_id, null, null, null, r.id);
    if v_id is not null then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.flag_clock_arrivals(uuid, timestamptz, integer) from public, anon, authenticated;

-- Misma función de siempre, ahora usando la rutina común (el comportamiento no cambia).
create or replace function public.report_clock_jump(p_id uuid, p_since timestamptz, p_offset_s integer)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or private.user_role() <> 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.flag_clock_arrivals(v_uid, p_since, p_offset_s);
end $$;
revoke all on function public.report_clock_jump(uuid, timestamptz, integer) from public, anon;
grant execute on function public.report_clock_jump(uuid, timestamptz, integer) to authenticated;

create or replace function public.guard_clock_check(p_device_now timestamptz)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_skew int;
  v_n int := 0;
begin
  if v_uid is null or private.user_role() <> 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_device_now is null then
    return jsonb_build_object('ok', false);
  end if;
  v_skew := round(extract(epoch from (p_device_now - now())))::int;   -- + = teléfono adelantado, - = atrasado
  if abs(v_skew) > 180 then
    v_n := private.flag_clock_arrivals(v_uid, now() - interval '3 days', v_skew);
  end if;
  return jsonb_build_object('ok', true, 'skew_s', v_skew, 'wrong', abs(v_skew) > 180, 'flagged', v_n);
end $$;
revoke all on function public.guard_clock_check(timestamptz) from public, anon;
grant execute on function public.guard_clock_check(timestamptz) to authenticated;
