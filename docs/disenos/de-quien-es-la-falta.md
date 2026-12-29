# Diseño: de quién es la falta en un caso de puesto

Falla 37 de las pruebas del 26 de diciembre. Isaac: "la falta es de quién la cometió" (contrato de turnos, R15 y R19).

## Causa raíz
Beto entrega Garita a su hora. Juan nunca llega. Ana cubre. El caso queda "Posible falta: fuera del sitio" **a nombre de Beto**, con "Falta del guarda" ya marcada y sin decir el nombre.

- **Capa donde nace: SQL.** `alerts.guard_id` dice de quién habla la alerta, con quién se conversa y además quién faltó. Son cosas distintas metidas en un solo dato. Nace con el último que tuvo el puesto, y al cerrar ese carga con la falta.
- `private.fault_to_decide` escribe `off_site` a quien esté ahí, sin mirar turnos ni entregas.
- "¿Quién faltó y a qué?" se contesta hoy en ocho lugares, y cada uno ve un solo caso: `fault_to_decide`, `cover_arrived_apply`, `cover_release`, `case_missing_guard`, `duty_fault_keep`, `alert_case_sync` ("llegada tarde" al nacer), `close_shift_absence` ("llegada tarde" a quien no llegó) y `case_change` (castiga a `guard_id` en un caso ya cerrado).
- **Pantalla:** `_closeDialog` marca "Falta del guarda" por su cuenta. R15: la falta nunca es automática.

De lo mismo sale: la llegada tarde de Juan se le propone a Beto; "El relevo no llegó" castiga a Beto, que se quedó cuidando; si Beto también se fue antes de hora, una de las dos faltas se pierde; "Cerrar ausencia" dice que cerró y no cierra nada; en la conversación del teléfono de Beto sale la falta de Juan; y si a media jornada le dan el turno de Juan a Luis, la ausencia de Juan desaparece y Luis sale tarde.

## Función dueña de la regla
- De quién es la falta y cuál es: `private.case_faults`
- Escribirla en el caso, y abrir el caso propio de los demás: `private.case_faults_write`
- De qué turnos habla un caso: `private.case_shifts`
- Desde cuándo y hasta cuándo estuvo solo el puesto, y quién lo tenía: `private.case_gaps`
- De quién era un turno a una hora: `private.shift_guard_at`
- Escribir en la conversación un mensaje que habla de la falta: `private.fault_message`
- Qué mensajes del caso lee un guarda: `public.guard_alert_threads`

## Un dato propio para quien faltó
Dos columnas nuevas en `public.alerts`: `fault_guard_id` (quién) y `fault_shift_id` (por qué turno). `suggested_fault` y `fault_type` siguen diciendo cuál. `guard_id` se queda como "de quién habla el caso y con quién se conversa", y este PR no lo cambia en ningún caso vivo. En un caso justificado, `fault_*` conserva a la persona cuya posible falta se decidió.

Todo lo que hoy lee `alerts.guard_id` tiene un destino. La lista sale de la base y de la app, no de la memoria:

| Destino | Quién |
|---|---|
| **Falta:** pasa a `fault_guard_id` | `case_close`, `case_change`, `case_reopen`, `case_consequence_set`, `case_consequence_answer`, `fault_reply`, `guard_faults`, `case_files`, `shift_events_from_alert`, `alert_case_auto_event`, `consequence_void_on_change`, `close_shift_absence`, y las nuevas `case_faults`, `case_faults_write` y `fault_home_post` |
| **Los dos:** la conversación es de `guard_id`; la falta, de `fault_guard_id` | `guard_alert_threads`, `case_escalate`, y las nuevas `case_fault_person` y `fault_person_check` |
| **Conversación:** sigue en `guard_id` | `alert_arrive`, `alert_card_who`, `alert_contact_guard`, `alert_contacts`, `alert_guard_location`, `alert_guard_name`, `alert_mark_read`, `alert_reply`, `alert_respond`, `guard_context`, `guard_return_pending`, `guard_in_alert`, `panic_message_to`, `report_op_saved`, `report_rejected_op`, `submit_incident_report` |
| **De quién habla el caso** (escalera, juntar casos, puesto lleno, presencia, rondas): sigue en `guard_id` | `alert_case_sync`, `alert_cause_end`, `alert_climb`, `alert_first_people`, `alert_one_case`, `alert_problem`, `alert_shift`, `alert_who_goes`, `case_gaps` (nueva), `cover_arrived_apply`, `cover_ends`, `cover_fills_post`, `cover_release`, `duty_end`, `duty_fault_case`, `hand_cut_after_close`, `late_start_close`, `location_marks_tick`, `outside_justified`, `outside_to_case`, `panic_case_to_admin`, `patrol_missed_alert`, `patrol_tick`, `post_closed_case`, `post_guard_back`, `post_release_tick`, `presence_check`, `presence_just_track`, `shift_end_close`, `shift_log_counts`, `start_ends`, `phone_grant_decide`, `phone_grant_info`, `supervisor_overview` |
| **Otra tabla:** nombran `alerts` y `guard_id`, pero el `guard_id` es de turnos, rondas, fotos, estancias o teléfonos (`alert_open` solo lo escribe al nacer) | `alert_open`, `cover_link`, `alert_alarm_plan`, `alert_cause_resume`, `alert_commit`, `alert_return_settle`, `cover_decides`, `cover_keep`, `cover_moved`, `cover_next`, `patrol_my_missed`, `patrol_record`, `phone_sleep_check`, `photo_request_alert`, `photo_request_outcome`, `post_empty_check`, `post_short_tick`, `shift_location_tick`, `track_cleanup_tick`, `cover_cant_arrive`, `entry_resident_reply`, `panic_coming`, `patrol_missed_seen`, `presence_justifications_list`, `record_handover`, `record_verification`, `reopen_verification`, `report_phone_setup`, `review_verification`, `shift_cover_arrive`, `site_cover_open`, `site_rounds`, la vista `shift_log` y las políticas `case_consequences_select` y `case_consequence_events_select` (leen el `guard_id` de su propia tabla) |
| **Se borran** | `case_missing_guard`, `duty_fault_keep`, la rama del guarda en la política `alert_messages_select` |

**En la app.** Pasan a `fault_guard_id`: el botón y el cuadro de falta de `case_panel.dart` (543 y 761) y el filtro y la fila de consecuencia de `alert_history.dart` (133 y 265). Siguen en `guard_id`: ubicación del guarda en `case_panel.dart` (497), `alert_chat.dart`, `site_alerts_card.dart` (título y conversación), `alert_views.dart`, `admin_data.dart` y `alert_about.dart`.

**En las tablas del expediente:** `alert_case_events.guard_id`, `case_consequences.guard_id`, `case_consequence_events.guard_id` y `audit_log.target_user` guardan a la persona de la falta; si el renglón no trata de una falta, a la de la conversación.

**Para que no aparezca otro sin destino:** `supabase/tests/una_regla_un_dueno.sql` saca del catálogo de la base toda función, disparador, vista y política que nombre `guard_id` junto a `alerts`, `alert_case_events`, `case_consequences` o `case_consequence_events`, y falla si una no está en la lista con su destino, o si una de la lista ya no existe. Las que nombran las dos cosas pero leen el `guard_id` de otra tabla van con el destino "otra tabla". `test/de_quien_es_la_falta_test.dart` hace lo mismo con los archivos de `lib/`.

## Quién lee los mensajes de la falta
La conversación de Beto le entrega hoy todo mensaje que no sea del sistema: también "Falta del guarda…", la consecuencia y la versión de Juan.

- Columna nueva `alert_messages.fault_guard_id`: de la falta de quién habla el mensaje. Vacía, es conversación.
- `private.fault_message` es la única que escribe esos mensajes. La usan `case_close`, `case_change`, `case_reopen`, `case_escalate`, `case_consequence_set`, `case_consequence_answer` y `fault_reply`. También marca los de un caso justificado: la nota puede nombrar a Juan.
- `public.guard_alert_threads` saca una sola vez los mensajes que esa persona puede leer (no son del sistema, y `fault_guard_id` está vacío o es ella) y de ahí salen la lista, "sin leer" y la última hora. `resolved_note`, el resultado y el tipo siguen la misma condición. Para Beto, el caso de Juan dice solo que se cerró.
- **La tabla directa.** La política `alert_messages_select` tiene una rama para `guard_id`, pero no entrega nada: pregunta a `alerts`, y ahí el guarda no tiene lectura. Lo probé en Postgres 16 con dos tablas iguales de permiso: cero filas. Se borra la rama en vez de arreglarla, para que quede una sola puerta. El chat del guarda no pierde nada: ya se pone al día cada 30 segundos y al volver a la app.
- Supervisor, monitoreo y administración leen lo mismo que hoy.
- **Mensajes de antes:** la migración copia `guard_id` a los mensajes de resultado, consecuencia y versión que ya existen. Son de la misma persona: nadie deja de ver lo suyo.

