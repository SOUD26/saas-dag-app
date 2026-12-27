# Diseño: los relojes comparten conexión

## Causa raíz
**Qué pasa.** La base se congela con pocas personas usándola. El 27 dic, desde las 12:07 AM, los teléfonos pasaron 39 minutos sin poder reportar. El panel de Supabase mostró la memoria agotada desde una hora antes.

**Por qué.** Nace en cómo se programan las tareas (`cron.job`). Hay 17 relojes de cada minuto o menos y cada uno abre su propia conexión, la usa unos milisegundos y la tira: 24 por minuto, sin nadie usando el sistema. Una conexión nueva cuesta memoria y tiene que volver a aprender todo antes de trabajar. Con la base lenta cada una dura más y quedan todas vivas a la vez, justo cuando falta memoria.

| Medido en base local | Hoy | Con este cambio |
|---|---|---|
| Conexiones por minuto | 24 | 11 |
| Memoria con todas vivas a la vez | 70 MB | 33 MB |
| Procesador por minuto | 143 ms | 90 ms |

**Qué más sale de lo mismo.** Relojes que "no arrancan", avisos tarde, guardados que fallan. **Lo que este diseño NO arregla:** las conexiones de la app y las recargas completas (otro PR), y que la máquina sea pequeña. No se promete que la base no se vuelva a atascar.

## Función dueña de la regla
- ¿Qué revisión va en qué reloj, y a cuál le toca primero?: `private.clock_lap`
- ¿Cómo queda anotada una tarea que falla, y cada cuánto se repite la anotación?: `private.cron_note`

## Cómo decide
Dos relojes en vez de doce. `private.clock_steps` tiene un renglón por revisión: su nombre, en qué reloj va, cuándo empezó y cuándo terminó bien por última vez.

| Reloj | Cada cuánto | Revisiones |
|---|---|---|
| `reloj-urgente` | 20 s | `private.panic_finish_tick`, `private.alert_number_tick`, `private.monitor_gap_tick` |
| `reloj-minuto` | 50 s | `private.push_tick`, `private.cover_arrival_tick`, `private.presence_tick`, `private.relief_tick`, `private.start_tick`, `private.shift_rules_tick`, `private.supervisor_idle_tick`, `private.photo_tick`, `private.patrol_tick` |

En cada vuelta, `private.clock_lap`:
1. Empieza por la revisión que lleva más tiempo sin empezar. Así una que se traba pasa a ser la última en la vuelta siguiente y no le quita el turno a las demás.
2. Si esa misma revisión ya está corriendo en otra conexión, la salta sin contarla como empezada. Lo mira en `pg_stat_activity`: otra conexión, que no esté en reposo, cuya orden empiece por `select private.` y el nombre de la revisión, que es justo la orden de los relojes de hoy. No hace falta que la vieja tome ningún candado.
3. Corre cada una por separado y guarda antes de seguir: lo que hizo una no se pierde si falla otra. Lo que la base deja para el momento de guardar (hoy, el número de la alerta) se ejecuta antes de cerrar esa revisión, con `set constraints all immediate`: si falla ahí, falla esa revisión y siguen las demás.
4. Cada espera por algo ocupado se corta a los 5 s. Son 5 s por espera, no por revisión: una que atrapa el corte y sigue con el guarda siguiente, o que lo intenta tres veces, puede esperar varias veces. Si no lo atrapa, cuenta como falla y se intenta en la vuelta siguiente.
5. Pasados 40 s no empieza otra. Las que faltaron van primero en la vuelta siguiente.
6. Si a la vuelta se le acaba el plazo de la base, no empieza otra: ya correría sin plazo.
7. Cada una que falló queda anotada con su propio nombre, por `private.cron_note`. Al final la vuelta termina en error con el nombre de todas y su motivo. Lo hecho ya quedó guardado.

**Tres se quedan solas en su reloj de hoy, sin ningún cambio**, para que ninguna otra revisión, trabada o no, las pueda atrasar:
- `panic-admin`: hace sonar un pánico, lo repite y lo sube a administración.
- `panic-help`: si la ayuda no llegó, vuelve a encender la sirena y avisa a administración. `panic-admin` no la reemplaza, porque no mira un pánico que dice "atendido".
- `alert-ladder`: sube y repite todas las alertas. El contrato le da un minuto de atraso como mucho.

