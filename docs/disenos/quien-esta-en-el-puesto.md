# Diseño: quién está en el puesto (etapa 1 de 2)

PR 224. Contrato de turnos, reglas P1 (la mitad "una persona, un puesto"), P5 y P8, y lo que ya dicen R17 y R19. Una sola función contesta **quién está en un puesto**, y "¿está vacío?" es esa misma respuesta sin nadie.

No entra aquí, va en la etapa 2 con su propio diseño: a quién le toca el puesto, quién puede recibirlo, el turno "Cobertura" y los registros que entran tarde. Esta etapa no cambia quién puede hacer algo.

Personas de los ejemplos: Ana cuida Garita de 12:00 a 14:00 y Beto de 14:00 a 16:00; Eva, Portón de 12:00 a 14:00. Juan es un guarda sin turno, al que mandan a cubrir. Sahir es el supervisor. La Administración manda y cierra.

## Causa raíz

Nace en la base (SQL). **Quién está en un puesto nunca se guardó: cada función lo deduce de nuevo.** Los hechos están en tres lugares (las actas de recibir y entregar en `post_handovers`, los cierres del sistema en `post_holder_ends`, las llegadas y salidas de quien cubre en `shift_events`) y cada una mira los que conoce, con su propia idea de cuándo alguien ya se fue:

- `private.post_occupants`: la última acta de cada guarda. No sabe de quien cubre ni de quien se fue.
- `private.post_holders`: lo mismo, por sitio, y esconde al vencido.
- `private.post_guards`: junta a quien recibió con quien cubre, y mira el teléfono. Es la más completa, y la usa la alarma.
- `private.post_empty`: vuelve a buscar por su cuenta quién fue el último y por qué salió.

De esa misma causa salen estas fallas. Los casos C201 a C234 se corrieron con las funciones de hoy (la rama publicada más los PR 225 y 226): **se cumplen 14 de 34**.

1. La alarma dice "Puesto sin guarda" y a la misma hora la tarjeta de Sitios dice que Ana está ahí (C206, C207, C209, C211).
2. Ana se fue con el teléfono apagado y Sahir llega a cubrir: la alarma lo cuenta, la tarjeta sigue diciendo Ana, y las rondas les tocan a los dos (C207, C208).
3. Quien está cubriendo no sale en la tarjeta ni en el tablero (C213, C224, C228 a C231).
4. Juan llegó a cubrir, recibió, entregó y se fue: las rondas todavía le tocan (C217).
5. Eva llega a cubrir Garita sin haber entregado Portón: aparece en los dos y Portón no suena (C223).
6. Un reporte guardado en el teléfono de quien ya se fue apaga una roja verdadera, porque se mira la hora en que **entró** y no la hora en que se **hizo** (C219, C220).
7. Al guarda enviado que ya llegó no le vibra el SOS de su compañero, y a quien salió del sitio sí (C211, C212, C223, C229).

Las vueltas de revisión de los PR 218 y 221 y las primeras de este salieron de lo mismo: se corregía una función y las otras seguían contestando distinto.

## Función dueña de la regla

| Regla | Lo único que la decide |
|---|---|
| **Quién está en un puesto a esta hora, y si no está, desde cuándo y por qué** | `private.post_guards` |
| ¿Está vacío? Ninguna fila de esa respuesta cuenta. No hay otra cuenta | `private.post_guards` |
| Entrar a un puesto (recibir, o llegar a cubrir) | `private.post_enter` |
| Salir de un puesto, con su hora y su motivo | `private.post_leave` |
| Una persona, un solo puesto a la vez | el índice único `post_stays_one_place` |
| Qué puestos toma quien se mueve, y en qué orden | `private.post_move_lock`, que llama a `private.posts_lock` (PR 225) |

## Cómo decide

**Un dato nuevo: la estancia** (`public.post_stays`). Una fila por cada vez que alguien está en un puesto: puesto, persona, desde cuándo, con qué acta recibió, qué cobertura lo trajo, hasta cuándo y por qué terminó (entregó, pasó a otro puesto, lo relevaron, cuenta desactivada, abandonado, lo cerró la administración, tocó "Me voy", o lo relevaron cubriendo). Nunca se borra.

