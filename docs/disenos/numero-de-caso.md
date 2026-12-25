# Diseño: el número de caso se da al final y en un solo lugar

PR propio, después del 237 (el hecho de la alerta como dato) y antes del 226. Contrato de alertas v2, §1 y §8: "Caso = la misma alerta con número"; nace con un pánico o un incidente, cuando llega al último paso, cuando falta decidir, cuando se cierra con falta o cuando alguien toca "Abrir caso". No cambia ninguna de esas reglas: hoy no se cumplen en todos los casos, y aquí sí.

En una frase: cada acción termina todo lo suyo y, justo antes de guardarse, una sola función mira qué alertas quedaron siendo un caso y les pone número. Si en ese momento no se puede, la acción se guarda igual y el número llega segundos después.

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

**Falla 4: textos que dan por hecho que hay número.** Ocho funciones escriben "caso #" cada una por su cuenta. Si no hay número sale "No atendió la alerta #?", "(caso #?)", "caso ? · verbal" o, al guarda, "Caso # · Llamada de atención verbal".

## Función dueña de la regla

| Regla | Lo único que la decide |
|---|---|
| ¿Esta alerta quedó siendo un caso? | `private.alert_is_case(alerta)`, nueva. Mira cómo está la alerta; junta lo que hoy miran los tres sitios |
| ¿Nace siendo un caso? | `private.alert_born_case(alerta)`, la de hoy; ahora lee un dato de la tabla de hechos (`private.alert_kinds.born_case`) y no una lista escrita en la función. Se pregunta solo al nacer |
| Ponerle el número, una sola vez, y qué pasa si no se puede | `private.alert_number(alerta)`, nueva: la única que pide un número a `private.next_case_no`, salvo el pánico |
| Cuándo se le pone | El disparador `trg_alert_number`, nuevo, que corre al final de la acción, justo antes de guardarla |
| Los que quedaron esperando | `private.alert_number_todo`, tabla nueva, y su reloj `private.alert_number_tick` |
| Cómo se nombra un caso en un texto | `private.case_ref(número)`, nueva: " #12", o nada si no tiene número |

## Cómo decide

**Al nacer** recibe número si el hecho nace siendo un caso. Son cuatro: pánico, incidente reportado, informe del guarda y novedad convertida en incidente. En una empresa con el motor nuevo apagado, todas, como hoy.

**Al nacer y en cada cambio** recibe número si quedó así, que son las condiciones de hoy (`private.alert_is_case`):
1. Está en manos del administrador.
2. Terminó y falta que una persona decida si hubo falta.
3. Se cerró con falta. Solo una falta puede tener consecuencia, así que toda consecuencia queda en un caso con número.

Como "nació siendo un caso" no se vuelve a preguntar, un informe viejo ya cerrado no recibe número porque alguien cambie otra cosa de su fila.

"Abrir caso" no pasa por esas preguntas: es una persona que lo pide. `public.alert_case_open` llama a `private.alert_number` como último paso y contesta el número en el momento, como hoy.

**Por qué al final.** El disparador se apunta cuando la alerta nace o cambia y corre cuando la acción ya terminó. En ese momento mira cómo quedó la alerta, no cómo iba a la mitad. Todas las alertas que va a numerar ya las tiene tomadas esa misma acción, así que después de tomar la numeración no espera a nadie. Es el paso 6 del orden único de candados. Ese diseño prohibía los disparadores que corren al final; ahora acepta este, con su nombre, y dice qué puede tocar (`docs/disenos/candado-del-puesto.md`, "Formas aceptadas", que cambia en este PR).

**Si no se puede numerar, no se pierde nada.** Al guardar no corre el límite de tiempo de la acción, y un error ahí ya no lo atrapa nadie: tumbaría un latido o la vuelta entera de un reloj. Por eso `private.alert_number` tiene su propio límite:
1. Espera la numeración 2 segundos como mucho, una sola vez por acción. Un reloj que sube 5 alertas con la numeración ocupada tardó 2,0 segundos en total, no 10.
2. Si no la consigue, o falla cualquier otra cosa al numerar, deshace solo eso, anota la alerta en `private.alert_number_todo` con el motivo y la acción se guarda.
3. `private.alert_number_tick` pasa cada 20 segundos y les pone el número sin esperar a nadie. Si una lleva más de un minuto, lo anota en la lista de fallos del servidor.

