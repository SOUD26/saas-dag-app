# Diseño: la ubicación real del guarda, con su margen de error

Isaac lo pidió el 2026-12-25: saber la última ubicación real de un guarda que salió, hacia dónde iba, qué tan buena era la lectura, y que la línea de la ronda sea el camino que caminó y no una recta entre puntos. El ejemplo que confirmó: hora de la última ubicación, la calle, un margen de error de 15 metros y una flecha hacia dónde iba. "Es aproximado, y la pantalla lo diría".

Este diseño trae el dato y dos lugares donde se ve: la ficha del guarda y "Ver su ronda", en la vista de prueba. Las capas (calor, internet, GPS, incidentes) y la tarjeta de la app normal van en sus propios PR, encima de esto.

## Causa raíz
La base no guarda dónde estuvo el guarda. `guard_presence` tiene solo la última posición y cada latido pisa la anterior; `guard_beats` conserva la distancia y la precisión, sin coordenadas. Con una sola posición no hay dirección, no hay camino y no hay forma de saber qué zonas fallan. Nace en los datos, no en la pantalla.

De lo mismo salen cuatro cosas: "Fuera del sitio" sin decir hacia dónde, la línea recta de la ronda, el mapa de calor inventado y no poder distinguir un guarda que se fue de un GPS que falló.

El teléfono sí lee la posición cada 3 minutos. Se pierde al llegar.

## Función dueña de la regla
- Todos los límites (cada cuánto, hasta cuándo, batería mínima, qué es quieto, qué margen es malo, cuántas lecturas hacen falta): `private.track_limits` (nueva)
- Qué hace el teléfono y hasta cuándo: `private.track_mode` (nueva)
- Qué puesto recibido tenía el guarda a la hora de una lectura, y desde y hasta cuándo: `private.track_turn` (nueva)
- Si ese teléfono era el del turno a esa hora: `private.track_phone_ok` (nueva)
- De qué ronda es una lectura: `private.track_round` (nueva)
- Qué se contesta de cada lectura (guardada, descartada o todavía no) y qué se guarda: `private.track_store` (nueva)
- Dentro, fuera o no se sabe, contando el margen de error: `private.track_side` (nueva)
- Hacia dónde iba, o "dirección desconocida": `private.track_heading` (nueva)
- Si en un lugar falla el GPS o el internet: `private.zone_quality` (nueva)
- La frase que ayuda a decidir: `private.place_advice` (nueva)
- Qué se borra y qué resumen queda: `private.track_cleanup_tick` (nueva)
- A qué hora pasó algo que el teléfono mandó tarde: `private.entry_at` (ya existe, Turnos R9, no se toca)
- Desde cuándo un sitio cuenta a alguien como callado: `private.presence_rule` (ya existe, no se toca)
- Si para una **alerta** la lectura está dentro del sitio: `private.fix_inside` (ya existe, no se toca)
- Quién puede ver a un guarda en un sitio: `private.can_see_rounds` (ya existe, no se toca)
- Qué puesto tiene el guarda ahora: `private.guard_duty_now` (ya existe, no se toca)
- Quién hace una ronda ahora: `private.patrol_people` (ya existe, no se toca)
- Si la empresa lo tiene encendido: `private.module_on` (ya existe, no se toca)

**Dos preguntas que se parecen y no son la misma.** Cada una queda cuidada en `supabase/tests/una_regla_un_dueno.sql`, para que ninguna conteste por la otra:

| Existe | Contesta | Por qué aquí no sirve |
|---|---|---|
| `private.guard_turn_site` | Si un **latido** cuenta: con su horario, 30 minutos antes y después | Esos 30 minutos guardarían el camino a su casa. `private.track_turn` cuenta solo de recibir a entregar |
| `private.fix_inside` | Si una lectura puede abrir o cerrar una **alerta**: acepta hasta 100 m de margen | Con 90 m de margen no se puede afirmar "está dentro". `private.track_side` tiene tercera respuesta: no se sabe |

## Qué se borra
- En `lib/vista/vista_ronda.dart` y `vista_web/mapa.js`: la recta entre puntos y su frase "No es el camino exacto", solo cuando la ronda tiene camino guardado. Una ronda sin camino las conserva: siguen siendo verdad.

## Cómo decide

### Qué guarda cada lectura
Posición, margen de error en metros, hora, si el GPS era falso, y cómo estaba el internet en ese momento. También se guarda la lectura que **no** consiguió ubicación: si solo llegaran las buenas, la zona donde el GPS falla saldría "sin datos", que es justo lo que se quiere saber.

El internet se anota así: `con`, `sin`, `apagado` (el guarda lo cortó o puso modo avión, según `PhoneReady.switchedOff`) y `no_llega` (hay red, pero el último envío falló). `apagado` no cuenta contra la zona. Se guardan también las barras y la compañía telefónica, porque una calle puede ser buena con una compañía y mala con otra.

### La hora
La decide `private.entry_at`, la misma de los turnos. El teléfono manda lo que ya mandan los otros registros (`lib/phone_clock.dart`): la hora del toque, cuánto pasó según el contador interno, que no cambia si mueven el reloj, y la última vez que supo la hora del servidor. En Kotlin el contador se lee igual que en `upClock` de `MainActivity.kt`.

