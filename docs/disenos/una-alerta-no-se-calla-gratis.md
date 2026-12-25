# Diseño: una alerta no se calla gratis

PR 226. Contrato: "Decisiones de Isaac del 24 dic 2026" (N1 a N9) del contrato único de alertas, y el punto "No puedo llegar" del contrato de turnos. El pánico queda fuera: su motor no cambia.

En una frase: una alerta sin resolver siempre sube (supervisores del sitio, después monitoreo, al final el administrador) y solo la detiene para todos alguien que se compromete con nombre y hora.

## Causa raíz

Nace en la base. Cinco funciones de la escalera decidían por su cuenta si una alerta subía (`private.case_escalate_tick`, `public.alert_respond`, `private.attend_tick`, `private.alert_auto_escalate` y `private.cover_alert_sync`), y como señal de "ya la atienden" usaban la primera respuesta escrita (`first_response_at`), no un compromiso. Un toque que no cuesta nada valía como un hecho.

Tiene una segunda mitad, que la primera versión de este diseño dejó sin resolver: **el compromiso no tenía dueña**. Quién lo abre, lo cambia, lo cancela y lo termina estaba repartido en doce funciones, en dos juegos de columnas de la alerta que no se hablan (`attend_*` para quien dice "voy", `cover_*` para quien va a cubrir), y cada juego guardaba una sola persona. De ahí salen las fallas 11 a 17.

De esa misma causa salen estas fallas:

1. "Entendido" ponía la roja en amarillo y la callaba para todos.
2. Un texto en el chat la dejaba sin subir nunca.
3. Un mensaje del guarda volvía a empezar la cuenta.
4. Una roja abierta más de 12 horas dejaba de subir (cada reloj tenía su propia ventana de horas).
5. Al administrador le sonaba a la vez que a monitoreo, aunque nadie hubiera tenido su turno de responder, y con un solo tiempo que por la API aceptaba de 1 a 240 minutos.
6. Cuando alguien decía "voy" y no llegaba, cada función subía a su manera: por eso el mismo hecho sonaba a personas distintas.
7. Un guarda que contesta la llamada pero se quedó sin internet no tenía dónde quedar anotado. El sistema pedía mandar a otro, o alguien tocaba "Entendido" y la callaba.
8. Una alerta que ya tenía el administrador y dejó de urgir seguía en "Urgente", porque la pantalla y la base calculaban "por decidir" cada una por su lado.
9. Los tableros contaban como atendida cualquier alerta con algo escrito, aunque siguiera sonando y subiendo. Un supervisor que escribía "ok" aparecía al día en su tarjeta, en su ficha, en Sitios y en el aviso de supervisor sin actividad. La pantalla de alertas decía "En atención".
10. Un caso que alguien lleva se pinta amarillo, y `private.alert_one_case` leía ese color como si fuera su gravedad. Con alguien en camino a un puesto solo y a tiempo, la roja de los 30 minutos (el mismo hecho, contado por otro reloj) devolvía el caso a rojo, le cambiaba el título y les sonaba otra vez a los supervisores.
11. Quien dijo "voy" podía volver a decirlo un minuto antes de vencer, sin fin: seis horas callada y ninguna caída. Cambiar a quien va tenía el mismo hueco.
12. Si dos personas decían "voy", la segunda borraba a la primera, y nadie sabía si la primera llegó.
13. Alguien atendía algo menor y el puesto quedaba vacío: sonaba una vez y después callaba hasta la hora de ese compromiso, aunque nadie fuera a cubrir el puesto.
14. Tras una caída, otra persona iba a cubrir a tiempo y los tableros seguían diciendo "Actuar ya": el juego de columnas viejo tapaba al nuevo.
15. El compromiso de quien perdió el sitio o fue desactivado seguía frenando. La llamada, también, si el teléfono volvía y se callaba otra vez.
16. El comentario de quien se compromete no lo veía la administración, y la siguiente respuesta de cualquiera lo borraba.
17. `private.presence_check` tenía su propia lista de a quién le suena cuando una naranja pasa a roja: en un sitio sin supervisor le sonaba a la administración y no a monitoreo.

## Función dueña de la regla

| Regla | La única que la decide |
|---|---|
| Qué frena la subida y la repetición (N1) | `private.alert_hold`, que lee el estado único `private.alert_status`. A ella le preguntan los relojes y también los tableros |
| Qué alertas siguen esta escalera (el pánico no) | `private.alert_climbs` |
| En qué paso va | `private.alert_step` |
| Subir un paso, y saltar el paso donde nadie puede oír (N3) | `private.alert_climb` |
| A quién le suena en cada paso (N3) | `private.alert_ring_audience` |
| Cuánto espera cada paso (N4) | `private.alert_step_minutes` |
| Quién cambia los dos tiempos y entre qué límites (N4) | `public.set_alert_steps` |
| **El compromiso de una alerta: abrirlo, cambiarle la hora, reemplazarlo, cancelarlo y terminarlo** | `private.alert_commit`, la única que escribe en `public.alert_commits` |
| Si hay un compromiso vigente, y de qué tipo | `private.alert_commit_live` |
| Cómo se comporta cada tipo de compromiso (quién puede, cuántas veces corre la hora sin avisar, a quién se avisa después) | la tabla `private.commit_kinds`, que lee `private.alert_commit` |
| Hasta qué hora se puede prometer | `private.commit_limit` |
| A quién le suena un compromiso que se cae: primera y segunda vez (N5) | `private.alert_hold_failed`; solo la llama `private.alert_commit` |
| Responder a una alerta, y la llamada que confirma (N2, N8, N9) | `public.alert_respond` |
| Qué dice una "Sin señales" sobre su causa | `private.silent_cause_text` |

## El compromiso: un solo dato y una sola dueña

**Dónde vive.** En `public.alert_commits`, una fila por promesa. Guarda la alerta, el tipo, la persona, quién la mandó, para qué hecho, hasta cuándo, el motivo, el comentario, la cobertura del puesto si la hay, cuándo se abrió, cuándo y por qué terminó, y si cuenta como caída. Varias personas pueden tener la suya a la vez. Ninguna fila se borra. La lee quien ya puede leer los mensajes del caso (misma regla de lectura); nadie escribe en ella desde la app.

**¿Pueden quedar `attend_*` y `cover_*` en un solo dato?** Sí para decidir, no para borrarlos:

- **Manda `public.alert_commits`.** `private.alert_hold`, el estado, los tableros y los relojes leen solo eso.
- Las columnas siguen porque la app ya instalada las pide por su nombre y dejaría de abrir las alertas sin ellas. Quedan como **copia para mostrar**: las escribe solo `private.alert_commit`, en el mismo acto, y ninguna función decide con ellas. También sirven para que las pantallas abiertas se enteren del cambio.
- **Dos excepciones, y no son compromisos.** En el pánico, `attend_*` sigue siendo de su motor, que no cambia; `private.alert_commit` rechaza un pánico. Y `cover_state = 'cubierto'` es un resultado ("el puesto ya tiene quien lo cubra, falta decidir"), lo sigue escribiendo la llegada.
- **Quién va a un puesto lo siguen diciendo las coberturas** (`private.post_on_way`, regla R17 de turnos). El compromiso de cubrir no copia ese dato: apunta a su cobertura, y vale mientras `private.post_on_way` diga que esa persona sigue yendo a tiempo.

**Cuándo está vigente.** Cuando se cumplen las cuatro: no ha terminado; no ha pasado su hora; sirve para el hecho que la alerta dice ahora; y, si depende de que alguien vaya, esa persona sigue activa, con ese sitio y, si va a cubrir, con su cobertura en pie. Basta con uno vigente para frenar.

**Para qué hecho sirve.** "Voy", la llamada y estar en el sitio sirven para el hecho por el que se abrieron. Que el mismo hecho pase de naranja a roja por tiempo no los termina. Un puesto vacío solo lo frena quien va a cubrirlo: "voy" ahí se rechaza y la app dice que toque "Voy a cubrir".

**Los tipos** (filas de `private.commit_kinds`; un tipo nuevo es una fila, no código)

| Tipo | Quién | Hasta cuándo | Correr la hora sin avisar | Después se avisa a | Depende de la persona |
|---|---|---|---|---|---|
| Voy en camino | Supervisor del sitio, administración | El tiempo de llegada de la empresa | Una vez | El paso siguiente | Sí |
| Va a cubrir | Quien permitan las reglas de turnos | La hora de su cobertura (R17) | Una vez | El paso siguiente | Sí |
| Me comprometo a resolverla (no hay que ir) | Supervisor del sitio, administración | El tiempo de llegada de la empresa | Una vez | El paso siguiente | Sí |
| Llegó al sitio y la está resolviendo | Quien marcó llegada | El doble del tiempo de supervisores, mínimo 15 minutos, como hoy | Una vez | El paso siguiente | Sí |
| Hablé con él | Supervisor del sitio, monitoreo, administración | 15 minutos | No se corre | No aplica | No |
| Sin internet, confirmado por llamada (comparte con la anterior la única vez por silencio) | Los mismos | La que elija, hasta 60 minutos | No se corre | No aplica | No |

**"Aplazar hasta una hora, con motivo" cabe sin tocar nada.** No se programa aquí, pero sería una fila más: supervisor o monitoreo, 8 horas de tope (cada empresa puede tener su propia fila con otro tope), motivo obligatorio, color naranja, cero veces libres, y del segundo seguido se avisa a la administración. El color, el motivo, el tope y a quién se avisa ya son datos de la fila, y la tarjeta ya los muestra.

**Lo que puede pasarle a un compromiso.** Todo pasa por `private.alert_commit`:

| Qué pasa | Quién lo cuenta | ¿Cuenta como caída? | ¿Suena? |
|---|---|---|---|
| Alguien se compromete | La persona, o quien la manda | No | No. Queda callada |
| Corre la hora: una promesa que termina después de la última hora prometida en esa alerta, sea de la misma persona, de otra que se suma, de quien la reemplaza o de quien se compromete después de una caída. Se cuenta por alerta y por tipo, y vuelve a cero cuando alguien llega | La persona o quien la cambia, con motivo | La primera, no. Desde la segunda, sí | Desde la segunda suena una vez al paso siguiente (a la administración, si con esta ya son dos caídas), para que decida si espera o manda a otro. La alerta sigue en amarillo, porque alguien va |
| La cambian por alguien que llega a la misma hora o antes | Quien la cambia | No | No |
| Llega al sitio | Su GPS, su botón o el QR | No | No. Las promesas de los demás en esa alerta terminan y se les dice que ya no hace falta ir. En un puesto, quién sobra lo sigue diciendo `private.cover_excess` (R17) |
| El teléfono del guarda vuelve a reportar (solo la llamada) | El latido | No | No |
| Se resuelve o se cierra la alerta | Una persona o el sistema | No | No |
| "No puedo llegar" | La persona, con motivo | Sí | Según N5, si nadie más va a tiempo |
| Llega su hora y no cumplió | `private.attend_tick` | Sí | Según N5, si nadie más va a tiempo |
| Le cancelan el turno, le quitan el sitio o la desactivan | `private.attend_tick`, en el minuto siguiente | No: no falló la persona | Sí, a la gente del paso en que va la alerta, que vuelve a tener su tiempo completo |
| El hecho empeora y su promesa era por otra cosa | `private.alert_one_case` | No | Sí, y después repite y sube como cualquier roja |

Las caídas se cuentan en las filas, no en un contador aparte. Cuando termina el último compromiso vigente, el tiempo del paso corre desde ahí. Si una caída ocurre con otra persona en camino a tiempo, no suena, pero cuenta. Si ocurre con el puesto ya cerrado, se anota y se aplica cuando el puesto vuelva a pedir guarda.

**Sin señal.** "Llegué al sitio" y "No puedo llegar" se guardan en el teléfono con la hora en que se tocaron, igual que ya hace quien va a cubrir. La alerta suena a su hora porque nadie sabe que llegó. Al entrar la llegada con una hora anterior a la prometida, la caída deja de contar y la alerta queda "en el sitio". Si ya había pasado a monitoreo o a la administración, ahí se queda. "Voy en camino" no se guarda para después: sin señal no se registra y la pantalla dice que la alerta sigue sonando.

**De uno en uno.** `private.alert_commit` toma la alerta antes de leer sus compromisos. Quien viene de cubrir ya trae el candado del sitio, en el orden de siempre: sitio, puestos, alertas. Un doble toque con la misma hora no cambia nada.

