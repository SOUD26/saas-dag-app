# Diseño: cambiar de puesto antes de que empiece el turno

Personas de ejemplo: Sahir (supervisor), Leo (guarda de Garita) y Juan (guarda de Portón). Turno de los dos: desde la 1:00 PM. Salen de las pruebas en teléfonos del 1 de enero (puntos 7 y 8). Las dos fallas se repitieron en una base local con las puertas de verdad.

## Causa raíz

Nacen del mismo hecho: quien recibió temprano tiene el puesto antes de que su turno empiece, y entonces Sahir lo cambia. Ese cambio no parte el turno, lo mueve entero.

**1. "Relevo sin entrega" falsa (base).** Leo y Juan recibieron a las 12:05, Sahir los intercambia a las 12:10 y a las 12:31 Leo pasa a Portón, que Juan todavía tiene. La base abre una naranja contra Juan, que solo obedeció. `private.moved_from_post` busca la huella de un turno partido, y solo si ya empezó. Un turno movido entero no deja esa huella.

**2. Se le ofrece pasarse antes de que pueda (pantalla y aviso).** A las 12:10 el teléfono de Leo ya muestra "Cambiar a Portón", y la base contesta "Juan tiene Portón. Usted puede recibir desde las 12:30 PM". A qué puesto puede entrar y desde cuándo lo decide `private.post_entry`. Otros tres contestan por su cuenta: `move_to` en `public.guard_context` (su propia cuenta de 2 horas, que además ignora el sí del supervisor), el aviso de `public.post_move` (dice la hora del turno, no la de recibir) y la tarjeta del teléfono (no mira ninguna hora).

**En cuántos lugares se decidía:** "lo cambiaron de este puesto", en 1, que contestaba mal; sigue en 1. La pausa de un turno doble, en 2; ahora en 1. "A qué puesto puede entrar y desde cuándo", en 4; ahora en 1.

## Función dueña de la regla

- Si a este guarda lo cambiaron del puesto que recibió: `private.moved_from_post`
- Si un turno le sigue a otro como turno doble (hasta 2 horas entre los dos, R16): `private.shift_follows`
- A qué puesto puede entrar y desde cuándo: `private.post_entry`

## Cómo decide

### Si lo cambiaron (`private.moved_from_post`)

Contesta a qué turno lo movieron y a qué hora termina ese turno; vacío si nadie lo movió. Así quien pregunta no vuelve a calcular la hora.

**De dónde parte.** De la recepción con la que **empezó a tener el puesto sin soltarlo** (`public.post_stays`; es el mismo "desde cuándo" que ya contesta `private.post_people`). Recibir otra vez el puesto que ya tiene no cuenta como empezar de nuevo. El turno de esa recepción ya está escrito en ella (`public.post_handovers.shift_id`). Si no tiene turno escrito, nadie lo movió: no hay turno que mover, y debe entregar.

**Qué turnos cuentan.** Ese, y los que le siguen en cadena como turno doble, todos los que haya: cada uno empieza hasta 2 horas después de que termina el anterior. Para armar la cadena se mira en qué puesto estaba cada turno **antes** del cambio, que es lo que guarda `private.shift_was`, con todas sus partes (`private.shift_parts`). La pausa de 2 horas la contesta `private.shift_follows`. Hoy está escrita en dos funciones, `private.shift_double` y `private.shift_double_gap`; las dos pasan a preguntarle y queda en un lugar. Cada una sigue mirando su puesto como hoy.

**Lo cambiaron** si se cumplen las tres:

1. Un turno de la cadena **se movió de ese puesto después** de que empezó a tenerlo.
2. Ese turno sigue siendo **de ese guarda**, hoy es de otro puesto y no está cancelado. Si se lo pasaron a otra persona, no lo excusa.
3. No le queda ningún turno de la cadena, sin terminar, en el puesto que tiene.

Terminado ese turno, ya no cuenta como cambiado: debe entregar, igual que hoy con el turno partido.

