# Diseño: un caso abierto no se vuelve a pedir solo

## Causa raíz
**Qué pasa.** Con un caso de pánico **ya cerrado** en pantalla, la web de administración hace casi cinco veces más pedidos que con el panel solo, sin que nada cambie. Medido el 26 dic en una base propia con las migraciones de `app-login`:

| Qué hay en pantalla (administración) | Pedidos cada 15 s | Pedidos a la vez |
|---|---|---|
| El panel, sin nada abierto | 10,5 | 3 |
| El caso sin cerrar | 52 | 12 |
| El mismo caso, ya cerrado | 48,5 | 14 |
| El caso cerrado, y cada respuesta tarda 5 s más | 45 | 26 |

**Por qué.** Para saber si algo cambió, la app vuelve a pedirlo todo. Nace en la pantalla y es un circuito:
1. La conversación se carga entera cada 10 s, también con el caso cerrado.
2. Cada carga marca "leído" y llama a `AlertLive.refresh()`.
3. `refresh()` avisa "algo cambió" siempre, aunque no haya cambiado nada.
4. Con ese aviso se recargan el expediente (dos veces si se llegó desde la hoja de la alerta), la tarjeta del sitio y el panel de atrás.

Además, la conversación, el expediente y la tarjeta piden de nuevo aunque lo anterior no haya terminado. Si la base tarda, los pedidos se enciman.

**Qué más sale de lo mismo.** Le pasa a supervisor y monitoreo con una conversación abierta. Una respuesta vieja que llega tarde puede pintar encima de una más nueva.

**Qué no se afirma.** Es carga de sobra que empeora un rato lento. No es lo que inició el corte del 25 dic.

## Qué respaldaba ese reloj
Quitarlo sin más haría que algunos datos llegaran tarde: es el único que trae lo que no llega en vivo. "Vivo" es la conexión en vivo de `alert_live.dart`.

| Dato en pantalla | De dónde sale | ¿Llega en vivo hoy? |
|---|---|---|
| Estado, quién va, quién cubre, número, color y grupo | `alerts` y `alert_card` | Sí, salvo lo que cambia solo con la hora |
| Mensajes | `alert_messages` | Sí |
| Historia del caso | `alert_case_events` | No se escucha |
| Consecuencia y su historia | `case_consequences`, `case_consequence_events` | No se escucha |
| A quién se avisó | `push_outbox`, por `alert_rings` | **No** |
| Cuenta de SMS del pánico | `panic_events` | No se escucha |
| "¿Qué pasó?" y si coincide | `alert_returns`, por `alert_return_info` | No |
| "Leído", que cierra el pedido de foto | `alert_mark_seen` | Se reintenta cada 10 s |
| Enlace de la foto | Depósito, vence en 1 hora | Se renueva en cada carga |

La conexión en vivo tampoco alcanza sola: un corte mudo tarda hasta 50 s en notarse y al volver no repite lo perdido. Por eso este diseño **no depende de saber si está buena**.

## Función dueña de la regla
- ¿Cambió algo en este caso?: `public.alert_case_stamp`
- ¿Cuándo se pregunta por un caso abierto y cuándo se recarga?: `lib/alerts/case_watch.dart`
- ¿Cambió algo en la lista de alertas?: `lib/alerts/alert_live.dart`
- ¿Cuántas cargas de una pantalla van a la vez?: `lib/alerts/coalesced_loader.dart`

## Cómo decide
**Se conserva el ritmo de 10 s, pero se pregunta una sola cosa: "¿cambió algo?".** `alert_case_stamp` devuelve una huella corta de todo lo de la tabla de arriba, salvo "leído" y el enlace. Si la huella es la misma, no se pide nada más. Si cambió, se recargan la conversación y el expediente.

Probado en base local: la huella no se mueve cuando nada cambia, ni cuando una alerta se reescribe igual. Sí cambia con un aviso que no se entregó, una cuenta de SMS, un mensaje y una nota. Tarda unos 4 ms y sale igual para administración, supervisor y monitoreo.

**La huella** usa las mismas funciones que la pantalla (`alert_card`, `alert_rings`, `alert_return_info`): no repite ninguna regla. Corre con los permisos de quien pregunta. Quien no ve la alerta recibe vacío.

