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

De esa misma causa salen estas fallas. Los casos C201 a C234 se corrieron con las funciones de hoy (las publicadas el 25 de diciembre, con los PR 225, 237 y 249): **se cumplen 14 de 34**.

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

**Qué se rediseñó en la cuarta versión.** La base (la estancia, una sola dueña, dos puertas, los candados, la hora del teléfono) quedó aprobada y no cambia. Las tres fallas de la tercera revisión tenían la misma causa: **se decidía por el camino que siguió la persona y no por cómo están las cosas ahora.** Se rehízo esa parte, no los tres casos:
- *Qué le toca hacer ahora.* `private.guard_next` ya no pregunta si la persona "cumplió" su turno. Mira cuatro cosas de este momento: qué puesto tiene, a cuál va, si su turno corre y quién está en su puesto. Se borró la lista de motivos que daban un turno por cumplido.
- *Qué le hace un cambio de la administración a quien cubre.* Lo decidían por separado el aviso de antes de guardar y los disparadores que aplican el cambio. Ahora lo decide una sola función, `private.site_change_effect`, y le preguntan los dos: lo que se avisa es lo que pasa.
- *A qué puesto va quien mandan.* Nadie viaja ni llega a un puesto desconocido: se elige al mandar.

**Qué se corrigió en esta quinta versión.** La cuarta revisión encontró dos fallas en lo que añadió la cuarta. Las dos son de una regla sin dueña:
- *Mandan a Juan, no llega, y no dejaba mandar a Leo.* Con un turno que no dice su puesto, quien anotaba el envío en la alerta sabía que era Garita y quien decide "¿se puede cubrir este turno?" lo volvía a buscar en el turno, que no lo dice. **A qué puesto se manda por un turno lo contesta ahora una sola función**, `private.cover_target`, y le preguntan quien rechaza, quien manda, la lista de la app y el reloj que vuelve a avisar. Y qué alertas son de ese turno lo contesta `private.cover_alerts` por el turno mismo, no por si el puesto coincide. De ahí sale también cómo corregir el puesto mal elegido.
- *Ana entregó, Beto recibió y se fue, y Ana volvía a leer "usted responde por el puesto".* Se preguntaba "¿hay alguien ahora?" y la frase dice "nadie lo ha recibido". **Hasta cuándo responde quien dejó un puesto lo contesta ahora una sola función**, `private.guard_answers`: termina una vez y no vuelve.

**Qué se rediseñó en esta sexta versión.** La quinta revisión encontró dos fallas. Ninguna se arregló con una condición más:
- *Un solo enviado apagaba las alarmas de dos puestos vacíos.* Sitio nuevo, faltan Beto (su turno no dice puesto) y Ana (Portón). Leo va por el turno de Beto a Portón, y Garita queda vacía sin que nada suene. **Causa: nadie decidía a qué puesto corresponde el guarda que falta.** Un reloj miraba el turno y no sabía el puesto; el otro miraba el puesto y no sabía de quién era la falta. Por eso una falta podía taparse, y también repetirse: al corregir lo primero salieron dos alertas por la misma falta. Ahora cada falta se anota en un solo puesto vacío y cada puesto lleva una sola falta (`private.post_gaps`; repetir lo impide la base). La escribe una sola función, `private.site_gaps`, y le preguntan los dos relojes y el envío.
- *Quien entregaba no siempre leía que respondía por el puesto.* **Causa: la pregunta "¿responde por un puesto?" se hacía solo en dos de los caminos.** Ahora `private.guard_next` la hace siempre y primero, tenga el turno que tenga, y nada de lo que sigue la tapa: su turno o su ida se dicen después, con "llame antes de moverse".

De los recorridos al azar salieron siete huecos más de esa misma pieza, cada uno corregido en su función dueña:
- *Mandar a donde ya hay guarda.* Por un turno que no dice puesto se podía elegir uno atendido, y la alerta del puesto vacío quedaba como resuelta. `private.shift_cover_refusal` lo rechaza y dice qué puestos no tienen guarda.
- *El turno termina y no llegó nadie.* En un puesto nuevo, al acabar el turno la alerta se cerraba sola con "ya no falta nadie". Ahora solo se cierra si corre algún turno, todos tienen a su guarda y ninguno de los que la abrieron terminó o fue cancelado (`private.post_guard_back`).
- *Le ponen el puesto al turno con la alerta abierta.* La alarma empezaba de cero en el otro puesto. Ahora la misma alerta pasa allá con su hora (`private.site_gaps`).
- *Acortan el turno mientras alguien va, y no llega.* El puesto quedaba en rojo y no dejaba mandar a otra persona, porque el cambio se hacía en un turno ya terminado. `private.cover_to_replace` dice ahora en qué turno se hace el cambio; si aquel terminó, se abre uno nuevo y la ida anterior se termina ahí, con su aviso.

- *Le cambian el puesto al turno, y el puesto que queda sin turno tiene horario.* Garita se callaba con "ya no falta nadie", y mientras la administración no decidiera la falta tampoco salía "Puesto sin turno programado". Ahora sigue en rojo hasta que entre alguien (`private.post_guard_back`).
- *Una regla preguntada dos veces.* `private.shift_apply` y `private.shift_cover_do` miraban las dos si se puede mandar; la primera no sabía qué puesto se había elegido y a veces rechazaba un envío bueno. Queda solo la segunda.
- *Dos personas hacia el mismo puesto callaban otro que estaba vacío.* Garita y Portón vacíos, faltan Beto y Ana, y sus turnos no dicen puesto. Leo va a Garita y se atrasa; Eva va a Portón por el turno de Beto; después mandan a Juan a Garita por ese mismo turno. Eva salía, pero Leo seguía yendo: dos hacia Garita, nadie hacia Portón, y Portón se callaba con "ya no falta nadie". **Causa: se contaban personas y no puestos.** Se corrigió en sus dos dueñas: `private.cover_to_replace` devuelve a todos los que pierden el lugar (quien iba por ese turno y quien iba a ese puesto), y `private.gap_plan` cuenta un turno lleno por puesto, vayan los que vayan: un puesto, un guarda. Al recorrerlo salió que nadie avisaba lo que se dejaba solo: ahora la pregunta lo dice antes de confirmar.

Y de las pruebas con dos personas a la vez salió una más, que **hoy ya pasa**:
- *El reloj avisa que falta alguien que acaba de recibir.* Ana recibe Garita en el mismo segundo en que corre el reloj, y queda abierta para siempre "El guarda no ha iniciado su turno: Ana". **Causa:** `private.start_tick` lee al empezar la lista de quienes faltan y avisa uno por uno sin volver a preguntar. Ahora, antes de abrir un aviso, toma el candado del sitio y pregunta otra vez, como ya hace `private.post_empty_check`. Si en ese instante alguien está recibiendo ahí, no espera ni adivina: lo mira en la próxima vuelta, un minuto después. Forzando el cruce, salía en 1 de cada 3 intentos con la primera forma de esta versión y en 1 de 30 con lo de hoy; ahora, en 0 de 68.

**Y se cambió la forma de probar, que es por lo que esto se repetía.** El juez de las tablas copiaba el orden de este documento: si el documento estaba mal, la tabla le daba la razón. Ahora juzgan **24 reglas escritas con las palabras del contrato y de Isaac**, que solo miran cómo está la base y dónde está de verdad cada persona. No saben qué pasos se dieron ni leen este diseño (ver "Los jueces"). Con la versión anterior, esas reglas atrapan solas las dos fallas de la quinta revisión; y encontraron la alerta repetida, que nadie había visto.

Todo se prueba con **cuatro tablas que un guion genera con todas las combinaciones y recorre haciendo cada acción con la función real de la app**, y con paseos al azar para lo que ninguna tabla combina (ver "Los jueces"). Así salieron, además de las fallas de las revisiones, otras que nadie había visto: la 10 de arriba; la alerta de un turno sin puesto, que se ponía roja con alguien en camino; una pantalla de antes, que con dos puestos en rojo mandaba a uno sin preguntar; los textos que a Juan, cambiado por alguien que va a otro puesto, le decían que Garita era de esa persona; la llegada por GPS, que a Juan, mandado a Garita y después a Portón, lo pasaba solo a Garita; y "Siga en Garita" a quien había salido del sitio y volvían a mandar.

**Paseos al azar.** Cada uno arma un sitio al azar (uno, dos o tres puestos, recién creado o con historia, una o dos faltas a la vez, turnos que dicen el puesto o no) y hace 18 pasos: mandan, reciben, entregan, se van, llegan, no llegan, cierran casos. Después de cada paso miran los 24 jueces. En la versión final: **300 paseos, y otros 400 en que la administración además cancela, acorta o cambia de puesto turnos que ya corren. Ninguna falla de la regla.** Quedó a la vista un límite, que hoy ya existe: el texto de una alerta dice lo que era verdad cuando se escribió. Si la alerta de Garita dice "Ana debía entrar a las 2:00 PM" y después la administración le quita el puesto a ese turno, la alerta sigue en Garita y en rojo, que es lo correcto, pero el texto no agrega "su turno no dice puesto". Por eso el juez U mira el turno como estaba al escribirse la frase. Los que habían fallado antes (los siete huecos de arriba) se repitieron con la misma semilla y ya pasan. Y a la inversa: sobre la versión de la quinta vuelta, los jueces marcan solos las dos fallas que encontró la revisión (`rev2/g5.py`).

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
| **A qué puesto se manda a alguien por un turno**: el que se elige; si no, el que dice el turno; si no lo dice, el del último envío por ese turno. Si ninguno, hay que elegir | `private.cover_target` |
| Qué alertas atiende ese envío: las del puesto a donde va y las de ese turno | `private.cover_alerts` |
| **Hasta cuándo responde por un puesto quien lo entregó**: hasta que otra persona lo toma, el puesto deja de pedir guarda, o él mismo queda a cargo de otro. Pasa una vez y no vuelve | `private.guard_answers` |
| **Qué falta es de qué puesto**: cada turno que corre y no tiene a nadie se anota en un solo puesto vacío, y cada puesto con una sola falta. Queda guardado (`private.post_gaps`) y solo lo cambia un hecho | `private.site_gaps`, la única que escribe esa lista. El reparto lo calcula `private.gap_plan`, que solo lee |
| **Entre qué puestos se puede elegir** cuando el turno no dice cuál: los activos donde no hay un guarda trabajando | `private.posts_to_pick` |
| De quién es la falta de un puesto, desde cuándo, y con qué palabras se dice | `private.post_due` |
| A qué puesto corresponde el aviso de un turno: el que dice el turno; si no, el que tiene anotado; si no, el del último envío | `private.shift_due_post` |
| Que la alerta de una falta vaya con su anotación cuando esta cambia de puesto | `private.gap_follow`. La llama solo `private.site_gaps` |
| Que una alerta de un puesto se junte con la que ya existe ahí | `private.alert_one_case`, **sin cambios** |
| Color, paso, minutos y a quién le suena una alerta | **El PR 226** (`private.alert_fact`, `private.alert_climb`, `private.alert_problem`). Aquí no se decide |
| Con qué paso sigue un caso cuando otro termina dentro de él: el más alto de los dos, con su hora, y nunca baja | `private.alert_keep_highest`. La regla es del PR 226; su código viaja en este, que es el único que la usa |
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
- El sitio tiene varios y el turno no dice cuál: la pantalla pide elegirlo antes de mandar. **Solo ofrece puestos sin guarda.** Si eligen uno donde ya hay un guarda trabajando, no se manda y se dice cuáles están sin guarda: si no, la persona viajaba a donde no hacía falta y el puesto vacío se quedaba sin alerta. A quien ya terminó su hora, o cubre mientras llega otro, sí se le puede relevar. Si no llega elegido, la base no lo acepta y contesta con los nombres. La alerta de ese turno queda con el puesto que se eligió.
- **Si hay que mandar a otro** (Juan no puede, no llegó a su hora, o lo quieren cambiar), ya no se pregunta de cero: la pantalla trae marcado el puesto del último envío y se puede cambiar.
- El sitio no tiene puestos: se cubre el sitio, como hoy.
- Si quien va llega y su viaje no tenía puesto (se crearon puestos mientras iba, o lo mandaron antes de publicar esto), "Llegué" le pide elegir en cuál está. Hasta que elige, su pantalla se lo recuerda.