**Nadie puede oír, ni la administración.** La alerta llega hasta ese paso, sigue abierta y en rojo, y el caso lo dice una vez: "Nadie de la empresa tiene dónde recibir el aviso". La repetición cada pocos minutos la hace sonar en cuanto un teléfono se conecte.

## Qué se borra

Lista sacada de la base local con un guion que busca toda función que escribe o lee un compromiso, no de memoria. Las que aparecen en ese guion y no se tocan están en "Qué más cambia", con su razón.

| Hoy decide sobre el compromiso por su cuenta | Queda en |
|---|---|
| `public.alert_respond`: abre "voy" y la llamada encima de lo que hubiera, con sus propios topes y su propia pregunta de "una sola vez" | `private.alert_commit` |
| `public.alert_arrive`: termina "voy" y abre otro plazo con el tiempo anterior | `private.alert_commit` y `private.commit_limit` |
| `private.attend_tick`: decide qué se venció y a quién culpar, y salta lo que está cubierto | sigue siendo el reloj, pero solo le pide a `private.alert_commit` que revise |
| `private.cover_link`: escribe "en camino" y el color en la alerta, y pierde el nivel que tenía | `private.alert_commit` |
| `private.cover_alert_sync`: decide si queda alguien, el color y si es caída | `private.alert_commit` |
| `private.cover_arrival_tick`: pone "tarde" y llama a la caída | `private.alert_commit`. Solo conserva la cobertura sin alerta: abre "Dijo que cubría y no ha llegado" |
| `private.cover_alert_tick`: elige alertas por la etiqueta "en camino" | las elige por los compromisos de cubrir |
| `private.cover_keep`: cambia a quién apunta la alerta | `private.alert_commit` |
| `private.cover_arrived_apply` y `private.cover_release`: buscan la alerta por la cobertura copiada y le quitan "en camino" | la buscan en los compromisos y lo terminan con `private.alert_commit`; siguen escribiendo el resultado "cubierto" |
| `private.fault_to_decide`: deja el compromiso colgado al dejar de urgir | lo termina con `private.alert_commit` |
| `private.post_empty_check`: su nota, su sonido, su subida y su lectura de "en camino" | `private.alert_commit_live` y `private.alert_commit` |
| `private.post_guard_back` y `private.case_left_alone`: leen la etiqueta para saber si alguien va | `private.alert_commit_live` |
| `private.alert_one_case`: calcula por su cuenta si va alguien a tiempo | le pregunta a `private.alert_commit_live` si algo vigente sirve para el hecho nuevo; si no, `private.alert_commit` termina lo anterior |
| `private.alert_status`, `private.alert_state` y `private.alert_overdue`: miran los dos juegos de columnas, y el vencido viejo tapa al nuevo | `private.alert_commit_live`. "Vencida" es: ninguno vigente y el último terminó en caída |
| `private.attend_alive`: su lista de estados vivos | queda solo para el pánico |
| `private.cover_alert_rows`, `private.cover_coming` y `private.attend_applies`: tres formas de preguntar si la alerta tiene quien la cubra | se borran las tres; `private.alert_commit_live` |
| `private.silent_cause_text`: lee las columnas de la llamada | lee el compromiso de llamada de ese silencio |
| `public.alert_contacts`: el teléfono de quien va, de la copia | los compromisos vigentes, uno o varios |
| `private.presence_check`: su lista de a quién le suena la roja | `private.alert_ring`, que además borra los "Entendido" de la naranja |
| `private.call_confirm_minutes` y `private.call_wait_max_minutes`: topes de la llamada, creados en este mismo PR | filas de `private.commit_kinds` |
| Columnas `hold_fails`, `call_confirmed_at` y `call_reason`, y la restricción `alerts_call_reason_check`, creadas en este mismo PR | no se crean: son datos del compromiso |
| `lib/screens/sites/alert_attend.dart`, `lib/screens/sites/alert_chat.dart`, `lib/screens/sites/alert_cover.dart` y `lib/screens/sites/site_alerts_card.dart`: deducen de las columnas quién va, si se venció y qué botón ofrecer | los compromisos que manda el servidor en la fila de la alerta |

Lo que ya se borraba en la primera versión, sobre qué frena y a quién le suena:

| Copia de la regla que se quita | Queda en |
|---|---|
| `private.case_escalate_tick`: la primera respuesta como freno, la ventana de 12 horas, el reinicio por mensaje del guarda y su cálculo de minutos | `private.alert_hold`, `private.alert_step_minutes` y `private.alert_climb` |
| `private.attend_tick`, `private.cover_alert_sync` y `private.cover_arrival_tick`: sus subidas directas a la administración | `private.alert_commit`, que llama a `private.alert_hold_failed` |
| `private.alert_auto_escalate`: subir y avisar por su cuenta; queda como una llamada de un renglón para lo que solo decide el administrador | `private.alert_climb` |
| `private.alert_escalate_unreachable`: la primera respuesta como freno y sus listas propias de excluidas y de supervisores | `private.alert_hold`, `private.alert_climbs` y `private.alert_ring_audience` |
| `private.alarm_repeats`: su lista de estados que repiten | `private.alert_hold` |
| `private.alert_status`: "tomada" ya no depende de cuál fue la última respuesta escrita | el compromiso guardado en la alerta |
| `private.alert_ring_audience`: monitoreo y administración entrando juntos; se borra la versión de un argumento | la misma función, por paso |
| `public.alert_respond`: "Entendido", "Lo llamo ahora" y "Envío apoyo" cambiando color y estado | anotación por persona en la tabla `alert_acks` |
| `public.set_alert_escalation`: escribir la columna por su cuenta y aceptar de 1 a 240 | `public.set_alert_steps` |
| `private.presence_check`: la frase fija "No se sabe la causa" | `private.silent_cause_text` |
| `private.supervisor_idle_tick`: la primera respuesta escrita como "atendida" al buscar el motivo del aviso | `private.alert_hold` |
| `public.supervisors_status`: la primera respuesta escrita como "atendida" en la tarjeta Supervisores | `private.alert_hold` |
| `public.supervisor_file`: la primera respuesta escrita como "atendida" en "Sin atender ahora" y su lista | `private.alert_hold` |
| `public.sites_attention`: con el interruptor apagado, la primera respuesta escrita como "atendida" en Sitios | `private.alert_hold` |
| `public.supervisor_overview`: con el interruptor apagado, el último botón tocado y el último mensaje del guarda como regla de "por atender" | `private.alert_hold` |
| `private.alert_one_case`: el color del caso leído como su gravedad | el nivel propio de la alerta |
| `lib/screens/sites/site_alerts_card.dart`: la misma regla del último botón, escrita otra vez en la app | `private.alert_hold`, que llega en la fila de la alerta |
| `lib/screens/sites/case_panel.dart`: el cálculo propio de "por decidir" | el grupo que manda el servidor |

