# Diseño: de quién es la falta en un caso de puesto

Falla 37 de las pruebas del 26 de diciembre. Isaac: "la falta es de quién la cometió" (contrato de turnos, R15 y R19).

## Causa raíz
Beto entrega Garita a su hora. Juan nunca llega. Ana cubre. El caso queda "Posible falta: fuera del sitio" **a nombre de Beto**, con "Falta del guarda" ya marcada y sin decir el nombre.

- **Capa donde nace: SQL.** `alerts.guard_id` nace con el último que tuvo el puesto (de quién habla la alerta) y al cerrar se usa como si fuera quien faltó. Son dos cosas distintas.
- `private.fault_to_decide` escribe `off_site` a quien esté en `guard_id`, sin mirar turnos ni entregas.
- La pregunta "¿quién faltó?" se contesta en seis lugares, y cada uno ve solo un caso: `fault_to_decide` (siempre el que está), `cover_arrived_apply` y `cover_release` (el dueño del turno cubierto, dos copias), `case_missing_guard` (sabe que alguien no llegó, pero contesta sí o no y el nombre se pierde), `duty_fault_keep` (guarda la falta anterior si cambia el guarda, solo si cerró la administración) y `close_shift_absence` (pone "llegó tarde" a quien nunca llegó).
- **Pantalla:** `_closeDialog` marca "Falta del guarda" por su cuenta. R15: la falta nunca es automática.

De lo mismo sale: la llegada tarde de Juan se le propone a Beto; "El relevo no llegó" cerrado a mano castiga a Beto, que se quedó cuidando; y si Beto además se fue antes de hora, una de las dos faltas se pierde.

## Función dueña de la regla
- De quién es la falta y cuál es: `private.case_faults`
- Escribirla en el caso, y abrir el caso propio de los demás: `private.case_faults_write`

## Cómo decide
`private.case_faults(a public.alerts, p_by uuid, p_at timestamptz)` solo lee. Devuelve cero o más renglones: guarda, tipo, explicación para la pantalla y recepción o turno del que sale. `p_by` es quien llenó el puesto y `p_at` cuándo (vacíos si sigue solo).

Caso que no es de un puesto (`source` distinto de `relief` y `late_start`, o sin `post_id`): un renglón con su `guard_id` y su `suggested_fault`. No cambia nada.

Caso de un puesto, en este orden. El primero se queda con el caso; cada uno de los otros va al suyo (R15):

| Orden | Quién | Falta |
|---|---|---|
| 1 | Tenía turno en ese puesto mientras estuvo solo (o mientras otro se quedó por él), pasó su tolerancia y nunca llegó. Lee `private.shift_facts` | `absent` |
| 2 | Tenía ese turno y llegó después de su tolerancia | `late` |
| 3 | Fue el último que lo tuvo y lo dejó solo más de 5 min **antes** de terminar su turno (entregó sin que nadie recibiera, se fue o tomó otro puesto) | `off_site` |
| 4 | Fue el último que lo tuvo y se fue **sin entregar**, aunque ya hubiera terminado, o la administración le cerró el turno | `off_site` |

- **Entregó a su hora o después: no aparece.** Tampoco quien se quedó porque el relevo no llegó.
- Los 5 min son los de R19: es falta posible justo cuando la roja habría sonado dentro de su turno.
- Un turno cancelado o de "Cobertura:" no tiene ausente. Quien cubría y se fue no entra aquí: es la regla base 28, sin construir.
- No se repite: si esa ausencia o esa salida ya tiene su propio caso, abierto o decidido por una persona, no sale.

`private.case_faults_write(p_alert, p_by, p_at)` toma el caso y escribe el primer renglón en `guard_id` y `suggested_fault`; si cambia la persona, la anterior queda en `related_guard_id` y en el historial. Los demás renglones abren su caso, callado y amarillo, y pasan por `fault_to_decide`, igual que hoy `duty_fault_case`. Sin renglones: `suggested_fault` queda vacío y el caso dice por qué. `guard_id` no se borra, para que la administración pueda no estar de acuerdo.

