# Diseño: de quién es la falta en un caso de puesto

Falla 37 de las pruebas del 26 de diciembre. Isaac: "la falta es de quién la cometió" (contrato de turnos, R15 y R19).

## Causa raíz
Beto entrega Garita a su hora. Juan nunca llega. Ana cubre. El caso queda "Posible falta: fuera del sitio" **a nombre de Beto**, con "Falta del guarda" ya marcada y sin decir el nombre.

- **Capa donde nace: SQL.** `alerts.guard_id` dice de quién habla la alerta, con quién se conversa y además quién faltó. Son cosas distintas metidas en un solo dato. Nace con el último que tuvo el puesto, y al cerrar ese carga con la falta.
- `private.fault_to_decide` escribe `off_site` a quien esté ahí, sin mirar turnos ni entregas.
- "¿Quién faltó y a qué?" se contesta hoy en ocho lugares, y cada uno ve un solo caso: `fault_to_decide`, `cover_arrived_apply`, `cover_release`, `case_missing_guard`, `duty_fault_keep`, `alert_case_sync` ("llegada tarde" al nacer), `close_shift_absence` ("llegada tarde" a quien no llegó) y `case_change` (castiga a `guard_id` en un caso ya cerrado).
- **Pantalla:** `_closeDialog` marca "Falta del guarda" por su cuenta. R15: la falta nunca es automática.

De lo mismo sale: la llegada tarde de Juan se le propone a Beto; "El relevo no llegó" castiga a Beto, que se quedó cuidando; si Beto también se fue antes de hora, una de las dos faltas se pierde; "Cerrar ausencia" dice que cerró y no cierra nada; y en la conversación del teléfono de Beto sale la falta de Juan.

## Función dueña de la regla
- De quién es la falta y cuál es: `private.case_faults`
- Escribirla en el caso, y abrir el caso propio de los demás: `private.case_faults_write`

## Un dato propio para quien faltó
Dos columnas nuevas en `public.alerts`: `fault_guard_id` (quién) y `fault_shift_id` (por qué turno). `suggested_fault` y `fault_type` siguen diciendo cuál. `guard_id` se queda como "de quién habla y con quién se conversa", y este PR no lo cambia en ningún caso vivo.

| Quién lee | Qué mira desde ahora |
|---|---|
| Conversación y avisos: `alert_reply`, `alert_respond`, `alert_arrive`, `alert_contacts`, `alert_contact_guard`, `alert_guard_location`, `alert_guard_name`, `alert_card_who`, `guard_context` | `guard_id`, sin cambios |
| Escalera, juntar casos y puesto lleno: `alert_first_people`, `alert_climb`, `alert_who_goes`, `alert_one_case`, `start_ends`, `late_start_close`, `cover_ends`, `cover_alerts`, `case_admin_closed`, `post_guard_back`, `post_release_tick`, `presence_check`, `patrol_tick`, `supervisor_overview`, `phone_grant_*` | `guard_id`, sin cambios |
| La falta: `case_close`, `case_change`, `case_consequence_set`, `case_consequence_answer`, `fault_reply`, `guard_faults`, `case_files` y lo que `case_reopen` anota | `fault_guard_id` |
| `guard_alert_threads` (conversación en el teléfono) | `guard_id` para la conversación; el resultado y el tipo de falta salen solo si `fault_guard_id` es esa persona |
| Reglas de lectura (RLS) de `alerts`, mensajes y eventos | Sin cambios. Juan ve su falta, su consecuencia y sus respuestas por `guard_faults`; no lee la conversación de Beto |

## Cómo decide
`private.case_faults(a public.alerts, p_by uuid, p_at timestamptz)` solo lee. Devuelve cero o más renglones: guarda, tipo, turno, explicación y la recepción o el turno del que sale. `p_by` es quien llenó el puesto y `p_at` cuándo (vacíos si sigue solo).

**Caso que no es de un puesto ni de un turno** (foto, ronda, pánico, "fuera del puesto"): un renglón con su guarda y su `suggested_fault`, como hoy.

**Caso de un puesto** (`relief` o `late_start`). Un renglón por persona, el primero que le toque. El primero de todos se queda con el caso; cada uno de los otros va al suyo (R15):

