# Diseño: una consulta lenta no se amontona

## Causa raíz
**Qué pasa.** Cuando la base se pone lenta, las páginas abiertas le siguen preguntando y no la dejan recuperarse. Medido en staging el 26 dic, de 3:20 a 3:41 AM de Guatemala, con tres personas (corrida 51925493897):

| Hora | Consultas esperando | Ya abandonadas por la app | La más vieja |
|---|---|---|---|
| 3:20:10 | 22 | 0 | 1 s |
| 3:21:55 | 102 | 36 | 50 s |
| 3:27:55 | 483 | 459 | 234 s |
| 3:41:49, con esas páginas ya cerradas | 0 | 0 | 0 s |

En lo peor, 95 de cada 100 consultas ya no las esperaba nadie. La base nunca trabajó en más de 11 a la vez: casi todas hacían fila antes de entrar. Lo que se agota es el procesador: 187 de las 216 consultas vistas trabajando no esperaban nada; el disco sale 2 veces y los candados ninguna.

**Por qué.** Nace en la app:
1. `lib/util/timed_http.dart` deja de esperar a los 25 s, pero no cancela.
2. Cada pantalla repite con su propio reloj sin mirar si la anterior terminó. Las que más se juntaron: alertas, mensajes, pánicos y perfiles.

**Qué más sale de lo mismo.** Una respuesta vieja puede pintar encima de una nueva. Y la página pregunta por las alarmas con solo 10 s de espera: con la base contestando en 15 s, nunca recibe una respuesta.

**Lo que este diseño NO arregla.** Hay una segunda causa. A los 15 segundos de aparecer la primera alerta, con 22 consultas y ninguna abandonada, ya se esperaba 15 s, y a los 30 s, 30 s. El staging es muy pequeño para esa primera ráfaga. Con este cambio la base se recupera sola; que la primera ráfaga sea rápida es otro trabajo (abajo). No se promete el simulacro de staging en verde.

## Función dueña de la regla
- ¿Cuánto se espera una lectura, y se cancela al vencer?: `lib/util/timed_http.dart`
- ¿Cuándo se vuelve a preguntar?: `lib/util/ritmo.dart`
- ¿Cuántas cargas de una pantalla van a la vez?: `lib/alerts/coalesced_loader.dart`

## Cómo decide
- **Lectura normal:** una a la vez; lo pedido mientras tanto se junta en una sola al terminar. Si falla, la siguiente espera el doble, hasta 60 s. Al primer acierto vuelve a su ritmo.
- **Lectura urgente** (pánicos abiertos, la pantalla de quien pidió auxilio, alarmas de la página y "¿cambió algo?" del caso): nunca se espacia. Si a la siguiente vuelta la anterior no contestó, sale otra, y nunca hay más de dos. Vale la que salió más tarde. Es la regla que el PR 272 ya aprobó para el caso; aquí queda en un solo lugar.
- **Un aviso no se pierde:** si llega con las dos preguntas colgadas, queda anotado y se pregunta apenas contesta o vence una.
- **Con la página oculta o la app en pausa**, cada lectura dice si sigue o no. El caso abierto no pregunta y al volver pregunta de una vez, como en el PR 272. Pánicos y alarmas siguen preguntando.
- **Un aviso en vivo no se salta el ritmo de una lectura normal.** Las listas que se recargan cuando algo cambia (inicio del supervisor, panel del administrador, sitios de monitoreo y alertas del sitio) pasan por el mismo ritmo: si la base no contesta, el aviso espera su turno.
- **Lo que se envía en la vuelta no se espacia.** Quien cubre reporta su ubicación y sus llegadas pendientes cada 45 s con la misma vuelta que lee: se espacia la lectura, nunca ese envío.
- **Con la pestaña oculta** el navegador frena los relojes de la página. Las alarmas conservan su hilo aparte (`_startClock` de `web_alarm_web.dart`), que solo le dice al ritmo "ya tocaba". Dos golpes casi juntos cuentan como uno.
- **La vuelta avisa aunque no haya nada nuevo:** con ella el caso abierto repite solo las partes que fallaron (foto, teléfono del guarda, consecuencia), sin pedir las demás.
- **La urgente espera los mismos 25 s:** con menos, una base que contesta en 15 s nunca le avisaría a nadie.
- **Un envío no se cancela nunca.** Toda función de la base cuenta como envío, salvo las de una lista cerrada de lecturas. A esa lista solo entra una función que la base declara de solo lectura (`stable`), y la prueba lo comprueba en las migraciones. Del caso abierto entran `alert_case_stamp`, `alert_unread`, `alert_rings`, `alert_return_info` y `alert_guard_location`. `alert_mark_seen` no entra: es un envío y puede cerrar un pedido de foto. `web_listen` tampoco: anota que la página está escuchando. El error posible es esperar de más, nunca perder un pánico.
- **"Reintentar"** pregunta ya. Si hay una en camino, sale otra al terminar.
- Al cerrar la pantalla, su lectura se cancela.
- Con la base lenta se ve el último dato con su hora, como hoy (`LoadState`).

