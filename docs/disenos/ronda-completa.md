# Diseño: cuándo está completa una ronda

Contrato de rondas v1.2: R1, R2, R4 y R11. Un solo tema: decidir si a una ronda le falta algún punto, y contar cuántos lleva.

## Causa raíz
**Qué pasa.** Una ronda tiene los puntos A, B y C. Beto lee A y B. Alguien quita A con la ronda en curso. Al vencer, el reloj la da por **hecha**, sin alerta, aunque nadie leyó C.

**Por qué.** `private.patrol_tick` compara dos cantidades que no hablan de lo mismo: todos los puntos leídos en la ronda (A y B, dos) contra los puntos que hoy le tocan (B y C, dos). `private.patrol_record`, en cambio, pregunta si falta alguno. Son dos reglas para lo mismo, en la capa SQL, y una está mal.

**Qué más sale de esa causa.** Cada lugar que dice "N de M" cuenta lo leído por su cuenta, sin mirar si el punto todavía toca:
- La alerta dice "1 de 0 puntos", o "2 de 2 · faltan: C".
- La tarjeta de Rondas y las últimas rondas (`lib/screens/sites/patrol.dart`), el aviso del guarda y el detalle del cliente suman puntos que ya no tocan. La de "en curso" compara, además, con los puntos que había al empezar.
- `private.patrol_record` tiene el error contrario: si a la ronda no le queda ningún punto, "no falta ninguno" y la toma por completa. Pasa al volver a poner un punto y llegar tarde una lectura.

**Reproducido** en una base local con las migraciones de `app-login`: con A quitado, la ronda queda `done`, "2 de 2", sin alerta. Sin tocar nada, el mismo caso queda `missed` y avisa "faltan: C".

## Función dueña de la regla
- Si a una ronda le falta algún punto, cuáles, y cuántos lleva: `private.patrol_round_progress`
- Qué puntos le tocan a una ronda, abierta o cerrada: `private.patrol_round_point_ids`

## Cómo decide
`private.patrol_round_progress` recibe una ronda y contesta en una sola lectura:
- **total:** cuántos puntos le tocan, según `private.patrol_round_point_ids`. De una cerrada que no guardó sus puntos, el total que quedó anotado.
- **leídos:** cuántos de **esos** tienen al menos una lectura que cuenta para la ronda.
- **faltan:** cuántos y cuáles, en su orden.
- **otros:** los que se leyeron en la ronda y ya no le tocan. No suman; se nombran para no culpar al guarda (R1).
- **completa:** le toca al menos un punto y no falta ninguno. Sin puntos nunca está completa.
- **a qué hora se completó:** la de la primera lectura del último punto que faltaba. Volver a leer un punto no la corre.

Una ronda en curso sigue como está decidido en `vista-editar-recorridos.md` (C118): si le quitan un punto deja de tocarle, y si se queda sin ninguno sale como no hecha, con su alerta.

De una ronda cerrada antes del 25 de diciembre no se guardó qué puntos tenía. `private.patrol_round_point_ids` contesta los de hoy más los que se leyeron en ella, para que su "N de M" no cambie al quitar un punto después.

## Qué se borra
- `private.patrol_tick`: sus tres cuentas (leídos, total y faltantes) y la comparación de cantidades. Pregunta a la dueña una vez y con esa respuesta decide y escribe la alerta.
- `private.patrol_record`: sus dos cuentas y el total que volvía a contar al cerrar. Pregunta a la dueña.
- `public.patrol_status`: sus dos cuentas de leídos, la del sitio y la de cada puesto.
- `private.patrol_my_missed`: su cuenta de leídos.
- `lib/screens/sites/patrol.dart`: la consulta de lecturas y la cuenta que hacía el teléfono para las últimas rondas.

## Qué más cambia
- `public.client_patrol_day`: el detalle del cliente lista los puntos que le tocan a la ronda. Así la app ya instalada, que cuenta los de esa lista, muestra el número correcto sin actualizarse.
- `public.patrol_history`: función nueva, solo lectura y solo con sesión. Devuelve las últimas 15 rondas no canceladas de un sitio, con sus leídos y su total según la dueña. Pide lo mismo que `public.patrol_status`: el módulo y `private.photo_manages_site`. La usa la pantalla de Rondas en vez de contar ella.
- `private.patrol_alarm_missed`: si la ronda se quedó sin puntos, no le dice al guarda "0 de 0".
- `private.patrol_round_progress` no la puede llamar nadie desde fuera: sin permiso para `anon`, `authenticated` ni `service_role`. `public.patrol_history`, solo `authenticated`.
- `supabase/tests/una_regla_un_dueno.sql`: regla nueva, "solo la dueña cuenta los puntos leídos de una ronda".
- `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`.

No cambian tablas, permisos de personas, tiempos, a quién le suena ni quién responde. La alerta que ahora sale es la de siempre ("Ronda incompleta", contrato §1 y P3): antes se perdía.

## Mensajes que ve cada rol
| Quién | Cuándo | Qué ve |
|---|---|---|
| Supervisor, monitoreo y administración | Le quitaron un punto ya leído y falta otro | "Ronda incompleta", "Ronda de 2:00 PM a 2:30 PM · 1 de 2 puntos · faltan: Bodega · también se leyó: Portón (ya no es de esta ronda)" |
| Los mismos | Se quedó sin puntos | "Ronda no hecha", "Ronda de 2:00 PM a 2:30 PM · le quitaron todos los puntos antes de terminar". Si alguno se leyó, se nombra igual que arriba |
| Guarda | Venció incompleta | "RONDA NO HECHA", "Ronda de 2:00 PM a 2:30 PM · 1 de 2 puntos. Su supervisor ya recibió la alerta. Abra la app." |
| Guarda | Se quedó sin puntos | "RONDA NO HECHA", "Ronda de 2:00 PM a 2:30 PM · le quitaron todos los puntos antes de terminar. Su supervisor ya recibió la alerta. Abra la app." |
| Administrador y supervisor | Tarjeta de Rondas y últimas rondas | El mismo "1 de 2" de la alerta |
| Cliente con detalle | Lista del día | El mismo "1 de 2", con los puntos de esa ronda |