| Orden | Quién | Falta |
|---|---|---|
| 1 | Tenía turno en ese puesto mientras estuvo solo, o mientras otro se quedó por él, pasó su tolerancia y no hay llegada | `absent` |
| 2 | Igual, pero inició turno y nunca recibió ese puesto ni otro, se haya ido después o no | `not_received` (nueva: "No recibió el puesto") |
| 3 | Recibió después de su tolerancia | `late` |
| 4 | Fue el último que lo tuvo y lo dejó solo más de 5 min **antes** de su hora de terminar | `off_site` |
| 5 | Fue el último que lo tuvo y se fue **sin entregar**, aunque ya hubiera terminado, o la administración le cerró el turno | `off_site` |

- **Entregó a su hora o después: no aparece.** Tampoco quien se quedó porque el relevo no llegó.
- **Turno doble (R16):** quien ya tenía ese puesto al empezar su segundo turno no está ausente ni tarde, haya tocado "Sigo en el puesto" o no, y también después de irse. Se mira su recepción, como `private.shift_stay`, sin exigir que siga ahí. Su hora de terminar es la del **último turno que empezó mientras tenía el puesto**, la misma regla de `private.duty_end`. Una persona, una falta.
- **Cambió de puesto o fue a cubrir otro sitio (R7, R14, regla base 3): no es falta propuesta.** La base guarda que cambió y a qué hora, pero **no quién lo ordenó**. Proponer una falta castigaría al que obedece. El caso lo cuenta y decide la administración. Si fue a cubrir por un envío, sí se sabe quién lo mandó y se dice.
- **Guarda enviado a cubrir:** desde que llegó o recibió, entra en los renglones 4 y 5 como cualquiera. Su hora de terminar es la del turno que cubre.
- **Supervisor o administración que cubría y se fue:** no sale en ningún renglón (regla base 28, sin construir), pero el caso no dice "nadie faltó": dice que se fue quien cubría.
- **Turno sin puesto escrito:** vale su puesto fijo (`private.shift_post`). Al escribirse, el turno queda en `fault_shift_id`: si después le cambian el puesto fijo, al reabrir sigue valiendo ese turno. Si no se sabe a qué puesto iba, no se propone nada y se dice.
- **"No ha iniciado su turno" en un sitio sin puestos:** se mira solo ese turno: sin llegada es `absent`, con llegada tarde es `late`.
- Un turno cancelado o de "Cobertura:" no tiene ausente. Un turno sin guarda asignado no existe hoy en la base (regla base 26, sin construir).
- La llegada vale por la hora comprobada que ya usa `private.shift_facts`, no por cuándo entró el aviso.
- Los 5 min son los de R19: es falta posible justo cuando la roja habría sonado dentro de su turno.
- No se repite: si esa ausencia o esa salida ya tiene su propio caso, no sale, y la explicación da su número.

## Cuándo se escribe
`private.case_faults_write(p_alert, p_by, p_at)` escribe el primer renglón en el caso. Si cambia lo que decía, queda en su historial. Sin renglones, `suggested_fault` y `fault_guard_id` quedan vacíos. Si nada cambió, no escribe.

1. **Al llenarse el puesto, al terminar la causa y al reabrir**, donde hoy se decide: `fault_to_decide`, `cover_arrived_apply`, `cover_release`, `late_start_close`, `case_reopen`. Solo aquí y al cerrar a mano se abren los casos propios de los demás, callados y amarillos.
2. **Cada minuto**, en `private.alert_ladder_tick`, para los casos de puesto sin cerrar. "Pasó su tolerancia y no llegó" ocurre sin que nadie toque nada: ningún hecho lo avisa. Aquí solo se pone al día el renglón; no abre casos, no suena y no manda avisos.

Así un caso ya está bien cuando alguien lo abre, también desde un APK viejo.

## Al cerrar
`public.case_close` y `public.case_change` reciben un dato nuevo, `p_guard_id`: la persona que se vio en pantalla.
- **Como justificada: nunca se rechaza.**
- **Como falta:** se registra a la persona que diga la dueña en ese momento. Si no es la que se vio, no guarda y dice de quién es ahora.
- **Nadie faltó según los registros:** la administración puede no estar de acuerdo. El cuadro ofrece la falta de la persona de quien habla el caso, con su nombre.
- **APK o página vieja** (no manda el dato): guarda si la persona escrita en el caso sigue siendo la de la dueña. Como el reloj la pone al día, un rechazo dura un minuto como mucho. Si según los registros nadie faltó, o en un caso ya cerrado no hay persona escrita, no registra la falta y manda a la web.

