# Diseño: el turno dice su puesto y dura lo que dure

Segundo paso de la segunda parte de "El turno es del puesto". Va después de "ningún reloj saca a nadie del puesto" (`docs/disenos/ningun-reloj-saca-del-puesto.md`): sin ese, un turno de 7 días dejaría al guarda fuera al terminar.

No cambia quién puede cargar turnos ni a quién le suena una alerta. Un turno viejo fuera del horario del puesto ya no hace sonar nada, como manda la regla base 6 (C22). Quien va a cubrir se sigue vigilando igual que hoy, a cualquier hora (C28).

## Causa raíz

**Lo que pasa.** En Guatemala es común que un guarda trabaje 7 días seguidos y descanse 7. Hoy ese turno no se puede cargar: la base no guarda uno de más de 24 horas y el formulario ni pregunta el día de salida. Tampoco pregunta el puesto.

**Por qué.** El turno se guardó como "este guarda, en este sitio, a esta hora". Nadie anotó de qué puesto es, y se adivina cada vez que alguien pregunta. Nace en la base, y de ahí salen las otras fallas:

| # | Dónde | Qué pasa |
|---|---|---|
| 1 | `private.shift_post` | Deduce el puesto con la ficha del guarda. Si cambia la ficha, cambian los turnos ya cargados, también los de ayer |
| 2 | Restricción `shifts_no_overlap` | Cuida que la persona no tenga dos turnos a la vez. Nadie cuida al puesto: se pueden cargar dos guardas en Garita a la misma hora |
| 3 | Restricción `shifts_check1` | Un turno no pasa de 24 horas |
| 4 | Cinco funciones y una pantalla | Buscan los turnos por "empezó hace menos de 24 horas": un turno de 7 días desaparece de ahí al segundo día |
| 5 | `private.post_needs_guard` | Un turno cargado fuera del horario del puesto hace que el puesto pida guarda, y nada impide cargarlo. Un turno de 7 días en un puesto de 6:00 a 18:00 pondría la roja todas las noches |
| 6 | Doce funciones | Saben que un turno es una cobertura porque su nota empieza por "Cobertura:", un texto que también puede escribir quien carga turnos |
| 7 | `lib/screens/admin/admin_shifts.dart` | Ante cualquier rechazo dice "No se pudo guardar el turno." |

**Las reglas** son la 1 (un puesto, un guarda por turno; de una hora a varios días; sin encimarse), la 3 (el puesto lo asigna quien carga el turno) y la 6 (el horario del puesto manda). En cuántos lugares se decidía cada cosa:

| Pregunta | Antes | Ahora |
|---|---|---|
| ¿De qué puesto es este turno? | 2: el turno y la ficha del guarda | 1 |
| ¿Este puesto pide guarda a esta hora? | 2: el horario y los turnos cargados | 1 |
| ¿Este turno es una cobertura? | 12, cada una leyendo la nota | 1 |
| ¿Cuál es la llave del aviso de "no inició"? | 6, cada una armándola | 1 |

## Función dueña de la regla

- Qué puesto, cuánto dura y si se puede guardar un turno: `private.shift_fits`
- Dos turnos del mismo puesto no se enciman: restricción `shifts_post_no_overlap`
- De qué puesto es un turno ya guardado: `private.shift_post`
- Cuál es el horario de un puesto entre dos horas: `private.post_hours`
- Si un puesto pide guarda a una hora: `private.post_needs_guard`
- Un puesto no deja afuera los turnos que ya tiene: `private.post_keeps_shifts`
- Qué turno es una cobertura: `public.site_cover_open`, la única que lo marca
- La llave del aviso de un turno que no empezó: `private.late_key`

## Cómo decide

**`private.shift_fits`** corre al guardar o cambiar un turno.

