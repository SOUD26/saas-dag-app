# Diseño: una sola escalera para todas las alertas

PR 226. Reemplaza el diseño anterior de este archivo. Esta versión es la aprobada el 25 de diciembre más una sola enmienda: lo que apareció al escribirlo y probarlo, y el diseño del PR 258, que se cerró para venir aquí ("Tocar una alerta no choca con quien guarda algo en ella"). Modelo de Isaac (25 dic 2026): se define el tipo de alerta, cómo escala y sus tiempos; suena primero al supervisor del sitio, luego a monitoreo y al final a administración; el administrador cambia los tiempos por sitio; un tipo nuevo se agrega en la base.

## Causa raíz

Nace en la base. Desde el 5 de diciembre existe la tabla de tipos, pasos y minutos (`alert_rules`, `alert_alarm_steps`, `site_alert_timing`), pero **nada que suene la lee**: solo un reloj de prueba. A quién le suena y cuándo lo deciden más de diez funciones, cada una con su lista. De esa causa salen todas las fallas que se venían arreglando una por una: un "Entendido" que calla a todos, un mensaje que detiene la subida, una roja que deja de subir a las 12 horas, un "voy" que se renueva sin fin, un mismo hecho que les suena a personas distintas según qué función lo vio, y un color que se pisa cuando alguien la atiende.

## La tabla

Minutos desde que nace la alerta, de fábrica:

| Fila | Supervisor del sitio | Monitoreo | Administración |
|---|---|---|---|
| Roja | 0 | 8 | 18 |
| Naranja | 0 | 16 | 36 |
| Guarda no responde | 0 | 2 | 5 |
| Sitio sin ningún guarda | 0 | 8 | 18 |
| Avisos de configuración, llegada por revisar y justificaciones repetidas | no | no | 0 |
| Supervisor sin actividad | 0 | 0 | 0 |

- **Un tipo es una fila**: nombre, color y, solo si los necesita, pasos propios. Sin pasos propios usa los del color que la alerta tiene en ese momento. Se busca en este orden: tipo en ese sitio, tipo, color en ese sitio, color. Así, cambiar "Roja" en un sitio no toca a los tipos con pasos propios.
- **A quién le suena lo dice solo la fila de fábrica.** El sitio guarda minutos, nunca destinatarios.
- **"Guarda no responde"** queda como fila, sin nadie que la cree todavía: hoy ninguna función detecta ese hecho. Nace con la foto con alarma (contrato v2, sección 7).
- **"Sitio sin ningún guarda"** es el puesto vacío cuando tampoco queda nadie en los demás puestos del sitio. "Puesto sin guarda" queda para cuando otro guarda sigue ahí. Por ahora no tiene pasos propios y usa los de la roja; el PR de "Aplazar" le agrega 0/2/5 y no toca nada más. Así nadie despierta al administrador antes de que exista cómo aplazar.
- La fila lleva un dato más: hasta cuántos minutos vale una llamada que confirma (`call_max_min`: 60 en "Sin señales", 15 en las otras dos de presencia, vacío si no aplica).
- Si solo la calma alguien que va a ese puesto y si se puede decir "voy" ya lo contesta la tabla de hechos del PR 237 (`private.alert_kinds`). Este PR lo lee de ahí y no lo repite.
- **Agregar un tipo** son dos filas y ninguna función: el hecho en `private.alert_kinds` (nombre, qué significa y de quién es el problema, obligatorio) y su fila en `public.alert_rules` (color y, si los tiene, pasos).
- **Una fila que les suena a todos a la vez, o a uno solo, es de un solo paso**: avisa una vez, no sube y no "llega" a administración (configuración, llegada por revisar, supervisor sin actividad). Como hoy.
- **El número del paso dice siempre a quién le toca**: 1 supervisor del sitio, 2 monitoreo, 3 administración. Una empresa sin monitoreo pasa del 1 al 3.
- Una amarilla no tiene pasos: es un aviso para ver, no suena ni sube. Es lo que ya pasa hoy.
- **Referencia, con motor propio que no se toca:** pánico en turno 0/0/2; SOS fuera de turno con sitio 0/2/5 (en su propio PR); SOS sin sitio, monitoreo 0 y administración 5 (PR 225); SOS en ruta 0/0/0.

## Las tres reglas

1. **Suena por pasos.** Empieza en el primero que tenga a alguien que pueda oír; un paso sin nadie se salta. Al subir, a los de abajo les sigue sonando. **Una alerta nunca baja de paso**, y los minutos cuentan desde que entró en él. El primero empieza cuando suena por primera vez.
2. **Solo la calla una persona con nombre y hora**, una a la vez. Si llega la hora y no cumplió, avisa que no puede, pide correr la hora por segunda vez o deja de poder ir, vuelve a sonar y sube al siguiente. **Correr la hora se acepta una vez por alerta**, con motivo y sin que suene; la segunda la decide el paso siguiente. En administración ya no hay siguiente: le vuelve a sonar a ella, y ninguna hora que se ponga ahí, ni un "Entendido", pasa de una hora.
3. **El administrador cambia los minutos por sitio**, entre el mínimo y el máximo que trae cada paso de la fila (5 a 60 en las normales; en "Guarda no responde" el mínimo es el de fábrica). Los del pánico, no.

**Lo que se toca y a la vez la hace subir no la calla.** Si quien toca "Entendido" lo hace en el mismo acto en que la alerta sube, su teléfono vuelve a sonar: los avisos de un solo teléfono valen para el paso en que se dieron.

Todo lo demás sale de ahí. "Entendido", "Lo llamo", "Envío apoyo", el "voy" de monitoreo y un texto no traen hora: callan solo el teléfono de quien los tocó, hasta que la alerta suba o alguien no cumpla. Mandar a alguien a cubrir, "Voy en camino" y la llamada que confirma sí la traen. Al marcar "Llegué", la hora pasa a ser 15 minutos después, para resolver; otra llegada en el mismo paso no da 15 más. Si otra persona quiere ir, reemplaza a la primera ("Cambiar a quien va", con los permisos de hoy: monitoreo no cambia a quien puso el supervisor) y a esa le llega "Ya no vaya". Es un compromiso nuevo, con nombre y hora; si llega más tarde que la primera, la tabla que sigue dice cuándo suena.

**Correr la hora** (Isaac, 25 dic, `cmsg_01TX43QbsF339eUqDUfQV4WuFf3YQYWg37XDVW9mpeouTD`; contrato v2, sección 4, "Me atraso"):

| | Qué pasa |
|---|---|
| Primera vez en la alerta | Con motivo y hasta el máximo para llegar que tiene la empresa. Se acepta, sigue amarilla y callada para todos, y queda en el caso. Monitoreo sigue sin poder quitar a quien puso el supervisor |
| Segunda vez, con la hora anterior todavía por cumplirse | Da igual quién la pida (quien va, el supervisor, monitoreo o administración) y con qué versión de la app. No se corre: la alerta vuelve a su color, sube un paso y suena hasta que alguien decida. La hora que ya tenía sigue escrita |
| Quién decide | **Esperarlo**, con hora: alguien del paso en que quedó la alerta o de uno más alto, y no quien va (en administración sí, porque no hay nadie más arriba). **Mandar a otro**: supervisor, monitoreo o administración, como cuando alguien no llegó a su hora |
| La alerta ya está sonando y alguien de un paso más bajo, o quien va, vuelve a pedir esperarlo | No calla ni sube otra vez: ya está sonando. Queda en el caso y se le dice quién decide |
| Mandan a otro **porque la alerta está sonando** (no llegó, avisó que no puede o pidió la segunda hora) | Se acepta aunque llegue más tarde que el primero: callada hasta la hora del nuevo, con el máximo de siempre para llegar. La alerta sigue en el paso al que subió y no recupera la hora gratis |
| Cambian a quien va **mientras la alerta no está sonando**, y el nuevo llega antes o a la misma hora | Se acepta, callada. No gasta la vez |
| Lo mismo, y el nuevo llega más tarde, con la vez sin usar | Se acepta, callada hasta la hora del nuevo. Gasta la vez |
| Lo mismo, y el nuevo llega más tarde, con la vez ya usada | El cambio vale: va el nuevo, con su hora, y al primero le llega "Ya no vaya". Pero la alerta sube un paso y suena, y ese paso decide esperar al nuevo o mandar a otro. Nadie tiene que frenar al nuevo mientras tanto |
| La misma promesa falla y después llega el motivo ("No puedo llegar" guardado sin señal, o su cuenta desactivada después de la hora) | Una promesa falla una sola vez: ya subió. El motivo queda en el caso y vuelve a sonar en el paso en que está, sin subir otra vez |
| Al puesto le faltaba más de uno y va otra persona a tiempo | Suena y sube porque uno falló, y desde ahí se espera a la otra hasta su hora. El mensaje dice quién sigue en camino |
| Nadie decide | Sigue subiendo por sus minutos. Si quien va llega, vale su llegada. Si pasa la hora que tenía, queda como que no llegó (`cover_failed`) |
| No llegó a la hora corrida, o avisó que no puede | Lo de siempre: vuelve a sonar y sube. Esperar otra vez a esa misma persona también lo decide el paso en que quedó |

**Solo `private.alert_commit` escribe que una promesa se rompió.** El puesto vacío (`private.post_empty_check`) no lo decide por su cuenta aunque pase primero: mientras la dueña no lo escriba, para él esa persona todavía va. Y antes de darla por vencida vuelve a mirar con el sitio tomado: si entretanto llegó, le dieron más tiempo o terminó su ida, no venció nada.

Todas las filas las contesta una sola función, `private.alert_commit`, con tres datos de la alerta: si está sonando, si la vez ya se usó y si la hora nueva es más tarde que la escrita. Quién la pide solo cuenta para saber si puede decidir.

**Alerta cerrada por una persona con el puesto vacío.** Una sola regla: **cerrarla no devuelve nada ni cambia lo prometido.** El paso, los minutos, la promesa de quien va y la única vez de correr la hora son del problema (ese puesto vacío), no del renglón de la alerta. Lo único que da cerrarla son 30 minutos de silencio, y solo mientras no vaya nadie. Si alguien va, vale su hora, igual que con la alerta abierta.

| # | Con la alerta ya cerrada | Qué pasa | Caso |
|---|---|---|---|
| 1 | No va nadie, y nadie manda a nadie. Lo mismo si quien iba ya había pedido la segunda hora: su promesa ya no vale | Vuelve a los 30 minutos del cierre (los que diga el sitio) con los minutos que llevaba: con los tiempos de fábrica, en el paso siguiente | C89 |
| 2 | No va nadie, y mandan a alguien (o deciden esperar al que pidió la segunda hora) | Desde ahí vale su hora y ya no cuentan los 30 minutos. La vez queda como estaba | C90 |
| 3 | Quien va llega y cubre el puesto | El problema terminó: no vuelve ni suena. Si el puesto se vacía otra vez antes de 30 minutos, sigue en su paso y con la vez como estaba; después, empieza de cero | C91 |
| 4 | Quien va no llega a su hora | Vuelve a esa hora, sube un paso y suena, aunque la hayan cerrado un minuto antes | C92 |
| 5 | Quien va avisa que no puede, o deja de poder ir (lo desactivan, lo quitan del sitio) | Vuelve en ese momento, sube un paso y suena | C93 |
| 6 | Corre la hora por primera vez, la pida quien la pida | Sigue cerrada y callada hasta la hora nueva. Gasta la vez | C94 |
| 7 | Corre la hora por segunda vez, la pida quien la pida | Vuelve en ese momento, sube un paso y suena. Ese paso decide esperarlo o mandar a otro | C95 |
| 8 | Lo cambian por alguien que llega antes o a la misma hora; o más tarde, con la vez sin usar | Sigue cerrada y callada hasta la hora del nuevo. Solo la segunda gasta la vez. Al primero le llega "Ya no vaya" | C96 |
| 9 | Lo cambian por alguien que llega más tarde, con la vez ya usada | Va el nuevo y al primero le llega "Ya no vaya", pero la alerta vuelve en ese momento, sube un paso y suena. Ese paso decide | C97 |

- **Quién lo contesta.** `private.alert_commit`, la misma de la tabla de arriba y con las mismas respuestas: que esté cerrada solo cambia la fila 1. `private.post_empty_check` deja de decidirlo (hoy espera 30 minutos y además no la revive mientras alguien vaya a tiempo, y por eso correr la hora la callaba sin fin). Le queda ver si el puesto sigue vacío y si alguien lo tuvo desde el cierre, y abrirla.
- **"Vuelve"** es lo de hoy: el puesto abre otra vez su alerta, atada a la que cerraron y diciéndolo. Nunca nacen dos por la misma falta: "Dijo que cubría y no ha llegado" no nace si el puesto tiene una cerrada con el problema vivo.
- **En administración** no hay paso siguiente: en las filas 4, 5, 7 y 9 le vuelve a sonar a ella.
- **Si el puesto ya no está vacío**, la cerrada no vuelve, como hoy.
- **Se puede mandar a alguien con la alerta cerrada y el puesto vacío.** Hoy la puerta de mandar a cubrir solo mira si hay una alerta abierta; pasa a aceptar también esta, porque lo que toca es justamente mandar a alguien.
- **Si mientras tanto nace otra alerta del mismo puesto** (por ejemplo, "El relevo no llegó"), hereda lo mismo que heredaría la que vuelve: el paso, los minutos, la vez y, si alguien va a tiempo, su hora.

- **Por qué cambiar de persona no puede ser siempre gratis.** Garita vacía, le suena al supervisor. Manda a [Persona A] para las 18:52; a las 18:51 la cambia por [Persona B], 19:36; a las 19:35 por [Persona A] otra vez, 20:20; y así toda la noche sin que le suene a nadie más. Con la tabla, el segundo cambio, a las 19:35, le suena a monitoreo. El modelo lo prueba: si se quita esa fila, encuentra cómo callarla para siempre.
- **Es una por alerta, no por persona.** Si fuera por persona, turnándose la callarían toda la noche. Se hereda junto con el paso: si no, un hecho que va y vuelve daría otra. Adelantar la hora no cuenta.
- **Monitoreo y a quién puede cambiar.** Hoy no puede cambiar a quien mandó el supervisor o la administración hasta que se le pase la hora. Pedir la segunda hora cuenta como no llegar a la suya, desde que suena hasta que alguien decide. No es un permiso aparte: `private.post_on_way` ya dice si quien va "va tarde" y las puertas de mandar a cubrir ya le preguntan. Ese dato pasa a ser "su promesa ya no vale": la escribe `private.alert_commit` en el envío y la lee `private.cover_promise`, la misma para todos.
- **Una sola hora.** Hoy `private.cover_deadline` corta a los 45 minutos de haberlo mandado aunque se haya aceptado una hora más tarde, y sonaría antes de tiempo. La hora aceptada manda; los minutos de la empresa valen solo si no se dijo hora.
- **Si todavía no hay alerta en el puesto,** la hora corrida se anota en el envío (`public.shift_cover_eta`, columna `moved_at`; un reemplazo la hereda) y la alerta que nazca la recibe. La segunda, sin alerta, hace nacer "Dijo que cubría y no ha llegado" en su primer paso, y ese paso decide. Esto es solo si no hay ninguna, ni abierta ni cerrada por una persona con el puesto todavía vacío: con una cerrada vale la tabla de arriba.
- **La llamada que confirma no es correr una hora:** repetirla sube un paso y calla hasta la hora nueva.
- **El botón "Me atraso"** sale junto a "No puedo llegar" a quien va a cubrir, guarda, supervisor o administrador. Hoy no existe y solo corre la hora quien manda gente. Sale por la misma cola del teléfono, con su id y la hora del toque, y repetirlo no hace nada. Sin señal, la pantalla dice que el aviso no ha salido y que vale la hora de antes. Si entra cuando la alerta ya volvió a sonar, no la calla: queda en el caso como pedido para quien decide. Si entra cuando ya mandaron a otro, no cuenta y se le dice.

**Si llega después de que le dijeron "Ya no vaya".** Lo preguntó Isaac y está decidido (24 dic, `cmsg_01TX43QbsF339eUqDUfQV4WuQLq5HBcyYBWYTGPm4L1CmR`; contrato de turnos, P4). **Este PR no lo cambia; lo cambia la etapa 2 del PR 224**, que tiene su propio diseño, y lo decide `private.post_may_enter`.