**La escriben los hechos, no las pantallas.** Las actas, los cierres y las llegadas siguen donde están y como están. Cuando se guarda uno, un disparador (`private.post_stay_write`) llama a la puerta. Por eso "Recibir", "Entregar", "Llegué", "Me voy" y los relojes no aprenden nada nuevo y ninguno puede olvidarse de anotar.

**Las dos puertas.**
- Entrar cierra solo el puesto donde esa persona estaba ("pasó a otro puesto"). Entrar al mismo puesto otra vez (llegó a cubrir y después recibió) es la misma estancia.
- Algo que pasó **antes** de lo último que se sabe de esa persona no la mueve: queda escrito y ya terminado.
- Salir termina la estancia una sola vez. Lo que llegue después no la revive.

**Tener y estar.** "Tener el puesto" es una estancia abierta: Ana sigue respondiendo por Garita hasta que entregue, la releven o la administración la cierre (P5), aunque se haya ido. "Estar" es que además cuente ahora. El teléfono de Ana, quitarle el sitio y su SOS miran si lo **tiene**. La alarma, la tarjeta, las rondas y las fotos miran si **está**.

**Cuándo cuenta.** Los tiempos son los de hoy y se leen de donde están hoy (`private.presence_rule`, configurables por sitio):

| Situación | Cuenta | Deja de contar |
|---|---|---|
| Llegó a cubrir y no ha recibido (R17) | Desde que llega | 5 min fuera del sitio, 30 min callado, cuenta desactivada, o terminó la hora que cubría y no reporta |
| Recibió y está en su turno | Aunque el teléfono calle: no se sabe si se fue, y para eso está "Sin señales" | Solo si reporta fuera del sitio el tiempo rojo (10 min), confirmado por un segundo reporte |
| Recibió y su turno ya terminó (R19) | Mientras siga reportando dentro | 5 min después de su último reporte, o de salir |

**La hora del reporte es la hora en que se hizo** (`guard_presence.happened_at`), no la hora en que entró (`last_beat_at`). Un reporte atrasado solo prueba dónde estaba la persona a esa hora. Sale de la misma respuesta, así que vale igual con GPS y sin GPS.

**Candados.** Quien se mueve toca dos estancias: la suya en el puesto que deja y la de quien releva. En el prototipo, dos guardas que se cambiaban de puesto a la vez daban "deadlock detected" en 13 de 25 vueltas. Con la regla "nadie toca una estancia sin tener su puesto", tomando de una vez el puesto al que va y el puesto donde está, en el orden del PR 225: 0 errores en 160 vueltas.

## Qué se borra

- `private.post_occupants`: la reemplaza `private.post_guards`.
- `private.post_holders`: la reemplaza `private.post_guards`, o su lista por sitio `private.site_guards`.
- Dentro de `private.post_guards`: la deducción desde las tres fuentes.
- Dentro de `private.post_empty`: la búsqueda propia de quién fue el último y por qué salió.
- Dentro de `private.relief_check`, `private.duty_end` y `private.close_duty_on_deactivation`: la búsqueda propia de "su última acta".
- Dentro de `private.patrol_people`: la suma propia de quien recibió más quien cubre.

**Esperan a la etapa 2, porque otras funciones vivas todavía las usan:** `post_cover`, `post_held_since`, `cover_gap_text`, `guard_covering`, `cover_relieved_by`, `is_relief_for`, `cover_excess` y el turno "Cobertura". Ese turno se va solo junto con lo que protege hoy: el sitio del SOS de quien va en camino, no mandar a la misma persona a dos sitios, no dejar solo su puesto a quien lo cuida, y que un puesto con alguien enviado pida guarda. `post_cover` y `post_held_since` quedan en esta etapa como lectoras de una línea: ya no deciden nada.

## Qué más cambia

