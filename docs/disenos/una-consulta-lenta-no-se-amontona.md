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
3. La librería de Supabase repite sola, sin avisar, toda lectura de una tabla que falla o se pasa de tiempo: hasta 3 veces más (`postgrest` 2.7 en adelante; lo trae encendido). Con la base colgada, una sola lectura de alertas sale 4 veces y ocupa su lugar 107 s, no 25. Las cuatro que más se juntaron son tablas. Visto en el código de la librería al programar esto; la vista 3D ya la tenía apagada por esta razón, la app no.

**Qué más sale de lo mismo.** Una respuesta vieja puede pintar encima de una nueva. Y la página pregunta por las alarmas con solo 10 s de espera: con la base contestando en 15 s, nunca recibe una respuesta.

**Lo que este diseño NO arregla.** Hay una segunda causa. A los 15 segundos de aparecer la primera alerta, con 22 consultas y ninguna abandonada, ya se esperaba 15 s, y a los 30 s, 30 s. El staging es muy pequeño para esa primera ráfaga. Con este cambio la base se recupera sola; que la primera ráfaga sea rápida es otro trabajo (abajo). No se promete el simulacro de staging en verde.

## Función dueña de la regla
- ¿Cuánto se espera una lectura, y se cancela al vencer?: `lib/util/timed_http.dart`
- ¿Cuándo se vuelve a preguntar?: `lib/util/ritmo.dart`
- ¿Cuántas cargas de una pantalla van a la vez?: `lib/alerts/coalesced_loader.dart`

## Qué entra aquí y qué queda para después
La fila nace de preguntar otra vez **antes** de que venza la anterior, y eso solo lo hacen las lecturas con ritmo menor a los 25 s de espera: pánicos (20 s, y 5 s con uno reducido), quien pidió auxilio (8 s), alertas (20 s, y con ellas cada lista que se recarga por avisos), alarmas de la página (15 s) y el caso abierto (10 s). Todas entran aquí, junto con cancelar lo vencido.

Quedan para un segundo PR las que repiten cada 30, 45 o 60 s: su pregunta vence antes de la vuelta siguiente, así que no hacen fila (la tarjeta de teléfonos, que hace dos seguidas, llega a dos como mucho). Ganan la cancelación desde ahora; les falta espaciarse cuando fallan. Son la fila "Segundo PR" de la tabla de relojes. El sistema queda completo entre uno y otro.

## Cómo decide
Una lectura es **normal** o **urgente**. Todas las que se repiten entran por el ritmo: la vuelta del reloj, un aviso en vivo, volver a la app, volver de un caso o el pánico reducido. Ninguna pantalla llama a su lectura por fuera.

**Normal:** una a la vez; lo pedido mientras tanto se junta en una sola al terminar. Si falla, la siguiente espera el doble, hasta 60 s. Al primer acierto vuelve a su ritmo.

**Urgente:** nunca se espacia. Si a la siguiente vuelta la anterior no contestó, sale otra, y nunca hay más de dos. Vale la que salió más tarde. Espera los mismos 25 s: con menos, una base que contesta en 15 s nunca le avisaría a nadie. Es la regla que el PR 272 ya aprobó para el caso. Son cinco, y cada una es una sola consulta:
1. la lista de pánicos sin atender;
2. si le toca a esta persona: `monitor_shifts` para el administrador, `panic_off_duty_mine` para el supervisor cuando hay un SOS fuera de turno;
3. la pantalla de quien pidió auxilio;
4. las alarmas de la página (`web_listen`);
5. "¿cambió algo?" del caso (`alert_case_stamp`).

**La sirena no espera a lo que acompaña.** Se decide apenas contesta la lista:
- Lo que ya es seguro suena ya: el pánico de un sitio para el supervisor y monitoreo, y el que el servidor ya subió para el administrador.
- Solo lo que depende de "¿le toca?" espera esa respuesta, y suena apenas llega. Si falla, igual que hoy: el SOS fuera de turno se le muestra al supervisor (de más, nunca de menos), y el administrador cuenta como administrador.
- "Ayuda en camino", la franja roja y quién dijo "Voy" son lecturas normales aparte. Si se cuelgan, no detienen nada.
- Los teléfonos de emergencia del sitio que salen en la pantalla roja, también: una lectura normal que se repite mientras ese pánico esté en pantalla y se deja de pedir cuando contesta. Hoy se piden una sola vez y, si falla, queda guardado como "no hay" y los botones para llamar a bomberos o policía faltan todo el pánico sin que nada lo diga.

