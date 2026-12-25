# Diseño: quién está en el puesto (etapa 1 de 2)

PR 224. Contrato de turnos, reglas P1 (la mitad "una persona, un puesto"), P4, P5 y P8, y lo que ya dicen R17 y R19. Una sola función contesta **quién tiene un puesto y si está ahí**, y "¿está vacío?" es esa misma respuesta sin nadie. Otra contesta **qué le toca hacer ahora a quien dejó un puesto o ya no va a uno**.

No entra aquí, va en la etapa 2 con su propio diseño: a quién le toca el puesto, quién puede recibirlo, el turno "Cobertura" y los registros que entran tarde. Esta etapa no cambia quién puede recibir, entregar, mandar ni cubrir. Dejan de poderse dos cosas: quitar un puesto al que alguien va en camino (renglón 15), y mandar a alguien a un sitio de varios puestos sin decir a cuál (renglón 18). Sí cambia **a quién le suena** en los casos de la tabla "Qué cambia para cada persona"; por eso se le muestra a Isaac antes de fusionar.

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
7. La administración cambia el turno que Sahir está cubriendo, o el puesto fijo del guarda cubierto, o crea otro puesto en el sitio, y Garita queda sin nadie en la tarjeta con Sahir ahí. El puesto de una cobertura no se guardaba: se volvía a calcular con el plan de ese momento (C258).
8. Al que deja de cubrir, cada aviso le dice una cosa escrita aparte. A Eva, que tenía Portón, nadie le dice que vuelva, o se lo dice aunque Juan ya esté ahí (C260, C267).
9. En un sitio de dos puestos mandan a Juan a cubrir un turno que no dice cuál. Llega, nadie sabe a qué puesto, y no cuenta en ninguno (C278).
10. Eva tiene su turno en el Sitio 1 y la mandan a cubrir el Sitio 2. Llega, y todo lo que reporta su teléfono se le apunta al Sitio 1: a los 30 min suena "Puesto sin guarda" en el Sitio 2 con ella ahí. Pasa hoy en producción; lo encontró la tabla de situaciones, no una persona (C279).
11. A las 10 PM, un sitio con puestos de 7 AM a 7 PM sale en naranja "Sin guarda de turno". La alarma no suena, porque pregunta si el puesto pide guarda a esa hora; la tarjeta y la ficha del sitio lo deciden solas en la pantalla, sin preguntarlo (C266).

Las vueltas de revisión de los PR 218 y 221 y las primeras de este salieron de lo mismo: se corregía una función y las otras seguían contestando distinto.

**Qué se rediseñó en esta cuarta versión.** La base (la estancia, una sola dueña, dos puertas, los candados, la hora del teléfono) quedó aprobada y no cambia. Las tres fallas de la tercera revisión tenían la misma causa: **se decidía por el camino que siguió la persona y no por cómo están las cosas ahora.** Se rehízo esa parte, no los tres casos:
- *Qué le toca hacer ahora.* `private.guard_next` ya no pregunta si la persona "cumplió" su turno. Mira cuatro cosas de este momento: qué puesto tiene, a cuál va, si su turno corre y quién está en su puesto. Se borró la lista de motivos que daban un turno por cumplido.
- *Qué le hace un cambio de la administración a quien cubre.* Lo decidían por separado el aviso de antes de guardar y los disparadores que aplican el cambio. Ahora lo decide una sola función, `private.site_change_effect`, y le preguntan los dos: lo que se avisa es lo que pasa.
- *A qué puesto va quien mandan.* Nadie viaja ni llega a un puesto desconocido: se elige al mandar.

Y se probó al revés: no con una lista de casos escrita a mano, sino con **tres tablas que un guion genera con todas las combinaciones y recorre haciendo cada acción con la función real de la app** (ver "Las tres tablas"). Las tres fallas del revisor salen solas en ellas con la versión anterior, y además salieron otras dos que nadie había visto: la 10 de arriba, y la alerta de un turno sin puesto, que se ponía roja con alguien en camino.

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
| **Qué le pasó a esta persona y qué le toca hacer ahora** | `private.guard_next` |
| **Qué le hace un cambio de la administración a quien está en un puesto o va a cubrirlo**: sigue, termina, o no se deja guardar | `private.site_change_effect` |
| A qué puesto se puede mandar a alguien en ese sitio | `private.site_post_pick` y, si no se elige, el que ya dice el turno (`private.shift_post`) |
| A quién se le dice que llame ("su supervisor" o "la administración") | `private.cover_off_who`, **del PR 226**. Aquí solo se le pregunta |
| A qué puesto se mandó a alguien, y hasta qué hora | Se escribe con el envío (`shift_events.cover_post_id`, `cover_ends_at`) y se lee con `private.cover_post` |
| A qué hora se hizo de verdad algo que manda el teléfono | `private.entry_at`, que ya la decide para "Recibir", "Llegué" y "No puedo llegar" |
| A las cuántas horas vence una recepción sin turno cargado (hoy 14) | `private.reception_limit` |

## Cómo decide

**Un dato nuevo: la estancia** (`public.post_stays`). Una fila por cada vez que alguien está en un puesto: puesto, persona, desde cuándo, con qué acta recibió, qué cobertura lo trajo, hasta cuándo y por qué terminó. Nunca se borra. Los motivos: entregó, pasó a otro puesto, lo relevaron, cuenta desactivada, abandonado, lo cerró la administración, tocó "Me voy", o lo relevaron cubriendo.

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

**La hora del reporte es la hora en que se hizo**, no la hora en que entró. Un reporte atrasado solo prueba dónde estaba la persona a esa hora. Y esa hora se corrige **al entrar al servidor, en un solo lugar**, porque el reloj del teléfono puede estar mal:
- La dueña de esa corrección ya existe: `private.entry_at`. La usan hoy "Recibir", "Entregar", "Llegué" y "No puedo llegar". El teléfono manda, junto con la hora, cuánto tiempo pasó de verdad según su contador interno, que no cambia si alguien mueve la hora (`lib/phone_clock.dart`). Los reportes eran lo único que no lo mandaba. Ahora lo mandan (`p_clock`) y pasan por la misma dueña. No se usa `guard_clock_check`, que solo contesta a la pantalla si la hora está mal y no guarda nada.
- `private.beat_at` es la única entrada: le pregunta a `private.entry_at` y corre con la misma diferencia lo demás que el reporte trae escrito con ese reloj ("dormido desde", apagones).
- **Con el APK de antes**, que no manda su reloj, no hay cómo saber si un reporte llegó tarde o si el teléfono está atrasado. Ahí la persona se da por vista cuando el reporte entró, exactamente como hoy (`guard_presence.seen_at`). Nadie empeora mientras se actualiza.

| Teléfono | Hoy | Con esta etapa, APK nuevo | Con esta etapa, APK de antes |
|---|---|---|---|
| Juan (guarda) cubre, atrasado 8, 25 o 35 min, o adelantado 10 o 60 | Cuenta | Cuenta | Cuenta |
| Sahir cubre, atrasado 35 min | **Roja falsa** a los 30 min | Cuenta | Roja falsa, como hoy |
| Ana sigue pasada su hora, atrasado 8 o 35, o adelantado 10 | Cuenta | Cuenta | Cuenta |
| Un reporte guardado de las 13:40 entra a las 14:20, con Ana ya ida | Apaga la roja verdadera | No la apaga | La apaga, como hoy |

 Vale igual con GPS y sin GPS. `private.post_guard_back`, que decide si alguien volvió, pasa a esa hora, y deja de buscar la frase "está fuera del sitio desde" dentro del texto de la alerta (es lo que el PR 237 le dejó a este). Lo contesta con los reportes: si el teléfono no calló desde que nació la alerta, volver cuenta al primer reporte adentro; si calló, cuando vuelve a reportar con regularidad. Son los mismos dos tiempos de hoy. "Desde cuándo reporta sin cortes" lo contesta una sola función, `private.beats_cut`, que sale de `private.beats_steady` y usan las dos.

**Editar cambia el plan, nunca quién está (R17).** Solo tres cosas cambian quién está en un puesto: **alguien recibe, alguien sale, o un cierre expreso**. Editar un turno, crear un turno o un puesto, cambiar el puesto fijo de un guarda o guardar la lista de guardas del sitio cambia lo que viene, no a quien ya está ni a dónde va quien ya va en camino.

