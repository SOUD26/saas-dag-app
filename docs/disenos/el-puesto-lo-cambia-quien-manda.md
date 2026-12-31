# Diseño: el puesto lo cambia quien manda

Primer paso de la tercera parte de "El turno es del puesto". Va después de "el turno dice su puesto" (`docs/disenos/el-turno-dice-su-puesto.md`). Se publica el mismo día que "entra quien tiene turno", y antes: si primero se cerrara la puerta, el guarda ya no podría cambiarse y nadie podría cambiarlo.

**Cambia quién puede hacer algo, así que Isaac da su sí antes de fusionar.** El guarda deja de escoger puesto. Lo cambian el supervisor del sitio, la administración, y monitoreo si el administrador le da el permiso (regla base 3).

## Causa raíz

**Lo que pasa.** El guarda tiene un botón "Cambiar de puesto" y escoge el que quiera. El supervisor no tiene ninguno: para pasar a Leo de Garita a Portón tiene que llamarlo y pedirle que lo toque él. Si intenta mandarlo a cubrir Portón, la app contesta "Esa persona ya tiene un turno a esa hora".

**Por qué.** El turno no decía de qué puesto era, así que cambiar de puesto era solo un acta que firmaba el guarda. Nadie decidía a dónde iba. Nace en la base. Salen de ahí la falla de Sahir y Josselyn (cada uno veía un puesto distinto para el mismo guarda), que un guarda pueda dejar solo su puesto sin que nadie lo haya mandado, y la naranja falsa "Relevo sin entrega" cada vez que dos guardas se cruzan.

| Pregunta | Antes | Ahora |
|---|---|---|
| ¿Quién cambia a un guarda de puesto? | 1, y es el propio guarda: `lib/screens/guard/guard_home.dart` | 1: `public.post_move` |
| ¿Quién tiene permiso para hacerlo? | Nadie lo decidía | 1: `private.can_assign_post` |
| ¿Hasta cuándo le toca a quien tiene el puesto? | 2: `private.post_people` y otra cuenta en `private.relief_check` | 1: `private.post_people` |

## Función dueña de la regla

- Cambiar a un guarda de puesto, o intercambiar a dos: `public.post_move`
- Quién puede hacerlo: `private.can_assign_post`
- Si a ese guarda se le puede cambiar el puesto ahora: `private.shift_move_block`
- Desde cuándo vale el puesto nuevo, y qué queda del viejo: `private.shifts_to_post`

## Cómo decide

`private.can_manage_shifts` se queda: contesta quién carga turnos en el calendario, que es otra pregunta. Un supervisor sin ese permiso sí puede cambiar de puesto a un guarda de su sitio.

`public.post_move` recibe el turno y el puesto nuevo, y mira de quién es ese puesto **en el momento en que empieza el cambio**:

| El puesto nuevo | Qué hace |
|---|---|
| No es de nadie en ese momento, aunque antes haya sido de otro | El guarda pasa a ese puesto hasta que termine su turno |
| Es de otro guarda, que está ahí | Pregunta si los intercambia. Con el sí, cambian los dos en la misma orden: o los dos, o ninguno |
| Es de otro guarda, que ya entregó y salió, o su falta ya se decidió | No se puede. Ese puesto se cubre como hoy: se manda a otro guarda a cubrirlo, y la alerta y la falta siguen su camino |
| Es de otro guarda, que no ha llegado | La misma pregunta, y dice que el puesto que deja queda sin guarda hasta que el otro llegue |
| Más adelante choca con otro turno ya cargado | No cambia nada y dice qué turnos revisar |

Vale igual para un turno que todavía no empieza y para quien vino a cubrir y ya llegó. En ningún caso alguien que está trabajando se queda sin puesto.

**A quién se le puede cambiar.** Un cambio mueve a una persona, no un papel. Antes de tocar nada, `private.shift_move_block` contesta por qué no se puede, igual para los dos guardas del cambio, el que se mueve y aquel con quien se intercambia:

| Cómo está | ¿Se puede? |
|---|---|
| En su puesto, llegó tarde, no ha llegado o su turno no empieza | Sí |
| Otra persona lo está cubriendo, o va en camino a cubrirlo | No, hasta que él reciba el puesto. Quien cubre tiene ese puesto por él, y al moverlo se quedaría en un puesto sin turno |
| Vino a cubrir y ya llegó | Sí |
| Viene a cubrir y no ha llegado | No, hasta que llegue. Si ya no se necesita ahí, está "Cambiar a quien va" |
| Con turno propio, está cubriendo otro puesto o va en camino | No, hasta que quede libre |
| Ya entregó y salió, o se anotó que no vino | No. Lo que falta de su turno se cubre como hoy |
| Salió del sitio sin entregar | No, hasta que vuelva. Su puesto se cubre como hoy |
| Lleva pocos minutos fuera, y todavía no se da por ido | Sí |
| Su teléfono dejó de reportar | Sí: no se sabe si se fue |
| Quien lo cubría ya entregó y se fue | Sí: ya no lo cubre nadie |

Si alguien cubre todavía, no lo decide mirando el turno: lo dicen las dueñas de "quién está" y "quién va en camino", `private.post_people` y `private.post_on_way`. Por eso, cuando el dueño llega y recibe, se puede cambiar en ese mismo momento.

Si alguien se fue sin entregar tampoco lo decide aquí: lo dice `private.post_people`, con el mismo tiempo que ya hace sonar "Puesto sin guarda", y solo si su teléfono lo vio fuera del sitio. Un teléfono callado no dice que se fue, tenga el guarda un turno o dos seguidos. Se mira el puesto que todavía tiene a su nombre, que puede no ser el de su turno: quizá ya se lo cambiaron y no alcanzó a pasarse.

**Dos personas a la vez.** Los cambios de un sitio van de uno en uno: `public.post_move` pide primero el sitio con sus puestos y después los turnos de la empresa, el mismo orden de cubrir, y solo entonces lee de quién es cada puesto. El segundo encuentra el turno como lo dejó el primero: mueve su última parte, no la que mostraba su pantalla, y empieza donde quedó ese cambio, no antes. Queda el último, los dos en la bitácora, y ningún pedazo de turno encimado ni de unos segundos entre medio.

**De ahora en adelante.** Lo que ya pasó no se toca. Leo tiene Garita de 12:00 a 10:00 PM y a las 3:20 lo pasan a Portón: su turno queda en dos partes, Garita de 12:00 a 3:20 y Portón de 3:20 a 10:00. En un turno de 7 días es igual: los días que ya trabajó siguen diciendo Garita. La columna nueva `part_of` de `public.shifts` dice cuál es la primera parte. Un turno que no ha empezado no se parte, solo cambia de puesto.

**El turno sigue siendo uno.** Llegar, llegar tarde, entregar o faltar es de la persona y de su turno entero, no de cada parte: lo contesta `private.shift_facts`, que ya era la única que lo contestaba. Quien llegó a las 12:00 no sale "sin iniciar turno" a las 3:20. Quien no ha llegado sigue tarde desde su hora de entrada, con una sola alerta aunque lo cambien. En la lista de turnos y en el reporte sale un renglón, no dos. Si después se cancela lo que faltaba, el renglón termina a esa hora. Si el guarda nunca llegó, el turno entero sale cancelado: no se le anota una falta de unos minutos.

**Lo ya trabajado no se toca.** Una parte que terminó no se cancela, no se alarga ni se cambia de guarda: lo impide la base, no solo la pantalla.

**El puesto nuevo suena si el guarda no se pasa.** Es la roja de la regla base 17, a los 5 minutos de la orden, a quienes dice la regla base 11. Nunca antes de la orden, aunque el puesto llevara horas sin turno. Sale a nombre del guarda que tiene que pasarse y dice eso, no que faltó. No es la regla base 16: esa es de quien viene de fuera con una hora prometida. Aquí ya está en el sitio y los 5 minutos son su plazo. Tampoco es la regla base 21: nadie cubre un turno ajeno, cambia el suyo. Quien lo cambia lo lee antes de confirmar.

