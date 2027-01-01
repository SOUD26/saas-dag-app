# Diseño: el camino de un SOS se ve en vivo y no se pierde

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora que va), Carlos (monitoreo), Pedro (compañero que dijo "Voy"). Regla base 24 y 33. Este diseño dice **quién manda puntos, hasta cuándo y dónde quedan**. Qué se hace con ellos lo dice `docs/disenos/el-panico-es-de-la-persona.md`, del mismo PR.

## Causa raíz

**Lo que pasa.** El punto del SOS de Beto no se mueve. El de un supervisor sí, cada 20 segundos, pero si pierde la señal el punto salta y ese tramo no existe (visto el 1 de enero entre las 3:30 y las 3:32 PM). De quien va en camino no hay ningún punto.

**Por qué.** Son tres cosas del mismo origen: el seguimiento se hizo para el SOS de un supervisor en ruta.
- **Teléfono:** `PanicTrackService.kt` arranca solo en ese SOS. Lo que no sale en una vuelta se tira.
- **Base:** `private.panic_position_set` rechaza un SOS con sitio, y guarda un solo punto, encima del anterior.
- **Carga:** ese punto se escribe en `public.panic_events`. Cada cambio ahí hace que toda página abierta vuelva a pedir tres listas. Con un SOS de guarda serían tres vueltas por minuto en todos los teléfonos y webs de la empresa.

**De lo mismo sale:** la notificación del seguimiento dice "SOS recibido: compartiendo su ubicación", visible con el teléfono bloqueado. En el teléfono de un guarda, si se lo robaron, el ladrón la lee.

**En cuántos lugares se decide hoy:** dónde se guarda un punto, en 2 (`private.panic_position_set` y el latido, cada uno a su modo); queda en 1 para los SOS. Hasta cuándo se manda, en 2 (base y `PanicTrackRule`); lo decide la base, y el teléfono conserva solo su tope de batería.

**¿Sirve la pieza de ubicación real que ya existe (`TrackJob.kt`, `private.guard_track`)?** No como está: pide el módulo encendido, el aviso aceptado, un puesto recibido y el teléfono del turno, y solo es de guardas. Un SOS tiene que salir sin nada de eso. Se reutiliza su regla de dentro o fuera, `private.track_side`.

## Función dueña de la regla