*La causa de que antes fallara:* el envío no guardaba a qué puesto iba la persona. Cada lectura lo volvía a sacar del turno, y el turno no lo dice (la app guarda sitio, guarda y horas): sale del puesto fijo del guarda cubierto o de que el sitio tenga un solo puesto. Cualquier edición movía ese cálculo. *La corrección:* el puesto y la hora de fin se escriben una vez, con el envío, y todos leen de ahí. Los escribe el único disparador por el que ya pasan todos los envíos (`private.shift_event_needs_arrival`).

| Quién | Editar turno, puestos o lista | Cierre expreso |
|---|---|---|
| Recibió | Sigue | La administración cierra su turno. Quitarle el sitio, quitar el puesto o apagar el sitio **se rechaza** y dice qué hacer primero, como hoy |
| Llegó a cubrir | Sigue, también si cancelan el turno que cubre, como hoy | Lo mismo: se rechaza mientras cuente en el puesto. Si ya se fue y no cuenta, su cobertura termina y se le avisa, como hoy |
| Va en camino | Sigue hacia el mismo puesto | Cancelar el turno que va a cubrir, mandar a otra persona, quitarle el sitio o apagar el sitio: deja de ir y se le avisa. Quitar **ese puesto** se rechaza y dice qué hacer primero (hoy se guarda y la persona llega a un puesto que ya no existe) |

Se probaron **21 acciones de administración por 5 situaciones** (Juan o Sahir ya llegó, Juan o Sahir va en camino, Juan ya recibió) y por las dos formas en que un turno sabe su puesto: 210 corridas. Las acciones son todas las de `admin_shifts.dart` (guarda, sitio, hora de inicio, hora de fin, cancelar, turno nuevo), las de `guard_assign.dart` (ficha del guarda y "Guardas del sitio") y las de la ficha del sitio (agregar puesto, quitar puesto, apagar).
- Ya llegó o ya recibió: **126 de 126 siguen en Garita y sin roja falsa.** Con las funciones de hoy, en 22 de esas 126 la tarjeta pierde a la persona o suena una roja falsa.
- Va en camino: en 70 llega y cuenta en Garita; en 12 es un cierre expreso y su aviso le llega; en 2 la base rechaza el cambio.

**Antes de guardar, la pantalla dice qué le va a pasar a cada persona con ese cambio.** Le manda a `public.site_covers` qué cambio es (editar, cancelar un turno, quitarle el sitio a alguien, quitar un puesto, apagar el sitio) y recibe a cada persona con su efecto y su frase:

| Efecto | Qué significa | Ejemplo |
|---|---|---|
| Sigue | El cambio no la toca | Sahir está cubriendo Garita y sigue ahí hasta que otro guarda reciba el puesto o se vaya. Este cambio no lo mueve. |
| Termina | Si se guarda, deja de ir o de cubrir y le llega el aviso | Juan va en camino a cubrir Garita. Si guarda, ya no irá: el sistema le avisa que no vaya y el puesto queda sin nadie en camino. |
| No se puede | No se guarda, y dice qué hacer primero | Juan llegó a cubrir Garita. No se le puede quitar el sitio mientras cubre ese puesto. Espere a que otro guarda reciba el puesto, o a que lo reciba él y cierre su turno. |

De quien se fue o calló no dice que "sigue ahí", dice desde cuándo no consta: *"Juan llegó a cubrir Garita, pero no consta ahí desde las 2:15 PM"*. Los disparadores que rechazan o aplican el cambio (`private.trg_site_post_deactivate`, `private.trg_guard_site_keep_post`, `private.trg_supervisor_site_keep_post`, `private.trg_site_off_keep_post` y `private.cover_end_without_site`) preguntan a la misma función y muestran el mismo texto.

**A qué puesto va quien mandan.** El envío siempre dice a cuál:
- El sitio tiene un puesto, o el turno ya dice cuál, o se manda desde la alerta de un puesto: es ese, y no se pregunta nada. Es casi siempre.
- El sitio tiene varios y el turno no dice cuál: la pantalla pide elegirlo antes de mandar. Si no llega elegido, la base no lo acepta y contesta con los nombres. La alerta de ese turno queda con el puesto que se eligió.
- El sitio no tiene puestos: se cubre el sitio, como hoy.
- Si quien va llega y su viaje no tenía puesto (se crearon puestos mientras iba, o lo mandaron antes de publicar esto), "Llegué" le pide elegir en cuál está. Hasta que elige, su pantalla se lo recuerda.

**Qué le toca hacer ahora.** `private.guard_next` contesta tres cosas de una persona, siempre juntas: qué pasó (con quién y a qué hora), qué le toca, y qué puesto dejó. **La usan su pantalla y todos los avisos** que le dicen que dejó un puesto o que ya no va a uno. Sale de cómo están las cosas en ese momento, y manda la primera que se cumpla:

| Si en este momento | Se le dice |
|---|---|
| Tiene un puesto a cargo | Siga en Portón: ese puesto está a su cargo |
| Está cubriendo y no ha recibido | Ahora reciba Garita (al supervisor: usted sigue cubriendo Garita) |
| Va en camino a otro | Siga hacia Garita, Sitio: va en camino a cubrirlo |
| Llegó a un sitio con puestos y falta decir a cuál | Llegó a cubrir (sitio) y falta decir en qué puesto está: toque «Llegué» y elija su puesto |
| **Su propio turno corre** y… | |
| · le quitaron ese sitio, o está apagado | Su turno en Portón sigue hasta las 6:00 PM, pero usted no tiene asignado ese sitio. Llame a su supervisor para nuevas instrucciones |
| · el turno no dice qué puesto | …Llame a su supervisor para saber qué puesto le toca |
| · su puesto lo tiene otro | …pero Juan está en ese puesto desde las 2:20 PM. Llame a su supervisor antes de volver |
| · acaba de dejar ese mismo puesto y ya entró su relevo | Su relevo ya está en el puesto. Su turno termina a las 6:00 PM |
| · acaba de dejar ese mismo puesto y lo tiene otro | …Reciba otro puesto o llame a su supervisor |
| · entregó ese mismo puesto y nadie lo ha recibido | …y nadie ha recibido Portón: usted responde por el puesto y sus implementos hasta que otro guarda lo reciba. Si necesita irse, llame a su supervisor |
| · la administración le cerró ese mismo puesto, o le acaba de decir que no vaya a él | …Llame a su supervisor para saber qué puesto le toca |
| · su puesto está libre | Su turno en Portón sigue hasta las 6:00 PM: vuelva y reciba ese puesto |
| Su turno está por empezar y ya puede recibir | Su turno en Portón empieza a las 3:00 PM: reciba ese puesto a esa hora |
| **Su turno no corre** y… | |
| · entregó, y nadie ha recibido un puesto que pide guarda a esta hora | Nadie ha recibido Garita todavía: usted responde por el puesto y sus implementos hasta que otro guarda lo reciba. Si necesita irse, llame a su supervisor |
| · ya no tiene que ir (otro recibió, mandaron a otro, o su aviso entró tarde) | Llame a su supervisor para nuevas instrucciones, **con el botón para llamar**. A un supervisor: usted queda libre |
| · ya había llegado cuando otro recibió, o su turno terminó y la relevaron, o entregó y ya hay otro | Usted queda libre |
| · se lo quitaron (sitio, turno cancelado, hora cumplida) | Llame a su supervisor para nuevas instrucciones |
| · recibió sin turno y otro se lo recibió | Reciba otro puesto o llame a su supervisor |

**"Usted queda libre" nunca sale con su turno corriendo.** Es la regla que rompía Eva tres veces, y ahora no depende de recordar cómo salió: la primera tabla lo comprueba en cada mirada.

Mientras tiene algo pendiente, "Llegué" a un puesto que ya no cubre le contesta con ese mismo texto.

