# Diseño: guardar quién está en cada puesto (parte 1 de 4)

PR 224. Contrato de turnos, P1 (la mitad "una persona, un puesto"). Esta parte **solo guarda**. Nadie lo lee todavía: ni la alarma, ni la tarjeta, ni el SOS, ni las fotos, ni un mensaje. Por eso tiene que cumplir una sola cosa difícil: **que hoy no cambie nada**.

Reemplaza el diseño `quien-esta-en-el-puesto.md`, que quería hacer todo de una vez. Lo demás va después, cada paso con su diseño: 2) que la alarma, la tarjeta, el SOS y las fotos pregunten a la misma función; 3) "¿falta alguien, y en qué puesto?"; 4) lo que quede de mandar a cubrir. Nada de eso se adelanta aquí.

Personas de los ejemplos: Ana, Beto, Eva, Juan y Leo son guardas; Sahir es el supervisor.

## Causa raíz

Nace en la base. **Quién está en un puesto nunca se guardó: se deduce cada vez** de tres lugares: las actas de recibir y entregar (`post_handovers`), los cierres del sistema (`post_holder_ends`) y las llegadas y salidas de quien cubre (`shift_events`). Cada función lo deduce a su manera y contestan distinto. Por eso la alarma puede decir "Puesto sin guarda" mientras la tarjeta nombra a alguien.

Los arreglos de los PR 216, 218 y 221 corrigieron cada uno su deducción. Mientras no haya un dato guardado, el siguiente caso vuelve a salir en otra función. Esta parte crea ese dato y lo llena con uso de verdad, antes de que una alarma dependa de él.

## Función dueña de la regla

- Entrar a un puesto, y que una persona esté en uno solo: `private.post_enter`
- Salir de un puesto: `private.post_leave`
- Qué hecho es una entrada y cuál una salida: `private.post_stay_fact`
- Qué puestos se toman antes de mover a alguien: `private.post_move_lock`

## Cómo funciona

Una **estancia** es una persona en un puesto, desde una hora hasta otra, con el motivo de la salida. Se escribe sola cuando se anota uno de estos hechos, y de ninguna otra forma:

| Hecho que ya existe | Qué pasa con la estancia |
|---|---|
| Recibe el puesto | Empieza. Si estaba en otro, esa termina ("se movió"). Si ya estaba ahí cubriendo, es la misma y ahora lo tiene a cargo |
| Entrega | Termina ("entregó") |
| Otro lo releva, la administración lo cierra, lo desactivan o el sistema libera el puesto | Termina con ese motivo, el mismo de `post_holder_ends` |
| Quien va a cubrir marca que llegó | Empieza, en el puesto que decía el turno en ese momento |
| Quien cubre se va o lo relevan | Termina |

- **Ir en camino no es estar:** no abre estancia.
- **Vale la hora del hecho, no el orden en que entró.** Una recepción anterior a lo último que se sabe de la persona queda escrita y terminada, y no la mueve.
- **Quien cubría y se fue callado** no deja ningún hecho. Hoy `private.post_cover` deja de contarlo 12 horas después de la hora que cubría; la estancia termina con esa misma hora, corra cuando corra el reloj (`private.post_stay_expire`, dentro del que ya libera puestos). El plazo está en dos lugares hasta el paso 2, que borra el de `private.post_cover`; mientras tanto C12 mira los dos a la vez y falla si uno cambia solo.
- **Dos guardas que se cruzan.** Anotar la salida toca el puesto que se deja. Si Ana pasa a Portón mientras Beto pasa a Garita, cada uno esperaría al otro y a uno le daría error. Por eso recibir y cambiar de puesto toman de una vez los dos puestos, en el orden que ya usa `private.posts_lock`.

## Qué se borra

- Nada: motivo, esta parte solo agrega. Las deducciones de hoy se quitan en el paso 2, cuando la alarma, la tarjeta, el SOS y las fotos lean la estancia. Borrarlas antes cambiaría a quién le suena.

## Qué más cambia

