-- Llamadas automáticas en pausa (decisión de Isaac, 2026-11-27): sin proveedor por ahora.
-- Para reactivarlas: cargar secretos TWILIO_* y volver a programar:
--   select cron.schedule('panic-escalate', '15 seconds', 'select private.panic_escalate_tick()');
select cron.unschedule('panic-escalate') where exists (select 1 from cron.job where jobname = 'panic-escalate');
