# Diseño: entra quien tiene turno

La puerta de la tercera parte de "El turno es del puesto". Necesita antes, en este orden: "la hora del toque la decide una sola función" (`docs/disenos/la-hora-del-toque.md`), "la estancia guarda la hora del toque" (`docs/disenos/la-estancia-guarda-la-hora-del-toque.md`) y "el puesto lo cambia quien manda" (`docs/disenos/el-puesto-lo-cambia-quien-manda.md`). Se publica el mismo día que "llegó y no puede recibir" (`docs/disenos/llego-y-no-puede-recibir.md`), que trae el aviso al supervisor que pide la regla base 4.

**Cambia quién puede hacer algo, así que Isaac da su sí antes de fusionar.** Hoy cualquier guarda del sitio recibe cualquier puesto, tenga turno o no. Con esto solo recibe el puesto de su turno, a su hora. También cambian otras dos cosas: solo entrega un puesto quien lo tuvo, y un turno cargado en un sitio que no es de los suyos le abre ese sitio mientras dure.

**Lo que Isaac tiene que saber antes:** desde ese día, quien no tenga turno cargado no entra. Hoy se recibe mucho sin turno. Hay que cargar los turnos antes de publicarlo.

## Causa raíz

**Lo que pasa.** Un guarda cuyo turno fue de 7 a 9 recibe el puesto a las 10:21. Otro sin turno recibe Garita y saca a quien estaba. Uno que cubre recibe un puesto que no era.

**Por qué.** Nadie contesta "¿puede esta persona recibir este puesto ahora?". Recibir solo pregunta si el guarda está asignado al sitio. Lo demás se decide por pedazos, y ninguno mira el turno del puesto:

| # | Dónde se decidía | Qué preguntaba |
|---|---|---|
| 1 | `private.submit_handover_do` | Si es un guarda del sitio |
| 2 | `private.register_verification_do` | Lo mismo, al iniciar turno |
| 3 | `private.handover_displace` | A quién saca: al que lleva más tiempo |
| 4 | `private.cover_temp_assign` | Si quien mandaron a cubrir puede entrar: solo con el inicio estricto encendido, y si fallaba no se enteraba nadie |
| 5 | `private.shift_for`, al recibir y al iniciar | De qué turno es la llegada: adivina el más cercano |
| 6 | `lib/screens/guard/guard_home.dart` | Qué puesto se ofrece: todos |

Quedan en uno: `private.post_entry`.

**De la misma causa sale otra falla,** vista el 30 de diciembre. Leo recibe Garita sin turno y la entrega. Después le cargan un turno, y ese turno nace "terminado", con la llegada y la entrega de antes. Nadie lo espera, no suena si no llega, y si lo mandan a cubrir la app contesta "Este turno ya no se puede cubrir (estado: terminado)". Pasa porque lo que se recibió sin turno no dice de qué turno es, y `private.shift_facts` lo adivina: mismo guarda, mismo sitio, hora parecida. No mira ni el puesto ni si ya se había ido. Con la puerta ya nada nuevo entra sin turno, pero lo que se recibió antes sigue ahí.

## Función dueña de la regla

- Qué puesto puede recibir una persona, desde qué hora y hasta cuándo: `private.post_entry`
- Quién tenía un puesto a una hora: `private.post_held_at`
- Qué tenía asignado una persona a una hora: `private.guard_slots`
- Qué puesto puede entregar una persona: `private.can_deliver`
- Con qué hora se juzga lo que no se pudo comprobar: `private.note_judged`
- Darle la entrada a un sitio que no es de los suyos: `private.site_access_give`
- Qué lee quien perdió el puesto porque otro lo recibió: `private.post_lost_text`
- A qué turno le toca lo que se anotó sin decir de cuál era: `private.shift_unnamed`

## Cómo decide

`private.post_entry` contesta por cada puesto que la persona tiene asignado en ese sitio. Todos le preguntan a ella: recibir, iniciar turno y el teléfono. Quien recibe o inicia pasa por `private.entry_gate`, que solo la consulta: deja pasar, o rechaza con el texto que ella dio.

