# Diseño: la app sube todo por la puerta

Segundo paso de la parte 3 de "sin perder información" (regla base 33). Va después del botón "Aplicar" (`docs/disenos/aplicar-lo-que-no-entro.md`). Cuenta con el aviso de quien llegó y no puede recibir (PR 329, ya publicado), que agregó una anotación nueva, `no_entry`.

Cambia el teléfono: todo lo que se anota va a **un solo cuaderno**, lo manda **un solo cartero**, y qué hacer con cada respuesta lo dice la base. Este paso es **con la app abierta y a nombre de quien entró**. Subir con la app cerrada, o lo de Beto cuando ya entró Juan, es el paso siguiente: usa este mismo cuaderno y este mismo cartero.

## Causa raíz

**Lo que pasa.** Beto anota sin señal su inicio, una visita con foto y una ronda. Que eso suba depende de qué pantalla lo guardó: cada una tiene su cuaderno, su reloj para reintentar y su lista de errores. La misma respuesta de la base se guarda en una, se borra en otra y se repite sin fin en otra.

**Por qué.** Nace en la app. Cada función nueva trajo su propia manera de esperar la señal.

| Regla | Hoy se decide en | Queda en |
|---|---|---|
| Dónde se guarda lo anotado y en qué orden sale | 4 cuadernos: el del guarda, el de la garita, el de "Llegué" y el de "No puedo llegar" | 1 |
| Cuándo se reintenta | 3 relojes: `lib/screens/guard/guard_home.dart` y `lib/screens/supervisor/cover_active.dart`, cada 45 segundos, y `lib/screens/gate/gate_session.dart`, cada 30 | 1 |
| Si un "no" es para siempre | 2 listas de códigos en la app, y la de la base | 1, en la base |
| Qué pasa con lo que depende de algo que no entró (la foto de una visita, la ronda del puesto nuevo) | 4 partes de `lib/screens/guard/guard_store.dart` | 1, en la base |

**Qué más sale de ahí:** una llegada rechazada se borra con su foto; la foto de un registro rechazado se borra en el acto; con la base lenta, todos los teléfonos insisten cada 45 segundos y la terminan de atorar; y casi todos los registros suben sin el contador del teléfono, así que su hora no se puede comprobar.

El pánico, "Voy", "fue un error" y el latido no se tocan: van por su carril (parte 5).

## Función dueña de la regla

- Qué está guardado en el teléfono y en qué orden: `lib/notebook/notebook.dart`
- Cuándo se manda y qué se hace con la respuesta: `lib/notebook/note_sender.dart`
- Qué pasa con lo que depende de otra anotación: `private.note_after`
- Qué se puede guardar para después: `private.note_kinds`
- Si un cambio de puesto llega tarde y ya hubo otro movimiento: `public.rotate_post`
- Entregar el puesto que el sistema le tenía a quien se cambió y se fue: `private.note_left_post`
- Si la foto de una anotación ya no va a llegar: `private.note_do`
- Qué le dice la lista a quien revisa algo que va detrás de otro: `private.note_fix`, que se lo pregunta a `private.note_after`

## Cómo decide

### El cuaderno

- **Una anotación, un archivo**, en la carpeta privada de la app que no viaja en la copia de Google. Hoy todo es un solo texto que se reescribe entero cada vez: si se daña, se pierde todo junto.
- **Se guarda antes de decirle nada a la persona.** Se escribe aparte, se asegura en el disco y recién ahí toma su nombre: si el teléfono se apaga en medio, está entera o no está.
- Lleva quién la hizo, qué es, la hora del toque, el contador del teléfono y un número de orden. **El orden es ese número, no la hora:** el reloj puede atrasarse.
- La foto va en la misma carpeta, con el nombre de su anotación.
- En el navegador, que no tiene carpeta, sigue en el almacenamiento de la página, detrás de la misma pieza.
- Cada quien ve solo lo suyo.

### El cartero

Uno para toda la app. Manda de una en una y en orden, por `public.note_send`. Las que llevan foto van primero por `note-photo` y después por la puerta, con el mismo identificador. El ritmo es el de `docs/disenos/la-puerta-del-cuaderno.md`, "Cómo vuelve el teléfono". Las pantallas ya no tienen reloj de envío: guardan, y el cartero se entera.

| La base contesta | Qué hace el cartero |
|---|---|
| `aplicada` | La borra, con su foto |
| `por_revisar` | La borra, con su foto: ya está completa en el sistema. Deja un renglón que dice que quedó por revisar |
| `no_aplicada` | La quita de lo pendiente, con su foto, y la muestra con su motivo |
| `otra_vez` con segundos | No hay lugar. **Todo** espera esos segundos |
| `otra_vez` sin segundos | Falla solo esa. Espera ella y lo que depende de ella; lo demás sigue saliendo |
| `espera` | Se queda. Lo demás sigue. Si pide la llave del pánico ("Llegué"), la renueva y la manda otra vez |
| Nada, o el servidor falla | Para todo y espera cada vez más, hasta 5 minutos |
| La sesión venció | La renueva y sigue. Si no puede, espera: nada se borra y nadie sale por eso |
| No está autorizado | Le pregunta a `lib/auth/session_guard.dart` si la cuenta sigue viva, como hoy. Si la desactivaron, se cierra con su mensaje de siempre y el cuaderno queda en el teléfono |

**Cada envío dice de quién es.** Lleva siempre el dueño de la anotación (`p_owner` en `public.note_send`, y lo mismo en la foto), no solo la sesión. Si Ana entra en el teléfono mientras sube algo de Beto, lo que alcance a salir con la sesión de Ana no cambia de nombre: la base contesta que espera a su dueño y lo de Beto sigue guardado para cuando él entre. Si lo anotó hace más de 48 horas, queda "por revisar", a nombre de Beto y con quién lo entregó, como ya dice el diseño de la puerta. Lo que le toca a Ana sale con sus propias esperas.

**De quién es el cartero lo decide un solo lugar,** `lib/auth/auth_gate.dart`, y conoce a la garita, que no tiene perfil. Con señal o sin ella, la garita que entra tiene su cartero.

**Si el teléfono está tan lleno que no cabe ni la respuesta,** esa anotación se queda pendiente y se aparta sola; las demás siguen, **también la que iba detrás de ella**: la base ya contestó por la de antes, y dejarla esperando tendría a Beto en un puesto que ya entregó. Su foto sí se borra, porque la base ya la tiene, y eso da espacio. Más tarde se manda otra vez, la base contesta lo mismo y entonces se escribe.

**Qué detiene al cartero y qué no lo decide un solo lugar de `lib/notebook/note_sender.dart`.** Se separa por quién falló, no por el tipo de error:

| Quién falló | Ejemplos | Qué hace |
|---|---|---|
| El servidor, o la red: no hubo respuesta a algo que se le mandó o se le preguntó | Sin señal, se cortó, contestó algo que no se entiende | Para todo y espera cada vez más. Es lo único que la pantalla llama "sin señal" o "el sistema no contesta" |
| La sesión | Venció, entró otra persona, desactivaron la cuenta | Lo que dice la tabla de arriba |
| **El teléfono, con una anotación.** Todo lo demás cae aquí, también lo que nadie previó | Su foto da error al leerse, no se pudo preguntar por su pánico, no cabe su respuesta | Espera **solo esa**, cada vez más, y queda reportado como fallo de la app. Las demás siguen saliendo. La pantalla no culpa al sistema |

- **El cartero nunca se queda sin reloj.** Mientras quede algo por subir, al terminar cada vuelta hay una hora para la siguiente, haya fallado lo que haya fallado. También si falla la pregunta por la cuenta.
- **Cada arranque es uno nuevo,** aunque sea la misma persona. Si sale y vuelve a entrar mientras el anterior terminaba, el anterior ya no toca nada: ni las esperas, ni escucha el cuaderno.

**Se borra solo con una respuesta final de la base.** Si se cortó después de guardar y antes de contestar, la manda otra vez con el mismo identificador y recibe la misma respuesta.

**Ya no avisa el teléfono** que algo no se guardó, ni a los 10 minutos: lo hace la base, desde la parte 2. Suena lo mismo y a los mismos.

### Una foto que no va a llegar

El teléfono manda la anotación de una foto **solo cuando ya terminó con el archivo**: lo subió, el servidor no lo acepta por pesado o por su tipo, ya no está, o no se puede leer. Si al llegar esa anotación el archivo no está en la base, no va a llegar nunca.

**Hoy cada función lo decide por su cuenta:** la foto de una novedad, la pedida y la de una ronda lo miran y dan un "no" que quedaría por revisar sin que nadie lo pueda aplicar; la del inicio y la de la llegada piden que se repita, para siempre; la de una visita no lo mira y queda anotada una foto que no existe. **Pasa a decidirlo `private.note_do`, antes de guardar cualquiera que lleve foto.**

- **Sin archivo, la respuesta es final: `no_aplicada`,** con su motivo. `private.note_verdict` la reconoce por su propio código. El registro del que cuelga (el inicio, la visita, la novedad) ya entró y no cambia.
- **Avisa una vez, y a los mismos:** lo dice `private.note_kinds`. La del inicio, la visita, la novedad, la pedida y la de ronda le avisan al supervisor; la de la garita y la de una llegada, a nadie.
- **Una foto que da error al leerse no se da por perdida a la primera.** Se aparta sola y se lee otra vez. A la tercera se manda sin ella. Si el archivo no está, va de una vez.
- **Si ya estaba en la lista "Registros por revisar"** y al tocar "Aplicar" el archivo no está, no entra y dice por qué: `private.note_fix` dice que se deje sin aplicar, porque no hay nada que corregir.
- Las funciones de siempre conservan su propia revisión: las usa un teléfono sin actualizar.

### Lo que la pantalla dice después de tocar

Hoy cada pantalla supone "no hay señal" cuando no recibió el detalle de la respuesta. Con una respuesta perdida y repetida, le diría a Beto que su puesto no entró cuando sí entró.

- **Si entró, si espera o si no se aceptó lo dice el cuaderno**, y todas las pantallas se lo preguntan a él. Ninguna lo deduce de que falte un dato.
- **El detalle es aparte:** a quién se le avisó, si el puesto se recibió con novedades, si el caso ya estaba cerrado. La base lo guarda con la anotación y lo devuelve igual si se repite. Con la llave del cuaderno no se devuelve, como hoy.
- Al tocar, lo que la base no acepta en el momento se dice en el momento, con los textos de hoy. "Aún no se acepta" con "se vuelve a intentar" se borra: ya no hay nada que el teléfono insista por su cuenta.

### Lo que va detrás de otra: `private.note_after`

Cada anotación dice detrás de cuál va y de qué manera. **`private.note_after` no decide quién puede hacer nada:** solo si a esta le toca ya, si espera, o si corre la misma suerte. Hay tres maneras:

| Manera | Cuáles | La de antes sigue esperando o fallando | Quedó `por_revisar` | Quedó `no_aplicada` |
|---|---|---|---|---|
| **Cuelga de ella:** no es nada por sí sola | Sus fotos y su ubicación | `espera` | `por_revisar` | `no_aplicada`, guardada con ella y sin otro aviso |
| **Necesita que haya entrado:** si no, se contaría mal | La ronda de una zona, detrás del cambio o la recepción de ese puesto. La salida de una visita, detrás de su ingreso | `espera` | `por_revisar`, detrás de ella y sin otro aviso | La contesta su función de siempre, como hoy |
| **Solo guarda el orden** | Recibir, detrás de su inicio. Entregar y cambiarse, detrás del movimiento anterior | `espera` | La contesta su función | La contesta su función |

- Si la de antes entró, o la base no la conoce, la contesta su función.
- **El teléfono no la manda mientras la de antes no tenga respuesta final.** Eso ahorra viajes; no es la regla. Si llega igual, la base contesta `espera`.
- Por eso recibir con el inicio rechazado sigue como hoy: lo dice R13, y con el inicio estricto apagado entra.
- **Nada que Beto haya hecho queda `no_aplicada` por arrastre.** Solo una foto o una ubicación, que sin su registro no dicen nada.

**La tabla dice qué pasa al llegar. En la lista "Registros por revisar" hay dos momentos más,** y los contesta la misma función:

| Manera | Tocan "Aplicar" y la de antes sigue por revisar | La de antes se dejó sin aplicar |
|---|---|---|
| **Cuelga de ella** | No sale sola en la lista: entra con ella | Se queda con ella. Si la administración la aplica después, entra con ella |
| **Necesita que haya entrado** | Primero la otra | **Queda suelta:** la contesta su función, igual que detrás de una `no_aplicada` |
| **Solo guarda el orden** | Primero la otra | **Queda suelta:** lo mismo |

- **Por qué el orden sí frena al aplicar y no al llegar.** Al llegar, el orden ya lo puso Beto. Al aplicar lo pone un dedo: si Sahir toca el segundo cambio antes que el primero, el primero ya no podría entrar nunca.
- **Siempre hay salida.** Si la de antes no puede entrar, la administración la deja sin aplicar y lo que iba detrás se puede aplicar. Soltarlo no lo aplica solo: alguien toca "Aplicar" y su función contesta. La ronda cuenta donde `private.patrol_round_for` diga, con el puesto que el sistema le tenía a esa hora, o queda anotada fuera de una ronda.
- Si llega después de que la dejaron sin aplicar, es lo mismo: su función.
- Si después la administración sí aplica la que había dejado, lo que ya entró se queda como entró.
- Novedades, visitas, fotos pedidas y el aviso de que llegó no van detrás de nada.

### Un cambio de puesto que se quedó atrás

R7: si un cambio no entró y después hubo otro movimiento, ya no se mete. Hoy lo cuida el teléfono, sacándolo de su cola. Con la lista "Registros por revisar" eso no basta: Sahir podría aplicarlo horas después y poner a Beto en un puesto que ya dejó. **Pasa a decidirlo `public.rotate_post`, que es quien hace el cambio.** Mira qué hizo Beto con el puesto de donde salía:

| Garita, después de la hora del cambio | El cambio a Portón |
|---|---|
| Estuvo a nombre de Beto hasta más tarde: la entregó, o recibió otro puesto | **No entra,** y dice hasta qué hora: "Garita estuvo a nombre de Beto hasta las 6:00 PM. Ese cambio no puede entrar." No dice que Beto estuvo ahí: sus rondas pueden decir otra cosa |
| Sigue a su nombre | Entra, como hoy: entrega Garita y recibe Portón |
| Se la recibió otro | Entra, como hoy: solo recibe Portón |
| La entregó la base por este mismo cambio (abajo) | Entra: solo recibe Portón, a la hora del cambio |

Quién puede recibir Portón a esa hora lo sigue diciendo `private.post_entry`. Vale igual para un teléfono sin actualizar y para el botón.

### Se cambió, el cambio no entró y se fue

Beto pasa de Garita a Portón sin turno en Portón, y al final entrega Portón. El sistema todavía lo tiene en Garita. R7 pide entregarla también, para que no quede sola a su nombre y nadie lo sepa.

Hoy lo arma el teléfono con lo que tenía en su cola, que ya no va a estar. **Pasa a la base,** que guarda completo el cambio por revisar:

- **Cuándo:** al llegar una entrega, entre o no, si en la cadena de cambios por revisar que va antes hay uno que salió de un puesto que la base todavía le tiene a Beto.
- **Cuál:** recorre hacia atrás "detrás de cuál va", mientras sean cambios por revisar, se hayan dejado sin aplicar o no, y toma ese. Con Garita a Portón y Portón a Bodega, los dos por revisar, encuentra el primero aunque la entrega sea de Bodega. Si el puesto es el mismo que está entregando, o ninguno coincide, no hace nada.
- **Con qué:** la revisión que hizo al salir de Garita y la hora de ese cambio. Las dos están en el renglón guardado.
- **Cómo:** `private.note_left_from` mira, sin tomar nada, si el sistema todavía le tiene ese puesto y por cuál cambio. Si es así, `private.note_left_post` hace las dos entregas: toma juntos los candados de los dos puestos con `private.post_move_lock`, como ya hace un cambio, y llama a `public.record_handover`, como cualquier entrega. Va **antes** que la entrega que llegó. Usa el identificador del cambio, el mismo que usaría `public.rotate_post` para entregar Garita, así que no se repite y el cambio la reconoce al aplicarse. Mientras corre, la anotación en curso es la del cambio y no la de Portón: si no, `private.note_read` le pondría la hora equivocada.
- **Qué hace con lo que contesta la base** lo dice `private.note_verdict`, como con todo:

| La entrega de Garita | La entrega que llegó |
|---|---|
| Entró | Sigue su camino |
| No la acepta | Sigue su camino, y al supervisor le sale "No se guardó: entrega del puesto anterior", que ya existe. Nunca queda callado |
| Falla solo ella, o no le dieron el candado | Contesta `otra_vez` y **todavía no se intenta**. El teléfono repite las dos. A los 10 minutos sale "Todavía no se guarda", como con cualquiera |
| La base no está | Falla la llamada entera, no queda nada escrito y el teléfono la repite |

- **Portón no se pierde.** El cambio, sus rondas y su entrega siguen en la lista, en su orden. Cuando administración corrige la causa y tocan "Aplicar", entran con su hora: Beto queda de 2:00 PM a 6:00 PM en Portón, y libre al final.
- **Si se corta a la mitad,** con el cambio adentro y la entrega todavía en la lista, Beto saldría en un puesto que ya dejó. La pantalla repite sola, y si no puede lo dice con esas palabras. Mientras tanto valen las alertas de siempre.

Si el cambio se rechazó en el momento y con señal, el teléfono ya volvió a Garita y Beto la entrega él mismo.

### Mientras su inicio está por revisar

Beto sigue pudiendo lo mismo que hoy con un inicio retenido: SOS, novedades, visitas y volver a tocar "Iniciar turno". Todo se guarda y entra detrás o queda por revisar.

**Si puede hacer rondas y entregar lo dice el puesto, no el inicio.** La pantalla le pregunta a `lib/screens/guard/guard_session.dart` si tiene un puesto a su nombre, como hoy:

- **No tiene puesto:** no puede, y la pantalla le dice por qué.
- **Sí lo tiene,** porque con el inicio estricto apagado la recepción entra aunque el inicio no (R13): hace rondas, entrega y se cambia como siempre. Arriba sigue el renglón de su inicio por revisar.

**Cuando Sahir lo aplica, el teléfono se entera solo:** en la siguiente lectura el servidor dice qué puesto tiene, y queda "En turno" desde su hora verdadera sin volver a iniciar. Hoy ahí saldría "su turno se recuperó y pudo perderse algo": con el inicio por revisar guardado en el teléfono dice lo que de verdad pasó.

### Dónde queda cada conducta de R7 y R12

| Hoy en `lib/screens/guard/guard_store.dart` | Queda en |
|---|---|
| Lo no permitido se queda esperando y entra solo si lo asignan | La lista "Registros por revisar" (Isaac dijo que sí el 31 de diciembre, PR 331) |
| La ronda del puesto nuevo espera al cambio | `private.note_after` |
| Si falla un inicio o un relevo, los que siguen esperan | `private.note_after` |
| Un cambio que no entró no se mete después de otro movimiento | `public.rotate_post` |
| Si se va, también se entrega el puesto que el sistema le tenía | `private.note_left_post` |
| Si el movimiento no entró, el teléfono vuelve al puesto que diga el servidor | `lib/screens/guard/guard_session.dart`, que ya es quien se lo pregunta |
| Un inicio aceptado quita del rojo a los rechazados anteriores | `lib/notebook/notebook.dart` |

### Al actualizar la app

La primera vez que se abre, pasa los cuadernos viejos de **todas** las personas de ese teléfono: `guard1:<persona>`, `gate:<persona>`, `entry_outbox_<persona>` y `cant_arrive_outbox_<persona>`.

1. Escribe cada anotación en el cuaderno nuevo, con su mismo identificador, su hora y su orden.
2. Relee y cuenta las que había que pasar.
3. Solo si están todas, las quita de lo viejo. Si la app muere en medio, empieza otra vez, y el identificador evita repetir.

**La app abre igual, aunque esto falle.** Entrar, salir y el SOS nunca esperan este paso. Lo único que puede detenerlo es un teléfono lleno: lo viejo se queda donde está, la pantalla lo dice, y se intenta otra vez cada vez que el cartero va a mandar. Mientras tanto no sale nada nuevo antes que lo viejo.

