-- Aviso de tareas automáticas caídas y versión mínima de la app.
-- Se deshace al final: termina con excepción INFORME; pasa si todas las líneas terminan en "ok".
do $$
declare
  v_mal int;
  v_bien int;
  n int;
  r text := '';
begin
  -- El vigilante mira lo que pasó DESPUÉS de su marca (por número de corrida), no por fecha.
  -- Solo los relojes de esta prueba y con dirección puesta: así cada anotación es de un reloj que falló.
  delete from cron.job;
  perform private.cron_watch_set_url('https://vigilante.example/prueba');
  insert into cron.job (jobname, schedule, command) values ('prueba-mala', '*/5 * * * *', 'select 1') returning jobid into v_mal;
  insert into cron.job (jobname, schedule, command) values ('prueba-buena', '*/5 * * * *', 'select 2') returning jobid into v_bien;
  insert into cron.job_run_details (jobid, command, status, return_message) values (v_bien, 'select 2', 'failed', 'ERROR: vieja');
  delete from private.cron_watch_marks;
  insert into private.cron_watch_marks (at, max_runid)
  select now() - interval '5 minutes', max(runid) from cron.job_run_details;
  insert into cron.job_run_details (jobid, command, status, return_message) values
    (v_mal, 'select 1', 'failed', 'ERROR: algo se rompió antes'),
    (v_mal, 'select 1', 'failed', 'ERROR: algo se rompió'),
    (v_bien, 'select 2', 'succeeded', '1 row');

  n := private.cron_watch();
  r := r || E'\nA1 anota la tarea que falla, una sola vez: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;
  n := private.cron_watch();
  r := r || E'\nA2 no repite dentro de la hora: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  select count(*) into n from public.app_errors where area = 'cron' and message like '%prueba-mala%' and company_id is null;
  r := r || E'\nA3 queda en fallos del súper admin: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;
  select count(*) into n from public.app_errors where message like '%prueba-buena%';
  r := r || E'\nA4 no anota tareas sanas ni fallos viejos: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;

  execute 'set local role authenticated';
  r := r || E'\nB1 la app lee la versión mínima: ' || case when public.app_min_build() = 1 then 'ok' else 'FALLA' end;
  begin
    update public.app_settings set min_build = 99;
    r := r || E'\nB2 FALLA: un usuario cambió la versión mínima';
  exception when insufficient_privilege then
    r := r || E'\nB2 un usuario no puede cambiar la versión mínima: ok';
  end;
  begin
    perform private.cron_watch();
    r := r || E'\nB3 FALLA: un usuario corrió la revisión';
  exception when insufficient_privilege then
    r := r || E'\nB3 un usuario no puede correr la revisión: ok';
  end;
  execute 'reset role';

  raise exception 'INFORME:%', r;
end $$;
