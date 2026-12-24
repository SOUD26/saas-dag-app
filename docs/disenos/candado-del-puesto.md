# Diseño: pánico sin sitio y candado del puesto (PR 225)

Cubre la migración `20261224193700_panico_sin_sitio_y_guarda_con_puesto.sql`. Lo que se rediseña es el **candado del puesto**. El resto del PR ya pasó por siete revisiones y no cambia: se nombra en "Qué más cambia" porque la misma migración lo toca. Nada de este rediseño cambia quién puede hacer algo, a quién le suena ni quién responde.

## Causa raíz

**Qué pasa.** Dos personas tocan casi a la vez dos cosas del mismo puesto y a una le sale un error técnico ("deadlock detected"). "Cerrar caso" contra "Me voy": 21 de 40 intentos.

**Por qué.** Nace en la base (SQL), por dos razones que se suman:
1. **El candado es más fuerte de lo que hace falta.** Las funciones que cambian quién está en un puesto toman su fila (`site_posts`) con `for update`. Ese modo frena también a quien solo escribe algo que *menciona* al puesto: una línea de bitácora, una alerta, un turno. La base le pide a esa fila nueva una llave compartida del puesto (llave foránea) y esa llave choca con `for update`. "Cerrar caso" toma la alerta y después anota en la bitácora: queda esperando el puesto, mientras quien tiene el puesto espera la alerta.
2. **No hay dueña.** Cada función lo toma por su cuenta (`submit_handover_do`, `rotate_post`, `duty_end`, `post_empty_check`, `save_site`, `site_posts_lock`, `site_posts_try_lock`) y `cover_lock` lo pide en otro modo (`for key share`). Cada arreglo tocó una y abrió el choque en otra.

**Qué más sale de la misma causa.**
- "Recibir" y "Cambiar de puesto" contra "Me voy" y contra "Llegué" en otro sitio: ya fallan en la versión publicada.
- Un SOS del guarda que está en su puesto espera a que termine de guardarse la ficha del sitio. Medido con un guardado de 1,2 s: 885 ms en la versión publicada, 77 ms con este diseño.
- Dar de alta un turno espera a quien está recibiendo el puesto: 958 ms contra 74 ms.

**Lo que no basta, medido con dos conexiones.** Cambiar solo `for update` por `for no key update` quita los choques, pero apaga una espera sin avisar: el `for key share` de `cover_lock` no espera a `for no key update`. "Quitar del sitio", "Apagar el sitio" y "Llegué" entraban con una recepción a medias (85 ms en vez de 935 ms) y quedaba un guarda en un puesto de un sitio que ya no tiene. Una prueba que solo cuenta choques sale verde con ese error.

**Por qué "Me voy" conserva el candado.** Se probó quitárselo. En 800 cruces: 10 errores "duplicate key", porque dos puertas terminan la misma cobertura a la vez. Con el candado del sitio: 0 errores y 0 choques. Lo que chocaba era el modo fuerte, no que "Me voy" pidiera su turno.

## Función dueña de la regla

| Regla | Lo único que la decide |
|---|---|
| **K1.** La fila de un puesto se toma en un solo modo, `for no key update`, y en un solo orden: por sitio y, dentro del sitio, por puesto | `private.posts_lock(puestos, esperar)`, nueva |
| **K2.** El candado de un sitio es el del sitio **y** el de todos sus puestos, en el modo de K1. Nunca uno sin el otro | `private.cover_lock(sitio, esperar)`, que llama a `private.posts_lock` |
| **K3.** Varios sitios: se toma completo el de menor `id` (sitio y sus puestos) y después el siguiente | `private.sites_lock(sitios)`, que llama a `private.cover_lock` |
| **K4.** Qué sitios toma una llegada: el sitio al que llega y el de cada puesto que la persona deja de cubrir | `private.cover_arrive_lock(persona, turno)`, que llama a `private.sites_lock` |
| **K5.** Un reloj no espera por nadie: si algo está tomado, no se queda con nada y lo mira en la siguiente pasada | el dato `esperar = false` de `private.posts_lock` y `private.cover_lock` |
| **K6.** Quien solo escribe *sobre* un puesto (bitácora, alerta, turno, pánico) no toma el puesto | el modo que usa `private.posts_lock`, que lo deja pasar; esas acciones no llaman a ningún candado |

## Orden, acciones y vigilantes

**Orden completo.** Se puede saltar un paso, nunca volver atrás: 1) fila del sitio, solo si se cambia · 2) `cover_lock` · 3) filas de puestos · 4) asignaciones (`guard_sites`, `supervisor_sites`) · 5) `shift_write_lock` y turnos · 6) fila de la alerta. El paso 6 es nuevo en el escrito: "Cerrar caso", "Responder", "Escribir", "Subir" y "Reabrir" toman solo la alerta y nunca piden después un paso anterior.

**Por qué `cover_lock` usa el mismo modo y no `for share`.** `for share` también espera a quien recibe. Con el mismo modo hay uno solo en todo el sistema, nadie tiene que subir de un modo a otro con la fila ya tomada, y sobran las dos funciones que existían para "además tomar los puestos".