| Situación | Puede recibir |
|---|---|
| Ya tiene ese puesto | Siempre. Entregarlo también |
| Su turno, y el puesto está vacío | Desde 2 horas antes |
| Su turno, y está quien termina | Desde 30 minutos antes |
| Su turno, y está quien vino a cubrir y no firmó el acta, o alguien que no tiene horario en ese rato | Desde los mismos 30 minutos antes. Quien estaba queda libre |
| Su turno, y está alguien a quien todavía le toca | No. Lee hasta cuándo |
| Lo mandaron a cubrir | Desde que lo mandaron hasta la hora que le dieron, esté encendido o no el inicio estricto |
| Le dijeron "Ya no vaya" | Solo si sigue vacío, y hasta la hora que tenía. Si ya hay alguien, no |
| Tiene turno en otro puesto | No. Lee cuál es el suyo |
| Su turno terminó, o no tiene | No. Lee que llame a su supervisor |

El GPS y el QR se siguen comprobando donde hoy. Esto no los toca.

**Entregar** lo puede quien lo tuvo: lo recibió, o llegó a cubrirlo. También si ya otro lo recibió, o si su acta entra tarde. Lo contesta `private.can_deliver`. Hoy lo puede cualquier guarda asignado al sitio, aunque nunca haya estado en ese puesto.

**A quién releva** ya no se escoge ni se adivina: la puerta solo deja pasar cuando quien está debe salir. `private.handover_displace` pierde el "cupo" de varios guardas y se queda con cerrar a quien estaba.

**Lo que entra tarde, sin señal, se juzga con su hora** (reglas base 27 y 33, P7):
- **con el turno que la persona tenía a esa hora.** Si después se lo cambiaron, se lo cancelaron o lo movieron de puesto, lo que hizo mientras era suyo vale, y lo de después no. Para eso `private.shift_was` guarda cómo era un turno antes de cada cambio;
- **con quien tenía el puesto a esa hora.** `private.post_held_at` lee la estancia, que ya guarda la hora del toque, y le pregunta a `private.post_people` si quien está ahora todavía cuenta;
- **si dos recibieron el mismo puesto,** se queda el que recibió primero, y al otro se le avisa. La excepción es el relevo que ya recibió en su propio turno: una recepción vieja no lo saca. Eso corrige lo que "la estancia guarda la hora del toque" dejó dicho como pendiente: ahí todavía vale el último, porque no sabe a quién le tocaba. Lo decide `private.handover_displace` una sola vez, y queda escrito quién sacó a quién; `private.post_taken_after` lee eso y no cuenta la recepción que perdió.

**Si la hora no se pudo comprobar** (el teléfono se reinició o tiene la fecha mala), la puerta juzga con la que dijo el teléfono. Así un día entero sin sistema no se pierde. La regla base 27 lo dice: "el cambio vale y queda marcado para revisar". Pero esa hora no sirve para nada más:
- su llegada se anota con la hora de entrada y queda "Hora por revisar", como hoy. Atrasar el reloj no sirve para llegar a tiempo;
- **nunca saca a quien ya está en el puesto,** si ese recibió después de la hora dicha. El acta queda guardada y cerrada en el mismo momento;
- **nunca es anterior a lo último suyo que sí se comprobó.** Las actas salen en fila del mismo teléfono: quien entregó a las 2:00 no pudo recibir después a la 1:00;
- **queda a la vista de quien manda:** el turno sale "Hora por revisar" en la lista de turnos del supervisor del sitio y de la administración, aunque ese día ya tuviera otra llegada buena. Y la bitácora del sitio dice qué hora marcaba el teléfono y a qué hora entró;
- vale hasta 48 horas, el margen de la regla base 33, que ya aplica `private.note_hour`. `private.note_judged` se la pregunta a ella con la constancia que quedó guardada: no la vuelve a calcular.