Cancelar en el navegador puede no detener la consulta dentro de la base. Por eso lo que quita el amontonamiento es no repetir encima; cancelar es la segunda defensa.

**Si la base pasa de 25 s**, una lectura normal pregunta una vez por minuto como mucho, y una urgente sigue a su ritmo. O sea que las urgentes todavía suman, a propósito: es preferible a que un pánico no se vea. Son tres preguntas chicas por página, no todas las listas.

## Qué se borra
- El reloj propio de cada lectura repetida en `lib/panic/panic.dart`, `lib/panic/emergency_calls.dart`, `lib/alerts/alert_live.dart`, `lib/alerts/web_alarm_web.dart`, `lib/alerts/case_watch.dart`, `lib/screens/monitor/monitor_home.dart`, `lib/screens/supervisor/cover_active.dart`, `lib/screens/supervisor/cover_off_card.dart`, `lib/screens/admin/supervisors_status_card.dart`, `lib/screens/admin/phones_card.dart`, `lib/vista/vista_estado.dart`, `lib/screens/guard/guard_patrol.dart`, `lib/screens/guard/guard_relief.dart`, `lib/screens/guard/guard_alert_chat.dart`, `lib/screens/guard/guard_reports.dart` y `lib/screens/guard/que_paso.dart`. En `web_alarm_web.dart` se va el reloj de respaldo; el hilo aparte se queda.
- Las esperas cortas escritas a mano en esas lecturas.

## Qué más cambia
- `lib/screens/supervisor/supervisor_home.dart`, `lib/screens/admin/admin_home.dart`, `lib/screens/sites/site_alerts_card.dart` y `lib/screens/monitor/monitor_home.dart`: sus listas preguntan por medio del ritmo.
- `lib/alerts/case_watch.dart` sigue decidiendo qué se recarga de un caso; cuándo se pregunta pasa a la dueña.
- `pubspec.yaml`: versión mínima de `http`.
- Sin migración, sin función de servidor. Necesita web y APK nuevos.

