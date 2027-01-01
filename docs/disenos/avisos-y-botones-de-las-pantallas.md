# Diseño: las pantallas muestran lo que cambió y sus textos se entienden

Personas de ejemplo: Julia (administradora), Ana (supervisora), Marta (monitoreo), Beto (guarda). Salen de las pruebas en
teléfonos del 1 de enero. Solo pantallas: sin migración, sin función de servidor, con APK nuevo.

## Causa raíz

Son cuatro causas distintas, todas en la capa de pantalla.

**1. Dos páginas se cargan una vez y no se enteran de nada.** Expedientes (`lib/screens/sites/alert_history.dart`) solo vuelve a
pedir al deslizar, al cambiar fechas o al volver de un caso. La ficha del sitio (`lib/screens/sites/site_detail.dart`) solo vuelve
a pedir lo que la propia persona guardó. Las demás listas ya siguen a `AlertLive`: estas dos no se apuntaron.

**2. La tabla de textos del pánico no sabe si quien lee es la persona de la que habla.** `PanicCase.line` solo recibe un nombre:
Ana lee "Ana va en camino" de sí misma y su pantalla dice "AYUDA EN CAMINO" cuando la ayuda es ella. La tarjeta y las listas,
además, nombran como llegado a quien **atiende** (`attend_name`), que puede no ser quien llegó. Y al cerrarse, quien pidió
auxilio lee "Ya nadie va hacia usted" aunque nunca fue nadie. Regla base 24.

**3. Un botón hereda el fondo blanco del tema.** `SetupStrip` pide letra blanca y no dice el fondo; `outlinedButtonTheme` pone
blanco. Ningún otro botón con borde tiene ese par.

**4. "¿Qué le falta a este teléfono?" se contesta en dos lugares.** `PhoneSetup` lo decide y pinta su franja; aparte,
`GuardBeat.missing` alimenta la tarjeta "Falta activar en el teléfono" con lo que contestó el último latido (cada 3 minutos,
releído cada 45 s). Por eso la tarjeta sigue ahí después de arreglarlo. Su toque, y el "Arreglar" de notificaciones, abren la
información de la app y no la pantalla de notificaciones.

Dos textos sueltos: Android escribe la frase larga de "callar" bajo cada botón que calla (la web ya usa la corta para los
demás), y "A quien falta no le había salido" no se entiende.

## Función dueña de la regla

- `lib/alerts/alert_live.dart`
- `lib/screens/sites/site_parts.dart`
- `lib/panic/panic_screens.dart`
- `lib/panic/emergency_calls.dart`
- `lib/push/phone_setup.dart`

## Cómo decide

### Volver a pedir

Las dos páginas siguen a `AlertLive` como el panel (`admin_parts.dart`, `_heard` con `Ritmo`). Con otra página encima no piden:
anotan, y al volver piden una sola vez. Dejan de seguir al cerrarse.

| Por qué avisa | Expedientes | Ficha del sitio |
|---|---|---|
| Cambio en vivo | lo pide, como mucho una vez cada 60 s | tablero y bitácora |
| Vuelta del minuto (respaldo sin conexión en vivo) | solo cada 5 minutos | datos y tablero (un cambio de puesto no crea alerta) |
| Algo que hizo la persona | ya | tablero y bitácora, ya |
| Volvió a la app | ya | toda la ficha |

Expedientes trae hasta 1500 casos y cada mensaje de chat cuenta como cambio en vivo: de ahí el mínimo de 60 s (`gap` de
`Ritmo`). Al cambiar fechas se usa `renew`: la respuesta anterior no pinta. Qué partes de la ficha toca cada aviso queda en
`site_parts.dart`, junto a `kSiteSaves`. Cuando el PR 294 (la base avisa al panel) llegue a estas páginas, reemplaza estas
vueltas.

### Quién lee

Una sola respuesta: `PanicEye`. `panic_screens.dart` gana una función que, con el caso, mi usuario, quien atiende y quien llegó,
dice si la frase habla **de mí** (`goes` si voy, `remote` si atiendo a distancia) o de otra persona (`watches`, valor nuevo).
"De mí" se compara contra quien llegó cuando el caso es "llegó", y contra quien atiende en los demás. `PanicCase.line` recibe
ese `PanicEye`. Nadie más pregunta "¿soy yo?".

| Quién | Dónde lee | Fila o frase |
|---|---|---|
| Ana va | pantalla roja y notificación | `quedo` de `goes`: "USTED VA EN CAMINO" |
| Compañero que tocó VOY | pantalla roja | `quedo` de `peer`: "USTED VA EN CAMINO" |
| Ana llegó y es quien atiende | pantalla grande | `llego` de `goes` cambia de título: "USTED YA LLEGÓ" (esa fila solo la ve quien marcó la llegada: `_takeMine` quita el pánico a los demás) |
| Ana va | franja, lista, tarjeta | "Usted va en camino" |
| Ana lo atiende y no consta su rol | franja, lista, tarjeta | "Usted lo atiende" |
| Marta atiende | franja, lista, tarjeta | "Usted lo atiende a distancia" |
| Llegó Ana | franja y caso abierto | Ana: "Usted ya llegó"; los demás: "Ana ya llegó" |
| Llegó Ana | listas de alertas y hoja del sitio | "La ayuda ya llegó" |
| Beto, que pidió auxilio | su pantalla | como hoy: "AYUDA EN CAMINO", "Ana va hacia usted desde las…" |

