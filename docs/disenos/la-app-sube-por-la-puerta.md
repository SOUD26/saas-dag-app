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

**Se borra solo con una respuesta final de la base.** Si se cortó después de guardar y antes de contestar, la manda otra vez con el mismo identificador y recibe la misma respuesta.

**Ya no avisa el teléfono** que algo no se guardó, ni a los 10 minutos: lo hace la base, desde la parte 2. Suena lo mismo y a los mismos.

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
- Al aplicar, lo que va detrás de algo por revisar contesta que primero va lo otro.
- Novedades, visitas, fotos pedidas y el aviso de que llegó no van detrás de nada.

### Un cambio de puesto que se quedó atrás

R7: si un cambio no entró y después hubo otro movimiento, ya no se mete. Hoy lo cuida el teléfono, sacándolo de su cola. Con la lista "Registros por revisar" eso no basta: Sahir podría aplicarlo horas después y poner a Beto en un puesto que ya dejó. **Pasa a decidirlo `public.rotate_post`, que es quien hace el cambio.** Mira qué hizo Beto con el puesto de donde salía:

| Garita, después de la hora del cambio | El cambio a Portón |
|---|---|
| Beto siguió en ella y la entregó o la cambió más tarde | **No entra:** dice que estuvo en Garita hasta esa hora. "Beto siguió en Garita hasta las 6:00 PM. Ese cambio no puede entrar." |
| Sigue a su nombre | Entra, como hoy: entrega Garita y recibe Portón |
| Se la recibió otro | Entra, como hoy: solo recibe Portón |
| La entregó la base por este mismo cambio (abajo) | Entra: solo recibe Portón, a la hora del cambio |

Quién puede recibir Portón a esa hora lo sigue diciendo `private.post_entry`. Vale igual para un teléfono sin actualizar y para el botón.

### Se cambió, el cambio no entró y se fue

Beto pasa de Garita a Portón sin turno en Portón, y al final entrega Portón. El sistema todavía lo tiene en Garita. R7 pide entregarla también, para que no quede sola a su nombre y nadie lo sepa.

Hoy lo arma el teléfono con lo que tenía en su cola, que ya no va a estar. **Pasa a la base,** que guarda completo el cambio por revisar:

- **Cuándo:** al llegar la entrega de Portón, entre o no, si el cambio que va antes quedó `por_revisar` y Garita sigue a nombre de Beto.
- **Con qué:** la revisión que hizo al salir de Garita y la hora de ese cambio. Las dos están en el renglón guardado.
- **Cómo:** `private.note_left_post` llama a `public.record_handover`, como cualquier entrega. Su identificador sale del cambio, así que no se repite. Mientras corre, la anotación en curso es la del cambio y no la de Portón: si no, `private.note_read` le pondría la hora equivocada.
- **Si la base no la acepta,** no detiene la entrega de Portón: al supervisor le sale "No se guardó: entrega del puesto anterior", que ya existe. Nunca queda callado.
- **Portón no se pierde.** El cambio, sus rondas y su entrega siguen en la lista, en su orden. Cuando administración corrige la causa y tocan "Aplicar", entran con su hora: Beto queda de 2:00 PM a 6:00 PM en Portón, y libre al final.
- **Si se corta a la mitad,** con el cambio adentro y la entrega todavía en la lista, Beto saldría en un puesto que ya dejó. La pantalla repite sola, y si no puede lo dice con esas palabras. Mientras tanto valen las alertas de siempre.

Si el cambio se rechazó en el momento y con señal, el teléfono ya volvió a Garita y Beto la entrega él mismo.

### Mientras su inicio está por revisar

Beto sigue pudiendo lo mismo que hoy con un inicio retenido: SOS, novedades, visitas y volver a tocar "Iniciar turno". Todo se guarda y entra detrás o queda por revisar. No puede hacer rondas ni entregar, porque no tiene un puesto a su nombre, y la pantalla se lo dice.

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

