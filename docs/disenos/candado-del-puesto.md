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
| **K10.** La numeración de casos es el último candado: con ella tomada nadie se queda esperando un sitio, un puesto, una asignación ni un turno | `private.next_case_no`, la única que la toma; las demás piden todo lo suyo antes |

## Orden, acciones y vigilantes

**Orden completo.** Se puede saltar un paso, nunca volver atrás: 1) fila del sitio, solo si se cambia · 2) `cover_lock` · 3) filas de puestos · 4) asignaciones (`guard_sites`, `supervisor_sites`) · 5) `shift_write_lock` y turnos · 6) fila de la alerta · 7) numeración de casos. Los pasos 6 y 7 son nuevos en el escrito. "Cerrar caso", "Responder", "Escribir", "Subir" y "Reabrir" toman solo la alerta y la numeración, y nunca piden después un paso anterior. La numeración es una sola para todas las empresas y se retiene hasta guardar: por eso va al final. El SOS no la espera nunca: si está ocupada, nace sin número y se lo pone el segundo tiempo.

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

**Por qué no reaparece.** Cuatro vigilantes automáticos. Los cuatro le preguntan a la base, no a una lista escrita a mano:
1. **La lista completa** (C126): toda función que toma o cambia un sitio, un puesto, una cobertura o una asignación tiene que estar en la lista, con su candado y con quién la llama. Una función nueva, una escritura nueva en una vieja, o alguien nuevo que llame a una que hereda el candado, sale en rojo.
2. **Las filas tienen dueña** (C119): solo `private.posts_lock` toma puestos y solo `private.site_rows_lock` toma sitios, y ninguna función toma con `for update` un sitio, un puesto, una persona o una empresa, que es lo que frena al SOS.
3. **La matriz** (C117, C118): saca sola las acciones que llegan a un candado y falla si no cruza alguna. Corrida con este diseño en una base local: 44 acciones, 1.167 parejas, ningún choque de candados.
4. **El SOS contra todas** (C129): cada acción de la matriz y cada reloj programado, con el SOS encima. Si espera, rojo.

### Lo que `private.temp_assign_tick` no puede perder
Otro PR abierto (224) también la reescribe y su migración corre después. Tiene que partir de esta versión. Si falta cualquiera de estos cuatro pasos, o cambia su orden, C120 y C121 se ponen en rojo:
1. `if not private.cover_lock(t.site_id, false) then continue;` antes de tocar nada: sin esperar, y si está ocupado pasa al siguiente.
2. Después, la fila de la asignación con `for update skip locked`; si está tomada, pasa al siguiente.
3. Solo entonces `private.guard_post_held(guarda, sitio)`: a quien tiene el puesto no se le quita el sitio.
4. Solo entonces mira si hay otro envío vigente, y quita la asignación.

## Lista completa: quién toma o cambia sitios, puestos, coberturas y asignaciones

Sacada de la base con un guion, no de memoria: busca en todas las funciones de `public` y `private` quién escribe `sites`, `site_posts`, `guard_sites`, `supervisor_sites`, `guard_temp_assignments`, `shifts`, `shift_events`, `shift_coverages`, `shift_cover_eta`, `cover_presence`, `post_handovers` y `post_holder_ends`, quién toma filas de esas tablas y quién llama a una dueña de candado. Son **68 funciones** con este diseño puesto. El guion es la prueba de C126.

**¿Hace esperar al SOS?** Ninguna, y está medido: 65 acciones y relojes contra cuatro personas que aprietan el SOS; siempre se acepta, entre 16 y 77 ms. Lo garantizan tres cosas: nadie toma `for update` un sitio, un puesto, una persona o una empresa (K1, K7); el candado del sitio no lo pide el SOS; y la numeración la pide sin esperar (K10).

Los números son los pasos del orden: 1 sitio, 2 candado del sitio, 3 puestos, 4 asignaciones, 5 turnos, 6 alerta, 7 numeración. Quien crea o toca una alerta llega después a 6 y 7.

**Dueñas de un candado**

