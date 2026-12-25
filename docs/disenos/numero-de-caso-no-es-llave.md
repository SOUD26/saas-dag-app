# Diseño: tocar una alerta no choca con quien guarda algo en ella

Falla de la base publicada, anterior al PR 226. Contrato de alertas v2, §8 (el número de caso) y orden único de candados (`docs/disenos/candado-del-puesto.md`). No cambia ninguna regla: ni quién puede, ni a quién le suena, ni cuándo se da el número. Segunda versión: la primera solo cambiaba el índice y arreglaba la mitad.

## Causa raíz

Nace en la base. Cada nota, evento, lectura, ronda, falta o justificación apunta a su alerta. Mientras se guarda, la base protege la **llave** de esa alerta (lo que la identifica) y deja cambiar todo lo demás. Quien toma la alerta puede pedirla en dos modos: el suave (`for no key update`: "voy a cambiarla, pero no su llave") convive con esas notas; el fuerte (`for update`: "puede que le cambie la llave o la borre") las espera.

**La alerta se toma en el modo fuerte sin que nadie le cambie la llave.** Entra por dos puertas:

1. **A mano.** 25 funciones la leen con `for update`. Ninguna cambia su llave ni la borra.
2. **Por el índice del número.** `alerts_case_no_uidx` cubre todas las alertas, también las que no tienen número. Para la base, una columna de un índice único completo es parte de la llave, así que ponerle número pide el modo fuerte.

Con eso, dos acciones que tocan la misma alerta se cruzan: la primera guarda una nota y todavía no toma la alerta; la segunda pide el modo fuerte y espera a esa nota; la primera vuelve a la alerta y espera a la segunda. La base corta a una. El orden de candados no lo evita, porque las dos toman la misma alerta: pasa también dentro de una sola acción que ya la tenía en modo suave y después pide el fuerte (`private.shift_end_close` al recibir un puesto).

`docs/disenos/candado-del-puesto.md` ya resolvió esto mismo para puestos y sitios (K1 y K7). La alerta quedó fuera.

**Medido con dos conexiones**, siempre igual: un reloj anota algo en una alerta, espera 1,2 segundos y la vuelve a tocar; en medio, una persona o un teléfono usa otra puerta.

| En medio | Hoy | Con el cambio |
|---|---|---|
| "Abrir caso" | "deadlock detected" | terminan las dos, sin espera |
| "Recibir" el puesto | "deadlock detected" | terminan las dos, sin espera |
| "Llegué" y el latido de quien va | "deadlock detected" en una de las dos alertas del puesto; en la otra esperan 1,2 segundos | terminan las dos, sin espera |
| "Subir" y "Cerrar" el caso | esperan 1,2 segundos | sin espera |
| "Abrir caso" con una nota que tarda 3 segundos | a los 2 segundos lee "No se pudo abrir el caso porque el sistema está ocupado" | el número sale en el momento |

Cuando la base corta, si le toca al reloj se pierde lo que hizo en esa alerta hasta su vuelta siguiente; si le toca a la persona, lee que hubo una falla y tiene que repetir.

**Qué otras fallas salen de lo mismo.** Las 25 funciones y todo lo que da número, contra cualquier tabla que apunta a la alerta. Con una sola nota a medias alcanza.

## Función dueña de la regla

- "Dos casos de una empresa no llevan el mismo número": el índice único `alerts_case_no_uidx` de `public.alerts`

## Cómo decide

- **La alerta se toma siempre en el modo suave.** En las 25 funciones cambian esas palabras y nada más. No hace falta una función que la tome por todas, como la de los puestos: allí había que fijar además el orden entre varias filas, y el de las alertas ya está fijado por el candado del sitio y por identificador. Lo que se vigila es el modo, y lo vigila una prueba en todas las funciones de la base, también en las que se escriban después (C309).
- **El índice cubre solo las alertas que tienen número** (`where case_no is not null`). Cuida exactamente lo mismo, porque las que no tienen número nunca chocaron entre sí. Un índice que cubre una parte de la tabla no forma parte de la llave.
- **Dos acciones que toman la misma alerta se siguen esperando igual que hoy.** El modo suave no convive consigo mismo ni con un cambio de la alerta (C308).

Con uno solo de los dos no alcanza: con el índice y sin las funciones, "Recibir" sigue chocando; con las funciones y sin el índice, choca "Abrir caso".

**Lo que se descartó.** Tomar la alerta con el modo fuerte desde el principio en todas partes: quita el choque, pero vuelve general lo que hoy pasa en 25 funciones, que cada nota y cada lectura esperen a quien atiende la alerta. Volver a intentar cuando choca: es tapar el síntoma. Cambiar solo `private.shift_end_close`, que es la que choca al recibir: es arreglar un caso; las otras 24 siguen frenando a quien escribe.

