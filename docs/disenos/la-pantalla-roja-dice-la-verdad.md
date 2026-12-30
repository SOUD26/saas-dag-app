# Diseño: la pantalla roja se ve entera, dice cómo callar y dice cuándo se cerró

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Carlos (monitoreo), Josselyn (administradora), Pedro (compañero del sitio). Son las fallas 72, 73 y 76 del tablero, vistas en un teléfono real el 27 de diciembre.

## Causa raíz

**Un pánico se muestra en cuatro sitios (pantalla roja, aviso de Android, app abierta, web) y ninguno sabe lo que pasa en los otros.** Cada uno decide por su cuenta qué queda a la vista cuando algo cambia.

- **76, "USTED VA" una hora después de cerrado.** El cierre llega al teléfono y apaga la sirena, pero viaja por dentro como la misma señal que "alguien tocó callar" (`ACTION_STOP`), que no dice qué pasó. La pantalla se queda abierta a propósito para que se lea la respuesta, y nadie le avisa. De lo mismo sale: "Pánico atendido" sigue en la barra después del cierre, y en la app y la web "AYUDA EN CAMINO" desaparece sin decir por qué.
- **72, el aviso tapa el nombre y el sitio.** El aviso que flota se pone siempre, aunque la pantalla roja ya esté delante, y nadie lo baja. Al colgar una llamada se pone un segundo.
- **73, sin por dónde callar.** Desde Android 14 ese aviso se puede deslizar, y nadie se entera de que lo quitaron: la sirena sigue y no queda por dónde volver a la pantalla que tiene el botón. En la app y la web ese botón no existe con su nombre: callar es un efecto de "VER CASO Y MÁS OPCIONES".
- **72, acostado sale cortada: causa aparte.** Las dos pantallas rojas son una sola columna hecha para el teléfono parado. Acostado, los botones quedan abajo y nada dice que hay más.

Nace en el teléfono y en la app. La base decide bien a quién le suena y a quién se le avisa el cierre: no se toca.

**En cuántos lugares se decide hoy, y en cuántos queda:**

| Regla | Hoy | Queda |
|---|---|---|
| Qué queda a la vista, en el teléfono | 7: `stopReceiver`, `onBackPressed`, `rings`, `over`, `finish` de `PanicAnswerRun`, `PanicAlarm.attended`, `PanicAlarm.closed` | 1: `PanicAnswer.after` |
| Qué queda a la vista, en la app y la web | 3 en `panic.dart`: `_decide`, `_mineList`, `_attend` con `_whoAttends` | 1: `PanicAnswer.after` de Dart, la misma tabla |
| Quién pone el aviso de la sirena y cómo | 3: al sonar, al colgar, el de respaldo | 1: `PanicNotice.place` |

## Función dueña de la regla

- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswer.kt`
- `lib/panic/panic_answer.dart`
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicNotice.kt`

## Regla 1. Qué queda a la vista: `PanicAnswer.after(tenía, qué pasó)`

| Lo que tenía | Vuelve a sonar | Calló este teléfono | Lo atiende otro | Se cerró |
|---|---|---|---|---|
| Nada contestado | de cero | se quita | se quita | CERRADO |
| Avisando (`SENDING`) | sigue | sigue | sigue: dirá el servidor | CERRADO |
| Quedó (`DONE`), va o atiende | de cero | sigue | YA LO ATIENDE OTRO | CERRADO |
| Quedó (`DONE`), compañero | de cero | sigue | sigue: su "Voy" no depende de los demás | CERRADO |
| Ya lo atiende otro (`OTHER`) | de cero | sigue | sigue, con el nombre nuevo | CERRADO |
| Falló, sin respuesta, sin internet, rechazo o sin llave | de cero | se quita | se quita | CERRADO |
| CERRADO | de cero | sigue | sigue | sigue |
| Prueba de sonidos (`TEST`) | de cero | sigue | no llega | no llega |

