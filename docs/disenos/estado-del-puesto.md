# Diseño: cómo está el puesto, una sola respuesta para todos

Primera de tres partes de "El turno es del puesto". Las otras dos (el turno dice su puesto; quién puede recibir) llevan su propio diseño y su propio PR. Se construye sobre "quién está en el puesto" (PR 301) y no se programa antes de que esté publicado.

No cambia quién puede hacer algo, a quién le suena ni quién responde. Sí toca de dónde sale la alerta "Puesto sin guarda": la función que la decide pasa a contestar también para las pantallas. La alerta tiene que salir igual que hoy, con la misma hora y el mismo texto, y eso se prueba (C13).

## Causa raíz

**Lo que se vio (falla 85).** Un guarda recibió la garita después de su hora y el guarda del turno en curso no inició. La administración cerró la roja. Desde ahí el supervisor leía "Actuar ya · Guarda sin iniciar" y la administración leía su panel en cero, del mismo puesto y a la misma hora.

**Por qué.** Nadie contesta "¿cómo está este puesto?". Cada pantalla lo deduce de un dato que habla de otra cosa:

- `punctuality` habla de **un turno**: el último que empezó en el sitio. Si ese guarda no inició, el sitio sale rojo aunque otra persona tenga el puesto. En un sitio con dos puestos, los demás no se miran.
- `on_duty` habla de **actas**: quién recibió y no entregó. Deja por fuera al supervisor que cubre y ya llegó, y cuenta al guarda que salió sin entregar y ya no está.
- El panel de la administración habla de **alertas**: si se cerró la roja, dice que todo está revisado aunque el puesto siga solo.

La capa es doble: la base no entrega la respuesta, y la app la inventa. Medido en una base local con el código del PR 301 y los datos de la falla 85: con la garita ya recibida, `on_duty` dice una persona y `punctuality` sigue en `missing`. Supervisor y administración reciben los mismos dos datos; la diferencia es que la pantalla de uno los pinta de rojo y el panel de la otra no los mira.

En la base la pregunta también está partida. `private.post_empty` contesta "vacío" solo para la alerta, y calla en los primeros 5 minutos y en el puesto nuevo sin turno cargado. `private.post_off_hours` contesta "fuera de horario" juntando esa misma función con `private.post_needs_guard`. Una pantalla que lea cualquiera de las dos tiene que completar lo que falta, y ahí nace otra regla.

**Dónde se decide hoy: 20 lugares.**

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
| 15 | `site_detail.dart`, `covering`: esconde "Cubrir turno" y dice "Nadie de turno en este momento" | 1 |
| 16 | `vista_datos.dart`, `enPuesto`; lo usa `vista_recorridos.dart` para "hoy sin guarda" | 2 |
| 17 | `vista_datos.dart`, `cubiertos` y `cuantos` | 2 |
| 18 | `vista_mapa.dart`, "Nadie de turno" | 2 |
| 19 | `private.post_empty`, vacío | Quién está y el horario, solo para la alerta |
| 20 | `private.post_off_hours`, fuera de horario | 19 y el horario |

La vista 3D hereda además 3, 4 y 5. El texto de `monitor_home.dart` ("sin guarda de turno") hereda 3.

**Otras fallas de la misma causa:** "Sin guarda de turno" en naranja a las 3 a. m. en un puesto que abre a las 6; "sin guarda" cuando el supervisor lo está cubriendo; puesto "con guarda" cuando el guarda salió sin entregar; en un sitio de dos puestos, "sin guarda" sin decir cuál.

## Función dueña de la regla

- Si un puesto pide guarda, si está vacío, desde cuándo y a qué hora toca la roja: `private.post_need`
- Cómo se dice eso en una pantalla (con guarda, alguien va, sin guarda, fuera de horario) y su color: `private.post_state`
- El color de un sitio, con lo que dicen sus puestos y sus alertas: `lib/screens/supervisor/site_board.dart`

## Cómo decide

**`private.post_need(puesto)` es la única que decide.** Es el cuerpo de hoy de `private.post_empty`, que deja de callar en los dos casos que le faltaban. Contesta siempre un renglón:

| Contesta | Qué es |
|---|---|
| `manned` | Hay alguien que cuenta, según `private.post_people` |
| `needs` | Pide guarda a esta hora |
| `red` | Ya pasaron los 5 minutos |
| `empty_since` | Desde cuándo pide guarda y no lo tiene: la hora en que se fue el último, o la hora en que abrió si se fue antes de abrir |
| `tells` | Le toca a la alerta "Puesto sin guarda". Es la misma condición de hoy |
| `reason`, `guard_id`, `since`, `alert_at`, `key`, `detail` | Lo que la alerta usa hoy, sin cambios |

Los 5 minutos quedan escritos solo aquí.

**Las otras tres no deciden nada:**

- `private.post_empty` queda como recorte: los campos de la alerta, solo si `tells`. Quienes la usan (la alerta, su cierre, el relevo) no se tocan.
- `private.post_off_hours` queda como recorte: lo contrario de `needs`.
- `private.post_state` traduce, en este orden:

| Contestan | Estado | Color |
|---|---|---|
| `manned` | `occupied`, con cada persona, desde cuándo y si cubre | en orden |
| no `needs` | `off` | en orden |
| `needs`, y `private.post_on_way` dice que alguien va a tiempo | `coming`, con nombre y hora tope | amarillo |
| `needs`, y nadie va o ya se pasó | `empty`, desde cuándo, y quién no llegó | naranja; rojo si `red` |

- **Si alguien está y además viene su relevo,** sale con guarda y dice también quién viene. **Si cuentan dos,** salen los dos.
- **Guarda fuera del sitio o callado antes del tiempo rojo:** por regla sigue contando. Sale con guarda y su renglón dice "está fuera del sitio desde…" o "no reporta desde…", con `private.gone_text`, la misma frase de la alerta.
- **Sin rol.** Ninguna pregunta quién mira. Por eso no puede contestar distinto a dos personas. Quién ve el sitio lo sigue diciendo `private.site_role`, también para quien cubre monitoreo.
- **Sin tope de días.** Ninguna supone cuánto dura un turno: vale igual uno de una hora que uno de siete días.
- Un puesto apagado, o de un sitio apagado, no tiene estado.
- **Lo que viene entra aquí, no en las pantallas:** "Sin guarda, por asignar" (regla base 22) y "solo por un momento" (regla base 31) serán estados nuevos cuando se construyan.

**Por dónde sale.** `public.supervisor_overview` agrega `post_states`, una fila por puesto activo. El panel de la administración no carga los sitios enteros: pide `public.post_states()`, que trae lo mismo de todos los sitios que esa persona ve. Las dos llaman a `private.post_state`; ninguna decide.

**El sitio.** `SiteLevels.of` queda como el único lugar del color de un sitio: el peor entre sus puestos y lo que ya miraba (alertas, avisos sin respuesta, llegada tarde sin marcar, números de emergencia, fotos y casos). Deja de mirar `missing`, `covered_way` y si `on_duty` está vacío.

**El guarda que no inició** sigue a la vista: es un renglón de su turno (`PunctualityLine`), en naranja como su alerta, y su alerta cuenta mientras esté abierta. Lo que deja de hacer es pintar de rojo un puesto que tiene guarda.

**`on_duty` trae las mismas personas que hoy.** No entra quien cubre: la app vieja usa esa lista para llamar y para el mapa. Solo se le suma `counts`, para que quien salió sin entregar siga en la lista con "Ya no está en el puesto". Quien cubre sale en `post_states`, que es lo que lee la app nueva.

## Qué se borra

- `private.post_empty` y `private.post_off_hours`: su lógica entera. Quedan de una línea, leyendo a la dueña
- `lib/screens/supervisor/site_board.dart`: `emptyPost` entera, las condiciones sobre `missing`, `covered_way` y `on_duty` vacío en `_Board.trouble`, `SiteLevels.of` y `SiteLevels.label`, y el rojo de `_guardRing`
- `lib/screens/sites/site_detail.dart`: los dos `noDuty`, el "Sin guarda" que sale de una lista vacía, y `covering`. El botón "Cubrir turno" ya le pregunta a la base si procede
- `lib/screens/admin/sites_view.dart`, `lib/screens/supervisor/supervisor_home.dart` y `lib/vista/vista_datos.dart`: sus cuentas de puestos con guarda, `enPuesto`, `cubiertos` y `cuantos`
- `lib/vista/vista_mapa.dart`: "Nadie de turno" sacado de una lista vacía

