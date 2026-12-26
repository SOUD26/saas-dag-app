# Diseño: el latido del guarda se guarda primero

## Causa raíz
**Qué pasa.** El 25 dic, con la base lenta, guardas con internet salieron "Sin señales" y recibieron "¿Qué pasó con el teléfono?". Sus teléfonos sí mandaron el latido.

**Por qué.** Nace en la base, en `private.guard_beat_store`. Guardar el latido y todo lo que viene después (candados de la persona y del puesto, teléfono del turno, llegada, alertas, regresos, lista de teléfonos) son una sola operación con 3 s de plazo. Si cualquiera de esas cosas tarda, el plazo vence y se deshace todo, también el latido que ya estaba escrito. Los `exception when others` que decían "el latido nunca se pierde por esto" no atrapan un plazo vencido (`query_canceled`).

**Qué más sale de lo mismo.** El teléfono reintenta hasta dos veces el mismo latido y carga más la base que ya iba lenta.

**Medido** en una base propia con las migraciones de `app-login`, frenando a propósito una cosa por vez durante 4,5 s:

| Qué está frenado | Hoy | Con este diseño |
|---|---|---|
| Candado de la persona (alguien recibe o cubre) | Error a los 3 s, latido perdido | Contesta bien a los 3 s, latido guardado |
| Teléfono del turno | Error, perdido | Guardado, sin esperar |
| Lista de teléfonos de la empresa | Error, perdido | Guardado |
| Nada | Guardado | Guardado |

Con la base sana, un latido pasa de 19 a 25 ms: 6 son guardar y 19 lo demás. Los 6 de más son volver a preguntar de qué teléfono es el turno, ya con el candado. Es un envío cada 3 min por guarda.

**Hasta dónde llega.** Si algo se traba, el latido se salva siempre. Si la base está lenta pareja, se salva mientras quepa la primera parte, que es un tercio de lo que hoy tiene que caber. Este cambio solo no evita otro 25 de diciembre.

**Qué no se afirma.** No está probado qué puso lenta la base ese día. Si ni la primera parte cabe en 3 s, el teléfono reintenta, como hoy.

## Función dueña de la regla
- ¿El latido vale y queda guardado?: `private.guard_beat_store`
- ¿El turno es de este teléfono?: `private.duty_phone_says`
- ¿Qué se hace después de guardar un latido, y si ya se terminó?: `private.beat_settle`
- ¿Cuándo se terminan los pendientes?: `private.beat_finish` (procedimiento)

## Cómo decide
**1. Guardar.** `guard_beat_store` decide si el latido vale: guarda activo, en turno, teléfono del turno. Escribe `guard_beats` (con `settled = false`) y `guard_presence`. No toma candados de la persona ni del puesto. Toma uno propio, "latidos de este guarda", que nadie más usa: así van de uno en uno.

**2. Lo demás, con la respuesta incluida.** `beat_settle` corre todo lo de hoy, en el mismo orden de candados, marca `settled = true` y arma la respuesta completa. Va en un bloque que atrapa también el plazo vencido, y **después de ese bloque no corre nada más**. Si algo falla o vence, se deshace solo el bloque y se contesta `{ok, stored, kept}`. El teléfono de hoy ya lo lee como entregado: no reintenta ni apaga el servicio. No hace falta APK nuevo.

**3. De qué teléfono es el turno se decide una sola vez, con el candado.** `beat_settle` toma la fila de `private.guard_duty_phone` y le pregunta a `duty_phone_says` **siempre**, sea cual sea la respuesta de antes. La de la primera parte solo sirve para no guardar un latido ajeno; nadie más actúa con ella.
- Si es de este teléfono, sigue.
- Si hay algo que anotar o avisar, llama a `duty_phone_check`.
- Si es de otro: no se mira la llegada ni lo que sigue, se quita ese latido, la última ubicación vuelve a la que había y se contesta `other_phone`. El aviso amarillo sale igual.

Si el plazo vence antes de poder preguntarlo, el latido queda y lo corrige el siguiente.

**4. Terminar lo pendiente.** `beat_finish` corre en su propio reloj, cada 49 s, un intervalo que ningún otro usa. `presence_tick` no se toca, así que un pendiente trabado no puede atrasar un "Sin señales" ni retener sus candados.
- Toma los pendientes del último día, en orden al azar para que uno trabado no tape siempre a los mismos, hasta 20 s por vuelta.
- **Confirma cada latido por separado**, así que mientras espera uno no retiene candados de otro. Por eso es un procedimiento y no una función.
- **No usa espera corta (`lock_timeout`).** "Ocupado" es un error que varias funciones de alertas se tragan (`location_flag`, `hand_cut_after_close`, `alert_climb`, `alert_one_case` y otras): el latido quedaría terminado sin su alerta. El plazo vencido no se lo traga ninguna. Si algo está ocupado, espera; si llega al plazo de la base (2 min), ese latido se deshace entero, sigue pendiente y la vuelta termina.
- Deja en la lista de fallos "latido terminado tarde" o "latido sin terminar" con el error.