1. **El puesto.** Si viene, tiene que ser de ese sitio y estar encendido. Si no viene, y hay uno solo posible (el fijo del guarda en ese sitio, o el único del sitio), lo pone. Si no, no guarda y dice qué hacer. Si el turno cambia de sitio y no dicen el puesto nuevo, el de antes ya no vale y se pregunta otra vez.
2. **La duración.** De 1 hora a 31 días. Los 31 días no son una regla de trabajo: frenan una fecha mal puesta.
3. **El horario.** El turno entero tiene que caber en el horario del puesto (regla base 6). En un puesto de 24 horas cabe uno de 7 días; en uno de 6:00 a 18:00 se cargan 7 turnos de 12 horas, que es lo que de verdad trabaja.
4. **No se mete con lo viejo.** Un turno cancelado, o un cambio que no toca guarda, sitio, puesto ni horas, pasa sin mirar. Un turno viejo siempre se puede cancelar.

**Una cobertura no es un turno del puesto:** es alguien tapando un hueco, así que se encima a propósito y puede durar 15 minutos. No se le miran la duración, el horario ni el encimado. Lo dice la columna `is_cover`, que solo escribe `public.site_cover_open`, la función de mandar a cubrir. La app no tiene permiso sobre esa columna: ni la administración puede marcar un turno como cobertura. La nota queda solo para leerla.

**El horario manda, haya o no turno cargado.** `private.post_needs_guard` deja de mirar los turnos del puesto: fuera del horario no pide guarda ni suena, aunque alguien tenga un turno viejo ahí. Lo único que cuenta fuera del horario es una cobertura en curso. Si mandan a Eva a Garita a las 2:00 AM y no llega, o llega y se va, suena como hoy: la regla base 16 habla de la persona que iba, no del horario del puesto. `private.post_hours` da el horario entre dos horas, y de ella salen las dos respuestas: si pide guarda ahora y si un turno cabe.

**Un puesto no deja turnos afuera.** Apagarlo, o cambiarle el horario, se rechaza si hay turnos por venir que ya no cabrían. Dice cuántos son y cuál es el primero. Alargar el horario siempre entra.

**Un puesto con 0 guardas** es como decir que no pide a nadie, y la ficha lo permite. Hoy, con un turno cargado, sí lo pedía. Como ahora manda el puesto y no el turno, ese turno quedaría sin alerta si nadie llega. Por eso `private.post_hours` dice que no tiene horario: no se le puede cargar un turno, y no se puede bajar a 0 si tiene turnos por venir. En la base real solo hay uno así, y está apagado.

**Encimado.** Lo decide la base con una restricción, que vale aunque dos administradores guarden en el mismo segundo. Salir a las 12:00 y entrar a las 12:00 no es encimarse. `public.shift_clash` solo explica después del rechazo: con cuál turno choca, de quién y a qué horas. Lee con los permisos de quien pregunta, así que no enseña turnos de sitios que esa persona no ve.

**Cambiar el puesto fijo de un guarda** ya no mueve sus turnos cargados. El turno manda.

**Los turnos que ya están corriendo** se buscan por si siguen, no por cuándo empezaron.

## Qué se borra

- Restricción `shifts_check1`: el tope de 24 horas
- Disparador `trg_shifts_post`: revisaba solo que el puesto fuera del sitio; lo hace `private.shift_fits`
- `private.shift_post`: la deducción con la ficha del guarda. Queda leyendo el turno
- `private.post_needs_guard`: la parte que miraba los turnos cargados
- `private.post_hours_now`: su cálculo del horario. Queda en un renglón que llama a `private.post_needs_guard`, sin nadie que la use, y se borra en la migración de la tercera parte: borrarla aquí cortaría a quien la esté usando en ese segundo
- La nota como señal de cobertura, en las 12 funciones de abajo
- `private.start_tick`, `private.shift_end_close` y `private.case_missing_guard`: sus 24 horas
- `private.site_punctuality` y `private.start_ends`: sus 24 horas, para el turno que sigue corriendo

## Qué más cambia