## Lo que sigue igual
- El envío del pánico, su cola y su SMS, con sus 8 s por intento. "Voy en camino" y "Llegué".
- La cola del guarda, el latido y la garita, con sus relojes (`guard_home.dart`, `gate_session.dart`), y los de la sesión y la ficha guardada (`auth_gate.dart`). Son la lista corta de excepciones de C23, cada una con su motivo.
- El aviso "no se está recibiendo" de las alarmas de la página sale a los 45 s sin respuesta, como hoy.
- A quién le suena, cada cuánto sube una alerta y los relojes que solo repintan la pantalla.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto aprieta SOS y la base tarda 30 s: el envío no se cancela, se repite con el mismo número y hay un solo pánico | `test/ritmo_test.dart` |
| C2 | Beto aprieta SOS con una lectura colgada en su pantalla: el SOS sale ya | `test/ritmo_test.dart` |
| C3 | "Voy en camino" y "Llegué" con la base lenta: no se cancelan | `test/ritmo_test.dart` |
| C4 | La lectura de pánicos se cuelga y entra un pánico: la vuelta siguiente, a los 20 s, lo trae | `test/ritmo_test.dart` |
| C5 | Dos lecturas de pánicos en camino: no sale una tercera | `test/ritmo_test.dart` |
| C6 | La base contesta siempre en 15 s: el pánico y la alarma de la página se ven y suenan | `test/ritmo_test.dart` |
| C7 | La lectura vieja contesta después de la nueva: no borra el pánico que ya se ve | `test/ritmo_test.dart` |
| C8 | Falla lo que acompaña al pánico (quién va, la franja): los pánicos se siguen leyendo a su ritmo | `test/ritmo_test.dart` |
| C9 | La base no contesta: la pantalla roja que ya estaba sigue ahí y sonando | `test/ritmo_test.dart` |
| C10 | La base tarda más que el ritmo de la pantalla: una sola consulta en camino por lectura normal | `test/ritmo_test.dart` |
| C11 | Pasa de 25 s: se cancela y dice "No se pudo actualizar" con la hora del último dato | `test/ritmo_test.dart` |
| C12 | Falla varias veces: pregunta a los 20, 40 y 60 s, y no más seguido | `test/ritmo_test.dart` |
| C13 | Vuelve a contestar: se pone al día y recupera su ritmo | `test/ritmo_test.dart` |
| C14 | Toca "Reintentar" en medio del espaciado: pregunta ya | `test/ritmo_test.dart` |
| C15 | Cierra la pantalla o cambia de sitio: lo que venía se cancela y no pinta | `test/ritmo_test.dart` |
| C16 | La app vuelve al frente: pregunta de una vez | `test/ritmo_test.dart` |
| C17 | Una lectura de varias consultas se cuelga en la segunda: la vuelta termina, no queda trabada | `test/ritmo_test.dart` |
| C18 | Una función que no está en la lista de lecturas tarda 30 s: no se cancela. Toda función de la lista es `stable` en su última migración | `test/ritmo_test.dart` |
| C19 | Un caso abierto sigue cumpliendo todo lo del PR 272 | `test/caso_abierto_test.dart` |
| C20 | Tres personas con la web abierta 10 min. Con cada respuesta retrasada 20 s: nunca hay dos lecturas normales iguales en camino ni tres urgentes iguales, y lo que espera cada página en los últimos 5 min no pasa de lo que esperó en los primeros. Sin ninguna respuesta: desde el minuto 3, cada lectura normal sale como mucho una vez por minuto | `auditoria/locales/base-lenta-sin-fila.js` |
| C21 | Llega un aviso con las dos preguntas colgadas: se pregunta apenas se libera una | `test/ritmo_test.dart` |
| C22 | Página oculta: el caso abierto no pregunta; pánicos y alarmas sí. Al volver, el caso pregunta de una vez | `test/ritmo_test.dart` |
| C23 | Ninguna pantalla repite una lectura con reloj propio: la prueba recorre `lib/` y falla si aparece uno fuera de la lista de excepciones | `test/ritmo_test.dart` |
| C24 | Quien cubre, con la lectura fallando: su ubicación y su llegada pendiente siguen saliendo cada 45 s | `test/ritmo_test.dart` |
| C25 | Llegan diez avisos en vivo mientras una lista está espaciada: sale una sola carga, a su turno | `test/ritmo_test.dart` |

C20 no lleva un número escrito a mano: el tope sale de la regla (una igual, o dos si es urgente). Hoy, en staging, una sola página llegó a 223 esperando.

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- Una pantalla que no logra actualizarse pregunta más espaciado, hasta un minuto. Pánicos, alarmas y caso abierto no se espacian.
- Con la base sin contestar, una lista que cambia puede tardar hasta un minuto en ponerse al día al volver. El sonido de la alarma no depende de ella.
- La página espera hasta 25 s la respuesta de las alarmas, en vez de 10 s.

## Aparte: la primera ráfaga (sin diseñar)
Falta medir en una base propia qué lecturas gastan más procesador al nacer una alerta. En la base real, desde el 26 nov, las más caras de las que hoy se usan seguido son `supervisor_overview` (292 ms de media) y la lista de `alerts` (244 ms). Es una pista, no la causa probada.

## Notas para programar
- C20: el sitio de prueba lleva números de emergencia; si no, en los minutos 6, 16, 26… nace una alerta sola y descuadra la cuenta. Ejemplo: `auditoria/locales/caso-abierto-pedidos.js`.
- `package:http` 1.7 trae peticiones que se cancelan (`AbortableRequest`), también en el navegador; `pubspec.yaml` pide `^1.2.0` y hay que subir el mínimo.
- `SoloMirar` de la vista 3D usa `TimedClient`: hereda la regla. Las fotos y la sesión tienen su propio tope y quedan igual.
