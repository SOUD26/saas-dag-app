# Diseño: atender avisa antes de callar

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Carlos (monitoreo), Pedro (compañero del sitio).

## Causa raíz

**El teléfono calla la sirena al tocar, y avisar queda para después.** Medido el 26 de diciembre en un teléfono real bloqueado: "ATENDER: VOY EN CAMINO" calló la sirena en un segundo, y casi tres minutos después la base seguía sin nadie atendiendo. Ana cree que ya respondió, y a Beto nadie le dice que va ayuda.

Nace en el teléfono, por dos cosas juntas:

1. **El orden está al revés.** `PanicAlarmActivity.attend`, `voy` y `stopAndOpen` empiezan por `PanicAlarm.stopAll`. Dentro de la app pasa igual: `_attend` de `lib/panic/panic.dart` calla las dos sirenas antes de llamar al servidor, y si falla no las vuelve a encender en el teléfono.
2. **La pantalla roja no tiene cómo avisar.** Le pasa el encargo a la app de Flutter, que con el teléfono bloqueado no abre. La pantalla roja no tiene sesión ni ninguna otra manera de decirle al servidor quién contestó.

Visto el mismo día al abrir la app: la sirena calló, la base estaba lenta y `attend_panic` contestó error 500 a los 11 segundos. Nadie quedó atendiendo hasta que la persona tocó otra vez, 45 segundos después, y el mensaje salió en inglés.

De la misma causa salen: "VOY" del compañero, que bloqueado tampoco llega; "ABRIR LA APP", que calla sin que nadie haya respondido; y el teléfono que sigue mudo cuando atender falla por falta de señal.

## Función dueña de la regla

- `public.attend_panic`
- `public.panic_coming`
- `private.panic_answer_key`
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAnswer.kt`
- `lib/panic/panic_answer.dart`

## Cómo decide

- **Quién puede atender y qué pasa al atender:** `public.attend_panic`, como hoy y sin tocarla. "Voy" de un compañero: `public.panic_coming`, igual. La puerta nueva no repite ninguna de sus reglas: las llama.
- **Quién contesta desde una pantalla bloqueada:** la alarma trae una llave, `answer_key`, que hace `private.panic_answer_key(pánico, persona)`. Es la persona más una firma con un secreto que solo está en la base. Sirve para una cosa: que **esa** persona diga "voy" en **ese** pánico. No lee nada, no marca llegada y no cierra.
- **La puerta:** `public.panic_answer(pánico, llave, respuesta)`. Comprueba la firma y que la persona tenga la cuenta activa y todavía un teléfono con sesión viva, que es la condición con que se le mandó la alarma. Después hace, solo dentro de esa llamada, lo mismo que hace Supabase con una sesión: dice quién pregunta (`request.jwt.claims`), llama a `attend_panic` o a `panic_coming` y lo deja como estaba. Así valen los mismos permisos, disparadores y mensajes de siempre. Llave falsa, de otro pánico o de otra persona: rechazada, sin decir cuál.
- **Qué contesta:** `registrado` (con el nombre de quien pidió auxilio y si la persona va o atiende a distancia), `otro` (con el nombre de quien lo atiende) o `cerrado`. Un rechazo trae el texto del servidor.
- **Qué es un rechazo y qué es una falla:** rechazo es solo lo que nuestras funciones niegan a propósito, con su frase en español (códigos 42501 y 22023, los que levantan `attend_panic` y `panic_coming`). Todo lo demás, como un error 500 o la base que corta por lenta, es una falla: se reintenta y nunca se enseña su texto, que viene en inglés.
- **Cuándo se calla el teléfono:** solo por una respuesta del servidor, `registrado`, `otro` o `cerrado`, o porque la persona tocó "SOLO CALLAR ESTE TELÉFONO", "DETENER" o "LLAMAR". Sin respuesta, con error o con rechazo, **sigue sonando**. En la pantalla roja lo decide `PanicAnswer.kt`; dentro de la app y en la web, `lib/panic/panic_answer.dart`. Es la misma regla en los dos lados y la misma lista de frases las compara (`test/fixtures/panico_respuesta_frases.txt`), como ya se hace con las palabras del SMS.
- **Cuánto espera:** hasta 25 segundos desde el toque, con la sirena sonando. Si un intento falla o tarda 8 segundos, repite. Vale igual en la pantalla roja, dentro de la app y en la web. Repetir es seguro: a quien ya quedó atendiendo, `attend_panic` le contesta que sí. A los 25 segundos dice que no quedó y ofrece "REINTENTAR". Sin internet lo dice de una vez, sin esperar. Después de decir que no quedó, **nada se marca solo más tarde**.
- **El aviso no depende de la pantalla:** corre en `PanicAnswer.kt`, fuera de la pantalla roja, con la sirena manteniendo viva la app. Si Ana aprieta el botón de encender o sale, sigue, y al volver ve en qué quedó. El estado es de ese pánico y de esa vez que sonó: si la ayuda no llega y vuelve a sonar, empieza de cero.
- **La dirección del servidor:** la app la deja en el teléfono al abrirse, con cualquier rol (`PanicLaneStore`, donde ya la deja el guarda). No es secreta. La llave no se guarda: vive en la alarma que está sonando.
- **"ABRIR LA APP" no es una respuesta:** abre la app y la sirena sigue hasta que atienda o calle. La pantalla roja se cierra cuando el teléfono de verdad se desbloqueó; si Ana cancela la huella, sigue ahí.
- **"VOY" sin internet** conserva su cola: si no quedó registrado y Pedro abre la app, su "Voy" pasa a `PanicVoy`, que lo guarda y lo manda al volver la señal, como hoy. Atender no tiene cola, tampoco hoy: decirle a Beto que Ana va, media hora después, sería falso.

## Qué se borra

- El orden "callar y después abrir" de `attend`, `voy` y `stopAndOpen` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmActivity.kt`.
- El encargo `panic_attend`: `_attendNotice` en `lib/panic/panic.dart`, que atendía a destiempo al abrir la app. La pantalla roja ya no lo manda.
- El silencio antes de tiempo de `_attend` en `lib/panic/panic.dart`.