## El teléfono de quien tiene la falta
- `public.guard_faults` busca por `alert_case_events.guard_id` en los renglones con resultado de falta, no por el caso. Si la falta de Beto se anula y pasa a Juan, cada uno ve la suya: Beto "anulada" y Juan "registrada". La nota, el motivo, la consecuencia y las respuestas salen solo a la persona de quien hablan.
- `fault_reply` y `case_consequence_answer` aceptan a esa misma persona.
- **Aviso:** los de falta registrada, falta anulada y consecuencia por firmar salen con un tipo nuevo, `falta`, en vez de `alert_response`. `lib/push/notice_router.dart` lo reconoce y `lib/screens/guard/guard_home.dart` abre "Mis faltas" en esa falta. Suena igual que hoy.
- **APK viejo:** no conoce ese tipo, así que el toque abre la app en Inicio y ya no sale "Ese caso ya no está disponible". Ahí está el botón "Mis faltas", y el texto del aviso manda a buscarlo.
- Si la falta no carga, la pantalla lo dice y ofrece reintentar; no dice que no existe.

## Cómo decide
`private.case_faults(a public.alerts)` solo lee. Devuelve cero o más renglones: guarda, tipo, turno, explicación y la recepción o el turno del que sale. **Nadie le dice quién llenó el puesto ni cuándo: lo saca ella**, y por eso contesta lo mismo al cerrar, al reabrir, en la pantalla o en el reloj.

**Son dos preguntas distintas y ninguna depende de la otra:**

**Pregunta 1. ¿Quién debía llegar, y llegó?** Sale del **turno**. No importa si el puesto quedó solo: que otro lo llene no borra la ausencia (R19). Los turnos de un caso los da `private.case_shifts(a)`, uno por uno con cada hecho del caso, el suyo y los que se le juntaron (`alert_merged`):
- **"No ha iniciado su turno"** (`late_start`): el turno que nombra su propia llave. Ese y ningún otro.
- **Alerta de puesto** (`relief`): los turnos de ese puesto que corren en algún momento entre que le tocaba salir a quien lo tenía, o que se fue si se fue antes, y que lo recibió o cubrió **otra** persona (si nadie, ahora). Si quien lo tenía no tiene turno, desde que nació el hecho. Que él se haya quedado, y que ya se haya ido, no cambia ninguna de las dos horas. **No entra el turno con el que quien lo tenía recibió el puesto**, aunque todavía corra: por ese turno contesta solo en la pregunta 2. Su segundo turno, en un turno doble, sí entra.

**Pregunta 2. ¿Quién dejó el puesto, y podía?** Sale del **tramo en que el puesto quedó solo**, que da `private.case_gaps(a)` con las estancias de `public.post_stays` (PR 224, parte 1). Solo para los hechos `relief`: "no ha iniciado su turno" habla de quien llega, nunca de quien se va.
- **Quién lo tenía:** la estancia del acta que nombra la llave del hecho. Si no nombra ninguna, la última que había empezado cuando nació el hecho.
- **Desde:** cuando esa estancia terminó. Si no ha terminado, no hay tramo y nadie dejó nada.
- **Hasta:** la primera estancia de ese puesto que empieza después, de quien lo recibe o lo cubre. Si no hay, sigue solo.
- **Puesto que nunca tuvo a nadie:** no hay a quién preguntarle. La pregunta 1 mira los turnos que corren desde que nació el hecho.
- **Casos de antes de `post_stays`** (26 dic): esa tabla empezó solo con quien estaba en su puesto ese día. Si no hay estancia para ese momento, la pregunta 2 no se contesta y el caso lo dice. La 1 sí: sale del turno y las actas.

En las dos, **la hora** es la comprobada del acta o de la llegada, no la de cuando entró al sistema: una recepción sin señal a las 5:58 vale 5:58. Y lo que pasa después no mueve la respuesta: Juan falta a las 6 PM, Ana recibe a las 7 y se va a las 2 AM. Preguntar a las 3 AM da lo mismo que a las 7:01; lo de Ana es otro hecho.

**Caso que no es de un puesto ni de un turno** (foto, ronda, pánico, "fuera del puesto"): un renglón con su guarda y su `suggested_fault`, como hoy.

**Caso de un puesto** (`relief` o `late_start`). Un renglón por persona, el primero que le toque. El primero de todos se queda con el caso; cada uno de los otros va al suyo (R15):

| Orden | Pregunta | Quién | Falta |
|---|---|---|---|
| 1 | 1 | Pasó su tolerancia, no hay llegada y tampoco seguía en el puesto desde antes (turno doble) | `absent` |
| 2 | 1 | Inició su turno, a tiempo o tarde, el puesto estaba libre o se lo podían entregar, y nunca recibió ese puesto ni otro, se haya ido después o no | `not_received` (nueva: "No recibió el puesto") |
| 3 | 1 | Llegó después de su tolerancia, o llegó a tiempo y recibió después de ella aunque el puesto ya estaba libre | `late` |
| 4 | 2 | Lo dejó solo más de 5 min **antes** de su hora de terminar | `off_site` |
| 5 | 2 | Se fue **sin entregar**, aunque ya hubiera terminado, o la administración le cerró el turno | `off_site` |

### Las dos preguntas cruzadas
Beto es quien sale, Juan quien debía llegar a las 6:00, Ana cualquiera que lo cubra. Cada casilla es la suma de su fila y su columna: por eso no hay excepciones. Si salen dos faltas, el caso del puesto es de Juan y Beto tiene el suyo.

| Juan (pregunta 1) | Beto entregó a su hora | Beto se quedó y luego entregó | Beto se quedó y Ana recibió de él | Beto se fue antes | Beto se fue sin entregar, o le cerraron el turno | Beto cambió de puesto o fue a cubrir |
|---|---|---|---|---|---|---|
| Llegó a tiempo y recibió | nadie | nadie | no pasa | Beto | Beto | nadie |
| No llegó y Ana recibió a tiempo | Juan, ausencia | no pasa | Juan, ausencia | Juan, ausencia; Beto | Juan, ausencia; Beto | Juan, ausencia |
| No llegó y Ana cubrió tarde | Juan, ausencia | Juan, ausencia | Juan, ausencia | Juan, ausencia; Beto | Juan, ausencia; Beto | Juan, ausencia |
| No llegó y nadie cubrió | Juan, ausencia | Juan, ausencia | no pasa | Juan, ausencia; Beto | Juan, ausencia; Beto | Juan, ausencia |
| Llegó tarde y recibió | Juan, tarde | Juan, tarde | no pasa | Juan, tarde; Beto | Juan, tarde; Beto | Juan, tarde |
| Inició, a tiempo o tarde, y nunca recibió | Juan, no recibió | Juan, no recibió | Juan, no recibió | Juan, no recibió; Beto | Juan, no recibió; Beto | Juan, no recibió |
| Llegó a tiempo y Ana ya tenía el puesto | nadie | no pasa | nadie | Beto, si estuvo solo más de 5 min | Beto | nadie |
| Llegó tarde y Ana ya tenía el puesto | Juan, tarde | no pasa | Juan, tarde | Juan, tarde; Beto, si estuvo solo más de 5 min | Juan, tarde; Beto | Juan, tarde |
| Le tocó otro puesto por cambio | nadie | nadie | nadie | Beto | Beto | nadie |
| No había turno | nadie | nadie | nadie | Beto | Beto | nadie |

"Beto se fue antes" cuenta solo si el puesto quedó solo más de 5 min dentro de su turno, también en las filas donde Ana llega.

**De qué hecho sale cada una.** Si Ana ya tenía el puesto a las 6:00, no hay alerta de puesto por esa hora: la ausencia de Juan sale de su propio aviso "no ha iniciado su turno". Si el sitio tiene ese aviso apagado y el puesto nunca quedó solo, no nace ningún caso, igual que hoy; Turnos muestra a Juan ausente y la administración lo decide con "Cerrar ausencia".

**Los demás son estas mismas dos preguntas, con otra persona:**