**"Ya no vaya" y su botón los hace el PR 226**, que se publica antes: la tarjeta en la pantalla del guarda, el botón "Llamar a mi supervisor", a quién llamar (`private.cover_off_who`) y cerrar la tarjeta. Esta etapa no los escribe otra vez. Lo único que cambia es de dónde sale el texto: `public.my_cover_off` pasa a preguntarle a `private.guard_next`, porque a quien ya no va a Garita pero tiene Portón a cargo no le toca llamar, le toca seguir en Portón. El botón sale solo cuando el texto dice "llame a su supervisor". Si el sitio no tiene un supervisor con teléfono, el texto dice "la administración" y no hay botón. A un administrador que cubría se le dice que queda libre.

**Todas las formas de terminar una cobertura, y qué lee la persona.** Garita es el puesto al que la mandaron. Eva tiene además turno en Portón hasta las 6:00 PM, y Portón está libre. El texto del aviso y el de la pantalla es el mismo.

| Cómo termina | Qué pasó | Juan, sin turno propio | Eva, con turno en Portón |
|---|---|---|---|
| *Iba en camino* | | | |
| Otro recibe antes | El puesto ya tiene guarda: Beto recibió Garita a las 2:20 PM. | Llame a su supervisor para nuevas instrucciones. | Siga en Portón: ese puesto está a su cargo. |
| Mandan a otro en su lugar | Va Leo en su lugar. | Llame a su supervisor para nuevas instrucciones. Lo cambió (nombre). | Siga en Portón… Lo cambió (nombre). |
| Toca "No puedo llegar" | Usted avisó a las 2:20 PM que no puede llegar a Garita. | Su supervisor ya lo sabe. Usted queda libre. | Siga en Portón… |
| Le quitan el sitio | Usted ya no tiene asignado el sitio (nombre), y por eso ya no va a cubrir Garita. | Llame a su supervisor para nuevas instrucciones. | Siga en Portón… |
| Apagan el sitio | El sitio (nombre) fue desactivado, y por eso usted ya no va a cubrir Garita. | Llame a su supervisor para nuevas instrucciones. | Siga en Portón… |
| Cancelan el turno | El turno que iba a cubrir fue cancelado antes de que marcara su llegada. | Llame a su supervisor… | Siga en Portón… |
| Pasa la hora y no llegó | El turno que iba a cubrir terminó antes de que marcara su llegada. | Llame a su supervisor… | Siga en Portón… |
| Ya había alguien (llegada sin señal que entró tarde) | (Nombre) ya estaba en Garita y su aviso entró tarde por falta de señal. | Llame a su supervisor para nuevas instrucciones. | Siga en Portón… |
| *Ya había llegado, sin recibir* | | | |
| Beto recibe | Beto recibió Garita a las 2:20 PM. | Usted queda libre. | Su turno en Portón sigue hasta las 6:00 PM: vuelva y reciba ese puesto. |
| El supervisor toca "Me voy" | Dejó de cubrir Garita a las 2:20 PM. | (sin aviso: lo hizo él) | (un guarda no tiene ese botón: recibe y entrega) |
| Recibe Garita | Sigue ahí, ahora a cargo | (sin aviso) | (sin aviso) |
| Recibe otro puesto | Pasa a ese puesto | (sin aviso) | (sin aviso) |
| Se fue y le quitan o apagan el sitio | Usted ya no tiene asignado el sitio…, y por eso ya no cubre Garita. | Llame a su supervisor… | Llame a su supervisor… |
| Calla 12 h | Llegó a cubrir Garita, no lo recibió y su teléfono dejó de reportar. | Si es un error, llame a su supervisor. (en pantalla) | Lo mismo |
| *Ya había recibido* | | | |
| Beto la releva | Beto recibió Garita a las 2:20 PM. | Usted queda libre. | Su turno en Portón sigue…: vuelva y reciba ese puesto. |
| Entrega | Entregó Garita a las 2:20 PM. | (sin aviso: lo hizo él) En pantalla: Nadie ha recibido Garita todavía: usted responde por el puesto y sus implementos hasta que otro guarda lo reciba. Si necesita irse, llame a su supervisor. | En pantalla: Su turno en Portón sigue…: vuelva y reciba ese puesto. |
| La administración lo cierra | Su turno en Garita se cerró a las 2:20 PM. | Si es un error, llame a su supervisor. | Su turno en Portón sigue…: vuelva y reciba ese puesto. |
| El sistema lo libera | No entregó Garita y su teléfono dejó de reportar. Se cerró a las … | Si es un error, llame a su supervisor. (en pantalla) | Lo mismo |

**Las tres tablas.** Se generan con un guion y entran como pruebas (C274 a C276). Lo que la persona debe leer sale de los hechos simulados, no de la función que se prueba. Lo que la app o la base no dejan hacer no se cuenta como situación. Para saber que sirven, se corrieron también contra la versión anterior y contra una falla puesta a propósito: las dos caen.

| Tabla | Qué combina | Miradas | Fallas | La versión anterior |
|---|---|---|---|---|
| 1. Qué lee la persona | Su turno (8 formas) × cómo dejó su puesto (5) × quién está ahora ahí (4) × la cobertura y cómo terminó (18: también con el registro del relevo entrando tarde, y con dos envíos al mismo puesto), y otra vez después de que su puesto cambia de manos | 3.556 | 0 | 1.671 fallas en 3.516 |
| 2. Lo que se avisa contra lo que pasa | Cada cambio de la administración × cómo está quien cubre (7 formas) × guarda o supervisor × con otra persona en camino o no. Pide el aviso, hace el cambio y compara persona por persona | 256 | 0 | No distinguía el cambio |
| 3. A qué puesto va | 0, 1 o 2 puestos × el turno dice cuál o no × qué se elige × guarda o supervisor × teléfono de antes × qué elige al llegar × se crean puestos en el camino. Mira en qué puesto cuenta y de qué color está la alerta | 94 | 0 | Quien llegaba no contaba en ninguno |

En la tabla de formas de terminar, si Portón ya tiene a otro, en vez de "vuelva y reciba" dice "Juan está en ese puesto… Llame a su supervisor antes de volver". Donde Juan llama a su supervisor, un supervisor llama a la administración; y si iba en camino y otro recibió o mandaron a otro, el supervisor lee "Usted queda libre", porque él sigue su ruta. En un sitio sin puestos creados dice lo mismo con el nombre del sitio. La hora en que otro recibió es la del momento en que lo tocó en su teléfono, no la de cuando entró el registro: si recibió sin señal a las 2:20 y entró a las 2:50, todos leen 2:20.

**Candados.** Quien se mueve toca dos estancias: la suya en el puesto que deja y la de quien releva. En el prototipo, dos guardas que se cambiaban de puesto a la vez daban "deadlock detected" en 13 de 25 vueltas. Con la regla "nadie toca una estancia sin tener su puesto", tomando de una vez el puesto al que va y el puesto donde está, en el orden del PR 225: 0 errores en 200 vueltas de 8 cruces distintos. La prueba que ya existe y cruza todas las puertas entre sí (`supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh`, 694 parejas) también da 0 choques con el prototipo. Editar un turno ya no toca ninguna estancia, así que no necesita candado nuevo (C240 a C242 y C259).

**Lo que cuesta.** Los relojes que corren cada minuto, con 150 sitios a la vez y puestos cubiertos, en la misma máquina: hoy 10,9 segundos en total; con esta etapa, 7,6. Bajan `private.relief_tick` (de 5,1 a 3,2) y `private.shift_end_tick` (de 4,1 a 1,9). Suben `private.cover_alert_tick` y `private.cover_arrival_tick` (de 0,25 a 0,57 cada uno) y `private.post_release_tick` (de 1,0 a 1,3).

## Qué se borra

