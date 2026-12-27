# Diseño: la roja se oye con «Alarma» baja, y lo que llega en una llamada suena al colgar

Regla base 29: la roja timbra como una llamada, aunque el teléfono esté en silencio. No cambia a quién le suena, a los cuántos minutos ni quién responde.

**Estado: solo diseño, listo para revisión.** Que «Alarma» estuviera baja el 26 de diciembre es la causa **probable, no probada**. El hueco existe en el código sea o no la de ese día, y por eso se corrige.

## Causa raíz
El 26 de diciembre, en el Redmi con la versión 1691, "Probar los sonidos" se oyó y las rojas reales no.

- **Comprobado:** el servidor mandó las seis rojas (4:05, 4:11, 4:14, 4:20, 4:26 y 4:31 PM) con su color, y Google las aceptó en segundos. La prueba y la alerta real entran por la misma función del teléfono (`GuardNotice.show`).
- **Falla que está en el código, sea o no la de ese día:** la roja suena por el volumen de «Alarma» tal como esté. Con el timbre en silencio suena, pero con «Alarma» baja casi no se oye, y en cero Android ni siquiera la toca. Nace en el teléfono, en `AlertSound`. La sirena de pánico sí sube ese volumen (`PanicAlarmService.maxVolume`).
- **Segunda falla, de la misma dueña:** desde Android 15 el teléfono baja solo los avisos seguidos de una misma app ([código](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android16-release/services/core/java/com/android/server/notification/NotificationAttentionHelper.java), "cooldown"). De fábrica: si otro aviso de la app sonó hace menos de 60 segundos, el siguiente suena y vibra al 30 %; si después llega otro a menos de 10 segundos, sale mudo. Se libran los de categoría alarma, y los nuestros van como recordatorio (`GuardNotice`) o, el de "Su SOS NO ha salido", como servicio (`PanicTrackService`).
- **Por qué no lo vio ninguna prueba:** miran canal, tono y duración; ninguna mira a qué volumen sale ni con qué categoría.
- **Lo mismo en otros avisos:** la naranja y el aviso corto usan el volumen de notificaciones, y ahí callar en silencio es lo decidido. El despertador de la ronda también usa «Alarma» sin subirla: va en otro PR.

**Qué es probable y qué no se sabe.** Isaac escribió "Creo que estaba en sonido bajo" y las rojas siguientes, de las 4:37 y las 4:43 PM, sí timbraron. Antes de la primera se le pidió subir el volumen y borrar los avisos de la barra, y no consta cuál de las dos hizo. Hay otras dos explicaciones posibles. Una, que el teléfono no vuelva a sonar cuando la alerta se repite sobre un aviso que sigue en la barra: nuestro código no lo pide, y la prueba C7 de `AlertSoundTest` cubre esa repetición. Otra, que Android bajara los avisos seguidos: las rojas iban cada 3 a 6 minutos, así que con los valores de fábrica no les tocaba, pero HyperOS puede usar otros.

**Cómo se sabrá.** Al probar en el Redmi, la misma roja se deja repetir sin borrar su aviso, con «Alarma» baja, y antes se mira si el teléfono tiene encendida la reducción gradual de avisos. Si no se oye, este diseño no alcanza: se lee por cable el canal, el volumen y los permisos, y se abre su propio diseño.

