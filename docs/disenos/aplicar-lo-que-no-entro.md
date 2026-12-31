# Diseño: el botón "Aplicar"

Primer paso de la parte 3 de "sin perder información" (regla base 33). Va antes de que cualquier teléfono use la puerta de `docs/disenos/la-puerta-del-cuaderno.md`, y después de "entra quien tiene turno" (PR 328) y "llegó y no puede recibir" (PR 329). Al publicarse, el guarda no nota nada: su teléfono empieza a usar la puerta en el paso siguiente, y hasta entonces la lista sale vacía y no se muestra.

**Ya lo aprobó Isaac** (regla base 33, 30 dic): lo ven el supervisor del sitio y administración, primero corrigen la causa y después tocan, entra a nombre de su dueño y con su hora, no se salta ninguna regla, y queda quién lo tocó. **Falta mostrarle "Dejarlo sin aplicar"**, que no está en esa regla.

## Causa raíz

**Lo que pasa.** Beto trabaja sin señal en un sitio donde nadie le cargó el turno. Al volver la señal, la base rechaza su inicio, su recepción y sus novedades. Hoy se quedan en su teléfono, que los repite para siempre sin que nadie lo sepa. Si ese teléfono se pierde, se pierden.

**Por qué.** Nace en la base. Un "no" solo se le contesta al teléfono y no queda en ninguna lista de quien puede corregirlo. Y el "no" se reparte por el código del error, no por lo que significa para la persona: "no está asignado" espera callado, y "no inició su turno" se descarta con una alerta, aunque los dos salen de la misma causa.

**Qué más sale de ahí:** el supervisor llama a Beto y le cree de palabra, porque no puede ver lo que anotó; y si le cargan el turno tarde, solo entra lo que el teléfono todavía tenga.

**En cuántos lugares se decide hoy qué pasa después de un "no":** en tres. `private.note_verdict`, que ya está en la base sin que nadie la use, y dos listas de códigos en la app: `lib/screens/guard/guard_store.dart` y `lib/entry_qr/entry_outbox.dart`. Queda en uno, `private.note_verdict`. Las dos listas de la app se borran en el paso siguiente, cuando el teléfono pase a la puerta: borrarlas antes lo dejaría sin saber qué hacer.

## Función dueña de la regla

- Qué se hace con un "no" de la base, y si suena: `private.note_verdict`
- Quién puede aplicar o dejar sin aplicar una anotación: `private.note_can`
- De qué sitio es una anotación: `private.note_site`
- Guardar una anotación a nombre de su dueño: `private.note_run`
- Qué le toca corregir a quien la revisa: `private.note_fix`
- Quitar el aviso de una anotación que al final entró: `private.op_alert_done`

## Cómo decide

### Qué queda en la lista

La base ya no deja nada esperando en el teléfono por una regla que alguien tiene que corregir. **Lo recibe, lo guarda completo y contesta `por_revisar`.** Así el teléfono puede perderse sin que se pierda lo anotado.

| Qué era | Qué contesta | Suena |
|---|---|---|
| Un registro del guarda o de la garita que la base no acepta, por cualquier motivo | `por_revisar` | Lo mismo que hoy: naranja "No se guardó" con 22023, 22P02, 23503, 23505 y 23514; nada con 42501 y P0001 |
| Iniciar, recibir, entregar o cambiar de puesto, si llegó tarde | `por_revisar` | Igual |
| Lo mismo, pero en el momento y con señal | `no_aplicada` | Igual |
| "Llegué", "No puedo llegar" y "Voy tarde" | Como hoy | Como hoy |
| El teléfono repite uno que ya está en la lista | `por_revisar`, sin escribir ni sonar otra vez | Nada |