- `private.post_occupants`: la reemplaza `private.post_guards`.
- `private.post_holders`: la reemplaza `private.post_guards`, o su lista por sitio `private.site_guards`.
- Dentro de `private.post_guards`: la deducción desde las tres fuentes.
- Dentro de `private.post_empty`: la búsqueda propia de quién fue el último y por qué salió.
- Dentro de `private.relief_check`, `private.duty_end`, `private.close_duty_on_deactivation`, `private.photo_duty`, `private.patrol_record` y `private.submit_handover_do`: la búsqueda propia de "su última acta".
- Dentro de `private.patrol_people`: la suma propia de quien recibió más quien cubre.
- Dentro de `private.shift_double`: la lectura propia de los cierres.
- Dentro de `private.post_guard_back`: la frase buscada en el texto.
- El texto escrito a mano en `private.cover_release`, `private.cover_end_without_site`, `private.handover_displace`, `private.shift_cover_do`, `private.cover_alert_tick`, `private.cover_keep` y `public.duty_close_by_admin` para la persona que deja el puesto: lo da `private.guard_next`.
- Dentro de `private.guard_next`: la lista de motivos que daban el turno por cumplido.
- El texto y la condición escritos en `private.trg_site_post_deactivate`, `private.trg_guard_site_keep_post`, `private.trg_supervisor_site_keep_post`, `private.trg_site_off_keep_post` y `private.cover_end_without_site`: los da `private.site_change_effect`.
- El cálculo del puesto y de la hora de una cobertura desde el turno, en las funciones de cobertura de la tabla de abajo: leen lo que se escribió con el envío.
- La condición repetida "no hay otro envío después" de `private.guard_covering`, `private.cover_arrival_tick` y `private.shift_cover_do`: la contesta `private.cover_open`.
- En la app, la frase propia de la franja "Ya no tiene el puesto" (`lib/screens/guard/guard_ui.dart`, `shift_rules.dart`): pinta lo que manda el servidor.
- En la app, `site_board.dart` y `site_detail.dart`: "tiene puestos y no hay nadie, entonces falta guarda", decidido cinco veces en la pantalla.

**Esperan a la etapa 2, porque otras funciones vivas todavía las usan:** `post_cover`, `post_held_since`, `cover_gap_text`, `guard_covering`, `cover_relieved_by`, `is_relief_for`, `cover_excess` y el turno "Cobertura". Ese turno se va solo junto con lo que protege hoy: el sitio del SOS de quien va en camino, no mandar a la misma persona a dos sitios, no dejar solo su puesto a quien lo cuida, y que un puesto con alguien enviado pida guarda. `post_cover` y `post_held_since` quedan en esta etapa como lectoras de una línea: ya no deciden nada.

## Qué más cambia

**Se crea**
- Tabla `public.post_stays` y sus índices, con RLS encendido y sin ningún permiso: nadie de la app la lee ni la escribe.
- `private.post_enter`, `private.post_leave`, `private.post_move_lock` y `private.post_stay_write`.
- `private.site_guards`: la respuesta de la dueña para todos los puestos de un sitio, con quién está y quién lo tiene a cargo.
- Lectoras de una línea sobre la estancia, para que nadie lea la tabla por su cuenta: `private.post_held_at` (¿lo tenía a tal hora?), `private.guard_on_post` (¿su teléfono debe reportar?).
- `private.guard_next`, y sus dos piezas: `private.guard_last_exit` (lo último que dejó, solo el hecho) y `private.guard_next_say` (el texto de un aviso).
- Nada para "a quién llamar" ni para la tarjeta de "Ya no vaya": son del PR 226.
- `private.cover_post` y las columnas `cover_post_id` y `cover_ends_at` de `shift_events`, con sus dos índices. La migración las llena para lo que ya existe.
- `private.beat_at` y la columna `guard_presence.seen_at`.
- `private.site_change_effect` y `public.site_covers`: qué le hace un cambio a cada persona que cubre o va a cubrir en un sitio, con su frase. La segunda es la puerta para la app. Solo súper admin, administrador y supervisor que ven ese sitio.
- `private.site_post_pick` (el puesto elegido vale si es de ese sitio y está activo) y `private.cover_unplaced` (quien llegó a un sitio con puestos y falta decir a cuál).
- `private.post_uncovered`: ¿le falta guarda ahora? La usa `public.supervisor_overview`.
- `private.beats_cut`: desde cuándo reporta un teléfono sin cortes. Sale de dentro de `private.beats_steady`.
- `private.reception_limit`: las 14 horas, que estaban escritas en un solo lugar pero sin nombre.
- Disparadores `a_post_stay` en `post_handovers`, `post_holder_ends` y `shift_events` (solo llegada y fin de cobertura). Ninguno en `shifts`, `guard_sites` ni `site_posts`: el plan no escribe estancias.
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
| `private.cover_release`, `private.cover_end_without_site`, `private.handover_displace`, `private.shift_cover_do`, `private.cover_alert_tick`, `private.cover_keep`, `public.duty_close_by_admin`, `private.cover_not_yours` | Lo que se le dice a la persona sale de `private.guard_next`. A quién más se le avisa, igual que hoy |
| `public.my_cover_off` (del PR 226) | El título, qué pasó y qué le toca salen de `private.guard_next`. La tarjeta, el botón y cerrarla no cambian |
| `private.cover_not_yours` | Si el puesto tiene a alguien ahí, lo dice primero, con su nombre, de `private.post_guards` |
| `public.guard_context` | Manda `next`, la respuesta de `private.guard_next`. `public.guard_duty_ended` queda como está para el APK de antes y se borra cuando ninguno la use |
| `private.my_covers`, `private.post_on_way`, `private.cover_on_way`, `private.guard_covering`, `private.cover_arrive_lock`, `private.cover_arrive_do`, `private.cover_fills_post`, `private.cover_link`, `private.cover_stand_down`, `private.cover_was_first`, `private.cover_relieved_by`, `private.cover_arrival_due`, `private.cover_arrival_tick`, `private.guard_turn_site`, `public.cover_cant_arrive`, `public.shift_cover_leave`, `public.shift_cover_arrive` | El sitio, el puesto y la hora de fin son los del envío, no los del turno de ahora |
| `private.cover_open` | Un envío posterior lo reemplaza si es **al mismo puesto**. Si el turno pasó a otro puesto y mandan a alguien ahí, son dos idas distintas |
| `private.shift_cover_do`, `public.site_cover_open` | La hora "hasta" se guarda antes de anotar el envío, para que el envío la lleve. Mismo resultado |
| `private.trg_site_post_deactivate`, `private.trg_guard_site_keep_post`, `private.trg_supervisor_site_keep_post`, `private.trg_site_off_keep_post`, `private.cover_end_without_site` | Qué se rechaza, qué termina y con qué texto lo contesta `private.site_change_effect`. Rechazan lo mismo que hoy, más quitar un puesto si alguien va en camino a él |
| `private.shift_cover_do`, `public.shift_cover` | Reciben `p_post`, opcional: a qué puesto va. En un sitio de varios puestos, si el turno no dice cuál y no se eligió, no se manda y se contesta con los nombres. `public.site_cover_open` ya lo recibía |
| `public.shift_cover_arrive`, `private.cover_arrive_do` | Reciben `p_post`, opcional: en qué puesto está, solo si el viaje no lo decía. Nadie llega a un puesto desconocido: la llegada automática por GPS tampoco |
| `private.cover_link` | La alerta de un turno que no decía su puesto queda con el que se eligió al mandar |
| `private.guard_turn_site` | Lo que reporta el teléfono es del sitio donde la persona **está**. Hoy, de quien cubre otro sitio durante su propio turno, es del sitio de su turno |
| `public.guard_beat`, `public.guard_beat_ticket`, `private.guard_beat_store`, `private.cover_beat_store`, `private.power_clean` | Reciben `p_clock` y piden la hora a `private.beat_at`. El parámetro es opcional: el APK de antes sigue entrando |

**La app** (`lib/update/update_gate.dart` por la versión mínima, `lib/screens/guard/`, `lib/screens/admin/admin_shifts.dart`, `lib/screens/sites/guard_assign.dart`, `lib/screens/sites/site_form.dart`, `lib/screens/supervisor/site_board.dart`, `lib/screens/sites/site_detail.dart`, `lib/screens/supervisor/cover_beat.dart`, `lib/screens/guard/guard_store.dart` y `BeatSender.kt`):
- La pantalla del guarda pinta `next` (título, qué pasó y qué le toca) en la misma tarjeta que trae el PR 226, no en otra. Si tiene un puesto a cargo no muestra la franja. `next.lost` le dice al teléfono qué puesto debe soltar de lo que tenía guardado.
- Las tres pantallas de administración le dicen a `public.site_covers` qué cambio van a guardar y muestran lo que contesta.
- Al mandar a alguien (`lib/screens/supervisor/shift_cover.dart`), si el sitio tiene varios puestos y el turno no dice cuál, sale "¿A qué puesto va?" con la lista. Al tocar "Llegué", si falta, sale "¿En qué puesto está?".
- La tarjeta y la ficha pintan `uncovered` en vez de deducirlo.
- Los tres caminos que mandan reportes (servicio de Android, app abierta y cobertura) mandan `p_clock`. Un reporte guardado conserva el contador del momento en que se tomó y calcula cuánto pasó cada vez que se intenta enviar.
- El teléfono sigue reportando si el servidor dice que está cubriendo. Por eso esta etapa **lleva APK nuevo**.

