# Diseño: guardar quién está en cada puesto (parte 1 de 4)

PR 224. Contrato de turnos, P1 (la mitad "una persona, un puesto"). Esta parte **solo guarda**. Nadie lo lee todavía: ni la alarma, ni la tarjeta, ni el SOS, ni las fotos, ni un mensaje. Por eso tiene que cumplir una sola cosa difícil: **que hoy no cambie nada**.

Reemplaza el diseño `quien-esta-en-el-puesto.md`, que quería hacer todo de una vez. Lo demás va después, cada paso con su diseño: 2) que la alarma, la tarjeta, el SOS y las fotos pregunten a la misma función; 3) "¿falta alguien, y en qué puesto?"; 4) lo que quede de mandar a cubrir. Nada de eso se adelanta aquí.

Personas de los ejemplos: Ana, Beto, Eva, Juan y Leo son guardas; Sahir es el supervisor.

## Causa raíz

Nace en la base. **Quién está en un puesto nunca se guardó: se deduce cada vez** de tres lugares: las actas de recibir y entregar (`post_handovers`), los cierres (`post_holder_ends`) y las llegadas y salidas de quien cubre (`shift_events`). Cada función lo deduce a su manera y contestan distinto. Por eso la alarma puede decir "Puesto sin guarda" mientras la tarjeta nombra a alguien.

Los arreglos de los PR 216, 218 y 221 corrigieron cada uno su deducción. Mientras no haya un dato guardado, el siguiente caso vuelve a salir en otra función. Esta parte crea ese dato y lo llena con uso de verdad, antes de que una alarma dependa de él.

## Función dueña de la regla

- Si una estancia ya terminó, a qué hora y por qué: `private.post_stay_over`
- Que los hechos de una misma persona entren de uno en uno: `private.post_person_lock`
- Qué puestos se toman antes de mover a alguien: `private.post_move_lock`

## Cómo funciona

Una **estancia** es una persona en un puesto, desde una hora hasta otra, con el motivo de la salida. Hay dos clases, y nunca se mezclan:

- **Lo tiene:** lo recibió con su acta. Responde por él y por sus implementos.
- **Lo cubre:** llegó a cubrirlo, sin acta.

Una persona tiene un solo puesto. **Cubrir otro puesto no le quita el suyo:** si Eva tiene Portón y va a cubrir Garita, tiene Portón y cubre Garita. Cuando Leo recibe Garita, Eva deja de cubrir y sigue teniendo Portón, sin ningún paso aparte. Solo lo pierde si alguien lo recibió mientras tanto.

Cada acta de recibir y cada llegada a cubrir dan **una** estancia. Termina con el primero de estos hechos:

| | Termina cuando |
|---|---|
| **Lo tiene** | se lo cierran (`post_holder_ends`: lo relevan, la administración, cuenta desactivada, el sistema libera el puesto) · entrega en ese sitio ("entregó") · recibe otro puesto, de cualquier sitio ("se movió") · vuelve a recibir el mismo ("renovó": empieza la estancia de la nueva acta) |
| **Lo cubre** | se va o lo relevan (`cover_ended`) · **después de tocar "Llegué"** recibe cualquier puesto ("recibió") o entrega ese ("entregó") · pasan 12 horas de la hora que cubría ("abandonó") |

Con cada hecho que entra, se vuelve a preguntar por todo lo abierto de esa persona; y si el hecho es una recepción o una llegada, se anota la suya. Así la escritura y la carga inicial son la misma pregunta.

`private.post_stay_over` es la única que decide. **Mira solo los hechos anotados, nunca lo que ya esté guardado.** Las demás no deciden nada: `private.post_stay_open` anota una estancia con lo que ella conteste, `private.post_stay_close` le vuelve a preguntar por una abierta y anota el final, y `private.post_stay_write` dice de quién es el hecho que acaba de entrar.

### Lo que entra tarde

