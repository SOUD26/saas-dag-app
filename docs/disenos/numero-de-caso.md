# Diseño: el número de caso se da al final y en un solo lugar

PR propio, después del 237 (el hecho de la alerta como dato) y antes del 226. Contrato de alertas v2, §1 y §8: "Caso = la misma alerta con número"; nace con un pánico o un incidente, cuando llega al último paso, cuando falta decidir, cuando se cierra con falta o cuando alguien toca "Abrir caso". No cambia ninguna de esas reglas: hoy no se cumplen en todos los casos, y aquí sí.

En una frase: cada acción termina todo lo suyo y, justo antes de guardarse, una sola función mira qué alertas quedaron siendo un caso y les pone número.

**A quién le cambia algo.** A nadie le suena distinto y nadie puede hacer más ni menos. Administrador, supervisor y monitoreo ven con número tres alertas que hoy salen sin él. Y deja de fallar en silencio, o con un error técnico, cuando dos personas tocan el mismo puesto en el mismo segundo.

## Causa raíz

Nace en la base. Que una alerta sea un caso se decide en tres sitios, cada uno por su lado: al crearla (`private.alert_assign_case_no`), al cambiarla (`private.alert_becomes_case`) y al ponerle consecuencia (`private.consequence_gives_case_no`). Cada uno pide el número en ese momento, a mitad de la acción.

**Falla 1: casos sin número.** Los tres sitios no miran lo mismo.
- "Informe del guarda" (también con heridos o armas) y "Novedad convertida en incidente" son incidentes y nacen sin número, porque al crearlas solo se reconocen dos hechos: pánico e "Incidente reportado".
- "Dijo que cubría y no ha llegado" nace ya en manos del administrador. Quien mira si llegó al último paso solo mira los cambios, no lo que nace así. Queda sin número hasta que alguien la toca.

**Falla 2: dos personas a la vez.** La numeración es una sola para todos y queda tomada hasta que la acción se guarda. Si la acción la toma a la mitad y después necesita otra alerta que tiene otra persona, las dos se esperan y la base corta a una. Pasa con el mismo puesto con dos alertas abiertas. Medido en una base local, 40 intentos de cada pareja:

| A la vez | Hoy | Con este diseño |
|---|---|---|
| "Subir" contra "Llegué" | 8 | 0 |
| "Cerrar caso" con falta contra "Llegué" | 3 | 0 |
| "Subir" contra la llegada que marca sola el teléfono | 2 | 0 |
| "Cerrar caso" con falta contra la llegada que marca sola el teléfono | 3 | 0 |
| "Cerrar caso" con falta contra iniciar turno, con una supervisora en camino | 1, y la ida de la supervisora no terminó | 0 |
| Otras cinco parejas de "Subir", "Cerrar" y "Abrir caso" contra recibir e iniciar turno | 0 en esta tanda; hasta 2 de 40 en otras | 0 |

Lo peor no es el error que ve una persona: es que Luis recibe Garita y a la supervisora que iba en camino no le llega el aviso de que ya no vaya.

**Falla 3: "Marcar llegada" va al revés que las demás.** `public.mark_arrival` anota la llegada en el turno y después cierra la alerta de tardanza. Las otras cierran la alerta y después anotan. Contra "Recibir", 15 choques de 40; contra "Cerrar caso", 9; contra iniciar turno, 5. Con este diseño, 0 en las tres. Es la misma causa de fondo, dos acciones que toman lo mismo en distinto orden, y se había dejado para este PR.

**Falla 4: textos que dan por hecho que hay número.** "No atendió la alerta #?" en el aviso de supervisor sin actividad, y "(caso #?)" en el informe de un guarda cuyo pánico todavía no tiene número.

## Función dueña de la regla

| Regla | Lo único que la decide |
|---|---|
| ¿Esta alerta es un caso? | `private.alert_is_case(alerta)`, nueva. Junta lo que hoy miran los tres sitios |
| ¿Nace siendo un caso? | `private.alert_born_case(alerta)`, la de hoy; ahora lee un dato de la tabla de hechos (`private.alert_kinds.born_case`) y no una lista escrita en la función |
| Ponerle el número, una sola vez | `private.alert_number(alerta)`, nueva: la única que pide un número a `private.next_case_no`, salvo el pánico |
| Cuándo se le pone | El disparador `trg_alert_number`, nuevo, que corre al final de la acción, justo antes de guardarla |
| Cómo se nombra un caso en un texto | `private.case_ref(alerta)`, nueva: " #12", o nada si no tiene número |

## Cómo decide

`private.alert_is_case` contesta sí con cualquiera de estas, que son las de hoy:
1. Nació siendo un caso. Los hechos que nacen así son cuatro: pánico, incidente reportado, informe del guarda y novedad convertida en incidente. En una empresa con el motor nuevo apagado, todas, como hoy.
2. Está en manos del administrador.
3. Terminó y falta que una persona decida si hubo falta.
4. Se cerró con falta.
5. Tiene una consecuencia.

"Abrir caso" no pasa por esa pregunta: es una persona que lo pide. `public.alert_case_open` llama a `private.alert_number` como último paso, cuando ya tiene tomada la alerta, y contesta el número en el momento, como hoy.