| Función | Qué toma | Paso | ¿Espera? |
|---|---|---|---|
| `private.site_rows_lock` | La fila de uno o varios sitios, por `id` | 1 | Sí, a quien toca el mismo sitio |
| `private.cover_lock` | El candado del sitio y después todos sus puestos | 2 y 3 | Sí; los relojes no |
| `private.sites_lock` | Lo mismo, sitio por sitio, por `id` | 2 y 3 | Sí |
| `private.cover_arrive_lock` | Los sitios que toca una llegada, juntos (llama a `private.sites_lock`) | 2 y 3 | Sí |
| `private.posts_lock` | La fila de uno o varios puestos, por sitio y por `id` | 3 | Sí; los relojes no |
| `private.shift_write_lock` | Los turnos de la empresa | 5 | Sí |
| `private.next_case_no` | La numeración de casos | 7 | Sí; el SOS no |
| `private.relief_stay_open` | Pide `private.cover_lock` y abre el tramo de quien se quedó | 2 y 3 | Sí; el reloj no |

**Piden su candado antes de escribir, y esperan su turno**

| Función | Qué hace | Tablas que escribe | Candado y orden |
|---|---|---|---|
| `private.close_duty_on_deactivation` | Cierra los puestos de quien desactivan | Nada directo | 3, todos los suyos juntos, antes de cerrar el primero |
| `private.cover_alert_sync` | Crea o corrige el aviso "En camino" | Nada directo | 2 y 3, y después la alerta |
| `private.cover_arrive_do` | Marca la llegada | `cover_presence` | 2 y 3 de todos los sitios que toca |
| `private.cover_keep` | Recupera la cobertura de una llegada atrasada | `shift_events`, `shifts` | 2 y 3, después 5 |
| `private.duty_end` | Cierra un turno y libera el puesto | `post_holder_ends`, `shift_coverages` | 3 |
| `private.register_verification_do` | Inicia turno | Nada directo | 2 y 3, solo al iniciar turno |
| `private.shift_cover_do` | Manda a cubrir o cambia a quien va | `shift_coverages`, `shifts` | 2 y 3, después 5 |
| `private.submit_handover_do` | Recibe o entrega el puesto | `post_handovers` | 3 |
| `private.trg_guard_site_keep_post` | No deja quitar el sitio a quien tiene un puesto | Nada directo | 2 y 3; ya los tomó quien escribe |
| `private.trg_site_off_keep_post` | No deja apagar un sitio con alguien en un puesto | Nada directo | 2 y 3, con la fila del sitio (paso 1) ya tomada |
| `private.trg_supervisor_site_keep_post` | Lo mismo para el supervisor | Nada directo | 2 y 3; ya los tomó quien escribe |
| `private.trg_shift_write_lock` | Alta o cambio de un turno | Nada directo | 5 |
| `public.cover_cant_arrive` | "No puedo llegar" | Nada directo | 2 y 3 |
| `public.relief_ack` | "Visto" en "El relevo no llegó" | `shift_coverages` | 2 y 3, por `private.relief_stay_open` |
| `public.relief_decide` | Decide qué hacer con quien se quedó | `shift_coverages` | 2 y 3, después 5 |
| `public.rotate_post` | Cambia de puesto | Nada directo | 3, los dos puestos juntos |
| `public.save_site` | Guarda la ficha del sitio, sus puestos, guardas y supervisores | `guard_sites`, `site_posts`, `sites`, `supervisor_sites` | 1, después 2 y 3, después 4 |
| `public.set_guard_sites` | Sitios de un guarda | `guard_sites` | 2 y 3 de cada sitio, después 4 |
| `public.set_site_guards` | Guardas de un sitio | `guard_sites` | 2 y 3, después 4 |
| `public.set_site_supervisors` | Supervisores de un sitio | `supervisor_sites` | 2 y 3, después 4 |
| `public.set_supervisor_sites` | Sitios de un supervisor | `supervisor_sites` | 2 y 3 de cada sitio, después 4 |
| `public.shift_cover_arrive` | "Llegué" | Nada directo | 2 y 3 de todos los sitios que toca, después 5 |
| `public.shift_cover_leave` | "Me voy" | Nada directo | 2 y 3 |
| `public.site_cover_open` | Manda a alguien a un puesto sin turno | `shifts` | 2 y 3, después 5 |

**Relojes: lo piden sin esperar.** Si está ocupado, queda para la siguiente pasada