Un hecho entra tarde cuando el teléfono no tenía señal. Las dos versiones anteriores de este diseño fallaron aquí por la misma causa: decidían mirando cómo estaba la persona **en el momento de entrar el aviso**, y eso depende del orden. Ahora la estancia nace con lo que ya le pasó: si terminó antes de entrar, nace terminada.

| Hecho | Cuándo entra tarde | Qué manda |
|---|---|---|
| Recibir, entregar, cambiar de puesto | Sí, por la cola del teléfono | La hora de entrada, como hoy. Ningún acta queda "antes" de otra ya escrita |
| "Llegué" | Sí | Contra las actas, la hora en que lo **tocó**, como hoy. La estancia empieza a la hora en que entró |
| Irse de una cobertura, avisar "No puedo llegar" o que lo releven | Sí | La hora de entrada. Si entra antes que el "Llegué", `private.cover_arrive_do` ya no acepta la llegada, como hoy |
| Que lo cambien por otro, o que lo vuelvan a mandar | No: nacen en la base | Contra el "Llegué", la hora en que lo **tocó**, como hoy: ver "Lo cambian por otro" |
| Que cancelen el turno que iba a cubrir | No: nace en la base | Un "Llegué" que entra después no cuenta, aunque lo haya tocado antes (R17) |
| Cierre de la administración, cuenta desactivada, puesto liberado, 12 horas | No: nacen en la base | Su hora |

Juan toca "Llegué" en Garita a las 12:25 sin señal y el aviso entra a las 12:45. Según lo que pasó en medio:

| En medio | Queda |
|---|---|
| Nada, o algo que no es suyo (Beto recibe Portón) | Cubre Garita |
| Recibe Portón o un puesto de otro sitio | Tiene ese. No cubre Garita |
| Lo recibe y lo entrega | En ninguno |
| Lo recibe y Beto lo releva | Beto tiene ese. Juan, en ninguno |
| Lo recibe y la administración le cierra el turno, o desactivan su cuenta | En ninguno |
| Lo recibe y recibe otro más | Tiene el último |
| Entrega Portón, que ya tenía | Cubre Garita |
| Desactivan su cuenta, sin haber recibido nada | Cubre Garita, como hoy: la llegada no mira si la cuenta sigue activa. Queda anotado para el paso 2 |
| Recibe Garita | La tiene. La llegada ya quedó marcada al recibir |
| Beto recibe Garita | La tiene Beto. El aviso de Juan ya no se acepta |
| Avisa "No puedo llegar", o lo quitan del sitio | En ninguno: el envío terminó y el aviso ya no se acepta |
| Cancelan el turno que iba a cubrir | En ninguno: la llegada queda anotada con su hora, pero no cuenta (R17) |
| Pasan más de 12 horas del turno | En ninguno |

**Lo cambian por otro.** A las 12:35 Sahir cambia a Juan por Eva. No es lo mismo que terminar el envío: el cambio solo anota el envío de Eva, y la llegada de Juan se decide por cuál fue primero (R17 y R18: "si ya estaba ahí antes, sigue cubriendo"). Lo deciden hoy `private.cover_was_first` y `private.cover_keep`, y esta parte no las toca:

| Qué pasó | Queda |
|---|---|
| Juan tocó antes del cambio y Eva va en camino | Juan cubre Garita y Eva queda libre. Su envío se vuelve a anotar al entrar el aviso |
| Juan tocó después del cambio | En ninguno: su llegada no cuenta. Sigue yendo Eva |
| Juan tocó antes, pero Eva ya llegó | Cubre Eva. La llegada de Juan no cuenta |
| Juan tocó antes, pero alguien ya recibió Garita | La tiene quien la recibió. La llegada de Juan no cuenta |
| Juan tocó antes, y Eva avisó que no puede llegar | En ninguno, como hoy. Queda anotado para los pasos que siguen: Juan sí está ahí |
| Juan tocó antes, y después del cambio recibió Portón | Tiene Portón. No cubre Garita |
| Lo cambian por Eva y después lo vuelven a mandar | Juan cubre, desde que entra el aviso |
| Cancelan el turno después del cambio | En ninguno |