- **"En el momento" es una respuesta, no un registro.** Beto está ahí, lee por qué no puede recibir y qué hacer. Si le asignan el turno toca otra vez, y su hora cuenta desde que llegó (PR 329). Si cada toque quedara en la lista, tres intentos serían tres renglones de lo mismo. "Tarde" es lo que ya dice `private.note_hour`: más de 5 minutos.
- **Lo de quien cubre no entra a la lista** porque ahí el "no" es definitivo: ya mandaron a otro o se canceló, y esa llegada no cuenta (contrato de turnos, R17, confirmado por Isaac). Queda anotada con su hora, como hoy. Si llegó "por revisar" por la llave del cuaderno, sí está en la lista.
- **`no_aplicada` queda para lo que nadie puede corregir:** una clase que no existe, algo demasiado largo, o el registro o la foto de otra persona.

### La pregunta que la puerta dejó abierta

**Un inicio sin asignación ya no entra solo al asignarlo: espera el toque.** La regla base 33 lo dice en ese orden, corregir y después tocar, y así siempre queda quién respondió por esa entrada. Es también lo más seguro: si entrara solo, cargarle un turno a Beto para mañana podría meter callado algo de ayer.

Quién puede entrar y a qué hora no se decide aquí. Lo decide `private.post_entry` (PR 328) con la hora del toque. Si administración le carga a Beto el turno de esas horas, aunque ya hayan pasado, el mismo registro entra.

### Qué hace "Aplicar": `public.note_apply`

Una anotación por llamada, igual que la puerta y por el mismo camino:

1. Toma su renglón. Si otra persona ya la resolvió, dice quién y a qué hora, y no hace nada.
2. Pregunta a `private.note_can`.
3. Pide lugar a `private.note_turn`, el mismo freno del teléfono.
4. La guarda con `private.note_run`: entra como Beto, con la hora de su toque y el reloj del primer envío. Es la función que usa también `public.note_send`, así que pasa por las mismas reglas. **No hay otra forma de entrar.**
5. Si entra, anota quién la tocó, con qué papel y a qué hora, en el renglón y en `audit_log`, y quita su aviso "No se guardó" si seguía abierto.
6. Si no entra, se queda en la lista con el motivo nuevo. Nada queda a medias.

**La pantalla junta lo de una persona en un sitio** y tiene un solo botón, "Aplicar los 4". Los manda de uno en uno, en el orden en que Beto los hizo, porque la entrega necesita que antes entre la recepción. Uno que no entra no frena a los demás. Si se corta a la mitad, los que faltan siguen en la lista.

### Quién puede: `private.note_can`

| Quién | Ve y aplica | Deja sin aplicar |
|---|---|---|
| Supervisor asignado al sitio | Sí | No |
| Administración | Sí | Sí |
| Monitoreo, y el supervisor que cubre monitoreo en un sitio que no es suyo | No | No |
| Guarda, garita, cliente, condómino | No | No |
| Quien la anotó | Lo suyo no: lo aplica otra persona | No |

De quién es cada sitio lo contesta `private.photo_manages_site`, como en lo demás: `private.note_can` solo agrega que nadie aplica lo suyo y quién puede dejar sin aplicar. Lo que no dice de qué sitio es, o lo que dice uno de otra empresa, lo ve solo administración. El súper administrador puede lo mismo que administración, como en todo lo demás.

### "Dejarlo sin aplicar": `public.note_leave`

Solo administración, con motivo de 5 letras o más. Hay registros que no van a entrar nunca: Beto recibió Garita a la hora en que ya la tenía Ana. Sin esta salida la lista solo crece, y lo que sí hay que corregir se pierde entre lo que no. **No borra nada:** sale de "Por revisar" y queda completo en "Resueltos", con quién, cuándo y por qué. Desde ahí se puede aplicar si después cambia algo.

### La marca "Inicio sin asignación"

La pone la puerta cuando rechaza un inicio o una recepción y `private.post_entry` contesta que esa persona no tenía ningún turno a esa hora. Se escribe en el primer "no", antes de que alguien corrija la causa: después ya no se sabría. La ve solo administración, en "Resueltos" y en el detalle del turno: "Inicio sin asignación. Lo aplicó Sahir a las 6:40 PM". No es una falta: la decide el administrador (regla base 36).

### Lo que se le muestra a quien revisa

Quién, qué anotó, a qué hora, por qué no entró y qué le toca hacer. La hora sin comprobar lo dice, con las dos horas. De una visita se ve el nombre y la placa, **nunca el número de documento**. Una foto dice "Con foto" y se ve en su registro cuando entra, con los permisos de siempre.

