-- Los relojes comparten conexión (docs/disenos/relojes-que-comparten-conexion.md).
-- Doce tareas de cada minuto o menos abrían una conexión cada una, la usaban unos milisegundos y la tiraban. Con la base lenta quedaban todas
-- vivas a la vez, justo cuando faltaba memoria. Ahora las corren dos relojes, una detrás de otra. Lo que hace cada una no cambia.
-- Solas en su reloj de hoy: panic-admin, panic-help y alert-ladder (nada las puede atrasar), cron-watch y beat-finish.
set local lock_timeout = '3s';

create table private.clock_steps (
  step text primary key,          -- la función de private que se corre, sin datos
  clock text not null,            -- el reloj (cron.job.jobname) que la corre
  started_at timestamptz,         -- cuándo empezó por última vez
  done_at timestamptz             -- cuándo terminó bien por última vez
);
comment on table private.clock_steps is 'Qué revisión corre cada reloj compartido. La lee private.clock_lap.';
alter table private.clock_steps enable row level security;  -- sin políticas: solo la usan los relojes
revoke all on private.clock_steps from public, anon, authenticated;

insert into private.clock_steps (step, clock) values
  ('panic_finish_tick', 'reloj-urgente'), ('alert_number_tick', 'reloj-urgente'), ('monitor_gap_tick', 'reloj-urgente'),
  ('push_tick', 'reloj-minuto'), ('cover_arrival_tick', 'reloj-minuto'), ('presence_tick', 'reloj-minuto'),
  ('relief_tick', 'reloj-minuto'), ('start_tick', 'reloj-minuto'), ('shift_rules_tick', 'reloj-minuto'),
  ('supervisor_idle_tick', 'reloj-minuto'), ('photo_tick', 'reloj-minuto'), ('patrol_tick', 'reloj-minuto');

-- Cómo queda anotada una tarea que falla o se para, y cada cuánto: una vez por hora y por nombre. Dice si la anotó.
create function private.cron_note(p_name text, p_problem text, p_detail text) returns boolean
language plpgsql security definer set search_path to '' as $$
declare
  v_fp text := md5(case p_problem when 'failed' then 'cron:' else 'cron-parado:' end || p_name);
begin
  -- Una anotación por hora y por tarea: una tarea que falla cada 30 s no llena la base.
  if exists (select 1 from public.app_errors where fp = v_fp and created_at > now() - interval '1 hour') then return false; end if;
  insert into public.app_errors (platform, area, build, fp, message)
  values ('servidor', 'cron', 'servidor', v_fp,
          left(case p_problem
                 when 'failed' then 'Falló la tarea automática "' || p_name || '": ' || coalesce(p_detail, 'sin detalle')
                 else 'La tarea automática "' || p_name || '" lleva más de 2 minutos sin arrancar'
               end, 400));
  return true;
end $$;
revoke all on function private.cron_note(text, text, text) from public, anon, authenticated;

-- barrera: quita líneas de private.cron_watch: la anotación de cada falla pasa tal cual a private.cron_note, que ahora usa también private.clock_lap.
create or replace function private.cron_watch()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  r record;
  f record;
  v_fp text;
  v_n int := 0;
  v_max bigint;
  v_last text;
  v_failing jsonb;
  v_sent text;
  v_err text;
