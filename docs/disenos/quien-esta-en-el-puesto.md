# Diseño: quién está en el puesto (etapa 1 de 2)

PR 224. Contrato de turnos, reglas P1 (la mitad "una persona, un puesto"), P4, P5 y P8, y lo que ya dicen R17 y R19. Una sola función contesta **quién tiene un puesto y si está ahí**, y "¿está vacío?" es esa misma respuesta sin nadie.

No entra aquí, va en la etapa 2 con su propio diseño: a quién le toca el puesto, quién puede recibirlo, el turno "Cobertura" y los registros que entran tarde. Esta etapa no cambia quién puede hacer algo. Sí cambia **a quién le suena** en los casos de la tabla "Qué cambia para cada persona"; por eso se le muestra a Isaac antes de fusionar.

Personas de los ejemplos: Ana cuida Garita de 12:00 a 14:00 y Beto de 14:00 a 16:00; Eva, Portón de 12:00 a 14:00. Juan es un guarda sin turno, al que mandan a cubrir. Sahir es el supervisor. La Administración manda y cierra.

## Causa raíz

Nace en la base (SQL). **Quién está en un puesto nunca se guardó: cada función lo deduce de nuevo.** Los hechos están en tres lugares (las actas de recibir y entregar en `post_handovers`, los cierres del sistema en `post_holder_ends`, las llegadas y salidas de quien cubre en `shift_events`) y cada una mira los que conoce, con su propia idea de cuándo alguien ya se fue:

- `private.post_occupants`: la última acta de cada guarda. No sabe de quien cubre ni de quien se fue.
- `private.post_holders`: lo mismo, por sitio, y esconde al vencido.
- `private.post_guards`: junta a quien recibió con quien cubre, y mira el teléfono. Es la más completa, y la usa la alarma.
- `private.post_empty`: vuelve a buscar por su cuenta quién fue el último y por qué salió.
- `private.photo_duty`, `private.patrol_record`, `private.submit_handover_do`, `private.relief_check` y `private.shift_double`: cada una busca "su última acta" a su manera.

De esa misma causa salen estas fallas. Los casos C201 a C234 se corrieron con las funciones de hoy (la rama publicada más los PR 225 y 226): **se cumplen 14 de 34**.

1. La alarma dice "Puesto sin guarda" y a la misma hora la tarjeta de Sitios dice que Ana está ahí (C206, C207, C209, C211).
2. Ana se fue con el teléfono apagado y Sahir llega a cubrir: la alarma lo cuenta y la tarjeta sigue diciendo Ana (C207, C208).
3. Quien está cubriendo no sale en la tarjeta ni en el tablero (C213, C224, C228 a C231).
4. Eva llega a cubrir Garita sin haber entregado Portón: aparece en los dos y Portón no suena (C223).
5. Un reporte guardado en el teléfono de quien ya se fue apaga una roja verdadera, porque se mira la hora en que **entró** y no la hora en que se **hizo** (C219, C220).
6. Al guarda enviado que ya llegó no le vibra el SOS de su compañero, no se le puede pedir una foto, y el servidor le contesta a su teléfono que no está en un puesto (C208, C229).
7. La administración cambia el turno que Sahir está cubriendo y Garita queda sin nadie en la tarjeta, sin que suene nada (C258).
8. A las 10 PM, un sitio con puestos de 7 AM a 7 PM sale en naranja "Sin guarda de turno". La alarma no suena, porque pregunta si el puesto pide guarda a esa hora; la tarjeta y la ficha del sitio lo deciden solas en la pantalla, sin preguntarlo (C266).

Las vueltas de revisión de los PR 218 y 221 y las primeras de este salieron de lo mismo: se corregía una función y las otras seguían contestando distinto.

## Función dueña de la regla

| Regla | Lo único que la decide |
|---|---|
| **Quién tiene un puesto a esta hora, si está ahí, y si no está, desde cuándo y por qué** | `private.post_guards` |
| ¿Está vacío? Ninguna fila de esa respuesta cuenta. No hay otra cuenta | `private.post_guards` |
| ¿Le falta guarda ahora? Está vacío y a esta hora pide guarda (`private.post_needs_guard`, que no cambia). Es lo que pintan la tarjeta y la ficha del sitio | `private.post_uncovered` |
| Entrar a un puesto (recibir, o llegar a cubrir) | `private.post_enter` |
| Salir de un puesto, con su hora y su motivo | `private.post_leave` |
| Una persona, un solo puesto a la vez | el índice único `post_stays_one_place` |
| Una cobertura, una sola persona en un solo puesto | el índice único `post_stays_one_cover` |
| Qué puestos toma quien se mueve, y en qué orden | `private.post_move_lock`, que llama a `private.posts_lock` (PR 225) |
| Qué pasa con quien cubre si cambian el turno que cubre | `private.post_cover_follow` |
| A las cuántas horas vence una recepción sin turno cargado (hoy 14) | `private.reception_limit` |

## Cómo decide