| | Hoy, y con este PR | Con la regla P4 (etapa 2 del 224) |
|---|---|---|
| El puesto ya tiene guarda | "Llegué" no se le acepta como cobertura. Si aun así recibe el puesto, `public.record_handover` y `private.submit_handover_do` no miran que le dijeron "Ya no vaya", y `private.handover_displace` saca al que estaba | No entra. Lee "Garita ya la tiene [Persona B]. Llame a su supervisor" |
| El puesto sigue vacío | Lo mismo: si lo recibe, nadie mira que le dijeron "Ya no vaya" | Entra si su GPS o el QR lo confirma ahí. A [Persona B], que venía, le sale "Ya no vaya", y el supervisor ve que cubrió [Persona A] |

En esta escalera los dos casos ya tienen respuesta: si alguien recibe el puesto, la causa terminó y la alerta sigue lo de siempre (C49). Que se atrasó queda anotado en el caso, llegue o no.

**El paso, los minutos y quién va viven en la alerta, y en ningún otro lado.** De quién es el problema lo dice un dato del hecho: la columna `problem_of` de `private.alert_kinds`. Es obligatoria y sin valor de fábrica: un hecho nuevo no se puede guardar sin ella.

| Valor | Hechos | Su dueño |
|---|---|---|
| `guarda` | Sin señales, sin ubicación, fuera del puesto, y las viejas de presencia | ese guarda en ese turno |
| `puesto` | Puesto sin guarda, puesto sigue sin guarda, sitio sin ningún guarda, los tres de "El relevo no llegó", no ha iniciado su turno, no entregó el puesto, falta un guarda, dijo que cubría y no ha llegado, y las viejas de relevo y de inicio | ese puesto. Si la alerta no trae puesto, el guarda que falta en ese turno. Nunca el sitio |
| `alerta` | Todos los demás: algo que pasó una vez (un incidente, una foto, una ronda, una visita) o un aviso | ella misma: no hereda nada |

**Cada hecho conserva su propia alerta y se cierra con su hecho**, como hoy. Este PR no junta alertas: `private.alert_one_case` sigue juntando lo que ya junta y nada más. Lo que agrega es una sola pregunta al nacer cada alerta: ¿su dueño viene de otra? Hereda el paso y los minutos en tres casos:

1. **Ya tiene otra abierta que suena.** No suenan una amarilla, "Cubierto, por decidir" ni "Volvió sola" en administración: de esas no se hereda.
2. **La anterior terminó hace menos de 30 minutos.** Si Pedro cubre el puesto, la falta de Beto terminó; si se va cinco horas después, la nueva empieza en el minuto 0.
3. **Una persona cerró la anterior con el hecho todavía vivo**, y por eso vuelve. Hereda aunque tarde más de 30 minutos en volver.

Si hay varias, cuenta la que va en el paso más alto; a igual paso, la que lleva más minutos en él, y a iguales minutos, la última que nació. Si por los minutos heredados ya le tocaba subir, sube un paso, y el siguiente cuenta desde que suena. En cualquier otro caso empieza en el minuto 0 de su fila; también si no se sabe con certeza de quién es.

- **Quién va se hereda solo si esa persona va a ese mismo puesto o por ese mismo guarda**, y sigue a tiempo. Si no, la nueva heredaría un silencio que nadie prometió. De una que cerraron a mano se hereda solo quien va a cubrir el puesto vacío (tabla anterior); los 30 minutos del cierre nunca, porque no son la promesa de nadie.
- **No se hereda que quien iba a cubrir no llegó** (`cover_failed`): es un hecho de la anterior, que ya queda por decidir. La nueva la cierran los de siempre.
- **Con dos alertas abiertas del mismo dueño, cada una se atiende por su lado.** Un "voy" dicho después calla solo la alerta en que se dijo.

**Cuándo terminó la anterior** es cuando terminó su causa o cuando llegó quien la cubrió, también si sigue abierta en administración esperando que alguien la cierre.

Lo decide `private.alert_problem` una sola vez, al nacer la alerta, leyendo las de ese dueño. Ningún reloj lleva otra cuenta. Los 30 minutos son un número fijo, no un ajuste. Cuándo vuelve una cerrada a mano: con el puesto vacío, la tabla "Alerta cerrada por una persona con el puesto vacío"; con un guarda, lo sigue decidiendo `private.presence_check`. Las dos de hoy (`private.post_empty_check` y esa) siguen distinguiendo si desde entonces hubo alguien en el puesto o si el teléfono volvió. Hoy un teléfono que se calla otra vez horas después revive la alerta vieja (`private.alert_cause_resume`): eso queda solo para antes de 30 minutos.

**Juntar no atrasa.** Cuando `private.alert_one_case` junta un aviso rojo a un caso naranja más viejo, el caso pasa a rojo con los minutos que ya llevaba: nunca suena después de lo que habría sonado solo. Lo que el PR 224 agregue para dejar uno de dos casos abiertos del mismo puesto (`private.alert_keep_highest`) sigue esta regla: el que queda conserva el paso más alto de los dos, con la hora en que se llegó a él, y si ya le toca subir se lo dice a `private.alert_climb`. Esa función va en el código del 224, no en este.

**Dos hechos a la vez y termina uno.** Corrido en una base local con el código de hoy: 1.444 parejas de las 58 formas, y aparte las de dos guardas y las de ubicación y señal que van y vienen (`diagnosticos/casos-rediseno-pr-226/dos-hechos-a-la-vez.md`). 299 no se pueden armar (la segunda impide la primera). En las otras 1.145, al terminar una, el otro hecho conserva su alerta, terminó también, o lo sigue otra que está abierta ("Sin señales" cuando el teléfono calla, "Puesto sin guarda" cuando el puesto queda vacío). Como este PR no cambia qué se junta ni qué se cierra, tiene que dar lo mismo después (C74). Medido después, con este código, en las 1.083 parejas cuyo primer hecho puede terminar: 1.078 iguales. En 4, la segunda alerta nació cuando la primera ya iba con administración: hereda ese paso, y ahí las de presencia esperan a una persona, como hoy. En la otra, "Dijo que cubría y no ha llegado" nace a la hora prometida (10 minutos) y no a los 45 de hoy, y en esos 35 minutos de menos no alcanza a nacer "Falta un guarda en el puesto".

Hay un solo hueco, es de hoy y queda para el PR siguiente: en un puesto de dos en que faltan los dos, hoy nace una sola alerta para el puesto; cuando llega uno, esa termina y "Falta un guarda en el puesto" tarda 11 minutos en nacer. Con este diseño, al nacer sigue en el paso de la anterior y no empieza de cero.

- **Por qué "del puesto" son más que los vacíos.** Hoy `private.alert_one_case` ya junta los de relevo e inicio de un puesto en una sola alerta y le cambia el título. Con otro dueño, el problema cambiaría de dueño dentro de la misma alerta.
- **Las 58 formas de crear una alerta**, corridas en una base local: 4 del guarda, 11 del puesto y 43 de cada alerta, ninguna ambigua (`diagnosticos/casos-rediseno-pr-226/58-formas.md`, en los archivos del proyecto). Una nace hoy sin su dato, "Dijo que cubría y no ha llegado": pasa a nacer con el puesto de su turno. Si a una del guarda le faltara el guarda, no se pierde: cuenta como `alerta` y queda anotada como falla.
- **Límite que se acepta: a veces suena de más, nunca de menos.** Si el puesto se cubre con la alerta ya en administración y se vacía otra vez antes de 30 minutos, a administración le suena de una vez. Y un guarda con dos hechos a la vez (sin ubicación y fuera del puesto) sigue teniendo dos alertas, como hoy.
- En un puesto vacío solo sirve la promesa de quien va a cubrirlo.
- De "Fuera del puesto" a "Puesto sin guarda" cambia el dueño: empieza en el primer paso y suena de una vez, porque ese "voy" no era para cubrir.
- **El inicio de turno sin GPS** hoy cierra una naranja y abre una roja por lo mismo (`private.shift_location_tick`). Es el mismo hecho que empeora: queda una sola alerta que cambia de color y de título y sigue en su paso. Su dueño es ella misma. Si además nace "Guarda sin ubicación", son dos, como hoy; juntarlas es del PR siguiente.

**Número de caso y administración son dos cosas.**

| | Cuándo | Quién lo decide |
|---|---|---|
| Tiene número | Nace con él (pánico, incidente), alguien toca "Abrir caso", queda una falta por decidir, se cierra con falta o pasa a administración. Como hoy | `private.alert_is_case` y `public.alert_open_case` (PR 249), sin cambios |
| Está en administración (`escalated`) | Paso 3 de una fila de más de un paso: llegó al último paso, alguien tocó "Pasar al administrador", se reabrió, el puesto quedó cubierto y falta decidir, o el resultado del teléfono está entre los que su fila manda directo. Como hoy, menos lo primero, que antes era a la vez que monitoreo | `private.alert_climb` |

**Los pases directos son un dato de la fila** "Sin señales" (`straight_to_admin`), los cuatro resultados que hoy ya pasan directo: no coincide, sin comprobar, corte a mano (también si el guarda no contesta) y se repite (3 en 7 días). Salen del plan que Isaac aprobó el 21 dic (`cmsg_01TX43QbsF339eUqDUfQV4Wu85V1SxyCD1uFjVRFHeeLSa`) y de lo que dijo del corte a mano el 22 dic (`cmsg_01TX43QbsF339eUqDUfQV4Wu1pfURwgUFq7yp1w6NH7sUA`). "Sin comprobar" no lo pidió él: salió de la revisión del PR 189 y ya funciona así. Este PR no cambia ninguno.

**Quién la cierra** no cambia. Fuera de administración la cierran supervisor, monitoreo o administrador (solo el administrador: la llegada por revisar, el corte a mano y, como hoy, la que tuvo a alguien que iba a cubrir y no llegó, aunque todavía vaya con monitoreo; si el puesto se cubre, esa queda por decidir), y se cierra sola si la causa termina, salvo que se espere la respuesta del guarda (`private.alert_return_holds`); tener número no lo impide. En administración, lo que dice `private.case_admin_only`: solo el administrador si la pasó una persona, si se reabrió o si fue corte a mano; si subió sola por tiempo, también supervisor y monitoreo. Ahí tampoco se cierran solas las de presencia, puesto vacío, relevo e inicio de turno; las demás sí, como hoy (falta un guarda, visitas que salen, números de emergencia, monitoreo y supervisor que vuelven).

**Por qué no se puede callar sin fin.** Cada hora que no se cumple sube un paso, cerrarla con la causa viva no detiene los minutos ni cambia lo prometido, y la hora se corre una sola vez. Solo hay tres pasos. El modelo (`docs/disenos/una-alerta-no-se-calla-gratis.modelo.py`) recorre, en cualquier orden y minuto a minuto, todas las jugadas de una persona, también con la alerta cerrada (cerrar, mandar a alguien, correr la hora, cambiarlo por otro, avisar que no puede, llegar): con todos de acuerdo en callarla, a administración le suena a más tardar en 4 h 26 min en una roja y 4 h 44 min en una naranja (3 h 28 min si es un puesto vacío en roja), y ya ahí nunca pasa más de 2 h 27 min sin volver a sonar. Si se quita una regla, el modelo encuentra cómo callarla para siempre. El límite: usa 45 minutos para llegar y 30 para que vuelva una cerrada; si la empresa pone más, el máximo crece igual (con los dos pasos en 60, 8 h 6 min). Hoy se permite hasta 8 horas para llegar, y la ficha del sitio lo avisa.

**El peor caso, paso a paso.** Garita queda vacía a las 18:00, roja, con los tiempos de fábrica. Hace falta que el supervisor y monitoreo esperen siempre al último minuto y que además cierren la alerta sabiendo que el puesto sigue vacío:

| Hora | Qué pasa | Calla hasta |
|---|---|---|
| 18:00 | Le suena al supervisor | |
| 18:07 | Un minuto antes de que le toque a monitoreo, el supervisor la cierra con el puesto vacío y sin mandar a nadie | 18:37 |
| 18:36 | Un minuto antes de que vuelva, manda a [Persona A], que llega a las 19:21 | 19:21 |
| 19:21 | [Persona A] no llega: vuelve, sube y le suena a monitoreo | |
| 19:30 | Un minuto antes de que le toque a administración, monitoreo la cierra igual | 20:00 |
| 19:59 | Manda a [Persona B], que llega a las 20:44 | 20:44 |
| 20:43 | [Persona B] toca "Me atraso": 21:28. Es la única vez | 21:28 |
| 21:28 | No llega: vuelve, sube y le suena a administración: 3 h 28 min | |

Sin mala intención es mucho menos: a las 18:02 mandan a [Persona A] para las 18:47, corre su hora a las 19:32 y no llega. A las 19:32 le suena a monitoreo y, si nadie hace nada, a administración a las 19:42: 1 h 42 min. Si nadie toma la alerta, a los 18 minutos. Cada cierre y cada hora quedan en el caso con nombre. Las 4 h 26 min son de otro tipo de alerta, en que además cabe una llamada que confirma de una hora y alguien que llega y tarda 15 minutos en resolver.

**El reloj es uno**, `private.alert_ladder_tick`, cada minuto. Para cada alerta abierta: si el compromiso no se cumplió, se lo dice a `private.alert_commit`; si le toca subir, a `private.alert_climb`; si nadie la lleva, la repite.

- **Un paso por vuelta.** Con el reloj atrasado, el paso siguiente cuenta desde que le tocaba, no desde que pasó el reloj.
- **Repetir.** Una roja que nadie lleva suena cada 5 minutos, en el paso que sea y sin límite de horas (hoy se calla sola a las 24). En administración, cualquier color, cada hora. Una fila de un solo paso avisa una vez.
- **Nadie puede oír.** No sale ningún aviso: el caso lo dice una vez, se vuelve a mirar cada minuto y suena cuando alguien se conecta. Si quien no puede oír es el del paso en que está, no espera sus minutos: sube.
- **Los minutos siguen corriendo aunque la causa termine o el puesto quede cubierto**, porque si vuelve antes de 30 minutos es el mismo problema; no suena ni sube mientras tanto. Solo se paran cuando el puesto deja de pedir guarda.
- **Un puesto que a esta hora no pide guarda no suena** (contrato de turnos, R19; Isaac, 24 dic, `cmsg_01TX43QbsF339eUqDUfQV4WuRuDtUgLmWN1s58iAwBzdEi`). La alerta que ya estaba abierta queda callada y a la vista, para revisarla y cerrarla. Si alguien iba y no llegó, deja de decir que va y lo escribe. Cuando el puesto vuelva a pedir guarda y siga vacío, suena en el paso en que iba, y los minutos de ese paso empiezan ahí.
- **Si algo falla al subirla** por tiempo, por una promesa rota o porque lo pidió una persona, no se guarda a medias: se deshace, el reloj lo intenta al minuto siguiente y a la persona se le dice. Si lo que se guardaba es otro hecho (nace la alerta, alguien recibe el puesto), que no se pueda avisar no lo deshace, y queda anotado en los fallos.

## Función dueña de la regla

