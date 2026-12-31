# Diseño: llegó y no puede recibir

Cierra la tercera parte de "El turno es del puesto". Se publica el mismo día que "entra quien tiene turno" (`docs/disenos/entra-quien-tiene-turno.md`), que decide quién entra. Esto solo avisa, y deja resolverlo.

**Cambia a quién le llega un aviso y quién puede autorizar, así que Isaac da su sí antes de fusionar.**

## Causa raíz

**Lo que pasa.** Un guarda llega y la app no lo deja recibir: no tiene turno, su turno ya terminó o llegó muy temprano. Lee que llame a su supervisor. Si no llama, nadie sabe que está ahí parado.

**Por qué.** Nace en la base: el rechazo deshace todo lo de esa petición, también cualquier aviso que se quisiera mandar desde ahí. Y nadie guarda desde cuándo espera, así que si lo asignan a los 12 minutos, su turno cuenta desde entonces y no desde que llegó (P9). Hoy esto no se decide en ningún lugar; queda en uno.

## Función dueña de la regla

- Avisar que alguien llegó y no puede recibir: `public.guard_no_entry`
- Desde cuándo espera: `private.waiting_since`
- Dejarlo entrar antes de su hora: `public.shift_early_ok`
- Terminar el aviso que nadie atendió: `private.no_entry_tick`
- Cuánto dura un aviso que nadie atiende (12 horas): `private.no_entry_lasts`
- Cerrar sola una alerta amarilla que venció: `private.alert_expire`
- Cambiar el margen del relevo de un sitio: `public.set_site_relief_early`

## Cómo decide

El teléfono manda `public.guard_no_entry` por la misma cola de siempre, apenas la puerta dice que no. El aviso no puede salir del rechazo: al rechazar, la base deshace todo lo de esa petición, también el aviso.

Con GPS sale solo, sin tocar nada: al abrir la app, al volver a ella y con "Revisar otra vez". Desde su casa no se manda. Donde se marca con QR y el GPS no lo pone adentro, el guarda toca "Avisar que ya llegué" y escanea el de la entrada; una foto no vale. En la web no hay cámara para el QR, así que ese botón solo sale en el APK.

- **A quién:** aviso corto y sin sirena al supervisor del sitio (regla base 4). Sin supervisor, a monitoreo; sin monitoreo, a administración (regla base 14). Queda en la lista de los tres. No sube de paso ni suena después.
- **Cuándo:** no tiene turno, ya terminó, llegó más de 2 horas antes, o está alguien a quien le toca. Solo si el GPS dice que está en el sitio; donde se marca con QR, si escaneó el de la entrada. Uno abierto por guarda, aunque lo intente diez veces.
- **Cuándo no:** si tiene un puesto que recibir en ese sitio y tocó otro: ya leyó cuál es el suyo. Por eso la pregunta es por el sitio, no por el puesto que tocó. Así un aviso siempre lleva el motivo. Tampoco si solo tiene que esperar sus 30 minutos. Si le dijeron "Ya no vaya" y el puesto está ocupado, queda anotado en la bitácora y nada más. Igual si el dato entra más de 12 horas después.
- **Qué puede hacer quien lo atiende,** según el motivo:

| Motivo | Lo que ofrece el aviso |
|---|---|
| Llegó más de 2 horas antes de su turno | "Dejarlo entrar ya" y "Llamar" |
| No tiene turno, ya terminó, o está alguien a quien le toca, y hay un puesto que pide guarda | "Asignarle un puesto" y "Llamar". Abre la ventana de mandar a cubrir que ya existe, con él escogido |
| Lo mismo, y ningún puesto pide guarda | "Llamar" y "Cerrar aviso". En lugar del botón de asignar dice por qué no está |

- **El sí de antes de hora es para un puesto vacío.** Si entre el aviso y el toque lo recibió otro, `public.shift_early_ok` se lo pregunta a la puerta, `private.post_entry`: no autoriza, no le avisa nada al guarda y le dice a quien tocó quién lo tiene y desde cuándo puede recibir.
- **Su hora cuenta desde que llegó,** no desde que lo asignaron (P9).
- **Termina** cuando inicia o recibe, o cuando lo cierra quien lo atiende. Si nadie hace nada, a las 12 horas termina solo y su nota lo dice. Si después vuelve a llegar, nace otro. Nunca hay dos abiertos del mismo guarda en un sitio. El aviso dice a qué hora llegó, no que sigue ahí: eso no se sabe.

Es una fila propia en la tabla de alertas (regla base 18): `llego_sin_turno`. Si el puesto está vacío, la roja de la regla 17 suena aparte, como hoy.

**El margen del relevo** deja de ser fijo: el administrador lo cambia por sitio, de 10 a 120 minutos, y nace en 30 (regla base 27). `private.post_entry` lo lee de la ficha.

## Qué se borra

