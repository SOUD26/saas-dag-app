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

**Cinco lugares más de la misma causa.** Los tres primeros los encontró la primera revisión de este diseño. Los otros dos salieron de sacar de la base la lista completa de funciones (sección "Lista completa"). Los cinco ya fallan en la versión publicada:

| Qué pasa | Por qué | Antes | Con el diseño |
|---|---|---|---|
| Desactivan a una guarda con puestos en dos sitios mientras otro recibe el segundo: "deadlock detected" y la guarda sigue activa | `private.close_duty_on_deactivation` pide el segundo puesto después de cerrar el primero, con la numeración de casos ya tomada | 11 de 15 | 0 de 30 |
| Quien cubría salió hace más de 30 minutos y toca "Me voy" cuando pasa el reloj: "duplicate key" | `private.cover_left_check` termina la cobertura sin candado | 3 de 60 (revisor) | 0 de 60, y el reloj no espera: 8 ms contra 834 ms |
| El SOS espera a que se guarde un QR nuevo, una aprobación o una devolución del sitio | `for update` en la fila del sitio | 829 a 843 ms (revisor) | 16 a 48 ms |
| Un supervisor toca "Visto" en el aviso "El relevo no llegó" cuando otro lo toca, decide, o pasa el reloj: "duplicate key" | `public.relief_ack`, `public.relief_decide` y `private.relief_tick` abren cada una por su cuenta el tramo de quien se quedó, y la primera no pide candado | 3 de 3 órdenes | 0 |
| El administrador cierra el turno de quien se fue sin entregar cuando el reloj libera ese puesto: "deadlock detected", y se pierde la pasada del reloj para todas las empresas | `private.post_release_tick` quita el puesto sin candado, y espera con la numeración de casos tomada | 3 de 3 | 0 de 3 |

**Seis lugares más, de seguir la cadena completa de llamadas** (tercera versión). La segunda revisión encontró el primero; los otros salieron del guion nuevo, que ya no mira función por función sino todo lo que cada una llama:

| Qué pasa | Por qué | Antes | Con el diseño |
|---|---|---|---|
| "Abrir caso" contra "Subir" o "Cerrar caso" da "deadlock detected", y con dos "Abrir caso" a la vez a uno le sale un número de caso que no existe. Sale con acciones reales | `public.alert_open_case` lee la alerta sin tomarla, pide el número y después la escribe | 5 de 60 | 0 de 60, y los dos ven el mismo número |
| El latido que marca la llegada pide el sitio cuando ya tocó el teléfono y la alerta | `private.guard_beat_store` y `private.cover_beat_store` piden el candado tarde | Leído, no salió al cruzar | Lo piden antes de escribir nada |
| "Mandar a cubrir" sin turno pide el turno de escribir turnos después de tocar la alerta | `public.site_cover_open` | Leído, no salió al cruzar | Lo pide junto al candado del sitio |
| Guardar un sitio nuevo escribe sus puestos y guardas sin candado | `public.save_site` solo lo pedía si el sitio ya existía | Leído | El candado va primero, siempre |
| "Llegué" decide si pide el candado según lo que leyó sin tenerlo | `public.shift_cover_arrive` | Leído | Lo pide siempre, menos a quien nunca mandaron: a esa persona le contesta sin hacerla esperar |
| Recibir sin haber tocado "Llegué" se marcaba dentro de una función que también usa el inicio de turno, donde nunca puede pasar | `private.cover_release` | Leído | Pasa a `private.cover_release_from_handover`, igual comportamiento |

**Lo que no basta, medido con dos conexiones.** Cambiar solo `for update` por `for no key update` quita los choques, pero apaga una espera sin avisar: el `for key share` de `cover_lock` no espera a `for no key update`. "Quitar del sitio", "Apagar el sitio" y "Llegué" entraban con una recepción a medias (85 ms en vez de 935 ms) y quedaba un guarda en un puesto de un sitio que ya no tiene. Una prueba que solo cuenta choques sale verde con ese error.

**Por qué "Me voy" conserva el candado.** Se probó quitárselo. En 800 cruces: 10 errores "duplicate key", porque dos puertas terminan la misma cobertura a la vez. Con el candado del sitio: 0 errores y 0 choques. Lo que chocaba era el modo fuerte, no que "Me voy" pidiera su turno. Por la misma razón lo pide ahora el reloj que termina coberturas.

## Función dueña de la regla

| Regla | Lo único que la decide |
|---|---|
| **K1.** La fila de un puesto se toma en un solo modo, `for no key update`, y en un solo orden: por sitio y, dentro del sitio, por puesto | `private.posts_lock(puestos, esperar)`, nueva |
| **K2.** El candado de un sitio es el del sitio **y** el de todos sus puestos, en el modo de K1. Nunca uno sin el otro | `private.cover_lock(sitio, esperar)`, que llama a `private.posts_lock` |
| **K3.** Varios sitios: se toma completo el de menor `id` (sitio y sus puestos) y después el siguiente | `private.sites_lock(sitios)`, que llama a `private.cover_lock` |
| **K4.** Qué sitios toma una llegada: el sitio al que llega y el de cada puesto que la persona deja de cubrir | `private.cover_arrive_lock(persona, turno)`, que llama a `private.sites_lock` |
| **K5.** Un reloj no espera por nadie: si algo está tomado, no se queda con nada y lo mira en la siguiente pasada | el dato `esperar = false` de `private.posts_lock` y `private.cover_lock` |
| **K6.** Quien solo escribe *sobre* un puesto (bitácora, alerta, turno, pánico) no toma el puesto | el modo que usa `private.posts_lock`, que lo deja pasar; esas acciones no llaman a ningún candado |
| **K7.** La fila de un sitio se toma en el mismo modo suave, `for no key update`, y por `id` | `private.site_rows_lock(sitios)`, nueva. Nadie más la toma |
| **K8.** Quien cambia quién tiene un puesto o quién lo cubre lo hace con el candado en la mano: el del sitio para una cobertura, el del puesto para una recepción o un cierre | `private.cover_lock` y `private.posts_lock`; quién cumple y cómo, en "Lista completa" |
| **K9.** El tramo de quien se quedó porque no llegó su relevo se abre en un solo lugar, una sola vez | `private.relief_stay_open(puesto, esperar)`, nueva |
| **K10.** La numeración de casos va después de todo lo demás: con ella tomada nadie se queda esperando un sitio, un puesto ni un turno. **Excepción que sigue abierta:** otra alerta. Ver "Lo que todavía puede chocar" | `private.next_case_no`, la única que la toma; las demás piden todo lo suyo antes |
| **K11.** Quien le pone número a una alerta la toma antes de pedir el número, y quien llega segundo recibe el número verdadero | `public.alert_case_open`, nueva, para el botón. `public.alert_open_case` queda como nombre viejo que la llama, para el APK y la web anteriores, y devuelve solo el número |

