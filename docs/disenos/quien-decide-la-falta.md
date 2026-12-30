# Diseño: la falta la decide solo el administrador

Reglas base 36 y 38. Sale después del PR 301. El PR 286 ("De quién es la falta") sigue pausado y se pone al día detrás de este.

## Causa raíz
Sahir (supervisor) cierra una alerta como "Falta del guarda" y queda en el historial de Beto, con aviso a su teléfono, sin que la administración la vea. También le pone la primera consecuencia. Monitoreo puede hacer lo primero.

- **Capa donde nace: SQL.** `public.case_close` mezcla dos cosas: terminar con la alerta (deja de sonar) y decidir si hubo falta. Quien puede lo primero puede lo segundo.
- "¿Quién decide la falta?" se contesta hoy en tres lugares y distinto en cada uno: `public.case_close` (supervisor, monitoreo y administrador), `public.case_consequence_set` (supervisor del sitio y administrador) y `public.case_change` (administrador). Queda en uno.
- De lo mismo sale otra falla: el supervisor cierra como "Justificada" una alerta que dice "Posible falta", y la falta desaparece. Decir que no la hubo también es decidirla.

El estado que hace falta ya existe: "por decidir" (`review_pending` con `resolved_at`), que hoy solo escribe el sistema cuando el guarda llega o alguien recibe el puesto.

## Función dueña de la regla
- Si terminar esta alerta con este resultado es decidir una falta, y quien pide puede hacerlo: `private.fault_decides`
- Dejar un caso por decidir con lo que vio una persona: `private.fault_report`
- Desde cuándo una persona dio por terminada una alerta: `private.ended_by_person_at`

## Cómo decide
`private.fault_decides(a public.alerts, p_outcome text)` contesta sí al administrador de la empresa y al súper admin (`private.is_admin_of`). A los demás, solo si no hay falta de por medio: el resultado no es falta y la alerta no tiene `suggested_fault`.

`public.case_close` sigue siendo la única puerta, con los mismos parámetros:
- Lo que hoy solo cierra el administrador (`private.case_admin_only`) se rechaza igual que hoy, antes que nada.
- Si `private.fault_decides` dice que sí, cierra como hoy.
- Si dice que no, llama a `private.fault_report`: guarda la nota, quién y a qué hora, y si para esa persona fue falta, y cuál. Pone `resolved_at`, `resolved_by` y `review_pending`; no pone resultado, no avisa al guarda y no suena. Es un caso (regla 38) y recibe número por el camino de siempre.

**El color, el orden y los tiempos no cambian.** Reportar calla la alerta igual que hoy la calla cerrarla. Si el puesto sigue vacío, vuelve a sonar a los mismos minutos que hoy tras un cierre. Para eso `private.ended_by_person_at` reemplaza a `private.closed_by_person` y al uso directo de `closed_at`: da la hora en que una persona la terminó, y **la decisión del administrador al día siguiente no la mueve**. Si la moviera, decidir una falta de ayer callaría 30 minutos el puesto vacío de hoy.

Si la alerta ya había subido sola a administración, reportar vale igual: `private.alert_status` la da por decidir también cuando `case_state` es `escalated`. Hoy esa combinación saldría como resuelta y se perdería de la lista.

## Qué se borra
- `private.closed_by_person`

## Qué más cambia
**Permisos y decisión**
- `public.case_close`: pregunta a la dueña. Al decidir el administrador conserva quién la terminó y a qué hora (`resolved_at`, `resolved_by`, `resolved_name`).
- `public.case_change`: pregunta a la dueña en vez de decidirlo por su cuenta. Sigue pudiendo solo el administrador.
- `public.case_consequence_set`: pregunta a la dueña. El supervisor ya no pone la primera; la ve, como hoy.
- `public.alert_case_events`: su lista de clases acepta `reported`. Ahí queda el reporte, con `fault_type` y sin `outcome`: no es una falta y no entra al historial del guarda.

**Hora en que una persona la terminó** (dejan de leer `closed_at` o `private.closed_by_person`)
- `private.post_closed_case`, `private.post_empty_check`, `private.outside_justified`, `private.post_no_shift_tick`, `private.presence_check`, `private.alert_problem`, `private.presence_just_track`.
- `private.closed_alert_note` y `private.post_return_text`: además dicen "la reportó como posible falta" si aún no se decide.