**Si eligieron mal el puesto.** Por un turno va una sola persona, así que corregirlo es volver a mandar:

| Cuándo se dan cuenta | Qué hacen | Qué pasa |
|---|---|---|
| Juan va en camino a Garita y era Portón | Vuelven a mandar a Juan, a Portón | Si Garita se queda sin nadie, lo pregunta antes: "Juan ya va en camino a cubrir Garita por este mismo turno. Si hace el cambio, Garita queda sin nadie." Si no, no pregunta: no se le quita el lugar a nadie. A Juan le llega "Cambió su puesto… Siga hacia Portón". La alerta pasa a Portón |
| Lo mismo, pero mandan a Leo | Mandan a Leo a Portón | Pregunta si cambia a Juan. A Juan: "Ya no vaya… Va Leo a Portón en su lugar" |
| Juan avisó que no puede, o no llegó a su hora | Mandan a quien sea, a Garita o a Portón | Se manda sin preguntar nada más |
| Juan ya llegó a Garita y era Portón | Juan toca "Recibir" en Portón, o mandan a alguien desde la alerta de Portón | El turno ya está cubierto: no se vuelve a mandar por él. Juan cuenta donde está. Si Garita también pide guarda, suena Garita |
| El turno sí dice Garita | Mandan desde la alerta de Portón | Por ese turno no se puede: "Este turno es de Garita…" |

**Qué falta es de qué puesto.** Hace falta porque la app guarda el turno con sitio, guarda y horas, y a veces sin puesto. Con dos puestos y un turno que no dice cuál, alguien tiene que decidir dónde está el hueco. `private.site_gaps` lo hace así:

1. Cada persona que está en un puesto, o va a uno, llena **un** turno: el que vino a cubrir; si no, el suyo; si no, el que dice ese puesto; si no, uno sin puesto. Una persona nunca llena dos.
2. Los turnos que quedan no tienen a nadie. El que dice su puesto ya se sabe cuál es. Los demás se anotan en los puestos vacíos que ningún turno reclama, uno en cada uno: primero los que ya tienen su alerta abierta, después los que ya tuvieron gente, y al final por nombre.
3. **La anotación no salta.** Si el puesto anotado sigue vacío, se queda ahí. Solo la cambia un hecho: alguien recibe, entrega, lo mandan, o se edita el turno.
4. Quien va en camino por una falta sin puesto la deja anotada en el puesto a donde va, lo hayan mandado por el turno o desde la alerta del puesto. Así el aviso de los 30 minutos se junta con la alerta que ya dice quién va, en vez de abrir otra.
5. Si faltan más guardas que puestos vacíos, la falta que sobra queda sin puesto y **sigue con su propia alerta**, "El guarda no ha iniciado su turno", como hoy.

| Qué pasa | Hoy | Con esta etapa |
|---|---|---|
| Sitio nuevo, dos puestos. Falta Beto, y su turno no dice cuál | Una alerta, sin puesto | Una alerta, de Garita: "Garita: está sin guarda. Beto debía entrar a este sitio a las 2:00 PM y no ha llegado. Su turno no dice puesto." |
| Los mismos puestos, que ya tuvieron gente. Falta Beto | **Tres**: Garita, Portón y la de Beto sin puesto | Dos: una por puesto vacío. Lo de Beto queda en el historial de la de Garita |
| Faltan Beto (sin puesto) y Ana (Portón), y mandan a Leo a Portón por el turno de Beto | Queda una roja, pero dice Portón, donde está Leo | Portón cubierto por Leo. Garita en rojo |
| Faltan tres y hay dos puestos que ya tuvieron gente | Cinco | Tres: una por puesto, y la que sobra, sin puesto |

Quién hace qué con esas alertas, acordado con el PR 226 para que no quede decidido en dos lados:
- *Abren* los mismos dos relojes de hoy, `private.start_tick` y `private.post_empty_check`. Antes de abrir, le preguntan el puesto a esta dueña.
- *Junta* solo `private.alert_one_case`, sin cambios: un caso por puesto. Queda el caso más viejo, con su hora, y toma el color más grave.
- *Si la anotación cambia de puesto* (mandan a cubrir esa falta a otro, le ponen su puesto al turno, o se vacía un puesto y la falta que sobraba ya tiene dónde), `private.gap_follow` lleva la alerta con ella, con su hora y su paso, y se avisa de una vez que ahora es otro puesto (`private.alert_ring`, del 226). Si el puesto de destino ya tiene su alerta, no se mueve: sigue esa, con el paso más alto de las dos (`private.alert_keep_highest`), y la otra termina con una nota que nombra el puesto donde sigue. La falta de cada guarda queda en el caso que sigue, para que la administración la decida.
- *Nunca* se mueve la alerta de un puesto que sigue pidiendo guarda, ni la de uno donde ya entró alguien, ni mientras alguien vaya en camino a él.
- *Se cierra sola* la alerta de un puesto donde nunca ha entrado nadie solo si corre algún turno en el sitio, todos tienen a su guarda o son de otro puesto, y ninguno de los que corrían cuando nació la alerta terminó o fue cancelado. Si el turno se acabó y no llegó nadie, sigue en rojo. También sigue si el puesto tiene horario a esa hora y ya ningún turno puede ser de él. Como toda falta, queda para que la administración la decida.

**Qué le toca hacer ahora.** `private.guard_next` contesta tres cosas de una persona, siempre juntas: qué pasó (con quién y a qué hora), qué le toca, y qué puesto dejó. **La usan su pantalla y todos los avisos** que le dicen que dejó un puesto o que ya no va a uno. Sale de cómo están las cosas en ese momento, y manda la primera que se cumpla:

| Si en este momento | Se le dice |
|---|---|
| Lo último fue que lo mandaron a cubrir un puesto, y va en camino | Siga hacia Garita, Sitio: va en camino a cubrirlo |
| Tiene un puesto a cargo | Siga en Portón: ese puesto está a su cargo |
| Está cubriendo y no ha recibido | Ahora reciba Garita (al supervisor: usted sigue cubriendo Garita) |
| Llegó a un sitio con puestos y falta decir a cuál | Llegó a cubrir (sitio) y falta decir en qué puesto está: toque «Llegué» y elija su puesto |
| **Entregó un puesto y nadie lo ha recibido desde entonces**, y el puesto no ha dejado de pedir guarda. Se pregunta antes que su turno y antes que su ida | Nadie ha recibido Garita todavía: usted responde por el puesto y sus implementos hasta que otro guarda lo reciba. Después, lo que además tenga: |
| · nada más, o su turno es ahí mismo | (Su turno ahí sigue hasta las 6:00 PM.) Si necesita irse, llame a su supervisor |
| · su turno es de otro puesto, o no dice cuál | Su turno en Portón sigue hasta las 6:00 PM. Llame a su supervisor antes de moverse |
| · lo mandaron a cubrir otro puesto | Lo mandaron a cubrir Portón, Sitio. Llame a su supervisor antes de moverse |
| **Su propio turno corre** y… | |
| · le quitaron ese sitio, o está apagado | Su turno en Portón sigue hasta las 6:00 PM, pero usted no tiene asignado ese sitio. Llame a su supervisor para nuevas instrucciones |
| · el turno no dice qué puesto | …Llame a su supervisor para saber qué puesto le toca |
| · su puesto lo tiene otro | …pero Juan está en ese puesto desde las 2:20 PM. Llame a su supervisor antes de volver |
| · acaba de dejar ese mismo puesto y ya entró su relevo | Su relevo ya está en el puesto. Su turno termina a las 6:00 PM |
| · acaba de dejar ese mismo puesto y lo tiene otro | …Reciba otro puesto o llame a su supervisor |
| · la administración le cerró ese mismo puesto, o le acaba de decir que no vaya a él | …Llame a su supervisor para saber qué puesto le toca |
| · su puesto está libre | Su turno en Portón sigue hasta las 6:00 PM: vuelva y reciba ese puesto |
| Su turno está por empezar y ya puede recibir | Su turno en Portón empieza a las 3:00 PM: reciba ese puesto a esa hora |
| **Su turno no corre** y… | |
| · ya no tiene que ir (otro recibió, mandaron a otro, o su aviso entró tarde) | Llame a su supervisor para nuevas instrucciones, **con el botón para llamar**. A un supervisor: usted queda libre |
| · ya había llegado cuando otro recibió, o su turno terminó y la relevaron, o entregó y ya hay otro | Usted queda libre |
| · se lo quitaron (sitio, turno cancelado, hora cumplida) | Llame a su supervisor para nuevas instrucciones |
| · recibió sin turno y otro se lo recibió | Reciba otro puesto o llame a su supervisor |

**Quien entregó deja de responder una sola vez.** Ana entrega Garita, Beto la recibe y a las dos horas Beto se va: Ana lee "Usted queda libre", y suena la roja de Garita por Beto. Lo mismo si nadie la recibió, Garita cerró a las 7 PM y a la mañana siguiente abre vacía. Si el turno de Ana todavía corre y Beto se fue, lee "vuelva y reciba ese puesto".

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
| Entrega | Entregó Garita a las 2:20 PM. | (sin aviso: lo hizo él) En pantalla: Nadie ha recibido Garita todavía: usted responde por el puesto y sus implementos hasta que otro guarda lo reciba. Si necesita irse, llame a su supervisor. | En pantalla: Nadie ha recibido Garita todavía: usted responde por el puesto… Su turno en Portón sigue hasta las 6:00 PM. Llame a su supervisor antes de moverse. |
| La administración lo cierra | Su turno en Garita se cerró a las 2:20 PM. | Si es un error, llame a su supervisor. | Su turno en Portón sigue…: vuelva y reciba ese puesto. |
| El sistema lo libera | No entregó Garita y su teléfono dejó de reportar. Se cerró a las … | Si es un error, llame a su supervisor. (en pantalla) | Lo mismo |