Esa función contesta siempre alguna hora, y dos de sus respuestas aquí harían daño. Se deciden **antes** de guardar:
- **Más de 24 horas:** la función la pondría en "hace 24 horas", y todo lo viejo quedaría amontonado en un minuto. Se descarta sin llamarla.
- **Hora que no se puede comprobar** (el teléfono se reinició y no volvió a saber la hora): la función contesta "ahora", y pasaría por la última ubicación. Se descarta.

### Cada cuánto
| Situación | Qué hace el teléfono | Por qué |
|---|---|---|
| De turno, sin ronda y dentro del sitio | Nada nuevo: guarda la posición del latido de 3 min | No gasta más GPS |
| Con una ronda abierta y puntos por leer | Lee cada 20 s mientras camina y manda cada 60 s, hasta que la ronda cierra | "cada 15 a 30 s mientras camina" |
| Última lectura fuera del sitio, dentro de su horario | Lo mismo, hasta 30 min desde que salió o hasta el fin de su horario, lo primero; después, vuelve al latido | Saber hacia dónde salió |
| Quieto 2 min, en cualquiera de las dos | Apaga el GPS. Lo despierta el sensor de movimiento, sin permiso nuevo; si el teléfono no lo tiene, una lectura por minuto | "casi nada quieto" |
| Batería en el mínimo o menos y sin cargar | Solo la del latido | La carga que queda es para el pánico |

**La base decide y el teléfono obedece.** `private.track_mode` contesta una orden completa: seguir o no, hasta qué hora, cada cuánto leer, cada cuánto mandar, batería mínima y qué es quieto. Los números salen de `private.track_limits` y no están escritos en el teléfono. Sin orden vigente, el teléfono hace lo del latido y nada más. Así, sin internet, sigue solo hasta la hora que decía la última orden.

La orden llega con cada latido, y al momento cuando el guarda lee un punto o abre su ronda. Siguiendo de cerca, la última ubicación se ve con **un minuto y medio** de atraso como mucho. El principio de una salida se sabe con el latido: hasta 3 minutos después de salir. Una ronda que empieza sin internet no recibe la orden: guarda la posición del latido, y la línea sale punteada entre una y otra.

Quieto quiere decir que en 2 minutos ninguna lectura se alejó de la primera más que la suma de los dos márgenes.

### Hacia dónde iba
`private.track_heading` toma la última lectura buena (margen de 40 m o menos, no falsa) y busca hacia atrás, hasta 5 minutos, la primera separada por **más que los dos márgenes sumados**. Esa pareja da la dirección. Si no hay pareja, dice "Dirección desconocida" y no hay flecha. Nunca se inventa.

Lo que diga "hacia" es un nombre solo si hay un punto de ronda del sitio a menos de 150 m y dentro de 30 grados de la flecha; el más cercano. Si no, el rumbo: "hacia el sur". Las entradas y los puentes se suman cuando existan en la base (`vista-entradas-y-camaras.md`, PR 261).

### Si en la zona falla
`private.zone_quality` mira las lecturas de 30 días a 25 m o menos de ese lugar, de todos los guardas del sitio. Con menos de 20 lecturas o de menos de 3 días distintos contesta **"sin datos"**, nunca "buena". Con suficientes: "casi nunca falla" (menos de 5 %), "a veces falla" (de 5 a 20 %) o "falla seguido" (más de 20 %).

- El GPS falla si no dio ubicación o el margen pasa de 40 m. La que no dio ubicación cuenta en el lugar de la última buena del mismo guarda, si es de 2 minutos antes o menos.
- El internet falla con `sin` o `no_llega`. Se cuenta por compañía telefónica: la del guarda si alcanza; si no, sin datos.

### Dentro, fuera o no se sabe
`private.track_side` cuenta el margen. **Dentro:** el círculo entero cae dentro del sitio. **Fuera:** el círculo entero cae fuera. Si el círculo cruza la orilla, o la lectura es falsa o no dio ubicación: **no se sabe**. Es más estricta que la alerta a propósito, y por eso puede decir "no se sabe" con una alerta de "Fuera del sitio" abierta: es justo la duda que la persona tiene que resolver llamando.

### La frase
`private.place_advice` es la única que la decide. La usan esta ficha, la tarjeta del supervisor y las capas. Gana el primer renglón que se cumpla, y entre todos cubren cualquier combinación (C530 las recorre completas).

**"La anterior"** es la última lectura del mismo recibo con ubicación y que no es falsa. Las falsas y las que no dieron ubicación se saltan: de una falsa no se dice dónde estaba.

"Callado" es más tiempo sin reportar que el de "Sin señales" de ese sitio, `private.presence_rule('silent', sitio)`: si el administrador lo pone en 10 minutos, la frase espera 10.