La hora del toque solo cuenta donde se puede comprobar: con el QR de la entrada, en un sitio sin GPS (R18). En un sitio con GPS la llegada entra con la hora en que llega el aviso, así que después de un cambio no se acepta.

- **Ir en camino no es estar:** no abre estancia.
- **Una sola hora: la de entrada a la base.** Recibir y entregar ya se ordenan así hoy. La llegada de quien cubre trae la hora en que tocó "Llegué", que sin señal puede ser de antes; esa hora se queda en su registro y la estancia usa la de entrada. Los hechos de una persona entran de uno en uno: dos que llegan en el mismo segundo no se verían entre sí, y quedaría abierta una estancia que ya terminó.
- **Un guarda al que mandan a dos sitios y llega a los dos** cuenta hoy en los dos, y así se guarda. A un supervisor la app le termina la primera cobertura al llegar a la segunda. Cuál de los dos vale para un guarda cambia a quién le suena: se decide en el paso 2.
- **Quien cubría y se fue callado** no deja ningún hecho: lo dice la hora. Hoy `private.post_cover` deja de contarlo 12 horas después de la hora que cubría. El reloj que ya libera puestos llama a `private.post_stay_expire`, que solo le vuelve a preguntar a la dueña; la estancia termina con la hora exacta, corra cuando corra. El plazo está en dos lugares hasta el paso 2, que borra el de `private.post_cover`; mientras tanto C12 mira los dos a la vez y falla si uno cambia solo.
- **Dos guardas que se cruzan.** Anotar la salida toca el puesto que se deja. Si Ana pasa a Portón mientras Beto pasa a Garita, cada uno esperaría al otro y a uno le daría error. Por eso recibir y cambiar de puesto toman primero a la persona y después, de una vez, los dos puestos, en el orden que ya usa `private.posts_lock`.

## El candado por persona, en el orden único

Es un candado nuevo, así que entra al orden único del contrato (R17, "Un solo orden de candados") y a `docs/disenos/candado-del-puesto.md` como **paso 0, antes que todos**:

- **Dueña:** `private.post_person_lock(persona)`. Nadie más lo pide a mano.
- **Quién lo toma:** recibir, entregar y cambiar de puesto (`private.post_move_lock`), y "Llegué" y el latido que marca la llegada (`private.cover_arrive_lock`). Siempre, sin condición: con una condición, la puerta podía pedirlo otra vez con el sitio ya tomado.
- **Una sola persona por acción.** Quien releva a otro no toma a la persona relevada: solo termina su estancia. Así dos personas nunca se esperan por este candado.
- **A quién hace esperar:** solo a otra acción de la misma persona. No toca al SOS, a los relojes ni al panel.

El lector de candados (`supabase/tests/dos_conexiones/orden_de_candados.sh`) aprende este paso: lo reconoce como dueña, el espía lo anota al ejecutarse y dos cambios malos nuevos tienen que salir en rojo con su nombre: tomar a la persona con el puesto ya en la mano, y tomar a dos personas en la misma acción. En `comun/candados_lista.txt` entra la dueña, y el camino de cambiar de puesto que se medía por el puesto pasa a medirse por la persona, porque ahora toma los dos puestos de una vez. `docs/modulos-y-turnos.md`, que cuenta lo que ya está publicado, se corrige con el código.

## Qué se borra

- Nada: motivo, esta parte solo agrega. Las deducciones de hoy se quitan en el paso 2, cuando la alarma, la tarjeta, el SOS y las fotos lean la estancia. Borrarlas antes cambiaría a quién le suena.

## Qué más cambia

