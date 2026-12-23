-- Prueba: las tareas programadas ya no arrancan todas en el mismo segundo, y siguen existiendo todas.
do $$
declare
  n_total int; n_a_la_vez int; n_cada5_distintos int; r text := ''; faltan text;
begin
  select count(*) into n_total from cron.job;
  -- Las tareas que reprogramamos siguen programadas (ninguna se perdió). Las de cada minuto se crean en migraciones
  -- que solo corren con pg_cron real, así que en la réplica del chequeo solo se exigen las de cada 5 y 10 minutos.
  select string_agg(x, ', ') into faltan from unnest(array['start-tick','overstay-tick','patrol-tick','photo-tick','relief-tick',
    'emergency-gap']) x
    where not exists (select 1 from cron.job where jobname = x);
  if faltan is not null then raise exception 'FALLA: tareas que ya no existen: %', faltan; end if;
  r := r || E'tareas de reloj siguen programadas: ok\n';

  -- Cada tarea quedó una sola vez (el reprogramado no duplica).
  if exists (select 1 from cron.job where jobname is not null group by jobname having count(*) > 1) then
    raise exception 'FALLA: hay tareas duplicadas'; end if;
  r := r || E'sin tareas duplicadas: ok\n';

  -- A un minuto múltiplo de 5 ya no arrancan más de 6 tareas a la vez (antes eran 11).
  select count(*) into n_a_la_vez from cron.job
   where schedule in ('* * * * *', '*/5 * * * *', '*/10 * * * *');
  if n_a_la_vez > 6 then raise exception 'FALLA: % tareas siguen arrancando juntas al minuto en punto', n_a_la_vez; end if;
  r := r || format(E'tareas que arrancan juntas al minuto en punto: %s (máximo 6): ok\n', n_a_la_vez);

  -- Las de cada 5 minutos ya no comparten minuto de arranque.
  select count(distinct schedule) into n_cada5_distintos from cron.job
   where jobname in ('start-tick','overstay-tick','patrol-tick','photo-tick');
  if n_cada5_distintos <> 4 then raise exception 'FALLA: las tareas de cada 5 min no tienen 4 horarios distintos (%)', n_cada5_distintos; end if;
  r := r || E'las 4 tareas de cada 5 minutos tienen minutos distintos: ok\n';

  -- Frecuencia intacta: 5 minutos = 5 minutos, 1 minuto = cada 58-59 s o cada minuto.
  if (select count(*) from cron.job where jobname in ('overstay-tick','patrol-tick','photo-tick') and schedule not like '%/5 * * * *') <> 0 then
    raise exception 'FALLA: una tarea de cada 5 min cambió de frecuencia'; end if;
  r := r || E'frecuencia sin cambios: ok\n';

  -- El reloj del puesto solo (relief-tick) revisa "Puesto sin guarda" a los 5 min de una entrega sin relevo o de un "Me voy"
  -- (contrato de turnos R15 y R17). Si corre cada 5 min, la roja sale entre los 5 y los 10; tiene que correr en menos de
  -- un minuto y sin caer en el mismo segundo que otro reloj (falla 3 de fallas-pantalla-pr199-206).
  if not coalesce((select j.schedule ~ '^[1-5]?[0-9] seconds$' from cron.job j where j.jobname = 'relief-tick'), false) then
    raise exception 'FALLA: relief-tick no corre cada minuto o menos (%): "Puesto sin guarda" tardaría hasta 10 min',
      (select schedule from cron.job where jobname = 'relief-tick'); end if;
  r := r || E'el reloj del puesto solo corre en menos de un minuto: ok\n';
  if exists (select 1 from cron.job j where j.schedule like '% seconds' group by j.schedule having count(*) > 1
                and bool_or(j.jobname = 'relief-tick')) then
    raise exception 'FALLA: relief-tick comparte intervalo con otro reloj'; end if;
  r := r || E'y no comparte intervalo con otro reloj: ok\n';
  raise notice E'INFORME\n%', r;
end $$;