`private.note_fix` contesta qué corregir a partir de la causa, no del texto del error:

| Causa | A administración | Al supervisor |
|---|---|---|
| No tenía turno a esa hora | Botón "Cargar su turno", ya con el guarda, el sitio y el día | "Pídale a la administración que le cargue el turno de esa hora". Si tiene la casilla de gestionar turnos, el mismo botón |
| Otra persona tenía el puesto a esa hora | "Ana tenía Garita a esa hora. Si es un error, corrija los turnos. Si no, déjelo sin aplicar." | "Ana tenía Garita a esa hora. Avise a la administración." |
| Teléfono sin registrar | "Apruebe ese teléfono en la ficha del sitio" | "Pídale a la administración que apruebe ese teléfono" |
| Su cuenta o el sitio están desactivados | "Actívelo para aplicar, o déjelo sin aplicar" | "Avise a la administración" |
| Llegó por la llave del cuaderno, sin causa que corregir | "No se pudo comprobar que lo hizo él en su turno. Llámelo y, si es suyo, aplíquelo" | Igual |
| Cualquier otra | El motivo tal como lo dio la base, y "Corrija eso y toque Aplicar" | Igual |

## Qué se borra

- En `private.note_verdict`: la lista de códigos que "esperan" en lo del guarda, y la que se descarta
- En `public.note_send`: su copia de cómo entrar a nombre del dueño, que pasa a `private.note_run`, y decidir por su cuenta si un "no" suena, que pasa a `private.note_verdict`
- En `public.report_op_saved`: cerrar el aviso ahí mismo, que pasa a `private.op_alert_done`

## Qué más cambia

- Tabla `private.note_inbox`: de qué sitio es, con qué teléfono se hizo, quién la resolvió, con qué papel, cuándo y por qué, si era un inicio sin asignación, y un índice de lo que falta revisar por sitio
- `private.note_kinds`: dice qué clases piden entrar o moverse de un puesto
- `private.note_open`: escribe el sitio y el teléfono al crear el renglón
- `private.note_cleanup`: no borra lo que aplicó una persona
- `public.note_apply` y `public.note_leave`: nuevas, las dos acciones
- `public.notes_to_review`: nueva, la lista. Sin sitio, todos los que puede ver quien pregunta; con un turno, lo de ese turno. Solo lectura
- `public.notes_review_count`: nueva, solo el número, para la fila del inicio. Se pide al abrir el inicio y al salir de la lista, nunca en la recarga de cada pocos segundos: esto no urge y no debe sumarle carga a la base
- `lib/screens/sites/notes_review.dart` (nuevo): la lista y sus dos botones, una sola pantalla para los dos papeles
- `lib/screens/supervisor/supervisor_home.dart` y `lib/screens/admin/admin_home.dart`: la fila "Registros por revisar", solo si hay alguno
- `lib/screens/sites/alert_chat.dart`: en el aviso "No se guardó", el botón "Ver y aplicar"
- `lib/screens/admin/admin_shifts.dart`: la marca en el detalle del turno
- `lib/screens/admin/shift_form.dart`: puede abrirse con el guarda, el sitio y el día ya puestos
- `docs/disenos/la-puerta-del-cuaderno.md`, versión 14: la tabla de `private.note_verdict` y la pregunta abierta citan este diseño
- `supabase/tests/una_regla_un_dueno.sql`: nadie más resuelve una anotación, ni entra a nombre de otro, ni decide de qué sitio es; cada una con su función plantada
- `supabase/tests/puerta_respuestas.sql`: los códigos que cambian de respuesta
- `supabase/tests/dos_conexiones/comun/candados_lista.txt`: `public.note_apply`, con los mismos candados que `public.note_send`

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Supervisor y administración | En su inicio, si hay | "Registros por revisar: 4". Debajo: "Se anotaron sin internet y el sistema no los aceptó" |
| Los dos | Arriba de la lista | "Corrija la causa y toque Aplicar. Entran con la hora en que se hicieron." |
| Los dos | Cada grupo | "Beto en Casa. 4 registros, de 6:00 AM a 11:40 AM" |
| Los dos | Cada renglón | "Inicio de turno, 6:00 AM. No entró: no tiene turnos asignados en Casa." |
| Los dos | Hora sin comprobar | "Su teléfono marcaba las 6:00 AM, sin comprobar. Llegó al sistema a las 5:10 PM." |
| Los dos | Lo entregó otra persona | "Lo entregó Juan desde el mismo teléfono." |
| Los dos | Antes de aplicar | "Van a entrar 4 registros a nombre de Beto, con su hora. Va a quedar anotado que los aplicó usted." |
| Los dos | Entraron todos | "Listo. Los 4 registros de Beto ya están guardados." |
| Los dos | Entraron algunos | "Entraron 3 de 4. El que falta sigue en la lista con su motivo." |
| Los dos | Ninguno, sin corregir la causa | "Todavía no pueden entrar: Beto no tiene turno en Casa a esa hora. Corrija eso primero." |
| Los dos | Otra persona se adelantó | "Sahir ya lo aplicó a las 6:40 PM." |
| Los dos | Sin señal a la mitad | "Se cortó la conexión. Entraron 2; los demás siguen en la lista. Toque Aplicar otra vez." |
| Administración | "Dejarlo sin aplicar" | "No va a contar como hecho. Queda guardado con su motivo y lo puede aplicar después." |
| Administración | Motivo corto | "Escriba por qué no se aplica (5 letras o más)." |
| Los dos | No cargó la lista | "No se pudo cargar. Revise su conexión e intente de nuevo." Nunca una lista vacía |
| Los dos | Lista vacía | "No hay registros por revisar." |
| Quien no puede | Lo intenta | "Esto lo aplica el supervisor del sitio o la administración." |

