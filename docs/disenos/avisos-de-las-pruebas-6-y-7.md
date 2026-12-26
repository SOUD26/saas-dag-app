# Diseño: un sonido por color y avisos que dicen lo que pasa (pruebas 6 y 7)

Isaac pidió un solo PR con lo hallado en el Redmi (versión 1525) el 26 de diciembre, y después sumó el sonido. No cambia a quién le suena, a los cuántos minutos ni quién responde.

## Causa raíz
Todo sale de lo mismo: el sistema sabe qué pasa y el aviso no lo dice, porque el texto o el sonido se eligió sin preguntarle a ese dato.

| Qué se vio | Por qué | Capa |
|---|---|---|
| Una roja suena como un mensaje cualquiera | El servidor ya manda el color (`sev`, en `private.alert_ring`), pero `GuardNotice.kt` no lo lee: un solo canal y un solo tono corto para todo | Teléfono |
| "Su SOS NO ha salido" llegó mudo con el teléfono en silencio | Su canal usa el tono de notificación, y en silencio Android tampoco deja vibrar a una notificación | Teléfono |
| Ubicación apagada o sin permiso, y la notificación fija decía "Último reporte" | El texto solo mira la llave y la hora del último reporte; `PhoneWatch` avisa del cambio pero nadie vuelve a pintar | Teléfono |
| "9:46 a.m.. Toque para abrir" y "No es falta.. Un caso cerrado" | Se pega un punto a un texto que ya termina en punto | Teléfono y pantalla |
| "A quién se avisó" sale abierta y empuja el botón al final | Se abre sola si alguien no recibió, y va antes de los botones | Pantalla |
| "Confírmala como falta o justifícala" | El archivo está exento en la prueba del trato de usted, y la prueba no ve esa forma | Pantalla |
| "Nadie la atendió a tiempo" en una roja recién nacida | `private.alert_climb` sabe que no había quien oyera y lo dice en el historial, pero la nota del expediente y el aviso llevan otro texto fijo | Base |
| "Puesto sin guarda · 6:39 AM" en un puesto que se vació a las 10:06 | La amarilla se convirtió en esta roja (`private.alert_fact`) y nadie guarda cuándo; se muestra la hora en que nació la amarilla | Base |
| La roja late y no suena, sin explicación | `private.alert_hold` la calla porque a esa hora el puesto no pide guarda (así lo decidió Isaac), y la pantalla no lo recibe | Base |
| "Ni teléfono con la app ni la página abierta" con la página abierta | Falta decir que la página sin sonido activado tampoco cuenta | Base |

## Función dueña de la regla
- Qué sonido y qué vibración lleva cada aviso, y cuánto dura: `AlertSoundRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`
- Qué dice la notificación fija del turno y a dónde lleva: `DutyNoticeRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/DutyNotice.kt`
- Por qué subió una alerta: `private.alert_climb`
- Desde cuándo pasa lo que dice la alerta: `private.alert_fact`
- Si a esta hora el puesto ya no pide guarda y por eso no suena: `private.alert_off_hours`
- Que nadie puede oír la alerta: `private.alert_nobody`

## Cómo decide
**Sonido.** `AlertSoundRule.of(kind, sev)`:

| Aviso | Suena | Con el teléfono en silencio | Dura |
|---|---|---|---|
| Roja (`sev = red`) | Timbre de llamada, volumen de alarma | Suena igual | 60 s |
| Naranja (`sev = orange`) | Tono fuerte con vibración, volumen de notificación | No suena | 10 s |
| Lo demás | El aviso corto de hoy, mismo canal | No suena | el tono del teléfono |
| Ronda no hecha (`patrol_alarm`) | El despertador de hoy, sin cambio | Suena igual | como hoy |
| Pánico | La sirena de hoy, sin cambio | Suena igual | como hoy |
| "Su SOS NO ha salido" y sus dos hermanos (sin confirmar, rechazado) | Tono de la naranja con vibración | Solo vibra, fuerte y repetido: quien pide auxilio puede estar escondido | 10 s |

