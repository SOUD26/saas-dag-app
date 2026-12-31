# Diseño: una decisión del caso se guarda una sola vez y la ventana dice la verdad

Personas de ejemplo: Julia (administradora), Ana (supervisora), Beto (guarda).

## Causa raíz

El 30 de diciembre Julia cerró un caso, el sistema no contestó, la ventana ya se había cerrado y lo escrito se perdió.

**1. La ventana se cierra primero y guarda después** (`lib/screens/sites/case_panel.dart`). Si falla, no queda dónde repetir ni qué repetir. Lo hacen así las cinco: cerrar o reportar, pasar al administrador, reabrir, cambiar el resultado y consecuencia.

**2. La base no sabe que un segundo envío es el mismo.** Una respuesta que no llega no quiere decir que no se guardó: la app deja de esperar, pero la base puede terminar después. Si Julia toca otra vez:

| Ventana | Qué hace hoy la base en el segundo envío |
|---|---|
| Reportar | Otro evento y otro mensaje: el reporte sale dos veces en un historial que nunca se borra |
| Consecuencia | Otro evento, otro mensaje, **otro aviso a Beto**, y borra lo que Beto ya hubiera contestado |
| Cerrar, reabrir, cambiar | Lo rechaza ("el caso ya está cerrado"). Julia lee "No se guardó", y es falso |
| Pasar al administrador | No hace nada. Bien |

Dejar la ventana abierta sin arreglar lo segundo cambiaría una falla por otra. Van juntas.

## Función dueña de la regla

- `private.case_said`
- `lib/screens/sites/case_panel.dart`

## Cómo decide

- **La ventana crea un id al abrirse** y lo manda en cada intento. Es lo que ya hace todo registro del guarda.
- **Ese id es el del evento que la decisión deja en el historial.** No hay tabla nueva: `alert_case_events.id` o, en una consecuencia, `case_consequence_events.id`. Como es llave, la base no puede guardarlo dos veces aunque algo falle.
- **`private.case_said(id, caso, persona)`** contesta si esa decisión ya entró. Cada función del caso la llama después de comprobar el permiso y con el caso ya reservado, antes de mirar en qué estado está. Si ya entró, termina bien y no hace nada más: ni mensaje, ni aviso, ni bitácora.
- Dos envíos a la vez se forman en la reserva del caso, que ya existe: el segundo encuentra el evento del primero.
- Si el id existe pero es de otro caso o de otra persona, se rechaza. No se dice de quién es.
- **Un APK anterior** no manda id: queda como hoy.
- **Qué dice la ventana:**

| Qué pasó | Qué hace la ventana |
|---|---|
| La base confirmó | Se cierra. El caso se vuelve a leer |
| La base lo rechazó con una regla | "No se guardó." y el motivo. Lo escrito sigue ahí y se puede corregir |
| La base contestó otro error | "No se guardó. Hubo un problema en el sistema. Lo que escribió sigue aquí: toque el botón otra vez." |
| No hubo respuesta, por tiempo o por un corte | "No se sabe si se guardó. Toque el botón otra vez: si ya estaba, no se repite." Lo escrito queda fijo |

- **Por qué lo escrito queda fijo cuando no se sabe:** si el primer envío entró y Julia cambia la nota, el segundo contestaría "ya está" con la nota vieja guardada. Se destraba cuando la base contesta. Si sale con "Cancelar", el caso se vuelve a leer y muestra lo que de verdad quedó.
- El motivo de un rechazo se muestra solo si lo escribió una regla del sistema. Un error de Postgres en inglés nunca sale en pantalla.
- Tocar fuera de la ventana no la cierra: se sale con "Cancelar".

## Qué se borra

- `lib/screens/sites/case_panel.dart`: las tres formas de abrir la ventana y guardar después, y el aviso suelto de error.
- Las firmas de hoy de `public.case_close`, `public.case_escalate`, `public.case_reopen`, `public.case_change`, `public.case_consequence_set` y `private.fault_report`: queda una de cada una, con el id.

