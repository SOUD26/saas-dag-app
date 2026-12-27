# Diseño: una falla del servidor no borra lo que ya se tenía

Dos fallas graves vistas el 27 de diciembre, con la base ahogada. Es la primera de tres partes de "decir la verdad cuando el sistema falla"; se publica sola. Las otras dos están en "Qué queda para después".

## Causa raíz
**Una respuesta mala del servidor se toma como prueba de algo que no dijo, y se bota lo bueno que ya había.** Nace en la app, en dos lugares.

**1. La sesión.** El permiso de entrada dura una hora y la app lo renueva sola. Si al renovarlo el servidor contesta cualquier cosa que no sea 5xx o corte de red, la librería (`gotrue` 2.27.4) borra la sesión del teléfono. La base ahogada contestó 409, "demasiadas renovaciones a la vez". Reproducido con la librería real y un servidor de mentira:

| Contesta | La sesión |
|---|---|
| 408, 409, 425, 429 | **se borra** |
| 500, 503, 504 | se conserva |

`SessionGuard` tiene la regla correcta ("solo se cierra si el servidor dice que ya no existe"), pero no alcanza: la librería actúa antes que él. Lo que sale de ahí:
- La persona cae en la pantalla de entrar sin que nadie le diga por qué: `SessionGuard` solo explica los cierres que detecta él.
- El guarda pierde el botón SOS. El pánico sin sesión que ya existe (la llave del teléfono, `lib/panic/panic_ticket.dart`) solo sirve para uno que ya estaba en la cola: la pantalla de entrar lo manda, pero no deja apretar uno nuevo.
- Al salir su pantalla se apaga el servicio de turno y su latido. Hasta que vuelva a entrar, sale "Sin señales".
- Al supervisor y a monitoreo les pasa lo mismo: sin sesión, a su teléfono no le suena ninguna alerta.

Además, ni renovar ni preguntar si la sesión sigue viva (`getUser`) tienen tiempo límite. Si la primera se cuelga, se cuelga todo lo que espera el permiso; si se cuelga la segunda, `SessionGuard` no vuelve a preguntar hasta reiniciar la app.

**2. La lista de alertas de monitoreo.** Reproducido en una prueba de pantalla. Las tarjetas van en una lista sin nombre propio. Cuando falla "quién está de turno" se agrega una franja arriba, todas se corren un lugar y Flutter toma la de alertas por otra: bota las alertas que ya se veían y vuelve a "cargando" hasta 25 s más. Lo mismo hace el aviso "No confirmó su presencia", y también bajar la lista hasta que la tarjeta sale de la vista. La tarjeta de supervisores pierde lo suyo igual.

**3. En esa misma pantalla,** "está de turno", "sin conexión" y "dejó de contar" se deciden en tres sitios que no se miran: salen juntos "Dejó de contar como de turno" y "Está de turno desde…".

## Función dueña de la regla
- Qué respuesta prueba que la sesión terminó: `lib/auth/session_end.dart`
- Cada cuánto se vuelve a pedir la renovación: `lib/auth/session_renewal.dart`
- Qué se le dice y qué puede hacer quien perdió la sesión: `lib/auth/session_guard.dart`
- Qué dice monitoreo de su propio turno: `lib/screens/monitor/monitor_duty.dart`
- Cuándo la tarjeta de alertas empieza de cero: `lib/screens/sites/site_alerts_card.dart`

## Cómo decide
**La sesión terminó solo si el servidor lo dice con uno de estos códigos** (sacados del código del servidor de sesiones): `refresh_token_not_found`, `refresh_token_already_used`, `session_not_found`, `session_expired`, `user_not_found`, `user_banned`, y al renovar también `validation_failed` (la llave guardada no es válida y nunca lo será). Lista cerrada.

Al renovar, `TimedClient` le pasa la respuesta a `session_renewal.dart`, que consulta la lista antes de que la librería lea la respuesta. Hay tres salidas:
1. Trae una sesión nueva: pasa igual.
2. Trae un código de la lista: pasa igual y la librería cierra.
3. **Todo lo demás** (409, 429, 401 sin código, página de un portal de Wi-Fi, respuesta vacía, redirección, un código nuevo): no prueba nada. Se le entrega a la librería como 503, y ella conserva la sesión.