**Se crea**
- Tabla `public.post_stays` (y sus índices), con RLS encendido y sin ningún permiso: nadie de la app la lee ni la escribe.
- `private.post_enter`, `private.post_leave`, `private.post_move_lock`, `private.post_stay_write` y `private.site_guards` (la respuesta de la dueña, puesto por puesto, para un sitio).
- Disparadores que llaman a `private.post_stay_write`: al guardar en `post_handovers`, `post_holder_ends` y `shift_events` (solo llegada y fin de cobertura), y al cambiar el puesto en `shifts` o en `guard_sites`, porque quien cubre sigue al puesto del turno que cubre, como hoy.
- `private.post_stay_replay`: la usa la migración para pasar lo que ya existe por la misma puerta, hecho por hecho y a su hora. Se borra al final de la misma migración.

- `ci/anonimizar-reglas.tsv`: las dos columnas de texto de `post_stays` (motivo y nota), para que la copia de datos reales a staging no se detenga.

**Pasa a preguntarle a la dueña**

| Función | Qué cambia |
|---|---|
| `private.post_empty` | Por qué y desde cuándo está vacío sale de la dueña o de la última estancia terminada. Mismas columnas y mismas llaves de alerta, para no abrir otra roja del mismo hecho |
| `private.post_cover`, `private.post_held_since` | Quedan en una línea |
| `private.guard_post_held`, `private.guard_duty_now`, `private.guard_duty_posts` | Leen la estancia abierta ("lo tiene"). Mismas firmas |
| `private.photo_duty`, `private.photo_on_duty`, `private.patrol_people`, `private.patrol_alarm_missed`, `private.site_on_duty`, `public.post_occupancy` | Leen `private.site_guards` ("está") |
| `private.panic_peers` | Compañeros del puesto: quien está, más quien calló y no se sabe si se fue. Quien inició turno sin puesto sigue igual |
| `private.relief_check` | Quién tenía el puesto sale de la dueña |
| `private.post_no_shift`, `private.post_manned_since` | "¿Entró alguien alguna vez, o después de tal hora?" sale de las estancias; los reportes, por la hora en que se hicieron |
| `private.duty_end`, `private.close_duty_on_deactivation` | Qué estancia se cierra. El color y el título de la alerta no los toca: son del PR 226 |
| `private.handover_displace`, `public.rotate_post`, `private.trg_site_post_deactivate` | Preguntan a la dueña en vez de a las dos que se borran |
| `private.submit_handover_do` | Lo mismo, y al recibir llama a `private.post_move_lock` |
| `private.cover_arrive_lock` | Suma el sitio del puesto donde la persona está, aunque no lo esté cubriendo |

**No cambia ninguna función de "Llegué", "Me voy", mandar a cubrir, "No puedo llegar" ni los relojes de cobertura.**

**Quién puede leer la tabla nueva** (la lista de C245): la dueña, las dos puertas, el candado y el disparador; las que preguntan quién **tiene** el puesto (`guard_post_held`, `guard_duty_posts`, `post_held_since`, `duty_end`, `close_duty_on_deactivation`, `cover_arrive_lock`, y `panic_peers` para no repetir a quien ya tiene uno); y las que preguntan por la última salida o si alguna vez entró alguien (`post_empty`, `post_no_shift`, `post_manned_since`). Ninguna de ellas decide quién está.

**Siguen leyendo actas y cierres como historia, y está bien:** `guard_duty_lost`, `guard_duty_ended`, `case_admin_closed`, `duty_fault_case`, `shift_double` y `cover_was_first`. Contestan qué pasó, no quién está.

**Orden:** se programa encima de los PR 225, 237 y 226, partiendo de la versión que dejen de `cover_arrive_lock`, `submit_handover_do`, `rotate_post` y `duty_end`.

## Qué cambia para cada persona

