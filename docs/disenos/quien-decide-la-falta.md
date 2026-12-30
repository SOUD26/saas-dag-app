# Diseño: la falta la decide solo el administrador

Reglas base 36 y 38. Sale después del PR 301, y al fusionarse se repasa esta lista de funciones contra las que él cambió. El PR 286 ("De quién es la falta") sigue pausado y se pone al día detrás de este.

## Causa raíz
Sahir (supervisor) cierra una alerta como "Falta del guarda" y queda en el historial de Beto, con aviso a su teléfono, sin que la administración la vea. También le pone la primera consecuencia. Monitoreo puede hacer lo primero.

- **Capa donde nace: SQL.** `public.case_close` mezcla dos cosas: terminar con la alerta (deja de sonar) y decidir si hubo falta. Quien puede lo primero puede lo segundo.
- "¿Quién decide la falta?" se contesta hoy en tres lugares y distinto en cada uno: `public.case_close` (supervisor, monitoreo y administrador), `public.case_consequence_set` (supervisor del sitio y administrador) y `public.case_change` (administrador). Queda en uno.
- De lo mismo sale otra falla: el supervisor cierra como "Justificada" una alerta que dice "Posible falta", y la falta desaparece. Decir que no la hubo también es decidirla.

El estado que hace falta ya existe: "por decidir" (`review_pending` con `resolved_at`), que hoy solo escribe el sistema cuando el guarda llega o alguien recibe el puesto.

Y otra más, que ya pasa hoy: el sistema deja una roja "falta decidir si fue falta", y al decidirla el administrador al día siguiente esa hora cuenta como si acabara de atender el puesto. Si el puesto quedó vacío dos minutos antes, su roja se atrasa 30 minutos.

Y el guarda se entera cuando ya está decidida: `public.fault_reply` solo le acepta su versión sobre una falta puesta, así que la administración decide sin oírlo.

## Función dueña de la regla
- Quién puede decidir la falta de esta alerta: `private.fault_decides`
- Si una alerta está por decidir: `private.fault_undecided`
- Cómo queda una alerta por decidir, la haya visto el sistema o una persona: `private.fault_left`
- Que ninguna falta se termine sin decidirla, sea cual sea la pantalla: `private.alert_case_sync`
- Desde cuándo una persona dio por terminada una alerta: `private.ended_by_person_at`
- Si el guarda puede dar su versión de esta alerta: `private.fault_hears`
- Qué se le reportó: `private.fault_reports`

## Cómo decide

### Quién puede: `private.fault_decides(a public.alerts, p_outcome text)`
Sí al administrador de la empresa y al súper admin (`private.is_admin_of`). A los demás, solo si no hay falta de por medio: el resultado no es falta y `suggested_fault` está vacío.

Para que baste con mirar esa columna, toda falta que alguien vio queda escrita ahí:
- `private.fault_report` anota la que reportó la persona, si no había ninguna.
- `public.case_reopen` anota la que tenía el caso al reabrirlo, si no había ninguna.

Así, la que reportó monitoreo no la borra después el supervisor, ni la de un caso reabierto.

### Cuándo está por decidir: `private.fault_undecided(a public.alerts)`
`review_pending`, sin cerrar ni revisar, y con el problema terminado: `resolved_at` puesto, o alguien ya en el puesto (`attend_state = 'cumplido'`). Hoy esa condición está escrita en cuatro funciones, y no igual: `private.alert_status`, `private.alert_is_case`, `private.alert_group` y `public.supervisor_overview`. Todas pasan a preguntarle. Ya incluye la que había subido a administración, que hoy se perdería de la lista.

### Cómo se deja por decidir: `private.fault_left`
Recibe la alerta, la nota y quién lo vio (nadie = el sistema), y contesta la alerta como debe quedar. Es la única que decide eso; las demás funciones solo escriben hechos: el problema terminó (`resolved_at`), alguien llegó al puesto (`cumplido`) o qué falta parece (`suggested_fault`). La usan el candado de abajo y `private.fault_report`, que además escribe el registro y el mensaje, y reemplaza a `private.fault_to_decide` (hoy, solo para el sistema). No pone resultado, no avisa al guarda y no suena. El número de caso sale por el camino de siempre (regla 38).

| Quién lo vio | La alerta no había subido | Ya la tenía administración |
|---|---|---|
| Sistema: el guarda inició tarde (`resolved_at` ya viene puesto) | Terminada, como hoy | Terminada, como hoy: queda en administración con esa hora y sin `cumplido` |
| Sistema: otro tiene el puesto (llegó el relevo) | Terminada, como hoy | Como hoy: `cumplido`, y sigue abierta para que se le sume lo que pase en ese puesto |
| Una persona | Terminada, con su nombre y hora | Terminada, con su nombre y hora. No se pone `cumplido`: eso dice que alguien llegó al puesto, y nadie llegó |

