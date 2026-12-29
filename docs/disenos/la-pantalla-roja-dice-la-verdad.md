# Diseño: la pantalla roja se ve entera, dice cómo callar y dice cuándo se cerró

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Carlos (monitoreo), Josselyn (administradora), Pedro (compañero del sitio). Son las fallas 72, 73 y 76 del tablero, vistas en un teléfono real el 27 de diciembre.

## Causa raíz

**Un pánico se muestra en cuatro sitios (pantalla roja, aviso de Android, app abierta, web) y ninguno sabe lo que pasa en los otros.** Cada uno decide por su cuenta qué enseñar, y nadie decide qué queda a la vista cuando algo cambia.

- **76, "USTED VA" una hora después de cerrado.** El aviso de cierre sí llega al teléfono y sí apaga la sirena. Pero `PanicAlarm.closed` y "alguien tocó callar" mandan la misma señal, `ACTION_STOP`, que no dice qué pasó. `PanicAlarmActivity` se queda abierta a propósito si la persona ya contestó (para que alcance a leer "QUEDÓ REGISTRADO"), y `PanicAnswerRun.over` borra solo las respuestas que fallaron. Así, el cierre no toca ni la pantalla ni la notificación de quien iba. De lo mismo sale: "Carlos lo está atendiendo" sigue en la barra después del cierre; y dentro de la app y en la web "AYUDA EN CAMINO" desaparece sin decir por qué, con Ana manejando hacia allá.
- **72, el aviso tapa el nombre y el sitio.** `PanicAlarmService` pone siempre el aviso que asoma flotando, aunque la pantalla roja ya esté delante, y no lo baja nunca. Al colgar una llamada pone un segundo. De lo mismo sale: con la app abierta en su propia pantalla roja, el aviso flota también encima de ella.
- **73, sin botón para callar.** Desde Android 14 un aviso "fijo" se puede deslizar. El de la sirena no trae botones y nadie se entera de que lo quitaron: la sirena sigue y no queda por dónde volver. Dentro de la app, callar se llama "VER CASO Y MÁS OPCIONES"; en la pantalla de Pedro, "DETENER"; en la de Ana, "SOLO CALLAR ESTE TELÉFONO". Tres nombres para lo mismo.
- **72, acostado sale cortada: causa aparte.** Las dos pantallas rojas son una sola columna hecha para el teléfono parado. Acostado quedan unos 360 puntos de alto: el título y el nombre los llenan y los botones quedan abajo, sin nada que diga que hay más. Además la nativa no deja libre el espacio de la cámara ni el de la barra de Android.

Nace en el teléfono y en la app. La base decide bien: a quién le suena y a quién se le avisa el cierre no se toca.

## Función dueña de la regla

- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswer.kt`
- `lib/panic/panic_answer.dart`
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicNotice.kt`

## Cómo decide

**1. Qué queda a la vista cuando pasa algo: `PanicAnswer.after(respuesta, qué pasó)`.** Una tabla, sin Android, para probarla entera. Todos los demás le preguntan.

| La persona había… | Vuelve a sonar | Callan este teléfono | Lo atiende otro | Se cerró |
|---|---|---|---|---|
| no contestado | empieza de cero | se quita | se quita, y queda el aviso "Pánico atendido" de hoy | CERRADO |
| contestado, avisando | sigue | sigue | sigue (el servidor dirá) | CERRADO |
| quedado registrada: va o atiende | empieza de cero | sigue | "Ya lo atiende Carlos" | CERRADO |
| quedado registrado como compañero | empieza de cero | sigue | sigue: su "Voy" no depende de los demás | CERRADO |
| fallado o sido rechazada | empieza de cero | se quita | se quita, y queda el aviso "Pánico atendido" | CERRADO |

- CERRADO es final: una respuesta que venía en camino y llega después no lo cambia. Solo lo quita que el mismo pánico vuelva a sonar.
- **Dónde se lee el cierre:** en la pantalla roja si está a la vista. Si no, en una notificación sin sonido que reemplaza a las que hubiera de ese pánico ("QUEDÓ REGISTRADO", "Pánico atendido", la sirena). Si el teléfono no enseñaba nada de ese pánico, no aparece nada.
- **La hora del cierre** es `created_at` de la fila de la cola (`push_outbox`), que se escribe en la misma transacción que cierra el caso. `send-push` la agrega al mensaje como `queued_at`; hoy no viaja. La hora de Google no sirve: un reintento la cambia. Sin ese dato se dice que se cerró, sin hora.
- **Si el aviso de cierre nunca llega** (más de una hora sin señal), la pantalla no miente: dice a qué hora quedó registrado.

**2. Dónde asoma el aviso de la sirena: `PanicNotice.place`.** Es la única que lo pone, y la llaman al sonar, al colgar una llamada, al aparecer o irse una pantalla roja y al deslizarlo.