| | Qué pasa | Frase |
|---|---|---|
| 0 | Terminó su horario, no ha entregado, y su última señal es más nueva que su última lectura guardada por más de lo que tarda en mandar una (`private.track_limits`): el latido y el recorrido van por carriles distintos | "Su turno terminó a las 6:00 PM y no ha entregado el puesto. Si salió del sitio, ya no se guarda dónde está. Llámelo." |
| 1 | La última lectura es falsa | "El teléfono manda una ubicación falsa. Llámelo." |
| 2 | Callado, y ahí su internet casi nunca falla | "Aquí el internet casi nunca falla y dejó de reportar. Llámelo ya." |
| 3 | Callado, y ahí a veces falla o falla seguido | "Dejó de reportar, y aquí el internet a veces falla." (o "falla seguido") "Confírmelo con una llamada." |
| 4 | Callado, zona sin datos de internet | "Dejó de reportar, y de esta zona faltan datos de internet. Confírmelo con una llamada." |
| 5 | Reporta, la última no dio ubicación, y no hay ninguna anterior (ninguna dio ubicación, o las que dieron eran falsas) | "El GPS no ha dado una ubicación confiable en este turno. Llámelo." |
| 6 | Reporta, la última no dio ubicación, y la anterior quedó dentro | "Ahora el GPS no da su ubicación. A las 4:08 PM estaba dentro del sitio." |
| 7 | Lo mismo, y la anterior quedó fuera, o su margen cruzaba la orilla | "Ahora el GPS no da su ubicación. A las 4:08 PM estaba fuera del sitio." (o "en la orilla del sitio") "Confírmelo con una llamada." |
| 8 | Dentro | "Está dentro del sitio, contando el margen de error." |
| 9 | No se sabe: el margen cruza la orilla | "El margen de error cruza la orilla del sitio: puede estar dentro o fuera. Confírmelo con una llamada." |
| 10 | Fuera, y ahí el GPS a veces falla o falla seguido | "Aquí el GPS a veces falla." (o "falla seguido") "Confírmelo con una llamada." |
| 11 | Fuera, y zona sin datos de GPS | "Faltan datos del GPS en esta zona. Confírmelo con una llamada." |
| 12 | Fuera, ahí el GPS casi nunca falla, y esta lectura tiene margen de más de 40 m | "Esta lectura es floja, aunque aquí el GPS casi nunca falla. Espere la siguiente o llámelo." |
| 13 | Fuera, lectura buena y con internet, y ahí los dos casi nunca fallan | "GPS bueno y señal buena, y aquí casi nunca fallan. Es probable que sí esté fuera." |
| 14 | Fuera, lectura buena, el GPS casi nunca falla ahí, y el internet no está bueno o no se sabe | "GPS bueno, y aquí casi nunca falla. Es probable que sí esté fuera." |

Tres cosas que esta tabla cuida: **"señal buena" se dice solo si se miró el internet** (13); una lectura mala se dice de esa lectura y no de la zona (12); y "aquí falla" sale solo de `private.zone_quality`, con datos suficientes.

Aparte de la frase, la ficha lleva el renglón del internet: "Con internet", "Sin internet", "Tiene internet, pero no llegó" o "Lo apagó en el teléfono, o puso modo avión". Como eso último se sabe cuando vuelve, se dice con sus horas: "De 4:08 a 4:31 PM tuvo el internet apagado en el teléfono."

Debajo siempre dice: "Le ayuda a decidir. La alerta sigue igual." **No cambia el color, no calla y no cierra ninguna alerta**, y ninguna función de alertas la lee (C531).

"Fuera" es fuera del **sitio**, igual que la alerta de hoy. La base no sabe dónde queda cada puesto; decir "fuera del puesto" necesita guardarlo y va en otro PR.

### Quién lo ve
Lo que diga `private.can_see_rounds` para el sitio donde está de turno: administrador, súper admin, supervisor de ese sitio y monitoreo. El guarda, el cliente y el condómino, no. Es la misma respuesta para la ronda y para quien la camina: con otra regla se vería la ronda y no el camino, o al revés.

### Solo durante el turno
El teléfono lee solo con el servicio de turno encendido. El servidor lo comprueba otra vez en `private.track_turn`: la lectura vale si está entre recibir y dejar **ese** puesto.

**Cada relevo tiene dos horas,** la del toque (`happened_at`) y la de cuando llegó a la base (`created_at`). Aquí manda siempre **la del toque**:

| Extremo | Hora que manda |
|---|---|
| Empieza | La del toque en que recibió |
| Termina porque entregó, o recibió otro puesto | La de ese toque |
| Termina porque otro recibió su puesto | La del toque del que recibió, no `post_holder_ends.ended_at`, que lleva la hora de llegada. Si ese toque es anterior al suyo (el otro recibió primero y se supo después), `ended_at`: hasta ahí estuvo él |
| Termina porque lo cerraron desde la web o desactivaron la cuenta | `post_holder_ends.ended_at` |
| Termina porque se fue sin entregar y el sistema liberó el puesto (`abandoned`) | `post_holder_ends.ended_at`, con el límite de abajo: esa hora llega dos horas o más después de que se fue |