**Los jueces.** Estas reglas tienen que ser verdad en cualquier momento. Cada una sale de una frase del contrato de turnos o de Isaac, y mira solo la base y dónde está de verdad cada persona en la simulación. Se comprueban después de cada paso, en las cuatro tablas y en los paseos al azar.

| | Tiene que ser verdad | De dónde sale |
|---|---|---|
| A | Cada persona tiene un solo puesto a la vez, y un puesto tiene una sola persona a cargo | R7 «Cada guarda tiene un solo puesto a la vez»; 1.b P1 «una persona, un puesto… De un puesto responde una sola persona» |
| B | Quien está en su puesto cuenta en el tablero, y nadie más | R1 «Una sola fuente… quién está en el puesto»; R17 «cuenta como el guarda del puesto desde que llega»; R11 «mientras el supervisor no ve a nadie» |
| C | Puesto que pide guarda, vacío y sin nadie en camino: su alerta está viva, o una persona la cerró hace menos del plazo | R19 «Un puesto vacío que necesita guarda siempre tiene una roja "Puesto sin guarda" abierta, o una persona la cerró hace menos del plazo» |
| D | Nunca hay menos alertas vivas que puestos vacíos que piden guarda y a los que les falta alguien | R17 «los otros puestos solos siguen en rojo»; Isaac 23 dic «Si una falta hay un sitio sin 1 guarda» |
| E | Un solo caso por puesto: "Puesto sin guarda" y "El guarda no ha iniciado su turno" del mismo puesto son la misma falta | R19 «Un solo caso por puesto a la vez»; tabla de cierres: el que ya está «Cubierto» queda «solo para decidir la falta» |
| F | Una alerta que dice "en camino" tiene a esa persona yendo a ese puesto | R17 v2.3 «para que nunca quede amarilla sin nadie yendo» |
| G | Con alguien en el puesto no suena "Puesto sin guarda" | R17 «Mientras esté, "Puesto sin guarda" no suena en ESE puesto»; R19 «la roja deja de sonar» |
| H | Por un turno va una sola persona | R17 «Un turno, una cobertura» |
| X | A un puesto no van más personas de las que caben | Isaac 23 dic «no puede haber otro guarda allí»; 24 dic «Así un puesto un guarda» |
| I | Quien entregó y nadie ha recibido lee que responde por el puesto | Isaac 23 dic «responsable del lugar y sus implementos hasta que el otro guarda reciba el turno»; 1.b P5 |
| J | A quien ya no responde (otro lo recibió) no se le dice que responde | 1.b P5 «hasta que otro lo reciba» |
| K | Quien tiene un puesto lee ese puesto, y quien va en camino lee a dónde va | R2 «El teléfono NUNCA dice "En turno" si el servidor no lo confirma»; mensajes claros (Isaac, 24 dic) «qué le toca hacer ahora» |
| L | A quien iba en camino y ya no va, por algo que hizo otro, le llegó un aviso | R17 «Al reemplazado se le avisa»; R20 «le llega "Ya no vaya"»; v2.3 «Su ida a cubrir X ya no cuenta» |
| M | A un guarda, "Ya no vaya" siempre le dice qué hacer: llamar, seguir en el puesto que tiene en la mano, o volver al de su turno | Isaac 25 dic «ya no vayas. Llame a su supervisor para nuevas instrucciones» |
| N | Mientras un puesto esté en rojo por falta de guarda, la app deja mandar a alguien a ese puesto | R17 «Si no llega a su hora… el botón de cubrir vuelve»; «Se cubre solo desde una alerta» |
| O | El guarda enviado que ya llegó puede recibir el puesto | R12 «El guarda enviado siempre puede recibir al llegar» |
| P | Nadie figura en un puesto de un sitio apagado ni de un sitio al que ya no está asignado | R20 «nadie figura en un puesto de un sitio al que ya no está asignado, ni de un sitio apagado» |
| Q | Toda salida de un puesto queda escrita con hora y motivo, y nadie sale antes de entrar | R9 «El historial no se borra; cada cambio deja hora» |
| R | Quien llegó a cubrir y sigue ahí no deja de cubrir hasta que otro reciba, se vaya o lo quiten | R17 «la cobertura empieza y termina por lo que pasa en el puesto, no por el horario» |
| S | Una alerta que dice "cubierto" tiene a alguien en ese puesto, o el puesto ya está atendido por otra alerta viva | R15 «Llega con GPS: "Cubierto"»; R19 |
| T | El reparto de faltas no salta: con la misma gente, los mismos viajes y los mismos turnos, cada falta sigue en el mismo puesto | condición del coordinador (25 dic): «el reparto es estable… solo cambia por un hecho»; Isaac 24 dic «Sin parches» |
| U | La alerta no afirma que a alguien le tocaba un puesto si su turno no lo decía cuando se escribió | R19 «puesto nuevo»; condición del coordinador (25 dic): «el mensaje no inventa»; mensajes claros (Isaac, 24 dic) |
| V | Un puesto vacío sin nadie en camino está en rojo, aunque su caso haya nacido naranja por otra cosa, y juntar no le cambia la hora de nacido | R19 «siempre tiene una ROJA»; condición del coordinador (25 dic): «la hora de la falta más vieja y el color más grave» |
| W | Si faltan más guardas que puestos vacíos, la falta que sobra se ve: tiene su alerta, o está con su nombre en el caso del puesto que comparte. No falta quien vino y entregó, ni quien vino, recibió y fue relevado | condición del coordinador (25 dic): «la falta que sobra no se pierde: sigue visible»; Isaac 23 dic «Si una falta hay un sitio sin 1 guarda» |

**Las cuatro tablas.** Se generan con un guion y entran como pruebas (C274 a C276 y C280). Lo que la app o la base no dejan hacer no se cuenta como situación. En cada minuto corren todos los relojes que tiene la base real, leídos de su lista (24, menos los que mandan los avisos a los teléfonos, borran lo viejo o vigilan a los demás), no los que alguien creyó que importaban. La última columna dice lo que cada tabla encuentra en las versiones que no pasaron: así se sabe que sirven.

| Tabla | Qué combina | Miradas | Fallas | Fallas de las versiones que no pasaron |
|---|---|---|---|---|
| 1. Qué lee la persona | Su turno (8 formas) × cómo dejó su puesto (5) × quién está ahora ahí (4) × la cobertura y cómo terminó (18: también con el registro del relevo entrando tarde, y con dos envíos al mismo puesto). Se vuelve a mirar cuando su puesto cambia de manos; y si entregó el que cubría, cuando otro lo recibe y lo deja, cuando cierra, y a la mañana siguiente | 4.218 | 0 | La tercera, 1.671. La cuarta, 164: quien ya fue relevado volvía a responder por el puesto |
| 2. Lo que se avisa contra lo que pasa | Cada cambio de la administración × cómo está quien cubre (7 formas) × guarda o supervisor × con otra persona en camino o no, y sitios sin puestos creados. Pide el aviso, hace el cambio y compara persona por persona | 316 | 0 | La tercera no distinguía el cambio. La cuarta, 45: en un sitio sin puestos no nombraba a quien cubre |
| 3. A qué puesto va | 0, 1 o 2 puestos × el turno dice cuál o no × qué se elige × guarda o supervisor × teléfono de antes × qué elige al llegar × se crean puestos en el camino. Mira en qué puesto cuenta y de qué color está la alerta | 94 | 0 | En la tercera, quien llegaba no contaba en ninguno. La cuarta, 0: esta tabla se detiene en el primer envío, y por eso existe la que sigue |
| 4. Mandar a otra persona | El turno dice cuál puesto, no lo dice, o no hay turno × cómo quedó el primer envío (5: sigue en camino, avisa que no puede, no llega a su hora, llega y se va, llega y sigue) × si se manda desde el turno o desde el puesto × otra persona, la misma o el supervisor × a qué puesto × si el otro puesto también pide guarda × dos horas × si el segundo llega o no. Mira si se podía mandar, a quién se le avisa, quién va, de qué color está la alerta y dónde cuenta quien llega | 1.800 | 0 | La cuarta, 339: con un turno sin puesto no se podía mandar a otra persona |

En la tabla de formas de terminar, si Portón ya tiene a otro, en vez de "vuelva y reciba" dice "Juan está en ese puesto… Llame a su supervisor antes de volver". Donde Juan llama a su supervisor, un supervisor llama a la administración; y si iba en camino y otro recibió o mandaron a otro, el supervisor lee "Usted queda libre", porque él sigue su ruta. En un sitio sin puestos creados dice lo mismo con el nombre del sitio. La hora en que otro recibió es la del momento en que lo tocó en su teléfono, no la de cuando entró el registro: si recibió sin señal a las 2:20 y entró a las 2:50, todos leen 2:20.

**Candados.** Quien se mueve toca dos estancias: la suya en el puesto que deja y la de quien releva. En el prototipo, dos guardas que se cambiaban de puesto a la vez daban "deadlock detected" en 13 de 25 vueltas. Con la regla "nadie toca una estancia sin tener su puesto", tomando de una vez el puesto al que va y el puesto donde está, en el orden del PR 225: 0 errores en 200 vueltas de 8 cruces distintos. La prueba que ya existe y cruza todas las puertas entre sí (`supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh`, 1.240 parejas desde el PR 225) da 0 choques con el prototipo fuera de las excepciones que ese PR ya tiene escritas. (Con las diez copias a la vez y la máquina cargada, 32 parejas con los relojes cruzados no llegaron a tiempo y salieron en rojo; las 545 repetidas con menos copias, que incluyen todas las de los relojes, dan 0.) Y la que lee todas las funciones (`orden_de_candados.sh`, del PR 225) no encuentra ningún candado pedido hacia atrás, y encuentra 3 excepciones menos que hoy. El reparto de faltas usa el candado que ya existe, `private.cover_lock`: el reloj calcula primero sin tomar nada; solo si algo cambió lo pide, y si alguien está tocando ese sitio no espera, lo deja para la vuelta siguiente. No hay candado nuevo. Dos funciones entran a la lista de las que tocan dos alertas en la misma acción (`private.cover_link` y `private.gap_follow`), siempre en orden de nacimiento. Editar un turno ya no toca ninguna estancia, así que no necesita candado nuevo (C240 a C242 y C259).

**Lo que cuesta.** Los relojes que corren cada minuto, con 150 sitios a la vez y puestos cubiertos, en la misma máquina: hoy 10,9 segundos en total; con esta etapa, 7,6. Bajan `private.relief_tick` (de 5,1 a 3,2) y `private.shift_end_tick` (de 4,1 a 1,9). Suben `private.cover_alert_tick` y `private.cover_arrival_tick` (de 0,25 a 0,57 cada uno) y `private.post_release_tick` (de 1,0 a 1,3).