**Un dato nuevo: la estancia** (`public.post_stays`). Una fila por cada vez que alguien está en un puesto: puesto, persona, desde cuándo, con qué acta recibió, qué cobertura lo trajo, hasta cuándo y por qué terminó. Nunca se borra. Los motivos: entregó, pasó a otro puesto, lo relevaron, cuenta desactivada, abandonado, lo cerró la administración, tocó "Me voy", lo relevaron cubriendo, o le cambiaron el turno que cubría.

**La escriben los hechos, no las pantallas.** Las actas, los cierres y las llegadas siguen donde están y como están. Cuando se guarda uno, un disparador (`private.post_stay_write`) llama a la puerta. Por eso "Recibir", "Entregar", "Llegué", "Me voy" y los relojes no aprenden nada nuevo y ninguno puede olvidarse de anotar.

**Las dos puertas.**
- Entrar cierra solo el puesto donde esa persona estaba ("pasó a otro puesto"). Entrar al mismo puesto otra vez (llegó a cubrir y después recibió) es la misma estancia.
- Una **llegada** que pasó antes de lo último que se sabe de esa persona no la mueve: queda escrita y ya terminada. Las actas que entran tarde siguen como hoy (ver "Límites").
- Salir termina la estancia una sola vez. Lo que llegue después no la revive.
- **Toda estancia tiene un final escrito.** También la del guarda enviado que llegó, nunca recibió y se fue callado: termina 12 horas después de la hora que cubría, que es cuando hoy deja de existir su cobertura. La cierra `private.post_release_tick`, el mismo reloj que ya libera los puestos abandonados.

**Dos preguntas, una sola función.** La comparación con lo de hoy mostró que casi todos los empeoramientos venían de confundirlas:

| Pregunta | Qué contesta la dueña | Quién la hace |
|---|---|---|
| ¿Quién lo tiene **a cargo**? | Quien recibió o cubre y no lo ha dejado, **aunque haya salido un momento o esté callado** (`in_charge`) | Lo que se le pide o se le avisa a esa persona: su ronda, su foto, el SOS de un compañero, y su teléfono |
| ¿Quién **está** ahí ahora? | De los anteriores, quien cuenta a esta hora (`counts`) | La alarma, "¿está vacío?", la tarjeta de Sitios y el tablero |

Si Ana sale a comprar, la tarjeta dice 0 y suena la roja. Pero su ronda sigue siendo suya, le llega el aviso y, si no la hace, queda "Ronda no hecha". Igual que hoy.

**El teléfono y la tarjeta (P4).** La regla queda escrita así: *el teléfono de Ana dice qué puesto tiene a cargo; la tarjeta dice quién está.* Pueden decir cosas distintas a propósito: Ana salió y su teléfono todavía dice "En turno · Garita", porque sigue respondiendo por él, y la tarjeta dice 0 de 1. `supabase/tests/coherencia_roles.sql` pasa a comprobar esa regla.

**Cuándo cuenta.** Los tiempos son los de hoy y se leen de donde están hoy (`private.presence_rule`, configurables por sitio):

| Situación | Cuenta | Deja de contar |
|---|---|---|
| Llegó a cubrir y no ha recibido (R17) | Desde que llega | 5 min fuera del sitio, 30 min callado, 5 min después de desactivarle la cuenta, o terminó la hora que cubría y no reporta |
| Recibió y está en su turno | Aunque el teléfono calle: no se sabe si se fue, y para eso está "Sin señales" | Solo si reporta fuera del sitio el tiempo rojo (10 min), confirmado por un segundo reporte |
| Recibió y su turno ya terminó (R19) | Mientras siga reportando dentro | 5 min después de su último reporte, o de salir |

**La hora del reporte es la hora en que se hizo** (`guard_presence.happened_at`), no la hora en que entró (`last_beat_at`). Un reporte atrasado solo prueba dónde estaba la persona a esa hora. Sale de la misma respuesta, así que vale igual con GPS y sin GPS. `private.post_guard_back`, que decide si alguien volvió, pasa a esa hora, y deja de buscar la frase "está fuera del sitio desde" dentro del texto de la alerta (es lo que el PR 237 le dejó a este). Lo contesta con los reportes: si el teléfono no calló desde que nació la alerta, volver cuenta al primer reporte adentro; si calló, cuando vuelve a reportar con regularidad. Son los mismos dos tiempos de hoy. "Desde cuándo reporta sin cortes" lo contesta una sola función, `private.beats_cut`, que sale de `private.beats_steady` y usan las dos.

**Si cambian el turno que alguien está cubriendo.** Una sola puerta, `private.post_cover_follow`, para los cuatro cambios posibles: el puesto del turno, el guarda, el sitio, y el puesto habitual del guarda cubierto.
- Si el turno queda en otro puesto del mismo sitio, quien cubre pasa a ese puesto y se le avisa.
- Si queda sin puesto o en otro sitio, su cobertura termina y se le avisa. Nunca se guarda a medias ni sale un error técnico.
- El puesto que dejó suena a los 5 min si queda vacío.