**Siguen igual:** `private.patrol_tick`, `private.shift_end_tick`, y lo que hacen "Llegué", "Me voy", mandar a cubrir, "No puedo llegar" y los relojes de cobertura: a quién avisan, cuándo suenan y qué guardan.

### A quién le toca cada función que lee estos hechos

Esta lista sale de un guion sobre la base, que sigue toda la cadena de llamadas; no está hecha a mano. Encontró **76 funciones** que leen actas, cierres, llegadas, reportes o la estancia, y **215** que las usan directa o indirectamente. Falla si una no tiene destino, y así entra en `supabase/tests/una_regla_un_dueno.sql` (C245).

| Qué pregunta | Funciones |
|---|---|
| DUEÑA y puertas | `post_guards`, `post_enter`, `post_leave`, `post_move_lock`, `post_stay_write` |
| DUEÑA de qué le toca ahora | `guard_next`, `guard_last_exit` |
| Pregunta si lo TIENE, o dónde está (estancia) | `guard_turn_site`, `cover_unplaced`, `guard_post_held`, `guard_duty_posts`, `guard_on_post`, `post_held_since`, `post_held_at`, `shift_double`, `duty_end`, `close_duty_on_deactivation`, `cover_arrive_lock`, `post_release_tick` |
| Pregunta cuándo se fue el último, o si alguna vez hubo alguien | `post_empty`, `post_no_shift`, `post_manned_since` |
| Historia: qué pasó, no quién está | `case_admin_closed`, `duty_fault_case`, `guard_duty_lost`, `public.guard_duty_ended`, `shift_end_close`, `cover_was_first`, `handover_displace`, `patrol_tick`, `submit_handover_do`, `public.record_handover`, `public.rotate_post`, `public.duty_close_by_admin`, `public.guard_context`, `cover_release` |
| Compromiso de cubrir: a quién mandaron y si va, llegó o terminó (etapa 2) | `cover_alert_sync`, `cover_alert_tick`, `cover_arrival_due`, `cover_arrival_tick`, `cover_arrive_do`, `cover_arrived_alerts`, `cover_arrived_apply`, `cover_end_without_site`, `cover_keep`, `cover_leave`, `cover_not_yours`, `cover_on_way`, `cover_open`, `cover_relieved_by`, `cover_stand_down`, `guard_covering`, `my_covers`, `post_on_way`, `shift_cover_do`, `shift_facts`, `shift_state_name`, `site_punctuality`, `public.alert_contacts`, `public.cover_cant_arrive`, `public.shift_cover_arrive` |
| Dónde está el teléfono de una persona, no quién tiene el puesto | `guard_beat_store`, `cover_beat_store`, `cover_presence_set`, `monitor_on_duty`, `panic_create`, `panic_ring`, `post_guard_back`, `presence_check`, `presence_tick`, `public.alert_guard_location`, `public.duty_close_preview`, `public.guard_app_info`, `public.monitor_beat`, `public.panic_coming`, `public.site_guard_presence` |

Solo las cuatro primeras filas pueden leer `public.post_stays`. Ninguna de las demás decide quién está.

**Orden:** se programa encima de los PR 225, 237, el del número de caso y el 226, partiendo de la versión que dejen de `cover_arrive_lock`, `submit_handover_do`, `rotate_post`, `duty_end` y `post_guard_back`.

## Qué cambia para cada persona

Sale de correr **119 casos con las funciones de hoy y con las nuevas, minuto a minuto, con todos los relojes**, y comparar lo que ve cada rol en sus pantallas, a quién le vibra, y las alertas, avisos, rondas, fotos, turnos y errores que quedan. Un guion le pone nombre a cada diferencia y falla si queda una suelta: **2.312 diferencias, ninguna sin nombre**. Los renglones 8, 14 y 15 salen además de las 210 corridas de administración, el 18 y el 19 de las tres tablas, el 16 de las de reloj, y el 17 de su propia corrida.

| # | Quién lo nota | Ejemplo | Hoy | Con esta etapa |
|---|---|---|---|---|
| 1 | Supervisor, monitoreo y administración, en la tarjeta de Sitios y el tablero | Ana se fue callada a las 13:50 y Sahir llega a cubrir a las 14:30 | A las 14:10 dice "Ana" con la roja sonando. A las 14:30 sigue diciendo "Ana" | A las 14:10 dice 0. A las 14:30 dice "Sahir" |
| 2 | Juan, enviado a cubrir, que ya llegó | Ana toca SOS en el otro puesto del sitio. Sahir le pide una foto | No le vibra. "Ese guarda no está de turno en este sitio ahora" | Le vibra. Le llega la foto pedida, y si no la manda queda "Solicitud de foto sin respuesta" |
| 3 | Juan, el mismo | Tiene la app cerrada mientras cubre | El servidor le dice a su teléfono que no está en ningún puesto, y el servicio se apaga (leído en el código, sin ver en un teléfono) | Le dice que sí, y sigue reportando |
| 4 | Juan, y Sahir | En un sitio con rondas sin zonas, a Juan le toca la ronda de 14:30 y marca 1 de 2 puntos | La ronda se cancela sola al minuto. Nadie sabe que faltó | Es su ronda: le avisa a la mitad, y si no la termina sale "Ronda incompleta" al supervisor |
| 5 | Supervisor y monitoreo | Ana se fue a las 13:50 sin entregar. A las 14:20 entra un reporte que su teléfono había guardado a las 13:40 | Se da por presente, y le dice a Sahir "Ana sigue en el puesto" | Sigue vacío y la roja sigue. Con el APK de antes, como hoy |
| 6 | Supervisor, monitoreo y administración | Eva cuida Portón y la mandan a cubrir Garita; llega a las 14:10 sin entregar Portón | Portón no suena: Eva sale en los dos | A las 14:15 suena: "Portón: Eva fue a cubrir otro puesto a las 2:10 PM y no entregó este" |
| 7 | Eva, y cualquiera que deja un puesto o ya no va a uno | Eva cubre Garita, la recibe, y Beto la releva a las 14:30. Su turno en Portón sigue hasta las 18:00. En otro caso, Juan ya recibió Portón | "Ya no tiene el puesto… Abra la app para recibir otro puesto o llamar a su supervisor". Si no había recibido: "queda libre" | "Beto recibió Garita a las 2:30 PM. Su turno en Portón sigue hasta las 6:00 PM: vuelva y reciba ese puesto". Si Juan está ahí: "…pero Juan está en ese puesto desde las 2:20 PM. Llame a su supervisor antes de volver". Lo mismo en el aviso y en su pantalla |
| 8 | Quien cubre, supervisor, monitoreo y administración | Beto no vino y Sahir cubre Garita desde las 14:10. A las 14:20 la administración le pasa ese turno a Leo, o cambia el puesto fijo de Beto a Portón, o agrega otro puesto al sitio | Garita queda sin nadie en la tarjeta con Sahir ahí; según el caso suena roja en Garita, o Sahir aparece en Portón, donde no está. Nadie avisa a nadie | Sahir sigue en Garita hasta que lo releven o se vaya. Antes de guardar, la pantalla dice: "Sahir está cubriendo Garita y sigue ahí…". Si el plan nuevo pide guarda en Portón, suena Portón, que es la verdad |
| 9 | Supervisor y administración, solo en puestos con cupo de dos | Leo entrega a las 14:00, Ana sigue pasada su hora y Beto no llega | Un aviso amarillo: "No entregó el puesto" | "El relevo no llegó" al supervisor para que decida, y si nadie decide en 1 hora pasa a roja, igual que en los puestos de uno. **Hoy ningún puesto real tiene cupo de dos** |
| 10 | Supervisor y administración | Juan recibió sin turno cargado y ya van 14 horas | Roja: "no reporta desde las 2:00 AM. Nadie tiene el puesto", con Juan ahí y reportando | La misma roja a la misma hora, pero dice la verdad y qué hacer |
| 11 | Quien lee el caso | La administración cerró a Ana a las 12:30 y a las 12:45 entra un cambio de puesto que ella hizo a las 12:25 | "Ana recibió otro puesto a las 12:45 y no entregó este" | "Cerrado por admin" con su motivo |
| 12 | Juan, con la cuenta desactivada mientras cubría | Su teléfono pide las rondas | Todavía se las da | "No autorizado", y la app lo saca como a cualquier cuenta desactivada |
| 13 | Supervisor, monitoreo y administración, en la tarjeta y la ficha del sitio. No suena ni antes ni después | Un sitio con Garita y Portón de 7 AM a 7 PM. A las 10 PM no hay nadie. A las 10 AM Ana está en Garita y nadie en Portón | A las 10 PM: naranja "Sin guarda de turno". A las 10 AM: nada, porque hay alguien en el sitio | A las 10 PM: "Fuera de horario", sin naranja. A las 10 AM: naranja "Portón sin guarda" |
| 14 | Juan, y Sahir, en camino a cubrir | Juan va a Garita y a las 14:20 la administración cambia el puesto de ese turno a Portón | Al tocar "Llegué" en Garita queda anotado en Portón, y Garita sigue en rojo | Llega a Garita, a donde lo mandaron, y cuenta ahí |
| 15 | Administración | Juan va en camino a Garita y quitan ese puesto de la ficha del sitio | Se guarda, y Juan llega a un puesto que ya no existe | No se guarda: "Juan va en camino a cubrir «Garita». Cancele ese turno (se le avisa que ya no vaya) o espere a que llegue otro guarda, y después quite el puesto." |
| 16 | Supervisor, monitoreo y administración | Sahir cubre Garita y su teléfono está 35 min atrasado | A los 30 min suena roja con él ahí | No suena. Un teléfono con la hora mal, atrasada o adelantada, no quita ni pone a nadie |
| 17 | Pedro, un guarda que iba y lo cambiaron por Juan | Mandan a Juan en lugar de Pedro. Juan ya recibió Garita, y Pedro llega y toca "Llegué" | "Ahora Garita le toca a Juan: usted ya no tiene que ir. Llame a su supervisor…" | "Garita ya tiene guarda: Juan. Llame a su supervisor…". Si Garita sigue vacía, puede recibirla, como hoy, y a Juan le sale "Ya no vaya a Garita… Llame a su supervisor" |
| 18 | Supervisor, monitoreo y administración, al mandar a alguien. **Decidido por Claude, Isaac lo ve antes de fusionar** | Un sitio con Garita y Portón. El turno de Beto no dice qué puesto, y mandan a Juan a cubrirlo | Se manda. Al llegar, Juan no cuenta en ningún puesto y sigue sonando la roja, hasta que alguien le pone a Beto un puesto fijo | La pantalla pregunta "¿A qué puesto va?" y no lo manda sin contestar. Juan llega y cuenta en ese puesto. Un paso más, solo en ese caso. No cambia quién puede mandar ni a quién le suena |
| 19 | Supervisor, monitoreo y administración | Eva tiene turno en el Sitio 1 y la mandan a cubrir Garita en el Sitio 2. Llega y sigue ahí | A los 30 min suena "Puesto sin guarda" en el Sitio 2 con ella ahí | No suena |