- **Una respuesta del servidor** cambia lo que había, salvo CERRADO: ese es final hasta que el mismo pánico vuelva a sonar.
- **Dónde se lee: donde estaba.** Pantalla roja a la vista: ahí. Si no, una notificación sin sonido que reemplaza las que hubiera de ese pánico. En la app y la web: si estaba en grande, en grande con ENTENDIDO; si estaba reducido, en la pastilla de arriba con ENTENDIDO. Si no enseñaba nada de ese pánico, no aparece nada. Un pánico que suena va siempre por encima.
- **"Se quita" por otro que atiende** conserva el aviso de hoy, "Pánico atendido", que lo pone el mismo camino.
- **Se guarda en el teléfono** (respuesta, nombre y horas de cada pánico, 24 h; nunca la llave), también el cierre de uno que no había contestado. Si Android cierra la app, la pantalla se rehace con lo guardado.
- **En la app y la web** el hecho no llega como aviso: un pánico deja de venir en la lectura de la base. Entonces una sola función, `_whatHappened`, lee esa fila y lo traduce: `closed_at` con hora es "se cerró"; atendido por otro es "lo atiende otro"; atendido por esta misma persona desde otro teléfono o la web es "quedó", y sigue la pantalla de siempre de quien atiende; abierto sin nadie es "vuelve a sonar". Si no pudo leer, no se dice nada y pregunta otra vez. `_whoAttends` se borra: era esa misma pregunta. `_syncAlarm` (qué suena) y `_reshowDue` (la pantalla reducida vuelve a los 2 minutos) no deciden esto y siguen igual.

**Las horas.** La del cierre es `created_at` de la fila de `push_outbox`, escrita en la misma transacción que cierra; `send-push` la agrega al mensaje como `queued_at`. En la app y la web es `closed_at`. Sin ese dato se dice que se cerró, sin hora. La de "QUEDÓ REGISTRADO" es el reloj del teléfono al recibir la respuesta: es la que dice la verdad si el aviso de cierre nunca llega.

## Regla 2. El aviso de la sirena: `PanicNotice.place(qué disparó, pantalla roja delante, teléfono encendido)`

"Delante" es la pantalla roja nativa, o la grande de la app, **enseñando ese mismo pánico**. Si enseña otro, cuenta como "sin ella": Ana mira el pánico de Beto, entra el de Luis y el aviso flota. "Flota" enciende la pantalla y asoma; "barra" no asoma.

| Disparó | Pantalla roja delante | Sin ella, encendido | Sin ella, apagado |
|---|---|---|---|
| Suena o vuelve a sonar | barra | flota | flota |
| Colgó una llamada | barra | flota | flota |
| Apareció una pantalla roja | barra | no pasa | no pasa |
| Se fue la pantalla roja y la sirena sigue | no pasa | flota | se queda como está |
| Deslizó el aviso y la sirena sigue | barra | barra | barra |

- La última celda de "se fue" es la única que no enciende: ahí la persona acaba de apagar la pantalla con su botón.
- **"Flota" es siempre un aviso con número nuevo**, porque Android enciende la pantalla por un aviso nuevo y no por uno que se actualiza. El anterior se quita: queda uno solo. Así vuelve a encender aunque falte el permiso de mostrar sobre otras apps, que es lo que hoy hace el segundo aviso al colgar.
- **La sirena de respaldo** suena con su propio aviso: flota siempre, no se mueve a la barra porque se callaría, y si lo deslizan vuelve a sonar.
- La app avisa a Android cuando su pantalla grande aparece o se va; al salir de la app deja de contar.

## Regla 3. Callar

**El botón que solo calla tiene un nombre: "SOLO CALLAR ESTE TELÉFONO"** ("SOLO CALLAR ESTE EQUIPO" en la web). Está en la pantalla roja de todos y en la pantalla grande de la app y de la web. **El aviso de Android no trae botón de callar:** al tocarlo abre la pantalla roja, donde se lee la advertencia. La 73 se arregla porque el aviso ya no se pierde.

Otros tres botones también callan, porque sin eso no se pueden usar, y debajo llevan la misma frase: "LLAMAR" en la pantalla roja nativa, "VER CASO Y MÁS OPCIONES" y "LLAMÉ Y ES FALSA ALARMA". Siguen haciendo lo de hoy. La frase es una, `PanicAnswer.HUSHES`, y reemplaza a las dos de hoy.

