# Diseño: el botón "Aplicar"

Primer paso de la parte 3 de "sin perder información" (regla base 33). Va antes de que cualquier teléfono use la puerta de `docs/disenos/la-puerta-del-cuaderno.md`, y después de "entra quien tiene turno" (PR 328) y "llegó y no puede recibir" (PR 329). Al publicarse, el guarda no nota nada: su teléfono empieza a usar la puerta en el paso siguiente, y hasta entonces la lista sale vacía y no se muestra.

**Ya lo aprobó Isaac** (regla base 33, 30 dic): lo ven el supervisor del sitio y administración, primero corrigen la causa y después tocan, entra a nombre de su dueño y con su hora, no se salta ninguna regla, y queda quién lo tocó. **Tres cosas que no estaban ahí se le mostraron y dijo que sí el 31 de diciembre:** "Dejarlo sin aplicar", solo administración y con motivo; que un inicio sin asignación ya no entra solo; y que quien anotó algo puede aplicarlo él mismo.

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
| Un registro del guarda o de la garita con 42501, P0001, 22023, 22P02, 23503, 23505 o 23514: la base dijo que no | `por_revisar` | Lo mismo que hoy: naranja "No se guardó" con 22023, 22P02, 23503, 23505 y 23514; nada con 42501 y P0001 |
| Iniciar, recibir, entregar o cambiar de puesto, si llegó tarde | `por_revisar` | Igual |
| Lo mismo, pero en el momento y con señal | `no_aplicada` | Igual |
| **Cualquier otro código**, por ejemplo dos que se cruzan (40P01) | `otra_vez`, sin cambio: el teléfono la conserva y la repite | A los 10 minutos, "Todavía no se guarda", como hoy |
| **La base no puede contestar** (57014 y clases 08, 25, 53, 57 y 58) | Falla la llamada entera, sin cambio: no queda respuesta y el teléfono la conserva | Nada |
| La llave no vale todavía, su dueño no ha entrado o pasó el tope del día | `espera`, sin cambio | Nada |
| "Llegué", "No puedo llegar" y "Voy tarde" | Como hoy | Como hoy |
| El teléfono repite uno que ya está en la lista | `por_revisar`, sin escribir ni sonar otra vez | Nada |

- **Una falla pasajera nunca llega a la lista.** Solo queda por revisar lo que la base leyó y no aceptó.
- **"En el momento" es una respuesta, no un registro.** Beto está ahí, lee por qué no puede recibir y qué hacer. Si le asignan el turno toca otra vez, y su hora cuenta desde que llegó (PR 329). Si cada toque quedara en la lista, tres intentos serían tres renglones de lo mismo. "Tarde" es lo que ya dice `private.note_hour`: más de 5 minutos.
- **Lo de quien cubre no entra a la lista** porque ahí el "no" es definitivo: ya mandaron a otro o se canceló, y esa llegada no cuenta (contrato de turnos, R17, confirmado por Isaac). Queda anotada con su hora, como hoy. La única que sí llega a la lista es la que quedó por revisar por la llave del cuaderno, y tiene su propia salida (abajo).
- **`no_aplicada` queda para lo que nadie puede corregir:** una clase que no existe, algo demasiado largo, o el registro o la foto de otra persona.

### La pregunta que la puerta dejó abierta

**Un inicio sin asignación ya no entra solo al asignarlo: espera el toque.** La regla base 33 lo dice en ese orden, corregir y después tocar, y así siempre queda quién respondió por esa entrada. **Cambia algo de hoy, y por eso lo ve Isaac:** ahora entra solo al asignarlo (R12), y desde aquí alguien tiene que tocar. Hasta que toquen, ese turno sale sin llegada.

Quién puede entrar y a qué hora no se decide aquí. Lo decide `private.post_entry` (PR 328) con la hora del toque. Si administración le carga a Beto el turno de esas horas, aunque ya hayan pasado, el mismo registro entra.