**Lo que no cambia, comprobado en los mismos casos:** a quien está en turno sin señal le vibra el SOS; a quien salió del sitio le siguen llegando el SOS, su ronda y su foto; "Ronda no hecha" y "Ronda incompleta"; los tiempos de todas las alertas; quién puede recibir, entregar, mandar y cubrir.

## Mensajes que verá cada rol

| Quién | Cuándo | Qué dice |
|---|---|---|
| Eva, en su pantalla | Llegó a cubrir Garita teniendo Portón | **Ya no tiene Portón.** Llegó a cubrir Garita a las 2:10 PM. Una persona solo puede tener un puesto, así que Portón ya no está a su cargo y su supervisor ya lo sabe. Ahora reciba Garita. |
| Quien deja un puesto o ya no va a uno, en su pantalla y en el aviso | Todas las formas de la tabla "Todas las formas de terminar una cobertura" | El texto de esa tabla: qué pasó, y qué le toca ahora. Título: **Ya no vaya a Garita**, **Garita ya tiene guarda**, **Ya no tiene Garita**, **Usted ya no cubre Garita**, **Su ida a cubrir Garita ya no cuenta** o **La administración cerró su turno** |
| Quien ya no va, y toca "Llegué" | El puesto ya tiene a alguien ahí | Usted no está cubriendo este turno. **Garita, (sitio) ya tiene guarda: Juan.** Llame a su supervisor para recibir nuevas instrucciones. |
| Administración y supervisor, antes de guardar un turno, la lista de guardas o la ficha del sitio | El cambio no toca a quien cubre | **Sahir está cubriendo Garita** y sigue ahí hasta que otro guarda reciba el puesto o se vaya. Este cambio no lo mueve. · **Juan va en camino a cubrir Garita** y sigue hacia allá. Este cambio no lo detiene; para que ya no vaya, cancele el turno que cubre o mande a otra persona. |
| Los mismos | El cambio la termina | **Juan va en camino a cubrir Garita.** Si guarda, ya no irá: el sistema le avisa que no vaya y el puesto queda sin nadie en camino. |
| Los mismos | Llegó, pero se fue o calló | **Juan llegó a cubrir Garita, pero no consta ahí desde las 2:15 PM.** Si guarda, su cobertura termina y el sistema le avisa. · Si el cambio no la toca: Este cambio no toca su cobertura. |
| Los mismos | Quitarle el sitio a quien cubre ahí | Juan llegó a cubrir Garita. No se le puede quitar el sitio mientras cubre ese puesto. Espere a que otro guarda reciba el puesto, o a que lo reciba él y cierre su turno. |
| Los mismos | Quitarle el sitio, o apagarlo, con quien lo recibió | Beto recibió Garita y no consta ahí desde las 2:15 PM. Cámbielo de puesto o cierre su turno primero. (al apagar: Cierre su turno antes de apagar el sitio.) |
| Supervisor, monitoreo y administración, al mandar a alguien | El sitio tiene varios puestos y el turno no dice cuál | El sitio (nombre) tiene varios puestos y este turno no dice cuál. Elija a qué puesto va: Garita, Portón. |
| Los mismos | Eligen un puesto que no es el del turno | Este turno es de Garita. Para mandar a alguien a otro puesto, hágalo desde la alerta de ese puesto. |
| Quien llega a cubrir | Su viaje no decía el puesto | Este sitio tiene varios puestos. Elija en cuál está: Garita, Portón. |
| Quien ya llegó y no lo ha dicho, en su pantalla | Lo mismo | Llegó a cubrir (sitio) y falta decir en qué puesto está: toque «Llegué» y elija su puesto. |
| Administración, al guardar la ficha del sitio | Quitan el puesto al que alguien va | Juan va en camino a cubrir «Garita». Cancele ese turno (se le avisa que ya no vaya) o espere a que llegue otro guarda, y después quite el puesto. |
| Supervisor, monitoreo y administración (roja) | Eva se fue a cubrir otro puesto | Portón: Eva fue a cubrir otro puesto a las 2:10 PM y no entregó este. Nadie tiene el puesto. |
| Los mismos (roja) | 14 horas sin turno cargado | Garita: Juan recibió el puesto (15/10 12:00 PM) y no tiene un turno cargado. Después de 14 horas el sistema ya no cuenta su teléfono, y puede que siga ahí. Llámelo: si sigue, cárguele el turno y pídale que reciba otra vez; si no, mande a alguien. |
| Supervisor, monitoreo y administración, en la tarjeta y la ficha del sitio | Un puesto pide guarda a esta hora y no la tiene | **Portón sin guarda.** |
| Los mismos | No hay nadie y ningún puesto pide guarda a esta hora | **Fuera de horario.** A esta hora ningún puesto necesita guarda. |
| Los mismos, en el caso | El sistema libera ese puesto | El sistema liberó el puesto: Juan lo recibió a las …, nunca lo entregó y no tiene un turno cargado, así que el sistema dejó de contar su teléfono. Puede que siga ahí. |
| Juan, en su pantalla | Lo mismo | **Su puesto se cerró: no tiene un turno cargado.** Recibió Garita y pasaron las horas del puesto sin un turno cargado: el sistema ya no cuenta su teléfono. Si sigue en el puesto, no se vaya: llame a su supervisor para que le cargue el turno y después reciba Garita otra vez. |