- Disparador `trg_shifts_fits`: llama a `private.shift_fits`
- `private.day_list`: nueva, escribe los días de un puesto ("martes y sábado") para el mensaje del horario
- Índice `shifts_covers_idx`: las coberturas en curso de un puesto, para que la alerta no recorra los turnos
- `public.shift_clash`: nueva, explica con qué turno choca
- Restricción `shifts_post_id_fkey`: un puesto con turnos no se puede borrar. Hoy, al borrarlo, el turno se queda sin puesto. La app nunca borra puestos, los apaga
- Disparador `trg_site_post_shifts`, en `public.site_posts`: llama a `private.post_keeps_shifts`
- Permisos de `public.shifts`: la app escribe las mismas columnas que hoy usa; se le quitan `is_cover`, `company_id` al cambiar, `created_by` y `created_at`
- Leen `is_cover` en vez de la nota: `private.alert_who_goes`, `private.cover_arrived_apply`, `private.cover_keep`, `private.cover_leave`, `private.cover_not_yours`, `private.cover_release`, `private.cover_stand_down`, `private.post_need`, `private.shift_cover_do`, `public.site_cover_open` y `public.site_cover_options`
- Usan `private.late_key` en vez de armar la llave: `private.start_tick`, `private.start_ends`, `private.case_missing_guard`, `private.shift_end_close`, `private.shift_events_from_alert` y `public.close_shift_absence`
- `private.post_no_shift_tick`: pregunta a `private.post_needs_guard`
- `lib/screens/admin/shift_form.dart`: el formulario, que sale de `admin_shifts.dart` a su propio archivo
- `lib/screens/admin/admin_shifts.dart`: las horas de la lista y el puesto en el detalle
- `lib/screens/admin/admin_data.dart`: el puesto del turno y los mensajes de rechazo
- `lib/screens/sites/site_form.dart`: con 0 guardas dice "Con 0, este puesto no pide guarda y no se le pueden cargar turnos. Si necesita un guarda, ponga 1 o más." Y muestra completo el rechazo al apagar un puesto o cambiarle el horario
- `lib/screens/admin/shift_day.dart`: `maxShift` pasa de 24 horas a 31 días; con 24, un turno de 7 días desaparece de "Hoy y próximos" al segundo día
- `lib/util/clock.dart`: `fmtSpan` y `fmtAt`, de una hora a otra y a qué hora, con el día cuando no es el mismo. Las usan la lista, los mensajes, el guarda y el supervisor
- `lib/screens/guard/guard_home.dart` y `lib/screens/supervisor/shift_cover.dart`: dicen el día cuando el turno no empieza y termina el mismo día
- Vista `public.shift_log`: agrega el puesto (`post_id` y `post_name`) y si es cobertura (`is_cover`)
- `supabase/staging/demo-viva.sql`: la empresa de demostración no carga turnos fuera del horario del puesto; lo pregunta a `private.post_hours`
- `supabase/tests/una_regla_un_dueno.sql`: ninguna otra función deduce el puesto de un turno con la ficha, ni busca turnos en curso por cuándo empezaron, ni reconoce una cobertura por su nota, ni calcula el horario de un puesto, ni arma la llave del aviso, cada una con su función plantada

`private.check_post_in_site` se queda para la ficha del guarda (`public.guard_sites`), que es otra regla.

## Pantalla: cargar un turno

| Campo | Cómo queda |
|---|---|
| Guarda y sitio | Igual |
| Puesto | Nuevo. Si el sitio tiene uno solo sale puesto; si el guarda tiene uno fijo ahí, sale ese y se puede cambiar |
| Entra | Día y hora. Al moverla, la salida se mueve igual: el turno sigue durando lo mismo |
| Sale | Día y hora. Propone 12 horas después de la entrada |
| Total | Siempre a la vista: "Trabaja 12 horas". Desde 24 horas: "Trabaja 7 días seguidos (168 horas)", resaltado |
| Repetir | "Cada cuántos días" y "cuántas veces". Propone 1 día para turnos de hasta 24 horas, y el doble de lo que dura para los largos: 7 días trabaja, 7 libra. Si lo que se repite se pisa consigo mismo, lo dice antes de guardar |
| Resumen | "4 turnos. El primero: mié 06/01 12:00 PM → mié 13/01 12:00 PM. El último termina mié 24/02 12:00 PM" |

Los turnos repetidos se guardan todos o ninguno, como hoy. En la lista, un turno que no termina el mismo día dice sus dos días.