### Qué hace "Aplicar": `public.note_apply`

Una anotación por llamada, igual que la puerta y por el mismo camino:

1. Toma su renglón. Si otra persona ya la resolvió, dice quién y a qué hora, y no hace nada.
2. Pregunta a `private.note_can`.
3. Pide lugar a `private.note_turn`, el mismo freno del teléfono.
4. La guarda con `private.note_run`: entra como Beto, con la hora de su toque y el reloj del primer envío. Es la función que usa también `public.note_send`, así que pasa por las mismas reglas. **No hay otra forma de entrar.**
5. Si entra, anota quién la tocó, con qué papel y a qué hora, en el renglón y en `audit_log`, y quita su aviso "No se guardó" si seguía abierto.
6. Si no entra, se queda en la lista con el motivo nuevo. Nada queda a medias.
7. Si no había lugar en el freno, o la base falló sin contestar, el renglón queda como estaba. La pantalla lo repite sola hasta 3 veces, esperando lo que le diga la base, o 5 segundos si no dijo nada. Si tampoco, lo dice y deja el botón. Repetir no duplica: el paso 1 lo frena.

**La pantalla junta lo de una persona en un sitio** y tiene un solo botón, "Aplicar los 4". Los manda de uno en uno, en el orden en que Beto los hizo, porque la entrega necesita que antes entre la recepción. Uno que no entra no frena a los demás. Si se corta a la mitad, los que faltan siguen en la lista.

### Quién puede: `private.note_can`

| Quién | Ve y aplica | Deja sin aplicar |
|---|---|---|
| Supervisor asignado al sitio | Sí | No |
| Administración | Sí | Sí |
| Monitoreo, y el supervisor que cubre monitoreo en un sitio que no es suyo | No | No |
| Guarda, garita, cliente, condómino | No | No |

**La versión del guarda sobre una falta la ve y la aplica solo la administración** (regla base 36). Quién la lee ya tiene dueña, `private.is_fault_reply_recipient`, y `private.note_can` se lo pregunta: para las clases `fault_reply` y `consequence_answer` no vale ser el supervisor del sitio. Al supervisor no le sale en la lista, no se le suma en el número y no la puede aplicar. Si la falta que nombra no existe, la ve la administración, para que no se pierda.

**Lo que la administración dejó sin aplicar, después lo aplica solo ella.** El supervisor lo ve en "Resueltos" con su motivo y sin el botón. Si no, bastaría un toque para deshacer lo que la administración decidió.

De quién es cada sitio lo contesta `private.photo_manages_site`, como en lo demás: `private.note_can` solo agrega quién puede dejar sin aplicar, que una llegada a cubrir no se aplica, y los dos casos de arriba. La cuenta, la lista y los dos botones le preguntan con la clase y la falta de cada anotación. Lo que no dice de qué sitio es, o lo que dice uno de otra empresa, lo ve solo administración. 

**Quien lo anotó también puede aplicarlo**, si es supervisor de ese sitio o administrador: por ejemplo, el supervisor que cubrió un puesto. Prohibirlo dejaría esos registros sin salida en una empresa con un solo administrador o en un sitio sin otro supervisor. A cambio queda a la vista: "Lo aplicó Sahir, la misma persona que lo anotó", como el pánico que cierra el administrador único. No le da ventaja: pasa por las mismas reglas que si hubiera entrado solo. El súper administrador puede lo mismo que administración, como en todo lo demás.

### "Dejarlo sin aplicar": `public.note_leave`

Solo administración, con motivo de 5 letras o más. Hay registros que no van a entrar nunca: Beto recibió Garita a la hora en que ya la tenía Ana. Sin esta salida la lista solo crece, y lo que sí hay que corregir se pierde entre lo que no. **No borra nada:** sale de "Por revisar" y queda completo en "Resueltos", con quién, cuándo y por qué. Desde ahí la administración lo puede aplicar si después cambia algo, y se sigue viendo quién lo había dejado y por qué.

