# Diseño: apagar o cambiar las rondas con una en curso

Contrato de rondas v1.2: R1, R2, R4, R5, R7, R8 y R10. Un solo tema: qué pasa con una ronda abierta cuando algo cambia a su alrededor. Sigue a `docs/disenos/ronda-completa.md`.

Es un rediseño. Las dos versiones anteriores cayeron por la misma causa: contestaban "de quién es la ronda" en varios lugares y con el dato de **ahora**. Esta lo contesta una vez, para **la hora que se pregunte**.

**Va después de la parte 1 del PR 224** (`docs/disenos/estancias-en-el-puesto.md`), que guarda quién estuvo en cada puesto, desde cuándo y hasta cuándo. Es justo el dato que falta aquí. Deducirlo otra vez en las rondas sería la copia que ese PR viene a quitar. No se programa antes de que esa parte esté en `app-login`.

## Causa raíz
**Qué pasa.** Beto lleva 1 de 3 puntos. Alguien apaga las rondas, cambia entre foto y QR, pasa a una ronda por puesto o cambia el horario de fijo a al azar. La ronda se **cancela sin alerta** y a Beto le desaparece. También se borra si Beto entrega, si le cierran el turno o si quitan el puesto. Todo eso sirve para tapar una ronda sin hacer.

**Por qué.** Nace en SQL. **Ninguna función dice, para una ronda y una hora, si sigue viva, de quién es y a dónde va su aviso.** Cada una lo contesta a su manera:
- Si sigue viva, en cuatro lugares: `public.save_patrol_settings`, `private.patrol_tick` (dos reglas distintas), `public.set_company_module` y `private.trg_site_post_deactivate`.
- De quién es, en cuatro: un `update` dentro de `private.patrol_tick`, el disparador `private.trg_patrol_inherit`, `private.photo_duty` en sitios de una sola ronda y `private.patrol_people` por puesto. Todas miran quién está **ahora**, aunque la ronda ya haya vencido.
- Cómo se hace, con los ajustes de hoy del sitio y no con los de la ronda (`public.patrol_guard_state`).

**Qué más sale de la misma causa:**
- Con un relevo de dos minutos, la ronda de todo el sitio se borra si el reloj pasa en ese hueco; si no pasa, el recordatorio y la alerta van a nombre de quien ya se fue (R1).
- Una ronda vencida que espera al teléfono de Beto se borra, o se le carga a quien recibió después.
- Beto se va caminando sin entregar y suenan dos alertas por lo mismo (R10).
- A un guarda con más de 14 horas y sin turno cargado se le acaban las rondas por puesto sin que nadie lo sepa, y las de todo el sitio no.
- Una vencida en espera impide hasta 12 horas que nazca la del otro modo.

## Función dueña de la regla
- Para una ronda y una hora, si sigue viva, de quién es, desde cuándo, hasta qué hora y a dónde va su aviso: `private.patrol_round_owner`
- Quién tenía o cubría un puesto a una hora: `private.post_people_at`

## Lo que decidió Isaac
El 26 de diciembre, en el chat del proyecto:
- Apagar las rondas con una a medias: **"Termina, y si falta algo avisa"**. El cambio vale desde la ronda siguiente. Si Beto no la completa, suena "Ronda incompleta" como siempre y dice quién apagó las rondas. La tarjeta decía también que cambiar entre foto y QR hoy la borra.
- Si una ronda a medias avisa siempre, aunque Beto entregue el puesto: **"Sí, avisa siempre"**. Si entrega sin terminar o quitan su puesto, suena "Ronda incompleta". Si el puesto quedó solo, va en esa alerta. Solo apagar el sitio o el módulo la cancela.
- A quién le pasa la ronda única del sitio si Beto se va a la mitad: **"A quien quede en el sitio"**. Si Pedro recibe Garita, la termina Pedro. Si nadie recibe y Juan está en Patio, le aparece y le avisa a Juan. Si no queda nadie, va en "Puesto sin guarda". Con ronda por puesto, nunca pasa a otro puesto.
- Si a quien cubre también le tocan las rondas: **"Sí, mientras esté cubriendo"**. Si el turno termina, el relevo no llega y Sahir se queda, le siguen tocando hasta que alguien reciba.
- **"Quien quita las rondas le debe salir un mensaje del sistema que alguien está realizando esa ronda."**