| Situación | Pregunta 1 | Pregunta 2 |
|---|---|---|
| Turno doble: Beto tenía también el turno de las 6:00 y sigue | Nadie: ya estaba en el puesto al empezar | Nadie, no se fue |
| Turno doble y se va a las 9:00 | Nadie | Beto, antes de la hora de su segundo turno. Una sola falta |
| Turno doble y entrega a las 6:00 en punto, sin hacer el segundo | Beto, ausencia en su segundo turno | Nadie: completó el primero |
| Juan recibe a las 6:20, tarde, y a las 9:00 deja el puesto solo | Nadie: el turno con el que recibió no entra | Juan, por dejar el puesto. Su tardanza se decide en su propio aviso |
| Eva, enviada en lugar de Juan, recibe y se va a las 9:00 | Juan, ausencia; si ya tiene su caso, no se repite | Eva, antes de la hora del turno que cubre |
| Ana recibe sin turno propio y se va a las 9:00 | Igual | Ana. Su hora de terminar es la del turno del puesto que corría cuando recibió |
| Ana recibe sin turno propio y no corría ningún turno | Nadie | Solo si se fue sin entregar |
| Un supervisor cubre y se va | Juan, ausencia | Nadie (regla base 28), y el caso lo cuenta |
| El turno de Juan se lo dieron a Luis a las 6:30 | Juan, ausencia; Luis, nada | Lo que diga la columna de Beto |

- **Entregó a su hora o después: no aparece.** Tampoco quien se quedó porque el relevo no llegó.
- **Turno doble (R16):** quien ya tenía ese puesto al empezar su segundo turno no está ausente ni tarde, haya tocado "Sigo en el puesto" o no, y también después de irse, si estuvo en el puesto más allá de la hora en que empezaba. Se mira su recepción, como `private.shift_stay`, sin exigir que siga ahí. Su hora de terminar es la del **último turno que empezó mientras tenía el puesto**, la misma regla de `private.duty_end`. Una persona, una falta.
- **Cambió de puesto o fue a cubrir otro sitio (R7, R14, regla base 3): no es falta propuesta.** La base guarda que cambió y a qué hora, pero **no quién lo ordenó**. Proponer una falta castigaría al que obedece. El caso lo cuenta y decide la administración. Si fue a cubrir por un envío, sí se sabe quién lo mandó y se dice.
- **Guarda enviado a cubrir:** desde que llegó o recibió, entra en los renglones 4 y 5 como cualquiera. Su hora de terminar es la del turno que cubre.
- **Supervisor o administración que cubría y se fue:** no sale en ningún renglón (regla base 28, sin construir), pero el caso no dice "nadie faltó": dice que se fue quien cubría.
- **Turno sin puesto escrito:** vale su puesto fijo (`private.shift_post`). Al escribirse, el turno queda en `fault_shift_id`: si después le cambian el puesto fijo, al reabrir sigue valiendo ese turno. Si no se sabe a qué puesto iba, no se propone nada y se dice.
- **Sitio sin puestos:** no es una excepción. "No ha iniciado su turno" ya trae su turno, y no hay puesto que dejar.
- **Juan encontró el puesto ocupado:** un puesto es de un solo guarda, así que no podía recibirlo. No es falta suya, y el caso dice quién lo tenía. Si esperaba a que Beto le entregara, tampoco cuenta como tarde.
- Un turno cancelado o de "Cobertura:" no tiene ausente. Un turno sin guarda asignado no existe hoy en la base (regla base 26, sin construir).
- **Inició tarde con el puesto libre, nunca recibió y después otro lo llenó:** el caso queda por decidir, "No recibió el puesto". Antes se cerraba solo.
- **Quien llega enviado a cubrir ese mismo puesto** ya lo tiene, aunque no haya firmado: cuenta su llegada, igual que en `public.post_stays`. Si es su mismo turno de siempre, la hora que cuenta es la del turno, no la que prometió al salir: dentro de la tolerancia del turno no hay falta; después de la tolerancia es llegada tarde, y los minutos se cuentan desde la hora del turno, como a cualquiera (C76).
- **Enviado que llegó, no recibió y se fue; o que otro relevó cuando el puesto ya se había quedado solo:** `off_site`, renglón 5. Si había vuelto antes de que lo relevaran, no.
- **Le desactivaron la cuenta mientras tenía el puesto:** no se propone falta, y el caso lo dice.
- **Le dieron el turno a otro cuando ya había empezado.** La falta es de quien lo tenía al vencer su tolerancia: `private.shift_guard_at(turno, hora)`. Juan no llega a las 6:00 y a las 6:30 le ponen Luis a ese turno: ausencia de Juan. A Luis no se le propone tarde ni ausencia por ese turno, porque la base no sabe a qué hora le dijeron que llegara, y el caso lo cuenta. Si el cambio fue antes de vencer la tolerancia, a Juan tampoco.
- La llegada vale por la hora comprobada que ya usa `private.shift_facts`, no por cuándo entró el aviso.
- Los 5 min son los de R19: es falta posible justo cuando la roja habría sonado dentro de su turno.
- **Inició tarde y nunca recibió:** es una sola falta, "No recibió el puesto", y la explicación agrega cuántos minutos tarde inició.
- **No se repite:** si esa persona ya tiene un caso, abierto o decidido, por ese mismo turno (pregunta 1) o por esa misma salida (pregunta 2), no sale, y la explicación da su número.

### En cuál caso queda, si hay varios
La falta de una persona vive en un solo caso. Gana, en este orden: uno donde una persona ya decidió, su caso propio, uno donde ya está escrita, su aviso de "no ha iniciado su turno", y el más antiguo. Por eso, cuando Beto se queda porque Juan no llegó, el caso de Juan suele ser su "no ha iniciado su turno" o "El relevo no llegó", y el del puesto dice "La ausencia de Juan ya está en su caso". Uno que cerró el sistema no cuenta. El caso propio de quien llegó tarde se llama "Llegó tarde a su turno".

## Quién tenía el turno
Hoy el cambio de guarda de un turno solo queda como texto en la bitácora. Tabla nueva `public.shift_guard_changes`: turno, quién lo tenía, quién lo tiene, quién lo cambió y a qué hora. La escribe un disparador en `public.shifts` cada vez que cambia `guard_id`, venga de donde venga. Solo se agrega: nadie la edita ni la borra, y la leen administración y súper admin de esa empresa.

- `private.shift_guard_at` busca ahí; sin cambios, es el guarda del turno. **Contesta lo mismo a todos**, con los permisos del sistema: una regla no puede dar dos respuestas según quién pregunta.
- `private.shift_given(turno)`: nueva. Si a quien tiene el turno se lo dieron cuando ya había empezado, dice a qué hora, quién lo tenía y de quién sería la ausencia. También igual para todos, y **solo con identificadores, nunca con nombres**. La usa `private.shift_facts`, y lo que esta calcula se guarda en `private.shift_snapshots`, que leen supervisión y monitoreo.
- **El permiso se controla en la puerta.** Qué turnos ve cada quien lo decide la regla de lectura de `public.shifts`, como hoy. El nombre de quien lo tenía antes lo resuelve la vista `public.shift_log` con los permisos de quien mira: administración ve a todos los suyos y supervisión a los guardas de sus sitios; si alguien no puede ver a esa persona, sale "otro guarda". La tabla con el historial completo, quién lo cambió incluido, sigue siendo solo de administración y súper admin.
- **Qué ve cada rol:** administración y supervisión, "Turno asignado a las 6:30 PM" y a tiempo. Monitoreo y supervisión, en la puntualidad del sitio, a tiempo. El guarda que lo recibió no lee esa lista en su app; su llegada sale sin minutos tarde.
- **Cambios de antes de publicar:** la migración copia los que la bitácora ya tiene, con su hora, de los turnos ligados a casos sin cerrar.
- `private.shift_facts` y `private.shift_state_name`: si a la persona le dieron el turno cuando ya había empezado, no sale "tarde", y Turnos dice "Turno asignado a las 6:30 PM". Y una ausencia decidida vale solo para la persona a quien se le decidió: si después el turno pasa a Luis, no sale como suya. La alerta de "no ha iniciado su turno" no cambia.

## Cuándo se escribe
`private.case_faults_write(p_alert)` escribe el primer renglón en el caso. Si cambia lo que decía, queda en su historial. Sin renglones, `suggested_fault` y `fault_guard_id` quedan vacíos. Si nada cambió, no escribe.

1. **Al llenarse el puesto, al terminar la causa y al reabrir**, donde hoy se decide: `fault_to_decide`, `cover_arrived_apply`, `cover_release`, `late_start_close`, `case_reopen`. Solo aquí y al cerrar a mano se abren los casos propios de los demás, callados y amarillos. Llevan su propia llave (el turno o el acta, con `aparte` o `noentrego`), así que repetir no abre otro, y no se juntan a ningún caso (`own_case`).
2. **Cada minuto**, en `private.case_faults_tick`. "Pasó su tolerancia y no llegó" ocurre sin que nadie toque nada: ningún hecho lo avisa. Solo pone al día el renglón; no abre casos, no suena y no manda avisos.