**Regla para `lib/panic/`: toda lectura que se pide sola se repite por el ritmo hasta que conteste.** Una pregunta hecha una sola vez y callada si falla es la misma causa en dos lugares: los teléfonos de arriba, y `lib/panic/panic_track.dart`, que al abrir pregunta si la persona tiene un SOS en ruta abierto. Si esa falla en la página, la posición de quien pidió auxilio deja de salir sin que nadie lo sepa. Ahora pregunta hasta que conteste y para cuando contesta, cuando se aprieta otro SOS o al cerrar sesión; espera los 25 s de todas, no sus 8 s de antes. Las que miran si ya atendieron antes de mandar el SMS insisten por su cuenta y quedan igual.

**Quién se salta el espaciado de una lectura normal:**
- "Reintentar", volver a la app y **lo que hace la propia persona** (atender, cerrar, comentar, mandar a cubrir, llegar): se pregunta ya. Si hay una en camino, salió antes de la acción y no alcanza: al terminar sale otra.
- Un aviso en vivo no se lo salta: si la base no contesta, espera su turno.

**El aviso en vivo no espera a la cuenta de mensajes sin leer.** Llega de una vez a las listas y al caso abierto; `alert_unread` se pide aparte.

**Quien espera una lectura recibe "contestó" o "no se pudo"**, siempre de una pregunta que salió después de pedirla. Nunca "nada" como si fuera una respuesta. De ahí salen dos reglas:
- **"ATENDER" y "VOY"** no entran aquí: su espera, sus reintentos, sus frases y cuándo calla la sirena son de `docs/disenos/atender-avisa-antes-de-callar.md` (PR 283), que se publica antes y borra el encargo que la pantalla bloqueada le dejaba a la app. Al llamar a `attend_panic` no se pasa por el ritmo ni se cancela.
- **Pánico reducido que cumple sus 2 minutos.** Se pregunta una vez, no cada 5 s. Si sigue abierto, vuelve a la pantalla grande y a sonar. Si no se pudo saber en 25 s, también vuelve, como hoy. Solo una respuesta que diga que ya no está lo quita.

**Un aviso no se pierde:** si llega con las dos preguntas urgentes colgadas, queda anotado y se pregunta apenas contesta o vence una.

**La vuelta avisa aunque no haya nada nuevo:** con ella el caso abierto repite solo las partes que fallaron (foto, teléfono del guarda, consecuencia), sin pedir las demás.

**Con la página oculta o la app en pausa**, cada lectura dice si sigue o no. El caso abierto no pregunta y al volver pregunta de una vez, como en el PR 272. Pánicos y alarmas siguen. El navegador frena los relojes de una pestaña oculta: las alarmas conservan su hilo aparte (`_startClock` de `web_alarm_web.dart`), que solo le dice al ritmo "ya tocaba". Dos golpes casi juntos cuentan como uno.

**Qué se cancela.** Un envío, nunca. Cuenta como envío toda escritura directa a una tabla y toda función de la base, salvo las de una lista cerrada de lecturas. El error posible es esperar de más, nunca perder un pánico. A la lista entra:
- una función que la base declara de solo lectura (`stable`); la prueba lo comprueba en las migraciones. Del caso abierto: `alert_case_stamp`, `alert_unread`, `alert_rings`, `alert_return_info` y `alert_guard_location`. `alert_mark_seen` no: puede cerrar un pedido de foto;
- `web_listen`, por su nombre: anota que la página escucha, y si la página no recibió la respuesta es cierto que no escuchó. La vuelta siguiente lo anota otra vez.

`patrol_guard_state` y `photo_guard_tasks` no son de solo lectura (crean la ronda o la foto que ya tocaba) y no entran: siguen como hoy hasta el segundo PR.

El ritmo solo acepta lecturas de esa lista o de tablas. Así toda lectura repetida se puede cancelar: a los 25 s se da por fallida, suelta su lugar y sigue la regla de arriba. Al cerrar la pantalla, su lectura se cancela. Con la base lenta se ve el último dato con su hora, como hoy (`LoadState`).

**Cancelar en el navegador puede no detener la consulta dentro de la base.** Por eso lo que quita el amontonamiento es no repetir encima; cancelar es la segunda defensa. Si la base pasa de 25 s, una lectura normal pregunta una vez por minuto como mucho, y las urgentes siguen a su ritmo. Esas todavía suman, a propósito: es preferible a que un pánico no se vea.

**"No se están recibiendo alarmas"** se mide por tiempo: 45 s desde la última respuesta. Hoy cuenta tres fallas seguidas, que con 25 s de espera ya no darían 45 s.

**Dónde queda cada número**