## Orden, acciones y vigilantes

**Orden completo.** 1) fila del sitio, solo si se cambia · 2) candado del sitio · 3) filas de sus puestos · 4) turno para escribir turnos (`private.shift_write_lock`) · 5) fila de la alerta · 6) numeración de casos. Se puede saltar un paso. Volver atrás, nunca, **con una sola excepción: el número de caso y otra alerta**, que se explica enseguida. Con varios sitios, los pasos 2 y 3 se hacen completos para el primero y después para el siguiente.

**Las asignaciones ya no son un paso** (`guard_sites`, `supervisor_sites`; eran el 4 de la versión anterior). Solo se escriben con el candado de su sitio en la mano, así que dos personas nunca compiten por la misma fila: el candado ya las puso en fila. No es una suposición: el guion falla si alguna función las escribe sin él.

**La numeración** es una sola para todas las empresas y se retiene hasta guardar: por eso va al final. El SOS no la espera nunca: si está ocupada, nace sin número y se lo pone el segundo tiempo.

### Lo que todavía puede chocar
**El orden único no vale aún para el número de caso.** Hoy el número se pide a mitad de la operación en cuatro lugares, y después la operación puede escribir en **otra** alerta. Eso es volver atrás, del paso 6 al 5. Son 46 funciones, y ya pasa en la versión publicada.

| | |
|---|---|
| Qué toques | "Subir" o "Cerrar caso" **con falta** sobre una alerta, a la vez que otra persona marca "Llegué", o su teléfono la marca solo, en un puesto que tiene **dos alertas abiertas** |
| Cuánto | Dos conexiones, 40 cruces cada pareja. "Subir" contra "Llegué": 7; "Cerrar" contra "Llegué": 5; contra la llegada que marca el teléfono: 2 y 2. Contra las otras 35 acciones y relojes no salió, con 15 a 60 cruces por pareja. Leyendo el código, cualquiera de las 46 puede |
| Qué ve la persona | En 9 de esos 16 choques, quien tocó "Subir" o "Cerrar" vio el error técnico y tiene que tocar otra vez: nada queda a medias. En los otros 7 nadie vio nada: la llegada quedó guardada y la alerta se pone al día con el reloj siguiente, en menos de un minuto |
| ¿Frena un SOS? | No. Con la numeración ocupada 3 segundos, el SOS entró en 0,02 s y sonó. El aviso repetido de "la ayuda no marcó llegada" puede salir 30 segundos más tarde |
| ¿Se pierde un latido? | No. Queda guardado, y el reloj siguiente completa lo que faltó. Si el servidor lo rechaza entero, el teléfono lo repite; esto último está leído en el código de la app, no medido en un teléfono |
| Dónde se arregla | En su propio PR, con una sola función que ponga el número al final de la operación. Aquí queda vigilado: la lista de las 46 la saca el guion y solo puede bajar (C126) |

**Un reloj que recorre varios puestos** sí llega al segundo con la numeración del primero tomada. No choca porque pide el sitio y el puesto sin esperar (K5).

**Por qué `cover_lock` usa el mismo modo y no `for share`.** `for share` también espera a quien recibe. Con el mismo modo hay uno solo en todo el sistema, nadie tiene que subir de un modo a otro con la fila ya tomada, y sobran las dos funciones que existían para "además tomar los puestos".

**Qué puerta toma qué** (la función de cada una está en "Lista completa"):

| Qué toma | Acciones |
|---|---|
| Solo la fila del sitio (K7) | `approve_site`, `return_site`, `site_entry_qr_new`, `set_client_sites`, `set_sites_order` |
| Uno o varios puestos (K1) | `submit_handover`, `record_handover` (recibir y entregar), `rotate_post` (cambiar de puesto), `duty_close_by_admin` (cerrar turno), **desactivar a una persona** (la app escribe `profiles`; `deactivate_unit_member`, `unit_move_out`): todos sus puestos juntos, antes de escribir. En los relojes, `post_empty_check` y `post_release_tick` |
| Un sitio (K2) | `shift_cover`, `site_cover_open` (mandar a cubrir), `cover_cant_arrive`, `shift_cover_leave` ("Me voy"), `relief_ack` ("Visto"), `relief_decide`, `record_verification`, `register_verification` (iniciar turno), apagar el sitio (la app escribe `sites`) |
| Uno o varios sitios (K3) | `save_site`, `set_site_guards`, `set_guard_sites`, `set_site_supervisors`, `set_supervisor_sites` |
| Los sitios de una llegada (K4) | `shift_cover_arrive` y los latidos que marcan la llegada solos (`guard_beat`, `guard_beat_ticket`) |
| Sin esperar (K5) | `cover_arrival_tick`, `cover_alert_tick`, `shift_rules_tick`, `relief_tick`, `temp_assign_tick` |

