# Diseño: la pantalla del pánico cambia de color, de título y de texto desde un solo lugar, y nadie promete una hora que no dijo

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Carlos (monitoreo), Josselyn (administradora), Pedro (compañero del sitio). Son las fallas 82 y 84 del tablero, vistas en teléfonos reales el 29 de diciembre.

## Causa raíz

**Cada pantalla del pánico decide por su cuenta qué dice y de qué color va.** Son tres: la roja del teléfono (Kotlin), la grande de la app y la web, y la de quien pidió auxilio. El estado sí tiene dueña (`PanicAnswer.after` y la fila de `panic_events`); lo que se ve, no.

- **84, el caso se cierra y todo sigue rojo.** La pantalla del teléfono pinta siempre `RED` y el título siempre es "PÁNICO": solo cambia un párrafo, y Ana no se da cuenta. La de Beto también es siempre roja, y después del cierre le deja la lista entera de bomberos y hospitales. La app sí cambia, a casi negro. El botón que dice "ya lo leí" tiene tres nombres: "QUITAR ESTA PANTALLA", "ENTENDIDO" y "Cerrar".
- **De lo mismo sale:** quien ya va en camino ve rojo en el teléfono bloqueado y naranja en la app; Beto ve rojo con un recuadro verde. Las frases están escritas dos veces, en Kotlin y en Dart, y un archivo de prueba las compara.
- **82, "llega a las 10:14" sin que Ana lo dijera: causa aparte.** Nace en la base. `public.attend_panic` necesita un plazo para volver a sonar y usa 10 minutos. Ese plazo interno se guarda y se dice como si fuera la hora de llegada: en el aviso a Beto, en su pantalla, en el caso y en la tarjeta de la alerta. Ninguna pantalla le pregunta la hora a nadie, así que en un pánico siempre es inventada. En las demás alertas la hora sí la promete una persona: no se tocan.

- **Beto sin señal: causa aparte, en su pantalla.** Si deja de poder preguntar, se queda con lo último que supo, sin decirlo: "AYUDA EN CAMINO" aunque ya nadie vaya.

**En cuántos lugares se decide hoy, y en cuántos queda.** Hoy son nueve los que escriben cómo se ve o se dice el estado de un pánico; queda uno escrito a mano, `lib/panic/panic_screens.dart`.

| Hoy | Qué decide | Queda |
|---|---|---|
| `PanicAlarmActivity.kt` | rojo fijo, "PÁNICO", el botón | pinta la fila de la tabla |
| `PanicAnswer.kt` | las frases | sin frases |
| `PanicAlarm.kt` | título fijo de la notificación | título y texto de la fila |
| `lib/panic/panic_answer.dart` | las frases, otra vez | sin frases |
| `lib/panic/panic.dart` | colores y títulos | pinta la fila |
| `lib/panic/emergency_calls.dart` | lo de Beto, y `forStaff` para la franja de arriba | dice en qué estado está; las palabras, de la tabla |
| `lib/panic/panic_lane.dart` | "Lo atiende…" | solo cómo va el envío |
| `lib/screens/sites/alert_attend.dart` | `attendSummary` y `_panicCard`: el renglón y la tarjeta de la alerta | la frase y el color, de la tabla |
| `public.attend_panic` | el aviso a Beto | la misma frase, amarrada por prueba |

**El aviso a Beto es la única copia que queda, y no puede evitarse:** lo escribe la base y sale aunque su app esté cerrada, también en un APK viejo. C24 toma la frase de la tabla, la busca en la última versión de `public.attend_panic` y falla si cambia una letra en uno solo de los dos lados.

## Función dueña de la regla

- `lib/panic/panic_screens.dart`
- `public.attend_panic`
- `private.panic_help_tick`

## Cómo decide

**`lib/panic/panic_screens.dart` (nuevo) es el único lugar escrito a mano.** Es una tabla de datos: estado × quién mira → color, título, texto y botón de quitar. Trae también los tres colores y las frases de callar. No depende de Flutter ni decide en qué estado se está: eso lo sigue diciendo `PanicAnswer.after`, y para quien pidió auxilio `PanicHelpStatus`, que lee la fila.