## Mensajes

Todos son para quien carga el turno (administración, o el supervisor con permiso de turnos).

| Cuándo | Texto |
|---|---|
| El sitio tiene varios puestos y no escogió | "Escoja el puesto: Casa tiene 2 y el turno tiene que decir cuál." |
| El sitio no tiene puestos | "Casa todavía no tiene puestos. Cree el puesto en la ficha del sitio y vuelva a guardar el turno." |
| El puesto es de otro sitio | "Ese puesto no es de ese sitio. Escoja uno de la lista." |
| El puesto está apagado | "Ese puesto está apagado. Enciéndalo en la ficha del sitio o escoja otro." |
| La salida es antes de la entrada | "La salida tiene que ser después de la entrada. Revise el día y la hora de salida." |
| Lo que se repite se pisa consigo mismo | "Cada turno empezaría antes de que termine el anterior. Repítalo cada 7 días o más." |
| No cargaron los puestos | "No se pudo actualizar", con el botón Reintentar |
| Dura menos de 1 hora o más de 31 días | "Un turno dura de 1 hora a 31 días. Este dura 45 minutos. Revise el día y la hora de salida." |
| Se encima con otro del mismo puesto | "Garita ya tiene a Beto de mié 06/01 12:00 PM a mié 13/01 12:00 PM. Cambie las horas o cancele ese turno primero." |
| El guarda ya tiene turno a esa hora | "Ana ya tiene turno en Bodega de jue 07/01 6:00 AM a 6:00 PM. Cambie las horas o escoja a otro guarda." |
| El choque es con un turno de un sitio que no ve | "Ese guarda ya tiene otro turno a esa hora en un sitio que usted no ve. Pregunte a la administración." |
| Reactiva un turno cancelado y ya hay otro a esa hora | Lo mismo que al cargarlo: con cuál choca, del puesto o del guarda |
| Al repetir, choca uno | Lo mismo, y "No se guardó ninguno." |
| El turno se sale de las horas del puesto | "Garita trabaja de 6:00 AM a 6:00 PM. Este turno se sale de ese horario. Cargue un turno por día, o amplíe el horario en la ficha del sitio." |
| El puesto no trabaja ese día | "Garita trabaja de 6:00 AM a 6:00 PM, solo martes y sábado. Este turno se sale de ese horario. Cargue un turno por día, o amplíe el horario en la ficha del sitio." |
| Lo mismo, en un puesto de 24 horas | "Portón trabaja las 24 horas, solo sábado. Este turno se sale de ese horario. Cargue un turno por día, o amplíe el horario en la ficha del sitio." |
| El puesto dice 0 guardas | "Ese puesto dice que necesita 0 guardas. Suba el número en la ficha del sitio y vuelva a guardar el turno." |
| Apaga un puesto con turnos por venir | "El puesto «Garita» tiene 3 turnos por venir; el primero es de Ana, 13/01 12:00 PM. Muévalos o cancélelos antes de apagarlo." |
| Acorta el horario con turnos que ya no caben | "El puesto «Garita» tiene 3 turnos fuera de ese horario; el primero es de Ana, 13/01 6:00 PM. Cámbielos o cancélelos antes de cambiar el horario." |
| Baja a 0 guardas un puesto con turnos por venir | "El puesto «Garita» tiene 3 turnos por venir; el primero es de Ana, 13/01 6:00 PM. Muévalos o cancélelos antes de dejarlo en 0 guardas." |

Si algo de lo repetido se rechaza, por lo que sea, termina en "No se guardó ninguno."

El guarda y el supervisor no ven mensajes nuevos: ven las mismas pantallas con el día al lado de la hora. Por ejemplo, el guarda lee "Su turno termina el mié 13/01 a las 12:00 PM" en vez de "a las 12:00 PM".

## Publicar, y volver atrás