Nuevo:
- Tabla `public.post_stays`, con sus índices `post_stays_one_place` (una persona, un puesto), `post_stays_one_cover` y `post_stays_post`. Con RLS y sin permiso para nadie: solo la escriben las funciones de arriba, que tampoco puede llamar ningún rol por su cuenta. No guarda ubicación, motivo escrito ni nombres.
- `private.post_stay_write`: el disparador `a_post_stay`, en `public.post_handovers`, `public.post_holder_ends` y `public.shift_events`. Solo llama a `private.post_stay_fact`; si entra tarde una recepción y ya había una entrega más nueva de esa persona, vuelve a pasar esa entrega por la misma función.
- `private.post_stay_expire`: el caso de quien se fue callado.

Funciones de hoy que cambian, un renglón cada una y ninguna en lo que contestan:
- `private.submit_handover_do` y `public.rotate_post`: piden los puestos con `private.post_move_lock` en vez de `private.posts_lock`.
- `private.cover_arrive_lock`: suma el sitio del puesto que la persona deja al llegar.
- `private.post_release_tick`: al final llama a `private.post_stay_expire`.

La app no cambia. No hay APK nuevo ni mensajes nuevos para ningún rol.

## Diferencias entre lo guardado y lo que hoy se deduce

Nadie las ve en esta parte, porque nadie lee la estancia. Se escriben porque son los casos que cambiarán en el paso 2, y a Isaac se le muestran antes de ese paso. La prueba acepta solo estas cuatro; cualquier otra es falla.

| | Hoy | Guardado |
|---|---|---|
| D1. Eva tiene Portón y llega a cubrir Garita sin entregar | Está en los dos | Solo en Garita |
| D2. Leo tiene un turno sin puesto en un sitio de dos puestos, y Sahir lo llegó a cubrir. Después le ponen puesto fijo a Leo | Sahir empieza a contar en ese puesto | No hay estancia: al llegar no se sabía a cuál |
| D3. Cambian de puesto, o cancelan, el turno que Sahir ya está cubriendo | Sahir "se muda" o deja de contar sin moverse | Sigue donde está |
| D4. A Eva la mandan a cubrir Portón, que es el puesto que ya tiene. Lo entrega y después marca que llegó | Eva no cuenta, aunque llegó | Está en Portón |

## Publicación con gente adentro

Van dos migraciones seguidas en el mismo PR (`docs/contrato-y-revision.md` §10):

1. **Agrega** la tabla y las funciones. Nada las usa.
2. **Enciende:** toma las tres tablas de hechos, crea los disparadores, cambia las cuatro funciones y carga lo que ya existe pasando cada hecho, en orden de hora, por la misma `private.post_stay_fact` (y `private.post_stay_expire` antes de cada uno, como haría el reloj). No hay una segunda manera de cargar.

Las dos se forman en la fila de esas tablas menos de un segundo. Si no les toca, sueltan, dejan pasar a los demás y vuelven a intentar, hasta 20 veces. Es menos de lo que la base tarda en buscar un choque, así que no le pueden dar error a un guarda. Si no lo logran, no cambia nada y se vuelve a publicar. En la prueba, con seis guardas recibiendo sin parar, cada una tardó menos de 0,2 s y ninguno vio un error.

**Lo que ya había empezado** con el texto viejo termina bien. Su acta o su llegada entra después de que se sueltan las tablas y ya encuentra el disparador. Lo único que le falta es tomar también el puesto que deja; si justo en ese segundo se cruza con otra persona, la base rechaza a una de las dos y el teléfono repite ese registro solo (`failedOnlyThis`, en `guard_store.dart`).

La base real es chica para esto: 424 actas, 6 cierres y 152 llegadas o salidas de cobertura, sin horas repetidas (contado el 26 de diciembre, solo lectura).