**De dónde sale quién llegó:** la franja y la pantalla roja ya leen la fila completa de `panic_events` (`help_arrived_by`,
`help_arrived_name`). El caso abierto ya lee esa fila (`alert_chat.dart`, hoy pide `sender_id`): pide además esas dos columnas.
Las listas leen solo `alerts`, que no lo tiene: dicen "La ayuda ya llegó", sin nombre, en vez de nombrar a quien atiende.

### Cerrado sin nadie

`PanicHelpStatus` contesta "¿iba alguien al cerrarse?": sí solo si hay quien atiende y es supervisor o administración. Si no
(nadie, monitoreo, rol que no consta, o el pánico volvió a sonar y `panic_help_tick` quitó a quien iba), quien pidió auxilio lee
la misma fila que ya lee cuando la ayuda había llegado, sin "Ya nadie va hacia usted". Esa fila (`cerrado_llego` de `asked`)
pasa a llamarse `cerrado_sin_ida` y sirve para los dos casos: no se agrega otra.

### Qué le falta al teléfono

Solo `PhoneSetup`. Se borra la tarjeta del guarda y `GuardBeat.missing`: la franja ya dice cada permiso obligatorio, con
"ARREGLAR" que abre justo lo que falta (`_fix`), y se revisa al volver a la app. Lo único que la tarjeta decía y la franja no es
"Otros permisos" de Xiaomi después de "Continuar de todos modos": `PhoneSetup` pasa a mostrar la franja al guarda también por
eso. El latido sigue mandando los permisos al servidor: el supervisor ve lo mismo que hoy.

En `push.dart` cambia solo el caso de notificaciones: si se niega el permiso, abre las notificaciones de la app (canal nativo en
`MainActivity.kt`). En Android 7 no existe esa pantalla por app: abre la información de la app, como hoy. Los demás permisos no
cambian.

## Qué se borra

- `lib/screens/guard/guard_beat.dart`: solo el campo `missing` y los renglones que lo llenan. `_readService` y `_collect` se quedan:
  también aplican "de turno en otro teléfono", renuevan la llave y arman el latido.
- `lib/screens/guard/guard_home.dart`: la tarjeta "Falta activar en el teléfono" y su `openAppSettings`.
- `lib/screens/sites/alert_attend.dart`: nombrar como llegado a quien atiende.

## Qué más cambia

- `lib/panic/panic.dart`, `lib/panic/panic_open_banner.dart`: pasan quién mira y quién llegó.
- `lib/screens/sites/alert_attend.dart`, `alert_chat.dart`, `site_alerts_card.dart`: la frase según quién lee.
- `lib/screens/sites/alert_history.dart`, `site_detail.dart`: siguen los avisos.
- `lib/screens/sites/case_rings.dart`: el texto del SMS.
- `lib/push/push.dart`, `lib/push/native_alarm.dart`, `android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt`:
  abrir notificaciones; franja de Xiaomi.
- `tool/pantallas_del_panico.dart` (pasa a exportar también `alsoHushes`) y, en la misma carpeta de `MainActivity.kt`,
  `PanicScreens.kt` y `PanicAlarmActivity.kt`.
- Pruebas con los textos viejos: `test/pantallas_del_panico_test.dart`, `panico_pantalla_roja_test.dart`,
  `atender_avisa_antes_test.dart`, `fallas_pr_a_layout_test.dart`, `ritmo_test.dart`, `una_sola_pregunta_de_panicos_test.dart`,
  `panico_carril_propio_test.dart`, `panic_open_banner_test.dart`, y en Android `PanicScreenTest.kt` y `PanicScreensTest.kt`.
- `e2e/simulacro.js`: busca "USTED VA EN CAMINO" y "USTED YA LLEGÓ", también en sus comprobaciones de que ya no aparecen.
- `docs/disenos/la-pantalla-del-panico-en-un-solo-lugar.md` (la tabla), `docs/mapa-de-pantallas.md`.