| Número | Dueña |
|---|---|
| 25 s de espera y la lista de lecturas | `timed_http.dart` |
| Ritmo de cada lectura, espaciado hasta 60 s y los 8 s entre recargas por avisos (hoy `minGap`) | `ritmo.dart` |
| Una a la vez, o dos si es urgente (hoy `_atOnce` en `case_watch.dart`), y los 90 s que puede ocupar una carga de varias consultas | `coalesced_loader.dart` |

## Qué se borra
- La repetición automática de la librería: se apaga en `lib/main.dart`. `lib/vista/vista_datos.dart` ya la apagaba por su cuenta; los dos usan las mismas opciones, escritas una vez en `lib/util/timed_http.dart`. Cuándo se vuelve a preguntar lo decide solo `ritmo.dart`.
- El reloj propio de cada lectura repetida en `lib/panic/panic.dart`, `lib/panic/emergency_calls.dart`, `lib/alerts/alert_live.dart`, `lib/alerts/web_alarm_web.dart` y `lib/alerts/case_watch.dart`. En `web_alarm_web.dart` se va el reloj de respaldo; el hilo aparte se queda.
- Las llamadas directas a la lectura de pánicos dentro de `lib/panic/panic.dart`: pasan por el ritmo.
- Las esperas de 10 s escritas a mano en `lib/alerts/web_alarm_web.dart`.
- La pausa `minGap` de `lib/alerts/coalesced_loader.dart` y el `_atOnce` de `lib/alerts/case_watch.dart`: pasan a su dueña.
- La cuenta de tres fallas (`_fails`) de `lib/alerts/web_alarm_web.dart`.

## Qué más cambia
- `lib/screens/supervisor/supervisor_home.dart`, `lib/screens/admin/admin_home.dart`, `lib/screens/sites/site_alerts_card.dart` y `lib/screens/monitor/monitor_home.dart`: sus listas preguntan por medio del ritmo.
- `lib/alerts/case_watch.dart` sigue decidiendo qué se recarga de un caso; cuándo se pregunta pasa a la dueña.
- `pubspec.yaml`: versión mínima de `http` y de `supabase_flutter` (la que deja apagar la repetición).
- `docs/estabilidad.md` (la regla de "Ninguna consulta espera para siempre") y las filas de `docs/mapa-de-pantallas.md` de las pantallas nombradas aquí.
- Sin migración, sin función de servidor. Necesita web y APK nuevos.

## Lo que sigue igual
- El envío del pánico, su cola y su SMS, con sus 8 s por intento. "Voy en camino" y "Llegué".
- La cola del guarda, el latido, la garita y la sesión, con sus relojes (abajo).
- A quién le suena, cada cuánto sube una alerta y los relojes que solo repintan la pantalla.

## Relojes que se quedan (C23)
Una prueba no puede adivinar qué hace un reloj. Por eso `test/ritmo_test.dart` lleva la tabla completa: archivo, cuántos relojes, tipo y motivo. Busca `Timer(`, `Timer.periodic`, `Stream.periodic` y `setInterval` en `lib/`. Uno que no esté en la tabla, o uno de más en un archivo, sale en rojo, y quien lo agregue tiene que decir su tipo. Leer la base solo se acepta en las dos últimas filas, y esa lista solo se achica.

