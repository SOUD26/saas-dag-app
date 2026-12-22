-- SOLO LECTURA. Qué consume CPU en el staging en reposo. Solo SELECT: no cambia nada.
\pset format aligned
-- Si una sección se pasa de tiempo, las demás se miden igual (antes la primera que fallaba dejaba todo en blanco).
\set ON_ERROR_ROLLBACK on
\echo '== 1. Consultas que más tiempo de base gastan (desde el último reinicio de estadísticas)'
select left(regexp_replace(query,'\s+',' ','g'),100) consulta, calls, round(total_exec_time::numeric/1000,1) total_s, round(mean_exec_time::numeric,1) medio_ms
  from pg_stat_statements order by total_exec_time desc limit 15;
select stats_reset, now()-stats_reset ventana from pg_stat_statements_info;
\echo '== 2. Conexiones y qué hacen ahora'
select state, wait_event_type, wait_event, count(*), max(now()-query_start) mas_larga, left(min(regexp_replace(query,'\s+',' ','g')),70) ejemplo
  from pg_stat_activity where datname = current_database() group by 1,2,3 order by 4 desc;
\echo '== 3. Relojes: duración media y máxima por reloj (últimos 30 min)'
select j.jobname, j.schedule, count(*) corridas, round(avg(extract(epoch from (d.end_time-d.start_time)))::numeric,2) medio_s,
       round(max(extract(epoch from (d.end_time-d.start_time)))::numeric,2) max_s, count(*) filter (where d.status='failed') fallos
  from cron.job j join cron.job_run_details d on d.jobid=j.jobid and d.start_time > now()-interval '30 minutes'
 group by 1,2 order by 4 desc nulls last;
\echo '== 4. Tablas más grandes y tuplas muertas (hinchazón)'
select relname, pg_size_pretty(pg_total_relation_size(relid)) tamano, n_live_tup vivas, n_dead_tup muertas, last_autovacuum
  from pg_stat_user_tables order by pg_total_relation_size(relid) desc limit 12;
\echo '== 5. Replicación (Realtime) y bloqueos'
select slot_name, plugin, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) atrasado from pg_replication_slots;
select count(*) esperando_bloqueo from pg_locks where not granted;
\echo '== 6. Autovacuum corriendo ahora'
select pid, now()-xact_start desde, left(query,90) q from pg_stat_activity where query like 'autovacuum:%';
\echo '== 7. Desde cuándo está lento: relojes por hora (últimas 12 h)'
select date_trunc('hour', d.start_time) hora, count(*) corridas, round(avg(extract(epoch from (d.end_time-d.start_time)))::numeric,2) medio_s,
       round(max(extract(epoch from (d.end_time-d.start_time)))::numeric,2) max_s, count(*) filter (where d.status='failed') fallos
  from cron.job_run_details d where d.start_time > now()-interval '12 hours' group by 1 order by 1;