**Por qué no reaparece.** Cinco vigilantes automáticos. En las dos versiones anteriores una función quedó mal puesta en una lista escrita a mano. Por eso ya nadie clasifica: el guion lee el código.
1. **El guion del orden** (C126): entra por cada puerta (lo que la app puede llamar, los relojes y lo que la app escribe directo), sigue **toda** la cadena de llamadas y de disparadores, y lleva la cuenta de qué está tomado en cada punto. Falla si algo va hacia atrás, si se escribe antes de tener el candado, si un reloj no mira si lo consiguió, si se numera una alerta sin tomarla, o si una función arma su consulta al vuelo y no se puede leer. Escritos a mano hay solo dos datos: el orden y qué candado pide cada tabla.
2. **El espía** (C133): lo que el código no deja saber leyendo, se mide al ejecutar.
3. **Las filas tienen dueña** (C119): solo `private.posts_lock` toma puestos y solo `private.site_rows_lock` toma sitios, y ninguna función toma con `for update` un sitio, un puesto, una persona o una empresa, que es lo que frena al SOS.
4. **La matriz** (C117, C118): saca sola las acciones que llegan a un candado y falla si no cruza alguna. Corrida con este diseño en una base local: 45 acciones, 1.227 parejas, 8.620 cruces, ningún choque de candados. Incluye 11 parejas entre las acciones de un caso con la alerta todavía sin número; las que cruzan el número de caso con otra alerta son la excepción de arriba y se miden aparte.
5. **El SOS contra todas** (C129): cada acción de la matriz y cada reloj programado, con el SOS encima. Si espera, rojo.

**Qué se comprueba leyendo y qué al ejecutar.** Corrido sobre las 764 funciones de la base con este diseño puesto:

| | Cómo | Resultado |
|---|---|---|
| Volver a un paso anterior; pedir dos veces el mismo paso fuera de su dueña | Leyendo | 0 |
| Escribir un puesto, una cobertura o una asignación antes de tener su candado | Leyendo | 0 |
| Numerar una alerta sin haberla tomado | Leyendo | 0 |
| Un reloj que no mira si consiguió el candado; una función que no se puede leer | Leyendo | 0 |
| Pedir un candado que **quizá** ya se tiene: depende de qué fila es (por ejemplo, si el segundo sitio es el mismo que el primero) o de una condición con datos | Al ejecutar: el guion lista esos caminos y el espía tiene que haber recorrido todos | 60 caminos, 60 recorridos, 0 hacia atrás, 0 sin candado |
| Tocar otra alerta después de numerar | Leyendo; es la excepción de arriba | 46 funciones, en una lista que solo baja |

**Cambios falsos que detecta el guion**, los cuatro de la segunda revisión y cinco más: una función nueva que escribe una cobertura; una que escribe una asignación; una nueva que llama a otra que hereda el candado; una de la lista que lo pide después de escribir; puestos tomados de uno en uno; numerar sin tomar la alerta; puesto y después sitio; un reloj que no mira si lo consiguió; una consulta armada al vuelo. **Los del espía:** sitios al revés, asignación sin candado dentro de una consulta armada al vuelo, puesto y después sitio, numeración y después puesto. Y una operación correcta, para comprobar que no acusa por gusto.

### Lo que `private.temp_assign_tick` no puede perder
Otro PR abierto (224) también la reescribe y su migración corre después. Tiene que partir de esta versión. Si falta cualquiera de estos cuatro pasos, o cambia su orden, C120 y C121 se ponen en rojo:
1. `if not private.cover_lock(t.site_id, false) then continue;` antes de tocar nada: sin esperar, y si está ocupado pasa al siguiente.
2. Después, la fila de la asignación con `for update skip locked`; si está tomada, pasa al siguiente.
3. Solo entonces `private.guard_post_held(guarda, sitio)`: a quien tiene el puesto no se le quita el sitio.
4. Solo entonces mira si hay otro envío vigente, y quita la asignación.

## Lista completa: quién toma o cambia sitios, puestos, coberturas y asignaciones

Es una guía para leer, **no la prueba**: la prueba es el guion de C126, que lee el código y no esta tabla. Aquí está quién escribe `sites`, `site_posts`, `guard_sites`, `supervisor_sites`, `guard_temp_assignments`, `shifts`, `shift_events`, `shift_coverages`, `shift_cover_eta`, `cover_presence`, `post_handovers` y `post_holder_ends`, quién toma filas de esas tablas y quién llama a una dueña de candado. Son **72 funciones** con este diseño puesto.

**¿Hace esperar al SOS?** Ninguna, y está medido: 65 acciones y relojes contra cuatro personas que aprietan el SOS; siempre se acepta, entre 16 y 77 ms. Repetido con esta tercera versión: 45 acciones y relojes, entre 16 y 55 ms. Lo garantizan tres cosas: nadie toma `for update` un sitio, un puesto, una persona o una empresa (K1, K7); el candado del sitio no lo pide el SOS; y la numeración la pide sin esperar (K10).

Los números son los pasos del orden: 1 sitio, 2 candado del sitio, 3 puestos, 4 turnos, 5 alerta, 6 numeración. Quien crea o toca una alerta llega después a 5 y 6.

**Dueñas de un candado**

