# Diseño: cómo está el puesto, una sola respuesta para todos

Primera de tres partes de "El turno es del puesto". Las otras dos (el turno dice su puesto; quién puede recibir) llevan su propio diseño y su propio PR. Se construye sobre "quién está en el puesto" (PR 301) y no se programa antes de que esté publicado.

No cambia quién puede hacer algo, a quién le suena ni quién responde. No toca alertas, relojes ni avisos: solo lo que se lee en pantalla.

## Causa raíz

**Lo que se vio (falla 85).** Un guarda recibió la garita después de su hora y el guarda del turno en curso no inició. La administración cerró la roja. Desde ahí el supervisor leía "Actuar ya · Guarda sin iniciar" y la administración leía su panel en cero, del mismo puesto y a la misma hora.

**Por qué.** Nadie contesta "¿cómo está este puesto?". Cada pantalla lo deduce de un dato que habla de otra cosa:

- `punctuality` habla de **un turno**: el último que empezó en el sitio. Si ese guarda no inició, el sitio sale rojo aunque otra persona tenga el puesto. En un sitio con dos puestos, los demás no se miran.
- `on_duty` habla de **actas**: quién recibió y no entregó. Deja por fuera al supervisor que cubre y ya llegó, y cuenta al guarda que salió sin entregar y ya no está.
- El panel de la administración habla de **alertas**: si se cerró la roja, dice que todo está revisado aunque el puesto siga solo.

La capa es doble: la base no entrega la respuesta, y la app la inventa. Medido en una base local con el código del PR 301 y los datos de la falla 85: con la garita ya recibida, `on_duty` dice una persona y `punctuality` sigue en `missing`. Supervisor y administración reciben los mismos dos datos; la diferencia es que la pantalla de uno los pinta de rojo y el panel de la otra no los mira.

**Dónde se decide hoy: 14 lugares.**

| # | Lugar | Con qué lo decide |
|---|---|---|
| 1 | `private.site_punctuality`, estado `missing` | Un turno del sitio |
| 2 | `private.site_on_duty` | Actas sin entregar |
| 3 | `_Board.trouble` (`site_board.dart`), el orden de la lista | 1 y 2 |
| 4 | `SiteLevels.of`, el color | 1 y 2 |
| 5 | `SiteLevels.label`, el motivo | 1 y 2 |
| 6 | `SiteLevels.emptyPost`, el renglón de abajo | 1 |
| 7 | `SiteDetailsPanel`, si muestra guardas o "sin guarda" | 2 |
| 8 | `_guardRing`, el anillo rojo de la foto | 1 |
| 9 | `site_detail.dart`, "Qué falta" de Puestos | 2 |
| 10 | `site_detail.dart`, etiqueta "Nadie de turno ahora" | 2 |
| 11 | `site_detail.dart`, `_dutyByPost` con "Sin guarda" | 2, sin mirar el horario |
| 12 | `sites_view.dart`, "X de Y" puestos | 2 |
| 13 | `supervisor_home.dart`, cuántos sitios tienen guarda | 2 |
| 14 | `admin_home.dart`, "Nada pendiente", y `emptyPendingText`, "Todo atendido" | Solo alertas |

La vista 3D (`vista_datos.dart`) hereda 3, 4 y 5, y cuenta por su cuenta en cuántos puestos hay alguien: pasa a leer lo mismo.

**Otras fallas de la misma causa:** "Sin guarda de turno" en naranja a las 3 a. m. en un puesto que abre a las 6; "sin guarda" cuando el supervisor lo está cubriendo; puesto "con guarda" cuando el guarda salió sin entregar; en un sitio de dos puestos, "sin guarda" sin decir cuál.

## Función dueña de la regla

- Cómo está un puesto (con guarda, alguien va, sin guarda, fuera de horario) y su color: `private.post_state`
- El color de un sitio, con lo que dicen sus puestos y sus alertas: `lib/screens/supervisor/site_board.dart`

## Cómo decide

`private.post_state(puesto)` no vuelve a deducir nada. Pregunta, en este orden, a las dueñas que ya existen:

| Pregunta | A quién | Respuesta | Color |
|---|---|---|---|
| ¿Hay alguien que cuente? | `private.post_people` | `occupied`, con cada persona, desde cuándo y si cubre | en orden |
| ¿Pide guarda? | `private.post_empty` y `private.post_needs_guard` | si no, `off` (fuera de horario) | en orden |
| ¿Va alguien, y a tiempo? | `private.post_on_way` | `coming`, con nombre y hora tope | amarillo |
| Nada de lo anterior | | `empty`, desde cuándo, y quién no llegó si iba tarde | naranja los primeros 5 minutos, después rojo |