**Terminó su horario y no ha entregado.** Marvin termina a las 6:00 PM, olvida entregar y se va con el teléfono. La base lo cree con el puesto hasta pasadas las 8:00. Por eso, desde el fin de su horario **solo se guarda lo que está dentro del sitio** (`private.track_side` contesta "dentro"): puede estar esperando al relevo. Lo de fuera, lo que no se sabe y lo que no dio ubicación se descarta para siempre, y no manda seguir. La orden de seguir por estar fuera nunca pasa del fin del horario, así que sin internet tampoco sigue.
- Su horario es el turno cargado en ese sitio, suyo o el que cubre, que **ya empezó a la hora de la lectura y termina después de que recibió este puesto**, con la hora del toque. Es como lo elige `private.duty_end`. Si hay varios, el que empezó de último: con otro turno suyo pegado, cuenta ese.
- Si ninguno cumple, su horario no ha terminado: vale hasta que deja el puesto. Así, quien hoy recibe a las 5:40 AM para entrar a las 6:00 no carga con el turno de ayer, y quien hoy no tiene turno cargado tampoco.
- La orden de seguir por **ronda** también corta al fin del horario si está fuera del sitio: lo que mandara se descartaría.
- Si se va **antes** de terminar su horario, se sigue como dice este diseño: es el caso que Isaac pidió.

**El relevo que se supo tarde.** Beto recibe sin señal a las 6:00 y su aviso llega a las 8:00. Entre las 6:00 y las 8:00 la base creía que Marvin seguía, y guardó lo suyo. Cada lectura lleva de qué recibo es. Al leer, `public.guard_place` y `public.round_path` cortan en el fin de ese recibo, así que su camino a casa no se ve desde el momento en que se supo. `private.track_cleanup_tick` borra esas lecturas en la pasada de cada hora.

**Tres respuestas por lectura,** y el teléfono borra solo con las dos primeras:

| Respuesta | Cuándo |
|---|---|
| Guardada | Vale. También si ya estaba: repetir el envío contesta lo mismo |
| Descartada para siempre | Más de 24 horas, hora que no se puede comprobar, del futuro, datos imposibles, módulo apagado, terminado su horario y no estaba dentro del sitio, o tomada en un teléfono que no llevaba el turno a esa hora |
| Todavía no | Ningún recibo suyo cubre esa hora, o el recibo sigue abierto y falta el primer latido que dice qué teléfono lleva el turno. Puede estar por llegar en otra cola |

Las que esperan se vuelven a mandar cada 15 minutos y no frenan a las nuevas. **Mientras esperan no se guarda nada en la base.** A las 24 horas se descartan y el teléfono las borra.

**Lo que queda por mandar al entregar.** Si entregó sin señal, el servicio de turno se apaga y con él toda lectura. Lo pendiente lo manda `TrackJob.kt`: Android lo despierta cuando hay internet, manda y se apaga. **No lee el GPS,** y no existe si no hay nada por mandar. Sirve hasta 24 horas después.

**Un teléfono de la empresa que usan dos.** Cada lectura se guarda con el guarda que la caminó y sale con la llave de él. Si esa llave ya no vale, espera a que él vuelva a entrar en ese teléfono, y a las 24 horas se borra. Nunca sale con la llave de otro.

**El turno que siguió en otro teléfono.** `private.guard_duty_phone` guarda solo el de ahora y desde cuándo. `private.track_phone_ok` acepta el de ahora, y también el de antes si la lectura es anterior al cambio y ese teléfono tiene latidos guardados de ese mismo turno.

**Un turno entero sin internet.** Recibió y entregó sin señal, y el servicio ya está apagado cuando vuelve: el primer latido no llega nunca y ningún teléfono queda anotado. Si ese recibo **ya terminó** y no hay ningún latido suyo entre recibir y dejar, vale el teléfono que manda las lecturas. Si dos mandan, vale el que ya tiene lecturas guardadas de ese recibo y lo del otro se descarta. Mientras el recibo siga abierto, espera el latido.

`private.track_phone_ok` no abre ninguna alerta: de eso avisa el latido.

**Quien cubre.** Se sigue a quien **recibió el puesto**, también si lo recibió para cubrir. A quien cubre sin recibirlo (guarda, supervisor o administrador) no: su llave recibe la orden de no seguir, no se guarda nada suyo, y su ficha dice "Está cubriendo sin haber recibido el puesto. Su recorrido no se guarda." Seguir a un supervisor es otra decisión y la toma Isaac.

### Qué lecturas son de una ronda
La ronda es del puesto, no de la persona. `private.track_round` da la ronda abierta a esa hora del puesto que el guarda tenía; si el sitio lleva una sola ronda para todos, la de quien recibió puesto de último a esa hora. Es la regla de `private.patrol_people`, contestada para una hora pasada; una prueba compara las dos para "ahora" (C541).

**Con un relevo a la mitad,** `public.round_path` devuelve un tramo por persona, con su nombre. La línea no une el uno con el otro: entre los dos se lee "Cambio de guarda a las 4:10 PM".

### Cuánto se guarda
La lectura completa, 90 días (Isaac, 2026-12-25). Si es de un turno con un pánico o un caso todavía abierto, se queda hasta que cierre, y con ella **toda la ronda** a la que pertenece, también lo que caminó otro guarda. Así una ronda con relevo pasa al resumen una sola vez y completa, nunca una mitad hoy y la otra al cerrar el caso. Al cumplirse, `private.track_cleanup_tick` la suma al resumen del mes y la borra en el mismo paso: o pasan las dos cosas o ninguna.