El guarda no lee nada nuevo en este paso. Lo que verá en su teléfono va en el siguiente.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| A1 | Beto inicia y recibe sin señal, sin turno: quedan por revisar, completos, con la marca, y no se mueve ningún puesto ni suena nada | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A2 | Le cargan el turno de esas horas: no entra solo, tampoco si el teléfono lo repite | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A3 | Tocan "Aplicar": entra a nombre de Beto, con su hora de las 6:00, y queda quién, con qué papel y cuándo | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A4 | Tocan sin corregir la causa: no entra, sigue en la lista y no queda nada a medias | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A5 | Se aplica tres días después: la hora es la del toque, la misma que habría salido el primer día | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A6 | La hora no se pudo comprobar: entra y queda "Hora por revisar". No saca a quien ya está | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A7 | Inicio, recepción, dos novedades y entrega: entran en su orden, y el puesto queda libre al final | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A8 | Ana tenía Garita a esa hora: no entra, dice quién la tenía, y Ana no pierde nada | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A9 | Recibir en el momento y con señal, rechazado: `no_aplicada`, no llega a la lista. A los 5 minutos y un segundo, sí | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A10 | Una novedad rechazada en el momento sí queda en la lista | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A11 | Cada código de error suena o calla igual que antes de este cambio | `supabase/tests/puerta_respuestas.sql` |
| A12 | "Llegué" con el turno ya cancelado: ni a la lista ni cuenta | `supabase/tests/puerta_respuestas.sql` |
| A13 | Cada papel de la tabla, y otra empresa: ve y aplica solo quien dice la tabla | `supabase/tests/aplicar_quien_puede.sql` |
| A14 | Un supervisor que cubre monitoreo no ve los de un sitio que no es suyo | `supabase/tests/aplicar_quien_puede.sql` |
| A15 | Nadie aplica lo que anotó él mismo | `supabase/tests/aplicar_quien_puede.sql` |
| A16 | El teléfono dice un sitio de otra empresa: lo ve solo la administración de Beto | `supabase/tests/aplicar_quien_puede.sql` |
| A17 | El supervisor no puede dejar sin aplicar. Administración sí, con motivo, y sin motivo no | `supabase/tests/aplicar_quien_puede.sql` |
| A18 | La lista no trae número de documento, llave del pánico ni llave del cuaderno | `supabase/tests/aplicar_quien_puede.sql` |
| A19 | Lo dejado sin aplicar sigue completo y se puede aplicar después | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A20 | La cuenta de Beto está desactivada: no entra, lo dice, y no se pierde | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A21 | Un ingreso de la garita: se aplica a nombre de la garita | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A22 | Una foto por revisar: al aplicar queda en su registro. Si falta su registro, no entra y lo dice | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A23 | Tenía el aviso "No se guardó": al aplicar se cierra solo, con quién lo aplicó. Los avisos de otros no se tocan | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A24 | Un "Llegué" que quedó por revisar por la llave: sin la llave del pánico no entra y dice por qué | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A25 | Pasan 91 días: lo pendiente, lo aplicado a mano y lo dejado sin aplicar siguen ahí | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| A26 | Dos personas aplican el mismo a la vez: entra una sola vez y la otra lee quién fue | `supabase/tests/dos_conexiones/aplicar_a_la_vez.sh` |
| A27 | Se aplica mientras el teléfono manda el mismo: una sola vez | `supabase/tests/dos_conexiones/aplicar_a_la_vez.sh` |
| A28 | Se aplica mientras alguien pide auxilio: el pánico no espera ni se corta | `supabase/tests/dos_conexiones/aplicar_a_la_vez.sh` |
| A29 | La marca la ve administración en el turno. El supervisor no | `supabase/tests/aplicar_quien_puede.sql` |
| A30 | El guarda o la garita siguen usando la cola de hoy: nada cambia para ellos | `supabase/tests/puerta_clases.sql` |
| A31 | A 360 y 1280 píxeles se leen completos el motivo y los botones. Sin nada por revisar, la fila no sale | `test/notes_review_test.dart` |
| A32 | Se corta la conexión a la mitad: dice cuántos entraron y los demás siguen | `test/notes_review_test.dart` |
| A33 | De punta a punta en la web: Sahir ve lo de Beto y no puede cargar el turno; Josselyn lo carga; Sahir aplica; Josselyn ve la marca | `auditoria/locales/aplicar-lo-que-no-entro.js` |