Nuevo:
- Tabla `public.post_stays`, con sus índices `post_stays_one_held` (una persona tiene un puesto), `post_stays_reception` (un acta, una estancia), `post_stays_cover` (una llegada, una estancia), `post_stays_guard` y `post_stays_post`. Con RLS y sin permiso para nadie: solo la escriben las funciones de aquí, que tampoco puede llamar ningún rol por su cuenta. No guarda ubicación, motivo escrito ni nombres.
- `private.post_stay_write`: el disparador `a_post_stay`, en `public.post_handovers`, `public.post_holder_ends` y `public.shift_events`.
- `private.post_stay_open`, `private.post_stay_close` y `private.post_stay_expire`: escriben lo que la dueña conteste.
- `private.post_stay_load`: la carga del día de la publicación. La segunda migración la usa y la borra.

Funciones de hoy que cambian, un renglón cada una y ninguna en lo que contestan:
- `private.submit_handover_do` y `public.rotate_post`: piden los puestos con `private.post_move_lock` en vez de `private.posts_lock`.
- `private.cover_arrive_lock`: antes de los sitios toma a la persona con `private.post_person_lock`.
- `private.post_release_tick`: al final llama a `private.post_stay_expire`.

La app no cambia. No hay APK nuevo ni mensajes nuevos para ningún rol.

## Diferencias entre lo guardado y lo que hoy se deduce

Nadie las ve en esta parte, porque nadie lee la estancia. Se escriben porque son los casos que pueden cambiar en el paso 2, y a Isaac se le muestran antes de ese paso. La prueba acepta solo estas seis, y cada una **solo si encuentra su causa en los datos**; cualquier otra es falla.

| | Hoy | Guardado |
|---|---|---|
| D1. Ana tiene Garita y recibe en otro sitio sin entregar | `private.post_occupants` la deja en los dos; la alarma ya la cuenta solo en el nuevo | Solo en el nuevo |
| D2. Leo tiene un turno sin puesto en un sitio de dos puestos, y Sahir lo llegó a cubrir. Después le ponen puesto fijo a Leo | Sahir empieza a contar en ese puesto | No hay estancia: al llegar no se sabía a cuál |
| D3. Cambian de puesto o de sitio el turno que Sahir ya está cubriendo | Sahir "se muda" o deja de contar sin moverse | Sigue donde está |
| D4. A Eva la mandan a cubrir Portón, que es el puesto que ya tiene. Lo entrega y después marca que llegó | Eva no cuenta, aunque llegó | Cubre Portón |
| D5. Ana lleva 15 días en Garita sin volver a recibir y sin que nadie la releve | Deja de contar, aunque siga ahí | Sigue en Garita |
| D6. A Juan lo mandan a cubrir Garita, que es el puesto que ya tiene. Toca "Llegué" sin señal, lo cambian por Eva, entrega Garita y entonces entra el aviso | Cubre Garita, aunque la entregó después de llegar: su envío se volvió a anotar al entrar el aviso, y `private.post_cover` solo mira las actas de ahí en adelante | En ninguno: entregó |

D4 y D6 tienen la misma causa: hoy el acta se compara con la hora del envío y no con la de la llegada.

## Publicación con gente adentro

Van dos migraciones seguidas en el mismo PR (`docs/contrato-y-revision.md` §10):

1. **Agrega** la tabla y las funciones. Nada las usa.
2. **Enciende:** toma las tres tablas de hechos, crea los disparadores, cambia las cuatro funciones y carga **quién está en cada puesto en ese momento**. Le pregunta a `private.post_stay_over` por cada acta de recibir y cada llegada, y anota las que siguen abiertas. No hay una segunda manera de cargar.

Las dos se forman en la fila de esas tablas 0,15 s por tabla. Son seis en la primera y tres en la segunda, así que ni esperando por todas pasan de 0,9 s. La base busca choques al segundo: por eso no le pueden dar error a un guarda. Si no les toca, sueltan, dejan pasar a los demás un segundo y vuelven a intentar, hasta 40 veces. Si no lo logran, no cambia nada y se vuelve a publicar. En la prueba, con seis guardas recibiendo sin parar, cada una tardó menos de 0,2 s y ninguno vio un error.