Nada del historial se borra. La primera respuesta escrita queda solo como dato: quién respondió primero y en cuánto tiempo.

## Qué más cambia

**Funciones**
- `private.alert_notify`: al nacer, suena solo al primer paso y, si ahí nadie puede oír, sube.
- `private.alert_ring`: la repetición no le suena a quien tocó "Entendido"; un hecho nuevo les vuelve a sonar a todos y borra esas anotaciones.
- `public.alert_card`: la fila de la alerta lleva además si algo la frena, para que la app no lo calcule.
- `public.alert_cant_arrive` (nueva): "No puedo llegar" para quien dijo "voy", con motivo. Para quien va a cubrir sigue `public.cover_cant_arrive`. Las dos terminan el compromiso con `private.alert_commit`.
- `public.alert_arrive`: acepta la hora del toque y el reloj del teléfono, con la regla única de siempre (`private.entry_at`), para la llegada guardada sin señal. Es la misma función con dos datos opcionales; la app anterior sigue sirviendo.
- `trg_alert_commit_close` (disparador nuevo en `alerts`): al resolver o cerrar una alerta termina sus compromisos por `private.alert_commit`. Reabrirla no los revive.
- **Funciones que nombran estas columnas y no se tocan:**
  - Leen el resultado "cubierto", que no es un compromiso: `private.alert_group`, `private.cover_alerts`, `private.cover_fills_post`, `private.post_empty_case`, `private.duty_end`, `public.site_cover_open` y `public.cover_cant_arrive`.
  - Usan la cobertura anotada solo para saber en qué caso escribir una nota o qué caso devolver a la pantalla: `private.cover_leave` y `public.shift_cover_arrive`. No deciden con ella.
  - Leen el nivel propio de la alerta, que ahora escribe siempre la dueña: `private.alert_level` y `private.alert_color`.
  - Son del pánico: `public.attend_panic`, `private.panic_arrive_do`, `private.panic_help_tick` y `private.panic_own_case_guard`.
  - Hablan de los eventos de un turno, no de la alerta: `private.shift_facts` y `private.shift_state_name`.
- `private.alert_status` deja de ser una cuenta sobre la fila sola: consulta los compromisos. Ningún índice la usa.
- `private.companies_alert_times_guard` y su disparador `trg_companies_alert_times_guard`: rechazan que alguien escriba los tiempos directo en la tabla, sin pasar por `public.set_alert_steps`.

**Datos**
- `companies`: `alert_step_sup_minutes` (8 de fábrica) y `alert_step_mon_minutes` (10 de fábrica). El primer tiempo de cada empresa sale de su escalado de hoy. El tiempo anterior queda como espejo para la app anterior.
- `public.alert_commits` y `private.commit_kinds`, explicadas arriba.
- `alerts`: `monitor_at` y `step_at` (cuándo pasó a monitoreo y desde cuándo corre el paso).
- Restricción `alerts_response_kind_check` (agrega los dos tipos de llamada).
- Al publicar, los compromisos vigentes de las alertas abiertas (menos el pánico) pasan a la tabla con su persona y su hora. Nadie que iba en camino deja de contar por la publicación.
- Restricciones `companies_alert_step_sup_range` y `companies_alert_step_mon_range`: la tabla no admite menos de 1 ni más de 60. El mínimo de 5 para el administrador lo pone `public.set_alert_steps`; solo el súper admin baja hasta 1, para pruebas.
- Tabla `private.alert_acks`: quién tocó "Entendido" en qué alerta. No se lee desde la app.
- Las alertas abiertas que estaban calladas por un "Entendido" vuelven a su color, con una nota en el caso.

**Pantallas**
- `lib/screens/sites/call_confirm.dart` (nueva): por qué no reporta, cuánto esperar (15, 30, 45 o 60 min) y qué se acordó.
- `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/alert_attend.dart`: el botón de la llamada, la hora obligatoria en "Voy en camino" y la tarjeta que dice quién, por qué, hasta qué hora y con qué comentario. Es una sola tarjeta para los tres roles y para todos los tipos de compromiso; el administrador la ve en `lib/screens/admin/alert_views.dart`. Si van varias personas, las lista.
- Quien ya se comprometió no ve otra vez "Voy en camino": ve "Cambiar mi hora" y "No puedo llegar". Si va otra persona, el botón dice "Yo también voy".
- `lib/screens/admin/escalation_card.dart`: los dos tiempos y la frase "Si nadie responde, a usted le suena a los N minutos".

- Textos que daban por atendido lo que solo se vio: "En atención" pasa a "Vista, sin tomar"; "Atendida en 3 min por…" pasa a "Primera respuesta en 3 min: …"; en la ficha del supervisor, "Los atendió él" pasa a "Respondió primero". "Sin atender" se explica en la tarjeta y en la ficha.

**A quién le suena en los tableros.** No cambia. El aviso de supervisor sin actividad nace por falta de actividad, no por la alerta sin atender: les sigue sonando al propio supervisor, a monitoreo y al administrador. La alerta solo sale como motivo en el texto. Lo que se ve distinto es que los tableros cuentan más alertas sin atender que antes, porque antes escondían las que solo tenían un "ok".

**Versiones y orden de publicación.** No hay función de servidor. La migración funciona con la app anterior: sus botones ya hacen lo nuevo en la base, y un "voy" sin hora recibe la del paso en que va. El APK nuevo hace falta para los textos y el botón de la llamada. La fecha de la migración es posterior a la del PR 225, que entra antes.

**Encaje con los PR 225 y 224**
- Entra primero el 225, después este y al final el 224. Este diseño no reescribe ninguna función que reescriban ellos; se vuelve a comprobar con el guion al unir cada uno.
- El 225 termina la cobertura de quien pierde el sitio y avisa por `private.cover_alert_sync`. La causa se lee del cierre de la cobertura, que el 225 ya marca (`sin_sitio`), y no del texto. Solo el aviso de la propia persona es "No puedo llegar"; lo demás es decisión de la administración: vuelve a sonar y no cuenta como caída. Es el mismo resultado que para quien solo dijo "voy".
- El 224 cambia quién está en cada puesto (`private.post_empty` y `private.post_guards`). Este diseño lee ese dato, no lo calcula: si cambia la respuesta, cambia cuándo nace la roja del puesto, no qué la frena. El 224 debe correr las pruebas de este diseño al unirse.

