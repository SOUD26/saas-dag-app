# Diseño: una sola respuesta a "¿quién está en el puesto?" (paso 2 de 4)

PR 224, paso 2. La parte 1 (`docs/disenos/estancias-en-el-puesto.md`) ya guarda quién tiene o cubre cada puesto en `public.post_stays`, y nadie lo lee. Aquí lo leen todos. **No trae reglas nuevas**: cambia de dónde sale la respuesta, no lo que se hace con ella.

Reemplaza el diseño anterior de este paso, que no pasó dos veces por la misma causa: además de juntar la respuesta, inventaba cuándo termina de cubrir un guarda enviado. Eso no va aquí (ver "Qué no cambia").

Personas de los ejemplos: Ana, Beto, Eva, Juan y Leo son guardas; Sahir es el supervisor.

## Causa raíz

Nace en la base (SQL). Quince funciones contestan por su cuenta quién tiene o cubre un puesto. Cada una vuelve a leer las actas (`post_handovers`), los cierres (`post_holder_ends`) o las llegadas (`shift_events`) con su propia condición, y no contestan lo mismo:

| Función | Qué mira hoy |
|---|---|
| `private.post_occupants` | las últimas actas del puesto, 15 días atrás, con cupo de varios guardas |
| `private.post_holders` | la anterior, y si la recepción venció |
| `private.post_cover` | el turno que dice cubrir y las actas que entraron después |
| `private.post_guards` | las dos anteriores, más "¿recibió después otro puesto?" |
| `private.photo_duty` | la última acta del **sitio**, aunque ya la hayan relevado |
| `private.guard_duty_posts` | las actas de la persona en cada sitio |
| `private.post_held_since` | las actas seguidas de la persona |
| `private.reception_stale` | si una recepción venció a las 14 horas |
| `private.patrol_people` | las llegadas a cubrir, por el turno |
| `private.post_empty` | la última acta, el último cierre y la última cobertura |
| `private.post_manned_since` | actas y llegadas después de una hora |
| `private.relief_check` | la última acta del puesto |
| `private.close_duty_on_deactivation` | la última acta de la persona en cada sitio |
| `private.duty_end` | si hay un acta más nueva en el sitio |
| `private.shift_double` | la última acta de la persona a una hora |

Fallas que salen de ahí y se ven hoy:
- **Dos puestos a la vez.** Ana recibe en otro sitio sin entregar: la alarma la cuenta en el nuevo, y la tarjeta, el SOS, las fotos y las rondas la siguen teniendo en el viejo.
- **La foto se le pide a quien ya no está.** `private.photo_duty` no mira los cierres: con Ana relevada o con el turno cerrado, le sigue tocando a ella.
- **Editar el turno saca a quien ya está cubriendo.** `private.post_cover` pregunta el puesto al turno: si se lo cambian, Sahir deja de contar sin moverse y sale "Puesto sin guarda" con él ahí.
- **La roja de un puesto nuevo nace sin el guarda** (pendiente del PR 216). Dos relojes abren la misma falta: uno nombra al guarda del turno y el otro no. Sin él, la alerta no tiene conversación y al guardar "Voy a cubrir" se cierra la pantalla.

## Función dueña de la regla

- Quién está en este puesto: `private.post_guards`

## Cómo decide

Sale de la estancia abierta del puesto, y de si la persona sigue ahí según sus reportes (los tiempos de hoy, sin tocar ninguno). Devuelve lo de hoy, en el mismo orden, y columnas nuevas al final para que nadie tenga que volver a las actas:

| Columna nueva | Para qué | Quién la usa |
|---|---|---|
| `outside` | salió del sitio, o dejó de reportar | el motivo de "Puesto sin guarda" |
| `held_since` | desde cuándo lo tiene, sin contar las veces que lo volvió a recibir | relevo y cierre de alertas |
| `event_id`, `shift_id`, `cover_until` | qué cobertura es y hasta cuándo va el turno | cubrir y rondas |
| `gone_at`, `inside_at` | cuándo se dio por ido quien cubría y cuándo se le vio adentro por última vez | cierre de coberturas |