**Reintentar no puede ahogar más a la base, y nada puede quedarse esperando por eso.** Con un 503 la librería insiste unas 19 veces por minuto en cada teléfono (medido por el revisor). `session_renewal.dart` le pone un ritmo: después de una salida 3 en que el servidor contestó o se venció el tiempo, el siguiente pedido sale entre 5 y 6 s después de esa respuesta, al azar para que no vuelvan todos los teléfonos a la vez. Si la librería lo pide antes, espera a que toque y sale entonces; no se le contesta con un error inventado, porque ella dejaría pasar más tiempo por su cuenta.
- **Un solo ritmo para todo, sin excepciones.** Las dos versiones anteriores hacían pausas de hasta 70 s y tenían que ir nombrando qué llamada de pánico se las saltaba; siempre faltaba una. La espera de ahora es más corta que lo que aguanta cualquiera de ellas (la tabla), así que no hay lista que mantener ni puerta que alguien pueda olvidar.
- Lo que cuesta a la base, medido con la librería real, un servidor de mentira y este ritmo: 10 pedidos por minuto si falla al instante (hoy, con un 5xx, 20) y 6 si tarda 5 s en fallar, porque la espera se cuenta desde que contestó. El tope es 12. Con el 409 de hoy es uno solo, pero porque bota a la persona, que después entra con su clave.
- Lo que cuesta a la persona: cuando el servidor vuelve, lo que necesita el permiso sale en 6 s o menos. No es más que hoy: con un 5xx, la librería sola deja huecos de hasta 7,5 s entre un intento y otro (medido).
- Sin señal no hay espera: el pedido no llegó al servidor, y al volver la señal se renueva enseguida.
- El ritmo es de esa sesión. Se borra al renovar bien; quien entra con su clave empieza sin espera.

La renovación y `getUser` tienen el mismo límite que las demás consultas (`kReadWait`, 25 s), y si vence no prueba nada. Entrar con clave no se toca: ahí un rechazo se muestra tal cual.

`SessionGuard.isRevokedError` usa la misma lista. Deja de tomar un 401 o 403 sin código por "sesión cerrada": primero renueva, como ya hace con `bad_jwt`, y decide lo que diga la renovación.

Todo lo del pánico que va con la sesión, revisado en el código. Un guarda con carril no está aquí: su pánico va con la llave del teléfono.

| Quién | Llamada | Cuánto aguanta |
|---|---|---|
| Supervisor y administrador piden auxilio | `panic_route`, `panic_sms_contacts` | Queda en la cola y se repite cada 10 s; los números ya están guardados en el teléfono |
| Guarda sin llave o sin carril pide auxilio | `trigger_panic` | 8 s, y pasa a la cola |
| Quien pidió auxilio: "fue un error", posición, SMS enviados | `panic_guard_cancel`, `panic_position`, `panic_sms_report` | 8 s o se repite |
| Supervisor, administrador y monitoreo atienden | `attend_panic` | 10 s por intento, insiste 25 s |
| Compañero va | `panic_coming` | 8 s, y pasa a la cola cada 10 s |
| Quien llega | `panic_arrive` | 15 s |
| Quien recibe, web y app abierta | la lista de `panic_events`, `panic_off_duty_mine`, `web_listen` | 25 s, y se repite sola |

Con la app cerrada la sirena del teléfono no pasa por aquí: llega por el aviso del servidor.

**Si la sesión termina de verdad,** por la librería o por `SessionGuard`, pasa por una sola puerta, `SessionGuard.closed`. Guarda en el teléfono quién era, su rol y si este teléfono tenía un turno sin entregar (`GuardStore.dutyPostId`). Se guarda para que la explicación y el SOS sigan si cierran y abren la app. Se borra al entrar cualquier persona. Cerrar sesión a mano no pasa por ahí: sigue sin explicación ni SOS, como decidió Isaac.