**Candados.** Quien se mueve toca dos estancias: la suya en el puesto que deja y la de quien releva. En el prototipo, dos guardas que se cambiaban de puesto a la vez daban "deadlock detected" en 13 de 25 vueltas. Con la regla "nadie toca una estancia sin tener su puesto", tomando de una vez el puesto al que va y el puesto donde está, en el orden del PR 225: 0 errores en 100 vueltas. Cambiar el turno cubierto toma primero el candado de coberturas del sitio (regla K8 del PR 225): otras 100 vueltas, 0 errores (C240 a C242 y C259).

## Qué se borra

- `private.post_occupants`: la reemplaza `private.post_guards`.
- `private.post_holders`: la reemplaza `private.post_guards`, o su lista por sitio `private.site_guards`.
- Dentro de `private.post_guards`: la deducción desde las tres fuentes.
- Dentro de `private.post_empty`: la búsqueda propia de quién fue el último y por qué salió.
- Dentro de `private.relief_check`, `private.duty_end`, `private.close_duty_on_deactivation`, `private.photo_duty`, `private.patrol_record` y `private.submit_handover_do`: la búsqueda propia de "su última acta".
- Dentro de `private.patrol_people`: la suma propia de quien recibió más quien cubre.
- Dentro de `private.shift_double`: la lectura propia de los cierres.
- Dentro de `private.post_guard_back`: la frase buscada en el texto.
- En la app, `site_board.dart` y `site_detail.dart`: "tiene puestos y no hay nadie, entonces falta guarda", decidido cinco veces en la pantalla.

**Esperan a la etapa 2, porque otras funciones vivas todavía las usan:** `post_cover`, `post_held_since`, `cover_gap_text`, `guard_covering`, `cover_relieved_by`, `is_relief_for`, `cover_excess` y el turno "Cobertura". Ese turno se va solo junto con lo que protege hoy: el sitio del SOS de quien va en camino, no mandar a la misma persona a dos sitios, no dejar solo su puesto a quien lo cuida, y que un puesto con alguien enviado pida guarda. `post_cover` y `post_held_since` quedan en esta etapa como lectoras de una línea: ya no deciden nada.

## Qué más cambia

**Se crea**
- Tabla `public.post_stays` y sus índices, con RLS encendido y sin ningún permiso: nadie de la app la lee ni la escribe.
- `private.post_enter`, `private.post_leave`, `private.post_move_lock`, `private.post_stay_write` y `private.post_cover_follow`.
- `private.site_guards`: la respuesta de la dueña para todos los puestos de un sitio, con quién está y quién lo tiene a cargo.
- Lectoras de una línea sobre la estancia, para que nadie lea la tabla por su cuenta: `private.post_held_at` (¿lo tenía a tal hora?), `private.guard_on_post` (¿su teléfono debe reportar?), `private.guard_left_post` y `private.own_post_back` (qué dejó, y a dónde vuelve).
- `private.post_uncovered`: ¿le falta guarda ahora? La usa `public.supervisor_overview`.
- `private.beats_cut`: desde cuándo reporta un teléfono sin cortes. Sale de dentro de `private.beats_steady`.
- `private.reception_limit`: las 14 horas, que estaban escritas en un solo lugar pero sin nombre.
- Disparadores `a_post_stay` en `post_handovers`, `post_holder_ends` y `shift_events` (solo llegada y fin de cobertura), y `z_post_stay` en `shifts` y `guard_sites`.
- `private.post_stay_replay`: la usa la migración para pasar lo que ya existe por la misma puerta, hecho por hecho y a su hora. Se borra al final de la misma migración.
- `ci/anonimizar-reglas.tsv`: las dos columnas de texto de `post_stays` (motivo y nota), para que la copia de datos reales a staging no se detenga.

**Pasa a preguntarle a la dueña**

| Función | Qué cambia |
|---|---|
| `private.post_empty` | Por qué y desde cuándo está vacío sale de la dueña o de la última estancia terminada. Mismas columnas y mismas llaves de alerta, para no abrir otra roja del mismo hecho |
| `private.post_cover`, `private.post_held_since` | Quedan en una línea |
| `private.guard_post_held`, `private.guard_duty_now`, `private.guard_duty_posts` | Leen la estancia abierta. Mismas firmas |
| `private.photo_duty`, `private.photo_on_duty`, `private.patrol_people`, `private.patrol_alarm_missed`, `private.panic_peers` | Quien lo tiene **a cargo**, de `private.site_guards`. En el SOS, quien inició turno sin puesto sigue igual |
| `private.site_on_duty`, `public.post_occupancy` | Quien **está**, de `private.site_guards` |
| `public.supervisor_overview` | Suma `uncovered`: los puestos a los que les falta guarda ahora. Lo demás, igual |
| `private.patrol_record` | Si tenía el puesto a la hora del escaneo |
| `private.relief_check` | Quién tenía el puesto sale de la dueña |
| `private.post_no_shift`, `private.post_manned_since` | "¿Entró alguien alguna vez, o después de tal hora?" sale de las estancias; los reportes, por la hora en que se hicieron |
| `private.duty_end`, `private.close_duty_on_deactivation` | Qué estancia se cierra. El color y el título de la alerta no los toca: son del PR 226 |
| `private.handover_displace`, `public.rotate_post`, `private.trg_site_post_deactivate`, `private.shift_double` | Preguntan a la dueña en vez de a las dos que se borran |
| `private.submit_handover_do` | Lo mismo, y al recibir llama a `private.post_move_lock` |
| `private.cover_arrive_lock` | Suma el sitio del puesto donde la persona está, aunque no lo esté cubriendo |
| `private.guard_beat_store` | "¿Está en un puesto?", para el teléfono, sale de `private.guard_on_post`: cuenta también quien cubre y ya llegó |
| `private.post_guard_back` | La hora del reporte y la frase, dicho arriba |
| `private.beats_steady` | Pregunta el último corte a `private.beats_cut`. Contesta lo mismo que hoy |
| `private.post_release_tick` | Cierra también al enviado que se fue callado |
| `private.reception_stale` | Lee las 14 horas de `private.reception_limit` |
| `private.cover_release`, `public.guard_context`, `public.guard_duty_ended` | Los mensajes de abajo |