| Función | Qué hace | Tablas que escribe | Candado |
|---|---|---|---|
| `private.cover_alert_tick` | Pone al día los avisos "En camino" | Nada directo | 2 y 3 |
| `private.cover_arrival_tick` | Pone al día a quien iba a cubrir | Nada directo | 2 y 3 |
| `private.cover_left_check` | Termina la cobertura de quien salió hace 30 minutos | Nada directo | 2 y 3 |
| `private.post_empty_check` | Avisa el puesto sin guarda | Nada directo | 3 |
| `private.relief_tick` | Avisa "El relevo no llegó" y abre el tramo de quien se quedó | Nada directo | 2 y 3, por `private.relief_stay_open` |
| `private.post_release_tick` | Libera el puesto de quien se fue sin entregar | `post_holder_ends` | 3 |
| `private.temp_assign_tick` | Retira los permisos temporales vencidos | `guard_sites`, `guard_temp_assignments` | 2 y 3, después 4 |
| `private.panic_finish` | Segundo tiempo del SOS: le pone número | Nada directo | 7 |

**Escriben con el candado que ya tomó quien las llama.** C126 falla si las llama alguien que no está aquí

| Función | Qué hace | Tablas que escribe | Candado heredado | La llama |
|---|---|---|---|---|
| `private.cover_leave` | Termina la cobertura | `shift_coverages`, `shifts` | 2 y 3 | `cover_arrive_do`, `cover_left_check`, `shift_cover_leave` |
| `private.cover_stand_down` | Le retira la cobertura a quien iba o estaba | `shift_coverages`, `shift_events`, `shifts` | 2 y 3 | `cover_cant_arrive`, `cover_end_without_site`, `cover_release` |
| `private.cover_release` | Suelta a quien cubría cuando otro recibe o inicia turno | `shift_events`, `shifts` | 2 y 3 si inicia turno; 3 si recibe | `cover_release_from_handover`, `cover_release_from_verification` |
| `private.cover_link` | Anota la hora estimada de llegada | `shift_cover_eta` | 2 y 3 | `shift_cover_do` |
| `private.cover_temp_assign` | Crea el permiso temporal de quien mandan | `guard_sites`, `guard_temp_assignments` | 2 y 3 (nace del evento "covered", que solo escribe `private.shift_cover_do`) | disparador `trg_cover_temp_assign` en `shift_events` |
| `private.guard_site_put` | Escribe la asignación de un guarda | `guard_sites` | 2 y 3 | `set_guard_sites`, `set_site_guards` |
| `private.handover_displace` | Saca del puesto a quien desplaza el que recibe | `post_holder_ends` | 3 (nace de guardar la entrega) | disparador `trg_handover_displace` en `post_handovers` |
| `private.relief_close` | Cierra el tramo de quien se quedó | `shift_coverages` | 3 (nace de guardar la entrega) | disparador `trg_relief_close` en `post_handovers` |
| `private.shift_apply` | Escribe la historia del turno | `shift_events` | Los de una cobertura, 2 y 3. Llegada, atraso y reloj del teléfono no cambian quién tiene el puesto: ninguno | `cover_arrive_do`, `cover_leave`, `duty_end`, `flag_clock_arrivals`, `mark_arrival`, `mark_late_seen`, `record_handover`, `record_verification`, `shift_clock_review`, `shift_cover_arrive`, `shift_cover_do`, `shift_events_from_alert`, `shift_events_from_handover`, `shift_events_from_verification` |

**Solo la fila del sitio (paso 1).** No cambian quién tiene un puesto ni quién lo cubre

- Miran la fila antes de escribirla, con `private.site_rows_lock`: `public.approve_site`, `public.return_site`, `public.site_entry_qr_new`, `public.set_client_sites`, `public.set_sites_order`.
- Escriben un ajuste del sitio de una vez, sin mirar antes: `public.save_site_survey`, `public.set_site_entry_mode`, `public.set_site_mode`, `public.set_site_phones_policy`, `public.set_site_photo_retention`, `public.set_site_region`, `public.set_site_vehicle_doc_rule`, `public.set_workers_curfew`.

**Solo la numeración (paso 7):** `private.alert_assign_case_no`, `private.alert_becomes_case`, `private.consequence_gives_case_no`, `public.alert_open_case`.