**El puesto que deja** es suyo hasta que recibe el otro, así que no suena "No entregó el puesto" ni "El relevo no llegó" por un guarda al que le cambiaron el puesto. Al soltarlo, suena igual que hoy (regla base 17), y la alerta dice que salió porque lo cambiaron de puesto, para que nadie se lo cuente como falta. Los 30 minutos de "Sin guarda, por asignar" son otro cambio y no van aquí.

**Relevo sin entrega.** Al cruzarse dos guardas, el primero recibe un puesto que el otro todavía tiene. Hoy eso abre una naranja contra el otro. Ya no, si al otro le cambiaron ese puesto: lo decide `private.moved_from_post`. Si nadie se lo cambió, suena como hoy. Y si se lo cambiaron pero él se fue del sitio sin pasarse, también: la orden no le quita la entrega que debe. Que se fue lo dice `private.post_people`.

**Las rondas** siguen a quien recibe, igual que hoy: la orden sola no las mueve. Una ronda a medias se queda en su puesto, la sigue quien lo recibe desde el punto donde quedó, y si se vence dice qué hizo cada uno (reglas base 7 y 9). Medido con un intercambio en medio de dos rondas.

**El acta** la sigue haciendo `public.rotate_post`: entrega uno y recibe el otro, también sin señal.

## Qué se borra

- El botón "Cambiar de puesto" del guarda, en `lib/screens/guard/guard_home.dart`, y la parte de `_choosePost` que servía para escoger a cuál
- La cuenta de hasta cuándo le toca, repetida en `private.relief_check`
- Restricción `shifts_post_no_overlap`: se vuelve a crear igual, pero revisada al final de cada orden y no fila por fila, para poder intercambiar a dos. Dos turnos encimados siguen sin entrar

## Qué más cambia

En la base:

- `public.shifts`: columna `part_of`. La llena solo `private.shifts_to_post`
- `private.shift_fits`: un turno partido ya se midió entero cuando se cargó, así que una parte puede durar menos de una hora. De una parte solo se cambia la hora de salida, y de la que ya terminó, nada
- `private.shift_parts`: las partes de un turno. Quien lee la lista de turnos necesita permiso para llamarla, porque `public.shift_log` corre con los permisos de quien mira; solo devuelve turnos que esa persona ya puede ver. La leen `private.shift_facts` y `private.shift_state_name` (hechos y estado del turno entero), `private.shift_double` (turno doble), `public.shift_clock_review` (hora dudosa) y `private.cover_relieved_by` (quién relevó al que cubría)
- `private.cover_now`: nueva, ¿quien cubre este turno ya está, viene o ya no?
- `private.shift_facts` y `private.shift_state_name`: si se canceló lo que faltaba y nunca llegó, es un turno cancelado y no una falta
- `private.shift_event_snapshot` y `private.shift_row_snapshot`: llegar, entregar, faltar o cancelar refresca todas las partes. Disparador `trg_shift_row_snapshot_upd`: ahora también al cancelar
- `private.late_key`, `private.start_tick`, `public.close_shift_absence`, `private.site_punctuality`: la alerta de "no ha iniciado" es una por turno y dice la hora en que empezó el turno entero
- `public.shift_log`: un renglón por turno, y dice si hubo cambio de puesto
- `private.shift_moved` y `private.moved_from_post`: ¿este turno viene de otro puesto?, ¿a este guarda le cambiaron este puesto?
- `private.guard_duty`, `public.alert_contacts` y `private.post_guard_back`: la hora de entrada que dicen es la del turno entero, no la del cambio. La primera dice además si quien mira puede cambiarlo, y así la pantalla no vuelve a decidirlo
- `private.post_people`: quien todavía no se pasa sigue en su turno. `private.post_need`: el texto de la roja. `private.submit_handover_do`: el relevo sin entrega
- Permiso nuevo `puestos.asignar` en `public.permissions`, solo para monitoreo. Lo hace cumplir `private.can_assign_post`
- `public.guard_context`: manda el puesto del turno y el de la cobertura, para que el teléfono sepa a dónde lo pasaron
- `public.post_move` contesta también a qué hora suena el puesto nuevo si no lo recibe. La saca de `private.post_empty`, la misma cuenta de la alerta