| Lo que había | A dónde va |
|---|---|
| Inicio, relevo, cambio, visitas, novedades, partes, fotos pedidas y su "no puedo", rondas, respuestas, faltas, salto de hora | Al cuaderno, su misma clase |
| Fotos de un inicio, una visita, una novedad o una ronda, y la ubicación de un registro | Al cuaderno, colgadas de su registro. La foto pasa a la carpeta nueva |
| Ingreso, salida y foto de la garita | Al cuaderno de la garita |
| Aviso de que llegó y no puede recibir (`no_entry`) | Al cuaderno, con su prueba del QR si la llevaba |
| "Llegué", con su foto. Si la llegada ya había entrado, solo la foto | Al cuaderno de esa persona |
| "No puedo llegar", "Me atraso" y cerrar "Ya no vaya" | Al cuaderno de esa persona |
| Aviso "Se guardó" (`op_saved`) | Sube una última vez por su función de hoy y no se guarda más: ahora lo hace la base |
| Retenidos | Al cuaderno. Quedan en "Registros por revisar" |
| Rechazados ya avisados | Solo el renglón que ve el guarda |
| Rechazados sin avisar | Al cuaderno. Se intentan otra vez, a propósito: es la forma de que queden completos en el sistema y avisados. Si esta vez entran, entran con su hora |
| **Pánico y "fue un error"** | **No pasan.** Se quedan en `lib/screens/guard/guard_store.dart`, que conserva una cola chica solo para esos dos y los manda como hoy. No cuentan como faltantes |
| Último latido | No pasa. Sigue en su lugar |

- Lo de otra persona queda a su nombre y espera a que ella entre, como hoy. También su último "Se guardó": lo manda ella cuando entre, porque la base solo cierra los avisos de quien llama.
- **Se pasa renglón por renglón.** El que no se entienda se aparta sin borrarlo y queda reportado como fallo de la app; los demás pasan. Ninguno puede dejar a la app sin cartero.
- Si el aviso "Todavía no se guarda" ya había sonado, la anotación lo dice y al entrar se cierra solo.
- **Casi todo lo viejo va sin contador del teléfono:** la base lo trata como a la app anterior, igual que si hubiera subido un día antes.
- Un teléfono sin actualizar sigue subiendo por las funciones de siempre. No se bloquea a nadie por versión.

### Un archivo que se daña

El nombre del archivo ya dice qué era, de quién, de qué sitio, a qué hora y su identificador, así que eso no se pierde aunque adentro no se lea. Se aparta sin borrarlo, y el cartero manda ese renglón diciendo que se dañó. La base contesta `no_aplicada` y guarda ese renglón. El sitio sale del nombre y no se adivina: así el aviso llega al supervisor de ese sitio y no a otro.

**A quién le avisa lo dice `private.note_kinds`, como con cualquier registro no aceptado:**

| Qué se dañó | Suena | Qué puede hacer la persona |
|---|---|---|
| Un registro del guarda que hoy avisa si no se acepta: inicio, relevo, cambio, visita, novedad, parte, ronda, fotos, respuestas | "No se guardó", naranja, al supervisor | Anotarlo otra vez |
| La ubicación de un registro, o la foto de una llegada | Nada | Nada: el registro va aparte |
| El aviso de que llegó y no puede recibir | Nada | Llamar |
| Lo de la garita | Nada | Avisar a la administración y anotarlo otra vez |
| "Llegué", "No puedo llegar", "Me atraso" | Nada | Tocarlo otra vez. Es lo más urgente: se le dice con una ventana, no con un renglón |
| Cerrar la tarjeta "Ya no vaya" | Nada | La tarjeta vuelve a salir y la cierra otra vez |

### Cuándo dice "su supervisor ya tiene el aviso"

Hoy lo dice siempre que algo no se acepta, y no siempre es cierto: lo de la garita no le suena a nadie, y un "no está asignado" dicho en el momento tampoco. **Lo dice solo si la base contestó que avisó.** `private.note_run` es quien avisa y quien lo contesta; la respuesta de `public.note_send` lo lleva y el cuaderno lo guarda con ese renglón. Si no avisó, la pantalla dice a quién llamar.

### El parte de un incidente y su pánico

Hoy, si los dos están en la cola, el parte espera al pánico. Al quedar en colas distintas podría subir antes, y `public.submit_incident_report` lo guardaría sin su pánico. **El cartero no manda el parte mientras ese pánico siga sin llegar.** Se lo pregunta a quien lo lleva: `lib/panic/panic_lane.dart`, o la cola chica de `lib/screens/guard/guard_store.dart`. Lo demás sigue saliendo. Si el pánico se rechazó para siempre, el parte sale sin él, como hoy. El pánico nunca espera al parte.

### Qué se agrega al botón "Aplicar"

La ubicación de un registro y las fotos que le cuelgan no se cuentan como registros: "4 registros" son 4 cosas que hizo Beto. Van detrás del suyo al aplicar, y si el suyo se deja sin aplicar, quedan igual.

## Qué se borra

- En `lib/screens/guard/guard_store.dart`: la cola, sus listas de códigos, los reintentos, lo que espera a otra, los avisos de rechazo, la entrega que arma por su cuenta y las cinco subidas de fotos. Quedan el contexto del guarda y la cola chica del pánico
- `lib/entry_qr/entry_outbox.dart`: el archivo entero
- En `lib/screens/supervisor/cover_cant_arrive.dart`: su cola. Queda la ventana
- En `lib/screens/guard/guard_home.dart` y `lib/screens/gate/gate_session.dart`: sus relojes de envío

## Qué más cambia