**Si el puesto está vacío, un reloj atrasado sí puede hacerlo entrar.** El turno de Leo fue de 12:00 a 2:00, el puesto quedó solo y su alerta está sonando. A las 5:00 PM Leo recibe, y su teléfono marca la 1:00 PM sin que se pueda comprobar. Entra, sale "Leo tiene Garita desde las 5:00 PM", la alerta del puesto se cierra porque hay alguien ahí, y su turno queda "Hora por revisar". No se rechaza porque un guarda honrado, que recibió a la 1:00 y a quien se le reinició el teléfono, manda lo mismo, y dejar su puesto en "sin guarda" sería falso. Solo lo puede hacer quien tuvo turno en ese puesto en las últimas 48 horas, y sale en cuanto llega el dueño del turno.

**Lo que se rechaza no se borra.** Queda en "registros que no entraron", como hoy, con su motivo. La lista completa y el botón "Aplicar" de la regla base 33 siguen sin construir y no van aquí.

**Cada recepción y cada inicio guardan de qué turno son,** el que dio la puerta. Ya no se adivina después.

**Lo que se recibió sin decir de qué turno era** cuenta para un turno solo si el guarda tuvo **ese puesto** en horas de **ese turno**. Lo contesta `private.shift_unnamed`, que lee la estancia: quien entregó antes de que empezara no llegó a ese turno, y quien tuvo Portón no llegó a Garita. A quien ya tiene el puesto y después le cargan su turno sí le cuenta, como hoy, y también a quien trabajó y le cargan el turno cuando ya terminó. Desde cuándo vale una llegada lo sigue diciendo `private.arrival_from`. El historial no se toca: cambia cómo se lee.

**Un turno viejo sin puesto** se lee como hoy: vale cualquier puesto de su sitio que haya tenido en esas horas. Ya no se pueden crear, y los que hay están cancelados. Uno que solo tenía "Iniciar turno", sin acta de recepción, deja de mostrar esa llegada en la lista de turnos y en el reporte; el hecho sigue guardado. Y si su estancia no la cerró su entrega sino el relevo, deja de mostrar la entrega: en la base real son 2 turnos, los dos cancelados, y ninguno pierde su llegada. El código lo cuenta con la copia de datos reales de staging, antes y después.

Parte de lo que el guarda anotó en las horas del turno, no de toda su historia, y busca cada acta por su índice.

**Un turno en un sitio que no es de los suyos** le da la entrada mientras dure, igual que un envío a cubrir. La abre y la cierra el mismo reloj de cada minuto, `private.temp_assign_tick`. Sin esto el turno se podría cargar pero la app del guarda no mostraría el sitio.

## Quien llega y no puede recibir

El teléfono le dice por qué, qué hacer, y le da el botón para llamar a su supervisor; si no hay o no contesta, a monitoreo o a administración. El aviso que le llega solo al supervisor es el diseño siguiente.

## Qué se borra

- En `private.submit_handover_do`: exigir la asignación al sitio, la revisión de "turno inválido" y la rama de varios guardas por puesto
- En `private.register_verification_do`: exigir la asignación al sitio
- En `private.handover_displace`: el cupo
- En `private.cover_temp_assign`: su copia de cómo dar la entrada, depender del inicio estricto, y callar el error
- En `private.shift_events_from_handover` y `private.shift_events_from_verification`: adivinar el turno más cercano (paso 5 de la tabla de arriba). La función que lo adivina sigue: la usan otras siete, que preguntan otra cosa
- `private.post_hours_now`: quedó sin nadie que la use desde el paso anterior
- En `private.handover_displace`: su copia del texto "Abra la app para recibir otro puesto"
- En `public.shift_clock_review`: volver a buscar cuál es la llegada que se revisa
- En `private.shift_facts`: emparejar por guarda, sitio y hora la llegada y la entrega que no dicen de qué turno son
- En `lib/screens/guard/guard_ui.dart`: el texto de "Ya no tiene el puesto" escrito en la app, y `canTakeAnother`, que ofrecía "Recibir otro puesto"
- En `lib/screens/guard/guard_home.dart`: `_choosePost` completo, con "Recibirlo igual"

