# Diseño: la versión del guarda la lee solo quien decide la falta

Regla base 36: la versión del guarda la lee solo el administrador, y él mismo; tampoco supervisor ni monitoreo en la conversación del caso. Sigue al PR 304, que ya la quitó de la tarjeta.

## Causa raíz
Sahir (supervisor) reporta que Beto estaba dormido. Beto da su versión para la administración, y Sahir la lee en la conversación del caso. Si Beto no acepta la consecuencia, lo que escribió le sale a Sahir en el expediente.

- **Capa donde nace: SQL.** Quién la lee se decide en `private.is_fault_reply_recipient`, pero solo le preguntan la tarjeta y la lista de mensajes sin leer. Las tablas no preguntan: la entregan a todo el que ve el sitio.
- **De lo mismo sale otra falla:** lo que el guarda escribe al no aceptar una consecuencia se guarda en tres sitios: el mensaje del caso, el historial de la consecuencia y la columna `guard_comment`. Tapar solo la conversación dejaría las otras dos abiertas. Una política esconde filas, no columnas: por eso la columna se deja de usar, no se tapa.
- **Y una más:** la dueña guarda su propia lista de personas (administradores, quien registró la falta y quien puso la consecuencia), escrita cuando un supervisor podía decidir. Hoy decide solo la administración, y esa lista le sigue mandando la versión a un supervisor en las faltas viejas.

- **Y la última:** una alerta puede cambiar de guarda (`public.alert_contact_guard`, `private.cover_release`, `private.cover_arrived_apply`). El que llega ve la conversación entera, también la versión que escribió el anterior.

Esta regla se decidía en 4 lugares (la dueña y las políticas de tres tablas), ahora en 1.

## Función dueña de la regla
- Quién lee la versión del guarda: `private.is_fault_reply_recipient`

## Cómo decide
La lee quien puede decidir esa falta: contesta lo mismo que `private.fault_decides(alerta, 'fault')`. No vuelve a escribir quién es administrador ni guarda lista propia.

Las tablas le preguntan solo por las filas que llevan la versión (`fault_reply` en los mensajes, `disagreed` en el historial de la consecuencia). Lo demás se lee como hoy y sin costo nuevo. Quien escribió su versión siempre la lee, por ser quien la escribió y no por ser el guarda de la alerta: así la conserva si la alerta pasa a otro, y ese otro no la ve.

A quién le llega el aviso cuando el guarda contesta una falta ya decidida es otra pregunta, y la contesta `private.fault_reply_recipients`: los administradores activos de la empresa. Sale de ahí el supervisor que decidió faltas viejas: el aviso trae escrita la versión.

## Qué se borra
- De `private.fault_reply_recipients`: quien registró la falta y quien puso la consecuencia. Queda la administración.
- De `public.case_consequence_answer`: la copia de la versión en `guard_comment`.

## Qué más cambia
- `public.alert_messages`: su política de lectura le pregunta a la dueña por los mensajes `fault_reply`.
- `public.case_consequence_events`: su política de lectura le pregunta a la dueña por las filas `disagreed`.
- `public.case_consequences`: `guard_comment` se vacía y una restricción impide volver a llenarla. No se pierde nada: el mismo texto está en el historial de la consecuencia. Si a alguna fila vieja le faltara allí, se copia antes de vaciar. La columna se quita en otro PR, cuando ya nadie use una app que la pide: quitarla hoy les rompería esa parte del expediente.
- `public.guard_faults`: "Mi versión", en la app del guarda, sale del historial de la consecuencia. Muestra solo las versiones que escribió quien mira. El guarda no necesita APK nuevo.
- `public.guard_alert_threads`: la conversación en la app del guarda muestra solo las versiones que escribió quien mira.
- `private.consequence_disagreement` (nueva): lo último que escribió quien pregunta al no aceptar la consecuencia de un caso. La usan `public.guard_faults` y `public.case_consequence_answer`, para no buscarlo dos veces.
- `public.case_consequence_answer`: reconoce un envío repetido por el historial y no por la columna.
- `lib/screens/sites/case_panel.dart`: la versión sale del historial. A quien no la puede leer le dice quién la tiene.
- `supabase/tests/una_regla_un_dueno.sql`: vigila que las tablas le pregunten a la dueña, que nadie más decida quién la lee y que ninguna función escriba `guard_comment`.

No cambian la tarjeta (`private.alert_card_fault`), los mensajes sin leer (`public.alert_unread`) ni quién decide (`private.fault_decides`): los dos primeros ya le preguntan a la dueña.

## Qué ve cada rol
| Rol | Hoy | Queda |
|---|---|---|
| Administrador | La lee en la tarjeta, la conversación y el expediente | Igual |
| Supervisor, también quien reportó | La lee en la conversación y en el expediente | No la lee. Ve su reporte, la decisión y si el guarda firmó o no aceptó |
| Monitoreo | La lee en la conversación | No la lee |
| Guarda dueño del caso | Lee la suya | Igual |
| Súper admin | La lee en la conversación y el expediente | Igual, y también en la tarjeta y en los mensajes sin leer, porque puede decidir la falta |