| Quién | Hoy | Con esta etapa |
|---|---|---|
| Supervisor, monitoreo y administración, en la tarjeta de Sitios y el tablero | Dice "Ana" aunque la roja diga que no hay nadie. No nombra a quien cubre | Nombra a quien está, también a quien cubre. Si no hay nadie, 0. El teléfono de Ana sigue diciendo "En turno", porque todavía responde por el puesto |
| Los mismos | Un reporte atrasado apaga la roja | La roja sigue |
| Los mismos | Si Eva se va a cubrir otro puesto sin entregar el suyo, el suyo no suena | Suena a los 5 min: "Eva fue a cubrir otro puesto a las 14:10 y no entregó este" |
| Guarda enviado que ya llegó | No le vibra el SOS del compañero | Le vibra |
| Guarda que ya se fue (salió del sitio, o entregó) | Le vibra el SOS y le tocan rondas | No |
| Guarda que está, sin señal | Le vibra el SOS | Igual |
| Guarda enviado que ya llegó, rondas y fotos | Rondas sí, fotos no | Las dos |

Los demás mensajes, tiempos y destinatarios quedan como están.

## Límites que quedan

- **Sin turno cargado, a las 14 horas el sistema deja de recibir los reportes** de quien está, como hoy, y puede sonar una roja con la persona ahí (C233). Yerra hacia una alarma de más. Con el turno cargado no pasa. Se resuelve al poder cargar turnos de varios días, en su propio diseño.
- **En un sitio sin GPS**, si el teléfono de quien se fue sin entregar vuelve a reportar en vivo, cuenta, como hoy (C234): sin ubicación no hay cómo saber desde dónde reporta. Quien entregó o fue relevado no vuelve a contar nunca (C218).
- Un teléfono con el reloj atrasado más de 5 minutos puede dar una roja de más al terminar su turno.
- Quien recibe sigue relevando a quien estaba, como hoy. Quién puede recibir es de la etapa 2.

## Casos

Los casos C201 a C234 son **una sola tabla que leen dos programas**: un modelo pequeño de la regla escrita, y la prueba, que hace cada acción con la función real de la app, minuto a minuto, con el reloj adelantado. La prueba carga la tabla de este documento, así que si alguien cambia un caso aquí, cambia lo que se prueba. En cada hora comprueba cinco cosas: quién está, que "vacío" diga lo mismo, y que rondas, tarjeta y SOS nombren a los mismos. "Roja" es la alerta "Puesto sin guarda" abierta. Si no dice el puesto, es Garita.

Hoy, con el prototipo en una base local: el modelo cumple 34 de 34 y las funciones reales 34 de 34.

