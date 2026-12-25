# Diseño: una sola escalera para todas las alertas

PR 226. Reemplaza el diseño anterior de este archivo. Modelo de Isaac (25 dic 2026): se define el tipo de alerta, cómo escala y sus tiempos; suena primero al supervisor del sitio, luego a monitoreo y al final a administración; el administrador cambia los tiempos por sitio; un tipo nuevo se agrega en la base.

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
- Una amarilla no tiene pasos: es un aviso para ver, no suena ni sube. Es lo que ya pasa hoy.
- **Referencia, con motor propio que no se toca:** pánico en turno 0/0/2; SOS fuera de turno con sitio 0/2/5 (en su propio PR); SOS sin sitio, monitoreo 0 y administración 5 (PR 225); SOS en ruta 0/0/0.

## Las tres reglas

1. **Suena por pasos.** Empieza en el primero que tenga a alguien que pueda oír; un paso sin nadie se salta. Al subir, a los de abajo les sigue sonando. **Una alerta nunca baja de paso**, y los minutos cuentan desde que entró en él. El primero empieza cuando suena por primera vez.
2. **Solo la calla una persona con nombre y hora**, una a la vez. Si llega la hora y no cumplió, avisa que no puede, pide correr la hora por segunda vez o deja de poder ir, vuelve a sonar y sube al siguiente. **Correr la hora se acepta una vez por alerta**, con motivo y sin que suene; la segunda la decide el paso siguiente. En administración ya no hay siguiente: le vuelve a sonar a ella, y ninguna hora que se ponga ahí, ni un "Entendido", pasa de una hora.
3. **El administrador cambia los minutos por sitio**, entre el mínimo y el máximo que trae cada paso de la fila (5 a 60 en las normales; en "Guarda no responde" el mínimo es el de fábrica). Los del pánico, no.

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
| Nadie decide | Sigue subiendo por sus minutos. Si quien va llega, vale su llegada. Si pasa la hora que tenía, queda como que no llegó (`cover_failed`) |
| No llegó a la hora corrida, o avisó que no puede | Lo de siempre: vuelve a sonar y sube. Esperar otra vez a esa misma persona también lo decide el paso en que quedó |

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
- **Si mientras tanto nace otra alerta del mismo puesto** (por ejemplo, "El relevo no llegó"), hereda lo mismo que heredaría la que vuelve: el paso, los minutos, la vez y, si alguien va a tiempo, su hora.

- **Por qué cambiar de persona no puede ser siempre gratis.** Garita vacía, le suena al supervisor. Manda a [Persona A] para las 18:52; a las 18:51 la cambia por [Persona B], 19:36; a las 19:35 por [Persona A] otra vez, 20:20; y así toda la noche sin que le suene a nadie más. Con la tabla, el segundo cambio, a las 19:35, le suena a monitoreo. El modelo lo prueba: si se quita esa fila, encuentra cómo callarla para siempre.
- **Es una por alerta, no por persona.** Si fuera por persona, turnándose la callarían toda la noche. Se hereda junto con el paso: si no, un hecho que va y vuelve daría otra. Adelantar la hora no cuenta.
- **Monitoreo y a quién puede cambiar.** Hoy no puede cambiar a quien mandó el supervisor o la administración hasta que se le pase la hora. Pedir la segunda hora cuenta como no llegar a la suya, desde que suena hasta que alguien decide. No es un permiso aparte: `private.post_on_way` ya dice si quien va "va tarde" y las puertas de mandar a cubrir ya le preguntan. Ese dato pasa a ser "su promesa ya no vale", que contesta `private.alert_commit`.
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

Si hay varias, cuenta la que va en el paso más alto. Si por los minutos heredados ya le tocaba subir, sube un paso, y el siguiente cuenta desde que suena. En cualquier otro caso empieza en el minuto 0 de su fila; también si no se sabe con certeza de quién es.

- **Quién va se hereda solo si esa persona va a ese mismo puesto o por ese mismo guarda**, y sigue a tiempo. Si no, la nueva heredaría un silencio que nadie prometió. De una que cerraron a mano se hereda solo quien va a cubrir el puesto vacío (tabla anterior); los 30 minutos del cierre nunca, porque no son la promesa de nadie.
- **No se hereda que quien iba a cubrir no llegó** (`cover_failed`): es un hecho de la anterior, que ya queda por decidir. La nueva la cierran los de siempre.
- **Con dos alertas abiertas del mismo dueño, cada una se atiende por su lado.** Un "voy" dicho después calla solo la alerta en que se dijo.

Lo decide `private.alert_problem` una sola vez, al nacer la alerta, leyendo las de ese dueño. Ningún reloj lleva otra cuenta. Los 30 minutos son un número fijo, no un ajuste. Cuándo vuelve una cerrada a mano: con el puesto vacío, la tabla "Alerta cerrada por una persona con el puesto vacío"; con un guarda, lo sigue decidiendo `private.presence_check`. Las dos de hoy (`private.post_empty_check` y esa) siguen distinguiendo si desde entonces hubo alguien en el puesto o si el teléfono volvió. Hoy un teléfono que se calla otra vez horas después revive la alerta vieja (`private.alert_cause_resume`): eso queda solo para antes de 30 minutos.