De 20 lugares queda 1. La puntualidad del turno sigue existiendo solo para el renglón de la llegada: ya nadie saca de ahí si el puesto tiene guarda.

## Qué más cambia

- `private.post_need`: nueva, con el cuerpo de la que decidía la alerta. La app no puede llamarla
- `private.post_state`: nueva, solo traduce. La app no puede llamarla
- `public.post_states`: nueva, solo lectura, para quien entró a la app; sin sesión no contesta
- `public.supervisor_overview`: agrega `post_states`. No quita ni cambia ningún campo
- `private.site_on_duty`: agrega `counts`. Las mismas personas, en el mismo orden
- `lib/screens/admin/admin_home.dart` y `lib/screens/admin/admin_data.dart`: el panel pide los estados y no dice "Nada pendiente" con un puesto solo
- `lib/screens/sites/site_alerts_card.dart`: "Todo atendido" mira también los puestos
- `lib/screens/monitor/monitor_home.dart`: su texto dice "un puesto sin guarda", no "sin guarda de turno"
- `supabase/tests/una_regla_un_dueno.sql`: `private.post_need` toma el lugar de `private.post_empty` en las dos listas de R1 y R21, y el de `private.post_off_hours` en R23, como la única que junta el horario con quién está. Son los cinco renglones que hoy salen en rojo con el prototipo; no se agrega ningún permiso, se cambia un nombre por otro
- Tres textos que contestan otra pregunta y hoy se leen como "no hay guarda": `lib/screens/admin/supervisors_status_card.dart` y `lib/screens/admin/supervisor_file_page.dart` dirán "Sin turnos cargados ahora", y `lib/screens/sites/photo_reports.dart` dirá "Nadie a quien pedirle la foto"

## Qué cambia para la gente

Ejemplo: Casa tiene un puesto, Garita. Beto tiene turno de 9 a 11 p. m.

| Pasa esto | Hoy | Con esto |
|---|---|---|
| Juan tiene Garita, Beto no inició, la roja se cerró | Supervisor: "Actuar ya". Administración: cero | Los tres: "Garita: Juan, desde las 10:21 p. m." |
| Garita está sola y la administración cerró la roja | Supervisor: "Actuar ya". Panel: "Nada pendiente. Todo revisado." | Los tres: Garita sin guarda, desde qué hora, en rojo. No suena más de lo que suena hoy |
| Va Pedro | Naranja, sin nombre | Amarillo: "Pedro va en camino" y su hora tope |
| Son las 3 a. m. y Garita abre a las 6 | "Sin guarda de turno", naranja | "No pide guarda a esta hora", en orden |
| El supervisor cubre y ya llegó | "El puesto figura cubierto, sin guarda de turno propio" | "Garita: Sahir cubre, desde las 10:40 p. m." |
| Juan salió sin entregar y pasó el plazo | Sale de turno | "Garita sin guarda"; Juan, "Ya no está en el puesto" |
| Dos puestos, uno solo | "Revise cada puesto" | Dice cuál |
| Garita abrió hace 8 minutos y nadie llegó; ayer se entregó a las 6 p. m. | "Sin guarda", sin decir desde cuándo | "Garita sin guarda" desde la hora en que abrió, en rojo |
| Beto tiene un turno de 7 días y va por el quinto | Hoy no se puede cargar un turno de más de 24 horas | "Garita: Beto, desde el miércoles 23, 12:00 p. m." (cargarlo es la parte 2) |

## Mensajes

Los tres roles leen lo mismo. El guarda no ve nada distinto.