## Qué se borra

- `private.post_occupants`: la reemplaza `private.post_guards`.
- `private.post_holders`: la reemplaza `private.post_guards`, o su lista por sitio `private.site_guards`. Con ella se va la primera de las ocho funciones que todavía leen `guards_on_duty`; la decisión de cuántos caben es de `private.site_post_one_guard` (PR 260) y ninguna función nueva de esta etapa la vuelve a tomar. Las otras siete y la columna se borran en la etapa 2.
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
- Dentro de `private.shift_cover_refusal`, `private.shift_cover_do` y `public.site_cover_shifts`: la pregunta propia "¿a qué puesto?" a `private.shift_post`. La contesta `private.cover_target`.
- Dentro de `private.start_tick`: la pregunta propia "¿de qué puesto es este turno?". La contesta `private.shift_due_post`.
- Dentro de `private.post_empty`: la búsqueda propia de qué turno espera un puesto donde nunca ha entrado nadie. La contesta `private.post_due`.
- La alerta sin puesto que además repetía la falta de un puesto que ya sonaba.
- Dentro de `public.site_cover_open`: la búsqueda propia del "único puesto que pide guarda". La contesta `private.cover_alerts`.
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
- `private.cover_target` y `private.guard_answers`, dichas arriba.
- Tabla `private.post_gaps`: qué falta es de qué puesto. Está en `private`, sin ningún permiso, y solo guarda lo de ahora: el historial son las alertas. Un turno está una sola vez y un puesto también.
- `private.gap_plan`, `private.site_gaps`, `private.posts_to_pick`, `private.post_due`, `private.shift_due_post` y `private.gap_follow`, dichas arriba, y `private.shift_no_post_say` (la frase "Su turno no dice puesto.", en un solo lugar).
- `private.alert_keep_highest(p_keep, p_ends)`, con la regla del PR 226: bloquea las dos alertas en su orden de nacimiento, deja el paso más alto con su hora (si van iguales, la más vieja), nunca baja, y si por esos minutos ya tocaba subir, sube ahí mismo. No toca a quien va en camino. Su prueba entra con ella.
- `private.site_post_pick` (el puesto elegido vale si es de ese sitio y está activo) y `private.cover_unplaced` (quien llegó a un sitio con puestos y falta decir a cuál).
- `private.post_uncovered`: ¿le falta guarda ahora? La usa `public.supervisor_overview`.
- `private.beats_cut`: desde cuándo reporta un teléfono sin cortes. Sale de dentro de `private.beats_steady`.
- `private.reception_limit`: las 14 horas, que estaban escritas en un solo lugar pero sin nombre.
- Disparadores `a_post_stay` en `post_handovers`, `post_holder_ends` y `shift_events` (solo llegada y fin de cobertura). Ninguno en `shifts`, `guard_sites` ni `site_posts`: el plan no escribe estancias.
- `private.post_stay_replay`: la usa la migración para pasar lo que ya existe por la misma puerta, hecho por hecho y a su hora. Se borra al final de la misma migración.
- `ci/anonimizar-reglas.tsv`: las dos columnas de texto de `post_stays` (motivo y nota), para que la copia de datos reales a staging no se detenga.

**Fuera de la base, lo que también la lee**

- `supabase/staging/demo-viva.sql`, el guion que mueve sola a la empresa Demo en staging, usa `private.post_holders` en 6 lugares y nadie lo vería al leer las funciones de la base: al borrarla, la Demo se pararía. Pasa a `private.post_guards`, puesto por puesto. Con eso, `supabase/tests/demo_viva.sql` pasa completa (19 comprobaciones) sobre el prototipo sin ningún nombre viejo.
- La app, las funciones de servidor y los guiones de `e2e/` y `ci/`: ninguno usa algo que esta etapa borra.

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
| `private.submit_handover_do`, `public.rotate_post` | Lo mismo, y toman de una vez, con `private.post_move_lock`, el puesto al que va la persona, el que deja y el puesto donde está |
| `private.cover_arrive_lock` | Suma el sitio del puesto donde la persona está, aunque no lo esté cubriendo |
| `private.guard_beat_store` | "¿Está en un puesto?", para el teléfono, sale de `private.guard_on_post`: cuenta también quien cubre y ya llegó |
| `private.post_guard_back` | La hora del reporte y la frase, dicho arriba |
| `private.beats_steady` | Pregunta el último corte a `private.beats_cut`. Contesta lo mismo que hoy |
| `private.post_release_tick` | Cierra también al enviado que se fue callado |
| `private.reception_stale` | Lee las 14 horas de `private.reception_limit` |
| `private.cover_release`, `private.cover_end_without_site`, `private.handover_displace`, `private.shift_cover_do`, `private.cover_alert_tick`, `private.cover_keep`, `public.duty_close_by_admin`, `private.cover_not_yours` | Lo que se le dice a la persona sale de `private.guard_next`. A quién más se le avisa, igual que hoy |
| `public.my_cover_off` (del PR 226) | El título, qué pasó y qué le toca salen de `private.guard_next`. La tarjeta, el botón y cerrarla no cambian |
| `private.cover_not_yours` | Si el puesto tiene a alguien ahí, lo dice primero, con su nombre, de `private.post_guards` |
| `private.cover_what_now` (del PR 225: qué hace ahora quien toca "Llegué" o "Recibir" donde ya no le toca) | Al guarda le contesta con `private.guard_next`. La usan `private.cover_not_yours` y `private.site_not_yours`, que le dicen de qué sitio se habla |
| `public.guard_context` | Manda `next`, la respuesta de `private.guard_next`. `public.guard_duty_ended` queda como está para el APK de antes y se borra cuando ninguno la use |
| `private.my_covers`, `private.post_on_way`, `private.cover_on_way`, `private.guard_covering`, `private.cover_arrive_lock`, `private.cover_arrive_do`, `private.cover_fills_post`, `private.cover_link`, `private.cover_stand_down`, `private.cover_was_first`, `private.cover_relieved_by`, `private.cover_arrival_due`, `private.cover_arrival_tick`, `private.guard_turn_site`, `public.cover_cant_arrive`, `public.shift_cover_leave`, `public.shift_cover_arrive` | El sitio, el puesto y la hora de fin son los del envío, no los del turno de ahora |
| `private.shift_cover_do`, `public.site_cover_open` | La hora "hasta" se guarda antes de anotar el envío, para que el envío la lleve. Mismo resultado |
| `private.trg_site_post_deactivate`, `private.trg_guard_site_keep_post`, `private.trg_supervisor_site_keep_post`, `private.trg_site_off_keep_post`, `private.cover_end_without_site` | Qué se rechaza, qué termina y con qué texto lo contesta `private.site_change_effect`. Rechazan lo mismo que hoy, más quitar un puesto si alguien va en camino a él |
| `private.shift_cover_do`, `public.shift_cover` | Reciben `p_post`, opcional: a qué puesto va. En un sitio de varios puestos, si el turno no dice cuál y no se eligió, no se manda y se contesta con los nombres. `public.site_cover_open` ya lo recibía |
| `public.shift_cover_arrive`, `private.cover_arrive_do` | Reciben `p_post`, opcional: en qué puesto está, solo si el viaje no lo decía. Nadie llega a un puesto desconocido: la llegada automática por GPS tampoco |
| `private.cover_alerts`, `private.cover_allowed`, `private.shift_cover_refusal` | Reciben el turno en vez del guarda cubierto. La última rechaza un puesto elegido que ya tiene guarda trabajando. La alerta de un turno es de ese turno, diga el puesto que diga. Y un puesto al que mandaron a alguien que no llegó sigue pidiendo a otro |
| `private.cover_link` | Ya no le pone puesto a la alerta: antes le pregunta a `private.site_gaps`, y la alerta va con la anotación. Solo toca la alerta del puesto a donde va, y la de ese turno si no tiene puesto. La de otro puesto que esté solo sigue en rojo |
| `private.cover_auto_arrive` | Si a una persona la mandaron a dos puestos del mismo sitio, el GPS solo marca la llegada al último. Que está en el sitio lo prueba el GPS; en cuál puesto, no |
| `private.cover_to_replace` | Devuelve **a todos** los que pierden el lugar, no a uno: quien va por ese mismo turno, aunque sea a otro puesto, y quien ya va a ese puesto y no cabe. Quien ya llegó no está en esa lista. Si el turno de esa ida ya terminó, el cambio se hace en uno nuevo |
| `private.shift_cover_do` | Pregunta una sola vez por todos los que iban, y dice qué puesto se queda sin nadie. Al confirmar, termina cada ida y le avisa a cada uno. Quién puede cambiar a quién no cambia: si a uno de los dos no lo puede cambiar, no se hace nada. A quien ya no llegó a su hora se le cambia sin preguntar, como hoy |
| `private.post_on_way_json`, `public.site_cover_options` | La lista de la ventana nombra a los dos, y dice que se puede cambiar solo si se puede a los dos |
| `public.relief_decide` | "Voy a cubrir yo" desde la tarjeta del relevo le pasa a `private.shift_cover_do` el puesto de esa tarjeta |
| `private.shift_apply` | Ya no pregunta aparte si un turno se puede cubrir: lo pregunta `private.shift_cover_do`, que sabe qué puesto se eligió |
| `public.site_cover_shifts` | Suma `choose`: los puestos para elegir, solo si el turno no dice cuál. `post_id` trae el del último envío |
| `private.start_tick` | El aviso de un turno nace en el puesto donde está anotada su falta, así que se junta con el de ese puesto en vez de repetirse. Si el turno no dice puesto, el aviso lo aclara. Antes de abrir toma el candado del sitio sin esperar y vuelve a preguntar si falta; de un turno que ya avisó todo no vuelve a mirar nada |
| `private.post_empty_check` | Antes de mirar un puesto pide que se anote qué falta es de cuál |
| `private.guard_turn_site` | Lo que reporta el teléfono es del sitio donde la persona **está**. Hoy, de quien cubre otro sitio durante su propio turno, es del sitio de su turno |
| `public.guard_beat`, `public.guard_beat_ticket`, `private.guard_beat_store`, `private.cover_beat_store`, `private.power_clean` | Reciben `p_clock` y piden la hora a `private.beat_at`. El parámetro es opcional: el APK de antes sigue entrando |