**La app** (`lib/update/update_gate.dart` por la versión mínima, `lib/screens/guard/`, `lib/screens/admin/`, `lib/screens/supervisor/site_board.dart`, `lib/screens/sites/site_detail.dart`): los mensajes de abajo, la tarjeta y la ficha pintan `uncovered` en vez de deducirlo, y el teléfono sigue reportando si el servidor dice que está cubriendo. Por eso esta etapa **lleva APK nuevo**.

**Siguen igual, sin tocarlas:** `private.patrol_tick`, `private.shift_end_tick`, "Llegué", "Me voy", mandar a cubrir, "No puedo llegar" y los relojes de cobertura.

### A quién le toca cada función que lee estos hechos

Esta lista sale de un guion sobre la base, que sigue toda la cadena de llamadas; no está hecha a mano. Encontró **75 funciones** que leen actas, cierres, llegadas, reportes o la estancia, y **192** que las usan directa o indirectamente. Falla si una no tiene destino, y así entra en `supabase/tests/una_regla_un_dueno.sql` (C245).

| Qué pregunta | Funciones |
|---|---|
| DUEÑA y puertas | `post_guards`, `post_enter`, `post_leave`, `post_move_lock`, `post_stay_write`, `post_cover_follow` |
| Pregunta si lo TIENE (estancia abierta) | `guard_post_held`, `guard_duty_posts`, `guard_on_post`, `post_held_since`, `post_held_at`, `own_post_back`, `guard_left_post`, `shift_double`, `duty_end`, `close_duty_on_deactivation`, `cover_arrive_lock`, `post_release_tick` |
| Pregunta cuándo se fue el último, o si alguna vez hubo alguien | `post_empty`, `post_no_shift`, `post_manned_since` |
| Historia: qué pasó, no quién está | `case_admin_closed`, `duty_fault_case`, `guard_duty_lost`, `public.guard_duty_ended`, `shift_end_close`, `cover_was_first`, `handover_displace`, `patrol_tick`, `submit_handover_do`, `public.record_handover`, `public.rotate_post`, `public.duty_close_by_admin`, `public.guard_context`, `cover_release` |
| Compromiso de cubrir: a quién mandaron y si va, llegó o terminó (etapa 2) | `cover_alert_sync`, `cover_alert_tick`, `cover_arrival_due`, `cover_arrival_tick`, `cover_arrive_do`, `cover_arrived_alerts`, `cover_arrived_apply`, `cover_end_without_site`, `cover_keep`, `cover_leave`, `cover_not_yours`, `cover_on_way`, `cover_open`, `cover_relieved_by`, `cover_stand_down`, `guard_covering`, `my_covers`, `post_on_way`, `shift_cover_do`, `shift_facts`, `shift_state_name`, `site_punctuality`, `public.alert_contacts`, `public.cover_cant_arrive`, `public.shift_cover_arrive` |
| Dónde está el teléfono de una persona, no quién tiene el puesto | `guard_beat_store`, `cover_beat_store`, `cover_presence_set`, `monitor_on_duty`, `panic_create`, `panic_ring`, `post_guard_back`, `presence_check`, `presence_tick`, `public.alert_guard_location`, `public.duty_close_preview`, `public.guard_app_info`, `public.monitor_beat`, `public.panic_coming`, `public.site_guard_presence` |

Solo las tres primeras filas pueden leer `public.post_stays`. Ninguna de las demás decide quién está.

**Orden:** se programa encima de los PR 225, 237 y 226, partiendo de la versión que dejen de `cover_arrive_lock`, `submit_handover_do`, `rotate_post`, `duty_end` y `post_guard_back`.

## Qué cambia para cada persona

Sale de correr **119 casos con las funciones de hoy y con las nuevas, minuto a minuto, con todos los relojes**, y comparar lo que ve cada rol en sus pantallas, a quién le vibra, y las alertas, avisos, rondas, fotos, turnos y errores que quedan. Un guion le pone nombre a cada diferencia y falla si queda una suelta: **1.827 diferencias, ninguna sin nombre (8 no son de este cambio: con dos turnos que empiezan a la misma hora, el tablero elige hoy uno al azar)**. El renglón 13 se sumó después de esa corrida, porque se vio en staging; no cambia lo que contestan las demás funciones y tiene su propio caso (C266).

