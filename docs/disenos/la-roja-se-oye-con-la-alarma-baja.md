# Diseño: la roja se oye aunque el volumen de «Alarma» esté bajo

Regla base 29: la roja timbra como una llamada, aunque el teléfono esté en silencio. No cambia a quién le suena, a los cuántos minutos ni quién responde.

**Estado: solo diseño. No se programa hasta tener probada la causa de lo que pasó el 26 de diciembre** (abajo, "Qué falta probar").

## Causa raíz
El 26 de diciembre, en el Redmi con la versión 1691, "Probar los sonidos" se oyó y las rojas reales no.

- **Comprobado:** el servidor mandó las seis rojas (4:05, 4:11, 4:14, 4:20, 4:26 y 4:31 PM) con su color, y Google las aceptó en segundos. La prueba y la alerta real entran por la misma función del teléfono (`GuardNotice.show`).
- **Falla que está en el código, sea o no la de ese día:** la roja suena por el volumen de «Alarma» tal como esté. Con el timbre en silencio suena, pero con «Alarma» baja casi no se oye, y en cero Android ni siquiera la toca. Nace en el teléfono, en `AlertSound`. La sirena de pánico sí sube ese volumen (`PanicAlarmService.maxVolume`).
- **Por qué no lo vio ninguna prueba:** miran canal, tono y duración; ninguna mira a qué volumen sale.
- **Lo mismo en otros avisos:** la naranja y el aviso corto usan el volumen de notificaciones, y ahí callar en silencio es lo decidido. El despertador de la ronda también usa «Alarma» sin subirla: va en otro PR.

**Qué falta probar.** Que ese día «Alarma» estaba baja. La roja de las 4:37 PM sí timbró, después de borrar los avisos de la barra y de pedirle a Isaac que subiera el volumen: dos cambios a la vez, así que todavía no separa la causa. Se sabe con "Probar los sonidos", Roja, y el teléfono bloqueado, con el volumen bajo y después alto. Si con «Alarma» alta la prueba se oye y la alerta real no, la causa es otra: se lee por cable el canal, el volumen y los permisos del canal, y este diseño se revisa antes de programar.

## Función dueña de la regla
- A qué volumen timbra una roja y cuándo se devuelve: `AlertSoundRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`

## Cómo decide
`AlertSoundRule` ya dice qué suena y cuánto dura. Se le agregan dos preguntas, sin Android, para poder probarlas:
- **¿Hay que subir?** Solo si la roja va a sonar (`Out.SOUND`), «Alarma» está por debajo del mínimo, no hay una llamada en curso y «No molestar» no está en silencio total. El mínimo es 80 % del máximo del teléfono, y 50 % con audífonos. Si ya está en el mínimo o más arriba, no se toca.
- **¿Hay que devolver?** Solo si el volumen sigue en el número que puso la app y no está sonando la sirena. Si la persona lo movió, manda la persona.

**Cómo lo hace `AlertSound`:**
1. Si no hay que subir, la roja sale como hoy.
2. Si hay que subir, el aviso se muestra ya, sin sonido, y se enciende `AlertVolumeService`. Ese servicio sube el volumen y le pide a `AlertSound` que la haga sonar. El orden importa: con «Alarma» en cero, Android decide no tocar el sonido en el momento de mostrar el aviso, y subir después no lo arregla.
3. Antes de subir guarda en el teléfono el volumen de la persona y el que puso. Si ya había uno guardado (otra roja), conserva el primero.
4. Mira cada segundo si la roja sigue sonando. Cuando termina su minuto, o la persona la toca, la quita, abre la app o abre esa alerta, devuelve el volumen y se apaga.
5. Si el teléfono cerró la app a la mitad, lo guardado sigue ahí: se devuelve al abrir la app o al llegar el siguiente aviso.

**Si Android no deja encender el servicio,** la roja suena enseguida con el volumen que haya, como hoy, y queda anotado en el registro del teléfono. Nunca se pierde el aviso ni se espera por el volumen.