**Kotlin no puede leer Dart, y la pantalla roja sale con la app cerrada.** Por eso `tool/pantallas_del_panico.dart` escribe `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicScreens.kt` a partir de la tabla. Es una copia de máquina, no un segundo lugar donde decidir. Ese archivo dice arriba que no se edita. Una prueba lo vuelve a generar en cada PR y falla si no es idéntico. Se descartó leer un archivo al vuelo: en la web puede faltar sin internet, y una pantalla de pánico no puede depender de eso.

**Los colores**

| Color | Qué quiere decir | Fondo | Letra | Contraste |
|---|---|---|---|---|
| Rojo | Nadie lo atiende: hay que actuar | `C62828` | blanca | 5.6 |
| Naranja | Alguien va o lo atiende, y sigue abierto | `F57C00` | casi negra, `14161A` | 6.7 |
| Azul | Ya no le toca a quien mira: se cerró, o lo tomó otra persona | `0D47A1` | blanca | 8.6 |

El naranja lleva letra oscura para que se distinga del rojo a primera vista y también por su claridad, no solo por el tono. El título cambia siempre con el color: nadie depende de distinguir colores.

**La tabla.** Debajo del título van siempre el nombre y el sitio de quien pidió auxilio, menos en la pantalla de quien lo pidió.

| Estado | Color | Ana, Josselyn (van) | Carlos (a distancia) | Pedro (compañero) | Beto (lo pidió) |
|---|---|---|---|---|---|
| Suena, avisando, no se pudo avisar | rojo | PÁNICO | PÁNICO | PÁNICO DE UN COMPAÑERO | lo que diga su envío (`PanicProgress`, como hoy) |
| Volvió a sonar: quien iba no marcó llegada | rojo | PÁNICO | PÁNICO | PÁNICO DE UN COMPAÑERO | SU PÁNICO VUELVE A SONAR |
| Alguien iba o lo atendía, y Beto no recibe noticias hace 45 s | rojo | | | | SIN NOTICIAS DESDE LAS 12:07 |
| Alguien va | naranja | USTED VA EN CAMINO | | USTED VA EN CAMINO | AYUDA EN CAMINO |
| Lo atienden a distancia | naranja | | LO ATIENDE USTED | | YA LO ATIENDEN |
| La ayuda llegó | naranja | USTED YA LLEGÓ | | | LA AYUDA LLEGÓ |
| Lo tomó otra persona | azul | LO ATIENDE OTRA PERSONA | LO ATIENDE OTRA PERSONA | LO ATIENDE OTRA PERSONA | |
| Ya no es suyo y no se sabe por qué | azul | YA LO ATIENDEN O YA SE CERRÓ | igual | | |
| Cerrado | azul | PÁNICO CERRADO A LAS 12:19 | igual | igual | igual |
| Cerrado y no vino la hora | azul | ESTE PÁNICO YA SE CERRÓ | igual | igual | igual |
| Prueba de sonidos, ya contestada | azul | ERA UNA PRUEBA | igual | igual | |

**El botón que quita la pantalla**, por fila y por pantalla:

| Estado | Teléfono bloqueado | App y web | Beto |
|---|---|---|---|
| Suena, avisando, no se pudo avisar, volvió a sonar | ninguno: "SOLO CALLAR ESTE TELÉFONO" | ninguno: "SOLO CALLAR…" | "Cerrar", como hoy |
| Alguien va, lo atienden a distancia | ENTENDIDO | OCULTAR: deja la pastilla | "Cerrar" |
| Beto no recibe noticias hace 45 s | no existe | no existe | "Cerrar" |
| La ayuda llegó | no existe | OCULTAR: la quita | "Cerrar" |
| Lo tomó otra persona, ya no es suyo, cerrado | ENTENDIDO | ENTENDIDO | ENTENDIDO (solo cerrado) |
| Prueba de sonidos, ya contestada | ENTENDIDO | no existe | |

Ana ve dos botones distintos con la misma respuesta porque hacen cosas distintas: en el teléfono bloqueado ya no queda nada que hacer ahí, y en la app falta marcar «Llegué», así que no puede perderla.