## Qué pasa si entra una nota justo cuando una función toma la alerta

Hay dos momentos, y los dos quedan resueltos por lo mismo: **sin espera, una nota a medio guardar vale como una que llegó un instante después.**

- **La función ya tenía la alerta y entra la nota.** Hoy la nota espera a que la función termine; con el cambio se guarda al momento. En los dos casos la función decide sin ella, salvo que la nota termine de guardarse antes de que la función la busque: entonces la ve, y decide con lo más reciente.
- **La nota estaba a medias y la función quiere tomar la alerta.** Hoy la función la espera y después la lee; con el cambio no la espera y no la lee. Los relojes que se saltan lo ocupado (`skip locked`) hoy se saltan esa alerta entera hasta la vuelta siguiente, por una nota de cualquiera; con el cambio la atienden a su hora.

Eso solo importa en las funciones que, después de tomar la alerta, leen algo que cuelga de ella. Una por una:

| Función | Qué lee | Qué pasa con una nota en ese instante |
|---|---|---|
| `private.case_escalate_tick` | El último mensaje del guarda: los minutos para subir se cuentan desde ahí | Si el guarda contesta el caso (`public.alert_reply`), esa acción toma la alerta: el reloj se la salta, igual que hoy. Otros mensajes suyos no la toman ("¿Qué pasó?", convertir una novedad en incidente): si uno se está guardando en el mismo instante en que se cumplen los minutos, hoy la alerta espera a la vuelta siguiente y con el cambio sube, igual que si el mensaje hubiera llegado un instante después de subir. Nadie la deja de oír |
| `public.fault_reply`, `public.case_consequence_answer` | Cuántas veces ha escrito el guarda sobre su falta (tope de 3) | Las dos que escriben esas respuestas toman la alerta: se esperan entre sí y no se pasa del tope |
| `public.case_consequence_set` | La falta del caso | La escriben ella, `public.case_consequence_answer` y el cambio de resultado del caso; las tres toman la alerta |
| `private.alert_cause_end`, `private.alert_return_settle`, `public.case_close`, `public.phone_grant_decide` | Si el teléfono registró que lo cortaron a mano (`alert_returns`) | El renglón lo abre `private.alert_cause_end` y el dato del teléfono lo pone `private.alert_return_settle`, las dos con la alerta tomada: se esperan igual que hoy. `private.hand_cut_after_close` lo escribe sobre una alerta que acaba de crear y nadie más ve todavía |
| `private.cover_alert_sync`, `private.cover_fills_post`, `private.post_empty_check`, `private.shift_end_close` | Qué avisos quedaron juntados en el caso (`alert_merged`): si falta otro guarda, y si a este le cerraron el turno | Si otro aviso se está juntando en ese instante, vale como juntado un momento después. Es lo que ya pasa hoy cuando la función toma la alerta primero |
| `private.patrol_missed_alert` | Qué rondas están en el caso | Solo las une ella misma, con la alerta tomada |
| `public.alert_arrive`, `public.alert_respond` | Si el guarda ya escribió en el caso, para saber si le avisa a él también | Si escribe su primer mensaje en ese mismo instante, no le llega ese aviso; hoy la acción lo esperaría y sí. Lo ve igual al abrir el caso. No aplica a un pánico, un incidente ni una foto: en esos siempre se le avisa |
| `private.alarm_repeat_tick`, `private.attend_tick`, `private.panic_finish` | Nada de lo que cuelga de la alerta, pero se saltan lo ocupado | Una nota a medias ya no atrasa la repetición de la alarma ni lo que sigue del pánico hasta la vuelta siguiente |
| `private.entry_scan_add`, `private.outside_to_case`, `public.alert_contact_guard`, `public.alert_reply`, `public.case_change`, `public.case_escalate`, `public.case_reopen` | Nada de lo que cuelga de la alerta | Nada |

Nadie borra alertas (el historial no se borra), así que ninguna nota queda apuntando a una que ya no está. Y si algo la borrara, borrar pide el modo fuerte por sí solo y espera a la nota.

## Qué se borra

- El modo fuerte (`for update`) sobre la alerta en las 25 funciones.
- El índice `alerts_case_no_uidx` que cubría todas las alertas: se rehace con el mismo nombre y su condición.

## Qué más cambia