### La marca "Inicio sin asignación"

La pone la puerta cuando rechaza un inicio o una recepción y `private.post_entry` contesta que esa persona no tenía ningún turno a esa hora. Se escribe en el primer "no", antes de que alguien corrija la causa: después ya no se sabría. La ve solo administración, en "Resueltos" y en el detalle del turno: "Inicio sin asignación. Lo aplicó Sahir a las 6:40 PM". No es una falta: la decide el administrador (regla base 36).

### Lo que se le muestra a quien revisa

Quién, qué anotó, a qué hora, por qué no entró y qué le toca hacer. La hora sin comprobar lo dice, con las dos horas. De una visita se ve el nombre y la placa, **nunca el número de documento**. Al aplicarla, ese número queda solo en su registro: la copia de la lista se borra en ese momento. Una foto dice "Con foto" y se ve en su registro cuando entra, con los permisos de siempre.

`private.note_fix` contesta qué corregir. **No decide nada ni lee el texto del motivo:** le pregunta la causa a quien ya la decide, y escribe el consejo.

`private.post_entry` dice hoy una sola frase, escrita para el guarda: el hecho y después qué hacer ("Por favor llame a su supervisor"). **Desde aquí entrega también el hecho aparte,** y a quien revisa se le muestra solo eso. Lo que lee el guarda no cambia ni una letra. El motivo que dio cualquier otra función se muestra entero y entre comillas, como lo que es: lo que el sistema le contestó a esa persona.

| Causa | A quién se la pregunta | A administración | Al supervisor |
|---|---|---|---|
| Inicio o recepción sin turno a esa hora | `private.post_entry` | Botón "Cargar su turno", ya con el guarda, el sitio y el día | "Pídale a la administración que le cargue el turno de esa hora." Si puede gestionar turnos (`private.can_manage_shifts`), el mismo botón |
| Otra persona tenía el puesto, o todavía no era su hora | `private.post_entry`, que ya dice quién y hasta cuándo | Lo que ella dijo, y "Si es un error, corrija los turnos. Si no, déjelo sin aplicar." | Lo que ella dijo, y "Avise a la administración." |
| Su cuenta o el sitio están desactivados | El dato guardado en `profiles.active` y `sites.active` | "Actívelo para aplicar, o déjelo sin aplicar." | "Avise a la administración." |
| Llegó por la llave y no se pudo comprobar | La respuesta de `private.note_key_owner`, ya escrita en el renglón | "No se pudo comprobar que lo hizo él en su turno. Llámelo y, si es suyo, aplíquelo." | Igual |
| Una llegada a cubrir | `private.note_can` | "Esta llegada ya no se puede aplicar: necesitaba la comprobación de ese teléfono en el momento. Llame a Pedro y déjela sin aplicar con lo que le diga." | "Esta llegada ya no se puede aplicar. La revisa la administración." |
| Su versión de una falta | `private.is_fault_reply_recipient` | "Ya puede leerla aquí. Si no hay nada que corregir, déjela sin aplicar con lo que decida." | No la ve |
| La administración la dejó sin aplicar | `private.note_can` | Lo que toque según las otras filas | "La administración lo dejó sin aplicar: solo ella puede aplicarlo." |
| Cualquier otra, también un teléfono sin registrar | El motivo que dio la base al rechazarla | "El sistema le contestó: «teléfono no registrado». Corrija eso y toque Aplicar." | Igual |

La marca "Inicio sin asignación" también la contesta `private.post_entry`, con su respuesta de que no tenía ningún turno.

### Si por esa ausencia ya había una alerta o un caso

"Aplicar" no agrega ninguna regla de alertas: pasa lo mismo que si el inicio hubiera entrado tarde solo.

