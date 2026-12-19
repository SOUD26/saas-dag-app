-- Reportes de punto con foto, fase 1 (3/3): tarea programada del servidor (pg_cron).
-- Aditivo. Corre cada 5 minutos aunque el teléfono del guarda esté apagado. Idempotente:
-- correr dos veces no duplica alertas (índice único de alerts.source + source_id y del aviso programado).
--   1. vence los avisos sin respuesta y crea la alerta naranja (un ingreso/salida en curso alarga el plazo una vez);
--   2. alerta si un sitio pasa el intervalo máximo sin ningún reporte (naranja; roja al doble);
--   3. sortea el siguiente aviso programado de cada sitio de turno;
--   4. una vez al día (función photo-cleanup) borra las fotos de reporte de más de 30 días, salvo ligadas a novedad.
-- "El relevo no llegó" queda para cuando se defina en `plan-guardas`.
-- OJO: si el proyecto gratis de Supabase se pausa, pg_cron también se detiene (otra razón para Pro).

create or replace function private.photo_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  r record;
  v_mins int;
  v_last timestamptz;
  v_base timestamptz;
  v_limit int;
  v_expired int := 0;
  v_paused int := 0;
  v_cancelled int := 0;
  v_scheduled int := 0;
  v_gap int := 0;
  v_n int;
  ps_row public.photo_settings%rowtype;
begin
  -- 0. Avisos programados que aún no salen en sitios apagados o sin guarda de turno: se cancelan.
  update public.photo_tasks pt set status = 'cancelled', closed_at = now()
   where pt.kind = 'scheduled' and pt.status = 'pending' and pt.notify_at > now()
     and (not exists (select 1 from public.photo_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pt.site_id and ps.enabled)
          or not exists (select 1 from private.photo_duty(pt.site_id)));
  get diagnostics v_cancelled = row_count;

  -- 1. Vencidos.
  for t in
    select pt.*, coalesce(ps.response_minutes, 10) as resp, coalesce(ps.request_minutes, 15) as req,
           pp.name as point_name
    from public.photo_tasks pt
    join public.photo_points pp on pp.id = pt.point_id
    left join public.photo_settings ps on ps.site_id = pt.site_id
    where pt.status = 'pending' and pt.expires_at < now()
    order by pt.expires_at
    for update of pt skip locked
  loop
    v_mins := case when t.kind = 'request' then t.req else t.resp end;
    -- Ingreso o salida registrados mientras corría el plazo: se alarga una vez, sin alerta.
    if not t.entry_paused then
      select max(x) into v_last from (
        select e.entered_at as x from public.access_entries e
         where e.site_id = t.site_id and e.entered_at > t.notify_at
        union all
        select e.exited_at from public.access_entries e
         where e.site_id = t.site_id and e.exited_at > t.notify_at) q;
      if v_last is not null and v_last > t.expires_at - make_interval(mins => v_mins) then
        update public.photo_tasks
           set expires_at = greatest(v_last, now()) + make_interval(mins => v_mins), entry_paused = true
         where id = t.id;
        v_paused := v_paused + 1;
        continue;
      end if;
    end if;
    update public.photo_tasks set status = 'expired', closed_at = now() where id = t.id;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (t.company_id, t.site_id, t.guard_id, 'photo', t.id, 'orange',
            case when t.kind = 'request' then 'Solicitud de foto no atendida' else 'Reporte con foto no enviado' end,
            t.point_name || ' · venció ' ||
              to_char(t.expires_at at time zone private.photo_tz(), 'DD/MM HH24:MI') ||
              case when t.postponed_count > 0 then ' · pospuesto ' || t.postponed_count || ' vez/veces' else '' end ||
              coalesce(' · ' || t.note, ''))
    on conflict (source, source_id) do nothing;
    v_expired := v_expired + 1;
  end loop;

  -- 2 y 3. Por sitio activo y de turno.
  for r in
    select ps as s, d.guard_id as duty_guard, d.since as duty_since
    from public.photo_settings ps
    join public.sites st on st.id = ps.site_id and st.active
    cross join lateral private.photo_duty(ps.site_id) d
    where ps.enabled
      and exists (select 1 from public.photo_points pp where pp.site_id = ps.site_id and pp.active)
  loop
    ps_row := r.s;
    if private.photo_schedule(ps_row.site_id) is not null then
      v_scheduled := v_scheduled + 1;
    end if;

    select max(pt.done_at) into v_last from public.photo_tasks pt
     where pt.site_id = ps_row.site_id and pt.status = 'done';
    v_base := greatest(v_last, ps_row.enabled_at, r.duty_since);
    v_limit := case when private.photo_in_rest(ps_row, now()) then ps_row.rest_gap_minutes
                    else ps_row.max_gap_minutes end;
    -- Margen: plazo de respuesta + una vuelta del cron.
    if v_base is not null and now() - v_base > make_interval(mins => v_limit + ps_row.response_minutes + 5) then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (ps_row.company_id, ps_row.site_id, r.duty_guard, 'photo_gap',
              md5(ps_row.site_id::text || '|' || v_base::text || '|orange')::uuid, 'orange',
              'Sitio sin reporte con foto',
              'Último reporte: ' || coalesce(to_char(v_last at time zone private.photo_tz(), 'DD/MM HH24:MI'), 'ninguno')
              || ' · máximo ' || v_limit || ' min')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_gap := v_gap + v_n;
    end if;
    if v_base is not null and now() - v_base > make_interval(mins => 2 * v_limit + ps_row.response_minutes + 5) then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (ps_row.company_id, ps_row.site_id, r.duty_guard, 'photo_gap',
              md5(ps_row.site_id::text || '|' || v_base::text || '|red')::uuid, 'red',
              'Sitio sin reporte con foto (el doble del máximo)',
              'Último reporte: ' || coalesce(to_char(v_last at time zone private.photo_tz(), 'DD/MM HH24:MI'), 'ninguno')
              || ' · máximo ' || v_limit || ' min')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_gap := v_gap + v_n;
    end if;
  end loop;

  return jsonb_build_object('expired', v_expired, 'paused', v_paused, 'cancelled', v_cancelled,
                            'scheduled', v_scheduled, 'gap_alerts', v_gap);
end $$;

revoke execute on function private.photo_tick() from public, anon, authenticated;

-- Limpieza diaria: el borrado real del archivo lo hace la Edge Function `photo-cleanup` con la API de
-- Storage (Supabase no deja borrar archivos desde SQL). Solo se llama si hay algo que borrar.
create or replace function private.photo_cleanup_tick()
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if exists (select 1 from public.photo_tasks
             where photo_path is not null and photo_deleted_at is null and not keep
               and closed_at < now() - interval '30 days') then
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/photo-cleanup',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
      body := '{}'::jsonb,
      timeout_milliseconds := 30000);
  end if;
end $$;

revoke execute on function private.photo_cleanup_tick() from public, anon, authenticated;

select cron.unschedule('photo-tick') where exists (select 1 from cron.job where jobname = 'photo-tick');
select cron.schedule('photo-tick', '*/5 * * * *', 'select private.photo_tick()');
-- 03:17 hora de Guatemala (09:17 UTC).
select cron.unschedule('photo-cleanup') where exists (select 1 from cron.job where jobname = 'photo-cleanup');
select cron.schedule('photo-cleanup', '17 9 * * *', 'select private.photo_cleanup_tick()');
