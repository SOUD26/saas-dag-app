# Diseño: cambiar de puesto antes de que empiece el turno

Personas de ejemplo: Sahir (supervisor), Leo (guarda de Garita) y Juan (guarda de Portón). Turno de los dos: desde la 1:00 PM. Salen de las pruebas en teléfonos del 1 de enero (puntos 7 y 8). Las dos fallas se repitieron en una base local con las puertas de verdad.

## Causa raíz

Nacen del mismo hecho: quien recibió temprano tiene el puesto antes de que su turno empiece, y entonces Sahir lo cambia. Ese cambio no parte el turno, lo mueve entero.

**1. "Relevo sin entrega" falsa (base).** Leo y Juan recibieron a las 12:05, Sahir los intercambia a las 12:10 y a las 12:31 Leo pasa a Portón, que Juan todavía tiene. La base abre una naranja contra Juan, que solo obedeció. `private.moved_from_post` busca la huella de un turno partido, y solo si ya empezó. Un turno movido entero no deja esa huella. De lo mismo sale que, hasta que se pase, `private.post_people` trate a Juan como alguien sin turno en el puesto que tiene, y que `private.shift_moved` no sepa que el turno viene de otro puesto.

**2. Se le ofrece pasarse antes de que pueda (pantalla y aviso).** A las 12:10 el teléfono de Leo ya muestra "Cambiar a Portón", y la base contesta "Juan tiene Portón. Usted puede recibir desde las 12:30 PM". Quién puede recibir y desde cuándo lo decide `private.post_entry`, y el teléfono ya tiene esa respuesta (`entries` de `guard_context`), pero la tarjeta no la mira. El aviso de `public.post_move` decide la hora por su cuenta: dice la del turno (1:00 PM), no la de recibir.

**En cuántos lugares se decidía:** "a este guarda lo cambiaron de este puesto", en 2 (`private.shift_moved` y `private.moved_from_post`, cada una con su propia huella), ahora en 1. "Desde cuándo puede recibir", en 3 (`private.post_entry`, el aviso y la tarjeta, que no esperaba nada), ahora en 1.

## Función dueña de la regla

- De qué puestos, ya recibidos, lo cambiaron: `private.posts_moved_from`
- Desde cuándo puede recibir: `private.post_entry`

## Cómo decide

**`private.posts_moved_from(turno)`** devuelve los puestos de los que ese turno se movió **mientras ese guarda los tenía recibidos**. Lee dos cosas que ya existen: `private.shift_was` (cada versión anterior de un turno, con la hora en que cambió) y `public.post_stays` (quién tuvo el puesto y entre qué horas). Sirve igual para el turno partido y para el entero. No cuenta el puesto en el que el turno está ahora: si lo devolvieron, no lo cambiaron.

- `private.shift_moved(turno)`: hay alguno.
- `private.moved_from_post(guarda, puesto)`: tiene un turno al que ya puede entrar (2 horas antes, o antes con el sí del supervisor), sin terminar y sin cancelar, que se movió de ese puesto, y ningún otro turno suyo en curso ahí.

**Por qué no basta con "tiene Garita y su turno es en Portón":** quien se quedó en Garita del turno de ayer y hoy trabaja en Portón también cumple eso, y a ese sí le falta entregar. La diferencia es que a él nadie lo cambió mientras la tenía.

**La tarjeta** usa `PostEntry`, la misma respuesta que ya usa "Recibir puesto". Si puede, sale el botón. Si no, sale el texto del servidor con la hora y ningún botón; cuando llega la hora el botón aparece solo, también sin señal. Si el servidor no mandó respuesta para ese puesto, se queda como hoy: la base decide y contesta.

**El aviso** pregunta a `private.post_entry` por cada uno de los dos.

**Supuesto que la prueba cuida:** si un teléfono sin señal manda tarde "recibí Garita" con una hora anterior al cambio, su estancia empieza a esa hora, así que también cuenta como cambiado.

## Qué se borra

- La huella de turno partido dentro de `private.moved_from_post` y la de `private.shift_moved`.
- La hora del turno puesta a mano en el aviso de `public.post_move`.

## Qué más cambia

- `private.moved_from_post` y `private.shift_moved`: preguntan a la dueña.
- `public.post_move`: el texto del aviso. Nada más de esa función.
- `lib/screens/guard/guard_ui.dart` (`PostMovedBanner`) y `lib/screens/guard/guard_home.dart`: la tarjeta recibe la respuesta del puesto.
- `supabase/tests/una_regla_un_dueno.sql`: vigila que nadie más lea `private.shift_was` para decir "lo cambiaron".
- `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`.

**No cambia** quién puede cambiar puestos, quién puede recibir ni desde qué hora, ni a quién le suena. Deja de nacer una alerta que era falsa; la de verdad sigue.

**App vieja con base nueva:** sigue enseñando el botón temprano y la base le contesta la hora. **App nueva con base vieja:** ya recibe `entries` hoy.