**Dos hechos a la vez y termina uno.** Corrido en una base local con el código de hoy: 1.444 parejas de las 58 formas, y aparte las de dos guardas y las de ubicación y señal que van y vienen (`diagnosticos/casos-rediseno-pr-226/dos-hechos-a-la-vez.md`). 299 no se pueden armar (la segunda impide la primera). En las otras 1.145, al terminar una, el otro hecho conserva su alerta, terminó también, o lo sigue otra que está abierta ("Sin señales" cuando el teléfono calla, "Puesto sin guarda" cuando el puesto queda vacío). Como este PR no cambia qué se junta ni qué se cierra, tiene que dar lo mismo después (C74).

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
| Tiene número | Nace con él (pánico, incidente), alguien toca "Abrir caso", queda una falta por decidir, se cierra con falta o pasa a administración. Como hoy | `private.alert_becomes_case` y `public.alert_open_case`, sin cambios |
| Está en administración (`escalated`) | Llegó al último paso, alguien tocó "Pasar al administrador", se reabrió, el puesto quedó cubierto y falta decidir, o el resultado del teléfono está entre los que su fila manda directo. Como hoy, menos lo primero, que antes era a la vez que monitoreo | `private.alert_climb` |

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

**El reloj es uno**, `private.alert_ladder_tick`, cada minuto. Para cada alerta abierta: si el compromiso no se cumplió, se lo dice a `private.alert_commit`; si le toca subir, a `private.alert_climb`; si es roja y nadie la lleva, la repite.

## Función dueña de la regla

| Regla | La única que la decide |
|---|---|
| A quién y cuándo suena cada paso | `private.alert_alarm_plan` (ya existe; lee la tabla) |
| Qué calla una alerta | `private.alert_hold` |
| Quién se comprometió, hasta cuándo, si una hora más tarde se acepta callada o suena (la pida quien la pida y sea para la misma persona o para otra) y si su promesa todavía vale | `private.alert_commit` |
| Subir de paso, hacer sonar y pasar a administración | `private.alert_climb` |
| De quién hereda el paso una alerta que nace, o si empieza de cero | `private.alert_problem` (nueva; lee el dato de `private.alert_kinds`). Se pregunta en un solo lugar, al nacer cada alerta, después de `private.alert_one_case`: una que ya se juntó no pregunta |
| Los minutos de un sitio | `public.set_site_alert_steps` |
| A quién tiene que llamar una persona: "su supervisor", "la administración" o a nadie | `private.cover_off_who` (nueva). La usa la de abajo, y el 224 en sus propios mensajes |
| Qué se le dice a quien ya no va o ya no cubre | `private.cover_off_text` (nueva). Hoy lo escriben por su cuenta `private.shift_cover_do`, `private.cover_release` y `private.cover_end_without_site`; pasan a preguntarle |
| Si en el sitio queda algún guarda | `private.site_unguarded` (nueva; pregunta por cada puesto a `private.post_guards`) |

## Qué se borra

| Hoy decide por su cuenta | Queda en |
|---|---|
| `private.case_escalate_tick`, `private.attend_tick`, `private.alarm_repeat_tick` y sus tres tareas programadas | `private.alert_ladder_tick` |
| `private.alert_auto_escalate`, `private.alert_escalate_unreachable` | `private.alert_climb` |
| `private.alert_recipients`, `private.alert_ring_audience` | `private.alert_alarm_plan` |
| `private.alarm_repeats`, `private.case_left_alone`, `private.attend_applies` | `private.alert_hold` |
| `private.cover_alert_rows`, `private.cover_coming`, `private.cover_alert_tick` | `private.alert_commit` |
| `private.cover_notify`: su lista de administradores y monitoreo | `private.alert_climb` |
| `private.alert_level` y el color guardado dentro del compromiso (`attend_orig_sev`) | `severity`, que ya no se pinta |
| `private.alert_once` y su columna en `private.alert_kinds` | Los pasos: una fila de un solo paso no sube ni se repite |
| `public.set_alert_escalation`: un tiempo por empresa | `public.set_site_alert_steps`. A la app anterior le contesta que se cambia en la ficha del sitio |

Se vacían de esa decisión y quedan con lo suyo: `private.cover_alert_sync`, `private.cover_arrival_tick`, `private.post_empty_check`, `private.presence_check`, `private.patrol_missed_alert`, `private.relief_coverage_notify`, `private.photo_request_outcome`, `private.supervisor_idle_tick`, `private.shift_location_tick`, `private.relief_tick`, `private.start_tick`, `private.post_short_tick`, `private.alert_cause_resume`, `private.alert_return_join` y `public.submit_incident_report`.

**"Dijo que cubría y no ha llegado"** deja de nacer ya subida. Si el puesto tiene una alerta abierta, es un compromiso que no se cumplió: sube esa. Si no tiene ninguna, nace como una roja más, en su primer paso. **No nace si el puesto tiene una cerrada por una persona con el problema vivo**: vuelve esa, como dice la tabla "Alerta cerrada por una persona con el puesto vacío" (fila 4), diciendo que quien iba no llegó. Si el puesto no está vacío, no vuelve, como hoy.