- **Se cuenta por día, con la zona horaria de la empresa.** Las lecturas de una ronda van todas con el día en que **se abrió**: la de 11:50 PM a 12:10 AM se suma una sola vez.
- **El resumen es por cuadros de 10 m:** cuántas lecturas, cuántas sin buen GPS, cuántas sin internet y cuántas rondas pasaron. Los cuadros se cuentan desde el ecuador y el meridiano cero, no desde el pin del sitio: si alguien mueve el pin, el resumen viejo no se corre.
- **El resumen no guarda el nombre del guarda ni su cuenta.** En un sitio con un solo guarda se puede deducir quién fue, y por eso se le dice al guarda que ese resumen queda. No tiene fecha de borrado.
- **Sigue corriendo con el módulo apagado y con la empresa inactiva.** Los 90 días se le prometieron al guarda.

Es la única excepción a "el historial no se borra", y es decisión de Isaac.

## Qué más cambia
**Base** (migración nueva; no toca alertas, latido, pánico, rondas ni turnos)
- `private.guard_track`: las lecturas. En `private` a propósito: ninguna sesión la puede leer directo, solo por las dos funciones de abajo.
- `private.site_track_month`: el resumen por cuadros, sin guarda.
- `private.guard_track_notice`: qué guarda aceptó qué versión del aviso, y cuándo.
- `public.guard_track_send`: la única puerta de entrada. Recibe la llave del teléfono (la misma del latido), si aceptó el aviso y hasta 100 lecturas, cada una con su id creado en el teléfono; repetir el envío no duplica. Contesta una de las tres respuestas por lectura, y la orden que toca.
- `public.guard_place`: última ubicación con hora y margen, las de los 30 minutos anteriores, hacia dónde iba, GPS, internet, zona y frase; o por qué no hay ninguna.
- `public.round_path`: el camino de una ronda, en orden, un tramo por persona y con cada hueco marcado.
- Módulo `ubicacion` en `modules`, **apagado para todas las empresas**. Lo enciende el súper admin donde ya enciende los demás. Apagado, el teléfono no guarda ni manda nada y las pantallas quedan como hoy.
- Tarea `track-cleanup`, cada hora en el minuto 41, que ninguna otra usa.
- `ci/anonimizar-reglas.tsv`: la tabla no se copia a staging.
- `supabase/tests/una_regla_un_dueno.sql`: suma las dueñas nuevas. Falla si otra función escribe en `guard_track`, si alguna de alertas, turnos o pánico la lee, si la frase se arma en otro lado, si un límite de `private.track_limits` aparece escrito en otra función o en `TrackRule.kt`, o si algo de aquí pregunta por `private.guard_turn_site`.
- `supabase/staging/demo-viva.sql`, solo staging: los guardas de Demo caminan de verdad entre sus puntos, por `private.track_store`.

**Teléfono** (APK nuevo)
- `TrackRule.kt`: obedece la orden y dice si está quieto. Reglas puras, probadas sin teléfono y sin ningún límite escrito.
- `TrackStore.kt`: la cola en el teléfono, por guarda. Hasta 3,000 lecturas; si se llena, salen las más viejas.
- `TrackLane.kt`: lee y manda, en **su propio hilo**, con su propia conexión y su propio pedido de GPS. No usa el turno de espera de `BeatSender`. Si se cuelga o falla, el latido y el pánico siguen.
- `TrackJob.kt`: manda lo pendiente después de entregar. No lee.
- `DutyService.kt`: enciende y apaga el carril con el turno. `BeatSender.kt`: un renglón que le deja al carril la posición que ya leyó. Lo que manda el latido, cuándo y a quién no cambia (C512).
- `lib/screens/guard/guard_home.dart`: el aviso al guarda, encima de lo que esté haciendo, menos del pánico. Sin "Entendido" no se guarda ninguna lectura; el turno, el latido y el pánico siguen como hoy.

**Vista de prueba**
- `vista_web/mapa.js`: círculo del margen, puntos anteriores, flecha y camino real, como en la muestra. `lib/vista/vista_persona.dart` y `lib/vista/vista_ronda.dart`: los datos y la frase. `lib/vista/solo_mirar.dart`: las dos funciones nuevas entran a la lista de lo que la vista puede pedir.
- En "Ver su ronda", la línea va por el camino guardado. Donde pasaron más de 90 s sin lectura sale punteada: "Sin lecturas entre 4:10 y 4:14". Una lectura con margen de más de 40 m no dobla la línea.

**Documentos:** `docs/guarda-y-rondas.md`, `docs/alertas-y-panico.md`, `docs/estabilidad.md`, `docs/mapa-de-pantallas.md` y la entrada para `registro-datos-legal`.

## Qué cuesta
Estimado; se mide antes de encenderlo a una empresa.

