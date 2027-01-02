-- Historial de relojes y vigilante externo (migración 20261221014700).
-- Lo primero se deshace al final: termina con excepción INFORME; pasa si todas las líneas terminan en "ok". Lo de los relojes que comparten
-- conexión, al final del archivo, guarda de verdad (una vuelta guarda paso a paso): SOLO en la réplica local, donde cada prueba usa su copia.
-- Ayuda de la prueba: "pasa el tiempo". Las marcas de 20 y 3 min quedan después de todo lo ocurrido, y los relojes
-- rápidos de la prueba corren bien "ahora" (si no, saldrían como parados).
create function pg_temp.ventana() returns void language plpgsql as $f$
declare v bigint;
begin
  select coalesce(max(runid), 0) into v from cron.job_run_details;
  delete from private.cron_watch_marks;
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '20 minutes', v), (now() - interval '3 minutes', v);
  insert into cron.job_run_details (jobid, command, status)
  select j.jobid, j.command, 'succeeded' from cron.job j
   where j.active and (j.schedule ~ '^[0-9]+ seconds$' or j.schedule = '* * * * *')
     and not exists (select 1 from private.cron_failing c where c.command = j.command);
end $f$;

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
  delete from vault.secrets where name = 'cron_watch_url'; delete from net.llamadas; delete from private.cron_failing;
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

  -- Un reloj recién creado o reprogramado (número nuevo) no ha tenido sus 2 min: no es "parado" (PR 210: al pasar cuatro
  -- relojes de cada 5 min a segundos, el vigilante habría avisado una caída falsa al publicar).
  insert into cron.job (jobname, schedule, command) values ('r-recien', '54 seconds', 'select recien()') returning jobid into j_lento;
  update private.cron_watch_marks set max_jobid = j_lento - 1 where at <= now() - interval '2 minutes';
  select string_agg(jobname, ',' order by jobname) into t from private.cron_problems() where problem = 'stalled';
  r := r || E'\nC4 un reloj creado después de la marca de 2 min no sale como parado: ' || case when t = 'r-parado' then 'ok' else 'FALLA (' || coalesce(t, 'ninguno') || ')' end;
  update private.cron_watch_marks set max_jobid = j_lento where at <= now() - interval '2 minutes';
  select string_agg(jobname, ',' order by jobname) into t from private.cron_problems() where problem = 'stalled';
  r := r || E'\nC5 pasados sus 2 min sin correr, sí: ' || case when t = 'r-parado,r-recien' then 'ok' else 'FALLA (' || coalesce(t, 'ninguno') || ')' end;
  delete from cron.job where jobname = 'r-recien';
  update private.cron_watch_marks set max_jobid = null;

  -- ── D. Señal al vigilante externo ──
  n := private.cron_watch();
  select count(*) into n from private.cron_watch_marks m where m.at > now() - interval '5 seconds' and m.max_jobid = (select max(jobid) from cron.job);
  r := r || E'\nC6 cada marca anota el último reloj que existía: ' || case when n = 1 then 'ok' else 'FALLA' end;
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

  -- El reloj vuelve a correr bien → sale de falla y la señal vuelve a ser la normal.
  insert into cron.job_run_details (jobid, command, status) values (j_parado, 'select parado()', 'succeeded');
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  select count(*) into n from private.cron_failing;
  r := r || E'\nD9 cuando el reloj vuelve a correr bien manda la señal normal: ' || case when t = 'https://vigilante.example/abc' and n = 0 then 'ok' else 'FALLA (' || coalesce(t, 'nada') || ',' || n || ')' end;

  -- UNA corrida fallida suelta de un reloj frecuente: se anota, pero la señal sigue siendo la normal.
  insert into cron.job_run_details (jobid, command, status, return_message) values (j_ok, 'select ok()', 'failed', 'ERROR: dato privado 123');
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  select count(*) into n from public.app_errors where area = 'cron' and message like 'Falló la tarea automática "r-ok"%';
  r := r || E'\nD10 una corrida fallida suelta se anota y no manda señal de fallo: ' || case when t = 'https://vigilante.example/abc' and n = 1 then 'ok' else 'FALLA (' || coalesce(t, 'nada') || ',' || n || ')' end;
  -- Segunda corrida fallida dentro de los 2 min (otro reloj): caída general, entran los dos.
  insert into cron.job_run_details (jobid, command, status, return_message) values (j_lento, 'select lento()', 'failed', 'job startup timeout');
  perform private.cron_watch();
  select url, body::text into t, t2 from net.llamadas order by id desc limit 1;
  select count(*) into n from private.cron_failing;
  r := r || E'\nD11 dos corridas fallidas en 2 min mandan la señal de fallo: ' || case when t like '%/fail' and n = 2 then 'ok' else 'FALLA (' || n || ')' end;
  r := r || E'\nD11b la señal no lleva el texto del error: ' || case when t2 like '%r-ok%' and t2 not like '%dato privado%' and t2 not like '%timeout%' then 'ok' else 'FALLA (' || t2 || ')' end;

  -- ── H. Un reloj en falla sigue en falla hasta que vuelve a correr bien (nada de "recuperado" falso) ──
  -- Pasa el tiempo: los fallos ya no son de "ahora" ni de la ventana (las marcas quedan después de ellos).
  perform pg_temp.ventana();
  select count(*) into n from private.cron_problems() where jobname = 'r-lento';
  perform private.cron_watch();
  select url, body::text into t, t2 from net.llamadas order by id desc limit 1;
  r := r || E'\nH1 el fallo del reloj de 5 min ya no está en la ventana y no ha vuelto a correr bien: sigue la señal de fallo: ' || case when n = 0 and t like '%/fail' and t2 like '%r-lento%' then 'ok' else 'FALLA (' || n || ',' || t2 || ')' end;
  -- Uno de los dos corre bien: sale solo ese; la señal sigue de fallo por el otro.
  insert into cron.job_run_details (jobid, command, status) values (j_ok, 'select ok()', 'succeeded');
  perform private.cron_watch();
  select url, body::text into t, t2 from net.llamadas order by id desc limit 1;
  r := r || E'\nH2 si se recupera uno pero queda otro roto, sigue la señal de fallo solo con el roto: ' || case when t like '%/fail' and t2 like '%r-lento%' and t2 not like '%r-ok%' then 'ok' else 'FALLA (' || t2 || ')' end;
  -- El reloj de 5 min vuelve a fallar (sigue roto): sigue en falla.
  insert into cron.job_run_details (jobid, command, status) values (j_lento, 'select lento()', 'failed');
  perform pg_temp.ventana();
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  r := r || E'\nH3 reloj de 5 min roto: sigue en falla pasada tras pasada: ' || case when t like '%/fail' then 'ok' else 'FALLA' end;
  -- Una corrida que todavía no termina no lo saca de falla.
  insert into cron.job_run_details (jobid, command, status) values (j_lento, 'select lento()', 'running') returning runid into v_max;
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  r := r || E'\nH4 una corrida en curso no cuenta como recuperado: ' || case when t like '%/fail' then 'ok' else 'FALLA' end;
  -- Esa corrida termina bien → recuperado de verdad.
  update cron.job_run_details set status = 'succeeded' where runid = v_max;
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  select count(*) into n from private.cron_failing;
  r := r || E'\nH5 cuando esa corrida termina bien vuelve la señal normal: ' || case when t = 'https://vigilante.example/abc' and n = 0 then 'ok' else 'FALLA (' || t || ',' || n || ')' end;

  -- Un incidente ya recuperado no vuelve a sonar: reloj de 30 s con 2 fallos seguidos y después corridas buenas.
  perform pg_temp.ventana();
  insert into cron.job_run_details (jobid, command, status) values (j_ok, 'select ok()', 'failed'), (j_ok, 'select ok()', 'failed');
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  insert into cron.job_run_details (jobid, command, status) values (j_ok, 'select ok()', 'succeeded');
  select count(*) into n from net.llamadas;
  perform private.cron_watch();
  insert into cron.job_run_details (jobid, command, status) values (j_ok, 'select ok()', 'succeeded');
  perform private.cron_watch();
  perform private.cron_watch();
  select count(*) filter (where url like '%/fail'), count(*) into m, n from net.llamadas where id > (select max(id) - 3 from net.llamadas);
  r := r || E'\nH5b un reloj que ya se recuperó no vuelve a entrar en falla aunque sus fallos sigan en la ventana (falla, normal, normal, normal): '
       || case when t like '%/fail' and m = 0 and n = 3 and not exists (select 1 from private.cron_failing) then 'ok' else 'FALLA (' || t || ',' || m || ',' || n || ')' end;
  select count(*) filter (where ring), count(*) into n, m from private.cron_problems() where jobname = 'r-ok';
  r := r || E'\nH5c ese reloj se sigue viendo con fallos en la ventana, pero ya no marca falla: ' || case when n = 0 and m = 1 then 'ok' else 'FALLA (' || n || ',' || m || ')' end;

  -- Reloj diario: un solo fallo lo pone en falla y ahí se queda "horas" (no hay corrida nueva que lo saque).
  perform pg_temp.ventana();
  insert into cron.job (jobname, schedule, command) values ('r-diario', '23 8 * * *', 'select diario()') returning jobid into m;
  insert into cron.job_run_details (jobid, command, status) values (m, 'select diario()', 'failed');
  select string_agg(jobname, ',') into t from private.cron_problems() where ring;
  r := r || E'\nH6 reloj diario (o de cada hora) que falla: entra en falla al primer fallo: ' || case when t = 'r-diario' then 'ok' else 'FALLA (' || coalesce(t, 'ninguno') || ')' end;
  perform private.cron_watch();
  update private.cron_failing set since = now() - interval '6 hours';
  perform pg_temp.ventana();
  perform private.cron_watch();
  perform pg_temp.ventana();
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  r := r || E'\nH7 reloj diario roto: horas después sigue la señal de fallo: ' || case when t like '%/fail' then 'ok' else 'FALLA' end;
  -- Apagar el reloj también lo saca de falla.
  update cron.job set active = false where jobid = m;
  perform private.cron_watch();
  select url into t from net.llamadas order by id desc limit 1;
  r := r || E'\nH8 apagar el reloj roto devuelve la señal normal: ' || case when t = 'https://vigilante.example/abc' then 'ok' else 'FALLA' end;
  delete from cron.job where jobid = m; delete from cron.job_run_details where jobid = m;

  -- ── G. Cuándo ENTRA en falla un reloj de cada 5 min ──
  perform pg_temp.ventana();
  select max(runid) into v_max from cron.job_run_details;
  delete from private.cron_watch_marks;
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '20 minutes', v_max);
  -- En la ventana corrió bien y luego falló una vez, hace rato (antes de la marca de 2 min).
  insert into cron.job_run_details (jobid, command, status) values (j_lento, 'select lento()', 'succeeded'), (j_lento, 'select lento()', 'failed');
  select max(runid) into v_max from cron.job_run_details;
  insert into private.cron_watch_marks (at, max_runid) values (now() - interval '3 minutes', v_max);
  insert into cron.job_run_details (jobid, command, status) values (j_ok, 'select ok()', 'succeeded'), (j_parado, 'select parado()', 'succeeded'), (j_nuevo, 'select repro()', 'succeeded');
  select count(*) filter (where ring), count(*) into n, m from private.cron_problems();
  r := r || E'\nG1 reloj de 5 min con un fallo suelto hace rato: se ve pero no entra en falla: ' || case when n = 0 and m = 1 then 'ok' else 'FALLA (' || n || ',' || m || ')' end;
  -- Vuelve a fallar ahora, reprogramado con otro jobid (mismo comando): segundo fallo seguido → entra.
  insert into cron.job_run_details (jobid, command, status) values (j_lento + 5000, 'select lento()', 'failed');
  select string_agg(jobname, ',') into t from private.cron_problems() where ring;
  r := r || E'\nG2 reloj de 5 min que falla siempre entra en falla en su segundo fallo (aunque lo reprogramen): ' || case when t = 'r-lento' then 'ok' else 'FALLA (' || coalesce(t, 'ninguno') || ')' end;
  -- En cambio un solo fallo de ahora, con corridas buenas en la ventana, es un tropiezo suelto.
  update cron.job_run_details set status = 'succeeded' where command = 'select lento()' and status = 'failed' and runid <= v_max;
  select count(*) filter (where ring), count(*) into n, m from private.cron_problems();
  r := r || E'\nG3 reloj de 5 min con un tropiezo suelto de ahora: se ve pero no entra en falla: ' || case when n = 0 and m = 1 then 'ok' else 'FALLA (' || n || ',' || m || ')' end;
  update cron.job_run_details set status = 'succeeded' where command = 'select lento()';

  -- Si la señal no se puede mandar, queda anotado y el vigilante no se cae.
  create or replace function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
  returns bigint language plpgsql as $f$ begin raise exception 'sin red'; end $f$;
  perform private.cron_watch();
  select count(*) into n from public.app_errors where area = 'cron' and message like 'No se pudo mandar la señal%sin red%';
  r := r || E'\nD12 si la señal no sale, queda anotado y el vigilante sigue: ' || case when n = 1 then 'ok' else 'FALLA (' || n || ')' end;

  -- ── E. Marcas y referencias de otra base ──
  delete from private.cron_watch_marks;
  select max(runid) into v_max from cron.job_run_details;
  insert into private.cron_watch_marks (at, max_runid) values
    (now() - interval '2 hours', v_max - 2), (now() - interval '10 minutes', v_max + 500000);
  insert into private.cron_failing (command, jobname, problem, checked_runid) values ('select ok()', 'r-ok', 'failed', v_max + 500000);
  perform private.cron_watch();
  select count(*), max(max_runid) into n, v_max from private.cron_watch_marks;
  select count(*) into m from private.cron_failing where checked_runid > (select max(runid) from cron.job_run_details);
  r := r || E'\nE1 borra marcas de más de 1 h y las de otra base; deja la nueva: ' || case when n = 1 and m = 0 and v_max = (select max(runid) from cron.job_run_details) then 'ok' else 'FALLA (' || n || ',' || m || ')' end;

  -- ── F. Permisos ──
  execute 'set local role authenticated';
  n := 0;
  begin perform private.cron_watch_set_url('https://x.example/y'); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform private.cron_history_cleanup(); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform private.cron_watch_signal('[]'); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform 1 from private.cron_problems(); n := n + 1; exception when insufficient_privilege then null; end;
  begin perform 1 from private.cron_watch_marks; n := n + 1; exception when insufficient_privilege then null; end;
  begin perform 1 from private.cron_failing; n := n + 1; exception when insufficient_privilege then null; end;
  execute 'reset role';
  r := r || E'\nF1 un usuario no puede tocar el vigilante ni la limpieza: ' || case when n = 0 then 'ok' else 'FALLA (' || n || ')' end;

  raise exception 'INFORME:%', r;
