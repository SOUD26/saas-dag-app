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
\echo '== 7. Desde cuándo está lento: 40 vueltas de reloj de cada tramo (por el índice, sin leer todo el registro)'
with t as (select max(runid) hasta from cron.job_run_details)
select min(d.start_time) desde, count(*) corridas, round(avg(extract(epoch from (d.end_time-d.start_time)))::numeric,2) medio_s,
       round(max(extract(epoch from (d.end_time-d.start_time)))::numeric,2) max_s, count(*) filter (where d.status='failed') fallos
  from t cross join generate_series(0, 23) n
  join lateral (select * from cron.job_run_details x where x.runid <= t.hasta - n * 1000 order by x.runid desc limit 40) d on true
 group by n order by 1;
\echo '== 8. ¿Falta CPU o falta disco? (sano, medido en la real: a y b menos de 0,5 s)'
\timing on
\echo 'a) solo CPU: un millón de sumas sin guardar nada'
select count(*) from (select generate_series(1, 1000000)) x;
select count(*) from (select generate_series(1, 1000000)) x;
\echo 'b) CPU + disco: lo mismo, pero no cabe en memoria y pasa por un archivo temporal'
select count(*) from generate_series(1, 1000000);
select count(*) from generate_series(1, 1000000);
\timing off
select current_setting('work_mem') work_mem, current_setting('shared_buffers') shared_buffers, current_setting('track_io_timing') mide_disco,
       round(100.0 * blks_hit / nullif(blks_hit + blks_read, 0), 2) acierto_memoria_pct, pg_size_pretty(blks_read * 8192) leido_del_disco,
       round(blk_read_time::numeric / 1000) leyendo_s, round(blk_write_time::numeric / 1000) escribiendo_s, pg_size_pretty(temp_bytes) temporales, stats_reset
  from pg_stat_database where datname = current_database();
\echo '== 9. En qué se va el tiempo de la base (porcentaje de un procesador, desde el reinicio de estadísticas)'
select case when query ilike '%cron.job_run_details%' then 'relojes: anotar cada vuelta'
            when query ~* '^\s*select private\.\w+(_tick|_watch|_cleanup)\(' then 'relojes: trabajo'
            when query ilike '%pgrst%' then 'app, web y pruebas'
            when query ilike '%wal->>%' or query ilike '%realtime%' then 'avisos en vivo (Realtime)' else 'otros' end grupo,
       sum(calls) llamadas, round(sum(total_exec_time)::numeric/1000) total_s,
       round((100*sum(total_exec_time)/1000/extract(epoch from (now()-(select stats_reset from pg_stat_statements_info))))::numeric,1) porcentaje
  from pg_stat_statements group by 1 order by 3 desc;
\echo '== 10. Relojes AHORA: últimas 200 vueltas, por reloj'
select j.jobname, count(*) corridas, round(avg(extract(epoch from (d.end_time-d.start_time)))::numeric,2) medio_s, d.status, left(min(d.return_message), 90) mensaje
  from (select * from cron.job_run_details order by runid desc limit 200) d left join cron.job j using (jobid) group by 1, d.status order by 3 desc nulls last;
\echo '== 11. Quién usa la base AHORA: lo que corrió en 40 segundos'
select string_agg(queryid || ':' || calls || ':' || round(total_exec_time), ',') antes
  from (select queryid, sum(calls) calls, sum(total_exec_time) total_exec_time from pg_stat_statements where queryid is not null group by 1) x \gset
set local statement_timeout = 60000;
select pg_sleep(40);
with antes as (select split_part(v, ':', 1)::bigint queryid, split_part(v, ':', 2)::numeric calls, split_part(v, ':', 3)::numeric ms from unnest(string_to_array(:'antes', ',')) v),
     ahora as (select queryid, sum(calls) calls, sum(total_exec_time) ms, min(left(regexp_replace(query, '\s+', ' ', 'g'), 110)) q, min(userid::regrole::text) rol from pg_stat_statements group by 1)
select h.rol, h.calls - coalesce(a.calls, 0) llamadas, round(h.ms - coalesce(a.ms, 0)) ms, h.q
  from ahora h left join antes a using (queryid) where h.calls > coalesce(a.calls, 0) order by 3 desc limit 25;
\echo '== 12. Conexiones por programa'
select usename, left(application_name, 40) programa, state, count(*), max(now() - xact_start) transaccion_mas_larga from pg_stat_activity group by 1, 2, 3 order by 4 desc;