- La roja y la naranja son un sonido que dura eso y suena una sola vez. No hay relojes: abrirla, tocarla o bajar la barra lo corta (lo hace Android), y pasado el tiempo la notificación se queda, callada.
- Al abrir la app se corta lo que esté sonando; los avisos que ya no suenan se quedan.
- Un aviso corto que llega mientras suena una roja o una naranja se muestra sin sonido, para no cortarla. Entre roja y naranja manda la última, como hoy.
- La duración vive solo en `AlertSoundRule`. El nombre del canal la lleva dentro: al cambiarla nace otro canal y se borran los viejos, porque Android no deja cambiar el sonido de uno ya creado. Los dos sonidos los genera `herramientas/sonidos_de_alerta.py`, que lee la duración de ahí; una prueba falla si no coinciden.
- **Permisos: ninguno nuevo.** El volumen de alarma suena aunque el teléfono esté en silencio, como ya hacen la ronda y la sirena. Dos cosas la callan y se dicen en la ventana de prueba: el volumen de «Alarma» en cero y «No molestar» en silencio total.
- **Oírlos sin crear alertas:** el botón que hoy prueba el pánico (administrador y supervisor) abre una lista: Aviso corto, Naranja, Roja y Pánico. Suenan en ese teléfono, dicen "PRUEBA" y no tocan la base.

**Notificación fija**, en este orden:
1. Llave rechazada: el texto de hoy, abre la app.
2. Sin permiso: "Falta el permiso de ubicación. Toque para darlo." Abre los permisos de la app.
3. Ubicación apagada: "Ubicación apagada. Toque para activarla." Abre los ajustes de ubicación.
4. Último reporte con su hora, o "está al pendiente", como hoy.

Lee los mismos dos datos que abren "Guarda sin ubicación" (`PhoneReady.hasLocation` y `PhoneReady.gpsOn`). Se repinta cuando `PhoneWatch` avisa del cambio, y vuelve sola. Sin sonido.

**Alertas en la base.**
- `alert_climb`: si nadie de los pasos anteriores podía oír, la nota y el aviso dicen "nadie tenía dónde recibirla"; si podían, "nadie la atendió a tiempo". El dato es el que ya calcula (`v_heard`).
- `alert_fact`: cuando el hecho empeora o el puesto queda vacío (la misma condición con la que ya vuelve a sonar), anota la hora en `alerts.fact_at`. Vacía = la de siempre, `created_at`. Las pantallas y "Sin atender hace X min" usan esa hora; el orden de las listas y las ventanas de 12 y 48 horas siguen con `created_at`.
- `alert_off_hours`: es la condición que hoy está escrita dentro de `alert_hold`, movida tal cual; `alert_hold` la pregunta y la tarjeta también.

## Qué se borra
- El canal "SOS sin confirmar" (`CHANNEL_LOUD`) de `PanicTrackService.kt`
- La elección de texto dentro de `DutyService.kt`
- La exención de `lib/screens/sites/case_panel.dart` en `test/trato_de_usted_guardiana_test.dart`

## Qué más cambia
- `public.alerts`: columna nueva `fact_at`.
- `private.alert_hold`: pregunta a `private.alert_off_hours` en vez de tener la condición escrita. Mismo resultado.
- `private.alert_ring`: "Sin atender hace X min" cuenta desde `fact_at`.
- `private.alert_kind_card`: agrega `since` (la hora del hecho).
- `private.alert_card_who`: agrega `off_hours` (no suena por el horario) y deja de repetir "nadie la atendió a tiempo" cuando no hay nota guardada.
- `GuardNotice.kt`, `MainActivity.kt` y `PanicTrackService.kt`: preguntan el sonido a su dueña.
- Pantallas `case_rings.dart`, `case_panel.dart`, `alert_chat.dart`, `site_alerts_card.dart`, `alert_views.dart`, `alert_history.dart`, `close_duty.dart` y `native_alarm.dart`: textos, hora y orden.

