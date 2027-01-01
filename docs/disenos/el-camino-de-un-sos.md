# Diseño: el camino de un SOS se ve en vivo y no se pierde

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora que va), Carlos (monitoreo), Pedro (compañero que dijo "Voy"). Regla base 24 y 33. Este diseño dice **quién manda puntos, hasta cuándo y dónde quedan**. Qué se hace con ellos lo dice `docs/disenos/el-panico-es-de-la-persona.md`, del mismo PR.

## Causa raíz

**Lo que pasa.** El punto del SOS de Beto no se mueve. El de un supervisor sí, cada 20 segundos, pero si pierde la señal el punto salta y ese tramo no existe (visto el 1 de enero entre las 3:30 y las 3:32 PM). De quien va en camino no hay ningún punto.

**Por qué.** Son tres cosas del mismo origen: el seguimiento se hizo para el SOS de un supervisor en ruta.
- **Teléfono:** `PanicTrackService.kt` arranca solo en ese SOS. Lo que no sale en una vuelta se tira.
- **Base:** `private.panic_position_set` rechaza un SOS con sitio, y guarda un solo punto, encima del anterior.
- **Carga:** ese punto se escribe en `public.panic_events`. Cada cambio ahí hace que toda página abierta vuelva a pedir tres listas. Con un SOS de guarda serían tres vueltas por minuto en todos los teléfonos y webs de la empresa.

**De lo mismo sale:**
- **El primer punto de un guarda no sirve de prueba.** Su pánico viaja solo con latitud, longitud y la hora del toque. Si el GPS no dio lectura nueva, es la última recordada, que puede ser vieja y entra como si fuera de ese segundo.
- **Su teléfono lo delata.** Si se lo robaron, el ladrón lee "Pánico recibido a las 3:42 PM. Lo atiende Ana", "Ayuda en camino. Ana va hacia usted" y "La ayuda llegó".

**En cuántos lugares se decide hoy:** dónde se guarda un punto, en 2 (`private.panic_position_set` y el latido, cada uno a su modo); queda en 1 para los SOS. Hasta cuándo se manda, en 2 (base y `PanicTrackRule`); lo decide la base, y el teléfono conserva solo su tope de batería.

**¿Sirve la pieza de ubicación real que ya existe (`TrackJob.kt`, `private.guard_track`)?** No como está: pide el módulo encendido, el aviso aceptado, un puesto recibido y el teléfono del turno, y solo es de guardas. Un SOS tiene que salir sin nada de eso. Se reutiliza su regla de dentro o fuera, `private.track_side`.

## Función dueña de la regla

- Guardar un punto, y contestar si se sigue mandando: `private.panic_point_store`
- De quién es un punto, según la llave que trae: `private.panic_point_who`
- Quién va hacia un pánico, desde cuándo y hasta cuándo: `private.panic_goes`
- A qué hora fue un punto: `private.note_hour`, la misma de todo lo que manda un teléfono
- Qué dice un aviso de la base en el teléfono de un guarda con su SOS abierto: `private.panic_hush`
- Qué dice la notificación fija de ese teléfono: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneRule.kt`
- Cada cuánto manda el teléfono, qué sigue y cuándo cierra un tramo: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackRule.kt`

## Cómo decide

### Quién manda, cada 20 segundos

| Quién | Desde | Hasta |
|---|---|---|
| Quien pidió auxilio, sea guarda, supervisor o administrador | que aprieta | que se cierra el pánico, o 12 horas |
| Quien va: tocó "VOY EN CAMINO", o es un compañero que dijo "Voy" | que lo toca | que alguien marca "Llegué", se cierra el pánico, o 12 horas |
| Monitoreo | nunca: atiende a distancia | |

**Quien va, va hasta que alguien llega.** Hoy eso se pierde: a los 10 minutos sin "Llegué", `private.panic_help_tick` borra quién atiende para que vuelva a sonar. Ana, a 20 minutos de camino, desaparecería del mapa a mitad del viaje. Ahora que va queda en su propia fila (`private.panic_track_people`) y que vuelva a sonar no la toca. Tampoco la toca que Carlos tome el caso después: ella sigue en la calle. Cuando una persona llega, todas las que iban dejan de mandar.