**Después del PR 333.** Ese PR cambia los mismos archivos del teléfono y otras funciones de la base. El código de este sale sobre él, con una migración posterior.

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Leo, tarjeta | Todavía no puede | "Su puesto ahora es Portón" / "Siga en Garita por ahora. Juan tiene Portón. Usted puede recibir desde las 12:30 PM." Sin botón |
| Leo, tarjeta | Ya puede | "Su puesto ahora es Portón" / "Entregue Garita y reciba Portón." y el botón "Cambiar a Portón" (como hoy) |
| Leo, aviso | Ya puede y tiene un puesto | "Sahir lo pasó de Garita a Portón. Abra la app y toque «Cambiar a Portón»." (como hoy) |
| Leo, aviso | Todavía no puede y tiene un puesto | "Sahir lo pasó de Garita a Portón. Puede pasarse desde las 12:30 PM. Hasta entonces siga en Garita." |
| Leo, aviso | No ha recibido ningún puesto | "Sahir lo pasó de Garita a Portón. Su turno empieza a las 1:00 PM: cuando llegue, reciba Portón." |
| Leo, aviso | La base no le da hora (otro lo tiene hasta el final) | "Sahir lo pasó de Garita a Portón. Abra la app para ver cuándo puede recibirlo." |

Supervisor, administración y monitoreo no ven textos nuevos.

## Casos

En la base: `supabase/tests/cambio_antes_de_la_hora.sql`. En pantalla: `test/cambio_antes_de_la_hora_test.dart`. C1, C2, C9, C10 y C12 fallan con el código de hoy.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Leo y Juan recibieron temprano, los intercambian antes de la 1:00 y Leo pasa a Portón: ninguna alerta "Relevo sin entrega" | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C2 | Lo mismo, pasa Juan primero: tampoco. Y los dos terminan en su puesto nuevo | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C3 | Los intercambian con el turno ya empezado: como hoy, sin alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C4 | Juan se quedó en Portón del turno de ayer y su turno de hoy es en Garita desde antes: Leo recibe Portón y **sí** nace "Relevo sin entrega" | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C5 | Ayer, antes de que Juan recibiera nada, le corrigieron el turno de hoy de Portón a Garita: no cuenta como cambiado | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C6 | Lo cambian y lo devuelven a su puesto antes de la 1:00: no hay tarjeta, y si se va sin entregar sí nace la alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C7 | Turno doble: le cambian solo el segundo mientras hace el primero. Hasta que el primero termina, no cuenta como cambiado de ese puesto | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C8 | Lo cambian dos veces seguidas (Garita, Portón, Bodega) y sigue en Garita: cuenta como cambiado de Garita | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C9 | El aviso dice 12:30 PM, la misma hora que contesta la puerta; y a esa hora la puerta lo deja | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C10 | A quien no ha recibido nada, el aviso no le pide tocar un botón que no tiene | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C11 | El puesto nuevo está vacío: puede pasarse ya, y el aviso lo dice | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C12 | La tarjeta antes de la hora: texto con la hora y ningún botón. Al llegar la hora, sin recargar y sin señal, sale el botón | `test/cambio_antes_de_la_hora_test.dart` |
| C13 | Cambiado y con el teléfono callado 5 minutos después de empezar el turno: el puesto viejo se pierde como hoy, no queda "tomado" para siempre | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C14 | "Recibí Portón" de Juan llega tarde, con hora de antes del cambio: cuenta como cambiado, sin alerta | `supabase/tests/cambio_antes_de_la_hora.sql` |
| C15 | Las pruebas de hoy del cambio de puesto siguen iguales (C10 de esa prueba solo cambia el texto del aviso) | `supabase/tests/el_puesto_lo_cambia_quien_manda.sql` |

## Lo que queda fuera, y por qué

- **Puntos 2 y 3** (el teléfono no dice la razón del rechazo, y lo reintenta con la hora vieja): ya están resueltos en el PR 333. No se repiten.
- **Punto 13, recibir un puesto desde afuera: sí es falla, y necesita su propio diseño.** En las 2 horas después de una llegada aceptada el teléfono no vuelve a leer la ubicación, y la base no lo frena: `public.record_handover` solo exige una llegada aceptada con "Inicio estricto" encendido, y vale 14 horas. Quitar solo el atajo del teléfono sería un parche: sin "Inicio estricto" la app igual deja seguir a quien está afuera. La regla base 5 ya lo manda, pero cumplirla cambia quién puede iniciar turno, así que no va escondida en este PR.

## Reglas que toca

- **Regla base 5:** desde cuándo puede recibir. No cambia; ahora se dice bien (C9, C11, C12).
- **Regla base 26:** el puesto lo cambia quien manda (C1 a C8).
- **Regla base 3:** quién puede cambiarlo. No cambia.

## Decidido por Claude

- Antes de la hora la tarjeta no trae botón, en vez de un botón apagado. No cambia quién puede, a quién le suena ni quién responde.
- El aviso a quien todavía no ha recibido ningún puesto le dice que lo reciba al llegar. No cambia quién puede, a quién le suena ni quién responde.
