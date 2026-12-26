# Diseño: un caso abierto no se vuelve a pedir solo

## Causa raíz
**Qué pasa.** Con un caso de pánico **ya cerrado** en pantalla, la web de administración hace casi cinco veces más pedidos que con el panel solo, sin que nada cambie. Medido el 26 dic en una base propia con las migraciones de `app-login`:

| Qué hay en pantalla (administración) | Pedidos cada 15 s | Pedidos a la vez |
|---|---|---|
| El panel, sin nada abierto | 10,5 | 3 |
| El caso sin cerrar | 52 | 12 |
| El mismo caso, ya cerrado | 48,5 | 14 |
| El caso cerrado, y cada respuesta tarda 5 s más | 45 | 26 |

**Por qué.** Nace en la app. Es un circuito:
1. La conversación (`alert_chat.dart`) se carga cada 10 s, también con el caso cerrado.
2. Cada carga marca "leído" y llama a `AlertLive.refresh()`.
3. `refresh()` avisa "algo cambió" (`tick`) siempre, aunque no haya cambiado nada.
4. Con ese aviso se vuelven a cargar el expediente (`case_panel.dart`, dos a la vez si se llegó desde la hoja de la alerta), la tarjeta del sitio y el panel completo que quedó debajo.

La conversación, el expediente y la tarjeta del sitio, además, piden de nuevo aunque lo anterior no haya terminado. Por eso, cuando la base tarda, los pedidos se enciman y crecen.

**Qué más sale de lo mismo.** Le pasa a supervisor y monitoreo con una conversación abierta. Una respuesta vieja que llega tarde puede pintar encima de una más nueva.

**Qué no se afirma.** Esto es carga de sobra que empeora un rato lento. No es lo que inició el corte del 25 dic: empezó antes de abrir el caso, y con la base local limitada a una décima de procesador el caso abierto, solo, no la saturó.

## Función dueña de la regla
- ¿Cuándo se vuelve a pedir una lectura, y cuántas van a la vez?: `lib/util/lectura.dart`
- ¿Cambió algo en las alertas que obligue a recargar?: `lib/alerts/alert_live.dart`

## Cómo decide
**La lectura** nace de `CoalescedLoader`, que ya usan los tres inicios:
- Una a la vez. Lo que se pida mientras tanto se junta en una sola vuelta al terminar.
- Si falla, la siguiente espera el doble, hasta 60 s. Al primer acierto vuelve a su ritmo.
- Una respuesta de una vuelta vieja no pinta sobre una más nueva, ni sobre una pantalla cerrada.
- Una pantalla tapada por otra no pide. Al volver a verse, pide una vez si hubo un cambio.
- "Reintentar", y lo que hace la persona (responder, cerrar), piden ya. Si hay una en camino, sale otra al terminar.

**El aviso de cambio** sube solo por tres cosas: llegó un cambio en vivo, cambió la lista de mensajes sin leer, o pasó un minuto (respaldo por si la conexión en vivo falla). Marcar "leído" actualiza la lista; si la lista queda igual, no avisa.

**La conversación** se actualiza con la conexión en vivo. El respaldo es cada 60 s con la conexión buena y cada 10 s, como hoy, si se cae. "Leído" se marca al abrir y cuando llega un mensaje de otra persona, no en cada vuelta.

## Qué se borra
- `lib/alerts/coalesced_loader.dart`: su regla pasa a `lib/util/lectura.dart`.
- El reloj propio de 10 s de `lib/screens/sites/alert_chat.dart`.
- La carga directa con cada aviso de `lib/screens/sites/case_panel.dart` y `lib/screens/sites/site_alerts_card.dart`.
- El aviso sin cambio de `AlertLive.refresh()` en `lib/alerts/alert_live.dart`.

## Qué más cambia
- `lib/screens/admin/admin_home.dart`, `lib/screens/supervisor/supervisor_home.dart` y `lib/screens/monitor/monitor_home.dart`: usan la dueña nueva con el mismo mínimo de 8 s.
- `lib/screens/admin/alert_views.dart`: el expediente de la hoja queda quieto mientras la conversación lo tapa.
- `test/coalesced_loader_test.dart`: sus casos pasan a la prueba de la dueña.
- No hay migración, permiso, función de servidor ni mensaje nuevo. No se toca el pánico: su lectura cada 20 s, su sirena y su cola siguen igual.
- **Queda para otro diseño:** los demás relojes propios (pánico, alarmas de la página, cubrir, teléfonos, pantallas del guarda) y cancelar lo que ya nadie espera en `lib/util/timed_http.dart`. La prueba C16 lleva la lista de esos archivos y solo se puede achicar.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Administración deja abierto un caso cerrado y nada cambia: los pedidos no pasan de 1,5 veces los del panel solo | `auditoria/locales/caso-abierto-pedidos.js` |
| C2 | Lo mismo con el caso sin cerrar y nada cambiando | `auditoria/locales/caso-abierto-pedidos.js` |
| C3 | Supervisor y monitoreo con la conversación abierta: el mismo tope | `auditoria/locales/caso-abierto-pedidos.js` |
| C4 | La base tarda 5 s: hay una sola carga en camino por pantalla | `test/lectura_test.dart` |
| C5 | Llegan diez avisos durante una carga: al terminar sale una sola más | `test/lectura_test.dart` |
| C6 | La carga vieja contesta después de la nueva: no pinta encima | `test/lectura_test.dart` |
| C7 | Falla varias veces: espera 20, 40 y 60 s; al acertar recupera su ritmo | `test/lectura_test.dart` |
| C8 | La persona toca "Reintentar" en medio de la espera: pide ya | `test/lectura_test.dart` |
| C9 | Se cierra la pantalla con una carga en camino: no pinta ni da error | `test/lectura_test.dart` |
| C10 | El guarda escribe con la conversación abierta: se ve en segundos y queda leído | `auditoria/locales/caso-abierto-pedidos.js` |
| C11 | Se cae la conexión en vivo y el guarda escribe: se ve en 10 s o menos, como hoy | `test/caso_abierto_test.dart` |
| C12 | Otra persona cierra el caso que estoy mirando: cambia a "Cerrado" en segundos | `auditoria/locales/caso-abierto-pedidos.js` |
| C13 | Cambia una alerta mientras el panel está tapado: al volver, el panel ya trae el cambio | `test/caso_abierto_test.dart` |
| C14 | Marcar "leído" sin mensajes nuevos: nadie se recarga | `test/caso_abierto_test.dart` |
| C15 | Entra un pánico con un caso abierto en pantalla: la pantalla roja sale y suena igual que hoy | `auditoria/locales/caso-abierto-pedidos.js` |
| C16 | Alguien agrega una lectura con reloj propio: la prueba recorre `lib/` y falla | `test/lectura_test.dart` |
| C17 | La app o la pestaña vuelve al frente: pide de una vez | `test/caso_abierto_test.dart` |

## Decidido por Claude
- Respaldo de la conversación cada 60 s cuando la conexión en vivo funciona. No cambia quién puede, a quién le suena ni quién responde.
- Una pantalla tapada no se recarga hasta volver a verse. No cambia quién puede, a quién le suena ni quién responde.
