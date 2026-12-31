# Diseño: una sola puerta para lo que el teléfono tenía guardado

Parte 2 de la comunicación madre. Versión 14, 31 de diciembre de 2026. **La parte 2 ya está publicada (PR 317) con la versión 12.** La versión 13 agregó lo que dio la medida en staging y cómo vuelve el teléfono. La 14 pone al día lo que cambia el botón "Aplicar" (`docs/disenos/aplicar-lo-que-no-entro.md`), que manda en eso.

Reglas: base 33, base 32 (teléfono compartido), base 15, R7, R10 y R12 de turnos. Condominios no se toca. Beto y Juan son guardas, Sahir supervisor, Josselyn administradora.

**Qué cambia de la versión 13 a la 14.** Lo decide `docs/disenos/aplicar-lo-que-no-entro.md`; aquí solo se deja de decir lo de antes:

- **MA1.** En `private.note_verdict`, un "no" de la base a lo del guarda contesta `por_revisar`: ya no espera en el teléfono ni se descarta.
- **MA2.** La pregunta que quedaba abierta está contestada: un inicio sin asignación espera el toque.
- **MA3.** La constancia de la hora lleva cuándo llegó la anotación, no cuándo se guardó.

**Qué cambió de la versión 12 a la 13.** Sale de la medida en staging:

- **MD1. La medida no pasa en la máquina gratis, ni con 100 teléfonos ni con 10, y la causa es la memoria de esa máquina.** Está medida, no deducida ("La medida del freno").
- **MD2. Los 100 teléfonos se siguen exigiendo, en dos momentos.** Para empezar la parte 3, en una base local con el tamaño de la máquina de 2 GB: ya pasó. En staging, con esa máquina de verdad, antes del primer cliente. **Es aflojar lo que pedía la versión 12** (staging antes de la parte 3), y ahí se dice por qué.
- **MD3. "Si no pasa, bajan el 4 y el 2" no era la salida.** El freno contesta desde adentro de la base, y lo que se llena es antes.
- **MD4. Cómo vuelve el teléfono:** repartido, y cada vez más despacio si nadie contesta.

**Qué cambió de la versión 11 a la 12.** Una sola cosa, por la observación 1 a la 11:

- **L4. Cuál es el aviso de "Todavía no se guarda" se decide en un solo lugar.** Lo buscaban con la misma condición `public.report_op_saved`, `public.report_rejected_op` y, desde la 11, la puerta. Nace `private.op_retry_alert`, y las tres le preguntan. Contesta lo mismo que hoy.

**Qué cambió de la versión 10 a la 11.** Salió de las observaciones a la 10. Las dueñas y a quién le suena son los mismos:

- **L2. Si dos acciones se cruzan, cede siempre la puerta.** Cuando por fin entra lo que llevaba rato sin guardarse, la puerta cierra ese aviso con los candados de lo que acaba de guardar todavía tomados. Probado: si otra acción tenía el aviso y esperaba a la puerta desde antes, **Postgres cortaba a la otra**. Ahora la puerta pide el aviso sin esperar: si está ocupado, falla la llamada entera y el teléfono la repite (C35).
- **L3.** Dicho y probado qué pasa si el mismo pedido de foto se contesta por los dos caminos, el de hoy y la puerta (C31).

**Qué cambió de la versión 9 a la 10.** Salió de la lectura previa del código. Las dueñas y a quién le suena son los mismos:

- **P1.** Lo de otra persona solo lo entrega quien usa la app para trabajar (un rol que esté en `private.note_kinds`), y hasta 1,000 por día. Antes bastaba con ser de la empresa: también un cliente o un condómino.
- **P2. La foto pedida va siempre con el id de su anotación.** Hoy dos guardas que contestan el mismo pedido usan el mismo archivo: el segundo se quedaba sin lugar, o el pedido quedaba hecho por él con la foto del otro. `public.photo_submit` toma por la puerta el archivo de esa anotación, y quien la pidió la ve por la foto que quedó escrita en el pedido, no por el nombre del archivo.
- **P3.** Dicho qué hace el teléfono cuando la foto no se acepta: manda igual la anotación, y ahí queda escrito y avisado.
- **P4.** `note-photo` corta el envío mientras llega, diga lo que diga la cabecera.
- **P5.** `private.note_turn` pide los lugares de uno en uno: una llamada nunca ocupa dos.
- **P6.** R29 vigila también cuál es la anotación en curso (nace `private.note_current`, la única que lo lee), quién le pone la hora a un mensaje y quién decide que una foto no tiene dueño (nace `private.note_photo_used`).
- **M1.** 50 llaves por persona en un día.
- **L1. Los candados de la puerta, medidos.** Al correr la prueba que vigila el orden de los candados faltaba contar los de la puerta. Están en "El freno" y en C34.
- **M2.** También se borra a los 90 días la foto aplicada que ningún registro usa: pasa cuando otra persona ya había contestado ese pedido.

**Qué cambió de la versión 8 a la 9.** Las dueñas, la llave, la tabla de respuestas y a quién le suena son los mismos. Al programarla y correrla salieron ocho cosas:

- **V1. La foto pasa por la función `note-photo` y al teléfono no se le da ningún enlace de subida.** La versión 8 daba uno. Probado contra Storage de verdad: con ese mismo enlace, durante 2 horas, **también se puede leer el archivo**. Eso rompía la regla de que con la llave no se lee nada. Sin enlace no hay nada que robar, y el teléfono hace un envío y no dos.
- **V2.** `note-photo` se publica sin la verificación de sesión de la entrada de Supabase, como `gate-link`: con la app cerrada no hay sesión. La identidad la comprueba la base, en `public.note_photo_open`.
- **V3.** Un mensaje del guarda que llega tarde dice a qué hora lo escribió. Nace `private.note_said`, la única que lo agrega.
- **V4.** `private.note_read` devuelve también la hora y el reloj tal como los dijo el teléfono: sin eso no había con qué escribir la constancia de las tres respuestas que hoy no reciben hora.
- **V5.** `public.alert_reply` descarta el envío repetido antes de preguntar la hora. Si no, dejaba una constancia de más.
- **V6.** Corrección: después de un cierre desde administración, una entrega posterior contesta **lo mismo que con la sesión del guarda**. La versión 8 decía que la función de siempre la rechaza, y hoy no la rechaza.
- **V7.** Lo entregado por otra persona antes de las 48 horas no deja renglón. En cada intento se actualiza con qué llave vino y quién lo entregó. Más de 32 KB de datos: `no_aplicada`.
- **V8.** Si la misma anotación ya está entrando por otro lado, la segunda espera 1 segundo y falla la llamada entera: el teléfono la conserva y a la próxima recibe la misma respuesta.

**Qué cambió de la versión 6 a la 8.** Las reglas son las mismas. Al leer la parte 1 ya publicada y las funciones de hoy aparecieron siete cosas que el diseño no decía:

- **Y1.** Lo que pasa por la puerta no puede compartir tabla con `private.note_receipts`: ahí cada renglón es una hora dudosa (`public.note_doubts`), y un cambio de puesto deja tres. **La puerta lleva su propia tabla, `private.note_inbox`, y la constancia de la parte 1 queda como está** (Z1).
- **Y2.** Cinco funciones le preguntan la hora a `private.note_hour` antes de llamar a `private.note_take`: habrían decidido con otra hora. Nace `private.note_read`, que leen todas.
- **Y3.** "Llegué" contesta que no **sin dar error** (`ok: false`, `need_key`), y necesita la llave del pánico para que después cuente el silencio de ese teléfono.
- **Y4.** Faltaba la foto de "Llegué".
- **Y5.** La garita guarda ingresos y salidas en la misma cola, y es un aparato, no una persona.
- **Y6.** El permiso de una foto no gastaba tope, y con el id de otro se podía ocupar el lugar de su foto.
- **Y7.** Faltaba nombrar quién abre el permiso de la foto y quién borra a los 30 y 90 días.