| # | Quién lo nota | Ejemplo | Hoy | Con esta etapa |
|---|---|---|---|---|
| 1 | Supervisor, monitoreo y administración, en la tarjeta de Sitios y el tablero | Ana se fue callada a las 13:50 y Sahir llega a cubrir a las 14:30 | A las 14:10 dice "Ana" con la roja sonando. A las 14:30 sigue diciendo "Ana" | A las 14:10 dice 0. A las 14:30 dice "Sahir" |
| 2 | Juan, enviado a cubrir, que ya llegó | Ana toca SOS en el otro puesto del sitio. Sahir le pide una foto | No le vibra. "Ese guarda no está de turno en este sitio ahora" | Le vibra. Le llega la foto pedida, y si no la manda queda "Solicitud de foto sin respuesta" |
| 3 | Juan, el mismo | Tiene la app cerrada mientras cubre | El servidor le dice a su teléfono que no está en ningún puesto, y el servicio se apaga (leído en el código, sin ver en un teléfono) | Le dice que sí, y sigue reportando |
| 4 | Juan, y Sahir | En un sitio con rondas sin zonas, a Juan le toca la ronda de 14:30 y marca 1 de 2 puntos | La ronda se cancela sola al minuto. Nadie sabe que faltó | Es su ronda: le avisa a la mitad, y si no la termina sale "Ronda incompleta" al supervisor |
| 5 | Supervisor y monitoreo | Ana se fue a las 13:50 sin entregar. A las 14:20 entra un reporte que su teléfono había guardado antes de irse | Se da por presente, y le dice a Sahir "Ana sigue en el puesto" | Sigue vacío y la roja sigue |
| 6 | Supervisor, monitoreo y administración | Eva cuida Portón y la mandan a cubrir Garita; llega a las 14:10 sin entregar Portón | Portón no suena: Eva sale en los dos | A las 14:15 suena: "Portón: Eva fue a cubrir otro puesto a las 2:10 PM y no entregó este" |
| 7 | Eva | Lo mismo. Beto la releva en Garita a las 14:30 y su turno en Portón sigue | Su teléfono sigue diciendo Portón. Al relevarla solo dice "queda libre" | Su teléfono le dice que ya no tiene Portón y, al relevarla, que vuelva y lo reciba |
| 8 | Quien cubre, supervisor y administración | La administración cambia el turno que Sahir está cubriendo en Garita: le quita el puesto, o lo pasa a Portón | Se guarda, a Sahir no se le dice nada y Garita queda sin nadie en la tarjeta, sin sonar | Antes de guardar, avisa. A Sahir le llega a dónde va. Si Garita queda vacía, suena a los 5 min |
| 9 | Supervisor y administración, solo en puestos con cupo de dos | Leo entrega a las 14:00, Ana sigue pasada su hora y Beto no llega | Un aviso amarillo: "No entregó el puesto" | "El relevo no llegó" al supervisor para que decida, y si nadie decide en 1 hora pasa a roja, igual que en los puestos de uno. **Hoy ningún puesto real tiene cupo de dos** |
| 10 | Supervisor y administración | Juan recibió sin turno cargado y ya van 14 horas | Roja: "no reporta desde las 2:00 AM. Nadie tiene el puesto", con Juan ahí y reportando | La misma roja a la misma hora, pero dice la verdad y qué hacer |
| 11 | Quien lee el caso | La administración cerró a Ana a las 12:30 y a las 12:45 entra un cambio de puesto que ella hizo a las 12:25 | "Ana recibió otro puesto a las 12:45 y no entregó este" | "Cerrado por admin" con su motivo |
| 12 | Juan, con la cuenta desactivada mientras cubría | Su teléfono pide las rondas | Todavía se las da | "No autorizado", y la app lo saca como a cualquier cuenta desactivada |
| 13 | Supervisor, monitoreo y administración, en la tarjeta y la ficha del sitio. No suena ni antes ni después | Un sitio con Garita y Portón de 7 AM a 7 PM. A las 10 PM no hay nadie. A las 10 AM Ana está en Garita y nadie en Portón | A las 10 PM: naranja "Sin guarda de turno". A las 10 AM: nada, porque hay alguien en el sitio | A las 10 PM: "Fuera de horario", sin naranja. A las 10 AM: naranja "Portón sin guarda" |

**Lo que no cambia, comprobado en los mismos casos:** a quien está en turno sin señal le vibra el SOS; a quien salió del sitio le siguen llegando el SOS, su ronda y su foto; "Ronda no hecha" y "Ronda incompleta"; los tiempos de todas las alertas; quién puede recibir, entregar, mandar y cubrir.

## Mensajes que verá cada rol