La recepción vencida a las 14 horas se decide adentro, con la misma cuenta de hoy (la falla 70 la cambia el paso siguiente). "¿Recibió después otro puesto?" desaparece: al recibir otro, su estancia ya terminó.

**Las que conservan su nombre no deciden nada.** Solo recortan la respuesta: `private.post_holders` (los que lo tienen, puesto por puesto de un sitio), `private.photo_duty` (de esos, el último que recibió) y `private.guard_post_held` (los puestos de una persona). Se quedan para no tocar el pánico ni a sus otras lectoras, que siguen con el mismo texto.

**Quién puede leer `public.post_stays`.** La dueña; `private.guard_post_held`, solo para saber en qué puestos preguntarle; y tres que preguntan por algo que ya pasó, no por quién está: `private.post_empty` (el último que estuvo y por qué salió), `private.post_manned_since` (si alguien entró después de una hora) y `private.shift_double` (qué puesto tenía a la hora de llegar). La regla R21 de `supabase/tests/una_regla_un_dueno.sql` tiene esa lista y falla con cualquier otra.

**La roja del puesto nuevo.** `private.post_empty` devuelve al guarda del turno que nadie recibió, el mismo que nombra `private.start_tick`. Los dos relojes dejan la alerta igual.

## Qué se borra

- `private.post_occupants`, `private.post_cover`, `private.post_held_since`, `private.reception_stale` y `private.guard_duty_posts`.
- La lectura propia de actas, cierres o llegadas en las otras funciones de la tabla.
- El permiso de `anon`, `authenticated` y `service_role` para llamar a `private.photo_duty`: nació abierto y ninguna pantalla lo usa.
- La marca "FALLA CONOCIDA" del paso 2b de `e2e/simulacro.js`: el paso queda exigido por los dos caminos.

## Qué más cambia

Preguntan a la dueña en vez de a las borradas, y hacen lo mismo con la respuesta:
- Recibir y cambiar de puesto: `private.handover_displace`, `private.submit_handover_do`, `public.rotate_post`.
- Cubrir: `private.cover_allowed`, `private.cover_end_without_site`, `private.cover_excess`, `private.cover_leave`, `private.cover_left_check`, `private.cover_relieved_by`, `private.is_relief_for`, `public.my_cover_active`.
- Alertas: `private.post_empty`, `private.post_manned_since`, `private.post_guard_back`, `private.handover_ends`, `private.relief_check`.
- Turno y cuenta: `private.duty_end`, `private.close_duty_on_deactivation`, `private.shift_double`, `public.guard_duty_for_admin`, `public.password_reset_effects`.
- Rondas: `private.patrol_people`, solo la mitad de quien cubre, con la misma ventana de horas.
- Recortes de la dueña: `private.post_holders`, `private.photo_duty`, `private.guard_post_held`.

Datos: la migración anota las estancias de antes del 26 de diciembre con `private.post_stay_open`, la misma que escribe las de hoy. Sin eso, quien recibió antes y no ha entregado quedaría en ninguno. En la base real no hay ninguna abierta (29 de diciembre, solo lectura).

Van dos migraciones en el mismo PR (`docs/contrato-y-revision.md` §10): la primera carga lo anterior y cambia las funciones; la segunda borra las cinco. Así, lo que empezó con el texto viejo todavía las encuentra. `private.post_guards` se borra y se crea en la misma transacción, porque gana columnas; conserva su nombre, sus parámetros y el orden de las de hoy.