| Cómo estaba | Qué pasa al aplicar | Qué ve administración |
|---|---|---|
| La alerta de que no inició sigue abierta | Lo decide `private.late_start_close`, como hoy: la cierra si su puesto ya tiene quien lo cuide. Si sigue vacío, no la cierra | Cerrada, con "El guarda inició turno a las 6:00 AM". O abierta, con esa línea y "Su puesto sigue sin nadie que lo haya recibido" |
| "Puesto sin guarda" sigue abierta | La recepción hace lo de siempre (contrato de turnos, R19): se cierra sola si la hora comprobada dice que el puesto no estuvo solo más de 5 minutos. Si lo estuvo, o la hora no se pudo comprobar, queda por decidir | Lo de siempre |
| El caso ya se cerró, con falta o sin falta | **No se reabre y la falta no cambia:** la decide solo el administrador (regla base 36). En ese caso se escribe, sin sonar: "Beto sí inició a las 6:00 AM. El registro entró tarde y lo aplicó Sahir a las 6:40 PM." | Esa línea en el caso, y en "Resueltos" el botón "Ver el caso" |

La línea en el caso cerrado la escribe `public.note_apply`. Cuál es la alerta de ese turno no se adivina: lo dice `private.late_key`, la misma llave con que nació.

### La llegada a cubrir que quedó por revisar por la llave

"Llegué" necesita la llave del pánico de ese teléfono, porque con ella cuenta después su silencio, y la puerta no la guarda nunca. **Así que esa llegada no se puede aplicar, y la pantalla no ofrece el botón.** La ven los dos papeles, para que se sepa que llegó, y administración la saca con "Dejarlo sin aplicar" después de hablar con esa persona. No mueve el puesto ni la cobertura: es de hace horas o días.

## Qué se borra

- En `private.note_verdict`: la lista de códigos que "esperan" en lo del guarda, y la que se descarta
- En `public.note_send`: su copia de cómo entrar a nombre del dueño, que pasa a `private.note_run`, y decidir por su cuenta si un "no" suena, que pasa a `private.note_verdict`
- En `public.report_op_saved`: cerrar el aviso ahí mismo, que pasa a `private.op_alert_done`

## Qué más cambia