- Guardar un punto, y contestar si se sigue mandando: `private.panic_point_store`
- De quién es un punto, según la llave que trae: `private.panic_point_who`
- Cada cuánto manda el teléfono y qué hace con lo que no salió: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackService.kt`

## Cómo decide

**Quién manda, cada 20 segundos:**

| Quién | Desde | Hasta |
|---|---|---|
| Quien pidió auxilio, sea guarda, supervisor o administrador | que aprieta | que se cierra el pánico, o 12 horas |
| Quien tocó "VOY EN CAMINO" y los compañeros que dijeron "Voy" | que lo tocan | que llega, lo toma otro, se cierra, o 12 horas |
| Monitoreo | nunca: atiende a distancia | |

**Cambio con lo de hoy:** quien pidió auxilio sigue mandando después de "Llegué". La regla dice "mientras el SOS siga abierto", y si le robaron el teléfono es justo cuando sirve.

**Los puntos van a una tabla propia, `private.panic_track`:** pánico, persona, hora, posición, precisión, si es simulada, y si el teléfono tenía el GPS encendido. Un punto repetido (misma persona, misma hora) no entra dos veces. Nadie la lee directo y no dispara avisos. Una vuelta sin posición también cuenta: dice que el teléfono responde aunque no sepa dónde está.

**La llave.** El teléfono manda sin sesión, como hoy, con una llave que ya tiene: el guarda, la de su carril de pánico; quien va, la de contestar con la pantalla bloqueada; el SOS en ruta, la suya. `private.panic_point_who` reconoce las tres y dice quién es y de qué pánico. No se crea otra clase de llave. Quien atendió desde la app, sin haber recibido el aviso, la pide con su sesión.

**Sin señal.** Lo vivo va directo y no hace fila. Lo que la base no confirmó, el teléfono lo agrega a un archivo de ese SOS en la carpeta del cuaderno (`lib/notebook/`). El cuaderno lo sube como una anotación más, clase `sos_camino`, con su mismo cartero, sus reintentos y su tabla de errores. **Android no manda lo atrasado por su cuenta: no hay segunda cola.** Si el SOS mismo no ha entrado, la anotación espera a que entre.

- **Lo que llega tarde completa el camino y no cambia el presente:** el lugar de ahora es siempre el punto de hora más nueva.
- **Con el caso ya cerrado** entra igual si su hora es de antes del cierre, y el caso lo dice en un renglón. No suena nada.
- **La hora** la juzga `private.note_hour`, como en todo lo demás. Un punto sin precisión conocida se guarda, pero no prueba nada.

**La notificación fija.** En el teléfono de un guarda es la misma del turno, "Turno activo en Casa", sin una palabra del SOS; sin turno, "Turno activo". En el de un supervisor o administrador sigue como hoy. En el de quien va: "Va hacia Beto. Se ve su ubicación hasta que llegue". Mientras el SOS **no** haya salido, el aviso con sonido se mantiene, pero con el teléfono bloqueado no dice qué es.

**Carga.** Por teléfono que manda, 3 escrituras chicas por minuto. Ninguna toca `public.panic_events`. Se mide en la base local antes y después, y el PR trae los números.

## Qué se borra

- `private.panic_position_set`: la reemplaza `private.panic_point_store`.
- El movimiento de `pos_lat`, `pos_lng`, `pos_accuracy_m` y `pos_at` en `public.panic_events`. Las columnas quedan con el primer punto, el de cuando apretó.
- La notificación "SOS recibido: compartiendo su ubicación" en el teléfono del guarda.

## Qué más cambia

- `private.panic_track`: tabla nueva, sin permisos para nadie.
- `public.panic_point`: la puerta nueva, sin sesión y con llave. `public.panic_track_key`: la llave de quien va, con sesión.
- `public.panic_position` y `public.panic_position_key`: siguen para los APK viejos y guardan por la misma dueña.
- `private.panic_track_keys`: se lee igual que hoy.
- `private.panic_create` y `public.panic_route`: el primer punto también entra al camino.
- `private.note_kinds` y `private.note_do`: la clase `sos_camino`, para guarda, supervisor y administrador.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackRule.kt`, `PanicLaneService.kt`, `DutyNotice.kt`, `BeatReceiver.kt` y `MainActivity.kt`.
- `lib/panic/panic_track.dart`, `lib/panic/guard_panic.dart`, `lib/panic/panic_lane.dart`, `lib/panic/panic_voy.dart` y `lib/notebook/`.
- `supabase/tests/una_regla_un_dueno.sql`, `docs/alertas-y-panico.md`. La ubicación de quien va en camino se anota en el registro de datos personales.

**APK viejo con base nueva:** el SOS sale y suena igual. Un supervisor con el APK viejo ve el punto de cuando se apretó y no lo ve moverse hasta actualizar; por eso se sube la versión mínima al publicar. **APK nuevo con base vieja:** el servicio lee "función no encontrada" y sigue con la puerta de hoy.

**Orden.** El código sale después del PR 333, que trae el cuaderno. Subir con la app cerrada lo da el PR 335; mientras no esté, el tramo sin señal sube al abrir la app. El camino en vivo no depende de ninguno de los dos.

## Mensajes

| Quién | Dónde | Texto |
|---|---|---|
| Beto | notificación fija, todo el SOS | "Turno activo en Casa" (igual que sin SOS) |
| Ana, Pedro | notificación fija | "Va hacia Beto" / "Se ve su ubicación hasta que llegue." |
| Supervisor o administrador que pidió SOS | notificación fija | la de hoy |
| Quien ve el caso | al llegar lo atrasado | "Entró el recorrido que el teléfono de Beto guardó sin señal, de 3:30 PM a 3:32 PM." |