- Lo de otra persona queda a su nombre y espera a que ella entre, como hoy.
- Si el aviso "Todavía no se guarda" ya había sonado, la anotación lo dice y al entrar se cierra solo.
- **Casi todo lo viejo va sin contador del teléfono:** la base lo trata como a la app anterior, igual que si hubiera subido un día antes.
- Un teléfono sin actualizar sigue subiendo por las funciones de siempre. No se bloquea a nadie por versión.

### Un archivo que se daña

El nombre del archivo ya dice qué era, a qué hora y su identificador, así que eso no se pierde aunque adentro no se lea. Se aparta sin borrarlo, y el cartero manda ese renglón diciendo que se dañó. La base contesta `no_aplicada` y le sale al supervisor la naranja "No se guardó" de siempre. El guarda lo lee y puede anotarlo otra vez.

### Qué se agrega al botón "Aplicar"

La ubicación de un registro y las fotos que le cuelgan no se cuentan como registros: "4 registros" son 4 cosas que hizo Beto. Van detrás del suyo al aplicar, y si el suyo se deja sin aplicar, quedan igual.

## Qué se borra

- En `lib/screens/guard/guard_store.dart`: la cola, sus listas de códigos, los reintentos, lo que espera a otra, los avisos de rechazo, la entrega que arma por su cuenta y las cinco subidas de fotos. Quedan el contexto del guarda y la cola chica del pánico
- `lib/entry_qr/entry_outbox.dart`: el archivo entero
- En `lib/screens/supervisor/cover_cant_arrive.dart`: su cola. Queda la ventana
- En `lib/screens/guard/guard_home.dart` y `lib/screens/gate/gate_session.dart`: sus relojes de envío

## Qué más cambia