**El vigilante del caso** (`case_watch.dart`), uno por caso aunque lo miren dos piezas:
- Pregunta al abrir, cada 10 s, con cada aviso en vivo y al volver la app al frente. En segundo plano no pregunta.
- Si a los 10 s la pregunta anterior no ha contestado, sale otra: hasta dos a la vez. Vale la que salió más tarde.
- No alarga la espera cuando falla. Es una pregunta liviana, y así el dato vuelve a los 10 s de volver la señal.
- Una huella se da por vista solo cuando la recarga terminó bien. Si la recarga falla, la siguiente vuelta la repite.
- Huella igual = el dato es bueno a esta hora. Se actualizan la hora del último dato y los "hace 3 min".

**Lo que hace la persona** (responder, cubrir, llegar, cerrar, pasar, reabrir, consecuencia), si el servidor lo aceptó, recarga ya la conversación, el expediente y la lista, sin preguntar la huella ni esperar la conexión en vivo.

**"Leído"** se marca al abrir y con cada mensaje nuevo de otra persona. Si falla, se repite cada 10 s hasta que el servidor conteste. En un pedido de foto, el caso cerrado se muestra al momento, como hoy.

**La lista de alertas** avisa por un cambio en vivo, por una acción propia, si cambió lo que está sin leer, o cada minuto. Marcar "leído" sin que cambie la lista no avisa.

**Las cargas grandes** (conversación, expediente, tarjeta y los inicios):
- Una a la vez por pieza. Lo que se pida mientras tanto se junta en una sola carga al terminar.
- Conversación, expediente y tarjeta no esperan nada entre una y otra. Los inicios siguen con 8 s.
- El enlace de la foto tiene 10 s: si no llega, se ve todo lo demás y se dice que falta la foto. El que ya se tenía se conserva, y se renueva a los 50 minutos.
- Ninguna carga ocupa el turno más de 90 s: cuenta como fallo, se dice en pantalla y lo que conteste después no pinta.
- "Reintentar" pide ya. Si hay una en camino, sale otra al terminar.

**Hojas y diálogos** no detienen nada: sin cambios no hay carga, así que no hace falta saber qué pantalla tapa a cuál.

## Cuánto tarda en verse
| Situación | Hoy | Con el cambio |
|---|---|---|
| Conexión en vivo buena: mensaje o cambio de estado | Segundos | 3 s |
| Aviso no entregado, cuenta de SMS, "¿Qué pasó?" | Hasta 10 s, más la carga | Hasta 10 s, más la carga |
| Conexión en vivo caída, avisada o muda, con internet | Hasta 10 s, más la carga | Hasta 10 s, más la carga |
| Sin internet: aparece "No se pudo actualizar", con la hora del último dato | Al fallar; si queda colgada, a los 25 s | Igual |
| Vuelve el internet | Hasta 10 s, más la carga | Igual; hasta 25 s si las dos preguntas quedaron colgadas |
| La base tarda 20 s y llega un mensaje con una carga en camino | Se enciman | Espera a que termine esa y sale otra |

## Qué se borra
- El reloj de 10 s y la conexión en vivo propia de `lib/screens/sites/alert_chat.dart`. Queda una sola, la de `alert_live.dart`.
- El aviso sin cambio de `AlertLive.refresh()` en `lib/alerts/alert_live.dart`.
- La recarga con cualquier aviso de `lib/screens/sites/case_panel.dart`: pasa a escuchar solo a su caso.
- La recarga encimada de `lib/screens/sites/site_alerts_card.dart`.

## Qué más cambia
- Una migración con `public.alert_case_stamp`: solo lee, no cambia tablas, permisos ni alertas. La base se publica antes que la app; la app vieja sigue igual.
- `lib/alerts/coalesced_loader.dart`: gana el tope de 90 s. Los inicios no se tocan.
- `lib/widgets/load_state.dart`: el enlace de la foto usa su límite de 10 s al pedir las partes.
- `supabase/tests/una_regla_un_dueno.sql` y `docs/mapa-de-pantallas.md`.
- La pantalla roja, la sirena, la lectura del pánico cada 20 s y las colas del teléfono siguen igual.
- **Queda para otro diseño:** los demás relojes propios de la app.