Mensaje nuevo, en el expediente del supervisor cuando el guarda no acepta la consecuencia: "El guarda no está de acuerdo. Su versión la lee la administración."

Al supervisor no se le dice en la conversación que hay una versión escondida. No le toca hacer nada con eso.

## Publicación con gente adentro
Dos migraciones seguidas (`docs/contrato-y-revision.md` §10).

1. **La primera cambia quién lee y deja de usar la columna:** la dueña, los avisos, las políticas de los mensajes y del historial, `guard_faults` y `case_consequence_answer`. No exige nada: un desacuerdo que ya venía entrando con el texto viejo escribe la columna y el historial, y termina bien. Las tablas se toman esperando 2 segundos como mucho, y se sueltan para volver a intentar.
2. **La segunda espera** a que termine lo que ya había empezado, completa el historial si le faltara algo, vacía la columna y pone la restricción.

Si la segunda no entra, el sistema queda completo: nadie nuevo escribe la columna, y el supervisor todavía vería los desacuerdos viejos en el expediente, como hoy.

Ninguna acción cambia de resultado para quien la hace: el guarda que contesta en ese momento guarda su versión con el texto viejo o con el nuevo. En el historial queda igual; en la columna, solo con el viejo y hasta que la segunda la vacía. La única diferencia son los avisos, que ya no le llegan al supervisor de una falta vieja.

Una app sin actualizar: el supervisor ve "Versión del guarda" con las comillas vacías. El administrador también, en ese renglón, y la lee completa en la conversación. Se corrige al actualizar.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto da su versión de una falta por decidir: el administrador la lee en la conversación y en la tarjeta | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C2 | Sahir, que reportó la falta: no la lee en la conversación, ni en la tarjeta, ni en los mensajes sin leer | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C3 | Otro supervisor del mismo sitio: no la lee | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C4 | Monitoreo, y el supervisor que cubre monitoreo: no la leen | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C5 | Beto lee la suya, antes y después de la decisión. Otro guarda no | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C6 | El súper admin la lee; el administrador de otra empresa no | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C7 | La falta ya se decidió y Beto escribe otra versión: la lee solo la administración, y solo a ella le llega el aviso | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C8 | Beto no acepta la consecuencia: el supervisor ve que no la aceptó, sin lo que escribió, ni en la consecuencia ni en su historial | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C9 | Lo mismo, visto por el administrador: lee lo que Beto escribió en el historial de la consecuencia | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C10 | El caso se reabre: la versión sigue siendo solo de la administración | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C11 | Falta vieja que decidió Sahir: ya no lee la versión ni le llega el aviso. La falta sigue como estaba | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C12 | Pánico sin sitio que terminó en falta: el supervisor de la empresa lee la conversación, pero no la versión | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C13 | Los demás mensajes del guarda, los del equipo y los del sistema los leen los mismos de hoy | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C14 | Un administrador apagado no la lee ni recibe el aviso | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C15 | "Mis faltas" le muestra a Beto la misma versión que hoy; si la consecuencia cambia, la anterior ya no sale como respuesta a la nueva | `supabase/tests/consecuencias_de_casos.sql` |
| C16 | El teléfono manda dos veces el mismo desacuerdo: queda una vez | `supabase/tests/consecuencias_de_casos.sql` |
| C17 | Desacuerdos guardados antes de publicar: la columna queda vacía y el texto sigue en el historial, aunque antes faltara allí | `supabase/tests/version_guarda_al_publicar.sql` |
| C18 | Alguien vuelve a escribir la versión en la consecuencia: la base no lo acepta | `supabase/tests/version_guarda_al_publicar.sql` |
| C19 | Un guarda contesta mientras se publica: su versión queda guardada, con el texto viejo o con el nuevo | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C20 | El expediente del supervisor dice que el guarda no está de acuerdo y quién lee su versión; el del administrador muestra la versión | `test/version_del_guarda_en_el_expediente_test.dart` |
| C22 | La alerta de Beto pasa a Juan después de que Beto dio su versión: Beto la sigue leyendo en el mensaje, y Juan no la ve ni en la conversación ni en "Mis faltas" | `supabase/tests/version_guarda_solo_a_quien_decide.sql` |
| C21 | Una tabla deja de preguntarle a la dueña, otra función decide quién la lee o alguien vuelve a escribir la columna: el chequeo sale rojo | `supabase/tests/una_regla_un_dueno.sql` |

## Decidido por Claude
1. Vale también después de la decisión, no solo antes. La tarjeta que contestó Isaac preguntaba por antes; la regla 36, como quedó escrita, no pone ese límite.
2. El supervisor que decidió faltas viejas deja de leer la versión y de recibir el aviso.
3. El súper admin la lee, porque puede decidir la falta.

Las tres dicen quién puede leer: se le muestran a Isaac al aprobarse este diseño.