| | Por guarda, turno de 12 h con 2 h de rondas | Con 5 puestos | Con 100 puestos |
|---|---|---|---|
| Lecturas | unas 600 | 6,000 al día | 120,000 al día |
| Base, con 90 días guardados | unos 0.14 MB por turno | unos 125 MB | unos 2.5 GB |
| Datos del teléfono | alrededor de 1 MB | | |

Cabe en el plan de hoy de la base con el primer cliente, no con cien puestos.

**Batería.** El gasto está en el GPS encendido, no en enviar. No hay cifra honesta sin medirla: en el Redmi, un turno igual con el módulo apagado y otro encendido, misma ronda, mirando el porcentaje por hora. **Se activa para una empresa si gasta hasta 2 puntos más por hora de ronda y 1 punto más en el resto del turno.** Si pasa, se sube a 30 s y se mide otra vez.

## Mensajes
| Quién | Cuándo | Qué se lee |
|---|---|---|
| Guarda | Una vez, antes de la primera lectura | "**Su teléfono guarda por dónde camina.** Desde que recibe el puesto hasta que lo entrega se guarda su ubicación cada 3 minutos. En las rondas, o si sale del sitio, cada 20 segundos. También se guarda si tenía internet o lo apagó, cuánta señal había y su compañía telefónica. Lo ven su supervisor, monitoreo y la administración. A los 90 días se borra, o cuando cierre el caso si hay uno abierto. Queda un resumen de las zonas, sin su nombre. Si su horario ya terminó, fuera del sitio no se guarda nada, aunque no haya entregado. Fuera del turno, tampoco." Botón "Entendido" |
| Guarda | Cada vez que abre la app, hasta que toque "Entendido" | El mismo aviso |
| Guarda | Mientras sigue el camino | La notificación fija suma: "Guardando su recorrido" |
| Quien puede verlo | Hay ubicación | "4:11 PM, margen de 15 m. Es aproximado." |
| | No hay dirección | "Dirección desconocida" |
| | La lectura no dio ubicación | "A las 4:11 PM el GPS no dio ubicación. La última es de las 4:08 PM." Si no hay ninguna anterior, solo la primera parte |
| | Llegó tarde | "Tomada sin internet a las 4:11 PM. Llegó a las 4:40 PM." |
| | No ha tocado "Entendido" | "Marvin no ha aceptado el aviso de ubicación. Pídale que abra la app y toque Entendido." |
| | Cubre sin haber recibido el puesto | "Está cubriendo sin haber recibido el puesto. Su recorrido no se guarda." |
| | Cambio de guarda a mitad de ronda | "Cambio de guarda a las 4:10 PM" |
| | De turno, con el aviso aceptado y sin ninguna lectura | "Todavía no hay ubicaciones de este turno." |
| | Módulo apagado | Nada nuevo: la ficha queda como hoy |
| | El guarda entra por la web o con un APK anterior | "Su teléfono no manda el recorrido. Necesita la versión nueva de la app." |
| | No contestó la base | "No se pudo actualizar: la ubicación.", con Reintentar |

## Qué hechos ya guardan posición (para la capa de incidentes)
| Hecho | ¿Tiene posición? |
|---|---|
| Pánicos (`panic_events`), llegadas (`shift_verifications`), relevos (`post_handovers`), lecturas de ronda (`patrol_scans`) | Sí |
| Incidentes y novedades (`site_log`) | No |
| Salidas del sitio (alertas de presencia) | No |