- **Los 5 minutos** son los de la roja: el `alert_at` de `private.post_empty`. Esa función no contesta en dos momentos: los primeros 5 minutos desde que el puesto empieza a pedir guarda, y cuando nadie cargó turno y nadie ha entrado nunca. Ahí manda `private.post_needs_guard`: naranja si pide guarda ahora, rojo si ya la pedía hace 5 minutos.
- **Sin rol.** La función no pregunta quién mira. Por eso no puede contestar distinto a dos personas. Quién ve el sitio lo sigue diciendo `private.site_role`.
- Un puesto apagado, o de un sitio apagado, no tiene estado.
- **Lo que viene entra aquí, no en las pantallas:** "Sin guarda, por asignar" (regla base 25) y "solo por un momento" (regla base 31) serán estados nuevos de esta función cuando se construyan.

**Por dónde sale.** `public.supervisor_overview` agrega `post_states`, una fila por puesto activo. El panel de la administración no carga los sitios enteros: pide `public.post_states()`, que trae lo mismo de todos los sitios que esa persona ve. Las dos llaman a `private.post_state`; ninguna decide.

**El sitio.** `SiteLevels.of` queda como el único lugar del color de un sitio: el peor entre sus puestos y lo que ya miraba (alertas, avisos sin respuesta, llegada tarde sin marcar, números de emergencia, fotos y casos). Deja de mirar `missing`, `covered_way` y si `on_duty` está vacío.

**El guarda que no inició** sigue a la vista: es un renglón de su turno (`PunctualityLine`), en naranja como su alerta, y su alerta cuenta mientras esté abierta. Lo que deja de hacer es pintar de rojo un puesto que tiene guarda.

**Cada nombre dice si cuenta.** `private.site_on_duty` lee `private.post_people` y agrega `counts`. Quien salió sin entregar sigue en la lista con "Ya no está en el puesto", para poder llamarlo.

## Qué se borra

- `lib/screens/supervisor/site_board.dart`: `emptyPost` entera, las condiciones sobre `missing`, `covered_way` y `on_duty` vacío en `_Board.trouble`, `SiteLevels.of` y `SiteLevels.label`, y el rojo de `_guardRing`
- `lib/screens/sites/site_detail.dart`: los dos `noDuty` y el "Sin guarda" que sale de una lista vacía
- `lib/screens/admin/sites_view.dart`, `lib/screens/supervisor/supervisor_home.dart` y `lib/vista/vista_datos.dart`: sus cuentas de puestos con guarda

De 14 lugares queda 1. La puntualidad del turno sigue existiendo solo para el renglón de la llegada: ya nadie saca de ahí si el puesto tiene guarda.

## Qué más cambia

- `private.post_state`: nueva. Solo la usan las dos de abajo; la app no puede llamarla
- `public.post_states`: nueva, solo lectura, para quien entró a la app; sin sesión no contesta
- `public.supervisor_overview`: agrega `post_states`. No quita ni cambia ningún campo
- `private.site_on_duty`: agrega `counts` y lee `private.post_people`
- `lib/screens/admin/admin_home.dart` y `lib/screens/admin/admin_data.dart`: el panel pide los estados y no dice "Nada pendiente" con un puesto solo
- `lib/screens/sites/site_alerts_card.dart`: "Todo atendido" mira también los puestos

## Qué cambia para la gente

Ejemplo: Casa tiene un puesto, Garita. Beto tiene turno de 9 a 11 p. m.

| Pasa esto | Hoy | Con esto |
|---|---|---|
| Juan tiene Garita, Beto no inició, la roja se cerró | Supervisor: "Actuar ya". Administración: cero | Los tres: "Garita: Juan, desde las 10:21 p. m." |
| Garita está sola y la administración cerró la roja | Supervisor: "Actuar ya". Panel: "Nada pendiente. Todo revisado." | Los tres: Garita sin guarda, desde qué hora, en rojo. No suena más de lo que suena hoy |
| Va Pedro | Naranja, sin nombre | Amarillo: "Pedro va en camino" y su hora tope |
| Son las 3 a. m. y Garita abre a las 6 | "Sin guarda de turno", naranja | "Fuera de horario", en orden |
| El supervisor cubre y ya llegó | "El puesto figura cubierto, sin guarda de turno propio" | "Garita: Sahir cubre, desde las 10:40 p. m." |
| Juan salió sin entregar y pasó el plazo | Sale de turno | "Garita sin guarda"; Juan, "Ya no está en el puesto" |
| Dos puestos, uno solo | "Revise cada puesto" | Dice cuál |