**La frase corta.** Cada estado trae además una frase de una línea, la misma en la franja de arriba, en el renglón de las listas y en la tarjeta de la alerta. Están en "Mensajes".

- **Los títulos en rojo de un SOS en ruta o fuera de turno** ("SOS DEL SUPERVISOR", "PIDIÓ AYUDA") los sigue diciendo `PanicRouteView`: hablan de quién lo pide, no de cómo va.
- **ENTENDIDO** va blanco y primero. La pantalla no se quita sola.
- **La pastilla de arriba de la app** usa los mismos colores.
- **Beto, cerrado:** solo dos botones de llamar, su supervisor y la policía. Si el teléfono no tiene el número del supervisor (o quien pidió auxilio es supervisor o administrador), solo la policía. Mientras siga abierto, la lista completa se queda.
- **Beto sin poder leer la fila, pero el envío ya sabe quién lo atiende:** pasa a naranja, "YA LO ATIENDEN". No se afirma que alguien va, porque ese camino no trae el rol.
- **Beto sin noticias.** `Ritmo` ya dice hace cuánto no contesta la lectura. A los 45 segundos (lo mismo que espera la página de alarmas para avisar), si lo último que supo es que alguien va o lo atiende a distancia, pasa a rojo, dice la hora de esa última noticia y le pide llamar. El título es el mismo en los tres casos y no afirma que alguien fuera; quién iba o atendía lo dice el texto. Los 45 segundos salen de un solo lugar, el mismo que usa la página de alarmas. Es rojo porque le toca actuar. Si nadie lo atendía, ya está en rojo y se agrega la frase. Si ya llegó la ayuda o se cerró, no cambia. Al volver la señal, pasa a lo que de verdad hay.
- **Beto, cerrado después de que Ana llegó:** no lee "Ya nadie va hacia usted", porque Ana está con él.
- **Pedro, cerrado:** se quita "VER UBICACIÓN". Contradice "Ya no tiene que ir".

**El plazo de 10 minutos no cambia, y nadie lo lee como una promesa.** Sigue en `panic_events.help_eta`, solo para volver a sonar. En `alerts.attend_eta` ya no se escribe para un pánico: la única que la leía era la tarjeta que decía "llega a las". Ya es así hoy cuando lo atiende monitoreo. Los relojes y la escalera de las demás alertas no miran los pánicos.

Lo que se dice en su lugar es lo que sí pasó: desde qué hora va, `attended_at`.

## Qué se borra

- `text`, `HUSH`, `HUSHES`, `PEER_QUEUE`, `ringing` y `sendingNotice` de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswer.kt`.
- `text`, `closedAt`, `hush`, `hushes` y `ringing` de `lib/panic/panic_answer.dart`.
- Los colores, los títulos y "QUITAR ESTA PANTALLA" de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmActivity.kt`.
- Los colores y los títulos sueltos de `lib/panic/panic.dart`.
- El texto, el rojo fijo, el recuadro verde, "Cerrar" y la hora de llegada de `lib/panic/emergency_calls.dart`.
- "Lo atiende…" dentro del texto del envío, de `lib/panic/panic_lane.dart`: ese estado ya es otra fila de la tabla.
- `forStaff` y su lista de frases, de `lib/panic/emergency_calls.dart`.
- El dato `p_eta` de `public.attend_panic`: ninguna app lo manda, y dejaba a quien llama correr el plazo de volver a sonar.
- Las frases y los colores del pánico, la hora de llegada, `attendHm` y `attend_eta` en la lista de columnas, de `lib/screens/sites/alert_attend.dart`: solo los usaba el pánico.
- Los renglones `texto|` de `test/fixtures/panico_respuesta_frases.txt`: comparaban dos copias que ya no existen. Los de `respuesta|` y `queda|` siguen.

## Qué más cambia

