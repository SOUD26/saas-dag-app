# Diseño: los relojes comparten conexión

## Causa raíz
**Qué pasa.** La base se congela con pocas personas usándola. El 27 dic, desde las 12:07 AM, los teléfonos pasaron 39 minutos sin poder reportar. El panel de Supabase mostró la memoria agotada desde una hora antes.

**Por qué.** Nace en cómo se programan las tareas (`cron.job`). Hay 17 relojes de cada minuto o menos y cada uno abre su propia conexión, la usa unos milisegundos y la tira: 24 por minuto, sin nadie usando el sistema. Una conexión nueva cuesta memoria y tiene que volver a aprender todo antes de trabajar. Con la base lenta cada una dura más y quedan todas vivas a la vez, justo cuando falta memoria.

| Medido en base local | Hoy | Con este cambio |
|---|---|---|
| Conexiones por minuto | 24 | 8 |
| Memoria con todas vivas a la vez | 70 MB | 26 MB |
| Procesador por minuto | 143 ms | 78 ms |

**Qué más sale de lo mismo.** Relojes que "no arrancan", avisos tarde, guardados que fallan. **Lo que este diseño NO arregla:** las conexiones de la app y las recargas completas (otro PR), y que la máquina sea pequeña. No se promete que la base no se vuelva a atascar.

## Función dueña de la regla
- ¿Qué revisión va en qué reloj, y a cuál le toca primero?: `private.clock_lap`

## Cómo decide
Dos relojes en vez de catorce. `private.clock_steps` tiene un renglón por revisión: su nombre, en qué reloj va, cuándo empezó y cuándo terminó bien por última vez.

| Reloj | Cada cuánto | Revisiones |
|---|---|---|
| `reloj-urgente` | 20 s | `private.panic_help_tick`, `private.panic_finish_tick`, `private.alert_number_tick`, `private.monitor_gap_tick` |
| `reloj-minuto` | 50 s | `private.alert_ladder_tick`, `private.push_tick`, `private.cover_arrival_tick`, `private.presence_tick`, `private.relief_tick`, `private.start_tick`, `private.shift_rules_tick`, `private.supervisor_idle_tick`, `private.photo_tick`, `private.patrol_tick` |

En cada vuelta, `private.clock_lap`:
1. Empieza por la revisión que lleva más tiempo sin empezar. Así una que se traba pasa a ser la última en la vuelta siguiente y no le quita el turno a las demás.
2. Si esa misma revisión ya está corriendo en otra conexión, la salta sin contarla como empezada. Hoy ninguna corre dos veces a la vez, y así sigue.
3. Corre cada una por separado y guarda antes de seguir: lo que hizo una no se pierde si falla otra.
4. Si una espera más de 5 s por algo ocupado, esa espera se corta, como si hubiera fallado, y se intenta en la vuelta siguiente.
5. Pasados 40 s no empieza otra. Las que faltaron van primero en la vuelta siguiente.
6. Si a la vuelta se le acaba el plazo de la base, no empieza otra: ya correría sin plazo.
7. Si alguna falló, la vuelta termina en error con el nombre de cada una y su motivo. Lo hecho ya quedó guardado.

`panic-admin` se queda sola en su reloj de hoy, cada 30 s y sin ningún cambio. Es la que hace sonar un pánico, lo repite y lo sube a administración: ninguna otra revisión, trabada o no, la puede atrasar. Cuesta 2 conexiones más por minuto que juntarla.

`cron-watch` y `beat-finish` también siguen con su propio reloj. El primero vigila a los demás. El segundo ya guarda latido por latido y puede ocupar 20 s. Los de cada 5 minutos o más tampoco cambian.

**El vigilante sigue sirviendo sin tocarlo.** Mira si un reloj falla o se para. Ahora el aviso dice `Falló la tarea automática "reloj-minuto": presence_tick: motivo`.

## Qué se borra
- Los catorce relojes sueltos de `cron.job`: `panic-help`, `panic-finish`, `alert-number`, `monitor-gap`, `alert-ladder`, `push-tick`, `cover-arrival`, `presence-tick`, `relief-tick`, `start-tick`, `shift-rules-tick`, `supervisor-idle`, `photo-tick` y `patrol-tick`. Sus funciones quedan iguales.