## Publicación con gente adentro
Una sola migración: agrega dos funciones y cambia por dentro las demás, con los mismos parámetros. No toma tablas ni borra nada que use el texto viejo. Si el reloj o una lectura ya habían empezado, terminan enteros con la regla de antes; la siguiente ronda usa la nueva. Los dos resultados son buenos y ninguno se mezcla: cada llamada decide una ronda completa. Lo ya cerrado no se reabre ni se corrige (el historial no se toca).

La app instalada sirve con la base nueva, y sigue contando sola en "últimas rondas" hasta que se actualice. La app nueva necesita `public.patrol_history`; el CI publica primero la base.

## Lo que no entra aquí
- **Apagar las rondas o cambiar entre foto y QR con una ronda en curso** la cancela sin alerta. Isaac decidió el 26 de diciembre que la ronda termine y, si falta algo, avise. Va en su propio diseño, después de publicar este, porque cambia el mismo reloj. Ahí va también una ronda ya vencida que se cancela porque el guarda entregó el puesto en los 5 minutos de margen: también se pierde sin aviso.
- **Quitar el punto que falta** hace que la ronda quede hecha. Es lo decidido en C118 de `vista-editar-recorridos.md`, y en `audit_log` queda quién lo quitó. Si algún día cambia, se cambia en `private.patrol_round_point_ids`, en un solo lugar.
- El PR 226 (escalera de alertas) no toca ninguna de estas funciones.

## Casos
Todos los de SQL se prueban con una ronda por sitio y con rondas por puesto.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Puntos A, B y C; lee A y B; quitan A; vence: incompleta, 1 de 2, con una sola alerta que dice que falta C y que también leyó A. Con el código de antes sale hecha | `supabase/tests/ronda_completa.sql` |
| C2 | Lee A y B y nadie cambia nada; vence: incompleta, 2 de 3, falta C, igual que hoy | `supabase/tests/ronda_completa.sql` |
| C3 | Lee A y B; quitan C: al vencer queda hecha, 2 de 2, sin alerta, igual que hoy | `supabase/tests/ronda_completa.sql` |
| C4 | Lee A y B; quitan A y agregan D: incompleta, 1 de 3, faltan C y D | `supabase/tests/ronda_completa.sql` |
| C5 | Lee A y B; pasan A a otro puesto: ya no le toca, falta C, incompleta | `supabase/tests/ronda_completa.sql` |
| C6 | Lee A y B; quitan A; lee C antes de vencer: hecha en ese momento, 2 de 2, sin alerta | `supabase/tests/ronda_completa.sql` |
| C7 | Lee A y B; quitan A y lo vuelven a poner: cuenta otra vez, 2 de 3 | `supabase/tests/ronda_completa.sql` |
| C8 | Lee A y quitan todos: "Ronda no hecha" con su alerta. Ni la alerta ni el aviso al guarda dicen "de 0" | `supabase/tests/ronda_completa.sql` |
| C9 | Venció sin puntos, vuelven a poner uno y llega tarde su lectura: no se anota como completa | `supabase/tests/ronda_completa.sql` |
| C10 | Sin señal: las lecturas llegan mientras la ronda espera al teléfono. Si están todas queda hecha, con la hora en que se completó y no la de una lectura repetida. Si quitaron una leída y falta otra, incompleta | `supabase/tests/ronda_completa.sql` |
| C11 | Lecturas que no cuentan (lejos, ubicación falsa, hora vieja, otro puesto) no suman ni salen en "también se leyó" | `supabase/tests/ronda_completa.sql` |
| C12 | Lee A dos veces: cuenta una | `supabase/tests/ronda_completa.sql` |
| C13 | Relevo a media ronda: A lo lee Beto y C lo lee Juan; quitan A. La alerta dice quién leyó cada parte y no culpa a Beto de C | `supabase/tests/ronda_completa.sql` |
| C14 | Completada tarde con la alerta abierta: no se cierra sola, queda "por revisar", igual que hoy | `supabase/tests/ronda_completa.sql` |
| C15 | Supervisor, administrador, guarda y cliente leen el mismo "N de M" que la alerta, en curso y cerrada | `supabase/tests/ronda_completa.sql` |
| C16 | Una ronda cerrada antes de guardarse sus puntos: su "N de M" es el mismo antes y después de quitar un punto | `supabase/tests/ronda_completa.sql` |
| C17 | `public.patrol_history`: el supervisor de otro sitio, el guarda, el cliente, monitoreo y otra empresa reciben "no autorizado"; con el módulo apagado, tampoco. `private.patrol_round_progress` no la puede llamar nadie desde fuera | `supabase/tests/ronda_completa.sql` |
| C18 | La prueba falla si otra función cuenta por su cuenta los puntos leídos de una ronda, o si el reloj o el registro dejan de preguntar a la dueña | `supabase/tests/una_regla_un_dueno.sql` |
| C19 | Las últimas rondas de la pantalla muestran el número que manda el servidor, con zona y sin ella, y si no cargan lo dicen con Reintentar | `test/ronda_completa_test.dart` |
