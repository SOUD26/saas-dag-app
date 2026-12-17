-- Núcleo de alertas, paso 2: enciende el motor nuevo en "Seguridad Guatemala" (empresa de pruebas manuales de Isaac).
-- Isaac lo pidió el 2026-12-17 tras revisar que en "PRUEBA Claude (borrar)" los números coinciden en todas las pantallas.
-- Idempotente; si la empresa no existe (p. ej. staging sin ella), no hace nada.
insert into public.company_alert_engine (company_id, new_engine, changed_at, note)
select c.id, true, now(), 'Paso 2: encendido para pruebas manuales (Isaac 2026-12-17)'
from public.companies c
where c.name = 'Seguridad Guatemala'
on conflict (company_id) do update
  set new_engine = true, changed_at = now(), note = excluded.note;