end $$;

-- ── H. Los relojes que comparten conexión (docs/disenos/relojes-que-comparten-conexion.md, C9, C10 y C14) ──
-- Cada vuelta corre sola, como en pg_cron, y se anota en el historial lo que pg_cron anotaría: si salió bien, o el error que dio.
delete from cron.job_run_details; delete from private.cron_watch_marks; delete from private.cron_failing; delete from public.app_errors where area = 'cron';
create table public.zz_h (n serial, linea text);
create function public.zz_dice(p text, p_bien boolean, p_vio text default '') returns void language sql as $f$
  insert into public.zz_h (linea) values (p || ': ' || case when coalesce(p_bien, false) then 'ok' else 'FALLA (' || coalesce(p_vio, 'nada') || ')' end) $f$;
create function public.zz_corrio(p_fallo text) returns void language sql as $f$
  insert into cron.job_run_details (jobid, command, status, return_message)
  select jobid, command, case when p_fallo = '' then 'succeeded' else 'failed' end, 'ERROR:  ' || p_fallo from cron.job where jobname = 'reloj-minuto' $f$;
create function public.zz_anotadas(p text) returns bigint language sql as $f$
  select count(*) from public.app_errors where area = 'cron' and message like p $f$;
create or replace function private.photo_tick() returns jsonb language plpgsql as $f$ begin raise exception 'la foto no abre'; end $f$;
create or replace function private.presence_tick() returns integer language plpgsql as $f$ begin raise exception 'sin presencia'; end $f$;