## Qué más cambia
- `private.clock_steps`: tabla nueva, sin permisos para nadie de la app.
- `supabase/tests/tareas_escalonadas.sql`, `supabase/tests/una_regla_un_dueno.sql`, `supabase/tests/panico_en_dos_tiempos.sql` y `supabase/tests/demo_viva.sql`: buscaban los relojes por su nombre viejo. La regla que comprueban no cambia. La de "un solo dueño" suma que ninguna revisión de `private.clock_steps` tenga además reloj propio.
- `ci/anonimizar-reglas.tsv` (la tabla nueva no lleva datos de nadie), `docs/estabilidad.md` y `docs/alertas-y-panico.md`.
- Sin cambios en la app, sin APK y sin función de servidor. Ningún mensaje nuevo para ningún rol; el texto del aviso de relojes caídos, que solo ve el súper administrador, trae el nombre de la revisión.

## Al publicar, con gente adentro
Una sola migración, porque no cambia el texto de ninguna función: lo que ya empezó termina igual. Quita los relojes viejos y crea los nuevos en la misma operación, así que no hay un momento sin reloj; si no entra, siguen los de hoy.

Una revisión vieja que todavía esté corriendo puede coincidir con la primera vuelta nueva. Lo cubre el paso 2 de "Cómo decide": esa se salta y va primera en la vuelta siguiente.

## Lo que sigue igual
Qué revisa cada una, a quién le suena, quién responde y los minutos de cada regla.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Una vuelta de cada reloj corre todas sus revisiones y anota cuándo terminó cada una | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C2 | Beto pide auxilio y nadie atiende: a los 2 minutos le suena a Josselyn, en la vuelta siguiente de `panic-admin`, igual que hoy | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C3 | Una revisión falla: las demás corren igual, su trabajo queda guardado y la vuelta termina en error con el nombre de la que falló | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C4 | Una se traba hasta que se acaba el plazo: en esa vuelta o en la siguiente corren todas las demás, y se repite así en tres vueltas seguidas | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C5 | `reloj-urgente` y `reloj-minuto` están trabados a la vez y Beto pide auxilio: `panic-admin` lo sube igual de rápido que con los dos sanos | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C6 | Alguien tiene tomada una fila que una revisión necesita: a los 5 s se suelta y siguen las demás | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C7 | Matan la conexión a mitad de la vuelta: lo ya hecho queda, y la vuelta siguiente empieza por las que faltaron | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C8 | Las revisiones tardan y se pasan los 40 s: no empieza otra, y las que faltaron van primero en la vuelta siguiente | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C9 | El vigilante avisa cuando la vuelta falla dos veces, con el nombre de la revisión, y se da por recuperado cuando una vuelta sale bien | `supabase/tests/historial_relojes_y_vigilante.sql` |
| C10 | Uno de los relojes nuevos deja de arrancar: el vigilante lo dice a los 2 minutos | `supabase/tests/historial_relojes_y_vigilante.sql` |
| C11 | Cada revisión está una sola vez: en `private.clock_steps` o con reloj propio, nunca en los dos ni en ninguno. Una revisión nueva sin reloj sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C12 | Ninguna revisión de las que hoy corren cada minuto o menos pasa a correr más espaciada | `supabase/tests/tareas_escalonadas.sql` |
| C13 | Una revisión vieja sigue corriendo al publicar: la vuelta nueva la salta, corre las demás y la toma primera en la siguiente | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C14 | Nadie de la app puede leer la tabla ni llamar la vuelta | `supabase/tests/una_regla_un_dueno.sql` |

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- Que un pánico suene, se repita y suba a administración no cambia en nada: mismo reloj, cada 30 s. Volver a sonar cuando la ayuda no llega, y "Sin monitoreo": hasta 20 s de margen en vez de 30. Las demás, 50 s en vez de 51 a 60. Los minutos de cada regla no se tocan.
- 5 s de espera por revisión y 40 s para empezar la última de una vuelta.
- Límite que queda: una revisión de `reloj-minuto` que se trabe sin esperar a nadie (una cuenta larga) retrasa a las otras nueve hasta el plazo de la base. Hoy solo se retrasaba ella. En `reloj-urgente` pasa igual entre sus cuatro, y ninguna de ellas es la que hace sonar ni sube un pánico.
