-- SOLO STAGING (lo corre ci/staging-relojes.sh, que se niega con otra base). Prende o apaga sus relojes (pg_cron).
-- Variable (psql -v): accion = prender | vigilante | apagar | igual
--   prender    para una prueba: todos menos `cron-watch` (el que le escribe al vigilante externo).
--   vigilante  como prender, y además `cron-watch`. Solo lo usa el flujo vigilante-prueba.
--   apagar     al terminar: solo quedan los diarios (limpiezas de madrugada, casi no gastan).
--   igual      repone lo último que se pidió. Va tras migrar: una migración vuelve a crear relojes prendidos.
-- "Prendido" vence a las 5 h (la prueba más larga dura menos): si una corrida murió sin apagar, la siguiente
-- publicación los apaga. Sin nada pedido (staging nuevo) = apagados.
\set ON_ERROR_STOP on
set statement_timeout = '90s';
set client_min_messages = warning;
begin;
create schema if not exists staging_ci;  -- fuera de public/private: comparar-esquemas no lo mira y la API no lo ve
revoke all on schema staging_ci from public;
create table if not exists staging_ci.relojes (
  unico boolean primary key default true check (unico),
  modo text not null check (modo in ('apagar', 'prender', 'vigilante')),
  desde timestamptz not null
);
insert into staging_ci.relojes (modo, desde) values ('apagar', now()) on conflict (unico) do nothing;
-- La fila queda tomada hasta el final: prender e "igual" a la vez no se pisan.
select modo from staging_ci.relojes for update \g /dev/null
update staging_ci.relojes set modo = :'accion', desde = now() where :'accion' <> 'igual';
update staging_ci.relojes set modo = 'apagar', desde = now() where modo <> 'apagar' and desde < now() - interval '5 hours';

with quiere as (
  select j.jobid, j.active,
         case when j.schedule ~ '^\d+ \d+ \* \* \*$' then true          -- diario
              when j.jobname = 'cron-watch' then r.modo = 'vigilante'
              else r.modo <> 'apagar' end as prendido
    from cron.job j cross join staging_ci.relojes r
)
select cron.alter_job(jobid, active := prendido) from quiere where active <> prendido \g /dev/null
commit;
select 'Relojes del staging (' || r.modo || '): ' || count(*) filter (where j.active) || ' prendidos, '
       || count(*) filter (where not j.active) || ' apagados'
  from staging_ci.relojes r left join cron.job j on true group by r.modo;