Ningún error técnico llega a la pantalla: lo que la base rechaza en estos caminos trae uno de estos textos, y la app muestra ese texto y no el código. Los demás mensajes quedan como están.

## Límites que quedan

- **Las actas que entran tarde siguen como hoy.** Eva recibió Portón a las 12:00 sin señal y llegó a cubrir Garita a las 14:10. A las 14:20 entra el aviso de las 12:00 y la pasa a Portón. Lo resuelve la etapa 2.
- **Sin turno cargado, a las 14 horas el sistema deja de recibir los reportes** de quien está, como hoy, y puede sonar una roja con la persona ahí (C233). Yerra hacia una alarma de más, y ahora el mensaje lo dice. Con el turno cargado no pasa. Se resuelve al poder cargar turnos de varios días, en su propio diseño.
- **Con el APK de antes**, Eva no ve "Ya no tiene Portón", y mientras tenga la app abierta su teléfono deja de reportar hasta que reciba Garita: a los 30 min sonaría la roja. Hoy sí reporta. Con el nuevo no pasa. Por eso el mismo PR sube la versión mínima (`docs/estabilidad.md`), que obliga a actualizar, pero nunca bloquea un pánico ni a un guarda en turno: ese actualiza al terminar. Hoy todas las empresas son de prueba.
- **Eva, ya relevada y antes de recibir Portón otra vez**, no tiene ningún puesto, así que su teléfono no reporta (hoy sí, por Portón). Portón ya está en rojo desde que lo dejó, y por eso el mensaje le dice que vuelva y reciba.
- **En un sitio sin GPS**, si el teléfono de quien se fue sin entregar vuelve a reportar en vivo, cuenta, como hoy (C234): sin ubicación no hay cómo saber desde dónde reporta. Quien entregó o fue relevado no vuelve a contar nunca (C218).
- **Reloj del teléfono:** con el APK de antes todo queda como hoy, incluida la roja falsa de un supervisor atrasado más de 30 min. La hora que escriben la bitácora, las rondas, las fotos y los incidentes no pasa por aquí: va en otro PR.
- **Un turno editado mientras alguien lo cubre** sigue diciendo "Cubierto por Sahir" en la lista de turnos, aunque ahora sea de otro puesto. La alarma no usa eso: el puesto nuevo suena y se cubre por su cuenta.
- **Con el APK o la web de antes no se puede elegir el puesto.** Quien manda a un turno sin puesto en un sitio de varios lee cuáles son y no lo puede mandar desde ese turno; desde la alerta de cada puesto sí. Lo resuelve la versión mínima, que sube en este mismo PR.
- **Quien recibió, le quitaron o le acortaron el turno, y se fue callado:** cuenta hasta 5 min después de su último reporte, como quien terminó su turno (R19). Mientras siga reportando adentro, cuenta.
- **Un puesto que se quitó con turnos cargados** sigue sonando y se puede mandar a alguien a ese turno, como hoy. Sale de "a quién le toca" y se arregla en la etapa 2.
- **Con el APK de antes**, la pantalla de quien deja un puesto sigue mostrando la frase vieja; el aviso ya llega con el texto nuevo.
- **Quien recibe sigue relevando a quien estaba, como hoy.** Isaac ya aprobó que Pedro, cambiado por Juan, no pueda entrar si Juan ya recibió (25 dic). Eso cambia quién puede recibir, así que lo decide una sola función en la etapa 2 (`private.post_may_enter`), para todos los casos a la vez. En la etapa 1 Pedro ya lee "Garita ya tiene guarda: Juan" al tocar "Llegué", pero si toca "Recibir" todavía releva a Juan. Ponerle aquí una condición solo a "Recibir" sería un parche.
- **La nota "Pedro se atrasó"** para que la administración la revise, sin ser falta, también va en la etapa 2, con la lista de lo que queda por revisar. Lo que necesita ya queda guardado hoy: a qué hora dijo que llegaba, quién lo cambió y a qué hora.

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
| C245 | Una sola respuesta | — | El guion recorre la base y saca todas las funciones que leen actas, cierres, llegadas, reportes o estancias. Cada una tiene un destino escrito; solo las dos puertas escriben en la tabla nueva y solo las cuatro primeras filas la leen. Se comprueba con dos funciones falsas: una sin destino y una que lee la tabla | `supabase/tests/una_regla_un_dueno.sql` |
| C246 | Lo que ya existe | — | Lo que ya existe entra por la misma puerta: después de migrar, rehacer la tabla desde los hechos da las mismas estancias (puesto, persona, entrada y salida al segundo) y las mismas abiertas. En el prototipo, con las 180 estancias que dejan todos los casos: 178 idénticas; en 1 cambia solo el motivo ("Me voy" por "pasó a otro puesto", porque los dos hechos son del mismo segundo); y 1 es el enviado que se fue callado, que el reloj cierra al minuto siguiente | `supabase/tests/quien_esta_en_el_puesto.sql` |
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
| C258 | Editar no mueve a nadie | — | Las 21 acciones de administración (turno: guarda, sitio, inicio, fin, puesto, cancelar, nuevo; ficha del guarda; "Guardas del sitio"; ficha del sitio: agregar, quitar, apagar), con el puesto escrito en el turno y con puesto fijo. Juan o Sahir ya llegó, o Juan ya recibió: sigue contando en Garita y no suena roja en Garita. Va en camino: llega y cuenta en Garita, o deja de ir por un cierre expreso y le llega su aviso | `supabase/tests/cubrir_por_puesto.sql` |
| C259 | Editar a la vez que alguien se mueve | — | Editan el turno cubierto en el mismo instante en que otro recibe el puesto nuevo, otro recibe Garita, quien cubre recibe, o quien va llega: ningún error técnico y nadie en dos puestos | `supabase/tests/dos_conexiones/moverse_a_la_vez.sh` |
| C260 | Eva y su teléfono | — | Eva tiene Portón y llega a cubrir Garita: el servidor le contesta a su teléfono que sí está en un puesto, y su pantalla dice que ya no tiene Portón. Beto recibe Garita: el aviso y la pantalla dicen que su turno en Portón sigue y que vuelva. Si Juan ya recibió Portón: que llame antes de volver. Si ya se le acabó el turno: que queda libre | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C261 | 14 horas | — | Juan recibió sin turno cargado: a las 14 horas la roja, el caso y su pantalla dicen los textos de la tabla de mensajes. Le cargan el turno, vuelve a recibir y la roja se cierra | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C262 | Entregar sin haber recibido | — | Juan llegó a cubrir, nunca recibió y registra Entregar en ese puesto: deja de estar, como hoy | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C263 | Turno doble | — | Ana termina a las 14:00 y tiene otro turno a las 14:00 en el mismo puesto: sigue a cargo sin volver a recibir, como hoy | `supabase/tests/turno_doble_y_supervisor_cubre.sql` |
| C264 | Volvió quien se había ido | — | Ana salió, sonó la roja y volvió: si su teléfono reportaba, se resuelve al entrar; si había callado, cuando reporta con regularidad. Un reporte atrasado no la resuelve | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C265 | Todas las pantallas | — | La tarjeta de Sitios nombra a los mismos que la dueña, cada 20 minutos de los 119 casos. En el prototipo: 1.468 miradas, 0 contradicciones; con las funciones de hoy, 112, en 51 casos | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C266 | Fuera de horario | — | Garita y Portón piden guarda de 7 AM a 7 PM. A las 10 PM, sin nadie: no falta guarda en ninguno y la tarjeta y la ficha no salen en naranja. A las 10 AM, sin nadie: faltan los dos. Con Ana en Garita: falta solo Portón | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C267 | Todas las formas de terminar | — | Cada renglón de la tabla "Todas las formas de terminar una cobertura", para Juan sin turno, Eva con turno en Portón, y Sahir: el texto del aviso es el mismo que el de la pantalla, nunca vacío, y dice qué pasó y qué le toca. También en un sitio sin puestos. Beto recibió sin señal a las 14:20 y el registro entra a las 14:50: los tres textos dicen 2:20 PM | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C268 | Quitar el puesto al que alguien va | — | Juan va en camino a Garita y quitan Garita de la ficha: se rechaza y dice qué hacer. Cancelan el turno: a Juan le llega el aviso y ya se puede quitar | `supabase/tests/cubrir_por_puesto.sql` |
| C269 | Reloj del teléfono | — | Teléfono atrasado 8, 25 y 35 min, y adelantado 10 y 60, para un guarda que cubre, un supervisor que cubre y una guarda que sigue pasada su hora: cuentan mientras reportan y suena cuando de verdad se van. Con el APK de antes, lo mismo que hoy en cada uno | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C270 | Reporte guardado | — | Un reporte tomado a las 13:40 entra a las 14:20, con el reloj bien, atrasado y adelantado: la persona se da por vista a las 13:40 y la roja sigue. Los apagones y "dormido desde" que trae se corrigen con la misma diferencia | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C271 | El aviso antes de guardar | — | Sahir cubre Garita y Juan va a Portón: site_covers devuelve a los dos con su frase al administrador y al supervisor del sitio. A un guarda y a otra empresa los rechaza | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C272 | Pedro, cambiado por Juan | — | Mandan a Juan en lugar de Pedro. Juan ya recibió, o ya llegó, y Pedro toca Llegué: se rechaza y lee "Garita, (sitio) ya tiene guarda: Juan. Llame a su supervisor…". Juan todavía viene y Pedro recibe Garita vacía: entra, y a Juan le llega "Ya no vaya a Garita" con a quién llamar | `supabase/tests/quien_va_en_camino.sql` |
| C273 | A quién llamar | — | Un guarda en un sitio con supervisor con teléfono, sin supervisor, y con supervisor sin teléfono; un supervisor; un administrador: el texto nombra a su supervisor o a la administración, y al administrador le dice que queda libre. Ningún mensaje sale vacío | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C274 | Tabla 1: qué lee cada quien | — | Las 3.556 miradas de la primera tabla. Falla si alguien lee "queda libre" con su turno corriendo, "vuelva y reciba" con el puesto ocupado, o un texto que no corresponde a cómo están las cosas | `supabase/tests/quien_esta_tablas.sql` |
| C275 | Tabla 2: lo que se avisa es lo que pasa | — | Los 256 casos de la segunda: se pide el aviso, se hace el cambio, y cada persona termina como se dijo. Si la base lo rechaza, el motivo es el mismo texto | `supabase/tests/quien_esta_tablas.sql` |
| C276 | Tabla 3: a qué puesto va | — | Los 94 casos de la tercera: quien llega cuenta en el puesto elegido y en ninguno más, la alerta va de "en camino" a "cubierto", y no hay roja falsa ni con el puesto fijo cambiado después | `supabase/tests/quien_esta_tablas.sql` |
| C277 | Eva, por las tres formas | — | Eva deja Portón entregando, porque Juan se lo recibe, o porque la administración lo cierra, cubre Garita y Beto la releva: nunca lee "queda libre" con su turno corriendo | `supabase/tests/quien_esta_tablas.sql` |
| C278 | El turno sin puesto | — | Garita y Portón, y el turno de Beto no dice cuál. Mandar a Juan sin elegir se rechaza con los nombres. Eligiendo Garita, llega, cuenta en Garita y no suena, aunque después le pongan a Beto Portón | `supabase/tests/quien_esta_tablas.sql` |
| C279 | Cubrir otro sitio durante su turno | — | Eva tiene turno en el Sitio 1 y cubre Garita en el Sitio 2 más de 30 min reportando: cuenta ahí todo el tiempo y no suena | `supabase/tests/quien_esta_tablas.sql` |