| Función | Qué toma | Paso | ¿Espera? |
|---|---|---|---|
| `private.site_rows_lock` | La fila de uno o varios sitios, por `id` | 1 | Sí, a quien toca el mismo sitio |
| `private.cover_lock` | El candado del sitio y después todos sus puestos | 2 y 3 | Sí; los relojes no |
| `private.sites_lock` | Lo mismo, sitio por sitio, por `id` | 2 y 3 | Sí |
| `private.cover_arrive_lock` | Los sitios que toca una llegada, juntos (llama a `private.sites_lock`) | 2 y 3 | Sí |
| `private.posts_lock` | La fila de uno o varios puestos, por sitio y por `id` | 3 | Sí; los relojes no |
| `private.shift_write_lock` | Los turnos de la empresa | 4 | Sí |
| `private.next_case_no` | La numeración de casos | 6 | Sí; el SOS no |
| `private.relief_stay_open` | Pide `private.cover_lock` y abre el tramo de quien se quedó | 2 y 3 | Sí; el reloj no |

**Piden su candado antes de escribir, y esperan su turno**

| Función | Qué hace | Tablas que escribe | Candado y orden |
|---|---|---|---|
| `private.close_duty_on_deactivation` | Cierra los puestos de quien desactivan | Nada directo | 3, todos los suyos juntos, antes de cerrar el primero |
| `private.cover_alert_sync` | Crea o corrige el aviso "En camino" | Nada directo | 2 y 3, y después la alerta |
| `private.cover_arrive_do` | Marca la llegada | `cover_presence` | 2 y 3 de todos los sitios que toca |
| `private.cover_keep` | Recupera la cobertura de una llegada atrasada | `shift_events`, `shifts` | 2 y 3, después 4 |
| `private.duty_end` | Cierra un turno y libera el puesto | `post_holder_ends`, `shift_coverages` | 3 |
| `private.register_verification_do` | Inicia turno | Nada directo | 2 y 3, solo al iniciar turno |
| `private.shift_cover_do` | Manda a cubrir o cambia a quien va | `shift_coverages`, `shifts` | 2 y 3, después 4 |
| `private.submit_handover_do` | Recibe o entrega el puesto | `post_handovers` | 3 |
| `private.trg_guard_site_keep_post` | No deja quitar el sitio a quien tiene un puesto | Nada directo | 2 y 3; ya los tomó quien escribe |
| `private.trg_site_off_keep_post` | No deja apagar un sitio con alguien en un puesto | Nada directo | 2 y 3, con la fila del sitio (paso 1) ya tomada |
| `private.trg_supervisor_site_keep_post` | Lo mismo para el supervisor | Nada directo | 2 y 3; ya los tomó quien escribe |
| `private.trg_shift_write_lock` | Alta o cambio de un turno | Nada directo | 4 |
| `public.cover_cant_arrive` | "No puedo llegar" | Nada directo | 2 y 3 |
| `public.relief_ack` | "Visto" en "El relevo no llegó" | `shift_coverages` | 2 y 3, por `private.relief_stay_open` |
| `public.relief_decide` | Decide qué hacer con quien se quedó | `shift_coverages` | 2 y 3, después 4 |
| `public.rotate_post` | Cambia de puesto | Nada directo | 3, los dos puestos juntos |
| `public.save_site` | Guarda la ficha del sitio, sus puestos, guardas y supervisores | `guard_sites`, `site_posts`, `sites`, `supervisor_sites` | 1, 2 y 3, siempre y antes de todo, también si el sitio es nuevo |
| `public.set_guard_sites` | Sitios de un guarda | `guard_sites` | 2 y 3 de cada sitio, antes de escribir |
| `public.set_site_guards` | Guardas de un sitio | `guard_sites` | 2 y 3, antes de escribir |
| `public.set_site_supervisors` | Supervisores de un sitio | `supervisor_sites` | 2 y 3, antes de escribir |
| `public.set_supervisor_sites` | Sitios de un supervisor | `supervisor_sites` | 2 y 3 de cada sitio, antes de escribir |
| `public.shift_cover_arrive` | "Llegué" | Nada directo | 2 y 3 de todos los sitios que toca, después 4. A quien nunca mandaron se le contesta antes, sin candado |
| `public.shift_cover_leave` | "Me voy" | Nada directo | 2 y 3 |
| `public.site_cover_open` | Manda a alguien a un puesto sin turno | `shifts` | 2 y 3, después 4 |
| `private.guard_beat_store`, `private.cover_beat_store` | Guardan el latido. Si la persona va en camino a un puesto, puede marcar su llegada | La última ubicación | 2 y 3 de los sitios a los que va, antes de escribir. Si no va a ninguno, nada |

**Relojes: lo piden sin esperar.** Si está ocupado, queda para la siguiente pasada

| Función | Qué hace | Tablas que escribe | Candado |
|---|---|---|---|
| `private.cover_alert_tick` | Pone al día los avisos "En camino" | Nada directo | 2 y 3 |
| `private.cover_arrival_tick` | Pone al día a quien iba a cubrir | Nada directo | 2 y 3 |
| `private.cover_left_check` | Termina la cobertura de quien salió hace 30 minutos | Nada directo | 2 y 3 |
| `private.post_empty_check` | Avisa el puesto sin guarda | Nada directo | 3 |
| `private.relief_tick` | Avisa "El relevo no llegó" y abre el tramo de quien se quedó | Nada directo | 2 y 3, por `private.relief_stay_open` |
| `private.post_release_tick` | Libera el puesto de quien se fue sin entregar | `post_holder_ends` | 3 |
| `private.temp_assign_tick` | Retira los permisos temporales vencidos | `guard_sites`, `guard_temp_assignments` | 2 y 3 |
| `private.panic_finish` | Segundo tiempo del SOS: le pone número | Nada directo | 6 |

**Escriben con el candado que ya tomó quien las llama.** C126 falla si las llama alguien que no está aquí