**Lo que ya había empezado** con el texto viejo termina bien. Su acta o su llegada entra después de que se sueltan las tablas y ya encuentra el disparador. Lo único que le falta es tomar también a la persona y el puesto que deja; si justo en ese segundo se cruza con otra persona, la base rechaza a una de las dos y el teléfono repite ese registro solo (`failedOnlyThis`, en `guard_store.dart`).

**Lo que no se repite solo:** si la misma persona recibe dos puestos desde dos teléfonos en ese mismo segundo, y las dos actas habían empezado con el texto viejo, la segunda choca con `post_stays_one_held` (error 23505). El teléfono no lo repite: lo da por no aceptado y lo avisa (`_isInvalid` y `_reject`, en `guard_store.dart`). La persona queda en el primer puesto y tendría que volver a recibir el segundo. Después de publicar ya no puede pasar: las dos actas hacen fila (C22). No se cambia ese error por uno que se repita: sería tapar un caso que dura un segundo, una sola vez.

La base real es chica para esto: 424 actas, 6 cierres y 152 llegadas o salidas de cobertura, sin horas repetidas (contado el 26 de diciembre, solo lectura).

Después de publicar se corre en la base real, solo lectura, la misma comparación de la prueba. El paso 2 no se publica si aparece una diferencia que no sea una de esas seis.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana recibe Garita: empieza su estancia, a esa hora | `supabase/tests/estancias_en_el_puesto.sql` |
| C2 | Ana entrega: termina como "entregó" | `supabase/tests/estancias_en_el_puesto.sql` |
| C3 | Beto recibe con Ana ahí: la de Ana termina como relevada y empieza la de Beto | `supabase/tests/estancias_en_el_puesto.sql` |
| C4 | Ana cambia de Garita a Portón: sale de uno y entra al otro | `supabase/tests/estancias_en_el_puesto.sql` |
| C5 | Juan va en camino: no hay estancia. Llega: empieza | `supabase/tests/estancias_en_el_puesto.sql` |
| C6 | Juan, que cubría, recibe el puesto: deja de cubrirlo y lo tiene | `supabase/tests/estancias_en_el_puesto.sql` |
| C7 | Sahir cubre y Leo recibe: la de Sahir termina como relevado | `supabase/tests/estancias_en_el_puesto.sql` |
| C8 | Sahir cubre y toca que se va: termina | `supabase/tests/estancias_en_el_puesto.sql` |
| C9 | Eva tiene Portón y llega a cubrir Garita: tiene Portón y cubre Garita, igual que hoy | `supabase/tests/estancias_en_el_puesto.sql` |
| C9b | Leo recibe Garita: Eva deja de cubrir y sigue teniendo Portón, igual que hoy | `supabase/tests/estancias_en_el_puesto.sql` |
| C9c | Mientras Eva cubría, Beto recibió Portón. Leo recibe Garita: Portón es de Beto y Eva no tiene ninguno | `supabase/tests/estancias_en_el_puesto.sql` |
| C10 | Ana recibe en otro sitio sin entregar: queda solo en el nuevo (D1) | `supabase/tests/estancias_en_el_puesto.sql` |
| C11 | La administración cierra el turno, desactivan la cuenta o el sistema libera el puesto: termina con ese motivo | `supabase/tests/estancias_en_el_puesto.sql` |
| C12 | Sahir cubría y se fue callado: a las 11 h 59 min sigue, a las 12 h 1 min ya no, y `private.post_cover` dice lo mismo las dos veces | `supabase/tests/estancias_en_el_puesto.sql` |
| C13 | Cambian de puesto el turno que Sahir cubre: Sahir sigue en Garita (D3). Lo cancelan: también sigue, igual que hoy | `supabase/tests/estancias_en_el_puesto.sql` |
| C14 | El turno no dice puesto y el sitio tiene dos: "Llegué" funciona igual y no se anota estancia (D2) | `supabase/tests/estancias_en_el_puesto.sql` |
| C15 | Sahir toca "Llegué" en Garita a las 12:25 sin señal, llega a otro sitio a las 12:30 y el primero entra a las 12:31: cuenta en Garita, igual que hoy, y no queda en ninguno de más ni de menos | `supabase/tests/estancias_en_el_puesto.sql` |
| C15b | Juan toca "Llegué" sin señal, después recibe Portón, y el "Llegué" entra de último: está en Portón, igual que hoy | `supabase/tests/estancias_en_el_puesto.sql` |
| C15c | Eva entrega Portón y llega a Garita, todo sin señal; entra junto: salió de Portón porque entregó, y cubre Garita | `supabase/tests/estancias_en_el_puesto.sql` |
| C15d | Juan toca "Llegué" sin señal, recibe en otro sitio y, antes de que el aviso entre: lo entrega, lo relevan, la administración le cierra el turno o desactivan su cuenta. No queda cubriendo Garita, igual que hoy | `supabase/tests/estancias_en_el_puesto.sql` |
| C15f | Lo cambian por Eva, y el "Llegué" de Juan entra después. Tocó antes: Juan cubre y Eva queda libre. Tocó después, o Eva ya llegó, o alguien recibió, o cancelaron el turno: no cuenta. Igual que hoy | `supabase/tests/estancias_en_el_puesto.sql` |
| C15g | Juan tiene Garita, lo mandan a cubrirla, toca "Llegué", lo cambian por Eva, entrega y entra el aviso: no queda en ninguno (D6) | `supabase/tests/estancias_en_el_puesto.sql` |
| C15e | **Todos los órdenes:** cada combinación de los hechos de una persona, con el "Llegué" tocado y entrando en cada posición. Después de cada hecho, lo guardado es lo que hoy se deduce, y volver a cargar da lo mismo con las mismas horas | `supabase/tests/estancias_en_cualquier_orden.sql` |
| C16 | El teléfono repite el mismo registro: una sola estancia | `supabase/tests/estancias_en_el_puesto.sql` |
| C16b | Ana pasa 15 días sin volver a recibir: hoy deja de contar y la estancia sigue (D5) | `supabase/tests/estancias_en_el_puesto.sql` |
| C16c | Ana vuelve a recibir Garita, que ya tiene: la anterior termina como "renovó" y empieza la de la nueva acta | `supabase/tests/estancias_en_el_puesto.sql` |
| C17 | Borrar todo y volver a cargar deja a las mismas personas en los mismos puestos, desde la misma hora | `supabase/tests/estancias_en_el_puesto.sql` |
| C18 | Ningún rol puede leer ni escribir `post_stays`, ni llamar a las funciones que la escriben, tampoco la administración ni otra empresa | `supabase/tests/estancias_en_el_puesto.sql` |
| C19 | Solo `private.post_stay_open` y `private.post_stay_close` escriben la estancia, solo `private.post_stay_over` decide si terminó, y ninguna función que decide algo la lee | `supabase/tests/una_regla_un_dueno.sql` |
| C20 | Los 408 casos de alertas salen iguales, renglón por renglón, sin tocar la prueba | `supabase/tests/hecho_antes_y_despues.sql` |
| C21 | Ana y Beto se cruzan de puesto en el mismo segundo: los dos quedan bien y nadie ve un error | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C22 | Ana recibe dos puestos desde dos teléfonos a la vez: queda en uno solo | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C22b | Juan llega a cubrir y en el mismo segundo recibe ese puesto u otro: tiene el que recibió y ya no cubre | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C23 | Eva llega a cubrir mientras otro recibe ese puesto o el que ella deja, y corre el reloj: sin choques | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C24 | Alguien recibe mientras se publica, también con dos transacciones lentas a la vez: su estancia queda, y él no ve un error | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C25 | El orden de candados sigue siendo uno solo, con la persona como paso 0, y los dos cambios malos nuevos salen en rojo | `supabase/tests/dos_conexiones/orden_de_candados.sh` |

