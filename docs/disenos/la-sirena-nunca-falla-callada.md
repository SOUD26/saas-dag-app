# Diseño: la sirena del pánico nunca falla callada y devuelve el volumen

Fallas 52, 74 y "la sirena no vuelve a subir si alguien bajó el volumen" del tablero. Regla base 29 (pánico: la sirena de hoy). Personas de ejemplo: Ana (supervisora), Carlos (monitoreo), Josselyn (administradora). No cambia a quién le suena, los tiempos, cómo se calla ni la pantalla roja.

**Lo que "nunca" no cubre:** con «No molestar» en silencio total Android calla también las alarmas (falla 78 del tablero, va aparte), y sin ningún servicio a la vista hay un límite, escrito en la regla 1.

**Estado: solo diseño, leído en el código.** Parte del código de `docs/disenos/la-pantalla-roja-dice-la-verdad.md` (PR 296) y se programa cuando ese haya entrado.

## Causa raíz

**La sirena da la orden de sonar y nunca mira qué pasó.** Sube el volumen, arranca el reproductor y, si algo falla, un `catch` vacío se lo traga. Nadie queda a cargo del resultado mientras suena ni al callarse. Nace en el teléfono, en `PanicAlarmService`. La base y el servidor no intervienen.

De esa misma causa salen seis fallas:

| | Qué pasa hoy | De dónde sale |
|---|---|---|
| F1 (la 52) | El reproductor falla al arrancar: el teléfono solo vibra | `startSiren`, `catch` vacío. La prueba `siElReproductorFallaLaSirenaVibraCuentaYSeCalla` lo daba por bueno |
| F2 | El reproductor muere a la mitad: silencio, y si el pánico vuelve a sonar tampoco arranca | nadie escucha su error, y `player != null` se toma por "está sonando" |
| F3 | Android acepta el servicio y le niega quedarse a la vista: el error no se atiende y puede cerrar la app | `putNotice` llama a `startForeground` sin red |
| F4 (la 74) | «Alarma» queda al máximo para siempre | `maxVolume` no guarda el volumen de la persona |
| F5 | Si alguien baja el volumen mientras suena, queda bajo, también cuando el pánico se repite | `maxVolume` solo corre al arrancar y al colgar |
| F6 | La sirena de respaldo suena con «Alarma» como esté; en cero, Android no la toca | `PanicNotice.fallback` no sube nada |

**En cuántos lugares se decide hoy, y en cuántos queda:**

| Regla | Hoy | Queda |
|---|---|---|
| A qué volumen suena y cuándo se devuelve | 2, más uno sin nadie: `AlertVolume` (roja), `PanicAlarmService.maxVolume` (sirena); la de respaldo, nadie | 1: `AlertSoundRule`, y la ejecuta `AlertVolume` |
| Qué se hace si la sirena no puede sonar | 3 puertas, y solo una responde: `PanicAlarm.show` pone la de respaldo; `startSiren` y `putNotice`, nada | 1: `PanicAlarm.cannotRing` |

## Función dueña de la regla

