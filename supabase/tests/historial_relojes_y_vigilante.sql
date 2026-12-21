-- Historial de relojes y vigilante externo (migración 20261221014700).
-- Se deshace al final: termina con excepción INFORME; pasa si todas las líneas terminan en "ok".
do $$
declare
  r text := '';
  n int; t text; v_max bigint; j_ok int; j_parado int; j_apagado int; j_lento int; j_nuevo int; m int; t2 text;
begin
  -- ── A. Relojes programados por la migración ──
  select count(*) into n from cron.job where jobname = 'alert-ladder-shadow';
  r := r || E'\nA1 el reloj de sombra ya no está programado: ' || case when n = 0 then 'ok' else 'FALLA' end;
  select string_agg(schedule, ',') into t from cron.job where jobname = 'cron-watch';
  r := r || E'\nA2 el vigilante corre cada 56 s, una sola vez: ' || case when t = '56 seconds' then 'ok' else 'FALLA (' || coalesce(t, 'no existe') || ')' end;
  select string_agg(schedule, ',') into t from cron.job where jobname = 'cron-history-cleanup';
  r := r || E'\nA3 la limpieza diaria está programada una sola vez: ' || case when t = '23 8 * * *' then 'ok' else 'FALLA (' || coalesce(t, 'no existe') || ')' end;

  -- Desde aquí, datos propios: sin relojes ni historial ajenos.
  delete from cron.job; delete from cron.job_run_details; delete from private.cron_watch_marks;
  delete from vault.secrets where name = 'cron_watch_url'; delete from net.llamadas;
  delete from public.app_errors where area = 'cron';

  -- ── B. Limpieza: lo que salió bien dura 3 días; los fallos, 30 ──
  insert into cron.job_run_details (jobid, status, start_time, end_time) values
    (1, 'failed',    now() - interval '31 days', now() - interval '31 days'),   -- se borra (más de 30 días)
    (1, 'succeeded', now() - interval '10 days', now() - interval '10 days'),   -- se borra
    (1, 'failed',    now() - interval '10 days', now() - interval '10 days'),   -- se queda (evidencia)
    (1, 'succeeded', now() - interval '4 days',  now() - interval '4 days'),    -- se borra
    (1, 'failed',    null, null),                                               -- sin horas, entre viejas: se queda (fallo)
    (1, 'succeeded', now() - interval '2 days',  now() - interval '2 days'),    -- se queda
    (1, 'succeeded', now(), now());                                             -- se queda
  n := private.cron_history_cleanup();
  r := r || E'\nB1 borra lo viejo (3 filas): ' || case when n = 3 then 'ok' else 'FALLA (' || n || ')' end;
  select count(*) into n from cron.job_run_details where status = 'failed';
  r := r || E'\nB2 los fallos de menos de 30 días se conservan: ' || case when n = 2 then 'ok' else 'FALLA (' || n || ')' end;
  select count(*) into n from cron.job_run_details where status = 'succeeded';
  r := r || E'\nB3 lo que salió bien hace menos de 3 días se conserva: ' || case when n = 2 then 'ok' else 'FALLA (' || n || ')' end;
  n := private.cron_history_cleanup();
  r := r || E'\nB4 la segunda pasada no borra nada: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  delete from cron.job_run_details;
  n := private.cron_history_cleanup();
  r := r || E'\nB5 con el historial vacío no falla: ' || case when n = 0 then 'ok' else 'FALLA' end;

  -- ── C. Reloj parado ──
  insert into cron.job (jobname, schedule, command) values ('r-ok', '30 seconds', 'select ok()') returning jobid into j_ok;
  insert into cron.job (jobname, schedule, command) values ('r-parado', '* * * * *', 'select parado()') returning jobid into j_parado;
  insert into cron.job (jobname, schedule, command, active) values ('r-apagado', '30 seconds', 'select apagado()', false) returning jobid into j_apagado;
  insert into cron.job (jobname, schedule, command) values ('r-lento', '*/5 * * * *', 'select lento()') returning jobid into j_lento;
  insert into cron.job (jobname, schedule, command) values ('r-reprogramado', '55 seconds', 'select repro()') returning jobid into j_nuevo;
  -- Antes de la marca: todos corrieron (no cuenta).
  insert into cron.job_run_details (jobid, command, status) values (j_parado, 'select parado()', 'succeeded');
  select max(runid) into v_max from cron.job_run_details;
  -- Solo una marca reciente (1 min): todavía no se puede juzgar.
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '1 minute', v_max);
  select count(*) into n from private.cron_problems() where problem = 'stalled';
  r := r || E'\nC1 sin una marca de 2 min no se juzga a nadie: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '3 minutes', v_max);
  -- Después de la marca: corre r-ok, y r-reprogramado corrió con su jobid ANTERIOR (mismo comando).
  insert into cron.job_run_details (jobid, command, status) values
    (j_ok, 'select ok()', 'succeeded'), (j_nuevo + 1000, 'select repro()', 'succeeded');
  select string_agg(jobname, ',' order by jobname) into t from private.cron_problems() where problem = 'stalled';
  r := r || E'\nC2 solo el reloj que no arrancó sale como parado: ' || case when t = 'r-parado' then 'ok' else 'FALLA (' || coalesce(t, 'ninguno') || ')' end;
  select count(*) into n from private.cron_problems() where problem = 'stalled' and recent_runs = 1;
  r := r || E'\nC3 un reloj parado cuenta como problema de ahora: ' || case when n = 1 then 'ok' else 'FALLA' end;

  -- ── D. Señal al vigilante externo ──
  n := private.cron_watch();
  select count(*) into n from net.llamadas;
  r := r || E'\nD1 sin dirección no se manda nada: ' || case when n = 0 then 'ok' else 'FALLA' end;
  select count(*) into n from public.app_errors where area = 'cron' and message like '%no tiene dirección%';
  r := r || E'\nD2 y queda anotado que falta la dirección: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;
  select count(*) into n from public.app_errors where area = 'cron' and message like '%"r-parado" lleva más de 2 minutos sin arrancar%';
  r := r || E'\nD3 el reloj parado queda en fallos del súper admin: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;
  perform private.cron_watch();
  select count(*) into n from public.app_errors where area = 'cron';
  r := r || E'\nD4 no se repite la anotación en la misma hora: ' || case when n = 2 then 'ok' else 'FALLA (' || n || ')' end;

  begin
    perform private.cron_watch_set_url('http://sin-candado.example/abc');
    r := r || E'\nD5 FALLA: aceptó una dirección sin https';
  exception when invalid_parameter_value then
    r := r || E'\nD5 rechaza una dirección sin https: ok';
  end;
  perform private.cron_watch_set_url('https://vigilante.example/vieja');
  perform private.cron_watch_set_url(' https://vigilante.example/abc/ ');
  select string_agg(decrypted_secret, ',') into t from vault.decrypted_secrets where name = 'cron_watch_url';
  r := r || E'\nD6 guarda una sola dirección, limpia: ' || case when t = 'https://vigilante.example/abc' then 'ok' else 'FALLA (' || coalesce(t, 'nada') || ')' end;

  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  r := r || E'\nD7 con un reloj parado manda la señal de fallo: ' || case when t = 'https://vigilante.example/abc/fail' then 'ok' else 'FALLA (' || coalesce(t, 'nada') || ')' end;
  select body #>> '{problemas,0,tarea}' into t from net.llamadas order by id desc limit 1;
  r := r || E'\nD8 la señal dice qué reloj es: ' || case when t = 'r-parado' then 'ok' else 'FALLA (' || coalesce(t, 'nada') || ')' end;

  -- El reloj vuelve a correr → señal normal.
  insert into cron.job_run_details (jobid, command, status) values (j_parado, 'select parado()', 'succeeded');
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  r := r || E'\nD9 cuando todo corre manda la señal normal: ' || case when t = 'https://vigilante.example/abc' then 'ok' else 'FALLA (' || coalesce(t, 'nada') || ')' end;

  -- UNA corrida fallida suelta: se anota, pero la señal sigue siendo la normal (no suena el teléfono).
  insert into cron.job_run_details (jobid, command, status, return_message) values (j_ok, 'select ok()', 'failed', 'ERROR: dato privado 123');
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  select count(*) into n from public.app_errors where area = 'cron' and message like 'Falló la tarea automática "r-ok"%';
  r := r || E'\nD10 una corrida fallida suelta se anota y no manda señal de fallo: ' || case when t = 'https://vigilante.example/abc' and n = 1 then 'ok' else 'FALLA (' || coalesce(t, 'nada') || ',' || n || ')' end;
  -- Segunda corrida fallida dentro de los 2 min (otro reloj): ahora sí.
  insert into cron.job_run_details (jobid, command, status, return_message) values (j_lento, 'select lento()', 'failed', 'job startup timeout');
  perform private.cron_watch();
  select url, body::text into t, t2 from net.llamadas order by id desc limit 1;
  r := r || E'\nD11 dos corridas fallidas en 2 min mandan la señal de fallo: ' || case when t like '%/fail' then 'ok' else 'FALLA' end;
  r := r || E'\nD11b la señal no lleva el texto del error: ' || case when t2 like '%r-ok%' and t2 not like '%dato privado%' and t2 not like '%timeout%' then 'ok' else 'FALLA (' || t2 || ')' end;
  select max(runid) into v_max from cron.job_run_details;
  delete from private.cron_watch_marks;
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '20 minutes', v_max - 2), (now() - interval '3 minutes', v_max);
  insert into cron.job_run_details (jobid, command, status) values (j_ok, 'select ok()', 'succeeded'), (j_parado, 'select parado()', 'succeeded'), (j_nuevo, 'select repro()', 'succeeded');
  select count(*) filter (where recent_runs = 0 and not ring), count(*) filter (where recent_runs > 0 or ring) into n, m from private.cron_problems();
  r := r || E'\nD11c los fallos de hace más de 2 min se siguen viendo pero ya no cuentan como de ahora: ' || case when n = 2 and m = 0 then 'ok' else 'FALLA (' || n || ',' || m || ')' end;

  -- ── D bis. Un reloj roto de forma persistente avisa, corra cada cuánto corra ──
  -- Ventana de 15 min limpia: marca de hace 20 min y de hace 3 min en el mismo punto, y todos los rápidos corriendo.
  select max(runid) into v_max from cron.job_run_details;
  delete from private.cron_watch_marks;
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '20 minutes', v_max);
  -- Reloj de cada 5 min: en la ventana corrió 3 veces; falló una vez hace rato (antes de la marca de 2 min).
  insert into cron.job_run_details (jobid, command, status) values (j_lento, 'select lento()', 'succeeded'), (j_lento, 'select lento()', 'failed');
  select max(runid) into v_max from cron.job_run_details;
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '3 minutes', v_max);
  insert into cron.job_run_details (jobid, command, status) values (j_ok, 'select ok()', 'succeeded'), (j_parado, 'select parado()', 'succeeded'), (j_nuevo, 'select repro()', 'succeeded');
  select count(*) into n from private.cron_problems() where ring;
  r := r || E'\nG1 reloj de 5 min con un fallo viejo en la ventana: todavía no avisa: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;
  -- Vuelve a fallar ahora: segundo fallo seguido → avisa.
  insert into cron.job_run_details (jobid, command, status) values (j_lento, 'select lento()', 'failed');
  select string_agg(jobname, ',') into t from private.cron_problems() where ring;
  r := r || E'\nG2 reloj de 5 min que falla siempre: avisa en su segundo fallo: ' || case when t = 'r-lento' then 'ok' else 'FALLA (' || coalesce(t, 'ninguno') || ')' end;
  -- Reloj de 5 min que falló una sola vez ahora, con corridas buenas en la ventana: tropiezo suelto, no avisa.
  delete from cron.job_run_details where jobid = j_lento and runid > v_max;
  update cron.job_run_details set status = 'succeeded' where jobid = j_lento and status = 'failed' and runid > (select min(max_runid) from private.cron_watch_marks);
  insert into cron.job_run_details (jobid, command, status) values (j_lento, 'select lento()', 'failed');
  select count(*) filter (where ring), count(*) into n, m from private.cron_problems();
  r := r || E'\nG3 reloj de 5 min con un tropiezo suelto: se ve pero no avisa: ' || case when n = 0 and m = 1 then 'ok' else 'FALLA (' || n || ',' || m || ')' end;
  -- Reloj diario (una sola corrida en la ventana) que falla: avisa al primer fallo.
  delete from cron.job_run_details where jobid = j_lento and status = 'failed';
  insert into cron.job (jobname, schedule, command) values ('r-diario', '23 8 * * *', 'select diario()') returning jobid into m;
  insert into cron.job_run_details (jobid, command, status) values (m, 'select diario()', 'failed');
  select string_agg(jobname, ',') into t from private.cron_problems() where ring;
  r := r || E'\nG4 reloj diario (o de cada hora) que falla: avisa al primer fallo: ' || case when t = 'r-diario' then 'ok' else 'FALLA (' || coalesce(t, 'ninguno') || ')' end;
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  r := r || E'\nG5 y el vigilante manda la señal de fallo: ' || case when t like '%/fail' then 'ok' else 'FALLA' end;
  delete from cron.job_run_details where jobid = m;

  -- Si la señal no se puede mandar, queda anotado y el vigilante no se cae.
  create or replace function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
  returns bigint language plpgsql as $f$ begin raise exception 'sin red'; end $f$;
  perform private.cron_watch();
  select count(*) into n from public.app_errors where area = 'cron' and message like 'No se pudo mandar la señal%sin red%';
  r := r || E'\nD12 si la señal no sale, queda anotado y el vigilante sigue: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;

  -- ── E. Marcas ──
  delete from private.cron_watch_marks;
  select max(runid) into v_max from cron.job_run_details;
  insert into private.cron_watch_marks (at, max_runid) values
    (now() - interval '2 hours', v_max - 2), (now() - interval '10 minutes', v_max + 500000);
  perform private.cron_watch();
  select count(*), max(max_runid) into n, v_max from private.cron_watch_marks;
  r := r || E'\nE1 borra marcas de más de 1 h y las de otra base; deja la nueva: ' || case when n = 1 and v_max = (select max(runid) from cron.job_run_details) then 'ok' else 'FALLA (' || n || ')' end;

  -- ── F. Permisos ──
  execute 'set local role authenticated';
  n := 0;
  begin perform private.cron_watch_set_url('https://x.example/y'); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform private.cron_history_cleanup(); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform private.cron_watch_signal('[]'); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform 1 from private.cron_problems(); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform 1 from private.cron_watch_marks; n := n + 1; exception when insufficient_privilege then null; end;
  execute 'reset role';
  r := r || E'\nF1 un usuario no puede tocar el vigilante ni la limpieza: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;

  raise exception 'INFORME:%', r;
end $$;