## Orden con otros PR
Va **después del 269**: cambia los mismos tres archivos y ya tiene su diseño aprobado. Con el 270 no comparte archivos de código. El 226 sigue siendo dueño de escalar y cerrar: aquí solo se lee lo que esas funciones contesten.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Un caso cerrado queda abierto en pantalla y nada cambia: no más de 1,5 veces los pedidos del panel solo. Con administración, supervisor y monitoreo | `auditoria/locales/caso-abierto-pedidos.js` |
| C2 | Lo mismo con el pánico sin cerrar, mientras nada cambie | `auditoria/locales/caso-abierto-pedidos.js` |
| C3 | Se llega desde la hoja de la alerta, con dos expedientes montados: una sola pregunta cada 10 s | `test/caso_abierto_test.dart` |
| C4 | El guarda escribe: se ve en 3 s y queda leído. Los tres roles | `auditoria/locales/caso-abierto-pedidos.js` |
| C5 | Otra persona cierra el caso que miro: cambia en 3 s. Los tres roles | `auditoria/locales/caso-abierto-pedidos.js` |
| C6 | Pánico abierto y un aviso pasa a "NO se pudo entregar": se ve en 12 s | `auditoria/locales/caso-abierto-pedidos.js` |
| C7 | Cambia la cuenta de SMS del pánico: se ve en 12 s | `auditoria/locales/caso-abierto-pedidos.js` |
| C8 | La conexión en vivo se corta sin avisar y el guarda escribe: se ve en 12 s | `test/caso_abierto_test.dart` |
| C9 | Un mensaje entra durante el corte y la conexión vuelve: aparece | `test/caso_abierto_test.dart` |
| C10 | Sin internet 5 minutos: sale "No se pudo actualizar" con la hora del último dato; al volver se pone al día solo | `test/caso_abierto_test.dart` |
| C11 | La base tarda 20 s: una carga por pieza y hasta dos preguntas a la vez | `test/caso_abierto_test.dart` |
| C12 | La huella cambió y la recarga falló: la siguiente vuelta la repite | `test/caso_abierto_test.dart` |
| C13 | El enlace de la foto no contesta nunca: se ve todo lo demás, se dice que falta la foto y el expediente sigue vivo | `test/caso_abierto_test.dart` |
| C14 | Una carga no termina nunca: a los 90 s se dice y suelta el turno | `test/coalesced_loader_test.dart` |
| C15 | La carga vieja contesta después del tope o de la nueva: no pinta encima | `test/coalesced_loader_test.dart` |
| C16 | Llegan diez avisos durante una carga: al terminar sale una más | `test/coalesced_loader_test.dart` |
| C17 | Respondo con la conexión en vivo caída: mi mensaje, el expediente y la lista se ponen al día ya | `test/caso_abierto_test.dart` |
| C18 | El servidor rechaza lo que hice: se dice por qué y no se recarga nada | `test/caso_abierto_test.dart` |
| C19 | "Leído" falla al ver la foto pedida: se repite y el caso se cierra | `test/caso_abierto_test.dart` |
| C20 | Marcar "leído" sin nada nuevo: nadie se recarga | `test/caso_abierto_test.dart` |
| C21 | Se abre el diálogo de cerrar o la hoja: lo de atrás sigue al día | `test/caso_abierto_test.dart` |
| C22 | El caso queda abierto más de una hora: la foto se sigue viendo | `test/caso_abierto_test.dart` |
| C23 | La app vuelve al frente: pregunta de una vez. En segundo plano no pregunta | `test/caso_abierto_test.dart` |
| C24 | Entra otro pánico con un caso abierto en pantalla: la pantalla roja sale y suena igual que hoy | `auditoria/locales/caso-abierto-pedidos.js` |
| C25 | Cada dato de la tabla cambia: la huella cambia. Nada cambia, o la alerta se reescribe igual: no cambia | `supabase/tests/huella_del_caso.sql` |
| C26 | Otra empresa, un cliente sin permiso o alguien sin sesión pide la huella: vacío o rechazado | `supabase/tests/huella_del_caso.sql` |
| C27 | Alguien agrega al expediente un dato que la huella no mira: la prueba lo detecta y falla | `test/caso_abierto_test.dart` |

## Decidido por Claude
Nada de esto cambia quién puede, a quién le suena ni quién responde.
- Se conserva el ritmo de 10 s, también en un caso cerrado, porque cada vuelta es una sola pregunta.
- Con la base lenta, un mensaje espera a que termine la carga en camino, hasta 25 s por consulta.
- Si vuelve el internet con las dos preguntas colgadas, puede tardar hasta 25 s y no 10.
- Topes: 10 s para el enlace de la foto y 90 s para una carga completa.
- "Leído" se marca al abrir y con mensaje ajeno, no en cada vuelta.