**No cambia:** quién puede hacer algo, a quién le suena, cuánto suena ni quién responde. Nada de la base.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Julia tiene Expedientes abierto y Ana cierra un caso: sin tocar nada la fila cambia. Varios avisos seguidos: un pedido cada 60 s como mucho. Sin conexión en vivo: a los 5 minutos. Con un caso abierto encima no pide y al volver pide una vez | `test/avisos_y_botones_test.dart` |
| C2 | Julia tiene abierta la ficha del sitio y Beto cambia de puesto: en un minuto se ve, sin volver a pedir visitas ni bitácora. Con un cambio en vivo se piden tablero y bitácora; al volver a la app, todo | `test/avisos_y_botones_test.dart` |
| C3 | Se cierra Expedientes o la ficha: deja de seguir los avisos | `test/avisos_y_botones_test.dart` |
| C4 | Ana va: ella lee "Usted va en camino" y "USTED VA EN CAMINO"; Julia lee "Ana va en camino"; Beto, "Ana va hacia usted desde las…"; el compañero que tocó VOY, "USTED VA EN CAMINO" | `test/avisos_y_botones_test.dart` |
| C5 | Marta atiende y llega Ana: Ana lee "Usted ya llegó" en el caso; Marta "Ana ya llegó"; las listas "La ayuda ya llegó". Ana atiende y llega: "USTED YA LLEGÓ" | `test/avisos_y_botones_test.dart` |
| C6 | Marta atiende a distancia: ella lee "Usted lo atiende a distancia". Sin rol conocido, quien atiende lee "Usted lo atiende" | `test/avisos_y_botones_test.dart` |
| C7 | Se cierra sin que nadie fuera (nadie, solo monitoreo, o volvió a sonar): Beto no lee "Ya nadie va hacia usted"; si Ana iba, sí | `test/avisos_y_botones_test.dart` |
| C8 | Franja de permisos: "LLAMAR A MI SUPERVISOR" tiene contraste suficiente entre letra y fondo | `test/avisos_y_botones_test.dart` |
| C9 | Pantalla roja de Android: la frase larga de callar sale una sola vez; los demás botones que callan llevan la corta | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicScreenTest.kt` |
| C10 | "ARREGLAR" con notificaciones apagadas abre las notificaciones de la app; en Android 7, la información de la app | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NotificationSettingsTest.kt` y `test/avisos_y_botones_test.dart` |
| C11 | Beto arregla el permiso y vuelve: no queda franja ni tarjeta. Con "Otros permisos" de Xiaomi pendiente y "Continuar de todos modos", el guarda ve la franja | `test/avisos_y_botones_test.dart` |
| C12 | SMS con alguno que no salió: el texto nuevo. Solo sin confirmar: sigue "Puede que sí les haya llegado", no el nuevo | `test/avisos_y_botones_test.dart` |

## Lo que queda fuera, y quién lo lleva

- **La franja del pánico sigue roja en todos los estados,** como la pidió Isaac. Solo cambian sus palabras (C4, C5).
- **Cierre que falla sin avisar y lo escrito se pierde:** PR 327 (`una-decision-del-caso-se-guarda-una-vez.md`).
- **Expedientes dice "Sin atender" un pánico con "Voy en camino",** aun recargando: nace en la base (`attend_panic` no anota la
  primera respuesta). Lo lleva el hilo de la base de las fallas del 1 de enero. C1 no cubre ese estado.
- **"Llegué" del pánico con el GPS apagado:** "Llegué" se rehace con el pánico de la persona (regla base 24).
- **"VOY EN CAMINO" y "ATENDIENDO":** no es falla. Dicen cosas distintas (monitoreo no va).
- **Ícono del aviso de Android:** falta un ícono de la marca; lo lleva el coordinador, que se lo pide a Isaac.
- **Revisión 14 (volumen que quedó en 3):** no confirmada; no se cambia nada. **15 (no salió "PÁNICO CERRADO" en segundo plano):**
  no es falla, nadie iba y el aviso corto es solo para quien iba (regla base 24). **16 (sesiones perdidas al instalar):** no
  confirmada; no se cambia nada.

## Reglas que toca

- **Regla base 24:** el texto depende de quién lo lee (C4 a C7).
- **Regla base 29:** no cambia ningún sonido.
- **Regla base 33:** sin cambios aquí.

## Mensajes por rol

- **Quien atiende (supervisor o administrador):** "Usted va en camino", "Usted ya llegó"; en grande "USTED VA EN CAMINO" y
  "USTED YA LLEGÓ".
- **Monitoreo cuando atiende:** "Usted lo atiende a distancia".
- **Los demás:** "Ana va en camino", "Ana ya llegó"; en las listas "La ayuda ya llegó".
- **Compañero que tocó VOY:** "USTED VA EN CAMINO".
- **Guarda que pidió auxilio, cerrado sin que nadie fuera:** "PÁNICO CERRADO A LAS 1:17 PM. Si todavía necesita ayuda, llame o
  presione el SOS otra vez."
- **Guarda con "Otros permisos" pendiente:** "Falta «Otros permisos» de Xiaomi: la pantalla roja puede no abrirse." con ARREGLAR
  y LLAMAR A MI SUPERVISOR.
- **Administración, supervisor, monitoreo (SMS):** "A alguno no le salió el mensaje y el teléfono no dice a cuál: confirme por
  llamada que todos los que atienden ya lo saben".
- **Android, bajo los botones que callan y no son "SOLO CALLAR":** "También calla solo este teléfono; no atiende el pánico."

**Decidido por Claude, para que Isaac lo vea:** los títulos "USTED VA EN CAMINO" y "USTED YA LLEGÓ"; "Usted lo atiende a
distancia"; "La ayuda ya llegó" sin nombre en las listas; Expedientes se actualiza como mucho cada 60 s y sin conexión en vivo
cada 5 minutos, no cada minuto; la ficha del sitio cada minuto; la franja de Xiaomi en lugar de la tarjeta; el texto del SMS.