## Cómo decide
`private.patrol_round_owner(ronda, hora)` mira solo la ronda y quién tenía o cubría cada puesto a esa hora. **No mira los ajustes de rondas ni quién está ahora**, así que contesta lo mismo sin importar cuándo ni en qué orden se le pregunte. Si la hora es después de vencer, contesta la de vencer: una ronda vencida ya no cambia de manos.

**1. ¿Sigue viva?** Sí, salvo que el sitio o el módulo de rondas de la empresa estén apagados (R5). Nada más la cancela.

**2. ¿De quién es?** Toda ronda tiene **un puesto de origen**, que se anota al nacer: en las rondas por puesto, ese puesto; en la de todo el sitio, el del guarda para quien nació. A la hora preguntada es de:
1. quien **cubre** el puesto de origen;
2. si nadie lo cubre, quien lo **tiene**;
3. si no hay nadie, y solo en la de todo el sitio, alguien que esté en otro puesto del sitio: el guarda para quien nació o, si ya no está, el que lleve más tiempo;
4. si no, de nadie.

**3. ¿A dónde va el aviso si vence sin terminar?** Se mira el puesto de quien la tenía al vencer, o el de origen si no era de nadie:
- **Ese puesto quedó vacío antes de vencer y su alerta "Puesto sin guarda" sigue abierta:** se anota en la historia de esa alerta y no suena otra, tampoco "Ronda no hecha" en el teléfono de quien la tenía. Desde cuándo está vacío lo dice `private.post_empty`, y cuál es su alerta, `private.post_empty_case`: ya son las dueñas, y ya saben de quien se va sin entregar. Si esa alerta está por salir en ese minuto, la ronda espera a la vuelta siguiente del reloj.
- **En cualquier otro caso:** suena la alerta de la ronda, como hoy, a nombre de quien la tenía al vencer.
- **El teléfono de quien la tenía está "Sin señales":** espera, como hoy, hasta 12 horas.

Todo lo demás le pregunta: la alerta, la alarma del guarda, el nombre en el aviso a quien cambia los ajustes y la cancelación. Quién tenía o cubría un puesto a una hora lo contesta `private.post_people_at`, la única que lee las estancias. **Quien cubre cuenta desde la hora en que empieza lo que cubre, aunque llegue antes, y hasta que termina su estancia.** Si Sahir llega a las 5:00 para el turno de las 6:00, hasta las 6:00 el puesto es de Beto. Si el turno termina y el relevo no llega, Sahir sigue ahí y la ronda sigue siendo suya. Si se fue callado, lo sabe `private.post_empty`. Esa regla vive ahí y en ningún otro lugar. Es general: el paso 2 del PR 224 la reutiliza para la alarma y la tarjeta, así no nacen dos.

**De quién es, quién la ve y a quién se le recuerda.** La dueña da **un** nombre: el de la alerta y el de "Ronda no hecha". Verla y recordarla es más ancho, porque en un puesto puede haber dos: Sahir cubre y Beto sigue ahí. **"Toca la ronda" y el recordatorio van a todos los que tienen o cubren el puesto de origen a esa hora**, según `private.post_people_at`, una vez a cada uno, por puesto y en la de todo el sitio. Si en ese puesto no hay nadie, a quien diga la dueña. Si Sahir se va callado, a Beto le sigue llegando y la puede terminar.

**"Tener" no es "estar ahí".** La ronda es de quien responde por el puesto. Si Beto sale a la calle a hacerla, sigue siendo suya y la puede leer; si se fue, lo dice la alerta del puesto.

## Qué pasa si
Beto tiene Garita y una ronda de 2:00 a 2:30 a medias. Juan tiene Patio.