- `AlertSoundRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`
- `PanicAlarm.cannotRing` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt`

## Regla 1. El volumen: una sola dueña para la roja y la sirena

`AlertSoundRule` contesta según el tono. `AlertVolume` sigue siendo la única que mueve el volumen, con lo que ya tiene: guarda el de la persona en el teléfono, un volumen por salida, y relee para ver si Android hizo caso.

| Tono | A cuánto sube | Si la persona lo mueve mientras suena |
|---|---|---|
| Sirena, también la de respaldo | al máximo, con o sin audífonos (como hoy) | vuelve a subir en un segundo: la sirena no se calla con el volumen, solo atendiendo o callando ese teléfono |
| Roja | 80 %, 50 % con audífonos (como hoy) | se respeta (como hoy) |

- **Manda lo más alto que suena,** que ya lo contesta `AlertSound.playing`. Si la sirena se calla y la roja de antes sigue timbrando, el volumen baja al de la roja; cuando no suena nada, vuelve al de la persona.
- **El volumen de la persona es el de antes del primer sonido.** La roja, la sirena, otro pánico o una repetición encima no lo cambian. Si la persona lo había movido durante la roja, el suyo es ese último.
- **Al callarse la sirena vuelve siempre al de la persona,** aunque haya tocado los botones mientras sonaba.
- **Quién mira, cada segundo:** le pregunta a `AlertSound.release`, la única que devuelve. Con el servicio de la sirena vivo, su vigilancia de siempre. Si Android no dejó ese servicio, `AlertSoundService`, el que ya cuida a la roja.
- **Límite, sin ningún servicio:** si Android niega los dos, mira el reloj de la app, que pasa de correr una vez a los 61 s a correr cada segundo mientras algo suene o falte devolver, y se mira también al aparecer la pantalla roja (`PanicNotice.came`). Con la pantalla apagada Android puede congelar ese reloj, y desde Android 17 no deja mover el volumen hasta que la pantalla roja o la app estén a la vista. Ahí no se promete el segundo.
- **Se devuelve con la sirena todavía a la vista.** Desde Android 17, sin una pantalla o un servicio a la vista que no sea de los cortos, mover el volumen no hace nada y no avisa. Por eso `PanicAlarm.stopAll` va en este orden: calla el sonido y la vibración, devuelve el volumen con `AlertSound.release`, y solo entonces apaga el servicio. Vale igual si la llaman desde `PanicAnswerService` o con la app atrás.
- **Android no hizo caso al devolver:** se sabe porque se relee. El servicio de la sirena sigue hasta 10 segundos, callado y sin contar como sirena, con el aviso mudo de `AlertSound.waitNotice` en lugar del de pánico, y lo intenta cada segundo. Si aun así no puede, lo guardado no se borra: se devuelve con el siguiente aviso o al abrir la app.
- **Android cerró la app a la mitad:** si revive la sirena, conserva el volumen guardado. Si no, se devuelve al abrir la app o con el siguiente aviso, solo si sigue donde lo puso la app. Es lo que ya hace la roja.
- **El teléfono se reinició, o la app se actualizó, con el volumen subido:** `BeatReceiver`, que ya recibe esos dos avisos de Android, llama a `AlertSound.release`. Hasta Android 16 vuelve ahí mismo. Desde Android 17 no se le permite: «Alarma» queda arriba hasta que la persona abra la app o llegue el primer aviso que pueda moverla.
- **«No molestar» en silencio total:** no se mueve el volumen, igual que con la roja.

## Regla 2. Si la sirena no puede sonar: `PanicAlarm.cannotRing`

Una sola respuesta para las tres puertas: **suena la de respaldo**, que ya existe. Es el aviso de pánico con la sirena puesta: la toca Android y no la app, así que no depende del reproductor que falló.

| Qué falló | Qué se hace |
|---|---|
| Android no deja arrancar el servicio | aviso de respaldo (como hoy), ahora con el volumen de la regla 1 |
| Lo arranca y no lo deja quedar a la vista | aviso de respaldo, y el servicio se apaga |
| El reproductor falla, al arrancar o a la mitad | el servicio sigue (vibra, mira la llamada y el volumen) y su propio aviso pasa a ser el de respaldo |

- **Si la sirena suena lo sigue contestando solo `PanicAlarm.sounding`:** sí, cuando el reproductor arrancó y no ha dado error, o cuando el aviso de respaldo está puesto y Android lo tocaría. Un reproductor que falló se suelta y deja de contar.
- **¿Android tocaría un aviso?** Lo contesta una sola función, `AlertSound.canRing(canal)`: permiso, canal encendido, con sonido y con importancia, y «No molestar» que no esté en silencio total. Es la `redCanRing` de hoy con el canal como dato; la llamada, que solo le importa a la roja, queda fuera de ella. `cannotRing` y `sounding` preguntan ahí.
- **El respaldo se mira, no se supone.** Android decide si toca un aviso al ponerlo: con «Alarma» en cero no lo toca aunque después suba, y lo corta si la persona despliega la barra. Quien mira cada segundo le pregunta a Android si algo suena como alarma en el teléfono (`AudioManager.activePlaybackConfigurations`, sin permisos). Si en dos miradas seguidas no suena nada, no hay llamada y `canRing` dice que sí, vuelve a poner el aviso, no más de una vez cada 10 segundos. En Android 7 eso no se puede preguntar: ahí se vuelve a poner solo si el volumen salió de cero, al colgar o si lo deslizan.
- **Una sola sirena.** Al arrancar el reproductor, todo aviso de respaldo que siga puesto, también el de otro pánico, pasa a la barra sin sonido y se puede abrir. Con el reproductor sonando no se pone otro de respaldo.
- **El reproductor se vuelve a intentar** cuando el pánico se repite o entra otro, y al colgar una llamada. Si arranca, el aviso de respaldo cambia al normal y queda una sola sirena.
- **Si el aviso de respaldo tampoco puede sonar** (`canRing` dice que no), el reproductor se intenta cada 5 segundos hasta que suene o la callen. Mientras tanto vibra y la pantalla roja se abre como hoy. **En ese rato no cuenta como sirena sonando:** una roja o una naranja que llegue suena con lo suyo, el volumen vuelve al de la persona y se sube al arrancar el reproductor, y la pantalla roja no dice que la sirena sigue. Cada intento vuelve a pedir la vibración, por si la de una alerta la reemplazó. Que haya un pánico sin callar lo sigue diciendo `PanicAlarm.ringsFor`.
- **El lugar del aviso lo sigue decidiendo `PanicNotice.place`,** que ahora recibe si el que suena es el aviso. En ese caso flota al sonar, al colgar y si lo deslizan, y no se mueve cuando aparece o se va la pantalla roja: moverlo a la barra lo callaría. Es la regla que la de respaldo ya tiene en el diseño del PR 296.
- **Cada falla queda en el registro del teléfono** con su motivo. Ningún `catch` de la sirena queda vacío.

## Qué se borra

- `maxVolume` de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmService.kt`.
- `redCanRing` de `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`: la reemplaza `canRing`.
- Los `catch` vacíos de `startSiren` y el `if (player != null) return`, del mismo archivo.
- La llamada directa a `PanicNotice.fallback` desde `PanicAlarm.show`: pasa por `cannotRing`.
- El parámetro `siren` de `AlertSoundRule.giveBack` y de `AlertVolume.look`: era la excepción "si suena la sirena, no toques", y ya no hace falta.
- En `test/un_solo_dueno_del_sonido_test.dart`, el permiso de `PanicAlarmService.kt` para mover el volumen.