| Caso | Qué pasa | Hechos | Qué tiene que pasar | Prueba |
|---|---|---|---|---|
| C201 | Ana recibe y cuida su turno | 12:00 Ana recibe Garita | 12:01 Ana · 13:58 Ana | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C202 | Relevo normal | 12:00 Ana recibe Garita · 13:58 Ana entrega Garita · 14:00 Beto recibe Garita | 13:59 nadie · 14:01 Beto · 14:40 Beto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C203 | Beto recibe sin que Ana entregue | 12:00 Ana recibe Garita · 14:00 Beto recibe Garita | 13:59 Ana · 14:01 Beto · 14:40 Beto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C204 | Ana entrega y no llega nadie | 12:00 Ana recibe Garita · 14:00 Ana entrega Garita | 14:01 nadie · 14:07 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C205 | Ana se queda sin señal en pleno turno: no se sabe si se fue | 12:00 Ana recibe Garita · 13:00 Ana apaga el teléfono | 13:04 Ana · 13:50 Ana | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C206 | Ana se va callada y su turno termina | 12:00 Ana recibe Garita · 13:30 Ana apaga el teléfono | 13:59 Ana · 14:02 nadie · 14:08 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C207 | Ana se fue callada y llega Sahir, que nunca firma | 12:00 Ana recibe Garita · 13:30 Ana apaga el teléfono · 14:30 Sahir llega a cubrir Garita | 14:28 nadie, roja · 14:31 Sahir, sin roja · 15:20 Sahir, sin roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C208 | Lo mismo con Juan, que llegó y todavía no recibe; después recibe | 12:00 Ana recibe Garita · 13:30 Ana apaga el teléfono · 14:30 Juan llega a cubrir Garita · 14:50 Juan recibe Garita | 14:31 Juan, sin roja · 14:49 Juan · 14:51 Juan · 15:20 Juan, sin roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C209 | Puesto dado por abandonado, y llega Sahir | 12:00 Juan recibe Garita · 12:30 Juan apaga el teléfono · 27:30 Sahir llega a cubrir Garita | 23:50 Juan · 24:10 nadie · 27:31 Sahir · 27:50 Sahir | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C210 | Un solo reporte fuera no saca a Ana | 12:00 Ana recibe Garita · 13:00 Ana sale del sitio · 13:04 Ana vuelve al sitio | 13:03 Ana · 13:20 Ana, sin roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C211 | Ana sale en pleno turno y no vuelve | 12:00 Ana recibe Garita · 13:00 Ana sale del sitio | 13:07 Ana · 13:16 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C212 | Ana salió y volvió después de la roja | 12:00 Ana recibe Garita · 13:00 Ana sale del sitio · 13:20 Ana vuelve al sitio | 13:16 nadie, roja · 13:24 Ana · 13:40 Ana, sin roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C213 | Sahir cubre, sale y vuelve | 14:10 Sahir llega a cubrir Garita · 14:30 Sahir sale del sitio · 14:45 Sahir vuelve al sitio | 14:33 Sahir · 14:40 nadie · 14:50 Sahir | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C214 | A Sahir se le muere el teléfono cubriendo | 14:10 Sahir llega a cubrir Garita · 14:30 Sahir apaga el teléfono | 14:55 Sahir · 15:02 nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C215 | Sahir toca "Me voy" | 14:10 Sahir llega a cubrir Garita · 14:30 Sahir toca Me voy | 14:29 Sahir · 14:31 nadie · 14:37 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C216 | Beto recibe y Sahir queda libre; Beto entrega y Sahir no vuelve a contar | 14:10 Sahir llega a cubrir Garita · 14:30 Beto recibe Garita · 14:50 Beto entrega Garita | 14:31 Beto · 14:49 Beto · 14:51 nadie · 14:57 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C217 | Juan llegó, recibió y entregó: su llegada ya no cuenta | 14:10 Juan llega a cubrir Garita · 14:20 Juan recibe Garita · 14:40 Juan entrega Garita | 14:21 Juan · 14:41 nadie · 14:47 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C218 | Sin GPS. Ana ya fue relevada; entra tarde un reporte suyo | 12:00 Ana recibe Garita · 14:00 Beto recibe Garita · 14:02 Ana apaga el teléfono · 14:10 Beto entrega Garita · 14:25 entra un reporte de Ana de las 14:13 | 14:20 nadie, roja · 14:26 nadie, roja · 14:35 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C219 | Sin GPS. Ana se fue callada sin entregar; entra tarde un reporte suyo | 12:00 Ana recibe Garita · 13:45 Ana apaga el teléfono · 14:20 entra un reporte de Ana de las 13:50 | 14:15 nadie, roja · 14:21 nadie, roja · 14:24 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C220 | Con GPS, lo mismo: el reporte atrasado dice "adentro" | 12:00 Ana recibe Garita · 13:45 Ana apaga el teléfono · 14:20 entra un reporte de Ana de las 13:50 | 14:15 nadie, roja · 14:21 nadie, roja · 14:24 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C221 | Ana no se había ido: su teléfono vuelve y reporta en vivo | 12:00 Ana recibe Garita · 13:45 Ana apaga el teléfono · 14:20 Ana prende el teléfono | 14:15 nadie, roja · 14:24 Ana · 14:40 Ana | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C222 | Ana pasa a Portón | 12:00 Ana recibe Garita · 13:00 Ana recibe Portón | 13:01 nadie · 13:01 Portón Ana · 13:07 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C223 | Eva no entregó Portón y la mandan a cubrir Garita | 12:00 Eva recibe Portón · 14:10 Eva llega a cubrir Garita | 14:09 Portón Eva · 14:12 Eva · 14:12 Portón nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C224 | Sahir cubre Garita y pasa a cubrir Portón | 14:10 Sahir llega a cubrir Garita · 14:30 Sahir llega a cubrir Portón | 14:29 Sahir · 14:32 nadie · 14:32 Portón Sahir | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C225 | La administración le cierra el turno a Ana | 12:00 Ana recibe Garita · 13:00 la administración cierra a Ana | 12:59 Ana · 13:01 nadie · 13:10 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C226 | Desactivan la cuenta de Ana | 12:00 Ana recibe Garita · 13:00 desactivan a Ana | 13:01 nadie · 13:10 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C227 | Beto está en el sitio y no toca Recibir: no cuenta | 12:00 Ana recibe Garita · 13:58 Ana entrega Garita · 14:00 Beto vuelve al sitio | 14:10 nadie, roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C228 | Sahir llega y Ana sigue ahí en su turno: están los dos | 12:00 Ana recibe Garita · 13:20 Sahir llega a cubrir Garita · 13:30 Ana entrega Garita | 13:21 Ana y Sahir · 13:31 Sahir · 13:45 Sahir, sin roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C229 | Sahir cubre y se queda callado; Juan ya había llegado | 14:10 Sahir llega a cubrir Garita · 14:20 Juan llega a cubrir Garita · 14:22 Sahir apaga el teléfono | 14:21 Juan y Sahir · 15:10 Juan, sin roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C230 | Terminó la cobertura y Sahir sigue ahí reportando | 14:10 Sahir llega a cubrir Garita | 16:30 Sahir, sin roja | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C231 | Terminó la cobertura y Sahir ya no reporta | 14:10 Sahir llega a cubrir Garita · 15:55 Sahir apaga el teléfono | 16:08 Sahir · 16:20 nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C232 | Ana se queda después de su hora, reportando, y Beto no llega | 12:00 Ana recibe Garita | 14:30 Ana · 15:10 Ana | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C233 | Juan sin turno cargado, reportando siempre: a las 14 horas el sistema deja de recibir sus reportes, como hoy (límite) | 12:00 Juan recibe Garita | 24:30 Juan · 25:50 Juan · 26:20 nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C234 | Sin GPS. Ana se fue callada y su teléfono vuelve a reportar en vivo: sin ubicación no hay cómo saber desde dónde, y cuenta, como hoy (límite) | 12:00 Ana recibe Garita · 13:45 Ana apaga el teléfono · 14:20 Ana prende el teléfono | 14:15 nadie, roja · 14:24 Ana | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C240 | Dos se cambian de puesto a la vez | — | Ana está en Garita y Beto en Portón, y cada uno recibe el puesto del otro en el mismo instante, en un sitio y en dos: ningún error técnico, cada uno queda en un solo puesto. Sin el candado de moverse, chocan 13 de 25 | `supabase/tests/dos_conexiones/moverse_a_la_vez.sh` |
| C241 | Llegar y recibir cruzados | — | Ana llega a cubrir el puesto de Beto mientras Beto recibe el de Ana: ningún error y cada uno queda en uno solo | `supabase/tests/dos_conexiones/moverse_a_la_vez.sh` |
| C242 | Una persona en dos puertas | — | La misma persona: su "Llegué" en un puesto y su "Recibir" en otro entran a la vez: ningún error, una sola estancia abierta | `supabase/tests/dos_conexiones/moverse_a_la_vez.sh` |
| C243 | La etapa 1 sola | — | Publicada solo la etapa 1: "Recibir" con Sahir cubriendo funciona, su cobertura termina y queda libre; "Llegué", "Me voy", "No puedo llegar" y "Entregar" también | `supabase/tests/quien_va_en_camino.sql` |
| C244 | Nada roto por lo borrado | — | Ninguna función viva nombra algo que esta etapa borra. Se comprueba con una función falsa que lo nombra: la prueba tiene que caer | `supabase/tests/una_regla_un_dueno.sql` |
| C245 | Una sola respuesta | — | Solo las dos puertas escriben en la tabla nueva, y solo la dueña y las funciones de la lista la leen. Nadie más deduce quién está leyendo actas, cierres o llegadas. Se comprueba con dos funciones falsas | `supabase/tests/una_regla_un_dueno.sql` |
| C246 | Lo que ya existe | — | Lo que ya existe entra por la misma puerta: después de migrar, rehacer la tabla desde los hechos da las mismas estancias (puesto, persona, entrada y salida al segundo) y las mismas abiertas. En el prototipo, 46 de 46; en una cambia el motivo, "Me voy" por "pasó a otro puesto", porque los dos hechos son del mismo segundo | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C247 | Un solo lugar | — | Una persona no puede tener dos estancias abiertas: la base lo rechaza aunque se escriba a mano | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C248 | Permisos | — | Nadie de la app, con ningún rol, puede leer ni escribir la tabla nueva; otra empresa tampoco | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C249 | Cupo de dos | — | Puesto con cupo de dos: cuentan los dos, sale uno y queda el otro, y no hay roja mientras quede uno | `supabase/tests/varios_guardas_por_puesto.sql` |
| C250 | SOS con duda | — | A Ana, que se quedó sin señal, no se le quita el SOS de sus compañeros: si no se sabe dónde está, le vibra igual | `supabase/tests/panico_companeros.sql` |
| C251 | Cambia el turno que se cubre | — | Cambian el puesto del turno que Sahir está cubriendo: su estancia sigue a ese puesto, como hoy | `supabase/tests/cubrir_por_puesto.sql` |
| C252 | Todas las pantallas | — | La tarjeta de Sitios, las rondas, las fotos y el reloj de la roja nombran a las mismas personas en los 34 casos | `supabase/tests/quien_esta_en_el_puesto.sql` |

