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

Además, renovar es la única consulta sin tiempo límite: si se cuelga, se cuelga todo lo que espera el permiso.

**2. La lista de alertas de monitoreo.** Reproducido en una prueba de pantalla. Las tarjetas van en una lista sin nombre propio. Cuando falla "quién está de turno" se agrega una franja arriba, todas se corren un lugar y Flutter toma la de alertas por otra: bota las alertas que ya se veían y vuelve a "cargando" hasta 25 s más. Lo mismo hace el aviso "No confirmó su presencia", y también bajar la lista hasta que la tarjeta sale de la vista. La tarjeta de supervisores pierde lo suyo igual.

**3. En esa misma pantalla,** "está de turno", "sin conexión" y "dejó de contar" se deciden en tres sitios que no se miran: salen juntos "Dejó de contar como de turno" y "Está de turno desde…".

## Función dueña de la regla
- Qué respuesta prueba que la sesión terminó: `lib/auth/session_end.dart`
- Qué se le dice y qué puede hacer quien perdió la sesión: `lib/auth/session_guard.dart`
- Qué dice monitoreo de su propio turno: `lib/screens/monitor/monitor_duty.dart`
- Cuándo la tarjeta de alertas empieza de cero: `lib/screens/sites/site_alerts_card.dart`

## Cómo decide
**La sesión terminó solo si el servidor lo dice con uno de estos códigos** (sacados del código del servidor de sesiones): `refresh_token_not_found`, `refresh_token_already_used`, `session_not_found`, `session_expired`, `user_not_found`, `user_banned`, y al renovar también `validation_failed` (la llave guardada no es válida y nunca lo será). Lista cerrada.

Al renovar, `TimedClient` le pregunta a `session_end.dart` antes de que la librería lea la respuesta. Hay tres salidas:
1. Trae una sesión nueva: pasa igual.
2. Trae un código de la lista: pasa igual y la librería cierra.
3. **Todo lo demás** (409, 429, 401 sin código, página de un portal de Wi-Fi, respuesta vacía, redirección, un código nuevo): no prueba nada. Se le entrega a la librería como 503, y ella conserva la sesión y reintenta sola.

La renovación tiene el mismo límite que las demás consultas (`kReadWait`, 25 s), y si vence cuenta como la salida 3. Entrar con clave no se toca: ahí un rechazo se muestra tal cual.

`SessionGuard.isRevokedError` usa la misma lista. Deja de tomar un 401 o 403 sin código por "sesión cerrada": primero renueva, como ya hace con `bad_jwt`, y decide lo que diga la renovación.

**Si la sesión termina de verdad,** por la librería o por `SessionGuard`, pasa por una sola puerta, `SessionGuard.closed`. Guarda en el teléfono quién era, su rol y si aquí quedó un turno abierto (`GuardStore.dutyPostId`). Se guarda para que la explicación y el SOS sigan si cierran y abren la app. Se borra al entrar cualquier persona. Cerrar sesión a mano no pasa por ahí: sigue sin explicación ni SOS, como decidió Isaac.

**El SOS en la pantalla de entrar** sale solo si la sesión la cerró el servidor, era un guarda y quedó un turno abierto en ese teléfono. Es el mismo `PanicButton`, con el mismo gesto, y usa la vía que ya existe: carril propio de Android con la llave del teléfono (`PanicLane.fire`) y, si no hay carril, la cola y `GuardStore.flushPanicsWithoutSession`. No hay función nueva en la base: `public.trigger_panic_ticket` ya recibe un pánico sin sesión, y sigue decidiendo ella si lo acepta (cuenta desactivada: no). La pantalla dice lo que de verdad pasó con el mismo `PanicProgress`.

**El turno de monitoreo** sale de una función pura con cuatro datos: turno abierto, si confirmó presencia, desde cuándo no contesta el sistema, y si el dato es bueno. Da un solo título, una etiqueta y un mensaje. Los 2 minutos son los de `private.monitor_on_duty`.

**La tarjeta de alertas** lleva su nombre propio (el del sitio) y se conserva aunque salga de la vista. Solo empieza de cero si cambia el sitio. Lo mismo la de supervisores, los avisos de este equipo y los mensajes sin leer: el nombre va dentro de cada tarjeta, no en cada pantalla que la usa.

## Qué se borra
- En `lib/auth/session_guard.dart`: la lista de códigos escrita ahí y la rama que toma 401 y 403 sin código por sesión cerrada.
- En `lib/screens/monitor/monitor_home.dart`: los textos de turno repartidos entre `_dutyCard` y `_lostBanner`, y la etiqueta que solo miraba el último latido.
- En `lib/screens/guard/guard_home.dart`: el armado del pánico por el carril, que pasa a `lib/panic/guard_panic.dart` para que lo usen las dos pantallas.

## Qué más cambia
- `lib/util/timed_http.dart`: aplica la decisión y el límite a la renovación. Se borra de su comentario que la sesión "tiene sus propios tiempos": no los tenía.
- `lib/auth/auth_gate.dart`: cuando la librería cierra por `sessionExpired`, avisa a `SessionGuard.closed` antes de olvidar la ficha.
- `lib/screens/login_screen.dart`: el mensaje según el rol y el SOS.
- `lib/errors/error_reporter.dart`: no reporta la renovación que se va a reintentar; con la base ahogada, eso le sumaba pedidos.
- `lib/screens/admin/supervisors_status_card.dart`, `lib/push/push_status.dart`, `lib/alerts/unread_banner.dart`: su nombre propio.
- Sin migración y sin función de servidor. La web cambia al publicar; el teléfono necesita APK nuevo.