**Quien dijo "VOY" y al final no va** sigue en el mapa, con su ubicación, hasta que alguien llegue, se cierre o pasen 12 horas. No hay un botón para arrepentirse y este diseño no lo agrega; en el mapa se ve que no se acerca. Se le muestra a Isaac.

**Quien dijo "VOY" desde la web** no tiene servicio que mande. Sale en la lista de quienes van, "Sin ubicación: respondió desde la web", y nunca un punto inventado.

**Cambio con lo de hoy:** quien pidió auxilio sigue mandando después de "Llegué". La regla 24 dice "mientras el SOS siga abierto", y si le robaron el teléfono es justo cuando sirve.

**Un teléfono con dos seguimientos.** `PanicTrackStore` pasa de uno a una lista. Una sola lectura de GPS por vuelta sirve para todos. El SOS propio va primero: se manda antes, manda en la notificación y, si queda poca batería, es el único. Pedro, que iba hacia Beto y aprieta el suyo, pasa en ese momento a la notificación que no delata.

### Cada punto: cuál es y de qué hora

Vale igual para el primero, los que van en vivo y los de un tramo. No hay regla aparte para ninguno.

**Cuál es.** Cada lectura del GPS recibe en el teléfono un identificador, una sola vez, al leerse. Va igual en vivo y en el tramo. La base guarda un punto por pánico, persona e identificador: si ya está, no entra otra vez, **aunque la hora calculada difiera en segundos**, y se queda la hora con que entró primero. La misma lectura mandada en dos vueltas lleva el mismo identificador.

**De qué hora es.** Hoy `PanicTrackService.kt` manda la hora que marca el reloj del teléfono, y con el reloj 10 minutos atrasado todos sus puntos nacen viejos. Ahora el teléfono manda **cuántos segundos pasaron desde la lectura**, con el contador del aparato, que no cambia si alguien mueve el reloj. La hora la pone siempre `private.note_hour`, que ya sabe usar ese dato:

- **El primero y los que van en vivo:** los segundos se cuentan al momento de enviar. Un reintento los vuelve a contar.
- **Los de un tramo:** el tramo lleva la hora en que se cerró y el contador de ese momento, que es lo que el cuaderno ya manda de toda anotación. `private.note_hour` pone la hora del cierre, una vez, y cada punto es esa hora menos sus segundos hasta el cierre.
- **Si el teléfono se reinició,** el contador empezó de cero: ese tramo se cierra con la hora de su último renglón y lo juzga `private.note_hour` con lo que sabe del reloj. Si no la pudo comprobar, los puntos entran al camino y **no prueban nada**: no cuentan como buenos.

El punto lleva además la precisión y si es simulado. Un APK viejo no manda identificador ni segundos: el identificador se saca de la persona, el pánico y la hora que dijo, y el punto no prueba nada.

### Dónde quedan

`private.panic_track`: pánico, persona, identificador del punto, hora del punto, **hora en que lo recibió la base**, posición, precisión, si es simulada y si su hora se pudo comprobar. El mismo identificador no entra dos veces: lo impide la tabla.

`private.panic_track_people`: una fila por persona y pánico. Dice si pide o va, desde cuándo, **cuándo contestó en vivo por última vez** y si esa vez tenía el GPS encendido. De esa hora, que es de la base, sale "dejó de reportar": un reloj atrasado no lo enciende. Una vuelta con la misma lectura de antes, o sin lectura, no agrega punto pero sí cuenta como que contestó. Lo atrasado agrega puntos y **no** cuenta como que contestó.

Nadie lee esas tablas directo y no disparan avisos.

### La llave

El teléfono manda sin sesión, como hoy, con una llave que ya tiene: el guarda, la de su carril de pánico; quien va, la de contestar con la pantalla bloqueada; el SOS en ruta, la suya. `private.panic_point_who` reconoce las tres y dice quién es y de qué pánico. No se crea otra clase de llave. Quien respondió desde la app, sin haber recibido el aviso, la pide con su sesión.

### Sin señal: tramos cerrados

Lo vivo va directo y no hace fila. Lo que la base no confirmó se guarda en **tramos**:

1. **Android escribe** en un archivo abierto, uno por pánico y persona, en su propia carpeta. Flutter nunca lo toca.
2. **Android lo cierra** cuando junta 90 puntos (30 minutos), cuando vuelve la señal o cuando termina el seguimiento. Cerrar es cambiarle el nombre, de un solo golpe, a uno con su identificador. Desde ahí nadie le agrega nada, y lo siguiente va a un archivo nuevo.
3. **Flutter recoge solo tramos cerrados** y los pasa al cuaderno como una anotación, clase `sos_camino`, con ese mismo identificador. Borra el archivo después de que la anotación quedó escrita. Si se corta en medio, lo repite y es la misma: el cuaderno no duplica por identificador.
4. **El cuaderno la sube** con su cartero, sus reintentos y su tabla de errores. Android no manda lo atrasado: no hay segunda cola. Con la app de fondo del PR 335 es igual, porque tampoco toca el archivo abierto.

Si Android se muere a mitad de un renglón, ese renglón se descarta y los demás valen. Si el seguimiento terminó con un archivo abierto, se cierra en el siguiente arranque.

**Cabe:** medido en la base, 90 puntos pesan 10,824 bytes con su identificador; el tope del cuaderno es 32,768. Doce horas sin señal son 24 tramos; el tope por persona y día es 1,000 anotaciones.

- **Lo que llega tarde completa el camino y no cambia el presente,** salvo que su punto sea más nuevo que el último que se tenía.
- **Si el SOS mismo no ha entrado,** la anotación espera a que entre.
- **Con el caso ya cerrado** entra lo que tiene hora de antes del cierre, y el caso lo dice en un renglón. No suena nada.

### Qué se lee en el teléfono de un guarda con su SOS abierto

Todo lo que puede salir, con el SOS ya recibido:

| Qué | Hoy | Queda |
|---|---|---|
| Fija del carril (`PanicLaneService.kt`) | "Pánico" / "Pánico recibido a las 3:42 PM. Lo atiende Ana" | "Turno activo en Casa" / "Toque para abrir." Sin turno, "Turno activo" |
| Fija del seguimiento | no la tenía | no sale otra: usa la del carril |
| Fija del turno (`DutyNotice.kt`) | "Turno activo en Casa", con lo que le falte al teléfono | igual: dice lo mismo que sin SOS, también "Ubicación apagada. Toque para activarla." |
| Todo aviso de la base a ese guarda, sea del pánico o no: lo atienden, llegaron, le escribieron, lo mandan a otro puesto | "🚨 Ayuda en camino. Ana va hacia usted…", "✅ La ayuda llegó" | "Turno activo" / "Tiene un aviso nuevo. Toque para abrir." Suena igual que hoy |
| Nombre del canal en los ajustes | "Envío del pánico" | "Envío de avisos" |

Los avisos de la base salen hoy de siete funciones. No se corrige cada una: `private.push_enqueue`, por donde pasan todas, pregunta a `private.panic_hush`. **Cubre todos los avisos a ese guarda mientras su SOS siga abierto**, no solo los del pánico: así no hay que reconocer cuál es cuál por su texto ni por su clase, y uno nuevo queda cubierto sin tocar nada. Dentro de la app Beto sigue leyendo que Ana va en camino.

**Lo que se pierde, dicho de frente:** con el teléfono bloqueado, Beto ya no lee "Ayuda en camino"; tiene que abrir la app. Es el precio de que tampoco lo lea el ladrón.

Mientras el SOS **no** haya salido, el aviso con sonido se mantiene, porque Beto tiene que saberlo. Dice "No se pudo enviar. Toque para abrir." y adentro está el detalle. En el teléfono de un supervisor o administrador todo sigue como hoy.

### Batería

- Con 15 % o menos y sin cargar, una vuelta por minuto en vez de tres, y solo el SOS propio.
- Mientras haya un SOS en ese teléfono, `TrackLane.kt` y `TrackJob.kt` no leen el GPS: una sola lectura, la del SOS.
- Se mide en los dos teléfonos de prueba antes de publicar: una hora de SOS con la pantalla apagada. Si gasta más de 10 % por hora, vuelve a diseño.