| Función | Qué hace | Tablas que escribe | Candado heredado | La llama |
|---|---|---|---|---|
| `private.cover_leave` | Termina la cobertura | `shift_coverages`, `shifts` | 2 y 3 | `cover_arrive_do`, `cover_left_check`, `shift_cover_leave` |
| `private.cover_stand_down` | Le retira la cobertura a quien iba o estaba | `shift_coverages`, `shift_events`, `shifts` | 2 y 3 | `cover_cant_arrive`, `cover_end_without_site`, `cover_release` |
| `private.cover_release` | Suelta a quien cubría cuando otro recibe o inicia turno | `shift_events`, `shifts` | 2 y 3 si inicia turno; 3 si recibe | `cover_release_from_handover`, `cover_release_from_verification` |
| `private.cover_end_without_site` | Termina la cobertura de quien se queda sin el sitio | Nada directo | 2 y 3 | `trg_guard_site_keep_post`, `trg_site_off_keep_post`, `trg_supervisor_site_keep_post` |
| `private.cover_release_from_handover` | Al recibir: si iba a cubrir ese puesto y no tocó "Llegué", recibirlo es su llegada; y suelta a quien cubría | Nada directo | 3 (nace de guardar la entrega) | disparador en `post_handovers` |
| `private.cover_release_from_verification` | Al iniciar turno, suelta a quien cubría | Nada directo | 2 y 3 | disparador en `shift_verifications` |
| `private.cover_link` | Anota la hora estimada de llegada | `shift_cover_eta` | 2 y 3 | `shift_cover_do` |
| `private.cover_temp_assign` | Crea el permiso temporal de quien mandan | `guard_sites`, `guard_temp_assignments` | 2 y 3 (nace del evento "covered", que solo escribe `private.shift_cover_do`) | disparador `trg_cover_temp_assign` en `shift_events` |
| `private.guard_site_put` | Escribe la asignación de un guarda | `guard_sites` | 2 y 3 | `set_guard_sites`, `set_site_guards` |
| `private.handover_displace` | Saca del puesto a quien desplaza el que recibe | `post_holder_ends` | 3 (nace de guardar la entrega) | disparador `trg_handover_displace` en `post_handovers` |
| `private.relief_close` | Cierra el tramo de quien se quedó | `shift_coverages` | 3 (nace de guardar la entrega) | disparador `trg_relief_close` en `post_handovers` |
| `private.shift_apply` | Escribe la historia del turno | `shift_events` | Los de una cobertura, 2 y 3. Llegada, atraso y reloj del teléfono no cambian quién tiene el puesto: ninguno | `cover_arrive_do`, `cover_leave`, `duty_end`, `flag_clock_arrivals`, `mark_arrival`, `mark_late_seen`, `record_handover`, `record_verification`, `shift_clock_review`, `shift_cover_arrive`, `shift_cover_do`, `shift_events_from_alert`, `shift_events_from_handover`, `shift_events_from_verification` |

**Solo la fila del sitio (paso 1).** No cambian quién tiene un puesto ni quién lo cubre

- Miran la fila antes de escribirla, con `private.site_rows_lock`: `public.approve_site`, `public.return_site`, `public.site_entry_qr_new`, `public.set_client_sites`, `public.set_sites_order`.
- Escriben un ajuste del sitio de una vez, sin mirar antes: `public.save_site_survey`, `public.set_site_entry_mode`, `public.set_site_mode`, `public.set_site_phones_policy`, `public.set_site_photo_retention`, `public.set_site_region`, `public.set_site_vehicle_doc_rule`, `public.set_workers_curfew`.

**La alerta y la numeración (pasos 5 y 6):** `public.alert_case_open` toma la alerta y después pide el número. `private.alert_assign_case_no`, `private.alert_becomes_case` y `private.consequence_gives_case_no` son disparadores: la alerta ya está tomada, o está naciendo, cuando piden el número.

**Ningún candado, y no lo necesita:** `private.cover_presence_set` guarda la última ubicación de quien cubre, una fila por persona.

**Lo que la app escribe directo, sin función:** `sites.active` (apagar: paso 1, y el disparador pide 2 y 3), `profiles.active` (desactivar: el disparador pide 3) y altas o cambios en `shifts` (el disparador pide 4).

## Qué se borra

- `site_posts_lock` y `site_posts_try_lock` (esquema `private`): las creaba este mismo PR y nunca se publicaron. Desaparecen de la migración, porque `private.cover_lock` ya incluye los puestos.
- El `for update` de `site_posts` en `private.submit_handover_do`, `public.rotate_post`, `private.duty_end`, `private.post_empty_check` y `public.save_site`: esas funciones llaman a la dueña.
- El `for update` de `sites` en `public.approve_site`, `public.return_site` y `public.site_entry_qr_new`, y la toma propia de esa fila en `public.save_site`, `public.set_client_sites` y `public.set_sites_order`: las seis llaman a la dueña.
- Las tres copias de "abrir el tramo de quien se quedó": en `public.relief_ack`, `public.relief_decide` y `private.relief_tick`. Queda `private.relief_stay_open`.
- El `for key share` de `private.cover_lock`, y con él la comprobación de `una_regla_un_dueno.sql` que exigía ese texto (la reemplaza C119).
- La distinción de `private.cover_arrive_lock` entre "sitio con puestos" y "sitio sin puestos": ya no existe.
- `private.cover_stand_down`, la versión publicada de siete datos: la reemplaza la de ocho, que guarda la causa.
- La frase propia de `public.shift_cover_arrive` para un turno cancelado: la da `private.cover_not_yours`.