| Qué pasa a las 2:10 | Ronda por puesto (Garita) | Ronda de todo el sitio | Si vence sin terminar, dónde sale la ronda (una sola vez) |
|---|---|---|---|
| Entrega y Pedro recibe a las 2:12 | De nadie dos minutos; después, de Pedro | De Juan dos minutos; después, de Pedro | Ronda, a nombre de Pedro |
| Pedro recibe sin que Beto entregue | De Pedro | De Pedro | Ronda, a nombre de Pedro |
| Entrega y nadie recibe; Juan sigue en Patio | De nadie | De Juan | Por puesto: "Puesto sin guarda". Sitio: ronda, a nombre de Juan |
| Entrega y no queda nadie en el sitio | De nadie | De nadie | "Puesto sin guarda" |
| Juan pasa de Patio a Garita | De Juan | De Juan | Ronda, a nombre de Juan |
| Beto pasa a un tercer puesto, libre, y nadie recibe Garita | De nadie | De Beto, que sigue en el sitio | Por puesto: "Puesto sin guarda". Sitio: ronda, a nombre de Beto |
| Se va caminando sin entregar | De Beto | De Beto | "Puesto sin guarda" |
| La administración le cierra el turno, desactivan su cuenta o el sistema libera el puesto | Igual que si entregara | Igual que si entregara | Igual que si entregara |
| Sahir llega a cubrir Garita | De Sahir | De Sahir | Ronda, a nombre de Sahir |
| Sahir llega a cubrir, pero el turno que cubre empieza a las 3:00 | De Beto | De Beto | Ronda, a nombre de Beto |
| A las 2:10 termina el turno que Sahir cubría y se queda esperando al relevo | De Sahir | De Sahir | Ronda, a nombre de Sahir |
| A las 2:10 termina el turno que Sahir cubría y se fue callado | De Sahir | De Sahir | "Puesto sin guarda" |
| Sahir cubría, se fue callado y Beto sigue en Garita sin haber entregado | De Sahir; Beto la ve, le llegan los avisos y la puede terminar | Igual | Ronda, a nombre de Sahir |
| Cancelan el turno que Sahir está cubriendo, y él sigue ahí | De Sahir | De Sahir | Ronda, a nombre de Sahir |
| Eva tiene Portón y llega a cubrir Garita | Las dos son de Eva: ve primero la que vence antes | De Eva | Ronda, a nombre de Eva: una por cada una que quede sin terminar |
| Sahir deja de cubrir y nadie llega | De nadie, o de quien aún lo tenga | De Juan | Por puesto: "Puesto sin guarda". Sitio: ronda, a nombre de Juan |
| Llega Ana a un tercer puesto | No cambia | No cambia | Ronda, a nombre de Beto |
| Su teléfono queda sin señal | De Beto | De Beto | "Sin señales", con la ronda en espera |
| Quitan Garita, ya sin nadie | De nadie | De Juan, o de nadie | Ronda: un puesto quitado ya no tiene la suya |
| Apagan las rondas, o cambian foto por QR, modo u horario | De Beto, sigue como empezó | Igual | Ronda, a nombre de Beto; si las apagaron, dice quién |
| Apagan el sitio o el módulo | Se cancela | Se cancela | Ninguna |
| Cualquiera de estas, pero a las 2:31 | De Beto | De Beto | Ronda, a nombre de Beto |

"Puesto sin guarda" puede sonar además de la ronda cuando son dos hechos: Beto dejó Garita sola, y a Juan, que seguía en el sitio, se le pasó la ronda.

**Cerraron "Puesto sin guarda" antes de juzgar la ronda, o el puesto ya no la pide:** suena la de la ronda. Nunca quedan las dos calladas (H13).

**Puesto fuera de horario:** no nace una ronda para un puesto que no pide guarda ahora o no lo pedirá al vencer. En uno contratado hasta las 6:00 PM no nace a las 5:50 ni a las 6:05. Un puesto de 24 horas pide guarda siempre, con o sin turnos cargados.