## Función dueña de la regla
- A qué volumen timbra una roja y cuándo se devuelve: `AlertSoundRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`
- Con qué categoría sale cada tono: `AlertSoundRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`. Hoy la escriben `GuardNotice` y, para "Su SOS NO ha salido", `PanicTrackService`; los dos dejan de hacerlo.
- Qué hace un aviso que llega en una llamada y cuándo suena: `AlertSoundRule` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`

## Cómo decide
`AlertSoundRule` ya dice qué suena y cuánto dura. Se le agregan estas preguntas, sin Android, para poder probarlas:
- **¿Hay que subir?** Solo si la roja va a sonar (`Out.SOUND`), «Alarma» está por debajo del mínimo y «No molestar» no está en silencio total. El mínimo es 80 % del máximo del teléfono, y 50 % con audífonos. Si ya está en el mínimo o más arriba, no se toca.
- **¿Con qué categoría sale?** Desde Android 8, la roja y "Su SOS NO ha salido" salen como alarma: así Android no los baja ni los calla por venir seguidos. El del SOS no se salta «No molestar», porque la dueña solo lo hace sonar si está apagado; si no, vibra directo. La naranja y el corto siguen como hoy: como alarma, la naranja sí se lo saltaría.
- **En Android 7 todos siguen como hoy.** Ahí no hay canales y `PanicAlarm.isAlarm` reconoce la sirena por la categoría alarma: una roja en la barra contaría como sirena, callaría lo que llegue después, se borraría al callar un pánico y dejaría el volumen sin devolver. No se pierde nada: Android baja los avisos seguidos solo desde la versión 15.
- **¿Hay que devolver?** Solo si el volumen sigue en el número que puso la app y no está sonando la sirena. Si la persona lo movió, manda la persona.

**Cómo lo hace `AlertSound`.** La roja sale siempre de una vez por su canal, nunca callada a la espera de otro:
1. Si hay que subir, guarda en el teléfono el volumen de la persona y el que va a poner, sube directo y vuelve a leer el volumen. Si ya había uno guardado (otra roja), conserva el primero.
2. La roja suena en ese momento, con el volumen que haya.
3. Si hubo que subir, enciende `AlertSoundService`. Si la lectura dice que Android no hizo caso, el servicio sube otra vez, ya con permiso, y la roja que está sonando se oye más fuerte. Solo si el volumen estaba en cero, y por eso Android no la tocó, le pide a `AlertSound` que la haga sonar una vez más.
4. El servicio mira cada segundo si la roja sigue sonando. Cuando termina su minuto, o la persona la toca, la quita, abre la app o abre esa alerta, devuelve el volumen y se apaga.
5. Si el teléfono cerró la app a la mitad, lo guardado sigue ahí: se devuelve al abrir la app o al llegar el siguiente aviso.

**Si el servicio falla** (Android no lo deja encender, lo acepta y falla al arrancar, o nunca llega), la roja ya sonó, como mínimo igual que hoy. El volumen lo devuelve un reloj de la app al terminar el minuto; si la app se cerró, el punto 5. Queda anotado en el registro del teléfono.

**Por qué un servicio y no una línea en `AlertSound`.** Desde Android 17, una app sin pantalla a la vista no puede cambiar el volumen si no tiene un servicio visible, y Android la ignora sin decir nada ([Background audio hardening](https://developer.android.com/about/versions/17/changes/bg-audio)). El servicio corto de la naranja (`AlertWaitService`, `shortService`) no vale para eso ni para esperar una llamada, porque Android lo corta a los 3 minutos. Se reemplaza por este, `specialUse`, con un permiso que la app ya tiene. Queda un solo servicio para esperar y para el volumen. Hoy la app apunta a Android 16 (nivel 36). **Al subir a 37 habrá que pedir además el permiso de alarma exacta**, y eso mismo le toca a la sirena de pánico.

**Por qué no tocar el sonido desde la app, como la sirena:** se perdería que Android la calle al tocar el aviso o bajar la barra, que es parte de "hasta que la vea".

**Mientras timbra,** Android obliga a mostrar un aviso fijo y mudo: "Una alerta roja está timbrando. Al terminar, el volumen vuelve a como estaba."

## El timbre
Isaac oyó la roja en el Redmi y le suena "como teléfono viejo". Se cambia por el digital (muestra B), que él eligió el 26 de diciembre entre dos. No cambian la duración (un minuto), el ritmo (1 segundo suena, medio calla, igual que la vibración) ni el nombre del archivo. El canal busca el sonido por su nombre, así que el teléfono ya instalado usa el nuevo al actualizar, sin otro canal. No puede quedar más bajo que el de hoy: una prueba compara la fuerza de los dos.

## Qué se borra
- `AlertWaitService` completo y su renglón del manifiesto. La espera de la naranja a la roja pasa a `AlertSoundService` con la misma regla y el mismo tope, y sus pruebas siguen en `AlertWaitTest.kt`.
- `setCategory` en `GuardNotice`, y el que `PanicTrackService` le pone a "Su SOS NO ha salido". El aviso fijo del seguimiento conserva el suyo.
- El aviso de la ventana de prueba que dice que la roja se calla con «Alarma» en cero, en `lib/push/native_alarm.dart`: deja de ser verdad.
- La onda del timbre viejo en `herramientas/sonidos_de_alerta.py`.

## Qué más cambia
- `AlertSoundService` (nuevo) en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSoundService.kt`, y su renglón en `android/app/src/main/AndroidManifest.xml`. No decide nada: le pregunta a la dueña.
- `MainActivity.onCreate` devuelve un volumen que haya quedado guardado.
- `test/un_solo_dueno_del_sonido_test.dart` prohíbe también cambiar el volumen fuera de sus dueños.
- `docs/alertas-y-panico.md`: el renglón de la roja.
- Sin migración, sin función de servidor y sin permisos nuevos. **Necesita APK nuevo.** `PanicAlarm.kt` no se toca.