## Cómo se recorren todos los órdenes (C15e)

La lista de casos a mano no alcanzó: la falla de la segunda revisión no estaba en ella. Esta prueba la arma un guion. Tampoco basta con mezclar órdenes: la tercera revisión encontró que el guion anotaba "lo cambian por otro" como si terminara el envío, y por eso no veía ese camino.

- **Hechos:** Juan recibe Garita, Portón o un puesto de otro sitio; entrega cada uno; Beto recibe cada uno; la administración le cierra el turno; desactivan su cuenta; termina su envío; lo cambian por Eva, o a Eva por él; llega Eva; termina el envío de Eva; cancelan el turno; pasan 16 horas. Cada uno se anota como lo deja su puerta: el cambio escribe el envío nuevo y **no** un `cover_ended`, y la llegada de quien ya habían cambiado pasa por `private.cover_was_first` y `private.cover_keep`, las de verdad.
- **Órdenes:** hasta tres de esos hechos, en cualquier orden y repetidos, con el toque de "Llegué" y su entrada en cada posición. Todo, empezando sin puesto, con Portón, con Garita y con el del otro sitio.
- **Dos envíos a la vez,** a dos sitios, con los dos "Llegué" cruzados de todas las formas; para un guarda y para un supervisor. Con dos hechos más. Para el supervisor también tres, sin los de Eva ni la cancelación.
- **Las dos formas de mandar a alguien:** por el turno de un guarda y por el puesto (turno "Cobertura", que cambia de nombre con cada envío). La segunda, con dos hechos.
- **Qué se compara, después de cada hecho:** lo guardado contra lo que hoy se deduce, hora incluida, con las seis diferencias de arriba y ninguna más. Al final pasan 16 horas y se vuelve a cargar.
- **La prueba se prueba:** con la versión anterior de este diseño sale en rojo, y nombra sola los dos casos del revisor.