**Dónde se ve**
- `private.alert_status`: por decidir también si ya había subido.
- `private.alert_card_who`: dice si quien mira decide la falta (`fault_decides`) y el texto que le toca. La pantalla no lo deduce.
- `public.guard_alert_threads`: mientras está por decidir no entrega al guarda la nota ni el mensaje del reporte. Hoy el guarda se entera al decidirse y aquí sigue igual.

**App (web y APK)**
- `lib/alerts/alert_card.dart`: lee lo nuevo de la tarjeta.
- `lib/screens/sites/case_panel.dart`: el cuadro de cerrar y los botones según quién decide; la consecuencia solo la registra el administrador; el reporte sale en el registro del caso y arriba, junto a "Posible falta".
- `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/alert_history.dart`: "Por decidir" también si había subido.

**No cambia:** `public.close_shift_absence` cierra por `public.case_close`, así que hereda la regla. `public.case_reopen` y `public.case_escalate` no deciden faltas. Las faltas y consecuencias que ya puso un supervisor se quedan como están. El supervisor y monitoreo siguen cerrando lo que no es falta ni posible falta.

## Qué queda para el PR 286
| Pregunta | Quién la contesta |
|---|---|
| Quién puede decidir | Este diseño: `private.fault_decides` |
| De quién es la falta y cuál | PR 286: `private.case_faults` |

El 286 reescribe `case_close`, `case_change` y `case_consequence_set`. Al ponerse al día conserva la pregunta a `private.fault_decides` y le agrega la suya. `una_regla_un_dueno.sql` falla si alguna deja de preguntar.

## Mensajes
| Quién | Cuándo | Qué lee |
|---|---|---|
| Supervisor, monitoreo | Abre una alerta con posible falta | "Posible falta: foto no tomada. Escriba lo que vio: la alerta deja de sonar y la administración decide." Botón: "Reportar lo que vi" |
| Supervisor, monitoreo | Cierra otra alerta | "Sin falta: se cierra" o "Posible falta: la reporta y decide la administración" |
| Supervisor, monitoreo | Reportó | "Reportado. La alerta ya no suena y la administración decide si fue falta." |
| Supervisor, monitoreo | Vuelve a abrirla | "Reportada por Sahir a las 10:40 PM. Falta que la administración decida." |
| Supervisor | Ve una falta sin consecuencia | "La consecuencia la decide la administración." |
| Administrador | Abre un caso reportado | "Sahir reportó a las 10:40 PM: posible falta, foto no tomada", su nota, y el botón "Confirmar falta o justificar" |
| Administrador | El supervisor cree que no fue falta | "Sahir reportó a las 10:40 PM: cree que no fue falta", y su nota |
| Guarda | La administración decide que sí | Lo de hoy: "Se registró una falta en tu historial" |
| Guarda | La administración decide que no | Nada: no queda en su historial |

## Qué pasa si
- **El supervisor no tiene señal:** igual que hoy al cerrar: no se guarda y la app lo dice.
- **Sahir y monitoreo reportan los dos:** queda la hora del primero, y lo del segundo se suma al registro.
- **El guarda no tiene culpa y el supervisor lo explica:** la administración lo justifica con un toque; la explicación ya está en el caso.
- **La alerta no es de un guarda:** nadie puede ponerle falta, como hoy.
- **No hay administrador activo:** queda por decidir. No suena ni se decide sola.
- **La app vieja:** sigue llamando a la misma puerta y el servidor lo guarda como reporte. Su aviso dirá "Falta registrada" hasta que se actualice; al abrir el caso dice "Por revisar".

## Cómo se publica, con gente adentro (contrato y revisión, §10)
Dos migraciones seguidas en el mismo PR.
1. **Agrega:** `private.ended_by_person_at`, `private.fault_decides`, `private.fault_report`, la clase `reported` y el texto nuevo de las funciones que leen. Primero las que leen y al final `case_close`: nada queda por decidir antes de que todas sepan leerlo. `private.closed_by_person` sigue para lo que ya empezó.
2. **Borra** `private.closed_by_person`, después de esperar a que termine lo que ya había empezado.