**Es un recorrido aparte del de la escalera**, que solo mira casos rojos o naranjas que siguen activos y se salta justo los que esperan una decisión. `private.alert_ladder_tick` lo llama al final. Toma los casos `relief` y `late_start` de **cualquier color** con `case_state` distinto de cerrado, `reviewed_at` vacío y que sigan activos o "por decidir" (`resolved_at` vacío o `review_pending`). Incluye el que está por decidir y nunca subió, y los propios, amarillos. Lo sostiene un índice parcial con ese mismo filtro (`alerts_faults_open`). Va caso por caso, se salta el que está ocupado, y si uno falla lo anota en errores del servidor y sigue. No toca la escalera ni sus tiempos.

Así un caso ya está bien cuando alguien lo abre, también desde un APK viejo.

## Al cerrar
`public.case_close` y `public.case_change` reciben dos datos nuevos con **lo que la pantalla mostraba**: `p_guard_id`, la persona, y `p_seen_fault`, la posible falta que proponía, o `none` si decía que nadie faltó. No es lo que se eligió: quien ve "llegada tarde" puede registrar otra.

`private.fault_person_check` compara eso con lo que la dueña dice **en ese momento**. No mira lo que está escrito en el caso ni si ya pasó el reloj, así que contesta lo mismo antes y después de cada vuelta. Vale igual en un caso abierto y en uno cerrado que se corrige.

| La pantalla mostraba | Ahora la dueña dice | Registrar la falta |
|---|---|---|
| Ausencia de Juan | Lo mismo | Se guarda |
| Ausencia de Juan | Nadie faltó | No guarda: ya no es falta de Juan |
| Ausencia de Juan | Otra persona | No guarda: dice de quién es ahora |
| Ausencia de Juan | Llegada tarde de Juan | No guarda: dice cuál es ahora |
| Nadie faltó | Nadie faltó | Se guarda, porque la administración puede no estar de acuerdo: a la persona de quien habla el caso o, si ya estaba cerrado, a quien ya la tenía. A nadie más |
| Nadie faltó | Una falta | No guarda: dice de quién y cuál |

- **Como justificada: nunca se rechaza.**
- **"Cerrar ausencia"** pasa por la misma comparación, con la persona y la falta que la dueña le dio en esa misma acción.
- **APK o página vieja** (no manda ninguno de los dos datos): es la única que se compara con lo escrito en el caso, que es lo único que mostraba. Guarda si la persona escrita en el caso sigue siendo la de la dueña. Como `case_faults_tick` la pone al día, también en los casos por decidir y en los amarillos, la siguiente vuelta del reloj (un minuto) la corrige. Si según los registros nadie faltó, o en un caso ya cerrado no hay persona escrita, no registra la falta y manda a la web.

## Qué se borra
- `private.case_missing_guard`: la reemplaza la dueña.
- `private.duty_fault_keep` y su disparador `trg_duty_fault_keep`: ya no se pierde la falta del otro.
- En la política `alert_messages_select` de `public.alert_messages`: la rama del guarda, que no entrega nada.
- En `private.cover_arrived_apply` y `private.cover_release`: que escriban `suggested_fault`. El cambio de conversación hacia el dueño del turno cubierto se queda igual que hoy.
- En `private.fault_to_decide`: el `off_site` por defecto.
- En `private.alert_case_sync`: el `late` al nacer. El caso nace igual "por revisar".
- En `public.close_shift_absence`: el `late` fijo.
- En `lib/screens/sites/case_panel.dart`: la premarca de "Falta del guarda" y el texto "guarda de turno".

## Qué más cambia
- `private.fault_to_decide`: misma firma; en vez de escribir una falta, llama a `private.case_faults_write`. `private.outside_to_case` y `private.duty_fault_case` no cambian.
- `private.alert_ladder_tick`: al final llama a `private.case_faults_tick`. Nada más.
- `private.shift_events_from_alert`: marca la ausencia como decidida en Turnos con `fault_shift_id` y `fault_guard_id`, **sin mirar de qué aviso nació el caso**, cuando lo decidido es ausencia, no recibió el puesto o llegada tarde. Por "fuera del sitio" no: no es una ausencia. Si el turno ya es de otra persona, no marca nada a nombre de ella.
- `private.alert_case_auto_event` y `private.consequence_void_on_change`: usan a la persona de la falta. La segunda también anula la consecuencia si la falta pasa de una persona a otra.
- `public.case_close`, `public.case_reopen`, `public.case_consequence_set`, `public.case_consequence_answer`, `public.fault_reply`, `public.guard_faults` y `public.case_files`: usan a la persona de la falta. Las que escriben en la conversación, y `public.case_escalate`, lo hacen por `private.fault_message`.
- `private.late_start_close`: llama a la dueña al terminar la causa. `private.shift_facts` y `private.shift_state_name`: ver "Quién tenía el turno".
- `public.case_change`: de falta a falta de otra persona es un cambio válido. A la de antes le avisa que se anuló y a la nueva que se registró.
- `public.alerts`, `public.alert_messages` y `public.shifts`: las columnas, el índice y el disparador ya nombrados. `public.shift_guard_changes`: tabla nueva, su regla de lectura y su disparador `trg_shift_guard_change` (`private.shift_guard_change`).
- `private.post_case_filled` y `private.shift_end_close`: preguntan a la dueña si hay `absent` o `not_received`. **Esto cambia un comportamiento:** hoy solo cuenta quien ya tenía su aviso "no ha iniciado su turno" dentro del caso. Con ese aviso apagado en el sitio, el caso se cerraba solo y la ausencia se perdía; ahora queda por decidir, sin sonar, como dice R19.
- `private.duty_end`: sigue abriendo el caso de quien cerró la administración cuando el del puesto es de otro. Misma llave: la dueña no lo abre dos veces.
- `public.close_shift_absence` ("Cerrar ausencia"): si la emergencia del puesto sigue, abre el caso propio de esa ausencia y cierra ese; la roja del puesto no se toca. Si el puesto ya está atendido y su caso solo espera decidir esa ausencia, cierra ese. El tipo lo dice la dueña. Busca el caso por `fault_shift_id`, y la persona es la que diga `private.shift_guard_at`. **Si no cierra nada, siempre es error**, nunca una respuesta: la ausencia ya se decidió (dice en qué caso), no vence la tolerancia, o los registros dicen que no fue ausencia.
- `public.case_fault_person(p_alert)`: nueva, para la pantalla. Persona, tipo y explicación, al momento. Solo para quien ya puede actuar en el caso (`private.case_can_act`).
- Tipo de falta nuevo `not_received` en `case_close`, `case_change` y la lista de la app (`faultTypes`). `private.fault_label` suma "Ausencia" y "No recibió el puesto": hoy la ausencia sale en el historial como `absent`. Un APK viejo muestra el tipo nuevo sin traducir en su lista hasta que se actualice; la explicación del caso sí sale en español.
- `private.alert_kinds`: dos hechos nuevos, amarillos y sin sonar, con la regla de `puesto_no_entregado`: `entrego_sin_relevo` ("Entregó antes de hora y sin relevo") y `no_recibio_puesto` ("Inició turno y no recibió el puesto"). La ausencia en caso propio usa el título "No llegó a su turno" (`ausencia_por_decidir`), también callada.
- `lib/push/notice_router.dart`, `lib/screens/guard/guard_home.dart` y `lib/screens/guard/guard_faults_page.dart`: el aviso de falta abre esa falta.
- `lib/screens/sites/alert_history.dart` y `lib/screens/sites/site_alerts_card.dart`: muestran a quien faltó y la explicación. `lib/screens/admin/admin_shifts.dart`: textos de "Cerrar ausencia".
- `supabase/tests/una_regla_un_dueno.sql`: solo `case_faults_write`, `case_close` y `case_change` escriben `alerts.fault_guard_id`; solo `fault_message` escribe mensajes de falta; nadie registra una falta leyendo `guard_id`; y la lista de lectores con su destino.
- `supabase/tests/hecho_antes_y_despues.sql`: cambian los renglones donde la falta estaba a nombre de otro; se revisan uno por uno.