### Carga en la base

Medido en una base local con 1.3 millones de puntos (200 SOS de 12 horas con 3 personas cada uno, 253 MB), con una tabla de la misma forma: buscar el punto de ahora de las tres personas de un SOS tarda 0.3 ms. El camino completo de 12 horas de una persona, 9.6 ms, y solo se pide al abrir. Falta medir las funciones ya escritas.

Con 3 SOS a la vez, 3 teléfonos mandando en cada uno y 9 pantallas mirando cada uno: 27 escrituras y 81 lecturas por minuto, ninguna escritura en `public.panic_events`. Topes, con esa misma cantidad de datos: 20 ms por punto guardado y 50 ms por vuelta de `public.panic_live`, con sus permisos. Si no llega, no se publica y vuelve a diseño. El PR trae los números.

### Cuánto se guarda

Lo mismo y en el mismo lugar que el recorrido del guarda: 90 días (`private.track_limits`), con `private.track_cleanup_tick`. Si ese pánico o su caso sigue abierto, no se borra. Lo escrito en el caso (quién llegó, a qué hora, a cuántos metros) se queda siempre.

## Qué se borra

- `private.panic_position_set`: la reemplaza `private.panic_point_store`.
- El movimiento de `pos_lat`, `pos_lng`, `pos_accuracy_m` y `pos_at` en `public.panic_events`. Las columnas quedan con el primer punto, el de cuando apretó.
- "Pánico recibido… Lo atiende…" en la notificación fija del guarda.
- El seguimiento único de `PanicTrackStore`: pasa a lista.

## Qué más cambia