**Quién lo abre y quién lo cierra**

| Qué | Lo abre | Lo cierra, y qué lo apaga si nadie lo cierra |
|---|---|---|
| "Entendido" de una persona | Esa persona | Un hecho nuevo en la alerta. No detiene la subida, así que olvidarlo no deja nada callado |
| Compromiso con hora | "Voy en camino", o mandar a alguien a cubrir | Lo que dice la tabla "Lo que puede pasarle a un compromiso". Si nadie hace nada, su hora: `private.attend_tick` |
| "En el sitio" | Marcar la llegada. Termina la promesa de llegar y abre el plazo para resolver | Resolver la alerta. Si no, su hora: es una caída, aunque la persona siga ahí |
| Espera por llamada | Supervisor, monitoreo o administrador | El teléfono vuelve a reportar. Si no, la hora elegida: `private.attend_tick` |
| Paso de la escalera | El reloj, cada minuto | Un compromiso, que la causa termine, o que una persona la resuelva |

**A quién le suena distinto que hoy en este PR.** Lo aprobado está en N1 a N9. Lo que sigue **no está aprobado por Isaac**; se le muestra antes de publicar, y sin su sí el PR no pasa:

| Cambio | Casos |
|---|---|
| 1. Con alguien en camino y a tiempo, a los 30 minutos no vuelve a sonar | C293 |
| 2. Correr la hora: la primera vez no suena; desde la segunda se avisa al paso siguiente | C300 a C305 |
| 3. Van dos y uno no llega a su hora: no suena, pero cuenta. Cuando uno llega, a los demás les entra un aviso normal de que ya no hace falta ir | C307 a C310 |
| 4. El puesto queda vacío mientras alguien atendía otra cosa: suena, repite y sube | C297, C311 |
| 5. Turno cancelado, sitio quitado o cuenta desactivada: suena al paso en que va y no cuenta como caída | C315 a C318 |
| 6. Llegó y no resolvió a tiempo: es una caída. La primera vez suena a supervisores y monitoreo; la segunda, a la administración | C322, C323 |
| 7. El teléfono volvió y se calló otra vez: es otro silencio, y se puede confirmar por llamada una vez más | C319, C320 |
| 8. La llegada que entra tarde por falta de señal borra esa caída | C325 |

**Qué lee cada uno en los casos nuevos**

| Quién | Cuándo | Qué lee |
|---|---|---|
| Quien va | Cambia su hora por primera vez | "Hora cambiada: llega a las 2:40. Si la cambia otra vez, se le avisa a monitoreo para que decida." |
| Quien va | La cambia otra vez | "Hora cambiada: llega a las 3:10. Ya le avisamos a monitoreo: puede mandar a otra persona." |
| Monitoreo (o la administración, si ya pasó a ella) | Alguien corre la hora desde la segunda vez | "Se corrió la hora otra vez: el supervisor ahora llega a las 3:10; antes, a las 2:40. Motivo: tráfico. Decida si lo espera o manda a otra persona." |
| Quien quiere ir | Ya va otra persona | "[Persona A] va en camino y llega a las 2:20. ¿Usted también va?" |
| Todos los que ven la alerta | Van dos | "Van en camino: [Persona A], llega 2:20 · [Persona B], llega 2:50" |
| Quien venía | Otra persona llegó antes | "[Persona A] ya llegó al sitio. Ya no hace falta que vaya." |
| Quien va | Toca "No puedo llegar" | "Quedó avisado. La alerta vuelve a sonar para que vaya otra persona." Si otro va a tiempo: "Quedó avisado. [Persona A] sigue en camino." |
| Supervisores y monitoreo | Nadie más va | "[Persona B] no puede llegar: accidente o avería. Vaya usted o mande a otra persona." |
| Quien iba | Le cancelan el turno, le quitan el sitio o la desactivan | "Su ida ya no cuenta: la administración cambió su turno o su sitio. Llame a su supervisor antes de seguir." |
| La gente del paso | Quien iba ya no va por decisión de la administración | "Vuelve a sonar: [Persona B] ya no va porque le cambiaron el turno. Hace falta otra persona." |
| Todos los que ven la alerta | El puesto quedó vacío y lo que había era por otra cosa | "El puesto quedó sin guarda. [Persona A] atendía otra cosa: hace falta que alguien vaya a cubrir." |
| Quien llegó | Se le acaba el tiempo para resolver | "Usted llegó a las 2:20 y la alerta sigue abierta. Resuélvala, o pida más tiempo y diga por qué." |
| Quien toca "Voy" en un puesto vacío | Con una app anterior | "Para un puesto sin guarda toque 'Voy a cubrir': así queda quién va y a qué hora." |
| Quien toca "Voy" sin señal | No se pudo enviar | "No se guardó: no hay señal. La alerta sigue sonando a los demás." |
| Quien marca llegada sin señal | Queda guardada | "Llegada guardada con la hora de ahora. Se envía sola al volver la señal; mientras tanto la alerta puede volver a sonar." |
| Administración | Abre cualquier alerta con compromiso | Quién, para qué, hasta qué hora, el motivo y el comentario |

**Lo que ya decía el contrato y se corrige al programar.** El encabezado de la migración todavía dice que falta la respuesta de Isaac y que tres relojes no cambian: las dos cosas son falsas. En el contrato, el punto 7 de "Decidido por Claude" dice que con dos yendo el primero que falla no cuenta, y el 8 que un sitio sin supervisor nace con la administración. Vale lo de N5 y N3: sí cuenta, y nace con monitoreo.