En la app:

- `lib/screens/sites/post_move.dart`: nuevo. Escoger el puesto, confirmar, intercambiar y decir qué pasó. Lo usan las dos pantallas que siguen
- `lib/screens/supervisor/site_board.dart` y `lib/screens/sites/site_detail.dart`: "Cambiar de puesto" en la fila del guarda, para quien tiene permiso
- `lib/screens/guard/guard_home.dart`, `lib/screens/guard/guard_ui.dart` y `lib/screens/guard/guard_session.dart`: cuando su puesto ya es otro, sale una tarjeta con el botón para cambiarse a ese y a ninguno más
- `lib/screens/admin/admin_shifts.dart`, `lib/screens/admin/shift_form.dart` y `lib/screens/admin/admin_data.dart`: en un turno que ya cambió de puesto solo se puede tocar la hora de salida, y dice por qué

En las pruebas:

- `supabase/tests/una_regla_un_dueno.sql`: ninguna otra función cambia el puesto de un turno en curso ni escribe `part_of`; ninguna decide si a un guarda se le puede cambiar el puesto; con sus funciones plantadas. `public.post_move`, `private.shift_move_block` y `private.cover_now` entran a la lista de C21, y la primera a la de C32
- `supabase/tests/dos_conexiones/comun/candados_lista.txt`: los dos caminos nuevos, `public.post_move` y `private.shifts_to_post`. Piden en el orden que ya usa cubrir: primero el sitio con sus puestos, después los turnos de la empresa, que es un solo candado aunque cambien dos guardas. `orden_de_candados_por_parejas.sh` suma la puerta y la cruza con las demás
- `supabase/staging/demo-viva.sql`, `supabase/tests/replica/demo-viva-2026-12-25.sql` y `supabase/tests/escalera_reabrir_tabla.sql`: una restricción que se revisa al final no deja escribir "si choca, no lo pongas". Ahora preguntan antes a `public.shift_clash`
- `auditoria/emulador/pr218-213-guarda-cambio-de-puesto.js`: el cambio lo ordena el administrador y el teléfono toca "Cambiar a Portón"

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Quien cambia | Antes de confirmar | "Leo pasa de Garita a Portón. Al cambiarlo verá hasta qué hora tiene para recibirlo: si no, Portón va a sonar. Garita queda sin guarda cuando salga y también suena si nadie lo recibe." |
| Quien cambia | Antes de confirmar, y el puesto lo tiene alguien | "Portón lo tiene Juan. Si es su turno, en el siguiente paso puede intercambiarlos. Si no, Leo pasa de Garita a Portón y lo releva cuando lo reciba." |
| Quien cambia | El puesto es de otro, que está ahí | "Portón es de Juan a esa hora. ¿Los intercambia?" Botones: "Intercambiar" y "Escoger otro" |
| Quien cambia | El puesto es de otro, que no ha llegado | "Portón es de Juan, que todavía no llega. ¿Los intercambia? A Juan le tocaría Garita, que queda sin guarda hasta que llegue." Los mismos botones |
| Quien cambia | A quien mueve lo están cubriendo | "A Leo lo está cubriendo Eva en Garita. Se puede cambiar cuando Leo reciba el puesto." |
| Quien cambia | Van en camino a cubrirlo | "Eva va en camino a cubrir a Leo en Garita. Se puede cambiar cuando Leo reciba el puesto." |
| Quien cambia | El puesto nuevo lo está cubriendo alguien | "Portón no se puede intercambiar ahora. A Juan lo está cubriendo Eva en Portón. Se puede cambiar cuando Juan reciba el puesto." |
| Quien cambia | Viene a cubrir y no ha llegado | "Eva todavía va en camino a Portón. Se puede cambiar cuando llegue." |
| Quien cambia | Está cubriendo otro puesto | "Leo está cubriendo Portón. Se puede cambiar cuando quede libre." |
| Quien cambia | Quiere mover a quien ya salió | "Juan ya entregó Portón y salió. Para lo que falta, mande a otro guarda a cubrirlo." |
| Quien cambia | El puesto nuevo es de quien ya salió | "Portón no se puede intercambiar ahora. Juan ya entregó Portón y salió. Para lo que falta, mande a otro guarda a cubrirlo." |
| Quien cambia | Quiere mover a quien se fue sin entregar | "Leo salió del sitio sin entregar Garita. Llámelo o mande a otro guarda a cubrirlo. Se puede cambiar cuando vuelva." |
| Quien cambia | El puesto nuevo es de quien se fue sin entregar | "Garita no se puede intercambiar ahora. Leo salió del sitio sin entregar Garita. Llámelo o mande a otro guarda a cubrirlo. Se puede cambiar cuando vuelva." |
| Quien cambia | Lo mismo, y ya se decidió su falta | "Portón no se puede intercambiar ahora. Ya se anotó que Juan no vino a este turno. Para lo que falta, mande a otro guarda a cubrir Portón." |
| Quien cambia | Hecho | "Listo. A Leo le llegó el aviso. Si a las 3:25 no ha recibido Portón, va a sonar." |
| Quien cambia | Hecho, intercambio | "Listo. A los dos les llegó el aviso." |
| Quien cambia | No se pudo guardar | "No se cambió. El sistema no lo pudo guardar. Vuelva a intentar." |
| Quien cambia | Se cortó la conexión a medio camino | "No se sabe si se cambió. Se cortó la conexión. Revise en qué puesto sale Leo antes de repetirlo." |
| Quien cambia | Choca con otro turno | "No se puede: en ese rato uno de los dos puestos ya tiene el turno de otro guarda. Revise los turnos de Garita y Portón." |
| Quien cambia | El turno ya terminó | "El turno de Leo ya terminó. Cárguele uno nuevo." |
| Quien cambia | Ya está ahí | "Leo ya está asignado a Portón." |
| Quien cambia | Puesto apagado o de otro sitio | "Ese puesto no es de este sitio o está apagado. Escoja uno de la lista." |
| Quien cambia | Sin permiso | "Usted no puede cambiar puestos en este sitio. Pídaselo al supervisor del sitio o a la administración." |
| Supervisor, monitoreo y administración (regla base 11) | A los 5 minutos, si no lo recibió | "Puesto sin guarda. Portón: Leo tiene que pasarse a este puesto desde las 3:20 PM y todavía no lo recibe." |
| Guarda | Aviso | "Su puesto ahora es Portón. Sahir lo pasó de Garita a Portón. Abra la app y toque «Cambiar a Portón»." |
| Guarda | En Inicio, hasta que se cambie | "Su puesto ahora es Portón. Entregue Garita y reciba Portón." Botón: "Cambiar a Portón" |
| Guarda | El cambio empieza más tarde | "Su puesto ahora es Portón. Sahir lo pasó de Garita a Portón desde las 3:20 PM." Si es otro día, dice la fecha |
| Guarda | Quiere cambiarse | No tiene botón. Queda "Llamar a mi supervisor", que ya existe |
| Supervisor, monitoreo y administración (regla base 11) | Suena el puesto que dejó por orden | "Puesto sin guarda. Garita: Leo salió porque lo cambiaron de puesto: se entregó a las 1:02 PM y nadie lo ha recibido." |
| Administración | Toca la parte que ya se trabajó | "Esa parte del turno ya se trabajó y no se cambia. Cambie o cancele lo que falta." |
| Administración | Edita un turno que ya cambió de puesto | "Este turno ya cambió de puesto a media jornada: aquí solo se cambia la hora de salida, o se cancela lo que falta." |