**Ningún candado, y no lo necesitan:** `private.cover_beat_store` y `private.cover_presence_set` guardan la última ubicación de quien cubre, una fila por persona. Si ese latido marca la llegada, pide antes el candado de K4.

**Lo que la app escribe directo, sin función:** `sites.active` (apagar: paso 1, y el disparador pide 2 y 3), `profiles.active` (desactivar: el disparador pide 3) y altas o cambios en `shifts` (el disparador pide 5).

## Qué se borra

- `site_posts_lock` y `site_posts_try_lock` (esquema `private`): las creaba este mismo PR y nunca se publicaron. Desaparecen de la migración, porque `private.cover_lock` ya incluye los puestos.
- El `for update` de `site_posts` en `private.submit_handover_do`, `public.rotate_post`, `private.duty_end`, `private.post_empty_check` y `public.save_site`: esas funciones llaman a la dueña.
- El `for update` de `sites` en `public.approve_site`, `public.return_site` y `public.site_entry_qr_new`, y la toma propia de esa fila en `public.save_site`, `public.set_client_sites` y `public.set_sites_order`: las seis llaman a la dueña.
- Las tres copias de "abrir el tramo de quien se quedó": en `public.relief_ack`, `public.relief_decide` y `private.relief_tick`. Queda `private.relief_stay_open`.
- El `for key share` de `private.cover_lock`, y con él la comprobación de `una_regla_un_dueno.sql` que exigía ese texto (la reemplaza C119).
- La distinción de `private.cover_arrive_lock` entre "sitio con puestos" y "sitio sin puestos": ya no existe.
- `private.cover_stand_down`, la versión publicada de siete datos: la reemplaza la de ocho, que guarda la causa.
- La frase propia de `public.shift_cover_arrive` para un turno cancelado: la da `private.cover_not_yours`.

## Qué más cambia

**Candado.** `private.cover_arrive_do` y `public.shift_cover_arrive` llaman a `private.cover_arrive_lock` antes de leer quién cubre; `public.shift_cover_leave` llama a `private.cover_lock`. `private.close_duty_on_deactivation` pide todos sus puestos con una sola llamada a `private.posts_lock` antes de cerrar el primero. `private.cover_left_check` no hace nada si nadie salió hace más de 30 minutos; si alguien salió, pide `private.cover_lock(sitio, false)` y vuelve a mirar. `private.post_release_tick` pide `private.posts_lock(puesto, false)` y vuelve a mirar antes de quitarle el puesto a alguien. `private.relief_tick` abre el tramo por su dueña; si el sitio está ocupado, ese puesto entero queda para la siguiente pasada (54 segundos), también el aviso "El relevo no llegó": lo más probable es que el relevo esté recibiendo en ese instante.

**Pruebas que cambian de texto.** El caso S19d de `supabase/tests/turno_doble_y_supervisor_cubre.sql` espera la frase vieja del turno cancelado: pasa a la de "Textos exactos". R10 de `una_regla_un_dueno.sql` la reemplaza C119. Con este diseño puesto en una base local, las otras 22 pruebas de sitios, turnos, coberturas y pánico que corrí siguen en verde.

**Documentos que se corrigen en el mismo cambio.** `docs/modulos-y-turnos.md` y `contrato-turnos.md`: el orden (con los pasos 6 y 7), la tabla de puertas ("Visto", desactivar, liberar), los nombres (`private.site_posts_lock` ya no existe) y la línea del reloj que nombra `for key share nowait`. `docs/alertas-y-panico.md`: la línea de "Dos toques a la vez".

**Quitar del sitio o apagarlo** (ya revisado; solo cambia que piden el candado por la dueña):
- `private.guard_post_held`: única que dice si alguien cuenta en un puesto de ese sitio.
- `private.cover_end_without_site`: única que termina la cobertura de quien se queda sin el sitio.
- Disparadores `trg_guard_sites_keep_post`, `trg_sites_off_keep_post` y `trg_supervisor_sites_keep_post`, con sus funciones `private.trg_guard_site_keep_post`, `private.trg_site_off_keep_post` y `private.trg_supervisor_site_keep_post`.
- `public.set_site_guards`, `public.set_guard_sites`, `public.set_site_supervisors`, `public.set_supervisor_sites`, `public.set_client_sites`, `public.set_sites_order`, `private.shift_cover_do`, `private.temp_assign_tick`.
- La tabla `public.shift_events` gana `end_cause`: por qué terminó una cobertura (solo "sin_sitio"). La escribe `private.cover_stand_down`.
- `private.cover_not_yours`: por qué ese turno ya no es de esa persona. `private.cover_what_now`: qué hace ahora. Se suma el turno cancelado, que hoy no dice qué hacer.