- En `private.post_entry`: los 30 minutos escritos en el código
- En `private.location_marks_tick`: el cierre de una alerta vencida, escrito ahí mismo. Pasa a `private.alert_expire`, que usan los dos relojes

## Qué más cambia

- Columna `public.sites.relief_early_min`, y su campo en `lib/screens/sites/site_form.dart`
- Tabla `public.shift_events`, solo su restricción `shift_events_event_check`: acepta `early_ok`
- `private.post_entry`: quien tiene el sí entra antes de las 2 horas
- Filas `llego_sin_turno` en `private.alert_kinds` y `public.alert_rules`
- Fila `no_entry_tick` en `private.clock_steps`: corre con los demás relojes de cada minuto
- `private.start_ends`: el aviso termina cuando inicia o recibe
- `public.site_cover_open` y `private.shift_cover_do`: si ya estaba esperando, cuentan desde que llegó
- `lib/screens/guard/guard_store.dart`: la cola lleva el aviso
- `lib/screens/guard/no_entry_notice.dart` (nuevo): manda el aviso y dice que ya se avisó. `lib/screens/guard/my_entry.dart` y `lib/screens/guard/guard_home.dart` lo ponen debajo del motivo
- `lib/screens/sites/no_entry_actions.dart` (nuevo): los botones de ese aviso. `lib/screens/sites/alert_chat.dart` los muestra
- `lib/screens/sites/case_panel.dart`: en este aviso el botón de cerrar se llama "Cerrar aviso"
- `lib/screens/supervisor/shift_cover.dart`: la ventana de cubrir puede abrir con un guarda ya escogido
- `lib/screens/sites/site_data.dart`: lee el margen de la ficha
- `test/guardados_clasificados_test.dart`: los tres guardados nuevos, en su lista
- `supabase/tests/una_regla_un_dueno.sql`: nadie más abre `llego_sin_turno` ni escribe `early_ok`, con su función plantada
- `supabase/tests/dos_conexiones/comun/candados_lista.txt`: los caminos nuevos

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Guarda | Ya se avisó | Debajo del motivo: "Ya le avisamos a su supervisor que usted está aquí." Sin supervisor dice "a monitoreo", y si tampoco hay, "a la administración" |
| Guarda | Está en el sitio y no hay señal | "No hay señal. Cuando la señal vuelva, la app le avisa sola a su supervisor que usted está aquí." Sin supervisor, igual que arriba |
| Guarda | Sitio con QR, el GPS no lo pone adentro | Botón "Avisar que ya llegué", y debajo "Escanee el QR de la entrada" |
| Guarda | No pudo leer el QR | "No se pudo avisar. Sin leer el QR de la entrada no se puede avisar que usted está aquí. Llame a su supervisor." |
| Guarda | Lo autorizan | "Ya puede recibir su puesto. Sahir lo autorizó a entrar antes de su hora. Abra la app y toque «Recibir Garita»." |
| Supervisor | Aviso | "Ana llegó a Casa y no puede recibir. Toque para ver por qué y qué puede hacer." |
| Los tres | En la lista, sin turno, terminado u ocupado | "Ana llegó a Casa a las 12:00 PM. La app le dijo: «No tiene turnos asignados en Casa. Por favor llame a su supervisor.» Si hay un puesto que pide guarda, asígneselo. Si no, llámelo para decirle qué hacer y cierre este aviso." |
| Los tres | En la lista, llegó muy temprano | "Ana llegó a Casa a las 12:00 PM. La app le dijo: «Su turno en Garita empieza a las 5:00 PM. Puede recibir desde las 3:00 PM. Si lo necesitan antes, llame a su supervisor.» Si lo necesita ya, toque «Dejarlo entrar ya». Si no, llámelo para decirle a qué hora volver." |
| Quien lo atiende | Ningún puesto pide guarda | "Ahora ningún puesto de Casa pide guarda, así que no hay cuál asignarle. Llame a Ana para decirle qué hacer y cierre este aviso." |
| Quien lo atiende | El puesto se ocupó mientras escogía | "Ahí no hay ninguna alerta de puesto sin guarda: no hay nada que cubrir." Es el de hoy, y al cerrarlo la ventana ya dice lo de arriba |
| Los tres | Pasaron 12 horas | "Pasaron 12 horas y no recibió ningún puesto. Nadie marcó qué se hizo." |
| Quien autoriza | Listo | "Ana ya puede recibir Garita. Le avisamos a su teléfono." |
| Quien autoriza | Otro recibió el puesto antes de que tocara | "Ana todavía no puede recibir Garita: lo tiene Beto. Puede recibir desde las 4:30 PM. Si hace falta antes, Beto tiene que entregar primero; después toque otra vez «Dejarlo entrar ya». No le avisamos nada a Ana." Si a Beto le toca hasta el final del turno de Ana, no dice hora |
| Quien autoriza | El turno ya no está | "Ese turno ya no existe o ya terminó." |
| Quien autoriza | Sin permiso | "Usted no puede asignar puestos en este sitio. Llame a la administración." |
| Administrador | Ficha del sitio | "Minutos antes para el relevo", y debajo "El relevo puede recibir desde estos minutos antes de su hora (de 10 a 120)." |
| Administrador | Escribe menos de 10 o más de 120 | "El relevo puede recibir desde 10 hasta 120 minutos antes de su hora." |
| Quien no es administración | Intenta cambiar ese margen | "Este margen solo lo cambia la administración." |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Llega sin turno: un solo aviso aunque insista, al supervisor. Lejos del sitio, ninguno | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C2 | Lo asignan a los 12 minutos: su turno cuenta desde que llegó y el aviso se cierra al recibir | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C3 | Sitio sin supervisor: el aviso va a monitoreo; sin monitoreo, a administración | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C4 | El aviso no suena, no sube de paso ni se vuelve caso, tampoco a las 3 horas | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C5 | Solo tiene que esperar sus 30 minutos: no se avisa a nadie | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C6 | "Ya no vaya" y ocupado: queda en la bitácora y nada más | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C7 | Autorizar antes de hora: el guarda y un supervisor de otro sitio, no; el del sitio y administración, sí; monitoreo, solo con permiso. Después, el guarda entra 5 horas antes | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C8 | Sitio con el margen en 60 minutos: el relevo entra a los 50. Fuera de 10 a 120 no se guarda | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C9 | Llegó sin señal: el aviso sale cuando vuelve y dice desde qué hora está. Si para entonces ya recibió, no sale | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C10 | Está dentro de la app a 360 píxeles: el aviso sale solo y se lee el motivo, que ya se avisó y el botón de llamar. Desde su casa no sale. Si la base no avisó a nadie, no dice que sí | `test/llego_y_no_puede_recibir_test.dart` |
| C11 | Una función nueva que abra ese aviso o autorice por su cuenta sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C12 | Leo tiene turno en Garita y toca Portón: lee "Su turno es en Garita, no en Portón" y no nace ningún aviso. Ningún aviso nace sin motivo escrito | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C13 | Ana sin turno y todos los puestos con guarda: el aviso no ofrece asignar, dice por qué, y se puede llamar y cerrar. Si alguien lo intenta igual, la base lo rechaza | `supabase/tests/llego_y_no_puede_recibir.sql` y `test/llego_y_no_puede_recibir_test.dart` |
| C14 | Llegó 5 horas antes: el aviso ofrece "Dejarlo entrar ya", no "Asignarle un puesto" | `supabase/tests/llego_y_no_puede_recibir.sql` y `test/llego_y_no_puede_recibir_test.dart` |
| C15 | Nadie lo atiende: a las 12 horas termina solo con su nota. Vuelve a tocar a las 13: nace otro, y solo ese está abierto | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C16 | Sitio con QR: sin escanear, o con el de otro sitio, no se avisa. Con el de la entrada, sí | `supabase/tests/llego_y_no_puede_recibir.sql` |
| C17 | Llegó 5 horas antes con el puesto vacío, Beto lo recibe y después tocan "Dejarlo entrar ya": no queda autorizado, a Ana no le llega nada y quien tocó lee quién lo tiene, desde qué hora y qué hacer. Beto entrega, tocan otra vez y Ana entra. Lo mismo si ya la habían autorizado | `supabase/tests/llego_y_no_puede_recibir.sql` |