No se toma la tabla de alertas. La restricción de `alert_case_events` se cambia esperando 2 segundos como mucho y volviendo a intentar. Un cierre que ya había empezado termina entero con la regla de antes: ese es el segundo resultado bueno de la prueba. No hace falta función de servidor; el APK nuevo solo trae los textos y botones.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | El supervisor cierra con falta: queda por decidir con su nota, su nombre, su hora y número de caso, sin resultado | `supabase/tests/quien_decide_la_falta.sql` |
| C2 | Monitoreo hace lo mismo: igual que C1 | `supabase/tests/quien_decide_la_falta.sql` |
| C3 | El supervisor justifica una alerta con posible falta: queda por decidir y dice que para esa persona no lo fue | `supabase/tests/quien_decide_la_falta.sql` |
| C4 | El supervisor cierra sin falta una alerta que no tiene posible falta: se cierra como hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C5 | El administrador confirma lo reportado: falta en el historial del guarda, con aviso y con la hora del reporte intacta | `supabase/tests/quien_decide_la_falta.sql` |
| C6 | El administrador lo justifica: no queda en el historial del guarda ni le llega aviso | `supabase/tests/quien_decide_la_falta.sql` |
| C7 | Al reportar no sale ningún aviso a nadie, y al guarda no le llega ni la nota ni el mensaje | `supabase/tests/quien_decide_la_falta.sql` |
| C8 | Supervisor y monitoreo intentan poner o cambiar una consecuencia: se rechaza; el administrador sí puede | `supabase/tests/consecuencias_de_casos.sql` |
| C9 | Supervisor y monitoreo intentan cambiar el resultado de un caso cerrado: se rechaza | `supabase/tests/quien_decide_la_falta.sql` |
| C10 | La alerta ya había subido sola y el supervisor reporta: deja de sonar y sigue en la lista por decidir de la administración | `supabase/tests/quien_decide_la_falta.sql` |
| C11 | Lo que hoy solo cierra el administrador sigue rechazado para el supervisor, también como reporte | `supabase/tests/quien_decide_la_falta.sql` |
| C12 | Puesto vacío reportado y el puesto sigue vacío: vuelve a sonar al mismo minuto que tras un cierre de hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C13 | El administrador decide al día siguiente con otro puesto vacío en curso en ese puesto: la alerta de hoy no se calla ni se atrasa | `supabase/tests/quien_decide_la_falta.sql` |
| C14 | "Fuera del puesto" reportado y la causa sigue: vuelve igual que tras un cierre de hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C15 | Reportan supervisor y monitoreo: manda la hora del primero y quedan los dos en el registro | `supabase/tests/quien_decide_la_falta.sql` |
| C16 | Un pánico cerrado con falta por el supervisor: el pánico termina en todos los teléfonos como hoy y la falta queda por decidir | `supabase/tests/quien_decide_la_falta.sql` |
| C17 | Quien pidió auxilio no puede terminar su propio pánico reportándolo | `supabase/tests/quien_decide_la_falta.sql` |
| C18 | El administrador reabre un caso con posible falta: el supervisor sigue sin poder decidirla | `supabase/tests/quien_decide_la_falta.sql` |
| C19 | Un supervisor de otro sitio y un administrador de otra empresa: rechazados | `supabase/tests/quien_decide_la_falta.sql` |
| C20 | "Cerrar ausencia" hecha por un supervisor queda por decidir; por el administrador, decidida | `supabase/tests/quien_decide_la_falta.sql` |
| C21 | Las faltas y consecuencias puestas antes por un supervisor siguen iguales | `supabase/tests/quien_decide_la_falta.sql` |
| C22 | Cada botón de cada rol deja sonando lo mismo que hoy; solo cambia el estado de "falta" para supervisor y monitoreo | `supabase/tests/escalera_botones.sql` |
| C23 | Ninguna función decide por su cuenta quién pone una falta o una consecuencia | `supabase/tests/una_regla_un_dueno.sql` |
| C24 | Publicado con gente adentro: un cierre a medias termina entero como antes o como después | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C25 | Cada rol ve su cuadro, su botón y sus textos | `test/quien_decide_la_falta_test.dart` |
| C26 | De punta a punta en la web: el supervisor reporta, el administrador lo ve por decidir y lo confirma, y queda en el historial del guarda | `e2e/simulacro.js` |

## Decidido por Claude
- "Para mí no fue falta" se guarda como opinión de quien reporta, a la vista del administrador.
- Al supervisor no le suena nada cuando la administración decide: lo ve en el caso.
- El guarda se entera al decidirse, como hoy. Si se entera antes, para dar su versión, se resuelve en el diseño de la visita de supervisión.