**Por qué desde el turno con que recibió:** si Juan se quedó en Portón desde ayer sin entregar, y ayer mismo le cambiaron el turno de **hoy**, que empieza 12 horas después, eso no lo excusa: recibió Portón con el turno de ayer, y ese nadie lo movió. Le falta entregar y la alerta nace (C4).

**No hace falta contar "2 horas antes":** si ya recibió con ese turno, la puerta ya lo dejó entrar.

**`private.shift_moved` no se toca.** Contesta otra pregunta, "este turno está partido", y de ella depende qué puede editar el administrador.

### Qué tarjeta le sale

`move_to` deja de sacar cuentas y pregunta a las dos dueñas. Sale si lo cambiaron del puesto que tiene, o si la puerta ya lo deja entrar a otro puesto de su turno. Trae además si fue un cambio, para el título: a quien terminó en Garita y le sigue Portón nadie lo cambió. Quien todavía tiene turno en su puesto no la ve, como hoy.

La tarjeta usa `PostEntry`, la misma respuesta que ya usa "Recibir puesto". Si puede, sale el botón. Si no, el texto del servidor con la hora y ningún botón; a esa hora el botón aparece solo, también sin señal. Si el servidor no mandó respuesta para ese puesto, queda como hoy: la base decide y contesta.

### Qué dice el aviso

`public.post_move` pregunta por cada uno de los dos, ya hecho el cambio y con la hora de ese momento (`clock_timestamp()`). Con `now()`, que es la hora en que empezó la orden, `private.post_entry` contestaría con el turno de antes. Si lo cambiaron del puesto que tiene ahora, el aviso dice cuándo pasarse. Si no (no ha recibido, es un turno de otro día, o es el segundo de un turno doble), solo dice cuándo y dónde será ese turno, y no le pide nada.

### Hasta cuándo conserva el puesto viejo

`private.post_people` ya trata a quien cambiaron como alguien en su turno, y lo hacía solo con turnos partidos. Ahora es igual para los dos:

| | Hoy, turno movido entero | Queda (igual que hoy el partido) |
|---|---|---|
| Su teléfono calla | lo conserva hasta 12 horas después de recibir | lo conserva mientras dure su turno; lo sigue "Sin señales" |
| Se comprueba que salió del sitio | se libera como cualquiera | igual |
| Otro lo recibe | sale él | igual |
| Termina su turno | cuenta hasta las horas del puesto desde que recibió, no hasta su hora | cuenta hasta la hora en que termina su turno, igual que el partido |

## Qué se borra

- La huella de turno partido y ya empezado dentro de `private.moved_from_post`.
- La cuenta de las 2 horas y la de "su turno es de otro puesto" dentro de `move_to`, en `public.guard_context`.
- Las 2 horas de turno doble escritas dentro de `private.shift_double` y de `private.shift_double_gap`.
- La hora del turno puesta a mano en el aviso de `public.post_move`.

## Qué más cambia

- `public.guard_context`: solo `move_to`, con un dato más (si fue un cambio).
- `public.post_move`: solo el texto del aviso.
- `private.post_people`: a quien cambiaron, la hora en que termina sale de `private.moved_from_post`.
- `private.submit_handover_do` y `private.post_need`: leen la respuesta nueva; no deciden distinto.
- `private.shift_double` y `private.shift_double_gap`: preguntan la pausa. Contestan lo mismo que hoy.
- `lib/screens/guard/guard_ui.dart` (`PostMovedBanner`), `lib/screens/guard/guard_session.dart` y `lib/screens/guard/guard_home.dart`: la tarjeta recibe la respuesta del puesto.
- `supabase/tests/una_regla_un_dueno.sql`: nadie más lee `private.shift_was` para decir "lo cambiaron", ni calcula desde cuándo se recibe.
- `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`.

**No cambia** quién puede cambiar puestos, quién puede recibir ni desde qué hora, qué puede editar el administrador, ni a quién le suena. Deja de nacer una alerta que era falsa; la de verdad sigue.