La única que no se guarda sin número es "Abrir caso", porque pedir el número es toda la acción: la persona lee qué pasó y que lo toque otra vez.

**El pánico.** Al nacer pide su número sin esperar; si está ocupada nace sin él y se lo pone `private.panic_finish`, como hoy. Y si alguien lo sube o lo cierra con falta antes, lo recibe en esa misma acción, también como hoy: `trg_alert_number` lo mira en los cambios y no al nacer.

**Nada cambia de regla.** El dato `born_case` es aparte de la regla con la que suena cada alerta. Lo probé también de la otra forma, cambiando la regla del informe a "incidente": entonces el guarda que mandó el informe empezaba a recibir avisos cuando un supervisor respondía. Eso cambia a quién le llega, así que no va.

## Qué se borra

| Dónde | Qué se quita | Qué queda |
|---|---|---|
| `private.alert_becomes_case` y su disparador `trg_alert_becomes_case` | todo | `private.alert_is_case` y `trg_alert_number` |
| `private.consequence_gives_case_no` y su disparador `trg_consequence_case_no` | todo | nada: una consecuencia solo existe en una falta, y esa ya recibió su número al cerrarse. En la base real no hay ninguna falta ni consecuencia sin número |
| `private.alert_assign_case_no` | todo lo que no es pánico | solo el pánico |
| `private.alert_born_case` | la lista de hechos escrita en la función | el dato `born_case` |
| `public.alert_case_open` | pedir el número por su cuenta | llama a `private.alert_number` |

## Qué más cambia

- `private.alert_kinds` gana la columna `born_case`.
- `public.alerts` gana `trg_alert_number` y `trg_hand_cut_note` y pierde `trg_alert_becomes_case`; `public.case_consequences` pierde `trg_consequence_case_no`. Ninguna de las dos gana, pierde ni cambia una columna ni un permiso.
- `private.alert_number_last`, la función que corre `trg_alert_number`: hace las dos preguntas y llama a `private.alert_number`.
- `private.alert_number_todo`, sin permiso para nadie con sesión, y el reloj `alert-number`, cada 20 segundos.
- `private.hand_cut_after_close` escribe en la alerta vieja "Sigue en el caso #12, con el administrador" a mitad de la acción, cuando el número todavía no existe. Esa línea pasa a `private.hand_cut_note`, con su disparador `trg_hand_cut_note`: se escribe cuando la alerta nueva recibe su número. El texto es el mismo.
- `public.mark_arrival` cierra la alerta de tardanza antes de anotar la llegada. Mismas líneas, otro orden.
- Nombran el caso con `private.case_ref`: `private.supervisor_idle_tick`, `public.submit_incident_report`, `public.case_consequence_set`, `public.case_consequence_answer`, `public.alert_unread` y `private.alert_return_settle`. `public.alert_unread` corre con el permiso de quien la abre, así que quien tiene sesión puede ejecutar `private.case_ref`, que solo convierte un número en " #12"; las demás funciones nuevas, nadie. En `public.case_close` se borra "Se cerró el caso #…", que nunca se usaba: ese aviso solo sale con falta y ya tiene su propio texto.
- `lib/screens/sites/case_panel.dart`: "Abrir caso" muestra el motivo que escribe el servidor para la persona. Un error técnico sigue saliendo como "No se pudo abrir el caso. Intenta de nuevo."
- `docs/disenos/candado-del-puesto.md`: la forma aceptada nueva, K10, el paso 6 y las dos excepciones, que dejan de existir.
- `supabase/tests/dos_conexiones/comun/orden_de_candados.py` conoce `trg_alert_number` por su nombre, su tabla y su función, y lo recorre al final de cada acción, con todo lo que ella ya tomó. "Tocar otra alerta después de numerar" deja de tener lista: siempre es rojo. En `candados_lista.txt`, los 47 renglones de "numero" pasan a llamarse "segunda": acciones que toman dos alertas, que es otra cosa y se ordena en el PR de la dueña única.
- `orden_de_candados_por_parejas.sh` se queda sin lista de excepciones: un choque en esas 13 parejas pasa a ser rojo.