- Tabla `private.note_inbox`: de qué sitio es, con qué teléfono se hizo, quién la resolvió, con qué papel, cuándo y por qué, si era un inicio sin asignación, y un índice de lo que falta revisar por sitio
- `private.note_kinds`: dice qué clases piden entrar o moverse de un puesto
- `private.note_open`: escribe el sitio y el teléfono al crear el renglón
- `private.note_cleanup`: no borra el renglón de lo que aplicó una persona. A los 90 días le quita lo anotado, que ya está en su registro, y queda quién, qué clase, cuándo y quién lo aplicó
- `private.post_entry`: entrega aparte el hecho, sin el consejo para el guarda
- `private.note_read` y `private.note_take`: la constancia de la hora lleva cuándo **llegó** la anotación, no cuándo se guardó. `private.note_judged` decide con ella quién llegó después de quién: sin esto, un relevo aplicado horas más tarde se juzgaba con la hora de quien tocó "Aplicar". Lo encontró C6 al programarlo. Lo que entra al primer envío llega y se guarda a la vez, así que para eso no cambia nada. **Sí cambia para lo que recibió `otra_vez` y entró solo después:** su constancia dice ahora cuándo llegó la primera vez, que es lo cierto (C43)
- `public.note_apply` y `public.note_leave`: nuevas, las dos acciones
- `public.notes_to_review`: nueva, la lista. Sin sitio, todos los que puede ver quien pregunta; con un turno, lo de ese turno; con una empresa, solo los de ella, para el súper administrador, que las ve de una en una. Solo lectura
- `public.notes_review_count`: nueva, solo el número, para la fila del inicio, también por empresa. Se pide al abrir el inicio y al salir de la lista, nunca en la recarga de cada pocos segundos: esto no urge y no debe sumarle carga a la base
- `lib/screens/sites/notes_review.dart` (nuevo): la lista y sus dos botones, una sola pantalla para los dos papeles
- `lib/screens/supervisor/supervisor_home.dart` y `lib/screens/admin/admin_home.dart`: la fila "Registros por revisar", solo si hay alguno
- `lib/screens/sites/alert_chat.dart`: en el aviso "No se guardó", el botón "Ver y aplicar"
- `lib/screens/admin/admin_shifts.dart`: la marca en el detalle del turno
- `lib/screens/admin/shift_form.dart`: puede abrirse con el guarda, el sitio y el día ya puestos
- `docs/disenos/la-puerta-del-cuaderno.md`, versión 14: la tabla de `private.note_verdict` y la pregunta abierta citan este diseño
- `supabase/tests/una_regla_un_dueno.sql`: nadie más resuelve una anotación, ni entra a nombre de otro, ni decide de qué sitio es, y `private.note_fix` no lee turnos, puestos ni teléfonos por su cuenta; cada una con su función plantada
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
| Los dos | No había lugar, y ya repitió 3 veces | "El sistema está ocupado. Entraron 2; los demás siguen en la lista. Toque Aplicar en un minuto." |
| Los dos | La base cortó la llamada, y ya repitió 3 veces | "El sistema no contestó. No se perdió nada: los que faltan siguen en la lista. Toque Aplicar otra vez." |
| Los dos | En "Resueltos", si lo aplicó quien lo anotó | "Lo aplicó Sahir, la misma persona que lo anotó, a las 6:40 PM." |
| Administración | En el caso ya cerrado | "Beto sí inició a las 6:00 AM. El registro entró tarde y lo aplicó Sahir a las 6:40 PM." |
| Administración | "Dejarlo sin aplicar" | "No va a contar como hecho. Queda guardado con su motivo y lo puede aplicar después." |
| Los dos | En "Resueltos", si antes la habían dejado sin aplicar | "Lo aplicó Aldo a las 6:40 PM. Josselyn lo había dejado sin aplicar a las 5:10 PM. Motivo: Lo anotó en otro sitio" |
| Administración | Motivo corto | "Escriba por qué no se aplica (5 letras o más)." |
| Los dos | No cargó la lista | La franja de toda la app, con "Reintentar": "No se pudo actualizar. Todavía no hay datos: no quiere decir que todo esté bien." Nunca una lista vacía |
| Los dos | Lista vacía | "No hay registros por revisar." |
| Quien no puede | Lo intenta | "Esto lo aplica el supervisor del sitio o la administración." |

