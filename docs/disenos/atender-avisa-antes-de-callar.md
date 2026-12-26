# Diseño: atender avisa antes de callar

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Carlos (monitoreo), Pedro (compañero del sitio).

## Causa raíz

**El teléfono calla la sirena al tocar, y avisar queda para después.** Medido el 26 de diciembre en un teléfono real bloqueado: "ATENDER: VOY EN CAMINO" calló la sirena en un segundo, y casi tres minutos después la base seguía sin nadie atendiendo. Ana cree que ya respondió, y a Beto nadie le dice que va ayuda.

Nace en el teléfono, por dos cosas juntas:

1. **El orden está al revés.** `PanicAlarmActivity.attend`, `voy` y `stopAndOpen` empiezan por `PanicAlarm.stopAll`. Dentro de la app pasa igual: `_attend` de `lib/panic/panic.dart` calla las dos sirenas antes de llamar al servidor, y si falla no las vuelve a encender en el teléfono.
2. **La pantalla roja no tiene cómo avisar.** Le pasa el encargo a la app de Flutter, que con el teléfono bloqueado no abre. La pantalla roja no tiene sesión ni ninguna otra manera de decirle al servidor quién contestó.

Visto el mismo día al abrir la app: la sirena calló, la base estaba lenta y `attend_panic` contestó error 500 a los 11 segundos. Nadie quedó atendiendo hasta que la persona tocó otra vez, 45 segundos después, y el mensaje salió en inglés.

De la misma causa salen: "VOY" del compañero, que bloqueado tampoco llega; "ABRIR LA APP", que calla sin que nadie haya respondido; y el teléfono que sigue mudo cuando atender falla por falta de señal.

**Ampliación (26 de diciembre): la sirena de respaldo quedó con el sonido de una alerta.** Es la que suena cuando Android no deja arrancar la sirena. Se vio en la configuración de un teléfono recién actualizado; no se ha oído. Causa: `PanicAlarm.ensureChannels` guarda el sonido del canal `panic_alarm_fallback` por el número del archivo (`R.raw.siren`). Ese número cambia al agregar sonidos, como hizo el PR 280, y Android guarda el del día en que se creó el canal y no deja cambiarlo. Un pánico sonaría como una alerta de trabajo. Los otros canales no lo tienen: las alertas ya guardan el sonido por nombre, la ronda usa el del sistema y la sirena normal abre el archivo en el momento.

## Función dueña de la regla

- `public.attend_panic`
- `public.panic_coming`
- `private.panic_answer_key`
- `private.has_live_phone`
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswer.kt`
- `lib/panic/panic_answer.dart`
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt` (qué dirección lleva un sonido nuestro en un canal)

## Cómo decide