**Acciones que toman el sitio o un puesto**, sacadas de la base siguiendo quién llama a quién, no de memoria:

| Qué toma | Acciones |
|---|---|
| Un puesto (K1) | `submit_handover`, `record_handover` (recibir y entregar), `rotate_post` (cambiar de puesto), `duty_close_by_admin` (cerrar turno), y dentro de los relojes, `post_empty_check` |
| Un sitio (K2) | `shift_cover`, `site_cover_open` (mandar a cubrir), `cover_cant_arrive`, `shift_cover_leave` ("Me voy"), `relief_decide`, `record_verification`, `register_verification` (iniciar turno), apagar el sitio (la app escribe `sites`), y desactivar a una persona (la app escribe `profiles`; `deactivate_unit_member`, `unit_move_out`) |
| Uno o varios sitios (K3) | `save_site`, `set_site_guards`, `set_guard_sites`, `set_site_supervisors`, `set_supervisor_sites` |
| Los sitios de una llegada (K4) | `shift_cover_arrive` y los latidos que marcan la llegada solos (`guard_beat`, `guard_beat_ticket`) |
| Sin esperar (K5) | `cover_arrival_tick`, `cover_alert_tick`, `shift_rules_tick`, `relief_tick`, `temp_assign_tick` |

**Por qué no reaparece.** Dos vigilantes automáticos: una prueba falla si alguna función que no sea `private.posts_lock` toma la fila del puesto, en cualquier modo; y la prueba de cruces saca sola de la base la lista de acciones que llegan a un candado y falla si alguna no está entre las que cruza.

### Lo que `private.temp_assign_tick` no puede perder
Otro PR abierto (224) también la reescribe y su migración corre después. Tiene que partir de esta versión. Si falta cualquiera de estos cuatro pasos, o cambia su orden, C120 y C121 se ponen en rojo:
1. `if not private.cover_lock(t.site_id, false) then continue;` antes de tocar nada: sin esperar, y si está ocupado pasa al siguiente.
2. Después, la fila de la asignación con `for update skip locked`; si está tomada, pasa al siguiente.
3. Solo entonces `private.guard_post_held(guarda, sitio)`: a quien tiene el puesto no se le quita el sitio.
4. Solo entonces mira si hay otro envío vigente, y quita la asignación.

## Qué se borra

- `site_posts_lock` y `site_posts_try_lock` (esquema `private`): las creaba este mismo PR y nunca se publicaron. Desaparecen de la migración, porque `private.cover_lock` ya incluye los puestos.
- El `for update` de `site_posts` en `private.submit_handover_do`, `public.rotate_post`, `private.duty_end`, `private.post_empty_check` y `public.save_site`: esas funciones llaman a la dueña.
- El `for key share` de `private.cover_lock`.
- La distinción de `private.cover_arrive_lock` entre "sitio con puestos" y "sitio sin puestos": ya no existe.
- `private.cover_stand_down`, la versión publicada de siete datos: la reemplaza la de ocho, que guarda la causa.
- La frase propia de `public.shift_cover_arrive` para un turno cancelado: la da `private.cover_not_yours`.

## Qué más cambia

**Candado.** `private.cover_arrive_do` y `public.shift_cover_arrive` llaman a `private.cover_arrive_lock` antes de leer quién cubre; `public.shift_cover_leave` llama a `private.cover_lock`.

**Quitar del sitio o apagarlo** (ya revisado; solo cambia que piden el candado por la dueña):
- `private.guard_post_held`: única que dice si alguien cuenta en un puesto de ese sitio.
- `private.cover_end_without_site`: única que termina la cobertura de quien se queda sin el sitio.
- Disparadores `trg_guard_sites_keep_post`, `trg_sites_off_keep_post` y `trg_supervisor_sites_keep_post`, con sus funciones `private.trg_guard_site_keep_post`, `private.trg_site_off_keep_post` y `private.trg_supervisor_site_keep_post`.
- `public.set_site_guards`, `public.set_guard_sites`, `public.set_site_supervisors`, `public.set_supervisor_sites`, `public.set_client_sites`, `public.set_sites_order`, `private.shift_cover_do`, `private.temp_assign_tick`.
- `private.cover_not_yours`: por qué ese turno ya no es de esa persona. `private.cover_what_now`: qué hace ahora. Se suma el turno cancelado, que hoy no dice qué hacer.

**Pánico sin sitio** (ya revisado): `public.trigger_panic`, `private.panic_by_ticket`, `private.panic_create`, `private.panic_site_for`, `private.panic_off_duty`, `private.panic_off_duty_admin_after`, `public.panic_off_duty_mine`, `private.panic_audience`, `private.panic_monitor_hears`, `private.panic_ring`, `private.panic_admin_tick`, `private.panic_help_tick`, `private.panic_case_to_admin`, `private.panic_place`, `private.panic_title`, `private.panic_sms_chain`, `public.panic_lane_info` y la restricción `panic_events_route_ck`. Único cambio desde la última revisión: en `private.panic_ring`, "llegó hasta ahora" sale solo si el SOS ya venía con 2 minutos de atraso **cuando entró**; si entró con segundos de atraso, dice a qué hora lo apretó y que nadie lo ha atendido.