## Qué más cambia

- `private.post_taken_after`: no cuenta la recepción que perdió ante una anterior. Deja de leer el cupo, que se borra aquí
- `private.post_stay_over`: lo de quien perdió dura cero, no hasta que se supo. Así en lo escrito nunca hay dos a la vez en el puesto. Los puntos de ronda que tocó le siguen contando, como a cualquiera que relevaron
- Disparador `b_handover_displace`: pasa a llamarse `a_handover_displace`, para que corra antes de `a_post_stay`. Primero se decide quién se queda y después se escribe la estancia. Al revés, el que recibió primero sale fuera del puesto. La vigilancia del orden cambia con él
- Índice `post_stays_delivered`, para llegar de una entrega a su estancia sin recorrerlas todas
- `private.shift_unnamed`: nueva. Quien lee la lista de turnos necesita permiso para llamarla, igual que `private.shift_parts`
- `private.entry_gate`: nueva, la puerta que usan recibir e iniciar turno
- `private.when_text`: nueva, escribe "las 6:00 AM de mañana"
- `public.guard_duty_ended`: manda el texto de `private.post_lost_text`
- `private.shift_facts`: la hora por revisar puede ser de cualquier llegada de ese turno, no solo de la primera
- `public.record_handover`: una recepción con la hora sin comprobar deja su renglón en la bitácora
- Tabla `private.shift_was`, disparador `trg_shift_was` y función `private.shift_was_write`
- Tablas `public.post_handovers`, `public.post_stays` y `public.shifts`: no cambia ninguna columna. Al final de la migración se toman unos segundos para cambiar los disparadores `a_handover_displace` y `trg_shift_was` y poner el índice `post_stays_delivered`. Solo se espera la primera, sin tener ninguna en la mano; si alguna está ocupada, se sueltan y se vuelve a intentar
- Columna `public.shift_verifications.shift_id`
- `private.temp_assign_tick`: también abre la entrada
- `public.guard_context`: manda lo que contesta `private.post_entry` en cada sitio
- `lib/screens/guard/guard_session.dart` y `lib/screens/guard/guard_store.dart`: lo guardan para usarlo sin señal
- `supabase/tests/una_regla_un_dueno.sql`: nadie más decide quién entra, ni da la entrada a un sitio, ni saca a alguien de un puesto al recibir; cada una con su función plantada
- `supabase/tests/dos_conexiones/comun/candados_lista.txt`: los caminos nuevos
- `ci/recorridos.txt`: `puesto-de-dos-relevo-y-recepcion-tardia` se rehace con un guarda por puesto, y `mandar-a-cubrir-a-quien-acaba-de-salir` deja de ser falla conocida y pasa a correr en cada PR

## En el teléfono del guarda