**Fuera de este diseño**
- Confirmar por llamada en "Puesto sin guarda" y en "No ha iniciado su turno". Irá en otro PR y tiene que ampliar `public.alert_respond`, no abrir otra puerta.
- La espera por falta de internet no comprueba dónde está el guarda: se confía en quien llamó, por eso tiene hora, comentario obligatorio, nombre y una sola vez por cada silencio.
- La sirena que se repite en una roja se sigue deteniendo a las 24 horas, como hoy. La subida no: esa ya no tiene límite.
- Un aviso naranja que entra a un caso amarillo sin nadie que lo lleve queda en el historial y no suena ("El relevo no llegó" dentro de "No entregó el puesto"). No se arregla aquí: ese aviso tampoco se cierra cuando llega el relevo, así que hacerlo sonar sin corregir su cierre despertaría al administrador con el puesto ya cubierto. Abrir, juntar, subir y cerrar "El relevo no llegó" va completo en otro PR, con una sola dueña.
- "Aplazar hasta una hora, con motivo". Cabe como otro tipo de compromiso; se programa después.
- El tiempo de llegada de la empresa puede llegar a 480 minutos, y un "voy" puede callar la alerta ese tiempo. No cambia aquí: lo decide el administrador en su pantalla, que debe decirlo con esas palabras ("mientras alguien va en camino, la alerta calla hasta N minutos").

## Casos