- **Dos migraciones seguidas** (`docs/contrato-y-revision.md` §10). La primera solo agrega: la columna `is_cover`, `private.post_hours`, `private.day_list`, `private.late_key`, `public.shift_clash`, las columnas nuevas de `public.shift_log`, los permisos por columna, y `public.site_cover_open` ya marca las coberturas. Todo sigue decidiendo como antes. La segunda decide con lo nuevo, rechaza y borra. Si la segunda no entra, el sistema queda completo y con las reglas de hoy.
- **Lo que ya había empezado:** si alguien estaba mandando a cubrir cuando entra la primera, esa orden sigue con su texto viejo y no marca la cobertura. Por eso la segunda espera, sin ocupar ninguna tabla, a que termine lo que venía de antes, y después marca por la nota las que falten. Las demás funciones cambian de texto sin cambiar de nombre ni de respuesta: una que va a la mitad termina con las reglas de antes, y la siguiente vuelta usa las nuevas. Ninguna acción queda a medias, porque ninguna se borra.
- **La tabla de turnos se toma al final,** 2 segundos como mucho por intento, soltándola para volver a intentar. No espera nunca con el pánico detrás.
- **Los turnos vigentes sin puesto** que se puedan deducir se llenan con lo mismo que ya se usaba. En la base real, el 30 de diciembre, no hay turnos vigentes ni encimados. Si al publicar hubiera dos encimados, la restricción no entra y la segunda migración se devuelve entera: se arreglan a mano en la app y se repite.
- **Los pasados no se tocan,** salvo marcar cuáles fueron coberturas (5 en la base real), con la nota que ya traen. El que no dice puesto se queda así.
- **Un turno vigente que ya estaba fuera del horario** se queda y se puede cancelar; fuera del horario deja de sonar. En la base real no hay ninguno.
- **Web vieja abierta:** no manda el puesto. Si el sitio tiene uno solo, entra; si tiene varios (hoy ningún sitio real), no guarda y dice "No se pudo guardar el turno." hasta recargar.
- **APK:** no carga turnos. Uno viejo muestra las horas sin el día.
- **Volver atrás:** otra migración con los textos anteriores. El tope de 24 horas no puede volver mientras haya turnos más largos.

## Regla por regla

Se leyeron las reglas base 1 a 41 y el contrato de turnos completo.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 1 | La cumple: el turno es del puesto, dura de 1 hora a varios días y no se encima | C1 a C5, C13 |
| Base 3 | El turno trae el puesto asignado por quien lo carga. Que el guarda no pueda recibir otro es de la tercera parte | C6, C7 |
| Base 4 | Un turno ya no puede quedar sin puesto. Quien llega sin turno es de la tercera parte | C5 |
| Base 6, el horario manda | Cumple "fuera de él no hay alertas" y "un turno solo se carga dentro de él". Falta "Ampliar horario" solo por hoy: mientras, el horario se amplía en la ficha del sitio. Y que el guarda cierre sin relevo al terminar el horario | C21 a C24, C27, C28 |
| Base 17 y R19, puesto vacío | La misma alerta, también al tercer día | C8 |
| Base 26, turnos definitivos | Fuera: "solo esta vez", "Sin asignar" y el aviso de un día antes. Repetir no los reemplaza | |
| Base 27, el relevo | Igual. Los 10 minutos del relevo no son turnos encimados: salen y entran a la misma hora | C2 |
| Base 16, quien iba y no llega | Igual que hoy, también fuera del horario del puesto | C28 |
| Base 28 y R17, cubrir | Se puede cubrir lo que falta de un turno de 7 días | C10 |
| Base 39, descanso | Fuera | |
| R16, turno doble | Igual: dos turnos seguidos de la misma persona en el mismo puesto no se enciman | C2 |

**Decidido por Claude:**
- el máximo de 31 días, para frenar una fecha mal puesta;
- cambiar el puesto fijo de un guarda no mueve sus turnos cargados;
- un puesto con turnos por venir no se puede apagar, ni acortar su horario dejándolos afuera;
- a un puesto que dice 0 guardas no se le cargan turnos;
- repetir propone trabajar 7 y librar 7 cuando el turno es largo; se puede cambiar.

## Qué no cambia, y por qué