Si ya estaba por decidir, el segundo reporte solo se suma al registro: no cambia la hora ni el nombre del primero.

### La puerta: `public.case_close`
Mismos parámetros. Lo que hoy solo cierra el administrador (`private.case_admin_only`) se rechaza igual que hoy, antes que nada. Después pregunta a `private.fault_decides`: si dice que sí, cierra como hoy; si no, llama a `private.fault_report`.

### El candado: `private.alert_case_sync`
Es el disparador por donde pasa todo cambio de una alerta. Ahí se separan tres cosas que hoy trata igual:

- **Decidir:** cerrar con resultado y con nombre (`case_state`, `case_outcome` y `closed_by`). Solo lo escribe `public.case_close`, y el disparador le pregunta de nuevo a `private.fault_decides`.
- **Darla por vista:** una persona pone `reviewed_by` desde otra pantalla (abrió la foto, resolvió el relevo). No eligió ningún resultado: eso no es decidir, **tampoco si es el administrador**.
- **La termina el sistema:** nadie firma. Son dos hechos distintos:
  - **La da por revisada** (`reviewed_at`): un dato desmintió la alerta. La foto se tomó a tiempo y entró tarde.
  - **Dice que el problema terminó** (`resolved_at`): ya no hay a qué ir, pero eso no dice si hubo falta. Juan inició turno 40 minutos tarde.

| Qué llega | Sin falta de por medio | Con posible falta y todavía sonando | Ya por decidir |
|---|---|---|---|
| Decidir, y `fault_decides` dice que sí | Se cierra | Se cierra | Se cierra |
| Decidir, y dice que no | No existe: sin falta siempre puede, y con resultado "falta" queda por decidir | Queda por decidir | Sigue igual |
| Darla por vista | Se cierra, como hoy | **Deja de sonar y queda por decidir** | Sigue igual |
| El sistema la da por revisada | Se cierra, como hoy | Se cierra, como hoy: el dato la desmintió | Sigue igual |
| El sistema dice que el problema terminó | Se cierra, como hoy | **Deja de sonar y queda por decidir, como hoy** | Sigue por decidir. Si no tenía hora de término, la toma, como hoy |

"Con falta de por medio" es `suggested_fault`, la misma columna de `private.fault_decides`. En las casillas "queda por decidir" y "sigue igual" el dato se anota una vez en el caso, con el nombre de quien lo hizo; si la función que lo trae ya lo escribe ahí, el candado no lo repite. Borrarle la hora en que terminó a una por decidir también cuenta como terminarla. No lanza error: frenaría la foto, el relevo o el reloj que venía haciendo lo suyo.

Quién escribe hoy "el problema terminó", y en qué casilla cae:

| Función | Alerta | Qué pasa |
|---|---|---|
| `private.late_start_close` | "No ha iniciado su turno" | Con posible falta (la tardanza), queda por decidir. Sin ella, se cierra |
| `private.cover_arrive_do`, `private.cover_release`, `private.cover_end_without_site` | "Dijo que cubría y no ha llegado" | Nace sin posible falta (origen `other`): se cierra |
| `public.report_phone_setup` | Teléfono sin permiso | Nunca lleva posible falta: se cierra |

Ninguna cambia ni llama a `private.fault_report`: escriben el hecho, y el candado lleva a `private.fault_left` la que tenga posible falta. Hoy el candado lo limita a los orígenes `late_start` y `relief`. Esa condición se quita: los demás orígenes no llegan aquí con posible falta, salvo una reabierta, y a esa tampoco la debe justificar el sistema.

`private.cover_arrived_apply` y `private.cover_release` hacen además otra cosa: a la alerta de turno o relevo del puesto cubierto le escriben "Posible falta: ausente" y la pasan a administración con `cumplido`. No la terminan, así que no pasan por el candado, y `private.fault_undecided` ya las lee como por decidir. Siguen igual; qué falta es y de quién es del PR 286.

La escena que lo pide: Sahir le pide una foto a Beto, no responde y queda "Posible falta: foto no tomada". Beto la manda tarde y Sahir la abre. Hoy se cierra "Justificada · Sahir" con solo mirarla; aquí deja de sonar y la decide la administración. En el relevo es igual: `private.cover_release` puede dejarle "Posible falta: ausente" a una alerta abierta, y tocar "Sigue el mismo guarda" no la justifica.

Con las que ya estaban por decidir, esto es lo que pasa hoy y lo que queda:

| Quién la cerraría hoy sin decidir | Qué queda en el caso |
|---|---|
| `public.photo_submit`: la foto entró al volver la señal | "La foto se tomó a tiempo y llegó tarde (sin señal)." Sigue por decidir |
| `private.shift_location_tick`: llegó la primera ubicación dentro | "La primera ubicación del guarda está dentro del perímetro." Sigue por decidir |
| `private.photo_request_outcome`: se canceló la solicitud, o el guarda dice que no pudo | Lo que pasó. Sigue por decidir y no vuelve a sonar |
| `private.photo_request_seen`: quien pidió la foto la vio | "Foto recibida y vista." Sigue por decidir |
| `private.post_short_tick`: el puesto ya tiene los guardas que pide | El motivo. Sigue por decidir |
| `public.relief_decide`: el supervisor toca "Sigue el mismo guarda" o "Cubro yo" | Su decisión del relevo vale; la falta sigue por decidir |
| `public.set_company_module`: se apaga el módulo | "Se apagó el módulo." Sigue por decidir y no suena |

Esas funciones no cambian. Lo mismo vale para cualquiera que se escriba después.

### La hora: `private.ended_by_person_at(a public.alerts)`
Contesta `resolved_at` si `resolved_by` tiene a una persona; si no, nada. Hoy solo `case_close` escribe `resolved_by`, así que la columna ya dice exactamente eso. Lo que cambia es que decidir deja de pisarla.

| Cómo terminó | Qué contesta | Por qué |
|---|---|---|
| La cerró una persona | La hora del cierre | Igual que hoy |
| La reportó una persona | La hora del reporte | La escribe `private.fault_left` |
| Reportada, y decidida después | La hora del reporte | `case_close` conserva `resolved_at`, `resolved_by` y `resolved_name` si estaba por decidir |
| La terminó el sistema, y la decidió después el administrador | Nada | `resolved_by` sigue vacío: ninguna persona atendió ese problema |
| La cerró una persona por otra pantalla (`relief_decide`, `photo_request_seen`, `review_verification`) | La hora de ese cierre | `alert_case_sync` ya copia ahí la hora; ahora copia también quién. Si quedó por decidir, es la hora en que la dio por vista |
| La terminó o la cerró el sistema | Nada | Igual que hoy |
| Reabierta | Nada | `case_reopen` ya lo borra |

Las que el sistema dejó abiertas en administración con `cumplido` no tienen `resolved_at`: al decidirlas, `case_close` pone la hora en que el puesto se cubrió (`attend_since`) y a nadie en `resolved_by`.

### La versión del guarda: `private.fault_hears(a public.alerts)`
Sí, desde que está por decidir (`private.fault_undecided`) y, como hoy, si ya tiene una falta. `public.fault_reply` le pregunta a ella y `public.guard_faults` muestra lo mismo que ella acepta.

- **Dónde lo ve:** en "Mis faltas", como "Por decidir", con la alerta, el sitio, la hora y cada reporte con su nota. En un solo lugar: el mensaje del reporte pasa a ser de clase `reported` y `public.guard_alert_threads` no lo entrega nunca, ni antes ni después de decidir.
- **Vale para toda falta por decidir con guarda conocido,** también la que dejó el sistema: ahí el reporte dice "Sistema" y lo que pasó.
- **Quién lo reportó:** ve el rol ("Supervisión", "Monitoreo"), no el nombre. El nombre sigue en el caso para la administración.
- **Se le avisa una vez,** cuando la alerta pasa a estar por decidir. Lo hace `private.alert_case_auto_event`, el disparador que ya corre después de cada cambio, así que sirve para cualquier camino. Es el aviso normal de siempre (`alert_response`), sin sirena. La llave del aviso es la alerta y cuántas veces se ha reabierto (`reopen_count`): ni un segundo reporte, ni una que el sistema saca y vuelve a dejar por decidir (C36), avisan otra vez. Si la administración la reabre y vuelve a quedar por decidir, sí.
- **La administración la lee en el caso,** junto a los reportes. No le llega aviso: decidir no suena ni urge. Le aparece como mensaje sin leer, como hoy.
- **Solo la lee quien ya la podía leer:** `private.is_fault_reply_recipient`, que no cambia. Mientras falta decidir es la administración. La tarjeta de supervisor y monitoreo no trae ni la versión ni si la dio.
- **Puede decidir sin ella.** El caso y el cuadro de decidir dicen si el guarda ya la dio o no.
- **Tres veces antes de decidir y tres después.** Hoy son tres en total: quien las use antes se quedaría sin poder responder a la consecuencia. `private.fault_replies_left` cuenta desde el último registro del caso que trae resultado (`outcome`): cerrarlo o cambiar el resultado. Reabrir no es decidir y no devuelve ninguna.
- **Si la administración decide mientras él escribe,** su versión se guarda igual en el caso.

Qué entrega `public.guard_faults` en una por decidir, y qué lee el guarda con el APK de hoy:

| Dato | Qué lleva | APK de hoy |
|---|---|---|
| `status` | `review` | "En revisión de administración" |
| `fault_type` | La posible falta (`suggested_fault`) | "Foto no tomada" |
| `recorded_role` | El rol del primer reporte; `system` si lo dejó el sistema | "Registrada por Supervisor" |
| `recorded_by` | Vacío: no se dice el nombre | No sale nada después del rol |
| `recorded_at` | La hora del primer reporte, o la hora en que terminó si fue el sistema | "29/12 22:40" |
| `note` | La nota del primer reporte, o la del sistema | La nota |
| `reports`, `replies_left` | Todos los reportes sin nombre, y cuántas versiones le quedan | No los lee |

Lo único que el APK de hoy dice de más es "Registrada", debajo de "En revisión de administración"; el nuevo dice "Reportó". Una ya decidida se entrega igual que hoy, y una reabierta después de decidirse vuelve a las filas de arriba.

**El color, el orden y los tiempos no cambian.** Reportar calla igual que hoy calla cerrar, y si el problema sigue, vuelve a los mismos minutos. Lo único que cambia de hora es la falla de arriba: la roja de hoy ya no se atrasa por decidir la de ayer.

**"Para mí no fue falta" no cuenta como justificación** para los plazos de "fuera del puesto" y presencia (`case_outcome = 'justified'`): nadie la ha justificado. Esas alertas nacen sin posible falta, así que la primera vez el supervisor las justifica como hoy. Solo se nota si ya había una falta reportada o el caso se reabrió: ahí vuelve a sonar al plazo de una falta, el más corto.

## Qué se borra
- `private.closed_by_person`
- `private.fault_to_decide`
- El rechazo de `public.fault_reply` a una falta que aún no se decide
- La copia de "por decidir" en `private.alert_status`, `private.alert_is_case`, `private.alert_group` y `public.supervisor_overview`
- La condición propia de quién puede en `public.case_consequence_set` (el supervisor pone la primera) y en `public.case_change`

## Qué más cambia
**Decidir**
- `private.fault_report`: nueva. Llama a `private.fault_left` y escribe el registro y el mensaje.
- `public.case_close`: pregunta a la dueña y no pisa quién la terminó.
- `public.case_change`, `public.case_consequence_set`: preguntan a la dueña. El supervisor ve la consecuencia, como hoy.
- `public.case_reopen`: conserva la falta que tenía el caso.
- `public.alert_case_events`: su lista de clases acepta `reported`. Ahí queda el reporte, con `fault_type` y sin `outcome`: no es una falta y no entra al historial del guarda.

**Dejar por decidir** (llamaban a `private.fault_to_decide`)
- `private.duty_fault_case`, `private.outside_to_case`, `private.post_case_filled` y `public.case_reopen`.

**Hora en que una persona la terminó** (dejan de leer `closed_at` o `private.closed_by_person`)
- `private.post_closed_case`, `private.post_empty_check`, `private.outside_justified`, `private.post_no_shift_tick`, `private.presence_check`, `private.alert_problem`, `private.presence_just_track`.
- `private.closed_alert_note`, `private.post_return_text`: además dicen "la reportó como posible falta" si aún no se decide.

**Dónde se ve**
- `private.alert_card_fault`: nueva. Dice si quien mira decide la falta, si está por decidir y qué reportó cada persona. La pantalla no lo deduce.
- `public.alert_card`: la suma a la tarjeta de toda alerta: también en un pánico (C16), en un caso cerrado (quién pone la consecuencia) y en un puesto que se quedó solo sin que se sepa de quién fue.
- `private.alert_card_fault`: lleva también lo que dijo el guarda. Los reportes los pide a `private.fault_reports`.
- `public.guard_alert_threads`: no entrega el mensaje del reporte ni el nombre de quien lo hizo. Si está por decidir lo pregunta a la dueña, también para la hora de término.
- `public.case_files`: entrega lo que contesta `private.fault_undecided`; Expedientes lo lee y deja de deducirlo. Conserva `review_pending` para la app vieja.

**La versión del guarda**
- `public.fault_reply`, `public.guard_faults`: preguntan a `private.fault_hears`. Lo que falta por decidir sale con el estado `review`, que la app vieja ya muestra como "En revisión de administración" y con su botón "Dar mi versión".
- `private.fault_replies_left`: cuenta desde la última decisión. `public.guard_faults` entrega cuántas le quedan y la app deja de contarlas.
- `private.alert_case_auto_event`: avisa al guarda cuando queda por decidir.

**App (web y APK)**
- `lib/alerts/alert_card.dart`: lee lo nuevo de la tarjeta.
- `lib/screens/sites/case_panel.dart`: el cuadro de cerrar y los botones según quién decide, y la clase `reported` en el registro. "Cambiar el resultado" lee de la tarjeta de esa alerta quién decide, también desde `lib/screens/admin/justifications_view.dart`.
- `lib/screens/guard/guard_faults_page.dart`, `lib/screens/guard/guard_home.dart`, `lib/screens/guard/guard_session.dart`: "Por decidir" en "Mis faltas". El botón de Inicio lo cuenta, y el aviso abre esa pantalla.
- `lib/screens/sites/alert_chat.dart`, `lib/screens/sites/alert_history.dart`, `lib/screens/sites/site_alerts_card.dart`: "Por decidir" lo dice la base; dejan de deducirlo.
- `lib/screens/admin/admin_shifts.dart`: el aviso al cerrar una ausencia dice lo que de verdad quedó.