- Una migración que borra `public.attend_panic` y la crea sin `p_eta` (el aviso, el renglón del caso, y no escribir la hora en la alerta), y reescribe `private.panic_help_tick` (dos frases). Las dos cosas van en una sola transacción: ningún "voy" encuentra la base sin la función. Mismos permisos y mismos plazos. Las apps instaladas llaman solo con el pánico y siguen sirviendo; `public.panic_answer` también la llama así y no se toca.
- Las pruebas que usaban `p_eta` para no esperar mueven `help_eta`: `supabase/tests/la_alarma_se_repite.sql`, `supabase/tests/panico_companeros.sql`, `supabase/tests/presencia_gps_y_panico_cerrado.sql`, `supabase/tests/ningun_aviso_colgado.sql` y `e2e/simulacro.js`, que en su base local lo mueve y en staging, de noche, espera los 10 minutos. Ese guion también busca las palabras viejas de la franja ("SIN ATENDER", "ATENDIDO (…)") y se ajusta.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswerService.kt` y `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt`: la notificación usa el título y el texto de la tabla. Hoy el título fijo es "Pánico".
- `lib/panic/panic_open_banner.dart` y `lib/screens/sites/site_alerts_card.dart`: toman la frase corta de la tabla.
- `lib/panic/panic_page.dart` y `lib/screens/sites/site_location.dart`: la barra de desplazamiento y el botón del mapa toman la letra del color en que están.
- Pruebas y guiones que nombran los textos viejos: `supabase/tests/atender_avisa_antes.sql`, `supabase/tests/panico_carril_propio.sql`, `supabase/tests/hecho_antes_y_despues.sql`, `test/atender_avisa_antes_test.dart`, `test/panico_pantalla_roja_test.dart`, `test/panico_carril_propio_test.dart`, `test/fallas_pr_a_layout_test.dart`, `test/panic_open_banner_test.dart`, `PanicAnswerTest.kt`, `PanicScreenTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js`.
- `docs/alertas-y-panico.md` y `docs/mapa-de-pantallas.md`.
- Contrato de alertas, sección 6: «"Voy en camino" (con hora) es lo que calla a todos» pasa a «"Voy en camino" es lo que calla a todos; si en 10 minutos nadie marca que llegó, vuelve a sonar».

**No cambia** a quién le suena, cuándo, quién atiende, "Llegué" ni quién cierra.

**Orden de publicación: ninguno obligatorio.** La app nueva con la base vieja no lee la hora. La base nueva con una app vieja: el aviso, el caso y la tarjeta salen bien, pero el APK viejo de Beto sigue diciendo "llega a las" en su pantalla hasta instalar el nuevo. Ese APK ya sabe no poner nada si la hora viene vacía. Un "voy" que ya había empezado al publicar termina con el texto viejo: es solo ese renglón.

## Mensajes

| Quién | Cuándo | Texto, debajo del título |
|---|---|---|
| Beto | Ana va | "Ana va hacia usted desde las 12:05. Mantenga la calma." |
| Beto | Aviso en su teléfono, Ana va | "🚨 Ayuda en camino": el mismo texto |
| Beto | Carlos lo atiende, pantalla y aviso "🚨 Ya lo atienden" | "Carlos atiende su pánico a distancia, desde monitoreo. Póngase a salvo y llame si puede." Es la del aviso de hoy; la pantalla decía otra |
| Beto | Lo atienden y no consta quién va | "Carlos está atendiendo su pánico. Póngase a salvo y llame si puede." (como hoy) |
| Beto | Alguien iba y no recibe noticias hace 45 s | "A las 12:07 Ana iba hacia usted. Desde entonces este teléfono no recibe noticias. Llame ahora para saber si siguen en camino."|
| Beto | Carlos lo atendía a distancia y no recibe noticias hace 45 s | "A las 12:07 Carlos atendía su pánico a distancia, desde monitoreo. Desde entonces este teléfono no recibe noticias. Llame ahora para saber si alguien va." |
| Beto | Lo atendían, no consta quién va, y no recibe noticias hace 45 s | "A las 12:07 Carlos estaba atendiendo su pánico. Desde entonces este teléfono no recibe noticias. Llame ahora para saber si alguien va." |
| Beto | Recibido, sin nadie, y no recibe noticias hace 45 s | Se agrega: "Este teléfono no recibe noticias desde las 12:07: puede que ya lo atiendan. Llame ahora." |
| Beto | Ana llegó | "Ana ya llegó." (como hoy) |
| Beto | Nadie marcó la llegada en 10 minutos | "Nadie ha marcado que llegó con usted. Se está avisando otra vez. Póngase a salvo y llame si puede." |
| Beto | Cerrado | "Ya nadie va hacia usted. Si todavía necesita ayuda, llame o presione el SOS otra vez." |
| Beto | Cerrado, y la ayuda había llegado | "Si todavía necesita ayuda, llame o presione el SOS otra vez." |
| Ana, Josselyn | Quedó, teléfono bloqueado | "QUEDÓ REGISTRADO A LAS 12:05: USTED VA. A Beto se le avisa. Al llegar, abra la app y marque «Llegué»." (como hoy) |
| Carlos | Quedó, teléfono bloqueado | "QUEDÓ REGISTRADO A LAS 12:05: USTED LO ATIENDE A DISTANCIA. A Beto se le avisa. Abra la app para seguir el caso." (como hoy) |
| Pedro | Quedó | "QUEDÓ REGISTRADO A LAS 12:05: USTED VA. Su supervisor y la central ya lo saben. El aviso a ellos no se detiene." (como hoy) |
| Ana, que iba | Lo tomó Carlos | "Ahora lo atiende Carlos. Llame a la central o a la administración para saber si usted sigue yendo." (como hoy) |
| Carlos, que lo atendía | Lo tomó Ana | "Ahora lo atiende Ana. Puede ver el caso en la lista de alertas." En el teléfono y en la app; antes eran dos frases |
| Quien tocó atender y otro ya lo tenía | Contesta el servidor | "Ya lo atiende Carlos. La sirena se calló aquí." (como hoy) |
| Quien tocó atender y ya no era suyo | Mientras se lee por qué | "La sirena se calló aquí." |
| Ana, Josselyn, Pedro | Cerrado | "Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración." |
| Carlos | Cerrado | "Ya no tiene que atenderlo." |
| Ana, Josselyn, que ya marcaron «Llegué» | Cerrado, en la app o la web | Nada debajo del título: ya están ahí (como hoy) |
| Quien probó los sonidos | Contestó | "La alarma de pánico funciona en este teléfono." |
| Todos | Suena, avisando, falló, sin respuesta, sin internet, rechazo, sin llave, y debajo de cada botón que calla | Las frases de hoy, sin cambiar una letra |
| Quien ve el caso | Ana va | "Ayuda en camino: Ana, desde las 12:05. Si nadie marca "Llegué al sitio" antes de las 12:15, el pánico vuelve a sonar." |
| Quien ve el caso | Volvió a sonar | "El pánico vuelve a sonar: Ana iba en camino desde las 12:05 y a las 12:15 nadie había marcado "Llegué al sitio"." |
| Franja ("PÁNICO · …"), renglón de las listas y tarjeta | Nadie lo atiende | "Sin atender" (en las listas, nada, como hoy) |
| Los mismos | Ana va | "Ana va en camino" |
| Los mismos | Carlos a distancia | "Carlos lo atiende a distancia" |
| Los mismos | No consta quién va | "Ana lo atiende" |
| Los mismos | Llegó | "Ana ya llegó" |
| Los mismos | Volvió a sonar | "Volvió a sonar: nadie marcó la llegada" |
| Solo la tarjeta, debajo | Ana va | "Debe marcar "Llegué al sitio"." |
| Solo la tarjeta, debajo | Carlos a distancia | "Nadie va en camino todavía. A los 10 minutos vuelve a sonar y ahí el supervisor puede tocar "VOY EN CAMINO"." (como hoy) |

En un SOS por la persona, el botón se llama "Llegué", como hoy.

## Casos

Son nuevos `test/pantallas_del_panico_test.dart`, `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` y `supabase/tests/panico_sin_hora_inventada.sql`. C1, C2, C3, C9, C14, C15, C16, C27, C28, C29 y C30 fallan con el código de hoy.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana va y mira la pantalla del teléfono: fondo naranja y "AYUDA EN CAMINO". Se cierra: fondo azul, "PÁNICO CERRADO A LAS 12:19" y ENTENDIDO, que la quita | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C2 | Beto mira su pantalla: roja al enviar, naranja sin recuadro verde cuando Ana va, azul al cerrarse con el título y la hora, y no se quita sola | `test/pantallas_del_panico_test.dart` |
| C3 | Beto, cerrado: solo supervisor y policía. Sin número del supervisor, solo policía. Abierto, la lista completa | `test/pantallas_del_panico_test.dart` |
| C4 | Toda la tabla, estado por quién: la pantalla del teléfono, la de la app y la de quien pidió auxilio se dibujan con el color, el título, el texto y el botón de su fila | `test/pantallas_del_panico_test.dart` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` |
| C5 | El archivo de Kotlin es exactamente el que sale de la tabla: cambiar una letra en uno solo falla | `test/pantallas_del_panico_test.dart` |
| C6 | Ningún otro archivo de `lib/` ni de `android/` escribe esos títulos ni esos tres colores para un pánico | `test/pantallas_del_panico_test.dart` |
| C7 | Contraste de cada letra con su fondo y su botón: 4.5 o más; el naranja y el rojo se distinguen también por su claridad | `test/pantallas_del_panico_test.dart` |
| C8 | Cada pantalla enseña el botón de su celda en la tabla de botones, y ningún estado que suena trae ENTENDIDO ni OCULTAR | `test/pantallas_del_panico_test.dart` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` |
| C9 | Ana toca "voy": el aviso a Beto dice "va hacia usted desde las…" y ni el aviso, ni el caso, ni la alerta traen hora de llegada. Lo mismo si contesta con el teléfono bloqueado | `supabase/tests/panico_sin_hora_inventada.sql` |
| C10 | Antes y después de "voy", y a los 10 minutos sin "Llegué": suena a los mismos, a la misma hora y con la alerta en el mismo estado que hoy, y el caso no dice que Ana prometió nada | `supabase/tests/panico_sin_hora_inventada.sql` |
| C11 | Carlos lo atiende a distancia: su aviso y su renglón no cambian, y nunca dicen que alguien va | `supabase/tests/panico_sin_hora_inventada.sql` |
| C12 | Un "Puesto sin guarda" donde alguien prometió hora sigue diciendo "llega a las…" | `supabase/tests/panico_sin_hora_inventada.sql` y `test/pantallas_del_panico_test.dart` |
| C13 | SOS por la persona: "Llegué" y no "Llegué al sitio"; los títulos "SOS DEL SUPERVISOR" y "PIDIÓ AYUDA" siguen en rojo | `supabase/tests/panico_sin_hora_inventada.sql` y `test/pantallas_del_panico_test.dart` |
| C14 | La fila trae `help_eta` y la alerta de un pánico viejo trae `attend_eta`: ninguna pantalla los enseña | `test/pantallas_del_panico_test.dart` |
| C15 | Volvió a sonar: Beto pasa de naranja a rojo y lee que nadie marcó la llegada. Si alguien más lo toma, vuelve a naranja | `test/pantallas_del_panico_test.dart` |
| C16 | Beto en naranja y se va el internet: a los 45 s pasa a rojo, "SIN NOTICIAS DESDE LAS 12:07", con lo último que se supo y que llame. Un corte más corto no cambia nada. Al volver la señal, pasa a lo que hay: sigue en camino, volvió a sonar o cerrado con su hora | `test/pantallas_del_panico_test.dart` |
| C30 | Lo mismo cuando lo atendía Carlos a distancia, y cuando no consta quién va: ni el título ni el texto dicen que alguien iba en camino | `test/pantallas_del_panico_test.dart` |
| C25 | Sin internet y nadie lo atendía: sigue rojo y agrega la frase. Con la ayuda ya llegada o cerrado, no cambia | `test/pantallas_del_panico_test.dart` |
| C26 | El envío supo del cierre y la lectura no: azul, sin hora | `test/pantallas_del_panico_test.dart` |
| C17 | Beto no pudo leer la fila y el envío ya sabe quién atiende: naranja, y no dice que alguien va | `test/pantallas_del_panico_test.dart` |
| C18 | Otra persona lo toma mientras Ana iba: azul, "LO ATIENDE OTRA PERSONA", y le dice que llame para saber si sigue yendo | `test/pantallas_del_panico_test.dart` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` |
| C19 | El pánico vuelve a sonar con la pantalla azul o naranja abierta: vuelve al rojo con sus botones | `test/pantallas_del_panico_test.dart` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` |
| C20 | Teléfono guardado: la notificación trae el título y el texto de la tabla, una sola y sin sonido, como hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` |
| C21 | Los títulos nuevos caben enteros a 360 × 800, acostado (800 × 360) y con letra grande (1.5), en las tres pantallas; en 1280 × 800, la web | `test/pantallas_del_panico_test.dart` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` |
| C22 | Pastilla de la app: roja si volvió a sonar, naranja si Ana va, azul si se cerró | `test/pantallas_del_panico_test.dart` |
| C24 | La frase y el título del aviso a Beto en la última versión de `public.attend_panic` son los de la tabla, letra por letra, en sus dos avisos: "Ayuda en camino" y "Ya lo atienden" | `test/pantallas_del_panico_test.dart` |
| C27 | La franja, el renglón de las listas y la tarjeta dicen la misma frase corta en cada estado | `test/pantallas_del_panico_test.dart` |
| C28 | Se cierra después de "LA AYUDA LLEGÓ": Beto no lee "Ya nadie va hacia usted" | `test/pantallas_del_panico_test.dart` |
| C29 | `public.attend_panic` existe una sola vez, sin hora, con los permisos de antes | `supabase/tests/panico_sin_hora_inventada.sql` |
| C23 | Pedro, cerrado: no queda "VER UBICACIÓN" | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreensTest.kt` |