| Tipo | Relojes |
|---|---|
| Envía | `monitor_home.dart` (`monitor_beat`), `supervisor_home.dart` (`supervisor_beat`), `login_screen.dart` (pánico guardado), `panic_outbox.dart`, `panic_voy.dart`, `panic_track.dart`, `panic_lane.dart` |
| Repinta o suena, sin base | `panic.dart` (cuenta de 1 s, sonido de 2 s, y el de 5 s del pánico reducido, que pregunta por el ritmo), `guard_patrol.dart` y `guard_reports.dart` (20 s, solo repintan), `monitor_home.dart` (1 s), `beep_web.dart`, `breathing.dart`, `vista_estado.dart` (reproducir la ronda) |
| Espera corta, una vez | `alert_live.dart` (400 ms), `client_visits.dart` y `visit_history.dart` (búsqueda), `guard_beat.dart` (confirmar GPS), `guard_home.dart` (15 min tras el pánico), `coalesced_loader.dart` (tope de una carga) |
| Da el golpe al ritmo | `ritmo.dart`, y el hilo aparte de `web_alarm_web.dart` |
| Segundo PR: leen cada 30, 45 o 60 s | `monitor_home.dart` (60 s), `cover_active.dart`, `cover_off_card.dart`, `supervisors_status_card.dart`, `phones_card.dart` (dos), `vista_estado.dart`, `guard_patrol.dart` (60 s), `guard_relief.dart`, `guard_alert_chat.dart`, `guard_reports.dart` (60 s), `que_paso.dart` |
| Lee la base con su propio orden | `guard_home.dart` (45 s: envía la cola del guarda, que ya va de una en una, y relee el turno cada 10 min), `gate_session.dart` (30 s: garita, envía su cola en la misma vuelta), `auth_gate.dart` (sesión cada 5 min y ficha guardada) |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto aprieta SOS y la base tarda 30 s: el envío no se cancela, se repite con el mismo número y hay un solo pánico | `test/ritmo_test.dart` |
| C2 | Beto aprieta SOS con una lectura colgada en su pantalla: el SOS sale ya | `test/ritmo_test.dart` |
| C3 | "Voy en camino" y "Llegué" con la base lenta: no se cancelan | `test/ritmo_test.dart` |
| C4 | La lectura de pánicos se cuelga y entra un pánico: la vuelta siguiente, a los 20 s, lo trae | `test/ritmo_test.dart` |
| C5 | Dos lecturas de pánicos en camino: no sale una tercera | `test/ritmo_test.dart` |
| C6 | La base contesta siempre en 15 s: la sirena arranca con la primera respuesta de la lista, a los 15 s, sin esperar a las que acompañan; la alarma de la página también suena | `test/ritmo_test.dart` |
| C7 | La lectura vieja contesta después de la nueva: no borra el pánico que ya se ve | `test/ritmo_test.dart` |
| C8 | Falla o se cuelga lo que acompaña al pánico (quién va, la franja, "Ayuda en camino"): la sirena suena igual y los pánicos se siguen leyendo a su ritmo | `test/ritmo_test.dart` |
| C9 | La base no contesta: la pantalla roja que ya estaba sigue ahí y sonando | `test/ritmo_test.dart` |
| C10 | La base tarda más que el ritmo de la pantalla: una sola consulta en camino por lectura normal | `test/ritmo_test.dart` |
| C11 | Pasa de 25 s: se cancela y dice "No se pudo actualizar" con la hora del último dato | `test/ritmo_test.dart` |
| C12 | Falla varias veces: pregunta a los 20, 40 y 60 s, y no más seguido | `test/ritmo_test.dart` |
| C13 | Vuelve a contestar: se pone al día y recupera su ritmo | `test/ritmo_test.dart` |
| C14 | Toca "Reintentar" en medio del espaciado: pregunta ya | `test/ritmo_test.dart` |
| C15 | Cierra la pantalla o cambia de sitio: lo que venía se cancela y no pinta | `test/ritmo_test.dart` |
| C16 | La app vuelve al frente: pregunta de una vez | `test/ritmo_test.dart` |
| C17 | Una lectura de varias consultas se cuelga en la segunda: la vuelta termina, no queda trabada | `test/ritmo_test.dart` |
| C18 | Una función que no está en la lista de lecturas tarda 30 s: no se cancela. Toda función de la lista es `stable` en su última migración, salvo `web_listen` | `test/ritmo_test.dart` |
| C19 | Un caso abierto sigue cumpliendo todo lo del PR 272 | `test/caso_abierto_test.dart` |
| C20 | Tres personas con la web abierta 10 min. Con cada respuesta retrasada 20 s: nunca hay dos lecturas normales iguales en camino ni tres urgentes iguales, de las que pasan por el ritmo, y lo que espera cada página en los últimos 5 min no pasa de lo que esperó en los primeros. Sin ninguna respuesta: desde el minuto 3, cada una de las normales sale como mucho una vez por minuto | `auditoria/locales/base-lenta-sin-fila.js` |
| C21 | Llega un aviso con las dos preguntas colgadas: se pregunta apenas se libera una | `test/ritmo_test.dart` |
| C22 | Página oculta: el caso abierto no pregunta; pánicos y alarmas sí. Al volver, el caso pregunta de una vez | `test/ritmo_test.dart` |
| C23 | Ninguna pantalla repite una lectura con reloj propio de menos de 25 s: la prueba recorre `lib/` y falla si aparece uno fuera de la tabla de arriba | `test/ritmo_test.dart` |
| C24 | Llegan diez avisos en vivo mientras una lista está espaciada: sale una sola carga, a su turno | `test/ritmo_test.dart` |
| C25 | "¿Le toca?" se cuelga: el pánico de un sitio suena ya; el SOS fuera de turno se le muestra al supervisor al vencer; al administrador le suena el que el servidor ya subió, y si cubre monitoreo, los demás apenas contesta | `test/ritmo_test.dart` |
| C26 | Un pánico reducido cumple 2 min con la base sin contestar: sale una sola pregunta, y a los 25 s vuelve a la pantalla grande y a sonar. Si contesta que ya se cerró, no vuelve | `test/ritmo_test.dart` |
| C29 | Cierra una alerta desde su caso con la lista espaciada: la lista pregunta ya | `test/ritmo_test.dart` |
| C30 | Aviso en vivo con `alert_unread` colgada: el caso abierto pregunta y las listas se enteran sin esperarla | `test/ritmo_test.dart` |
| C31 | La página pasa 45 s sin respuesta de las alarmas: lo dice. Con respuestas que tardan 15 s: no lo dice | `test/ritmo_test.dart` |
| C32 | Una lectura de tabla falla por red, por 503 o se cuelga: sale una sola vez y su error llega al momento, a los 25 s como mucho. Todo `Supabase.initialize` de `lib/` lleva esas opciones | `test/ritmo_test.dart` |
| C33 | Falla la primera lectura de los teléfonos de emergencia del sitio en la pantalla roja: a la vuelta siguiente aparecen sin tocar nada, y ya no se piden más | `test/ritmo_test.dart` |
| C34 | Recarga la página con un SOS en ruta abierto y falla la primera pregunta: contesta la siguiente y su posición vuelve a salir sin tocar nada. Si contesta que no hay ninguno, o cierra sesión, no se pregunta más | `test/ritmo_test.dart` |
| C35 | Aparece en `lib/panic/` una lectura de tabla que no está en la tabla de la prueba, con su motivo: sale en rojo | `test/ritmo_test.dart` |