**Documentos:** `docs/alertas-y-panico.md`, `docs/supervisor-y-monitoreo.md`, `docs/guarda-y-rondas.md`, `docs/mapa-de-pantallas.md`, y la línea "En la app" de la regla base 36.

**No cambia:** `public.close_shift_absence` cierra por `public.case_close`, así que hereda la regla. `public.review_verification`, `public.relief_decide`, `private.photo_request_seen`, `private.late_start_close`, `private.cover_arrive_do`, `private.cover_arrived_apply`, `private.cover_release`, `private.cover_end_without_site` y `public.report_phone_setup` siguen igual: el candado las cubre. Las faltas y consecuencias que ya puso un supervisor se quedan como están. El supervisor y monitoreo siguen cerrando lo que no es falta ni posible falta.

## Qué queda para el PR 286
| Pregunta | Quién la contesta |
|---|---|
| Quién puede decidir | Este diseño: `private.fault_decides` |
| De quién es la falta y cuál | PR 286: `private.case_faults` |

El 286 reescribe `case_close`, `case_change` y `case_consequence_set`. Desde aquí `suggested_fault` puede traer lo que reportó una persona: `private.case_faults` no debe leerla como un dato del sistema. Quién la puso está en el registro (`reported`). Al ponerse al día conserva la pregunta a `private.fault_decides` y le agrega la suya. `una_regla_un_dueno.sql` falla si alguna deja de preguntar.

`alerts.guard_id` puede nombrar a quien no faltó hasta que salga el 286, en las que deja el sistema. El aviso le llega a esa persona, y por eso dice que todavía no es una falta y le pide su versión. El 286 corrige el nombre y con él a quién se le avisa; aquí no se decide.

## Mensajes
| Quién | Cuándo | Qué lee |
|---|---|---|
| Supervisor, monitoreo | Abre una alerta con posible falta | "Posible falta: foto no tomada. Escriba lo que vio: la alerta deja de sonar y la administración decide." Botón: "Reportar lo que vi" |
| Supervisor, monitoreo | Cierra otra alerta | "Sin falta: se cierra" o "Posible falta: la reporta y decide la administración" |
| Supervisor, monitoreo | Reportó | "Reportado. La alerta ya no suena y la administración decide si fue falta." |
| Supervisor, monitoreo | Vuelve a abrirla | "Reportada por Sahir a las 10:40 PM. Falta que la administración decida." |
| Administrador | Título del grupo "Por decidir falta" | "Ya no suena. Decida si fue falta o justifíquela." (hoy dice "El guarda ya llegó", y en una reportada puede no haber llegado) |
| Supervisor, monitoreo | Título del grupo "Por decidir falta" | "Ya no suena. La administración decide si fue falta." |
| Supervisor | Ve una falta sin consecuencia | "La consecuencia la decide la administración." |
| Administrador | Abre un caso reportado | "Sahir reportó a las 10:40 PM: posible falta, foto no tomada", su nota, y el botón "Confirmar falta o justificar" |
| Administrador | El supervisor cree que no fue falta | "Sahir reportó a las 10:40 PM: cree que no fue falta", y su nota |
| Administrador | Dos reportes no coinciden | Los dos, con nombre y hora: "Monitoreo reportó a las 10:40 PM: posible falta, foto no tomada" y "Sahir reportó a las 10:52 PM: cree que no fue falta" |
| Administrador | Entró un dato después del reporte | "La foto se tomó a tiempo y llegó tarde (sin señal). Falta que usted decida." |
| Supervisor, monitoreo | Reporta una ya reportada | "Ya la había reportado Monitoreo a las 10:40 PM. Lo suyo se sumó al caso y la administración decide." |
| Administrador | Cierra una ausencia desde el turno (el supervisor no tiene ese botón) | "Falta registrada en el historial del guarda." o "Justificada: no queda como falta del guarda." |
| Supervisor, monitoreo | Intenta poner una consecuencia (app vieja) | "La consecuencia la decide la administración. Escriba lo que vio en el caso y ella la decide." |
| Supervisor, monitoreo | Intenta cambiar el resultado (app vieja) | "El resultado solo lo cambia la administración. Escriba en el caso por qué debe cambiar." |
| Supervisor, monitoreo, administrador | Abre la foto o resuelve el relevo de una alerta con posible falta | En el caso: "Sahir vio la foto a las 10:52 PM. Falta que la administración decida." Al administrador: "Falta que usted decida." |
| Guarda | La administración decide que sí | Lo de hoy: "Se registró una falta en tu historial" |
| Guarda | Lo reportan (aviso) | "Le reportaron algo por revisar": "Ronda no hecha · Casa. «No pasó por la bodega». Todavía no es una falta: toque para dar su versión antes de que la administración decida." Al tocarlo se abre "Mis faltas" en esa alerta, con el botón "Dar mi versión". El APK de hoy abre la app, y ahí está "Mis faltas" |
| Guarda | "Mis faltas", por decidir | "Por decidir. Supervisión reportó a las 10:40 PM: foto no tomada", la nota, y "Todavía no es una falta. Cuente qué pasó: la administración lo lee antes de decidir." Botón: "Dar mi versión" |
| Guarda | Ya dio su versión | "La administración ya tiene su versión. Aquí verá lo que decida." |
| Guarda | Inicio, con algo por decidir | "Mis faltas (0) · 1 por decidir" |
| Guarda | La administración decide que no | Sin aviso. Sale de "Mis faltas". Si hablaron por esa alerta, en la conversación lee "Caso cerrado · Justificada" y la nota, como hoy |
| Administrador | El guarda dio su versión | "Beto dice (10:52 PM):" y su texto |
| Administrador | Aún no la da | "Beto no ha dado su versión. Puede decidir igual o esperar." |