**Comprobado con un prototipo** en base local, sobre las estancias del PR 224: 13 situaciones, por puesto y por sitio, dan el dueño, el plazo y el lugar del aviso de esta sección; y quien cubre, antes y después de su turno, da lo que dice la tabla. Faltan para quién nace, "Sin señales", quitar el puesto y apagar: van en C7, C8 y C21.

## Lo demás del cambio
**La ronda guarda cómo se hace.** Al nacer, el mismo disparador que anota sus puntos anota si es con foto o con QR y su puesto de origen. El teléfono y los avisos leen eso.

**`private.patrol_my_round`** da la ronda en curso de quien pregunta, sin mirar los ajustes: primero las suyas según la dueña; si no tiene, la del puesto que tiene o cubre; y después, la de todo el sitio, que ven todos sus guardas, como hoy. **Si tiene dos** (Eva tiene Portón y cubre Garita), la que vence primero, y al terminarla aparece la otra. Entre una en plazo y otra vencida, la que está en plazo.

**Para quién nace.** Por puesto, para quien lo cubre o lo tiene. La de todo el sitio, para quien entró de último, como hoy, pero solo entre los que están en un puesto que pide guarda ahora y también al vencer (`private.post_needs_guard`): si Garita cierra a las 6:00 PM y Patio es de 24 horas, desde las 5:30 nace para Juan, de Patio. En los dos casos, no nace si el puesto está solo según `private.post_empty`. **Desde cuándo se cuenta** no cambia: en la de todo el sitio, lo último entre la ronda anterior y la entrada de esa persona; por puesto, la ronda anterior del puesto.

**Quien la recibe con poco tiempo.** Si a la hora de vencer es de alguien que la tiene desde hace menos de 10 minutos, vence 10 minutos después de que le pasó. Una sola vez, y se decide **solo al vencer**, así que no depende de cuándo pase el reloj. La dueña contesta esa hora y el teléfono muestra la suya: Pedro recibe a las 2:27 y ve 10 minutos, no 3. Hoy esto lo hace un disparador dentro del acta de recibir; pasa al reloj, que lo anota al vencer. Recibir un puesto ya no toca las rondas ni puede fallar o esperar por ellas. Una lectura se acepta hasta 5 minutos después de vencer y el reloj corre cada 5, así que nadie pierde lo que lea mientras tanto.

**Un recordatorio a cada persona.** Hoy es uno por ronda. La ronda anota a quiénes ya les salió (`reminded_to`, una lista): si llega otro al puesto, o la ronda pasa a otro, sale uno para esa persona y no se repite a las demás.

**No se enciman dos rondas por cambiar de modo.** No nace ninguna del modo nuevo mientras haya en el sitio una del anterior **en plazo**. Una vencida en espera no detiene a nadie: el índice `patrol_rounds_one_open_zone_uq` y `private.patrol_schedule_one` cuentan una abierta por sitio, **modo** y puesto.

**Quién las apagó.** Al apagar, las rondas en curso **que no han vencido** anotan quién y a qué hora, y si vence incompleta la alerta lo dice. Si las vuelven a encender, lo anotado se queda; si las apagan otra vez, vale la última.

**El aviso a quien cambia.** Antes de apagar, cambiar entre foto y QR, cambiar el modo o cambiar entre fijo y al azar, la app pregunta qué rondas hay en curso y muestra el aviso, con "Volver" y el botón de lo que va a hacer. No impide hacerlo. Si la pregunta falla por falta de señal, no cambia nada y lo dice. Los demás ajustes no avisan: tampoco cancelaban.

## Qué se borra
- `public.save_patrol_settings`: su regla de cuándo reiniciar y su cancelación.
- `private.patrol_tick`: sus dos cancelaciones, su plazo de 15 minutos y su `update` que cambia a quién le toca.
- `public.set_company_module`: su cancelación de rondas.
- `private.trg_site_post_deactivate`: su cancelación.
- `private.trg_patrol_inherit`: completo, con su disparador en `public.post_handovers`.
- `private.patrol_schedule_one`: su lectura de `photo_duty`.
- `public.patrol_guard_state`: su salida temprana con las rondas apagadas y sus tres búsquedas de la ronda.
- `lib/screens/sites/patrol.dart`: las tres frases que dicen "se cancela sin alerta".