Ahí `beat_settle` hace solo lo que es de ese latido: corte a mano, ubicación rara y teléfono dormido. No toma candados de personas ni de puestos. La llegada sola, el teléfono del turno y la lista de teléfonos los pone al día el latido siguiente, a los 3 min, porque dependen de cómo está el guarda ahora. Las alertas de presencia las revisa `presence_tick`, como hoy.

**No cambia** a quién le suena, ni los minutos fijados, ni quién puede. La única demora posible, de 1 a 3 min y solo con un latido pendiente, está en "Decidido por Claude". Un guarda mudo de verdad sale "Sin señales" igual que hoy.

## Qué se borra
- Disparador `trg_presence_on_beat`, sobre `public.guard_presence`, y su función `private.presence_on_beat`: metían las alertas dentro de la escritura del latido.
- `private.duty_phone_check` deja de decidir por su cuenta de quién es el turno: con el candado tomado le pregunta a `private.duty_phone_says` y solo anota el turno o avisa. Sus respuestas no cambian.

## Qué más cambia
- `private.presence_check` no cambia: ahora la llama `beat_settle` en el mismo latido, y ya no un disparador.
- `private.duty_phone_guard` y `public.guard_phone_claim` quedan igual, porque `private.duty_phone_check` les contesta lo mismo que hoy.
- `public.guard_beats`: columna `settled` (lo ya guardado nace en `true`) e índice de los pendientes `guard_beats_pending`.
- `trg_hand_cut_after_close` sobre `public.guard_beats`: corre cuando el latido se termina, no cuando se guarda. Su función no cambia.
- Reloj nuevo `beat-finish` en `cron`, cada 49 s: `call private.beat_finish()`. Se agrega a la lista de `docs/estabilidad.md`.
- Las funciones nuevas de `private` nacen sin permiso para `anon` ni `authenticated`.
- La migración espera poco por cada tabla (`lock_timeout`) y reintenta, para no detener a un guarda reportando.
- Cinco pruebas que apagaban el disparador borrado; la que lo encendía pasa a mandar un latido de verdad.
- `docs/alertas-y-panico.md` (dice "disparador en cada latido") y `docs/guarda-y-rondas.md`, sección del latido.
- `ci/barrera/descripcion_pr.py` y `ci/barrera/funciones_reescritas.py`: solo reconocían funciones. Un procedimiento también puede ser dueña de una regla y también se compara si se reescribe.
- `supabase/tests/dos_conexiones/comun/candados_lista.txt`: el candado nuevo y los caminos por `beat_settle`.

## Fuera de este cambio
- El supervisor que cubre (`private.cover_beat_store`): tiene la misma causa y aquí no se arregla. Se le da por ido a los 30 min, no a los 6, así que aguanta más latidos perdidos. Va en otro PR.
- La base caída por completo y "de quién fue el corte": va en su propio diseño.