| Regla | La única que la decide |
|---|---|
| A quién y cuándo suena cada paso | `private.alert_alarm_plan` (ya existe; lee la tabla) |
| De qué fila salen los pasos de un tipo: la suya o la de su color | `private.alert_row` (nueva) |
| Quiénes son los de un paso en un sitio | `private.step_people` (nueva) |
| Qué calla una alerta, para todos o para un teléfono | `private.alert_hold` (nueva) |
| Si una alerta está sin nadie que la lleve: lo que cuentan los tableros y las tarjetas | `private.alert_unattended` (nueva; le pregunta a la de arriba) |
| Quién se comprometió, hasta cuándo, si una hora más tarde se acepta callada o suena (la pida quien la pida y sea para la misma persona o para otra) | `private.alert_commit` (nueva). Es la única que escribe la promesa |
| Hasta cuándo es la promesa de un envío y si todavía vale: leerla | `private.cover_promise` (nueva) |
| Subir de paso, hacer sonar y pasar a administración | `private.alert_climb` (nueva) |
| De quién hereda el paso una alerta que nace, o si empieza de cero | `private.alert_problem` (nueva; lee el dato de `private.alert_kinds`). Se pregunta en un solo lugar, al nacer cada alerta, después de `private.alert_one_case`: una que ya se juntó no pregunta |
| Si una alerta que nace o que se reabre espera a alguien o ya terminó: quién va, quién la resolvió, o quién iba y no llegó | `private.alert_who_goes` (nueva; lo lee de lo que pasó en el puesto, con `private.post_on_way` y `private.post_broken`, y le pregunta a las tres de abajo). La llaman `private.alert_problem` y `public.case_reopen`; ninguna de las dos lo decide por su cuenta |
| Qué alertas resuelve alguien que cubre un puesto | `private.cover_ends` (nueva; la condición estaba escrita dentro de `private.cover_alerts`, que ahora le pregunta, igual que la de arriba) |
| Qué alertas resuelve un guarda que inicia turno | `private.start_ends` (nueva; la condición estaba escrita dentro de `private.late_start_close`, que ahora le pregunta, igual que `private.alert_who_goes`) |
| Qué alertas resuelve quien recibe o entrega un puesto | `private.handover_ends` (nueva; la condición estaba escrita dentro de `private.shift_end_close`, que ahora le pregunta, igual que `private.alert_who_goes`) |
| Los minutos de un sitio | `public.set_site_alert_steps` |
| A quién tiene que llamar una persona: "su supervisor", "la administración" o a nadie | `private.cover_off_who` (nueva). La usa la de abajo, y el 224 en sus propios mensajes |
| Qué se le dice a quien ya no va o ya no cubre | `private.cover_off_text` (nueva). Hoy lo escriben por su cuenta `private.shift_cover_do`, `private.cover_release` y `private.cover_end_without_site`; pasan a preguntarle |
| Si en el sitio queda algún guarda | `private.site_unguarded` (nueva; pregunta por cada puesto a `private.post_guards`) |
| Si un aviso nuevo se junta a un caso abierto, y a cuál | `private.alert_one_case` (ya existe). Desde ahora toma ese caso antes de juntarle nada |
| Dos casos de una empresa no llevan el mismo número | el índice único `alerts_case_no_uidx` de `public.alerts` |

## Qué se borra

| Hoy decide por su cuenta | Queda en |
|---|---|
| `private.case_escalate_tick`, `private.attend_tick`, `private.alarm_repeat_tick` y sus tres tareas programadas | `private.alert_ladder_tick` |
| `private.alert_auto_escalate`, `private.alert_escalate_unreachable` | `private.alert_climb` |
| `private.alert_recipients`, `private.alert_ring_audience` | `private.alert_alarm_plan` |
| `private.alarm_repeats` | `private.alert_repeats`, que solo dice si ya toca repetir; si está callada lo dice `private.alert_hold` |
| `private.case_left_alone`, `private.attend_applies`, `private.attend_alive` | `private.alert_hold` |
| `private.cover_alert_rows`, `private.cover_coming`, `private.cover_alert_tick`, `private.cover_alert_sync` | `private.alert_commit` |
| `private.cover_notify`, entera: su lista de administradores y monitoreo | La alerta suena por su paso. Los avisos de "🚗 [Persona A] va a cubrir" y "queda libre" que les mandaba a ellos no los reemplaza nada: se ven en el caso |
| `private.alert_level` y el color guardado dentro del compromiso (`attend_orig_sev`) | `severity`, que ya no se pinta |
| `private.alert_once` y su columna en `private.alert_kinds` | Los pasos: una fila de un solo paso no sube ni se repite |
| `public.set_alert_escalation`: un tiempo por empresa | `public.set_site_alert_steps`. A la app anterior le contesta que se cambia en la ficha del sitio |
| El modo fuerte (`for update`) con que 25 funciones tomaban la alerta | El modo suave (`for no key update`), como los puestos y los sitios |
| El índice `alerts_case_no_uidx` que cubría también las alertas sin número | El mismo índice, solo sobre las que tienen número |

Se vacían de esa decisión y quedan con lo suyo: `private.cover_arrival_tick` (queda avisarle a quien iba que su turno terminó), `private.post_empty_check`, `private.presence_check`, `private.patrol_missed_alert`, `private.relief_coverage_notify`, `private.photo_request_outcome`, `private.supervisor_idle_tick`, `private.shift_location_tick` y `public.submit_incident_report`. Los relojes que abren alertas de relevo y de inicio no se tocan: les basta con abrirla.

**"Dijo que cubría y no ha llegado"** deja de nacer ya subida. Si el puesto tiene una alerta abierta, es un compromiso que no se cumplió: sube esa. Si no tiene ninguna, nace como una roja más, en su primer paso. **No nace si el puesto tiene una cerrada por una persona con el problema vivo**: vuelve esa, como dice la tabla "Alerta cerrada por una persona con el puesto vacío" (fila 4), diciendo que quien iba no llegó. Si el puesto no está vacío, no vuelve, como hoy.

## Qué más cambia

- **No son escalera** y siguen igual, en una lista cerrada con su razón que lee la prueba C32: lo que se le dice al guarda sobre lo suyo (rondas, fotos, relevo, su turno), lo que se le contesta a quien preguntó o mandó, y los avisos de algo que ya pasó (`private.cover_arrive_do`, `private.cover_end_without_site`, `public.case_reopen`, y `private.entry_alert_open`, que se rehace para eso solo: al supervisor le llega que un guarda entró sin QR o que la llegada no cuadra, como dice el contrato de turnos).
- **Funciones nuevas que ayudan a las dueñas** (ninguna decide una regla):
  - De la escalera: `private.alert_next` y `private.alert_climbs_to` (cómo se llama el siguiente que puede oír, para los mensajes), `private.alert_first_people` (a quién se le cuenta que el guarda contestó, sin hacer sonar), `private.alert_nobody` (escribe en el caso que nadie puede oír), `private.alert_repeats` (si ya toca repetir), `private.alert_goes_straight` (lee `straight_to_admin`) y `private.alert_shift` (de qué turno es una alerta).
  - De la promesa: `private.alert_commit_write` (escribe a la persona y su hora; solo la llama la dueña), `private.commit_ask_text` y `private.commit_decides_text` (lo que lee quien decide y quien no puede decidir), `private.cover_moved` (si la vez ya se usó), `private.cover_decides`, `private.cover_next` y `private.step_of` (quién decide ahora, a quién le sonaría y de qué paso es una persona), `private.cover_at_tap` (de cuál de sus envíos habla un aviso guardado sin señal: el que estaba vigente cuando lo tocó) y `private.cover_failed_open` (abre "Dijo que cubría y no ha llegado").
  - Del puesto: `private.post_closed_case` (la que cerró una persona con el puesto vacío, si nadie lo ha tenido desde entonces), `private.post_broken` (la última promesa rota de ese puesto), `private.post_return_text` (por qué vuelve y quién la cerró), `private.shift_at_post` (si un turno es de ese puesto; en un sitio sin puestos, o con uno solo, basta el sitio) y `private.post_empty_cases` (las alertas abiertas que ya dicen que ese puesto está solo; `private.post_empty_case`, que ya existe, da la primera).
  - `private.cover_off_notify`: manda el texto de `private.cover_off_text` por la clave de siempre.
  - De lo que lee la pantalla: `private.alert_card_who` (quién va, hasta qué hora, qué pidió y quién decide; no decide si la promesa vale, se lo pregunta a la dueña), `private.commit_can_wait` (si quien mira puede esperar a la misma persona o le toca a otro), `private.post_on_way_json` (quién va a cada puesto, para elegir a quién mandar), `private.alert_close_warning` (el aviso antes de cerrar) y `private.case_admin_only_text` (por qué solo la cierra el administrador).
  - Al reabrir: `private.alert_true_color` (de qué color es una alerta que se cerró pintada de amarillo cuando el compromiso pintaba).
  - Solo mientras se publica, y la cuarta migración las borra: `private.alert_settled` y `private.alert_old_settle`. `private.push_enqueue` cambia en la segunda y vuelve a su texto de siempre en la tercera. Las tres, en "Publicar con gente adentro".
- **Columnas y valores nuevos.** `public.alerts`: `step` y `step_since` (en qué paso va y desde cuándo; vacío es que todavía no ha sonado), `step_from`, `attend_how`, `attend_note`, `attend_moved`, `attend_called` (ya se confirmó una vez por llamada) y `cover_failed`; `response_kind` acepta `call_ok` y `call_no_data` ("está ahí, lo confirmé por llamada" y "no tiene internet"). `public.shift_cover_eta`: `moved_at`, `broken_at` y `broken_why` (desde cuándo y por qué la promesa ya no vale), `asked_eta` y `asked_note` (la hora que pidió y nadie ha decidido), `delay_ids` (los "Me atraso" ya recibidos, para que uno repetido no cuente dos veces) y `off_closed_at`. `public.shift_events`: el motivo de fin `sitio_apagado`, para que "Ya no vaya" diga la causa verdadera. `private.alert_kinds`: se quita `once`; "Dijo que cubría y no ha llegado" pasa a pedir guarda, porque solo la calma alguien que vaya a ese puesto. `public.alert_alarm_steps`: cada número de paso tiene siempre el mismo público. `public.alert_ladder_shadow` y sus lecturas de prueba quedan como están y nadie las escribe.
- **Reabrir un caso** (`public.case_reopen`) devuelve la alerta con su color. Hoy una alerta que alguien atendía se cierra pintada de amarillo y así se guarda; la escalera solo hace sonar rojas y naranjas, y reabrirla la dejaría callada. El historial no se toca: el color se corrige al reabrir, sea de cuando sea el cierre.
- **`escalated_auto`** ("pasó sola") queda puesto en toda alerta que pasó el sistema a administración, también en las que pasaron antes de publicar. Es lo que mira "¿la puede cerrar el supervisor?": con las de antes contesta lo mismo que con las de ahora.
- **Tomar la alerta en modo suave.** En `private.alert_cause_end`, `private.entry_scan_add`, `private.panic_finish`, `public.alert_contact_guard`, `public.case_change`, `public.case_close`, `public.case_consequence_answer`, `public.case_consequence_set`, `public.fault_reply` y `public.phone_grant_decide`, solo el modo en que toman la alerta; en `public.case_close`, además, los dos mensajes de quién puede cerrarla. Las otras 15 ya se rehacen por la escalera o se borran. Mismos permisos y mismo orden de candados. La causa y las medidas están en "Tocar una alerta no choca con quien guarda algo en ella".
- **`private.alert_cause_ended`** recibe hace cuánto terminó: así `private.alert_cause_resume` revive la misma solo antes de 30 minutos.
- **Quien recibió un puesto y `private.shift_end_close`, `private.duty_end`, `private.outside_to_case`:** preguntan por la columna "Puesto vacío" y no por el tipo escrito, para que valga también en "Sitio sin ningún guarda", y no por el color pintado.
- **Leen la promesa por la misma puerta:** `private.guard_covering` y `public.my_cover_pending`. `private.cover_allowed` acepta mandar a alguien con la alerta cerrada y el puesto vacío. `private.shift_cover_do` deja además cambiar la hora de quien ya va en un turno de cobertura.
- **`private.monitor_gap_tick`** pierde su lista de administradores: "Sin monitoreo" avisa por su fila.
- **`private.alert_color`:** un pánico es rojo hasta que termina, lo atienda quien lo atienda.
- **Reabrir un caso** deja la alerta igual que si nunca se hubiera cerrado, pero con administración. La regla y las diferencias a propósito están en "Reabrir un caso: la regla y la tabla". Todo lo contesta `private.alert_who_goes`, la misma función que usa una alerta que nace; `public.case_reopen` escribe lo que ella diga y no agrega condiciones.
  - Para que nadie llegue ni cambie a quien va mientras se reabre, `public.case_reopen` toma antes el candado del sitio, en el orden de siempre: el sitio y después la alerta.
  - Un "voy en camino" o una llamada que no eran para cubrir el puesto se borran: esa persona contestó a la alerta que se cerró.
  - Si alguien va a cubrir y ya había pedido otra hora, la vez sigue usada.
  - Que un guarda salió y volvió sin recibir otra vez lo ve `private.post_empty_check`, el reloj que ya mira cada puesto cada minuto. Al reabrir una de puesto vacío se le pregunta de una vez, para que no suene en falso ese minuto.
- **Reabrir o pasar a administración un pánico** pasa por `private.alert_climb` sin pasos; el resto del pánico no se toca.
- **El corte a mano sin respuesta** manda un solo aviso, con un solo título.
- **"Llegué" en una alerta de puesto vacío** se acepta (la persona está ahí) y da los 15 minutos una vez por paso.
- **"Llegué al sitio" tocado en la alerta de un pánico** lo contesta la dueña de la llegada, `private.panic_arrive_do`. Hoy eso pasa solo en el SOS en ruta. En el pánico de un sitio, `public.alert_arrive` anota la llegada en la alerta y no en el pánico: a la hora que dijo, el pánico le vuelve a sonar a todos con "La ayuda no marcó llegada", aunque ya esté ahí. Las reglas del pánico no cambian: deja de sonar mientras alguien llegó, y lejos del sitio no cuenta.
- **Tablas.** `public.alert_rules`: columnas `call_max_min` y `straight_to_admin`, y las filas `roja`, `naranja` (que no salen en `public.alert_catalog`, no son tipos), `llegada_por_revisar`, `justificaciones_repetidas`, `guarda_no_responde` y `sitio_sin_guarda`. En `private.alert_kinds`, la columna `problem_of` (`guarda`, `puesto` o `alerta`): la migración llena todas las filas y después la vuelve obligatoria; y "La llegada no cuadra" y "Llegó sin leer el QR" pasan de la regla `otro` a `llegada_por_revisar`, y "Justificaciones repetidas" a su propia regla. `public.alert_alarm_steps`: pasos de esas filas; se quitan los de los tipos que usan los de su color. `public.site_alert_timing`: seguridad por fila, y se ata al tipo y no al paso, para que un tipo sin pasos propios también pueda tener minutos en un sitio. `public.alerts`: `attend_how` y `attend_note` (cómo se comprometió y su motivo), `attend_moved` (la hora ya se corrió una vez en esta alerta; solo la escribe `private.alert_commit`) y `cover_failed` (quien iba a cubrir no llegó: la lee `private.case_admin_only`). `step_from` dice de qué alerta heredó el paso; solo la escribe `private.alert_problem`. `related_alert_id` no se toca: quiere decir "una persona cerró o justificó esta otra y la condición siguió", y con eso `private.closed_alert_note` escribe "la justificación venció" y `private.presence_just_track` la marca como reaparecida. Una del puesto que nace sin puesto anota su turno en `shift_id`, que ya existe. `public.companies.alert_escalation_minutes` se queda sin lectores.
- **El hecho "sitio sin ningún guarda".** Un renglón más en `private.alert_kinds` (PR 237), `sitio_sin_guarda`: puesto vacío, le falta guarda, mismo título "Puesto sin guarda" para que la app instalada lo reconozca, y el detalle dice "No queda ningún guarda en el sitio". `private.post_empty_check`, que ya revisa cada puesto cada minuto, le pregunta a `private.site_unguarded` y, si la respuesta cambió, cambia el hecho con `private.alert_fact`, en los dos sentidos. Donde el 237 pregunta directo por `puesto_sin_guarda`, se pregunta por la columna "Puesto vacío". La diferencia entre los dos es de a quién le suena y cuándo, no de la pantalla: `private.alert_kind_card`, la que le dice a la app qué hecho es, contesta `puesto_sin_guarda` también para este. Así la hoja del administrador muestra lo mismo en los dos (a quién llamar y la conversación del caso, donde está "Voy a cubrir"), en la app nueva y en la instalada, que no conoce el nombre nuevo.
- **Columnas del compromiso.** `attend_*` guarda a la persona; `cover_event` y `cover_shift` dicen con qué cobertura va; el resto de `cover_*` queda como espejo para la app instalada y nadie más lo lee. Fuera del pánico solo las escribe `private.alert_commit`. `attend_state` gana el valor `cumplido`: quien iba ya está en el puesto. `private.alert_status` lo muestra como hoy "cubierto", y "falta decidir si fue falta" sigue saliendo de `review_pending`. `cause_ended_at` sigue siendo solo "volvió sola", de las de presencia. `private.cover_keep` deja de escribir en la alerta y se lo pide a la dueña. Cada acción queda además en el historial del caso.
- **Color.** `severity` ya no se pinta de amarillo cuando alguien va: el amarillo se calcula al mostrarla (`private.alert_color`) y el servidor lo manda siempre en `public.alert_card`, también con el motor nuevo apagado, para que la app instalada lo pinte igual. Subirlo o cambiar el hecho es solo de `private.alert_fact` (PR 237), que avisa a `private.alert_climb`. Dejan de escribirlo `private.alert_one_case`, `private.duty_end`, `private.cover_link`, `private.cover_arrived_apply`, `private.cover_release`, `private.fault_to_decide` y `private.post_guard_back`.
- **Resuelta o cerrada, nadie va en camino.** Al recibir alguien el puesto, `private.post_case_filled` se lo dice a `private.alert_commit` ("cubierto") con la persona que lo recibió, esté o no la alerta en administración: `private.fault_to_decide`, que la deja por decidir, solo lo hacía si ya estaba ahí, y la promesa de quien iba quedaba viva en una ya resuelta. Lo que lee la pantalla sigue la misma regla: `private.alert_card_who` no da a nadie en camino, y `public.alert_contacts` no lo pone como quien cubre, si la alerta está resuelta, revisada o cerrada. "¿Está abierta?" lo contesta la función de siempre, `private.relief_case_open`.
- **Por qué la tiene la administración lo dice la base.** Si la pasó el sistema, `private.alert_card_who` manda el motivo que dejó escrito `private.alert_climb` en el caso; si nació ahí por ser el mismo problema de otra (`step_from`), dice eso; y si el puesto ya está cubierto, dice que falta decidir, para no repetir un "sigue sin guarda" que ya no es verdad. La pantalla lo muestra tal cual, con la hora en que pasó. Hasta ahora decía siempre "Nadie la atendió a tiempo", que es falso si acaba de nacer o si el puesto ya está cubierto. Si la pasó una persona o la decide una persona por cómo volvió la señal, el texto no cambia.
- **Siguen leyendo si está en administración, sin cambiar:** `private.alert_owner`, `private.alert_is_case`, `private.alert_cause_over`, `private.alert_needs_person` y `public.supervisor_overview`. Lo que cambia es que solo `private.alert_climb` lo escribe.
- **Preguntan a las dueñas:** `private.alert_notify`, `private.alert_ring`, `private.alert_status`, `private.alert_state`, `private.alert_overdue`, `private.cover_alerts`, `private.cover_fills_post`, `private.cover_arrived_apply`, `private.cover_release`, `private.fault_to_decide`, `private.post_case_filled`, `private.post_empty_case`, `public.site_cover_open`, `public.alert_contacts`, `private.alert_group`, `private.alert_return_case`, `private.alert_return_settle`, `public.alert_respond`, `public.alert_arrive`, `public.alert_reply`, `public.case_escalate`, `public.cover_cant_arrive`, `public.case_reopen`, `private.photo_request_guard_msg`, `private.shift_cover_do`, `public.supervisors_status`, `public.sites_attention`, `public.alert_catalog`.
- **Con qué papel actúa cada persona** lo decide la dueña del PR 269, ya publicado (`docs/disenos/sitios-al-cubrir-monitoreo.md`): `private.acting_role`, y `public.alert_view_role` cuando hay una alerta. Todo lo que este PR rehace le pregunta. De ahí sale quién puede decidir que se espere a quien va (`private.commit_can_wait`): un supervisor que cubre monitoreo decide como monitoreo en los sitios que no lleva, y como supervisor en los suyos. Ocho funciones dejan de leer el papel de la cuenta, porque ya no eligen a quién le suena. Dos nuevas lo leen, y no deciden qué puede hacer nadie:
  - `private.step_people` arma la lista de a quién le suena cada paso: los supervisores del sitio, las cuentas de monitoreo y la administración, como hoy.
  - `private.cover_off_who` escoge las palabras "su supervisor" o "la administración" según quién lee.
