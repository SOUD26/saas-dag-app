# Diseño: subir con la app cerrada y en un teléfono compartido

Tercer paso de la parte 3 de "sin perder información" (regla base 33). Va encima de `docs/disenos/la-app-sube-por-la-puerta.md` y no se publica antes: usa el mismo cuaderno y el mismo cartero. Agrega dos cosas: **con qué identidad** sale lo guardado cuando su dueño no tiene la app abierta, y **quién la despierta**.

Solo teléfono Android. La base ya está lista (`docs/disenos/la-puerta-del-cuaderno.md`): **no hay migración.** El pánico no se toca.

## Causa raíz

**Lo que pasa.** Beto trabaja la noche sin señal, entrega y cierra la app. La señal vuelve a las 7:00 AM y nada sube hasta que él abra la app. Si es el teléfono del puesto, entra Juan, y lo de Beto se queda ahí hasta que Beto vuelva a entrar en ese mismo teléfono.

**Por qué.** Nace en el teléfono, en dos lugares. Lo guardado solo sube con la sesión de su dueño, y el teléfono tiene una sola. Y el cartero arranca cuando alguien entra: si no hay pantalla, no hay cartero.

**Qué más sale de ahí:** al salir, la app le pide a Beto esperar la señal con la app abierta; el supervisor que marcó "Llegué" en un túnel y cerró figura como que no llegó.

| Regla | Hoy se decide en | Queda en |
|---|---|---|
| Con qué identidad sale cada anotación | 2: `lib/notebook/note_sender.dart` (solo lo de quien entró) y `lib/notebook/note_door.dart` (solo su sesión) | 1, `lib/notebook/note_identity.dart` |
| Cuándo se despierta la app cerrada para mandar | En ninguna parte | 1, `NoteJob.kt` |
| Si la app está encendida | 2: `MainActivity.appAlive()`, y el apagado al terminar el turno, que la da por cerrada 1.5 segundos antes | 1, `MainActivity.appAlive()` |
| Cuál fue el último contacto con el servidor | 1, pero solo del guarda: `lib/screens/guard/guard_store.dart`. Quien va a cubrir guarda sin él | 1 para todos, `lib/phone_clock.dart`: la anotación que ya usa para `server` |
| Qué se le dice a quien sale con algo sin enviar | 2: `lib/screens/guard/guard_home.dart` lo dice; `lib/widgets/sign_out.dart`, el del supervisor, no dice nada | 1, `lib/widgets/sign_out.dart` |

**Si la llave vale, y para qué hora, lo decide solo la base** (`private.note_key_owner`). **Desde cuándo otra persona puede entregar lo ajeno (48 horas), también** (`private.note_open`). El teléfono no repite ninguna de las dos.

## Función dueña de la regla