## Regla 4. Acostado

Con menos de 480 puntos de alto y más ancho que alto: dos columnas. A la izquierda quién, dónde y qué pasa; a la derecha los botones, el principal primero y callar segundo. La nativa deja libres la cámara y las barras. Parado sigue en una columna: atender, callar, llamar, abrir la app. Si aun así no cabe (letra grande), la barra de desplazamiento se ve siempre.

## Qué se borra

- La decisión propia de `stopReceiver` y `onBackPressed` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmActivity.kt`, y los nombres "DETENER" y "CERRAR".
- `rings`, `over` y `forget` de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswerService.kt`: queda una puerta, `happened`.
- El aviso que `PanicAlarm.attended` pone sin preguntar y `buildNotification`, de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt`.
- `afterCallId` de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmService.kt`.
- `_whoAttends`, y lo que `_decide` y `_mineList` quitan por su cuenta, de `lib/panic/panic.dart`.
- Las frases "Este pánico ya se cerró. La sirena se calló aquí." y "Abrir la app no calla la sirena…", y las dos de callar.

## Qué más cambia

- `supabase/functions/send-push/mensaje.ts`, nuevo: arma el mensaje, sacado de `index.ts` sin cambiarlo, y agrega `queued_at`. Un APK anterior lo ignora.
- `.github/workflows/barrera.yml`: corre la prueba de ese archivo con Deno, que ya está ahí. `.github/workflows/auditoria-emulador.yml`: instala el mismo Deno, para que el guion arme el mensaje con ese archivo.
- `android/app/src/main/AndroidManifest.xml`: el receptor, no exportado, de "deslizó el aviso".
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt` y `lib/push/native_alarm.dart`: la pantalla grande de la app está a la vista o no.
- Canal nuevo de Android `panic_alarm_quiet`, el de "barra".
- `docs/alertas-y-panico.md` y `docs/mapa-de-pantallas.md`.
- Contrato de alertas, sección 6: "En la app, «Recibido» calla solo ese teléfono" pasa a decir "En el pánico, «SOLO CALLAR ESTE TELÉFONO» calla solo ese teléfono". Es el nombre que la pantalla roja ya usa.

**Sin migración.** No cambia a quién le suena, los tiempos, quién atiende, "Llegué" ni quién cierra.

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Todos | Suena, bajo el nombre y el sitio | "La sirena sigue hasta que quede registrado que usted va o toque SOLO CALLAR ESTE TELÉFONO. Abrir la app no la calla." (Carlos: "que usted lo atiende") |
| Todos | Bajo cada botón que calla | "Calla solo este teléfono; no atiende el pánico. A los demás les sigue sonando y, si nadie atiende, aquí vuelve a sonar." (en la web: "Calla solo este equipo…") |
| Ana, Josselyn | Quedó | "QUEDÓ REGISTRADO A LAS 12:05: USTED VA. A Beto se le avisa. Al llegar, abra la app y marque «Llegué»." |
| Carlos | Quedó | "QUEDÓ REGISTRADO A LAS 12:05: USTED LO ATIENDE A DISTANCIA. A Beto se le avisa. Abra la app para seguir el caso." |
| Pedro | Quedó | "QUEDÓ REGISTRADO A LAS 12:05: USTED VA. Su supervisor y la central ya lo saben. El aviso a ellos no se detiene." |
| Ana, que iba | Lo atiende otro | "Ahora lo atiende Carlos. Llame a la central o a la administración para saber si usted sigue yendo." |
| Carlos, que lo atendía | Lo atiende otro | Pantalla roja: "Ahora lo atiende Ana. Abra la app para ver el caso." App y web, donde ya está dentro: "Ahora lo atiende Ana. Puede ver el caso en la lista de alertas." |
| Quien tocó atender y otro ya lo tenía | Al contestar el servidor | "Ya lo atiende Carlos. La sirena se calló aquí." (como hoy) |
| Quien tocó atender en la app o la web, y ya no era suyo | Mientras se lee si lo atiende otro o si se cerró (el servidor contesta lo mismo en los dos casos) | "Este pánico ya lo atiende otra persona o ya se cerró. La sirena se calló aquí." Después, el texto que toque |
| Quien no había contestado | Lo atiende otro | Aviso "Pánico atendido": "Carlos lo está atendiendo (desde la web u otro teléfono). Por eso la sirena se calló aquí." (como hoy) |
| Ana, Josselyn, Pedro | Se cierra | "PÁNICO CERRADO A LAS 12:19. Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración." |
| Carlos | Se cierra | "PÁNICO CERRADO A LAS 12:19. Ya no tiene que atenderlo." |
| Ana, Josselyn, que ya marcaron «Llegué» | Se cierra, en la app o la web | "PÁNICO CERRADO A LAS 12:19." Nada más: ya están ahí |
| Todos | Se cierra y no vino la hora | "ESTE PÁNICO YA SE CERRÓ." y lo mismo de arriba |
| Todos | Contestado o cerrado, pantalla roja | Botón "QUITAR ESTA PANTALLA" |
| Todos | Se cierra, en grande en la app o la web | El mismo texto, "Beto · Casa" y ENTENDIDO |
| Todos | Se cierra, reducido en la app o la web | Pastilla "PÁNICO CERRADO A LAS 12:19 · Beto · Casa · ENTENDIDO" |
| Todos | Aviso de Android | "PÁNICO" (Pedro: "PÁNICO DE UN COMPAÑERO"), "Beto · Casa · toque para atender o callar" |

## Casos

`PanicScreenTest.kt`, `PanicNoticeTest.kt`, `panico_pantalla_roja_test.dart`, `mensaje_test.ts` y el guion del emulador son nuevos.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana va y mira la pantalla roja: se cierra y pasa a "PÁNICO CERRADO A LAS 12:19". Con el código de hoy falla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C2 | Lo mismo con el teléfono guardado: queda una sola notificación de ese pánico, la del cierre, sin sonido; al volver a la pantalla roja, lo dice y la notificación se quita | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C3 | Ana no había contestado y suena: se calla y lee el cierre | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C4 | Ana ya no tenía nada de ese pánico a la vista: el cierre no pone nada | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C5 | Android cerró la app. Con notificación de ese pánico, el cierre la reemplaza; con la pantalla roja abierta y sin notificación, al volver dice CERRADO y no "ATENDER" | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C6 | Se cierra mientras se avisa que Ana va: dice cerrado, y la respuesta que llega tarde no lo cambia | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C7 | La tabla de la regla 1 celda por celda, con los diez estados, igual en Kotlin y en Dart: la leen del mismo `test/fixtures/panico_respuesta_frases.txt` | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y `test/panico_pantalla_roja_test.dart` |
| C8 | Ana iba y lo atiende Carlos: lee que llame a la central o a la administración. A Pedro no le cambia nada | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C9 | Se cierra un pánico mientras la pantalla enseña otro: la del otro sigue | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C10 | El cierre viene sin hora: lo dice sin inventarla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y `test/panico_pantalla_roja_test.dart` |
| C11 | "QUEDÓ REGISTRADO" dice la hora en que contestó el servidor, y no cambia al volver a abrir la pantalla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C12 | La tabla de la regla 2 celda por celda | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` |
| C30 | Ana mira la pantalla roja de Beto y entra el pánico de Luis, sin permiso de mostrar sobre otras apps: el aviso de Luis flota. Con el permiso, la pantalla pasa a Luis y el aviso queda en la barra. Lo mismo con la pantalla grande de la app | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` |
| C31 | En la app, Ana lo atendió desde la web: su teléfono pasa a "AYUDA EN CAMINO", no a "lo atiende otro" | `test/panico_pantalla_roja_test.dart` |
| C32 | Carlos lo atendía desde la web y lo toma Ana: lee que puede ver el caso en la lista de alertas, y no "Abra la app" | `test/panico_pantalla_roja_test.dart` |
| C33 | Ana ya marcó «Llegué» y se cierra: lee que se cerró y la hora, y no "Ya no tiene que ir" | `test/panico_pantalla_roja_test.dart` |
| C34 | Toca atender y ya no era suyo: antes de saber por qué no afirma cuál de los dos fue; después dice quién lo atiende, o que se cerró | `test/panico_pantalla_roja_test.dart` |
| C13 | Vuelve a sonar con el teléfono apagado y sin permiso de mostrar sobre otras apps: aviso con número nuevo que enciende la pantalla, y uno solo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` |
| C14 | Cuelga una llamada con el teléfono apagado y sin ese permiso: lo mismo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` |
| C15 | Con la pantalla roja delante el aviso está en la barra; al irse a otra app con la sirena sonando, flota | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C16 | Lo mismo con la pantalla grande de la app | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` y `test/panico_pantalla_roja_test.dart` |
| C17 | Desliza el aviso con la sirena sonando: vuelve. Callada, no. Con la de respaldo, vuelve y suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` |
| C18 | Tocar el aviso abre la pantalla roja, también bloqueado, y no calla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` |
| C19 | Nativa acostada (800 × 360), con la cámara a un lado, en cada estado y para cada quién (también Pedro con ubicación): título, nombre, sitio y los dos primeros botones enteros sin deslizar | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C20 | Lo mismo en la app; en 360 × 800 y 1280 × 800, una columna | `test/panico_pantalla_roja_test.dart` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C21 | Letra grande (1,5), parado y acostado: ningún botón se pierde y la barra de desplazamiento se ve | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `test/panico_pantalla_roja_test.dart` |
| C22 | App o web, en grande (iba, atendía o no había contestado) y se cierra: "PÁNICO CERRADO" con la hora hasta ENTENDIDO | `test/panico_pantalla_roja_test.dart` y `auditoria/emulador/pantalla-roja-del-panico.js` |
| C23 | Lo tenía reducido: pastilla con ENTENDIDO, sin tapar el trabajo | `test/panico_pantalla_roja_test.dart` |
| C24 | Deja de venir porque lo atiende otro o porque volvió a sonar: no dice cerrado. Si no se pudo leer, tampoco, y pregunta otra vez | `test/panico_pantalla_roja_test.dart` |
| C25 | Lo cerró esta misma persona desde el caso: no se le dice lo que acaba de hacer | `test/panico_pantalla_roja_test.dart` |
| C26 | Llega otro pánico con el "cerrado" en pantalla: la alarma nueva va por encima | `test/panico_pantalla_roja_test.dart` |
| C27 | "SOLO CALLAR" calla y no atiende, en la nativa, en la app y en la web con su nombre y su frase ("teléfono" o "equipo"); en la app vuelve a los 2 minutos, como hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` y `test/panico_pantalla_roja_test.dart` |
| C28 | El mensaje lleva `queued_at` con la hora de la fila, y lo demás sale igual que antes | `supabase/functions/send-push/mensaje_test.ts` |
| C29 | La hora viaja de verdad: el guion cierra un caso, toma la fila que escribió la base, la arma con `mensaje.ts` y se la entrega al teléfono | `auditoria/emulador/pantalla-roja-del-panico.js` |

## Decidido por Claude

- "Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración": se le pregunta a Isaac con una tarjeta en el hilo del proyecto. Mientras no conteste, este PR no se fusiona. Si elige otra frase, cambia solo esa línea.
- El cierre llega sin sonido, como hoy: que suene cambiaría a quién le suena.
- "Ahora lo atiende Carlos. Llame a la central…" no le dice que deje de ir.
- El botón de callar con su nombre también en la app y en la web, donde ya se callaba.

## Aparte, no entra aquí

- La pantalla roja del teléfono no sabe si la persona ya marcó «Llegué», porque eso se marca en la app: si vuelve a mirarla al cierre, lee "Ya no tiene que ir".
- Quien va en camino y ya no tenía nada de ese pánico a la vista (guardó el teléfono) no recibe un aviso del cierre: sería un aviso nuevo y lo decide Isaac. Va al tablero.
- Con dos pánicos a la vez, callar o cerrar uno calla la sirena de los dos: tiene su propio diseño pendiente. Aquí solo deja de cerrarse la pantalla del otro.
- Una alarma que Google entrega tarde, después del cierre, todavía puede sonar: mismo diseño pendiente.