- **Nueva para avisar:** `public.cover_delay`, el botón "Me atraso". Comprueba que quien toca es quien va y le pregunta a `private.alert_commit`. Preguntan también a esa dueña, en vez de contar por su cuenta: `private.post_on_way`, `private.cover_deadline` y `private.cover_link`.
- **"Ya no vaya" con el botón para llamar.** Hoy es solo una notificación: si la persona la borra, en la app no queda nada. Donde estaba la franja "Va a cubrir" queda una tarjeta con el mismo texto, hasta que la cierre, la manden a otro puesto, reciba uno o pasen 12 horas. La lee `public.my_cover_off`, con el texto de `private.cover_off_text`. El botón es el "Llamar a mi supervisor" que el guarda ya tiene, con la misma forma de elegir: el primer supervisor de su sitio, de la lista que el teléfono guarda (sirve sin internet). Si su sitio no tiene supervisor, o no tiene teléfono anotado, el texto dice "Llame a la administración" y no sale el botón: hoy el guarda no ve teléfonos de la administración y este PR no se los abre. A un supervisor también le dice "la administración", como ya hace el PR 225. A un administrador que iba a cubrir no le dice que llame a nadie: lee quién lo cambió. Que la cerró queda en el envío (`public.shift_cover_eta`, columna `off_closed_at`), no en el teléfono: si entra con otro, no le vuelve a salir. La escribe `public.my_cover_off_close`, por la misma cola: sin señal la tarjeta se va de una vez y el dato sale después; dos veces vale una. Un envío sin hora no tiene hoy renglón en esa tabla: la columna `eta` pasa a poder ir vacía. El 224 usa esta tarjeta.
- **Nueva para leer:** `public.site_alert_steps`, los minutos del sitio y de dónde salen.
- **Versión.** Lleva APK nuevo. Quien tenga el anterior no ve "Me atraso"; "No puedo llegar" y "Llegué" le siguen funcionando igual, y la hora se la corre quien manda gente volviendo a elegirlo, con la misma regla y el mismo resultado: la primera se acepta callada y la segunda suena y sube. El motivo ya es obligatorio en esa pantalla. El servidor no la rechaza, porque un rechazo deshace todo y no le sonaría a nadie; la pantalla vieja dice su "listo" de siempre y lo que pasó le llega como aviso.
- **Pruebas que se reemplazan:** `supabase/tests/escalera_sombra.sql` miraba el reloj de prueba, que ya no existe; lo suyo lo cubre `supabase/tests/escalera_de_alertas.sql`.
- **Documentos:** `docs/mapa-de-pantallas.md`, `docs/alertas-y-panico.md` y `docs/modulos-y-turnos.md` dejan de nombrar lo que se borra.
- **Pantallas.** Nuevas: `lib/screens/supervisor/cover_delay.dart` ("Me atraso": la pregunta de la hora y el motivo), `lib/screens/supervisor/cover_off_card.dart` (la tarjeta "Ya no vaya", para guarda, supervisor y administrador), `lib/screens/sites/site_alert_steps_card.dart` ("A quién le suena y cuándo") y `lib/screens/sites/call_confirm.dart` ("Lo confirmé por llamada"). El color, "sin atender" y quién va salen de `public.alert_card`; ninguna pantalla los calcula. También cambian de texto o de dato `lib/alerts/alert_card.dart`, `lib/screens/sites/alert_history.dart`, `lib/screens/supervisor/cover_active.dart`, `lib/screens/admin/supervisor_file_page.dart`, `lib/screens/admin/supervisors_status_card.dart` y `lib/screens/supervisor/site_board.dart`, donde todavía hablen del tiempo por empresa. `lib/screens/supervisor/cover_cant_arrive.dart` (la cola y el botón de al lado), `lib/screens/supervisor/cover_arrive.dart` y `lib/screens/guard/guard_home.dart`: "Me atraso". `lib/screens/supervisor/shift_cover.dart`: "Esperar a [persona]" al lado de "Cambiar a quien va". En la ficha del sitio, tarjeta "A quién le suena y cuándo", tipo por tipo, con "todas las rojas" y "todas las naranjas" arriba (dice cuáles no cambian por tener pasos propios), separada de la que ya existe ("Tiempos de alertas" dice cuándo se crea una alerta de presencia, y no cambia). `lib/screens/admin/escalation_card.dart` pierde ese tiempo y enlaza a la ficha. `lib/screens/sites/alert_attend.dart` y `lib/screens/sites/alert_chat.dart`: quién va, hasta qué hora y por qué. Dejan de deducir quién va por su cuenta y usan lo que manda el servidor: `lib/screens/sites/alert_cover.dart`, `lib/screens/sites/case_panel.dart`, `lib/screens/sites/site_alerts_card.dart`, `lib/screens/admin/admin_data.dart`, `lib/screens/admin/alert_views.dart` y `lib/screens/admin/relief_contacts.dart`.

**Tiempos ya cambiados.** En la base real no hay ninguno (dos empresas, las dos con el de fábrica, y cero por sitio). Si al publicar alguna empresa lo tuviera distinto, se copia a cada uno de sus sitios como tiempo del supervisor (la mitad en las rojas, igual que hoy) y se anota en la bitácora.

**Lo que hoy pasa, contra lo que pasará.** La lista completa, botón por botón y cierre por cierre, salió de correr 239 situaciones en una base local con el código de hoy, no de leer el código: `diagnosticos/casos-rediseno-pr-226/botones-y-cierres.md`. Lo que cambia:

| Hoy (medido) | Queda |
|---|---|
| Una naranja les suena a monitoreo y administración a la vez a los 16 min, y una roja a los 8 | Monitoreo a los 16 y administración a los 36; en la roja, 8 y 18 (Isaac, 25 dic) |
| "Entendido", "Lo llamo", "Envío apoyo" y el "voy" de monitoreo callan a todos 15 min (8 en la roja) | Callan solo ese teléfono |
| Un texto, o convertir una novedad en incidente, deja la alerta sin subir nunca; un mensaje del guarda reinicia la cuenta | Nada de eso calla ni frena a nadie más |
| Quien iba a cubrir no llega o dice que no puede: administración de una vez, y solo el administrador la cierra. Lo mismo "Dijo que cubría y no ha llegado" al nacer | Sube un paso; administración 10 min después, o de una vez si ya iba con monitoreo. Sin otra alerta del puesto, nace en el primer paso. La sigue cerrando solo el administrador, también mientras va con monitoreo. **Isaac lo vio el 25 dic** |
| Cerrada con el puesto vacío y alguien en camino, vuelve a los 30 min o a la hora prometida, lo que sea más tarde, y cada hora nueva la aleja otra vez, sin límite | Vuelve a la hora prometida, o de una vez si avisa que no puede, si se pide la segunda hora o si lo cambian por alguien más tarde con la vez usada; siempre en el paso siguiente |
| Cerrada con la causa viva, vuelve a los 30 min en el primer paso | Vuelve a los 30 min con los minutos que ya llevaba: con los tiempos de fábrica, en el paso siguiente. **Isaac lo vio el 25 dic** |
| Un pase directo les suena a administración y monitoreo de una vez, y al supervisor 4 min después | A los tres de una vez. **Isaac lo vio el 25 dic** |
| "Justificaciones repetidas" (habla de cómo cierran las alertas) le suena al administrador, y a los 16 min también a monitoreo | Solo al administrador. **Isaac lo vio el 25 dic** |
| Quien manda gente corre la hora de quien va las veces que quiera, y nadie más se entera. Quien va no tiene cómo decirlo | Una vez por alerta, callada; quien va lo dice con "Me atraso". La segunda le suena al siguiente, que decide esperar o mandar a otro, también monitoreo si lo puso el supervisor. **Isaac lo aceptó el 25 dic** |
| Quien manda gente cambia a una persona por otra que llega más tarde las veces que quiera, sin que le suene a nadie | La primera vez en la alerta, callada; después, va la persona nueva y le suena al siguiente. Si la cambian porque la alerta ya sonó, siempre callada |
| En un sitio sin supervisor le suena a administración en el minuto 0 y a monitoreo a los 8 o 16; si hay supervisor sin dónde oír, a los dos de una vez | Monitoreo en el minuto 0 y administración 10 min después en la roja o 20 en la naranja (C8, C9). **Isaac lo vio el 25 dic** |
| Cada alerta nueva empieza por el supervisor | La del mismo guarda o puesto que ya tiene otra sonando, o que terminó hace menos de 30 min, sigue en ese paso. **Isaac lo vio el 25 dic** |
| La llegada por revisar sube a todos si alguien toca "Entendido" | No sube |
| "Voy en camino" en un puesto vacío se acepta | Se rechaza y dice qué tocar |
| Una roja sin atender deja de repetirse a las 24 horas de nacida | Se repite hasta que alguien la atienda. Al publicar volverían a sonar las rojas viejas que sigan abiertas |
| Si nadie en la empresa tiene dónde oír, el aviso se guarda para todos y sale viejo cuando se conectan | No sale nada hasta que alguien se conecte; entonces suena en su paso. El caso dice que nadie podía oírla |
| Una alerta de puesto vacío sigue sonando aunque a esa hora el puesto ya no pida guarda | Queda callada y a la vista; suena otra vez cuando el puesto lo pida. Con un turno cargado a esa hora no se calla. **Isaac lo aceptó el 25 dic** |
| Administración y monitoreo reciben un aviso cada vez que alguien va a cubrir y cada vez que queda libre | No lo reciben: se ve en el caso. El de "ya está en el puesto" a monitoreo y a quien lo mandó sigue. **Isaac lo aceptó el 25 dic** |
| Quien falló y vuelve a ofrecerse, o a quien vuelven a mandar | Si la alerta ya va con monitoreo, el supervisor puede mandar a otra persona pero no esperar otra vez a la misma: eso lo decide monitoreo, o la administración si ya le llegó. **Isaac lo aceptó el 25 dic** |
| "Dijo que cubría y no ha llegado" le suena a administración, también si quien falló es el supervisor | Empieza en el supervisor (**Isaac lo vio el 25 dic**). A quien falló no se le avisa de su propia falta: si es el único supervisor del sitio, ese paso no tiene a nadie y empieza en monitoreo |
| La llamada que confirma vale una vez (contrato N9, sin publicar) | Se puede repetir, pero cada vez sube |

No cambian: "Abrir caso", "Pasar al administrador", cerrar con falta, reabrir, cambiar el resultado, "Llegué" al cubrir, quién puede cerrar y qué se cierra solo.

**Mensajes.** Donde dice [monitoreo] el texto sale del paso en que queda la alerta: si ya va con monitoreo, dice "la administración". Lo contesta `private.alert_climb`, que ya sabe cuál es el siguiente con alguien que pueda oír.