## Qué más cambia

- `private.panic_answer_secret` (tabla nueva, una fila): el secreto, creado al azar en la migración. Sin permiso para nadie.
- `public.panic_answer` (nueva): la puerta. La puede llamar `anon`, porque la llave es el permiso, igual que `panic_lane` y `panic_position_key`.
- `private.panic_ring`: agrega `answer_key` a cada alarma de pánico. Si no se puede calcular, la alarma sale igual, sin ella. No cambia a quién le suena, cuándo ni qué dice.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt`: pasa la llave y el número de vez a la pantalla roja.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt`, `PanicLaneStore.kt` y `lib/push/native_alarm.dart`: dejar la dirección del servidor en el teléfono.
- `supabase/tests/una_regla_un_dueno.sql`: solo `private.panic_answer_key` lee el secreto, y solo `public.panic_answer` y `private.panic_ring` la llaman.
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
| Todos | El servidor no contesta | "No se pudo registrar que usted va: el sistema no responde. Toque REINTENTAR o llame al sitio." |
| Todos | Sin internet | "No se pudo registrar que usted va: este teléfono no tiene internet. Active los datos o el Wi-Fi y toque REINTENTAR, o llame al sitio." |
| Todos | El servidor lo rechaza | Lo que diga el servidor, por ejemplo: "Este pánico lo envió usted: no puede atenderlo." |
| Todos | Rechazo sin explicación (hoy el servidor solo dice "no autorizado") | "Usted ya no puede atender este pánico: cambió su sitio o su cuenta. Llame a la central o a la administración." |
| Todos | La alarma llegó sin llave o la app no se ha abierto desde que se actualizó | "No se pudo registrar que usted va desde esta pantalla. Toque ABRIR LA APP y atiéndalo ahí." |
| Todos | Es la prueba de sonido | "Era una prueba: la alarma de pánico funciona en este teléfono." |
| Todos | Debajo de "ABRIR LA APP" | "Abrir la app no calla la sirena: sigue hasta que atienda o la calle." |

Con un SOS sin sitio, "llame al sitio" dice "llame a la persona". Para Carlos, "que usted va" dice "que usted lo atiende". El PR 282 usa estas mismas frases y no escribe las suyas.

## Casos