- Ayudantes nuevos de la dueña, que nadie más llama para decidir una falta. A qué puesto iba un turno: `private.shift_fault_post`. Horas comprobadas de una estancia: `private.stay_since` y `private.stay_left`. Si una llave es de un turno: `private.shift_key_is`. Si dejó un puesto recibido, si lo tuvo más allá de una hora y si lo tenía al empezar: `private.reception_left`, `private.held_past` y `private.had_post`. En qué caso vive ya una falta, y cómo se dice: `private.fault_home_shift`, `private.fault_home_post` y `private.fault_elsewhere`. Comparar a quien se vio con quien es: `private.fault_person_check`. El aviso de falta al guarda: `private.fault_push`. El nombre del lugar en ese aviso: `private.case_place`.
- `public.alert_fault_name(alerts)`: nueva. El nombre de quien tiene la falta, para la lista y el historial, con los permisos de quien lee.
- `private.alert_kinds`: además, el hecho `salida_por_decidir` ("No entregó el puesto"), para la salida de quien se fue sin entregar cuando el caso del puesto es de otro. Y la columna `own_case`: "este hecho lleva siempre su propio caso". `private.alert_one_case` la lee en vez de nombrar `puesto_incompleto`, que queda igual que hoy.
- `public.mark_arrival`, y el disparador de `public.shift_verifications` que cierra "no ha iniciado su turno": primero se anota la llegada y después se cierra el aviso. Al revés, la dueña preguntaba antes de que la llegada existiera y decía ausencia. El disparador `trg_late_start_close` pasa a llamarse `trg_shift_late_start_close` solo para correr en ese orden.
- `private.shift_facts` y la vista `public.shift_log`: tres datos nuevos, a qué hora le dieron el turno, quién lo tenía y de quién sería la ausencia (`assigned_at`, `assigned_from`, `absence_of`). Salen de `private.shift_given`: en los hechos van los identificadores y en la vista los nombres.
- `trg_shift_guard_changes_fixed`: el disparador que impide editar o borrar `public.shift_guard_changes`.
- `public.close_shift_absence`, cuando sí cierra, contesta el caso, el número y si la alerta del puesto sigue, en vez de una cantidad. Una página abierta desde antes no mira la respuesta y dice "Falta cerrada. Quedó en el historial." a todo lo que no sea error: por eso lo que no cierra nada es error. Ahí esa página dice "No se pudo cerrar la falta. Revise su conexión.": no acierta la razón, pero no da por hecho lo que no se hizo. La página nueva muestra la razón que manda el servidor. Hoy, antes de vencer la tolerancia, abría un caso contra quien todavía no iba tarde.
- **Una ausencia ya decidida no vuelve a avisar.** Si la administración decide la ausencia de Juan dentro de "El relevo no llegó", Turnos la marca decidida y ya no nace "no ha iniciado su turno" por ese mismo turno. La roja del puesto nace a la misma hora. **En qué paso empieza lo decide `private.alert_problem`, que no cambia** (regla base 19): si la naranja de Juan ya había sonado y subido, la roja sigue en ese paso; si se decidió antes de que sonara, no hay paso que seguir y empieza por supervisión.
- `lib/alerts/fault_person.dart`: nuevo; la persona, la explicación y el cuadro de elegir, una sola vez para cerrar, cambiar el resultado y Turnos.
- `lib/screens/admin/relief_contacts.dart` (falla 62 del tablero, caso 362): el recuadro "Puesto sin guarda" decía "El guarda que entregó ya se fue" también cuando nunca llegó nadie. Dice lo que se sabe: que el puesto sigue solo, y qué hacer. Lo leen administración, monitoreo y supervisión: no le pide a nadie que llame al supervisor, porque puede ser quien lo está leyendo.
- `supabase/tests/una_regla_un_dueno.sql`: la regla nueva es R25, con la lista de destinos cerrada. Cambian además R13 (títulos de los avisos), R18 (`case_faults` mira el rol de quien dejó el puesto), R20 (`private.fault_push` manda el aviso de falta) y R21 (las estancias se leen para decidir la falta).

## Lo que ya empezó
- **Casos cerrados con falta:** la migración copia `guard_id` a `fault_guard_id`. Es la persona que ya la tiene en su historial: nada cambia para ella. Si se castigó a quien no era, la administración lo reabre y sale el correcto.
- **Casos cerrados sin falta:** no se tocan.
- **Casos abiertos y por decidir:** la migración les pasa `case_faults_write`. No suena ni manda aviso.
- **Página o APK viejos:** las funciones se llaman por nombre de parámetro y el nuevo tiene valor por defecto. 
- **Tres migraciones seguidas en este mismo PR** (`docs/contrato-y-revision.md` §10): primero lo que se agrega a las tablas, después las funciones, y al final llenar lo de antes y borrar lo que sobra. Entre la segunda y la tercera se espera a que termine toda función que haya empezado con el texto viejo.
- **Candados:** el mismo orden, primero el sitio o el puesto y después el caso. El reloj trabaja caso por caso y salta el que está ocupado, como ya hace.

## Mensajes
| Quién | Dónde | Texto |
|---|---|---|
| Quien cierra | No llegó | "Posible falta de Juan: ausencia. Debía recibir Garita a las 6:00 PM y no llegó. Usted decide." |
| Quien cierra | No recibió | "Posible falta de Juan: no recibió el puesto. Inició turno a las 5:58 PM y nunca recibió Garita. Usted decide." |
| Quien cierra | Inició tarde y no recibió | "Posible falta de Juan: no recibió el puesto. Inició turno a las 6:20 PM, 20 min tarde, y nunca recibió Garita. Usted decide." |
| Quien cierra | Tarde | "Posible falta de Juan: llegada tarde. Recibió Garita a las 6:20 PM, 20 min después de su hora. Usted decide." |
| Quien cierra | Se fue antes | "Posible falta de Beto: dejó Garita sola a las 5:20 PM, 40 min antes de terminar. Usted decide." |
| Quien cierra | Opciones, ninguna marcada | "Falta de Juan. Se registra y se le avisa." y "Justificada" |
| Quien cierra | Nadie faltó | "Según los registros nadie faltó: Beto entregó a las 6:02 PM, a su hora, y no había relevo programado." |
| Quien cierra | Cambió de puesto | "Beto pasó de Garita a Portón a las 3:10 PM. El sistema no guarda quién lo ordenó: si nadie lo autorizó, puede registrar la falta." |
| Quien cierra | Lo mandaron a cubrir | "Beto dejó Garita a las 3:10 PM porque Sahir lo mandó a cubrir Casa." |
| Quien cierra | Se fue el supervisor | "Sahir cubría Garita y se fue a las 9:10 PM sin que nadie recibiera. Lo revisa la administración." |
| Quien cierra | Ya tiene su caso | "La ausencia de Juan ya está en su caso #41." Igual con "La llegada tarde", "No recibió el puesto" y "La salida" |
| Quien cierra | No se sabe el puesto | "Juan tenía turno y no llegó, pero su turno no dice a qué puesto iba. Asígnele un puesto para saberlo la próxima vez." |
| Quien cierra | Cambió la persona | "No se guardó: ahora la posible falta es de Juan, no de Beto. Revise el caso y vuelva a cerrarlo." |
| Quien cierra | Dejó de ser falta mientras lo miraba | "No se guardó: según los registros ya no es falta de Juan. Revise el caso y vuelva a cerrarlo." |
| Quien cierra | Cambió la falta de la misma persona | "No se guardó: la posible falta de Juan ahora es llegada tarde, no ausencia. Revise el caso y vuelva a cerrarlo." |
| Quien cierra | Decía que nadie faltó y ahora hay una propuesta | "No se guardó: ahora los registros sí muestran una posible falta de Juan: ausencia. Revise el caso y vuelva a cerrarlo." |
| Quien cierra | En contra de los registros, a alguien que no es del caso (ninguna pantalla lo ofrece) | "No se guardó: este caso no es de Juan. Revíselo y vuelva a cerrarlo." |
| Quien cierra | No cargó de quién es | "No se pudo saber de quién es la posible falta. Puede cerrarlo como justificada; para registrar una falta, revise la señal y toque Reintentar." |
| Quien cierra | Turno dado a otro antes de vencer la tolerancia | "A las 6:05 PM le dieron este turno a Luis, cuando ya había empezado. Antes era de Juan. No se le propone falta a ninguno de los dos." |
| Quien cierra | Le desactivaron la cuenta | "A Beto le desactivaron la cuenta a las 3:10 PM y dejó de tener Garita. No se le propone falta." |
| Quien cierra | Beto sigue en el puesto | "Beto sigue en Garita." |
| Quien cierra | Encontró el puesto ocupado y además llegó tarde | "Posible falta de Juan: llegada tarde. Inició turno a las 6:20 PM, 20 min después de su hora. Garita ya la tenía Ana. Usted decide." |
| Administración | "Cerrar ausencia" y no hay ausencia que cerrar | "No se cerró nada: todavía no vence la tolerancia de este turno." o "No se cerró nada." con lo que dicen los registros |
| Administración | "Cerrar ausencia" y ya estaba decidida | "No se cerró nada: esta ausencia ya se decidió en el caso #41: falta de Juan." |
| Administración | "Cerrar ausencia" sin cerrar nada, en una página abierta desde antes | "No se pudo cerrar la falta. Revise su conexión." |
| Administración | "Cerrar ausencia" y no puede ver a quien tenía antes el turno | "Ausencia de quien lo tenía antes" |
| Supervisor, monitoreo y administración | Recuadro "Puesto sin guarda" | "El puesto sigue sin guarda. Llame a quien debía llegar; si no contesta, cubra el turno o mande a alguien." Si no hay nadie programado: "No hay un guarda programado que deba llegar ahora. Cubra el turno o mande a alguien." |
| Quien cierra | App vieja, recién cambió | "No se guardó: la posible falta acaba de cambiar a Juan. Vuelva a intentarlo en un minuto." |
| Quien cierra | App vieja, nadie faltó | "Según los registros nadie faltó. Ciérrelo como justificada, o registre la falta desde la web." |
| Administración | Caso cerrado con falta y los registros ya no la dicen | "Los registros cambiaron: Juan recibió Garita a las 5:58 PM sin señal. Si la falta no va, use "Cambiar el resultado"." |
| Administración | "Cerrar ausencia" en Turnos | "Ausencia de Juan" con las mismas dos opciones, y al terminar: "Ausencia cerrada. Quedó en su caso." Si el puesto sigue solo: "La alerta del puesto sigue abierta." |
| Administración | Caso propio de Beto | "Garita: Beto entregó a las 5:20 PM, 40 min antes de terminar, y nadie recibió. Decida si fue falta o justificada." |
| Quien cierra | Otro llegó a tiempo | "Posible falta de Juan: ausencia. Debía recibir Garita a las 6:00 PM y no llegó. Ana recibió a las 6:01 PM y el puesto no quedó solo. Usted decide." |
| Quien cierra | Encontró el puesto ocupado | "Juan inició turno a las 5:58 PM, pero Garita ya la tenía Ana. No se le propone falta." |
| Quien cierra | Turno dado a otro | "A las 6:30 PM le dieron este turno a Luis. La ausencia es de Juan, que lo tenía a las 6:00 PM. A Luis no se le propone falta." |
| Quien cierra | Caso anterior a las estancias | "Este caso es de antes del 26 de diciembre: el sistema no guardaba quién dejó el puesto. Revise la conversación antes de decidir." |
| Administración | Turnos, ya decidida | "Esta ausencia ya se decidió en el caso #41: falta de Juan." |
| Administración | Turnos, turno dado a otro | "Turno asignado a las 6:30 PM. Antes era de Juan." |
| Guarda con la falta | Aviso | "Se registró una falta en su historial" y "Llegada tarde · Garita. Abra Mis faltas, en Inicio, para verla y dar su versión." |
| Guarda con la falta | Aviso, se anuló | "Se anuló una falta de su historial" y "Garita. Está en Mis faltas, en Inicio." |
| Guarda con la falta | Aviso, consecuencia | "Tiene una consecuencia por firmar" y "Abra Mis faltas, en Inicio, para firmarla o decir que no está de acuerdo." |
| Guarda con la falta | Tocó el aviso y no carga | "No se pudo abrir su falta. Revise la señal y toque Reintentar. Sigue guardada en Mis faltas." |
| Guarda de la conversación | Caso cerrado por la falta de otro | "Caso cerrado", sin resultado, nota ni nombre |