call private.clock_lap('reloj-minuto');
\set vuelta1 :LAST_ERROR_MESSAGE
select public.zz_corrio(:'vuelta1'), private.cron_watch() \g /dev/null
select public.zz_dice('C14 dos revisiones del mismo reloj fallan en la misma hora: quedan anotadas las dos, cada una con su nombre',
  public.zz_anotadas('Falló la tarea automática "photo_tick": la foto no abre') = 1 and public.zz_anotadas('Falló la tarea automática "presence_tick": sin presencia') = 1,
  (select string_agg(message, ' / ') from public.app_errors where area = 'cron')) \g /dev/null
select public.zz_dice('C9 con una vuelta fallada todavía no hay aviso de caída', not exists (select 1 from private.cron_failing)) \g /dev/null
call private.clock_lap('reloj-minuto');
\set vuelta2 :LAST_ERROR_MESSAGE
select public.zz_corrio(:'vuelta2'), private.cron_watch() \g /dev/null
select public.zz_dice('C9 la vuelta falla dos veces: el vigilante avisa con el nombre del reloj, y lo anotado dice también las revisiones',
  (select jobname || ' ' || problem from private.cron_failing) = 'reloj-minuto failed' and public.zz_anotadas('Falló la tarea automática "reloj-minuto": %photo_tick: la foto no abre%') = 1
    and public.zz_anotadas('Falló la tarea automática "reloj-minuto": %presence_tick: sin presencia%') = 1,
  concat((select jobname || ' ' || problem from private.cron_failing), ' / ', (select string_agg(message, ' / ') from public.app_errors where area = 'cron'))) \g /dev/null