`public.guard_context` pregunta a `private.post_entry` una sola vez por sitio: `move_to` usa la respuesta que ya sale en `entries`.

**Costo:** `private.moved_from_post` corre dentro de `private.post_people`, que usan todos los tableros, pero solo para quien no tiene turno en el puesto que ocupa. Se miden el tablero y `public.guard_context`, que pide cada teléfono, en la base local antes y después, y el PR trae los números.

**App vieja con base nueva:** sigue enseñando el botón temprano y la base le contesta la hora. **App nueva con base vieja:** ya recibe `entries` hoy; sin el dato nuevo, usa el título de hoy.

**Después del PR 333,** que cambia los mismos archivos del teléfono y otras funciones de la base. Con el PR 337, que también toca `guard_home.dart`, el segundo en entrar se pone al día.

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Leo, tarjeta | Lo cambiaron y todavía no puede | "Su puesto ahora es Portón" / "Siga en Garita por ahora. Juan tiene Portón. Usted puede recibir desde las 12:30 PM." Sin botón |
| Leo, tarjeta | Lo cambiaron y ya puede | "Su puesto ahora es Portón" / "Entregue Garita y reciba Portón." y el botón "Cambiar a Portón" (como hoy) |
| Leo, tarjeta | Nadie lo cambió, pero ya le toca otro | "Ahora le toca Portón" / "Entregue Garita y reciba Portón." y el botón |
| Leo, aviso | Tiene el puesto y ya puede | "Sahir lo pasó de Garita a Portón. Abra la app y toque «Cambiar a Portón»." (como hoy) |
| Leo, aviso | Tiene el puesto y todavía no puede | "Sahir lo pasó de Garita a Portón. Puede pasarse desde las 12:30 PM. Hasta entonces siga en Garita." |
| Leo, tarjeta y aviso | El otro lo tiene hasta el final | "Juan tiene Portón hasta las 9:00 PM. Por favor llame a su supervisor." (el texto de la puerta) |
| Leo, aviso | No ha recibido, es de otro día, o es su segundo turno | "Sahir cambió su turno de la 1:00 PM de mañana: será en Portón, no en Garita." Título: "Cambio en su turno" |

La hora y el día los escribe `private.when_text`, como en los demás avisos ("la 1:00 PM", "las 6:00 AM de mañana", "las 6:00 AM del 04/01"). Supervisor, administración y monitoreo no ven textos nuevos.

## Casos