- `private.note_kinds` y `private.note_do`: dos clases nuevas, `no_entry` (quien llegó y no puede recibir, por `public.guard_no_entry`) y `cover_off_close` (cerrar la tarjeta "Ya no vaya", por `public.my_cover_off_close`). Que no entren no le avisa a nadie, como hoy
- `private.note_do`: mira que el archivo esté, para toda anotación que lleva foto
- `private.note_verdict`: la foto que no va a llegar es un "no" para siempre
- `private.note_fix`: lo que va detrás de otro, lo que quedó suelto, y la foto que ya no está
- `private.note_run`: contesta si avisó
- `private.note_cleanup`: el detalle guardado de la respuesta se borra a los 90 días, con lo anotado
- `lib/screens/guard/no_entry_notice.dart`, `lib/screens/guard/guard_checklist.dart`, `lib/screens/guard/guard_home.dart` y `lib/screens/guard/guard_alert_chat.dart`: preguntan al cuaderno qué pasó con lo que se tocó
- `public.note_send` y `public.note_apply`: preguntan a `private.note_after`
- `public.note_send`: al recibir una entrega pregunta a `private.note_left_from`; si hay un puesto que quedó atrás, las dos entregas las hace `private.note_left_post`. Y dice si avisó
- **Orden de los candados.** Una llamada que hace dos cosas (las dos entregas, o un registro y lo que le cuelga al aplicarlo) toma todo lo que va a necesitar antes de tocar nada. Por eso `private.note_run` recibe qué clase corre, y `private.note_do`, si va detrás de otra en la misma llamada: ahí solo acepta lo que cuelga, que no toma ni a la persona, ni un puesto, ni un turno
- `supabase/tests/dos_conexiones/orden_de_candados.sh`: la lectura entiende un `case` con su dato fijo igual que un `if`. Antes suponía que corrían todas las ramas
- `private.note_left_post`: esa entrega empieza de cero. No hereda del cambio el aviso "Todavía no se guarda", así que al entrar no lo cierra: ese aviso es del cambio, que sigue por revisar
- `private.note_open`: recibe el aviso de un archivo dañado
- `private.note_inbox`: detrás de cuál va y de qué manera, y el detalle de la respuesta
- `public.note_send`: lo repetido devuelve también ese detalle
- `lib/screens/sites/notes_review.dart`: lo que va detrás de otro y lo que falta si se corta a la mitad, con los mensajes de abajo. Al aplicar varios, el panel se actualiza una sola vez, como en el paso anterior
- `public.notes_to_review` y `public.notes_review_count`: no cuentan lo que cuelga de otro
- `lib/screens/guard/guard_session.dart`, `lib/screens/supervisor/cover_arrive.dart`, `lib/screens/supervisor/cover_delay.dart` y `lib/screens/supervisor/cover_off_card.dart`: guardan en el cuaderno
- `lib/screens/guard/files_io.dart`: la carpeta de las fotos
- `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh`: cruza también el aviso de quien llegó y la entrega que arma la base
- Contrato de turnos, R7: dice que lo decide `public.rotate_post` y qué pasa con un cambio que se aplica después. Se corrige con el código. **Este PR cuenta como el de turnos:** no se programa mientras haya otro de turnos abierto
- `supabase/tests/una_regla_un_dueno.sql`: nadie más decide qué pasa con lo que va detrás, ni entrega el puesto que quedó atrás
- `test/una_sola_cola_test.dart`: ningún archivo fuera de `lib/notebook/` llama directo a una función que tenga clase en `private.note_kinds`, ni guarda una cola propia, ni tiene uno de los tres relojes de envío. La única excepción es la cola chica del pánico

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Guarda | Falta subir, sin señal | "3 guardados, sin enviar. Se envían solos cuando haya señal." |
| Guarda | Falta subir, con señal | "Enviando 3 guardados." |
| Guarda | El sistema no contesta | "3 guardados, sin enviar. El sistema no contesta. Se vuelve a intentar solo." Botón "Intentar ahora" |
| Guarda | Su inicio quedó por revisar | "Su inicio de las 6:00 AM ya está guardado en el sistema, pero no cuenta todavía: no tiene turnos asignados en Casa. Llame a su supervisor para que lo revise." Botones "Llamar" y "Entendido" |
| Guarda | Toca una ronda o entregar sin un puesto a su nombre y con el inicio por revisar | "Todavía no tiene un puesto a su nombre. Puede anotar novedades y visitas, y su SOS funciona. Llame a su supervisor." |
| Guarda | Le aplicaron el inicio | "Ya quedó en turno en Garita desde las 6:00 AM. No tiene que iniciar otra vez." |
| Guarda | Un archivo dañado, todavía sin señal | "Un registro se dañó en este teléfono: Novedad, 10:15 AM. Si lo recuerda, anótelo otra vez. Se le avisa a su supervisor cuando haya señal." |
| Guarda | Lo mismo, y la base avisó | "Un registro se dañó en este teléfono y no se pudo enviar: Novedad, 10:15 AM. Su supervisor ya tiene el aviso. Si lo recuerda, anótelo otra vez." |
| Guarda | Lo mismo, y la base no avisó | El mismo, con "Llame a su supervisor para contarle." en lugar de "Su supervisor ya tiene el aviso." |
| Guarda | Se dañó solo la ubicación | "Se dañó la ubicación de un registro: Visita, 10:15 AM. La visita se envía aparte. No tiene que hacer nada." |
| Guarda | Se dañó el aviso de que llegó | "No se pudo avisar que usted llegó a las 5:50 AM: se dañó en este teléfono. Llame a su supervisor y dígale que ya está en el sitio." Botón "Llamar" |
| Quien va a cubrir | Se dañó su "Llegué" | Ventana: "Su llegada de las 5:40 AM no quedó guardada: se dañó en este teléfono. Si sigue en el sitio, toque «Llegué» otra vez. Si no, llame a quien lo mandó." Botones "Llegué" y "Llamar" |
| Quien va a cubrir | Se dañó su "No puedo llegar" o "Me atraso" | Ventana: "No quedó guardado que no puede llegar: se dañó en este teléfono. Quien lo mandó todavía lo espera. Tóquelo otra vez o llámelo." Con "Me atraso", dice "que se atrasa" |
| Quien va a cubrir | Se dañó la foto de su llegada | "Se dañó la foto de su llegada. Su llegada se envía aparte. No tiene que hacer nada." |
| Garita | Un archivo dañado | "Un registro se dañó en este aparato y no se pudo enviar: Ingreso, 10:15 AM. Anótelo otra vez y avise a la administración." |
| Todos | No se pudo pasar lo viejo al actualizar | "Hay 3 registros guardados que no pueden salir: el teléfono está lleno. Borre fotos o videos. No se han perdido." |
| Supervisor y administración | Aplican un cambio que se quedó atrás | "Garita estuvo a nombre de Beto hasta las 6:00 PM. Ese cambio no puede entrar. Lo que anotó después en Portón se puede aplicar cuando la administración deje sin aplicar este cambio." A la administración: "…cuando usted deje sin aplicar este cambio." |
| Supervisor y administración | Una ronda detrás de ese cambio | "Es una ronda de Portón, y su cambio a ese puesto no ha entrado. Primero resuelva el cambio de las 2:00 PM: aplíquelo o, si no puede entrar, la administración lo deja sin aplicar." |
| Supervisor y administración | Lo mismo, cuando ese cambio ya se dejó sin aplicar | "Su cambio a Portón de las 2:00 PM se dejó sin aplicar. Al aplicar esta ronda, cuenta en el puesto que el sistema le tenía a esa hora, o queda anotada sin contar." |
| Supervisor y administración | Se cortó antes de aplicar la entrega | "Falta aplicar su entrega de Portón. Hasta entonces Beto sale en ese puesto, aunque ya se fue. Toque Aplicar otra vez." |
| Supervisor y administración | Aplican algo antes de lo que va primero | "Primero aplique su ingreso de las 10:00 AM." |
| Guarda | Otros quedaron por revisar | "2 registros ya están en el sistema y los va a revisar su supervisor. Toque para ver cuáles." |
| Guarda | No se aceptó | "1 registro no se aceptó. Toque para ver cuál y por qué." Y después, "Su supervisor ya tiene el aviso." si la base avisó, o "Llame a su supervisor." si no |
| Guarda | Falla del sistema, menos de 10 minutos | "1 registro no se ha podido guardar. Es una falla del sistema, no de su señal. Se sigue intentando solo. Si sigue así 10 minutos, se le avisa a su supervisor." |
| Guarda | Lo mismo, 10 minutos o más | "1 registro no se ha podido guardar. Es una falla del sistema, no de su señal. Se sigue intentando solo. Su supervisor ya fue avisado." |
| Todos | El teléfono no tiene espacio | "No se guardó: el teléfono está lleno. Borre fotos o videos y toque otra vez." Lo escrito se queda en la pantalla |
| Todos | La foto que acaba de tomar no se puede leer | "No se pudo leer la foto. Tómela otra vez." Lo escrito se queda en la pantalla |
| Guarda | Se perdió la foto de su inicio, de una visita, de una novedad o de una ronda | En la lista de lo que no se aceptó: "Foto del inicio, 6:00 AM. La foto no llegó al sistema y ya no está en el teléfono." y "Su supervisor ya tiene el aviso." |
| Guarda | Se perdió una foto pedida | Lo mismo, y "Si todavía se la piden, tómela otra vez." |
| Garita | Se perdió la foto de un ingreso | Lo mismo que el guarda, con "Avise a la administración." |
| Quien va a cubrir | Se perdió la foto de su llegada | "La foto de su llegada no llegó al sistema y ya no está en el teléfono. Su llegada sí quedó guardada. No tiene que hacer nada." |
| Supervisor | Le sale "No se guardó" | "No se guardó: Foto del inicio de Beto", con ese motivo |
| Supervisor y administración | Aplican algo cuya foto ya no está | "La foto no llegó al sistema y ya no está en el teléfono. No se puede aplicar." A la administración: "Déjela sin aplicar." Al supervisor: "La administración la deja sin aplicar." |
| Todos | La base ya contestó y en el teléfono no cabe la respuesta | "1 registro ya llegó al sistema, pero en este teléfono no cabe la respuesta. Borre fotos o videos. No se ha perdido." |
| Todos | Todo subió | "Todo enviado" |
| Garita | Falta subir, no se aceptó, o no hay espacio | Los mismos del guarda, sin nombrar al supervisor: a la garita esos avisos hoy no le suenan a nadie. Donde el guarda lee "Llame a su supervisor", la garita lee "Avise a la administración." |
| Quien va a cubrir | Sin señal, no contó o no se aceptó | Los de hoy, sin cambio |
| Quien va a cubrir | Su llegada espera la llave del pánico y no se pudo renovar | "Su llegada está guardada, pero todavía no entra. Se sigue intentando. Avise por teléfono que ya está en el puesto." |

