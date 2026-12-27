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
| Se cerró el turno desde la web a las 11:01; "Turno activo en Casa" se fue a las 11:05 y volvió a los 35 segundos, sin turno | El servicio se apaga bien cuando el servidor contesta dos veces "ya no hay turno". La pantalla, viva por detrás, mira cada 45 segundos si el servicio corre (`GuardBeat`) y lo enciende otra vez con su copia del turno, que puede tener 10 minutos. Se escribió así para el turno iniciado sin señal, y no distingue los dos casos | App |
| A las 11:09 volvió la notificación fija sin el servicio corriendo, y a las 11:13, cuando el teléfono cerró la app, se quedó pegada | Una vuelta del latido tarda hasta 25 segundos leyendo el GPS y al terminar vuelve a pintar (`refreshNotification`) sin mirar si en ese rato apagaron el turno. Lo que pinta ya no pertenece al servicio: es una notificación suelta, y Android solo quita sola la del servicio. Reproducido en una prueba; que el Redmi pasó por ahí es deducción | Teléfono |

## Función dueña de la regla
- Qué sonido y qué vibración lleva cada aviso, cuánto dura y si corta al que ya suena: `AlertSoundRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`
- Qué dice la notificación fija del turno y a dónde lleva: `DutyNoticeRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/DutyNotice.kt`
- Por qué subió una alerta: `private.alert_climb`
- Desde cuándo la alerta dice lo que dice: `private.alert_fact`
- Si a esta hora el puesto ya no pide guarda: `private.post_off_hours`
- Si por eso esta alerta no suena: `private.alert_off_hours`
- Que nadie puede oír la alerta: `private.alert_nobody`
- Si el teléfono del guarda enciende el servicio de turno: `GuardBeat` en `lib/screens/guard/guard_beat.dart`
- Si la notificación fija puede estar en la barra: `DutyService` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/DutyService.kt`

## Cómo decide
**Sonido.** `AlertSoundRule.of(kind, sev)` da el tono, y con el estado del teléfono dice cómo sale:

| Aviso | Suena | Teléfono en silencio | «No molestar» | Dura |
|---|---|---|---|---|
| Roja (`sev = red`) | Timbre de llamada, volumen de alarma, con vibración | Suena; Android puede quitarle la vibración | Suena, como un despertador, si la persona no bloqueó las alarmas | 60 s |
| Naranja (`sev = orange`) | Tono fuerte con vibración, volumen de notificación | Callada | Callada | 10 s |
| Lo demás | El aviso corto de hoy, mismo canal | Callado | Callado | el tono del teléfono |
| "Su SOS NO ha salido", "no se confirmó" y "lo rechazó" | Tono de la naranja con vibración, **solo si se va a oír** | Solo vibra | Solo vibra | 10 s |

- **"Se va a oír"** = timbre en normal, volumen de notificación mayor que cero y «No molestar» apagado. Si falta una, el aviso sale en el canal "Avisos sin sonido" y el teléfono vibra fuerte y repetido. Ese canal es de importancia alta, sin sonido ni vibración propios: asoma en pantalla y se ve completo en la bloqueada. Esa vibración no es de la notificación (en silencio Android no la dejaría): se pide directa, con uso de alarma, como en `PanicAlarmService`. Si el proceso muere a mitad, se corta; el aviso queda en la barra y `PanicTrackRule.mustWarn` lo repite cada 5 min, como hoy. En «No molestar» con silencio total puede no vibrar: es un límite del teléfono.
- **Con el timbre encendido, "NO ha salido" suena** 10 s y se repite cada 5 min hasta que salga. Ya se repetía; ahora se oye más.
- **SOS propio abierto** (`PanicTrackStore.id`, hasta que llegue la ayuda o se cierre): la roja y la naranja no suenan en ese teléfono: salen en "Avisos sin sonido" con la misma vibración directa de 10 s, que funciona también en silencio, para no delatar a quien está escondido. Lo decidió Isaac. A un guarda no le llegan rojas ni naranjas: suenan a supervisor, monitoreo y administración.
- **Quién corta a quién.** Orden: sirena, ronda, roja, naranja, corto. Un aviso suena solo si va igual o más arriba que lo que está sonando; si va más abajo, se muestra sin sonido y no corta nada, salvo la naranja durante una roja, que espera (abajo). Así una naranja no corta una roja, y una roja no corta la ronda ni la sirena: el teléfono ya está sonando y la roja se repite cada 5 min. Una roja sí corta una naranja. "Está sonando" se lee de la barra: un aviso de ese canal puesto hace menos de lo que dura; ronda y sirena, mientras su aviso siga ahí.
- **La naranja espera a la roja** (Isaac, 26 de diciembre: "Suena al terminar la roja"). `AlertSoundRule.out` contesta "espera" solo para una naranja que llega mientras suena una roja. Sale de una vez en pantalla, sin sonido y con una marca en el propio aviso, y suena cuando la roja termina, sea porque se cumplió su minuto o porque la persona la calló. Una sola función, `AlertSound.release`, mira qué espera y qué suena, le vuelve a preguntar a `AlertSoundRule.out` y la hace sonar. La llaman el reloj de espera, abrir la app y abrir una alerta.
  - Varias naranjas en espera: suena una vez, por la última; todas quedan a la vista.
  - Llega otra roja: tampoco se corta; la naranja espera a que termine esa. Es el único caso en que pasa del minuto, con tope de 170 segundos contados desde la primera naranja que empezó a esperar; las que llegan después comparten esa hora, porque el límite de 3 minutos de Android corre desde que arrancó el servicio. Pasado el tope queda en pantalla y **ya no le suena a esa persona en ese paso**: si nadie la atiende, sube a sus minutos y le suena al que sigue. Solo en administración se repite, a la hora.
  - Está sonando un pánico (o la ronda) cuando le toca: no suena ni sigue esperando, a propósito: esa persona atiende algo más grave y un tono encima estorba. Lo mismo la que llega durante un pánico, como ya estaba. El costo: queda en pantalla y no le vuelve a sonar en ese paso; si nadie la atiende, sube a sus minutos y le suena al que sigue.
  - Quien tiene su SOS abierto: le vibra 10 segundos, sin sonido, como cualquier naranja.
  - La abrió en este teléfono, o la quitó de la barra: ya no suena. Si la atendió o cerró otra persona, el teléfono no se entera y suena: es el mismo límite de abajo.
  - Abrir la app calla la roja y entonces suena la naranja, que nadie ha oído. Una naranja que ya estaba sonando se calla al abrir, como las demás.
  - **Quién espera:** `AlertWaitService`, un servicio corto de Android (`shortService`, menos de 3 minutos, sin permiso nuevo), porque con la pantalla apagada Android congela la app y un reloj suelto no se cumple. Mientras espera muestra "Otra alerta sonará al terminar la roja.", en un canal mudo que también es de la dueña. Si Android no deja arrancarlo, la naranja queda en pantalla sin sonar, con ese mismo costo, y suena si abre la app antes del tope.
- **Hasta que la vea.** La roja y la naranja son un sonido que dura eso y suena una sola vez, sin relojes. Lo cortan:
  1. tocar el aviso o bajar la barra (lo hace Android);
  2. abrir la app o volver a ella, en cualquier rol: `MainActivity.onResume` pasa lo que suena al canal sin sonido y el aviso se queda en la barra (si una naranja esperaba, suena ahí);
  3. abrir esa alerta desde la lista o el caso, también con la app ya abierta: se quita su aviso (`NativeAlarm.seen`).
  Con la app abierta y sin tocar nada, suena completo. Pasado el tiempo, el aviso se queda callado.
- **Límite:** si otra persona atiende o cierra la alerta mientras suena, termina su minuto, y el aviso callado sigue en la barra hasta tocarlo, como hoy. Al tocarlo se ve el caso como está.
- **Canales.** El nombre lleva la duración: al cambiarla nace otro canal y se borran los viejos de roja, naranja y SOS, porque Android no deja cambiar el sonido de uno ya creado. El sonido se guarda por el **nombre** del archivo (`/raw/alerta_roja`), no por su número, que cambia entre versiones: actualizar el APK sin tocar la duración deja el mismo canal y el mismo sonido. Borrar el canal viejo del SOS quita de la barra un "NO ha salido" que esté a la vista; pasa una vez, al actualizar, y el aviso vuelve en 5 min o menos si sigue sin salir.
- Los dos sonidos los genera `herramientas/sonidos_de_alerta.py`, que lee la duración de la dueña; una prueba falla si no coinciden.
- **Android 7** (la app lo admite y no tiene canales): el mismo sonido, volumen y vibración van en el propio aviso.
- **Fuera de la dueña, y por qué:** la sirena (`PanicAlarm.kt`, `PanicAlarmService.kt`) y el despertador de la ronda (`RoundAlarm.kt`) conservan sus canales, ya probados en el Redmi. La dueña solo decide que `patrol_alarm` va a la ronda (hoy lo decide un desvío en `GuardNotice.kt`, que se borra) y en qué orden cortan. Los canales mudos de servicio (turno, envío y ubicación del SOS) no suenan. Una prueba guardiana prohíbe elegir sonido, vibración o canal en cualquier otro archivo Kotlin.
- **Permisos: ninguno nuevo.** La ventana de prueba dice lo que puede callar una roja: el volumen de «Alarma» en cero, «No molestar» en silencio total y una llamada en curso.
- **Oírlos sin crear alertas:** el botón que hoy prueba el pánico (administrador y supervisor) abre una lista: Aviso corto, Naranja, Roja y Pánico. Suenan en ese teléfono, dicen "PRUEBA" y no tocan la base.
- **Quién manda el color:** los dos avisos que le pasan una alerta a alguien. `private.alert_ring`, cuando suena por sus pasos, y `public.case_escalate`, cuando una persona la pasa a la administración: "Caso pasado a ti" lleva el color a las mismas personas de hoy, solo si la alerta sigue sin atender (`private.alert_unattended`); si está en espera, o es un pánico, queda corto. Otros avisos con 🔴 o 🟠 en el título quedan cortos a propósito, porque cuentan algo y no son la alarma: "no puede llegar" (`public.cover_cant_arrive`, su alerta suena aparte), la verificación que decide la administración (`private.entry_alert_open`), "Trabajador dentro después del cierre" (`private.overstay_tick`, al guarda) y el informe de un caso ya cerrado (`public.submit_incident_report`).

**Notificación fija**, en este orden:
1. Llave rechazada: el texto de hoy, abre la app.
2. Sin permiso: "Falta el permiso de ubicación. Toque para darlo." Abre los permisos de la app.
3. Ubicación apagada: "Ubicación apagada. Toque para activarla." Abre los ajustes de ubicación.
4. Último reporte con su hora, o "está al pendiente", como hoy.

Lee los mismos dos datos que abren "Guarda sin ubicación" (`PhoneReady.hasLocation` y `PhoneReady.gpsOn`). Se repinta cuando `PhoneWatch` avisa del cambio, y vuelve sola. Sin sonido. Al apagar la ubicación el cambio es inmediato. Al **quitar el permiso** Android cierra la app: el texto cambia cuando revive el servicio, que ya arranca con el texto correcto. En la prueba 6 el reporte sin permiso salió dentro de los 66 s; se espera eso, y lo decide Android.

**Por qué subió** (`alert_climb`). Hoy hay tres textos para lo mismo; queda un solo motivo, y de él salen el historial, la nota del expediente y el aviso:

| Entra por | Cuándo | Motivo | Título del aviso |
|---|---|---|---|
| `nace`, o `cambia` sin haber sonado antes | Los pasos de abajo no tienen a nadie que oiga y empieza más arriba | "nadie de los pasos anteriores tiene dónde recibirla" | el de la alerta |
| `tiempo`, o `cambia` con el paso vencido | En sus pasos ya nadie puede oír: por eso sube sin esperar | "quien debía atenderla no tiene dónde recibirla" | "⏱ Nadie podía recibirla: …" |
| `tiempo`, o `cambia` con el paso vencido | Alguien podía oír y pasaron los minutos | "nadie la atendió a tiempo" | "⏱ Nadie la atendió: …" |
| `directo`, `falla`, `decidir` | Siempre traen su propia nota | la que traen, como hoy | el que traen, como hoy |
| `persona`, `reabre` | Las pasó una persona | ninguno, como hoy | no avisa por aquí |

`v_heard` contesta por qué sube **ahora**, y para eso sirve; al nacer es nulo, y ese caso se reconoce porque la alerta aún no tenía paso. Si nace y le toca a su primer paso, no hay motivo que decir. Una que sigue a otra dice "Es el mismo problema de una alerta anterior: sigue donde iba." en el historial, como hoy, y ahora también en la nota del expediente, que decía "nadie la atendió" de una recién nacida. El aviso empieza con el nombre del sitio y no lo repite dentro del texto.

**Desde cuándo** (`alert_fact`). Cuando el hecho empeora o el puesto queda vacío (la misma condición con la que ya vuelve a sonar), anota `now()` en `alerts.fact_at`. No es la hora en que se vació el puesto, que ya está en el detalle: es desde cuándo la alerta dice eso, y así se escribe en pantalla: "Alerta desde hoy 10:06 AM". Vacía, se muestra `created_at` como hoy. "Sin atender hace X min" cuenta desde ahí. Las pantallas la reciben en `alert_card.since`, que ya piden todas esas consultas. El orden de las listas, las ventanas de 12 y 48 horas y el historial de casos ("Atendida en…") siguen con `created_at`.

**Fuera de horario.** `post_off_hours` es la condición que hoy está escrita dos veces, en `alert_hold` y en `alert_commit`; las dos le preguntan. `alert_off_hours` le suma que la alerta sea de puesto vacío, como ya hace `alert_hold`; la usan `alert_hold` y la tarjeta. Mismo resultado que hoy.

**Turno que ya no existe** (`GuardBeat`). Si hay turno lo dice el servidor; la sesión del guarda (`GuardSession.reports`) es una copia. Cuando el servicio se apaga porque el servidor dijo que ya no hay turno (`DutyService.endedByServer`), el teléfono anota la hora (`BeatStore`), y `beatStatus` la cuenta como `endedAt`. Es la marca.

En el teléfono del guarda solo `GuardBeat.start` enciende el servicio. Pasan por ella las tres puertas: abrir la app o cambiar la sesión (`_syncDutyService`), la vuelta de 45 segundos (`tick`) y el cambio del GPS (`sendNow`). Si responde que no, tampoco sale ubicación.

| La marca | Qué hace |
|---|---|
| No hay: Android lo cerró, o nunca corrió | Enciende enseguida, como hoy |
| Hay, y el puesto se recibió después de ella (`store.dutySince`) | Enciende: es otro turno |
| Hay, y el turno es de antes, o va en camino a cubrir | Relee el turno en ese momento. Enciende solo si pudo compararlo y el turno sigue |

Encender borra la marca; es lo único que la borra. Que la app apague el servicio no la borra.

**Cómo se sabe que releyó.** `GuardSession.refresh` responde sí o no: sí, solo si llegó la respuesta del servidor y se comparó con la copia (`_adoptServerDuty`). La comparación pasa a hacerse apenas llega la respuesta, antes de leer conversaciones, faltas y listas del relevo; así, si una de esas falla, el turno ya quedó comparado. Responde no si falló antes, y también si el servidor no tiene turno pero no se pudo leer por qué (`duty_ended_unknown`), porque ahí la copia se queda sin decidir. No se usan `lastRefresh` ni `online`, ni se comparan horas: cuenta solo la relectura que pidió `GuardBeat.start` después de ver la marca.

- Ya no hay turno: queda apagado y el guarda lee por qué, como hoy al abrir la app.
- El turno sigue (se inició sin señal y su registro acababa de salir): se enciende.
- Sin señal: no decide; pregunta de nuevo en la vuelta siguiente.

El supervisor que cubre no cambia: su franja relee si sigue cubriendo antes de cada vuelta.

**El teléfono que ya no es el del turno no lleva marca, a propósito.** Ahí el servidor también apaga el servicio y la app lo vuelve a encender. Pero esos latidos son los que pasan el turno: `private.duty_phone_check` lo pasa a este teléfono solo si el otro calló y este reporta dentro del sitio, y `guard_phone_claim` no sirve porque no dice dónde está. Si este se queda callado y el otro se rompe, el guarda ya no puede seguir su turno aquí y suena "Sin señales". El guarda ve hoy, y seguirá viendo, la pantalla "Está de turno en otro teléfono", y la notificación fija que se va y vuelve cada pocos minutos. Lo que está mal ahí es que se apague y lo que dice la notificación, no que siga preguntando: es otra regla y va en otro PR.

**La notificación fija vive lo que vive el servicio** (`DutyService`). Solo se pinta si el reloj del servicio está corriendo y hay turno guardado. Pintar y apagar no pueden ocurrir a la vez: comparten un candado, así que, si una vuelta termina después del apagado, no pinta nada. Al apagar se quita también la que hubiera quedado suelta de una versión anterior; por eso abrir la app sin turno la limpia. Si el teléfono cierra la app con el turno activo, Android quita la notificación junto con el servicio, y la alarma de guardia lo revive como hoy. Que HyperOS también la quite se mira en el Redmi: no se puede probar aquí.

## Qué se borra
- El canal "SOS sin confirmar" (`CHANNEL_LOUD`) de `PanicTrackService.kt`
- La elección de texto dentro de `DutyService.kt`
- El desvío de `patrol_alarm` y el canal dentro de `GuardNotice.kt`
- La condición de horario escrita dentro de `private.alert_hold` y de `private.alert_commit`
- El encendido del servicio dentro de `lib/screens/guard/guard_home.dart`
- La exención de `lib/screens/sites/case_panel.dart` en `test/trato_de_usted_guardiana_test.dart`

## Qué más cambia
- `public.alerts`: columna nueva `fact_at`.
- `private.alert_ring`: "Sin atender hace X min" cuenta desde `fact_at`.
- `public.case_escalate`: su aviso lleva el color si la alerta sigue sin atender.
- `private.alert_kind_card`: agrega `since` (la hora del hecho).
- `private.alert_card_who`: agrega `off_hours` (no suena por el horario) y deja de repetir "nadie la atendió a tiempo" cuando no hay nota guardada.
- `GuardNotice.kt`, `MainActivity.kt`, `PanicTrackService.kt` y `PanicTrackRule.kt`: preguntan el sonido a su dueña.
- `AlertWaitService.kt` (nuevo) y su línea en `AndroidManifest.xml`: el reloj de la naranja que espera. No decide nada: pregunta a `AlertSound.release`.
- `BeatStore.kt`, `DutyService.kt` y `MainActivity.kt`: guardan y cuentan a qué hora el servidor apagó el servicio por no haber turno.
- `guard_session.dart`: `refresh` compara el turno apenas llega y responde si lo comparó.
- `guard_home.dart`: `_syncDutyService` le pide a `GuardBeat` que encienda.
- Pantallas `case_rings.dart`, `case_panel.dart`, `alert_chat.dart`, `site_alerts_card.dart`, `alert_views.dart`, `admin_data.dart`, `alert_card.dart`, `close_duty.dart` y `native_alarm.dart`: textos, hora, orden y quitar el aviso al abrir la alerta.

**Publicación con gente adentro.** Una sola migración: reescribe funciones con la misma firma y, al final, agrega una columna vacía. Para agregarla toma la tabla de alertas en intentos de menos de un segundo, que se sueltan y se repiten: así nadie se queda formado detrás. Agregada al principio y sin tope, la prueba midió un pánico esperando 3.9 segundos; así, 0.7. Una función vieja que siga corriendo no lee la columna; una nueva la lee vacía y usa `created_at`. Lo ya abierto no se toca: su hora y su nota quedan como están, y desde ahí se escribe lo nuevo. Una alerta abierta que nadie puede oír puede recibir la nota nueva una vez, porque su texto cambió.

## Qué no entra
- Que la naranja deje de repetirse cada hora a la administración: es `private.alert_repeats`, cambia cuándo suena y las reglas base (punto 18) dicen que se queda igual hasta que Isaac conteste.
- El canal de respaldo de la sirena, que guarda el sonido por número de recurso: va en otro PR.
- La notificación fija en el teléfono que ya no es el del turno: el porqué está al final de "Turno que ya no existe".
- Que el aviso de cierre de turno apague el servicio al llegar: sería una segunda puerta que decide si hay turno. El servicio pregunta solo y se apaga en unos 4 a 6 minutos; el guarda ya leyó el aviso.
- El sonido de la página web, y la vibración del compañero en un pánico: no son de estas pruebas.

## Decidido por Claude
Se le muestra a Isaac antes de fusionar.
1. Con un SOS propio abierto, la roja y la naranja solo vibran en ese teléfono. Lo eligió Isaac en una tarjeta el 26 de diciembre: "No, que solo vibre".
2. "Su SOS NO ha salido" solo vibra si el teléfono está en silencio, en «No molestar» o sin volumen.
3. Sirena, ronda, roja, naranja, corto: el de abajo no corta al de arriba y se muestra sin sonido. La naranja que llega durante una roja suena al terminar la roja: lo eligió Isaac en una tarjeta el 26 de diciembre.
4. Abrir la app o esa alerta corta el sonido.
5. Duraciones: roja 60 s (suyo), naranja 10 s (con su 👍; la ajusta al oírla), SOS sin salir 10 s.
6. La ventana de prueba trae los cuatro sonidos, para administrador y supervisor.
7. Cuando alguien pasa una alerta a la administración, ese aviso suena con el color de la alerta en vez de corto. Les llega a los mismos de hoy.
8. "Alerta desde…" en vez de la hora en que nació la primera alerta.
9. La naranja que espera puede pasar del minuto que decía la tarjeta solo si llega otra roja, con tope de 170 segundos. Pasado el tope no le suena a esa persona en ese paso.
10. Varias naranjas en espera suenan una sola vez, y todas quedan a la vista.
11. Una naranja a la que le toca durante un pánico o una ronda pierde su tono en ese paso; queda en pantalla y sube si nadie la atiende.
12. Al abrir la app durante la roja, la roja se calla y suena la naranja que esperaba.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Roja: timbre de 60 s por el volumen de alarma, con vibración | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C2 | Naranja: tono de 10 s con vibración, por el volumen de notificación | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C3 | Sin color, o color desconocido: el canal corto de hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C4 | Ronda no hecha: sigue siendo el despertador | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C5 | Los archivos de sonido y la vibración duran lo que dice la dueña | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C6 | Cambiar la duración crea otro canal y borra el viejo; el corto y los de pánico y ronda no se tocan. Actualizar sin cambiarla conserva el canal, y su sonido va por nombre de archivo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C7 | Corto mientras suena una roja: se muestra sin sonido. Naranja: también, y espera (C48). La roja sigue; pasados los 60 s, suenan. Roja mientras suena una naranja: suena. Roja durante la ronda o la sirena: se muestra sin sonido | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C8 | Volver a la app corta lo que suena y deja el aviso en la barra; abrir esa alerta quita solo su aviso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C9 | SOS sin salir: suena si se va a oír; en silencio, vibración, «No molestar» o volumen cero, solo vibra con uso de alarma, en un canal de importancia alta sin sonido ni vibración. El canal viejo se borra | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C10 | `private.alert_ring` manda el color, también en las repeticiones | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C11 | La ventana de prueba ofrece los cuatro sonidos y no llama a la base | `test/probar_sonidos_test.dart` |
| C12 | Ubicación apagada: su texto y sus ajustes; al encenderla vuelve el último reporte | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C13 | Sin permiso: su texto y los permisos de la app, también si además está apagada | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C14 | Llave rechazada manda sobre lo demás | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C15 | "9:46 a.m. Toque para abrir.", con un solo punto, y en 24 horas "09:46. Toque para abrir." | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C16 | "A quién se avisó" sale cerrada aunque alguien no recibiera, y el título lo dice en rojo | `test/caso_boton_arriba_test.dart` |
| C17 | "Confirmar falta o justificar" sale antes que "A quién se avisó" y que el registro | `test/caso_boton_arriba_test.dart` |
| C18 | El caso habla de usted, y la prueba ve "confírmala" y "justifícala" | `test/trato_de_usted_guardiana_test.dart` |
| C19 | Nota que termina en punto: un solo punto en el caso cerrado | `test/caso_boton_arriba_test.dart` |
| C20 | Nadie puede oír y sube: historial, nota y aviso dicen el mismo motivo, al nacer, al cambiar y al pasar los minutos | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C21 | Podían oír y nadie la atendió: "nadie la atendió a tiempo", como hoy | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C22 | La amarilla de las 6:39 se vuelve roja a las 10:06: la tarjeta trae 10:06 en `since` y "Sin atender hace" cuenta desde ahí | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C23 | Cambia el título sin empeorar: la hora no se mueve. Alerta que no cambió: `created_at` | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C24 | Puesto que no pide guarda a esa hora: calla como hoy y la tarjeta lo dice; si lo pide, no lo dice | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C25 | Fila, caso y lista del administrador muestran "No suena: a esta hora el puesto no pide guarda." y "Alerta desde hoy 10:06 AM" | `test/caso_boton_arriba_test.dart` |
| C26 | Nadie puede oír: la nota nombra también la página sin sonido activado | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C27 | Cerrar turno dice que la roja sale, y que si a esa hora el puesto no pide guarda queda a la vista sin sonar | `test/caso_boton_arriba_test.dart` |
| C28 | Solo `private.post_off_hours` junta "no pide guarda" con "no está vacío", y solo `private.alert_fact` escribe `fact_at` | `supabase/tests/una_regla_un_dueno.sql` |
| C29 | Con un SOS propio abierto, roja y naranja no suenan y piden la vibración directa de 10 s, también en silencio; al cerrarse, suenan | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C30 | Ningún otro archivo Kotlin elige sonido, vibración o canal, salvo los nombrados arriba | `test/un_solo_dueno_del_sonido_test.dart` |
| C31 | Android 7: el aviso lleva su sonido, su volumen y su vibración | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C32 | `directo`, `falla`, `decidir`, `persona` y `reabre` conservan su texto de hoy | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C33 | Quitar el permiso: al revivir, el servicio arranca con el texto del permiso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C34 | Quien iba a un puesto que ya no pide guarda: `alert_commit` deja de esperarlo, como hoy | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C35 | Pasan a la administración una roja o una naranja sin atender: el aviso lleva su color. Con alguien en camino, o un pánico: sin color. Las personas son las mismas | `supabase/tests/avisos_pruebas_6_y_7.sql` |
| C36 | El servidor apagó el servicio y al releer ya no hay turno: no se enciende otra vez ni sale ubicación, ni en la vuelta de 45 segundos ni al cambiar el GPS | `test/turno_cerrado_no_vuelve_test.dart` |
| C37 | El servidor lo apagó y al releer el turno sigue (su registro estaba en la cola): se enciende | `test/turno_cerrado_no_vuelve_test.dart` |
| C38 | El servidor lo apagó y no hay señal para releer: no se enciende; en la vuelta siguiente pregunta otra vez | `test/turno_cerrado_no_vuelve_test.dart` |
| C39 | Android cerró el servicio, sin la marca: se enciende enseguida, sin releer | `test/turno_cerrado_no_vuelve_test.dart` |
| C40 | La marca queda con su hora al apagarlo el servidor, sobrevive a que Android cierre la app y a que la app apague el servicio, y se borra al encender | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C41 | Con la marca puesta, Android cerró la app y el guarda la abre sin señal: no se enciende y la marca sigue. Vuelve la señal y ya no hay turno: tampoco | `test/turno_cerrado_no_vuelve_test.dart` |
| C42 | Con la marca puesta, recibe un puesto después, sin señal: es otro turno y se enciende | `test/turno_cerrado_no_vuelve_test.dart` |
| C43 | Llega la respuesta sin turno y falla la lista del relevo: el turno ya quedó comparado y no se enciende. Si no se pudo leer por qué terminó: no decide y no se enciende | `test/turno_cerrado_no_vuelve_test.dart` |
| C44 | Lo apagó porque el turno está en otro teléfono: no queda marca y sigue preguntando, para poder recibir el turno | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C45 | Solo `guard_beat.dart` (guarda) y `cover_beat.dart` (quien cubre) llaman a encender el servicio | `test/turno_cerrado_no_vuelve_test.dart` |
| C46 | Una vuelta del latido termina después de que apagaron el turno: no vuelve a poner la notificación | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C47 | Quedó una notificación fija suelta, sin servicio: al apagar se quita | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/DutyNoticeTest.kt` |
| C48 | Naranja durante una roja: sale sin sonido, la roja sigue, y al terminar la roja suena 10 s, una vez | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C49 | La persona abre la app mientras timbra la roja: la roja se calla y la naranja que esperaba suena. Abre esa roja desde la lista: igual | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C50 | La naranja se abre o se quita de la barra mientras espera: no suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C51 | Dos naranjas durante la misma roja: suena una vez y las dos siguen a la vista | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C52 | Llega otra roja: la naranja espera a esa. Si pasa de 170 s desde la primera que esperó, queda a la vista y no suena en ese teléfono en ese paso; una segunda naranja no alarga el tope | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C53 | Suena un pánico cuando le toca: no suena ni sigue esperando, tampoco al callarse el pánico; queda a la vista | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C54 | Pide auxilio mientras la naranja espera: solo le vibra 10 s | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C55 | La naranja en espera se vuelve roja: suena como roja y no queda nada esperando | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |
| C56 | El servicio de espera se apaga solo al terminar; Android no lo deja arrancar: la naranja sigue a la vista y nada falla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertWaitTest.kt` |

Falta ver en el Redmi: los sonidos, que la naranja suene al terminar la roja con la pantalla apagada, y la notificación fija al apagar la ubicación y al quitar el permiso con la app cerrada.