## Mensajes

Los tres roles leen lo mismo. El guarda no ve nada distinto.

| Estado | Texto |
|---|---|
| Con guarda | "Garita: Juan, desde las 6:00 a. m." |
| Alguien cubre | "Garita: Sahir cubre, desde las 10:40 p. m." |
| Alguien va | "Garita sin guarda. Pedro va en camino: debe llegar antes de las 10:40 p. m. Si tarda, llámelo." |
| Quien iba no llegó | "Garita sin guarda desde las 9:00 p. m. Pedro debía llegar antes de las 10:40 p. m. y no ha llegado. Llámelo o mande a otra persona." |
| Sin guarda | "Garita sin guarda desde las 9:00 p. m. Llame a quien debía estar o mande a alguien." |
| Sin guarda y sin turno cargado | "Garita sin guarda y sin turno cargado. Mande a alguien y cargue el turno." |
| Fuera de horario | "Garita: fuera de horario." |
| Panel, sin alertas y con un puesto solo | "No hay alertas por revisar, pero Garita, en Casa, está sin guarda desde las 9:00 p. m. Toque para abrir el sitio." |
| Panel, varios puestos solos | "No hay alertas por revisar, pero hay 3 puestos sin guarda. Toque para verlos." |
| Tarjeta de alertas de un sitio | "No hay alertas abiertas, pero Garita sigue sin guarda." |
| No se pudo leer | "No se pudo confirmar cómo están los puestos. Vuelva a actualizar." Nunca verde |

En el panel sale además la casilla "Puestos sin guarda", con el mismo dibujo de las que ya existen y solo si hay alguno. El aspecto no cambia.

## Publicar, y volver atrás

- **Una migración.** Dos funciones nuevas y dos reescritas que solo leen y solo suman campos. No escribe datos ni toca una alerta abierta, así que no hace falta partirla en dos.
- **App vieja:** sigue leyendo los campos de siempre y dice lo de hoy hasta que se actualice. El supervisor necesita el APK nuevo para dejar de ver la falla.
- **App nueva y base vieja:** el orden del CI no lo permite. Si aun así falta `post_states`, el sitio sale "Sin actualizar", nunca en orden.
- **Volver atrás:** se publica la app anterior. Lo que la base agregó no estorba.
- **Costo,** medido en base local: `private.post_state` tarda 0,2 ms con guarda y 1,7 ms vacío; `private.site_punctuality`, que ya corre en cada sitio, tarda 7,5 ms.

## Regla por regla

Se compararon las 38 reglas base y el contrato de turnos completo. Estas son las que toca; las demás no se tocan.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 1, un puesto un guarda | Igual. El estado es de cada puesto, no del sitio | C8 |
| Base 6, el horario manda | La pantalla cumple en el puesto sin turno: fuera de horario está en orden. Falta que un turno cargado fuera del horario deje de pedir guarda: parte 2 | C6 |
| Base 15, el sitio sigue en su color mientras la alerta está callada | La cumple: el color sale del puesto, no de si suena | C2 |
| Base 16, quien iba y no llega | Igual. La pantalla deja de decir "va en camino" a la hora tope | C5 |
| Base 17, roja a los 5 minutos | La pantalla cumple, también sin turno cargado. La alerta de ese último caso sigue siendo la naranja vieja, y no se toca aquí | C3, C7 |
| Base 23, quien cubre monitoreo ve igual | La cumple | C1 |
| Base 25, color con la alerta callada | La cumple: rojo si no va nadie, amarillo con nombre y hora si va alguien | C2, C4 |
| Base 27, ningún reloj saca a nadie | Igual: quien se queda después de su hora sigue contando | C10 |
| R17, quien cubre cuenta desde que llega | La pantalla la cumple | C9 |
| R19, puesto vacío siempre con roja o cerrada hace menos del plazo | Igual. La pantalla no se queda callada mientras corre el plazo | C2 |
| P5, quien está responde hasta que otro reciba | Igual | C10 |

**Decidido por Claude:** naranja en los primeros 5 minutos (es el color de hoy); una salida justificada por el supervisor sale como sin guarda, en rojo y sin sonar, igual que una roja cerrada; el renglón de quien no inició pasa de rojo a naranja, como su alerta; la casilla del panel. Ninguno cambia quién puede, a quién le suena ni quién responde.

## Qué no cambia, y por qué