- **El primer aviso manda.** El cierre puede llegar por la librería y por `SessionGuard.verify` a la vez, y la librería quita la sesión antes de que `verify` lea quién era. Por eso `verify` toma el usuario antes de preguntar, `closed` exige recibirlo, y un segundo aviso no cambia nada.
- **La pantalla de entrar escucha ese aviso,** también si ya estaba abierta: ahí muestra el mensaje y empieza a mandar los pánicos que quedaron en la cola.
- **Otra pestaña de la web.** La librería avisa a las demás pestañas sin decir el motivo, y puede ser un cierre a mano. Esa pestaña no adivina: dice que se cerró en otra y que ahí está la explicación. No guarda nada ni pisa lo que guardó la primera.
- **La garita vinculada con código** no tiene ficha ni rol: `AuthGate` recuerda que era garita y lo pasa como tal.

**El SOS en la pantalla de entrar** sale solo si la sesión la cerró el servidor, era un guarda, ese teléfono tenía un turno sin entregar y tiene su llave. Sin llave no se ofrece un botón que no puede funcionar: quedan los números de emergencia. Es el mismo `PanicButton`, con el mismo gesto, y usa la vía que ya existe: carril propio de Android con la llave del teléfono (`PanicLane.fire`) y, si no hay carril, la cola y `GuardStore.flushPanicsWithoutSession`. No hay función nueva en la base: `public.trigger_panic_ticket` ya recibe un pánico sin sesión, y sigue decidiendo ella si lo acepta (cuenta desactivada: no). La pantalla dice lo que de verdad pasó con el mismo `PanicProgress`.

**Si el servidor no acepta la llave** (42501: venció a los 30 días, el guarda abrió la app tres veces en otro teléfono (la base guarda las tres últimas llaves), la cuenta está desactivada, o mandó muchos seguidos), el teléfono no sabe cuál de las cuatro es, y sin sesión nadie más puede mandarlo. Hoy la pantalla se quedaría en "ENVIANDO PÁNICO…". Ahora `PanicProgress` tiene ese estado: llave no aceptada y sin sesión. Dice que no entró, que llame y que al entrar con su usuario sale solo; eso último ya lo hace `PanicLane.recover`, o la cola, y si la cuenta está desactivada no puede entrar. El SMS de respaldo del carril sale igual que hoy, y si la red lo confirma, manda "MENSAJE ENVIADO". El carril lo sigue probando cada minuto por 15 min, como hoy.
- Por el carril: `PanicLaneRule` ya lo marca; cambia el texto de su notificación cuando no hay sesión.
- Por la cola: `PanicTicket.send` hoy llama "rechazado" a cualquier 4xx. Pasa a distinguir por el código de la base, igual que el carril: 42501 es llave no aceptada, 22023 es un no definitivo ("NO SE PUDO ENVIAR", con el motivo que da la base) y lo demás se reintenta.

**El turno de monitoreo** sale de una función pura con cuatro datos: turno abierto, si confirmó presencia, desde cuándo no contesta el sistema, y si el dato es bueno. Da un solo título, una etiqueta, un mensaje y el renglón "De turno ahora". Ahí la persona sale solo mientras cuenta; hoy sale siempre que tenga turno abierto. Si el sistema no contesta, el renglón dice de qué hora es la lista, y no dice "nadie". Los 2 minutos son los de `private.monitor_on_duty`.

**La tarjeta de alertas** lleva su nombre propio (el del sitio) y se conserva aunque salga de la vista. Solo empieza de cero si cambia el sitio. Lo mismo la de supervisores, los avisos de este equipo y los mensajes sin leer: el nombre va dentro de cada tarjeta, no en cada pantalla que la usa.

## Qué se borra
- En `lib/auth/session_guard.dart`: la lista de códigos escrita ahí y la rama que toma 401 y 403 sin código por sesión cerrada.
- En `lib/screens/monitor/monitor_home.dart`: los textos de turno repartidos entre `_dutyCard` y `_lostBanner`, la etiqueta que solo miraba el último latido, y el agregado de la persona a "De turno ahora" sin mirar si cuenta.
- En `lib/screens/guard/guard_home.dart`: el armado del pánico por el carril, que pasa a `lib/panic/guard_panic.dart` para que lo usen las dos pantallas.