## Qué más cambia
- `public.patrol_rounds`: columnas `method`, `home_post`, `off_by`, `off_at` y `reminded_to` (lista de personas), y el índice `patrol_rounds_one_open_zone_uq` con el modo. `guard_id` queda como para quién nació hasta que se cierra; al cerrar se anota de quién era.
- `private.patrol_void`: nueva; escribe la cancelación de las que la dueña diga. La llaman `private.patrol_tick` y `public.set_company_module`.
- `private.patrol_my_round`: nueva.
- `private.patrol_people`: le pregunta a `private.post_people_at` en vez de deducirlo. `private.patrol_my_post` y `private.patrol_can_scan` siguen preguntándole.
- `private.trg_patrol_round_points`: anota también `method` y `home_post`.
- `private.patrol_schedule`: espera a que cierre la del modo anterior.
- `private.patrol_notify`: avisa a los del puesto de origen según `private.post_people_at` o, si no hay nadie, a quien diga la dueña.
- `private.patrol_open_rounds`, `private.patrol_alarm_missed` y `private.patrol_missed_alert`: le preguntan a la dueña. La alarma "Ronda no hecha" no le suena a quien ya no tenía la ronda.
- `private.patrol_my_missed`: cuenta "dos seguidas" solo por alertas de ronda.
- `public.post_stays`: solo se lee.
- `lib/screens/sites/patrol.dart` y `lib/widgets/aviso_ronda_en_curso.dart`: el aviso al apagar o cambiar, y la tarjeta que dice que la ronda sigue.
- `supabase/tests/una_regla_un_dueno.sql`: la dueña, y en la regla R20 del PR 224, que `private.post_people_at` puede leer las estancias. Las pruebas de rondas que esperan la cancelación, con la regla nueva.
- `docs/guarda-y-rondas.md`, `docs/mapa-de-pantallas.md`, `docs/disenos/vista-editar-recorridos.md`.
- Las funciones nuevas del esquema `private` no las puede llamar nadie desde fuera.

`public.patrol_scan` y `public.patrol_photo` no cambian: ya reciben la lectura con las rondas apagadas. `public.site_rounds` ya muestra la ronda en curso con las rondas apagadas.

## La vista 3D
La lleva otro hilo, y este PR no toca `lib/vista/`. Su frase "La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio." deja de ser verdad. **Este PR no se fusiona hasta que ese hilo tenga listo el cambio**, con el mismo aviso, para publicar los dos seguidos.

## Mensajes que ve cada rol
El aviso a quien cambia tiene un título según cómo está la ronda, un renglón de estado y uno del cambio.

| Cómo está la ronda | Título | Renglón de estado |
|---|---|---|
| Beto la está haciendo | "Beto está haciendo una ronda" | "Lleva 1 de 3 puntos y la termina como empezó, con foto. Si le falta alguno, se avisará." |
| En plazo, sin guarda en ese momento | "Hay una ronda en curso en Garita, sin guarda en este momento" | "Lleva 1 de 3 puntos. Quien reciba el puesto la termina como empezó, con foto. Si falta alguno, se avisará." |
| Ya venció y espera al teléfono | "La ronda de Beto aún no se cierra" | "Ya venció, con 1 de 3 puntos. Se revisará cuando su teléfono vuelva a reportar. Si falta alguno, se avisará." |
| Varias a la vez | "Hay 2 rondas en curso" | "Garita: Beto, 1 de 3 puntos", "Patio: Juan, 2 de 2 puntos", "Terminan como empezaron. Si a alguna le falta un punto, se avisará." |

