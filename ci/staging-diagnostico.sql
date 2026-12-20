-- SOLO LECTURA, SOLO STAGING: por qué responde "statement timeout".
\pset pager off
select 'conexiones' k, state, count(*) from pg_stat_activity group by state order by 3 desc;
select 'cron ultima hora' k, j.jobname, count(*) corridas, count(*) filter (where d.status <> 'succeeded') fallas,
       round(avg(extract(epoch from d.end_time - d.start_time))::numeric, 2) seg_prom,
       round(max(extract(epoch from d.end_time - d.start_time))::numeric, 2) seg_max
  from cron.job_run_details d join cron.job j on j.jobid = d.jobid
 where d.start_time > now() - interval '1 hour' group by j.jobname order by seg_prom desc nulls last limit 25;
select 'cron errores' k, j.jobname, left(d.return_message, 160) msg, count(*)
  from cron.job_run_details d join cron.job j on j.jobid = d.jobid
 where d.start_time > now() - interval '3 hours' and d.status <> 'succeeded' group by 1,2,3 order by 4 desc limit 10;
select 'cron activos' k, count(*) filter (where active) activos, count(*) total from cron.job;
select 'top consultas' k, calls, round(total_exec_time::numeric/1000,1) seg_total, round(mean_exec_time::numeric,1) ms_prom, left(regexp_replace(query, '\s+', ' ', 'g'), 140) q
  from extensions.pg_stat_statements order by total_exec_time desc limit 15;
select 'filas' k, relname, n_live_tup from pg_stat_user_tables where schemaname in ('public','private') order by n_live_tup desc limit 12;
select 'tamano' k, pg_size_pretty(pg_database_size(current_database()));
select 'net cola' k, count(*) from net.http_request_queue;
select 'net respuestas' k, status_code, count(*) from net._http_response where created > now() - interval '1 hour' group by 2 order by 3 desc limit 8;
select 'timeout roles' k, rolname, rolconfig from pg_roles where rolname in ('authenticated','anon','postgres','authenticator');