- Con qué identidad se manda cada anotación, y cuándo se pide una llave: `lib/notebook/note_identity.dart`
- Cuándo se despierta la app cerrada para mandar, cuándo vuelve a intentar y si manda ella o la de fondo: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/NoteJob.kt`
- Si la app está encendida: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt`
- Cuál fue el último contacto con el servidor: `lib/phone_clock.dart`
- Guardar, leer y borrar la llave: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/NoteKeyStore.kt`
- Qué se le dice a quien sale con algo sin enviar: `lib/widgets/sign_out.dart`

## Cómo decide

### La llave en el teléfono

- **Se pide sola** al entrar, por `public.note_key_issue`, con la hora en que entró y el reloj de ese momento (contador y último contacto). Así, si el teléfono se reinicia antes de conseguirla, la hora de entrada sigue siendo la verdadera. Si falla, se pide otra vez en cada envío. Con la app abierta más de 7 días, se pide otra para la misma entrada. Nunca frena la entrada ni pregunta nada.
- **Se guarda cifrada** con una clave de la memoria segura de Android, que no sale del aparato, en la carpeta que Android nunca copia (`noBackupFilesDir`).
- **Cada anotación dice en qué entrada se hizo:** así se sabe cuál llave le toca, aunque el reloj esté mal.
- **Lo que guardó la versión anterior no dice su entrada y nunca va con llave.** Toda llave es posterior a eso: la base lo haría esperar o, si ya entró otra persona, lo dejaría por revisar para siempre. Sale con la sesión de su dueño.
- **Quien ya estaba adentro al actualizar** pide la llave al abrir la app. Vale desde que se pide, porque la hora vieja de su entrada no se puede comprobar.
- Se borra cuando esa persona salió y ya no queda nada suyo por subir, o a los 30 días.
- **La garita no lleva llave y cerrada no sube nada:** es un aparato fijo, con la app siempre abierta. La pantalla lo dice. El navegador tampoco puede.

### El último contacto con el servidor

Al reiniciar, el contador del teléfono vuelve a cero, y la base solo puede comprobar una hora con el último contacto. Hoy lo pone nada más la app del guarda: un "Llegué" de quien va a cubrir, guardado antes de reiniciar, esperaría a su dueño.

Ahora es uno por teléfono, para todos los roles, y **sale de la anotación que ya existe**: la de `lib/phone_clock.dart` (`docs/disenos/la-hora-de-un-envio-demorado.md`), un solo par con la hora del servidor, lo que marcaba el contador y de qué encendido era. No se crea otra, y cuándo se renueva y qué respuesta vale lo sigue diciendo ese diseño.

- **El último contacto es la hora del servidor de ese par, y lo lleva toda anotación y toda petición de llave.** Las pantallas ya no lo dan.
- **Este diseño agrega una cosa: el par se guarda en el disco** cada vez que se renueva, o sea una vez por minuto como mucho, y se lee al arrancar la app o la de fondo.
- **Para decir qué hora es ahora en el servidor** (`server`, al enviar) solo sirve si el teléfono no se reinició desde entonces. Un par de otro encendido vale como no tener ninguno: se pregunta la hora antes de mandar, como ya hace la app recién abierta.
- **Como último contacto sirve también después de reiniciar:** dice que a esa hora se habló con el servidor, no qué hora es.
- **La de fondo usa el mismo reloj y el mismo cliente de red,** así que todo lo que manda lleva `server`, sin cálculo aparte.

**La medida del reloj cambiado no se toca.** `clock_offset` y `clock_good_at`, con los que la app del guarda nota que alguien movió la hora, siguen en `lib/screens/guard/guard_store.dart` y se renuevan solo cuando esa medida se hace. Si se renovaran con cada respuesta, una hora movida dejaría de notarse.

### Con qué identidad sale cada una

Vale la primera fila que se cumpla:

| | Situación | Sale con |
|---|---|---|
| 1 | La app está encendida y la sesión es de su dueño | Su sesión |
| 2 | Hay llave de esa entrada, y la base no acaba de contestar `espera` a esta anotación con ella | La llave, como visitante |
| 3 | La app está encendida y hay otra persona adentro con un rol que anota | La sesión de esa persona, diciendo de quién es. La base dice si ya toca: antes de 48 horas contesta `espera` sin escribir nada, y después la deja por revisar |
| 4 | Nada de lo anterior | Espera a su dueño |

- **Con la app cerrada nunca se usa la sesión,** aunque su dueño no haya salido: renovarla desde dos lados a la vez puede cerrarla en pleno turno.
- **`espera` detiene esa anotación, nunca la llave ni a las demás.** La base lo contesta también por una sola: una hora que no se pudo comprobar, un "Llegué" sin su llave del pánico, o una que va detrás de otra.
- **Lo que espera a su dueño se ofrece otra vez a la hora,** o cuando alguien entre en el teléfono. Con foto la espera se dobla hasta 12 horas, porque cada intento la sube entera.
- **Una falla detiene solo lo que sale por ahí.** Si el servidor no contesta, para todo. Si falla la sesión de Juan, para lo que sale con ella; lo de Beto, que sale con su llave, sigue.
- **"Llegué" necesita además la llave del pánico de su dueño,** que es una por teléfono. Si ya entró otra persona y la reemplazó, espera a su dueño, como hoy. Solo esa.
- **Un parte de un pánico no sale antes que su pánico.** Con la app cerrada sale solo si el carril del pánico (`PanicLane`) dice que ya llegó. Mientras ese carril lo lleve, el parte cuenta como algo que puede salir: la tarea sigue puesta y sale solo después del pánico. Si el carril no sabe de ese pánico, espera a que se abra la app.
- Con la llave la base no devuelve datos. La foto de una llegada no los necesita: ya lleva el sitio y el número de su llegada, y la ruta la arma la base.

### En qué orden, con varias personas

El número de orden es del teléfono, no de la persona: **primero sale la entrega de Beto y después la recepción de Juan.** Si lo de Beto tiene que esperar, lo de Juan sale igual. En un puesto vale la hora del toque (contrato de turnos, P7), así que lo de Beto entra bien aunque llegue después.

### Quién la despierta

| Cuándo | Cómo |
|---|---|
| Sin turno, y vuelve la señal | Una tarea de Android que espera la red, como `TrackJob.kt` |
| Con turno | El servicio de turno, en su latido de cada 3 minutos, si hay algo guardado y hay red |
| Se reinicia el teléfono | La misma tarea, que [sobrevive al reinicio](https://developer.android.com/reference/android/app/job/JobInfo.Builder). Corre desde el primer desbloqueo |
| Se actualiza la app | `BeatReceiver.kt`, que ya recibe ese aviso |

- **La tarea se pone al guardar, no al cerrar:** si Android mata la app de golpe, nadie avisa que se cierra. No frena el toque: no se espera su respuesta. El servicio de turno, el arranque y abrir la app la reponen si falta.
- **Cuántos faltan, si algo puede salir y el texto lo dice el cuaderno.** Android guarda esa respuesta y la repite; no cuenta por su lado.
- **Sin nada que pueda salir no hay tarea, pero el aviso se queda** mientras falte algo, y cambia: dice que no puede salir y qué hacer. Tras reiniciar, `BeatReceiver.kt` lo vuelve a poner.
- **No salen todos a la vez** cuando vuelve la red de una zona: la tarea espera al azar hasta 45 segundos antes de encender nada.
- **Trabaja seguido mientras la base conteste, hasta 9 minutos por vez** (Android corta a los 10). Si se acaban y todavía falta, pide seguir al minuto. No se corta antes porque "al minuto" puede ser mucho más: con el teléfono quieto pasaron hasta 2 horas en el Redmi y casi 6 en el Huawei entre una vez y la siguiente. Si la base no contestó, la siguiente va a los 5, 10, 20, 40 y hasta 60 minutos, con una parte al azar. **Son mínimos:** Android puede correr la tarea hasta un 75 % más tarde de lo pedido (15 minutos salieron a los 26 en el teléfono simulado, tras reiniciar). Si pidió esperar unos segundos, se respeta.
- **Hay una sola próxima hora.** La guarda `NoteJob.kt` y la respetan la tarea y el servicio de turno: con turno no se insiste cada 3 minutos a una base caída. La siguiente se pide cuando la tarea ya terminó: pedirla desde adentro la corta.
- **Android decide el momento exacto.** Sin turno y con el teléfono quieto puede tardar: en la madrugada, hasta 2 horas en el Redmi y casi 6 en el Huawei. No se pierde: espera, y al abrir la app sale en el acto. Por eso los mensajes lo dicen.
- **Si alguien fuerza el cierre desde Ajustes,** Android no la despierta hasta que la abran. Al abrirla sube todo.

### Quién manda: un solo cartero, uno a la vez

La tarea enciende la app sin pantalla y corre `lib/notebook/note_sender.dart`, el mismo código. **No se escribe un segundo cartero en el lenguaje de Android.**

- **Entra por su propia puerta,** `lib/notebook/note_background.dart`: no arranca Supabase ni abre la sesión guardada. Usa un cliente nuevo, con la llave pública y sin sesión. Tampoco abre el guardado del guarda ni trae los cuadernos de la versión anterior: eso es de la app abierta.
- **Recibe de Android el contador del teléfono.** Sin él, la base no podría comprobar ninguna hora y contestaría `espera` a todo.

La pregunta es una sola: **¿la app está encendida?** La contesta `MainActivity.appAlive()`, que ya existe y hoy se equivoca en un momento: al terminar un turno con la app deslizada, la da por cerrada 1.5 segundos antes de apagarla de verdad. Y si alguien la abre en ese rato, la vieja no se apaga nunca y quedan dos. **Se corrige ahí:** la app cuenta como encendida hasta que está apagada, y quien la abre en ese rato recibe la misma. El pánico usa esa misma respuesta, que pasa a ser siempre cierta; nada más de él cambia.

| La app | Quién manda |
|---|---|
| Encendida: a la vista, detrás, o deslizada con turno (el servicio la mantiene viva) | Ella. La tarea solo le avisa y espera a que termine |
| Apagada: la cerraron sin turno, Android mató el programa, o se reinició. Da igual si el servicio de turno revivió | La de fondo, con la llave |

- **Al abrirse la app, la de fondo se apaga en el acto,** antes de que la app lea el cuaderno. Todo esto pasa en un solo hilo de Android, así que nunca hay dos encendidas. **No se espera a que termine lo que tenía en la mano:** una foto tarda hasta 60 segundos y el guarda estaría mirando una pantalla quieta. Lo que quedó a medias se manda otra vez, y el identificador evita que entre dos veces.
- **Un archivo que ya no está no es un registro dañado.** La de fondo puede estar borrando uno ya enviado justo cuando la app lee la carpeta. Ya salió: no se aparta ni se avisa al supervisor.
- No abre pantallas, no lee el GPS, no suena y no toca turno, latido ni pánico.
- Sus fallas se guardan en el teléfono y las reporta la app al abrirse: la base no le recibe errores a un visitante.

### Lo que contestó mientras estaba cerrada

Queda en el cuaderno y lo lee **solo su dueño**, la próxima vez que entre en ese teléfono. Lo propio y lo ajeno se cuentan aparte: "3 guardados, sin enviar" son solo los de quien está adentro. Lo de otra persona va en su propio renglón, sin rojo, sin decir qué ni de quién.

### Una foto sin su anotación

Si la app muere entre guardar la foto y guardar su anotación, queda una foto suelta, que puede ser la de un documento. Al abrir el cuaderno se borra la foto que no tiene anotación, antes de que se pueda guardar otra.

## Qué se borra

- `lib/screens/guard/guard_home.dart`: su propio aviso al salir con algo sin enviar y la pantalla "Cerrando sesión" que se queda esperando. Pasan a `lib/widgets/sign_out.dart`, y con llave ya no se ofrecen
- `lib/notebook/note_sender.dart`: que solo mire lo de quien entró
- `lib/notebook/note_door.dart`: que solo mande con la sesión de su dueño
- `lib/screens/guard/guard_store.dart`: solo `serverSeenAt`; lo reemplaza la anotación de `lib/phone_clock.dart`

## Qué más cambia

- `lib/notebook/note_sender.dart`: arranca al abrir la app, no al entrar alguien, y le pregunta la identidad a su dueña
- `lib/notebook/note.dart` y `lib/notebook/notebook.dart`: en qué entrada se hizo; el archivo que ya no está; la foto suelta; avisar a Android cuántos faltan
- `lib/notebook/note_background.dart` (nuevo): la entrada de fondo
- `lib/phone_clock.dart`: la anotación se guarda en el disco y se lee al arrancar; de ella sale el último contacto; el contador lo da también la de fondo
- `lib/auth/auth_gate.dart`: pide la llave al entrar
- `MainActivity.kt`: apaga la de fondo antes de encender la app, y no la da por cerrada antes de tiempo
- `DutyService.kt` y `BeatReceiver.kt`: avisan a la tarea
- `DutyNotice.kt`: el aviso fijo del turno dice cuántos faltan. Sin turno, uno propio, sin sonido, que se quita al terminar
- `android/app/src/main/AndroidManifest.xml`: la tarea. Ningún permiso nuevo que aceptar
- `registro-datos-legal`: la llave, y lo de otra persona que queda en un teléfono compartido
- `ci/recorridos.txt`: el guion del emulador, en "diario" (teléfono simulado)
- `docs/guarda-y-rondas.md`, `docs/estabilidad.md` y `docs/mapa-de-pantallas.md`

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Guarda, aviso fijo del turno | Falta subir | "En turno en Garita. 3 guardados, sin enviar" |
| Cualquiera, sin turno, sin sonido | Falta subir | "3 registros guardados, sin enviar. Salen solos cuando haya señal; pueden tardar varias horas. Si abre la app, salen de una vez." |
| Cualquiera, sin turno, sin sonido | Falta subir y nada puede salir | "3 registros guardados que todavía no pueden salir. Quien los anotó tiene que abrir la app y entrar con su usuario." |
| Guarda, supervisor y administrador | Sale con cosas guardadas y todas pueden salir con la llave | "Hay 3 registros sin enviar. Puede salir: se envían solos con su nombre cuando haya señal, aunque entre otra persona. Pueden tardar varias horas. No apague el teléfono." Botones "Salir" y "Cancelar" |
| Guarda, supervisor y administrador | Sale y unas pueden salir con la llave y otras no | "Hay 3 registros sin enviar. 2 se envían solos cuando haya señal. 1 necesita que usted vuelva a entrar en este teléfono. Lo mejor es esperar la señal con la app abierta." Botones "Esperar la señal" y "Salir igual" |
| Guarda, supervisor y administrador | Sale con cosas guardadas y ninguna puede salir sin él | "Hay 3 registros sin enviar. Este teléfono todavía no puede enviarlos sin usted. Espere la señal con la app abierta, o vuelva a entrar aquí cuando haya." Botones "Esperar la señal" y "Salir igual" |
| Quien va a cubrir: guarda enviado, supervisor o administrador | Sale con un "Llegué" sin enviar | "Su llegada todavía no se ha enviado. Si otra persona entra en este teléfono antes de que haya señal, no va a salir hasta que usted vuelva a entrar. Espere la señal, o llame para avisar que llegó." Botones "Esperar la señal" y "Salir igual" |
| Quien entró después | Hay cosas de otra persona | "Este teléfono tiene 3 registros de otra persona. Se están enviando solos. No tiene que hacer nada." |
| Quien entró después | Esperan a su dueño | "Este teléfono guarda 3 registros de otra persona que todavía no pueden salir. No los borre ni desinstale la app." |
| Quien entró después | Pasaron 48 horas y salen con su sesión | "Este teléfono entregó 3 registros de otra persona. Van a quedar por revisar por su supervisor. No quedan a su nombre." |
| Su dueño, al volver a entrar | Todo subió | "Lo que anotó el martes ya se envió: 3 registros." |
| Su dueño, al volver a entrar | Algo quedó por revisar o no se aceptó | Los mismos de `docs/disenos/la-app-sube-por-la-puerta.md`, con su día |
| Guarda | Le cambiaron la clave | "Su contraseña cambió. Entre con la nueva y se envía lo que anotó. Si no la tiene, llame a su supervisor." |
| Supervisor | Le cambiaron la clave | Lo mismo, y termina: "Si no la tiene, llame a la administración." |
| Administrador | Le cambiaron la clave | Lo mismo, y termina: "Si no la tiene, pídala a otro administrador de su empresa o a soporte de Saas-Dag." |
| Garita | Falta subir | "3 guardados, sin enviar. No cierre la app: aquí solo se envían con ella abierta." |
| Guarda en el navegador | Falta subir | "3 guardados, sin enviar. No cierre esta página: aquí solo se envían con ella abierta." |

Cuáles pueden salir con la llave lo contesta `lib/notebook/note_identity.dart`, la misma que decide el envío: no cuentan las de la versión anterior, las que ya recibieron `espera` ni el parte que espera a que se abra la app. Con uno solo, todos van en singular. De lo ajeno, supervisor y administración no leen nada nuevo: lo que queda por revisar ya trae "Lo entregó Juan desde el mismo teléfono".

## Casos

`NoteJobTest.kt` y `NoteKeyStoreTest.kt` van en `android/app/src/test/kotlin/com/saasdag/saas_dag_app/`. El guion del emulador usa el sistema de verdad: cierra, corta la red y reinicia. Corre al cambiarlo y todas las noches, porque un teléfono simulado pasa del tope de espera de un PR. En cada PR, la regla base 33 la cuidan `NoteJobTest.kt`, `note_background_test.dart` y `puerta_llave.sql`.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Sin turno, anota sin señal y desliza la app de recientes: al volver la red sube a su nombre y con su hora, sin abrirla | `auditoria/emulador/subir-con-la-app-cerrada.js` |
| C2 | Lo mismo, y se reinicia el teléfono: sube tras el primer desbloqueo | `auditoria/emulador/subir-con-la-app-cerrada.js` |
| C3 | Fuerzan el cierre desde Ajustes: no sube ni se pierde, y al abrir la app sube todo | `auditoria/emulador/subir-con-la-app-cerrada.js` |
| C4 | Con turno y deslizada: la app sigue encendida y manda ella; no se enciende otra | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` y `auditoria/emulador/subir-con-la-app-cerrada.js` |
| C5 | Con turno, Android mató el programa y el servicio revivió: manda la de fondo en el latido siguiente | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C6 | Android mata la app justo después del toque: la tarea ya estaba puesta | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C7 | Cuaderno vacío: no queda ninguna tarea ni aviso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C8 | La base no contesta: 5, 10, 20, 40 y 60 minutos, y se reinicia cuando contesta | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C9 | Vuelve la red a muchos teléfonos: cada uno espera al azar hasta 45 segundos | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C10 | Se actualiza la app con cosas guardadas: la tarea se repone | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C11 | La app se abre mientras la de fondo manda: se apaga en el acto y abrir no espera | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` y `auditoria/emulador/subir-con-la-app-cerrada.js` |
| C12 | Lo que quedó a medias en ese momento lo repite la app, y entra una sola vez | `test/note_background_test.dart` |
| C13 | La app lee la carpeta y un archivo ya se borró: no es un dañado y no se avisa a nadie | `test/notebook_test.dart` |
| C14 | La app se cierra a mitad de un envío: lo repite la de fondo y entra una sola vez | `test/note_background_test.dart` |
| C15 | Android corta la tarea a la mitad: lo que no tuvo respuesta sigue ahí | `test/note_background_test.dart` |
| C16 | La app detrás, con el permiso vencido: manda ella, con un solo renuevo | `test/note_identity_test.dart` |
| C17 | La de fondo no abre, lee ni renueva la sesión guardada, ni toca el guardado del guarda | `test/note_background_test.dart` |
| C18 | La de fondo manda el contador del teléfono, y la base da por buena la hora | `test/note_background_test.dart` y `supabase/tests/puerta_llave.sql` |
| C19 | Cada fila de la tabla de identidad, una por una | `test/note_identity_test.dart` |
| C20 | Nadie adentro y la app abierta en la pantalla de entrar: sale con la llave | `test/note_identity_test.dart` |
| C21 | Beto entrega sin señal y Juan recibe en el mismo teléfono: primero Beto, y el puesto queda con Juan | `test/note_identity_test.dart` y `supabase/tests/puerta_llave.sql` |
| C22 | Lo de Beto espera: lo de Juan sale igual, y cuando entra lo de Beto no le quita el puesto a Juan | `test/note_identity_test.dart` y `supabase/tests/puerta_llave.sql` |
| C23 | Juan no puede ver qué anotó Beto ni quién era, y los suyos se cuentan aparte | `test/cuaderno_pantalla_test.dart` |
| C24 | Le cambian la clave a Beto: cada anotación se ofrece una vez por hora, y al entrar con la nueva sube | `test/note_identity_test.dart` |
| C25 | Dan de baja a Beto: a las 48 horas lo entrega quien esté adentro y queda por revisar; antes la base contesta que espere y no escribe nada | `test/note_identity_test.dart` y `supabase/tests/puerta_llave.sql` |
| C26 | Juan entrega lo de Beto a las 48 horas: lee qué pasó y que no queda a su nombre | `test/cuaderno_pantalla_test.dart` |
| C27 | Nadie más entra en ese teléfono: espera, y no se borra | `test/note_identity_test.dart` |
| C28 | Entró y la llave falló: se pide sola después, y lo anotado en medio sale con ella | `test/note_identity_test.dart` |
| C29 | Ya estaba adentro al actualizar: la llave vale desde que se pide, y lo anterior sale con su sesión | `test/note_identity_test.dart` y `supabase/tests/puerta_llave.sql` |
| C30 | Una anotación de la versión anterior, sin su entrada, con llave nueva y Juan adentro: no va con la llave; espera a que Beto entre y sale con su sesión | `test/note_identity_test.dart` |
| C31 | Beto entra dos veces en el día: cada anotación sale con la llave de su entrada | `test/note_identity_test.dart` |
| C32 | El teléfono pierde la clave segura: la llave no sirve, lo anotado sigue y sube cuando su dueño entra | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteKeyStoreTest.kt` |
| C33 | La llave no aparece en ningún registro, error ni copia de Google, y se borra cuando ya no hace falta | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteKeyStoreTest.kt` |
| C34 | Una foto con la app cerrada: sube con su registro, una vez | `test/note_background_test.dart` y `auditoria/emulador/subir-con-la-app-cerrada.js` |
| C35 | El supervisor marca "Llegué" con foto en un túnel y cierra la app: suben los dos, solos | `test/note_background_test.dart` |
| C36 | Igual, y antes de la señal entra otra persona: espera a su dueño, y al salir se lo habían dicho | `test/note_identity_test.dart` y `test/cuaderno_pantalla_test.dart` |
| C37 | El parte de un pánico que todavía no llega: no sale antes que su pánico, con la app cerrada tampoco; cuando el pánico llega, el parte sale solo, sin abrirla | `test/note_background_test.dart` |
| C38 | Un pánico mientras la de fondo manda: sale en el acto, por su carril | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C39 | La app murió entre guardar la foto y su anotación: la foto suelta se borra, y ninguna con anotación | `test/notebook_test.dart` |
| C40 | Una falla de la de fondo queda guardada y la reporta la app al abrirse, sin datos de nadie | `test/note_background_test.dart` |
| C41 | Sale con todas, unas o ninguna que puedan salir, y con un "Llegué" pendiente; guarda, supervisor y administrador: cada mensaje, con su cuenta | `test/cuaderno_pantalla_test.dart` |
| C42 | La garita y el navegador: cerrados no suben, y la pantalla lo había dicho | `test/cuaderno_pantalla_test.dart` |
| C43 | Con la sesión abierta, cerrada y sin señal más de lo que dura el permiso de entrada: sube con la llave, y al abrir su sesión y su turno siguen vivos | `auditoria/emulador/subir-con-la-app-cerrada.js` |
| C44 | La base contesta `espera` a la primera de diez: esa espera y las otras nueve salen | `test/note_identity_test.dart` y `supabase/tests/puerta_llave.sql` |
| C45 | "Llegué" de guarda enviado, supervisor y administrador, y se reinicia el teléfono: sale con la llave, por el último contacto | `test/note_background_test.dart` y `supabase/tests/puerta_llave.sql` |
| C46 | Entró, falló la llave y se reinició: la que consigue después lleva la hora verdadera de su entrada | `test/note_identity_test.dart` y `supabase/tests/puerta_llave.sql` |
| C47 | Termina el turno con la app deslizada y se abre en el acto: es la misma app, queda un solo cartero, y en ese rato la tarea no enciende otra | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C48 | Falla la sesión de Juan, o lo dan de baja: lo de Beto sale con su llave. El servidor no contesta: para todo | `test/note_identity_test.dart` |
| C49 | Lo que queda espera a su dueño: sin tarea, pero el aviso sigue, dice qué hacer y vuelve tras reiniciar | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C50 | La base contesta: sigue hasta vaciar un turno entero, sin parar antes de los 9 minutos; si se acaban, pide seguir al minuto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C51 | Con turno y la base caída: el servicio respeta la misma espera que la tarea | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/NoteJobTest.kt` |
| C52 | El reloj del teléfono atrasado 3 días: lo de Beto sale por revisar a las 48 horas de verdad, porque lo dice la base | `test/note_identity_test.dart` y `supabase/tests/puerta_llave.sql` |
| C53 | Lo que espera lleva foto: se ofrece a la hora, a las 2, a las 4 y hasta cada 12 | `test/note_identity_test.dart` |
| C54 | Alguien mueve la hora del teléfono y siguen llegando respuestas del servidor: el cambio se nota igual que hoy | `test/clock_test.dart` |
| C55 | La de fondo nace y lee el par del disco: sin reiniciar, no pregunta la hora y lo que manda lleva `server`; si es de otro encendido, pregunta antes de mandar, y el último contacto de lo ya guardado no cambia | `test/phone_clock_test.dart` y `test/note_background_test.dart` |