**Por qué al final.** El disparador se apunta cuando la alerta nace o cambia y corre cuando la acción ya terminó. En ese momento mira cómo quedó la alerta, no cómo iba a la mitad. Todas las alertas que va a numerar ya las tiene tomadas esa misma acción, así que después de tomar la numeración no espera a nadie. Es el paso 6 del orden único de candados (`docs/disenos/candado-del-puesto.md`), y con esto deja de tener excepciones.

**El pánico no cambia.** Sigue pidiendo su número al nacer sin esperar; si la numeración está ocupada, nace sin número y se lo pone `private.panic_finish`. El disparador nuevo no lo toca. Es la única alerta que recibe su número de otra forma, y a propósito: un pánico no espera a nadie.

**Nada cambia de regla.** El dato `born_case` es aparte de la regla con la que suena cada alerta. Lo probé también de la otra forma, cambiando la regla del informe a "incidente": entonces el guarda que mandó el informe empezaba a recibir avisos cuando un supervisor respondía. Eso cambia a quién le llega, así que no va.

## Qué se borra

| Dónde | Qué se quita | Qué queda |
|---|---|---|
| `private.alert_becomes_case` y su disparador `trg_alert_becomes_case` | todo | `private.alert_is_case` y `trg_alert_number` |
| `private.consequence_gives_case_no` y su disparador `trg_consequence_case_no` | todo | lo mismo: al poner la consecuencia se apunta el disparador del final |
| `private.alert_assign_case_no` | todo lo que no es pánico | solo el pánico |
| `private.alert_born_case` | la lista de hechos escrita en la función | el dato `born_case` |
| `public.alert_case_open` | pedir el número por su cuenta | llama a `private.alert_number` |

## Qué más cambia

- `private.alert_kinds` gana la columna `born_case`.
- `trg_consequence_number`, disparador nuevo en `case_consequences`, y `private.alert_number_last`, la función que corren los dos disparadores del final: pregunta a `private.alert_is_case` y llama a `private.alert_number`.
- `private.hand_cut_after_close` escribe en la alerta vieja "Sigue en el caso #12, con el administrador" a mitad de la acción, cuando el número todavía no existe. Esa línea pasa a `private.hand_cut_note`, con su disparador `trg_hand_cut_note`: se escribe cuando la alerta nueva recibe su número. El texto es el mismo.
- `public.mark_arrival` cierra la alerta de tardanza antes de anotar la llegada. Mismas líneas, otro orden.
- `private.supervisor_idle_tick` y `public.submit_incident_report` nombran el caso con `private.case_ref`.
- `supabase/tests/dos_conexiones/comun/candados_lista.txt`: la lista "numero" (47 funciones que hoy lo piden a mitad de la acción) y la de "Marcar llegada" quedan vacías. En `orden_de_candados_por_parejas.sh`, la lista de excepciones también: un choque en esas 13 parejas pasa a ser rojo.

**Alertas ya guardadas.** Las que hoy están abiertas y son un caso sin número lo reciben cuando alguien las toque, como hoy. La migración no reparte números por su cuenta: escribiría en alertas que nadie está mirando y mandaría cambios a todos los teléfonos. En las cerradas no se toca nada.

**Publicación.** Una migración. No necesita función de servidor ni APK nuevo: la app ya muestra el número cuando existe. La app anterior funciona igual.

## Mensajes por rol

| Rol | Qué lee distinto |
|---|---|
| Administrador, supervisor, monitoreo | "Expediente #12" en el informe del guarda, en la novedad convertida en incidente y en "Dijo que cubría y no ha llegado", que hoy salen sin número |
| Administrador | "No atendió la alerta Ronda no hecha en Garita" en vez de "No atendió la alerta #? Ronda no hecha en Garita", si esa alerta no tiene número |
| Supervisor, administrador, monitoreo (bitácora del sitio) | "Informe del guarda: …" en vez de "Informe del guarda (caso #?): …", si el pánico todavía no tiene número |
| Guarda | Nada. Su lista de alertas dice el número si lo hay, como hoy |

## Límites

- Los números se reparten en el orden en que las acciones se guardan. Dos alertas de la misma acción pueden llevar sus números en otro orden que hoy. Nunca se repiten ni se saltan por esto.
- Una alerta juntada a otra no recibe número: es la otra la que lo lleva, como hoy.
- Entre que la alerta se guarda y la app la recibe no hay un momento sin número: las dos cosas se guardan juntas. La app puede recibir dos cambios seguidos de la misma alerta.
- Si la numeración está tomada por otra acción, la que espera lo hace al final y con todo hecho; si se acaba su tiempo, no se guarda nada y la persona ve el error, como hoy. Ahora la espera es más corta, porque nadie retiene la numeración mientras hace otra cosa.

## Casos