- `private.panic_track` y `private.panic_track_people`: tablas nuevas, sin permisos para nadie.
- `public.panic_lane`, `private.panic_by_ticket`, `public.trigger_panic`, `public.trigger_panic_ticket`, `private.panic_create` y `public.panic_route`: reciben el identificador del punto, su precisión, sus segundos y si es simulada, y el primer punto entra al camino por la dueña. Con valores de fábrica, para que el APK viejo siga.
- `public.attend_panic` y `public.panic_coming`: anotan a quien va. Lo demás de ellas no cambia aquí.
- `private.push_enqueue`: pregunta a `private.panic_hush`.
- `private.track_cleanup_tick`: también borra lo vencido de las dos tablas.
- `public.panic_point`: la puerta nueva, sin sesión y con llave. `public.panic_track_key`: la llave de quien va, con sesión.
- `public.panic_position` y `public.panic_position_key`: siguen para los APK viejos y guardan por la misma dueña.
- `private.panic_track_keys`: se lee igual que hoy.
- `private.note_kinds` y `private.note_do`: la clase `sos_camino`, para guarda, supervisor y administrador.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackService.kt`, `PanicTrackRule.kt`, `PanicLaneRule.kt`, `PanicLaneService.kt`, `PanicLaneWork.kt`, `DutyNotice.kt`, `BeatReceiver.kt`, `TrackLane.kt`, `TrackJob.kt` y `MainActivity.kt`.
- `lib/panic/panic_track.dart`, `lib/panic/guard_panic.dart`, `lib/panic/panic_lane.dart`, `lib/panic/panic_voy.dart`, `lib/screens/guard/guard_home.dart` y `lib/notebook/`.
- `supabase/tests/una_regla_un_dueno.sql`, `docs/alertas-y-panico.md` (S2 y la tabla de quién sabe qué). En `contrato-unico-alertas-v2.md`, sección 6, "se deja de mandar cuando alguien marca Llegué" se corrige: manda la regla base 24. La ubicación de quien va en camino se anota en el registro de datos personales.

**APK viejo con base nueva:** el SOS sale y suena igual. Un supervisor con el APK viejo ve el punto de cuando se apretó y no lo ve moverse hasta actualizar; por eso se sube la versión mínima al publicar. **APK nuevo con base vieja:** el servicio lee "función no encontrada" y sigue con la puerta de hoy.

**Orden.** El código sale después del PR 333, que trae el cuaderno. Subir con la app cerrada lo da el PR 335; mientras no esté, el tramo sin señal sube al abrir la app. El camino en vivo no depende de ninguno de los dos.

## Mensajes

| Quién | Dónde | Texto |
|---|---|---|
| Beto | sus notificaciones, todo el SOS | las de la tabla de arriba |
| Ana, Pedro | notificación fija | "Va hacia Beto" / "Se ve su ubicación hasta que llegue." |
| Supervisor o administrador que pidió SOS | notificación fija | la de hoy |
| Quien ve el caso | quien va respondió desde la web | "Ana va en camino. Sin ubicación: respondió desde la web." |
| Quien ve el caso | al llegar lo atrasado | "Entró el recorrido que el teléfono de Beto guardó sin señal, de 3:30 PM a 3:32 PM." |

## Casos

En la base: `supabase/tests/camino_de_un_sos.sql`. En el teléfono: `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` y `test/camino_de_un_sos_test.dart`.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto, de turno y con sitio, aprieta: sus puntos entran uno tras otro y el primero es donde apretó | `supabase/tests/camino_de_un_sos.sql` |
| C2 | Lo mismo fuera de turno, y un SOS en ruta de supervisor | `supabase/tests/camino_de_un_sos.sql` |
| C3 | El primer punto trae precisión y segundos: queda con su hora verdadera, también con el reloj del teléfono 10 minutos atrasado o adelantado. Una lectura recordada de hace 8 minutos no queda como de ahora. Sin esos datos (APK viejo) entra y no prueba nada | `supabase/tests/camino_de_un_sos.sql` |
| C4 | Entran 50 puntos: `public.panic_events` no cambia ni una vez | `supabase/tests/camino_de_un_sos.sql` |
| C5 | Ana toca "VOY", desde la app o con la pantalla bloqueada: sus puntos entran. Llega o se cierra: la base contesta "pare" | `supabase/tests/camino_de_un_sos.sql` |
| C6 | Ana va a 20 minutos. A los 10 vuelve a sonar y Carlos lo toma: Ana sigue yendo y sus puntos siguen entrando | `supabase/tests/camino_de_un_sos.sql` |
| C7 | Pedro dice "Voy": sus puntos entran. Ana marca "Llegué": a Pedro le contesta "pare" | `supabase/tests/camino_de_un_sos.sql` |
| C8 | Ana marca "Llegué": Beto sigue mandando hasta el cierre | `supabase/tests/camino_de_un_sos.sql` |
| C9 | Ana dijo "VOY" desde la web: sale como que va, sin punto | `supabase/tests/camino_de_un_sos.sql` |
| C10 | Llave de otro pánico, de otra persona o inventada, o la de Ana para escribir puntos de Beto: no entra nada y no se dice por qué | `supabase/tests/camino_de_un_sos.sql` |
| C11 | Dos minutos sin señal: al volver entran los 6 puntos con su hora, en su lugar del camino, y el de ahora no retrocede | `supabase/tests/camino_de_un_sos.sql` |
| C12 | 12 horas sin señal: 24 tramos, entran los 2,160 puntos | `supabase/tests/camino_de_un_sos.sql` |
| C13 | El mismo tramo sube dos veces, o trae un punto que ya había entrado en vivo y cuya respuesta se perdió: un solo punto. Igual con el reloj 10 minutos atrasado, adelantado, o cambiado entre el envío en vivo y el cierre del tramo | `supabase/tests/camino_de_un_sos.sql` |
| C14 | El reloj del teléfono atrasado 10 minutos y contestando: cada punto queda con su hora verdadera, con menos de un minuto de diferencia, y sirve como punto bueno reciente. Adelantado 10 minutos: igual. No "dejó de reportar". Varias vueltas con la misma lectura: tampoco. Solo llega lo atrasado: sí | `supabase/tests/camino_de_un_sos.sql` |
| C15 | El caso se cerró y llega lo atrasado: entra lo de antes del cierre, lo de después no | `supabase/tests/camino_de_un_sos.sql` |
| C16 | El SOS no había entrado: lo atrasado espera y entra después de él | `supabase/tests/camino_de_un_sos.sql` |
| C17 | Android agrega puntos mientras Flutter recoge y borra: no se pierde ninguno. Flutter nunca ve el archivo abierto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` y `test/camino_de_un_sos_test.dart` |
| C18 | La app muere después de pasar el tramo al cuaderno y antes de borrar el archivo: una sola anotación | `test/camino_de_un_sos_test.dart` |
| C19 | Se reinicia el teléfono con un tramo abierto y un renglón a medias: los renglones enteros siguen y suben | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C20 | El tramo se cierra a los 90 puntos, al volver la señal y al terminar | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C21 | Cada renglón de la tabla de notificaciones, con el SOS abierto: el teléfono de Beto no dice pánico, SOS, ayuda ni el nombre de quien va. Con el SOS cerrado, o en el teléfono de un supervisor, como hoy | `supabase/tests/camino_de_un_sos.sql` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C22 | El SOS todavía no sale: el aviso suena como hoy, y no dice qué es | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C23 | GPS apagado o sin permiso: la vuelta entra sin posición y dice por qué | `supabase/tests/camino_de_un_sos.sql` |
| C24 | Beto aprieta dos veces: cada punto sirve para los dos pánicos abiertos | `supabase/tests/camino_de_un_sos.sql` |
| C25 | Ana va hacia Beto y aprieta su propio SOS: el suyo sale primero, los dos siguen y su notificación es la de su SOS. Pedro, igual, pasa a la que no delata | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C26 | Batería en 15 %: una vuelta por minuto y solo el SOS propio. Cargando: normal | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C27 | Con un SOS abierto, `TrackLane.kt` y `TrackJob.kt` no leen el GPS; al terminar, vuelven | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C28 | Pasan 12 horas: la base contesta "pare" | `supabase/tests/camino_de_un_sos.sql` |
| C29 | A los 90 días se borra. Con el pánico o el caso abierto, no | `supabase/tests/camino_de_un_sos.sql` |
| C30 | Una app vieja manda por la puerta vieja: queda en el mismo camino | `supabase/tests/camino_de_un_sos.sql` |
| C31 | Una persona de la empresa lee las tablas directo: no puede | `supabase/tests/camino_de_un_sos.sql` |
| C32 | Sale otra persona y entra otra en el mismo teléfono: el camino sigue siendo de Beto | `test/camino_de_un_sos_test.dart` |
| C34 | El teléfono se reinicia a mitad de un tramo y su hora no se puede comprobar: los puntos entran al camino y ninguno cuenta como bueno | `supabase/tests/camino_de_un_sos.sql` |
| C35 | La vuelta en vivo falla y se reintenta 15 segundos después: los segundos se cuentan de nuevo y la hora del punto no se corre | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C36 | Con el SOS abierto, un aviso que no es del pánico (lo mandan a otro puesto): en la pantalla bloqueada dice "Tiene un aviso nuevo". Dentro de la app, completo | `supabase/tests/camino_de_un_sos.sql` |
| C33 | Con 1.3 millones de puntos: guardar uno tarda menos de 20 ms y una vuelta de `public.panic_live`, menos de 50 | `auditoria/locales/camino-de-un-sos.js` |

## Decidido por Claude

- Quien pidió auxilio sigue mandando después de "Llegué". No cambia quién puede, a quién le suena ni quién responde.
- Los compañeros que dijeron "Voy" también se ven en el mapa. No cambia quién puede, a quién le suena ni quién responde.
- Quien va deja de mandar cuando alguien llega, no cuando otro toma el caso. No cambia quién puede, a quién le suena ni quién responde.
- Quien dijo "VOY" y no va sigue en el mapa hasta que alguien llegue o se cierre. No cambia quién puede, a quién le suena ni quién responde. Se le muestra a Isaac.
- En el teléfono bloqueado de Beto, con su SOS abierto, todo aviso dice "Tiene un aviso nuevo". No cambia quién puede, a quién le suena ni quién responde. Se le muestra a Isaac, porque Beto deja de leerlo sin abrir.
- El camino se guarda 90 días, como el recorrido del guarda. No cambia quién puede, a quién le suena ni quién responde.
- Con 15 % de batería, una vuelta por minuto. No cambia quién puede, a quién le suena ni quién responde.