El cambio queda en la bitácora del sitio y en el historial: quién, a quién, de dónde, a dónde, a qué hora y por qué.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Portón vacío y sin turno: Sahir pasa a Leo. Leo sigue en Garita hasta que se cambia; después tiene Portón | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C2 | Leo no se pasa: Portón no suena por la orden al minuto 1 ni al 4, suena al 5, a nombre de Leo y con el texto de arriba. Al recibir, se cierra sola. En Garita no sale nada mientras él siga ahí | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C3 | Juan tuvo Portón de 12:00 a 2:00 y ya entregó. A las 3:20 pasan a Leo a Portón: entra. Lo de antes de las 3:20 sigue diciendo Garita | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C4 | Leo en Garita y Juan en Portón: sin decir que sí, no cambia nada y pregunta. Con el sí, cambian los dos y a los dos les llega el aviso. Se cruzan y no sale "Relevo sin entrega" ni "No ha iniciado su turno" | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C5 | Dos guardas se cruzan sin que nadie los haya cambiado: "Relevo sin entrega" sale como hoy | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C6 | Juan no ha llegado a Portón y los intercambian. Leo recibe Portón. Garita suena a los 5 minutos de que él sale. Juan llega 40 minutos tarde y recibe Garita: Leo sigue en Portón, los dos con puesto, y el atraso de Juan se cuenta una vez, desde su hora de entrada | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C7 | A Juan ya le había salido "No ha iniciado su turno" cuando lo intercambian: no nace otra. Llegar o decidir la falta cierra esa, con los mismos pasos que hoy: medido igual con cambio de puesto y sin él | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C8 | Turno de 7 días: al tercer día lo cambian, con turnos viejos de otros en Portón los días 1 y 2. Entra; los días 1 a 3 dicen Garita; nada suena ni sale tarde, y en la lista sigue siendo un turno de 7 días | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C9 | Lo cambian a los 20 minutos de empezar, y otra vez a los 10: entra, con tres partes y un solo turno | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C10 | Turno de mañana: cambia entero, sin partirse y sin que nadie haga nada hoy. Si choca con el de Beto, se rechaza y dice cuáles revisar. Un intercambio de mañana ya hecho no corre la hora de un cambio de hoy | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C11 | Intercambio con salidas distintas que choca con el turno siguiente: se rechaza y ninguno de los dos cambió | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C12 | Eva vino a cubrir Garita y la pasan a Portón: su cobertura termina ahí y Portón es suyo hasta la misma hora | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C13 | Ronda a medias en Garita (1 de 3) cuando los intercambian: con la sola orden, Leo la sigue viendo. Al recibir, Juan la ve con 1 de 3 y Leo ve la de Portón. Las dos se vencen y dicen qué hizo cada uno | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C14 | Turno doble y después cambio de puesto: el segundo turno sigue contando como doble y no como atraso | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C15 | El guarda, un supervisor de otro sitio, monitoreo sin permiso y otra empresa: no pueden. Monitoreo con permiso: sí | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C16 | Encimar dos turnos en el mismo puesto sigue sin entrar. Un turno nuevo de 20 minutos, tampoco | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C17 | Editar un turno partido: la hora de salida, sí; el guarda, el sitio o la entrada, no, y dice por qué. Cancelar lo que falta deja un solo renglón, hasta esa hora. La parte ya trabajada no se cancela ni se alarga | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C18 | Dos personas cambian al mismo guarda a la vez: queda el último, los dos quedan en la bitácora y no sobra ningún pedazo de turno. Cinco cruces, cada uno en los dos órdenes: el mismo guarda al mismo puesto y a dos distintos, dos guardas al mismo puesto, el mismo intercambio dos veces, y uno que pide el puesto que el otro está dejando. Quitando cada cuidado, sale en rojo | `supabase/tests/dos_conexiones/cambiar_de_puesto_a_la_vez.sh` |
| C19 | Sin señal: el guarda ve el cambio cuando vuelve la señal; hasta entonces sigue en el suyo. Si se cambió sin señal y no se acepta, le queda el que diga el sistema (R7, como hoy) | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C20 | El guarda no tiene el botón; con el cambio hecho le sale la tarjeta con un solo destino. A 360 píxeles se lee completa | `test/pasar_a_otro_puesto_test.dart`, `test/cambiar_de_puesto_pantalla_test.dart` |
| C21 | Una función nueva que cambie el puesto de un turno en curso, o que escriba `part_of`, sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C22 | Leo no llegó y Eva lo cubre: en camino, ya en el sitio sin firmar y ya con el puesto. No se puede mover a Leo en ninguno de los tres; Eva sigue en Garita, su cobertura y la lista quedan iguales y no suena nada nuevo | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C23 | Leo llega y recibe, y Eva queda libre: en ese momento ya se le puede cambiar el puesto | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C24 | Quieren pasar a Leo a Portón, donde Eva cubre a Juan o va en camino: no se puede, tampoco diciendo que sí al intercambio | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C25 | Eva viene con cobertura propia: en camino no se puede; ya en el puesto, se intercambia con Leo como cualquiera | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C26 | Juan entregó Portón y se fue antes de su hora, y suena "Puesto sin guarda" a su nombre. Quieren pasar a Leo a Portón: no se puede, y dice qué hacer. El turno de Juan, su alerta y su falta sugerida quedan igual que sin tocar nada, y al mandar a Eva a cubrir pasa a administración como hoy | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C27 | Ya se decidió la falta de Juan: tampoco se puede, y la falta se conserva | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C28 | Eva cubrió a Juan, entregó y se fue: ya nadie cubre, y Leo y Juan se pueden intercambiar | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C29 | Leo tiene su turno en Garita y está cubriendo Portón, o va en camino: no se le cambia el turno hasta que quede libre | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C30 | Juan nunca llegó, lo intercambian y después cancelan lo que falta: un renglón cancelado, sin falta de unos minutos | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C31 | El puesto que Leo dejó por orden suena a los 5 minutos y dice que lo cambiaron de puesto | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C32 | Leo sale del sitio sin entregar Garita y suena a su nombre. No se le puede cambiar, ni intercambiarlo con Juan, y dice qué hacer. Al cubrir Garita quedan la roja con su falta sugerida y "Relevo sin entrega", igual que sin tocar nada | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C33 | A Leo lo cambian estando en su puesto, o a los 5 minutos de salir, y se va sin pasarse: no se le puede cambiar otra vez, y al cubrir Garita queda lo mismo que en C32 | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C34 | Leo salió y volvió: ya se le puede cambiar | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C35 | El teléfono de Leo calla 14 minutos, con un turno o con dos seguidos en puestos distintos: se le puede cambiar en los dos, y nadie lee que salió del sitio | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |

Los casos C1 a C19 y C21 a C35 corren con el código en la base local, y C20 en la pantalla. Todos dan esto.

## Pruebas que cambian

Se corrieron las pruebas de la base antes y después de este cambio, encima del diseño anterior: 151. **149 dan lo mismo, renglón por renglón, y cambian 2.** `hecho_antes_y_despues` compara todo lo que lee cada pantalla, y en `public.supervisor_overview` salen tres datos nuevos que manda `private.guard_duty`: cuál es el turno (`id`), de qué puesto es (`post_id`) y si quien mira puede cambiarlo (`can_move`). Son 81 renglones, todos por esos tres; se declaran en la prueba y lo demás queda igual. Y `una_regla_un_dueno` pide declarar `public.post_move`, porque manda un aviso al guarda (C32), y a ella, `private.shift_move_block` y `private.cover_now` porque preguntan de qué puesto es un turno (C21). Se declaran en esas dos listas con su motivo. Ninguna pregunta dónde está alguien por su cuenta: eso lo sigue diciendo `private.post_people`.

Falta en esa cuenta `puesto_vacio_combinaciones`, que tarda más que las demás juntas en esta máquina: corre en el PR del código. Una prueba que cambie y no esté aquí lo detiene. El cambio entero, quitando lo que se repite al reemplazar cada función, son 218 renglones nuevos y 39 quitados en la base. En `quien_va_en_camino` hay 4 renglones en rojo en esta base, los mismos sin este cambio y con él.