Los casos C1 a C9 y, en la base, C12 a C15 corrieron en el prototipo y dan esto.

## Publicar, y volver atrás

- Una migración, la web y el APK, con los de "entra quien tiene turno". Un APK viejo no manda el aviso: el guarda igual lee que llame.
- **Volver atrás:** otra migración con las funciones de antes. La columna y las filas nuevas se quedan sin uso.

## Regla por regla

Se leyeron las reglas base 1 a 41 y el contrato de turnos completo.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 4 | El supervisor recibe un aviso sin sirena | C1 |
| Base 5 | Más de 2 horas antes, con el sí del supervisor | C7 |
| Base 14 | Sin supervisor, a quien sigue | C3 |
| Base 17 | Si el puesto está vacío, su roja suena aparte, igual que hoy | C1 |
| Base 18 | Fila propia en la tabla de alertas | C4 |
| Base 27 | El margen del relevo lo pone el administrador por sitio | C8 |
| Base 29 | Aviso corto, sin sirena | C4 |
| Base 33 | Sin señal, el aviso sale al volver, con su hora | C9 |
| P9 | Su hora cuenta desde que llegó | C2 |

**Decidido por Claude:**
- el margen del relevo va de 10 a 120 minutos, y nace en 30;
- autoriza antes de hora quien puede cambiar puestos: el supervisor del sitio, la administración, y monitoreo con permiso;
- "Ya no vaya" con el puesto ocupado queda en la bitácora, sin aviso;
- un aviso que nadie atiende termina solo a las 12 horas, con su nota.