## Reglas que toca
| Regla | Qué cubre | Prueba |
|---|---|---|
| Turnos R15 | La falta nunca es automática; cada una en su caso; iniciar sin recibir no la apaga | `supabase/tests/de_quien_es_la_falta.sql` |
| Turnos R16 | Turno doble | `supabase/tests/de_quien_es_la_falta.sql` |
| Turnos R17 | Quien cubre cuenta como el guarda del puesto | `supabase/tests/de_quien_es_la_falta.sql` |
| Turnos R19 | 5 min; que otro llene el puesto no borra la ausencia | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| Turnos R7 y R14, regla base 3 | El cambio de puesto lo ordena un superior | `supabase/tests/de_quien_es_la_falta.sql` |
| Alertas v2 | Solo esa persona ve su falta y su consecuencia | `supabase/tests/de_quien_es_la_falta.sql` |

## Casos
Los de la base van en `supabase/tests/de_quien_es_la_falta.sql` y los de pantalla en `test/de_quien_es_la_falta_test.dart`. C1, C14, C20, C26, C27, C31, C38, C44, C47, C48, C55, C58, C65 y C72 se corren primero contra el código de hoy y tienen que fallar.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto entrega a su hora, Juan no llega, otro guarda recibe: ausencia, de Juan. A Beto nada | `supabase/tests/de_quien_es_la_falta.sql` |
| C2 | Igual, pero cubre el supervisor y llega: de Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C3 | Igual, pero el supervisor iba en camino y antes recibió otro guarda: de Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C4 | Beto entrega a su hora y Juan recibe 20 min tarde, con el caso ya en administración: llegada tarde, de Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C5 | Beto entrega 40 min antes y Juan llega a su hora, con el caso ya en administración: de Beto | `supabase/tests/de_quien_es_la_falta.sql` |
| C6 | Beto entrega 40 min antes y Juan no llega: el caso es de Juan y Beto tiene el suyo. Dos casos, ni uno más aunque se repita | `supabase/tests/de_quien_es_la_falta.sql` |
| C7 | Beto entrega 3 min antes y Juan no llega: solo Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C8 | Beto se queda 4 horas porque Juan no llegó y luego entrega: solo Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C9 | Beto entrega a su hora y no había relevo programado: sin falta propuesta, y lo dice | `supabase/tests/de_quien_es_la_falta.sql` |
| C10 | La administración cierra el turno de Beto y Juan no llega: cada uno en su caso | `supabase/tests/de_quien_es_la_falta.sql` |
| C11 | Beto se va a mitad de turno sin entregar y otro recibe: de Beto. Si su "fuera del puesto" ya quedó por decidir, no se repite | `supabase/tests/de_quien_es_la_falta.sql` |
| C12 | Juan ya tiene su propio caso de ausencia, abierto o decidido: no se abre otro, y el del puesto dice en qué caso está | `supabase/tests/de_quien_es_la_falta.sql` |
| C13 | Dos turnos seguidos sin nadie, Juan y Luis: un caso para cada uno | `supabase/tests/de_quien_es_la_falta.sql` |
| C14 | "El relevo no llegó" abierto, Beto sigue en el puesto y la administración lo cierra como falta: va a Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C15 | La persona cambió entre abrir el cuadro y guardar: no guarda la falta y dice de quién es ahora. Como justificada sí guarda | `supabase/tests/de_quien_es_la_falta.sql` |
| C16 | Reabrir un caso viejo que castigó a Beto: ahora propone a Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C17 | Foto, ronda, pánico y "fuera del puesto": igual que hoy | `supabase/tests/de_quien_es_la_falta.sql` |
| C18 | Turno cancelado o de "Cobertura:": nadie queda ausente | `supabase/tests/de_quien_es_la_falta.sql` |
| C19 | Puesto nuevo que nunca tuvo a nadie y Juan no llega: de Juan (hoy no es de nadie) | `supabase/tests/de_quien_es_la_falta.sql` |
| C20 | "Cerrar ausencia" con la ausencia ya junta al caso del puesto: cierra una, de tipo ausencia, y la roja sigue si el puesto está solo | `supabase/tests/de_quien_es_la_falta.sql` |
| C20b | "Cerrar ausencia" cuando el reloj todavía no abre el aviso de Juan: lo abre y lo cierra a su nombre, una sola vez. Antes de vencer la tolerancia no abre nada y lo dice | `supabase/tests/de_quien_es_la_falta.sql` |
| C21 | Un caso abierto antes de publicar pasa a decir Juan sin sonar. Uno cerrado con falta conserva a su persona | `supabase/tests/de_quien_es_la_falta.sql` |
| C22 | Otra empresa, un cliente o un guarda no pueden leer `case_fault_person` | `supabase/tests/de_quien_es_la_falta.sql` |
| C23 | Una recepción, un cierre y el reloj a la vez: una sola falta por persona y sin trabarse | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C24 | El cuadro abre sin nada marcado, dice el nombre y no deja guardar sin elegir | `test/de_quien_es_la_falta_test.dart` |
| C25 | Sin falta propuesta, el cuadro explica por qué, con cada texto de la tabla | `test/de_quien_es_la_falta_test.dart` |
| C26 | Juan inicia turno, nunca recibe y otro recibe: "No recibió el puesto", de Juan. Igual si después se fue | `supabase/tests/de_quien_es_la_falta.sql` |
| C27 | Turno doble sin "Sigo en el puesto", entrega 3 horas después: una sola falta, por irse antes. Si completa el segundo turno, ninguna | `supabase/tests/de_quien_es_la_falta.sql` |
| C28 | Beto pasa de Garita a Portón: ninguna falta propuesta, y el caso lo cuenta | `supabase/tests/de_quien_es_la_falta.sql` |
| C29 | Beto deja Garita porque lo mandaron a cubrir otro puesto: ninguna, y dice quién lo mandó | `supabase/tests/de_quien_es_la_falta.sql` |
| C30 | Juan inicia y recibe otro puesto en vez de Garita: ninguna, y el caso lo cuenta | `supabase/tests/de_quien_es_la_falta.sql` |
| C31 | Eva, enviada a cubrir, recibe y se va antes de hora: de Eva. Igual si llegó, no recibió y se fue | `supabase/tests/de_quien_es_la_falta.sql` |
| C32 | Un supervisor que cubría se va: ninguna falta, y no dice "nadie faltó" | `supabase/tests/de_quien_es_la_falta.sql` |
| C33 | APK viejo: la llamada de cuatro datos, dos veces, en un caso que nadie había tocado: con el reloj corrido, la primera guarda a nombre de Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C34 | APK viejo con un rechazo: como justificada guarda enseguida, y como falta después de una vuelta del reloj | `supabase/tests/de_quien_es_la_falta.sql` |
| C35 | "Cambiar el resultado" de justificada a falta en un caso cerrado: va a quien diga la dueña, con su nombre a la vista, no a Beto | `supabase/tests/de_quien_es_la_falta.sql` |
| C36 | "No ha iniciado su turno": nace por revisar sin tipo; a la vuelta del reloj dice ausencia; si Juan llega tarde, llegada tarde | `supabase/tests/de_quien_es_la_falta.sql` |
| C37 | Se abre la conversación con Juan desde el caso: cambia la conversación, no de quién es la falta | `supabase/tests/de_quien_es_la_falta.sql` |
| C38 | La falta de Juan no sale en la conversación ni en las faltas de Beto; Juan la ve, responde y firma la consecuencia | `supabase/tests/de_quien_es_la_falta.sql` |
| C39 | Aviso "no ha iniciado su turno" apagado en el sitio: el caso queda por decidir, sin sonar | `supabase/tests/de_quien_es_la_falta.sql` |
| C40 | Juan recibió a tiempo sin señal y su aviso entra con la ausencia propuesta: se quita. Con la falta ya cerrada: no se toca y el caso lo dice | `supabase/tests/de_quien_es_la_falta.sql` |
| C41 | Turno sin puesto escrito: vale el fijo. Si después se lo cambian y se reabre, sigue valiendo. Si no se sabe, ninguna falta y lo dice | `supabase/tests/de_quien_es_la_falta.sql` |
| C42 | El reloj corre diez veces sin cambios: ni un mensaje, ni un aviso, ni un caso de más | `supabase/tests/de_quien_es_la_falta.sql` |
| C43 | `alerts.guard_id` queda igual antes y después de publicar y de cada vuelta del reloj | `supabase/tests/de_quien_es_la_falta.sql` |
| C44 | Falta de Juan con consecuencia y su versión: en `guard_alert_threads` Beto no recibe ningún texto que la nombre, ni "sin leer" por ella | `supabase/tests/de_quien_es_la_falta.sql` |
| C45 | Beto y Juan leen `alert_messages` directo, sin pasar por la app: cero filas. Supervisor y administración, las mismas de hoy | `supabase/tests/de_quien_es_la_falta.sql` |
| C46 | Un mensaje normal al guarda le sigue llegando a Beto, y uno de falta de antes de publicar le sigue saliendo a su dueño | `supabase/tests/de_quien_es_la_falta.sql` |
| C47 | La falta de Beto se anula y pasa a Juan: Beto la ve anulada, con su nota y no la de Juan; Juan la ve registrada; la consecuencia de Beto queda anulada | `supabase/tests/de_quien_es_la_falta.sql` |
| C48 | Juan toca su aviso: se abre esa falta, también con la app cerrada y con el caso fuera de sus conversaciones. Si no carga, lo dice y deja reintentar | `test/de_quien_es_la_falta_test.dart` |
| C49 | El aviso de falta no lleva un tipo que el APK viejo trate como caso, y su texto dice dónde responder | `test/de_quien_es_la_falta_test.dart` |
| C50 | Por decidir y sin subir, con `resolved_at` puesto: el reloj lo pone al día. Igual uno amarillo | `supabase/tests/de_quien_es_la_falta.sql` |
| C51 | El reloj no toca los cerrados ni los ya revisados, y un caso que falla no detiene a los demás | `supabase/tests/de_quien_es_la_falta.sql` |
| C52 | Juan falta a las 6, Ana recibe a las 7 y se va a las 2: preguntando a las 3 AM el caso de las 6 sigue siendo de Juan, y Ana tiene el suyo. Lo mismo dicen la pantalla, el cierre a mano, el reloj y reabrir | `supabase/tests/de_quien_es_la_falta.sql` |
| C53 | Beto se va a las 5:20, vuelve a las 5:40 y se queda: un tramo de 20 min, de Beto | `supabase/tests/de_quien_es_la_falta.sql` |
| C54 | Caso anterior a las estancias: no propone "fuera del sitio" y lo dice; la ausencia sí | `supabase/tests/de_quien_es_la_falta.sql` |
| C55 | La ausencia de Juan se decide en el caso del puesto: Turnos la muestra decidida, como falta y como justificada | `supabase/tests/de_quien_es_la_falta.sql` |
| C56 | Se decide en su caso propio: Turnos la muestra decidida, y "Cerrar ausencia" da error diciendo en qué caso, sin abrir otro. La pantalla muestra esa razón y no "Ausencia cerrada" | `supabase/tests/de_quien_es_la_falta.sql` |
| C57 | Se decide un "fuera del sitio": Turnos no marca ninguna ausencia | `supabase/tests/de_quien_es_la_falta.sql` |
| C58 | A las 6:30 le dan a Luis el turno de Juan, que no llegó a las 6: la ausencia es de Juan; a Luis nada, aunque llegue a las 7; Turnos no dice que Luis llegó tarde ni que su ausencia se cerró, tampoco si la de Juan se decidió antes del cambio | `supabase/tests/de_quien_es_la_falta.sql` |
| C59 | El cambio de guarda fue antes de vencer la tolerancia: a Juan nada, y a Luis tampoco por ese turno si ya había empezado | `supabase/tests/de_quien_es_la_falta.sql` |
| C60 | `shift_guard_changes` se escribe desde Turnos y desde cubrir, no se puede editar ni borrar, y otra empresa no la lee | `supabase/tests/de_quien_es_la_falta.sql` |
| C61 | Aparece en la base un lector de `guard_id` sin destino, o la lista nombra uno que ya no existe: falla | `supabase/tests/una_regla_un_dueno.sql` |
| C62 | Aparece en `lib/` un archivo que lee el `guard_id` de un caso y no está en la lista: falla | `test/de_quien_es_la_falta_test.dart` |
| C63 | Beto entrega a las 6:00, Ana recibe a las 6:01 y Juan no llega: el puesto no quedó solo y la ausencia es de Juan. Igual por la pantalla, el cierre a mano, el reloj (diez vueltas) y reabrir | `supabase/tests/de_quien_es_la_falta.sql` |
| C64 | Igual que C63, pero el aviso de Juan se juntó a otro caso del mismo puesto: Juan no se pierde, y si ese caso es de otro, tiene el suyo | `supabase/tests/de_quien_es_la_falta.sql` |
| C65 | Beto se queda dos horas y Ana recibe directo de él: la ausencia es de Juan antes y después de que Ana recibe. Igual por la pantalla, el cierre a mano, el reloj y reabrir | `supabase/tests/de_quien_es_la_falta.sql` |
| C66 | Las diez filas por las seis columnas del cruce: cada casilla da lo que dice la tabla, y las "no pasa" no se pueden armar | `supabase/tests/de_quien_es_la_falta.sql` |
| C67 | Las nueve situaciones de la segunda tabla: cada una da lo que dice | `supabase/tests/de_quien_es_la_falta.sql` |
| C68 | Juan inicia a tiempo y Ana ya tenía el puesto: nada para Juan, y el caso dice quién lo tenía | `supabase/tests/de_quien_es_la_falta.sql` |
| C69 | Juan inicia a las 5:58 y Beto le entrega a las 6:20: Juan no llegó tarde. Si el puesto estaba libre desde las 6:00, sí | `supabase/tests/de_quien_es_la_falta.sql` |
| C70 | Turno doble que entrega a las 6:00 y no hace el segundo: una sola falta, ausencia en el segundo | `supabase/tests/de_quien_es_la_falta.sql` |
| C71 | Ana recibe sin turno propio y se va antes: su hora es la del turno que corría en el puesto. Si no corría ninguno, solo si se fue sin entregar | `supabase/tests/de_quien_es_la_falta.sql` |
| C72 | Juan recibe a las 6:20, tarde, y a las 9 PM deja Garita sola: el caso propone que dejó el puesto, no la tardanza. Igual si se va antes, si se va sin entregar y si le cierran el turno | `supabase/tests/de_quien_es_la_falta.sql` |
| C73 | Juan inicia a las 6:20 con el puesto libre y nunca recibe: "No recibió el puesto", una sola falta, y la explicación dice que inició 20 min tarde | `supabase/tests/de_quien_es_la_falta.sql` |
| C74 | La tardanza de Juan ya se decidió en su aviso y después se cierra el caso del puesto: no se le propone otra vez, y dice en qué caso está. Igual si se decidió "No recibió el puesto" | `supabase/tests/de_quien_es_la_falta.sql` |
| C75 | Ana recibe Garita a las 6:01. Juan inicia a las 6:20, cuando ella ya la tenía, y nunca la recibe: llegada tarde, no "No recibió", y dice que ya lo tenía Ana (con el puesto libre es C73) | `supabase/tests/de_quien_es_la_falta.sql` |
| C76 | A Juan lo mandan antes de su hora a cubrir el mismo puesto de su turno, que nadie tiene. Llega a las 6:05: sin falta. Llega a las 6:15: tarde, 15 min desde la hora del turno. No llega: ausencia | `supabase/tests/de_quien_es_la_falta.sql` |
| C77 | Eva, enviada, llega, se va, vuelve y después la relevan: sin falta de Eva. Si se fue, no volvió y otro la relevó con el puesto solo, es C31 | `supabase/tests/de_quien_es_la_falta.sql` |
| C78 | A Beto le desactivan la cuenta con el puesto en la mano: no se le propone falta, y el caso dice a qué hora fue | `supabase/tests/de_quien_es_la_falta.sql` |
| C79 | La misma ausencia en varios casos a la vez: vive donde una persona ya decidió; si no, en su caso propio; si no, donde ya está escrita; si no, en su aviso; si no, en el más antiguo. El que cerró el sistema no cuenta | `supabase/tests/de_quien_es_la_falta.sql` |
| C80 | Supervisión marca la llegada de Juan con su aviso abierto: el aviso se cierra diciendo llegada tarde, no ausencia, sin esperar al reloj | `supabase/tests/de_quien_es_la_falta.sql` |
| C81 | Ausencia decidida antes de que suene la naranja: ya no nace, y la roja del puesto sale a su hora y empieza por supervisión. Decidida cuando la naranja ya había sonado y subido: la roja sigue en ese paso | `supabase/tests/de_quien_es_la_falta.sql` |
| C82 | El aviso de que Juan recibió a tiempo entra mientras la administración mira el caso: no guarda la falta y dice por qué, igual si guarda antes de la vuelta del reloj que después, cuando el caso ya no dice a nadie | `supabase/tests/de_quien_es_la_falta.sql` |
| C83 | Turno dado a Luis: administración y supervisión ven lo mismo, con foto guardada o sin ella; lo guardado no lleva el nombre de Juan; la puntualidad del sitio no cuenta tarde a Luis; quien no puede ver a Juan no ve su nombre | `supabase/tests/de_quien_es_la_falta.sql` |
| C84 | El recuadro "Puesto sin guarda", con alguien que debía llegar o sin nadie programado: dice que el puesto sigue solo y qué hacer, no afirma que alguien entregó y no pide llamar al supervisor | `test/de_quien_es_la_falta_test.dart` |
| C85 | "Cerrar ausencia" antes de vencer la tolerancia, o cuando no fue ausencia: da error, dice por qué y no abre ningún caso | `supabase/tests/de_quien_es_la_falta.sql` |
| C86 | El caso dice que nadie faltó y la administración registra la falta de Beto igual: queda. Ya cerrado, y con el reloj pasado, se le puede cambiar el tipo. A Juan, que no es del caso, no se le puede poner | `supabase/tests/de_quien_es_la_falta.sql` |
| C87 | La pantalla decía que nadie faltó y, antes de guardar, los registros ya proponen la ausencia de Juan: no guarda y dice cuál, antes y después del reloj | `supabase/tests/de_quien_es_la_falta.sql` |
| C88 | La pantalla proponía ausencia de Juan y entra que recibió a las 6:20: no guarda y dice que ahora es llegada tarde, antes y después del reloj. Si vio llegada tarde y elige ausencia, vale lo que eligió | `supabase/tests/de_quien_es_la_falta.sql` |
| C89 | El cuadro manda la falta que mostraba, no la que se eligió, y `none` si decía que nadie faltó | `test/de_quien_es_la_falta_test.dart` |