`panic-finish` sí comparte: es el respaldo de un disparo que sale solo al pedir auxilio, y si ese disparo falla, a la cadena la cubre `panic-admin`.

`cron-watch` y `beat-finish` también siguen con su propio reloj. El primero vigila a los demás. El segundo ya guarda latido por latido y puede ocupar 20 s. Los de cada 5 minutos o más tampoco cambian.

**El vigilante.** Sigue mirando si un reloj falla o se para, y por eso la vuelta termina en error. Pero anota una falla por hora y por nombre de reloj: con nueve en uno, la segunda que fallara en esa hora no se anotaría. Por eso la anotación (el texto y la regla de una por hora y por nombre) sale de `private.cron_watch` a `private.cron_note`, y la usan los dos: el vigilante con el nombre del reloj y la vuelta con el de cada revisión. Se lee `Falló la tarea automática "presence_tick": motivo`.

## Límite que queda
Una revisión que se trabe sin esperar a nadie (una cuenta larga) ocupa la vuelta hasta el plazo de la base: 2 minutos en la real (leído el 27 dic: `statement_timeout` de 120 s, y las tareas corren sin otro propio).
- Se repite en cada vuelta mientras no se arregle la causa.
- Mientras dure, las otras ocho de `reloj-minuto` corren cada 2 minutos y no cada 50 s, y las otras dos de `reloj-urgente` cada 2 minutos y no cada 20 s. Un aviso que nace de ellas puede salir hasta 2 minutos tarde. Hoy solo se atrasa la trabada.
- No alcanza a `panic-admin`, `panic-help` ni `alert-ladder`.
- Las demás corren en esa vuelta o en la siguiente, y la trabada queda anotada con su nombre.

No se acorta el plazo con una orden delante de la vuelta: así la base ya no la deja guardar paso a paso.

## Qué se borra
- Los doce relojes sueltos de `cron.job`: `panic-finish`, `alert-number`, `monitor-gap`, `push-tick`, `cover-arrival`, `presence-tick`, `relief-tick`, `start-tick`, `shift-rules-tick`, `supervisor-idle`, `photo-tick` y `patrol-tick`. Sus revisiones quedan iguales.
- Las líneas de `private.cron_watch` que arman y guardan la anotación de una falla: pasan a `private.cron_note`.

## Qué más cambia
- `private.clock_steps`: tabla nueva, sin permisos para nadie de la app. `private.clock_lap` y `private.cron_note`, tampoco.
- `private.cron_watch`: anota por medio de `private.cron_note`. Qué es un problema y cuándo avisa afuera no cambia.
- Guardianes que sacan de `cron.job` qué corre cada reloj, y que ahora leen además `private.clock_steps`: `supabase/tests/dos_conexiones/comun/orden_de_candados.py` (acepta un solo `execute`, el de `private.clock_lap`, y revisa como reloj a cada función de la tabla), `supabase/tests/dos_conexiones/sos_nunca_espera.sh` (toma la lista del anterior) y `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh`.
- `supabase/tests/tareas_escalonadas.sql`, `supabase/tests/una_regla_un_dueno.sql`, `supabase/tests/panico_en_dos_tiempos.sql` y `supabase/tests/demo_viva.sql`: buscaban los relojes en `cron.job` por su nombre viejo o los corrían desde ahí. La regla que comprueban no cambia. La de "un solo dueño" suma que ninguna revisión de `private.clock_steps` tenga además reloj propio.
- `ci/anonimizar-reglas.tsv` (la tabla nueva no lleva datos de nadie), `docs/estabilidad.md` y `docs/alertas-y-panico.md`.
- Sin cambios en la app, sin APK y sin función de servidor. Ningún mensaje nuevo para ningún rol; el texto del aviso de relojes caídos, que solo ve el súper administrador, trae el nombre de la revisión.

## Al publicar, con gente adentro
Una sola migración. Ninguna revisión cambia de texto; `private.cron_watch` sí, y su corrida en marcha termina con el de antes. Quita los relojes viejos y crea los nuevos en la misma operación, así que no hay un momento sin reloj; si no entra, siguen los de hoy.