**Publicación con gente adentro.** Una sola migración: agrega una columna vacía y reescribe funciones con la misma firma. Una función vieja que siga corriendo no lee la columna; una nueva la lee vacía y usa `created_at`. Lo ya abierto no se toca: su hora y su nota quedan como están, y desde ahí se escribe lo nuevo. Una alerta abierta que nadie puede oír puede recibir la nota nueva una vez, porque su texto cambió.

## Qué no entra
- Que la naranja deje de repetirse cada hora a la administración: es `private.alert_repeats`, cambia cuándo suena y las reglas base (punto 18) dicen que se queda igual hasta que Isaac conteste.
- El sonido de la página web, y la vibración del compañero en un pánico: no son de estas pruebas.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Roja: timbre de 60 s por el volumen de alarma, con vibración | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C2 | Naranja: tono de 10 s con vibración, por el volumen de notificación | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C3 | Sin color, o color desconocido: el canal corto de hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C4 | Ronda no hecha: sigue siendo el despertador | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C5 | Los archivos de sonido y la vibración duran lo que dice la dueña | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C6 | Cambiar la duración crea otro canal y borra el viejo; el corto y los de pánico y ronda no se tocan | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C7 | Corto mientras suena una roja: se muestra sin sonido; después de los 60 s, suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C8 | Abrir la app corta la que suena y deja las que ya no suenan | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C9 | SOS sin salir: con sonido encendido suena; en silencio o vibración solo vibra. El canal viejo se borra | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C10 | El color que manda `private.alert_ring` es el que lee el teléfono, también en las repeticiones | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C11 | La ventana de prueba ofrece los cuatro sonidos y no llama a la base | `test/probar_sonidos_test.dart` |
| C12 | Ubicación apagada: su texto y sus ajustes; al encenderla vuelve el último reporte | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C13 | Sin permiso: su texto y los permisos de la app, también si además está apagada | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C14 | Llave rechazada manda sobre lo demás | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C15 | "9:46 a.m. Toque para abrir.", con un solo punto, y en 24 horas "09:46. Toque para abrir." | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C16 | "A quién se avisó" sale cerrada aunque alguien no recibiera, y el título lo dice en rojo | `test/caso_boton_arriba_test.dart` |
| C17 | "Confirmar falta o justificar" sale antes que "A quién se avisó" y que el registro | `test/caso_boton_arriba_test.dart` |
| C18 | El caso habla de usted, y la prueba ve "confírmala" y "justifícala" | `test/trato_de_usted_guardiana_test.dart` |
| C19 | Nota que termina en punto: un solo punto en el caso cerrado | `test/caso_boton_arriba_test.dart` |
| C20 | Nadie podía oír y sube: la nota y el aviso dicen que nadie tenía dónde recibirla, al nacer y al pasar los minutos | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C21 | Podían oír y nadie la atendió: "nadie la atendió a tiempo", como hoy | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C22 | La amarilla de las 6:39 se vuelve roja a las 10:06: la tarjeta dice 10:06 y "Sin atender hace" cuenta desde ahí | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C23 | Cambia el título sin empeorar: la hora no se mueve. Alerta que no cambió: `created_at` | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C24 | Puesto que no pide guarda a esa hora: calla como hoy y la tarjeta lo dice; si lo pide, no lo dice | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C25 | La fila y el caso muestran "No suena: a esta hora el puesto no pide guarda." y la hora del hecho | `test/caso_boton_arriba_test.dart` |
| C26 | Nadie puede oír: la nota nombra también la página sin sonido activado | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C27 | Cerrar turno dice que la roja sale, y que si a esa hora el puesto no pide guarda queda a la vista sin sonar | `test/caso_boton_arriba_test.dart` |
| C28 | Solo `private.alert_off_hours` y `private.alert_commit` preguntan si el puesto pide guarda, y solo `private.alert_fact` escribe `fact_at` | `supabase/tests/una_regla_un_dueno.sql` |

Falta ver en el Redmi: los sonidos, y la notificación fija al apagar la ubicación y al quitar el permiso con la app cerrada.