- Los topes de quien va en camino a cubrir (`private.cover_arrival_due`, `private.cover_arrival_tick`, `private.alert_ladder_tick`): cuentan desde que lo mandaron, no lo que dura el turno.
- `public.site_cover_open`: cubrir un puesto sin turno sigue siendo de 15 minutos a 24 horas.
- `private.post_need` ya mira el turno que sigue corriendo; sus 8 días son para el último horario del puesto.
- `private.guard_duty`: sus 18 horas juntan turnos seguidos en un bloque, no cortan ninguno.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Turno de Beto en Garita, miércoles 12:00 a miércoles 12:00: se guarda | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C2 | El de Ana empieza a la hora en que sale Beto: se guarda. Igual si el segundo también es de Beto | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C3 | Ana empieza 1 hora antes de que salga Beto: se rechaza, y la explicación trae a Beto y sus horas. En otro puesto del mismo sitio sí entra | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C4 | Dos administradores guardan a la vez el mismo puesto: entra uno | `supabase/tests/dos_conexiones/turnos_encimados.sh` |
| C5 | Sin decir puesto: con uno solo lo pone; con puesto fijo pone ese; con dos y sin fijo se rechaza; sin puestos se rechaza y dice crearlo | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C6 | Cambia el puesto fijo de Beto, o abren otro puesto en el sitio: sus turnos siguen en Garita | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C7 | Mover un turno a otro sitio: si tiene un solo puesto queda en ese; si tiene varios se rechaza. Un puesto de otro sitio, o apagado, se rechaza | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C8 | Turno de 7 días y nadie llega: roja abierta al tercer día, y se cierra cuando el guarda llega y recibe ese día. Cargado tarde, al tercer día, también se vigila | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C9 | Día 5: supervisor, monitoreo y administración leen que Beto está en Garita, y su turno sale con día y hora de salida | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C10 | Día 3, Beto se va y mandan a Sahir: cubre hasta el final del turno. La cobertura no choca con el turno de Beto | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C11 | Beto, con su turno de 7 días, recibe otro en esos días: se rechaza y dice con cuál choca. Si es en un sitio que quien carga no ve, no dice cuál | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C12 | Cuatro turnos repetidos y el tercero choca: no se guarda ninguno y dice cuál | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C13 | 45 minutos, 40 días, o salida antes de la entrada: se rechaza y dice por qué. 1 hora y 31 días exactos entran | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C14 | Se cancela a mitad: el puesto queda libre para otro turno desde ahí. Un turno viejo sin puesto se puede cancelar | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C15 | Apagar un puesto con turnos por venir: se rechaza con cuántos y el primero. Sin ellos, se apaga | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C16 | Un supervisor sin permiso de turnos, un guarda y la administración de otra empresa siguen sin poder cargar, ni leen nada con la explicación del choque | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C21 | Garita de 6:00 a 18:00: un turno de 7 días se rechaza con su mensaje; 7 turnos de 6:00 a 18:00 entran. En un puesto de 18:00 a 6:00, uno de 18:00 a 6:00 entra, y uno de 6:00 a 7:00 no. En uno que solo trabaja martes y sábado, el lunes no, y el mensaje dice esos días. En uno de 24 horas solo los sábados, el domingo no, y dice "las 24 horas, solo sábado" | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C22 | Leo duerme a las 2:00 AM con un turno viejo que se sale del horario: el puesto no pide guarda ni suena. A las 6:00 AM, si no está, sí | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C23 | Acortar el horario con turnos que quedan afuera: se rechaza y dice cuántos y el primero. Alargarlo, entra | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C28 | Mandan a cubrir Garita (de 6:00 a 18:00) a las 2:00 AM, o la cobertura se pasa de las 6:00 PM. Si quien va no llega, suena a la hora prometida; si llega y se va, suena. Al terminar la cobertura deja de sonar, y a las 6:05 AM, si no hay nadie, vuelve. Todo igual que hoy, minuto a minuto en los cuatro casos | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C27 | Puesto con 0 guardas: no deja cargarle un turno, y uno con turnos por venir no baja a 0: dice cuántos, el primero y qué hacer | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C29 | Cancelan el turno de Beto en Garita, cargan a Ana en esas horas y reactivan el de Beto: se rechaza, y la explicación trae a Ana y sus horas. Igual si Beto ya tiene otro turno en otro puesto | `supabase/tests/el_turno_dice_su_puesto.sql` y `test/turno_de_varios_dias_test.dart` |
| C24 | El horario nuevo contesta igual que el de antes, minuto a minuto durante 8 días, con 100 horarios distintos | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C25 | Administración guarda un turno con la nota "Cobertura: …" encima de otro: se rechaza. Si intenta marcarlo como cobertura, la base no le da permiso. Mandar a cubrir sí queda marcado | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C26 | La web de antes, que no manda el puesto: en un sitio de un puesto entra, en uno de varios se rechaza | `supabase/tests/el_turno_dice_su_puesto.sql` |
| C17 | Formulario: propone el puesto, escribe el total, avisa desde 24 horas, repite 7 y 7, y se lee completo a 360 y a 1280 píxeles | `test/turno_de_varios_dias_test.dart` |
| C18 | El quinto día el turno sigue en "Hoy y próximos" con sus dos días, y el máximo de la app es el mismo de la base | `test/turno_de_varios_dias_test.dart` |
| C19 | Una función nueva que adivine el puesto con la ficha, que busque turnos en curso por cuándo empezaron, o que reconozca una cobertura por su nota, sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C20 | Las 151 pruebas de la base que ya existen, antes y después con el prototipo: lo que cambia está explicado abajo | `supabase/tests/quien_esta_en_el_puesto.sql` |