**La app** (`lib/update/update_gate.dart` por la versión mínima, `lib/screens/guard/`, `lib/screens/admin/admin_shifts.dart`, `lib/screens/sites/guard_assign.dart`, `lib/screens/sites/site_form.dart`, `lib/screens/supervisor/site_board.dart`, `lib/screens/sites/site_detail.dart`, `lib/screens/supervisor/shift_cover.dart`, `lib/screens/sites/relief_card.dart`, `lib/screens/supervisor/cover_beat.dart`, `lib/screens/guard/guard_store.dart` y `BeatSender.kt`):
- La pantalla del guarda pinta `next` (título, qué pasó y qué le toca) en la misma tarjeta que trae el PR 226, no en otra. Si tiene un puesto a cargo no muestra la franja. `next.lost` le dice al teléfono qué puesto debe soltar de lo que tenía guardado.
- Las tres pantallas de administración le dicen a `public.site_covers` qué cambio van a guardar y muestran lo que contesta.
- Al mandar a alguien (`lib/screens/supervisor/shift_cover.dart`), si el sitio tiene varios puestos y el turno no dice cuál, sale "¿A qué puesto va?" con la lista, y si ya habían mandado a alguien, trae marcado ese puesto. Al tocar "Llegué", si falta, sale "¿En qué puesto está?".
- La pregunta "¿Quiere cambiarlo?" muestra siempre lo que contesta la base, que sabe quiénes iban y qué puesto se queda solo. Se borra la pregunta propia de la app (en `shift_cover.dart` y en `lib/screens/sites/relief_card.dart`), que solo sabía un nombre.
- La tarjeta y la ficha pintan `uncovered` en vez de deducirlo.
- Los tres caminos que mandan reportes (servicio de Android, app abierta y cobertura) mandan `p_clock`. Un reporte guardado conserva el contador del momento en que se tomó y calcula cuánto pasó cada vez que se intenta enviar.
- El teléfono sigue reportando si el servidor dice que está cubriendo. Por eso esta etapa **lleva APK nuevo**.

**Siguen igual:** `private.patrol_tick`, `private.shift_end_tick`, y lo que hacen "Llegué", "Me voy", mandar a cubrir, "No puedo llegar" y los relojes de cobertura: a quién avisan, cuándo suenan y qué guardan.

### A quién le toca cada función que lee estos hechos

Esta lista sale de un guion sobre la base, que sigue toda la cadena de llamadas; no está hecha a mano. Encontró **79 funciones** que leen actas, cierres, llegadas, reportes o la estancia, y **230** que las usan directa o indirectamente. Falla si una no tiene destino, y así entra en `supabase/tests/una_regla_un_dueno.sql` (C245).

| Qué pregunta | Funciones |
|---|---|
| DUEÑA y puertas | `post_guards`, `post_enter`, `post_leave`, `post_move_lock`, `post_stay_write` |
| DUEÑA de qué le toca ahora | `guard_next`, `guard_last_exit`, `guard_answers` |
| DUEÑA de qué falta es de qué puesto | `posts_to_pick`, `gap_plan`, `site_gaps`, `shift_due_post`, `post_due`, `gap_follow` |
| Pregunta si lo TIENE, o dónde está (estancia) | `guard_turn_site`, `cover_unplaced`, `guard_post_held`, `guard_duty_posts`, `guard_on_post`, `post_held_since`, `post_held_at`, `shift_double`, `duty_end`, `close_duty_on_deactivation`, `cover_arrive_lock`, `post_release_tick` |
| Pregunta cuándo se fue el último, o si alguna vez hubo alguien | `post_empty`, `post_no_shift`, `post_manned_since` |
| Historia: qué pasó, no quién está | `case_admin_closed`, `duty_fault_case`, `guard_duty_lost`, `public.guard_duty_ended`, `shift_end_close`, `cover_was_first`, `handover_displace`, `patrol_tick`, `submit_handover_do`, `public.record_handover`, `public.rotate_post`, `public.duty_close_by_admin`, `public.guard_context`, `cover_release` |
| Compromiso de cubrir: a quién mandaron y si va, llegó o terminó (etapa 2) | `cover_alert_sync`, `cover_alert_tick`, `cover_arrival_due`, `cover_arrival_tick`, `cover_arrive_do`, `cover_arrived_alerts`, `cover_arrived_apply`, `cover_end_without_site`, `cover_keep`, `cover_leave`, `cover_not_yours`, `cover_on_way`, `cover_open`, `cover_relieved_by`, `cover_stand_down`, `guard_covering`, `my_covers`, `post_on_way`, `shift_cover_do`, `site_change_effect`, `shift_facts`, `shift_state_name`, `site_punctuality`, `public.alert_contacts`, `public.cover_cant_arrive`, `public.shift_cover_arrive` |
| Dónde está el teléfono de una persona, no quién tiene el puesto | `guard_beat_store`, `cover_beat_store`, `cover_presence_set`, `monitor_on_duty`, `panic_create`, `panic_ring`, `post_guard_back`, `presence_check`, `presence_tick`, `public.alert_guard_location`, `public.duty_close_preview`, `public.guard_app_info`, `public.monitor_beat`, `public.panic_coming`, `public.site_guard_presence` |

Solo las cuatro primeras filas pueden leer `public.post_stays`. Ninguna de las demás decide quién está.

**Orden:** se programa encima de los PR 225, 237 y 249 (publicados el 25 de diciembre; el prototipo ya corre sobre los tres) y del 226, partiendo de la versión que dejen de `cover_arrive_lock`, `submit_handover_do`, `rotate_post`, `duty_end` y `post_guard_back`.

## Qué cambia para cada persona