"Retenido" desaparece de la pantalla: era una palabra del sistema.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto anota diez cosas de clases distintas sin señal y vuelve: suben todas, en orden, una vez cada una y con su hora | `test/note_sender_test.dart` |
| C2 | La app se cierra a la fuerza justo después de cada toque: al abrirla, lo que la pantalla dio por guardado está | `test/notebook_test.dart` |
| C3 | La app muere escribiendo un archivo: ese no aparece a medias y los demás siguen | `test/notebook_test.dart` |
| C4 | Un archivo dañado: se aparta, no se borra y no detiene a los demás | `test/notebook_test.dart` |
| C5 | El teléfono lleno: lo dice, no finge que guardó y lo escrito sigue en pantalla | `test/notebook_test.dart` |
| C6 | El reloj del teléfono se atrasa entre dos toques: salen en el orden de los toques | `test/notebook_test.dart` |
| C7 | Cada respuesta de la tabla del cartero, una por una | `test/note_sender_test.dart` |
| C8 | La base guardó y la respuesta se perdió: repite, recibe lo mismo y no queda dos veces | `supabase/tests/puerta_respuestas.sql` |
| C9 | No hay lugar: todo espera los segundos dichos. Falla una sola: las demás salen | `test/note_sender_test.dart` |
| C10 | El servidor no contesta: las esperas crecen, nunca pasan de 5 minutos y vuelven a cero al contestar | `test/note_sender_test.dart` |
| C11 | Vuelve la señal con 100 teléfonos: ningún segundo junta más de unos pocos envíos | `test/note_sender_test.dart` |
| C12 | Con señal y sin nada pendiente, el toque sale en el acto | `test/note_sender_test.dart` |
| C13 | Con el cuaderno lleno y esperando, el pánico sale en el acto | `test/note_sender_test.dart` |
| C14 | La sesión vence con cosas guardadas: la renueva y siguen. Si no puede, nada se borra y no lo saca | `test/note_sender_test.dart` |
| C15 | Una visita por revisar con su foto, su salida y su ubicación: las cuatro quedan por revisar, y la lista cuenta la visita y la salida | `supabase/tests/puerta_dependencias.sql` |
| C16 | Una visita no aceptada con foto: la foto queda guardada con ella y suena un solo aviso | `supabase/tests/puerta_dependencias.sql` |
| C17 | Un cambio de puesto por revisar y una ronda del puesto nuevo: la ronda no se cuenta en el puesto viejo; queda por revisar y entra detrás del cambio | `supabase/tests/puerta_dependencias.sql` |
| C18 | Lo mismo con el cambio esperando por una falla: la ronda no sale, y una novedad sí | `test/note_sender_test.dart` |
| C19 | Un cambio por revisar y después se va: se entrega también Garita, una sola vez, con su revisión y la hora del cambio, aunque la entrega de Portón no entre | `supabase/tests/puerta_dependencias.sql` |
| C20 | Una recepción que no entró: el teléfono vuelve a lo que diga el servidor y Beto lo lee | `test/guarda_movimientos_test.dart` |
| C21 | Una novedad después de un inicio por revisar: sigue su camino, no espera al inicio | `supabase/tests/puerta_dependencias.sql` |
| C22 | Dice que va detrás de una anotación de otra persona: la base no lo sigue ni dice nada de ella | `supabase/tests/puerta_dependencias.sql` |
| C23 | "Llegué" con la llave del pánico vencida: la renueva y entra, sin volver a pedir el QR | `test/note_sender_test.dart` |
| C24 | "No puedo llegar" y después "Me atraso" del mismo envío: en ese orden | `test/note_sender_test.dart` |
| C25 | Una llegada rechazada: la persona lee por qué, y en la base queda con su hora y su foto | `supabase/tests/puerta_respuestas.sql` |
| C26 | La garita anota ingreso con foto y salida sin señal: suben con su sesión. Abriendo la app de verdad, con señal y sin ella, su cartero trabaja | `test/note_sender_test.dart` y `test/cuaderno_pantalla_test.dart` |
| C27 | Actualiza con los cuatro cuadernos viejos llenos, de dos personas: pasa todo, con dueño, hora y orden | `test/pasar_cuadernos_test.dart` |
| C28 | La app muere en cada punto de ese paso: nada falta ni se repite | `test/pasar_cuadernos_test.dart` |
| C29 | Actualiza con un pánico en la cola vieja: sale por su carril | `test/pasar_cuadernos_test.dart` |
| C30 | Tenía abierto "Todavía no se guarda" desde la app vieja: al entrar se cierra solo | `supabase/tests/puerta_respuestas.sql` |
| C31 | Un teléfono sin actualizar en la misma empresa: sigue igual que hoy | `supabase/tests/puerta_clases.sql` |
| C32 | Cada clase de la base tiene quien la mande en la app, y al revés | `test/una_sola_cola_test.dart` |
| C33 | Quien llegó y no puede recibir, sin señal: el aviso sale al volver, con su hora | `test/note_sender_test.dart` |
| C53 | Lo mismo, y la respuesta se pierde: al repetir, el guarda lee a quién se le avisó, y al supervisor le llega un solo aviso | `supabase/tests/puerta_respuestas.sql` |
| C54 | Recibe un puesto, entra y la respuesta se pierde: al repetir, la pantalla dice "Puesto recibido", con sus novedades si las hubo, y nunca "no hay señal" | `test/guarda_movimientos_test.dart` |
| C34 | A 360 píxeles, cada mensaje se lee completo y ninguno tapa el SOS | `test/cuaderno_pantalla_test.dart` |
| C35 | De punta a punta: el guarda de la web trabaja 10 minutos sin red y vuelve; Sahir ve todo y nada dos veces | `auditoria/locales/la-app-sube-por-la-puerta.js` |
| C49 | La entrega que arma la base no se acepta: la de Portón sigue su camino y al supervisor le sale "No se guardó" | `supabase/tests/puerta_dependencias.sql` |
| C36 | Inicio rechazado y después recibe, con el inicio estricto apagado: entra, como hoy. Encendido: no | `supabase/tests/puerta_dependencias.sql` |
| C37 | Un cambio rechazado en el momento y después una ronda y una entrega: las contesta su función; ninguna queda descartada por arrastre | `supabase/tests/puerta_dependencias.sql` |
| C38 | Llega una mientras la de antes espera o falla: `espera`. Se aplica antes que la suya: dice cuál va primero | `supabase/tests/puerta_dependencias.sql` |
| C39 | Un cambio por revisar, Beto sigue en Garita y la entrega más tarde, y tocan "Aplicar" en el cambio: no entra y dice por qué | `supabase/tests/puerta_dependencias.sql` |
| C40 | Después de C19 le cargan el turno de Portón y aplican todo: entra el cambio con su hora, las rondas cuentan en Portón, la entrega lo deja libre, y Garita no se entrega dos veces | `supabase/tests/puerta_dependencias.sql` |
| C50 | Lo mismo sin corregir la causa: no entra nada, y cada ronda dice de qué cambio depende | `supabase/tests/puerta_dependencias.sql` |
| C51 | Lo mismo, y se corta después del cambio: la pantalla repite, y si no puede dice que falta la entrega | `test/notes_review_test.dart` |
| C52 | Lo mismo, con Ana en Portón desde las 6:00 PM: entra lo de Beto y Ana no pierde nada | `supabase/tests/puerta_dependencias.sql` |
| C41 | Un cambio que llega tarde cuando Garita ya se la recibió otro: entra, como hoy | `supabase/tests/puerta_dependencias.sql` |
| C42 | Sahir aplica el inicio y la recepción con Beto en el puesto: su teléfono queda en turno solo, con la hora verdadera y sin el aviso de "pudo perderse" | `test/guarda_movimientos_test.dart` |
| C43 | Con el inicio por revisar y sin puesto: SOS, novedad y visita se pueden; ronda y entrega dicen por qué no | `test/cuaderno_pantalla_test.dart` |
| C44 | Actualiza con el teléfono lleno: la app abre, el SOS sale, lo viejo sigue ahí y lo dice. Al liberar espacio, pasa y sube | `test/pasar_cuadernos_test.dart` |
| C45 | Actualiza con una de cada clase de la tabla: cada una va a donde dice | `test/pasar_cuadernos_test.dart` |
| C46 | Un archivo dañado de un guarda con dos sitios: al supervisor de ese sitio, y a nadie más, le sale "No se guardó" con la clase y la hora | `supabase/tests/puerta_respuestas.sql` |
| C47 | Desactivan la cuenta con cosas en el cuaderno: sale con su mensaje de hoy, nada se borra, y al reactivarla suben | `test/note_sender_test.dart` |
| C48 | "Llegué" sin poder renovar la llave: insiste con las esperas de siempre, sin plazo, y lo dice | `test/note_sender_test.dart` |
| C55 | Con el inicio por revisar y la recepción adentro (estricto apagado): ronda, entrega y cambio se pueden | `test/cuaderno_pantalla_test.dart` |
| C56 | El cambio a Portón por revisar, Beto vuelve a Garita y la entrega; la administración deja el cambio sin aplicar: sus rondas de Portón se pueden aplicar y las contesta su función | `supabase/tests/puerta_dependencias.sql` |
| C57 | Lo mismo, y en vez de entregar se va de Portón a Bodega y ese cambio sí entra: el primero ya no entra, dice hasta qué hora Garita estuvo a su nombre, y dejarlo sin aplicar suelta sus rondas | `supabase/tests/puerta_dependencias.sql` |
| C58 | La salida de una visita que se dejó sin aplicar: la contesta su función. Su foto no sale suelta y entra si después aplican la visita | `supabase/tests/puerta_dependencias.sql` |
| C59 | Una ronda que llega cuando su cambio ya se dejó sin aplicar: la contesta su función, no queda detrás | `supabase/tests/puerta_dependencias.sql` |
| C60 | Dos cambios por revisar y tocan "Aplicar" en el segundo: dice que primero va el primero. Al dejar ese sin aplicar, el segundo se puede aplicar | `supabase/tests/puerta_dependencias.sql` |
| C61 | Garita a Portón y Portón a Bodega, los dos por revisar, y entrega Bodega: la base entrega Garita, una sola vez. Después se aplican los tres en orden y Beto queda libre | `supabase/tests/puerta_dependencias.sql` |
| C62 | La entrega de Garita falla o no le dan el candado: la de Portón contesta que se repita y no queda nada a medias. Al repetir, entran las dos una sola vez | `supabase/tests/puerta_dependencias.sql` |
| C63 | Un archivo dañado de cada clase de la tabla: suena solo lo que la tabla dice, y la pantalla no dice que avisó cuando no avisó | `supabase/tests/puerta_respuestas.sql` y `test/cuaderno_pantalla_test.dart` |
| C64 | Un registro no aceptado que no le avisa a nadie: la respuesta lo dice, y la pantalla pide llamar | `supabase/tests/puerta_respuestas.sql` y `test/cuaderno_pantalla_test.dart` |
| C65 | El parte y su pánico sin señal: el parte sale después del pánico y queda en su caso; lo demás no espera. Si el pánico se rechazó para siempre, el parte sale | `test/note_sender_test.dart` |
| C66 | La entrega que arma la base y el aviso de quien llegó, a la vez que cada acción que toma el sitio o un puesto: ningún choque | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C67 | Ana entra mientras sube una foto de Beto, o entre un intento y el siguiente: lo de Beto sigue pendiente a su nombre, no se borra, y sube cuando él entra. Lo de Ana sale | `test/note_sender_test.dart` |
| C68 | Lo mismo en la base: la sesión de Ana con algo de Beto, con su dueño dicho. Contesta que espera a su dueño y no escribe nada; la foto, igual | `supabase/tests/puerta_respuestas.sql` |
| C69 | Teléfono lleno y una que queda por revisar: su foto se borra, ella se aparta, la siguiente sale, también la que va detrás de ella (un cambio por revisar y su entrega), y la pantalla lo dice. Si la app se reinicia, se repite y recibe lo mismo. Al haber espacio, queda su renglón | `test/note_sender_test.dart` |
| C70 | Un renglón viejo que no se entiende, entre otros: se aparta sin borrarlo; pasan los demás y sale lo nuevo. Un elemento que ni siquiera es un registro no borra el resto | `test/pasar_cuadernos_test.dart` |
| C71 | El "Se guardó" viejo de otra persona no sale con la sesión de quien entró: espera a su dueña | `test/pasar_cuadernos_test.dart` |
| C72 | El cambio tenía "Todavía no se guarda" y quedó por revisar; se va, y la entrega que arma la base entra: ese aviso sigue abierto | `supabase/tests/puerta_dependencias.sql` |
| C73 | La foto recién tomada no se puede leer: dice que la tome otra vez, no que el teléfono está lleno | `test/cuaderno_pantalla_test.dart` |
| C74 | La foto guardada da error al leerse: espera sola, la novedad que iba después sale en el acto y la pantalla no dice que el sistema no contesta. A la tercera se manda sin foto y se cierra. Si antes se puede leer, sube entera | `test/note_sender_test.dart` |
| C75 | La foto ya no está, o el servidor no la acepta por pesada: se manda una vez, la respuesta la cierra y no se repite | `test/note_sender_test.dart` |
| C76 | Cada clase que lleva foto, sin su archivo en la base: `no_aplicada` con su motivo, igual al repetir, un solo "No se guardó" en las que avisan y nunca "Todavía no se guarda". La visita no queda con una foto que no existe, y el inicio y la llegada siguen adentro | `supabase/tests/puerta_respuestas.sql` |
| C77 | Falla en el teléfono la pregunta por un pánico, o la pregunta por la cuenta: lo demás sale, y siempre hay una hora para volver a intentar | `test/note_sender_test.dart` |
| C78 | La misma persona entra, sale y vuelve a entrar mientras se pasa lo viejo: un solo cartero, cada cosa sale una vez, y al salir no queda nadie escuchando | `test/note_sender_test.dart` |
| C79 | Entra otra persona mientras se pasa un cuaderno viejo: cada anotación queda una sola vez | `test/pasar_cuadernos_test.dart` |
| C80 | Dos movimientos de puesto seguidos contestan casi a la vez: el guarda no lee que otro le cambió el puesto | `test/guarda_movimientos_test.dart` |
| C81 | Tocan "Aplicar" en algo cuya foto ya no está: no entra, dice por qué y qué hacer | `supabase/tests/puerta_dependencias.sql` |
| C82 | Cada llamada toma sus candados en el orden único, también la que entrega dos puestos y la que aplica un registro con lo que le cuelga. La lectura nota un `case` que los toma al revés | `supabase/tests/dos_conexiones/orden_de_candados.sh` |
| C83 | Detrás de un registro, en la misma llamada, se pide una clase que no cuelga: se rechaza. Las que cuelgan, todas pasan | `supabase/tests/puerta_clases.sql` |