## Qué más cambia
- `lib/util/timed_http.dart`: pasa la renovación por `session_renewal.dart` y le pone el límite a ella y a `getUser`. Se borra de su comentario que la sesión "tiene sus propios tiempos": no los tenía.
- `lib/auth/auth_gate.dart`: cuando la librería cierra por `sessionExpired`, avisa a `SessionGuard.closed` antes de olvidar la ficha; distingue el aviso de otra pestaña y recuerda si era garita.
- `lib/screens/login_screen.dart`: el mensaje según el rol y el SOS.
- `lib/panic/panic_lane.dart`: el estado "llave no aceptada y sin sesión" y su texto.
- `lib/panic/panic_ticket.dart`: distingue la llave no aceptada, el no definitivo y lo que se reintenta.
- `lib/screens/guard/guard_store.dart`: la cola sin sesión devuelve qué pasó con cada pánico.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneRule.kt`: el texto de la notificación sin sesión. `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneStore.kt` y `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneService.kt` le pasan si el pánico se apretó sin sesión, que ya queda guardado.
- `lib/errors/error_reporter.dart`: no reporta la renovación que se va a reintentar; con la base ahogada, eso le sumaba pedidos.
- `lib/screens/admin/supervisors_status_card.dart`, `lib/push/push_status.dart`, `lib/alerts/unread_banner.dart`: su nombre propio.
- Sin migración y sin función de servidor. La web cambia al publicar; el teléfono necesita APK nuevo.

## Mensajes
| Quién | Cuándo | Qué ve |
|---|---|---|
| Todos | El servidor falla al renovar | Nada nuevo: siguen dentro |
| Guarda, teléfono con un turno sin entregar | El servidor cerró su sesión | "Su sesión se cerró en este teléfono, que tenía un turno sin entregar. Pasa si entró con su usuario en otro teléfono, si le cambiaron la clave o si desactivaron su cuenta. Entre de nuevo: ahí verá si su turno sigue abierto, y lo pendiente se envía. Si no puede entrar, llame a su supervisor." Debajo, el SOS: "¿Está en peligro? Mantenga presionado 2 segundos. No necesita entrar." |
| Ese guarda | Apretó el SOS y el servidor no acepta la llave | "EL PÁNICO NO HA ENTRADO AL SISTEMA". "Por ahora este teléfono no puede mandarlo sin su usuario. Llame ahora: las llamadas sí funcionan. Si puede, entre con su usuario y sale solo." Notificación: "El pánico no ha llegado al sistema. Llame a su supervisor, o abra la app y entre con su usuario para mandarlo." |
| Guarda sin turno | El servidor cerró su sesión | "Su sesión se cerró en este teléfono. Pasa si entró con su usuario en otro teléfono, si le cambiaron la clave o si desactivaron su cuenta. Entre de nuevo; si no puede, llame a su supervisor." y los números de emergencia. Sin SOS |
| Supervisor, monitoreo, administrador | Igual | "Su sesión se cerró. Pasa si le cambiaron la clave, si desactivaron su cuenta o si pasó mucho tiempo sin usarla. Mientras no entre, aquí no le suena ninguna alerta. Entre de nuevo; si no puede, avise a su administrador." El administrador lee "avise a su proveedor". Con los números de emergencia |
| Súper admin | Igual | "Su sesión se cerró. Pasa si se cambió la clave o si pasó mucho tiempo sin usarla. Entre de nuevo con su correo y su clave." |
| Cliente, condómino, o rol que no se pudo leer | Igual | "Su sesión se cerró. Entre de nuevo; si no puede, avise a su administrador." |
| Garita vinculada con código | Igual | "Esta computadora ya no está vinculada como garita. Pida al administrador un código nuevo y toque «Es la computadora de la garita: vincular con código». Si quedaron ingresos sin enviar, no salen con el código nuevo: avise al administrador para anotarlos." |
| Cualquiera, en la web | Se cerró en otra pestaña | "Su sesión se cerró en otra pestaña de este navegador. Si no la cerró usted, ahí se explica por qué. Entre de nuevo." |
| Monitoreo de turno | Todo bien | "Está de turno desde las 3:24 PM" · "Conectado" |
| Monitoreo de turno | El sistema no contesta, menos de 2 min | "Está de turno desde las 3:24 PM" · "Sin respuesta". "El sistema no contesta desde las 12:07 AM. Se reintenta solo." |
| Monitoreo de turno | 2 min o más | "Su turno sigue abierto, pero no está contando" · "Sin respuesta". "El sistema no contesta desde las 12:07 AM y aquí pueden faltar alertas. Si necesita saber algo, llame a los sitios. Deje esta página abierta: cuando conteste, vuelve a contar sola." |
| Monitoreo de turno | No confirmó su presencia | "Su turno sigue abierto, pero no está contando" · "Falta confirmar". "No confirmó que sigue ahí. Toque Volver al turno para que el monitoreo siga cubierto." |
| Monitoreo de turno | Las dos cosas | El mismo título · "Sin respuesta". "No confirmó que sigue ahí y el sistema no contesta desde las 12:07 AM. Toque Volver al turno: contará cuando el sistema conteste. Mientras tanto aquí pueden faltar alertas; si necesita saber algo, llame a los sitios." |
| Monitoreo | "De turno ahora", con el sistema contestando | "De turno ahora: Ana, Luis". Quien no confirmó su presencia no sale; si no queda nadie, "nadie", y si la empresa exige monitoreo, el aviso de siempre |
| Monitoreo | "De turno ahora", sin respuesta del sistema | "De turno a las 12:06 AM: Ana, Luis" |
| Monitoreo | Falla la lista de alertas | Las alertas que ya veía siguen ahí, con "No se pudo actualizar. Lo que ve es de las 12:06 AM." y "Reintentar" |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Al renovar contesta 408, 409, 425 o 429, con la librería real: la sesión sigue y al volver el servidor se renueva sola | `test/la_sesion_no_se_pierde_test.dart` |
| C2 | Al renovar llega un portal de Wi-Fi (200 con una página), un cuerpo vacío, un `{}`, una redirección o un 401 sin código: la sesión sigue | `test/la_sesion_no_se_pierde_test.dart` |
| C3 | Cada código de la lista cierra la sesión; un código desconocido no | `test/la_sesion_no_se_pierde_test.dart` |
| C4 | Renovar se cuelga: a los 25 s deja de esperar, la sesión sigue y la siguiente vuelta sale | `test/la_sesion_no_se_pierde_test.dart` |
| C5 | App quieta más tiempo que el permiso, sin señal y luego con 409: el guarda sigue en su pantalla, con su SOS y su puesto | `test/la_sesion_no_se_pierde_test.dart` |
| C6 | Lo mismo que C5 con supervisor y con monitoreo: siguen en su pantalla | `test/la_sesion_no_se_pierde_test.dart` |
| C7 | Se abre la app con el permiso vencido y el servidor contestando 409: abre con lo guardado, no en la pantalla de entrar | `test/la_sesion_no_se_pierde_test.dart` |
| C8 | Entrar con la clave mala: el rechazo llega tal cual, sin convertirse en 503 | `test/la_sesion_no_se_pierde_test.dart` |
| C9 | `getUser` contesta 401 sin código y la renovación sale bien: no se cierra. Si la renovación dice `session_not_found`: se cierra | `test/session_guard_test.dart` |
| C10 | El servidor cerró de verdad la sesión de un guarda con turno: ve la explicación y el SOS, también si cierra y abre la app | `test/sos_sin_sesion_test.dart` |
| C11 | Aprieta ese SOS sin carril de Android: sale por la llave del teléfono con su sitio y su puesto, una sola vez, y la pantalla dice "recibido" solo cuando contestan | `test/sos_sin_sesion_test.dart` |
| C12 | Ese SOS sin señal: dice que no ha salido, reintenta solo y sale al volver | `test/sos_sin_sesion_test.dart` |
| C13 | Por la cola, el servidor no acepta la llave (vencida, desplazada o cuenta desactivada): "EL PÁNICO NO HA ENTRADO AL SISTEMA" y los números para llamar; nunca se queda en "ENVIANDO" | `test/sos_sin_sesion_test.dart` |
| C14 | Con carril de Android: se usa `PanicLane.fire` con "sin sesión", y no sale otro por la cola | `test/sos_sin_sesion_test.dart` |
| C15 | Guarda que cerró sesión a mano, o sin turno abierto: no hay SOS en la pantalla de entrar | `test/sos_sin_sesion_test.dart` |
| C16 | Entra otra persona en ese teléfono: la explicación y el SOS del anterior desaparecen | `test/sos_sin_sesion_test.dart` |
| C17 | Supervisor, monitoreo, administrador, súper admin, cliente, condómino, garita y rol sin leer, con la sesión cerrada por el servidor: cada uno lee su mensaje | `test/sos_sin_sesion_test.dart` |
| C18 | Monitoreo con alertas a la vista y el sistema deja de contestar 4 minutos: las mismas alertas siguen, con la hora del dato, y nunca vuelve a la barra de carga | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C19 | Aparece y desaparece la franja o el aviso de presencia, o se baja la lista hasta el final: ninguna tarjeta empieza de cero | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C20 | Cambia el sitio en la ficha: la tarjeta de alertas sí empieza de cero, sin alertas del sitio anterior | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C21 | Las cinco situaciones del turno de monitoreo dan un título, una etiqueta y un mensaje; nunca "Está de turno" junto a "no está contando", ni la persona en "De turno ahora" mientras no cuenta | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C22 | El sistema vuelve: el turno cuenta de nuevo sin tocar nada si había confirmado su presencia, y las alertas se ponen al día | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C23 | El servidor contesta 409 durante 10 minutos, con la librería real: se cuentan los pedidos que salen a la red; no pasan de 12 por minuto, aunque la app siga pidiendo cosas. Igual con 503 | `test/la_sesion_no_se_pierde_test.dart` |
| C24 | Sin señal y vuelve la señal: renueva sin esperar. Entra otra persona durante la espera: su sesión no la hereda | `test/la_sesion_no_se_pierde_test.dart` |
| C25 | La renovación salió bien en el servidor y la respuesta se perdió: la siguiente, con la misma llave, conserva la sesión | `test/la_sesion_no_se_pierde_test.dart` |
| C26 | `getUser` se cuelga: a los 25 s deja de esperar, no cierra la sesión y la siguiente revisión sí pregunta | `test/session_guard_test.dart` |
| C27 | El cierre llega por la librería y por `SessionGuard` a la vez, en los dos órdenes, con un pánico en la cola: queda guardado quién era y el pánico sale | `test/session_guard_test.dart` |
| C28 | La pantalla de entrar ya estaba abierta cuando llega el aviso del cierre: muestra el mensaje y manda lo pendiente | `test/sos_sin_sesion_test.dart` |
| C29 | Otra pestaña recibe el cierre sin motivo: lee el mensaje de otra pestaña y no borra lo que guardó la primera | `test/sos_sin_sesion_test.dart` |
| C30 | Por el carril, el servidor no acepta la llave: la pantalla dice lo mismo que en C13; si el SMS se confirma, "MENSAJE ENVIADO"; si entra con su usuario, sale una sola vez | `test/sos_sin_sesion_test.dart` |
| C31 | Notificación del carril con la llave no aceptada: sin sesión dice que entre con su usuario; con sesión, el texto de hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicLaneRuleTest.kt` |
| C32 | El teléfono tenía un turno y la base ya lo cerró: el mensaje sigue siendo cierto, el SOS sale y la base decide como qué cuenta | `test/sos_sin_sesion_test.dart` |
| C33 | Guarda con turno sin entregar pero sin llave en ese teléfono: no hay botón SOS, sí los números de emergencia | `test/sos_sin_sesion_test.dart` |
| C34 | Un pánico de la cola con 408, 429 o 5xx se reintenta; con 22023 dice "NO SE PUDO ENVIAR" y el motivo | `test/sos_sin_sesion_test.dart` |
| C35 | El sistema no contesta: "De turno a las …" con la hora del dato, nunca "nadie" | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C36 | Permiso vencido, varias renovaciones fallidas y el servidor ya sano: el SOS en ruta del supervisor, el del administrador y el del guarda sin llave salen en 6 s o menos, en su primer intento | `test/la_sesion_no_se_pierde_test.dart` |
| C37 | Igual, atender un pánico: "Voy en camino" del supervisor, del administrador y del compañero, y "Atendiendo" de monitoreo quedan registrados en el primer intento, sin decir que el sistema no responde | `test/la_sesion_no_se_pierde_test.dart` |
| C38 | Igual, la web de quien recibe pánicos: la lista de pánicos abiertos vuelve a contestar en 6 s o menos desde que la pide | `test/la_sesion_no_se_pierde_test.dart` |
| C39 | La espera máxima del ritmo es menor que el tiempo de un intento de atender (`PanicAnswer.each`) y que los 8 s de los envíos de pánico: si alguien la alarga, falla | `test/la_sesion_no_se_pierde_test.dart` |