## Decidido por Isaac

- El mensaje a Beto sin hora de llegada, con los 10 minutos solo por dentro: su mensaje del 29 de diciembre.
- La pantalla de Beto al cerrarse (azul, título con hora, dos botones, ENTENDIDO, no se quita sola) y los mismos colores en las dos: 👍 del 29 de diciembre.
- "Ya no tiene que ir. Si tiene dudas, llame…": tarjeta del 29 de diciembre.

## Decidido por Claude

Ninguno cambia quién puede, a quién le suena ni quién responde.

- El tono de cada color y la letra oscura sobre el naranja.
- A Beto se le dice cuando su pantalla lleva 45 segundos sin noticias, en rojo y pidiéndole que llame.
- La franja, las listas y la tarjeta dicen el estado con las mismas palabras. Hoy son tres redacciones.
- Azul también cuando lo toma otra persona.
- El recuadro verde de Beto se quita: "alguien va" es naranja en todas partes.
- Beto lee por qué su pantalla vuelve al rojo. Hoy pasaría de "AYUDA EN CAMINO" a "PÁNICO RECIBIDO" sin explicación.
- Las dos frases de Carlos cuando lo toma otra persona quedan en una.
- Pedro ya no ve "VER UBICACIÓN" después del cierre.

## Aparte, no entra aquí

- **Hora de llegada calculada con el GPS de Ana:** Isaac la quiere. Necesita que el teléfono del supervisor reporte su ubicación (regla base 34). Cuando exista, entra como un dato más de la fila "Alguien va".
- **El color de la franja fija de arriba** ("PÁNICO · …") sigue rojo en todos los estados, con el rojo de la tabla; sus palabras sí salen de ella. Isaac la pidió roja, y la franja dice que la empresa tiene un pánico abierto, no cómo va para quien mira.
- **Quién va cuando Ana toca ATENDER:** el botón ya dice "ATENDER: VOY EN CAMINO". No cambia.
- **Ana sin señal** no se entera del cierre hasta que vuelve. Lo que lee sigue siendo cierto: ella dijo que iba y quedó registrado.
- La tarjeta y los avisos de las demás alertas tienen sus propias palabras y colores.
- Los renglones del expediente del caso los escribe la base y nadie más los repite.
