-- Prueba: las tareas programadas ya no arrancan todas en el mismo segundo, y siguen existiendo todas.
do $$
declare
  n_total int; n_a_la_vez int; r text := ''; faltan text;
begin
  select count(*) into n_total from cron.job;
  -- La réplica tiene los mismos relojes que la base real, también los que las migraciones programan solo "si está pg_cron"
  -- (replica/stubs.sql). Sin esto, las pruebas que leen los relojes pasarían en verde sin haber leído casi ninguno.
  if n_total < 20 then raise exception 'FALLA: la réplica solo tiene % relojes: las migraciones no los programaron', n_total; end if;
  r := r || format(E'la réplica tiene los relojes de la base (%s): ok\n', n_total);
  -- Las tareas que reprogramamos siguen programadas (ninguna se perdió).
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

  -- Frecuencia intacta en el único reloj que sigue cada 5 minutos (visitantes: ningún contrato le fija plazo).
  if (select count(*) from cron.job where jobname = 'overstay-tick' and schedule not like '%/5 * * * *') <> 0 then
    raise exception 'FALLA: overstay-tick cambió de frecuencia'; end if;
  r := r || E'frecuencia sin cambios: ok\n';

  -- Un reloj que vigila un plazo en minutos corre en menos de un minuto. Si corre cada 5 min, el plazo se cumple entre N y
  -- N+5: "Puesto sin guarda" (relief-tick, 5 min tras una entrega sin relevo o un "Me voy", contrato de turnos R15 y R17)
  -- salía entre los 5 y los 10 (falla 3 de fallas-pantalla-pr199-206); "El guarda no ha iniciado su turno" (start-tick),
  -- "Solicitud de foto no atendida" (photo-tick; alertas v2: "El reloj de fotos pasa a revisar cada minuto") y "Ronda no
  -- hecha" (patrol-tick) salían hasta 5 min tarde. beat-finish termina los latidos que quedaron a medias. Y ninguno cae en el mismo intervalo que otro reloj.
  foreach faltan in array array['relief-tick', 'start-tick', 'photo-tick', 'patrol-tick', 'beat-finish'] loop
    if not coalesce((select j.schedule ~ '^[1-5]?[0-9] seconds$' from cron.job j where j.jobname = faltan), false) then
      raise exception 'FALLA: % no corre cada minuto o menos (%): su aviso saldría hasta 5 min tarde', faltan,
        (select schedule from cron.job where jobname = faltan); end if;
    if exists (select 1 from cron.job j where j.schedule like '% seconds' group by j.schedule having count(*) > 1
                  and bool_or(j.jobname = faltan)) then
      raise exception 'FALLA: % comparte intervalo con otro reloj', faltan; end if;
    r := r || faltan || E' corre en menos de un minuto y no comparte intervalo: ok\n';
  end loop;
  raise notice E'INFORME\n%', r;
end $$;