Lo que pasa con una revisión que estaba corriendo en ese momento depende de cómo arranca las tareas la base, y sirve en los dos modos. La real usa conexiones normales (leído el 27 dic: `cron.use_background_workers` apagado):
- **Con procesos propios:** quitar el reloj la corta en el acto y lo suyo se deshace entero. La primera vuelta nueva la corre de nuevo, porque ninguna ha empezado todavía.
- **Con conexiones normales:** sigue hasta terminar. Si coincide con la primera vuelta nueva, el paso 2 la salta y va primera en la siguiente.

## Lo que sigue igual
Qué revisa cada una, a quién le suena, quién responde y los minutos de cada regla.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Una vuelta de cada reloj corre todas sus revisiones y anota cuándo terminó cada una | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C2 | Beto pide auxilio y nadie atiende: a los 2 minutos le suena a Josselyn, en la vuelta siguiente de `panic-admin`, igual que hoy | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C3 | Una revisión falla: las demás corren igual, su trabajo queda guardado y la vuelta termina en error con el nombre de la que falló. Vale también si el error sale al guardar (el número de la alerta) | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C4 | Una se traba hasta que se acaba el plazo: en esa vuelta o en la siguiente corren todas las demás, y se repite así en tres vueltas seguidas | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C5 | `reloj-urgente` y `reloj-minuto` están trabados a la vez: un pánico sin atender, uno con la ayuda que no llegó y una alerta naranja suben igual de rápido que con los dos sanos | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C6 | Alguien tiene tomada una fila que una revisión necesita: esa espera se corta a los 5 s y siguen las demás. Si la revisión espera por tres filas, son hasta 15 s, y siguen igual | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C7 | Matan la conexión a mitad de la vuelta: lo ya hecho queda, y la vuelta siguiente empieza por las que faltaron | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C8 | Las revisiones tardan y se pasan los 40 s: no empieza otra, y las que faltaron van primero en la vuelta siguiente | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C9 | El vigilante avisa cuando la vuelta falla dos veces, con el nombre del reloj y de la revisión, y se da por recuperado cuando una vuelta sale bien | `supabase/tests/historial_relojes_y_vigilante.sql` |
| C10 | Uno de los relojes nuevos deja de arrancar: el vigilante lo dice a los 2 minutos | `supabase/tests/historial_relojes_y_vigilante.sql` |
| C11 | Cada revisión está una sola vez: en `private.clock_steps` o con reloj propio, nunca en los dos ni en ninguno. Una revisión nueva sin reloj sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C12 | Ninguna revisión de las que hoy corren cada minuto o menos pasa a correr más espaciada | `supabase/tests/tareas_escalonadas.sql` |
| C13 | Al publicar hay una revisión vieja corriendo. Si sigue, la vuelta nueva la salta, corre las demás y la toma primera en la siguiente. Si la cortan, no queda nada a medias y la primera vuelta la corre entera | `supabase/tests/dos_conexiones/relojes_que_comparten_conexion.sh` |
| C14 | Dos revisiones distintas de `reloj-minuto` fallan en la misma hora: quedan anotadas las dos, cada una con su nombre y una sola vez en esa hora | `supabase/tests/historial_relojes_y_vigilante.sql` |
| C15 | El SOS se sigue probando contra las mismas revisiones de hoy: la lista de relojes es la misma antes y después del cambio, y ninguna desaparece | `supabase/tests/dos_conexiones/sos_nunca_espera.sh` |
| C16 | El orden de los candados se sigue revisando en cada función de `private.clock_steps`, y otro `execute` que no sea el de la vuelta sale en rojo | `supabase/tests/dos_conexiones/orden_de_candados.sh` |
| C17 | Una migración que borra una función nombrada en `private.clock_steps` sale en rojo | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C18 | Nadie de la app puede leer la tabla ni llamar la vuelta ni la anotación | `supabase/tests/una_regla_un_dueno.sql` |

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- Que un pánico suene, se repita y suba, que vuelva a sonar si la ayuda no llega y que una alerta suba no cambian en nada: mismos relojes. "Sin monitoreo": hasta 20 s de margen en vez de 30. Las demás de `reloj-minuto`, 50 s en vez de 51 a 60. Los minutos de cada regla no se tocan.
- 5 s por cada espera y 40 s para empezar la última de una vuelta.
- El límite de arriba: hasta 2 minutos de atraso para las que comparten reloj con una trabada.