- El cuerpo de `public.alert_open_case`: queda de una línea y llama a `public.alert_case_open`.
- Los textos sueltos "no hay relevo pendiente en este puesto" (dos copias), "guarda no asignado a este sitio" (dos copias) y "este sitio no está por aprobar" (dos copias): cada uno pasa a una función que explica qué pasó y qué sigue.

## Qué más cambia

**Candado.** `private.cover_arrive_do` y `public.shift_cover_arrive` llaman a `private.cover_arrive_lock` antes de leer quién cubre; `public.shift_cover_leave` llama a `private.cover_lock`. `private.close_duty_on_deactivation` pide todos sus puestos con una sola llamada a `private.posts_lock` antes de cerrar el primero. `private.cover_left_check` no hace nada si nadie salió hace más de 30 minutos; si alguien salió, pide `private.cover_lock(sitio, false)` y vuelve a mirar. `private.post_release_tick` pide `private.posts_lock(puesto, false)` y vuelve a mirar antes de quitarle el puesto a alguien. `private.relief_tick` abre el tramo por su dueña; si el sitio está ocupado, ese puesto entero queda para la siguiente pasada (54 segundos), también el aviso "El relevo no llegó": lo más probable es que el relevo esté recibiendo en ese instante.

**De la tercera versión.** `private.cover_arrive_lock` acepta "sin turno" (el latido): toma los sitios a los que la persona va, y nada si no va a ninguno; la llaman `private.guard_beat_store` y `private.cover_beat_store` antes de escribir. `public.site_cover_open` pide `private.shift_write_lock` junto al candado del sitio. `public.save_site` decide el `id` del sitio nuevo primero y toma el candado siempre. `private.cover_release_from_handover` recibe de `private.cover_release` el paso "recibirlo es su llegada". `public.alert_case_open` es nueva, devuelve el número, si ya estaba abierto y el mensaje; la pantalla del caso (`lib/screens/sites/case_panel.dart`) la llama y muestra ese mensaje. Tres funciones nuevas solo dan textos: `private.relief_gone` (para `public.relief_ack` y `public.relief_decide`), `private.site_not_yours` (para `private.submit_handover_do` y `private.register_verification_do`) y `private.site_review_gone` (para `public.approve_site` y `public.return_site`).

**Pruebas que cambian de texto.** `supabase/tests/dos_conexiones/recibir_y_quitar_del_sitio.sh` busca "guarda no asignado a este sitio": pasa al texto nuevo. El caso S19d de `supabase/tests/turno_doble_y_supervisor_cubre.sql` espera la frase vieja del turno cancelado: pasa a la de "Textos exactos". R10 de `una_regla_un_dueno.sql` la reemplaza C119. Con este diseño puesto en una base local, las otras 22 pruebas de sitios, turnos, coberturas y pánico que corrí siguen en verde.

**Documentos que se corrigen en el mismo cambio.** `docs/modulos-y-turnos.md` y `contrato-turnos.md`: el orden (con la alerta y la numeración, sin las asignaciones, y con su excepción), la tabla de puertas ("Visto", desactivar, liberar), los nombres (`private.site_posts_lock` ya no existe) y la línea del reloj que nombra `for key share nowait`. `docs/alertas-y-panico.md`: la línea de "Dos toques a la vez".

**Quitar del sitio o apagarlo** (ya revisado; solo cambia que piden el candado por la dueña):
- `private.guard_post_held`: única que dice si alguien cuenta en un puesto de ese sitio.
- `private.cover_end_without_site`: única que termina la cobertura de quien se queda sin el sitio.
- Disparadores `trg_guard_sites_keep_post`, `trg_sites_off_keep_post` y `trg_supervisor_sites_keep_post`, con sus funciones `private.trg_guard_site_keep_post`, `private.trg_site_off_keep_post` y `private.trg_supervisor_site_keep_post`.
- `public.set_site_guards`, `public.set_guard_sites`, `public.set_site_supervisors`, `public.set_supervisor_sites`, `public.set_client_sites`, `public.set_sites_order`, `private.shift_cover_do`, `private.temp_assign_tick`.
- La tabla `public.shift_events` gana `end_cause`: por qué terminó una cobertura (solo "sin_sitio"). La escribe `private.cover_stand_down`.
- `private.cover_not_yours`: por qué ese turno ya no es de esa persona. `private.cover_what_now`: qué hace ahora. Se suma el turno cancelado, que hoy no dice qué hacer.

**Pánico sin sitio** (ya revisado): `public.trigger_panic`, `private.panic_by_ticket`, `private.panic_create`, `private.panic_site_for`, `private.panic_off_duty`, `private.panic_off_duty_admin_after`, `public.panic_off_duty_mine`, `private.panic_audience`, `private.panic_monitor_hears`, `private.panic_ring`, `private.panic_admin_tick`, `private.panic_help_tick`, `private.panic_case_to_admin`, `private.panic_place`, `private.panic_title`, `private.panic_sms_chain`, `public.panic_lane_info` y la restricción `panic_events_route_ck`. La tabla `public.panic_events` gana dos horas: `supervisors_at` (cuándo le sonó a los supervisores) y `reopened_at` (desde cuándo está otra vez sin nadie que atienda). Único cambio desde la última revisión: en `private.panic_ring`, "llegó hasta ahora" sale solo si el SOS ya venía con 2 minutos de atraso **cuando entró**; si entró con segundos de atraso, dice a qué hora lo apretó y que nadie lo ha atendido.