| Quién | Cuándo | Qué dice |
|---|---|---|
| Eva, en su pantalla | Llegó a cubrir Garita teniendo Portón | **Ya no tiene Portón.** Llegó a cubrir Garita a las 2:10 PM. Una persona solo puede tener un puesto, así que Portón ya no está a su cargo y su supervisor ya lo sabe. Ahora reciba Garita. |
| Eva, en su pantalla y en el aviso del relevo | Beto la relevó y su turno en Portón sigue | **Garita ya tiene guarda.** Beto recibió Garita a las 2:30 PM. Usted ya no cubre este puesto y queda libre. Su turno en Portón sigue hasta las 6:00 PM: vuelva y reciba ese puesto. |
| Administración, antes de guardar el turno | Cambia el puesto, el guarda o el sitio de un turno que alguien cubre | **Sahir está cubriendo este turno en Garita.** Si lo cambia, Sahir pasa al puesto nuevo y Garita queda sin guarda. [Volver] [Cambiar igual]. Si queda sin puesto o en otro sitio: "Si lo cambia, la cobertura de Sahir termina y Garita queda sin guarda." |
| Administración, al guardar | En ese instante alguien recibe, entrega o llega a ese puesto | En este momento alguien está recibiendo o entregando ese puesto. Espere unos segundos y guarde otra vez. |
| Quien cubre (aviso) | El turno pasó a otro puesto del sitio | **🔁 Ahora cubre Portón.** La administración cambió el turno que usted cubre: ya no es Garita, es Portón (Sitio). Vaya a ese puesto. |
| Quien cubre, si es guarda (aviso) | El turno quedó sin puesto o en otro sitio | **✋ Ya no cubre Garita.** La administración cambió el turno que usted cubría en Garita, Sitio. Llame a su supervisor para saber a dónde ir. |
| Quien cubre, si es supervisor (aviso) | Lo mismo | **✋ Ya no cubre Garita.** … Si el puesto necesita guarda, tóquelo en la alerta con "Voy a cubrir". |
| Supervisor, monitoreo y administración (roja) | El puesto que dejó quedó vacío | Garita: Sahir lo cubría y la administración cambió ese turno de puesto a las 2:20 PM. Nadie tiene el puesto. |
| Los mismos (roja) | Eva se fue a cubrir otro puesto | Portón: Eva fue a cubrir otro puesto a las 2:10 PM y no entregó este. Nadie tiene el puesto. |
| Los mismos (roja) | 14 horas sin turno cargado | Garita: Juan recibió el puesto (15/10 12:00 PM) y no tiene un turno cargado. Después de 14 horas el sistema ya no cuenta su teléfono, y puede que siga ahí. Llámelo: si sigue, cárguele el turno y pídale que reciba otra vez; si no, mande a alguien. |
| Supervisor, monitoreo y administración, en la tarjeta y la ficha del sitio | Un puesto pide guarda a esta hora y no la tiene | **Portón sin guarda.** |
| Los mismos | No hay nadie y ningún puesto pide guarda a esta hora | **Fuera de horario.** A esta hora ningún puesto necesita guarda. |
| Los mismos, en el caso | El sistema libera ese puesto | El sistema liberó el puesto: Juan lo recibió a las …, nunca lo entregó y no tiene un turno cargado, así que el sistema dejó de contar su teléfono. Puede que siga ahí. |
| Juan, en su pantalla | Lo mismo | **Su puesto se cerró: no tiene un turno cargado.** Pasaron 14 horas desde que recibió Garita y el sistema ya no cuenta su teléfono. Si sigue en el puesto, no se vaya: llame a su supervisor para que le cargue el turno y después reciba Garita otra vez. |

Ningún error técnico llega a la pantalla: lo que la base rechaza en estos caminos trae uno de estos textos, y la app muestra ese texto y no el código. Los demás mensajes quedan como están.

## Límites que quedan

- **Las actas que entran tarde siguen como hoy.** Eva recibió Portón a las 12:00 sin señal y llegó a cubrir Garita a las 14:10. A las 14:20 entra el aviso de las 12:00 y la pasa a Portón. Lo resuelve la etapa 2.
- **Sin turno cargado, a las 14 horas el sistema deja de recibir los reportes** de quien está, como hoy, y puede sonar una roja con la persona ahí (C233). Yerra hacia una alarma de más, y ahora el mensaje lo dice. Con el turno cargado no pasa. Se resuelve al poder cargar turnos de varios días, en su propio diseño.
- **Con el APK de antes**, Eva no ve "Ya no tiene Portón", y mientras tenga la app abierta su teléfono deja de reportar hasta que reciba Garita: a los 30 min sonaría la roja. Hoy sí reporta. Con el nuevo no pasa. Por eso el mismo PR sube la versión mínima (`docs/estabilidad.md`), que obliga a actualizar, pero nunca bloquea un pánico ni a un guarda en turno: ese actualiza al terminar. Hoy todas las empresas son de prueba.
- **Eva, ya relevada y antes de recibir Portón otra vez**, no tiene ningún puesto, así que su teléfono no reporta (hoy sí, por Portón). Portón ya está en rojo desde que lo dejó, y por eso el mensaje le dice que vuelva y reciba.
- **En un sitio sin GPS**, si el teléfono de quien se fue sin entregar vuelve a reportar en vivo, cuenta, como hoy (C234): sin ubicación no hay cómo saber desde dónde reporta. Quien entregó o fue relevado no vuelve a contar nunca (C218).
- Un teléfono con el reloj atrasado más de 5 minutos puede dar una roja de más al terminar su turno.
- Editar un turno mientras quien lo cubre toca "Me voy" puede chocar, como hoy y en la misma medida.
- Quien recibe sigue relevando a quien estaba, como hoy. Quién puede recibir es de la etapa 2.