Sin horas ("—"): dos conexiones a la vez, cómo queda la base, o lo que hace una función que usa la respuesta. Los números empiezan en C201 para no confundirse con los que ya usan otras pruebas.

## Pruebas existentes que cambian

Se corrieron las 123 pruebas existentes de base contra el prototipo: **109 pasan sin tocarlas y 14 cambian**. Las que cambian se miraron una por una. Las pruebas ya corregidas están en `/mnt/project-files/planes/regla-del-puesto/etapa-1/pruebas-corregidas/`.

| Prueba | Qué cambia |
|---|---|
| `supabase/tests/coherencia_roles.sql` | **Cambia lo que se espera.** Un guarda pasado de su hora y callado hace 40 min: la alarma ya decía "Puesto sin guarda" y la tarjeta, "1 de 2" (P5, anotada como pendiente). Ahora la tarjeta dice "0 de 2" (P1 y P2). Y P4 pedía que el teléfono y la tarjeta dijeran lo mismo: pasa a comprobar la regla nueva, *el teléfono dice qué puesto tiene a cargo; la tarjeta, quién está* |
| `supabase/tests/sin_sitio_no_hay_cobertura.sql`, `supabase/tests/quien_va_en_camino.sql`, `supabase/tests/llegada_con_qr.sql` | **Cambia el texto que se espera**: el que da `private.guard_next`, con a quién llamar, y "ya tiene guarda: (nombre)" al tocar "Llegué". La segunda, además, nombra `private.shift_cover_do` con sus parámetros, y esa función recibe uno más |
| `supabase/tests/una_regla_un_dueno.sql` | **Se achica su lista de deuda**: salen las funciones que deducían quién está por su cuenta. Se le suman C244 y C245. En la base local, que mezcla las ramas de los PR 225 y 226, otras 6 comprobaciones de este archivo ya fallan sin este cambio; se vuelve a correr cuando esos dos estén publicados |
| `supabase/tests/ajustes_del_inicio_de_turno.sql`, `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql`, `supabase/tests/turno_doble_y_supervisor_cubre.sql`, `supabase/tests/dos_conexiones/cubrir_a_la_vez.sh` | Simulan que pasa el tiempo corriendo a mano la hora del turno. La hora de la cobertura ya no se lee del turno: se corre también la que guardó el envío (`cover_ends_at`). Así pasan. La última borra a mano el puesto del turno, y se borra también en el envío |
| `supabase/tests/rondas_contrato.sql` | Ponía a un mismo guarda en dos sitios en el mismo instante, que ya no puede pasar. Con la hora en que pasa de un sitio al otro, pasa |
| `supabase/tests/una_regla_quien_tiene_el_puesto.sql` | Simulaba un teléfono callado cambiando solo la hora en que entró el reporte. Tiene que cambiar también la hora en que se hizo. Así pasa |
| `supabase/tests/la_causa_termino.sql` | Borraba a mano un acta de entrega, cosa que la app no puede hacer. Si el guarda vuelve a recibir, como en la vida real, pasa |
| `supabase/tests/cubrir_por_puesto.sql` | **Cambia lo que se espera** (renglón 18): con dos puestos solos y sin decir a cuál, K2b y K2e esperaban que se mandara a la persona sin apagar ninguna roja; ahora no se manda y se dice entre cuáles elegir. Y K4m guardaba a mano el cierre de un acta que ya no era la vigente: se reescribe con los hechos en orden |
| `supabase/tests/turno_doble_y_supervisor_cubre.sql` | Además de lo de arriba, S17 (el turno no dice puesto y el sitio tiene varios) esperaba una franja que avisara que esa cobertura no cuenta en ninguno. **Cambia**: se rechaza, y eligiendo el puesto cuenta en ese y en ninguno más |
| `supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql` | **Cambia el texto**: al querer quitarle el sitio a quien recibió hace 30 horas y no reporta, decía "Beto está en Garita". Ahora dice "Beto recibió Garita y no consta ahí desde el…". Se rechaza igual |

En `sin_sitio_no_hay_cobertura.sql`, `quien_va_en_camino.sql` y `turno_doble_y_supervisor_cubre.sql`, además, se atrasaban las horas de un solo sitio, y una misma persona quedaba llegando a un sitio antes de salir del anterior. Con las horas en orden, pasan.

Para esa corrida, un ayudante que no va en la migración volvía a calcular las estancias cuando una prueba cambiaba a mano la hora de un acta. Al programar, las pruebas usarán una sola función de apoyo para adelantar el tiempo de todos los hechos juntos.