## Qué se borra
- `private.case_missing_guard`: la reemplaza la dueña.
- `private.duty_fault_keep` y su disparador `trg_duty_fault_keep`: ya no se pierde la falta del otro.
- En `private.cover_arrived_apply` y `private.cover_release`: que escriban `suggested_fault`. El cambio de conversación hacia el dueño del turno cubierto se queda igual que hoy.
- En `private.fault_to_decide`: el `off_site` por defecto.
- En `private.alert_case_sync`: el `late` al nacer. El caso nace igual "por revisar".
- En `public.close_shift_absence`: el `late` fijo.
- En `lib/screens/sites/case_panel.dart`: la premarca de "Falta del guarda" y el texto "guarda de turno".

## Qué más cambia
- `private.fault_to_decide`: recibe además quién llenó el puesto y cuándo. Se borra la firma vieja. `private.outside_to_case` y `private.duty_fault_case`: solo la firma nueva.
- `private.post_case_filled` y `private.shift_end_close`: preguntan a la dueña si hay `absent` o `not_received`. **Esto cambia un comportamiento:** hoy solo cuenta quien ya tenía su aviso "no ha iniciado su turno" dentro del caso. Con ese aviso apagado en el sitio, el caso se cerraba solo y la ausencia se perdía; ahora queda por decidir, sin sonar, como dice R19.
- `private.duty_end`: sigue abriendo el caso de quien cerró la administración cuando el del puesto es de otro. Misma llave: la dueña no lo abre dos veces.
- `public.close_shift_absence` ("Cerrar ausencia"): si la emergencia del puesto sigue, abre el caso propio de esa ausencia y cierra ese; la roja del puesto no se toca. Si el puesto ya está atendido y su caso solo espera decidir esa ausencia, cierra ese. El tipo lo dice la dueña. Si no cierra ninguno, da error en vez de 0.
- `public.case_fault_person(p_alert)`: nueva, para la pantalla. Persona, tipo y explicación, al momento. Solo para quien ya puede actuar en el caso (`private.case_can_act`).
- Tipo de falta nuevo `not_received` en `case_close`, `case_change` y la lista de la app (`faultTypes`). `private.fault_label` suma "Ausencia" y "No recibió el puesto": hoy la ausencia sale en el historial como `absent`. Un APK viejo muestra el tipo nuevo sin traducir en su lista hasta que se actualice; la explicación del caso sí sale en español.
- `private.alert_kinds`: dos hechos nuevos, amarillos y sin sonar, con la regla de `puesto_no_entregado`: `entrego_sin_relevo` ("Entregó antes de hora y sin relevo") y `no_recibio_puesto` ("Inició turno y no recibió el puesto"). La ausencia en caso propio usa el título "No llegó a su turno" (`ausencia_por_decidir`), también callada.
- `lib/screens/sites/alert_history.dart` y `lib/screens/sites/site_alerts_card.dart`: muestran a quien faltó y la explicación. `lib/screens/admin/admin_shifts.dart`: textos de "Cerrar ausencia".
- `supabase/tests/una_regla_un_dueno.sql`: solo `case_faults_write` escribe `fault_guard_id`, y nadie registra una falta leyendo `guard_id`.
- `supabase/tests/hecho_antes_y_despues.sql`: cambian los renglones donde la falta estaba a nombre de otro; se revisan uno por uno.

## Lo que ya empezó
- **Casos cerrados con falta:** la migración copia `guard_id` a `fault_guard_id`. Es la persona que ya la tiene en su historial: nada cambia para ella. Si se castigó a quien no era, la administración lo reabre y sale el correcto.
- **Casos cerrados sin falta:** no se tocan.
- **Casos abiertos y por decidir:** la migración les pasa `case_faults_write`. No suena ni manda aviso.
- **Página o APK viejos:** las funciones se llaman por nombre de parámetro y el nuevo tiene valor por defecto. Una sola migración sirve a los dos.
- **Candados:** el mismo orden, primero el sitio o el puesto y después el caso. El reloj trabaja caso por caso y salta el que está ocupado, como ya hace.