| Quién | Cuándo | Qué lee |
|---|---|---|
| Quien toca "Entendido" | Al tocarlo | "Su teléfono ya no suena por esta alerta. A los demás les sigue sonando hasta que alguien diga a qué hora la atiende." |
| Quien se compromete | Al guardar | "Queda a su nombre hasta las 2:20. Si a esa hora no cumplió, vuelve a sonar y sube a monitoreo." |
| Quien va | Toca "Me atraso" por primera vez | "Puede cambiar su hora una sola vez. Si no llega a esa hora, se avisará para mandar a otra persona. ¿A qué hora llega y por qué?" |
| Quien va | Al guardarse | "Listo: ahora lo esperan a las 2:40." |
| Quien va | Sin señal | "Su aviso NO ha salido: no hay señal. Lo siguen esperando a las 2:20. Sale solo al volver la señal; si puede, llame a su supervisor." |
| Quien va | El aviso entró tarde | "Su aviso llegó cuando la alerta ya había sonado. Le van a decir si lo esperan o si va otra persona. Llame a su supervisor." |
| Quien va | Toca "Me atraso" y la hora ya se corrió | "La hora ya se cambió una vez. Si no llega a las 2:40, avise ahora: [monitoreo] decide si lo esperan o mandan a otra persona. También puede llamar a su supervisor." Con el botón "Avisar" |
| Quien decide | Al sonar | "[Persona A] iba a llegar a las 2:40 y ahora dice que a las 3:10. Motivo: [motivo]. Decida: esperar a [Persona A] o mandar a otra persona." |
| Quien manda gente | Vuelve a elegir a quien ya va, más tarde, y la vez ya se usó. Antes de guardar | "La hora de [Persona A] ya se cambió una vez. Si la cambia otra vez, le va a sonar a [monitoreo], que decide si la esperan o va otra persona." Con los botones "Avisar" y "Mandar a otra persona" |
| Quien manda gente | Cambia a quien va por alguien que llega más tarde, y la vez ya se usó. Antes de guardar | "[Persona B] llega más tarde que [Persona A] y la hora ya se cambió una vez. Puede mandarla, y le va a sonar a [monitoreo] para que decida si la espera." |
| Quien decide | Al sonar por ese cambio | "[Persona B] va a Garita en lugar de [Persona A] y llega a las 3:10, más tarde que lo prometido (2:40). La mandó [Persona C]. Motivo: [motivo]. Decida: esperar a [Persona B] o mandar a otra persona." |
| Quien va | Deciden esperarlo | "Lo esperan hasta las 3:10." |
| Quien va | Mandan a otro | "Ya no vaya a Garita: va otra persona. Llame a su supervisor para nuevas instrucciones." Con el botón "Llamar a mi supervisor" |
| Quien va, y su sitio no tiene supervisor | Mandan a otro | "Ya no vaya a Garita: va otra persona. Llame a la administración para nuevas instrucciones." |
| Administrador que iba a cubrir | Mandan a otro | "Ya no vaya a Garita: va otra persona. Lo cambió [Persona C]." |
| Quien abre un caso que pasó el sistema a administración | Nadie la atendió, también si después falla quien iba o si nació antes de administración siguiendo a otra | "Pasó sola a administración: nadie la atendió a tiempo." |
| Quien abre un caso que pasó el sistema a administración | Nació ahí por seguir a otra | "Viene de otra alerta del mismo problema, que ya tenía la administración." |
| Quien abre un caso que pasó el sistema a administración | El puesto ya está cubierto, haya subido por lo que haya subido | "Puesto cubierto: falta decidir si fue falta." Si no era de un puesto: "Lo urgente ya terminó: falta decidir si fue falta." |
| Quien abre un caso que pasó el sistema a administración | Falló quien iba | "[Persona A] iba a llegar a Garita a las 2:40 y no llegó." Sin el "mande a otra persona" del aviso, que deja de ser verdad cuando alguien va |
| Quien mira la lista o el encabezado del caso | Lo pasó el sistema | "Con el administrador", en lugar de "Nadie la atendió" y "Escalado solo (sin atender)" |
| Un paso más abajo | Quiere esperar a la misma persona | "La hora ya se cambió una vez. Ahora decide [monitoreo] si la esperan. Usted puede mandar a otra persona." |
| Quien dice "voy" en un puesto vacío | Al tocarlo | "Este puesto está sin guarda. Toque 'Voy a cubrir' o mande a alguien." |
| Quien recibe la subida | Al sonar | "[Persona A] dijo que llegaba a las 2:20 y no llegó. Le toca a monitoreo: mande a alguien o llame." |
| Quien la cierra con la causa viva | Antes de cerrar | "El puesto sigue sin guarda. Si la cierra, vuelve a sonar a los 30 minutos y le toca a monitoreo." Sale solo si nadie va en camino (los minutos y a quién salen del sitio y del paso) |
| Quien la cierra con el puesto vacío y alguien en camino | Antes de cerrar | "Garita sigue sin guarda y [Persona A] llega a las 2:40. Si la cierra, se le sigue esperando: si a esa hora no llegó, le suena a [monitoreo]." |
| Quien recibe la que vuelve | Fila 1: no va nadie | "Garita sigue sin guarda y nadie va en camino. [Persona C] cerró esta alerta a las 2:05. Mande a alguien." Si quien iba pidió la segunda hora y nadie decidió: "Garita sigue sin guarda. [Persona A] pidió llegar a las 3:10 y nadie ha decidido. [Persona C] cerró esta alerta a las 2:05. Decida: esperar a [Persona A] o mandar a otra persona." |
| Quien recibe la que vuelve | Fila 4: no llegó | "[Persona A] iba a llegar a Garita a las 2:40 y no llegó. [Persona C] había cerrado esta alerta a las 2:05. Mande a alguien o llame." |
| Quien recibe la que vuelve | Fila 5: no puede | "[Persona A] avisó que no puede llegar a Garita. Motivo: [motivo]. [Persona C] había cerrado esta alerta a las 2:05. Mande a alguien." Si dejó de poder ir: "[Persona A] ya no puede ir a Garita: [motivo]." y lo mismo |
| Quien recibe la que vuelve | Filas 7 y 9: segunda hora o cambio | El mismo de "Quien decide", más "[Persona C] había cerrado esta alerta a las 2:05." |
| Quien manda a alguien con la alerta cerrada | Filas 2 y 8, al guardar | "Se espera a [Persona B] en Garita hasta las 2:50. Si a esa hora no llegó, la alerta vuelve y le suena a [monitoreo]." |
| Quien va | Filas 6 y 7 | Los mismos de "Me atraso" de arriba: a quien va no le cambia nada que esté cerrada |
| Supervisor o monitoreo | Quiere cerrar una en que falló quien iba | "Quien iba a cubrir no llegó, así que esta alerta la cierra el administrador. Usted puede mandar a otra persona." Si el puesto ya está cubierto, sin la última frase |
| Quien recibe la subida | Llegó y a los 15 minutos sigue sin resolver | Título "Sigue sin resolver: [alerta]". "[Persona A] llegó al sitio y a las 2:35 la alerta sigue sin resolver. Mande a alguien o llame." |
| Quien recibe la subida | Falló uno y va otro | "[Persona A] iba a llegar a Garita a las 2:20 y no llegó. Sigue en camino [Persona B]. Si al puesto le falta otro guarda, mande a alguien más." |
| Quien recibe la alerta | La confirmaron otra vez por llamada | "Otra vez confirmada por llamada: [alerta]. [Persona A] volvió a confirmar por llamada, hasta las 3:10." |
| Quien recibe la alerta | Corte a mano sin respuesta | "⚠ Cortado a mano, el guarda no responde: [alerta]. Revísela y ciérrela con resultado." |
| Quien iba | Alguien que cubría ya estaba ahí | "Ya no vaya a Garita: ya llegó [Persona B]. Usted queda libre." |
| Quien iba | El titular recibió el puesto | "Ya no vaya a Garita: [Persona B] recibió el puesto a las 2:12. Usted queda libre." |
| Quien iba o cubría | Le quitaron el sitio, lo apagaron, o el turno terminó | "Ya no vaya a Garita: usted ya no tiene asignado el sitio [sitio]." / "…: el sitio [sitio] fue desactivado." / "…: el turno que iba a cubrir terminó o fue cancelado." Y a quién llamar |
| Quien ve el caso | Nadie puede oír | "Nadie tiene dónde recibir esta alerta (ni teléfono con la app ni la página abierta). Suena en cuanto alguien se conecte." |
| Quien ve el caso | Quien iba no llegó y a esa hora el puesto no pide guarda | "[…] no llegó. A esta hora el puesto ya no pide guarda: no hace falta mandar a nadie más. Queda para revisarla y cerrarla." |
| Quien manda gente | Ya no hay nada que cubrir | "Ahí no hay ninguna alerta de puesto sin guarda: no hay nada que cubrir." |
| Administrador | Pone una hora | "Queda a su nombre hasta las 3:10. Si a esa hora no cumplió, vuelve a sonar." Si pone más de una hora: "La alerta ya está con la administración: lo más que puede esperar es una hora." |
| Quien abre un caso que solo cierra el administrador | Al abrirlo, no solo al intentar cerrarlo | Si falló quien iba, lo mismo de arriba. Si no: "Este caso solo lo cierra el administrador." |
| Administrador | En la ficha del sitio | "Roja: suena al supervisor de inmediato, a monitoreo a los 8 min y a usted a los 18." |
| Administrador | Pone 4 o 61 | "El supervisor debe tener entre 5 y 60 minutos antes de que suba." En el paso de monitoreo: "Monitoreo debe tener entre 5 y 60 minutos antes de que suba." (los números salen de la fila) |

## Reabrir un caso: la regla y la tabla

**La regla: una alerta reabierta queda igual que si nunca se hubiera cerrado, pero con administración.** Si lo que la termina ya ocurrió, antes o después de cerrarla, no suena y queda por decidir. Si no ha ocurrido y alguien va a cubrir ese puesto a tiempo, dice quién y espera callada hasta su hora. Si no, les suena a los tres (supervisor, monitoreo y administración): una roja cada 5 minutos y una naranja cada hora, contando desde la última vez que sonó. La cierra solo administración, como hoy.

**Las filas salen de las funciones que cierran una alerta abierta, una por cada una.** Lo que decide un inicio de turno o una entrega está en una sola función, y la leen la abierta y la reabierta. En la llegada de quien cubre, `private.cover_ends` decide a qué alertas se enlaza el envío y cuáles resuelve la reabierta; `private.cover_fills_post` y `private.cover_release`, que no cambian de regla, cierran las del puesto y las enlazadas a ese envío. Que den lo mismo lo comprueba C124.

| Lo que pasó desde que nació la alerta | Quién lo dice al reabrir | Quién cierra la abierta | Qué lee administración en la reabierta |
|---|---|---|---|
| Quien iba a cubrir marcó "Llegué" | `private.cover_ends` | `private.cover_arrived_apply` y `private.cover_fills_post` | "[Persona A] llegó a cubrir. Falta decidir si fue falta." |
| Un guarda relevó al supervisor o al administrador que cubría o venía | `private.cover_ends` | `private.cover_release` | "[Persona B] relevó a [Persona A]. Falta decidir si fue falta." |
| Alguien recibió el puesto, o lo entregó quien lo tenía sin entregar | `private.handover_ends` | `private.shift_end_close` | "[Persona A] recibió el puesto. Falta decidir si fue falta." (o "entregó el puesto") |
| El guarda que faltaba inició turno | `private.start_ends` | `private.late_start_close` | "[Persona A] inició turno. Falta decidir si fue falta." |
| El guarda salió y volvió sin recibir otra vez | `private.post_empty_check` | `private.post_guard_back` | Lo de siempre: volvió y falta decidir |
| Faltaba un guarda y ya están todos | La cuenta de `private.post_short_tick`, que no cambia | La misma | "[Persona A] completó el puesto. Falta decidir si fue falta." |

- **Un sitio puede no tener puestos.** Ahí la alerta y el turno se buscan por el sitio (`private.shift_at_post`), igual al ver quién va, quién llegó y quién no cumplió.
- **Si la alerta dice que el puesto está vacío, sigue vacío y ninguna otra alerta abierta lo dice, suena**, aunque alguien haya llegado antes: quien llegó se fue. Si otra ya lo dice, suena esa sola, como cuando nunca se cerró.
- **Turno cancelado o terminado y puesto apagado:** igual que abierta.
- **"El relevo no llegó"** no se apaga cuando alguien recibe, ni abierta ni reabierta: hoy es así y no cambia en este PR.
- **"Queda por decidir"** es lo de siempre: a administración le llega "Puesto cubierto, falta por decidir" y ella dice si hubo falta. Una reabierta nunca se cierra sola.
- **El pánico** no cambia: reabierto no le suena a nadie, medido hoy y con el cambio.

**Se comprueba comparando, no con una lista escrita a mano.** La prueba C124 hace cada situación dos veces, con la alerta cerrada y reabierta y sin cerrarla nunca, y compara qué dice y a quién le suena. Son 15 tipos de alerta, en un puesto con guarda, en uno solo, en uno que espera a su guarda y en un sitio sin puestos, contra 23 cosas que pueden pasar, antes de cerrarla, después o a medias. Corrida entera sobre lo ya publicado, con el PR 269: 1.254 situaciones, 801 que la app deja hacer, y solo salen distintas las de esta tabla. Cualquier diferencia que no esté en esta tabla la pone en rojo, y una de esta tabla que deje de verse, también:

| Sale distinta a propósito | Sin cerrar | Reabierta | Por qué |
|---|---|---|---|
| Alguien le había dicho "voy en camino" sin ir a cubrir | Espera hasta su hora | Suena a los tres | Esa persona contestó a la alerta que se cerró |
| "Falta un guarda en el puesto", y se fue también el que estaba | Se cierra: ya suena la del puesto vacío | Suenan las dos | Más vale de más: el puesto está vacío. Ese tipo desaparece con el PR 224 |
| "No ha iniciado su turno": se cierra, quien iba a cubrir no llega, y el guarda inicia turno sin recibir el puesto | Se había convertido en la del puesto vacío, y suena | No suena y queda por decidir | Con ella cerrada, la del puesto vacío nació aparte: suena esa |
| "Relevo sin decisión" con el guarda anterior todavía ahí; quien llegó a cubrir se fue | Sigue diciendo que el puesto está vacío, como hoy | No suena y queda por decidir | El puesto no está vacío |

En ninguna de las cuatro queda un puesto vacío sin que suene una alerta.

## Tocar una alerta no choca con quien guarda algo en ella

Es una falla de la base publicada, y viaja aquí porque este PR rehace 15 de las 25 funciones donde está. No cambia ninguna regla: ni quién puede, ni a quién le suena, ni cuándo se da el número. Contrato de alertas v2, §8, y orden único de candados (`docs/disenos/candado-del-puesto.md`).

**La causa.** Cada nota, evento, lectura, ronda, falta o justificación apunta a su alerta. Mientras se guarda, la base protege la **llave** de esa alerta y deja cambiar todo lo demás. El modo suave (`for no key update`) convive con esas notas; el fuerte (`for update`: "puede que le cambie la llave o la borre") las espera. La alerta se tomaba en el modo fuerte sin que nadie le cambie la llave, por dos puertas: 25 funciones con `for update`, y el índice `alerts_case_no_uidx`, que al cubrir también las alertas sin número volvía el número parte de la llave. Con eso, un reloj que guarda una nota y vuelve a la alerta, y una persona que toca otra puerta en medio, se esperan uno al otro y la base corta a uno.

**Medido con dos conexiones:** un reloj anota algo en una alerta, espera 1,2 segundos y la vuelve a tocar; en medio, una persona o un teléfono usa otra puerta.

| En medio | Hoy | Con el cambio |
|---|---|---|
| "Abrir caso" y "Recibir" el puesto | "deadlock detected" | terminan las dos, sin espera |
| "Llegué" y el latido de quien va | "deadlock detected" en una de las dos alertas del puesto; en la otra esperan 1,2 segundos | terminan las dos, sin espera |
| "Subir" y "Cerrar" el caso | esperan 1,2 segundos | sin espera |
| "Abrir caso" con una nota que tarda 3 segundos | a los 2 segundos lee que el sistema está ocupado | el número sale en el momento |

**Cómo queda.** La alerta se toma siempre en el modo suave, y el índice cubre solo las que tienen número: cuida lo mismo, porque las que no tienen nunca chocaron entre sí. Con uno solo de los dos no alcanza. Dos acciones que toman la misma alerta se siguen esperando igual que hoy. Se descartó tomar siempre el modo fuerte (cada nota esperaría a quien atiende), volver a intentar cuando choca (tapa el síntoma) y cambiar solo la función que choca al recibir (arregla un caso).

**Si entra una nota justo cuando una función toma la alerta.** Sin espera, una nota a medio guardar vale como una que llegó un instante después. Eso solo importa en las funciones que, después de tomar la alerta, leen algo que cuelga de ella:

| Función | Qué lee | Qué pasa con una nota en ese instante |
|---|---|---|
| `private.alert_climb`, `private.alert_hold` | Quién tocó "Entendido" y parecidos desde que la alerta entró en el paso | Un "Entendido" a medio guardar vale en la vuelta siguiente: a esa persona le suena una vez de más. Nunca deja de sonarle a nadie |
| `public.fault_reply`, `public.case_consequence_answer` | Cuántas veces ha escrito el guarda sobre su falta (tope de 3) | Las dos que escriben esas respuestas toman la alerta: se esperan entre sí y no se pasa del tope |
| `public.case_consequence_set` | La falta del caso | La escriben ella, `public.case_consequence_answer` y el cambio de resultado; las tres toman la alerta |
| `private.alert_cause_end`, `private.alert_return_settle`, `public.case_close`, `public.phone_grant_decide` | Si el teléfono registró que lo cortaron a mano | El renglón y su dato se escriben con la alerta tomada: se esperan igual que hoy |
| `private.shift_end_close`, `private.cover_fills_post`, `private.post_empty_check` | Qué avisos quedaron juntados en el caso (`alert_merged`): si falta otro guarda y si a este le cerraron el turno | Aquí "un instante después" sí importa: el caso ya estaría cerrado y el aviso juntado se perdería. Por eso quien junta toma el caso (párrafo siguiente) |
| `private.patrol_missed_alert` | Qué rondas están en el caso | Solo las une ella misma, con la alerta tomada |
| `public.alert_arrive`, `public.alert_respond` | Si el guarda ya escribió en el caso, para saber si le avisa a él también | Si escribe su primer mensaje en ese mismo instante, no le llega ese aviso. Lo ve igual al abrir el caso. No aplica a un pánico, un incidente ni una foto |
| `private.panic_finish`, `private.entry_scan_add`, `private.outside_to_case`, `public.alert_contact_guard`, `public.alert_reply`, `public.case_change`, `public.case_escalate`, `public.case_reopen` | Nada de lo que cuelga de la alerta | Nada |