"Base" es `supabase/tests/atender_avisa_antes.sql`, "Android" es `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` (Android simulado contra un servidor de verdad) y "App" es `test/atender_avisa_antes_test.dart`. Las tres son nuevas.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana, bloqueada, toca ATENDER: el servidor lo registra sin desbloquear, después se calla y ve "QUEDÓ REGISTRADO". Con el código de hoy esta prueba falla | Android; `supabase/tests/atender_avisa_antes.sql`; Redmi |
| C2 | Lo mismo con la llave: a Beto le llega "Ayuda en camino", el caso dice "Ana llega a las…", y a los demás se les calla, igual que si atendiera desde la app | `supabase/tests/atender_avisa_antes.sql` |
| C3 | Mientras avisa, la sirena sigue sonando | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C4 | Sin internet: lo dice de una vez, la sirena sigue y queda REINTENTAR | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C5 | La base no contesta: repite, y a los 25 s del toque dice que no quedó. La sirena sigue | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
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
| C16 | Toca "SOLO CALLAR ESTE TELÉFONO": se calla, no atiende y le vuelve a sonar, como hoy. Si estaba avisando, el aviso termina su camino | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C17 | Quedó registrado: la confirmación no se cierra sola cuando la sirena se calla | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C18 | Ana no marca llegada y vuelve a sonar: la pantalla empieza de cero y puede volver a tocar ATENDER | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y `supabase/tests/atender_avisa_antes.sql` |
| C19 | Carlos (monitoreo) atiende bloqueado: queda "a distancia", nunca "va hacia usted" | `supabase/tests/atender_avisa_antes.sql` |
| C20 | Pedro toca VOY bloqueado: queda registrado y la escalera de los demás no se frena | `supabase/tests/atender_avisa_antes.sql` y `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C21 | Pedro toca VOY sin internet y abre la app: su "Voy" queda en la cola de siempre | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C22 | Llave falsa, de otro pánico o con la persona cambiada: rechazada con el mismo texto | `supabase/tests/atender_avisa_antes.sql` |
| C23 | Ana ya no es supervisora de ese sitio cuando toca: rechazada, con la regla de `attend_panic` | `supabase/tests/atender_avisa_antes.sql` |
| C24 | Después de `panic_answer`, la misma conexión no queda hablando a nombre de Ana | `supabase/tests/atender_avisa_antes.sql` |
| C25 | Falta el secreto: la alarma les suena a todos, sin llave | `supabase/tests/atender_avisa_antes.sql` |
| C26 | Alarma sin llave, o app sin abrir desde que se actualizó: manda a abrir la app y la sirena sigue | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C27 | Dentro de la app o en la web, atender falla: la sirena no se calló nunca y se lee que no quedó | `test/atender_avisa_antes_test.dart` |
| C28 | Dentro de la app o en la web, atender queda: la sirena se calla con la respuesta. Mientras tanto el botón dice "AVISANDO…" y no se puede tocar otra vez | `test/atender_avisa_antes_test.dart` |
| C29 | Prueba de sonido: ATENDER y VOY dicen que era una prueba, callan y no llaman al servidor | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C30 | Las frases son las mismas en la pantalla roja y en la app; sin sitio no dicen "llame al sitio" | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` y `test/atender_avisa_antes_test.dart` |
| C31 | Base lenta, pantalla roja: contesta error 500 a los pocos segundos. Se reintenta solo con la sirena sonando; si el segundo entra, queda registrado sin tocar otra vez | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicAnswerTest.kt` |
| C32 | Lo mismo dentro de la app y en la web. Si a los 25 s no entró: mensaje en español con REINTENTAR, sin el texto en inglés, y la sirena sigue | `test/atender_avisa_antes_test.dart` |

## Decidido por Isaac

- Tocar ATENDER con el teléfono bloqueado no pide huella, aunque quien tenga ese teléfono en la mano pueda decir "voy" a nombre de su dueño. Marcar "Llegué" sí pide desbloquear. Eligió "Sí, sin huella" el 26 de diciembre; la tarjeta ponía de ejemplo a un supervisor.

## Decidido por Claude

- Lo mismo vale para monitoreo, administrador y "VOY" del compañero, que tienen la misma pantalla.
- "ABRIR LA APP" deja de callar la sirena.
- 25 segundos de espera como mucho, igual que el PR 282.
- "VOY" del compañero entra aquí, porque es la misma causa y la misma puerta.

## Aparte, no entra aquí

- "LLAMAR" sigue callando la sirena para poder hablar, sin atender el pánico. Queda anotado; a los 5 minutos vuelve a sonar.
- Si alguien baja el volumen con la sirena sonando, la repetición no lo vuelve a subir: lo decide `PanicAlarmService.startSiren`, que es otra función y otra causa. Queda en el tablero.
- Con dos pánicos sonando, callar uno calla los dos. Tiene su propio diseño pendiente.
- El diseño pendiente de "qué respondió cada quien" preveía una llave propia para anotar respuestas. Cuando se construya, usa esta.