El guarda no lee nada nuevo en este paso. Lo que verá en su teléfono va en el siguiente.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto inicia y recibe sin señal, sin turno: quedan por revisar, completos, con la marca, y no se mueve ningún puesto ni suena nada | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C2 | Le cargan el turno de esas horas: no entra solo, tampoco si el teléfono lo repite | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C3 | Tocan "Aplicar": entra a nombre de Beto, con su hora de las 6:00, y queda quién, con qué papel y cuándo | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C4 | Tocan sin corregir la causa: no entra, sigue en la lista y no queda nada a medias | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C5 | Se aplica tres días después: la hora es la del toque, la misma que habría salido el primer día | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C6 | La hora no se pudo comprobar: entra y queda "Hora por revisar". No saca a quien ya está | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C7 | Inicio, recepción, dos novedades y entrega: entran en su orden, y el puesto queda libre al final | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C8 | Ana tenía Garita a esa hora: no entra, dice quién la tenía, y Ana no pierde nada | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C9 | Recibir en el momento y con señal, rechazado: `no_aplicada`, no llega a la lista. A los 5 minutos y un segundo, sí | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C10 | Una novedad rechazada en el momento sí queda en la lista | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C11 | Cada código suena o calla igual que antes de este cambio, comparado aparte con la lista del guarda y con la de "Llegué" | `supabase/tests/puerta_respuestas.sql` |
| C12 | "Llegué" con el turno ya cancelado: ni a la lista ni cuenta | `supabase/tests/puerta_respuestas.sql` |
| C13 | Cada papel de la tabla, y otra empresa: ve y aplica solo quien dice la tabla | `supabase/tests/aplicar_quien_puede.sql` |
| C14 | Un supervisor que cubre monitoreo no ve los de un sitio que no es suyo | `supabase/tests/aplicar_quien_puede.sql` |
| C15 | Una empresa con un solo administrador y un sitio sin supervisor: él ve, aplica y deja sin aplicar. Si era algo suyo, queda escrito que lo aplicó quien lo anotó | `supabase/tests/aplicar_quien_puede.sql` |
| C16 | El teléfono dice un sitio de otra empresa: lo ve solo la administración de Beto | `supabase/tests/aplicar_quien_puede.sql` |
| C17 | El supervisor no puede dejar sin aplicar. Administración sí, con motivo, y sin motivo no | `supabase/tests/aplicar_quien_puede.sql` |
| C18 | La lista no trae número de documento, llave del pánico ni llave del cuaderno | `supabase/tests/aplicar_quien_puede.sql` |
| C19 | Lo dejado sin aplicar sigue completo y se puede aplicar después | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C20 | La cuenta de Beto está desactivada: no entra, lo dice, y no se pierde | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C21 | Un ingreso de la garita: se aplica a nombre de la garita | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C22 | Una foto por revisar: al aplicar queda en su registro. Si falta su registro, no entra y lo dice | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C23 | Tenía el aviso "No se guardó": al aplicar se cierra solo, con quién lo aplicó. Los avisos de otros no se tocan | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C24 | Un "Llegué" que quedó por revisar por la llave: nadie puede aplicarlo, dice por qué, y administración lo deja sin aplicar. No mueve el puesto ni la cobertura | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C25 | Pasan 91 días: lo pendiente y lo dejado sin aplicar siguen completos, porque son la única copia. De lo aplicado a mano queda quién, qué y cuándo | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C26 | Dos personas aplican el mismo a la vez: entra una sola vez y la otra lee quién fue | `supabase/tests/dos_conexiones/aplicar_a_la_vez.sh` |
| C27 | Se aplica mientras el teléfono manda el mismo: una sola vez | `supabase/tests/dos_conexiones/aplicar_a_la_vez.sh` |
| C28 | Se aplica mientras alguien pide auxilio: el pánico no espera ni se corta | `supabase/tests/dos_conexiones/aplicar_a_la_vez.sh` |
| C29 | La marca la ve administración en el turno. El supervisor no | `supabase/tests/aplicar_quien_puede.sql` |
| C30 | El guarda o la garita siguen usando la cola de hoy: nada cambia para ellos | `supabase/tests/puerta_clases.sql` |
| C31 | A 360 y 1280 píxeles se leen completos el motivo y los botones. Sin nada por revisar, la fila no sale | `test/notes_review_test.dart` |
| C32 | Se corta la conexión a la mitad: dice cuántos entraron y los demás siguen | `test/notes_review_test.dart` |
| C33 | De punta a punta en la web: Sahir ve lo de Beto y no puede cargar el turno; Josselyn lo carga; Sahir aplica; Josselyn ve la marca | `auditoria/locales/aplicar-lo-que-no-entro.js` |
| C34 | Un cruce (40P01) o un código desconocido: `otra_vez`, no llega a la lista. 57014 y las clases 08, 25, 53, 57 y 58: falla la llamada entera | `supabase/tests/puerta_respuestas.sql` |
| C35 | Al aplicar no hay lugar en el freno, o la base corta la llamada: el renglón queda igual y al repetir entra una sola vez | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C36 | La pantalla repite sola hasta 3 veces y después lo dice | `test/notes_review_test.dart` |
| C37 | La alerta de que no inició sigue abierta: al aplicar se cierra como si hubiera entrado tarde. Con el puesto todavía vacío, sigue | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C38 | El caso ya estaba cerrado con falta: no se reabre, la falta no cambia, queda la línea escrita y nada suena | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C39 | "Puesto sin guarda" abierta: solo menos de 5 minutos con hora comprobada, se cierra; más, o sin comprobar, queda por decidir | `supabase/tests/aplicar_lo_que_no_entro.sql` |
| C40 | La versión del guarda, rechazada: el supervisor no la ve, no la cuenta ni la aplica. La administración la lee y sabe qué hacer. De una falta que no existe, la lee solo la administración | `supabase/tests/aplicar_quien_puede.sql` |
| C41 | La administración la dejó sin aplicar: el supervisor ve el motivo y no la aplica. La administración sí, y el motivo se sigue viendo | `supabase/tests/aplicar_quien_puede.sql` |
| C42 | Se aplica una visita: el número de documento queda solo en su registro. La que falta lo conserva | `supabase/tests/aplicar_quien_puede.sql` |
| C43 | Recibió `otra_vez` y entró sola 3 horas después: su constancia dice cuándo llegó la primera vez | `supabase/tests/aplicar_lo_que_no_entro.sql` |

