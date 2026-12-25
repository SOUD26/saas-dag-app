# Diseño: el turno que sigue después de medianoche no desaparece

## Causa raíz
El panel del administrador decide si un turno es "de hoy" por la hora en que **empezó**. A las 00:00 de Guatemala, un turno de 18:00 a 06:00 deja de ser "de hoy" con el guarda todavía trabajando y pasa a "Historial". Lo encontró el simulacro del PR 226 al correr justo después de medianoche (paso 6).

Nace en la pantalla (`lib/screens/admin/`). La base no se equivoca: `private.shift_state` y las funciones del supervisor, de monitoreo y del guarda ya miran si el turno está en curso, no qué día empezó.

La misma pregunta está escrita cuatro veces en el panel (la consulta del panel, la lista, "Historial" y la bitácora del guarda) y de ella salen otras dos fallas:
- "Sitios donde ningún guarda verificó hoy" y "Guardas verificados hoy" cuentan desde las 00:00. Quien se verificó a las 18:00 y sigue en turno deja de contar a medianoche, y todos los sitios con guarda de noche amanecen señalados.
- El turno que cruza la medianoche se ve como "18:00–06:00" bajo el día en que empezó, sin decir en qué día termina.

Revisado y sin esta falla: supervisor (`supervisor_overview`, tablero del sitio), monitoreo, app del guarda (`guard_context`), pedir foto (`photo_request_form`), contactos de la alerta y pantallas del cliente. Leen turnos en curso o ventanas de horas. Rondas, visitas y justificaciones se buscan por el día en que pasaron, y así debe ser.

## Función dueña de la regla
- ¿Este turno es de hoy en adelante o ya es de días pasados?: `lib/screens/admin/shift_day.dart`

## Cómo decide
**Un turno es de hoy en adelante si termina después de las 00:00 de hoy.** Si terminó a esa hora o antes, es de días pasados. No importa cuándo empezó.

La dueña es una sola clase, `ShiftDay`, con el inicio del día y tres usos de la misma comparación, uno al lado del otro: la pregunta sobre un turno ya cargado, el filtro de la consulta de hoy en adelante y el de días pasados. Nadie más compara la hora de un turno con el día.

- **"Hoy y próximos"** lleva los de hoy en adelante que no están cancelados. Lo que terminó hoy se queda hasta medianoche, como ahora: el turno que acabó a las 06:00 con falta se ve todo el día.
- **"Historial"** lleva los de días pasados y los cancelados. Sus 30 días cuentan desde que el turno terminó.
- **Bitácora del guarda:** los mismos turnos de siempre, sin repetir ni saltar ninguno.
- **Verificó hoy:** cuenta quien se verificó hoy, y también quien ya llegó a un turno de hoy en adelante que sigue abierto. La llegada la dice la base (`arrived_at` de `shift_log`); la pantalla no la calcula.

Si el turno terminó y el guarda sigue ahí porque su relevo no llegó, eso no lo dice esta lista: lo dicen `private.post_guards` en la ficha del sitio y la alerta "El relevo no llegó". Un turno termina a su hora también para `private.shift_state`.

## Qué se borra
- `shiftIsUpcoming` de `lib/screens/admin/admin_shifts.dart`: la reemplaza la dueña.
- Las comparaciones de `starts_at` con el inicio del día en `lib/screens/admin/admin_data.dart` (consulta del panel y `loadShiftLog`) y en `lib/screens/admin/admin_shifts.dart` (historial y bitácora del guarda).

## Qué más cambia
- `lib/screens/admin/admin_data.dart`: `verifiedTodayGuards` y `sitesWithoutCheckToday` suman a quien ya llegó a un turno que sigue.
- `lib/screens/admin/admin_shifts.dart`: en "Hoy y próximos", los que empezaron un día anterior van primero, bajo **"Empezaron antes de hoy"**, y su renglón dice los dos días: "jue 24/12 18:00 → vie 25/12 06:00".
- `lib/screens/admin/admin_home.dart` y `lib/screens/admin/sites_view.dart`: los textos pasan a "Guardas verificados en turnos de hoy" y "Sitios donde ningún guarda verificó en turnos de hoy", para que digan lo que cuentan.
- No hay migración, función de servidor ni permiso nuevo. No cambia ninguna alerta.

Un turno dura 24 horas como máximo (restricción `shifts_check1`). Una estadía de 7 días se carga como siete turnos seguidos, así que lo que hoy desaparece cada medianoche es el turno del día.

## Casos
Hoy es viernes 25. Todas las horas son de Guatemala.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Jueves 18:00 a viernes 06:00, visto el viernes 00:01: está en "Hoy y próximos" y no en "Historial" | `test/shift_day_test.dart` |
| C2 | El mismo, visto el viernes 15:00: sigue en "Hoy y próximos", ya terminado, hasta medianoche | `test/shift_day_test.dart` |
| C3 | El mismo, visto el sábado 00:01: está en "Historial" | `test/shift_day_test.dart` |
| C4 | Siete turnos de mediodía a mediodía, de miércoles a miércoles, vistos el viernes 00:01: el que empezó el jueves y los que faltan están en "Hoy y próximos"; el que terminó el jueves, en "Historial" | `test/shift_day_test.dart` |
| C5 | Turno que termina justo ahora, a las 14:00: sigue en "Hoy y próximos" | `test/shift_day_test.dart` |
| C6 | Turno que terminó exactamente a las 00:00 de hoy: "Historial", una sola vez | `test/shift_day_test.dart` |
| C7 | Turno que empieza a las 00:00 de hoy, uno de esta tarde y uno del domingo: "Hoy y próximos" | `test/shift_day_test.dart` |
| C8 | Cancelado de anoche que terminaba hoy, de hoy o del futuro: "Historial", nunca "Hoy y próximos" | `test/shift_day_test.dart` |
| C9 | Guarda que sigue pasada su hora, turno 18:00 a 06:00, visto a las 08:00: su turno sigue en "Hoy y próximos" y se puede abrir | `test/shift_day_test.dart` |
| C10 | Guarda que sigue pasada su hora y pasa la medianoche (turno 14:00 a 22:00, visto a las 00:10): el turno está en "Historial" y se abre igual. Que sigue ahí lo dicen la ficha del sitio y su alerta | `test/shift_day_test.dart` |
| C11 | Cada turno de los casos anteriores sale en una sola de las dos consultas, y la consulta y la lista dicen lo mismo | `test/shift_day_test.dart` |
| C12 | La pantalla "Turnos" con C1: título "Empezaron antes de hoy" y los dos días en el renglón, sin cortarse a 360 y 1280 px | `test/shift_day_screen_test.dart` |
| C13 | Beto se verificó el jueves a las 18:00 y sigue en turno, visto a las 00:01: su sitio no sale entre los que nadie verificó y Beto cuenta como verificado | `test/shift_day_test.dart` |
| C14 | El turno de noche sigue y nadie llegó: el sitio sí sale entre los que nadie verificó | `test/shift_day_test.dart` |
| C15 | Beto llegó a un turno que ya terminó ayer y hoy nadie ha verificado: el sitio sí sale | `test/shift_day_test.dart` |
| C16 | El simulacro corre a cualquier hora, también entre las 00:00 y las 00:20: el paso 6 ve la tardanza | `e2e/simulacro.js` |

## Límite que se acepta
Con la app abierta al cruzar la medianoche, lo ya cargado se reparte de nuevo en la siguiente recarga del panel. Mientras tanto un turno puede verse donde estaba; no se pierde ninguno.