- **Quién puede atender y qué pasa al atender:** `public.attend_panic`, como hoy y sin tocarla. "Voy" de un compañero: `public.panic_coming`, igual. La puerta nueva no repite ninguna de sus reglas: las llama.
- **Quién contesta desde una pantalla bloqueada:** la alarma trae una llave, `answer_key`, que hace `private.panic_answer_key(pánico, persona)`. Es la persona más una firma con un secreto que solo está en la base. Sirve para una cosa: que **esa** persona diga "voy" en **ese** pánico. No lee nada, no marca llegada y no cierra.
- **La puerta:** `public.panic_answer(pánico, llave, respuesta)`. Comprueba la firma, que la cuenta siga activa y `private.has_live_phone(persona)`: un teléfono con la sesión abierta. Una página web abierta no cuenta. Después hace, solo dentro de esa llamada, lo mismo que hace Supabase con una sesión: dice quién pregunta (`request.jwt.claims`), llama a `attend_panic` o a `panic_coming` y lo deja como estaba. Así valen los mismos permisos, disparadores y mensajes de siempre. Llave falsa, de otro pánico o de otra persona: rechazada, sin decir cuál.
- **Qué contesta:** `registrado` (con el nombre de quien pidió auxilio y si la persona va o atiende a distancia), `otro` (con el nombre de quien lo atiende) o `cerrado`.
- **Qué es un rechazo y qué es una falla:** rechazo es solo el código 42501 ("no autorizado"). Se enseña siempre una frase nuestra, nunca el texto del servidor, porque Postgres usa ese mismo código para errores suyos en inglés. Todo lo demás, como un error 500 o la base que corta por lenta, es una falla y se reintenta. Lo decide `lib/panic/panic_answer.dart` en la app y en la web, también para la cola de `PanicVoy`, que hoy toma un 500 como rechazo y pierde el "Voy"; en la pantalla roja, `PanicAnswer.kt`, con la misma lista de casos de `test/fixtures/panico_respuesta_frases.txt`.
- **Cuándo se calla el teléfono:** solo por una respuesta del servidor, `registrado`, `otro` o `cerrado`, o porque la persona tocó un botón que dice que calla: "SOLO CALLAR ESTE TELÉFONO", "DETENER", "LLAMAR" y, dentro de la app, "VER CASO Y MÁS OPCIONES" y "LLAMÉ Y ES FALSA ALARMA". Esos dos siguen callando como hoy, porque hay que poder leer el caso y escribir la nota, y ahora la pantalla lo dice. Ninguno de esos botones cuenta como atender. Sin respuesta, con error o con rechazo, **sigue sonando**. En la pantalla roja lo decide `PanicAnswer.kt`; dentro de la app y en la web, `lib/panic/panic_answer.dart`. Es la misma regla en los dos lados y la misma lista de frases las compara (`test/fixtures/panico_respuesta_frases.txt`), como ya se hace con las palabras del SMS.
- **Cuánto espera:** hasta 25 segundos desde el toque, con la sirena sonando, en la pantalla roja, dentro de la app y en la web. `panic_answer` lleva su propio plazo de 8 segundos (sin él serían 3), el mismo que tiene quien entra con sesión. El teléfono espera 10 por intento, más que la base, para que un intento no haga fila detrás del anterior. Si un intento contesta con error, repite a los 2 segundos. No empieza uno nuevo si le quedan menos de 10. Repetir es seguro: a quien ya quedó atendiendo, `attend_panic` le contesta que sí.
- **Qué dice si no hubo confirmación.** Que el teléfono se rinda no cancela lo que ya llegó a la base, así que hay tres finales distintos:
  - *No salió:* ningún intento logró conectarse. Dice que no se registró.
  - *Falló:* todos los que salieron volvieron con un error de la base, que deshace lo hecho. Dice que no se registró.
  - *Sin respuesta:* al menos uno salió y no volvió, o volvió un error que no es de la base. Dice que puede que haya quedado o que no, y que REINTENTAR lo confirma. Si había quedado, REINTENTAR contesta `registrado`.
- **Sin internet:** siempre se intenta una vez, aunque Android diga que no hay, porque en algunas redes se equivoca. Si no conecta y Android dice que no hay internet, lo dice de una vez sin esperar los 25 segundos. Después de rendirse, el teléfono no manda nada por su cuenta.
- **El aviso no depende de la pantalla ni de la sirena:** corre en `PanicAnswerService`, un servicio corto de Android que arranca con el toque y dura lo que el aviso. Así sigue si Ana aprieta el botón de encender, sale, llama o calla, y también si el teléfono no dejó arrancar la sirena. Muestra la notificación "Avisando que usted va…".
- **Dónde se lee el resultado:** en la pantalla roja si sigue abierta. Si no, en la notificación, que queda puesta: si se registró, lo dice sin sonido; si no, suena como aviso normal y al tocarla vuelve la pantalla roja con REINTENTAR. Si Ana ya había callado o está llamando, la sirena no se le enciende encima; como el pánico sigue sin atender, le vuelve a sonar en la repetición de siempre.
- **Si vuelve a sonar con un aviso en camino,** el aviso sigue y su respuesta vale también para esa vez: dura 25 segundos y un "voy" vale 10 minutos, así que nunca es de una vez vieja. Sin aviso en camino, cada vez que suena la pantalla empieza de cero.
- **La dirección del servidor:** la app la deja en el teléfono al abrirse, con cualquier rol (`PanicLaneStore`, donde ya la deja el guarda). No es secreta. La llave no se guarda: vive en la alarma que está sonando.
- **Qué texto le toca a cada quien antes de que el servidor conteste:** la alarma trae el rol de quien la recibe (`answer_role`); lo pone `private.panic_ring`. Es solo para el texto.
- **"ABRIR LA APP" no es una respuesta:** abre la app y la sirena sigue hasta que atienda o calle. La pantalla roja se cierra cuando el teléfono de verdad se desbloqueó; si Ana cancela la huella, sigue ahí.
- **"VOY" del compañero:** su pantalla roja tendrá también "ABRIR LA APP", que hoy no tiene. Si su "Voy" no quedó y la abre, pasa a `PanicVoy`, que lo guarda y lo manda al volver la señal, como hoy. Atender no tiene cola, tampoco hoy: decirle a Beto que Ana va, media hora después, sería falso.