- **Ya no escoge puesto.** Ve el suyo: "Recibir Garita".
- **Antes de su hora:** "Su próximo turno es mañana a las 6:00 AM, en Garita. Puede recibir desde las 4:00 AM." El botón se enciende solo a esa hora.
- **Sin señal:** compara la hora con lo último que le mandó el sistema. Si después resulta que no podía, el cambio no entra y la app se lo dice, como hoy.
- **Botón de llamar:** a su supervisor, y si no hay o no contesta, a monitoreo o a administración (regla base 4).

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Guarda | Sin turno | "No tiene turnos asignados en Casa. Por favor llame a su supervisor." |
| Guarda | Su turno terminó | "Su turno en Garita terminó a las 9:00 AM. Por favor llame a su supervisor." |
| Guarda | Muy temprano, vacío | "Su turno en Garita empieza a las 6:00 AM de mañana. Puede recibir desde las 4:00 AM de mañana. Si lo necesitan antes, llame a su supervisor." |
| Guarda | Relevo que llega temprano | "Leo tiene Garita. Usted puede recibir desde la 1:30 PM." |
| Guarda | A quien está le toca hasta después | "Eva tiene Garita hasta las 2:00 PM. Por favor llame a su supervisor." |
| Guarda | Entrega lo que no recibió | "Usted no ha recibido Garita, así que no puede entregarlo. Por favor llame a su supervisor." |
| Guarda | Ya no vaya, ocupado | "Ya no vaya: Juan ya tiene Garita. Llame a su supervisor para nuevas instrucciones." |
| Guarda | Pierde el puesto porque otro lo había recibido antes que él. Le llega un aviso y queda en la app | "Ya no tiene el puesto. Leo recibió Garita a las 12:10 PM, antes que usted. Lo que usted registró quedó guardado. Si su turno no ha terminado, llame a su supervisor para que le diga a qué puesto ir." |
| Guarda | Lo relevan, o entra tarde su recepción y otro ya lo había recibido después. En lo que entra tarde sale en la app, sin aviso: es su propio teléfono el que acaba de volver | "Ya no tiene el puesto. Juan recibió Garita a las 2:00 PM. Lo que usted registró quedó guardado. Si su turno no ha terminado, llame a su supervisor para que le diga a qué puesto ir." Si detrás entra su entrega, se quita solo |
| Supervisor y administración | Recepción con la hora sin comprobar | En la lista de turnos, "Hora por revisar". En la bitácora: "Leo recibió Garita con una hora por revisar: su teléfono marcaba la 1:00 PM y no se puede comprobar. El registro entró a las 5:00 PM." |
| Guarda | Otro puesto | "Su turno es en Garita, no en Portón. Si debe estar aquí, llame a su supervisor." |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Sin turno: no recibe ni inicia. Con turno y vacío: sí. Otro puesto: no, y lee el suyo | `supabase/tests/entra_quien_tiene_turno.sql` |
| C2 | Entregar siempre se puede, aunque ya no tenga turno | `supabase/tests/entra_quien_tiene_turno.sql` |
| C3 | Falla 85: turno de 7 a 9 y recibe a las 10:21: no | `supabase/tests/entra_quien_tiene_turno.sql` |
| C4 | Turno de mañana, hoy: no, y lee desde cuándo | `supabase/tests/entra_quien_tiene_turno.sql` |
| C5 | Vacío, 3 horas antes: no. 2 horas antes, sí | `supabase/tests/entra_quien_tiene_turno.sql` |
| C6 | Relevo 50 minutos antes: no. 25 antes: sí, y quien estaba sale | `supabase/tests/entra_quien_tiene_turno.sql` |
| C7 | El dueño llega tarde y Eva, enviada, ya firmó: no la saca. Si quien cubre es Sahir, sin acta: recibe y Sahir queda libre | `supabase/tests/entra_quien_tiene_turno.sql` |
| C8 | "Ya no vaya" y vacío: recibe hasta su hora. Ocupado: no | `supabase/tests/entra_quien_tiene_turno.sql` |
| C9 | Tocó "No puedo llegar", llega, y sigue vacío: recibe | `supabase/tests/entra_quien_tiene_turno.sql` |
| C10 | Le dan su turno a otro mientras está sin señal. Lo que recibió antes del cambio vale. Lo que recibió después, corrido solo, no | `supabase/tests/entra_quien_tiene_turno.sql` |
| C11 | Lo mismo si se lo cancelan, y si lo mueven de puesto: en el nuevo sí puede, en el viejo no | `supabase/tests/entra_quien_tiene_turno.sql` |
| C12 | Dos reciben sin señal y entra primero el de más tarde: queda el que recibió primero, en los dos órdenes | `supabase/tests/entra_quien_tiene_turno.sql` |
| C13 | Una recepción vieja no saca al relevo que ya entró en su turno | `supabase/tests/entra_quien_tiene_turno.sql` |
| C14 | Un día sin sistema: Leo de 12:00 a 2:00 y Juan de 2:00 a 6:00, y las cuatro actas entran 30 horas después, con la hora comprobada: entran las cuatro, con sus horas | `supabase/tests/entra_quien_tiene_turno.sql` |
| C15 | Lo mismo con los teléfonos reiniciados: entran las cuatro, quedan por revisar, y Eva, que tiene el puesto ahora, no se mueve | `supabase/tests/entra_quien_tiene_turno.sql` |
| C16 | Sin comprobar y de hace 50 horas: no entra, y queda en los registros que no entraron con su motivo | `supabase/tests/entra_quien_tiene_turno.sql` |
| C17 | Leo, con su turno terminado, atrasa el reloj para recibir sobre Juan: Juan sigue, y lo de Leo queda por revisar | `supabase/tests/entra_quien_tiene_turno.sql` |
| C18 | 7 por 7: Beto recibe el día 1; Juan, el día 3, no; Juan, el día 8 a las 11:35 AM, sí, y Beto sale; Beto, en sus días libres, no, y no suena nada por él | `supabase/tests/entra_quien_tiene_turno.sql` |
| C19 | Enviado a cubrir, con el inicio estricto apagado y en un sitio que no es suyo: entra | `supabase/tests/entra_quien_tiene_turno.sql` |
| C20 | Turno cargado en un sitio que no es suyo: en menos de un minuto tiene la entrada, y se le quita 2 horas después de terminar, nunca con el puesto en la mano | `supabase/tests/entra_quien_tiene_turno.sql` |
| C21 | Cambiarse de puesto por su cuenta, también con un APK viejo: se rechaza y sigue en el suyo. Si el supervisor lo cambió: entra al nuevo y no puede volver | `supabase/tests/entra_quien_tiene_turno.sql` |
| C22 | El que ya tiene un puesto sin turno al publicar: no se le quita, y puede entregar | `supabase/tests/entra_quien_tiene_turno.sql` |
| C23 | Entregar un puesto que nunca tuvo, del mismo sitio o de otra empresa: se rechaza y quien lo tiene sigue ahí. Quien cubrió sin firmar, y quien ya fue relevado: sí pueden | `supabase/tests/entra_quien_tiene_turno.sql` |
| C24 | Sitio con QR en vez de GPS: igual | `supabase/tests/llegada_con_qr.sql` |
| C25 | Pánico, entrar a la app y cerrar sesión no preguntan nada de esto | `supabase/tests/panico_carril_propio.sql` |
| C26 | Dos guardas reciben el mismo puesto en el mismo segundo: entra uno y nada se traba | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C27 | El teléfono enciende el botón a su hora, también sin señal, y a 360 píxeles se lee completo | `test/entra_quien_tiene_turno_test.dart` |
| C28 | Una función nueva que decida quién entra sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C29 | Entra tarde la recepción de Leo con la hora sin comprobar, y Eva o Juan tienen el puesto: no nace "Relevo sin entrega" contra ellos | `supabase/tests/entra_quien_tiene_turno.sql` |
| C30 | Leo se va antes de su hora y Beto, de Portón, quiere pasarse solo a Garita: no puede, y la alerta por Leo sigue su curso. Hoy entra y la cierra | `supabase/tests/entra_quien_tiene_turno.sql` |
| C31 | Eva y Leo reciben sin señal; gana Leo, que recibió primero. Lo escrito no tiene a dos a la vez, en ningún orden de entrada | `supabase/tests/estancias_en_cualquier_orden.sql` |
| C32 | Reloj atrasado con el puesto vacío: Leo, de 12:00 a 2:00, recibe a las 5:00 PM y su teléfono dice la 1:00 PM. Entra, la alerta del puesto se cierra, su turno queda "Hora por revisar" y la bitácora lo dice. Con la hora comprobada se rechaza. Sin turno en las últimas 48 horas, también | `supabase/tests/entra_quien_tiene_turno.sql` |
| C33 | Leo ya entregó a las 2:00 y a las 5:00 su teléfono dice la 1:00 PM: no entra, y la roja sigue. Si entregó a la 1:30 y dice la 1:40, entra y queda "Hora por revisar" aunque su primera llegada fuera buena. Al revisarla se quita y su llegada sigue siendo la primera | `supabase/tests/entra_quien_tiene_turno.sql` |
| C34 | Quien pierde el puesto lee quién lo recibió, a qué hora y qué hacer, igual en el aviso y en la app. Nadie lee "recibir otro puesto" | `supabase/tests/entra_quien_tiene_turno.sql` y `test/entra_quien_tiene_turno_test.dart` |
| C35 | Leo recibió Garita sin turno, la entregó, y después le cargan un turno ahí: ese turno lo espera. Si no llega, suena como con cualquiera. Hoy nace terminado | `supabase/tests/entra_quien_tiene_turno.sql` |
| C36 | Leo recibió Portón sin turno, lo entregó, y Sahir lo manda a cubrir Garita: se acepta. Hoy se rechaza | `supabase/tests/entra_quien_tiene_turno.sql` y `auditoria/locales/mandar-a-cubrir-a-quien-acaba-de-salir.js` |
| C37 | Leo tiene Portón sin turno y le cargan un turno de Garita: ese turno lo espera. Hoy sale "en puesto" | `supabase/tests/entra_quien_tiene_turno.sql` |
| C38 | Leo tiene Garita sin turno y le cargan su turno ahí: cuenta desde que recibió, y al entregar termina. Trabajó y le cargan el turno cuando ya terminó: también. Igual que hoy | `supabase/tests/entra_quien_tiene_turno.sql` |
| C39 | Eva cubrió Garita, entregó, y después le cargan un turno propio ahí: ese turno la espera | `supabase/tests/entra_quien_tiene_turno.sql` |
| C40 | Turno viejo sin puesto, ya cancelado, de quien recibió y entregó: muestra su llegada y su entrega, igual que hoy | `supabase/tests/entra_quien_tiene_turno.sql` |