| Caso | Tema | Qué tiene que pasar | Prueba |
|---|---|---|---|
| C201 | Calla solo su teléfono | Nace una roja: suena a los supervisores del sitio, no a monitoreo ni al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C202 | Calla solo su teléfono | Un supervisor toca "Entendido": sigue roja, nueva y sonando a los demás | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C203 | Calla solo su teléfono | A la repetición siguiente le suena al otro supervisor y ya no a quien tocó "Entendido" | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C204 | Calla solo su teléfono | "Lo llamo ahora" tampoco la frena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C205 | Calla solo su teléfono | "Envío apoyo" del administrador tampoco la frena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C206 | Calla solo su teléfono | Dos supervisores tocaron "Entendido" y nadie se comprometió: a los 8 min pasa a monitoreo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C207 | Calla solo su teléfono | Monitoreo manda "voy" (no sale de su zona de trabajo): vale como "la vi" y no frena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C208 | Calla solo su teléfono | Cada respuesta queda escrita en el caso con el nombre de quien la dio | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C209 | Calla solo su teléfono | El supervisor escribe "ya lo estoy viendo" en el chat: sube igual a su hora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C210 | Calla solo su teléfono | El guarda escribe en el chat: su mensaje no vuelve a empezar la cuenta | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C211 | Calla solo su teléfono | Un mensaje escrito en el SOS propio se sigue guardando y avisando como hasta hoy (regla del PR 229, que se conserva) | `supabase/tests/mensajes_del_sos_propio.sql` |
| C212 | Cómo sube | Nadie se compromete en 8 min: pasa a monitoreo, no al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C213 | Cómo sube | A los 9 min de monitoreo el administrador todavía no la oye | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C214 | Cómo sube | A los 10 min de monitoreo pasa al administrador y le suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C215 | Cómo sube | Ya con el administrador, la repetición les suena a los tres pasos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C216 | Cómo sube | El reloj pasa cada minuto: el atraso no se suma; al administrador le suena a los 18 min de nacida, no a los 20 | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C217 | Cómo sube | El reloj estuvo parado: monitoreo conserva su tiempo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C218 | Cómo sube | Una naranja espera el doble en cada paso | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C219 | Cómo sube | Una roja lleva 13 horas abierta sin compromiso: sigue subiendo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C220 | Cómo sube | Sitio sin supervisor: nace con monitoreo, no con el administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C221 | Cómo sube | Sin supervisor y con monitoreo sin teléfono ni página abierta: nace con el administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C222 | Cómo sube | El administrador pone 4 minutos: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C223 | Cómo sube | El administrador pone 61 minutos: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C224 | Cómo sube | El supervisor intenta cambiar los tiempos: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C225 | Cómo sube | Valores dentro del rango: aceptados y anotados en la bitácora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C226 | Cómo sube | La app anterior manda un valor fuera de rango por su función: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C227 | Cómo sube | Alguien escribe los tiempos directo en la tabla: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C228 | Cómo sube | Con 20 minutos configurados, sube a los 20 | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C229 | Cómo sube | La pantalla del administrador dice a los cuántos minutos le suena a él | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C230 | Compromiso | Un supervisor dice "voy" con hora: amarilla y callada para todos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C231 | Compromiso | Otro toca "Entendido" después: el compromiso sigue vigente | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C232 | Compromiso | Con el compromiso vigente no sube | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C233 | Compromiso | No llegó a su hora: vuelve a rojo y suena a supervisores y monitoreo, todavía no al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C234 | Compromiso | El caso dice qué pasó y cuánto tiempo le queda a monitoreo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C235 | Compromiso | Otro se compromete después de la caída: vuelve a quedar tomada y callada | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C236 | Compromiso | Segundo compromiso caído en la misma alerta: al administrador de una vez | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C237 | Compromiso | El guarda enviado toca "No puedo llegar": suena a supervisores y monitoreo, todavía no al administrador | `supabase/tests/quien_va_en_camino.sql` |
| C238 | Compromiso | Van dos y uno avisa que no llega: la alerta sigue amarilla con quien sigue en camino | `supabase/tests/quien_va_en_camino.sql` |
| C239 | Compromiso | Van dos y fallan los dos: la primera cuenta sin sonar; la segunda es la segunda caída y le suena al administrador de una vez | `supabase/tests/quien_va_en_camino.sql` |
| C240 | Compromiso | El motivo de "No puedo llegar" queda a nombre de quien avisó y sale como mensaje nuevo | `supabase/tests/quien_va_en_camino.sql` |
| C241 | Compromiso | Quien iba avisa que no puede llegar con el puesto cerrado: no suena; la caída queda anotada | `supabase/tests/quien_va_en_camino.sql` |
| C242 | Compromiso | El puesto vuelve a pedir guarda y sigue vacío: se aplica esa caída, roja a supervisores y monitoreo | `supabase/tests/quien_va_en_camino.sql` |
| C243 | Compromiso | Mandan a otro y tampoco puede: segunda caída, al administrador | `supabase/tests/quien_va_en_camino.sql` |
| C244 | Compromiso | El repaso de un sitio falla: los otros sitios suenan igual | `supabase/tests/quien_va_en_camino.sql` |
| C245 | Llamada | La alerta no es de presencia: la llamada no vale | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C246 | Llamada | El guarda contesta y está en el puesto: lo marca quien llamó (supervisor o monitoreo) y frena para todos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C247 | Llamada | Sin otro motivo, frena 15 minutos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C248 | Llamada | El teléfono no reportó en ese tiempo: vuelve a rojo, suena y lo dice | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C249 | Llamada | Quieren confirmar por llamada otra vez el mismo silencio: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C250 | Sin internet | Antes de llamar, la alerta dice que no se sabe la causa | `supabase/tests/la_causa_termino.sql` |
| C251 | Sin internet | Sin comentario: no se guarda y la alerta sigue sonando | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C252 | Sin internet | Más de 60 minutos, una hora pasada o sin hora: no se guarda | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C253 | Sin internet | Guarda fuera del puesto, puesto vacío o pánico: el motivo no vale | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C254 | Sin internet | El propio guarda quiere marcarlo: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C255 | Sin internet | Con motivo, tiempo y comentario: amarilla y callada para todos hasta la hora elegida | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C256 | Sin internet | Mientras se espera, la alerta no queda resuelta ni por decidir | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C257 | Sin internet | El caso guarda el comentario, por qué se espera y hasta qué hora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C258 | Sin internet | Ya pasaron los dos tiempos de la escalera y la espera sigue vigente: no suena ni sube | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C259 | Sin internet | El teléfono vuelve antes de la hora: la causa termina sola | `supabase/tests/la_causa_termino.sql` |
| C260 | Sin internet | Llega la hora elegida y el teléfono ya había vuelto: no vuelve a rojo ni suena | `supabase/tests/la_causa_termino.sql` |
| C261 | Sin internet | Se cumple la hora sin señal: vuelve a rojo y suena a supervisores y monitoreo, no al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C262 | Sin internet | Ese aviso dice el motivo y qué toca hacer | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C263 | Sin internet | Quieren esperar otra vez: rechazado, la llamada vale una vez por silencio | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C264 | Sin internet | Tras esa caída nadie se compromete: pasa al administrador al cumplirse el tiempo de monitoreo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C265 | Sin internet | Es monitoreo quien llama, y elige 60 minutos justos: vale | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C266 | Sin internet | El administrador abre la alerta en espera: lee quién llamó, por qué se espera, hasta qué hora y el comentario | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C267 | Sin internet | El teléfono ya volvió: la tarjeta deja de decir que se espera | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C268 | Sin internet | La pantalla no deja confirmar sin motivo, ni sin comentario cuando es falta de internet | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C269 | Sin internet | Recorrido en pantalla: el supervisor lo marca y la alerta queda en espera | `auditoria/locales/pr226-sin-internet-confirmado.js` |
| C270 | Sin internet | Recorrido en pantalla: se cumple la hora, vuelve a rojo y ya no ofrece esperar | `auditoria/locales/pr226-sin-internet-confirmado.js` |
| C271 | Lo que no urge o no cambia | La naranja del guarda que ya tenía el administrador, con la roja del puesto encima: va en "Por decidir", no en "Urgente" | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C272 | Lo que no urge o no cambia | Una alerta pasada al administrador que sigue urgente no se tapa: roja, naranja o vencida van en actuar ya | `supabase/tests/que_urge_una_sola_regla.sql` |
| C273 | Lo que no urge o no cambia | Un pánico no sigue esta escalera | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C274 | Una regla, una dueña | Los relojes que suben y repiten preguntan a la única dueña de qué frena | `supabase/tests/una_regla_un_dueno.sql` |
| C275 | Una regla, una dueña | Una función nueva decide con "ya hubo una primera respuesta": la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C276 | Una regla, una dueña | Una función nueva sube una alerta por reloj sin pasar por la dueña: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C277 | Una regla, una dueña | Una función nueva cuenta compromisos caídos por su lado: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C278 | Una regla, una dueña | Una función nueva toca los "Entendido" por persona: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C279 | Una regla, una dueña | Una función nueva lee el tiempo anterior: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C280 | Una regla, una dueña | Aparece otra puerta para la llamada que confirma: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C281 | Tableros | El supervisor escribe "ok" en una roja: en la tarjeta Supervisores sigue sin atender | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C282 | Tableros | En la ficha del supervisor también sigue sin atender y sale en la lista; se conserva que él respondió primero | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C283 | Tableros | En el tablero de Sitios también sigue sin atender | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C284 | Tableros | El supervisor escribió "ok" y dejó de usar la app: el aviso de supervisor sin actividad nombra esa alerta como motivo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C285 | Tableros | Ese aviso les suena a los mismos que antes: el propio supervisor, monitoreo y administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C286 | Tableros | El supervisor se compromete con hora: deja de contar en todos los tableros | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C287 | Tableros | No llegó a su hora: vuelve a contar en todos los tableros | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C288 | Tableros | Un tablero deja de preguntarle a la dueña: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C289 | Tableros | La etiqueta de una alerta que alguien vio y nadie tomó dice "Vista, sin tomar" | `test/sos_teclado_y_caso_propio_test.dart` |
| C290 | Tableros | "Entendido" en una alerta del sitio con el interruptor apagado: sigue en la burbuja de por atender | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C291 | Tableros | Alguien se comprometió y otro tocó "Entendido" después, con el interruptor apagado: la fila sigue como comprometida | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C292 | Tableros | La ficha separa quién respondió primero de lo que sigue sin atender | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C293 | Compromiso en un puesto | Alguien va en camino y a tiempo, y sale la roja de los 30 minutos del mismo puesto: el caso no vuelve a rojo, no cambia de título y no suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C294 | Compromiso en un puesto | Esa roja queda escrita en el historial del caso | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C295 | Compromiso en un puesto | Quien iba no llegó a su hora: el caso vuelve a rojo y suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C296 | Compromiso en un puesto | Alguien atiende una roja con hora y otro reloj repite el mismo hecho: tampoco suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C297 | Compromiso en un puesto | El puesto queda solo mientras alguien atendía algo menor: eso es peor: suena, y si nadie va a cubrir repite y pasa a monitoreo a su tiempo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C298 | Compromiso en un puesto | Nadie lo lleva y el hecho se agrava: el caso sube a rojo y suena, como siempre | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C299 | Compromiso en un puesto | La alerta dice "en camino", pero a quien iba le cancelaron el turno: ya no va nadie, así que la roja del puesto vacío sí suena | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C300 | Correr la hora | Quien va cambia su hora por primera vez, con motivo: sigue callada y no cuenta como caída | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C301 | Correr la hora | La cambia por segunda vez: cuenta como caída, suena una vez a monitoreo y la alerta sigue amarilla con la hora nueva | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C302 | Correr la hora | La cambia por tercera vez: suena a la administración | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C303 | Correr la hora | Seis "voy" seguidos de la misma persona, uno antes de cada vencimiento: no queda callada; monitoreo y la administración ya la oyeron | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C304 | Correr la hora | Dos supervisores se reemplazan entre ellos, cada vez con una hora más tarde: desde la segunda vez se avisa al paso siguiente | `supabase/tests/quien_va_en_camino.sql` |
| C305 | Correr la hora | Cambian a quien va por alguien que llega antes: no suena, no cuenta y no gasta la vez libre | `supabase/tests/quien_va_en_camino.sql` |
| C306 | Correr la hora | Un doble toque con la misma hora, o un cambio sin motivo: el primero no cambia nada, el segundo se rechaza diciendo qué falta | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C307 | Dos personas | Uno llega en 10 y otro dice "voy" en 40: quedan los dos, cada uno con su hora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C308 | Dos personas | El primero no llega a sus 10: no suena, cuenta una caída y la tarjeta muestra al que sigue | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C309 | Dos personas | Tampoco llega el segundo: es la segunda caída y suena a la administración | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C310 | Dos personas | Uno llega: la promesa del otro termina sin caída y recibe un aviso normal de que ya no hace falta ir | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C311 | Otro hecho | Alguien atendía "El relevo no llegó" y el puesto queda vacío: su promesa termina sin caída, y 45 minutos después la roja ya repitió y subió | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C312 | Otro hecho | Alguien atiende una naranja de presencia y esta pasa a roja por tiempo: su promesa sigue vigente | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C313 | Otro hecho | "Voy en camino" en un puesto vacío: se rechaza y dice que toque "Voy a cubrir" | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C314 | Otro hecho | Se cae el "voy" de uno y después otro va a cubrir a tiempo: el estado es tomada, los tableros dicen "En curso" y no suena | `supabase/tests/quien_va_en_camino.sql` |
| C315 | Ya no puede ir | Le quitan el sitio a quien dijo "voy": al minuto vuelve a su color, suena al paso en que va y no cuenta como caída | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C316 | Ya no puede ir | Le quitan el sitio a quien iba a cubrir: el mismo resultado | `supabase/tests/quien_va_en_camino.sql` |
| C317 | Ya no puede ir | Desactivan a quien dijo "voy": el mismo resultado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C318 | Ya no puede ir | Le cancelan el turno a quien iba a cubrir: suena, no cuenta como caída, y el paso tiene su tiempo completo otra vez | `supabase/tests/quien_va_en_camino.sql` |
| C319 | Llamada y silencio nuevo | El teléfono vuelve y se calla otra vez: la llamada anterior ya no frena y el texto no repite "se quedó sin internet" | `supabase/tests/la_causa_termino.sql` |
| C320 | Llamada y silencio nuevo | En ese silencio nuevo se puede confirmar por llamada una vez; una segunda se rechaza | `supabase/tests/la_causa_termino.sql` |
| C321 | Cancelar | Quien dijo "voy" toca "No puedo llegar" con motivo: cuenta como caída y suena a supervisores y monitoreo con el motivo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C322 | En el sitio | Llegó y no resolvió a tiempo: vuelve a rojo y suena a supervisores y monitoreo, con la persona todavía en el sitio | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C323 | En el sitio | Dijo "voy", llegó tarde (primera caída) y tampoco resolvió a tiempo: segunda caída, suena a la administración | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C324 | En el sitio | Pide más tiempo una vez, con motivo: no suena; la segunda vez se avisa al paso siguiente | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C325 | Sin señal | Llegó a tiempo sin señal: la alerta suena a su hora; al entrar la llegada con su hora, la caída no cuenta y queda "en el sitio" | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C326 | Sin señal | La llegada guardada es posterior a la hora prometida: queda "en el sitio" y la caída sigue contando | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C327 | Sin señal | Toca "Voy" sin señal: no se registra nada y la pantalla dice que la alerta sigue sonando | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C328 | Nadie oye | Ni supervisores, ni monitoreo, ni administración tienen teléfono: sigue abierta y en rojo, el caso lo dice una vez, y suena cuando uno se conecta | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C329 | Presencia | La naranja pasa a roja en un sitio sin supervisor: suena a monitoreo, no a la administración | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C330 | Presencia | La naranja pasa a roja con el caso ya en monitoreo: suena a supervisores y monitoreo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C331 | Presencia | Alguien tocó "Entendido" en la naranja: la roja le vuelve a sonar | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C332 | Comentario | Otro toca "Entendido" después: el motivo y el comentario del compromiso siguen ahí | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C333 | Comentario | La espera se venció: la tarjeta todavía muestra quién, por qué y el comentario | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C334 | Comentario | La tarjeta muestra motivo y comentario igual para "voy", cubrir y llamada, a 360 y 1280 px | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C335 | Comentario | Recorrido en pantalla: el administrador lee el comentario de quien llamó | `auditoria/locales/pr226-sin-internet-confirmado.js` |
| C336 | Un solo dato | Una función que no es la dueña escribe un compromiso o su copia en la alerta: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C337 | Un solo dato | Una función decide leyendo `attend_*` o `cover_*` fuera del pánico y de "cubierto": la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C338 | Un solo dato | Otra función llama a la que reparte las caídas: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C339 | Un solo dato | Un tipo de prueba, agregado solo como una fila (8 horas, naranja, motivo obligatorio, el segundo avisa a la administración): frena, muestra el motivo y avisa sin tocar ninguna función | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C340 | Un solo dato | Un pánico: la dueña del compromiso lo rechaza y su motor sigue igual | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C341 | Un solo dato | Al publicar había compromisos vigentes: siguen frenando con su persona y su hora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C342 | Un solo dato | Se resuelve o se cierra la alerta y después se reabre: los compromisos terminaron y no reviven | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C343 | Un solo dato | Alguien de otra empresa pide los compromisos de una alerta: no recibe nada; el cliente, tampoco | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C344 | A la vez | Dos supervisores dicen "voy" en el mismo instante: quedan los dos, ninguno borra al otro | `supabase/tests/dos_conexiones/cubrir_a_la_vez.sh` |
| C345 | A la vez | Alguien dice "voy" justo cuando el reloj da por caído al anterior: queda una caída y un compromiso vigente, sin interbloqueo | `supabase/tests/dos_conexiones/cubrir_a_la_vez.sh` |