- **Con qué dirección se guarda un sonido nuestro en un canal:** siempre por nombre de archivo, y lo arma una sola función de `AlertSound.kt`, la que ya usan la roja y la naranja; `PanicAlarm.kt` pasa a pedírsela. El respaldo estrena canal, `panic_alarm_fallback_v2`, y el viejo se borra al abrir la app o cuando llega la alarma, antes de sonar: así se corrige solo en los teléfonos que ya lo tienen mal. Conserva volumen de alarma, vibración y permiso de sonar en "No molestar".

## Qué se borra

- El orden "callar y después abrir" de `attend`, `voy` y `stopAndOpen` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmActivity.kt`.
- El encargo `panic_attend`: `_attendNotice` en `lib/panic/panic.dart`, que atendía a destiempo al abrir la app. La pantalla roja ya no lo manda.
- La regla propia de `lib/panic/panic_voy.dart` que toma cualquier error del servidor como rechazo.
- El silencio antes de tiempo de `_attend` en `lib/panic/panic.dart`.
- El canal `panic_alarm_fallback` y su sonido guardado por número.

## Qué más cambia

- `private.panic_answer_secret` (tabla nueva, una fila): el secreto, creado al azar en la migración. Sin permiso para nadie. Va en `ci/anonimizar-reglas.tsv` como `secret`: a staging llega disfrazado, nunca el de la real.
- `private.panic_answer_key` (nueva): sin permiso para nadie más que la base; se le quita a `authenticated`, `anon` y `service_role`, que lo reciben al nacer.
- `private.has_live_phone` (nueva): sale de `private.can_hear`, que pasa a llamarla sin cambiar su resultado.
- `public.audit_log`: cada respuesta desde la pantalla bloqueada queda como `panic_answer_locked`, con la persona y el pánico, para aclarar un "yo no lo toqué".
- `public.panic_answer` (nueva): la puerta. La puede llamar `anon`, porque la llave es el permiso, igual que `panic_lane` y `panic_position_key`.
- `private.panic_ring`: agrega `answer_key` y `answer_role` a cada alarma de pánico. Si no se puede calcular, la alarma sale igual, sin ella. No cambia a quién le suena, cuándo ni qué dice.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt`: pasa la llave y el número de vez a la pantalla roja.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt`, `PanicLaneStore.kt` y `lib/push/native_alarm.dart`: dejar la dirección del servidor en el teléfono.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswerService.kt` (nuevo) y su línea en `AndroidManifest.xml`.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneNet.kt`: acepta otro tiempo de espera y dice si el envío llegó a salir. Lo del SOS del guarda queda igual.
- `supabase/tests/una_regla_un_dueno.sql`: solo `private.panic_answer_key` lee el secreto, y solo `public.panic_answer` y `private.panic_ring` la llaman.
- `android/app/src/main/res/raw/keep.xml`: la sirena también se pide por nombre; sin esto la compilación podría quitarla.
- `docs/alertas-y-panico.md` (fila "Voy en camino") y `docs/mapa-de-pantallas.md`.

**No cambia:** quién puede atender, a quién le suena, cada cuánto se repite, la escalera, "Llegué" ni quién cierra. `send-push` tampoco: ya manda todos los datos de la alarma.

**Dónde queda la llave:** en la fila del aviso (`push_outbox`), que nadie lee con la app salvo la página web de esa misma persona, que ya puede atender con su sesión. Cuando el caso se cierra, no sirve.

**Publicar:** migración y después APK. Un APK viejo ignora la llave y se comporta como hoy. La migración solo agrega, y cambia el texto de `private.panic_ring` sin tomar tablas en uso.

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Quien toca ATENDER | Mientras avisa, con la sirena sonando | "AVISANDO QUE USTED VA… La sirena se calla cuando quede registrado." Monitoreo: "AVISANDO QUE USTED LO ATIENDE…" |
| Ana, administrador | Quedó | "QUEDÓ REGISTRADO: USTED VA. A Beto se le avisa. Al llegar, abra la app y marque «Llegué»." Botones "ABRIR LA APP" y "LLAMAR" |
| Carlos | Quedó | "QUEDÓ REGISTRADO: USTED LO ATIENDE A DISTANCIA. A Beto se le avisa. Abra la app para seguir el caso." |
| Pedro | Quedó | "QUEDÓ REGISTRADO: USTED VA. Su supervisor y la central ya lo saben. El aviso a ellos no se detiene." |
| Todos | Ya lo atiende otra persona | "Ya lo atiende Carlos. La sirena se calló aquí." |
| Todos | Ya se cerró | "Este pánico ya se cerró. La sirena se calló aquí." |
| Todos | Falló: la base contestó con error | "No se pudo registrar que usted va: el sistema no responde. Toque REINTENTAR o llame al sitio." |
| Todos | Sin respuesta | "No hubo respuesta: puede que haya quedado registrado que usted va, o que no. Toque REINTENTAR para confirmarlo, o llame al sitio." |
| Todos | Sin internet | "No se pudo registrar que usted va: este teléfono no tiene internet. Active los datos o el Wi-Fi y toque REINTENTAR, o llame al sitio." |
| Todos | El servidor lo rechaza | "Usted no puede atender este pánico: lo envió usted, o cambió su sitio o su cuenta. Llame a la central o a la administración." |
| Todos | La alarma llegó sin llave o la app no se ha abierto desde que se actualizó | "No se pudo registrar que usted va desde esta pantalla. Toque ABRIR LA APP y atiéndalo ahí." |
| Todos | Es la prueba de sonido | "Era una prueba: la alarma de pánico funciona en este teléfono." |
| Todos | Notificación mientras avisa, si salió de la pantalla | "Avisando que usted va… Todavía no está registrado." |
| Todos | Notificación, no quedó o sin respuesta | La misma frase de la pantalla. Al tocarla vuelve la pantalla roja con REINTENTAR |
| Pedro | No quedó, debajo de REINTENTAR | "También puede tocar ABRIR LA APP: su «Voy» se guarda y se manda solo cuando vuelva la señal." |
| Dentro de la app | Debajo de "VER CASO Y MÁS OPCIONES" y de "LLAMÉ Y ES FALSA ALARMA" | "Calla la sirena en este teléfono, no atiende. Si nadie atiende, vuelve a sonar." |
| Todos | Debajo de "ABRIR LA APP" | "Abrir la app no calla la sirena: sigue hasta que atienda o la calle." |

Con un SOS sin sitio, "llame al sitio" dice "llame a la persona". Para Carlos, "que usted va" dice "que usted lo atiende". El PR 282 usa estas mismas frases y no escribe las suyas.

## Casos

"Base" es `supabase/tests/atender_avisa_antes.sql`, "Android" es `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` (Android simulado contra un servidor de verdad) y "App" es `test/atender_avisa_antes_test.dart`. Las tres son nuevas.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana, bloqueada, toca ATENDER: el servidor lo registra sin desbloquear, después se calla y ve "QUEDÓ REGISTRADO". Con el código de hoy esta prueba falla | Android; `supabase/tests/atender_avisa_antes.sql`; Redmi |
| C2 | Lo mismo con la llave: a Beto le llega "Ayuda en camino", el caso dice "Ana llega a las…", y a los demás se les calla, igual que si atendiera desde la app | `supabase/tests/atender_avisa_antes.sql` |
| C3 | Mientras avisa, la sirena sigue sonando | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C4 | Sin internet de verdad: lo intenta una vez, lo dice de inmediato, la sirena sigue y queda REINTENTAR | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C5 | La base recibe y no contesta: a los 25 s dice "No hubo respuesta: puede que…", sin afirmar que no quedó. La sirena sigue | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C6 | El primer intento entró pero la respuesta se perdió: el segundo contesta que sí; un solo "Ayuda en camino" a Beto y un solo renglón en el caso | `supabase/tests/atender_avisa_antes.sql` |
| C7 | Vuelve la señal después de decir que no quedó y Ana no toca nada: no se marca solo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C8 | El permiso de entrada de la app venció (más de una hora quieta): se registra igual, porque no lo usa | `supabase/tests/atender_avisa_antes.sql` |
| C9 | Ana cerró sesión o la dieron de baja con la alarma sonando: rechazado, y nada cambia en el pánico | `supabase/tests/atender_avisa_antes.sql` |
| C10 | Carlos atendió un segundo antes: "Ya lo atiende Carlos", se calla y no cambia quién atiende | `supabase/tests/atender_avisa_antes.sql` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C11 | El caso ya se cerró: lo dice, se calla y no toca el caso | `supabase/tests/atender_avisa_antes.sql` |
| C12 | Toca ATENDER dos veces seguidas: sale un solo aviso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C13 | La app estaba cerrada: igual que C1; la llave viene en la alarma | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C14 | Aprieta el botón de encender mientras avisa: el aviso sigue, y al volver ve el resultado | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C15 | Toca "ABRIR LA APP": la sirena sigue. Si cancela la huella, la pantalla roja sigue ahí | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y Redmi |
| C16 | Toca ATENDER y enseguida "SOLO CALLAR": se calla y el aviso sigue sin la sirena. Si quedó, la notificación lo dice. Si no, avisa y al tocarla sale REINTENTAR. Sin haber tocado ATENDER: se calla y no atiende, como hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C17 | Quedó registrado: la confirmación no se cierra sola cuando la sirena se calla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C18 | Ana no marca llegada y vuelve a sonar: la pantalla empieza de cero y puede volver a tocar ATENDER | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y `supabase/tests/atender_avisa_antes.sql` |
| C19 | Carlos (monitoreo) atiende bloqueado: queda "a distancia", nunca "va hacia usted" | `supabase/tests/atender_avisa_antes.sql` |
| C20 | Pedro toca VOY bloqueado: queda registrado y la escalera de los demás no se frena | `supabase/tests/atender_avisa_antes.sql` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C21 | Pedro toca VOY sin internet y abre la app: su "Voy" queda en la cola de siempre | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C22 | Llave falsa, de otro pánico o con la persona cambiada: rechazada con el mismo texto | `supabase/tests/atender_avisa_antes.sql` |
| C23 | Ana ya no es supervisora de ese sitio cuando toca: rechazada, con la regla de `attend_panic` y la frase nuestra, no la del servidor | `supabase/tests/atender_avisa_antes.sql` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C24 | Después de `panic_answer`, la misma conexión no queda hablando a nombre de Ana | `supabase/tests/atender_avisa_antes.sql` |
| C25 | Falta el secreto: la alarma les suena a todos, sin llave | `supabase/tests/atender_avisa_antes.sql` |
| C26 | Alarma sin llave, o app sin abrir desde que se actualizó: manda a abrir la app y la sirena sigue | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C27 | Dentro de la app o en la web, atender falla: la sirena no se calló nunca y se lee que no quedó | `test/atender_avisa_antes_test.dart` |
| C28 | Dentro de la app o en la web, atender queda: la sirena se calla con la respuesta. Mientras tanto el botón dice "AVISANDO…" y no se puede tocar otra vez | `test/atender_avisa_antes_test.dart` |
| C29 | Prueba de sonido: ATENDER y VOY dicen que era una prueba, callan y no llaman al servidor | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C30 | Las frases son las mismas en la pantalla roja y en la app; sin sitio no dicen "llame al sitio" | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y `test/atender_avisa_antes_test.dart` |
| C31 | Base lenta, pantalla roja: contesta error 500 a los pocos segundos. Se reintenta solo con la sirena sonando; si el segundo entra, queda registrado sin tocar otra vez | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C32 | Lo mismo dentro de la app y en la web. Si a los 25 s no entró: mensaje en español con REINTENTAR, sin el texto en inglés, y la sirena sigue | `test/atender_avisa_antes_test.dart` |
| C33 | Los registros entran en la base después del último intento: Ana leyó "puede que haya quedado", toca REINTENTAR y ve "QUEDÓ REGISTRADO", sin avisos repetidos | `supabase/tests/atender_avisa_antes.sql` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C34 | El caso está ocupado 5 segundos: la puerta espera y registra; no se corta a los 3 | `supabase/tests/dos_conexiones/atender_avisa_antes.sh` |
| C35 | Toca ATENDER y enseguida LLAMAR: marca el número, el aviso sigue y el resultado queda en la notificación | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y Redmi |
| C36 | Android no dejó arrancar el servicio de la sirena: ATENDER avisa igual | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C37 | Android dice que no hay internet pero la red sirve: queda registrado | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C38 | Dentro de la app, "VER CASO" y "FALSA ALARMA" callan, no atienden y la pantalla lo dice | `test/atender_avisa_antes_test.dart` |
| C39 | El "Voy" de Pedro recibe un error 500 dentro de la app: se guarda y se repite. Con 42501 no se repite | `test/atender_avisa_antes_test.dart` |
| C40 | Dentro de la app, el servidor no contesta: "puede que haya quedado", y REINTENTAR lo confirma | `test/atender_avisa_antes_test.dart` |
| C41 | Vuelve a sonar mientras un aviso sigue en camino: el aviso no se corta y su respuesta calla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C42 | Con una página web abierta y ningún teléfono con sesión, la llave no sirve; `can_hear` contesta lo mismo que antes | `supabase/tests/atender_avisa_antes.sql` |
| C43 | Lo contestado desde la pantalla bloqueada queda en la bitácora una sola vez; nadie con cuenta puede calcular la llave ni leer el secreto | `supabase/tests/atender_avisa_antes.sql` |
| C44 | Teléfono que ya tenía el canal viejo: al llegar un pánico con la sirena sin poder arrancar, el aviso sale por el canal nuevo, con la sirena por nombre y volumen de alarma, y el viejo ya no está | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C45 | Ningún canal de la app guarda un sonido nuestro por número: la prueba los crea todos y mira cada dirección, y busca en el código que nadie la arme fuera de `AlertSound.kt` | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |

## Decidido por Isaac

- Tocar ATENDER con el teléfono bloqueado no pide huella, aunque quien tenga ese teléfono en la mano pueda decir "voy" a nombre de su dueño. Marcar "Llegué" sí pide desbloquear. Eligió "Sí, sin huella" el 26 de diciembre; la tarjeta ponía de ejemplo a un supervisor.

## Decidido por Claude

- Lo mismo vale para monitoreo, administrador y "VOY" del compañero, que tienen la misma pantalla.
- "ABRIR LA APP" deja de callar la sirena.
- "VER CASO Y MÁS OPCIONES" y "LLAMÉ Y ES FALSA ALARMA" siguen callando, y ahora lo dicen.
- 25 segundos de espera como mucho, igual que el PR 282.
- "VOY" del compañero entra aquí, porque es la misma causa y la misma puerta.
- La sirena de respaldo entra aquí aunque su causa es otra: es la misma pantalla y el mismo APK, y esperar otro PR deja teléfonos con el sonido equivocado. Quien le había cambiado algo a ese canal en los ajustes de Android vuelve al valor normal.

## Aparte, no entra aquí

- "LLAMAR" sigue callando la sirena para poder hablar, sin atender el pánico. Queda anotado; a los 5 minutos vuelve a sonar.
- Si alguien baja el volumen con la sirena sonando, la repetición no lo vuelve a subir: lo decide `PanicAlarmService.startSiren`, que es otra función y otra causa. Queda en el tablero.
- Con dos pánicos sonando, callar uno calla los dos. Tiene su propio diseño pendiente.
- El diseño pendiente de "qué respondió cada quien" preveía una llave propia para anotar respuestas. Cuando se construya, usa esta.