begin
  select coalesce(max(d.runid), 0) into v_max from cron.job_run_details d;
  -- Referencias de "otra vida" (base restaurada o copiada: los números de corrida volvieron atrás) no sirven.
  delete from private.cron_watch_marks where max_runid > v_max;
  delete from private.cron_failing where checked_runid > v_max;

  for r in select * from private.cron_problems() loop
    if r.ring then
      insert into private.cron_failing (command, jobname, problem, checked_runid)
      values (r.command, r.jobname, r.problem, v_max)
      on conflict (command) do update set jobname = excluded.jobname, problem = excluded.problem;
    end if;
    if private.cron_note(r.jobname, r.problem, r.detail) then v_n := v_n + 1; end if;
  end loop;

  -- Quién sale de falla: el reloj que ya no está activo (apagado o quitado), o aquel cuya última corrida terminada
  -- desde la pasada anterior salió bien. Sin corridas nuevas, o si volvió a fallar, se queda.
  delete from private.cron_failing c
   where not exists (select 1 from cron.job j where j.command = c.command and j.active);
  for f in select c.command, c.checked_runid from private.cron_failing c loop
    select d.status into v_last
      from cron.job_run_details d
     where d.runid > f.checked_runid and d.runid <= v_max
       and d.command = f.command and d.status in ('succeeded', 'failed')
     order by d.runid desc limit 1;
    if v_last = 'succeeded' then
      delete from private.cron_failing where command = f.command;
    else
      -- Lo que aún no terminó (starting, running) se vuelve a mirar en la próxima pasada.
      update private.cron_failing c
         set checked_runid = coalesce((select min(d.runid) - 1 from cron.job_run_details d
                                        where d.runid > f.checked_runid and d.runid <= v_max
                                          and d.command = f.command and d.status not in ('succeeded', 'failed')), v_max)
       where c.command = f.command;
    end if;
  end loop;

  insert into private.cron_watch_marks (at, max_runid, max_jobid)
  values (now(), v_max, (select coalesce(max(j.jobid), 0) from cron.job j)) on conflict (at) do nothing;
  delete from private.cron_watch_marks where at < now() - interval '1 hour';

  select coalesce(jsonb_agg(jsonb_build_object('tarea', c.jobname, 'problema', c.problem) order by c.since, c.jobname), '[]'::jsonb)
    into v_failing from private.cron_failing c;

  -- La señal va en su propio bloque: si no se puede mandar, lo anterior (anotaciones, relojes en falla y marca) no
  -- se pierde y el motivo queda anotado. El servicio externo avisará de todos modos, porque la señal no le llega.
  begin
    v_sent := private.cron_watch_signal(v_failing);
  exception when others then
    v_sent := 'error';
    v_err := sqlerrm;
  end;
  if v_sent in ('error', 'sin_direccion') then
    v_fp := md5('cron-vigilante:' || v_sent);
    -- 'sin_direccion' se recuerda una vez al día; un error de envío, una vez por hora.
    if not exists (select 1 from public.app_errors where fp = v_fp
                    and created_at > now() - case v_sent when 'error' then interval '1 hour' else interval '1 day' end) then
      insert into public.app_errors (platform, area, build, fp, message)
      values ('servidor', 'cron', 'servidor', v_fp,
              left(case v_sent
                     when 'error' then 'No se pudo mandar la señal al vigilante externo de los relojes: ' || v_err
                     else 'El vigilante externo de los relojes no tiene dirección: si los relojes se caen, nadie será avisado'
                   end, 400));
      v_n := v_n + 1;
    end if;
  end if;
  return v_n;
end $$;

-- Una vuelta de un reloj compartido. Guarda después de cada revisión, y por eso es un procedimiento sin "security definer" ni opciones: con
-- ellas la base no deja guardar a mitad. Todo se nombra con su esquema.
create procedure private.clock_lap(p_clock text) language plpgsql as $$
declare
  v_from timestamptz := clock_timestamp();
  v_step text;
  v_err text;
  v_cut boolean := false;
  v_bad text[] := '{}';
begin
  -- Primero la que lleva más tiempo sin empezar: una que se traba pasa a ser la última en la vuelta siguiente.
  for v_step in select s.step from private.clock_steps s where s.clock = p_clock order by s.started_at nulls first, s.step loop
    exit when clock_timestamp() - v_from > interval '40 seconds';
    -- La misma revisión sigue corriendo en otra conexión (la de un reloj que se quitó a mitad): se salta y queda primera para la siguiente.
    continue when exists (select 1 from pg_catalog.pg_stat_activity a
                           where a.datname = current_database() and a.pid <> pg_backend_pid() and a.state <> 'idle'
                             and starts_with(ltrim(a.query), 'select private.' || v_step || '()'));
    update private.clock_steps set started_at = clock_timestamp() where step = v_step;
    commit;
    v_err := null;
    begin
      perform set_config('lock_timeout', '5s', true);  -- cada espera por algo ocupado se corta a los 5 s
      execute format('select private.%I()', v_step);
      set constraints all immediate;  -- lo que la base deja para el momento de guardar también falla aquí adentro
    exception
      when query_canceled then v_err := sqlerrm; v_cut := true;  -- se acabó el plazo de la vuelta: lo que siguiera correría sin plazo
      when others then v_err := sqlerrm;
    end;
    if v_err is null then
      update private.clock_steps set done_at = clock_timestamp() where step = v_step;
    else
      v_bad := v_bad || (v_step || ': ' || v_err);
      perform private.cron_note(v_step, 'failed', v_err);
    end if;
    commit;
    exit when v_cut;
  end loop;
  -- Lo hecho ya quedó guardado. El error es para que el vigilante (private.cron_problems) vea que la vuelta no salió bien.
  if v_bad <> '{}' then raise exception '%', array_to_string(v_bad, ' | '); end if;
end $$;
revoke all on procedure private.clock_lap(text) from public, anon, authenticated;

select cron.unschedule(j.jobid) from cron.job j
 where j.jobname in ('panic-finish', 'alert-number', 'monitor-gap', 'push-tick', 'cover-arrival', 'presence-tick', 'relief-tick', 'start-tick',
                     'shift-rules-tick', 'supervisor-idle', 'photo-tick', 'patrol-tick');
select cron.schedule('reloj-urgente', '20 seconds', $$call private.clock_lap('reloj-urgente')$$);
select cron.schedule('reloj-minuto', '50 seconds', $$call private.clock_lap('reloj-minuto')$$);