## En el teléfono, después de publicar
Guarda de turno en Seguridad Guatemala, con el APK nuevo: la app quieta más de una hora sin señal; al volver sigue dentro y con SOS. El 409 no se puede provocar en la real; en el emulador, contra un servidor de mentira.

## Reglas que toca
- Contrato de turnos R4 (el pánico nunca se bloquea): C10 a C14, C28, C30 a C34 y C36 a C39.
- "Un permiso vencido nunca es sesión cerrada" (18 dic): C1 a C7, C9 y C23 a C26.
- "Con la clave cambiada y la cuenta activa, el pánico siempre llega; con la cuenta desactivada, se rechaza" (18 dic): C11 y C13.
- "Quien cerró sesión no tiene botón de pánico" (24 dic): C15.
- Ninguna alerta cambia de color, de tiempos ni de a quién le suena.

## Decidido por Claude
- El SOS en la pantalla de entrar para el guarda con turno abierto al que el servidor le cerró la sesión. Agrega un botón donde no había: se le muestra a Isaac antes de fusionar.
- Eso cambia una decisión anterior, según la nota del proyecto: pánico en la pantalla de entrar "solo en teléfono registrado del sitio, cuando exista vinculación". El motivo era que la app es pública y cualquiera podría apretarlo. Aquí no puede: solo sale en un teléfono donde ese guarda tenía su turno y su llave. Pero no exige que sea un teléfono registrado, y eso se le dice a Isaac.
- El guarda sin turno al que el servidor le cierra la sesión se queda sin SOS, aunque la regla base 20 le da uno fuera de turno cuando está dentro. Se le dejan los números de emergencia.
- El supervisor y el administrador pierden en ese caso su SOS en ruta. No se arregla aquí: su SOS va con la sesión y la base solo da llave a los guardas; darles una es una migración y otra decisión.
- El ritmo de las renovaciones: una cada 5 a 6 s mientras el servidor falle, igual para todo. Se descartó la puerta única de llamadas de pánico: con esta espera no hace falta.
- Un código desconocido conserva la sesión. El riesgo es quedarse dentro con un permiso que ya no renueva: la base rechaza todo igual, y la persona puede cerrar sesión a mano.

## Qué queda para después
- Sin carril de Android (la web), un SOS apretado en la pantalla de entrar y aún sin salir deja de reintentarse si entra otra persona; sale cuando el primero vuelva a entrar. En el APK el carril sigue solo.
- Los ingresos sin enviar de una garita que se desvincula: cada código nuevo crea otro usuario de garita y los registros quedan a nombre del anterior, sin forma de mandarlos. Ya pasa hoy. Es de la garita, no de esta causa: va en otro PR.
- **Segunda parte:** una sola regla que diga quién falló (el sistema, el internet o el teléfono) y todas las pantallas la usen. Ahí entran "No hay señal" con buen Wi-Fi, los textos en inglés y lo aprendido en el PR 278.
- **Tercera parte, en la base:** que sepa cuándo estuvo caída, para "Sin señales" y "¿Qué pasó con el teléfono?". Visto en el teléfono de pruebas el 27 dic: esa pregunta le corre el plazo a un guarda que no puede contestarla porque está fuera de la app, y su supervisor lo ve de turno como si nada. Entran los dos: que el plazo no corra sin sesión y que el supervisor lo vea.