## Qué pasa si
- **El supervisor no tiene señal:** igual que hoy al cerrar: no se guarda y la app lo dice.
- **Sahir y monitoreo reportan los dos:** queda la hora del primero, y lo del segundo se suma al registro.
- **El guarda no tiene culpa y el supervisor lo explica:** la administración lo justifica con un toque; la explicación ya está en el caso.
- **La alerta no es de un guarda:** nadie puede ponerle falta, como hoy, y no se le avisa a nadie.
- **El guarda no contesta:** la administración decide cuando quiera; el caso dice que no la dio.
- **El guarda no tiene señal:** su versión sale por la cola al volver, una sola vez.
- **Al guarda lo dieron de baja:** no recibe aviso, y la administración decide.
- **No hay administrador activo:** queda por decidir. No suena ni se decide sola.
- **La app vieja:** sigue llamando a la misma puerta y el servidor lo guarda como reporte. Su aviso dirá "Falta registrada" hasta que se actualice; al abrir el caso dice "Por revisar", y en el registro el reporte sale con el nombre y la nota, sin la palabra "reportó".

## Cómo se publica, con gente adentro (contrato y revisión, §10)
Dos migraciones seguidas en el mismo PR.
1. **Agrega:** las dueñas, `private.fault_report`, la clase `reported`, el texto nuevo de las funciones que leen la versión del guarda con su aviso, y al final `case_close`: nada queda por decidir antes de que todas sepan leerlo. `private.closed_by_person` y `private.fault_to_decide` siguen para lo que ya empezó.
2. **Exige y borra**, después de esperar a que termine lo que ya había empezado: pone el candado en `private.alert_case_sync` y borra esas dos.

El candado no va en la primera. Un cierre que ya empezó sigue con su texto viejo y no pregunta: con el candado puesto, la alerta quedaba por decidir y ese texto anotaba igual "Caso cerrado · Falta del guarda" y le avisaba al guarda. Lo mostró C24. Entre una y otra, el cierre ya pregunta quién decide y las demás pantallas terminan una alerta como hoy; si la segunda no entra, así se queda.