- **Las 25 funciones, solo en el modo en que toman la alerta:** `private.alarm_repeat_tick`, `private.alert_cause_end`, `private.alert_return_settle`, `private.attend_tick`, `private.case_escalate_tick`, `private.cover_alert_sync`, `private.cover_fills_post`, `private.entry_scan_add`, `private.outside_to_case`, `private.panic_finish`, `private.patrol_missed_alert`, `private.post_empty_check`, `private.shift_end_close`; `public.alert_arrive`, `public.alert_contact_guard`, `public.alert_reply`, `public.alert_respond`, `public.case_change`, `public.case_close`, `public.case_consequence_answer`, `public.case_consequence_set`, `public.case_escalate`, `public.case_reopen`, `public.fault_reply`, `public.phone_grant_decide`. Mismos permisos, mismos mensajes, mismo orden de candados.
- Ninguna tabla, vista, permiso ni pantalla. Las búsquedas por número siguen usando el índice, porque siempre buscan un número concreto.
- `supabase/tests/una_regla_un_dueno.sql`:
  - Nadie toma con `for update` una alerta, sin excepciones (C309). El que miraba puestos, sitios, personas y empresas es el mismo que mira esto; se le corrige que tomaba por una sola frase la consulta que abre un ciclo y la primera de adentro, y acusaba a `private.patrol_tick`, que toma rondas y no alertas.
  - Si una columna es parte de un índice único completo, la tabla tiene otras que apuntan a ella y alguna función cambia esa columna, sale roja y la nombra (C305). Quedan anotadas dos que hoy cumplen eso, con su motivo: `alerts.source_id` en `public.report_rejected_op` (cambia el identificador de un aviso del propio guarda; no se puede limitar el índice porque todas las alertas lo tienen) y `patrol_points.code` en `public.patrol_regenerate_code` (un administrador cambia un solo punto y la acción no toca nada más: puede esperar, pero no cruzarse).
  - R10 pide que `private.cover_alert_sync` vuelva a leer la alerta después de tomarla, y lo busca por sus palabras: pasa a exigir el modo suave en ese mismo lugar. Exige lo mismo que antes y además el modo.

**Fuera de este PR, para que quede dicho.** `public.panic_events` también se toma con `for update` en 7 funciones (`panic_admin_tick`, `attend_panic`, `panic_help_tick`, `panic_position_set`, `panic_arrive_do`, `panic_guard_cancel` y `panic_finish`). No se ha medido si chocan. El pánico va en su propio PR, midiendo primero.

## Publicar con gente adentro

Va en una sola migración. **El texto viejo y el nuevo de las funciones conviven:** una acción que empezó con el viejo y otra con el nuevo toman la misma alerta en modos que se esperan entre sí, igual que hoy; la vieja, como mucho, sigue frenando notas hasta que termina. Ninguna función nueva depende del índice nuevo ni al revés: mitad y mitad se porta, en el peor caso, como hoy.

Primero van las funciones, que no toman la tabla. Al final va el índice, para tenerla tomada lo menos posible: con el bloque ya aprobado, espera menos de un segundo, suelta y vuelve a intentar, hasta 10 veces. Con la tabla tomada se quita el índice y se crea el nuevo, en la misma transacción: nunca hay un momento sin esa regla. Si no se logra tomar, no cambia nada, tampoco las funciones, y se vuelve a publicar.

## Mensajes

Ninguno nuevo. "No se pudo abrir el caso porque el sistema está ocupado…" y "…por una falla del sistema…" se quedan para cuando sea verdad, y dejan de salir por esto.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C301 | Un reloj anota algo en una alerta y después la toca, y en medio el administrador toca "Abrir caso": ningún error, el reloj termina y el administrador lee el número que quedó guardado | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C302 | Alguien está guardando una nota en la alerta (3 segundos) y el administrador toca "Abrir caso": el número sale en menos de 0,6 segundos y la nota queda | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C303 | Dos alertas de la misma empresa con el mismo número: la base no lo deja | `supabase/tests/numero_de_caso.sql` |
| C304 | El mismo número en dos empresas, y varias alertas sin número en una: se aceptan | `supabase/tests/numero_de_caso.sql` |
| C305 | Una función que cambia una columna de la llave de una tabla a la que otras apuntan, y no está anotada: sale roja y dice cuál. Sin las dos anotadas, las nombra a ellas | `supabase/tests/una_regla_un_dueno.sql` |
| C306 | Se publica mientras un guarda pide auxilio y otros mandan avisos: igual que en calma | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C307 | Lo mismo que C301 contra "Recibir", "Llegué", el latido de quien va, "Subir" y "Cerrar", y en cada una de las dos alertas abiertas del puesto: ningún error, ninguna espera, y la nota y el cambio del reloj quedan | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C308 | Al revés: alguien está cerrando el caso y entra una nota: no espera, queda, y el caso queda cerrado. Y dos personas que toman la misma alerta se siguen esperando: una sube, la otra cierra después, y quedan las dos cosas | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C309 | Una función que toma una alerta con `for update`, sola, con "skip locked" o desde una consulta con varias tablas: sale roja y dice cuál. No acusa a la que la toma en el modo suave ni a la que toma otra tabla | `supabase/tests/una_regla_un_dueno.sql` |