**No son escalera** y siguen igual, en una lista cerrada con su razón que lee la prueba C32: lo que se le dice al guarda sobre lo suyo (rondas, fotos, relevo, su turno), lo que se le contesta a quien preguntó o mandó, y los avisos de algo que ya pasó (`private.cover_arrive_do`, `private.cover_end_without_site`, `public.case_reopen`, y `private.entry_alert_open`: al supervisor le llega que un guarda entró sin QR o que la llegada no cuadra, como dice el contrato de turnos).

## Qué más cambia

- **Tablas.** `public.alert_rules`: columnas `call_max_min` y `straight_to_admin`, y las filas `roja`, `naranja` (que no salen en `public.alert_catalog`, no son tipos), `llegada_por_revisar`, `justificaciones_repetidas`, `guarda_no_responde` y `sitio_sin_guarda`. En `private.alert_kinds`, la columna `problem_of` (`guarda`, `puesto` o `alerta`): la migración llena todas las filas y después la vuelve obligatoria; y "La llegada no cuadra" y "Llegó sin leer el QR" pasan de la regla `otro` a `llegada_por_revisar`, y "Justificaciones repetidas" a su propia regla. `public.alert_alarm_steps`: pasos de esas filas; se quitan los de los tipos que usan los de su color. `public.site_alert_timing`: seguridad por fila, y se ata al tipo y no al paso, para que un tipo sin pasos propios también pueda tener minutos en un sitio. `public.alerts`: `attend_how` y `attend_note` (cómo se comprometió y su motivo), `attend_moved` (la hora ya se corrió una vez en esta alerta; solo la escribe `private.alert_commit`) y `cover_failed` (quien iba a cubrir no llegó: la lee `private.case_admin_only`). `step_from` dice de qué alerta heredó el paso; solo la escribe `private.alert_problem`. `related_alert_id` no se toca: quiere decir "una persona cerró o justificó esta otra y la condición siguió", y con eso `private.closed_alert_note` escribe "la justificación venció" y `private.presence_just_track` la marca como reaparecida. Una del puesto que nace sin puesto anota su turno en `shift_id`, que ya existe. `public.companies.alert_escalation_minutes` se queda sin lectores.
- **El hecho "sitio sin ningún guarda".** Un renglón más en `private.alert_kinds` (PR 237), `sitio_sin_guarda`: puesto vacío, le falta guarda, mismo título "Puesto sin guarda" para que la app instalada lo reconozca, y el detalle dice "No queda ningún guarda en el sitio". `private.post_empty_check`, que ya revisa cada puesto cada minuto, le pregunta a `private.site_unguarded` y, si la respuesta cambió, cambia el hecho con `private.alert_fact`, en los dos sentidos. Donde el 237 pregunta directo por `puesto_sin_guarda`, se pregunta por la columna "Puesto vacío".
- **Columnas del compromiso.** `attend_*` guarda a la persona; `cover_event` y `cover_shift` dicen con qué cobertura va; el resto de `cover_*` queda como espejo para la app instalada y nadie más lo lee. Fuera del pánico solo las escribe `private.alert_commit`. `attend_state` gana el valor `cumplido`: quien iba ya está en el puesto. `private.alert_status` lo muestra como hoy "cubierto", y "falta decidir si fue falta" sigue saliendo de `review_pending`. `cause_ended_at` sigue siendo solo "volvió sola", de las de presencia. `private.cover_keep` deja de escribir en la alerta y se lo pide a la dueña. Cada acción queda además en el historial del caso.
- **Color.** `severity` ya no se pinta de amarillo cuando alguien va: el amarillo se calcula al mostrarla (`private.alert_color`) y el servidor lo manda siempre en `public.alert_card`, también con el motor nuevo apagado, para que la app instalada lo pinte igual. Subirlo o cambiar el hecho es solo de `private.alert_fact` (PR 237), que avisa a `private.alert_climb`. Dejan de escribirlo `private.alert_one_case`, `private.duty_end`, `private.cover_link`, `private.cover_arrived_apply`, `private.cover_release`, `private.fault_to_decide` y `private.post_guard_back`.
- **Siguen leyendo si está en administración, sin cambiar:** `private.alert_owner`, `private.alert_becomes_case`, `private.alert_cause_over`, `private.alert_needs_person`, `private.post_case_filled` y `public.supervisor_overview`. Lo que cambia es que solo `private.alert_climb` lo escribe.
- **Preguntan a las dueñas:** `private.alert_notify`, `private.alert_ring`, `private.alert_status`, `private.alert_state`, `private.alert_overdue`, `private.cover_alerts`, `private.cover_fills_post`, `private.post_empty_case`, `public.site_cover_open`, `public.alert_contacts`, `private.alert_group`, `private.alert_return_case`, `private.alert_return_settle`, `public.alert_respond`, `public.alert_arrive`, `public.alert_reply`, `public.case_escalate`, `public.cover_cant_arrive`, `public.case_reopen`, `private.photo_request_guard_msg`, `private.shift_cover_do`, `public.supervisors_status`, `public.sites_attention`, `public.alert_catalog`.
- **Nueva para avisar:** `public.cover_delay`, el botón "Me atraso". Comprueba que quien toca es quien va y le pregunta a `private.alert_commit`. Preguntan también a esa dueña, en vez de contar por su cuenta: `private.post_on_way`, `private.cover_deadline` y `private.cover_link`.
- **"Ya no vaya" con el botón para llamar.** Hoy es solo una notificación: si la persona la borra, en la app no queda nada. Donde estaba la franja "Va a cubrir" queda una tarjeta con el mismo texto, hasta que la cierre, la manden a otro puesto, reciba uno o pasen 12 horas. La lee `public.my_cover_off`, con el texto de `private.cover_off_text`. El botón es el "Llamar a mi supervisor" que el guarda ya tiene, con la misma forma de elegir: el primer supervisor de su sitio, de la lista que el teléfono guarda (sirve sin internet). Si su sitio no tiene supervisor, o no tiene teléfono anotado, el texto dice "Llame a la administración" y no sale el botón: hoy el guarda no ve teléfonos de la administración y este PR no se los abre. A un supervisor también le dice "la administración", como ya hace el PR 225. A un administrador que iba a cubrir no le dice que llame a nadie: lee quién lo cambió. Que la cerró queda en el envío (`public.shift_cover_eta`, columna `off_closed_at`), no en el teléfono: si entra con otro, no le vuelve a salir. La escribe `public.my_cover_off_close`, por la misma cola: sin señal la tarjeta se va de una vez y el dato sale después; dos veces vale una. Un envío sin hora no tiene hoy renglón en esa tabla: la columna `eta` pasa a poder ir vacía. El 224 usa esta tarjeta.
- **Nueva para leer:** `public.site_alert_steps`, los minutos del sitio y de dónde salen.
- **Versión.** Lleva APK nuevo. Quien tenga el anterior no ve "Me atraso"; "No puedo llegar" y "Llegué" le siguen funcionando igual, y la hora se la corre quien manda gente volviendo a elegirlo, con la misma regla y el mismo resultado: la primera se acepta callada y la segunda suena y sube. El motivo ya es obligatorio en esa pantalla. El servidor no la rechaza, porque un rechazo deshace todo y no le sonaría a nadie; la pantalla vieja dice su "listo" de siempre y lo que pasó le llega como aviso.
- **Pantallas.** `lib/screens/supervisor/cover_cant_arrive.dart` (la cola y el botón de al lado), `lib/screens/supervisor/cover_arrive.dart` y `lib/screens/guard/guard_home.dart`: "Me atraso". `lib/screens/supervisor/shift_cover.dart`: "Esperar a [persona]" al lado de "Cambiar a quien va". En la ficha del sitio, tarjeta "A quién le suena y cuándo", tipo por tipo, con "todas las rojas" y "todas las naranjas" arriba (dice cuáles no cambian por tener pasos propios), separada de la que ya existe ("Tiempos de alertas" dice cuándo se crea una alerta de presencia, y no cambia). `lib/screens/admin/escalation_card.dart` pierde ese tiempo y enlaza a la ficha. `lib/screens/sites/alert_attend.dart`, `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/call_confirm.dart`: quién va, hasta qué hora y por qué. Dejan de deducir quién va por su cuenta y usan lo que manda el servidor: `lib/screens/sites/alert_cover.dart`, `lib/screens/sites/case_panel.dart`, `lib/screens/sites/site_alerts_card.dart`, `lib/screens/admin/admin_data.dart`, `lib/screens/admin/alert_views.dart` y `lib/screens/admin/relief_contacts.dart`.