Los casos C1 a C23, C29, C30, C32 a C40 corrieron en el prototipo, encima de los tres diseños anteriores, y dan esto.

## Pruebas que cambian

Se corrieron 158 pruebas de la base con el prototipo, dos veces: con la puerta puesta, y con la puerta sin rechazar. La segunda separa lo que cambia por el dato de lo que cambia por el código. Cambian 48, por estas causas:

| Causa | Cuántas | Qué se hace |
|---|---|---|
| Reciben o inician sin turno cargado. Con la puerta sin rechazar dan lo mismo que hoy | 28 | Se les carga el turno. Ninguna deja de comprobar lo suyo |
| Ponen dos guardas a la vez en un puesto, que la base ya no deja crear | 13 | Se rehacen con un guarda por puesto, y `supabase/tests/dos_conexiones/comun/cupo_de_dos.sql` se borra cuando ninguna lo use |
| Comprueban lo que esta regla cambia: el texto del rechazo, el guarda sin asignar al sitio, y que el enviado entra con el inicio estricto apagado | 4 | Cambia lo que esperan, cada una con su caso de arriba: `mensajes_de_rechazo`, `turnos_inicio_estricto`, `sin_sitio_no_hay_cobertura`, `quien_va_en_camino` |
| La bitácora decía "(puesto lleno)" | 1 | Cambia el texto: `ajustes_del_inicio_de_turno` |
| Anota una llegada sin acta, que ya no se le cuenta a ningún turno. Con su acta da lo mismo que hoy, los 22 renglones | 1 | `ventana_de_llegada_una_regla`: dos de sus guardas pasan a recibir de verdad |
| Pide declarar las funciones nuevas | 1 | Entran a las listas de `una_regla_un_dueno` con su función plantada, y salen de la del cupo las tres que ya no lo leen |