C1, C3 y C23 salen en rojo con la base de hoy.

## Reglas que toca

| Regla | Qué cumple | Casos |
|---|---|---|
| Base 33 | El botón, sus dos papeles, la hora, la marca y la lista | C1 a C8, C13, C29 |
| Base 3, 4 y 5 | Quién entra lo sigue diciendo `private.post_entry` | C4, C8 |
| Base 27 y P7 | Vale con su hora. Nunca saca a quien ya está por una hora sin comprobar | C5, C6 |
| Base 36 | La marca no es una falta, aplicar no cambia una falta ya decidida, y la versión del guarda la lee solo la administración | C29, C38, C40 |
| R3 | Lo rechazado nunca desaparece sin que alguien lo pueda ver | C1, C10, C25 |
| R12 | Sin asignación no entra. Cambia que ya no espera en el teléfono, sino en la lista | C1, C2 |
| R17 y R19 | La llegada a un turno cancelado no cuenta. El puesto solo más de 5 minutos queda por decidir | C12, C39 |

## Decidido por Claude

**Cambia quién puede o quién responde, así que Isaac lo ve antes de fusionar:**
- "Dejarlo sin aplicar", solo para administración y con motivo;
- quien anotó algo puede aplicarlo él mismo si es supervisor del sitio o administrador, y queda escrito;
- un inicio sin asignación espera el toque aunque ya le hayan cargado el turno. Es el orden que dice la regla base 33, pero hoy entra solo (R12).

**No cambia quién puede, a quién le suena ni quién responde:**
- lo rechazado en el momento y con señal, al iniciar o moverse de puesto, no va a la lista;
- la lista no suena. **Isaac debe saberlo:** el número se ve al abrir el inicio, así que un registro que tampoco abrió su aviso puede pasar días sin que nadie lo mire;
- un solo botón por persona y sitio, no uno por registro;
- lo aplicado sobre un caso ya cerrado solo escribe una línea en él;
- aplicar quita el aviso "No se guardó" con el nombre de quien lo aplicó;
- lo que la administración dejó sin aplicar lo aplica solo ella. Es lo más estrecho de lo que Isaac eligió, "Solo administración, con motivo";
- lo que falta revisar y lo dejado sin aplicar guardan completo lo anotado, también el documento de una visita, sin plazo: es la única copia. Lo aplicado no.

## Lo que queda sin comprobar

- Medido en base local, con 10,000 anotaciones y 200 por revisar: el número tarda 5 a 11 milisegundos (el tope es 20) y la lista 0.2 segundos. Falta verlo en la base real, donde hoy la lista está vacía.