**Alertas ya guardadas.** La migración no reparte números. Medido en la base real, solo lectura: ninguna abierta que sea un caso está sin número, y ninguna falta tampoco. En las cerradas no se toca nada.

## Cómo se publica
Dos migraciones seguidas, como manda `docs/contrato-y-revision.md` §10. No necesita función de servidor ni APK nuevo: la app ya muestra el número cuando existe, y la anterior funciona igual.
1. **La primera solo agrega.** La columna, la tabla, las funciones nuevas y el reloj. Las que nombran un caso aceptan que todavía no haya número. El número se sigue dando como hoy.
2. **La segunda cambia quién numera.** Espera a que termine lo que venía de antes, toma `alerts` y `case_consequences` juntas (0,8 segundos como mucho, 10 intentos: con más de 1, la base podría cortar la acción de la persona en vez de la publicación), quita los dos disparadores viejos y pone `trg_alert_number`.

**Por qué dos.** Un latido con el teléfono cortado a mano que empieza antes de publicar usa el texto viejo de `private.hand_cut_after_close`, que busca el número a mitad de la acción. En un solo paso no lo encuentra, falla, y la alerta "Cortado a mano" no nace nunca. Medido así, con la tabla ya tomada: en un paso se pierde; en dos, nace con su número y la vieja dice una sola vez en qué caso sigue. La línea "Sigue en el caso" cambia de dueña en la segunda y no en la primera: si no, ese latido la escribiría dos veces.

## Mensajes por rol

| Rol | Qué lee distinto |
|---|---|
| Administrador, supervisor, monitoreo | "Expediente #12" en el informe del guarda, en la novedad convertida en incidente y en "Dijo que cubría y no ha llegado", que hoy salen sin número |
| Administrador | "No atendió la alerta Ronda no hecha en Garita" en vez de "No atendió la alerta #? Ronda no hecha en Garita", si esa alerta no tiene número |
| Supervisor, administrador, monitoreo (bitácora del sitio) | "Informe del guarda: …" en vez de "Informe del guarda (caso #?): …", si el pánico todavía no tiene número |
| Guarda | "Sin señales del guarda · Llamada de atención verbal · …" en vez de "Caso # · Llamada de atención verbal · …", si el caso todavía no tiene número. Con número, lo mismo que hoy |
| Quien toca "Abrir caso" y la numeración sigue ocupada a los 2 segundos | "No se pudo abrir el caso porque el sistema está ocupado en este momento. No cambió nada: espere unos segundos y tóquelo otra vez." Hoy sale un error técnico |
| Quien toca "Abrir caso" y el número falla por otra cosa | "No se pudo abrir el caso por una falla del sistema. No cambió nada. Avise a soporte con este motivo: …" |
| Quien toca "Abrir caso" en una alerta que ya no existe | "Esta alerta ya no existe. Vuelva a la lista de alertas y actualícela." |

## Límites