Con el prototipo: 460,832 órdenes, ninguno fuera de las seis diferencias (salieron D1, D4 y D6). En 373,655 llega un paso que la base no acepta, como entregar un puesto que no tiene: esos se comparan hasta ese paso. Los otros 87,177 se recorren completos. En el CI corren los de dos hechos, que atrapan la falla de la versión anterior y D6; los de tres se corren antes de publicar.

## Límites

- **No arregla ninguna falla visible.** La roja falsa de quien cubre otro sitio durante su turno, y la tarjeta que contradice a la alarma, siguen igual hasta el paso 2.
- **Un acta sin señal cuenta por la hora en que entró, no por la que se hizo.** Si Juan recibe Portón sin señal, después toca "Llegué" en Garita y todo entra junto, hoy no cuenta en Garita, y lo guardado dice lo mismo. Es una falla de hoy: se corrige en el paso 2, con la regla de quién está.
- La estancia dice **a quién se le anotó** en el puesto, no si está ahí en este momento. Eso depende del teléfono y lo contesta el paso 2.
- La hora de la estancia es la de entrada a la base. La hora en que se hizo de verdad está en el acta o en el registro de llegada; quien necesite esa (rondas, planilla) la lee ahí.
- **La historia empieza el día que se publica.** Lo anterior no se carga: el puesto de una cobertura vieja solo se sabría por lo que su turno dice hoy, y pudo cambiar. Sigue completo en las actas y en los registros de cobertura.
- Si al publicar alguien está cubriendo un turno al que le cambiaron el puesto, se carga en el puesto que el turno dice ahora, que es donde cuenta hoy.
- Si la estancia no se pudiera escribir, tampoco entraría el acta: se guardan juntas o ninguna. No se tapa el error, porque dejaría el dato mal sin que nadie lo sepa. Por eso se probó que no puede fallar por lo que hace una persona.