**Tiempos ya cambiados.** En la base real no hay ninguno (dos empresas, las dos con el de fábrica, y cero por sitio). Si al publicar alguna empresa lo tuviera distinto, se copia a cada uno de sus sitios como tiempo del supervisor (la mitad en las rojas, igual que hoy) y se anota en la bitácora.

**Lo que hoy pasa, contra lo que pasará.** La lista completa, botón por botón y cierre por cierre, salió de correr 239 situaciones en una base local con el código de hoy, no de leer el código: `diagnosticos/casos-rediseno-pr-226/botones-y-cierres.md`. Lo que cambia:

| Hoy (medido) | Queda |
|---|---|
| Una naranja les suena a monitoreo y administración a la vez a los 16 min, y una roja a los 8 | Monitoreo a los 16 y administración a los 36; en la roja, 8 y 18 (Isaac, 25 dic) |
| "Entendido", "Lo llamo", "Envío apoyo" y el "voy" de monitoreo callan a todos 15 min (8 en la roja) | Callan solo ese teléfono |
| Un texto, o convertir una novedad en incidente, deja la alerta sin subir nunca; un mensaje del guarda reinicia la cuenta | Nada de eso calla ni frena a nadie más |
| Quien iba a cubrir no llega o dice que no puede: administración de una vez, y solo el administrador la cierra. Lo mismo "Dijo que cubría y no ha llegado" al nacer | Sube un paso; administración 10 min después, o de una vez si ya iba con monitoreo. Sin otra alerta del puesto, nace en el primer paso. La sigue cerrando solo el administrador, también mientras va con monitoreo. **Isaac lo vio el 25 dic**, menos que "Dijo que cubría y no ha llegado" nazca en el primer paso: eso lo ve antes de fusionar |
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
| Supervisor o monitoreo | Quiere cerrar una en que falló quien iba | "Quien iba a cubrir no llegó, así que esta alerta la cierra el administrador. Usted puede mandar a otra persona." |
| Administrador | Pone una hora | "Le volverá a sonar a las 3:10. Lo más que puede esperar es una hora." |
| Administrador | En la ficha del sitio | "Roja: suena al supervisor de inmediato, a monitoreo a los 8 min y a usted a los 18." |
| Administrador | Pone 4 o 61 | "Este paso va de 5 a 60 minutos." (los números salen de la fila) |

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
| C17 | "No puedo llegar": lo mismo que no cumplir, con el motivo | `supabase/tests/quien_va_en_camino.sql` |
| C18 | Corre la hora por primera vez, con motivo: no suena a nadie, sigue en su paso y calla hasta la hora nueva, también si pasa de 45 minutos desde que lo mandaron. Sin motivo se rechaza. Adelantarla no gasta la vez | `supabase/tests/escalera_de_alertas.sql` |
| C19 | Cambian a quien va mientras la alerta no está sonando: queda la nueva y al primero le llega "Ya no vaya". La nueva llega antes: calla y la vez sigue sin gastar. Llega después y es la primera vez: calla hasta su hora y gasta la vez | `supabase/tests/quien_va_en_camino.sql` |
| C20 | A quien iba lo desactivan, le quitan el sitio o le cancelan el turno: al minuto vuelve a sonar y sube, y a él le llega el porqué | `supabase/tests/quien_va_en_camino.sql` |
| C21 | Llegó y a los 15 minutos sigue sin resolver: vuelve a sonar y sube. Que llegue otra persona no da 15 más | `supabase/tests/escalera_de_alertas.sql` |
| C22 | "Voy en camino" en un puesto vacío: se rechaza y dice qué tocar | `supabase/tests/escalera_de_alertas.sql` |
| C23 | Alguien atendía "El relevo no llegó" y el puesto queda vacío: suena de una vez; ese "voy" ya no la calla | `supabase/tests/escalera_de_alertas.sql` |
| C24 | Alguien va a cubrir a tiempo y otro reloj repite que el puesto sigue vacío: no suena ni abre otra alerta | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C25 | Una naranja pasa a roja: sigue en su paso, con los minutos de la roja contados desde que entró en él. Si alguien la lleva, no suena | `supabase/tests/escalera_de_alertas.sql` |
| C26 | Llamada que confirma en "Sin señales": hasta 60 minutos y con comentario; sin comentario, con más, o en otro tipo donde no aplica, se rechaza | `supabase/tests/escalera_de_alertas.sql` |
| C27 | El teléfono vuelve antes de llegar a administración: se cierra sola, y si se espera la respuesta del guarda, sigue abierta hasta tenerla. Si se calla otra vez antes de 30 minutos, sigue en su paso; después, empieza en el primero | `supabase/tests/la_causa_termino.sql` |
| C28 | El administrador cambia los minutos de un sitio: valen ahí y no en otro sitio de la empresa. Un tipo agregado después también los usa | `supabase/tests/escalera_de_alertas.sql` |
| C29 | Menos de 5 o más de 60, el supervisor, otra empresa, los del pánico, o escribir directo en la tabla: rechazado. Lo aceptado queda en la bitácora | `supabase/tests/escalera_de_alertas.sql` |
| C30 | La pantalla del sitio dice a los cuántos minutos le suena a cada uno y guarda el cambio | `test/escalera_de_alertas_test.dart` |
| C31 | El pánico, el SOS sin sitio y el SOS en ruta suenan igual que antes de este PR | `supabase/tests/escalera_de_alertas.sql` |
| C32 | Aparece una función que manda un aviso y no es la dueña ni está en la lista cerrada, que escribe el compromiso o `escalated`, o que lee el espejo: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C33 | Dos personas se comprometen en el mismo instante, o una justo cuando el reloj la sube: queda una sola persona y un solo paso, sin trabarse | `supabase/tests/dos_conexiones/compromiso_a_la_vez.sh` |
| C34 | Al publicar: las que alguien llevaba siguen con su persona y su hora; las pintadas de amarillo recuperan su color; las demás quedan en el paso que les toca | `supabase/tests/escalera_de_alertas.sql` |
| C35 | Una empresa con otro tiempo antes de publicar: sus sitios lo conservan | `supabase/tests/escalera_de_alertas.sql` |
| C36 | La app anterior dice "voy" sin hora: recibe los minutos del paso en que va | `supabase/tests/escalera_de_alertas.sql` |
| C37 | Los tableros cuentan como sin atender lo mismo que sigue sonando | `supabase/tests/escalera_de_alertas.sql` |
| C39 | "Guarda no responde", creada por la prueba: suena a los 0, 2 y 5; el administrador puede alargarla y no acortarla | `supabase/tests/escalera_de_alertas.sql` |
| C40 | Dos puestos, uno vacío y otro con guarda: "Puesto sin guarda". Se va el segundo: las dos pasan a "Sitio sin ningún guarda", siguen en su paso y con sus minutos, y suenan 0/8/18. Llega alguien a uno: esa termina y la otra vuelve a "Puesto sin guarda" | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C41 | Sitio de un solo puesto y vacío: "Sitio sin ningún guarda". Un puesto que a esa hora no pide guarda no abre alerta, y un guarda sin señales sigue contando como presente mientras tenga el puesto | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C42 | Se le agregan a la fila "Sitio sin ningún guarda" los pasos 0/2/5: suena así, y ninguna función cambió | `supabase/tests/escalera_de_alertas.sql` |
| C43 | El administrador cambia "todas las rojas" y "todas las naranjas" de un sitio: "Guarda no responde", "Supervisor sin actividad" (a los tres a la vez) y los avisos de configuración suenan a los mismos y a la misma hora | `supabase/tests/escalera_de_alertas.sql` |
| C44 | El supervisor cierra una roja con el puesto vacío: vuelve a los 30 minutos y le suena a monitoreo; si la cierran otra vez, a administración | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C45 | Un teléfono que reporta un momento cada 15 minutos, y un guarda que sale 9 minutos y entra 1: la alerta llega a monitoreo y a administración, también con el tiempo de reapertura del sitio en 6 | `supabase/tests/la_causa_termino.sql` |
| C46 | Ya en administración, corren la hora por segunda vez: vuelve a sonarle y ella decide. Poner más de 60 minutos se rechaza, también la primera vez | `supabase/tests/escalera_de_alertas.sql` |
| C47 | Con el supervisor y con monitoreo no sale "En manos del administrador" ni recibe número por subir; al llegar a administración, las dos cosas. Sin supervisor ni monitoreo que oigan, nace ahí. Un aviso de configuración, no | `supabase/tests/escalera_de_alertas.sql` |
| C48 | La causa termina con la alerta ya en administración: deja de contarse como vacío, pero sigue abierta hasta que una persona la cierre. Con número y sin haber llegado ahí, se cierra sola | `supabase/tests/la_causa_termino.sql` |
| C49 | Quien iba a cubrir está en el puesto: sale "Cubierto", no "volvió sola", y si hubo ausencia queda por decidir con su número | `supabase/tests/quien_va_en_camino.sql` |
| C50 | Dijo que cubría y no llegó, sin otra alerta del puesto: nace roja en el primer paso. Con otra abierta: sube esa y no nace una segunda. Con una del puesto cerrada por una persona: no nace ninguna y vuelve esa (C92) | `supabase/tests/quien_va_en_camino.sql` |
| C51 | Llegada por revisar: le suena al administrador una vez y no sube, tampoco si alguien toca "Entendido"; al supervisor le llega el aviso si quien llegó es un guarda. "Justificaciones repetidas": solo al administrador | `supabase/tests/escalera_de_alertas.sql` |
| C52 | A un guarda se le va la ubicación, el supervisor dice "voy" y el teléfono se calla: la de ubicación se cierra como hoy y la de "Sin señales" nace en el mismo paso, con la misma promesa y su hora. Lo mismo entre los tres hechos del guarda, en cualquier orden. Y un inicio de turno sin GPS que pasa a rojo: una sola alerta, mismo paso y misma promesa | `supabase/tests/la_causa_termino.sql` |
| C53 | Dos incidentes del mismo guarda en una noche, y dos avisos sin guarda en el mismo sitio: cada uno empieza en su primer paso | `supabase/tests/escalera_de_alertas.sql` |
| C54 | "Fuera del puesto" con alguien en camino pasa a "Puesto sin guarda": suena de una vez en el primer paso | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C55 | "Abrir caso" en el primer paso: recibe número y sigue sonando 0/8/18, sin pasar a administración | `supabase/tests/escalera_de_alertas.sql` |
| C56 | No coincide, sin comprobar, se repite, corte a mano, y corte a mano sin respuesta: pasan directo a administración desde cualquier paso, y el corte a mano lo cierra solo el administrador. Se quita uno de la fila: ese deja de pasar directo y ninguna función cambió | `supabase/tests/la_causa_termino.sql` |
| C57 | Un hecho nuevo sin decir de quién es el problema: la base lo rechaza. Cada hecho que existe tiene el valor de la tabla de este diseño, y las 58 formas de crear una alerta nacen con el dato de su dueño | `supabase/tests/escalera_de_alertas.sql` |
| C58 | "El relevo no llegó" va con monitoreo, el guarda que esperaba se va y el puesto queda vacío: sigue con monitoreo, no vuelve al supervisor. | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C59 | En administración, con un solo administrador que toca "Entendido": vuelve a sonarle antes de una hora | `supabase/tests/escalera_de_alertas.sql` |
| C60 | Cada botón y cada cierre de la lista "hoy contra después", con el rol que lo toca, da lo que dice la columna "Queda": quién puede, qué estado queda, si tiene número y a quién le suena | `supabase/tests/escalera_de_alertas.sql` |
| C61 | Beto no llega a las 18:00 y su alerta alcanza a administración. Pedro recibe el puesto: deja de sonar y queda por decidir. Pedro se va a las 2:00: alerta nueva, supervisor en el minuto 0, monitoreo a los 8, administración a los 18 | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C62 | "El relevo no llegó" y el supervisor decide que sigue el mismo guarda; horas después ese guarda se va: alerta nueva, desde el primer paso | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C63 | "No entregó el puesto", amarilla, a las 22:10, y a las 23:05 el puesto queda vacío: la roja suena 0/8/18 desde las 23:05 | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C64 | Pedro cubre con la alerta en monitoreo y se va a los 10 minutos: la nueva sigue con monitoreo. Se va a los 31: empieza en el primer paso | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C65 | Quien iba a cubrir no llegó y la alerta va con monitoreo: supervisor y monitoreo no la pueden cerrar y leen por qué; el administrador sí. Otro recibe el puesto: queda por decidir | `supabase/tests/quien_va_en_camino.sql` |
| C66 | Sitio sin puestos, faltan Beto y Pedro: dos alertas, cada una desde su minuto 0. Llega Beto: la suya termina y la de Pedro sigue sonando y sube a su hora | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C69 | Un guarda sale del sitio, se le va la ubicación y le vuelve estando afuera: "Fuera del puesto" nunca se cerró y sigue sonando. Lo mismo si lo que se va y vuelve es la señal: queda sonando la de fuera o la del puesto vacío | `supabase/tests/la_causa_termino.sql` |
| C70 | "Fuera del puesto" va con monitoreo y al guarda se le va la ubicación: la segunda nace con monitoreo y con los minutos de la primera; siguen siendo dos, y cerrar una no toca la otra | `supabase/tests/la_causa_termino.sql` |
| C71 | El mismo guarda en su turno siguiente, otro guarda, o el puesto de al lado: empiezan en el minuto 0. Una alerta del puesto sin puesto ni guarda anotados, también | `supabase/tests/escalera_de_alertas.sql` |
| C72 | Alguien va por un guarda sin señales y nace otra del mismo guarda: hereda quién va y su hora. Alguien va a cubrir un puesto y nace otra de otro puesto: suena | `supabase/tests/quien_va_en_camino.sql` |
| C73 | Quien iba a cubrir no llegó, otro recibe el puesto y se vacía antes de 30 minutos: la nueva hereda el paso y la cierran los de siempre; la anterior la cierra solo el administrador | `supabase/tests/quien_va_en_camino.sql` |
| C74 | Dos hechos vivos a la vez y termina uno, para cada tipo: ningún otro hecho vivo queda sin alerta, y da lo mismo que en la lista medida hoy | `supabase/tests/dos_hechos_a_la_vez.sql` |
| C75 | A Beto se le va la ubicación, el supervisor la justifica, la ubicación vuelve y 20 minutos después el teléfono se calla: "Sin señales" hereda el paso por `step_from`, su detalle no dice que la justificación venció y en Justificaciones no sale como reaparecida | `supabase/tests/la_causa_termino.sql` |
| C76 | Segunda hora a las 2:30 con promesa de las 2:40, pedida por quien va, por el supervisor, por monitoreo y por administración: en los cuatro vuelve a su color, sube un paso y suena de una vez, no a las 2:40. Quien va, y el supervisor si ya va con monitoreo, no pueden decidir esperarlo, y pedirlo otra vez no sube un paso más; monitoreo y administración sí pueden | `supabase/tests/quien_va_en_camino.sql` |
| C77 | A quien va lo mandó el supervisor (y lo mismo la administración). Monitoreo intenta cambiarlo: antes de correr la hora y con la primera hora corrida, se rechaza; desde que suena por la segunda, se acepta sin confirmar y al primero le llega "Ya no vaya"; si ya decidieron esperarlo, se rechaza otra vez | `supabase/tests/quien_va_en_camino.sql` |
| C78 | Deciden esperarlo hasta las 3:10: calla hasta esa hora. No llega: suena y sube. Pide otra: suena y sube. Llega mientras nadie había decidido: vale su llegada | `supabase/tests/quien_va_en_camino.sql` |
| C79 | Dos personas se turnan para correr la hora en la misma alerta, o la alerta se cierra y vuelve, o nace otra del mismo puesto antes de 30 minutos: sigue siendo una sola vez | `supabase/tests/escalera_de_alertas.sql` |
| C80 | "Me atraso" sin señal: la pantalla dice que no ha salido. Entra antes de la hora, cuenta; entra cuando ya sonó, no calla y queda como pedido; entra cuando ya mandaron a otro, no cuenta y se le dice; entra dos veces, vale una. Después de "Me atraso" toca "No puedo llegar" sin señal: salen en ese orden y vale el último | `supabase/tests/quien_va_en_camino.sql` y `test/me_atraso_test.dart` |
| C81 | Corre la hora sin alerta abierta y después nace la del puesto: nace con la vez gastada. La segunda sin ninguna alerta, ni abierta ni cerrada con el puesto vacío: nace "Dijo que cubría y no ha llegado" en su primer paso | `supabase/tests/quien_va_en_camino.sql` |
| C82 | La app anterior: "No puedo llegar" y "Llegué" dan lo mismo que hoy; volver a elegir a la misma persona corre la hora una vez, callada, y la segunda le suena al paso siguiente, sin error en esa pantalla | `supabase/tests/quien_va_en_camino.sql` |
| C83 | Le dicen "Ya no vaya" por cada una de las tres causas (va otro, el puesto ya tiene guarda, se quedó sin sitio): la notificación y la tarjeta dicen el mismo texto, con a quién llamar. Ninguna otra función escribe ese texto | `supabase/tests/quien_va_en_camino.sql` y `supabase/tests/una_regla_un_dueno.sql` |
| C84 | La tarjeta en la pantalla: con supervisor, el botón marca su número, también sin internet; sin supervisor o sin teléfono, dice administración y no hay botón; a un administrador no le dice que llame. La cierra, también sin señal, y no vuelve a salir ni en otro teléfono; lo mandan a otro puesto o recibe uno, y desaparece | `test/me_atraso_test.dart` y `supabase/tests/quien_va_en_camino.sql` |
| C85 | Con la vez ya usada y mientras la alerta no está sonando, cambian a [Persona A] por [Persona B], que llega más tarde: va [Persona B], a [Persona A] le llega "Ya no vaya", y la alerta sube un paso y suena con el mensaje que nombra a las dos. Deciden esperarla: calla hasta su hora. Nadie decide y llega: vale. Nadie decide y no llega: queda como que no llegó | `supabase/tests/quien_va_en_camino.sql` |
| C86 | [Persona A] no llega, o avisa que no puede, y mandan a [Persona B] más tarde, con la vez usada y sin usar: calla hasta la hora de [Persona B], la alerta sigue en el paso al que subió y la vez queda como estaba | `supabase/tests/quien_va_en_camino.sql` |
| C87 | El supervisor alterna a dos personas, cada una más tarde que la otra: al segundo cambio le suena a monitoreo, y si monitoreo hace lo mismo, a administración | `supabase/tests/escalera_de_alertas.sql` |
| C88 | Los mensajes que dicen quién decide: con la alerta en supervisor dicen "monitoreo"; en monitoreo, "la administración"; en un sitio donde monitoreo no puede oír, "la administración" | `supabase/tests/quien_va_en_camino.sql` |
| C89 | Cerrada y sin nadie en camino: vuelve a los 30 minutos del cierre, ni antes ni después, en el paso siguiente y con su mensaje. Cerrada después de la segunda hora y antes de que alguien decida: igual, a los 30 | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C90 | Cerrada sin nadie en camino y, en el minuto 29, mandan a alguien que llega 45 después: no suena en el 30; no llega y vuelve a su hora. Con alguien que llega en 5: vuelve a los 5, no a los 30 | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C91 | Cerrada con alguien en camino, que llega y recibe: no vuelve. Se va a los 10 minutos: sigue en el paso y con la vez como estaba. Se va a las 5 horas: empieza de cero | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C92 | La cierran un minuto antes de la hora prometida y no llega: vuelve a esa hora, una sola, sube un paso y dice quién la había cerrado. No nace "Dijo que cubría y no ha llegado". Los tiempos del ejemplo del peor caso, minuto a minuto | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C93 | Cerrada y quien va avisa que no puede; lo desactivan; lo quitan del sitio: en los tres vuelve en ese momento y sube un paso | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C94 | Cerrada y corren la hora por primera vez, quien va y quien lo mandó: sigue callada hasta la hora nueva, aunque ya pasaran 30 minutos del cierre. No llega: vuelve | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C95 | Cerrada con la vez ya usada (antes o después de cerrarla) y piden otra hora, los cuatro que pueden pedirla: vuelve en ese momento y sube un paso. Lo repiten un minuto antes de cada hora: a administración le suena dentro del máximo | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C96 | Cerrada y lo cambian por alguien que llega antes: callada hasta esa hora y la vez sin gastar. Más tarde con la vez sin usar: callada hasta su hora y la vez gastada. Al primero, "Ya no vaya" | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C97 | Cerrada, con la vez usada, y lo cambian por alguien que llega más tarde: va el nuevo, al primero le llega "Ya no vaya", y vuelve en ese momento y sube un paso. Alternando a dos personas con la alerta cerrada: a administración le suena dentro del máximo | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C98 | Con una cerrada y alguien en camino a tiempo nace otra del mismo puesto: queda callada hasta la misma hora, en el mismo paso y con la vez como estaba. Sin nadie en camino: suena en el paso heredado | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C67 | El sitio tarda 60 minutos en volver a abrir una cerrada: vuelve a los 60 y sigue con los minutos que llevaba | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C68 | "Sin señales" llegó a administración y el teléfono volvió; la alerta sigue abierta para que alguien la cierre. Se calla otra vez a los 10 minutos: suena esa misma. Se calla cinco horas después: alerta nueva, desde el primer paso | `supabase/tests/la_causa_termino.sql` |
| C38 | De punta a punta en pantalla: supervisor, monitoreo y administrador ven quién va, hasta qué hora y qué pasó | `e2e/simulacro.js` |

## Fuera de este diseño

- "Aplazar" (con los 0/2/5 de "sitio sin ningún guarda"), "guarda sin turno" y "supervisor que se va sin relevo": cada uno será una fila o un cambio de números cuando se construya. Quien aplaza también da nombre y hora.
- Detectar un hecho nuevo. La fila dice cómo suena; alguien tiene que crear la alerta. Ese detector se escribe una vez y no toca la escalera.
- Juntar en una sola función todo lo que abre y cierra alertas de un puesto, y el texto de "Por decidir": van en el PR siguiente. Mientras tanto, dos puestos vacíos del mismo sitio siguen siendo dos alertas, como hoy.