Sale de correr **119 casos con las funciones de hoy y con las nuevas, minuto a minuto, con todos los relojes de la base real**, y comparar lo que ve cada rol en sus pantallas, a quién le vibra, y las alertas, avisos, rondas, fotos, turnos y errores que quedan. Un guion le pone nombre a cada diferencia y falla si queda una suelta: **2.773 diferencias, ninguna sin nombre**. Seis casos se compararon aparte, en una base limpia para cada versión: ahí dos alertas nacen en el mismo segundo y "Supervisor sin actividad" nombra una u otra al azar. Ya pasa hoy: C231, corrido dos veces con la versión de hoy, nombró una distinta cada vez. En base limpia las dos versiones nombran la misma. Los renglones 8, 14 y 15 salen además de las 210 corridas de administración, el 18 y el 19 de las cuatro tablas, el 16 de las de reloj, y el 17 de su propia corrida.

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
| 9 | — | Puestos de dos guardas a la vez | — | Ya no aplica: desde el PR 260, publicado el 25 dic, un puesto lleva un solo guarda y la base no acepta más |
| 10 | Supervisor y administración | Juan recibió sin turno cargado y ya van 14 horas | Roja: "no reporta desde las 2:00 AM. Nadie tiene el puesto", con Juan ahí y reportando | La misma roja a la misma hora, pero dice la verdad y qué hacer |
| 11 | Quien lee el caso | La administración cerró a Ana a las 12:30 y a las 12:45 entra un cambio de puesto que ella hizo a las 12:25 | "Ana recibió otro puesto a las 12:45 y no entregó este" | "Cerrado por admin" con su motivo |
| 12 | Juan, con la cuenta desactivada mientras cubría | Su teléfono pide las rondas | Todavía se las da | "No autorizado", y la app lo saca como a cualquier cuenta desactivada |
| 13 | Supervisor, monitoreo y administración, en la tarjeta y la ficha del sitio. No suena ni antes ni después | Un sitio con Garita y Portón de 7 AM a 7 PM. A las 10 PM no hay nadie. A las 10 AM Ana está en Garita y nadie en Portón | A las 10 PM: naranja "Sin guarda de turno". A las 10 AM: nada, porque hay alguien en el sitio | A las 10 PM: "Fuera de horario", sin naranja. A las 10 AM: naranja "Portón sin guarda" |
| 14 | Juan, y Sahir, en camino a cubrir | Juan va a Garita y a las 14:20 la administración cambia el puesto de ese turno a Portón | Al tocar "Llegué" en Garita queda anotado en Portón, y Garita sigue en rojo | Llega a Garita, a donde lo mandaron, y cuenta ahí |
| 15 | Administración | Juan va en camino a Garita y quitan ese puesto de la ficha del sitio | Se guarda, y Juan llega a un puesto que ya no existe | No se guarda: "Juan va en camino a cubrir «Garita». Cancele ese turno (se le avisa que ya no vaya) o espere a que llegue otro guarda, y después quite el puesto." |
| 16 | Supervisor, monitoreo y administración | Sahir cubre Garita y su teléfono está 35 min atrasado | A los 30 min suena roja con él ahí | No suena. Un teléfono con la hora mal, atrasada o adelantada, no quita ni pone a nadie |
| 17 | Pedro, un guarda que iba y lo cambiaron por Juan | Mandan a Juan en lugar de Pedro. Juan ya recibió Garita, y Pedro llega y toca "Llegué" | "Ahora Garita le toca a Juan: usted ya no tiene que ir. Llame a su supervisor…" | "Garita ya tiene guarda: Juan. Llame a su supervisor…". Si Garita sigue vacía, puede recibirla, como hoy, y a Juan le sale "Ya no vaya a Garita… Llame a su supervisor" |
| 18 | Supervisor, monitoreo y administración, al mandar a alguien. **Decidido por Claude, Isaac lo ve antes de fusionar** | Un sitio con Garita y Portón. El turno de Beto no dice qué puesto, y mandan a Juan a cubrirlo | Se manda. Al llegar, Juan no cuenta en ningún puesto y sigue sonando la roja, hasta que alguien le pone a Beto un puesto fijo | La pantalla pregunta "¿A qué puesto va?", solo con los puestos sin guarda, y no lo manda sin contestar. Juan llega y cuenta en ese puesto. Si se equivocaron de puesto, lo mandan al otro y a Juan le llega "Cambió su puesto"; si Juan no llega, se puede mandar a Leo sin elegir otra vez. Un paso más, solo en ese caso. No cambia quién puede mandar ni a quién le suena |
| 19 | Supervisor, monitoreo y administración | Eva tiene turno en el Sitio 1 y la mandan a cubrir Garita en el Sitio 2. Llega y sigue ahí | A los 30 min suena "Puesto sin guarda" en el Sitio 2 con ella ahí | No suena |
| 20 | Supervisor, monitoreo y administración. **Suena una alerta menos** | Los dos puestos del sitio ya tuvieron gente y están vacíos. Beto no llega y su turno no dice puesto | Tres alertas por dos puestos: "Puesto sin guarda" en Garita, otra en Portón, y "El guarda no ha iniciado su turno" de Beto, sin puesto | Dos, una por puesto vacío. Lo de Beto queda en el historial de la de Garita, y su falta se decide ahí. Si faltan más guardas que puestos vacíos, la que sobra sigue sonando aparte |
| 21 | Los mismos. **Decidido por Claude, Isaac lo ve antes de fusionar** | Sitio nuevo, con Garita y Portón. Beto debía entrar a las 2:00 PM, no llega, y su turno no dice puesto | A las 2:10 PM naranja, sin decir puesto. Roja a los 30 min | Roja a los 5 min, como todo puesto vacío (regla que Isaac aprobó el 23 de diciembre), en Garita: "Garita: está sin guarda. Beto debía entrar a este sitio a las 2:00 PM y no ha llegado. Su turno no dice puesto." El sistema elige el puesto vacío; se puede mandar a quien sea al otro, y la alerta se va con él |
| 22 | Ana, la guarda que entregó | Ana entrega Garita, nadie la recibe, y su turno dice Portón o no dice puesto | Nada en su pantalla se lo dice (leído en el código, sin ver en pantalla) | "Nadie ha recibido Garita todavía: usted responde por el puesto y sus implementos hasta que otro guarda lo reciba. Su turno en Portón sigue hasta las 6:00 PM. Llame a su supervisor antes de moverse." |
| 23 | Supervisor, monitoreo y administración. **Deja de sonar una falsa** | Ana recibe Garita en el mismo segundo en que corre el reloj | A veces queda abierta "El guarda no ha iniciado su turno: Ana", con ella en el puesto, hasta que alguien la cierre | No sale |
| 24 | Supervisor y administración, al cambiar a quien va. **"Ya no vaya" le puede salir a dos personas** | Leo va a Garita y Eva a Portón por el turno de Beto. Mandan a Juan a Garita por ese mismo turno | No existe: hoy no se elige a qué puesto va | Antes de guardar: "Eva ya va en camino a cubrir Portón por este mismo turno y Leo ya va en camino a cubrir este puesto. Si hace el cambio, Portón queda sin nadie." Si confirman, a Eva y a Leo les sale "Ya no vaya", y la alerta de Portón vuelve a sonar en el paso en que iba, con su hora |
| 25 | Leo, un guarda al que ya relevaron, y quien mira la ronda | En un sitio con rondas por puesto, Ana recibió Garita y relevó a Leo a la 1:00 PM. Leo no tocó "Entregar". A las 2:10 PM escanea un punto de la ronda de Garita | Le cuenta a la ronda, como si siguiera a cargo. Si hubiera entregado, no | No cuenta para la ronda; el escaneo queda guardado con su nombre. A la 1:00 PM a Leo ya le llegó "Ana recibió Garita" y qué le toca. Los puntos que escaneó mientras tenía el puesto cuentan siempre, aunque su teléfono los mande después |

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
| Los mismos | Eligen un puesto donde ya hay un guarda trabajando | Portón ya tiene guarda: Ana. Elija un puesto sin guarda: Garita. · Si no queda ninguno: Portón ya tiene guarda: Ana. Los demás puestos de este sitio también tienen guarda: no hace falta mandar a nadie. |
| Los mismos | Eligen un puesto que no es el del turno | Este turno es de Garita. Para mandar a alguien a otro puesto, hágalo desde la alerta de ese puesto. |
| Los mismos | Ya va alguien por ese turno, a otro puesto | Eva ya va en camino a cubrir Portón por este mismo turno. **Si hace el cambio, Portón queda sin nadie.** (la última frase, solo si es verdad; si es a la misma Eva a quien cambian de puesto, solo se pregunta cuando es verdad) |
| Los mismos | Además ya va otro a ese puesto | Eva ya va en camino a cubrir Portón por este mismo turno y Leo ya va en camino a cubrir este puesto. Si hace el cambio, Portón queda sin nadie. |
| Los mismos | Debajo de esas frases, en la ventana "Cambiar a quien va" | ¿Quiere hacer el cambio? A quien ya iba se le avisa. · Botones: **No, que siga** y **Sí, cambiar** |
| Juan, que iba en camino | Lo mandan a otro puesto por el mismo turno | **Cambió su puesto en (sitio).** Siga hacia Portón, (sitio): va en camino a cubrirlo. Lo cambió (nombre). |
| Juan, que iba en camino | Mandan a Leo a otro puesto por ese turno | **Ya no vaya a (sitio).** Va Leo a Portón en su lugar. Llame a su supervisor para nuevas instrucciones. Lo cambió (nombre). · Si toca "Llegué": Ahora Leo va por ese turno a Portón: usted ya no tiene que ir. Llame a su supervisor para recibir nuevas instrucciones. |
| Administración, antes de quitarle el sitio a alguien o apagarlo | Un sitio sin puestos creados, y alguien ya llegó a cubrirlo | Juan llegó a cubrir (sitio) a las 2:15 PM. Si guarda, el sistema no le avisa: llámelo para decirle qué hacer. · Con los demás cambios: Este cambio no lo mueve. |
| Quien llega a cubrir | Su viaje no decía el puesto | Este sitio tiene varios puestos. Elija en cuál está: Garita, Portón. |
| Quien ya llegó y no lo ha dicho, en su pantalla | Lo mismo | Llegó a cubrir (sitio) y falta decir en qué puesto está: toque «Llegué» y elija su puesto. |
| Administración, al guardar la ficha del sitio | Quitan el puesto al que alguien va | Juan va en camino a cubrir «Garita». Cancele ese turno (se le avisa que ya no vaya) o espere a que llegue otro guarda, y después quite el puesto. |
| Quien entregó, en su pantalla | Nadie ha recibido el puesto, y tiene turno en otro o lo mandaron a cubrir | **Nadie ha recibido Garita todavía:** usted responde por el puesto y sus implementos hasta que otro guarda lo reciba. Su turno en Portón sigue hasta las 6:00 PM. Llame a su supervisor antes de moverse. |
| Supervisor, monitoreo y administración (roja) | Falta un guarda y su turno no dice puesto | **Garita: está sin guarda.** Beto debía entrar a este sitio a las 2:00 PM y no ha llegado. Su turno no dice puesto. |
| Los mismos (roja) | Falta un guarda, y su puesto lo cubre quien venía por otro turno | **Garita: está sin guarda.** Ana debía entrar a este sitio a las 2:00 PM y no ha llegado. Su turno es de Portón, que ya tiene quien lo cubra. |
| Los mismos (naranja) | Faltan más guardas que puestos vacíos | (Sitio): Beto debía entrar a las 2:00 PM y no ha iniciado turno. Su turno no dice puesto. |
| Los mismos, en el caso | La alerta cambia de puesto con la falta | La alerta es ahora de Portón. Antes decía: Garita: está sin guarda. Beto debía entrar… |
| Los mismos, en el caso que sigue | Dos avisos de la misma falta se juntan | Se junta con este caso: El guarda no ha iniciado su turno · (lo que decía). En el que termina: Sigue en el caso de Portón: es la misma falta. |
| Supervisor, monitoreo y administración (roja) | Eva se fue a cubrir otro puesto | Portón: Eva fue a cubrir otro puesto a las 2:10 PM y no entregó este. Nadie tiene el puesto. |
| Los mismos (roja) | 14 horas sin turno cargado | Garita: Juan recibió el puesto (15/10 12:00 PM) y no tiene un turno cargado. Después de 14 horas el sistema ya no cuenta su teléfono, y puede que siga ahí. Llámelo: si sigue, cárguele el turno y pídale que reciba otra vez; si no, mande a alguien. |
| Supervisor, monitoreo y administración, en la tarjeta y la ficha del sitio | Un puesto pide guarda a esta hora y no la tiene | **Portón sin guarda.** |
| Los mismos | No hay nadie y ningún puesto pide guarda a esta hora | **Fuera de horario.** A esta hora ningún puesto necesita guarda. |
| Los mismos, en el caso | El sistema libera ese puesto | El sistema liberó el puesto: Juan lo recibió a las …, nunca lo entregó y no tiene un turno cargado, así que el sistema dejó de contar su teléfono. Puede que siga ahí. |
| Juan, en su pantalla | Lo mismo | **Su puesto se cerró: no tiene un turno cargado.** Recibió Garita y pasaron las horas del puesto sin un turno cargado: el sistema ya no cuenta su teléfono. Si sigue en el puesto, no se vaya: llame a su supervisor para que le cargue el turno y después reciba Garita otra vez. |

Ningún error técnico llega a la pantalla: lo que la base rechaza en estos caminos trae uno de estos textos, y la app muestra ese texto y no el código. Los demás mensajes quedan como están.

## Límites que quedan