- Con la pantalla roja, o la de la app, delante: en la barra, sin flotar.
- Sin ninguna delante y el teléfono encendido: flota, como hoy.
- Con el teléfono apagado de pantalla no se vuelve a poner: Android la encendería otra vez cada vez que Ana aprieta el botón de encender.
- Si lo deslizan con la sirena sonando, vuelve a ponerse.
- La app avisa a Android cuando su pantalla roja grande está puesta (`panicOnScreen`); al salir de la app deja de contar.
- La sirena de respaldo (Android no dejó arrancar la normal) suena con el propio aviso: ese no se mueve de canal, porque se callaría.

**3. Cómo se calla: un solo nombre, `PanicAnswer.HUSH`, "SOLO CALLAR ESTE TELÉFONO"** (en la web, "SOLO CALLAR ESTE EQUIPO"). Está en la pantalla roja de todos, en el aviso de Android y en la pantalla grande de la app y de la web. Hace lo que ya hacía callar: no atiende, a los demás les sigue sonando y a esa persona le vuelve a sonar. El volumen sigue sin callarla.

**4. Acostado:** si el alto disponible es menor de 480 puntos y es más ancho que alto, dos columnas: a la izquierda quién, dónde y qué pasa; a la derecha los botones, con el de atender arriba. Parado sigue igual, con el nombre y el sitio debajo del título y los botones en este orden: atender, llamar, callar, abrir la app. Vale para la nativa y para la de la app. La nativa deja libres la cámara y las barras.

En Kotlin y en Dart la regla 1 y las frases son dos copias obligadas, porque la pantalla roja funciona sin Flutter. Las compara `test/fixtures/panico_respuesta_frases.txt`, que ya existe: una distinta pone en rojo las dos pruebas.

## Qué se borra

- La decisión propia de `stopReceiver` y de `onBackPressed` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmActivity.kt`.
- `rings`, `over` y `forget` de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswerService.kt`, con sus dos condiciones sueltas. Queda una sola puerta, `happened`.
- El segundo aviso al colgar (`afterCallId`) de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmService.kt`.
- `buildNotification` de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt`: pasa a `PanicNotice.kt`.
- Los nombres "DETENER" y "CERRAR", y la frase "Este pánico ya se cerró. La sirena se calló aquí."

## Qué más cambia