**Fuera de este PR, anotado aparte:**
- **El número de caso al final.** Lo de "Lo que todavía puede chocar". Va en su propio PR, junto con el del informe del guarda sin número, porque es la misma regla: quién da el número y cuándo. Una versión anterior de este documento decía que con acciones reales no salía: era falso. La prueba no lo veía porque las alertas del montaje ya nacían con número.
- **Desactivar a alguien en el mismo segundo en que recibe un puesto.** Ejemplo: Ana tiene Garita en Portal. La administración la desactiva y, en ese mismo segundo, Ana recibe Caseta en Norte. Su cuenta queda desactivada y ella sigue contando en Caseta: el sistema cree que hay alguien ahí. Ya pasa en la versión publicada y no da error técnico. Se corrige cerrándole el puesto desde Norte.
- **Escritura directa de `guard_sites` y `supervisor_sites`.** La base se la permite al administrador; la app no la usa. Ya está anotado en el PR con su prueba.

### Textos exactos de los mensajes que cambian

**"Llegué" en un turno que la administración canceló.** Ejemplo con el puesto Garita del sitio Portal. Todos leen: "Usted no está cubriendo este turno. La administración canceló el turno de Garita, Portal: ya no hay que cubrirlo." Y después, según quién sea:

| Rol | Sigue |
|---|---|
| Guarda | "Llame a su supervisor para recibir nuevas instrucciones." |
| Supervisor | "Si el puesto necesita guarda, tóquelo en la alerta con "Voy a cubrir" o llame a la administración." |
| Administrador | "Si el puesto necesita guarda, mande a alguien desde la alerta." |

**Aviso del SOS que nadie ha atendido.** Lo reciben los mismos de hoy; cambia solo la frase:

| Cuándo | Texto |
|---|---|
| El SOS entró con 2 minutos o más de atraso | "Lo apretó a las 22:10 y llegó hasta ahora. Abra la app." |
| Entró con menos de 2 minutos de atraso | "Lo apretó a las 22:10 y nadie lo ha atendido. Abra la app." |
| Entró sin atraso | "Nadie lo atendió en 2 minutos. Abra la app." |

**"Abrir caso" cuando otra persona lo abrió primero.** Lo ven administrador, supervisor y monitoreo:

| Cuándo | Texto |
|---|---|
| Lo abrió quien toca | "Se abrió el caso #12." |
| Ya lo abrió otra persona | "El caso #12 ya estaba abierto: lo abrió Sahir a las 14:05. No se creó otro: siga en este mismo caso." |
| Nació con número | "El caso #12 ya estaba abierto: lo abrió el sistema. No se creó otro: siga en este mismo caso." |

**"Visto" o la decisión sobre "El relevo no llegó", cuando ya no hay nada pendiente.** Lo ven supervisor y administrador. Hoy leen "no hay relevo pendiente en este puesto":

| Cuándo | Texto |
|---|---|
| El relevo ya recibió | "Luis ya recibió Garita. No tiene que hacer nada más." |
| Se cerró y no quedó nadie | "El relevo de Garita ya se cerró y en este momento nadie tiene el puesto. Mire la alerta de ese puesto para mandar a alguien." |

**"Recibir" o iniciar turno en un sitio que ya no es suyo.** Lo ve el guarda. Hoy lee "guarda no asignado a este sitio":

| Cuándo | Texto |
|---|---|
| Apagaron el sitio | "El sitio Portal fue desactivado. Llame a su supervisor para recibir nuevas instrucciones." |
| Le quitaron el sitio | "Usted ya no tiene asignado el sitio Portal. Llame a su supervisor para recibir nuevas instrucciones." |
| Nunca fue suyo | "Este sitio no está entre los suyos. Llame a su supervisor para recibir nuevas instrucciones." |

**Aprobar o devolver un sitio que otro administrador ya resolvió.** Hoy lee "este sitio no está por aprobar":

| Cuándo | Texto |
|---|---|
| Ya lo aprobaron | "Portal ya fue aprobado por Josefa. No tiene que hacer nada más." |
| Ya lo devolvieron | "Portal ya se le devolvió al supervisor para que lo corrija. Le saldrá aquí otra vez cuando lo envíe." |
| Es un borrador | "Portal todavía es un borrador: el supervisor no lo ha enviado. Le saldrá aquí cuando lo envíe." |

## Casos

`candado_del_puesto.sh`, `sos_nunca_espera.sh`, `orden_de_candados.sh`, `abrir_caso_a_la_vez.sh` y `mensajes_de_rechazo.sql` son pruebas nuevas; las demás existen y se amplían. Los números empiezan en C101 para no confundirse con los que esas pruebas ya usan.

