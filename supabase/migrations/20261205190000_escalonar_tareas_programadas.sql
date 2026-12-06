-- Repartir las tareas programadas (pg_cron) para que no arranquen todas en el mismo segundo.
-- Hallazgo (simulacro del 2026-12-05): a los minutos múltiplos de 5 arrancaban 11 tareas a la vez; cada una tardaba
-- 2 a 5 s sobre datos casi vacíos (el resto del tiempo, menos de 1 s) y las consultas de la app se cancelaban a los 8 s.
-- Cambia SOLO cuándo corre cada tarea (no lo que hace): cada una sigue corriendo con la misma frecuencia.
--   * Cada 5 min: start-tick queda en 0,5,10…; las otras cuatro pasan a los minutos 1, 2, 3 y 4 de cada grupo de 5.
--   * Cada 10 min: emergency-gap pasa al minuto 6.
--   * Cada minuto: alert-ladder-shadow (solo anota, sin efectos visibles) y supervisor-idle pasan a intervalos de
--     58 y 59 segundos, así dejan de coincidir con las demás al inicio del minuto.
do $$
declare t record;
begin
  for t in select * from (values
    ('overstay-tick',      '1-56/5 * * * *', 'select private.overstay_tick()'),
    ('patrol-tick',        '2-57/5 * * * *', 'select private.patrol_tick()'),
    ('photo-tick',         '3-58/5 * * * *', 'select private.photo_tick()'),
    ('relief-tick',        '4-59/5 * * * *', 'select private.relief_tick()'),
    ('emergency-gap',      '6-56/10 * * * *', 'select private.emergency_gap_tick()'),
    ('alert-ladder-shadow','58 seconds',     'select private.alert_ladder_tick()'),
    ('supervisor-idle',    '59 seconds',     'select private.supervisor_idle_tick()')
  ) as v(jobname, schedule, command)
  loop
    -- Solo se toca una tarea que ya existe (si no existe, no se crea una nueva).
    if exists (select 1 from cron.job where jobname = t.jobname) then
      perform cron.unschedule(t.jobname);
      perform cron.schedule(t.jobname, t.schedule, t.command);
    end if;
  end loop;
end $$;