select public.zz_dice('C14 en la misma hora ninguna se anota otra vez', public.zz_anotadas('%"photo_tick"%') = 1 and public.zz_anotadas('%"presence_tick"%') = 1) \g /dev/null
update public.app_errors set created_at = created_at - interval '61 minutes' where area = 'cron';
call private.clock_lap('reloj-minuto');
select public.zz_dice('C14 pasada la hora, si sigue fallando se anota otra vez', public.zz_anotadas('%"photo_tick"%') = 2 and public.zz_anotadas('%"presence_tick"%') = 2) \g /dev/null
create or replace function private.photo_tick() returns jsonb language sql as $f$ select null::jsonb $f$;
create or replace function private.presence_tick() returns integer language sql as $f$ select 0 $f$;
call private.clock_lap('reloj-minuto');
\set bien :ERROR
select public.zz_corrio(case when :'bien' = 'false' then '' else 'volvió a fallar' end), private.cron_watch() \g /dev/null
select public.zz_dice('C9 una vuelta que sale bien lo da por recuperado', :'bien' = 'false' and not exists (select 1 from private.cron_failing)) \g /dev/null

-- C10: reloj-urgente sigue corriendo y reloj-minuto no arranca desde hace más de 2 minutos.
update private.cron_watch_marks set at = at - interval '3 minutes';
insert into cron.job_run_details (jobid, command, status) select jobid, command, 'succeeded' from cron.job where jobname <> 'reloj-minuto';
select private.cron_watch() \g /dev/null
select public.zz_dice('C10 un reloj compartido deja de arrancar: el vigilante lo dice a los 2 minutos, y solo de ese',
  (select string_agg(jobname || ' ' || problem, ',') from private.cron_failing) = 'reloj-minuto stalled' and public.zz_anotadas('La tarea automática "reloj-minuto" lleva más de 2 minutos sin arrancar') = 1,
  (select string_agg(jobname || ' ' || problem, ',') from private.cron_failing)) \g /dev/null
do $$ begin raise exception 'INFORME:%', (select string_agg(E'\n' || linea, '' order by n) from public.zz_h); end $$;
