# Diseño: una sola pregunta de pánicos por pantalla

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Marco (monitoreo), Julia (administradora).

## Causa raíz
**Qué pasa.** Cada pantalla de Ana, Marco y Julia le hace a la base tres preguntas casi iguales sobre los mismos pánicos. Las repite cada 20 s aunque no haya ninguno, y otra vez con cada cambio de un pánico abierto.

**Por qué.** Nace en la app, en `lib/panic/panic.dart`. Tres lecturas de `panic_events` traen la misma fila completa y solo cambia el filtro:

| Lectura | Filtro | Para qué |
|---|---|---|
| `_list` | sin atender, últimas 12 h | la pantalla roja y la sirena |
| `_mineList` | atendido por mí, sin cerrar, últimas 12 h | "AYUDA EN CAMINO" |
| `_bannerList` | sin cerrar | la franja roja de arriba |

La tercera ya contiene a las otras dos: lo que suena y lo que uno atiende siempre está sin cerrar. (`_list` trae además los cerrados sin atender, y la app los tira.)

**Qué más sale de lo mismo.** Las tres contestan en momentos distintos. Por un instante la franja puede decir "sin atender" y la pantalla "en camino". Y cuando alguien atiende, cada pantalla hace una cuarta lectura (`_leftList`) para saber qué pasó con el que dejó de sonar, aunque la franja acaba de traer esa fila.

**En cuántos lugares se decide:** qué pánicos se traen, en cuatro. Termina en uno. El plazo de 12 h, en dos. Termina en uno.

**Qué se midió** (base real, solo lectura, 31 dic):
- 328 lecturas de pánicos en 11 minutos sin ningún SOS abierto, con dos webs y dos teléfonos (30 dic): unas 30 por minuto.
- `panic_events` tiene 314 filas y ninguna sin cerrar.
- Las 121 lecturas por minuto con un SOS abierto son del 26 dic, antes de `lib/util/ritmo.dart` (PR 282). Hay que medirlas otra vez antes de comparar.

**Qué no se afirma.** Un pánico no es lo que tumba la base: eso es la memoria (PR 321). Esto quita trabajo de sobra.

## Función dueña de la regla
- ¿Qué pánicos se traen y cada cuánto?: `lib/panic/panic.dart`
- De los que llegaron, ¿cuál es alarma, cuál estoy atendiendo y cuál va en la franja?: `lib/panic/panic_alarm_rows.dart`

## Cómo decide
**Una pregunta:** los pánicos sin cerrar que esta persona puede ver, con su sitio, del más nuevo al más viejo. Es la misma lectura **urgente** de hoy: cada 20 s, nunca se espacia, si una se cuelga sale otra a los 20 s y nunca van más de dos (`lib/util/ritmo.dart`, sin cambios).

**De esa respuesta salen las tres partes**, con una función sin pantalla en `lib/panic/panic_alarm_rows.dart`:
- **Por sonar:** sin atender y de las últimas 12 h. Sobre eso se aplica `panicAlarmRows`, que no cambia: el propio nunca, administración solo si el servidor lo subió, el SOS fuera de turno según el servidor.
- **Mío:** lo atiendo yo y es de las últimas 12 h.
- **Franja:** todos, sin tope de horas.

**La sirena va primero.** Al llegar la respuesta se decide qué suena antes de tocar lo demás. Un error al armar la franja o "ayuda en camino" no puede callarla ni atrasarla.

**Lo que hoy va aparte por seguridad, sigue aparte.** Quién dijo "Voy" (`_peersList`), los teléfonos del sitio (`_numsList`), si le toca (`_turnMine`) y a qué hora se cerró (`_leftList`) son lecturas propias. Si se cuelgan, la sirena no se entera. Las dos que se juntan dejan de existir: ya no hay nada suyo que se pueda colgar.

**Lo que la persona acaba de hacer manda sobre una respuesta vieja.** Hoy "VOY EN CAMINO" y "LLEGUÉ" cancelan la lectura de "ayuda en camino" que venía. Con una sola pregunta eso cancelaría también la que puede traer **otro** pánico, y lo atrasaría. Por eso:
- Nunca se cancela. Se anota que esa persona acaba de contestar **ese** pánico (`_taken`, que ya existe para "VOY" y ahora cubre también "LLEGUÉ").
- Una respuesta que salió antes no dice nada de ese pánico: ni lo hace sonar, ni lo quita de "ayuda en camino", ni borra la llegada. De los demás sí.
- La primera respuesta que salió después lo suelta, y desde ahí manda el servidor. Si el servidor lo reabrió, vuelve a sonar.

**Un pánico que dejó de sonar.** Si su fila viene en la respuesta, ahí mismo se sabe qué pasó: lo tiene otro, o lo atendí yo desde otro teléfono. Decide `PanicAnswer.after`, como hoy. `_leftList` pregunta solo por los que ya **no** vienen: se cerraron, o ya no le tocan a esa persona. Uno recién contestado espera la respuesta siguiente.