C20 no lleva un número escrito a mano: el tope sale de la regla (una igual, o dos si es urgente). Hoy, en staging, una sola página llegó a 223 esperando.

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- Una pantalla que no logra actualizarse pregunta más espaciado, hasta un minuto. Pánicos, alarmas y caso abierto no se espacian.
- Con la base sin contestar, una lista que cambia puede tardar hasta un minuto en ponerse al día al volver. Ni la sirena ni las alarmas dependen de ella.
- La página espera hasta 25 s la respuesta de las alarmas, en vez de 10 s.
- Una lectura que no se repite (abrir una ficha, un historial) ya no se reintenta sola por detrás. Hoy, con mala señal, lo intentaba otras 3 veces en unos 7 s; con la base colgada tardaba 107 s en rendirse. Ahora, si falla, casi todas las pantallas lo dicen enseguida y ofrecen "Reintentar". Recorrido `lib/`, estas callan, y siguen igual en este PR porque ninguna esconde una alerta:
  - `supervisor_home.dart`, fotos de los guardas: quedan las iniciales hasta la recarga siguiente del tablero, que las vuelve a pedir;
  - `widgets/phone.dart`, reglas de teléfono de la empresa o del país: quedan las anteriores, y al escribir un número de otro país puede decir que le sobran o le faltan dígitos;
  - `auth_gate.dart`, formato de hora de la empresa: queda el guardado en el teléfono;
  - `guard_log.dart`, anotaciones recientes del guarda: se ven solo las que esperan envío; `shift_rules.dart`, reglas de turno: quedan las últimas que se leyeron;
  - `panic.dart`, quién atiende el pánico que otro ya tomó: dice "otra persona" en vez del nombre;
  - `residents_page.dart`, hora límite de trabajadores: es de Condominios y no se toca aquí.
  Las que miran si ya atendieron un pánico (`guard_home.dart`, `panic_outbox.dart`, `panic_lane.dart`) ya repiten por su cuenta; si no contestan, el SMS de respaldo sale igual.

## Aparte: la primera ráfaga (sin diseñar)
Falta medir en una base propia qué lecturas gastan más procesador al nacer una alerta. En la base real, desde el 26 nov, las más caras de las que hoy se usan seguido son `supervisor_overview` (292 ms de media) y la lista de `alerts` (244 ms). Es una pista, no la causa probada.

## Notas para programar
- C20: el sitio de prueba lleva números de emergencia; si no, en los minutos 6, 16, 26… nace una alerta sola y descuadra la cuenta. Ejemplo: `auditoria/locales/caso-abierto-pedidos.js`.
- `package:http` 1.7 trae peticiones que se cancelan (`AbortableRequest`), también en el navegador; `pubspec.yaml` pide `^1.2.0` y hay que subir el mínimo.
- `SoloMirar` de la vista 3D usa `TimedClient`: hereda la regla. Las fotos y la sesión tienen su propio tope y quedan igual.