Pruebas: las que nombran lo borrado le preguntan a la dueña, sin quitar ningún caso. Las que simulan que pasaron horas cambiando la hora de un acta recargan las estancias con `supabase/tests/dos_conexiones/comun/mover_los_hechos.sql`; la app nunca cambia un acta, así que la base no lo hace sola. La deducción de hoy queda copiada en `supabase/tests/dos_conexiones/comun/deduccion_de_antes.sql`, solo como juez de las pruebas de la parte 1. Dos pruebas de rondas tenían al mismo guarda en dos puestos a la vez: ahora pasa de uno al otro.

**Velocidad.** La dueña guarda su plan en la conexión en vez de armarlo en cada pregunta. En la misma base local, con 60 relevos: la dueña baja de 13,4 a 0,8 ms, y a quién le llega el SOS (`private.panic_peers`) queda igual (15,6 y 14,0 ms). Sin eso, el SOS subía a 30.

La app no cambia: sin APK nuevo.

## Qué cambia para la gente

Isaac lo ve antes de fusionar, porque cambia a quién se le pide algo y quién sale en el SOS.

| Situación | Hoy | Con esto |
|---|---|---|
| Ana recibe en otro sitio y no entregó Garita | La alarma la cuenta en el nuevo; la tarjeta, el SOS, las fotos y las rondas, en los dos | Solo en el nuevo, en todas partes |
| Relevaron a Ana, o la administración le cerró el turno, y piden una foto sin elegir a quién | Se le pide a Ana | Se le pide al último que recibió y sigue teniendo su puesto. Si nadie lo tiene, no se pide |
| Sahir ya cubre Garita y alguien le cambia el puesto o la hora a ese turno | Sahir deja de contar en Garita | Sigue contando donde está |
| Nadie recibió un puesto nuevo que tenía turno | "Puesto sin guarda", sin decir quién faltó | La misma alerta, a los mismos minutos y a los mismos, con el nombre del guarda del turno y su conversación |
| Juan llegó, lo cambiaron por otro y ya había entregado (D6) | Cuenta cubriendo | No cuenta: entregó |
| Ana lleva 15 días sin volver a recibir y sin turno | Deja de contar por la fecha del acta | Deja de contar por las 14 horas, como cualquiera; si sigue reportando, sigue |

No cambia a qué rol le suena ninguna alerta, ni sus minutos, ni quién puede hacer algo.

## Mensajes

Ninguno nuevo y ningún texto cambia. La roja del puesto nuevo dice lo mismo; ahora trae al guarda.

## Qué no cambia, y por qué