**Lo que se midió al probar.** El caso de Juan en C8 y C31 nace en una de dos alertas según cuál sonó antes; las pruebas miran de quién es cada falta y cuántas hay, no en cuál quedó. En C39, ninguna pantalla deja hoy apagar "no ha iniciado su turno": la prueba lo apaga en la base.

## Le toca a Isaac antes de fusionar
**¿Quien entrega a su hora sin que haya llegado su relevo tiene falta?** Él dijo que el guarda "es responsable del lugar y sus implementos hasta que el otro guarda reciba el turno" (23 dic). Recomiendo que no, mientras la app no le avise que no se vaya, y volver a mirarlo al construir la regla base 27. El diseño sigue esa recomendación. Si él dice que sí, cambia un solo renglón de la dueña.

## Decidido por Claude
Se le muestra a Isaac antes de fusionar. No cambia quién puede ni quién responde. A quién le suena cambia solo en el último punto.
- El orden cuando hay dos faltas: el caso del puesto es de quien no llegó y el otro va aparte (R15 dice que son dos casos, no cuál es cuál).
- Entregar antes de hora sin relevo es falta posible desde los 5 min. Solo se propone, y el caso cuenta los minutos.
- "No recibió el puesto" es un tipo de falta nuevo.
- Cambiar de puesto no propone falta mientras la base no guarde quién lo ordenó.
- Quien llega a tiempo y encuentra el puesto ocupado por otro no tiene falta.
- Quien esperó a que le entregaran el puesto no llegó tarde.
- Quien recibe sin turno propio responde hasta la hora del turno que corría en ese puesto.
- En un turno doble, entregar al terminar el primero y no hacer el segundo se propone como ausencia en el segundo.
- A quien le dan un turno que ya empezó no se le propone tarde ni ausencia por ese turno.
- Al guarda de la conversación se le dice solo que el caso se cerró, sin el resultado, si la falta era de otro.
- Con el aviso "no ha iniciado su turno" apagado, la ausencia igual queda por decidir, callada.
- Quien inició tarde y no recibió deja el caso por decidir, aunque otro ya tenga el puesto.
- "Cerrar ausencia" antes de vencer la tolerancia no hace nada y lo dice. Cuando no cierra nada, siempre es error.
- A quien mandan a cubrir el puesto donde tiene turno le vale la tolerancia de ese turno, no la hora que prometió.
- **Decidida la ausencia de Juan en "El relevo no llegó", ya no sale aparte la naranja "no ha iniciado su turno" por ese turno.** Lo mismo si se decide con "Cerrar ausencia". La roja del puesto nace a la misma hora. Si la naranja ya había sonado y subido, la roja sigue en ese paso, igual que hoy (regla base 19). Si la ausencia se decidió antes de que la naranja sonara, la roja empieza por supervisión, como toda roja; hoy empieza en monitoreo o administración, siguiendo el paso de una naranja que nació cerrada y nadie oyó.

## Fuera de este PR
- Un guarda que lleva más de 14 horas en el puesto porque su relevo no llega deja de contar como reportando, y el sistema lo suelta del puesto aunque su teléfono siga mandando señal. Es de otra regla (cuándo una recepción es vieja) y va en su PR.
- Las preguntas al entregar (regla base 27) y al supervisor que se va (regla base 28).
- Guardar quién ordena un cambio de puesto: va con la regla base 3 (PR 224).
- Que supervisor y monitoreo propongan la falta y solo la administración la confirme. Hoy la pueden registrar; aquí no cambia.
- Una roja que se cierra sola aunque el puesto estuvo solo más de 5 min. R19 dice que lo decide la administración, y hoy solo pasa si el caso ya había subido.