## Qué más cambia

- `PanicNotice.place`, en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicNotice.kt`: el dato nuevo de arriba.
- `AlertSoundRule.waitText`: dos textos más (abajo).
- `AlertSoundService` mira también por la sirena de respaldo. `BeatReceiver` pide devolver el volumen al encender y al actualizar.
- `siElReproductorFallaLaSirenaVibraCuentaYSeCalla`, en `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt`, pasa a exigir que suene la de respaldo. El C10 de `AlertVolumeTest.kt` sigue valiendo: mientras suena la sirena, el fin de la roja no baja el volumen.
- `docs/alertas-y-panico.md`: el renglón de la sirena.
- Sin migración, sin función de servidor y sin permisos nuevos. **Necesita APK nuevo.** El APK anterior sigue como hoy.

## Mensajes que verá cada rol

| Quién | Cuándo | Texto |
|---|---|---|
| Ana, Carlos, Josselyn y el compañero | Suena la de respaldo | El aviso de pánico de hoy, sin cambios: "PÁNICO", "Beto · Casa · toque para atender o callar" |
| Los mismos | Timbraba una roja y entró la sirena, en el aviso fijo y mudo de esa roja | "La sirena de pánico está sonando. Al callarla, el volumen vuelve a como estaba." |
| Los mismos | Ya callaron la sirena y Android no dejó devolver el volumen a la primera (10 s como mucho) | "Devolviendo el volumen de «Alarma» a como estaba." |
| Web | Nunca | Nada cambia |

El compañero está en la tabla porque hoy la app le suena con sirena. El contrato (sección 6) dice que a él solo le vibra y la app aún no lo cumple: este diseño no lo cambia ni lo da por regla.

## Qué pasa si

- **Ana tiene «Alarma» en 3 y entra un pánico:** suena al máximo. Lo atiende, lo calla, lo atiende otro o se cierra: vuelve a 3.
- **Le baja el volumen con los botones:** sube otra vez en un segundo. Al callarla vuelve a 3.
- **Entran dos pánicos, o el mismo se repite:** vuelve a 3 al callarse el último.
- **Conecta o quita audífonos mientras suena:** cada salida vuelve a su propio volumen, como con la roja.
- **Está en una llamada:** suena y vibra como hoy; al colgar asoma otra vez.
- **Está en una llamada y el reproductor falló:** Android cambia el sonido del aviso por un pitido y el teléfono vibra. Al colgar se intenta el reproductor y, si no, el respaldo suena entero.
- **Falla el reproductor con la pantalla roja abierta:** el aviso de respaldo flota encima. Es lo que ya hace la de respaldo; en la barra se callaría.
- **Ana no dio permiso de notificaciones, o apagó o dejó sin sonido el canal de respaldo:** la sirena normal suena igual. Si además falla el reproductor, el teléfono vibra, abre la pantalla roja y lo intenta cada 5 segundos. Una roja que llegue en ese rato suena.
- **«Alarma» en cero y Android no deja subir a la primera:** ve la pantalla roja y siente la vibración; se intenta cada segundo. En cuanto sube, el reproductor ya se oye, y el de respaldo se vuelve a poner para que Android lo toque.
- **Despliega la barra mientras suena la de respaldo:** Android la corta y a los pocos segundos vuelve a sonar. La sirena normal no se corta, porque la toca la app.
- **Android cierra la app con la sirena sonando:** se calla. Si Android la revive, vuelve a sonar y al callarla el volumen es el de Ana. Si no la revive, vuelve al abrir la app o con el siguiente aviso.
- **El teléfono se reinicia con la sirena sonando:** al encender no suena hasta que el pánico se repita. El volumen vuelve al encender, o al abrir la app si es Android 17.
- **Dos pánicos, uno por el aviso de respaldo y otro por el reproductor:** suena uno, el reproductor. El otro queda en la barra y se puede abrir. Callar calla los dos, como hoy.
- **Ana calla la sirena desde la pantalla roja con el teléfono bloqueado, o lo atiende otro con la app cerrada:** el volumen vuelve antes de que se apague la sirena.
- **La prueba de "Probar los sonidos":** igual que un pánico real, con las dos reglas.

## Casos

`SirenaSiempreSuenaTest.kt` es nuevo. Cada prueba de C1 a C9, de C12 a C14 y de C19 a C24 tiene que salir en rojo con el código de hoy.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | El reproductor falla al arrancar: el aviso pasa al de respaldo, suena, vibra y cuenta como sirena; queda uno solo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C2 | El reproductor da error a la mitad: lo mismo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C3 | Después de C1 y de C2 el pánico se repite, o cuelgan, y el reproductor ya puede: suena él, el aviso vuelve al normal y no suenan los dos | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C4 | Android niega quedarse a la vista: la app no se cierra, sale el de respaldo y el servicio se apaga | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C5 | Falla el reproductor y no hay permiso de notificaciones, o su canal está apagado: se intenta cada 5 s, suena cuando puede y deja de intentar al callarla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C6 | «Alarma» en 0, en 3 y en el máximo: sube al máximo y vuelve al suyo por cada forma de callarla: atender, solo callar, lo atiende otro, se cierra, Android apaga el servicio | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C7 | La persona baja el volumen mientras suena: en 1 s está al máximo; al callar, aunque lo haya tocado un instante antes, vuelve al de antes de la sirena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C8 | Dos pánicos, o uno que se repite: vuelve al volumen de antes del primero | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C9 | La de respaldo, por la puerta del servicio negado: sube antes de sonar, y se devuelve al callarla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C10 | Roja timbrando, entra la sirena y la callan antes del minuto: baja al de la roja, y al terminar la roja al de la persona | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C11 | La roja termina mientras suena la sirena: el volumen sigue al máximo, y al callarla vuelve al de antes de la roja | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C12 | Android cierra la app con la sirena sonando. Si la revive y la callan, vuelve al de la persona. Si no, vuelve al abrir la app; si entretanto ella lo movió, queda el de ella | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C13 | Cambia de salida mientras suena: las dos vuelven a lo suyo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C14 | Android no hace caso al subir: se intenta cada segundo y lo guardado no se pierde | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C15 | «No molestar» en silencio total: el volumen no se toca | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C16 | El aviso de respaldo no se mueve al aparecer o irse la pantalla roja, y vuelve a sonar si lo deslizan | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicNoticeTest.kt` |
| C17 | Solo `AlertSound.kt` mueve el volumen; `cannotRing` es la única que pone la de respaldo; la sirena no tiene `catch` vacíos | `test/un_solo_dueno_del_sonido_test.dart` |
| C18 | La roja sola sigue igual: todas las pruebas de `AlertVolumeTest.kt` pasan sin cambiar lo que exigen | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C19 | El teléfono se reinicia, o la app se actualiza, con el volumen subido: vuelve al de la persona; si Android no hace caso, lo guardado sigue y vuelve al abrir la app; si ella lo movió, queda el de ella | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C20 | Android no hace caso al devolver: el servicio sigue callado hasta 10 s, no cuenta como sirena, lo intenta cada segundo y se apaga al lograrlo; si no lo logra, lo guardado queda y vuelve con el siguiente aviso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C21 | Callan desde `PanicAnswerService` y desde el aviso de que lo atiende otro: el volumen se devuelve antes de apagar el servicio, en ese orden | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C22 | Respaldo con «Alarma» en cero y Android sordo a la primera: cuando sube, el aviso se vuelve a poner una vez | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C23 | El respaldo está puesto y nada suena como alarma (barra desplegada): se vuelve a poner, no más de una vez cada 10 s; en una llamada no; callada, no | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C24 | Ni reproductor ni respaldo: no cuenta como sirena; una roja que llega sale por su canal con su volumen, y al terminar el teléfono sigue vibrando por el pánico | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C25 | Un pánico suena por el respaldo sin servicio y entra otro con el reproductor: queda una sola sirena, los dos avisos a la vista, y callar calla todo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C26 | Android niega los dos servicios: el reloj de la app sube, vuelve a mirar y devuelve; al aparecer la pantalla roja se mira en el acto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |
| C27 | `canRing` dice que no sin permiso, con el canal apagado, sin sonido o de importancia baja, y en silencio total; la roja y el respaldo le preguntan a ella | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaSiempreSuenaTest.kt` |

**Lo que ninguna prueba automática puede decir** es si se oye. En el Redmi, en Seguridad Guatemala y con rol de supervisor: «Alarma» en 3, un pánico real bloqueado, bajar el volumen con los botones, callarla y ver que quedó en 3. Repetir con «Alarma» en cero y con audífonos. La falla del reproductor no se puede provocar en un teléfono normal: se prueba en el emulador con una versión de prueba que lo haga fallar, y ahí se ve que el aviso de respaldo sale y suena, que con «Alarma» en cero suena al subir, y que vuelve a sonar después de desplegar la barra (los simulados no reproducen ninguna de las dos). También se mira ahí que Android conteste bien qué suena como alarma; si en el Redmi contesta mal, esa parte no se publica y se rediseña. Devolver el volumen en Android 17 se mira en un emulador con esa versión y `adb shell cmd audio set-enable-hardening enable`, y en un teléfono cuando haya uno.

## Reglas que toca y su prueba

| Regla | Prueba |
|---|---|
| Base 29, el pánico suena con la sirena | C1 a C5, C9, C22 a C27 |
| Base 29, la roja timbra como una llamada | C10, C18 |
| Contrato de alertas, sección 6: "SOLO CALLAR" calla solo ese teléfono; atender calla | C6, C7, C21, C23 |
| Base 12, tiempos del pánico | No se toca nada de la base ni del servidor |

## Decidido por Claude

- La sirena vuelve a subir si le bajan el volumen. Las notas del proyecto lo atribuyen a Isaac ("no se silencia con volumen, solo atendiendo") sin mensaje: se le muestra antes de fusionar. No cambia quién puede, a quién le suena ni quién responde.
- Los 10 segundos para volver a poner el aviso de respaldo y para insistir en devolver el volumen: no cambia quién puede, a quién le suena ni quién responde.
- Mientras nada puede sonar por el pánico, las rojas y naranjas suenan con lo suyo: no cambia quién puede, a quién le suena ni quién responde.
- El intento cada 5 segundos cuando tampoco puede sonar el respaldo: no cambia quién puede, a quién le suena ni quién responde.
- Con audífonos la sirena sigue al máximo, como hoy: no cambia quién puede, a quién le suena ni quién responde.

## Aparte, no entra aquí

- El despertador de la ronda usa «Alarma» sin subirla (tablero). Con esto bastará con darle su renglón en la tabla de la regla 1.
- «No molestar» en silencio total: Android calla la sirena. Es la falla 78 del tablero.
- Quien tiene su propio SOS abierto y está escondido: hoy puede bajar con los botones la sirena de otro pánico, y con esto ya no; le queda callarla. Ninguna regla dice si ahí la sirena debe solo vibrar (la decisión del 26 de diciembre habló de rojas y naranjas). Es de Isaac y va en su propio cambio.
- La administración no se entera de que un teléfono tuvo que usar el respaldo: sería un aviso nuevo.
- Al apuntar la app a Android 17 (nivel 37) habrá que pedir el permiso de alarma exacta para que la sirena suene desde el fondo. Ya está escrito en `docs/disenos/la-roja-se-oye-con-la-alarma-baja.md`.