## Mensajes
Ninguno nuevo para ningún rol. Deja de salir "Sin señales" y "¿Qué pasó con el teléfono?" cuando el teléfono sí reportó. El súper admin puede ver en la lista de fallos las dos frases del punto 4.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Base sana: se guarda y se termina en el mismo envío; respuesta, alertas y llegada iguales a hoy | `supabase/tests/latido_primero.sql` |
| C2 | El mismo latido llega dos veces, seguidas o a la vez: queda uno, la segunda contesta `already` y no repite avisos | `supabase/tests/dos_conexiones/latido_con_la_base_frenada.sh` |
| C3 | Candado de la persona frenado: contesta bien, el latido queda y el guarda sale visto ahora | `supabase/tests/dos_conexiones/latido_con_la_base_frenada.sh` |
| C4 | Igual con cada cosa de la segunda parte frenada: sitio y puesto, teléfono del turno, lista de teléfonos, alertas y regresos | `supabase/tests/dos_conexiones/latido_con_la_base_frenada.sh` |
| C5 | La base estuvo frenada 7 min y el guarda siguió reportando: no nace "Sin señales" ni la pregunta | `supabase/tests/latido_primero.sql` |
| C6 | El guarda calla de verdad después de un latido pendiente: "Sin señales" sale a los mismos minutos que hoy | `supabase/tests/latido_primero.sql` |
| C7 | Un latido pendiente con corte a mano, ubicación rara o teléfono dormido: el reloj lo termina y el aviso sale una sola vez | `supabase/tests/latido_primero.sql` |
| C8 | Pendiente de quien iba a cubrir y ya está en el sitio: el latido siguiente marca la llegada; el reloj nunca la marca | `supabase/tests/latido_primero.sql` |
| C9 | Latido tarde o fuera de orden: queda en el historial, no hace retroceder la última posición ni marca llegada | `supabase/tests/latido_primero.sql` |
| C10 | Turno ya cerrado al entrar el latido: `off_turn`, no se guarda y el servicio se apaga, como hoy | `supabase/tests/latido_primero.sql` |
| C11 | El turno se cierra con un latido pendiente: el reloj lo termina sin reabrir turno, puesto ni alerta | `supabase/tests/latido_primero.sql` |
| C12 | Teléfono que ya no es el del turno: no se guarda, contesta `other_phone` y sale el aviso amarillo una vez; si el aviso falla, el teléfono reintenta | `supabase/tests/latido_primero.sql` |
| C13 | El teléfono del turno calló y otro reporta dentro del sitio: sigue el turno en ese, también si la segunda parte quedó pendiente | `supabase/tests/latido_primero.sql` |
| C14 | Tres cruces: dos teléfonos nuevos a la vez; el turno pasa a otro mientras entra el latido; el del turno, callado 10 min, reporta a la vez que otro lo toma. El turno queda en uno solo y es el que recibió el sí; al otro se le contesta `other_phone`, no marca llegada, su latido no queda y la última ubicación es la de antes | `supabase/tests/dos_conexiones/latido_con_la_base_frenada.sh` |
| C15 | Un pendiente que siempre da error: queda en la lista de fallos, los demás se terminan y se deja de intentar al día | `supabase/tests/latido_primero.sql` |
| C16 | Latidos a la vez que recibir, entregar y "Llegué" de la misma persona, y a la vez que el reloj: ninguno se traba con otro | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C17 | Se publica con guardas reportando: ningún latido se pierde | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C18 | Pendientes con ubicación falsa, corte a mano y teléfono dormido, y alertas ocupadas hasta vencer el plazo: siguen pendientes; en la vuelta siguiente cada alerta nace una sola vez. Mientras tanto, "Sin señales" de otro guarda sale a su hora | `supabase/tests/dos_conexiones/latido_con_la_base_frenada.sh` |
| C19 | El plazo vence al armar la respuesta: el latido queda guardado y se contesta `kept` | `supabase/tests/dos_conexiones/latido_con_la_base_frenada.sh` |
| C20 | Nadie más escribe `guard_beats` ni `guard_presence`, ni decide si el turno es de un teléfono | `supabase/tests/una_regla_un_dueno.sql` |

## Decidido por Claude
- Un latido pendiente cuenta como "visto". No cambia quién puede, a quién le suena ni quién responde.
- La llegada sola de quien va a cubrir puede tardar 3 min más si la base estaba frenada. No cambia quién puede, a quién le suena ni quién responde.
- Con un latido pendiente, las alertas de GPS y de regreso pueden salir hasta 1 min más tarde, porque las mira el reloj. No cambia quién puede, a quién le suena ni quién responde.
- Los pendientes se intentan por un día. No cambia quién puede, a quién le suena ni quién responde.

## Ya probado
En base local, con el prototipo y dos conexiones:
- Plazo vencido en la respuesta: contesta `kept` y el latido queda.
- Pendiente con ubicación falsa y las alertas ocupadas: al vencer el plazo sigue pendiente y sin alerta; en la vuelta siguiente la alerta nace, y en la otra no se repite.
- Turno que pasa a otro teléfono mientras entra el latido: `other_phone`, un solo aviso, y la ubicación y la cuenta de latidos quedan como antes.
- Dos teléfonos nuevos a la vez, 20 veces: siempre uno aceptado y uno rechazado.
- El del turno, callado 10 min, y otro a la vez, 20 veces: gana el primero que entra, y el turno siempre queda en el que recibió el sí.
- Ocho pruebas de hoy sobre latido, presencia y teléfono, en verde. En la de GPS apagado al instante fallan I2 e I3: cambian la tabla a mano y contaban con el disparador que se borra.

Falta con el código final: C16, C17 y las demás, y ver el reloj nuevo correr en staging: es el primer procedimiento del repositorio. La base real abre una conexión por tarea, que es lo que un procedimiento necesita para confirmar. No se ha visto en pantalla ni en un teléfono.