- Si la administración le cambia el puesto a un turno que ya decía otro (de Garita a Portón) con la alerta de Garita abierta, no se mueve la alerta: la de Portón nace en ese minuto, desde su primer paso. La de Garita sigue si ese puesto ya había tenido gente, y si no, termina. Solo se mueve cuando el turno no decía ninguno.
- El texto de una alerta cuenta lo que pasaba cuando nació. Si después cambian el turno, lo nuevo queda en su historial, no en ese texto.
- **Las actas que entran tarde siguen como hoy.** Eva recibió Portón a las 12:00 sin señal y llegó a cubrir Garita a las 14:10. A las 14:20 entra el aviso de las 12:00 y la pasa a Portón. Lo resuelve la etapa 2.
- **Sin turno cargado, a las 14 horas el sistema deja de recibir los reportes** de quien está, como hoy, y puede sonar una roja con la persona ahí (C233). Yerra hacia una alarma de más, y ahora el mensaje lo dice. Con el turno cargado no pasa. Se resuelve al poder cargar turnos de varios días, en su propio diseño.
- **Con el APK de antes**, Eva no ve "Ya no tiene Portón", y mientras tenga la app abierta su teléfono deja de reportar hasta que reciba Garita: a los 30 min sonaría la roja. Hoy sí reporta. Con el nuevo no pasa. Por eso el mismo PR sube la versión mínima (`docs/estabilidad.md`), que obliga a actualizar, pero nunca bloquea un pánico ni a un guarda en turno: ese actualiza al terminar. Hoy todas las empresas son de prueba.
- **Eva, ya relevada y antes de recibir Portón otra vez**, no tiene ningún puesto, así que su teléfono no reporta (hoy sí, por Portón). Portón ya está en rojo desde que lo dejó, y por eso el mensaje le dice que vuelva y reciba.
- **En un sitio sin GPS**, si el teléfono de quien se fue sin entregar vuelve a reportar en vivo, cuenta, como hoy (C234): sin ubicación no hay cómo saber desde dónde reporta. Quien entregó o fue relevado no vuelve a contar nunca (C218).
- **Reloj del teléfono:** con el APK de antes todo queda como hoy, incluida la roja falsa de un supervisor atrasado más de 30 min. La hora que escriben la bitácora, las rondas, las fotos y los incidentes no pasa por aquí: va en otro PR.
- **Un turno editado mientras alguien lo cubre** sigue diciendo "Cubierto por Sahir" en la lista de turnos, aunque ahora sea de otro puesto. La alarma no usa eso: el puesto nuevo suena y se cubre por su cuenta.
- **Con el APK o la web de antes no se puede elegir el puesto.** Quien manda a un turno sin puesto en un sitio de varios lee cuáles son y no lo puede mandar desde ese turno; desde la alerta de cada puesto sí. Lo resuelve la versión mínima, que sube en este mismo PR.
- **Quien recibió, le quitaron o le acortaron el turno, y se fue callado:** cuenta hasta 5 min después de su último reporte, como quien terminó su turno (R19). Mientras siga reportando adentro, cuenta.
- **En un sitio sin puestos creados**, quitarle el sitio a quien ya llegó a cubrirlo, o apagarlo, se guarda y a esa persona no le llega nada, como hoy. Desde esta versión la pantalla la nombra y dice que hay que llamarla. Que termine y avise solo necesita que esos sitios también guarden quién está, y eso no se hace aquí.
- **Roja a los 30 minutos con alguien en camino, como hoy.** Beto no llega a las 14:00, a las 14:18 mandan a Leo desde la alerta del puesto, y a las 14:30 la alerta pasa a roja aunque Leo venga a tiempo. Si lo mandan desde el turno no pasa. Es de cuándo suena una alerta, no de quién está: la corrige el PR 226, que se publica antes.
- **A la misma persona la pueden mandar a dos puestos a la vez**, una vez por un turno y otra desde la alerta de otro puesto, como hoy. Cuenta donde llega, y el otro vuelve a rojo cuando pasa la hora en que debía llegar. Va en la etapa 2.
- **Qué puesto se elige cuando el turno no lo dice es una suposición del sistema**, y la alerta lo aclara. Se acaba cuando todo turno diga su puesto (etapa 2: crear turnos).
- **Mandan a Juan de Portón a Garita y Portón vuelve a rojo:** esa roja dice "tarde · Juan" aunque a Juan ya lo cambiaron. Es el último que iba. No cambia a quién le suena.
- **El GPS dice en qué sitio está alguien, no en qué puesto.** Si a quien cuida Portón lo mandan a Garita, del mismo sitio, a los pocos minutos consta en Garita y Portón queda en rojo, aunque todavía no se haya movido. Yerra hacia una alarma de más.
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
| C246 | Lo que ya existe | — | Lo que ya existe entra por la misma puerta: después de migrar, rehacer la tabla desde los hechos da las mismas estancias (puesto, persona, entrada y salida al segundo) y las mismas abiertas. En el prototipo, con las 180 estancias que dejan los 119 casos: 178 idénticas; en 1 cambia solo el motivo ("Me voy" por "pasó a otro puesto", porque los dos hechos son del mismo segundo); y 1 es el enviado que se fue callado, que el reloj cierra al minuto siguiente | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C247 | Un solo lugar | — | Una persona no puede tener dos estancias abiertas, ni una cobertura dos: la base lo rechaza aunque se escriba a mano | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C248 | Permisos | — | Nadie de la app, con ningún rol, puede leer ni escribir la tabla nueva; otra empresa tampoco | `supabase/tests/quien_esta_en_el_puesto.sql` |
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
| C274 | Tabla 1: qué lee cada quien | — | Las 4.218 miradas de la primera tabla. Falla si alguien lee "queda libre" con su turno corriendo, "vuelva y reciba" con el puesto ocupado, o un texto que no corresponde a cómo están las cosas | `supabase/tests/quien_esta_tablas.sql` |
| C275 | Tabla 2: lo que se avisa es lo que pasa | — | Los 316 casos de la segunda: se pide el aviso, se hace el cambio, y cada persona termina como se dijo. Si la base lo rechaza, el motivo es el mismo texto | `supabase/tests/quien_esta_tablas.sql` |
| C276 | Tabla 3: a qué puesto va | — | Los 94 casos de la tercera: quien llega cuenta en el puesto elegido y en ninguno más, la alerta va de "en camino" a "cubierto", y no hay roja falsa ni con el puesto fijo cambiado después | `supabase/tests/quien_esta_tablas.sql` |
| C277 | Eva, por las tres formas | — | Eva deja Portón entregando, porque Juan se lo recibe, o porque la administración lo cierra, cubre Garita y Beto la releva: nunca lee "queda libre" con su turno corriendo | `supabase/tests/quien_esta_tablas.sql` |
| C278 | El turno sin puesto | — | Garita y Portón, y el turno de Beto no dice cuál. Mandar a Juan sin elegir se rechaza con los nombres. Eligiendo Garita, llega, cuenta en Garita y no suena, aunque después le pongan a Beto Portón | `supabase/tests/quien_esta_tablas.sql` |
| C279 | Cubrir otro sitio durante su turno | — | Eva tiene turno en el Sitio 1 y cubre Garita en el Sitio 2 más de 30 min reportando: cuenta ahí todo el tiempo y no suena | `supabase/tests/quien_esta_tablas.sql` |
| C280 | Tabla 4: mandar a otro | — | Las 1.800 situaciones de la cuarta: mientras un puesto esté en rojo, se puede mandar a alguien; por un turno va una sola persona; la alerta dice quién va y a dónde; al que iba se le avisa; y quien llega cuenta ahí | `supabase/tests/quien_esta_tablas.sql` |
| C281 | No llegó y hay que mandar a otro | — | El turno de Beto no dice puesto. Mandan a Juan a Garita y avisa que no puede, o no llega a su hora. Mandar a Leo se acepta sin elegir nada (va a Garita) o eligiendo Portón, desde el turno y desde la alerta de Garita | `supabase/tests/quien_esta_tablas.sql` |
| C282 | El puesto mal elegido | — | Juan va a Garita y era Portón. Lo mandan a Portón: si Garita se queda sin nadie, lo dice y pide confirmar; si no, no pregunta. Le llega "Cambió su puesto", y la alerta de ese turno pasa a Portón. Si mandan a Leo: pide confirmar, y a Juan le llega "Va Leo a Portón en su lugar" | `supabase/tests/quien_esta_tablas.sql` |
| C283 | Entregó, la relevaron, y el relevo se fue | — | Ana entrega Garita, Beto la recibe y después entrega, se va o se la cierran: Ana lee "Usted queda libre" siempre. Si el turno de Ana corre, lee "vuelva y reciba ese puesto" | `supabase/tests/quien_esta_tablas.sql` |
| C284 | Entregó y Garita cerró | — | Garita pide guarda de 7 AM a 7 PM. Ana entrega a las 6:58 PM y nadie recibe: a las 6:59 responde por el puesto; a las 7:05 PM y a la mañana siguiente a las 7:03 lee "Usted queda libre", y suena la roja del día nuevo | `supabase/tests/quien_esta_tablas.sql` |
| C285 | Dos envíos, un solo sitio | — | A Juan lo mandan a Garita por un turno y después a Portón desde su alerta. Llega al sitio: el GPS lo cuenta en Portón, el último, y Garita vuelve a rojo a su hora. Si toca "Llegué" en Garita, cuenta en Garita | `supabase/tests/quien_esta_tablas.sql` |
| C286 | El sitio sin puestos | — | Juan llegó a cubrir un sitio sin puestos creados. Antes de apagar el sitio o quitárselo, la pantalla lo nombra y dice que hay que llamarlo porque el sistema no le avisa | `supabase/tests/quien_esta_tablas.sql` |
| C287 | La pantalla de antes, que no dice el puesto | — | Garita y Portón piden guarda, o uno pide y al otro ya va alguien: se rechaza y pide elegir. Si solo uno pide, va a ese | `supabase/tests/quien_esta_tablas.sql` |
| C288 | Lo mandan de vuelta a su puesto | — | Juan recibió Garita, salió del sitio sin entregar y lo mandan a cubrir Garita: lee "Siga hacia Garita", no "Siga en Garita" | `supabase/tests/quien_esta_tablas.sql` |
| C289 | Paseos al azar | — | 300 paseos de 18 pasos, y 400 más con la administración cancelando, acortando y cambiando de puesto turnos en marcha: después de cada paso se cumplen las 24 reglas de "Los jueces" | `supabase/tests/quien_esta_tablas.sql` |
| C290 | Una falta, una alerta | — | Sitio nuevo con Garita y Portón, y Beto no llega. Su turno no dice puesto: sale una sola alerta, de Garita, y dice que su turno no dice puesto. Mandan a Juan a Portón: la alerta pasa a Portón con su hora, y no queda ninguna en Garita | `supabase/tests/quien_esta_tablas.sql` |
| C291 | Dos faltas, un enviado | — | Sitio nuevo, faltan Beto (sin puesto) y Ana (Portón). Leo va por el turno de Beto a Portón: Garita queda en rojo, y se puede mandar a alguien ahí | `supabase/tests/quien_esta_tablas.sql` |
| C292 | Más faltas que puestos | — | Faltan tres y hay dos puestos: una alerta por puesto y la que sobra con la suya, sin puesto. Se vacía otro puesto: la que sobraba pasa a ese, y no quedan dos por la misma falta | `supabase/tests/quien_esta_tablas.sql` |
| C293 | La anotación no salta | — | Con la misma gente, los mismos envíos y los mismos turnos, el reparto es idéntico en cada vuelta del reloj. Solo cambia cuando alguien recibe, entrega, lo mandan, o se edita el turno | `supabase/tests/quien_esta_tablas.sql` |
| C294 | Media hora con alguien en camino | — | Beto no llega y su turno no dice puesto. Mandan a Leo desde la alerta de Portón. A los 30 min el aviso del turno de Beto se junta con esa alerta: no nace otra sin puesto | `supabase/tests/quien_esta_tablas.sql` |
| C295 | Mandar a donde ya hay guarda | — | Ana trabaja en Bodega y falta alguien en Garita. Por el turno que no dice puesto eligen Bodega: se rechaza, nombra a Ana y dice Garita, que sigue en rojo. Si Ana ya terminó su hora, sí se puede: la relevan | `supabase/tests/quien_esta_tablas.sql` |
| C296 | Dos alertas en un solo caso | — | La que sigue conserva la hora más vieja, el color más grave y el paso más alto; nunca baja. La otra termina con la nota que dice dónde sigue (private.alert_keep_highest, con el código del PR 226) | `supabase/tests/quien_esta_tablas.sql` |
| C298 | El turno termina sin que llegue nadie | — | Puesto nuevo que pide guarda todo el día. El turno acaba a las 3:20 PM y nadie llegó, o lo cancelan: la alerta sigue en rojo y se puede mandar a alguien | `supabase/tests/quien_esta_tablas.sql` |
| C299 | Le ponen el puesto al turno | — | El turno de Beto no decía puesto y su alerta es de Garita. La administración le pone Portón: la misma alerta pasa a Portón con su hora de nacida y lo dice en su historial. No empieza de cero | `supabase/tests/quien_esta_tablas.sql` |
| C300 | Acortan el turno con alguien en camino | — | Leo va por el turno de Beto, la administración lo acorta y termina, y Leo no llega. El puesto está en rojo y se puede mandar a Eva: a Leo le llega que ya no vaya | `supabase/tests/quien_esta_tablas.sql` |
| C301 | El puesto se queda sin turno y tiene horario | — | Puestos nuevos con horario de 6 a 22. La alerta de Garita está abierta y la administración pasa ese turno a Portón: Garita sigue en rojo hasta que entre alguien | `supabase/tests/quien_esta_tablas.sql` |
| C302 | Recibe en el segundo en que corre el reloj | — | Ana recibe Garita justo cuando corren los relojes que avisan que falta gente: después no queda abierta ninguna alerta que diga que Ana no llegó, y la de Portón, que sigue vacío, sí | `supabase/tests/dos_conexiones/cubrir_a_la_vez.sh` |
| C303 | Dos hacia el mismo puesto | — | Garita y Portón vacíos, dos turnos sin puesto. Leo va a Garita (a tiempo, y atrasado), Eva a Portón por el turno de Beto, y mandan a Juan a Garita por ese turno. Queda Juan solo hacia Garita, y Portón vuelve a rojo con su hora y su paso, no desde cero. A Eva y a Leo les llega que ya no vayan | `supabase/tests/quien_esta_tablas.sql` |
| C304 | La pregunta dice qué puesto se queda solo | — | En el caso anterior, sin confirmar: no cambia nada y contesta quiénes iban y que Portón queda sin nadie. Si Portón ya tiene guarda, o va otro, o a esa hora no pide guarda, esa frase no sale. También si es la misma Eva la que cambian de puesto. Si a uno de los dos no lo puede cambiar quien pregunta, se rechaza todo | `supabase/tests/quien_esta_tablas.sql` |
| C305 | A quien ya recibió no se le quita el lugar | — | Leo ya recibió Garita. Mandar ahí a Juan por el turno de Beto se rechaza y nombra a Leo, se confirme o no; Eva sigue en camino a Portón | `supabase/tests/quien_esta_tablas.sql` |
| C306 | Un puesto llena un solo turno | — | Aunque en los datos consten dos personas hacia Garita, la falta del otro turno se anota en Portón y Portón suena | `supabase/tests/quien_esta_tablas.sql` |
| C307 | Escanear después del relevo | — | Ronda por puesto en Garita. Leo la tenía y Ana lo relevó; Leo no tocó "Entregar". Lo que Leo escaneó antes del relevo cuenta, también si llega tarde sin señal; lo que escanea después no, y queda guardado con su nombre | `supabase/tests/rondas_para_la_vista.sql` |
| C297 | El reparto y dos personas a la vez | — | Un reloj reparte faltas en el mismo instante en que otro manda, recibe o entrega en ese sitio: ningún error técnico, ninguna falta repetida, y el reloj no hace esperar a nadie | `supabase/tests/dos_conexiones/cubrir_a_la_vez.sh` |