El costo de `private.shift_state`, que lee todas las partes, quedó igual que antes: entre 6 y 9 ms por turno en las dos versiones, entero o partido, en tres pasadas de cada una.

## Publicar, y volver atrás

- **El mismo día que "entra quien tiene turno".** Hasta que entre ese, la base todavía acepta que un guarda se cambie solo desde un APK viejo.
- **Orden:** una migración y la web; el APK después. Nada se rompe en medio.
- **Volver atrás:** otra migración con las funciones de antes. Los turnos ya partidos se quedan así: cada parte es un turno válido en su puesto y a sus horas.

## Regla por regla

Se leyeron las reglas base 1 a 41 y el contrato de turnos completo.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 1 | Un guarda, un puesto; dos turnos no se enciman | C11, C16 |
| Base 2 | Los implementos se quedan en el puesto: lo hace el acta, igual que hoy | C1 |
| Base 3 | La cumple en quién cambia. Que no pueda recibir otro es del paso siguiente. La rotación por hora o al azar no va aquí | C1, C15, C20 |
| Base 5 y 6 | Quien no llegó sigue sin llegar, y el horario del puesto manda | C6, C7 |
| Base 7 | Las rondas son del puesto: las toma al recibirlo | C13 |
| Base 9 | Una ronda a medias la termina quien recibe y siempre avisa | C13 |
| Base 11 | A quién suena la roja del puesto nuevo: igual que cualquier otra | C2 |
| Base 16 y 21 | No aplican: ya está en el sitio y cambia su propio turno | C2 |
| Base 17 | El puesto nuevo suena a los 5 minutos de la orden; el que deja, a los 5 de quedar solo | C2, C6 |
| Base 22 | El puesto nuevo sigue sin guarda hasta que lo recibe. Los 30 minutos callados quedan fuera | C1, C2 |
| Base 26 | El cambio vale hasta que ese turno termine. "De aquí en adelante" queda fuera | C8, C10 |
| Base 27 y R16 | Solo sale del puesto al recibir el otro, no por un reloj. El turno doble sigue igual | C2, C14 |
| Base 28 | Quien cubre queda libre cuando el dueño recibe. Hasta entonces, a ese guarda no se le cambia el puesto | C22, C23, C24 |
| Base 33 y R7 | Sin señal, igual que hoy | C19 |
| Base 36 | Cambiar de puesto no pone ni quita una falta | C6, C27, C30, C32, C33 |

**Decidido por Claude:**
- si el puesto nuevo es de otro guarda que está o que puede llegar, la única salida es intercambiar: nadie queda sin puesto por un toque;
- si ese otro ya entregó y salió, o su falta ya se decidió, no hay intercambio: su puesto se cubre como hoy;
- a quien salió del sitio sin entregar tampoco se le cambia hasta que vuelva, y si se va después del cambio sin pasarse, debe su entrega como hoy;
- mientras alguien cubre a un guarda, o va a cubrirlo, a ese guarda no se le cambia el puesto;
- el guarda tiene 5 minutos para pasarse antes de que suene, los mismos de cualquier puesto vacío;
- el cambio vale hasta que termine ese turno, no para los siguientes;
- monitoreo con permiso puede cambiar e intercambiar; sin permiso no ve el botón.