**En el teléfono de verdad, y sin esto no se publica:** en el Xiaomi, con Seguridad Guatemala: C1, C2, C3, C21 y C43. Se anota cuánto tardó cada uno.

## Reglas que toca

| Regla | Qué cumple | Casos |
|---|---|---|
| Base 33 | Sube solo con la app cerrada o tras reiniciar; lo de Beto sube con Juan adentro; siempre se ve qué falta | C1 a C15, C18 a C31, C44 a C55 |
| Base 32 | En un teléfono compartido nadie ve lo de otro | C23, C26 |
| Turnos, R9 | La hora vale si se puede comprobar, también tras reiniciar | C18, C45, C46, C52, C55 |
| Turnos, P7 | En un puesto vale la hora del toque, no la de llegada | C21, C22 |
| Turnos, R3 | Un registro dañado avisa al supervisor; uno ya enviado no es un dañado | C13 |
| Turnos, R4 | Nada de esto frena pánico, entrada ni salida | C37, C38, C41 |
| Sesión y turno | Un permiso vencido no saca a nadie | C16, C17, C43, C48 |

## Decidido por Claude

**No cambia quién puede hacer algo, a quién le suena ni quién responde:**
- **lo que espera a su dueño, si nadie entra en ese teléfono, solo se ve en ese teléfono.** El sistema no puede avisar de algo que no le ha llegado. Pasa con la clave cambiada o la baja y el teléfono en un cajón;
- con la app cerrada siempre sale con la llave, nunca con la sesión;
- la garita no sube con la app cerrada;
- lo que la base puso a esperar a su dueño se ofrece una vez por hora, y con foto cada vez menos, hasta cada 12;
- a quien usa el teléfono se le dice que hay cosas de otra persona, sin nombre ni contenido;
- el supervisor y el administrador también leen qué queda sin enviar antes de salir;
- lo que no puede salir deja su aviso puesto en el teléfono;
- un aviso sin sonido cuando falta subir y no hay turno;
- **no se pide a Android una alarma que lo despierte aunque esté dormido.** Sería más puntual, pero gasta batería toda la noche. El atraso grande salió con el teléfono quieto; con alguien usándolo, o al abrir la app, sale antes. El pánico no depende de esto, y a quien sale con un "Llegué" sin enviar se le dice que espere o llame;
- hasta 9 minutos por vez mientras la base conteste, y hasta 1 hora entre intentos si la base no contesta.