En la base: `supabase/tests/cambio_antes_de_la_hora.sql`. En pantalla: `test/cambio_antes_de_la_hora_test.dart`. C1, C2, C7, C8, C9, C10, C12, C15 y C16 fallan con el código de hoy.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Leo y Juan recibieron temprano, los intercambian antes de la 1:00 y Leo pasa a Portón: ninguna alerta "Relevo sin entrega" | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C2 | Lo mismo, pasa Juan primero: tampoco. Y los dos terminan en su puesto nuevo | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C3 | Los intercambian con el turno ya empezado: como hoy, sin alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C4 | Juan tiene Portón por el turno de ayer. Mientras lo tiene, le cambian el de hoy, que empieza 12 horas después, de Portón a Garita. No entrega y Leo recibe Portón: **sí** nace "Relevo sin entrega" | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C5 | Lo mismo, pero el turno de hoy siempre fue de Garita, o se corrigió antes de que recibiera: también nace | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C6 | Lo cambian y lo devuelven antes de la 1:00: no hay tarjeta, y si se va sin entregar sí nace la alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C7 | Turno doble sin hueco: le cambian el segundo mientras hace el primero. Hasta que el primero termina no hay tarjeta de cambio; después sí, y sin alerta. Igual si el segundo ya había empezado | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C8 | Lo cambian dos veces seguidas (Garita, Portón, Bodega) y sigue en Garita: cuenta como cambiado de Garita, y la tarjeta dice Bodega | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C9 | El aviso dice 12:30 PM, la misma hora que contesta la puerta; y a esa hora la puerta lo deja | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C10 | Le cambian el turno de mañana, o no ha recibido nada: el aviso dice el día, la hora y el puesto, y no le pide tocar nada ni quedarse | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C11 | El puesto nuevo está vacío: puede pasarse ya, y el aviso y la tarjeta lo dicen | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C12 | La tarjeta antes de la hora: texto con la hora y ningún botón. Al llegar la hora, sin recargar y sin señal, sale el botón | `test/cambio_antes_de_la_hora_test.dart` |
| C13 | Cambiado antes de la hora y su teléfono calla: conserva el puesto viejo mientras dura su turno, igual que con el turno partido. Si se comprueba que salió, se libera. En un puesto de 12 horas con turno de 8, los dos terminan de contar a la misma hora: la de su turno | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C14 | "Recibí Portón" de Juan llega tarde, con hora de antes del cambio: cuenta como cambiado, sin alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C15 | El supervisor lo dejó entrar 3 horas antes y después lo cambia: le sale la tarjeta, igual que a los demás | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C16 | Terminó en Garita y le sigue Portón sin que nadie lo cambiara: la tarjeta dice "Ahora le toca Portón", no "Su puesto ahora es" | `supabase/tests/cambio_antes_de_la_hora.sql` y `test/cambio_antes_de_la_hora_test.dart` |
| C17 | El administrador edita un turno entero que se movió antes de la hora: puede cambiar lo mismo que hoy | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C18 | El otro tiene el puesto hasta el final: sin botón, y la tarjeta y el aviso le dicen que llame a su supervisor | `supabase/tests/cambio_antes_de_la_hora.sql` y `test/cambio_antes_de_la_hora_test.dart` |
| C19 | Las pruebas de hoy del cambio de puesto siguen iguales; solo cambia el texto del aviso | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |
| C20 | Turno doble con 1 hora en medio, ya en el segundo turno: lo pasan a Garita y Leo recibe Portón. Sin alerta. Con 2 horas y 1 minuto en medio: sí nace | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C21 | Tres turnos seguidos y le cambian el tercero, ya empezado o por empezar: sin alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C22 | Lo cambian y vuelve a recibir el mismo puesto que ya tenía: sigue contando como cambiado, sin alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C23 | Su recepción no tiene turno escrito: no cuenta como cambiado, y si no entrega sí nace la alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C24 | El turno de Juan se lo pasan a Pedro en otro puesto: no excusa a Juan | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C25 | `private.shift_double` y `private.shift_double_gap` contestan lo mismo que antes, con 0, 1, 2 horas y 2 horas y 1 minuto | `supabase/tests/cambio_antes_de_la_hora.sql` |

## Lo que queda fuera, y por qué

- **Puntos 2 y 3** (el teléfono no dice la razón del rechazo, y lo reintenta con la hora vieja): ya están resueltos en el PR 333. No se repiten.
- **Punto 13, recibir un puesto desde afuera: sí es falla, y necesita su propio diseño.** En las 2 horas después de una llegada aceptada el teléfono no vuelve a leer la ubicación, y la base no lo frena: `public.record_handover` solo exige una llegada aceptada con "Inicio estricto" encendido, y vale 14 horas. Quitar solo el atajo del teléfono sería un parche: sin "Inicio estricto" la app igual deja seguir a quien está afuera. La regla base 5 ya lo manda, pero cumplirla cambia quién puede iniciar turno, así que no va escondida en este PR. Queda en "Siguiente" del tablero, después del pánico de la persona.

## Reglas que toca

- **Regla base 5:** desde cuándo puede recibir. No cambia; ahora se dice bien (C9, C11, C12, C15).
- **Regla base 26:** el puesto lo cambia quien manda (C1 a C8).
- **Regla base 3:** quién puede cambiarlo. No cambia.

## Decidido por Claude

- Antes de la hora la tarjeta no trae botón, en vez de un botón apagado. No cambia quién puede, a quién le suena ni quién responde.
- El aviso de un turno que todavía no le toca solo informa, no pide nada. No cambia quién puede, a quién le suena ni quién responde.