No se reescriben alertas viejas. Las que una persona cerró por otra pantalla en los 30 minutos anteriores no tienen `resolved_by`: si su problema sigue, pueden volver a sonar antes de su plazo, una sola vez. En "Puesto sin turno programado" ese plazo es de 24 horas.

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
| C7 | Al reportar solo le llega un aviso al guarda, normal y una sola vez, sin nombre; a nadie más. En "Mis faltas" ve la nota y el rol de quien reportó, no el nombre, y en su conversación no aparece el reporte | `supabase/tests/quien_decide_la_falta.sql` |
| C8 | Supervisor y monitoreo intentan poner o cambiar una consecuencia: se rechaza; el administrador sí puede | `supabase/tests/consecuencias_de_casos.sql` |
| C9 | Supervisor y monitoreo intentan cambiar el resultado de un caso cerrado: se rechaza | `supabase/tests/quien_decide_la_falta.sql` |
| C10 | La alerta ya había subido sola y el supervisor reporta: deja de sonar y sigue en la lista por decidir de la administración | `supabase/tests/quien_decide_la_falta.sql` |
| C11 | Lo que hoy solo cierra el administrador sigue rechazado para el supervisor, también como reporte | `supabase/tests/quien_decide_la_falta.sql` |
| C12 | Puesto vacío reportado y el puesto sigue vacío: vuelve a sonar al mismo minuto que tras un cierre de hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C13 | Reportada ayer, alguien recibió después, hoy el puesto queda vacío a las 6:00 y el administrador decide la de ayer a las 6:02: la roja de hoy nace a las 6:05 | `supabase/tests/quien_decide_la_falta.sql` |
| C14 | "Fuera del puesto" reportado y la causa sigue: vuelve igual que tras un cierre de hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C15 | Reportan supervisor y monitoreo: manda la hora del primero y quedan los dos en el registro | `supabase/tests/quien_decide_la_falta.sql` |
| C16 | Un pánico cerrado con falta por el supervisor: el pánico termina en todos los teléfonos como hoy y la falta queda por decidir | `supabase/tests/quien_decide_la_falta.sql` |
| C17 | Quien pidió auxilio no puede terminar su propio pánico reportándolo | `supabase/tests/quien_decide_la_falta.sql` |
| C18 | El administrador reabre un caso con posible falta, reportada o ya decidida como falta: el supervisor sigue sin poder decidirla | `supabase/tests/quien_decide_la_falta.sql` |
| C19 | Un supervisor de otro sitio y un administrador de otra empresa: rechazados | `supabase/tests/quien_decide_la_falta.sql` |
| C20 | "Cerrar ausencia" hecha por un supervisor queda por decidir; por el administrador, decidida | `supabase/tests/quien_decide_la_falta.sql` |
| C21 | Las faltas y consecuencias puestas antes por un supervisor siguen iguales | `supabase/tests/quien_decide_la_falta.sql` |
| C22 | Cada botón de cada rol deja sonando lo mismo que hoy; solo cambia el estado de "falta" para supervisor y monitoreo | `supabase/tests/escalera_botones.sql` |
| C23 | Ninguna función decide por su cuenta quién pone una falta o una consecuencia: falla si otra que no sea `case_close`, `case_change`, `case_reopen` o el disparador escribe `closed_by` o un resultado con nombre, o si el disparador deja de preguntar a la dueña en un cierre o en un `reviewed_by` | `supabase/tests/una_regla_un_dueno.sql` |
| C24 | Publicado con gente adentro: un cierre a medias termina entero como antes o como después | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C25 | Cada rol ve su cuadro, su botón y sus textos | `test/quien_decide_la_falta_test.dart` |
| C26 | De punta a punta en la web: el supervisor reporta, el administrador lo ve por decidir y lo confirma, y queda en el historial del guarda | `e2e/simulacro.js` |
| C27 | Igual que C13, con una que terminó el sistema y nadie reportó. Tiene que salir en rojo con el código de hoy, donde la roja espera hasta las 6:32 | `supabase/tests/quien_decide_la_falta.sql` |
| C28 | "Sin señales" reportada, el teléfono volvió y calló otra vez, y el administrador decide la primera en ese momento: la nueva sale a su tiempo normal | `supabase/tests/quien_decide_la_falta.sql` |
| C29 | Monitoreo reporta falta en una alerta sin posible falta y el supervisor la cierra "sin falta": sigue por decidir, con los dos reportes | `supabase/tests/quien_decide_la_falta.sql` |
| C30 | Reportada "foto no tomada" y la foto entra al volver la señal: sigue por decidir, con el dato en el caso | `supabase/tests/quien_decide_la_falta.sql` |
| C31 | Reportada una entrada sin ubicación y llega la primera ubicación dentro: sigue por decidir | `supabase/tests/quien_decide_la_falta.sql` |
| C32 | Reportada y se cancela la solicitud de foto, el guarda dice que no pudo, o quien la pidió ve la foto: sigue por decidir y no vuelve a sonar | `supabase/tests/quien_decide_la_falta.sql` |
| C33 | Reportado un relevo y el supervisor toca "Sigue el mismo guarda" o "Cubro yo": el relevo queda decidido y la falta por decidir | `supabase/tests/quien_decide_la_falta.sql` |
| C34 | Reportado "puesto incompleto" y el puesto se completa: sigue por decidir | `supabase/tests/quien_decide_la_falta.sql` |
| C35 | Se apaga el módulo con una falta por decidir: sigue por decidir y no suena; las demás se cierran como hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C36 | El sistema la dejó por decidir en administración, el puesto se vuelve a quedar solo y suena como hoy: el candado no frena lo que no es terminarla | `supabase/tests/quien_decide_la_falta.sql` |
| C37 | La tabla de `private.ended_by_person_at`, fila por fila: cada origen contesta la hora que dice | `supabase/tests/quien_decide_la_falta.sql` |
| C38 | Cada mensaje de rechazo dice por qué y qué hacer | `supabase/tests/quien_decide_la_falta.sql` |
| C39 | Ninguna función vuelve a escribir la condición de "por decidir" ni la de quién la terminó | `supabase/tests/una_regla_un_dueno.sql` |
| C40 | Foto pedida sin respuesta, llega tarde y el supervisor que la pidió la abre: deja de sonar y queda por decidir. Tiene que salir en rojo con el código de hoy, que la cierra "Justificada" con su nombre | `supabase/tests/quien_decide_la_falta.sql` |
| C41 | Igual que C40, con monitoreo | `supabase/tests/quien_decide_la_falta.sql` |
| C42 | Igual que C40, con el administrador: verla no la decide; la decide al cerrarla con resultado | `supabase/tests/quien_decide_la_falta.sql` |
| C43 | Relevo con "Posible falta: ausente" todavía sonando, y el supervisor toca "Sigue el mismo guarda" o "Cubro yo": el relevo queda decidido y la falta por decidir | `supabase/tests/quien_decide_la_falta.sql` |
| C44 | Las mismas pantallas sobre una alerta sin posible falta: se cierra como hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C45 | Posible falta que nadie reportó y el sistema la desmiente (la foto se tomó a tiempo, `reviewed_at` sin nombre): se cierra sola, como hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C46 | La tabla del candado, casilla por casilla, y el dato queda anotado una sola vez | `supabase/tests/quien_decide_la_falta.sql` |
| C47 | Juan inicia turno 40 minutos tarde: la alerta deja de sonar y queda por decidir, con su hora y sin nombre de persona, tanto si ya había subido a administración como si no. Tiene que salir igual con el código de hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C48 | "Dijo que cubría y no ha llegado" y al fin llega, el guarda recibe el puesto o el sitio se apaga: se cierra sola, como hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C49 | Llega quien cubría el puesto de Juan: la ausencia de Juan queda por decidir en administración, como hoy | `supabase/tests/quien_decide_la_falta.sql` |