| Se queda | Motivo |
|---|---|
| Cómo termina la cobertura de un guarda enviado; Eva con un puesto propio y otro cubierto | Es "quién va a cubrir", el cambio siguiente. Aquí contesta lo mismo que hoy |
| Las 14 horas (falla 70) | Cambio siguiente |
| El cupo de `private.handover_displace` y `private.submit_handover_do` | Es "¿cabe uno más?", no quién está. Un puesto ya lleva uno solo (PR 260); las líneas viejas salen con las demás que lo leen, en el paso 3 |
| Qué teléfono es el del turno | Tiene su propia dueña y su propio diseño |
| `private.patrol_round_for`, `private.track_turn`, `private.track_round` | Preguntan dónde estaba alguien a la hora en que **tocó** el punto; la estancia guarda la hora de entrada. Las lleva el PR 277 |
| `private.patrol_tick`: 15 minutos después de un cambio de guarda | Es un plazo desde un acta, no quién está |
| `private.guard_duty_lost`, `public.guard_duty_ended`, `public.my_cover_off`, `private.cover_was_first`, `private.cover_release`, `private.cover_off_text`, `private.alert_who_goes`, `private.shift_end_close`, `private.post_no_shift`, la última acta en `public.guard_context` | Cuentan qué pasó (quién lo relevó, a qué hora, qué dijo el acta), no quién está |
| "¿Falta alguien?", el letrero "Sin guarda" del tablero y `private.post_short_tick` | Paso 3 |
| Pánico: `private.panic_peers` y lo demás | Mismo texto. Recibe la lista corregida de `private.post_holders` |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Nadie ha recibido Garita: alarma, tarjeta, SOS, foto y ronda dicen que no hay nadie. Ana recibe: las cinco dicen Ana | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C2 | Beto recibe con Ana ahí: las cinco dicen Beto, y la foto sin elegir a quién se le pide a él | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C3 | Beto cambia de Garita a Portón: Garita queda sin nadie y Portón con Beto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C4 | Beto entrega: no queda nadie y no se le pide foto a nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C5 | Ana recibe en otro sitio sin entregar: en Garita ya no está para nadie y en Bodega está para todas; si se pregunta por ella, tiene un solo puesto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C6 | La administración le cierra el turno a Ana: no está y no se le pide foto. Si queda otro guarda en el sitio, se le pide a él | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C7 | Desactivan la cuenta de Ana: no está en ningún puesto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C8 | Sahir va en camino: no está. Llega: cuenta para la alarma y la ronda. Sin acta no lo tiene a su cargo: ni SOS del puesto ni foto, como hoy | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C9 | Le cambian el puesto al turno que Sahir ya cubre: sigue contando donde está, y no aparece en el otro | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C10 | Leo recibe el puesto que cubre Sahir: Sahir deja de cubrir y las cinco dicen Leo | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C11 | Eva tiene Portón y cubre Garita: cuenta en los dos, como hoy | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C12 | Juan toca "Llegué" sin señal, entrega, y después entra el aviso: ya no está | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C13 | Sahir sale del sitio: a los 4 minutos cuenta, a los 6 no, y si vuelve cuenta otra vez | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C14 | Sin turno, la recepción vence a las 14 horas: a las 13:59 no, a las 14:01 sí | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C15 | Ana vuelve a recibir su puesto dos veces: lo tiene desde la primera | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C16 | Un puesto nuevo que nadie recibió, con turno: por los dos relojes y en los dos órdenes, la alerta trae al guarda del turno, el puesto y la misma falta | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C17 | Un puesto nuevo sin turno: no se nombra a nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C18 | Ningún rol puede llamar a la dueña ni a sus recortes | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C19 | Ninguna función nombra a las cinco borradas | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C20 | Ana recibió hace 16 días: sin turno y sin reportar no cuenta; con turno en curso, sigue siendo su puesto para todas | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C21 | Una función nueva que lea actas, cierres, llegadas o estancias para decidir quién está: el vigilante la encuentra. Y si una de la lista deja de leerlas, pide tacharla | `supabase/tests/una_regla_un_dueno.sql` |
| C22 | Una recepción y una llegada de antes del 26 de diciembre, sin estancia: la migración las anota con su hora, y la dueña las cuenta | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C23 | Todos los órdenes en que pueden entrar los hechos de una persona: la dueña contesta lo que quedó guardado | `supabase/tests/estancias_en_cualquier_orden.sql` |
| C24 | Dos personas reciben, llegan o entregan en el mismo segundo: nadie queda en dos puestos ni se traba | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C25 | Se publica con guardas recibiendo y alertas abiertas: ninguna acción falla, ni entre la primera migración y la segunda | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C26 | Las alertas de hoy y las de después son las mismas, salvo el guarda que ahora trae la del puesto nuevo | `supabase/tests/hecho_antes_y_despues.sql` |
| C27 | Cada rol ve lo mismo del mismo puesto | `supabase/tests/coherencia_roles.sql` |
| C28 | En la web: "Puesto sin guarda" de un puesto nuevo abre con su conversación, y al guardar "Voy a cubrir" la pantalla sigue abierta, nazca del reloj que nazca | `e2e/simulacro.js` |

## Comprobado antes de pedir la revisión

En una base local, con un prototipo (no está en el repositorio): C1 a C20 en rojo donde hoy falla y en verde con el cambio. Un comparador corre además 119 recorridos de turno completos en las dos versiones; en los primeros 65, la única diferencia es el guarda que ahora trae la roja del puesto nuevo.