- Los números se reparten en el orden en que las acciones se guardan. Dos alertas de la misma acción pueden llevar sus números en otro orden que hoy. Nunca se repiten ni se saltan por esto.
- Una alerta juntada a otra no recibe número: es la otra la que lo lleva, como hoy.
- Lo normal es que la alerta llegue a la app ya con su número, porque las dos cosas se guardan juntas. Si la numeración estaba ocupada más de 2 segundos, sale sin número y aparece solo, en 20 segundos o menos.
- Tomar dos alertas en la misma acción sigue sin tener un orden escrito. No lo crea ni lo arregla este PR; ver `docs/disenos/candado-del-puesto.md`.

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
| C11 | Una falta espera su número y el administrador le pone consecuencia | Se guarda; el guarda lee el título de la alerta y nunca "Caso #" solo; el número llega y no se repite | `supabase/tests/numero_de_caso.sql` |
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
| C23 | Una función nueva pide el número y después toca otra alerta, un puesto o un turno; aparece otro disparador que corre al final, o el mismo nombre en otra tabla; la función del final toca otra alerta; una función cambia cuándo corre | Cada una sale en rojo con su nombre | `supabase/tests/dos_conexiones/orden_de_candados.sh` |
| C24 | "Marcar llegada" sobre un guarda que llegó tarde | La llegada, la hora, el motivo y el cierre de la tardanza quedan como hoy | `supabase/tests/numero_de_caso.sql` |
| C25 | "Marcar llegada" cuando el turno no la admite | La rechaza con su motivo y la alerta de tardanza sigue abierta | `supabase/tests/numero_de_caso.sql` |
| C26 | Los 408 casos de la comparación con la base de hoy | Solo cambian el informe, la novedad y "Dijo que cubría", y solo en el número. A nadie le llega un aviso más ni uno menos | `supabase/tests/hecho_antes_y_despues.sql` |
| C27 | Otra función decide si una alerta es un caso, o pide un número por su cuenta | Sale en rojo y dice cuál | `supabase/tests/una_regla_un_dueno.sql` |
| C28 | Nadie con sesión puede ponerse un número ni llamar a las funciones que numeran; la lista de sin leer se abre | Permiso denegado para los cuatro roles, y los tres que la usan abren su lista | `supabase/tests/numero_de_caso.sql` |
| C29 | Llega un latido con el teléfono cortado a mano y la numeración está ocupada 6 segundos | El latido se guarda en unos 2 segundos y la alerta nace sin número; el reloj se lo pone y la vieja dice "Sigue en el caso" con ese número | `supabase/tests/dos_conexiones/numero_ocupado.sh` |
| C30 | Un reloj sube cinco alertas de dos empresas con la numeración ocupada | Las cinco suben y sus avisos salen. Espera 2 segundos en total, no por cada una. El reloj les pone número, cada empresa con los suyos | `supabase/tests/dos_conexiones/numero_ocupado.sh` |
| C31 | El reloj pasa y alguien tiene tomada una de las que esperan | No espera: numera las demás y esa queda para la vuelta siguiente | `supabase/tests/dos_conexiones/numero_ocupado.sh` |
| C32 | Una lleva más de un minuto sin número | Queda anotado en la lista de fallos del servidor, con el motivo | `supabase/tests/numero_de_caso.sql` |
| C33 | "Abrir caso" con la numeración ocupada | Lee que lo toque otra vez; no queda nada a medias ni un número gastado | `supabase/tests/dos_conexiones/numero_ocupado.sh` |
| C34 | Un pánico nació sin número y alguien lo sube antes de que pase su reloj | Recibe número en esa misma acción, y el reloj no le da otro | `supabase/tests/dos_conexiones/numero_ocupado.sh` |
| C35 | Alguien cambia una fila de un informe viejo cerrado sin número | Sigue sin número | `supabase/tests/numero_de_caso.sql` |
| C36 | Se publica mientras un latido con corte a mano, un pánico y tres avisos esperan la tabla, en cada una de las dos migraciones | Todo entra al primer intento y queda lo mismo que en calma. En un solo paso, la alerta del corte se pierde y sale en rojo | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |

**Cómo se prueba algo que pasa al guardar.** Las pruebas corren cada archivo en una sola acción y al final la deshacen, así que el momento de guardar nunca llega. Donde la prueba mira el número, primero adelanta ese momento con la orden de la base para eso (`set constraints all immediate`) y enseguida la devuelve a su lugar (`set constraints all deferred`). Si no, desde ahí todo se numeraría a mitad de la acción y la prueba daría verde donde la real no tiene número. C26 lo hace después de cada paso. C12, C22, C29 a C31, C33, C34 y C36 sí guardan de verdad, con dos conexiones. En `supabase/tests/nucleo_alertas_paso_3.sql`, el paso N6 deja por decidir una alerta de "Sin señales", algo que ninguna función hace; pasa a ser una tardanza, que es la que sí queda por decidir.

**Medido con un modelo en base local** (sobre la base con el PR 237): 13 parejas, 520 cruces, 0 choques; de los 408 casos solo cambian los que dice C26, siempre en el número o en el texto que lo nombraba; el guion del orden, corregido, lee las 771 funciones y no encuentra nada hacia atrás ni después del número; C29, C33 y C34 corridos como están escritos; C30, con cinco alertas de una sola empresa; C36, con el latido solo. Lo que falta de esos dos, y los demás casos, se miden al programar.