Con este diseño los dos que faltan se ubican por la hora: la lectura del guarda más cercana, hasta 3 minutos antes o después. No hace falta tocar la bitácora ni las alertas. Los de antes de encender el módulo quedan "sin lugar", y la capa lo dirá.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C501 | Módulo apagado: el envío contesta "apagado", no se guarda nada y el teléfono deja de leer | `supabase/tests/ubicacion_real.sql` |
| C502 | De turno sin ronda y dentro del sitio: modo latido | `supabase/tests/ubicacion_real.sql` |
| C503 | Ronda abierta con puntos por leer: seguir, hasta la hora en que la ronda cierra; al leer el último, latido | `supabase/tests/ubicacion_real.sql` |
| C504 | Ronda del mismo puesto que lleva otro guarda: no sigue a este | `supabase/tests/ubicacion_real.sql` |
| C505 | Última lectura fuera: seguir; a los 30 min seguidos, latido; si entra y vuelve a salir, seguir otra vez | `supabase/tests/ubicacion_real.sql` |
| C506 | Lectura con margen de más de 100 m o falsa: no dispara "fuera" | `supabase/tests/ubicacion_real.sql` |
| C507 | Quieto 2 min: apaga el GPS; se mueve: lo enciende; sin sensor: una por minuto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C508 | GPS que baila parado, con margen de 20 m: cuenta como quieto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C509 | Batería en el mínimo que mandó la base, sin cargar: solo latido; cargando: normal; si la base manda otro mínimo, ese | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C510 | Sin internet: sigue hasta la hora de la última orden, y ni un minuto más; sin ninguna orden, latido | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C511 | Cola llena: salen las más viejas, nunca las nuevas | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C512 | El servicio de turno corre contra un servidor que contesta el latido y **no contesta** el recorrido, con el módulo apagado y encendido: los latidos salen a la misma hora y con lo mismo. Con el GPS ocupado por el recorrido, el pánico sale igual y con su ubicación | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackLaneServiceTest.kt` |
| C513 | El mismo envío dos veces: una sola lectura | `supabase/tests/ubicacion_real.sql` |
| C514 | Seis horas sin señal: cada lectura con su hora, marcada como llegada tarde | `supabase/tests/ubicacion_real.sql` |
| C515 | Reloj adelantado o atrasado: la hora sale bien, por `private.entry_at`. Reinicio sin volver a saber la hora: no entra, y nunca con la hora de ahora | `supabase/tests/ubicacion_real.sql` |
| C516 | Lectura de 23 h 59: entra con su hora. De más de 24 h, o del futuro: no entra, y ninguna queda en "hace 24 horas" | `supabase/tests/ubicacion_real.sql` |
| C517 | Tomada después de entregar: no entra; antes de entregar y llegada tarde: entra | `supabase/tests/ubicacion_real.sql` |
| C518 | Camino a su casa, con turno por empezar o recién terminado: no entra, aunque `private.guard_turn_site` diga que sí | `supabase/tests/ubicacion_real.sql` |
| C519 | Turno en otro teléfono: descarta y no abre ninguna alerta. Si el turno pasó de un teléfono a otro, entra lo que el primero leyó antes del cambio y no lo de después | `supabase/tests/ubicacion_real.sql` |
| C520 | Llave vencida, inventada o de cuenta desactivada: "no autorizado" y nada guardado | `supabase/tests/ubicacion_real.sql` |
| C521 | Lectura tardía más vieja que la última: no la reemplaza en la ficha | `supabase/tests/ubicacion_real.sql` |
| C522 | Dos lecturas separadas por más que sus márgenes: flecha con el rumbo correcto | `supabase/tests/ubicacion_real.sql` |
| C523 | Una sola lectura, se movió menos que el margen, o la pareja tiene más de 5 min: "Dirección desconocida" | `supabase/tests/ubicacion_real.sql` |
| C524 | Fue y volvió: la flecha dice hacia dónde iba al final, no al principio | `supabase/tests/ubicacion_real.sql` |
| C525 | Punto de ronda delante: su nombre; ninguno delante: el rumbo | `supabase/tests/ubicacion_real.sql` |
| C526 | 19 lecturas, o 200 del mismo día: "sin datos" | `supabase/tests/ubicacion_real.sql` |
| C527 | Lugar donde el GPS no da ubicación: sale que falla, no "sin datos" | `supabase/tests/ubicacion_real.sql` |
| C528 | Internet apagado a mano: no cuenta contra la zona | `supabase/tests/ubicacion_real.sql` |
| C529 | Buena con una compañía y mala con otra: contesta la del guarda | `supabase/tests/ubicacion_real.sql` |
| C530 | Todas las combinaciones de lectura, lugar, zona e internet: siempre hay una frase y es la de la tabla. "Señal buena" nunca sale con el internet malo o sin datos, ni "dentro" con el margen cruzando la orilla. Con la anterior falsa: se salta y habla de la buena de antes; si solo hubo falsas o ninguna, el renglón 5; nunca "en la orilla" | `supabase/tests/ubicacion_real.sql` |
| C531 | La misma jornada con y sin lecturas: mismas alertas, colores, avisos y cierres | `supabase/tests/ubicacion_real.sql` |
| C532 | Administrador, súper admin, supervisor del sitio y monitoreo ven; supervisor de otro sitio, otra empresa, guarda, cliente y condómino, no | `supabase/tests/ubicacion_real.sql` |
| C533 | Nadie con sesión lee ni escribe las tablas directo | `supabase/tests/ubicacion_real.sql` |
| C534 | Día 90 sigue; día 91 pasa al resumen y se borra. Si falla a mitad, no pasa ninguna de las dos. Correrlo dos veces no suma doble. Corre igual con el módulo apagado y la empresa inactiva | `supabase/tests/ubicacion_real.sql` |
| C535 | El resumen no guarda nombre ni cuenta de ningún guarda | `supabase/tests/ubicacion_real.sql` |
| C536 | Dos envíos del mismo guarda a la vez: ni error ni duplicado | `supabase/tests/dos_conexiones/ubicacion_dos_envios.sh` |
| C537 | Ficha: círculo, flecha, frase y hora; sin dirección, sin flecha | `e2e/vista.js` |
| C538 | "Ver su ronda" con camino, con un hueco y sin camino | `e2e/vista.js` |
| C539 | Los textos de cada fila de Mensajes, al ancho del teléfono | `test/vista/vista_ubicacion_test.dart` |
| C540 | El guarda que aceptó el aviso anterior ve el nuevo. Sin "Entendido" no se guarda ninguna lectura, el latido y el turno siguen, y su supervisor lee por qué no hay recorrido | `test/guard_track_notice_test.dart` |
| C541 | De qué ronda es: la del puesto que tenía a esa hora; en sitio de una sola ronda, la de quien recibió de último. Para "ahora" dice lo mismo que `private.patrol_people` | `supabase/tests/ubicacion_real.sql` |
| C542 | Relevo a mitad de ronda: dos tramos, cada uno con su persona, y la línea no los une | `supabase/tests/ubicacion_real.sql` |
| C543 | El relevo recibió sin señal a las 6:00 y se supo a las 8:00: lo del anterior después de las 6:00 no se ve desde que se supo, y en una hora ya no está. Si el toque del otro es anterior al suyo, lo suyo se queda. Durante esa hora, la flecha y las zonas tampoco usan las cortadas | `supabase/tests/ubicacion_real.sql` |
| C544 | La lectura llega antes que su recibo: "todavía no", nada guardado; llega el recibo: entra con su hora. Si nunca llega, a las 24 h se descarta | `supabase/tests/ubicacion_real.sql` |
| C545 | Entrega sin señal con lecturas pendientes y la app cerrada: salen al volver el internet, sin leer el GPS ni una vez | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackLaneServiceTest.kt` |
| C546 | Dos guardas en el mismo teléfono: lo de cada uno sale con su llave; con la llave vencida espera y no sale con la del otro | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackLaneServiceTest.kt` |
| C547 | Las que esperan no frenan a las nuevas, ni se mandan más de una vez cada 15 min | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C548 | Cubre un guarda, un supervisor o un administrador sin recibir el puesto: orden de no seguir, nada guardado y su mensaje. Si recibe el puesto, se sigue | `supabase/tests/ubicacion_real.sql` |
| C549 | "Sin señales" del sitio en 10 min: a los 7 min la frase todavía no lo da por callado; a los 11, sí. Con esa alerta apagada en el sitio, vale el mismo tiempo: la frase no es la alerta | `supabase/tests/ubicacion_real.sql` |
| C550 | Ronda de 11:50 PM a 12:10 AM: cuenta una vez en cada cuadro, en el día en que se abrió, con la zona horaria de la empresa | `supabase/tests/ubicacion_real.sql` |
| C551 | Mueven el pin del sitio: los cuadros viejos quedan donde estaban y los nuevos caen en la misma cuadrícula | `supabase/tests/ubicacion_real.sql` |
| C552 | A los 91 días, con un pánico o un caso de ese turno abierto: se queda; al cerrarlo, pasa al resumen y se borra | `supabase/tests/ubicacion_real.sql` |
| C553 | Termina a las 6:00 PM, no entrega y se va: nada de fuera entra ni manda seguir, y lo de dentro sí. Sale "Su turno terminó", nunca "Está dentro". El sistema libera el puesto a las 8:30: nada cambia. Con otro turno pegado, se sigue. Sin turno cargado, hasta que deja el puesto. Turno diario de 6 a 6 y hoy recibe a las 5:40 AM: a las 5:45 entra también lo que cruza la orilla y no sale "Su turno terminó". Ayer tuvo turno y hoy recibe sin turno cargado: igual, todo el día. Latido recién llegado con su lectura en camino: no sale el renglón 0. Ronda abierta al fin del horario y él fuera: latido. Se va a las 5:00 PM: se sigue hasta las 5:30; a las 5:50: hasta las 6:00 | `supabase/tests/ubicacion_real.sql` |
| C554 | Recibe y entrega sin internet, y todo llega después: entran sus lecturas aunque no haya ningún latido. Con el recibo abierto, "todavía no". Si un segundo teléfono manda del mismo recibo, se descarta. Con latidos de otro teléfono, manda ese | `supabase/tests/ubicacion_real.sql` |
| C555 | Relevo a mitad de ronda y solo uno con el caso abierto: a los 91 días se queda la ronda entera; al cerrar el caso cuenta una vez en cada cuadro. Las otras rondas del que no tiene caso sí pasan | `supabase/tests/ubicacion_real.sql` |

Además, en el Redmi y antes de encenderlo a una empresa: batería, pantalla apagada, app fuera de recientes, una hora sin señal y una salida caminando.

## Orden
1. Base, con el módulo apagado: no cambia nada para nadie.
2. Teléfono y vista de prueba, en el mismo PR. Demo encendido en staging.
3. Medición en el Redmi con Seguridad Guatemala. Encenderlo a otra empresa es un paso aparte.

## Decidido por Claude, para mostrar a Isaac
- **Los 90 días cubren todo el turno y la salida del sitio.** Isaac los aprobó para el recorrido de la ronda.
- **Lo de un pánico o un caso abierto no se borra hasta que cierre,** aunque pasen los 90 días.
- Seguir cada 20 s también al salir del sitio, hasta 30 min.
- Terminado su horario, si no ha entregado, solo se guarda lo que está dentro del sitio.
- No seguir con la batería en 20 % o menos.
- Guardar barras y compañía telefónica.
- A quien cubre sin recibir el puesto no se le guarda el recorrido.
- Sin "Entendido" no se guarda el recorrido, y el supervisor lo ve escrito.
- Las frases son más prudentes que las de la muestra: hay más casos en que piden confirmar con una llamada.
- El módulo viene apagado y lo enciende el súper admin. Si se cobra aparte lo decide Isaac.
- Los límites: 40 m para "malo", 20 lecturas de 3 días para opinar de una zona, 5 % y 20 %.