**Juntar un aviso a un caso, siempre con el caso tomado.** Es una falla de hoy que la espera de antes tapaba a medias. Garita está sin guarda y tiene su roja; el titular no llegó y el reloj junta su tardanza a ese caso; en ese instante otro guarda recibe el puesto y el caso se cierra: la tardanza desaparece, sin alerta y sin falta por decidir.

| Orden | Hoy | Con el cambio |
|---|---|---|
| Primero la tardanza, después recibe | Caso abierto, falta por decidir | Igual |
| Primero recibe, después la tardanza | Caso cerrado y alerta propia del titular | Igual |
| La tardanza a medias y otro recibe | Espera; caso abierto, falta por decidir | Igual |
| Está recibiendo y entra la tardanza | **La tardanza desaparece** | Caso cerrado y alerta propia del titular |

- `private.alert_one_case` toma el caso en la misma búsqueda (`limit 1 for no key update`). Si se cerró mientras esperaba, no lo encuentra y el aviso nace solo.
- `private.duty_end` toma el caso del puesto antes de juntarle nada y lo vuelve a leer: si alguien lo cerró entretanto, abre otra.
- `private.shift_end_close` es la tercera que escribe en `alert_merged`, sobre casos que ya tiene tomados. No hay más.
- **Contra quien cierra el caso a mano** (`public.case_close`, que también lo toma) vale lo mismo: o lo juntado entra antes y quien cierra lo ve en el historial, o el caso ya se cerró y el aviso nace solo.
- **La espera que queda es correcta y es la de hoy:** quien recibe, cierra o sube espera al reloj que en ese instante le está juntando un aviso a ese mismo caso.
- **Una segunda alerta en la misma acción.** `private.alert_one_case` corre al nacer una y toma otra, y por eso queda anotada como `segunda` en la lista del guion de candados. No se cruza: la que nace todavía no la ve nadie, así que nadie puede tenerla y esperar por la otra. `public.case_reopen` también: toma el sitio, la alerta y después puede tocar otra de ese puesto, porque pregunta si sigue vacío. La prueba por parejas la cruza con cada una de las demás acciones y ninguna se traba (`supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh`).

**La vigilan dos pruebas** en `supabase/tests/una_regla_un_dueno.sql`: nadie toma una alerta con `for update`, sin excepciones (C309); y si una columna es parte de un índice único completo, la tabla tiene otras que apuntan a ella y alguna función cambia esa columna, sale roja y la nombra (C305), con dos anotadas y su motivo: `alerts.source_id` en `public.report_rejected_op` y `patrol_points.code` en `public.patrol_regenerate_code`.

**Fuera de este PR:** `public.panic_events` también se toma con `for update` en 7 funciones. No se ha medido si chocan. El pánico va en su propio PR, midiendo primero.

## Publicar con gente adentro

Cuatro migraciones seguidas en el mismo PR (`docs/contrato-y-revision.md` §10). Cada una entra entera o no entra.

| Migración | Qué hace | Con qué regla suena después |
|---|---|---|
| 1. `20261226070700_alertas_lo_que_se_agrega.sql` | Solo agrega: columnas vacías o con su valor de fábrica, valores permitidos de más, y el índice del número. No cambia ninguna función | La de hoy, entera |
| 2. `20261226070900_una_alerta_no_se_calla_gratis.sql` | Pasa a decidir con la escalera: filas, funciones, un solo reloj, y las alertas abiertas puestas en su paso sin volver a avisar. No borra nada que use el texto viejo | La escalera, entera |
| 3. `20261226071300_alertas_lo_viejo_se_borra.sql` | Borra lo viejo, y desde ella nadie llama a lo que solo servía para el cambio | La escalera |
| 4. `20261226071700_alertas_fin_de_la_publicacion.sql` | Espera y borra dos funciones: las que solo servían para el cambio | La escalera |

**Por qué cuatro y no las dos del §10.** La segunda del §10 exige y borra a la vez, y eso sirve cuando lo borrado no lo llama nadie más. Aquí no: una función que se quedó esperando mientras la segunda se publicaba sigue con su texto viejo, pero cada función que llama después ya es la nueva. Si esa misma migración borra las que el texto viejo llama, la acción falla a la mitad. Medido con una sola migración: un guarda toca "No puedo tomar la foto", le dice que quedó, y no le suena a nadie. Con el borrado aparte, detrás de otra espera, cuando se borra ya no queda nadie que lo llame.

La cuarta sale de la misma regla. Las dos funciones que corrigen lo que quedó a medias las llama la segunda; si la tercera las borrara, una acción que se quedó esperando a la tercera las llamaría al seguir y fallaría. Medido: "No puedo llegar" falla a la mitad, y la alerta sigue esperando a quien ya no va. **La regla, para cualquier publicación:** nada se borra en la misma migración que hace que deje de usarse. La comprueba C112 en cada migración, con lo que dice la base.

**Lo que se conserva hasta la tercera:**

- Las 18 funciones que se borran, con sus mismos datos de entrada. Las que decidían ya no deciden: le pasan la pregunta a la dueña (`private.alert_auto_escalate` a `private.alert_climb`, `private.cover_alert_sync` a `private.alert_commit`) o contestan que no hay nada que hacer. Los relojes viejos dejan de estar programados en la segunda.
- La forma vieja de dos que cambian de datos de entrada: `private.cover_link` (la llama `private.shift_cover_do`) y `private.alert_cause_ended` (la llama `private.presence_check`). También la columna `once` de `private.alert_kinds`.
- `private.alert_alarm_plan` y `private.alert_ladder_tick` sí cambian de forma en la segunda: hoy solo las usa el reloj de prueba, que no le avisa a nadie, y la espera del principio ya lo dejó terminar. `public.alert_respond` recibe lo mismo que hoy; cambia lo que contesta, y la llama el teléfono, no otra función.

**Una alerta que un texto viejo dejó a medias.** El texto viejo pinta la alerta de amarillo, guarda la promesa en las columnas de antes y pasa a administración sin mover el paso. La escalera lee otras columnas: esa alerta quedaría callada, o esperando a quien ya no va. No se reconoce por quién la escribió ni por qué cambió: se mira cómo quedó.

- **`private.alert_settled(alerta)`** contesta una sola pregunta: ¿una alerta abierta está como la escalera la puede dejar? Está si tiene su color; si quien se comprometió dice cómo y hasta cuándo; si la promesa de cubrir es la misma en las columnas de ahora, en las de la app anterior y en el envío; y si está en el último paso cuando la tiene administración, y solo entonces (menos los tipos de un solo paso).
- **`private.alert_old_settle()`** corrige las que no lo están. Quién va lo dice el envío guardado en `public.shift_events`, nunca las columnas: sin un envío que siga en pie, no hay promesa. Si pasó a administración, el paso cuenta desde que pasó.
- **Quién lo llama:** la segunda migración al terminar; la tarea de la escalera al empezar cada vuelta, antes de decidir a quién le suena; y la tercera, después de su espera, por última vez. Lo peor es un minuto de atraso.
- **Lo que no puede esperar ese minuto.** En una misma acción, un texto viejo escribe la alerta y enseguida le pide algo a una función nueva; y en ese minuto alguien toca un botón nuevo sobre esa alerta. Por eso las tres que deciden leyendo la alerta la corrigen antes de leerla: `private.alert_ring` (hacer sonar), `private.alert_commit` (la promesa) y `private.cover_fills_post` (llegó quien cubría). Es una línea en cada una, y la tercera migración las deja sin ella. Medido sin esa línea: "No puedo llegar" sonaba 5 minutos tarde o no sonaba, y "Llegó quien cubre" pedía decidir una falta de más.
- **Lo que no hace:** no abre, no cierra, no hace sonar, no acepta ni rechaza una hora, y no toca un pánico ni una alerta cerrada. `private.alert_commit` y `private.alert_climb` siguen siendo las dueñas.
- **Si algo falla:** cada alerta se corrige por separado, y una que falle no detiene a las demás ni al reloj. Si después de corregirla sigue mal, queda anotado en los fallos de la app una sola vez. El reloj se salta la que otra persona tenga tomada y la corrige en la vuelta siguiente; las migraciones esperan por ella.
- **Cuánto vive:** desde la tercera nadie lo llama, y la cuarta lo borra. C32 corre con las cuatro puestas y no lo tiene en su lista: si quedara, sale roja.

**Cuáles son esas acciones lo dice la base, no una lista escrita a mano.** La prueba busca en la base toda función que cambia el color, el paso, la promesa o si está con administración, y no solo cierra. Hace cada acción sola, a mitad de la segunda migración, y un disparador de la prueba anota qué función escribió de verdad. Una función que ninguna acción haga escribir sale en rojo, salvo las cinco que solo escriben en pánicos, cada una con su razón. Lo que queda se compara dos veces con lo hecho en calma: al minuto, y 71 minutos después, con todos los relojes corriendo minuto a minuto. Mirar solo el momento no ve una alerta que se quedó callada.

**La mezcla: que no suene dos veces ni a gente de las dos reglas.** Una función vieja que llama a las nuevas podría avisar con su lista y además hacer sonar el paso. Lo evita, hasta la tercera, la función a la que le preguntan o le piden el aviso:

- **La lista vieja de a quién le suena** (`private.alert_recipients`, que usan las rondas, los incidentes, las fotos y los avisos del relevo) contesta solo el supervisor del sitio, que es el primer paso, y deja fuera a quien esa misma acción ya le avisó. Monitoreo y administración no salen de ahí: les suena cuando la alerta llega a su paso.
- **La foto que no se pudo tomar.** El texto viejo cambia el hecho, y eso ya hace sonar el paso, y después le avisa a quien la pidió. `private.push_enqueue` no guarda ese segundo aviso si a esa persona ya le sonó esa alerta en esa misma acción. Solo mira los avisos de foto; todo lo demás, el pánico incluido, pasa igual.
- **Mandar a cubrir.** El texto viejo les cuenta a administración y monitoreo quién va. `private.cover_notify` ya no se lo manda a ellos, y a quien va le dice lo de ahora: a dónde y hasta qué hora lo esperan.

**Las tablas y el pánico.** La espera del principio de la segunda, la tercera y la cuarta no ocupa ninguna tabla. Después cada una toma lo suyo en un solo intento, con las alertas siempre al final: si se tomaran primero, quien tenga ocupada otra dejaría cerradas las alertas, y con ellas el pánico. Espera 0,8 segundos como mucho, suelta, y vuelve a intentar a los 3 segundos, hasta 10 veces. Es menos del segundo que la base tarda en ver un choque: si alguien tiene una y pide otra, cede la publicación y no la persona. Si no lo logra, no cambia nada y se vuelve a publicar.

| Migración | Qué toma, en ese orden | El pánico que más esperó, con cada tabla ocupada varios segundos |
|---|---|---|
| 1 | `public.shift_events`, `public.shift_cover_eta`, `public.alert_rules`, `private.alert_kinds`; después `public.alerts`. Al principio, porque aquí todo es agregar | 0,9 segundos |
| 2 | Las de los tipos (`public.alert_rules`, `private.alert_kinds`, que se siguen leyendo; `public.alert_alarm_steps`, `public.site_alert_timing`, que ni el pánico ni nada de lo que hoy suena lee), y todas las funciones, sin tomar las alertas. Al final, `public.alerts`, en el modo que deja leer y no escribir. Nadie cambia una alerta entre que se pone en su paso y que eso vale; quien esperaba escribe después, y lo corrige la tarea de la escalera | 0,8 segundos |
| 3 | `private.alert_kinds` y `public.alerts`. Con ellas tomadas corrige por última vez, y borra | 0,7 segundos |
| 4 | Ninguna | Lo mismo que en calma |

**El número pendiente y el índice.** El número de un caso se da al final de cada acción, y un índice no se puede crear en la misma migración que ya cambió alertas ("pending trigger events"). Por eso el índice va en la primera, que no cambia ninguna alerta, y las abiertas se tocan en la segunda, que no cambia ninguna columna ni índice de esa tabla. El índice se quita y se crea con la tabla tomada: nunca falta esa regla.

**Las acciones que cambian a propósito y sus dos resultados buenos.** Lo que empezó antes puede terminar entero como antes. La prueba compara alerta por alerta: todos sus datos, sus mensajes, y a quién le llegó y a quién le sonó cada aviso. Vale una columna o la otra, nunca parte de cada una.

| Acción | Entera como antes | Entera como después |
|---|---|---|
| El guarda no pudo tomar la foto | A los supervisores les llega el aviso sencillo "[Persona] no pudo tomar la foto" | Les suena como alarma "El guarda no pudo tomar la foto: [punto]" |
| "Voy en camino" en una alerta que no es de puesto vacío | En el caso: "Si no marca 'Llegué al sitio' a esa hora, la alerta vuelve a rojo y sube al administrador". El motivo no queda en la promesa | "Si a esa hora no se cumplió, vuelve a sonar y sube a monitoreo". El motivo queda |
| "No puedo llegar" de quien iba a cubrir | Suena a supervisores, monitoreo y administración, y queda en administración con número | Sube un paso: suena a supervisores y monitoreo, y a administración 10 minutos después si nadie lo resuelve |
| Monitoreo manda a alguien a cubrir | A quien va y a administración les llega "[Persona] va a cubrir" | Solo a quien va: "Usted va a cubrir [sitio]", con la hora en que lo esperan |
| Teléfono cortado a mano, con la alerta ya cerrada por el supervisor | Suena a administración y monitoreo | Suena a los tres de una vez |
| Cambiar a quien va | A quien ya no va le llega "Ya no vaya a [sitio]". A quien va, a administración y a monitoreo, "[Persona] va a cubrir" | A quien ya no va, "Ya no vaya a [puesto]". Solo a quien va, "Usted va a cubrir [sitio]" |
| Quien va cambia su hora | La alerta espera hasta la hora nueva, sin el motivo en el caso ni la vez gastada | Lo mismo, con el motivo en el caso y la vez gastada |
| "Entendido" en una que no es de puesto vacío | La calla para todos hasta 15 minutos | Calla solo el teléfono de quien lo tocó |
| "Llegué al sitio" tocado en la alerta del pánico de un sitio | La llegada queda en la alerta y no en el pánico: a su hora vuelve a sonar | La llegada queda en el pánico: a su hora no vuelve a sonar |
| Se cumple la hora y quien cubría no llegó | A administración y monitoreo les llega además el aviso "No ha llegado a cubrir" | Suena por su paso, y lo que pasó queda en el caso |
| Alguien que no iba recibe el puesto | A quien iba, a administración y a monitoreo les llega "[Persona] ya está en [sitio]" | A quien iba le llega "Ya no vaya a [puesto]". Los demás lo ven en el caso |
| El guarda sigue sin señales y la alerta pasa de naranja a roja | A los supervisores les llega un aviso sencillo | Les suena |
| Los relojes que suben, vencen y repiten | Una vuelta más con los textos y los tiempos de hoy | Ya no corren: lo hace la escalera |

Las demás acciones, el resto del pánico, el registro rechazado y el teléfono sin preparar entre ellas, tienen un solo resultado para la persona: el mismo antes y después. Quien terminó como antes no se queda ahí: al entrar la segunda, sus alertas abiertas pasan a su paso como todas las demás.

**Si una no entra, así se queda hasta volver a publicar, y funciona completo.** Sin la segunda, todo es como hoy (C105). Sin la tercera, todo es como quedará, con la corrección al empezar cada vuelta del reloj; sin la cuarta, sobran dos funciones que nadie llama (C106).

