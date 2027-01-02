-- Estabilidad:
--   1. Aviso cuando una tarea automática (pg_cron) falla: queda en "Fallos de la app" del súper admin.
--      Límite conocido: si pg_cron entero se detiene, esta revisión tampoco corre.
--   2. Versión mínima de la app (app_settings.min_build). Se sube junto con appBuildNumber en la app.

create table public.app_settings (
  id boolean primary key default true check (id),
  min_build int not null default 1 check (min_build >= 1)
);
insert into public.app_settings default values;
alter table public.app_settings enable row level security;  -- sin políticas: solo se lee por la función
revoke all on public.app_settings from anon, authenticated;

create function public.app_min_build() returns int
language sql stable security definer set search_path = '' as $$
  select min_build from public.app_settings
$$;
revoke all on function public.app_min_build() from public, anon;
grant execute on function public.app_min_build() to authenticated;

create function private.cron_watch() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  v_fp text;
  v_n int := 0;
begin
  for r in
    select j.jobname, (array_agg(d.return_message order by d.start_time desc))[1] as msg
      from cron.job_run_details d
      join cron.job j on j.jobid = d.jobid
     where d.status = 'failed' and d.start_time > now() - interval '15 minutes'
     group by j.jobname
  loop
    v_fp := md5('cron:' || r.jobname);
    -- Una anotación por hora y por tarea: una tarea que falla cada 30 s no llena la base.
    continue when exists (select 1 from public.app_errors where fp = v_fp and created_at > now() - interval '1 hour');
    insert into public.app_errors (platform, area, build, fp, message)
    values ('servidor', 'cron', 'servidor', v_fp,
            left('Falló la tarea automática "' || r.jobname || '": ' || coalesce(r.msg, 'sin detalle'), 400));
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.cron_watch() from public, anon, authenticated;

do $mig$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('cron-watch') where exists (select 1 from cron.job where jobname = 'cron-watch');
    perform cron.schedule('cron-watch', '*/10 * * * *', 'select private.cron_watch()');
  end if;
end $mig$;