## Mensajes
| Quién | Cuándo | Qué ve |
|---|---|---|
| Todos | El servidor falla al renovar | Nada nuevo: siguen dentro |
| Guarda con turno abierto en ese teléfono | El servidor cerró su sesión | "Su sesión se cerró en este teléfono y aquí quedó un turno abierto. Pasa si entró con su usuario en otro teléfono, si le cambiaron la clave o si desactivaron su cuenta. Entre de nuevo: lo pendiente se envía al entrar. Si no puede entrar, llame a su supervisor." Debajo, el SOS: "¿Está en peligro? Mantenga presionado 2 segundos. No necesita entrar." |
| Guarda sin turno | Igual | "Su sesión se cerró en este teléfono. Pasa si entró con su usuario en otro teléfono, si le cambiaron la clave o si desactivaron su cuenta. Entre de nuevo; si no puede, llame a su supervisor." y los números de emergencia. Sin SOS |
| Supervisor, monitoreo, administrador | Igual | "Su sesión se cerró. Pasa si le cambiaron la clave, si desactivaron su cuenta o si pasó mucho tiempo sin usarla. Mientras no entre, aquí no le suena ninguna alerta. Entre de nuevo; si no puede, avise a su administrador." El administrador lee "avise a su proveedor". Con los números de emergencia |
| Cliente, condómino | Igual | "Su sesión se cerró. Entre de nuevo; si no puede, avise a su administrador." |
| Monitoreo de turno | Todo bien | "Está de turno desde las 3:24 PM" · "Conectado" |
| Monitoreo de turno | El sistema no contesta, menos de 2 min | "Está de turno desde las 3:24 PM" · "Sin respuesta". "El sistema no contesta desde las 12:07 AM. Se reintenta solo." |
| Monitoreo de turno | 2 min o más | "Su turno sigue abierto, pero no está contando" · "Sin respuesta". "El sistema no contesta desde las 12:07 AM y aquí pueden faltar alertas. Si necesita saber algo, llame a los sitios. Deje esta página abierta: cuando conteste, vuelve a contar sola." |
| Monitoreo de turno | No confirmó su presencia | "Su turno sigue abierto, pero no está contando" · "Falta confirmar". "No confirmó que sigue ahí. Toque Volver al turno para que el monitoreo siga cubierto." |
| Monitoreo de turno | Las dos cosas | El mismo título · "Sin respuesta". "No confirmó que sigue ahí y el sistema no contesta desde las 12:07 AM. Toque Volver al turno: contará cuando el sistema conteste. Mientras tanto aquí pueden faltar alertas; si necesita saber algo, llame a los sitios." |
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
| C13 | Ese SOS con la cuenta desactivada: "NO SE PUDO ENVIAR" y los números para llamar | `test/sos_sin_sesion_test.dart` |
| C14 | Con carril de Android: se usa `PanicLane.fire` con "sin sesión", y no sale otro por la cola | `test/sos_sin_sesion_test.dart` |
| C15 | Guarda que cerró sesión a mano, o sin turno abierto: no hay SOS en la pantalla de entrar | `test/sos_sin_sesion_test.dart` |
| C16 | Entra otra persona en ese teléfono: la explicación y el SOS del anterior desaparecen | `test/sos_sin_sesion_test.dart` |
| C17 | Supervisor, monitoreo, administrador, cliente y condómino con la sesión cerrada por el servidor: cada uno lee su mensaje | `test/sos_sin_sesion_test.dart` |
| C18 | Monitoreo con alertas a la vista y el sistema deja de contestar 4 minutos: las mismas alertas siguen, con la hora del dato, y nunca vuelve a la barra de carga | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C19 | Aparece y desaparece la franja o el aviso de presencia, o se baja la lista hasta el final: ninguna tarjeta empieza de cero | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C20 | Cambia el sitio en la ficha: la tarjeta de alertas sí empieza de cero, sin alertas del sitio anterior | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C21 | Las cinco situaciones del turno de monitoreo dan un título, una etiqueta y un mensaje; nunca "Está de turno" junto a "no está contando" | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |
| C22 | El sistema vuelve: el turno cuenta de nuevo sin tocar nada si había confirmado su presencia, y las alertas se ponen al día | `test/monitoreo_no_pierde_lo_que_veia_test.dart` |

## En el teléfono, después de publicar
Guarda de turno en Seguridad Guatemala, con el APK nuevo: la app quieta más de una hora sin señal; al volver sigue dentro y con SOS. El 409 no se puede provocar en la real; en el emulador, contra un servidor de mentira.

## Reglas que toca
- Contrato de turnos R4 (el pánico nunca se bloquea): C10 a C14.
- "Un permiso vencido nunca es sesión cerrada" (18 dic): C1 a C7 y C9.
- "Con la clave cambiada y la cuenta activa, el pánico siempre llega; con la cuenta desactivada, se rechaza" (18 dic): C11 y C13.
- "Quien cerró sesión no tiene botón de pánico" (24 dic): C15.
- Ninguna alerta cambia de color, de tiempos ni de a quién le suena.

## Decidido por Claude
- El SOS en la pantalla de entrar para el guarda con turno abierto al que el servidor le cerró la sesión. Agrega un botón donde no había: se le muestra a Isaac antes de fusionar.
- Un código desconocido conserva la sesión. El riesgo es quedarse dentro con un permiso que ya no renueva: la base rechaza todo igual, y la persona puede cerrar sesión a mano.

## Qué queda para después
- **Segunda parte:** una sola regla que diga quién falló (el sistema, el internet o el teléfono) y todas las pantallas la usen. Ahí entran "No hay señal" con buen Wi-Fi, los textos en inglés y lo aprendido en el PR 278.
- **Tercera parte, en la base:** que sepa cuándo estuvo caída, para "Sin señales" y "¿Qué pasó con el teléfono?".