**Si la pregunta falla,** se queda todo como estaba y sigue sonando, como hoy.

**Un índice pequeño.** La pregunta que decide la sirena pasa a buscar "sin cerrar", y ese filtro no tiene índice. La migración del 5 de diciembre quiso crearlo con un nombre que ya existía, así que la base se lo saltó sin avisar. Con 314 filas no se nota. En un laboratorio con 20,000 pánicos viejos (Postgres 16, sin permisos por fila), leyó 2,500 páginas sin él y 2 con él. Solo guarda los abiertos, así que casi no pesa.

## Cuánto quita
Calculado con el código; se comprueba con la prueba C17 y en la real.

| Lecturas de `panic_events` por pantalla | Hoy | Con esto |
|---|---|---|
| Por minuto, sin nada abierto | 9 | 3 |
| Por un cambio en un pánico abierto | 3 | 1 |
| Cuando otro lo atiende | 4 | 1 |
| Cuando se cierra | 4 | 2 |

Varios cambios seguidos se juntan, así que los tres últimos renglones son por cambio suelto.

## Lo del SMS: se midió y no entra
La idea era sacar la cuenta de SMS de `panic_events`, para que cada paso no despierte a todas las pantallas. **La medida no la sostiene:**
- El 88 que se tomó por 88 cambios es un número de orden (`PanicLaneRule.tally`: suma intentos y respuestas), no una cuenta de escrituras.
- El teléfono avisa solo si cambian los números, con 10 s o más entre avisos y, en el carril del guarda, hasta unos 2 minutos después de enviado el SOS: a lo más unas 13 veces por SOS.
- En la base real, desde el 26 de noviembre: 9 de 314 pánicos tienen cuenta de SMS, y las estadísticas guardan 14 avisos. Ese 14 es un mínimo: la base olvida las consultas poco usadas.

Mover esa cuenta pide cambiar tabla, permisos, huella del caso, expediente y las funciones que el PR 325 ya va a tocar, todo dentro del pánico. No se justifica. Con este diseño, cada aviso de SMS cuesta la tercera parte. Si la medida de después muestra que pesa, va en su propio diseño, detrás del PR 325.

## Qué se borra
- `_mineList` y `_bannerList` de `lib/panic/panic.dart`, con `_acted`, que solo servía para apurarlas.
- El plazo de 12 h escrito en cada consulta de `lib/panic/panic.dart`: pasa a `lib/panic/panic_alarm_rows.dart`.

## Qué más cambia
- `public.panic_events`: índice nuevo `panic_events_unclosed_idx`, por fecha, solo de los que no tienen `closed_at`. Ni columnas, ni permisos, ni avisos en vivo.
- Las pruebas que imitan a la base reconocen la lectura por su filtro viejo. Cambia qué contesta esa base de mentira, no lo que cada prueba exige: `test/ritmo_test.dart`, `test/atender_avisa_antes_test.dart`, `test/pantallas_del_panico_test.dart`, `test/panico_monitoreo_y_cierre_test.dart`, `test/panico_pantalla_roja_test.dart`, `test/panico_sin_sitio_pantalla_test.dart`, `test/orden_de_listas_test.dart` y `test/la_sesion_no_se_pierde_test.dart`.
- `docs/estabilidad.md`, `docs/alertas-y-panico.md` y `docs/mapa-de-pantallas.md`: qué lee la pantalla de pánico.
- Necesita web y APK nuevos. Sin función de servidor ni cambio en Android nativo.

## Lo que sigue igual
- A quién le suena, en qué orden, a los cuántos minutos, la sirena y la pantalla roja del teléfono.
- El sondeo de respaldo de 20 s y los avisos en vivo.
- El envío del SOS, su cola y su SMS. "VOY EN CAMINO" y "LLEGUÉ".
- La pantalla de quien pidió auxilio (cada 8 s) y la del guarda.
- Los textos: ningún rol ve un mensaje nuevo ni distinto.

## Al publicar, con gente adentro
Crear el índice frena por un instante a quien escribe un pánico. Se intenta con espera corta (800 ms) y se repite; si no entra, no cambia nada y se publica otra vez. Un SOS nunca queda formado detrás. App vieja con índice nuevo, y al revés: las dos sirven.

**Orden:** se programa cuando el PR 321 esté en la real y medido, para saber cuánto quitó cada cambio. Y cuando no haya otro PR con código de alertas y pánico abierto: el PR 324 también toca `lib/panic/panic.dart`.