Sin horas ("—"): dos conexiones a la vez, cómo queda la base, o lo que hace una función que usa la respuesta. Los números empiezan en C201 para no confundirse con los que ya usan otras pruebas.

## Pruebas existentes que cambian

Se corrieron contra el prototipo las 127 pruebas `.sql` de `supabase/tests/`, con las de los PR 225, 237, 249, 252, 255 y 260: **111 pasan sin tocarlas y 16 cambian**. De las 14 de dos conexiones a la vez cambian tres, `cubrir_a_la_vez.sh`, `recibir_y_quitar_del_sitio.sh` y `candado_del_puesto.sh`, y se achica la lista de excepciones de otra. Las que cambian se miraron una por una, y ya corregidas pasan todas. Están en `/mnt/project-files/planes/regla-del-puesto/etapa-1/pruebas-corregidas/`.

| Prueba | Qué cambia |
|---|---|
| `supabase/tests/coherencia_roles.sql` | **Cambia lo que se espera.** Un guarda pasado de su hora y callado hace 40 min: la alarma ya decía "Puesto sin guarda" y la tarjeta, "1 de 2" (P5, anotada como pendiente). Ahora la tarjeta dice "0 de 2" (P1 y P2). P5 deja de ser pendiente: la alarma y la tarjeta ya dicen lo mismo. Y P4 pedía que el teléfono y la tarjeta dijeran lo mismo: pasa a comprobar la regla nueva, *el teléfono dice qué puesto tiene a cargo; la tarjeta, quién está* |
| `supabase/tests/sin_sitio_no_hay_cobertura.sql`, `supabase/tests/quien_va_en_camino.sql`, `supabase/tests/llegada_con_qr.sql` | **Cambia el texto que se espera**: el que da `private.guard_next`, con a quién llamar, y "ya tiene guarda: (nombre)" al tocar "Llegué". La segunda, además, nombra `private.shift_cover_do` con sus parámetros, y esa función recibe uno más |
| `supabase/tests/una_regla_un_dueno.sql` | **Se achica su lista de deuda**: salen las 12 funciones que deducían quién está por su cuenta y la lista queda vacía. De la lista de R17 (quién lee cuántos guardas lleva un puesto) sale `private.post_holders`, y no entra ninguna nueva. Se le suman C244 y C245. Quien contesta si un turno se puede cubrir se pregunta en un lugar menos (`private.shift_apply` ya no). Y en la lista del PR 237 de quien nombra un título entran `private.gap_follow`, que pasa el que la alerta ya tenía, y `private.guard_next`: es el de la tarjeta del guarda, no el de una alerta |
| `supabase/tests/ajustes_del_inicio_de_turno.sql`, `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql`, `supabase/tests/turno_doble_y_supervisor_cubre.sql`, `supabase/tests/dos_conexiones/cubrir_a_la_vez.sh` | Simulan que pasa el tiempo corriendo a mano la hora del turno. La hora de la cobertura ya no se lee del turno: se corre también la que guardó el envío (`cover_ends_at`). Así pasan. La última borra a mano el puesto del turno, y se borra también en el envío |
| `supabase/tests/rondas_contrato.sql` | Ponía a un mismo guarda en dos sitios en el mismo instante, que ya no puede pasar. Con la hora en que pasa de un sitio al otro, pasa |
| `supabase/tests/rondas_para_la_vista.sql` | **Cambia el arreglo del caso, no lo que se espera.** Ponía a leer un punto a un guarda relevado cinco horas antes, y hoy esa lectura cuenta. Ahora lo lee mientras tiene la Garita. Se le suma C307 (renglón 25) |
| `supabase/tests/una_regla_quien_tiene_el_puesto.sql` | Simulaba un teléfono callado cambiando solo la hora en que entró el reporte. Tiene que cambiar también la hora en que se hizo. Así pasa |
| `supabase/tests/la_causa_termino.sql` | Borraba a mano un acta de entrega, cosa que la app no puede hacer. Si el guarda vuelve a recibir, como en la vida real, pasa |
| `supabase/tests/cubrir_por_puesto.sql` | **Cambia lo que se espera** (renglón 18): con dos puestos solos y sin decir a cuál, K2b y K2e esperaban que se mandara a la persona sin apagar ninguna roja; ahora no se manda y se dice entre cuáles elegir. Y K4m guardaba a mano el cierre de un acta que ya no era la vigente: se reescribe con los hechos en orden |
| `supabase/tests/turno_doble_y_supervisor_cubre.sql` | Además de lo de arriba, S17 (el turno no dice puesto y el sitio tiene varios) esperaba una franja que avisara que esa cobertura no cuenta en ninguno. **Cambia**: se rechaza, y eligiendo el puesto cuenta en ese y en ninguno más. Su alerta de apoyo era una "Puesto sin guarda" sin puesto en un sitio de dos, que ninguna función crea: ahora usa la del turno, como nace de verdad |
| `supabase/tests/ajustes_del_inicio_de_turno.sql`, `supabase/tests/llegada_con_qr.sql`, `supabase/tests/turno_doble_y_supervisor_cubre.sql` | Su función de apoyo le pasaba a `private.cover_allowed` el guarda cubierto; ahora le pasa el turno |
| `supabase/tests/mensajes_de_rechazo.sql`, `supabase/tests/dos_conexiones/recibir_y_quitar_del_sitio.sh`, `supabase/tests/dos_conexiones/candado_del_puesto.sh` | Su supervisor de apoyo no tiene teléfono (la segunda no tiene supervisor). Desde esta versión a nadie se le dice que llame a un supervisor a quien no puede llamar: le dice la administración. Con teléfono, los textos son los mismos y pasa. En la tercera cambia uno más (C105): quien toca "Llegué" lee "Garita ya tiene guarda: (nombre)", renglón 17 |
| `supabase/tests/dos_conexiones/comun/candados_lista.txt` | **Salen 3 renglones y entran 2.** Salen porque recibir y cambiar de puesto toman sus puestos de una sola vez, y mandar a cubrir guarda el turno en un solo lugar. Entran, con las funciones que ya toman una segunda alerta, `private.gap_follow` y `private.cover_link`: al llevar una alerta a otro puesto toman las dos a la vez, siempre en su orden de nacimiento |
| `supabase/tests/hecho_antes_y_despues.sql` | **Cambian tres textos y se suma un dato**: ver abajo |
| `supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql` | **Cambia el texto**: al querer quitarle el sitio a quien recibió hace 30 horas y no reporta, decía "Beto está en Garita". Ahora dice "Beto recibió Garita y no consta ahí desde el…". Se rechaza igual |

**Lo que cambia en la prueba del PR 237.** `supabase/tests/hecho_antes_y_despues.sql` compara 408 casos y 11.427 renglones contra lo de hoy. **Ninguna alerta cambia**: ni cuáles nacen, ni su color, ni a quién le suenan. Cambian 78 casos, en 304 renglones, y son estos cuatro cambios. Al programar se vuelve a guardar su resultado con `supabase/tests/replica/guardar_hecho.sh`:

| Renglones | Hoy | Con este cambio |
|---|---|---|
| 240 (120 lecturas) | `supervisor_overview` | Trae el dato nuevo `uncovered`, y nada más cambia |
| 38 (19 avisos) | "Su turno se cerró a las 2:00 PM. Si es un error, llame a su supervisor." | "Su turno en Garita se cerró a las 2:00 PM. Si es un error, llame a la administración." Si su horario seguía: "Según el horario le tocaba hasta las 6:00 PM. Llame a la administración para saber qué puesto le toca." |
| 20 (10 avisos) | "Beto recibió Garita a las 2:00 PM. Abra la app para recibir otro puesto o llamar a su supervisor." | "Beto recibió Garita a las 2:00 PM. Reciba otro puesto o llame a la administración.", con hasta cuándo sigue su turno, o "Usted queda libre." |
| 6 (3 avisos) | "Va Sonia en su lugar." | "Va Sonia en su lugar. Usted queda libre." |

En esa prueba dice "la administración" porque su supervisor no tiene teléfono; con teléfono, dice "su supervisor".

En `sin_sitio_no_hay_cobertura.sql`, `quien_va_en_camino.sql` y `turno_doble_y_supervisor_cubre.sql`, además, se atrasaban las horas de un solo sitio, y una misma persona quedaba llegando a un sitio antes de salir del anterior. Con las horas en orden, pasan.

Para esa corrida, un ayudante que no va en la migración volvía a calcular las estancias cuando una prueba cambiaba a mano la hora de un acta. También contestaba, con lo que dice la dueña, a los dos nombres viejos (`private.post_holders` y `private.post_occupants`) que usan 10 de las pruebas; al programar, esas líneas pasan a la dueña, como ya se probó con `supabase/tests/demo_viva.sql`. `orden_de_candados.sh` se corrió de las dos maneras: sin el ayudante, la lectura de todos los candados pasa; con el ayudante, pasan todos los recorridos (sin él, el sitio de prueba atrasa a mano la hora de un acta y dos recorridos no llegan). Al programar, las pruebas usarán una sola función de apoyo para adelantar el tiempo de todos los hechos juntos.