**Cuándo se llama:** al llenarse el puesto (`fault_to_decide`, `cover_arrived_apply`, `cover_release`), al reabrir y al cerrar a mano (`case_close`). La pantalla pregunta a la misma dueña antes de mostrar el cuadro.

**No cambia** cuándo un caso se cierra solo o queda por decidir, a quién le suena, ni quién puede cerrarlo.

## Qué se borra
- `private.case_missing_guard`: la reemplaza la dueña.
- `private.duty_fault_keep` y su disparador `trg_duty_fault_keep`: ya no se pierde la falta del otro.
- En `private.cover_arrived_apply` y `private.cover_release`: el `v_absent` y sus dos `update` de `guard_id` y `suggested_fault`.
- En `private.fault_to_decide`: el `off_site` por defecto.
- En `public.close_shift_absence`: el `late` fijo.
- En `lib/screens/sites/case_panel.dart`: la premarca de "Falta del guarda" y el texto "guarda de turno".

## Qué más cambia
- `private.fault_to_decide`: recibe además quién llenó el puesto y llama a `case_faults_write`. Se borra la firma vieja.
- `private.post_case_filled` y `private.shift_end_close`: preguntan a la dueña si hay un `absent`, en vez de a `case_missing_guard`. La condición queda igual.
- `private.outside_to_case` y `private.duty_fault_case`: solo la firma nueva.
- `private.duty_end`: sigue abriendo el caso de quien cerró la administración cuando el del puesto es de otro. Misma llave: la dueña no lo abre dos veces.
- `public.case_reopen`: vuelve a preguntar. Si la dueña no encuentra a nadie, conserva lo que tenía.
- `public.case_close`: parámetro nuevo `p_guard_id`, la persona que se vio en pantalla. Si la dueña dice otra, no guarda. Una página vieja no lo manda: si la persona cambió, tampoco guarda. Se borra la firma de cuatro parámetros.
- `public.case_fault_person(p_alert)`: nueva, para la pantalla. Nombre, tipo y explicación. Solo para quien ya puede actuar en el caso (`private.case_can_act`).
- `private.alert_kinds`: hecho nuevo `entrego_sin_relevo`, título "Entregó antes de hora y sin relevo", con la regla de `puesto_no_entregado`: amarilla y sin sonar.
- `lib/screens/sites/alert_history.dart` y `lib/screens/sites/site_alerts_card.dart`: "Por revisar" sin falta propuesta dice "Por revisar: nadie faltó según los registros".
- `supabase/tests/una_regla_un_dueno.sql`: solo `case_faults_write` escribe `suggested_fault` en un caso de puesto ya abierto.
- `supabase/tests/hecho_antes_y_despues.sql`: cambian los renglones donde la falta estaba a nombre de otro; se revisan uno por uno.

## Lo que ya empezó
- **Casos abiertos y por decidir** al publicar: la migración les pasa `case_faults_write`. Si cambia la persona, queda en el historial: "Antes proponía la falta a Beto. Los registros dicen que Juan no llegó." No suena ni manda aviso.
- **Casos cerrados:** no se tocan. Si alguno castigó a quien no era, la administración lo reabre y ahora sale el correcto.
- **Página o APK viejos:** `case_close` se llama por nombre de parámetro y el nuevo tiene valor por defecto. Una sola migración sirve a los dos.
- **Candados:** el orden sigue igual, primero el sitio o el puesto y después el caso. Los casos de los demás se abren al final. `case_close` no toma candados nuevos.

