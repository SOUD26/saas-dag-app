# Diseño: las pantallas muestran lo que cambió y sus textos se entienden

Personas de ejemplo: Julia (administradora), Ana (supervisora), Marta (monitoreo), Beto (guarda). Salen de las pruebas en
teléfonos del 1 de enero. Solo pantallas: sin migración, sin función de servidor, con APK nuevo.

## Causa raíz

Son cinco causas distintas, todas en la capa de pantalla.

**1. Dos páginas se cargan una vez y no se enteran de nada.** Expedientes (`lib/screens/sites/alert_history.dart`) solo vuelve a
pedir al deslizar, al cambiar fechas o al volver de un caso. La ficha del sitio (`lib/screens/sites/site_detail.dart`) solo vuelve
a pedir lo que la propia persona guardó (`Saves`). Lo que hace otro (Beto cambia de puesto en su teléfono) no llega. Las demás
listas ya siguen a `AlertLive`: estas dos no se apuntaron.

**2. La franja del pánico no mira en qué va.** `PanicOpenBanner` pone el rojo escrito a mano (`PanicTone.red`) aunque la tabla
ya dice el color de cada estado (`PanicCase.tone`). El diseño `la-pantalla-del-panico-en-un-solo-lugar.md` lo dejó así a
propósito ("Isaac la pidió roja"). Hoy en la prueba se anotó como falla.

**3. La tabla de textos del pánico no sabe si quien lee es quien va.** `PanicCase.line` solo recibe un nombre, así que Ana lee
"Ana va en camino" de sí misma; y su pantalla dice "AYUDA EN CAMINO" cuando la ayuda es ella. Regla base 24. Y al cerrarse, la
fila de quien pidió auxilio dice "Ya nadie va hacia usted" aunque nunca fue nadie.

**4. Un botón hereda el fondo blanco del tema.** `SetupStrip` pide letra blanca y no dice el fondo; `outlinedButtonTheme` pone
blanco. Ningún otro botón con borde tiene ese par.

**5. Cosas sueltas, cada una en su lugar:** Android escribe la frase larga de "callar" bajo cada botón que calla (la web ya usa
la corta para los demás); "Arreglar" de notificaciones abre la información de la app; la tarjeta "Falta activar en el teléfono"
solo se recalcula cuando sale un latido (cada 5 minutos); "A quien falta no le había salido" no se entiende.

## Función dueña de la regla

- `lib/alerts/alert_live.dart`
- `lib/panic/panic_screens.dart`
- `lib/panic/emergency_calls.dart`
- `lib/push/push.dart`
- `lib/screens/guard/guard_beat.dart`

## Cómo decide

- **Cuándo se vuelve a pedir** lo decide `AlertLive`, el mismo aviso que ya siguen las demás listas. Expedientes lo sigue con un
  `Ritmo` solo cuando cambia una alerta o la persona hace algo (no cada minuto: trae hasta 1500 casos). La ficha del sitio lo
  sigue también en la vuelta de cada minuto, porque un cambio de puesto no crea alerta, y vuelve a pedir solo sus datos y su
  estado, no visitas ni bitácora. Lo tapa y lo descarta al cerrarse la página. Cuando el PR 294 (la base avisa al panel) llegue a
  estas páginas, reemplaza esta vuelta.
- **Color de la franja:** el de `PanicCase.tone` del pánico que muestra. Rojo si nadie lo atiende o volvió a sonar; naranja si
  alguien va, lo atiende o llegó. **Espera el sí de Isaac** (cambia su pedido anterior). Si dice que no, este punto y C4 no se
  programan y el resto sigue.
- **Quién lee:** `PanicCase.line` y las filas de quien va reciben si quien mira es quien atiende (`attended_by` o, en la alerta,
  `attend_by`, igual a su usuario). La copia de Android (`PanicScreens.kt`) la sigue escribiendo
  `tool/pantallas_del_panico.dart`.
- **Cerrado sin nadie:** la pregunta "¿iba alguien?" la contesta `PanicHelpStatus`; la tabla gana la fila para quien pidió
  auxilio sin "Ya nadie va hacia usted". Monitoreo atiende a distancia: tampoco "iba".
- **Avisos del teléfono:** "Arreglar" y la tarjeta del guarda abren la pantalla de notificaciones de la app (canal nativo en
  `MainActivity.kt`, llamado desde `native_alarm.dart`). Al volver a la app, `GuardBeat` vuelve a mirar qué permisos faltan.

## Qué se borra

- `lib/panic/panic_open_banner.dart`: el rojo escrito a mano (con el sí de Isaac).
- `lib/push/push.dart`: la apertura de la información de la app para el permiso de notificaciones.
- `lib/screens/guard/guard_home.dart`: su propia llamada a `openAppSettings` en "Falta activar".

## Qué más cambia