- Que un guarda sin turno pueda recibir: es la parte 3. Mientras tanto se ve quién tiene el puesto y desde cuándo.
- Los relojes `private.post_empty_check` y `private.start_tick`, y la naranja "Puesto sin turno programado".
- El número de alertas por rol (`private.alert_counts`): que lo pasado a la administración solo lo cuente ella es a propósito. El estado del puesto es igual para todos; el total de alertas puede no serlo.
- Quién decide la falta (PR 304).

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Falla 85: recibe un guarda sin turno, el del turno no inició, la roja se cerró. Supervisor, monitoreo y administración reciben el mismo estado del puesto, por el resumen y por el panel, y es "con guarda". La prueba compara a los tres entre sí y sale en rojo si uno difiere | `supabase/tests/coherencia_roles.sql` |
| C2 | Garita vacía y la roja cerrada por una persona: los tres leen "sin guarda", rojo, desde la misma hora | `supabase/tests/coherencia_roles.sql` |
| C3 | Vacía hace 3 minutos: naranja. Hace 6: rojo | `supabase/tests/estado_del_puesto.sql` |
| C4 | Va alguien a tiempo: amarillo, con su nombre y su hora tope | `supabase/tests/estado_del_puesto.sql` |
| C5 | Pasó la hora tope y no llegó: rojo, con el nombre de quien no llegó | `supabase/tests/estado_del_puesto.sql` |
| C6 | Fuera de horario, sin turno y sin nadie: en orden. Si alguien sigue ahí, sale con guarda | `supabase/tests/estado_del_puesto.sql` |
| C7 | En horario, sin turno cargado y donde nunca entró nadie: sin guarda, rojo a los 5 minutos | `supabase/tests/estado_del_puesto.sql` |
| C8 | Dos puestos, uno vacío: cada uno con su estado; el sitio toma el peor y nombra el vacío | `supabase/tests/estado_del_puesto.sql` y `test/estado_del_puesto_test.dart` |
| C9 | Cubre el supervisor, o un guarda enviado que ya llegó: con guarda, y dice que cubre. Si se va, sin guarda | `supabase/tests/estado_del_puesto.sql` |
| C10 | El guarda se pasa de su hora y sigue ahí: con guarda. Sale sin entregar y pasa el plazo: sin guarda, y su nombre queda marcado como que ya no está | `supabase/tests/estado_del_puesto.sql` |
| C21 | El supervisor justificó la salida del guarda y el plazo no ha vencido: sin guarda, rojo, y no nace otra alerta | `supabase/tests/estado_del_puesto.sql` |
| C11 | Puesto apagado, sitio apagado o sitio sin puestos: sin estado, y el sitio dice "Sin puestos configurados" | `supabase/tests/estado_del_puesto.sql` |
| C12 | Un supervisor no ve los puestos de un sitio ajeno, una empresa no ve los de otra, y el guarda, el cliente y quien no entró no reciben nada | `supabase/tests/estado_del_puesto.sql` |
| C13 | En una mezcla de recibir, entregar, salir, cubrir y cerrar: todo puesto que `private.post_empty` da por vacío sale "sin guarda" o "alguien va", y después de que corre el reloj no queda sonando una "Puesto sin guarda" sobre un puesto que sale con guarda | `supabase/tests/estado_del_puesto.sql` |
| C14 | Sin alertas y con un puesto solo, el panel no dice "Nada pendiente" ni la tarjeta "Todo atendido" | `test/estado_del_puesto_test.dart` |
| C15 | Cada texto de la tabla de mensajes, completo a 360 píxeles | `test/estado_del_puesto_test.dart` |
| C16 | Falta el estado o la carga falló: "Sin actualizar", nunca en orden | `test/estado_del_puesto_test.dart` |
| C17 | Una pantalla nueva que deduzca "sin guarda" de `on_duty` o de `punctuality` sale en rojo | `test/estado_del_puesto_test.dart` |
| C18 | Una función nueva de la base que decida el estado por su cuenta sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C19 | La app vieja recibe los mismos campos que hoy, con los mismos valores | `supabase/tests/estado_del_puesto.sql` |
| C20 | De punta a punta: el puesto queda solo, la administración cierra la roja, y las tres pantallas dicen lo mismo | `e2e/simulacro.js` |

## Textos que se corrigen en el mismo PR

`docs/mapa-de-pantallas.md` (el renglón de `SiteLevels.emptyPost`, el panel y Sitios), `docs/supervisor-y-monitoreo.md` (de dónde sale el estado) y `docs/pantallas-y-diseno.md` (Sitios).