| Estado | Texto |
|---|---|
| Con guarda | "Garita: Juan, desde las 6:00 a. m." |
| Con guarda desde otro día | "Garita: Beto, desde el miércoles 23, 12:00 p. m." Toda hora que no es de hoy lleva su día |
| Con guarda, y está fuera o callado | "Garita: Juan, desde las 6:00 a. m. Está fuera del sitio desde las 9:10 a. m. Llámelo." O "No reporta desde las 9:10 a. m. Llámelo." |
| Con guarda, y viene su relevo | "Garita: Beto, desde las 6:00 a. m. Viene Pedro: debe llegar antes de las 10:40 p. m." |
| Alguien cubre | "Garita: Sahir cubre, desde las 10:40 p. m." |
| Cuentan dos | "Garita: Juan, desde las 6:00 a. m., y Sahir cubre, desde las 10:40 p. m." |
| Alguien va | "Garita sin guarda. Pedro va en camino: debe llegar antes de las 10:40 p. m. Si tarda, llámelo." |
| Quien iba no llegó | "Garita sin guarda desde las 9:00 p. m. Pedro debía llegar antes de las 10:40 p. m. y no ha llegado. Llámelo o mande a otra persona." |
| Sin guarda | "Garita sin guarda desde las 9:00 p. m. Llame a quien debía estar o mande a alguien." |
| Sin guarda y sin turno cargado | "Garita sin guarda y sin turno cargado. Mande a alguien y cargue el turno." |
| Abrió hace menos de 5 minutos y nadie llegó | "Garita sin guarda desde las 6:00 a. m. Si nadie lo recibe, a las 6:05 suena la alerta." |
| No pide guarda | "Garita: no pide guarda a esta hora." Vale para el que está fuera de horario y para el que no pide ninguno |
| Panel, sin alertas y con un puesto solo | "No hay alertas por revisar, pero Garita, en Casa, está sin guarda desde las 9:00 p. m. Toque para abrir el sitio." |
| Panel, varios puestos solos | "No hay alertas por revisar, pero hay 3 puestos sin guarda. Toque para verlos." |
| Tarjeta de alertas de un sitio | "No hay alertas abiertas, pero Garita sigue sin guarda." |
| No se pudo leer | "No se pudo confirmar cómo están los puestos. Vuelva a actualizar." Nunca verde |

En el panel sale además la casilla "Puestos sin guarda", con el mismo dibujo de las que ya existen y solo si hay alguno. El aspecto no cambia.

## Publicar, y volver atrás

- **Una migración.** Tres funciones nuevas (`private.post_need`, `private.post_state`, `public.post_states`) y cuatro reescritas. No escribe datos ni toca una alerta abierta.
- **Con gente adentro:** las dos de la alerta se reemplazan sin borrarlas y con los mismos campos, para que lo que iba a la mitad no falle. La migración no toma ninguna tabla.
- **Una alerta abierta sigue siendo la misma:** su llave (`key`) sale igual.
- **App vieja:** sigue leyendo los campos de siempre y dice lo de hoy hasta que se actualice. El supervisor necesita el APK nuevo para dejar de ver la falla.
- **App nueva y base vieja:** el orden del CI no lo permite. Si aun así falta `post_states`, el sitio sale "Sin actualizar", nunca en orden.
- **Volver atrás:** se publica la app anterior; lo que la base agregó no le estorba. Si lo que falla es la alerta, una migración devuelve los dos textos anteriores, que quedan guardados en la prueba C13.
- **Alertas antes y después, ya comparado con el prototipo:** las 37 pruebas de la base que tocan esta alerta se corrieron con el código del PR 301 y con el prototipo, cada una en su base limpia. 36 dan el mismo resultado renglón por renglón. La otra es la vigilancia, con los cinco renglones de arriba. Falta la de combinaciones (`supabase/tests/puesto_vacio_combinaciones.sql`), que se corre con el código.
- **Costo,** medido en base local con 60 turnos en el sitio. `private.post_state`: 1,3 ms con guarda, 3,2 vacío. La función de la alerta pasa de 1,7 a 2,1 ms vacía y de 0,18 a 0,23 con guarda. `private.post_off_hours`, que corre cuando nace una alerta, pasa de 0,1 a 2 ms. `private.site_punctuality`, que ya corre en cada sitio, tarda 7,5.

## Regla por regla