Antes de decir "hecho": lo mismo en un teléfono de verdad en Seguridad Guatemala, apagándolo con cosas guardadas.

## Reglas que toca

| Regla | Qué cumple | Casos |
|---|---|---|
| Base 33 | Un solo cuaderno, todo sube, se ve qué falta y se borra solo con respuesta | C1 a C8, C27, C28, C54, C69, C70, C74, C75, C77 a C79 |
| Base 32 | En un teléfono compartido cada quien ve lo suyo, y nada sube a nombre de otro | C27, C67, C68, C71 |
| Base 4 | Quien no puede recibir sabe a quién llamar | C20, C33, C53 |
| R3 | Lo rechazado nunca desaparece sin que alguien lo pueda ver | C15, C16, C25, C46, C58, C63, C64, C76, C81 |
| R7 | El orden de los movimientos de puesto | C80, C17 a C20, C39 a C41, C50 a C52, C56, C57, C59 a C62, C82 |
| R13 | Recibir exige haber iniciado solo si la empresa lo pide | C36, C55 |
| R12 | Sin asignación no entra: queda en la lista | C15, C42, C43 |
| R17 | Una llegada que ya no cuenta no cuenta | C25 |

## Decidido por Claude

**No cambia quién puede, a quién le suena ni quién responde:**
- un archivo por anotación;
- un cambio de puesto que se quedó atrás lo frena `public.rotate_post` y ya no el teléfono (R7);
- lo que cuelga de un registro no aceptado no abre su propio aviso. Hoy tampoco: se borraba;
- la ubicación y las fotos no se cuentan en la lista de "Aplicar";
- el teléfono se queda un renglón de lo que quedó por revisar hasta que el guarda toque "Entendido" o le apliquen el inicio;
- la entrega del puesto que quedó atrás la arma la base y no el teléfono. Pasa lo mismo que hoy;
- la base guarda el detalle de su respuesta con la anotación, para que repetir conteste lo mismo;
- los datos no van cifrados aparte, por lo que ya dice el diseño de la puerta: si se pierde la clave, se pierde lo anotado;
- al dejar un registro sin aplicar, lo que iba detrás queda suelto y se puede aplicar. Hoy el teléfono hacía lo mismo al sacar el cambio de su cola;
- en la lista, lo que va detrás espera a lo de antes, para que nadie aplique en desorden;
- la pantalla dice "su supervisor ya tiene el aviso" solo cuando la base avisó;
- el parte espera a su pánico, como hoy;
- un renglón viejo que no se entiende al actualizar se aparta sin borrarlo y queda reportado como fallo de la app. Nadie lo lee en su pantalla, igual que hoy;
- lo de Beto que salga con la sesión de Ana después de 48 horas queda "por revisar" con los dos nombres, como ya dice el diseño de la puerta;
- una foto que da error al leerse se intenta tres veces antes de darla por perdida, y entonces se borra del teléfono: no se puede abrir y puede ser la de un documento;
- una foto perdida es un "no" definitivo y no queda por revisar, porque nadie podría aplicarla. Le avisa a los mismos que hoy.

**Cambia cuándo le suena al supervisor. Isaac lo ve antes de fusionar:**
- si un registro del guarda se daña en el teléfono, al supervisor de ese sitio le sale la naranja "No se guardó" de siempre, con qué era y a qué hora. Hoy, con la cola en un solo texto, se perdería sin que nadie lo supiera.

## Lo que queda sin comprobar

- Que asegurar cada archivo en el disco no se sienta lento en un teléfono barato. Se mide en el Xiaomi: no se publica si un toque tarda más de medio segundo en guardarse.
- C11 prueba que el reparto al azar reparte. La medida de 100 teléfonos contra la base es la C22 de la puerta, y se repite con esta app antes del primer cliente.
- Que `note-photo` aguante en staging la foto más pesada que saca la app.