Sin horas ("—"): dos conexiones a la vez, o cómo queda la base. Los números empiezan en C201 para no confundirse con los que ya usan otras pruebas.

## Pruebas existentes que cambian

Se corrieron las 123 pruebas existentes de base contra el prototipo. 114 pasan sin tocarlas. Estas 9 no, se miraron una por una, y ninguna mostró una falla de la regla:

| Prueba | Qué cambia |
|---|---|
| `supabase/tests/coherencia_roles.sql` | **Cambia lo que se espera.** Un guarda pasado de su hora y callado hace 40 min: la alarma ya decía "Puesto sin guarda" y la tarjeta, "1 de 2". Ahora la tarjeta dice "0 de 2". Era la diferencia que esa prueba tenía anotada como pendiente (P5) |
| `supabase/tests/una_regla_un_dueno.sql` | **Se achica su lista de deuda**: salen 13 funciones que deducían quién está por su cuenta. Se le suman C244 y C245. Trae además 6 fallas que no son de esta etapa: ya salen sin ella, por correr con los PR 225 y 226 sin terminar |
| `supabase/tests/rondas_contrato.sql` | Ponía a un mismo guarda en dos sitios a la vez, que ya no puede pasar. Se reparte en dos guardas |
| `supabase/tests/una_regla_quien_tiene_el_puesto.sql` | Simulaba un teléfono callado cambiando solo la hora en que entró el reporte. Tiene que cambiar también la hora en que se hizo. Así pasa |
| `supabase/tests/la_causa_termino.sql` | Borraba a mano un acta de entrega, cosa que la app no puede hacer. Sin eso pasa |
| `supabase/tests/quien_va_en_camino.sql`, `supabase/tests/turno_doble_y_supervisor_cubre.sql`, `supabase/tests/sin_sitio_no_hay_cobertura.sql` | Atrasaban las horas de un solo sitio, y una misma persona quedaba llegando a un sitio antes de salir del anterior. Con las horas en orden, pasan las tres |
| `supabase/tests/cubrir_por_puesto.sql` | K4m guardaba a mano el cierre de un acta que ya no era la vigente. Se reescribe con los hechos en orden |

Para esa corrida, un ayudante que no va en la migración volvía a calcular las estancias cuando una prueba cambiaba a mano la hora de un acta. Al programar, las pruebas usarán una sola función de apoyo para adelantar el tiempo de todos los hechos juntos.