**Al publicar:** las rojas abiertas sin atender vuelven a repetirse aunque tengan más de 24 horas. Una acción que empezó con el texto viejo y otra con el nuevo, sobre la misma alerta, se esperan igual que hoy.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Un tipo inventado, con sus dos filas y sin pasos: suena al supervisor, sube a los 8 y a los 18, se calla con nombre y hora, vuelve a sonar si no cumple, y ninguna función de la base cambió | `supabase/tests/escalera_de_alertas.sql` |
| C2 | Ese tipo inventado sale en la lista y en el expediente con su nombre y su color | `test/escalera_de_alertas_test.dart` |
| C3 | El tipo inventado con pasos propios usa los suyos y no los de su color | `supabase/tests/escalera_de_alertas.sql` |
| C4 | Cada tipo que existe hoy tiene su fila, y sus pasos dan los minutos de la tabla de este diseño | `supabase/tests/escalera_de_alertas.sql` |
| C5 | Roja que nadie toma: supervisor a los 0, monitoreo a los 8, administración a los 18 | `supabase/tests/escalera_de_alertas.sql` |
| C6 | Naranja que nadie toma: 0, 16 y 36 | `supabase/tests/escalera_de_alertas.sql` |
| C7 | Una amarilla no suena ni sube | `supabase/tests/escalera_de_alertas.sql` |
| C8 | Sin supervisor asignado: suena a monitoreo desde el minuto 0 | `supabase/tests/escalera_de_alertas.sql` |
| C9 | Supervisor asignado sin teléfono ni página abierta: suena a monitoreo desde el minuto 0. Si monitoreo tampoco oye, a administración | `supabase/tests/escalera_de_alertas.sql` |
| C10 | Nadie puede oír: sigue abierta, el caso lo dice una vez y suena cuando alguien se conecta | `supabase/tests/escalera_de_alertas.sql` |
| C11 | El reloj pasó tarde: el atraso de un paso no se suma al siguiente | `supabase/tests/escalera_de_alertas.sql` |
| C12 | Roja con 13 horas abierta: sigue subiendo | `supabase/tests/escalera_de_alertas.sql` |
| C13 | "Entendido", "Lo llamo", "Envío apoyo", el "voy" de monitoreo y un texto: callan solo ese teléfono y la alerta sube a su hora | `supabase/tests/escalera_de_alertas.sql` |
| C14 | "Voy en camino" con hora: no suena ni sube para nadie hasta esa hora | `supabase/tests/escalera_de_alertas.sql` |
| C15 | Llegó la hora y no cumplió, con la alerta en el supervisor: suena a supervisor y monitoreo, y a administración 10 minutos después | `supabase/tests/escalera_de_alertas.sql` |
| C16 | No cumplió y la alerta ya iba con monitoreo: suena a administración de una vez | `supabase/tests/escalera_de_alertas.sql` |
| C17 | "No puedo llegar": lo mismo que no cumplir, con el motivo | `supabase/tests/escalera_quien_va.sql` |
| C18 | Corre la hora por primera vez, con motivo: no suena a nadie, sigue en su paso y calla hasta la hora nueva, también si pasa de 45 minutos desde que lo mandaron. Sin motivo se rechaza. Adelantarla no gasta la vez | `supabase/tests/escalera_de_alertas.sql` |
| C19 | Cambian a quien va mientras la alerta no está sonando: queda la nueva y al primero le llega "Ya no vaya". La nueva llega antes: calla y la vez sigue sin gastar. Llega después y es la primera vez: calla hasta su hora y gasta la vez | `supabase/tests/escalera_quien_va.sql` |
| C20 | A quien iba lo desactivan, le quitan el sitio o le cancelan el turno: al minuto vuelve a sonar y sube, y a él le llega el porqué | `supabase/tests/escalera_quien_va.sql` |
| C21 | Llegó y a los 15 minutos sigue sin resolver: vuelve a sonar y sube. Que llegue otra persona no da 15 más | `supabase/tests/escalera_de_alertas.sql` |
| C22 | "Voy en camino" en un puesto vacío: se rechaza y dice qué tocar | `supabase/tests/escalera_de_alertas.sql` |
| C23 | Alguien atendía "El relevo no llegó" y el puesto queda vacío: suena de una vez; ese "voy" ya no la calla | `supabase/tests/escalera_de_alertas.sql` |
| C24 | Alguien va a cubrir a tiempo y otro reloj repite que el puesto sigue vacío: no suena ni abre otra alerta | `supabase/tests/escalera_puesto_vacio.sql` |
| C25 | Una naranja pasa a roja: sigue en su paso, con los minutos de la roja contados desde que entró en él. Si alguien la lleva, no suena | `supabase/tests/escalera_de_alertas.sql` |
| C26 | Llamada que confirma en "Sin señales": hasta 60 minutos y con comentario; sin comentario, con más, o en otro tipo donde no aplica, se rechaza | `supabase/tests/escalera_de_alertas.sql` |
| C27 | El teléfono vuelve antes de llegar a administración: se cierra sola, y si se espera la respuesta del guarda, sigue abierta hasta tenerla. Si se calla otra vez antes de 30 minutos, sigue en su paso; después, empieza en el primero | `supabase/tests/escalera_causa.sql` |
| C28 | El administrador cambia los minutos de un sitio: valen ahí y no en otro sitio de la empresa. Un tipo agregado después también los usa | `supabase/tests/escalera_de_alertas.sql` |
| C29 | Menos de 5 o más de 60, el supervisor, otra empresa, los del pánico, o escribir directo en la tabla: rechazado. Lo aceptado queda en la bitácora | `supabase/tests/escalera_de_alertas.sql` |
| C30 | La pantalla del sitio dice a los cuántos minutos le suena a cada uno y guarda el cambio | `test/escalera_de_alertas_test.dart` |
| C31 | El pánico, el SOS sin sitio y el SOS en ruta suenan igual que antes de este PR, salvo C113 | `supabase/tests/escalera_de_alertas.sql` |
| C32 | Aparece una función que manda un aviso y no es la dueña ni está en la lista cerrada, que escribe el compromiso o `escalated`, o que lee el espejo: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C33 | Dos personas se comprometen en el mismo instante, o una justo cuando el reloj la sube: queda una sola persona y un solo paso, sin trabarse | `supabase/tests/dos_conexiones/compromiso_a_la_vez.sh` |
| C34 | Al publicar: las que alguien llevaba siguen con su persona y su hora; las pintadas de amarillo recuperan su color; las demás quedan en el paso que les toca | `supabase/tests/escalera_de_alertas.sql` |
| C35 | Una empresa con otro tiempo antes de publicar: sus sitios lo conservan | `supabase/tests/escalera_de_alertas.sql` |
| C36 | La app anterior dice "voy" sin hora: recibe los minutos del paso en que va | `supabase/tests/escalera_de_alertas.sql` |
| C37 | Los tableros cuentan como sin atender lo mismo que sigue sonando | `supabase/tests/escalera_de_alertas.sql` |
| C39 | "Guarda no responde", creada por la prueba: suena a los 0, 2 y 5; el administrador puede alargarla y no acortarla | `supabase/tests/escalera_de_alertas.sql` |
| C40 | Dos puestos, uno vacío y otro con guarda: "Puesto sin guarda". Se va el segundo: las dos pasan a "Sitio sin ningún guarda", siguen en su paso y con sus minutos, y suenan 0/8/18. Llega alguien a uno: esa termina y la otra vuelve a "Puesto sin guarda" | `supabase/tests/escalera_puesto_vacio.sql` |
| C41 | Sitio de un solo puesto y vacío: "Sitio sin ningún guarda". Un puesto que a esa hora no pide guarda no abre alerta, y un guarda sin señales sigue contando como presente mientras tenga el puesto | `supabase/tests/escalera_puesto_vacio.sql` |
| C42 | Se le agregan a la fila "Sitio sin ningún guarda" los pasos 0/2/5: suena así, y ninguna función cambió | `supabase/tests/escalera_de_alertas.sql` |
| C43 | El administrador cambia "todas las rojas" y "todas las naranjas" de un sitio: "Guarda no responde", "Supervisor sin actividad" (a los tres a la vez) y los avisos de configuración suenan a los mismos y a la misma hora | `supabase/tests/escalera_de_alertas.sql` |
| C44 | El supervisor cierra una roja con el puesto vacío: vuelve a los 30 minutos y le suena a monitoreo; si la cierran otra vez, a administración | `supabase/tests/escalera_puesto_vacio.sql` |
| C45 | Un teléfono que reporta un momento cada 15 minutos, y un guarda que sale 9 minutos y entra 1: la alerta llega a monitoreo y a administración, también con el tiempo de reapertura del sitio en 6 | `supabase/tests/escalera_causa.sql` |
| C46 | Ya en administración, corren la hora por segunda vez: vuelve a sonarle y ella decide. Poner más de 60 minutos se rechaza, también la primera vez | `supabase/tests/escalera_de_alertas.sql` |
| C47 | Con el supervisor y con monitoreo no sale "En manos del administrador" ni recibe número por subir; al llegar a administración, las dos cosas. Sin supervisor ni monitoreo que oigan, nace ahí. Un aviso de configuración, no | `supabase/tests/escalera_de_alertas.sql` |
| C48 | La causa termina con la alerta ya en administración: deja de contarse como vacío, pero sigue abierta hasta que una persona la cierre. Con número y sin haber llegado ahí, se cierra sola | `supabase/tests/escalera_causa.sql` |
| C49 | Quien iba a cubrir está en el puesto: sale "Cubierto", no "volvió sola", y si hubo ausencia queda por decidir con su número | `supabase/tests/escalera_quien_va.sql` |
| C50 | Dijo que cubría y no llegó, sin otra alerta del puesto: nace roja en el primer paso. Con otra abierta: sube esa y no nace una segunda. Con una del puesto cerrada por una persona: no nace ninguna y vuelve esa (C92) | `supabase/tests/escalera_quien_va.sql` |
| C51 | Llegada por revisar: le suena al administrador una vez y no sube, tampoco si alguien toca "Entendido"; al supervisor le llega el aviso si quien llegó es un guarda. "Justificaciones repetidas": solo al administrador | `supabase/tests/escalera_de_alertas.sql` |
| C52 | A un guarda se le va la ubicación, el supervisor dice "voy" y el teléfono se calla: la de ubicación se cierra como hoy y la de "Sin señales" nace en el mismo paso, con la misma promesa y su hora. Lo mismo entre los tres hechos del guarda, en cualquier orden. Y un inicio de turno sin GPS que pasa a rojo: una sola alerta, mismo paso y misma promesa | `supabase/tests/escalera_causa.sql` |
| C53 | Dos incidentes del mismo guarda en una noche, y dos avisos sin guarda en el mismo sitio: cada uno empieza en su primer paso | `supabase/tests/escalera_de_alertas.sql` |
| C54 | "Fuera del puesto" con alguien en camino pasa a "Puesto sin guarda": suena de una vez en el primer paso | `supabase/tests/escalera_puesto_vacio.sql` |
| C55 | "Abrir caso" en el primer paso: recibe número y sigue sonando 0/8/18, sin pasar a administración | `supabase/tests/escalera_de_alertas.sql` |
| C56 | No coincide, sin comprobar, se repite, corte a mano, y corte a mano sin respuesta: pasan directo a administración desde cualquier paso, y el corte a mano lo cierra solo el administrador. Se quita uno de la fila: ese deja de pasar directo y ninguna función cambió | `supabase/tests/escalera_causa.sql` |
| C57 | Un hecho nuevo sin decir de quién es el problema: la base lo rechaza. Cada hecho que existe tiene el valor de la tabla de este diseño, y las 58 formas de crear una alerta nacen con el dato de su dueño | `supabase/tests/escalera_de_alertas.sql` |
| C58 | "El relevo no llegó" va con monitoreo, el guarda que esperaba se va y el puesto queda vacío: sigue con monitoreo, no vuelve al supervisor. | `supabase/tests/escalera_puesto_vacio.sql` |
| C59 | En administración, con un solo administrador que toca "Entendido": vuelve a sonarle antes de una hora | `supabase/tests/escalera_de_alertas.sql` |
| C60 | Cada botón y cada cierre de la lista "hoy contra después", con el rol que lo toca, da lo que dice la columna "Queda": quién puede, qué estado queda, si tiene número y a quién le suena | `supabase/tests/escalera_botones.sql` |
| C61 | Beto no llega a las 18:00 y su alerta alcanza a administración. Pedro recibe el puesto: deja de sonar y queda por decidir. Pedro se va a las 2:00: alerta nueva, supervisor en el minuto 0, monitoreo a los 8, administración a los 18 | `supabase/tests/escalera_puesto_vacio.sql` |
| C62 | "El relevo no llegó" y el supervisor decide que sigue el mismo guarda; horas después ese guarda se va: alerta nueva, desde el primer paso | `supabase/tests/escalera_puesto_vacio.sql` |
| C63 | "No entregó el puesto", amarilla, a las 22:10, y a las 23:05 el puesto queda vacío: la roja suena 0/8/18 desde las 23:05 | `supabase/tests/escalera_puesto_vacio.sql` |
| C64 | Pedro cubre con la alerta en monitoreo y se va a los 10 minutos: la nueva sigue con monitoreo. Se va a los 31: empieza en el primer paso | `supabase/tests/escalera_puesto_vacio.sql` |
| C65 | Quien iba a cubrir no llegó y la alerta va con monitoreo: supervisor y monitoreo no la pueden cerrar y leen por qué; el administrador sí. Otro recibe el puesto: queda por decidir | `supabase/tests/escalera_quien_va.sql` |
| C66 | Sitio sin puestos, faltan Beto y Pedro: dos alertas, cada una desde su minuto 0. Llega Beto: la suya termina y la de Pedro sigue sonando y sube a su hora | `supabase/tests/escalera_puesto_vacio.sql` |
| C69 | Un guarda sale del sitio, se le va la ubicación y le vuelve estando afuera: "Fuera del puesto" nunca se cerró y sigue sonando. Lo mismo si lo que se va y vuelve es la señal: queda sonando la de fuera o la del puesto vacío | `supabase/tests/escalera_causa.sql` |
| C70 | "Fuera del puesto" va con monitoreo y al guarda se le va la ubicación: la segunda nace con monitoreo y con los minutos de la primera; siguen siendo dos, y cerrar una no toca la otra | `supabase/tests/escalera_causa.sql` |
| C71 | El mismo guarda en su turno siguiente, otro guarda, o el puesto de al lado: empiezan en el minuto 0. Una alerta del puesto sin puesto ni guarda anotados, también. Un hecho que va y vuelve ocho veces no gana otra vez de correr la hora | `supabase/tests/escalera_de_alertas.sql` |
| C72 | Alguien va por un guarda sin señales y nace otra del mismo guarda: hereda quién va y su hora. Alguien va a cubrir un puesto y nace otra de otro puesto: suena | `supabase/tests/escalera_quien_va.sql` |
| C73 | Quien iba a cubrir no llegó, otro recibe el puesto y se vacía antes de 30 minutos: la nueva hereda el paso y la cierran los de siempre; la anterior la cierra solo el administrador | `supabase/tests/escalera_quien_va.sql` |
| C74 | Dos hechos vivos a la vez y termina uno, para cada tipo: ningún otro hecho vivo queda sin alerta, y da lo mismo que en la lista medida hoy | `supabase/tests/dos_hechos_a_la_vez.sql` |
| C75 | A Beto se le va la ubicación, el supervisor la justifica, la ubicación vuelve y 20 minutos después el teléfono se calla: "Sin señales" hereda el paso por `step_from`, su detalle no dice que la justificación venció y en Justificaciones no sale como reaparecida | `supabase/tests/escalera_causa.sql` |
| C76 | Segunda hora a las 2:30 con promesa de las 2:40, pedida por quien va, por el supervisor, por monitoreo y por administración: en los cuatro vuelve a su color, sube un paso y suena de una vez, no a las 2:40. Quien va, y el supervisor si ya va con monitoreo, no pueden decidir esperarlo, y pedirlo otra vez no sube un paso más; monitoreo y administración sí pueden | `supabase/tests/escalera_quien_va.sql` |
| C77 | A quien va lo mandó el supervisor (y lo mismo la administración). Monitoreo intenta cambiarlo: antes de correr la hora y con la primera hora corrida, se rechaza; desde que suena por la segunda, se acepta sin confirmar y al primero le llega "Ya no vaya"; si ya decidieron esperarlo, se rechaza otra vez | `supabase/tests/escalera_quien_va.sql` |
| C78 | Deciden esperarlo hasta las 3:10: calla hasta esa hora. No llega: suena y sube. Pide otra: suena y sube. Llega mientras nadie había decidido: vale su llegada | `supabase/tests/escalera_quien_va.sql` |
| C79 | Dos personas se turnan para correr la hora en la misma alerta, o la alerta se cierra y vuelve, o nace otra del mismo puesto antes de 30 minutos: sigue siendo una sola vez | `supabase/tests/escalera_quien_va.sql` y `supabase/tests/escalera_de_alertas.sql` |
| C80 | "Me atraso" sin señal: la pantalla dice que no ha salido. Entra antes de la hora, cuenta; entra cuando ya sonó, no calla y queda como pedido; entra cuando ya mandaron a otro, no cuenta y se le dice; entra dos veces, vale una. Después de "Me atraso" toca "No puedo llegar" sin señal: salen en ese orden y vale el último | `supabase/tests/escalera_quien_va.sql` y `test/me_atraso_test.dart` |
| C81 | Corre la hora sin alerta abierta y después nace la del puesto: nace con la vez gastada. La segunda sin ninguna alerta, ni abierta ni cerrada con el puesto vacío: nace "Dijo que cubría y no ha llegado" en su primer paso | `supabase/tests/escalera_quien_va.sql` |
| C82 | La app anterior: "No puedo llegar" y "Llegué" dan lo mismo que hoy; volver a elegir a la misma persona corre la hora una vez, callada, y la segunda le suena al paso siguiente, sin error en esa pantalla | `supabase/tests/escalera_quien_va.sql` |
| C83 | Le dicen "Ya no vaya" por cada una de las tres causas (va otro, el puesto ya tiene guarda, se quedó sin sitio): la notificación y la tarjeta dicen el mismo texto, con a quién llamar. Ninguna otra función escribe ese texto | `supabase/tests/escalera_quien_va.sql` y `supabase/tests/una_regla_un_dueno.sql` |
| C84 | La tarjeta en la pantalla: con supervisor, el botón marca su número, también sin internet; sin supervisor o sin teléfono, dice administración y no hay botón; a un administrador no le dice que llame. La cierra, también sin señal, y no vuelve a salir ni en otro teléfono; lo mandan a otro puesto o recibe uno, y desaparece | `test/me_atraso_test.dart` y `supabase/tests/escalera_quien_va.sql` |
| C85 | Con la vez ya usada y mientras la alerta no está sonando, cambian a [Persona A] por [Persona B], que llega más tarde: va [Persona B], a [Persona A] le llega "Ya no vaya", y la alerta sube un paso y suena con el mensaje que nombra a las dos. Deciden esperarla: calla hasta su hora. Nadie decide y llega: vale. Nadie decide y no llega: queda como que no llegó | `supabase/tests/escalera_quien_va.sql` |
| C86 | [Persona A] no llega, o avisa que no puede, y mandan a [Persona B] más tarde, con la vez usada y sin usar: calla hasta la hora de [Persona B], la alerta sigue en el paso al que subió y la vez queda como estaba | `supabase/tests/escalera_quien_va.sql` |
| C87 | El supervisor alterna a dos personas, cada una más tarde que la otra: al segundo cambio le suena a monitoreo, y si monitoreo hace lo mismo, a administración | `supabase/tests/escalera_de_alertas.sql` |
| C88 | Los mensajes que dicen quién decide: con la alerta en supervisor dicen "monitoreo"; en monitoreo, "la administración"; en un sitio donde monitoreo no puede oír, "la administración" | `supabase/tests/escalera_quien_va.sql` |
| C89 | Cerrada y sin nadie en camino: vuelve a los 30 minutos del cierre, ni antes ni después, en el paso siguiente y con su mensaje. Cerrada después de la segunda hora y antes de que alguien decida: igual, a los 30 | `supabase/tests/escalera_puesto_vacio.sql` |
| C90 | Cerrada sin nadie en camino y, en el minuto 29, mandan a alguien que llega 45 después: no suena en el 30; no llega y vuelve a su hora. Con alguien que llega en 5: vuelve a los 5, no a los 30 | `supabase/tests/escalera_puesto_vacio.sql` |
| C91 | Cerrada con alguien en camino, que llega y recibe: no vuelve. Se va a los 10 minutos: sigue en el paso y con la vez como estaba. Se va a las 5 horas: empieza de cero | `supabase/tests/escalera_puesto_vacio.sql` |
| C92 | La cierran un minuto antes de la hora prometida y no llega: vuelve a esa hora, una sola, sube un paso y dice quién la había cerrado. No nace "Dijo que cubría y no ha llegado". Los tiempos del ejemplo del peor caso, minuto a minuto | `supabase/tests/escalera_puesto_vacio.sql` |
| C93 | Cerrada y quien va avisa que no puede; lo desactivan; lo quitan del sitio: en los tres vuelve en ese momento y sube un paso | `supabase/tests/escalera_puesto_vacio.sql` |
| C94 | Cerrada y corren la hora por primera vez, quien va y quien lo mandó: sigue callada hasta la hora nueva, aunque ya pasaran 30 minutos del cierre. No llega: vuelve | `supabase/tests/escalera_puesto_vacio.sql` |
| C95 | Cerrada con la vez ya usada (antes o después de cerrarla) y piden otra hora, los cuatro que pueden pedirla: vuelve en ese momento y sube un paso. Lo repiten un minuto antes de cada hora: a administración le suena dentro del máximo | `supabase/tests/escalera_puesto_vacio.sql` |
| C96 | Cerrada y lo cambian por alguien que llega antes: callada hasta esa hora y la vez sin gastar. Más tarde con la vez sin usar: callada hasta su hora y la vez gastada. Al primero, "Ya no vaya" | `supabase/tests/escalera_puesto_vacio.sql` |
| C97 | Cerrada, con la vez usada, y lo cambian por alguien que llega más tarde: va el nuevo, al primero le llega "Ya no vaya", y vuelve en ese momento y sube un paso. Alternando a dos personas con la alerta cerrada: a administración le suena dentro del máximo | `supabase/tests/escalera_puesto_vacio.sql` |
| C98 | Con una cerrada y alguien en camino a tiempo nace otra del mismo puesto: queda callada hasta la misma hora, en el mismo paso y con la vez como estaba. Sin nadie en camino: suena en el paso heredado | `supabase/tests/escalera_de_alertas.sql` |
| C67 | El sitio tarda 60 minutos en volver a abrir una cerrada: vuelve a los 60 y sigue con los minutos que llevaba | `supabase/tests/escalera_puesto_vacio.sql` |
| C68 | "Sin señales" llegó a administración y el teléfono volvió; la alerta sigue abierta para que alguien la cierre. Se calla otra vez a los 10 minutos: suena esa misma. Se calla cinco horas después: alerta nueva, desde el primer paso | `supabase/tests/escalera_causa.sql` |
| C99 | Van 18 minutos, mandan a alguien que llega 15 después y pasa de los 30: sigue callada hasta su hora, llega y no suena | `supabase/tests/escalera_quien_va.sql` |
| C100 | Una roja que se junta a una naranja más vieja del mismo puesto: suena a más tardar cuando habría sonado sola | `supabase/tests/escalera_quien_va.sql` |
| C101 | Lo que lee quien va a cerrar una con la causa viva, con y sin alguien en camino, y quien no la puede cerrar porque falló quien iba, con el puesto vacío y ya cubierto | `supabase/tests/escalera_mensajes.sql` |
| C102 | La tarjeta dice quién va, hasta qué hora, qué pidió y quién decide, según quién la mira; cuando deciden esperarlo, quien va lee "Lo esperan hasta las…" | `supabase/tests/escalera_mensajes.sql` |
| C103 | Al elegir a quién mandar, cada puesto dice quién va, a qué hora llega y si la vez ya se usó | `supabase/tests/escalera_mensajes.sql` |
| C104 | Ocho acciones a la vez mientras se publica cada una de las cuatro (`publicar_con_gente_adentro.sh`), y cada acción que cambia una alerta abierta, sola, a mitad de la segunda, con reabrir (y, enseguida, que quien iba llegue, se atrase, no pueda o lo cambien), cambiar a quien va y cambiar solo la hora: cada alerta queda entera, como en calma antes o como en calma después. Ninguna mezcla | `supabase/tests/dos_conexiones/publicar_accion_por_accion.sh` |
| C105 | La segunda migración no entra: las ocho acciones dejan exactamente lo mismo que antes de publicar | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C106 | La tercera no entra, o la cuarta: las ocho acciones dejan exactamente lo mismo que con todo publicado | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C107 | Aparece una función que cambia una alerta abierta y ninguna acción de la prueba la hace escribir: sale roja y dice cuál. La lista sale de la base | `supabase/tests/dos_conexiones/publicar_accion_por_accion.sh` |
| C108 | Cada acción de C104, 71 minutos después: suena a los mismos, las mismas veces y en el mismo paso que en calma | `supabase/tests/dos_conexiones/publicar_accion_por_accion.sh` |
| C109 | Una alerta cerrada en amarillo antes de publicar, con alguien en camino y sin nadie, y reabierta después de la tercera: vuelve con su color, suena y sube igual que si todo hubiera pasado con lo nuevo | `supabase/tests/dos_conexiones/publicar_accion_por_accion.sh` |
| C110 | Cambian a quien va con el texto viejo y, antes de que pase el reloj, tocan otro botón: esa persona recibe el puesto, llega o avisa que no puede, y el supervisor toca "Entendido" o la pasa a administración. Queda como en calma y los mensajes nombran a quien va ahora, no al de antes | `supabase/tests/dos_conexiones/publicar_accion_por_accion.sh` |
| C111 | Al revés: después de cada acción nueva, paso por paso, el corrector no encuentra nada que corregir. Si lo encontrara, pisaría algo bueno | `supabase/tests/dos_conexiones/publicar_accion_por_accion.sh` |
| C112 | Ninguna de las cuatro migraciones borra una función que todavía llame otra que ya se estaba usando, o una tarea programada | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C113 | "Llegué al sitio" tocado en la alerta de un pánico de un sitio queda escrito en el pánico, y a su hora no vuelve a sonar. Tocado lejos del sitio no cuenta y vuelve a sonar | `supabase/tests/escalera_de_alertas.sql` |
| C114 | Se cierra y se reabre con alguien en camino a cubrir: dice quién va y a qué hora, y espera callada. Llega: no suena, y a administración le llega "Puesto cubierto, falta por decidir" | `supabase/tests/escalera_reabrir.sql` |
| C115 | Reabierta, y quien iba no llega a su hora: suena y dice quién no llegó | `supabase/tests/escalera_reabrir.sql` |
| C116 | Reabierta, y quien va se atrasa: la primera vez lo espera hasta la hora nueva y la segunda suena. Si ya había corrido su hora antes de cerrarla, reabrir no le da otra vez | `supabase/tests/escalera_reabrir.sql` |
| C117 | Reabierta, y quien va avisa que no puede: suena de una vez | `supabase/tests/escalera_reabrir.sql` |
| C118 | Reabierta, y mandan a otro que llega antes: dice quién va ahora, sigue callada y al primero le llega "Ya no vaya" | `supabase/tests/escalera_reabrir.sql` |
| C119 | Llega con el caso cerrado y después lo reabren: no suena, dice quién lo cubre y queda por decidir | `supabase/tests/escalera_reabrir.sql` |
| C120 | El puesto ya estaba cubierto al cerrarla, y la reabren: no suena y queda por decidir | `supabase/tests/escalera_reabrir.sql` |
| C121 | Quien iba no llegó, la cierran y la reabren: suena y sigue diciendo quién no llegó | `supabase/tests/escalera_reabrir.sql` |
| C122 | Un "voy en camino" que no es de cubrir se borra al reabrir | `supabase/tests/escalera_reabrir.sql` |
| C123 | Lo mismo que C114 con "No ha iniciado su turno", que no es de puesto vacío: dice quién va en su lugar | `supabase/tests/escalera_reabrir.sql` |
| C124 | Cada tipo de alerta, en cada lugar y con lo que puede pasar en el puesto: reabierta dice lo mismo y les suena a los mismos que sin cerrarla nunca. En cada PR corre una muestra de 86 situaciones; con `-v todo=1` van todas | `supabase/tests/escalera_reabrir_tabla.sql` |
| C125 | El guarda salió del sitio y su puesto quedó sin guarda; la cierran, vuelve sin recibir otra vez y la reabren: no suena y queda por decidir | `supabase/tests/escalera_reabrir.sql` |
| C126 | Un pánico reabierto queda en administración y no le suena a nadie en 65 minutos, como hoy | `supabase/tests/escalera_reabrir.sql` |
| C127 | El caso reabierto dice quién lo resolvió y cómo: "llegó a cubrir", "recibió el puesto", "inició turno" o relevó a quien cubría | `supabase/tests/escalera_reabrir.sql` |
| C128 | Un supervisor cubre monitoreo y la alerta está en el paso de monitoreo: en un sitio que no lleva puede decidir que se espere a quien va, y calla; en uno suyo no le alcanza, como a cualquier supervisor | `supabase/tests/escalera_mensajes.sql` |
| C129 | El sitio queda sin ningún guarda: la app recibe lo mismo que cuando queda vacío un puesto con otro guarda en el sitio, y el administrador ve a quién llamar y "Conversación del caso" | `supabase/tests/hecho_de_la_alerta.sql` |
| C130 | La administración le cierra el turno a quien tenía el puesto, mandan a uno a cubrir y recibe otro, o el mismo que lo tenía: resuelta o cerrada, nadie va en camino, ni en la tarjeta ni en los contactos, y la que queda por decidir dice quién recibió, con su nombre y su teléfono | `supabase/tests/escalera_quien_va.sql` |
| C131 | Por qué la tiene la administración: nadie la atendió, quien iba no llegó, sigue a una anterior o el puesto ya está cubierto, cada una con su texto; si subió porque alguien no llegó y después otro recibe, deja de decir que sigue sin guarda. Si la pasó una persona, la base no da motivo | `supabase/tests/escalera_quien_va.sql`, `test/caso_cubierto_por_decidir_test.dart` |
| C301 | Un reloj anota algo en una alerta y después la toca, y en medio el administrador toca "Abrir caso": ningún error, el reloj termina y el administrador lee el número que quedó guardado | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C302 | Alguien está guardando una nota en la alerta (3 segundos) y el administrador toca "Abrir caso": el número sale en menos de 0,6 segundos y la nota queda | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C303 | Dos alertas de la misma empresa con el mismo número: la base no lo deja | `supabase/tests/numero_de_caso.sql` |
| C304 | El mismo número en dos empresas, y varias alertas sin número en una: se aceptan | `supabase/tests/numero_de_caso.sql` |
| C305 | Una función que cambia una columna de la llave de una tabla a la que otras apuntan, y no está anotada: sale roja y dice cuál. Sin las dos anotadas, las nombra a ellas | `supabase/tests/una_regla_un_dueno.sql` |
| C306 | Cada una de las cuatro migraciones se publica mientras un guarda pide auxilio, con cada tabla que ella toma ocupada varios segundos: el pánico entra al primer intento y nunca espera 3 segundos, y la migración entra después | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C307 | Lo mismo que C301 contra "Recibir", "Llegué", el latido de quien va, "Subir" y "Cerrar", y en cada una de las dos alertas abiertas del puesto: ningún error, ninguna espera (salvo a quien le está juntando un aviso a ese mismo caso), y la nota y el cambio del reloj quedan | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C308 | Al revés: alguien está cerrando el caso y entra una nota: no espera, queda, y el caso queda cerrado. Y dos personas que toman la misma alerta se siguen esperando: una sube, la otra cierra después, y quedan las dos cosas | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C309 | Una función que toma una alerta con `for update`, sola, con "skip locked" o desde una consulta con varias tablas: sale roja y dice cuál. No acusa a la que la toma en el modo suave ni a la que toma otra tabla | `supabase/tests/una_regla_un_dueno.sql` |
| C310 | Al puesto le están juntando la tardanza del titular y en ese instante otro guarda lo recibe, y al revés, y contra quien cierra el caso a mano: la tardanza nunca desaparece; queda por decidir en su caso o con alerta propia | `supabase/tests/dos_conexiones/aviso_juntado_a_la_vez.sh` |
| C38 | De punta a punta en pantalla: supervisor, monitoreo y administrador ven quién va, hasta qué hora y qué pasó | `e2e/simulacro.js` |

## Fuera de este diseño

- "Aplazar" (con los 0/2/5 de "sitio sin ningún guarda"), "guarda sin turno" y "supervisor que se va sin relevo": cada uno será una fila o un cambio de números cuando se construya. Quien aplaza también da nombre y hora.
- Detectar un hecho nuevo. La fila dice cómo suena; alguien tiene que crear la alerta. Ese detector se escribe una vez y no toca la escalera.
- Juntar en una sola función todo lo que abre y cierra alertas de un puesto, y el texto de "Por decidir": van en el PR siguiente. Mientras tanto, dos puestos vacíos del mismo sitio siguen siendo dos alertas, como hoy.