| N.º | Qué pasa | Qué tiene que pasar | Prueba |
|---|---|---|---|
| C1 | Un guarda manda un informe sin ningún pánico abierto ni reciente | Nace una alerta con número | `supabase/tests/numero_de_caso.sql` |
| C2 | El informe trae heridos o armas | Igual, en rojo y con número | `supabase/tests/numero_de_caso.sql` |
| C3 | El guarda manda un informe con un pánico abierto en su sitio | Se adjunta al pánico: no nace otra alerta ni otro número | `supabase/tests/numero_de_caso.sql` |
| C4 | El informe es de un pánico ya cerrado | Mismo caso, sin reabrirlo y sin otro número | `supabase/tests/numero_de_caso.sql` |
| C5 | El teléfono manda dos veces el mismo informe | Una alerta, un número y ningún número gastado | `supabase/tests/numero_de_caso.sql` |
| C6 | Un supervisor convierte una novedad en incidente; toca dos veces | Una alerta con número, el mismo las dos veces | `supabase/tests/numero_de_caso.sql` |
| C7 | "Dijo que cubría y no ha llegado" nace ya con el administrador | Nace con número | `supabase/tests/numero_de_caso.sql` |
| C8 | Una alerta pasa al administrador, sola o porque alguien la sube | Recibe número | `supabase/tests/numero_de_caso.sql` |
| C9 | Una tardanza termina y falta decidir si es falta | Recibe número | `supabase/tests/numero_de_caso.sql` |
| C10 | Se cierra con falta | Recibe número; justificada, no | `supabase/tests/numero_de_caso.sql` |
| C11 | Se le pone consecuencia a un caso cerrado con falta de antes, sin número | Recibe número | `supabase/tests/numero_de_caso.sql` |
| C12 | "Abrir caso", una y otra vez, y dos personas a la vez | Un solo número; a la segunda le dice quién lo abrió y a qué hora | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C13 | Una foto pedida se tomó a tiempo y llega tarde por falta de señal | Se cierra sola como justificada y sin número, como hoy | `supabase/tests/numero_de_caso.sql` |
| C14 | Un aviso común nace, se atiende y se arregla solo | Nunca tiene número | `supabase/tests/numero_de_caso.sql` |
| C15 | Pánico con la numeración libre, y con la numeración ocupada | Igual que hoy: con número al nacer, o segundos después; nunca espera | `supabase/tests/panico_en_dos_tiempos.sql` |
| C16 | Un reloj sube varias alertas en una vuelta | Cada una con su número, sin repetir ni saltar, y una empresa no usa los de otra | `supabase/tests/numero_de_caso.sql` |
| C17 | La acción falla después de escribir la alerta | No queda la alerta y no se gastó número | `supabase/tests/numero_de_caso.sql` |
| C18 | La empresa tiene el motor nuevo apagado | Todas nacen con número, como hoy | `supabase/tests/numero_de_caso.sql` |
| C19 | Un guarda corta el teléfono a mano y su alerta ya estaba cerrada | Nace la nueva con número, y la vieja dice "Sigue en el caso" con ese mismo número | `supabase/tests/numero_de_caso.sql` |
| C20 | El supervisor sin actividad tiene pendiente una alerta sin número, y otra con número | El aviso la nombra sin "#?", y con su número | `supabase/tests/numero_de_caso.sql` |
| C21 | Llega un informe de un pánico que todavía no tiene número | La bitácora no dice "#?" | `supabase/tests/numero_de_caso.sql` |
| C22 | Las 13 parejas que hoy pueden chocar, 40 veces cada una | Ningún choque, y ninguna ida de supervisora sin terminar | `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C23 | Una función nueva pide el número a mitad de su acción | Sale en rojo con su nombre: la lista de excepciones está vacía | `supabase/tests/dos_conexiones/orden_de_candados.sh` |
| C24 | "Marcar llegada" sobre un guarda que llegó tarde | La llegada, la hora, el motivo y el cierre de la tardanza quedan como hoy | `supabase/tests/numero_de_caso.sql` |
| C25 | "Marcar llegada" cuando el turno no la admite | La rechaza con su motivo y la alerta de tardanza sigue abierta | `supabase/tests/numero_de_caso.sql` |
| C26 | Los 408 casos de la comparación con la base de hoy | Solo cambian el informe, la novedad y "Dijo que cubría", y solo en el número. A nadie le llega un aviso más ni uno menos | `supabase/tests/hecho_antes_y_despues.sql` |
| C27 | Otra función decide si una alerta es un caso, o pide un número por su cuenta | Sale en rojo y dice cuál | `supabase/tests/una_regla_un_dueno.sql` |
| C28 | Nadie con sesión puede ponerse un número ni llamar a estas funciones | Permiso denegado para los cuatro roles | `supabase/tests/numero_de_caso.sql` |

**Cómo se prueba algo que pasa al guardar.** Las pruebas corren cada archivo en una sola acción y al final la deshacen, así que el momento de guardar nunca llega. Donde la prueba mira el número, primero adelanta ese momento con la orden de la base para eso (`set constraints all immediate`). C12 y C22 sí guardan de verdad, con dos conexiones. En `supabase/tests/nucleo_alertas_paso_3.sql`, el paso N6 deja por decidir una alerta de "Sin señales", algo que ninguna función hace; pasa a ser una tardanza, que es la que sí queda por decidir.