- `private.note_kinds` y `private.note_do`: dos clases nuevas, el aviso de quien llegó y no puede recibir (`no_entry`, por `public.guard_no_entry`) y cerrar la tarjeta "Ya no vaya". Que no entren no le avisa a nadie, como hoy
- `lib/screens/guard/no_entry_notice.dart`, `lib/screens/guard/guard_checklist.dart`, `lib/screens/guard/guard_home.dart` y `lib/screens/guard/guard_alert_chat.dart`: preguntan al cuaderno qué pasó con lo que se tocó
- `public.note_send` y `public.note_apply`: preguntan a `private.note_after`
- `public.note_send`: llama a `private.note_left_post` al recibir una entrega
- `private.note_open`: recibe el aviso de un archivo dañado
- `private.note_inbox`: detrás de cuál va y de qué manera, y el detalle de la respuesta
- `public.note_send`: lo repetido devuelve también ese detalle
- `lib/screens/sites/notes_review.dart`: lo que va detrás de otro y lo que falta si se corta a la mitad, con los mensajes de abajo. Al aplicar varios, el panel se actualiza una sola vez, como en el paso anterior
- `public.notes_to_review` y `public.notes_review_count`: no cuentan lo que cuelga de otro
- `lib/screens/guard/guard_session.dart`, `lib/screens/supervisor/cover_arrive.dart`, `lib/screens/supervisor/cover_delay.dart` y `lib/screens/supervisor/cover_off_card.dart`: guardan en el cuaderno
- `lib/screens/guard/files_io.dart`: la carpeta de las fotos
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
| Guarda | Toca una ronda o entregar con el inicio por revisar | "Todavía no tiene un puesto a su nombre. Puede anotar novedades y visitas, y su SOS funciona. Llame a su supervisor." |
| Guarda | Le aplicaron el inicio | "Ya quedó en turno en Garita desde las 6:00 AM. No tiene que iniciar otra vez." |
| Guarda | Un archivo dañado | "Un registro se dañó en este teléfono y no se pudo enviar: Novedad, 10:15 AM. Su supervisor ya tiene el aviso. Si lo recuerda, anótelo otra vez." |
| Todos | No se pudo pasar lo viejo al actualizar | "Hay 3 registros guardados que no pueden salir: el teléfono está lleno. Borre fotos o videos. No se han perdido." |
| Supervisor y administración | Aplican un cambio que se quedó atrás | "Beto siguió en Garita hasta las 6:00 PM. Ese cambio no puede entrar. Si es correcto, la administración lo deja sin aplicar." |
| Supervisor y administración | Una ronda detrás de ese cambio | "Es una ronda de Portón, y su cambio a ese puesto no entró. Primero resuelva el cambio de las 2:00 PM." |
| Supervisor y administración | Se cortó antes de aplicar la entrega | "Falta aplicar su entrega de Portón. Hasta entonces Beto sale en ese puesto, aunque ya se fue. Toque Aplicar otra vez." |
| Supervisor y administración | Aplican algo antes de lo que va primero | "Primero aplique su ingreso de las 10:00 AM." |
| Guarda | Otros quedaron por revisar | "2 registros ya están en el sistema y los va a revisar su supervisor. Toque para ver cuáles." |
| Guarda | No se aceptó | "1 registro no se aceptó. Toque para ver cuál y por qué. Su supervisor ya tiene el aviso." |
| Guarda | Falla del sistema, menos de 10 minutos | "1 registro no se ha podido guardar. Es una falla del sistema, no de su señal. Se sigue intentando solo. Si sigue así 10 minutos, se le avisa a su supervisor." |
| Guarda | Lo mismo, 10 minutos o más | "1 registro no se ha podido guardar. Es una falla del sistema, no de su señal. Se sigue intentando solo. Su supervisor ya fue avisado." |
| Todos | El teléfono no tiene espacio | "No se guardó: el teléfono está lleno. Borre fotos o videos y toque otra vez." Lo escrito se queda en la pantalla |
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
| C26 | La garita anota ingreso con foto y salida sin señal: suben con su sesión | `test/note_sender_test.dart` |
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
| C43 | Con el inicio por revisar: SOS, novedad y visita se pueden; ronda y entrega dicen por qué no | `test/cuaderno_pantalla_test.dart` |
| C44 | Actualiza con el teléfono lleno: la app abre, el SOS sale, lo viejo sigue ahí y lo dice. Al liberar espacio, pasa y sube | `test/pasar_cuadernos_test.dart` |
| C45 | Actualiza con una de cada clase de la tabla: cada una va a donde dice | `test/pasar_cuadernos_test.dart` |
| C46 | Un archivo dañado: el guarda lo lee y al supervisor le sale "No se guardó" con la clase y la hora | `supabase/tests/puerta_respuestas.sql` |
| C47 | Desactivan la cuenta con cosas en el cuaderno: sale con su mensaje de hoy, nada se borra, y al reactivarla suben | `test/note_sender_test.dart` |
| C48 | "Llegué" sin poder renovar la llave: insiste con las esperas de siempre, sin plazo, y lo dice | `test/note_sender_test.dart` |

Antes de decir "hecho": lo mismo en un teléfono de verdad en Seguridad Guatemala, apagándolo con cosas guardadas.

## Reglas que toca

| Regla | Qué cumple | Casos |
|---|---|---|
| Base 33 | Un solo cuaderno, todo sube, se ve qué falta y se borra solo con respuesta | C1 a C8, C27, C28, C54 |
| Base 32 | En un teléfono compartido cada quien ve lo suyo | C27 |
| Base 4 | Quien no puede recibir sabe a quién llamar | C20, C33, C53 |
| R3 | Lo rechazado nunca desaparece sin que alguien lo pueda ver | C15, C16, C25 |
| R7 | El orden de los movimientos de puesto | C17 a C20, C39 a C41, C50 a C52 |
| R13 | Recibir exige haber iniciado solo si la empresa lo pide | C36 |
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
- los datos no van cifrados aparte, por lo que ya dice el diseño de la puerta: si se pierde la clave, se pierde lo anotado.

## Lo que queda sin comprobar

- Que asegurar cada archivo en el disco no se sienta lento en un teléfono barato. Se mide en el Xiaomi: no se publica si un toque tarda más de medio segundo en guardarse.
- C11 prueba que el reparto al azar reparte. La medida de 100 teléfonos contra la base es la C22 de la puerta, y se repite con esta app antes del primer cliente.
- Que `note-photo` aguante en staging la foto más pesada que saca la app.