Se compararon las 39 reglas base, como quedaron el 30 dic, y el contrato de turnos completo. Estas son las que toca; las demás no se tocan.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 1, un puesto un guarda; el turno puede durar varios días | El estado es de cada puesto, no del sitio, y no supone cuánto dura el turno | C8, C28 |
| Base 5, 16 y 26, como quedaron el 30 dic: llegar temprano, "No puedo llegar" y turnos "Sin asignar" | No las contradice ni las construye. El estado sale de quién está y quién va, no de quién tiene el turno: si el guarda avisó que no llega, o el tramo quedó sin asignar, el puesto sale vacío a su hora; si al final llega y recibe, sale con guarda | C7, C1 |
| Base 6, el horario manda | La pantalla cumple en el puesto sin turno. Que un turno cargado fuera del horario deje de pedir guarda va con "Ampliar horario", en su propio PR, fuera de las tres partes | C6 |
| Base 15, el sitio sigue en su color mientras la alerta está callada | La cumple: el color sale del puesto, no de si suena | C24 |
| Base 16, quien iba y no llega | Igual. La pantalla deja de decir "va en camino" a la hora tope | C5 |
| Base 17, roja a los 5 minutos | La pantalla cumple, también sin turno cargado. La alerta de ese último caso sigue siendo la naranja vieja hasta la parte 2, que es donde el turno y el puesto se juntan: hasta entonces los tres leen rojo sin que haya sonado la roja. Las rojas de los 30 y 60 minutos tampoco se quitan aquí | C3, C7, C13 |
| Base 22, "Sin guarda, por asignar" | Sin construir. Tiene su lugar en `private.post_state` | |
| Base 23, quien cubre monitoreo ve igual | La cumple | C25 |
| Base 27, ningún reloj saca a nadie | `private.post_state` no mira cuántas horas lleva. Pero hoy, a las 14 horas de recibir y sin un turno en curso, la base deja de aceptar los reportes del guarda y a los 5 minutos el puesto sale vacío (falla 70). Eso sigue igual aquí y se quita en la parte 2, porque un turno de 7 días no termina bien sin quitarlo | C10, C28 |
| Colores con la alerta callada (Isaac, 27 y 29 dic; punto 17 de "Sin confirmar", ya cerrado) | La cumple: rojo si no va nadie, amarillo con nombre y hora si va alguien | C2, C4 |
| R1 del contrato, ninguna pantalla recalcula, con H7, H9 y A6 (los roles leen el mismo estado) | La cumple para supervisor, monitoreo y administración. El guarda todavía lee `public.post_occupancy`: parte 3 | C1, C17, C18 |
| R17, quien cubre cuenta desde que llega | La pantalla la cumple | C9 |
| R19, puesto vacío siempre con alerta | Igual, con la misma alerta. La pantalla no se queda callada mientras corre el plazo | C2, C13 |
| P5, quien está responde hasta que otro reciba | Igual | C10 |

**Decidido por Claude:** naranja en los primeros 5 minutos (es el color de hoy); una salida justificada por el supervisor sale como sin guarda, en rojo y sin sonar, igual que una roja cerrada; el renglón de quien no inició pasa de rojo a naranja, como su alerta; la casilla del panel. Ninguno cambia quién puede, a quién le suena ni quién responde.

## Qué no cambia, y por qué