## Qué cambia y para quién (rol)
- **Supervisor, monitoreo y administración con el APK:** la roja se oye aunque «Alarma» esté baja o en cero. En "Probar los sonidos" el texto queda: "Una roja sube sola el volumen de «Alarma» mientras timbra y después lo deja como estaba. Solo se calla si «No molestar» está en silencio total o bloquea las alarmas, o si usted apagó «Alerta roja» en los ajustes de la app. En una llamada vibra y suena al colgar."
- **Los mismos tres, en una llamada:** la naranja y la roja vibran 10 segundos y suenan una vez al colgar. Mientras esperan, el aviso fijo y mudo dice: "Le llegó una alerta durante la llamada. Sonará al colgar."
- **Guarda:** nada; no recibe rojas.
- **Web:** nada.

## Qué pasa si
- **«Alarma» en cero:** se sube antes de sonar, suena y vuelve a cero.
- **«No molestar»:** en silencio total no se sube nada: Android calla todo y mover el volumen podría cambiarle ese modo a la persona. Si solo permite alarmas o prioridades, se sube y suena. Si la persona bloqueó también las alarmas, no suena: es un límite del teléfono, y el aviso queda en pantalla.
- **Audífonos conectados:** el mínimo baja a 50 %, para no lastimar el oído.
- **Conecta o quita los audífonos mientras timbra:** Android guarda un volumen por cada salida, y la app también. En la salida nueva se vuelve a preguntar si hay que subir. Cada una se devuelve cuando es la que está en uso; la que ya no está queda guardada y se devuelve al volver a usarla, al abrir la app o con el siguiente aviso.
- **Dos rojas en menos de un minuto:** las dos suenan completas, porque van como alarma.
- **Una naranja que esperaba a la roja:** suena 1 segundo después de que la roja termina, para que hayan pasado los 60 segundos y Android no la baje. Si la persona cortó la roja antes, puede salir al 30 %: está con el teléfono en la mano. Dos naranjas en menos de un minuto: la segunda sale más baja, como hoy.
- **Llamada en curso:** vibra y suena al colgar; el volumen se sube en ese momento (abajo, "En plena llamada").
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

**Decidido por Isaac el 26 de diciembre:** en la llamada solo vibra y al colgar suena una vez, si aún no la abrió ni la quitó. No cambia a quién le suena ni los minutos de la escalera.