## Mensajes
| Quién | Dónde | Texto |
|---|---|---|
| Quien cierra | Cuadro | "Posible falta de Juan: ausencia. Debía recibir Garita a las 6:00 PM y no llegó. Usted decide." |
| Quien cierra | Opción, sin marcar | "Falta de Juan. Queda en su historial y se le avisa." |
| Quien cierra | Nadie faltó | "Según los registros nadie faltó: Beto entregó a las 6:02 PM, a su hora, y no había relevo programado." |
| Quien cierra | Cambió la persona | "No se guardó: ahora la posible falta es de Juan, no de Beto. Revise el caso y vuelva a cerrarlo." |
| Quien cierra | Página vieja | "No se guardó: la posible falta cambió de persona. Actualice la página y vuelva a cerrarlo." |
| Administración | Caso propio | "Entregó antes de hora y sin relevo. Garita: Beto entregó a las 5:20 PM, 40 min antes de terminar, y nadie recibió. Decida si fue falta o justificada." |
| Guarda | Igual que hoy | Solo si se registra la falta, y solo a esa persona |

## Casos
Pruebas nuevas: `supabase/tests/de_quien_es_la_falta.sql` y `test/de_quien_es_la_falta_test.dart`. El C1 y el C14 se corren primero contra el código de hoy y tienen que fallar.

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
| C12 | Juan ya tiene su propio caso de ausencia, abierto o decidido: no se abre otro | `supabase/tests/de_quien_es_la_falta.sql` |
| C13 | Dos turnos seguidos sin nadie, Juan y Luis: un caso para cada uno | `supabase/tests/de_quien_es_la_falta.sql` |
| C14 | "El relevo no llegó" abierto, Beto sigue en el puesto y la administración lo cierra como falta: va a Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C15 | La persona cambió entre abrir el cuadro y guardar: no guarda y dice de quién es ahora. Una página vieja tampoco guarda | `supabase/tests/de_quien_es_la_falta.sql` |
| C16 | Reabrir un caso viejo que castigó a Beto: ahora propone a Juan | `supabase/tests/de_quien_es_la_falta.sql` |
| C17 | Foto, ronda, pánico y "fuera del puesto": igual que hoy | `supabase/tests/de_quien_es_la_falta.sql` |
| C18 | Turno cancelado o de "Cobertura:": nadie queda ausente | `supabase/tests/de_quien_es_la_falta.sql` |
| C19 | Puesto nuevo que nunca tuvo a nadie y Juan no llega: de Juan (hoy no es de nadie) | `supabase/tests/de_quien_es_la_falta.sql` |
| C20 | "Cerrar ausencia" en Turnos a quien nunca llegó: ausencia, no llegada tarde | `supabase/tests/de_quien_es_la_falta.sql` |
| C21 | Un caso abierto antes de publicar, a nombre de Beto, pasa a Juan sin sonar. Uno cerrado no cambia | `supabase/tests/de_quien_es_la_falta.sql` |
| C22 | Otra empresa, un cliente o un guarda no pueden leer `case_fault_person` | `supabase/tests/de_quien_es_la_falta.sql` |
| C23 | Una recepción y un cierre a la vez: una sola falta por persona y sin trabarse | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C24 | El cuadro abre sin nada marcado, dice el nombre y no deja guardar sin elegir | `test/de_quien_es_la_falta_test.dart` |
| C25 | Sin falta propuesta, el cuadro explica por qué | `test/de_quien_es_la_falta_test.dart` |

## Decidido por Claude
Se le muestra a Isaac antes de fusionar. No cambia quién puede, a quién le suena ni quién responde.
- El orden cuando hay dos faltas: el caso del puesto es de quien no llegó y el otro va aparte (R15 dice que son dos casos, no cuál es cuál).
- Entregar antes de hora sin relevo es falta posible desde los 5 min. Hoy la app no le avisa al guarda que no se vaya (regla base 27, sin construir): por eso solo se propone y el caso cuenta los minutos.
- Quien entrega a su hora sin que haya llegado el relevo no tiene falta propuesta.

## Fuera de este PR
- Las preguntas al entregar (regla base 27) y al supervisor que se va (regla base 28).
- Una roja que se cierra sola aunque el puesto estuvo solo más de 5 min. R19 dice que lo decide la administración, y hoy solo pasa si el caso ya había subido. Va en otro PR.