- `supabase/functions/send-push/index.ts`: agrega `queued_at`. Un APK anterior lo ignora.
- `android/app/src/main/AndroidManifest.xml`: el receptor, no exportado, de "deslizó" y "callar" del aviso.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt` y `lib/push/native_alarm.dart`: `panicOnScreen` y `panicClosed` (la app leyó el cierre antes que el aviso).
- `lib/panic/panic.dart`: cuando un pánico que esta persona tenía en pantalla deja de venir, le pregunta a la base si se cerró y a qué hora. Si iba o atendía y lo tenía en grande, la pantalla pasa a "PÁNICO CERRADO" con ENTENDIDO. En los demás casos es una pastilla arriba con ENTENDIDO, que no tapa el trabajo. Un pánico nuevo siempre va por encima.
- Canal nuevo de Android `panic_alarm_quiet`: el aviso que no flota.
- `docs/alertas-y-panico.md` y `docs/mapa-de-pantallas.md`.

**Sin migración.** No cambia a quién le suena, los tiempos, quién atiende, "Llegué" ni quién cierra.

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Ana, Carlos, Josselyn | Suena, debajo del nombre y el sitio | "La sirena sigue hasta que quede registrado que usted va o toque SOLO CALLAR. Abrir la app no la calla." |
| Los mismos | Debajo de SOLO CALLAR | "Callar no atiende el pánico: sigue sonando a los demás y a usted le vuelve a sonar." |
| Ana | Quedó | "QUEDÓ REGISTRADO A LAS 12:05: USTED VA. A Beto se le avisa. Al llegar, abra la app y marque «Llegué»." |
| Todos los que lo tenían a la vista | Se cierra | "PÁNICO CERRADO A LAS 12:19. Ya no hace falta ir." Sin hora: "ESTE PÁNICO YA SE CERRÓ. Ya no hace falta ir." |
| Todos | Con la respuesta dada o cerrado | Botón "QUITAR ESTA PANTALLA" |
| Todos | Aviso de Android | "PÁNICO · Beto · Casa · la sirena sigue sonando", botones "ABRIR Y ATENDER" y "SOLO CALLAR ESTE TELÉFONO" |
| Ana, Carlos, Josselyn, en la app y la web | Se cierra | "PÁNICO CERRADO A LAS 12:19", "Beto · Casa", "Ya no hace falta ir.", ENTENDIDO |

Carlos lee "que usted lo atiende" donde Ana lee "que usted va".

## Casos

"Android" es `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt`, "App" es `test/panico_pantalla_roja_test.dart` y "Emulador" es `auditoria/emulador/pantalla-roja-del-panico.js`. Las tres son nuevas.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana quedó registrada y miran la pantalla roja: se cierra el caso y pasa a "PÁNICO CERRADO A LAS 12:19". Con el código de hoy falla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C2 | Lo mismo con la pantalla apagada: queda una sola notificación de ese pánico, la del cierre, sin sonido; al encender, la pantalla roja lo dice y la notificación se quita | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C3 | Ana no había contestado y la sirena suena: se calla y lee el cierre, no una pantalla que desaparece | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C4 | Ana ya no tenía nada de ese pánico a la vista: el cierre no pone nada | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C5 | Android cerró la app y solo queda la notificación "QUEDÓ REGISTRADO" o "Pánico atendido": el cierre la reemplaza | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C6 | Se cierra mientras se avisa que Ana va: dice cerrado, y la respuesta que llega tarde no lo cambia | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C7 | La tabla completa de `after`, fila por fila | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C8 | Ana iba y ahora lo atiende Carlos: lee "Ya lo atiende Carlos". Si es Pedro, su "Voy" sigue | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C9 | Se cierra un pánico mientras la pantalla enseña otro: la pantalla del otro sigue | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C10 | El mensaje de cierre viene sin hora: lo dice sin inventarla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `test/panico_pantalla_roja_test.dart` |
| C11 | Con la pantalla roja delante el aviso está en la barra y no flota; al irse a otra app con la sirena sonando, vuelve a flotar | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C12 | Aprieta el botón de encender con la sirena sonando: no se le vuelve a encender sola | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C13 | Con la app en su pantalla roja grande, el aviso tampoco flota encima; al salir de la app, sí | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `test/panico_pantalla_roja_test.dart` |
| C14 | Desliza el aviso con la sirena sonando: vuelve, con sus botones. Callada, no vuelve. Lo mismo con la sirena de respaldo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C15 | Toca "SOLO CALLAR ESTE TELÉFONO" en el aviso: calla, no atiende y no llama al servidor | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C16 | Cuelga una llamada con la sirena sonando: un solo aviso, no dos | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C17 | Pantalla roja acostada (800 × 360): título, nombre, sitio, atender y callar caben enteros sin deslizar, también con la cámara a un lado | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C18 | Lo mismo en la pantalla roja de la app; en 360 × 800 y 1280 × 800 sigue en una columna | `test/panico_pantalla_roja_test.dart` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C19 | Letra grande de Android (1,5): se desplaza y ningún botón se pierde | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C20 | En la app o la web, Ana iba y se cierra: la pantalla pasa a "PÁNICO CERRADO" con la hora y se queda hasta ENTENDIDO | `test/panico_pantalla_roja_test.dart` |
| C21 | Carlos lo tenía reducido o Josselyn no había contestado: pastilla con ENTENDIDO, sin tapar la pantalla | `test/panico_pantalla_roja_test.dart` |
| C22 | Deja de venir porque lo atiende otro o porque volvió a sonar: no dice cerrado. Si no se pudo preguntar, tampoco, y pregunta otra vez | `test/panico_pantalla_roja_test.dart` |
| C23 | Llega otro pánico con el "cerrado" en pantalla: la alarma nueva va por encima | `test/panico_pantalla_roja_test.dart` |
| C24 | "SOLO CALLAR" en la app calla y no atiende; a los 2 minutos vuelve la pantalla grande, como hoy | `test/panico_pantalla_roja_test.dart` |
| C25 | La hora del cierre viaja en el mensaje: `send-push` manda `queued_at` | `test/panico_pantalla_roja_test.dart` |
| C26 | Frases y tabla iguales en Kotlin y Dart | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `test/panico_pantalla_roja_test.dart` |

## Decidido por Claude

- El cierre le llega sin sonido a quien iba, como hoy: que suene cambiaría a quién le suena, y eso lo decide Isaac.
- La frase vale para todos: "Ya no hace falta ir". "Ya no tiene que ir" no le sirve a Carlos, que nunca va, ni a quien ya llegó.
- El botón de callar aparece también en la app y en la web. No es una forma nueva: "VER CASO Y MÁS OPCIONES" ya callaba.
- El aviso de Android no trae "VOY": un toque sin querer en la barra dejaría a Beto esperando a quien no va.

## Aparte, no entra aquí

- Con dos pánicos a la vez, callar o cerrar uno calla la sirena de los dos. Tiene su propio diseño pendiente. Aquí solo deja de cerrarse la pantalla del otro.
- Una alarma que Google entrega tarde, después del cierre, todavía puede sonar. Con `queued_at` se podrá comparar; es del mismo diseño pendiente.
- "LLAMAR" sigue callando para poder hablar.