**Por qué un servicio y no una línea en `AlertSound`.** Desde Android 17, una app sin pantalla a la vista no puede cambiar el volumen si no tiene un servicio visible, y Android la ignora sin decir nada ([Background audio hardening](https://developer.android.com/about/versions/17/changes/bg-audio)). El servicio corto de la naranja (`AlertWaitService`, `shortService`) no vale para eso; este es `specialUse`, con un permiso que la app ya tiene. Hoy la app apunta a Android 16 (nivel 36). **Al subir a 37 habrá que pedir además el permiso de alarma exacta**, y eso mismo le toca a la sirena de pánico.

**Por qué no tocar el sonido desde la app, como la sirena:** se perdería que Android la calle al tocar el aviso o bajar la barra, que es parte de "hasta que la vea".

**Mientras sube,** Android obliga a mostrar un aviso fijo y mudo: "Una alerta roja está timbrando. Al terminar, el volumen vuelve a como estaba."

## El timbre
Isaac oyó la roja en el Redmi y le suena "como teléfono viejo". Se cambia por el digital (muestra B), que él eligió el 26 de diciembre entre dos. No cambian la duración (un minuto), el ritmo (1 segundo suena, medio calla, igual que la vibración) ni el nombre del archivo. El canal busca el sonido por su nombre, así que el teléfono ya instalado usa el nuevo al actualizar, sin otro canal. No puede quedar más bajo que el de hoy: una prueba compara la fuerza de los dos.

## Qué se borra
- El aviso de la ventana de prueba que dice que la roja se calla con «Alarma» en cero, en `lib/push/native_alarm.dart`: deja de ser verdad.
- La onda del timbre viejo en `herramientas/sonidos_de_alerta.py`.

## Qué más cambia
- `AlertVolumeService` (nuevo) en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertVolumeService.kt`, y su renglón en `android/app/src/main/AndroidManifest.xml`. No decide nada: le pregunta a la dueña.
- `MainActivity.onCreate` devuelve un volumen que haya quedado guardado.
- `test/un_solo_dueno_del_sonido_test.dart` prohíbe también cambiar el volumen fuera de sus dueños.
- `docs/alertas-y-panico.md`: el renglón de la roja.
- Sin migración, sin función de servidor y sin permisos nuevos. **Necesita APK nuevo.** `PanicAlarm.kt` no se toca (lo cambia el PR 283).

## Qué cambia y para quién (rol)
- **Supervisor, monitoreo y administración con el APK:** la roja se oye aunque «Alarma» esté baja o en cero. En "Probar los sonidos" el texto queda: "Una roja sube sola el volumen de «Alarma» mientras timbra y después lo deja como estaba. Solo se calla si «No molestar» está en silencio total o bloquea las alarmas, si hay una llamada en curso o si usted apagó «Alerta roja» en los ajustes de la app."
- **Guarda:** nada; no recibe rojas.
- **Web:** nada.

## Qué pasa si
- **«Alarma» en cero:** se sube antes de sonar, suena y vuelve a cero.
- **«No molestar»:** en silencio total no se sube nada: Android calla todo y mover el volumen podría cambiarle ese modo a la persona. Si solo permite alarmas o prioridades, se sube y suena. Si la persona bloqueó también las alarmas, no suena: es un límite del teléfono, y el aviso queda en pantalla.
- **Audífonos conectados:** el mínimo baja a 50 %, para no lastimar el oído.
- **Llamada en curso:** no se sube el volumen, porque no es lo que la calla (abajo, "En plena llamada").
- **Hablando con una app que usa el micrófono:** lo mismo; subir «Alarma» no la haría sonar.
- **Dos rojas seguidas:** el volumen se sube una vez y vuelve al de la persona cuando termina la última.
- **La persona baja el volumen mientras timbra:** se respeta, no se vuelve a subir en ese timbre y no se le "devuelve" nada. La siguiente roja sí lo sube.
- **Entra un pánico mientras timbra:** la sirena sube al máximo como hoy y la app no se lo baja.
- **Tiene su propio SOS abierto:** la roja solo vibra y el volumen no se toca.
- **El canal "Alerta roja" está apagado en los ajustes:** no suena, y subir el volumen no lo arregla: no se sube.

## En plena llamada
Leído en el código de Android 16 ([avisos](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android16-release/services/core/java/com/android/server/notification/NotificationAttentionHelper.java), [audio](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android16-release/services/core/java/com/android/server/audio/AudioService.java)). HyperOS puede variar: sin comprobar en el Redmi.

| Situación | Naranja y roja hoy | Sirena de pánico |
|---|---|---|
| Llamada de teléfono, o de una app que se declara como llamada | Un pitido corto y bajo en lugar de su sonido, y **sin vibrar**. En silencio o vibración, ni el pitido | Suena y vibra también en la llamada, y al colgar vuelve a asomar |
| App que graba con el micrófono y pide el audio solo para ella | **Solo vibra**: Android no toca el sonido, tampoco el de la roja | La toca la app, no el aviso: esta regla de Android no la calla |

- **Al colgar no vuelven a sonar.** Android decide una sola vez, al mostrar el aviso. La roja se repite a los 5 minutos si nadie la atiende. La naranja no se le repite al supervisor: sube a monitoreo a los 16 minutos.
- **La naranja del 26 de diciembre:** salió a las 4:37:14 PM, 12 segundos después de una roja, así que le tocaba sonar cerca de las 4:38, con Isaac hablando con una app de voz. Vibró y no la oyó. Coincide con la segunda fila, pero no está probado: con el volumen de notificaciones en cero también vibraría sin sonar.

**Propuesta, sin decidir (cambia cuándo suena; necesita el sí de Isaac):** que en la llamada la naranja y la roja vibren sin meter sonido en la conversación, y que al colgar suenen una vez con su sonido, si la persona no las ha abierto ni quitado. No cambia a quién le suena ni los minutos de la escalera. Si dice que sí, se escriben aquí sus casos y su prueba antes de pedir la revisión.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Una roja real llega con «Alarma» en 1: sube a 80 % y suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C2 | Con «Alarma» en 0: primero sube y después sale por el canal que suena, en ese orden | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C3 | «Alarma» ya en 80 % o más: no se toca y no se enciende el servicio | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C4 | Pasa el minuto: el volumen vuelve al de la persona y el servicio se apaga | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C5 | La toca, la quita de la barra, abre la app o abre esa alerta: vuelve enseguida | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C6 | Dos rojas seguidas: vuelve al volumen de antes de la primera, al terminar la última | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C7 | La persona baja el volumen mientras timbra: queda como lo puso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C8 | Llamada en curso o «No molestar» en silencio total: no se sube | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C9 | Con audífonos: sube a 50 % | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C10 | Entra la sirena mientras timbra: al terminar la roja no se baja el volumen | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C11 | Naranja, aviso corto, roja con su SOS abierto o canal apagado: no se toca «Alarma» | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C12 | Android no deja encender el servicio, o no deja mover el volumen: la roja suena igual, con el que haya | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C13 | El teléfono cerró la app con el volumen subido: se devuelve al abrirla o con el siguiente aviso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C15 | El timbre nuevo dura 60 s, sigue el ritmo de la vibración y no suena más bajo que el de hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C14 | Ningún otro archivo cambia el volumen | `test/un_solo_dueno_del_sonido_test.dart` |

**Lo que ninguna prueba automática puede decir** es si se oye. Antes de darlo por hecho, en el Redmi, bloqueado y con «Alarma» en cero: una roja real de Seguridad Guatemala se oye, y al terminar «Alarma» sigue en cero. Después, con audífonos.

## Decidido por Claude
- El 80 % y el 50 % con audífonos. La sirena usa el máximo; la roja queda un poco abajo para que se distingan.
- Durante una llamada no se sube.