En la primera fila está `turno_doble_y_supervisor_cubre`, que además escribe la recepción a mano y tiene que decir de qué turno es. Las 13 de la segunda: `cerrar_turno_caso_ya_abierto`, `cerrar_turno_desde_la_web`, `cerrar_turno_por_puesto`, `coherencia_roles`, `cuenta_desactivada`, `hecho_antes_y_despues`, `justificaciones_vencen`, `la_causa_termino`, `presencia_gps_y_panico_cerrado`, `puesto_vacio_siempre_tiene_alerta`, `quien_decide_la_falta`, `una_regla_quien_tiene_el_puesto` y `varios_guardas_por_puesto`.

La cuenta por prueba va en la descripción del PR del código. Una prueba que cambie y no esté en una de estas causas lo detiene.

Las 28 de la primera fila se detienen al primer rechazo: hasta que se les cargue el turno no prueban nada. El PR del código las muestra corriendo completas, hoy y con esto.

La medida encontró una falla del prototipo, ya corregida: al quitar la asignación al sitio, un guarda ajeno podía entregar el puesto de otro. De ahí sale `private.can_deliver` y el caso C23.

## Publicar, y volver atrás

- **Antes:** cargar los turnos de quienes trabajan. El tablero lo pide en "Solo tú puedes".
- **Orden:** una migración, la web y el APK.
- **APK viejo:** todavía deja escoger puesto; si no es el suyo, sale el mensaje de la base. El supervisor lo ve como registro que no entró, igual que hoy.
- **El mismo APK viejo** dice "Reciba otro puesto o llame a su supervisor" a quien lo perdió. Si lo intenta, la base le dice lo que corresponde.
- **Volver atrás:** otra migración con las funciones de antes. Las tablas nuevas se quedan.
- **Costo:** `private.post_entry` tarda 6 ms con 60 turnos cargados. Corre al recibir, al iniciar y en cada `public.guard_context`. En el código se mide completa contra hoy.
- **Costo de `private.shift_facts`:** con dos guardas de 3.000 días de historia cada uno, 1,35 ms por turno; hoy, 1,0. No crece con la historia.