## Casos

Los casos C201 a C234 son **una sola tabla que leen dos programas**: un modelo pequeño de la regla escrita, y la prueba, que hace cada acción con la función real de la app, minuto a minuto, con el reloj adelantado. La prueba carga la tabla de este documento, así que si alguien cambia un caso aquí, cambia lo que se prueba. En cada hora comprueba que "vacío" y la tarjeta digan lo mismo que la dueña, y que rondas y SOS nombren a quien lo tiene a cargo. "Roja" es la alerta "Puesto sin guarda" abierta. Si no dice el puesto, es Garita.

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
| C245 | Una sola respuesta | — | El guion recorre la base y saca todas las funciones que leen actas, cierres, llegadas, reportes o estancias. Cada una tiene un destino escrito; solo las dos puertas escriben en la tabla nueva y solo las tres primeras filas la leen. Se comprueba con dos funciones falsas: una sin destino y una que lee la tabla | `supabase/tests/una_regla_un_dueno.sql` |
| C246 | Lo que ya existe | — | Lo que ya existe entra por la misma puerta: después de migrar, rehacer la tabla desde los hechos da las mismas estancias (puesto, persona, entrada y salida al segundo) y las mismas abiertas. En el prototipo, con las 194 estancias que dejan todos los casos: 188 idénticas; en 2 cambia solo el motivo ("Me voy" por "pasó a otro puesto", porque los dos hechos son del mismo segundo); 3 son turnos que la administración cambió mientras alguien los cubría, y salen según el turno como está ahora, que es lo que contesta hoy; y 1 es el enviado que se fue callado, que el reloj cierra al minuto siguiente | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C247 | Un solo lugar | — | Una persona no puede tener dos estancias abiertas, ni una cobertura dos: la base lo rechaza aunque se escriba a mano | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C248 | Permisos | — | Nadie de la app, con ningún rol, puede leer ni escribir la tabla nueva; otra empresa tampoco | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C249 | Cupo de dos | — | Puesto con cupo de dos: cuentan los dos, sale uno y queda el otro, y no hay roja mientras quede uno. Leo entrega, Ana sigue pasada su hora y Beto no llega: "El relevo no llegó" y, a la hora sin decidir, roja | `supabase/tests/varios_guardas_por_puesto.sql` |
| C250 | SOS con duda | — | A Ana, que se quedó sin señal o salió del sitio, no se le quita el SOS de sus compañeros: le vibra igual | `supabase/tests/panico_companeros.sql` |
| C251 | SOS a quien cubrió ayer | — | Juan llegó ayer a cubrir, nunca recibió y se fue callado. Hoy inicia turno y todavía no toca Recibir: le vibra el SOS | `supabase/tests/panico_companeros.sql` |
| C252 | SOS en el sitio nuevo | — | Ana no entregó en el Sitio 1 y a las 14:10 ya inició turno en el Sitio 2: le vibra el del Sitio 2 | `supabase/tests/panico_companeros.sql` |
| C253 | El enviado que se fue callado | — | Juan cubría de 14:00 a 16:00, nunca recibió y calló a las 14:30: a las 4:00 del día siguiente su estancia está terminada, con motivo "abandonado" | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C254 | La ronda de quien salió | — | Ronda de 12:55 a 13:25 y Ana sale del sitio a las 13:00. No vuelve, o vuelve a las 13:12: a la mitad le llega "Ronda sin empezar" y a las 13:31 queda "Ronda no hecha" con su alerta. Con zonas y sin zonas | `supabase/tests/rondas_contrato.sql` |
| C255 | La ronda de quien cubre | — | Juan cubre Garita y le toca la ronda: sus puntos cuentan, y si no la termina sale "Ronda incompleta". Con zonas y sin zonas | `supabase/tests/rondas_contrato.sql` |
| C256 | La foto | — | Piden foto a Ana estando en su puesto, fuera del sitio y callada: le llega, como hoy. A Juan, que cubre: también le llega | `supabase/tests/pedir_foto_guarda_elegido.sql` |
| C257 | Terminó la cobertura y sigue ahí | — | Sahir cubre hasta las 16:00 y a las 16:20 sigue reportando: ningún aviso de "No entregó el puesto", que es para quien recibió | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C258 | Cambian el turno que se cubre | — | Sahir cubre Garita. Le quitan el puesto al turno; le quitan el puesto habitual al guarda cubierto; cambian el guarda; lo pasan a otro puesto; lo pasan a otro sitio: se guarda siempre, sin error técnico. En el mismo sitio, Sahir pasa al puesto nuevo; si no, su cobertura termina. En los cinco le llega su aviso y Garita suena a los 5 min | `supabase/tests/cubrir_por_puesto.sql` |
| C259 | Cambiar el turno a la vez | — | Cambian ese turno en el mismo instante en que otro recibe el puesto nuevo, otro recibe Garita, Sahir recibe, o Sahir llega: ningún error técnico y nadie en dos puestos. Con el puesto tomado por otra conexión, sale el texto de "espere unos segundos" | `supabase/tests/dos_conexiones/moverse_a_la_vez.sh` |
| C260 | Eva y su teléfono | — | Eva tiene Portón y llega a cubrir Garita: el servidor le contesta a su teléfono que sí está en un puesto, su pantalla dice que ya no tiene Portón, y al relevarla, que vuelva y lo reciba. Al recibir otra vez, el mensaje se va | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C261 | 14 horas | — | Juan recibió sin turno cargado: a las 14 horas la roja, el caso y su pantalla dicen los textos de la tabla de mensajes. Le cargan el turno, vuelve a recibir y la roja se cierra | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C262 | Entregar sin haber recibido | — | Juan llegó a cubrir, nunca recibió y registra Entregar en ese puesto: deja de estar, como hoy | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C263 | Turno doble | — | Ana termina a las 14:00 y tiene otro turno a las 14:00 en el mismo puesto: sigue a cargo sin volver a recibir, como hoy | `supabase/tests/turno_doble_y_supervisor_cubre.sql` |
| C264 | Volvió quien se había ido | — | Ana salió, sonó la roja y volvió: si su teléfono reportaba, se resuelve al entrar; si había callado, cuando reporta con regularidad. Un reporte atrasado no la resuelve | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C265 | Todas las pantallas | — | La tarjeta de Sitios nombra a los mismos que la dueña, cada 20 minutos de los 119 casos. En el prototipo: 1.468 miradas, 0 contradicciones; con las funciones de hoy, 112, en 51 casos | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C266 | Fuera de horario | — | Garita y Portón piden guarda de 7 AM a 7 PM. A las 10 PM, sin nadie: no falta guarda en ninguno y la tarjeta y la ficha no salen en naranja. A las 10 AM, sin nadie: faltan los dos. Con Ana en Garita: falta solo Portón | `supabase/tests/quien_esta_en_el_puesto.sql` |