**Fuera de este PR, anotado aparte:** `approve_site`, `return_site` y `site_entry_qr_new` toman la fila del *sitio* con `for update`. Es la misma clase de modo de más, no chocan en la matriz y no tocan puestos. Y `cover_left_check`, que llama el reloj `relief_tick`, espera a que termine de guardarse un "Me voy" o una recepción del mismo puesto (unos 0,7 s en el ensayo, sin errores y con el resultado correcto): ya es así en la versión publicada y no se toca.

## Casos

`candado_del_puesto.sh` es una prueba nueva; las demás existen y se amplían. Los números empiezan en C101 para no confundirse con los que esas pruebas ya usan.

Cada prueba de dos conexiones mira **tres cosas**: que no haya error técnico de ningún tipo ("deadlock detected", "duplicate key" u otro), que la espera ocurra (o no ocurra) y que el resultado sea el correcto. En los casos C101 a C116 la primera acción tarda 1,2 s en guardarse y la segunda llega 0,4 s después. "Espera" es más de 600 ms; "no espera", menos de 300 ms.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C101 | Dos guardas reciben a la vez un puesto de uno: el segundo espera; quedan dos actas, cuenta uno solo y la segunda dice que el turno anterior no entregó. Sin candado ese aviso falta en 40 de 40, así que la prueba nota si desaparece | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C102 | Puesto de dos con un lugar libre y dos guardas lo piden a la vez: nunca cuentan tres; el que entra con el cupo lleno reemplaza y queda avisado | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C103 | Un guarda recibe y la administración le quita el sitio: espera y se rechaza diciendo en qué puesto está. Al revés, recibir espera y se rechaza | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C104 | Un guarda recibe y la administración apaga el sitio: espera y se rechaza. Al revés, recibir espera y se rechaza | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C105 | El relevo recibe y quien venía a cubrir toca "Llegué": espera y lee que ya no está cubriendo, por qué y a quién llamar | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C106 | El relevo recibe y alguien manda a cubrir: espera y decide viendo la recepción | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C107 | El relevo recibe y quien cubría toca "Me voy": espera; la cobertura termina una sola vez | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C108 | El relevo recibe el primer puesto y quien lo cubría marca "Llegué" en otro sitio: espera; la primera cobertura termina una sola vez y la segunda empieza | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C109 | SOS mientras le quitan el sitio al que lo aprieta: se acepta, **no espera** y suena a las mismas personas que sin el cruce | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C110 | SOS mientras apagan el sitio: igual que C109 | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C111 | SOS de quien está en su puesto mientras guardan la ficha del sitio o mientras otro recibe: se acepta y **no espera** | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C112 | Alta de un turno del puesto mientras alguien recibe: se guarda y **no espera** | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C113 | "Cerrar caso" mientras alguien toca "Me voy", marca "Llegué" en otro sitio, recibe, cambia de puesto o apagan el sitio: ningún error, el caso queda cerrado y la otra acción también queda hecha | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C114 | Dos sitios, con los puestos en orden de `id` contrario al de los sitios: una puerta toma los dos sitios y otra los dos puestos. Ningún choque. Ordenando solo por puesto chocan 3 de 3 | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C115 | Dos personas se cambian de sitio a la vez, cada una al sitio de la otra: ningún choque y cada una queda en un solo puesto | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C116 | Un reloj encuentra el puesto o el sitio tomado: no espera, no se queda con ningún candado y lo hace en la siguiente pasada | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C117 | Matriz completa: cada acción contra todas las demás sobre el mismo sitio, con cero errores técnicos de cualquier tipo | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C118 | Una acción nueva que llega a un candado y no está en la lista de la matriz: la prueba falla y dice cuál. Se comprueba con dos acciones falsas | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C119 | Solo `private.posts_lock` toma la fila del puesto, y con el modo y el orden de K1. Se comprueba con una función falsa que la toma por su cuenta | `supabase/tests/una_regla_un_dueno.sql` |
| C120 | `private.temp_assign_tick` conserva los cuatro pasos y su orden | `supabase/tests/una_regla_un_dueno.sql` |
| C121 | Vence el permiso temporal de quien tiene el puesto: no se le quita. Y si en ese instante lo mandan a cubrir otra vez, el reloj lo deja para después y el permiso nuevo queda | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C122 | "Llegué" en un turno que la administración canceló: dice que se canceló, y qué hace y a quién llama ahora | `supabase/tests/sin_sitio_no_hay_cobertura.sql` |
| C123 | SOS que entra con 2, 20 y 45 segundos de atraso y nadie atiende: no dice "llegó hasta ahora". Con más de 2 minutos de atraso, sí | `supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql` |
| C124 | Guarda sin sitio y sin turno aprieta el SOS: se acepta y suena a quien toca, igual que antes de este rediseño | `supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql` |
| C125 | Quitar el sitio o apagarlo con alguien en camino a cubrir: se acepta, la cobertura termina y se le avisa, igual que antes de este rediseño | `supabase/tests/sin_sitio_no_hay_cobertura.sql` |