Después de publicar se corre en la base real, solo lectura, la misma comparación de la prueba. El paso 2 no se publica si aparece una diferencia que no sea una de esas cuatro.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana recibe Garita: empieza su estancia, a esa hora | `supabase/tests/estancias_en_el_puesto.sql` |
| C2 | Ana entrega: termina como "entregó" | `supabase/tests/estancias_en_el_puesto.sql` |
| C3 | Beto recibe con Ana ahí: la de Ana termina como relevada y empieza la de Beto | `supabase/tests/estancias_en_el_puesto.sql` |
| C4 | Ana cambia de Garita a Portón: sale de uno y entra al otro | `supabase/tests/estancias_en_el_puesto.sql` |
| C5 | Juan va en camino: no hay estancia. Llega: empieza | `supabase/tests/estancias_en_el_puesto.sql` |
| C6 | Juan, que cubría, recibe el puesto: es la misma estancia, desde que llegó | `supabase/tests/estancias_en_el_puesto.sql` |
| C7 | Sahir cubre y Leo recibe: la de Sahir termina como relevado | `supabase/tests/estancias_en_el_puesto.sql` |
| C8 | Sahir cubre y toca que se va: termina | `supabase/tests/estancias_en_el_puesto.sql` |
| C9 | Eva tiene Portón y llega a cubrir Garita: termina en Portón, sigue en Garita (D1) | `supabase/tests/estancias_en_el_puesto.sql` |
| C10 | Ana recibe en otro sitio sin entregar: queda solo en el nuevo | `supabase/tests/estancias_en_el_puesto.sql` |
| C11 | La administración cierra el turno, desactivan la cuenta o el sistema libera el puesto: termina con ese motivo | `supabase/tests/estancias_en_el_puesto.sql` |
| C12 | Sahir cubría y se fue callado: a las 11 h 59 min sigue, a las 12 h 1 min ya no, y `private.post_cover` dice lo mismo las dos veces | `supabase/tests/estancias_en_el_puesto.sql` |
| C13 | Cambian de puesto o cancelan el turno que Sahir cubre: Sahir sigue en Garita (D3) | `supabase/tests/estancias_en_el_puesto.sql` |
| C14 | El turno no dice puesto y el sitio tiene dos: "Llegué" funciona igual y no se anota estancia (D2) | `supabase/tests/estancias_en_el_puesto.sql` |
| C15 | Entra tarde una recepción anterior a lo último que se sabe de Ana (otra recepción, siga ahí o ya haya salido, o su entrega): queda escrita y terminada, y Ana sigue donde estaba | `supabase/tests/estancias_en_el_puesto.sql` |
| C16 | El teléfono repite el mismo registro: una sola estancia | `supabase/tests/estancias_en_el_puesto.sql` |
| C17 | Borrar todo y volver a cargar los hechos da exactamente lo que se fue escribiendo en vivo, con relevos, cambios de puesto, entregas posteriores y quien se fue callado de por medio | `supabase/tests/estancias_en_el_puesto.sql` |
| C18 | Ningún rol puede leer ni escribir `post_stays`, ni llamar a las funciones que la escriben, tampoco la administración ni otra empresa | `supabase/tests/estancias_en_el_puesto.sql` |
| C19 | Solo `private.post_enter` y `private.post_leave` escriben la estancia, y ninguna función que decide algo la lee | `supabase/tests/una_regla_un_dueno.sql` |
| C20 | Los 408 casos de alertas salen iguales, renglón por renglón, sin tocar la prueba | `supabase/tests/hecho_antes_y_despues.sql` |
| C21 | Ana y Beto se cruzan de puesto en el mismo segundo: los dos quedan bien y nadie ve un error | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C22 | Ana recibe dos puestos desde dos teléfonos a la vez: queda en uno solo | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C23 | Eva llega a cubrir mientras otro recibe ese puesto o el que ella deja, y corre el reloj: sin choques | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C24 | Alguien recibe mientras se publica: su estancia queda, y él no ve un error | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C25 | El orden de candados sigue siendo uno solo | `supabase/tests/dos_conexiones/orden_de_candados.sh` |

## Límites

- **No arregla ninguna falla visible.** La roja falsa de quien cubre otro sitio durante su turno, y la tarjeta que contradice a la alarma, siguen igual hasta el paso 2.
- La estancia dice **a quién se le anotó** en el puesto, no si está ahí en este momento. Eso depende del teléfono y lo contesta el paso 2.
- La estancia usa la hora en que la base recibió el registro, igual que la deducción de hoy. La hora en que se hizo de verdad ya está en el acta.
- Si la estancia no se pudiera escribir, tampoco entraría el acta: se guardan juntas o ninguna. No se tapa el error, porque dejaría el dato mal sin que nadie lo sepa. Por eso se probó que no puede fallar por lo que hace una persona.