## Qué más cambia

- Las seis funciones de arriba: un dato más, `p_op`, opcional. Se borran y se crean en la misma transacción, con los mismos permisos. Quien llama lo hace por nombre, así que las apps instaladas siguen sirviendo.
- `private.fault_report` lo recibe solo cuando la reporta una persona. Lo que reporta el sistema no cambia.
- `docs/mapa-de-pantallas.md` y `supabase/tests/una_regla_un_dueno.sql`: solo `private.case_said` decide si una decisión ya entró.

**No cambia:** quién puede cerrar, reportar o decidir; a quién le suena; qué aviso recibe el guarda la primera vez.

**Relación con el PR 286** (de quién es la falta): toca las mismas funciones. Va primero el que se publique antes; el otro trae su versión.

## Mensajes por rol

- **Administración, supervisor y monitoreo:** los de la tabla de arriba. En el botón, "Guardando…" mientras tanto.
- La nota de "Pasar al administrador" conserva su nombre, "Nota para el administrador", y debajo dice "Obligatoria".
- **Guarda:** ninguno nuevo. Deja de poder recibir dos veces el mismo aviso.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Cerrar dos veces con el mismo id: un evento, un mensaje, un aviso, y la segunda contesta bien | `supabase/tests/una_decision_del_caso.sql` |
| C2 | Reportar dos veces con el mismo id: un solo reporte | `supabase/tests/una_decision_del_caso.sql` |
| C3 | Consecuencia dos veces con el mismo id: un aviso a Beto, y si él ya contestó, su respuesta queda | `supabase/tests/una_decision_del_caso.sql` |
| C4 | Reabrir dos veces con el mismo id: se reabre una vez | `supabase/tests/una_decision_del_caso.sql` |
| C5 | Cambiar el resultado dos veces con el mismo id: un cambio y un aviso | `supabase/tests/una_decision_del_caso.sql` |
| C6 | Pasar al administrador dos veces con el mismo id: una vez | `supabase/tests/una_decision_del_caso.sql` |
| C7 | Julia cierra, otra persona reabre y llega tarde el segundo envío de Julia: no lo vuelve a cerrar | `supabase/tests/una_decision_del_caso.sql` |
| C8 | Dos decisiones distintas, con ids distintos, se guardan las dos | `supabase/tests/una_decision_del_caso.sql` |
| C9 | Un id de otro caso o de otra persona se rechaza y no dice nada de él | `supabase/tests/una_decision_del_caso.sql` |
| C10 | Quien no tiene permiso recibe "no autorizado", mande el id que mande | `supabase/tests/una_decision_del_caso.sql` |
| C11 | Sin id, todo queda como hoy | `supabase/tests/una_decision_del_caso.sql` |
| C12 | Los dos envíos llegan a la vez: un solo registro | `supabase/tests/dos_conexiones/una_decision_a_la_vez.sh` |
| C13 | En las cinco ventanas: el primer envío llegó sin respuesta y se toca otra vez. Sale el mismo id y la ventana se cierra como guardada | `test/ventana_del_caso_test.dart` |
| C14 | Sin respuesta, por tiempo o por corte: "No se sabe si se guardó", y lo escrito queda fijo | `test/ventana_del_caso_test.dart` |
| C15 | Rechazo de una regla: dice el motivo, conserva lo escrito y deja corregir | `test/ventana_del_caso_test.dart` |
| C16 | Error interno de la base: texto en español, sin el mensaje crudo | `test/ventana_del_caso_test.dart` |
| C17 | "Cancelar" después de un envío sin respuesta: el caso se vuelve a leer | `test/ventana_del_caso_test.dart` |
| C18 | Mientras guarda no se puede tocar dos veces ni cerrar | `test/ventana_del_caso_test.dart` |
| C19 | Las cinco ventanas se leen a 360 y 1280 px | `test/ventana_del_caso_test.dart` |