**Cómo decide `AlertSoundRule`:**
- **Llamada** (el teléfono timbra, está en llamada, o una app se declara en llamada): el aviso se muestra ya, sin sonido, vibra 10 segundos como vibra el SOS y queda en espera. Es la misma espera que ya tiene la naranja con la roja, con otro motivo, y la suelta la misma función, `AlertSound.release`.
- **Micrófono en uso por otra app, sin llamada:** el aviso sale como hoy, porque muchas grabaciones no lo callan y retenerlo sería peor. Además queda en espera, y al soltar el micrófono suena una vez. Puede oírse dos veces; nunca se pierde. Si en el Redmi un asistente de voz tiene el micrófono siempre abierto, esta regla se quita antes de publicar: cada alerta sonaría dos veces.
- **Al terminar,** cada aviso se vuelve a preguntar como si llegara en ese momento: valen el SOS propio, la sirena, la ronda y el volumen mínimo de la roja.
- **Varias en espera:** suena la última roja, y después la última naranja, con la regla de siempre. Las demás quedan a la vista. El tope de casi 3 minutos de la naranja cuenta desde que colgó, no desde que llegó.
- **"Su SOS NO ha salido":** en la llamada vibra 10 segundos, igual que con el teléfono en silencio. Fuera de una llamada suena completo aunque otra alerta haya sonado hace unos segundos. Quien pidió auxilio no puede creer que salió.
- **Otra persona la atiende durante la llamada:** al colgar suena igual. El teléfono no se entera de que ya la tomaron; preguntárselo a la base dejaría la alerta muda si falla la señal. Suena de más, nunca de menos, y al abrirla ve quién la tiene.
- **Tope de 30 minutos.** Después queda en pantalla sin sonar: para entonces la roja se ha repetido y la naranja ya subió a monitoreo. El tope de la naranja que espera a una roja no cambia.
- **Si el servicio falla,** de cualquiera de las tres formas de arriba, el aviso ya está en pantalla y ya vibró. Si la falla se conoce, sale además como hoy, con el pitido.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Una roja real llega con «Alarma» en 1: sube a 80 % y suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C2 | Con «Alarma» en 0: primero sube y después sale por el canal que suena, en ese orden, sin esperar al servicio | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C3 | «Alarma» ya en 80 % o más: no se toca y no se enciende el servicio | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C4 | Pasa el minuto: el volumen vuelve al de la persona y el servicio se apaga | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C5 | La toca, la quita de la barra, abre la app o abre esa alerta: vuelve enseguida | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C6 | Dos rojas seguidas: vuelve al volumen de antes de la primera, al terminar la última | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C7 | La persona baja el volumen mientras timbra: queda como lo puso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C8 | «No molestar» en silencio total: no se sube | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C9 | Con audífonos: sube a 50 % | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C10 | Entra la sirena mientras timbra: al terminar la roja no se baja el volumen | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C11 | Naranja, aviso corto, roja con su SOS abierto o canal apagado: no se toca «Alarma» | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C12 | Android no deja encender el servicio: la roja ya sonó y el volumen se devuelve al terminar el minuto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C13 | El teléfono cerró la app con el volumen subido: se devuelve al abrirla o con el siguiente aviso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C15 | El timbre nuevo dura 60 s, sigue el ritmo de la vibración y no suena más bajo que el de hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C14 | Ningún otro archivo cambia el volumen | `test/un_solo_dueno_del_sonido_test.dart` |
| C16 | Llega una naranja o una roja en una llamada: se ve, vibra 10 s y no suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C17 | Cuelga: suena una vez con su sonido; la roja, con el volumen mínimo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C18 | La abrió o la quitó durante la llamada: al colgar no suena y el servicio se apaga | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C19 | Una roja y una naranja en la misma llamada: al colgar suena la roja y después la naranja | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C20 | La misma roja se repite durante la llamada: al colgar suena una vez, no dos | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C21 | Al colgar tiene su SOS abierto: solo vibra. Al colgar suena la sirena o la ronda: queda a la vista | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C22 | Otra app usa el micrófono: sale como hoy y suena otra vez al soltarlo, si no la abrió | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C23 | La llamada pasa de 30 minutos: queda en pantalla y el servicio se apaga | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C24 | El servicio no enciende, o falla al arrancar, en una llamada: el aviso está en pantalla, vibró y sale con el pitido de hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C25 | En una llamada, "Su SOS NO ha salido" vibra 10 s. Pánico, ronda y aviso corto: igual que hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C26 | Desde Android 8, la roja sale como alarma; la naranja y el corto, como recordatorio. Dos rojas en 30 s salen las dos como alarma | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C27 | La naranja que esperaba suena 1 s después del fin de la roja, no antes | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C28 | Android ignora la subida y «Alarma» no está en cero: la roja suena ya, y el servicio sube el volumen sin hacerla sonar dos veces | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C29 | Android ignora la subida y «Alarma» está en cero: el servicio sube y la hace sonar una vez | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C30 | El servicio se acepta y falla al arrancar, o nunca llega: la roja ya sonó y el volumen se devuelve | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C31 | Cambia la salida (audífonos) mientras timbra: cada una vuelve a su propio volumen | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C32 | Otra persona la atiende durante la llamada: al colgar suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C33 | Llamada de 20 minutos con una roja y una naranja: al colgar suena la roja y la naranja no se pierde por el tope | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertCallTest.kt` |
| C34 | Android 7: con una roja en la barra, `PanicAlarm.isAlarm` no la toma por sirena, el siguiente aviso suena, callar un pánico no la borra y el volumen se devuelve | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C35 | "Su SOS NO ha salido", 30 s después de otra alerta: sale como alarma y suena. El aviso fijo del seguimiento sigue como servicio | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |

**Lo que ninguna prueba automática puede decir** es si se oye. Antes de darlo por hecho, en el Redmi, bloqueado y con «Alarma» en cero: una roja real de Seguridad Guatemala se oye, y al terminar «Alarma» sigue en cero. Después, con audífonos. Y en una llamada de teléfono y hablando con la app de voz: una naranja vibra, y suena al colgar. Sin nadie hablando, se mira que una alerta no suene dos veces.

## Decidido por Claude
- El 80 % y el 50 % con audífonos. La sirena usa el máximo; la roja queda un poco abajo para que se distingan.
- El tope de 30 minutos y los 10 segundos de vibración en la llamada.
- Que una app con el micrófono cuente también: a Isaac le pasó con una app de voz y la tarjeta decía "hablando por teléfono".
- Si otra persona atiende la alerta durante la llamada, al colgar suena igual.
- Si el servicio falla y el teléfono cierra la app, «Alarma» puede quedar alta hasta que la persona abra la app o llegue otro aviso.