**Pánico sin sitio** (ya revisado): `public.trigger_panic`, `private.panic_by_ticket`, `private.panic_create`, `private.panic_site_for`, `private.panic_off_duty`, `private.panic_off_duty_admin_after`, `public.panic_off_duty_mine`, `private.panic_audience`, `private.panic_monitor_hears`, `private.panic_ring`, `private.panic_admin_tick`, `private.panic_help_tick`, `private.panic_case_to_admin`, `private.panic_place`, `private.panic_title`, `private.panic_sms_chain`, `public.panic_lane_info` y la restricción `panic_events_route_ck`. La tabla `public.panic_events` gana dos horas: `supervisors_at` (cuándo le sonó a los supervisores) y `reopened_at` (desde cuándo está otra vez sin nadie que atienda). Único cambio desde la última revisión: en `private.panic_ring`, "llegó hasta ahora" sale solo si el SOS ya venía con 2 minutos de atraso **cuando entró**; si entró con segundos de atraso, dice a qué hora lo apretó y que nadie lo ha atendido.

**Fuera de este PR, anotado aparte:**
- **Numeración y fila de una alerta.** Un proceso que ya creó una alerta (paso 7) y después toca otra alerta sin número (paso 6) puede chocar con quien está subiendo esa misma alerta. Es de las alertas, no del puesto: no toca sitios, puestos, coberturas ni asignaciones. Lo reproduje con un proceso armado a mano; con acciones reales no salió en la matriz. Va en su propio PR.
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

**"Visto" cuando el relevo ya recibió:** "no hay relevo pendiente en este puesto". Es el de hoy; antes, en ese instante, podía salir el error técnico.

## Casos

`candado_del_puesto.sh`, `sos_nunca_espera.sh` y `lista_de_candados.sql` son pruebas nuevas; las demás existen y se amplían. Los números empiezan en C101 para no confundirse con los que esas pruebas ya usan.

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
| C126 | La lista completa es igual a lo que dice la base: ninguna función que falte ni que sobre, cada una con el candado que dice la lista y llamada solo por quien dice la lista. Se comprueba con cuatro cambios falsos: una función nueva que escribe una cobertura, una escritura nueva en una función de la lista, alguien nuevo que llama a una que hereda el candado, y una que lo pide después de escribir | `supabase/tests/lista_de_candados.sql` |
| C127 | Desactivan a una guarda con puestos en dos sitios mientras otro recibe en el primero o en el segundo, con los puestos en orden contrario al de los sitios: ningún error, la guarda queda sin los dos puestos y el otro queda con el suyo | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C128 | Quien cubría salió hace más de 30 minutos y toca "Me voy", o el relevo recibe, a la vez que el reloj, en los dos órdenes: ningún error, la cobertura termina una sola vez y el reloj no espera | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C129 | SOS de cuatro personas (guarda en su puesto, guarda sin recibir, guarda sin sitio y supervisor) mientras se guarda cada una de las acciones de la matriz y cada reloj programado: se acepta y **no espera**. Las acciones y los relojes salen de la base, así que uno nuevo entra solo o la prueba falla | `supabase/tests/dos_conexiones/sos_nunca_espera.sh` |
| C130 | "Visto" a la vez que otro "Visto", que la decisión del supervisor y que el reloj, en los dos órdenes: ningún error, un solo tramo abierto y la segunda persona lee que ya está visto | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C131 | El reloj libera el puesto de quien se fue sin entregar mientras el administrador le cierra el turno, con la numeración de casos ya tomada por el reloj: ningún error, un solo cierre y el reloj termina su pasada | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C132 | El supervisor que cubre reporta su ubicación mientras marca "Llegué" en otro sitio o toca "Me voy": ningún error y queda en un solo puesto | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