## Mensajes
| Quién | Dónde | Texto |
|---|---|---|
| Quien cierra | No llegó | "Posible falta de Juan: ausencia. Debía recibir Garita a las 6:00 PM y no llegó. Usted decide." |
| Quien cierra | No recibió | "Posible falta de Juan: no recibió el puesto. Inició turno a las 5:58 PM y nunca recibió Garita. Usted decide." |
| Quien cierra | Tarde | "Posible falta de Juan: llegada tarde. Recibió Garita a las 6:20 PM, 20 min después de su hora. Usted decide." |
| Quien cierra | Se fue antes | "Posible falta de Beto: dejó Garita sola a las 5:20 PM, 40 min antes de terminar. Usted decide." |
| Quien cierra | Opciones, ninguna marcada | "Falta de Juan. Se registra y se le avisa." y "Justificada" |
| Quien cierra | Nadie faltó | "Según los registros nadie faltó: Beto entregó a las 6:02 PM, a su hora, y no había relevo programado." |
| Quien cierra | Cambió de puesto | "Beto pasó de Garita a Portón a las 3:10 PM. El sistema no guarda quién lo ordenó: si nadie lo autorizó, puede registrar la falta." |
| Quien cierra | Lo mandaron a cubrir | "Beto dejó Garita a las 3:10 PM porque Sahir lo mandó a cubrir Casa." |
| Quien cierra | Se fue el supervisor | "Sahir cubría Garita y se fue a las 9:10 PM sin que nadie recibiera. Lo revisa la administración." |
| Quien cierra | Ya tiene su caso | "La ausencia de Juan ya está en su caso #41." |
| Quien cierra | No se sabe el puesto | "Juan tenía turno y no llegó, pero su turno no dice a qué puesto iba. Asígnele un puesto para saberlo la próxima vez." |
| Quien cierra | Cambió la persona | "No se guardó: ahora la posible falta es de Juan, no de Beto. Revise el caso y vuelva a cerrarlo." |
| Quien cierra | App vieja, recién cambió | "No se guardó: la posible falta acaba de cambiar a Juan. Vuelva a intentarlo en un minuto." |
| Quien cierra | App vieja, nadie faltó | "Según los registros nadie faltó. Ciérrelo como justificada, o registre la falta desde la web." |
| Administración | Caso cerrado con falta y los registros ya no la dicen | "Los registros cambiaron: Juan recibió Garita a las 5:58 PM sin señal. Si la falta no va, use "Cambiar el resultado"." |
| Administración | "Cerrar ausencia" en Turnos | "Ausencia de Juan" con las mismas dos opciones, y al terminar: "Ausencia cerrada. Quedó en su caso." Si el puesto sigue solo: "La alerta del puesto sigue abierta." |
| Administración | Caso propio de Beto | "Garita: Beto entregó a las 5:20 PM, 40 min antes de terminar, y nadie recibió. Decida si fue falta o justificada." |
| Guarda | Su teléfono | Igual que hoy: solo si se registra la falta, y solo a esa persona. A Beto ya no le sale la de Juan |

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
Los de la base van en `supabase/tests/de_quien_es_la_falta.sql` y los de pantalla en `test/de_quien_es_la_falta_test.dart`. C1, C14, C20, C26, C27, C31 y C38 se corren primero contra el código de hoy y tienen que fallar.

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

## Le toca a Isaac antes de fusionar
**¿Quien entrega a su hora sin que haya llegado su relevo tiene falta?** Él dijo que el guarda "es responsable del lugar y sus implementos hasta que el otro guarda reciba el turno" (23 dic). Recomiendo que no, mientras la app no le avise que no se vaya, y volver a mirarlo al construir la regla base 27. El diseño sigue esa recomendación. Si él dice que sí, cambia un solo renglón de la dueña.

## Decidido por Claude
Se le muestra a Isaac antes de fusionar. No cambia quién puede, a quién le suena ni quién responde.
- El orden cuando hay dos faltas: el caso del puesto es de quien no llegó y el otro va aparte (R15 dice que son dos casos, no cuál es cuál).
- Entregar antes de hora sin relevo es falta posible desde los 5 min. Solo se propone, y el caso cuenta los minutos.
- "No recibió el puesto" es un tipo de falta nuevo.
- Cambiar de puesto no propone falta mientras la base no guarde quién lo ordenó.
- Con el aviso "no ha iniciado su turno" apagado, la ausencia igual queda por decidir, callada.

## Fuera de este PR
- Las preguntas al entregar (regla base 27) y al supervisor que se va (regla base 28).
- Guardar quién ordena un cambio de puesto: va con la regla base 3 (PR 224).
- Que supervisor y monitoreo propongan la falta y solo la administración la confirme. Hoy la pueden registrar; aquí no cambia.
- Una roja que se cierra sola aunque el puesto estuvo solo más de 5 min. R19 dice que lo decide la administración, y hoy solo pasa si el caso ya había subido.