- `lib/panic/panic_open_banner.dart`, `lib/screens/sites/alert_attend.dart`, `lib/panic/panic.dart`: pasan quién mira.
- `lib/screens/sites/alert_history.dart`, `lib/screens/sites/site_detail.dart`: siguen los avisos.
- `lib/screens/sites/case_rings.dart`: el texto del SMS.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmActivity.kt` y `PanicScreens.kt`: la frase corta de callar.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt`, `lib/push/native_alarm.dart`: abrir notificaciones.
- `tool/pantallas_del_panico.dart`, `docs/mapa-de-pantallas.md`.

**No cambia:** quién puede hacer algo, a quién le suena, cuánto suena ni quién responde. Nada de la base.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Julia tiene Expedientes abierto, Ana atiende un caso: sin tocar nada la fila cambia. Sin cambios no se vuelve a pedir | `test/avisos_y_botones_test.dart` |
| C2 | Julia tiene abierta la ficha del sitio y Beto cambia de puesto en su teléfono: en la vuelta siguiente (un minuto) se ve el puesto nuevo, sin volver a pedir visitas ni bitácora | `test/avisos_y_botones_test.dart` |
| C3 | Se cierra Expedientes o la ficha: deja de seguir los avisos | `test/avisos_y_botones_test.dart` |
| C4 | Franja: roja si nadie atiende; naranja si Ana va, Marta atiende o ya llegó; roja otra vez si volvió a sonar | `test/avisos_y_botones_test.dart` |
| C5 | Ana va: ella lee "Usted va en camino" en franja, lista, tarjeta y pantalla; Julia lee "Ana va en camino"; Beto lee "Ana va hacia usted desde las…" | `test/avisos_y_botones_test.dart` |
| C6 | Ana llega: ella lee "Usted ya llegó"; los demás "Ana ya llegó" | `test/avisos_y_botones_test.dart` |
| C7 | Marta atiende a distancia: ella lee "Usted lo atiende a distancia" | `test/avisos_y_botones_test.dart` |
| C8 | Se cierra sin que nadie fuera (o solo monitoreo): Beto no lee "Ya nadie va hacia usted"; si alguien iba, sí | `test/avisos_y_botones_test.dart` |
| C9 | Franja de permisos del guarda: "LLAMAR A MI SUPERVISOR" se lee (letra y fondo distintos) | `test/avisos_y_botones_test.dart` |
| C10 | Pantalla roja de Android: la frase larga de callar sale una sola vez; los otros botones que callan llevan la corta | `test/avisos_y_botones_test.dart` |
| C11 | "Arreglar" con notificaciones apagadas, y la tarjeta del guarda, abren las notificaciones de la app | `test/avisos_y_botones_test.dart` |
| C12 | Beto enciende los avisos y vuelve a la app: "Falta: los avisos" se quita sin esperar el latido | `test/avisos_y_botones_test.dart` |
| C13 | SMS con alguien sin confirmar: "A alguno no le salió el mensaje: llámelo para asegurarse" | `test/avisos_y_botones_test.dart` |

## Lo que queda fuera, y quién lo lleva

- **Cierre que falla sin avisar y lo escrito se pierde:** ya está diseñado en el PR 327
  (`una-decision-del-caso-se-guarda-una-vez.md`). No se repite aquí.
- **Expedientes dice "Sin atender" un pánico ya atendido,** aun recargando: nace en la base (`attend_panic` no anota la primera
  respuesta). Necesita migración. Aquí solo se arregla que la página no se actualizaba.
- **"Llegué" del pánico con el GPS apagado:** "Llegué" se rehace con el pánico de la persona (regla base 24).
- **"VOY EN CAMINO" y "ATENDIENDO":** no es falla. Dicen cosas distintas (monitoreo no va).
- **Ícono del aviso de Android:** falta un ícono de la marca.

## Reglas que toca

- **Regla base 24:** el texto depende de quién lo lee (C5 a C8).
- **Regla base 29:** no cambia ningún sonido.
- **Regla base 33:** sin cambios aquí; el "No se guardó" del caso va en el PR 327.

## Mensajes por rol

- **Quien atiende (supervisor o administrador):** "Usted va en camino", "Usted ya llegó", y en la pantalla grande
  "USTED VA EN CAMINO" y "USTED YA LLEGÓ".
- **Monitoreo cuando atiende:** "Usted lo atiende a distancia".
- **Los demás:** "Ana va en camino", "Ana ya llegó" (como hoy).
- **Guarda que pidió auxilio, pánico cerrado sin que nadie fuera:** "PÁNICO CERRADO A LAS 1:17 PM. Si todavía necesita ayuda,
  llame o presione el SOS otra vez."
- **Administración, supervisor, monitoreo (detalle del SMS):** "A alguno no le salió el mensaje: llámelo para asegurarse".
- **Android, bajo los botones que callan y no son "SOLO CALLAR":** "También calla solo este teléfono; no atiende el pánico."

**Decidido por Claude, para que Isaac lo vea:** "Usted lo atiende a distancia" para monitoreo; la ficha del sitio se actualiza
cada minuto; el texto nuevo del SMS.