| Qué cambia | Renglón del cambio | Botones |
|---|---|---|
| Apagar | "No saldrán rondas nuevas. Si esta queda incompleta, el aviso dirá que usted las apagó." Si todas ya vencieron, solo la primera frase | "Volver" y "Apagar" |
| Foto o QR | "La siguiente ya sale con QR." (o "con foto.") | "Volver" y "Cambiar" |
| Por puesto, o una sola | "Las rondas por puesto empiezan cuando esta termine." (o "La ronda única empieza cuando estas terminen.") | "Volver" y "Cambiar" |
| Fijo o al azar | "El horario nuevo vale desde la ronda siguiente." | "Volver" y "Cambiar" |

| Quién | Cuándo | Qué ve |
|---|---|---|
| Administración o supervisor del sitio | No hay señal al preguntar | "No se pudo guardar. Revise la señal e intente otra vez." |
| Los mismos | Tarjeta del sitio, apagadas con una en curso | "Apagadas · termina la ronda en curso (1 de 3)" |
| Guarda | Apagan o cambian a media ronda | Nada cambia: sigue con su ronda, sus puntos y su cámara o su QR |
| Guarda a quien le pasa la ronda, por puesto o de todo el sitio | Beto se fue a media ronda | La ve en su lista con lo que falta. El recordatorio de hoy le llega a él: a mitad del plazo, o en la vuelta siguiente del reloj si esa mitad ya pasó |
| Supervisor, monitoreo y administración | Vence incompleta tras apagar | "Ronda incompleta", "Ronda de 2:00 PM a 2:30 PM · 1 de 3 puntos · faltan: Patio, Bodega · Josselyn apagó las rondas a las 2:10 PM" |
| Los mismos | Beto se fue sin terminar y Juan recibió | "Ronda incompleta", a nombre de Juan, "… 1 de 3 puntos · faltan: Patio, Bodega · escanearon: Beto 1 · relevo: Juan recibió 2:12 PM" |
| Los mismos | Beto se fue antes de vencer y "Puesto sin guarda" sigue abierta | No suena otra. En la historia de esa alerta: "Ronda de 2:00 PM a 2:30 PM sin terminar: 1 de 3 puntos · faltan: Patio, Bodega · escanearon: Beto 1" |
| Los mismos | Igual, pero sin esa alerta abierta | "Ronda incompleta", "… 1 de 3 puntos · faltan: Patio, Bodega · escanearon: Beto 1 · nadie tenía el puesto al vencer" |

## Decidido por Claude
Se le muestran a Isaac antes de fusionar. Las tres primeras cambian a quién le suena algo y necesitan su sí:
- En sitios de una sola ronda, si el puesto de quien entró de último ya está por cerrar, la ronda nace para otro guarda cuyo puesto siga abierto.
- Un guarda que sigue en su puesto pasadas las 14 horas, sin turno cargado, sigue recibiendo rondas por puesto. En sitios de una sola ronda ya es así.
- Si quien cubría se fue callado y Beto sigue en el puesto, los avisos le llegan a Beto, y la alerta sale a nombre de quien cubría.
- No nace una ronda con el puesto fuera de horario o solo, ni una que vencería fuera de horario.
- Lo que Isaac decidió para apagar y para foto o QR se aplica igual al modo por puesto y al horario fijo o al azar: hoy los cuatro cancelan en la misma línea.
- El nombre de quien apagó sale en la alerta; el de quien cambió lo demás queda en la bitácora, como hoy.
- Al cambiar el modo, las rondas nuevas esperan a que cierre la que está en plazo.

## Límites
- La estancia usa la hora en que el hecho **entró** a la base. Si Pedro recibe sin señal a las 2:12 y su acta entra a las 2:40, a la hora de vencer el puesto figura vacío. Es como cuenta hoy; se corrige en el paso 2 del PR 224.
- Quien cubría y se fue callado conserva la ronda en curso, igual que quien se va sin entregar. Si el puesto quedó solo, no nacen otras, porque `private.post_empty` lo sabe, y la que tenía se anota en la alerta del puesto. Si Beto sigue ahí, siguen naciendo y Beto las ve y recibe sus avisos; la que quede sin hacer sale a nombre de quien cubría hasta que termine su estancia.
- Si alguien se va caminando en los últimos minutos del plazo, la roja del puesto tarda 10 minutos y la ronda se juzga a los 5: salen las dos. No se retrasa la ronda por eso; C8 lo admite como única excepción.
- Un guarda que marcó "Llegué" en dos sitios figura en los dos, como hoy, y le tocan las rondas de los dos.