Sin horas ("—"): dos conexiones a la vez, cómo queda la base, o lo que hace una función que usa la respuesta. Los números empiezan en C201 para no confundirse con los que ya usan otras pruebas.

## Pruebas existentes que cambian

Se corrieron las 123 pruebas existentes de base contra el prototipo: 114 pasan sin tocarlas y 9 cambian. Las que cambian se miraron una por una, y donde dice "pasa" se corrió la prueba corregida:

| Prueba | Qué cambia |
|---|---|
| `supabase/tests/coherencia_roles.sql` | **Cambia lo que se espera.** Un guarda pasado de su hora y callado hace 40 min: la alarma ya decía "Puesto sin guarda" y la tarjeta, "1 de 2" (P5, anotada como pendiente). Ahora la tarjeta dice "0 de 2" (P1 y P2). Y P4 pedía que el teléfono y la tarjeta dijeran lo mismo: pasa a comprobar la regla nueva, *el teléfono dice qué puesto tiene a cargo; la tarjeta, quién está* |
| `supabase/tests/una_regla_un_dueno.sql` | **Se achica su lista de deuda**: salen 13 funciones que deducían quién está por su cuenta. Se le suman C244 y C245 |
| `supabase/tests/rondas_contrato.sql` | Ponía a un mismo guarda en dos sitios en el mismo instante, que ya no puede pasar. Con la hora en que pasa de un sitio al otro, pasa |
| `supabase/tests/una_regla_quien_tiene_el_puesto.sql` | Simulaba un teléfono callado cambiando solo la hora en que entró el reporte. Tiene que cambiar también la hora en que se hizo. Así pasa |
| `supabase/tests/la_causa_termino.sql` | Borraba a mano un acta de entrega, cosa que la app no puede hacer. Si el guarda vuelve a recibir, como en la vida real, pasa |
| `supabase/tests/quien_va_en_camino.sql`, `supabase/tests/turno_doble_y_supervisor_cubre.sql`, `supabase/tests/sin_sitio_no_hay_cobertura.sql` | Atrasaban las horas de un solo sitio, y una misma persona quedaba llegando a un sitio antes de salir del anterior. Con las horas en orden, pasan las tres. La primera, además, simulaba en C30 a un guarda que vuelve cambiando a mano su último reporte, sin guardar el reporte; se guarda, y pasa |
| `supabase/tests/cubrir_por_puesto.sql` | K4m guardaba a mano el cierre de un acta que ya no era la vigente. Se reescribe con los hechos en orden |

Para esa corrida, un ayudante que no va en la migración volvía a calcular las estancias cuando una prueba cambiaba a mano la hora de un acta. Al programar, las pruebas usarán una sola función de apoyo para adelantar el tiempo de todos los hechos juntos.