## Casos

En la base: `supabase/tests/camino_de_un_sos.sql`. En el teléfono: `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` y `test/camino_de_un_sos_test.dart`.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| K1 | Beto, de turno y con sitio, aprieta: sus puntos entran uno tras otro y el primero es donde apretó | `supabase/tests/camino_de_un_sos.sql` |
| K2 | Lo mismo fuera de turno, y un SOS en ruta de supervisor | `supabase/tests/camino_de_un_sos.sql` |
| K3 | Entran 50 puntos: `public.panic_events` no cambia ni una vez | `supabase/tests/camino_de_un_sos.sql` |
| K4 | Ana toca "VOY", desde la app o con la pantalla bloqueada: sus puntos entran. Llega, lo toma Carlos o se cierra: la base contesta "pare" | `supabase/tests/camino_de_un_sos.sql` |
| K5 | Pedro dice "Voy": sus puntos entran | `supabase/tests/camino_de_un_sos.sql` |
| K6 | Ana marca "Llegué": Beto sigue mandando hasta el cierre | `supabase/tests/camino_de_un_sos.sql` |
| K7 | Llave de otro pánico, de otra persona o inventada: no entra nada y no se dice por qué | `supabase/tests/camino_de_un_sos.sql` |
| K8 | La llave de Ana no puede escribir puntos de Beto | `supabase/tests/camino_de_un_sos.sql` |
| K9 | Dos minutos sin señal: al volver entran los 6 puntos con su hora, en su lugar del camino, y el de ahora no retrocede | `supabase/tests/camino_de_un_sos.sql` |
| K10 | El teléfono repite lo mismo dos veces: un solo punto | `supabase/tests/camino_de_un_sos.sql` |
| K11 | El caso se cerró y llega lo atrasado: entra lo de antes del cierre, lo de después no | `supabase/tests/camino_de_un_sos.sql` |
| K12 | El SOS no había entrado: lo atrasado espera y entra después de él | `supabase/tests/camino_de_un_sos.sql` |
| K13 | Lo que no se confirmó queda en el archivo; lo confirmado, no. Se reinicia el teléfono y sigue ahí | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| K14 | El archivo sube por el cuaderno, no por Android, y se borra solo cuando la base contestó que entró | `test/camino_de_un_sos_test.dart` |
| K15 | Ninguna notificación del teléfono de un guarda con el SOS recibido dice SOS, pánico ni ubicación | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| K16 | El SOS todavía no sale: el aviso suena como hoy, y bloqueado no dice qué es | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| K17 | GPS apagado o sin permiso: la vuelta entra sin posición y dice por qué | `supabase/tests/camino_de_un_sos.sql` |
| K18 | Beto aprieta dos veces: cada punto sirve para los dos pánicos abiertos | `supabase/tests/camino_de_un_sos.sql` |
| K19 | Pasan 12 horas: la base contesta "pare" | `supabase/tests/camino_de_un_sos.sql` |
| K20 | Una app vieja manda por la puerta vieja: queda en el mismo camino | `supabase/tests/camino_de_un_sos.sql` |
| K21 | Una persona de la empresa lee la tabla directo: no puede | `supabase/tests/camino_de_un_sos.sql` |
| K22 | Sale otra persona y entra otra en el mismo teléfono: el camino sigue siendo de Beto | `test/camino_de_un_sos_test.dart` |

## Decidido por Claude

- Quien pidió auxilio sigue mandando después de "Llegué". No cambia quién puede, a quién le suena ni quién responde.
- Los compañeros que dijeron "Voy" también se ven en el mapa. No cambia quién puede, a quién le suena ni quién responde.