## Lo que no entra aquí
- Cambiar entre "Validar GPS" y "Solo registrar" vale de inmediato para la ronda en curso, como hoy.
- A quién se le cuenta una lectura hecha sin señal justo antes de un relevo (`private.patrol_round_for`): está anotado para el paso 2 del PR 224.
- Las fotos al azar siguen con `private.photo_duty`: también son del paso 2.

## Publicación con gente adentro
Una migración, después de la parte 1 del PR 224. Toma `public.patrol_rounds` y `public.post_handovers` como aquella: espera poco, suelta y vuelve a intentar. A las rondas en curso les anota el método de su sitio y, como puesto de origen, el suyo, el que su guarda tiene en ese momento o, si ya no tiene ninguno, el último que recibió en ese sitio; las cerradas quedan sin ellos. No cambia alertas abiertas ni pánico. La app instalada del guarda sigue sirviendo. El aviso necesita la web o el APK nuevos; con la app vieja, la ronda tampoco se cancela.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Lee A; apagan; el guarda la sigue viendo, lee B y C: hecha, sin alerta. No nace otra. Por puesto y por sitio. Con el código de antes se cancela | `supabase/tests/apagar_con_ronda.sql` |
| C2 | Lee A; apagan; vence: "Ronda incompleta", 1 de 3, con quién las apagó y a qué hora. Sin leer nada: "Ronda no hecha" | `supabase/tests/apagar_con_ronda.sql` |
| C3 | Apagan y vuelven a encender a media ronda: es la misma, no nace otra al lado, y si vence incompleta dice quién las apagó. Apagan dos veces: la última. Apagan una ya vencida que espera: no lo dice | `supabase/tests/apagar_con_ronda.sql` |
| C4 | Cambian de foto a QR y al revés: la termina como empezó, sus avisos lo dicen así y cuenta. La siguiente sale con lo nuevo | `supabase/tests/apagar_con_ronda.sql` |
| C5 | De una sola a por puesto, y al revés: la que está en curso se termina; las nuevas nacen cuando cierra. Con una vencida en espera nacen todas, también la de "Todo el sitio" | `supabase/tests/apagar_con_ronda.sql` |
| C6 | De fijo a al azar y al revés: la ronda en curso sigue | `supabase/tests/apagar_con_ronda.sql` |
| C7 | **Cada fila de "Qué pasa si"**, por puesto y por sitio: de quién es antes, durante y al vencer, a quién le llega el recordatorio, y que la ronda salga una sola vez, donde dice la tabla. Quien cubre: llega antes, se queda esperando al relevo, se va callado y le cancelan el turno. Sahir se va callado con Beto en Garita, con el turno en curso y ya terminado: Beto ve la ronda, la termina y cuenta. Si se anotó en "Puesto sin guarda", a nadie le suena "Ronda no hecha" | `supabase/tests/apagar_con_ronda.sql` |
| C8 | **Todos los órdenes:** un guion arma las combinaciones de hasta tres hechos (recibir, entregar, cambiar de puesto, cerrar el turno, liberar, llegar a cubrir, dejar de cubrir, irse sin entregar) antes y después de vencer, con el reloj pasando en cada minuto posible. Siempre: a lo sumo un dueño, que tenía o cubría un puesto a esa hora; el aviso de la ronda sale una sola vez, salvo quien se va caminando justo antes de vencer (Límites); y preguntar después da el mismo dueño y el mismo plazo | `supabase/tests/apagar_con_ronda.sql` |
| C9 | Cierran "Puesto sin guarda" antes de juzgar la ronda, o ese puesto no la pide: suena la de la ronda. Vuelve a rojo la del puesto: lo anotado en su historia sigue ahí | `supabase/tests/apagar_con_ronda.sql` |
| C10 | Beto entrega tres minutos antes de vencer: una sola alerta, la del puesto. Entrega un minuto después de vencer: suena la de la ronda, y la del puesto por su lado | `supabase/tests/apagar_con_ronda.sql` |
| C11 | Vencida y en espera por "Sin señales"; después liberan el puesto o lo recibe Juan: no se cancela, no se alarga, no pasa a Juan, y se juzga al volver el teléfono o a las 12 horas | `supabase/tests/apagar_con_ronda.sql` |
| C12 | Apagan el módulo o el sitio: se cancela, sin alerta; el módulo de una empresa no toca las rondas de otra | `supabase/tests/apagar_con_ronda.sql` |
| C13 | Apagadas y con una ronda ya no hecha: el guarda conserva su aviso hasta que se cierre la alerta | `supabase/tests/apagar_con_ronda.sql` |
| C14 | Guardar solo cada cuánto, plazo o GPS no toca la ronda en curso ni anota que las apagaron | `supabase/tests/apagar_con_ronda.sql` |
| C15 | Falla si otra función cancela rondas, escribe o deduce de quién es una, o lee las estancias para rondas sin pasar por `private.post_people_at`. Única excepción nombrada: `private.patrol_round_for`, que decide a quién se le cuenta una lectura y queda para el paso 2 del PR 224 | `supabase/tests/una_regla_un_dueno.sql` |
| C16 | Dos conexiones: apagan, o alguien recibe, mientras el reloj cierra. La ronda queda en un solo estado, con el dueño que tenía al vencer, y nadie espera sin fin | `supabase/tests/dos_conexiones/ronda_y_puntos.sh` |
| C17 | Al publicar, una ronda en curso conserva sus puntos y anota método y puesto de origen; las cerradas no cambian | `supabase/tests/apagar_con_ronda.sql` |
| C18 | Apagar o cambiar con una ronda en curso muestra el aviso; "Volver" no cambia nada y "Apagar" sí. Sin ronda en curso no sale. Sin señal, no cambia y lo dice | `test/aviso_ronda_en_curso_test.dart` |
| C19 | La tarjeta del sitio dice que las rondas están apagadas y que termina la que está en curso | `test/aviso_ronda_en_curso_test.dart` |
| C20 | Las funciones nuevas no las puede llamar nadie desde fuera, y nadie de otra empresa ve una ronda | `supabase/tests/apagar_con_ronda.sql` |
| C21 | Puesto con horario hasta las 6:00 PM: no nace a las 5:50 una que vence a las 6:20, ni a las 6:05; la que cabe, sí. Puesto de 24 horas sin turnos cargados, y guarda con 20 horas sin turno cargado: siguen naciendo, por puesto y por sitio. Garita cierra a las 6:00 y Patio no: la del sitio nace para Juan. Puesto solo o con quien cubría ya ido: no nace. La siguiente se cuenta desde la misma hora que hoy | `supabase/tests/apagar_con_ronda.sql` |
| C22 | El recordatorio ya le salió a Beto y la ronda pasa a Pedro: le sale uno a Pedro. A Beto no le vuelve a sonar nada, tampoco "Ronda no hecha". Sahir cubre con Beto en Garita: "Toca la ronda" y el recordatorio le llegan una vez a cada uno, también después de que Sahir se va callado, por puesto y por sitio | `supabase/tests/apagar_con_ronda.sql` |
| C23 | Pedro recibe, o Sahir llega a cubrir, con 3 minutos de plazo: tiene 10, los ve en su teléfono, y es una sola vez aunque después pase a otro. Juan, que ya estaba en el sitio, también cuando la ronda le pasa a él. Lo que lean antes de que el reloj la alargue, cuenta | `supabase/tests/apagar_con_ronda.sql` |
| C24 | Eva tiene Portón y cubre Garita, con ronda en los dos: ve la que vence primero; al terminarla, la otra. Lo que lea cuenta en la que toca | `supabase/tests/apagar_con_ronda.sql` |