## Lo que queda fuera
- Quien cubre monitoreo tiene dos pantallas de pánico abiertas, una sobre la otra, y cada una pregunta: baja de 18 a 6 lecturas por minuto, no a 3.
- El plazo de 12 h se cuenta con el reloj del teléfono, como hoy. Con la hora adelantada más de 12 h, la pantalla roja **de la app** no sale; la franja y el aviso del teléfono sí. Es una falla de hoy, con otra causa: va aparte.
- Lo que el servidor escribe al nacer un SOS (guardado, avisado, subido) llega como varios avisos casi juntos.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto aprieta SOS: a Ana y a Marco les suena con la primera respuesta | `test/una_sola_pregunta_de_panicos_test.dart` |
| C2 | Julia, con un pánico que el servidor no ha subido: lo ve en la franja y no le suena. Cuando sube, suena | `test/una_sola_pregunta_de_panicos_test.dart` |
| C3 | La pregunta se cuelga y entra un pánico: la siguiente, a los 20 s, lo trae | `test/una_sola_pregunta_de_panicos_test.dart` |
| C4 | La pregunta falla con la sirena sonando: sigue sonando, y la franja y "ayuda en camino" se quedan | `test/una_sola_pregunta_de_panicos_test.dart` |
| C5 | Se cuelgan quién dijo "Voy", los teléfonos del sitio y qué pasó con el cerrado, todos a la vez: la sirena suena igual | `test/una_sola_pregunta_de_panicos_test.dart` |
| C6 | Una fila llega con un dato raro que rompe la franja: la sirena ya sonó | `test/una_sola_pregunta_de_panicos_test.dart` |
| C7 | Ana toca "VOY EN CAMINO" con una respuesta vieja en camino: no le vuelve a sonar ni se le quita "AYUDA EN CAMINO" | `test/una_sola_pregunta_de_panicos_test.dart` |
| C8 | En C7, esa respuesta vieja trae el pánico de otro guarda: ese sí suena, sin esperar a la siguiente | `test/una_sola_pregunta_de_panicos_test.dart` |
| C9 | Ana toca "LLEGUÉ" con una respuesta vieja en camino: la llegada no se borra | `test/una_sola_pregunta_de_panicos_test.dart` |
| C10 | Nadie marca la llegada y el servidor lo reabre: a Ana, que lo había atendido, le vuelve a sonar | `test/una_sola_pregunta_de_panicos_test.dart` |
| C11 | Marco lo atiende: a Ana se le quita con esa misma respuesta, sin otra pregunta | `test/una_sola_pregunta_de_panicos_test.dart` |
| C12 | Ana lo atendió desde su otro teléfono: aquí pasa a "AYUDA EN CAMINO" con esa misma respuesta | `test/una_sola_pregunta_de_panicos_test.dart` |
| C13 | Lo cierran mientras Ana lo ve: se pregunta una vez y dice a qué hora se cerró, como hoy | `test/una_sola_pregunta_de_panicos_test.dart` |
| C14 | A Ana le quitan el sitio con el pánico abierto: deja de venir y se quita, como hoy | `test/una_sola_pregunta_de_panicos_test.dart` |
| C15 | Un pánico de hace 13 h sin cerrar: está en la franja y no suena, como hoy | `test/una_sola_pregunta_de_panicos_test.dart` |
| C16 | Ana aprieta su propio SOS: lo ve en la franja y no le suena | `test/una_sola_pregunta_de_panicos_test.dart` |
| C17 | Las cuentas de "Cuánto quita", por rol: en un minuto quieto, con un cambio, cuando otro atiende y cuando se cierra. Con el código de hoy sale en rojo | `test/una_sola_pregunta_de_panicos_test.dart` |
| C18 | Dos pánicos a la vez, uno que Ana atiende y otro que suena: se ve y se oye el que suena, y el otro queda en su pastilla, como hoy | `test/una_sola_pregunta_de_panicos_test.dart` |
| C19 | La app se abre con un pánico que Ana ya atendía: vuelve "AYUDA EN CAMINO"; a Marco le vuelve reducido | `test/una_sola_pregunta_de_panicos_test.dart` |
| C20 | Las tres partes salen de una función: ninguna otra lectura de la lista de pánicos queda en `lib/panic/` | `test/una_sola_pregunta_de_panicos_test.dart` |
| C21 | Con 20,000 pánicos cerrados y 2 abiertos, y los permisos de Ana, Marco y Julia: cada uno recibe los suyos y la base usa `panic_events_unclosed_idx` | `supabase/tests/indice_de_panicos_abiertos.sql` |
| C22 | Se publica con un SOS entrando y un "VOY" a medias: ninguno se pierde ni espera más que el intento corto | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C23 | De punta a punta en la web: SOS, sirena, "Voy", llegada y cierre con administración, supervisión y monitoreo | `e2e/simulacro.js` |

## Cómo se ve que quedó hecho
Un SOS en los teléfonos reales, en Seguridad Guatemala, con los tres roles. Se cuentan las lecturas de `panic_events` por minuto con los mismos teléfonos y webs, antes y después: 5 minutos sin SOS y 5 con uno abierto.

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- La cuenta de SMS se queda donde está, por la medida de arriba.
- La sirena y la franja comparten pregunta. Lo aceptable es que la compartida es la urgente, la que nunca se espacia; la franja sale ganando.
- Un pánico recién contestado espera la respuesta siguiente para saber qué pasó, en vez de una pregunta aparte.
