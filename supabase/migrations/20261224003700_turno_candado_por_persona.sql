-- Dos turnos de la misma persona a la vez: el segundo espera al primero y lee el mensaje normal, nunca "deadlock detected".
--
-- CAUSA (capa SQL, turnos). La regla "una persona no tiene dos turnos a la vez" la cumple la restricción
-- shifts_no_overlap (exclusión). Una exclusión se comprueba DESPUÉS de guardar la fila: con dos altas a la vez para la
-- misma persona, cada una guarda la suya y luego espera a la otra para comprobar; se esperan entre sí y Postgres corta a
-- una con "deadlock detected" tras 1 segundo. Nadie ordenaba esas dos escrituras: el candado de mandar a cubrir
-- (private.cover_lock) es por sitio, y aquí son dos sitios. Lo mismo pasa con dos altas directas desde el panel, con dos
-- cambios de horario y al pasar un turno de cobertura a otra persona.
-- Se veía así: dos supervisores mandan a Pedro a cubrir dos sitios en el mismo instante; uno entra y el otro, en vez de
-- "Esa persona ya tiene un turno a esa hora", ve un error técnico (diagnosticos/interbloqueo-dos-envios-mismo-guarda.md).
--
-- CORRECCIÓN. Un candado por PERSONA, tomado en la tabla antes de guardar cualquier fila que pueda chocar: así vale para
-- todas las puertas (public.site_cover_open, private.shift_cover_do, private.cover_keep, el panel y cualquier escritura
-- futura) y no hay que acordarse de pedirlo en cada función. Con él las escrituras de una misma persona pasan de una en
-- una: la segunda espera a que la primera confirme, y entonces la restricción la rechaza limpio (exclusion_violation),
-- que es lo que ya atrapan las funciones para decir "Esa persona ya tiene un turno a esa hora".
-- No es un reintento ni una espera con tiempo: no cambia qué se acepta ni qué se rechaza, solo el orden.
--
-- Cuándo se toma: al dar de alta un turno vivo, y al cambiar de persona, de horario o reactivar uno cancelado. Cancelar o
-- cambiar otra cosa no puede chocar con nadie y no lo toma (los relojes que cancelan turnos no esperan por esto).
-- Orden con los demás candados: en las rutas de hoy es el último que se toma (después del candado del sitio) y ninguna
-- pide el candado de OTRO sitio después de escribir el turno, así que no cierra un ciclo con ellos. Quien escriba una
-- función nueva que guarde un turno y después tome otro candado debe mirar este orden.
-- Límite conocido: una sola orden que guarda turnos de varias personas (el panel al crear varios turnos de una vez) toma
-- los candados en el orden de sus filas; dos órdenes así, a la vez y con las mismas personas en orden contrario, todavía
-- pueden cruzarse. No hay cómo ordenarlas desde un disparador por fila.
create or replace function private.trg_shift_person_lock() returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.guard_id is not null and not coalesce(new.cancelled, false)
     and (tg_op = 'INSERT'
          or new.guard_id is distinct from old.guard_id
          or new.starts_at is distinct from old.starts_at
          or new.ends_at is distinct from old.ends_at
          or coalesce(old.cancelled, false)) then
    perform pg_advisory_xact_lock(hashtextextended('shift-person:' || new.guard_id::text, 0));
  end if;
  return new;
end $$;
revoke all on function private.trg_shift_person_lock() from public, anon, authenticated;

drop trigger if exists trg_shifts_person_lock on public.shifts;
create trigger trg_shifts_person_lock before insert or update of guard_id, starts_at, ends_at, cancelled on public.shifts
  for each row execute function private.trg_shift_person_lock();