A1, A3 y A23 salen en rojo con la base de hoy.

## Reglas que toca

| Regla | Qué cumple | Casos |
|---|---|---|
| Base 33 | El botón, sus dos papeles, la hora, la marca y la lista | A1 a A8, A13, A29 |
| Base 3, 4 y 5 | Quién entra lo sigue diciendo `private.post_entry` | A4, A8 |
| Base 27 y P7 | Vale con su hora. Nunca saca a quien ya está por una hora sin comprobar | A5, A6 |
| Base 36 | La marca no es una falta | A29 |
| R3 | Lo rechazado nunca desaparece sin que alguien lo pueda ver | A1, A10, A25 |
| R12 | Sin asignación no entra. Cambia que ya no espera en el teléfono, sino en la lista | A1, A2 |
| R17 | La llegada a un turno cancelado no cuenta | A12 |

## Decidido por Claude

**Cambia quién puede, así que Isaac lo ve antes de fusionar:**
- "Dejarlo sin aplicar", solo para administración y con motivo.

**No cambia quién puede, a quién le suena ni quién responde:**
- un inicio sin asignación espera el toque aunque ya le hayan cargado el turno: es la regla base 33 leída al pie de la letra;
- lo rechazado en el momento y con señal, al iniciar o moverse de puesto, no va a la lista;
- nadie aplica lo que anotó él mismo;
- la lista no suena: solo se ve cuántos hay;
- un solo botón por persona y sitio, no uno por registro;
- aplicar quita el aviso "No se guardó" con el nombre de quien lo aplicó.

## Lo que queda sin comprobar

- Depende de `private.post_entry`, que está escrita y sin publicar. Si su revisión la cambia, este diseño se vuelve a leer antes de programar.
- No está medido cuánto pesa contar los pendientes. Se mide con 10,000 anotaciones guardadas y 200 por revisar, y no se publica si pasa de 20 milisegundos.