| C50 | El guarda da su versión con la falta por decidir: la administración la ve en el caso, sin aviso al teléfono, y la falta sigue por decidir. Tiene que salir en rojo con el código de hoy | `supabase/tests/quien_decide_la_falta.sql` |
| C51 | El guarda no contesta: la administración decide igual, y la tarjeta decía que no había versión | `supabase/tests/quien_decide_la_falta.sql` |
| C52 | La administración decide mientras el guarda escribe: su versión queda en el caso | `supabase/tests/quien_decide_la_falta.sql` |
| C53 | Tres versiones antes de decidir: después de decidida puede responder otra vez; la cuarta seguida se rechaza y dice por qué | `supabase/tests/quien_decide_la_falta.sql` |
| C54 | La que dejó el sistema (inició 40 minutos tarde): el guarda la ve por decidir, con "Sistema", y puede dar su versión | `supabase/tests/quien_decide_la_falta.sql` |
| C55 | Otro guarda no ve ni contesta una falta ajena, y una alerta sin posible falta no acepta versión | `supabase/tests/quien_decide_la_falta.sql` |
| C56 | La misma versión enviada dos veces por la cola queda una vez | `supabase/tests/quien_decide_la_falta.sql` |
| C57 | Alerta sin guarda o guarda dado de baja: no sale aviso | `supabase/tests/quien_decide_la_falta.sql` |
| C58 | Reabierta y vuelta a reportar: avisa otra vez y muestra solo lo reportado desde que se reabrió | `supabase/tests/quien_decide_la_falta.sql` |
| C61 | Supervisor y monitoreo abren la tarjeta de una por decidir con versión: no la ven, ni que la dio; la administración sí | `supabase/tests/quien_decide_la_falta.sql` |
| C62 | Una que dejó el sistema sale de "por decidir" porque el puesto se quedó solo, y vuelve a entrar al cubrirse: un solo aviso | `supabase/tests/quien_decide_la_falta.sql` |
| C63 | Lo que recibe el APK de hoy en una por decidir: cada dato de la tabla, sin nombre | `supabase/tests/quien_decide_la_falta.sql` |
| C59 | "Mis faltas" con algo por decidir, con versión y sin ella, y el botón de Inicio | `test/quien_decide_la_falta_test.dart` |
| C60 | Solo `private.fault_hears` contesta si el guarda puede dar su versión | `supabase/tests/una_regla_un_dueno.sql` |

## Decidido por Claude
- "Para mí no fue falta" se guarda como opinión de quien reporta, a la vista del administrador.
- Al supervisor no le suena nada cuando la administración decide: lo ve en el caso.
- Al guarda le llega un aviso sin sirena cuando lo reportan, la administración puede decidir sin su versión y él no ve el nombre de quien lo reportó. Isaac dijo que sí a las tres el 30 dic (regla base 36).
- Tres versiones antes de decidir y tres después, en vez de tres en total.
- La versión no le avisa al teléfono de la administración mientras falta decidir.
- Lo que el sistema averigua después de un reporte se suma al caso y no lo cierra, aunque favorezca al guarda.
- Ver la foto o resolver el relevo no decide la falta, tampoco si lo hace el administrador: la decide al cerrar el caso con resultado.
- Apagar un módulo no borra las faltas por decidir que ya tenía.