**Qué cambió desde la versión 3:**

- **La llave del pánico no se toca.** Ni quién la lee, ni cuántas hay, ni para qué sirve. Lo guardado sube con una llave propia, que solo entrega anotaciones.
- **El pánico entero queda fuera de la puerta,** también "Voy", "fue un error" y la ubicación.
- La tabla de errores se hizo de nuevo desde el código de hoy (`guard_store.dart`, `entry_outbox.dart`, `cover_cant_arrive.dart`), y C7 la compara con él.

**Solo servidor: ningún teléfono la usa hasta la parte 3.** Para el APK de hoy no cambia nada.

## Causa raíz

Lo guardado sube con la sesión de quien lo anotó, y el teléfono tiene una sola. Con la app cerrada no hay quien la use, y cuando entra Juan la de Beto ya no está. Una sesión tampoco se puede prestar a una tarea de fondo: [se renueva con un código de un solo uso](https://supabase.com/docs/guides/auth/sessions), y dos renovándola a la vez pueden cerrarla en pleno turno.

| Regla | Hoy se decide en | Queda en |
|---|---|---|
| Con qué identidad sube lo de alguien que no tiene la sesión abierta | En ninguna parte: no sube | 1 |
| Si un "no" de la base es para siempre | 2 listas de códigos en el teléfono para lo que pasa por aquí: `guard_store.dart` y `entry_outbox.dart` | 1 en la base. Las 2 del teléfono se borran en la parte 3 |
| Qué se puede guardar para después | Cada pantalla | 1. Las pantallas dejan de decidirlo en las partes 3 y 5 |
| Cuántas anotaciones entran a la vez | En ninguna parte | 1 |
| Cuál es el aviso abierto de "Todavía no se guarda" de esa anotación | En 2 funciones, y la puerta iba a ser la tercera | 1, `private.op_retry_alert` |

La lista de `panic_voy.dart` no entra: es del pánico y sigue en su carril.

## Función dueña de la regla

- `private.note_key_owner`
- `private.note_verdict`
- `private.note_kinds`
- `private.note_turn`
- `private.note_photo_path`
- `private.op_retry_alert`

## La llave del cuaderno

### Qué puede y qué no

| Puede | No puede |
|---|---|
| Entregar anotaciones de una sola persona, hechas en un solo teléfono, durante una sola entrada | Leer nada. La puerta contesta solo si entró o no y por qué, nunca lo que devuelve la función |
| Entregar la foto de una de esas anotaciones | Ver, cambiar o borrar una foto |
| | Abrir la app, ni sacar una sesión |
| | Pedir auxilio, latir o mandar el recorrido. Eso sigue con la llave de hoy |
| | Saltarse una regla: permisos, GPS, sitio y teléfono registrado se revisan donde siempre |

**Nace** con `public.note_key_issue(teléfono, hora de entrada, reloj)`, que exige la sesión de su dueño: al entrar con internet, o cuando la app comprueba la clave de quien entró sin él. Hasta entonces no hay llave, y lo suyo espera. Es una por entrada. Si la app sigue abierta más de 7 días, pide otra para la misma entrada.

**A quién:** guardas, y supervisores y administradores, que hoy también guardan "Llegué", "No puedo llegar" y "Voy tarde". Cada rol solo entrega sus clases. **La garita no lleva llave:** es un aparato con su propia sesión, siempre abierta, y nadie más entra en él. Entra por la puerta con esa sesión.

### Hasta cuándo vale: `private.note_key_owner(llave, hora, comprobada, trae reloj)`

Es la única que lo contesta, en dos momentos. **Las filas 1 a 3 no dependen de la hora y se preguntan antes de todo:** si se cumple una, la puerta contesta "espera a su dueño" y no escribe nada, ni un renglón. Las demás necesitan la hora, que ya viene decidida por `private.note_hour`: **nunca la que dice el teléfono sin comprobar.** Vale la primera fila que se cumpla.

| | Situación | Contesta |
|---|---|---|
| 1 | No existe, tiene más de 30 días, o la empresa está desactivada | Espera a su dueño, sin escribir nada |
| 2 | La cerraron: le cambiaron la clave, lo dieron de baja o la administración quitó ese teléfono | Espera a su dueño, sin escribir nada |
| 3 | La anotación no trae el contador del teléfono ni su último contacto. Da igual si entró otra persona | Espera a su dueño, sin escribir nada |
| 4 | **Entró otra persona en ese teléfono,** y lo anotado es de antes, con hora comprobada, y no pasaron 48 horas desde esa entrada | Vale |
| 5 | Entró otra persona, y cualquier otra cosa: hora sin comprobar, posterior, o pasaron las 48 horas | Por revisar |
| 6 | Nadie más ha entrado, hora comprobada, y es de esa entrada | Vale |
| 7 | Nadie más ha entrado, y cualquier otra cosa | Espera a su dueño: él sigue en ese teléfono, y al abrir la app sube con su sesión |

- **Quién sabe que entró otro: la base, no el teléfono de Beto.** Lo sabe cuando Juan pide su llave en ese mismo teléfono, con la sesión de Juan (T4). Vale la hora en que Juan entró si se pudo comprobar; si no, la de ese momento.
- **"Comprobada" es una sola cosa: el `sure` de `private.note_hour`.** Aquí no se define otra vez. Con la fila 3, la única fila de la parte 1 que da por buena una hora sin nada que la respalde, la de los APK de hoy, no puede ocurrir con llave. El teléfono de la parte 3 siempre manda uno de los dos: pedir la llave ya fue un contacto.
- **Basta el último contacto.** Si el teléfono se apagó durante la caída no hay contador, y exigirlo dejaría por revisar todo lo de Beto. Es la misma vara con que hoy se acepta un inicio de turno.
- **Cerrar un turno desde administración (R15) no cierra la llave.** Lo anotado antes del cierre fue de verdad. Si llega algo de después, la función de siempre contesta lo mismo que si Beto lo mandara con su sesión: la llave no le da ni le quita nada.
- **Lo "por revisar" se guarda completo y no mueve nada:** ni turnos, ni puestos, ni rondas, ni alertas. **Es una respuesta final:** el teléfono la borra, y si Beto vuelve a entrar no se manda otra vez. Desde ahí se resuelve solo con "Aplicar". Por eso ningún teléfono empieza a usar esta puerta antes de que ese botón exista: van juntos en la parte 3.

**Lo que se dice de frente.** Comprobar la hora descubre un reloj cambiado, que es lo que puede hacer una persona. No descubre un teléfono abierto a la fuerza y programado para mentir. Contra eso están los límites: solo escribe, solo por Beto, solo de esa entrada, y nada que Beto no pueda hacer con la app abierta.

### Lo que espera a su dueño y su dueño no vuelve

Pasadas 48 horas desde el toque, quien esté usando ese teléfono lo entrega **con su propia sesión**, diciendo de quién es. Queda "por revisar", con los dos nombres. **Nunca se aplica solo,** porque así cualquiera escribiría por otro. Vale para la clave cambiada, la baja y la llave vencida, y así una cuenta de baja sigue sin ningún camino abierto (Isaac, 18 dic) y lo suyo no se pierde. Solo dentro de la misma empresa, solo alguien con un rol de `private.note_kinds` (guarda, supervisor o administrador; nunca un cliente ni un condómino) y hasta 1,000 por día. A quien no le toca se le contesta que espera y no se escribe nada. Antes de las 48 horas la puerta contesta "espera a su dueño" y no escribe nada.

### Dónde se guarda

**En la base:** solo la huella (SHA-256), en `private.note_keys`, sin acceso desde la app. Con la huella no se puede armar la llave: es un número al azar de 32 bytes. Junto a ella: persona, empresa, teléfono, cuándo entró, cuándo se cerró y por qué. Se borra 30 días después de cerrada o vencida.

**En el teléfono** (se construye en la parte 3):

- **La llave, cifrada con una clave que vive en la memoria segura de Android** ([Keystore](https://developer.android.com/privacy-and-security/keystore)): esa clave no se puede sacar del aparato. Ni en la caché ni en las preferencias, que es donde hoy está la del pánico.
- No pide huella ni PIN para usarse, porque tiene que subir sola con la pantalla bloqueada. Después de reiniciar funciona desde el primer desbloqueo: antes, [Android no abre los archivos de la app](https://source.android.com/docs/security/features/encryption/file-based).
- **Lo anotado y las fotos,** en la carpeta privada de la app que no viaja en la copia de Google (`noBackupFilesDir`). **No se cifran con esa misma clave, a propósito:** si un teléfono la pierde, se perdería lo anotado. Si pierde la llave, lo anotado sigue ahí y sube cuando su dueño entre.
- Ni la llave ni lo anotado se escriben en registros de errores.

### Si roban el teléfono con lo pendiente adentro

| Qué | Qué pasa |
|---|---|
| Hay señal antes de que lo reporten | Lo pendiente sube solo y no se pierde |
| Nunca vuelve a tener señal | Se pierde lo que no subió. Es el límite que ya dice la regla base 33 |
| Está bloqueado con PIN | El ladrón no ve nada. Los teléfonos que salieron con Android 10 o más nuevo guardan cifrado; en uno más viejo depende del fabricante |
| **Está desbloqueado o sin PIN** | Ve lo que Beto ve hoy en la app abierta. La llave no le agrega nada: no lee, y con la app ya podría anotar |
| Le sacan los archivos a la fuerza | Podría ver las anotaciones y fotos pendientes, también la foto de un documento. Hoy es igual. Con la llave no puede hablar desde otro aparato: está cifrada con una clave que no sale de ese |

**Qué hace la administración, con botones que ya existen:** cambiarle la clave a Beto, que cierra sus llaves en todos los teléfonos, o quitar ese teléfono de los registrados, que cierra las de todos en ese teléfono. Desde ahí la puerta no recibe nada con ellas. **Recomendación para los teléfonos de la empresa: que tengan PIN.** Es lo único que protege lo que está adentro.

## La puerta: `public.note_send(id, clase, datos, hora, reloj, llave, dueño)`

Una anotación por llamada. **Con la app abierta, entra con la sesión y sin llave. Con la app cerrada o con otra persona adentro, con la llave y como visitante.** Si trae llave, solo cuenta la llave. No tiene ninguna regla propia; pregunta en este orden:

1. **¿De quién es?** La sesión, o la persona de la llave. **Con llave, aquí se preguntan las filas 1 a 3 y el tope de la llave.** Si no pasa, contesta y se va: no gasta lugar en el freno, no guarda lo que le mandaron y no abre ningún aviso.
2. **¿Qué clase es y ese rol puede?** `private.note_kinds`.
3. **¿Hay lugar?** `private.note_turn`.
4. **¿Ya estaba?** Mismo id y misma persona, con respuesta final (`aplicada`, `no_aplicada`, `por_revisar`): la misma respuesta, sin hacer nada. Una que quedó esperando o fallando **se intenta de nuevo** (T8).
5. **La hora.** Anota lo recibido en `private.note_inbox`, un renglón por anotación, y le pregunta la hora a `private.note_read`.
6. **Con llave: ¿vale para esa hora?** `private.note_key_owner`, filas 4 a 7. Si le toca esperar, el renglón queda sin lo que decía. Con sesión no se pregunta: es lo de hoy.
7. **Entra como esa persona** y llama a la función de siempre, por `private.note_do`, igual que `public.panic_answer`. Con llave, el teléfono que se le pasa es el de la llave, no el que digan los datos.
8. **La respuesta.** `private.note_verdict` la traduce y la puerta la anota en ese renglón. Con sesión devuelve además lo que contestó la función, que la pantalla usa hoy. Con llave, no.

Los pasos 1 a 6 son una sola función, `private.note_open`. La usan `public.note_send` y la de la foto, `public.note_photo_open`: así la foto también gasta tope y freno, y no hay dos porteros.

El paso 7 va en su propio bloque. Si la función da error se deshace solo lo suyo, también el "entra como": el renglón queda.

**Tope de una llave:** 1,000 anotaciones en 24 horas. La siguiente espera, no se pierde. El mismo tope vale para lo de otras personas que alguien entrega con su sesión.

**Tope de llaves:** 50 por persona en 24 horas. El teléfono dice cuál es, y eso no se puede comprobar: quien mienta solo logra que lo pendiente de otro en ese teléfono quede por revisar. No se pierde ni se aplica a nombre de nadie más.

### Cómo llega el reloj a la función que lo necesita

**Por el renglón, no por los parámetros.** Lo lee una sola función, `private.note_read`, que después le pregunta a `private.note_hour`. La usan `private.note_take`, que ya llaman 17 funciones desde la parte 1, y las cinco que hoy preguntan la hora por su cuenta antes de escribir: `public.shift_cover_arrive`, `public.cover_cant_arrive`, `public.cover_delay`, `private.patrol_record` y `public.record_location_evidence`.

- **La llamó un APK de hoy, sin puerta:** calcula con lo que la función recibió. Parte 1 tal cual.
- **La llamó la puerta:** lee de su renglón la hora dicha, el reloj y el momento en que entró. Lo que la función haya recibido no cuenta, salvo el piso de "Llegué", que solo ella conoce.
- **Cuál es la anotación en curso lo lee una sola función, `private.note_current`,** y solo contesta si es de quien está adentro. Se la preguntan `note_read` y, por el archivo de su foto, `public.photo_submit`.
- **La hora se pregunta dos veces y cada una decide lo suyo.** `private.note_open` pregunta si la hora dicha se comprobó, para saber si la llave vale: queda en el renglón. La función de siempre pregunta la hora de su registro, con el piso de "Llegué" si lo tiene. De qué registro hay duda lo dice siempre `private.note_receipts`.
- **Además de la hora decidida, devuelve la hora y el reloj como los dijo el teléfono.** `note_take` escribe la constancia con esos.

"La anotación en curso" es un valor de esa sola transacción (`set_config` local, lo mismo que ya usa `public.panic_answer`). **Empieza justo antes de llamar a la función del paso 7 y termina apenas vuelve, bien o con error.** Los avisos se abren después: `public.report_op_saved` también usa `note_take`, y no puede tomar la hora de la anotación. `note_read` comprueba que el renglón exista y sea de esa misma persona.

**Dos tablas, dos preguntas, y ninguna repite a la otra:**

| Tabla | Contesta | Renglones |
|---|---|---|
| `private.note_inbox`, nueva | Qué mandó el teléfono y qué se le contestó | Uno por anotación. Su identidad es el id que nace en el teléfono (T8) |
| `private.note_receipts`, de la parte 1, sin cambios | De qué registro no se pudo comprobar la hora | Uno por registro dudoso. Un cambio de puesto deja tres, porque son tres registros que alguien mira por separado: entrega, recepción y bitácora |

Por la puerta quedan las mismas constancias que por la función de siempre, con las mismas referencias. Si la misma anotación llega primero sin puerta y después con ella, la constancia no se repite: su identidad ya sale de persona, clase, referencia y hora dicha.

**De qué reloj sale "el momento en que entró":** en el primer intento, del que cada función usa hoy (`clock_timestamp()` en "No puedo llegar" y "Voy tarde", `now()` en las demás): `note_read` recibe ese momento, como lo recibe `note_hour`. Desde el segundo intento, de cuando entró el primero, que está en el renglón.

### Quién escribe y quién pregunta

| Qué | Único que lo hace |
|---|---|
| Crear el renglón de `private.note_inbox`, con la ruta de su foto | `private.note_open` |
| Anotar en cada intento con qué llave vino, quién la entregó y si la hora se comprobó | `private.note_open` |
| Ponerle respuesta, motivo, intentos, primer fallo y lo que decía | `public.note_send` |
| Vaciar lo que decía y borrar los vencidos | `private.note_cleanup` |
| Decir que su foto ya se borró | `public.photo_cleanup_done` |
| Escribir en `private.note_receipts` | `private.note_take`, como hoy (R27 no se toca) |
| Preguntarle la hora a `private.note_hour` | `private.note_read`; `private.note_open`, para saber si la llave vale y si ya pasaron 48 horas; `public.note_key_issue`, por la hora de entrada; y las seis que no pasan por la puerta: `private.guard_beat_store`, `private.cover_beat_store`, `private.track_store`, `private.panic_create`, `private.panic_sms_note` y `private.panic_position_set` |

R27 de `una_regla_un_dueno.sql` queda igual. Se suma R29, con estas listas: si otra función escribe en `private.note_inbox`, llama a `private.note_hour`, dice cuál es la anotación en curso, le pone la hora a un mensaje o decide que una foto no tiene dueño, sale en rojo.

**Si se repite,** la hora sale otra vez de los datos del primer envío: no cambia.

### Qué contesta: `private.note_verdict`

La columna de quien cubre copia lo que hoy hace el teléfono, código por código. Lo del guarda cambió con el botón "Aplicar": la regla completa, con lo que se hizo en el momento, está en `docs/disenos/aplicar-lo-que-no-entro.md`, "Qué queda en la lista". C7 compara la tabla con el código.

| Código | Lo del guarda | "Llegué", "No puedo llegar", "Voy tarde" |
|---|---|---|
| Sin error | `aplicada` | `aplicada` |
| 42501, P0001 | `por_revisar`, y **no suena nada**. Iniciar o moverse de puesto en el momento: `no_aplicada` | `no_aplicada`, se le dice a la persona, no suena nada |
| 22023, 22P02, 23503 | `por_revisar`, con la naranja "No se guardó". Iniciar o moverse de puesto en el momento: `no_aplicada`, igual | `no_aplicada`, igual |
| 23505, 23514 | Lo mismo que la fila de arriba | `otra_vez`, sin sonar |
| 57014 y clases 08, 25, 53, 57 y 58 | Falla la llamada entera. El teléfono no recibió respuesta y la conserva | Igual |
| Cualquier otro | `otra_vez`. A los 10 minutos, la naranja "Todavía no se guarda" | `otra_vez`, sin sonar |

**"Llegué" también dice que no sin dar error,** y la puerta lo lee igual que el teléfono de hoy:

| Lo que devuelve | Contesta |
|---|---|
| `ok: true`, también con `late` | `aplicada`, con el mensaje de "ya no contaba" si lo trae |
| `need_key: true` | `espera`: el teléfono pide otra llave del pánico cuando su dueño abra la app, como hoy |
| `ok: false`, cualquier otro (lejos, otro QR, ubicación falsa) | `no_aplicada`, con su mensaje |

Esa llave del pánico viaja en los datos, como hoy, porque es la que hace que después cuente el silencio de ese teléfono. **La puerta no la guarda nunca:** la quita antes de escribir lo que decía la anotación.

| Contesta | Qué hará el teléfono (parte 3) |
|---|---|
| `aplicada`, `por_revisar` | La borra |
| `no_aplicada` | La muestra con su motivo y borra la foto cuando la base confirme que la tiene |
| `espera` | La conserva y la manda en la próxima pasada |
| `otra_vez` | La conserva y espera los segundos que le dijeron |
| Nada: no hubo respuesta | La conserva y espera cada vez más ("Cómo vuelve el teléfono") |

- **Los avisos son los de hoy y los abren las mismas funciones:** `public.report_rejected_op` y, cuando entra, `public.report_op_saved`. Hoy los pide el teléfono; por la puerta los pide la base, a nombre de Beto. **Suenan a los mismos y por lo mismo.** Los extras internos (ubicación de un registro, "se guardó") no avisan, como hoy. Lo de la garita tampoco: hoy esos avisos son solo de guardas.
- **Quién dispara los 10 minutos (T6):** el intento que llega pasados 10 minutos del primer fallo, que está en el renglón. Con la app abierta hay uno cada 45 segundos, como hoy, o cada 5 minutos como mucho si la base no contesta. Con la app cerrada, el que toque: Android no deja despertar una tarea más seguido que [cada 15 minutos](https://developer.android.com/reference/androidx/work/PeriodicWorkRequest).
- **Lo que decía una `no_aplicada` (T8):** se guarda entero 90 días, con su foto, y luego quedan solo clase, quién, hora y motivo. Lo "por revisar" se queda entero hasta que alguien lo resuelva.

### El freno: `private.note_turn`

- Deja entrar 4 anotaciones a la vez en total y 2 por empresa. Si no hay lugar no hace fila: contesta en el acto `otra_vez`, con una espera de 5 a 20 segundos al azar. Eso no cuenta como falla.
- Pide los lugares de uno en uno y sale en cuanto tiene el suyo: una llamada nunca ocupa dos.
- Esperar un candado dura 1 segundo como mucho, y la llamada entera 8, el tope de `public.panic_answer`. Si el candado es el de su propio renglón, porque la misma anotación está entrando por otro lado, falla la llamada entera y el teléfono la conserva.
- **Por la puerta se piden los mismos candados que hoy y en el mismo orden**, porque llama a las mismas funciones. Los lugares del freno no entran en ese orden: se piden con `pg_try_advisory_xact_lock`, que contesta en el acto y no espera a nadie. La prueba lo exige: si `private.note_turn` esperara, o si otra función pidiera esos lugares, sale en rojo.
- **Dos avisos en una misma llamada.** Si no se acepta una acción que ya tenía su alerta, `public.report_rejected_op` y `public.report_op_saved` pueden tocar una segunda alerta. En ese caso lo que hizo la función rechazada ya se deshizo, y con ello sus candados. **Cuando la anotación sí entra después de un "Todavía no se guarda", no se deshizo nada:** ahí la puerta le pregunta a `private.op_retry_alert` cuál es y lo pide con `for no key update nowait`. Si alguien lo tiene, la llamada falla entera, no queda nada a medias, y el teléfono la conserva y la manda otra vez. Nunca se corta el pánico ni a quien atiende el aviso. Por eso `public.note_send`, `public.report_rejected_op` y `public.report_op_saved` quedan declaradas en la lista de la prueba, con ese motivo.
- **El pánico no lo pregunta, porque no pasa por aquí.**

### La medida del freno (C22)

**Qué se exige.** 100 teléfonos con 200 anotaciones cada uno suben a la vez, con un pánico y un "Voy" cada 5 segundos por su carril. Pasa si los dos quedan guardados en menos de 1 segundo en 95 de cada 100 y nunca en más de 3; no falla ningún latido; no se pierde ni se repite nada; y todo sube en menos de 30 minutos. **La carga y los límites son los de la versión 12.** Cambia dónde y cuándo:

| Cuándo | Dónde | Si no pasa |
|---|---|---|
| Antes de programar la parte 3 | Base local con el tamaño de la máquina de 2 GB: 2 procesadores, 5 conexiones y 128 MB apartados, como la real | La parte 3 no empieza |
| Antes del primer cliente | Staging, por internet, con la misma máquina de 2 GB que tendrá la real | No entra el primer cliente |

**Lo medido, todo por la dirección pública:**

| Dónde | Teléfonos y anotaciones | Resultado |
|---|---|---|
| Local, tamaño de 2 GB | 100 con 200 | **Pasa.** 20,000 en 145 segundos, una vez cada una; el peor pánico, 73 milésimas; el peor "Voy", 50; ningún latido falló de 245. Toda la base y sus servicios usaron unos 620 MB |
| Staging, máquina gratis | 10 con 30 | Pasa una vez: 300 en 24 segundos |
| Staging, máquina gratis | 10 con 200 | **No pasa.** Se atora al primer minuto y no se suelta: 517 de 2,000 en 19 minutos, y la mayoría de los pánicos sin respuesta |
| Staging, máquina gratis | 30 con 30 | No pasa, tres veces |
| Staging, máquina gratis | 100 con 30 | No pasa. 69 de 3,000 en 7 minutos |
| Staging, máquina gratis | 100 sin nada que subir | No pasa. 95 de cada 100 pánicos en 6.5 segundos, y falla un latido |

**La causa es la memoria.** La máquina gratis tiene 406 MB, y en reposo ya tiene 473 pasados al disco. En las medidas que se atoran, el procesador pasa 8 de cada 10 momentos esperando a que la memoria vaya y venga del disco, y nadie le quita procesador desde afuera. No hay filas por candados: lo que tarda milésimas en local tarda segundos ahí. Se ve con `ci/staging-maquina.mjs`, corridas 52950582225 y 52953446732.

**Por qué no se arregla con el 4 y el 2.** `private.note_turn` contesta cuando la llamada ya tiene una de las 5 conexiones, y son las conexiones las que se llenan. Además, 100 teléfonos sin nada que subir ya pasan a esa máquina de su límite: ahí el freno ni participa.

**Por qué la parte 3 no espera a staging.** En la gratis no pasa ni con 10 teléfonos: esperar ahí es esperar algo que ningún código de la parte 3 da. La máquina de 2 GB ya está decidida para el primer cliente. **Lo que no se afloja:** ningún cliente entra sin los 100 en verde en la nube.

**Lo que esto deja dicho de hoy:** mientras la máquina sea la gratis, muchos teléfonos subiendo a la vez pueden atorar la base y dejar un pánico sin respuesta. Es otra razón para que el teléfono no insista ("Cómo vuelve el teléfono") y para el segundo camino del pánico, que es otra tarea.

### Cómo vuelve el teléfono (parte 3)

Con la base lenta, insistir seguido la termina de atorar. Lo decide un solo lugar del teléfono, para todo lo que está en el cuaderno:

| Qué pasó | Cuándo manda |
|---|---|
| Volvió la señal, o se abrió la app con cosas guardadas | En un momento al azar de los primeros 45 segundos |
| Entró | La siguiente, de una en una y en orden |
| `otra_vez` | Pasados los segundos que le dijeron |
| Sin respuesta, o error del servidor | La misma, con el mismo id, a los 45 segundos; después a los 90, a los 180, y cada 5 minutos como mucho. De cada espera, la segunda mitad es al azar |
| Volvió a contestar | La cuenta empieza de cero |
| El guarda toca "Intentar ahora" | En el acto |

- **Lo que el guarda anota en el momento, con señal y sin nada pendiente, sale en el acto, como hoy.** Repartirse es solo para lo que estaba guardado.
- **El pánico, el "Voy" y el latido no esperan nada de esto:** van por su carril.
- **En pantalla sigue diciendo lo que falta por subir,** como hoy. Nada se borra por haber esperado.
- Hoy la app hace una pasada cada 45 segundos y la corta si no hay respuesta, sin esperar más cada vez. Eso se reemplaza, no se suma.
- Su prueba, en la parte 3: con un servidor que no contesta, las esperas crecen y nunca pasan de 5 minutos; con 100 teléfonos, ningún segundo junta más de unos pocos envíos; con el cuaderno esperando, el pánico sale en el acto. La medida ya usa este ritmo (`e2e/medida-cuaderno/medir.mjs`).

### Las fotos: función `note-photo`

Recibe en un solo envío la foto y su anotación: la misma sesión o llave, clase, id, datos, hora y reloj. Le pasa la anotación a `public.note_photo_open`, con la identidad de quien llama. Esa hace los pasos 1 a 6, deja el renglón y contesta en qué archivo va. La función la guarda ahí **y no le da al teléfono ningún enlace ni acceso.** El envío se corta al pasar de 4 MB mientras llega, diga lo que diga la cabecera; el tope de cada archivo lo pone su carpeta. La ruta sale de `private.note_photo_path`: las mismas de hoy, empresa, sitio e id. **Si ese id ya es de algo que hizo otra persona, no se guarda.** La foto pedida usa hoy el id del pedido, que no nace en el teléfono y lo pueden contestar dos guardas: por la puerta va siempre con el id de su anotación, y cada quien tiene su archivo. El pedido queda hecho con la foto del primero que llega completo; la del otro, que nadie usa, se borra a los 90 días. **Nunca reemplaza un archivo:** si ya hay uno, contesta que la foto ya está, que es lo que el teléfono entiende hoy. No hay archivos a medias que reparar: una subida cortada no llega entera a la función y no deja archivo.

| Pasa | Contesta |
|---|---|
| Quedó guardada, o ya estaba | `saved: true` |
| No le toca todavía, o no se acepta | Lo mismo que la puerta: `espera`, `otra_vez` o `no_aplicada`, con su motivo |
| La base la rechaza, o el archivo es muy grande o no es una foto | El código de siempre (42501, 22023), y el teléfono hace lo de la tabla de arriba |
| No llegó entera, o no se pudo guardar | Error 503. El teléfono la conserva |

**La foto primero y la anotación después, siempre (parte 3).** Con `saved: true`, el teléfono manda la misma anotación, con el mismo id, por `public.note_send`: esa la aplica. **Si la foto no se acepta, la manda igual:** ahí queda escrito por qué no y sale la naranja de hoy, una sola vez. Con `espera`, `otra_vez` o 503 no manda la anotación: guarda las dos y vuelve a empezar por la foto.

## Qué más cambia

| Función de hoy | Qué hace hoy | Qué cambia |
|---|---|---|
| `public.alert_reply`, `public.fault_reply`, `public.case_consequence_answer` | Ponen la hora de entrada: no reciben ninguna | La piden a `note_take`: con puerta, la del toque; sin puerta, ahora, como hoy. Con puerta y tarde, el mensaje dice a qué hora se escribió (`private.note_said`). El renglón del mensaje sigue con su hora de llegada, porque de ella salen "sin leer", el orden y el tope de 3 versiones; la del toque va en `guard_reply_at`, en `answered_at` y en la bitácora. `public.alert_reply` descarta el repetido antes de preguntar la hora |
| `public.report_op_saved`, `public.report_rejected_op` | Buscan cada una el aviso que se sigue intentando | Le preguntan a `private.op_retry_alert`. Hacen lo mismo |
| `public.password_reset_effects` | Avisa que la clave cambió | Además cierra sus llaves del cuaderno. **No toca la del pánico** |
| `private.on_account_deactivated` | Cierra sesiones y borra las llaves del pánico | Además cierra las del cuaderno |
| `public.phone_decide` | Aprueba o quita un teléfono registrado | Al quitarlo, cierra las llaves del cuaderno de ese teléfono |
| `public.phone_key_link` | Pasa los datos de un teléfono a su identidad estable | También las llaves del cuaderno, **las de todos los que entraron en ese teléfono** y son de esa empresa, no solo las de quien la llama. Es el mismo aparato: si se movieran solo las de Juan, la base no vería que entró donde estaba Beto |
| `private.note_take` | Pregunta la hora y anota si no se comprobó | Se la pregunta a `private.note_read`. La constancia se escribe igual que hoy |
| `public.shift_cover_arrive`, `public.cover_cant_arrive`, `public.cover_delay`, `private.patrol_record`, `public.record_location_evidence` | Le preguntan a `private.note_hour` para decidir | Le preguntan a `private.note_read`. Sin puerta contesta lo mismo |
| `public.photo_submit` | Usa el archivo con el id del pedido | Por la puerta, el de esa anotación (`private.note_current`). Sin puerta, el de hoy |
| `private.can_view_photo_report` | Quien pidió la foto la ve si el archivo se llama como su pedido | La ve si es la foto que quedó escrita en su pedido. En pantalla ve lo mismo que hoy. Es más estrecho: ya no puede abrir un archivo subido y todavía sin entregar |
| `public.photo_cleanup_batch` | Dice qué fotos viejas borrar | Suma, a los 90 días, las que llegaron por la puerta y ningún registro usa (`private.note_photo_used`) |
| `public.photo_cleanup_done` | Marca las borradas | Marca también esas. Gana un parámetro: se borra la firma de antes y se crea la nueva |
| `supabase/functions/photo-cleanup` | Borra de tres carpetas | Suma la de fotos de incidente, y pasa lo del cuaderno aparte |
| `ci/publicar-funciones.sh` y `ci/barrera/publicacion_prueba.sh` | Dos funciones se publican sin verificación de sesión en la entrada | Tres: se suma `note-photo` |
| `.github/workflows/matriz-local.yml` | Ataca la base del PR | Corre también C23 contra Storage de verdad |

Las tres que cierran llaman a `private.note_key_close`, la única que escribe el cierre. **`public.panic_ticket_issue`, `private.panic_by_ticket`, `public.guard_beat_ticket`, `public.guard_track_send`, `public.panic_lane_state` y `public.panic_lane_sms` no se tocan.**

**Clases que acepta en esta parte** (`private.note_kinds`): las que hoy ya se guardan para después, y ninguna más. Inicio, recibir, entregar, cambio de puesto, ingreso, salida, novedad, incidente, ubicación de un registro, punto de ronda, "no puedo dejar el puesto", respuestas a alerta, falta, consecuencia y "¿Qué pasó?", salto de reloj, "Llegué", "No puedo llegar" y "Voy tarde"; ingreso y salida de la garita; y las fotos de documento, novedad, inicio, foto pedida, ronda y la de "Llegué". Cada clase dice rol, grupo de la tabla de arriba y si avisa. `private.note_do` tiene cada llamada escrita, sin armar nombres al vuelo. Una clase que no está: `no_aplicada`.

- Nuevas: `public.note_send`, `public.note_photo_open`, `public.note_key_issue`, `private.note_open`, `private.note_read`, `private.note_said`, `private.note_current`, `private.note_photo_used`, `private.op_retry_alert`, `private.note_key_close`, `private.note_do`, `private.note_cleanup`, la tabla `private.note_keys` y la función de servidor `supabase/functions/note-photo`.
- `private.note_inbox`, tabla nueva sin acceso desde la app: persona, empresa, clase, hora dicha, reloj, cuándo entró, si la hora se comprobó, respuesta, motivo, intentos, primer fallo, con qué llave, quién la entregó, la foto y lo que decía. `private.note_receipts` y `public.note_doubts` no cambian.
- `public.fault_reply` y `public.case_consequence_answer` las toca también el PR 313, abierto: la migración parte del texto que esté publicado ese día.
- `private.note_cleanup`, una vez al día: borra lo que decía una `no_aplicada` a los 90 días, los renglones aplicados y con hora segura a los 90 (si su foto no la usa nadie, después de borrarla), y las llaves 30 días después de cerradas o vencidas.
- Un renglón aplicado se puede borrar sin riesgo: si la misma anotación llegara después, el hecho lleva el mismo id y la función de siempre contesta "ya estaba".
- `supabase/tests/una_regla_un_dueno.sql`: entran las cinco dueñas y la regla de quién escribe y quién pregunta.
- `supabase/tests/dos_conexiones/comun/`: el lector y el espía de candados aprenden la puerta, y su lista suma los caminos que empiezan en `public.note_send`. La matriz que cruza las acciones de dos en dos suma la puerta. `orden_de_candados.sh` lee sus dos copias con errores una después de la otra: juntas pedían más de 13 GB, ya antes de la puerta.
- `registro-datos-legal`: lo recibido, lo que decían y llaves.

## Qué se borra

- La firma de hoy de `public.photo_cleanup_done`, de tres listas: queda una sola, de cuatro. De reglas repetidas no se borra nada en la base, porque hoy no existe esta puerta.
- En la parte 3, no en este PR: las dos listas de códigos del teléfono, cuando el cuaderno empiece a usar la puerta. Hasta entonces nadie las repite, porque nadie la llama.

## Mensajes

**Hoy, ninguno nuevo en pantalla:** nadie usa la puerta todavía. Los motivos son los que cada función ya escribe hoy. Los de "espera a su dueño" y "por revisar" se muestran desde la parte 3 y van en su lista.

**Uno queda listo para la parte 3,** y lo leen supervisor, monitoreo y administración donde hoy leen la respuesta del guarda (a una alerta, a una falta o a una consecuencia). Solo si llegó tarde, al final de lo que escribió:

| Cuándo | Qué se agrega |
|---|---|
| La hora se comprobó | "(escrito a las 6:50 AM)" |
| No se pudo comprobar | "(su teléfono marcaba las 6:50 AM, sin comprobar)" |

Si es de otro día, lleva el día, como toda hora del sistema. Al guarda nunca se le corta nada: si con eso pasa de 600 letras, no se agrega, y la hora queda en la bitácora y en lo recibido.

## Qué pasa si

| Rol | Caso | Qué pasa |
|---|---|---|
| Guarda | Beto anotó a las 6:50, salió sin señal, y Juan entra a las 7:00 | Lo de Beto entra a su nombre y con su hora |
| Guarda | Juan entró sin internet a las 7:00 y la señal vuelve a las 10:00 | Lo de Beto entra con su llave. Lo de Juan, cuando la app compruebe su clave: ahí nace la suya |
| Guarda | Con la llave de Beto llega algo de las 7:10 | Por revisar. No mueve nada |
| Guarda | Beto atrasa el reloj para que algo de las 7:10 parezca de las 6:50 | El contador lo descubre. Si reinició y no se puede comprobar, por revisar |
| Guarda | Lo mandaron de emergencia e inicia antes de quedar asignado (R12) | Espera sin sonar, y entra solo al asignarlo, como hoy |
| Guarda | Le cambiaron la clave con cosas sin subir | Esperan a que entre con la nueva, y entran |
| Guarda | Le cambiaron la clave y pide auxilio antes de entrar | **Sale, como hoy:** es otra llave |
| Guarda | Deja la app cerrada y vuelve la señal | Sube con la llave |
| Guarda | El envío se cortó justo al contestar | Lo manda otra vez y recibe la misma respuesta. Un solo registro |
| Supervisor | A Beto no le aceptaron un relevo | Le llega la naranja de hoy, con Beto adentro o no |
| Supervisor | Beto contestó la alerta a las 6:50 y su respuesta entra a las 10:00 | La ve como nueva a las 10:00, y el mensaje dice que la escribió a las 6:50 |
| Supervisor | Tocó "Llegué" sin señal y cerró la app | Sube con su llave, con la hora del toque |
| Administración | Da de baja a Beto con cosas sin subir | Con su llave no entra nada. A las 48 horas las entrega quien use el teléfono, por revisar |
| Administración | Roban un teléfono | Le cambia la clave a Beto o quita el teléfono: la llave deja de servir |
| Monitoreo | | Nada cambia |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Cada clase entra por la puerta y deja lo mismo que por su función de siempre. La lista y `private.note_do` tienen las mismas | `supabase/tests/puerta_clases.sql` |
| C2 | Novedad, ingreso y punto de ronda de hace 10 h con contador: hora del toque, segura. Sin la puerta: lo de la parte 1 | `supabase/tests/puerta_hora.sql` |
| C3 | Respuesta a alerta, a falta y a consecuencia: por la puerta, la hora del toque, y el mensaje la dice; sin ella, ahora y sin agregar nada. Repetida, una sola constancia | `supabase/tests/puerta_hora.sql` |
| C4 | Un cambio de puesto, que son tres escrituras: una sola hora. Sin comprobar, por la puerta quedan las mismas tres constancias que sin ella, con sus referencias; y un renglón en lo recibido | `supabase/tests/puerta_hora.sql` |
| C5 | La misma anotación primero sin puerta y después con ella: una constancia y un registro. El segundo envío con otra hora: vale la del primero | `supabase/tests/puerta_hora.sql` |
| C6 | "Llegué" por la puerta respeta el piso de cuando lo mandaron. Si por el piso queda duda, la dice la constancia, aunque la hora dicha esté comprobada | `supabase/tests/puerta_hora.sql` |
| C7 | **Cada código, en cada grupo, da lo mismo que hoy hace el teléfono,** leyendo la misma lista de ejemplos que una prueba le pasa al código de hoy | `supabase/tests/puerta_respuestas.sql`, `test/respuestas_de_hoy_test.dart` |
| C8 | 42501 y P0001 del guarda: esperan, no abren ninguna alerta, y entran al asignarlo | `supabase/tests/puerta_respuestas.sql` |
| C9 | Un `otra_vez` o un `espera` se vuelve a intentar; una respuesta final no se repite | `supabase/tests/puerta_respuestas.sql` |
| C10 | "No se guardó", "Todavía no se guarda" al primer intento pasados 10 minutos, y "Se guardó a las…": las mismas alertas, a los mismos, una vez. A los 9 minutos, ninguna | `supabase/tests/puerta_avisos.sql` |
| C11 | El tope de 50 llaves por día. Las siete filas de la llave, una por una, y sus dos bordes: el instante en que entró Juan y las 48 horas | `supabase/tests/puerta_llave.sql` |
| C12 | Con la llave: hora dicha anterior y contador que la desmiente, no vale. Reiniciado, con último contacto: vale. Sin contador ni contacto, espera **en los dos casos:** nadie más entró, y ya entró Juan | `supabase/tests/puerta_llave.sql` |
| C13 | Un inicio, un relevo y un cambio de puesto "por revisar" no mueven ningún turno, puesto, ronda ni alerta | `supabase/tests/puerta_llave.sql` |
| C14 | **Con la llave no se puede nada más:** se prueba contra todas las funciones y tablas abiertas a visitantes, y la respuesta de la puerta no trae datos | `supabase/tests/puerta_llave_solo_entrega.sql` |
| C15 | Ni la llave del cuaderno sirve para el pánico, ni la del pánico para el cuaderno | `supabase/tests/puerta_llave_solo_entrega.sql` |
| C16 | Clave cambiada, baja, teléfono quitado, llave vencida y llave inventada: no entra nada **y no queda escrito nada**: ni renglón, ni alerta, ni lugar gastado. Con clave cambiada, **el pánico entra** | `supabase/tests/puerta_llave.sql` |
| C17 | A las 48 h, entregado por otro con su sesión: por revisar, con los dos nombres. Antes, de otra empresa, por un cliente o un condómino, o después de 1,000 en un día, no, y sin escribir nada | `supabase/tests/puerta_llave.sql` |
| C18 | Otra empresa no puede entregar, cerrar ni ver nada de esta | `supabase/tests/puerta_llave.sql` |
| C19 | La misma anotación dos veces, y dos a la vez, una con sesión y otra con llave: un registro, una respuesta | `supabase/tests/dos_conexiones/puerta_a_la_vez.sh` |
| C20 | Juan entra a la vez que sube lo de Beto: todo queda aplicado o por revisar, nada perdido ni a nombre de otro | `supabase/tests/dos_conexiones/puerta_a_la_vez.sh` |
| C21 | Con el freno lleno, una novedad recibe `otra_vez` y un pánico entra sin esperar | `supabase/tests/dos_conexiones/puerta_a_la_vez.sh` |
| C22 | La medida del freno | `supabase/tests/dos_conexiones/vuelta_de_muchos.sh` |
| C23 | La foto queda solo en su archivo; no se reemplaza, antes ni después de aplicada; una subida cortada no deja archivo; un envío muy grande se corta aunque no diga cuánto pesa; al teléfono no se le da ningún enlace y con la llave no se puede leer | `ci/matriz-roles/fotos-cuaderno.mjs` (contra Storage de verdad), `supabase/functions/note-photo/foto_test.ts` |
| C24 | A los 90 días se borra lo que decía una no aplicada, y toda foto que ningún registro use; lo por revisar se queda; las llaves, a los 30 | `supabase/tests/puerta_respuestas.sql` |
| C26 | Un teléfono pasa a su identidad estable cuando la app la usa Juan, con la llave de Beto viva: se mueven las dos, y la de Beto queda cerrada desde que entró Juan | `supabase/tests/puerta_llave.sql` |
| C27 | Administración cierra el turno de Beto (R15): lo anotado antes entra; una entrega de después contesta lo mismo que con su sesión | `supabase/tests/puerta_llave.sql` |
| C25 | En la base no está la llave, solo su huella. Solo `private.note_key_owner` lee la tabla para decidir y solo `private.note_key_close` la cierra. Nadie más escribe en lo recibido ni le pregunta a `private.note_hour` | `supabase/tests/una_regla_un_dueno.sql` |
| C28 | "Llegué" por la puerta: entra, entra tarde, está lejos, y sin llave del pánico espera. Esa llave no queda escrita en ninguna parte | `supabase/tests/puerta_respuestas.sql` |
| C29 | Una anotación con hora comprobada **no** sale como dudosa; una sin comprobar, sí. El aviso "Se guardó" lleva su propia hora y no cambia nada de la anotación | `supabase/tests/puerta_hora.sql` |
| C30 | La garita entra con su sesión, no puede pedir llave, y un "no" suyo no abre alerta | `supabase/tests/puerta_clases.sql` |
| C31 | Guardar una foto: gasta tope, no se guarda en el id de algo que hizo otro. Dos contestan el mismo pedido: cada foto en su archivo, el pedido queda con la del que llegó completo, y quien la pidió ve solo esa. Lo mismo si uno contesta con la app de hoy y otro por la puerta, en los dos órdenes. La que no se acepta: al mandar la anotación queda escrito por qué, con un solo aviso | `supabase/tests/puerta_llave_solo_entrega.sql` |
| C32 | Las cinco que preguntan la hora antes de escribir deciden con la del renglón, también en el segundo intento. En el primero, "No puedo llegar" y "Voy tarde" siguen con `clock_timestamp()` | `supabase/tests/puerta_hora.sql` |
| C33 | Publicar con gente adentro: un "No puedo llegar" y un "no puedo dejar el puesto" con hora sin comprobar, a medias con el texto de antes, dejan su alerta y su constancia como en calma | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C34 | Por la puerta nadie traba a nadie: cada acción toma los mismos candados y en el mismo orden que hoy, leído en el código y medido al ejecutar; y cruzada con cada una de las otras acciones en el mismo instante, ningún choque. Sale en rojo si el freno espera o si otra función pide sus lugares | `supabase/tests/dos_conexiones/orden_de_candados.sh`, `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` y su `_2` |
| C35 | Dos que se cruzan: lo que por fin entra y otra acción que tiene su aviso y espera desde antes. Cede la puerta, la otra termina, y al repetir entra una vez y el aviso se cierra | `supabase/tests/dos_conexiones/puerta_a_la_vez.sh` |

Todos salen en rojo hoy, porque la puerta no existe, salvo las que cuidan lo que no puede cambiar: el pánico de C16, el teléfono de hoy de C7 y C33.

## Publicar

Una migración: agrega tablas, columnas y funciones, y cambia las que están en la tabla de arriba. Nadie llama a la puerta hasta la parte 3. **Lo que ya empezó no se daña:** una acción a medias termina con el texto de antes, que pregunta a `private.note_hour` y escribe la constancia en la misma tabla. Las dos siguen igual, así que queda lo mismo que en calma (C33). Entre la migración y la función de servidor, `photo-cleanup` publicada sigue sirviendo: `public.photo_cleanup_done` tiene un parámetro más, con valor de fábrica, y la llamada de antes la encuentra. Tampoco recibe nada nuevo que borrar: lo del cuaderno empieza a los 90 días. El pánico no toca ninguna de estas tablas ni funciones. La función de servidor sale después, por el CI. Volver atrás: otra migración con el texto anterior.

## Decidido por Claude

- **La llave aparte del cuaderno.** Para mostrarle a Isaac: "Cuando un guarda entra con internet, la app guarda sola una llave interna que solo sirve para entregar lo que él anotó ahí. Nadie la ve ni acepta nada. Así lo de Beto sube aunque Juan ya haya entrado o la app esté cerrada. No abre la app, no deja ver nada y no toca el pánico. Si roban el teléfono, usted le cambia la clave a Beto y esa llave muere." Ya se le mostró. **Ninguna pantalla le pide nada a nadie por esto, con señal ni sin ella.**
- Lo que no se pueda comprobar con esa llave queda por revisar y no mueve turnos.
- Lo de alguien que no vuelve lo entrega otro a las 48 horas, sin aplicarse.
- Quitar un teléfono registrado cierra también sus llaves del cuaderno.
- 30 días de vida, 1,000 anotaciones por día y por llave, 50 llaves por persona al día, 90 días lo no aplicado.
- Lo de otra persona no lo entrega un cliente ni un condómino, y hasta 1,000 por día.
- La foto pedida va con el id de su anotación. Si dos guardas contestan el mismo pedido, vale la del primero que llega completo; la del segundo queda `aplicada` y su foto se borra a los 90 días.
- La foto pasa por `note-photo` (V1), y el mensaje tardío dice a qué hora se escribió (V3).
- El freno: 4 y 2.
- La medida de 100 teléfonos se exige en una base local del tamaño de 2 GB para la parte 3, y en la nube antes del primer cliente (MD2).
- El ritmo con que vuelve el teléfono (MD4).

La primera ya se le mostró a Isaac. Las demás: `no cambia quién puede, a quién le suena ni quién responde`.

## Lo que esta parte no trae

- **"Voy" con más de 30 minutos y "fue un error" que se reintenta** (filas del pánico en la tabla de errores, y T7). Van en la parte 5, por el carril del pánico. Ahí `public.panic_coming` y `public.panic_guard_cancel` recibirán la hora del toque. Un "Voy" que entra tarde queda anotado con su hora, **no pone a nadie "en camino ahora" ni calla nada.**
- **El botón "Aplicar"** (N3), que Isaac ya aprobó (regla base 33): lo ven el supervisor del sitio y administración, primero corrigen la causa y después lo tocan. Entra a nombre de su dueño y con su hora, queda quién lo tocó y la marca "inicio sin asignación" para el administrador. Se construye en la parte 3. Esta parte ya le deja lo que necesita: la anotación completa, su hora, su motivo y quién la entregó.
- **Un inicio sin asignación ya no entra solo al asignarlo: espera el toque.** Era la pregunta abierta de esta parte. La contesta `docs/disenos/aplicar-lo-que-no-entro.md` e Isaac dijo que sí el 31 de diciembre.
- **Que el latido le cueste menos a la base.** La medida mostró que casi todo su tiempo es la pregunta "¿cómo está este turno?" (`private.shift_facts`), que se hace unas 8 veces por latido y se prepara de cero cada vez. Baja el tiempo, no la memoria, y toca turnos: va en su propio diseño.

## Respuesta a las revisiones

| Hueco | Respuesta |
|---|---|
| T4 | Llave aparte. La hora que se compara es la comprobada, y que entró otro lo sabe la base. C11 a C16 |
| T5 | La tabla de códigos y C7. Ninguna naranja nueva |
| T6 | El primer intento pasados los 10 minutos. C10 |
| T7 | Fuera de esta parte, con su lugar dicho arriba |
| T8 | Una identidad (C5), respuestas finales (C9), 90 días (C24) |
| W1 | Lo que no depende de la hora va en el paso 1, antes del freno y de escribir. C16 |
| W2 | Una sola definición, la de la parte 1, y basta el último contacto. C12 |
| W3 | `public.phone_key_link`. C26 |
| W4 | "Por revisar" es final. Dicho |
| W5 | La baja solo en la fila 2; R15 no cierra la llave. C27 |
| P1 a P6, M1, M2 | Arriba. C17, C31, C23, C21, C25, C11 y C24 |
| L1 | "El freno". C34 |
| L2, L3 | "El freno", C35 y C31 |
| L4 | `private.op_retry_alert`. C25 y `supabase/tests/aviso_todavia_no_se_guarda.sql` |
| M3 | Dicho en "Cómo llega el reloj". C6 |
| M4 | La foto primero, siempre. La parte 3 lo prueba |
| W6 | Ya no hay enlace de subida, y nunca se reemplaza. C23 |
| X1 | Es la fila 3 de la dueña, con una sola respuesta. La puerta ya no exige nada. C12 |
| X2 | Se mueven las de todos. C26 |
| Y1 a Y7 | C4 y C29, C32, C28, C28, C30, C31 y C24 |
| Z1 | Dos tablas. Las constancias quedan como hoy, y "en curso" termina antes de avisar. C4, C5, C29 |
| Z2 | "Quién escribe y quién pregunta". C25 |

## Qué no se comprobó

Las fotos se probaron contra un Storage local, no en staging, y nada en un teléfono. Que 100 teléfonos pasen en la nube con 2 GB no está medido: la base local imita la memoria, los procesadores y las conexiones, pero no el disco, la red ni la velocidad de esos procesadores, y corre sin los avisos en vivo. Se mide antes del primer cliente. Que el Storage de la nube se porte igual que el local se deduce de que es el mismo programa. Que la memoria segura funcione igual en los teléfonos reales (Redmi, Huawei, Samsung) se comprueba en la parte 3.