## Regla por regla

Se leyeron las reglas base 1 a 41 y el contrato de turnos completo.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 1 | Un puesto, un guarda: nadie entra sobre alguien a quien le toca | C6, C7 |
| Base 3 | La cumple, salvo la rotación por hora o al azar | C1, C21 |
| Base 4 | No entra por su cuenta, lee que llame y tiene el botón. El aviso al supervisor, en el diseño siguiente | C1 |
| Base 5 y P3 | La cumple en turno, puesto y hora; llegar es llegar a ese turno y a ese puesto. El GPS queda como hoy. "Más de 2 horas con el sí del supervisor", en el diseño siguiente | C1 a C9, C35 a C40 |
| Base 16 y 17 | Igual que hoy | C18 |
| Base 27 y R6 | Entra el relevo con 30 minutos. Quien está sin horario sale cuando llega el dueño. Sin señal el cambio vale; con hora dudosa, vale y queda por revisar | C6, C7, C14, C15 |
| Base 28 | Quien cubre queda libre cuando llega el relevo | C7 |
| Base 33 y P7 | Un día sin sistema entra completo y con su hora; vale quien recibió primero. "Aplicar" sigue sin construir | C10 a C17, C32 y C33 |
| R12 | El enviado entra siempre | C19 |

**Decidido por Claude:**
- quien está en un puesto sin horario sale cuando llega el dueño del turno. Las reglas 27 y P3 lo dicen, pero el contrato lo tenía como propuesta sin respuesta;
- si la persona enviada a cubrir ya firmó el acta, el dueño que llega tarde no la saca solo: lo decide el supervisor;
- un turno en un sitio que no es de los suyos le abre ese sitio mientras dure;
- solo entrega un puesto quien lo tuvo;
- lo que un guarda hizo sin turno cuenta para un turno cargado después solo si fue en ese puesto y en esas horas. En turnos cargados después, la llegada es la del acta y no la de "Iniciar turno";
- una hora que no se pudo comprobar sirve para entrar, pero nunca para sacar a quien ya está. Con el puesto vacío, quien atrasa el reloj entra y calla la alerta; queda "Hora por revisar" para el supervisor y la administración.

**Fuera de aquí:** los 30 minutos callados de "Sin guarda, por asignar" (regla 22), "solo esta vez o de aquí en adelante" (regla 26), la rotación por hora o al azar (regla 3) y el botón "Aplicar" (regla 33).