- Que un guarda sin turno pueda recibir: es la parte 3. Mientras tanto se ve quién tiene el puesto y desde cuándo.
- `public.post_occupancy`, que le dice al guarda qué puestos están ocupados para que escoja: en la parte 3 deja de escoger y se va con esa pantalla.
- `private.supervisor_sites_on_duty`: cuenta turnos cargados para saber si al supervisor le toca moverse. No contesta si hay guarda; solo se corrige el texto que lo decía.
- `private.photo_on_duty`: contesta a quién pedirle la foto. Solo se corrige el texto.
- Los relojes `private.post_empty_check` y `private.start_tick`, y la naranja "Puesto sin turno programado".
- El tope de 24 horas de un turno: es la parte 2.
- El número de alertas por rol (`private.alert_counts`): que lo pasado a la administración solo lo cuente ella es a propósito. El estado del puesto es igual para todos; el total de alertas puede no serlo.
- Quién decide la falta (PR 304).

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Falla 85: recibe un guarda sin turno, el del turno no inició, la roja se cerró. Con el módulo de monitoreo encendido, supervisor, monitoreo y administración reciben el mismo estado del puesto, por el resumen y por el panel, y es "con guarda". La prueba compara a los tres entre sí y sale en rojo si uno difiere o no recibe nada | `supabase/tests/coherencia_roles.sql` |
| C2 | Garita vacía y la roja cerrada por una persona: los tres leen "sin guarda", rojo, desde la misma hora | `supabase/tests/coherencia_roles.sql` |
| C3 | Vacía hace 3 minutos: naranja. Hace 6: rojo. En un puesto de horario parcial que se entregó ayer, abierto hace 3 minutos: naranja; hace 8: rojo; las dos con la hora en que abrió | `supabase/tests/estado_del_puesto.sql` |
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
| C13 | En una mezcla de recibir, entregar, salir, cubrir, cancelar y cerrar: los textos anteriores de `private.post_empty` y `private.post_off_hours`, guardados en la prueba, contestan lo mismo que los nuevos en cada paso, campo por campo. Todo puesto que `private.post_empty` da por vacío sale "sin guarda" o "alguien va", y después de que corre el reloj no queda sonando una "Puesto sin guarda" sobre un puesto que sale con guarda | `supabase/tests/estado_del_puesto.sql` |
| C22 | Un puesto que no pide ningún guarda, sin turno: en orden, "no pide guarda a esta hora" | `supabase/tests/estado_del_puesto.sql` |
| C23 | Guarda fuera del sitio, y guarda callado, antes del tiempo rojo: con guarda, y su renglón dice cuál de las dos y desde cuándo | `supabase/tests/estado_del_puesto.sql` |
| C24 | Alguien tomó la roja con su nombre y una hora, sin mandar a nadie: no suena y los tres leen "sin guarda", rojo | `supabase/tests/coherencia_roles.sql` |
| C25 | Un supervisor que cubre monitoreo mira un sitio que no es suyo: lee lo mismo que monitoreo. Al dejar de cubrir, no lee nada | `supabase/tests/coherencia_roles.sql` |
| C26 | El guarda se pasó de su hora, sigue ahí, y su relevo va en camino: con guarda, y dice quién viene | `supabase/tests/estado_del_puesto.sql` |
| C27 | Cuentan dos, el del acta y quien llegó a cubrir: con guarda, con los dos nombres | `supabase/tests/estado_del_puesto.sql` |
| C28 | Turno de 7 días recibido una sola vez: del día 1 al 7 sale con guarda, desde la hora en que recibió, y ningún rol lee "sin llegada" ni "sin guarda". Si al quinto día se va, sale sin guarda. La prueba quita el tope de 24 horas dentro de su propia transacción, porque cargarlo es la parte 2 | `supabase/tests/estado_del_puesto.sql` |
| C29 | Un turno de más de 24 horas que nadie recibió: sin guarda, rojo, aunque la puntualidad ya no lo mire | `supabase/tests/estado_del_puesto.sql` |
| C14 | Sin alertas y con un puesto solo, el panel no dice "Nada pendiente" ni la tarjeta "Todo atendido" | `test/estado_del_puesto_test.dart` |
| C15 | Cada texto de la tabla de mensajes, completo a 360 píxeles | `test/estado_del_puesto_test.dart` |
| C16 | Falta el estado o la carga falló: "Sin actualizar", nunca en orden | `test/estado_del_puesto_test.dart` |
| C17 | Una pantalla nueva que deduzca "sin guarda" de `on_duty` o de `punctuality` sale en rojo | `test/estado_del_puesto_test.dart` |
| C18 | Una función nueva de la base que decida el estado por su cuenta sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C19 | La app vieja recibe los mismos campos que hoy, con los mismos valores | `supabase/tests/estado_del_puesto.sql` |
| C20 | De punta a punta: el puesto queda solo, la administración cierra la roja, y las tres pantallas dicen lo mismo | `e2e/simulacro.js` |

## Textos que se corrigen en el mismo PR

`docs/mapa-de-pantallas.md` (el renglón de `SiteLevels.emptyPost`, el panel y Sitios), `docs/supervisor-y-monitoreo.md` (de dónde sale el estado) y `docs/pantallas-y-diseno.md` (Sitios).