## Pruebas que cambian (C20)

Se midió dos veces, para separar el dato de la conducta.

**Con las reglas nuevas puestas,** las pruebas que cargan turnos que ya no se pueden guardar se detienen al cargarlos: en un sitio sin puestos, en uno con varios y sin decir cuál, encimados en el mismo puesto, de menos de 1 hora o fuera del horario; y las que apagan un puesto o le cambian el horario con turnos por venir. Son 35, y cuatro de las de dos personas a la vez (`dos_envios_misma_persona`, `estancias_a_la_vez`, `panico_con_la_base_ocupada` y el montaje de las parejas). Se les corrige el dato sin tocar lo que comprueban, y cada una corregida se corre también sobre la base sin este cambio: da los mismos casos y sin fallas en las dos. La excepción es `estado_del_puesto`, que solo corre con el cambio: cargaba un turno de 7 días quitando a mano el tope de 24 horas, y ese renglón se borra. Donde lo que se comprueba es un turno viejo que ya no se podría cargar, la prueba lo carga como dato ya guardado y lo dice. En `quien_va_en_camino`, los casos de un puesto con dos o tres lugares usan un turno vigente por puesto; los demás llegan a recibir sin turno.

**La empresa de demostración** (`supabase/staging/demo-viva.sql`, solo en la base de ensayo) carga turnos sola cada 3 minutos. Si alguien le acorta el horario a un puesto, ahora se salta los que quedan fuera, y se lo pregunta a `private.post_hours`; si no, la base se los rechazaría en cada vuelta. Lo comprueba `demo_viva` (M16b).

**Con todo lo demás del cambio y sin esos rechazos,** 144 dan lo mismo que antes y 7 cambian:
- `estancias_en_el_puesto` (C14) y `quien_cubre_donde_llego` (C48): le ponían el puesto a un turno por la ficha del guarda, o apagando los demás puestos del sitio. Ahora se le pone al turno, y esas dos variantes de C48 se quitan;
- `cerrar_turno_por_puesto` (G6b): lo mismo, con la ficha cambiada después de cargar el turno;
- `cubrir_por_puesto` (K2d): un puesto de otro sitio lo rechaza la regla que en esta medida estaba apagada;
- `cubrir_en_camino`: carga el turno antes de que el sitio tenga puestos;
- `escalera_reabrir_tabla` (C124) y `hecho_antes_y_despues` (C26): cargan un turno en un puesto de 0 guardas. Con 1 guarda dan lo mismo que antes.
