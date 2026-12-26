-- Núcleo de alertas, paso 2: enciende el motor nuevo en "Seguridad Guatemala" (empresa de pruebas manuales de Isaac).
-- Isaac lo pidió el 2026-12-17 ("que el hilo lo resuelva todo de una vez"), tras revisar en "PRUEBA Claude (borrar)"
-- que los números coinciden en todas las pantallas.
-- Antes, cierra (nunca borra) las 5 alertas de prueba que seguían abiertas en esa empresa, para que el motor nuevo
-- (sin ventanas de 48 h / 7 días) no las vuelva a contar: casos #273, #276, #279, #280 y #281.
-- Idempotente: si la empresa o las alertas no existen (p. ej. staging) o ya están cerradas, no hace nada.

update public.alerts a
   set case_state = 'closed', case_outcome = 'justified', review_pending = false, suggested_fault = null,
       case_note = 'Prueba: cerrada antes de encender el motor nuevo de alertas (Isaac, 2026-12-17)',
       closed_at = now(), closed_name = 'Sistema', closed_role = 'system',
       reviewed_at = coalesce(a.reviewed_at, now()), review_outcome = coalesce(a.review_outcome, 'justified')
  from public.companies c
 where c.id = a.company_id and c.name = 'Seguridad Guatemala'
   and a.case_state <> 'closed'
   and a.id in ('4c8eceb0-128f-4b9e-a72a-507e8922cc9c', '4371a923-6a9d-49f5-8a61-3a9f03999be3',
                '631575a7-846c-4cde-ba5d-c4e232328ff4', '72818e5d-0b7e-439c-8c14-90d1e8b20178',
                'a780e8c1-0f3d-4901-be26-8df63e3a7eb1');

insert into public.audit_log (company_id, actor, action, detail)
select c.id, null, 'alerts_closed_test', 'Casos de prueba #273, #276, #279, #280, #281 cerrados antes de encender el motor nuevo'
from public.companies c
where c.name = 'Seguridad Guatemala'
  and not exists (select 1 from public.audit_log l where l.company_id = c.id and l.action = 'alerts_closed_test');

insert into public.company_alert_engine (company_id, new_engine, changed_at, note)
select c.id, true, now(), 'Paso 2: encendido para pruebas manuales (Isaac 2026-12-17)'
from public.companies c
where c.name = 'Seguridad Guatemala'
on conflict (company_id) do update
  set new_engine = true, changed_at = now(), note = excluded.note;