## Medido antes de programar

Con una app de prueba que solo anota a qué hora despertó, sin enviar nada, la noche del 1 al 2 de enero.

| | Redmi (Android 16), guarda sin turno | Huawei Mate 20 lite (Android 10), supervisor |
|---|---|---|
| Quitada de recientes | Despertó a los 30 minutos, sin abrirla | Igual |
| Reiniciado | Despertó a los 3 minutos y 23 segundos | A los 3 minutos y 3 segundos |
| La limpieza de Xiaomi al bloquear la cerró (00:13) | Despertó sola a las 00:39 | No aplica |
| Android la cerró por falta de memoria (01:15, 7 segundos después de terminar) | Despertó sola a las 03:16 | No se vio |
| Toda la noche, cerrada | 15 de 15 encendió y habló con el servidor | 6 de 6 |
| Cada cuánto, habiendo pedido 15 minutos | Cargando, cada 15 o 16. Sin cargador y quieto, de 17 minutos a 2 horas | De 15 minutos a 5 horas y 44 minutos |
| Cuánto tarda en encender y hablar con el servidor | De 0.5 a 4.4 segundos | De 1.1 a 1.7 segundos |
| Memoria, como mucho | 69 MB | 45 MB |
| Guardar un registro | 29 milisegundos o menos | 36 milisegundos o menos |

Los dos con la batería sin límite para la app. Android no cortó ninguna a la mitad.

**Qué dice:** los dos la dejan, y la tarea sobrevive a que cierren la app, a la limpieza, a la falta de memoria y al reinicio. Lo que no da es puntualidad.

## Lo que queda sin comprobar

- Enviar de verdad con la app cerrada, y con foto: la app de prueba no envía, y la memoria se midió sin fotos.
- Con turno y deslizada.
- Si funciona con el "inicio automático" de Xiaomi apagado: el teléfono no dejó leer cómo estaba.

Lo primero, lo segundo y lo tercero se ven en el Redmi antes de publicar.

Entrar sin internet va aparte (parte 7): hasta entonces, quien está en un teléfono sin red ya había entrado.
