-- SOLO STAGING (lo corre ci/staging-relojes.sh, que se niega con otra base). Prende o apaga sus relojes (pg_cron).
-- Variable (psql -v): accion = prender | vigilante | apagar | igual
--   prender    para una prueba: todos menos `cron-watch` (el que le escribe al vigilante externo).
--   vigilante  como prender, y además `cron-watch`. Solo lo usa el flujo vigilante-prueba.
--   apagar     al terminar: solo quedan los diarios (limpiezas de madrugada, casi no gastan) y `demo-viva`.
--   igual      repone lo último que se pidió. Va tras migrar: una migración vuelve a crear relojes prendidos.
-- Sin nada pedido (staging nuevo) = apagados.
-- `demo-viva` (supabase/staging/demo-viva.sql) no se apaga: mueve solo los cuatro puestos inventados de la empresa Demo.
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

-- La regla, en un solo lugar: deja los relojes como dice lo último que se pidió. "Prendido" vence a las 5 h (la prueba
-- más larga dura menos). Además de este guion la corre sola el reloj `staging-relojes`, cada hora: si una corrida
-- murió sin apagar, o el apagado falló porque la base no respondía, el staging se apaga sin que nadie haga nada.
create or replace function staging_ci.relojes_aplicar() returns text
language plpgsql set search_path = '' as $$
declare
  v_modo text;
  v_desde timestamptz;
begin
  -- La fila queda tomada hasta el final: prender y reponer a la vez no se pisan.
  select r.modo, r.desde into strict v_modo, v_desde from staging_ci.relojes r for update;
  if v_modo <> 'apagar' and v_desde < now() - interval '5 hours' then
    v_modo := 'apagar';
    update staging_ci.relojes set modo = v_modo, desde = now();
  end if;
  perform cron.alter_job(q.jobid, active := q.prendido)
     from (select j.jobid, j.active,
                  case when j.jobname = 'staging-relojes' then true              -- este mismo: nunca se apaga
                       when j.jobname = 'demo-viva' then true                    -- la empresa Demo se mira a cualquier hora
                       when j.schedule ~ '^\d+ \d+ \* \* \*$' then true          -- diario
                       when j.jobname = 'cron-watch' then v_modo = 'vigilante'
                       else v_modo <> 'apagar' end as prendido
             from cron.job j) q
    where q.active <> q.prendido;
  return (select 'Relojes del staging (' || v_modo || '): ' || count(*) filter (where j.active) || ' prendidos, '
                 || count(*) filter (where not j.active) || ' apagados' from cron.job j);
end $$;
revoke all on function staging_ci.relojes_aplicar() from public;

select cron.schedule('staging-relojes', '41 * * * *', 'select staging_ci.relojes_aplicar()')
 where not exists (select 1 from cron.job where jobname = 'staging-relojes') \g /dev/null
update staging_ci.relojes set modo = :'accion', desde = now() where :'accion' <> 'igual';
select staging_ci.relojes_aplicar();
commit;