Cada prueba de dos conexiones mira **tres cosas**: que no haya error técnico de ningún tipo ("deadlock detected", "duplicate key" u otro), que la espera ocurra (o no ocurra) y que el resultado sea el correcto. En los casos C101 a C116, C127, C128, C130 y C131 la primera acción tarda 1,2 s en guardarse y la segunda llega 0,4 s después. "Espera" es más de 600 ms; "no espera", menos de 300 ms.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C101 | Dos guardas reciben a la vez un puesto de uno: el segundo espera; quedan dos actas, cuenta uno solo y la segunda dice que el turno anterior no entregó. Sin candado ese aviso falta en 40 de 40, así que la prueba nota si desaparece | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C102 | Cubre lo que la base todavía permite, no una regla nueva: la decisión del 24 dic es "un puesto, un guarda" y la aplica el PR 224. Puesto de dos con un lugar libre y dos guardas lo piden a la vez: nunca cuentan tres; el que entra con el cupo lleno reemplaza y queda avisado | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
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
| C117 | Matriz completa: cada acción contra todas las demás sobre el mismo sitio, con cero errores técnicos de cualquier tipo. "Alta de turno" contra sí misma usa dos guardas distintos (con el mismo, la base rechaza bien el segundo). Antes de cruzar, cada acción sola tiene que quedar hecha: una puerta que la base rechaza no cuenta como probada | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C118 | Una acción nueva que llega a un candado y no está en la lista de la matriz: la prueba falla y dice cuál. Se comprueba con dos acciones falsas. El montaje incluye a una guarda con puestos en dos sitios, a quien cubría y salió hace 40 minutos, a quien se quedó sin relevo y a quien se fue sin entregar | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C119 | Solo `private.posts_lock` toma la fila del puesto y solo `private.site_rows_lock` la del sitio, con el modo y el orden de K1 y K7. Ninguna función toma con `for update` un sitio, un puesto, una persona o una empresa. Se comprueba con una función falsa por cada cosa | `supabase/tests/una_regla_un_dueno.sql` |
| C120 | `private.temp_assign_tick` conserva los cuatro pasos y su orden | `supabase/tests/una_regla_un_dueno.sql` |
| C121 | Vence el permiso temporal de quien tiene el puesto: no se le quita. Y si en ese instante lo mandan a cubrir otra vez, el reloj lo deja para después y el permiso nuevo queda | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C122 | "Llegué" en un turno que la administración canceló: guarda, supervisor y administrador leen, palabra por palabra, el texto de "Textos exactos" | `supabase/tests/sin_sitio_no_hay_cobertura.sql` |
| C123 | SOS que entra con 2, 20 y 45 segundos de atraso y nadie atiende: lee "Lo apretó a las … y nadie lo ha atendido. Abra la app.". Con 2 minutos o más, "… y llegó hasta ahora. Abra la app."; sin atraso, "Nadie lo atendió en 2 minutos. Abra la app." | `supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql` |
| C124 | Guarda sin sitio y sin turno aprieta el SOS: se acepta y suena a quien toca, igual que antes de este rediseño | `supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql` |
| C125 | Quitar el sitio o apagarlo con alguien en camino a cubrir: se acepta, la cobertura termina y se le avisa, igual que antes de este rediseño | `supabase/tests/sin_sitio_no_hay_cobertura.sql` |
| C126 | El guion del orden lee todas las funciones y no encuentra nada hacia atrás, sin candado, sin mirar si lo consiguió, numerado sin tomar la alerta ni imposible de leer. Los nueve cambios falsos salen en rojo, cada uno con su causa. La lista de funciones con el número a mitad de la operación la saca el guion: rojo si entra una y rojo si una sale y nadie la quitó de la lista | `supabase/tests/dos_conexiones/orden_de_candados.sh` |
| C127 | Desactivan a una guarda con puestos en dos sitios mientras otro recibe en el primero o en el segundo, con los puestos en orden contrario al de los sitios: ningún error, la guarda queda sin los dos puestos y el otro queda con el suyo | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C128 | Quien cubría salió hace más de 30 minutos y toca "Me voy", o el relevo recibe, a la vez que el reloj, en los dos órdenes: ningún error, la cobertura termina una sola vez y el reloj no espera | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C129 | SOS de cuatro personas (guarda en su puesto, guarda sin recibir, guarda sin sitio y supervisor) mientras se guarda cada una de las acciones de la matriz y cada reloj programado: se acepta y **no espera**. Las acciones y los relojes salen de la base, así que uno nuevo entra solo o la prueba falla | `supabase/tests/dos_conexiones/sos_nunca_espera.sh` |
| C130 | "Visto" a la vez que otro "Visto", que la decisión del supervisor y que el reloj, en los dos órdenes: ningún error, un solo tramo abierto y la segunda persona lee que ya está visto | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C131 | El reloj libera el puesto de quien se fue sin entregar mientras el administrador le cierra el turno, con la numeración de casos ya tomada por el reloj: ningún error, un solo cierre y el reloj termina su pasada | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C132 | El supervisor que cubre reporta su ubicación mientras marca "Llegué" en otro sitio o toca "Me voy": ningún error y queda en un solo puesto | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C133 | El espía, en una copia de la base: anota cada candado que toma cada acción de la matriz, cada reloj y seis situaciones raras. Tiene que haber recorrido todos los caminos que el guion no pudo decidir leyendo; si falta uno, rojo y dice cuál. Ninguno va hacia atrás ni escribe sin candado. Cuatro cambios falsos salen en rojo y una operación correcta no | `supabase/tests/dos_conexiones/orden_de_candados.sh` |
| C134 | "Abrir caso" contra "Abrir caso", "Subir", "Cerrar caso", "Responder", "Escribir" y "Reabrir", con la alerta sin número: ningún error técnico, un solo número, y las dos personas leen el mismo, el que quedó guardado | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C135 | "Abrir caso" por segunda vez: no crea otro número y dice quién lo abrió y a qué hora, o que lo abrió el sistema. Con el nombre viejo, `public.alert_open_case`, sale solo el número | `supabase/tests/mensajes_de_rechazo.sql` |
| C136 | Los textos de "Textos exactos" de "Visto", la decisión, "Recibir", iniciar turno, aprobar y devolver, palabra por palabra y para cada rol | `supabase/tests/mensajes_de_rechazo.sql` |
| C137 | Un latido marca la llegada mientras el relevo recibe, mandan a otra persona o apagan el sitio: ningún error, el latido queda guardado y la persona queda en un solo puesto o en ninguno | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C138 | Guardar un sitio nuevo con sus puestos y guardas: queda completo. Al guardar dos sitios nuevos a la vez, ninguno espera al otro | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C139 | A quien nunca mandaron a cubrir un turno, "Llegué" le contesta sin esperar aunque alguien esté recibiendo ese puesto | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C140 | SOS con la numeración de casos ocupada 3 segundos: entra en menos de 300 ms, suena, y el número llega con el reloj. Latido con la misma ocupación: queda guardado | `supabase/tests/dos_conexiones/sos_nunca_espera.sh` |
