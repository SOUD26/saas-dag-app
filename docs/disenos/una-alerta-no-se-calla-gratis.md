# Diseño: una alerta no se calla gratis

PR 226. Contrato: "Decisiones de Isaac del 24 dic 2026" (N1 a N9) del contrato único de alertas, y el punto "No puedo llegar" del contrato de turnos. El pánico queda fuera: su motor no cambia.

En una frase: una alerta sin resolver siempre sube (supervisores del sitio, después monitoreo, al final el administrador) y solo la detiene para todos alguien que se compromete con nombre y hora.

## Causa raíz

Nace en la base. Cinco funciones de la escalera decidían por su cuenta si una alerta subía (`private.case_escalate_tick`, `public.alert_respond`, `private.attend_tick`, `private.alert_auto_escalate` y `private.cover_alert_sync`), y como señal de "ya la atienden" usaban la primera respuesta escrita (`first_response_at`), no un compromiso. Un toque que no cuesta nada valía como un hecho.

De esa misma causa salen estas fallas:

1. "Entendido" ponía la roja en amarillo y la callaba para todos.
2. Un texto en el chat la dejaba sin subir nunca.
3. Un mensaje del guarda volvía a empezar la cuenta.
4. Una roja abierta más de 12 horas dejaba de subir (cada reloj tenía su propia ventana de horas).
5. Al administrador le sonaba a la vez que a monitoreo, aunque nadie hubiera tenido su turno de responder, y con un solo tiempo que por la API aceptaba de 1 a 240 minutos.
6. Cuando alguien decía "voy" y no llegaba, cada función subía a su manera: por eso el mismo hecho sonaba a personas distintas.
7. Un guarda que contesta la llamada pero se quedó sin internet no tenía dónde quedar anotado. El sistema pedía mandar a otro, o alguien tocaba "Entendido" y la callaba.
8. Una alerta que ya tenía el administrador y dejó de urgir seguía en "Urgente", porque la pantalla y la base calculaban "por decidir" cada una por su lado.
9. Los tableros contaban como atendida cualquier alerta con algo escrito, aunque siguiera sonando y subiendo. Un supervisor que escribía "ok" aparecía al día en su tarjeta, en su ficha, en Sitios y en el aviso de supervisor sin actividad. La pantalla de alertas decía "En atención".
10. Un caso que alguien lleva se pinta amarillo, y `private.alert_one_case` leía ese color como si fuera su gravedad. Con alguien en camino a un puesto solo y a tiempo, la roja de los 30 minutos (el mismo hecho, contado por otro reloj) devolvía el caso a rojo, le cambiaba el título y les sonaba otra vez a los supervisores.

## Función dueña de la regla

| Regla | La única que la decide |
|---|---|
| Qué frena la subida y la repetición (N1) | `private.alert_hold`, que lee el estado único `private.alert_status`. A ella le preguntan los relojes y también los tableros |
| Qué alertas siguen esta escalera (el pánico no) | `private.alert_climbs` |
| En qué paso va | `private.alert_step` |
| Subir un paso, y saltar el paso donde nadie puede oír (N3) | `private.alert_climb` |
| A quién le suena en cada paso (N3) | `private.alert_ring_audience` |
| Cuánto espera cada paso (N4) | `private.alert_step_minutes` |
| Quién cambia los dos tiempos y entre qué límites (N4) | `public.set_alert_steps` |
| Un compromiso que se cae: primera y segunda vez (N5) | `private.alert_hold_failed` |
| Responder a una alerta, y la llamada que confirma (N2, N8, N9) | `public.alert_respond` |
| Cuánto espera la llamada sin otro motivo: 15 minutos (N8) | `private.call_confirm_minutes` |
| Tope de la espera por falta de internet: 60 minutos (N9) | `private.call_wait_max_minutes` |
| Qué dice una "Sin señales" sobre su causa | `private.silent_cause_text` |

## Qué se borra

| Copia de la regla que se quita | Queda en |
|---|---|
| `private.case_escalate_tick`: la primera respuesta como freno, la ventana de 12 horas, el reinicio por mensaje del guarda y su cálculo de minutos | `private.alert_hold`, `private.alert_step_minutes` y `private.alert_climb` |
| `private.attend_tick`: la ventana de 48 horas y su subida directa | `private.alert_hold_failed` |
| `private.cover_alert_sync`: su subida directa al administrador | `private.alert_hold_failed` |
| `private.cover_arrival_tick`: su aviso directo al administrador y a monitoreo | `private.alert_hold_failed` |
| `private.post_empty_check`: su nota, su sonido y su subida directa | `private.alert_hold_failed` |
| `private.alert_auto_escalate`: subir y avisar por su cuenta; queda como una llamada de un renglón para lo que solo decide el administrador | `private.alert_climb` |
| `private.alert_escalate_unreachable`: la primera respuesta como freno y sus listas propias de excluidas y de supervisores | `private.alert_hold`, `private.alert_climbs` y `private.alert_ring_audience` |
| `private.alarm_repeats`: su lista de estados que repiten | `private.alert_hold` |
| `private.alert_status`: "tomada" ya no depende de cuál fue la última respuesta escrita | el compromiso guardado en la alerta |
| `private.alert_ring_audience`: monitoreo y administración entrando juntos; se borra la versión de un argumento | la misma función, por paso |
| `public.alert_respond`: "Entendido", "Lo llamo ahora" y "Envío apoyo" cambiando color y estado | anotación por persona en la tabla `alert_acks` |
| `public.set_alert_escalation`: escribir la columna por su cuenta y aceptar de 1 a 240 | `public.set_alert_steps` |
| `private.presence_check`: la frase fija "No se sabe la causa" | `private.silent_cause_text` |
| `private.supervisor_idle_tick`: la primera respuesta escrita como "atendida" al buscar el motivo del aviso | `private.alert_hold` |
| `public.supervisors_status`: la primera respuesta escrita como "atendida" en la tarjeta Supervisores | `private.alert_hold` |
| `public.supervisor_file`: la primera respuesta escrita como "atendida" en "Sin atender ahora" y su lista | `private.alert_hold` |
| `public.sites_attention`: con el interruptor apagado, la primera respuesta escrita como "atendida" en Sitios | `private.alert_hold` |
| `public.supervisor_overview`: con el interruptor apagado, el último botón tocado y el último mensaje del guarda como regla de "por atender" | `private.alert_hold` |
| `private.alert_one_case`: el color del caso leído como su gravedad y como "nadie lo lleva" | el nivel propio de la alerta, y quién va de verdad según las coberturas del puesto (R17) |
| `lib/screens/sites/site_alerts_card.dart`: la misma regla del último botón, escrita otra vez en la app | `private.alert_hold`, que llega en la fila de la alerta |
| `lib/screens/sites/case_panel.dart`: el cálculo propio de "por decidir" | el grupo que manda el servidor |

Nada del historial se borra. La primera respuesta escrita queda solo como dato: quién respondió primero y en cuánto tiempo.

## Qué más cambia

**Funciones**
- `private.alert_notify`: al nacer, suena solo al primer paso y, si ahí nadie puede oír, sube.
- `private.alert_ring`: la repetición no le suena a quien tocó "Entendido"; un hecho nuevo les vuelve a sonar a todos y borra esas anotaciones.
- `public.alert_card`: la fila de la alerta lleva además si algo la frena, para que la app no lo calcule.
- `private.attend_alive`: no cambia; solo recibe permiso de ejecución, porque ahora la usa el estado único que leen todos los roles.
- `private.companies_alert_times_guard` y su disparador `trg_companies_alert_times_guard`: rechazan que alguien escriba los tiempos directo en la tabla, sin pasar por `public.set_alert_steps`.

**Datos**
- `companies`: `alert_step_sup_minutes` (8 de fábrica) y `alert_step_mon_minutes` (10 de fábrica). El primer tiempo de cada empresa sale de su escalado de hoy. El tiempo anterior queda como espejo para la app anterior.
- `alerts`: `monitor_at` y `step_at` (cuándo pasó a monitoreo y desde cuándo corre el paso), `hold_fails` (compromisos caídos), `call_confirmed_at` y `call_reason` (la llamada y su motivo).
- Restricciones `alerts_response_kind_check` (agrega los dos tipos de llamada) y `alerts_call_reason_check` (vacío o "sin_internet").
- Restricciones `companies_alert_step_sup_range` y `companies_alert_step_mon_range`: la tabla no admite menos de 1 ni más de 60. El mínimo de 5 para el administrador lo pone `public.set_alert_steps`; solo el súper admin baja hasta 1, para pruebas.
- Tabla `private.alert_acks`: quién tocó "Entendido" en qué alerta. No se lee desde la app.
- Las alertas abiertas que estaban calladas por un "Entendido" vuelven a su color, con una nota en el caso.

**Pantallas**
- `lib/screens/sites/call_confirm.dart` (nueva): por qué no reporta, cuánto esperar (15, 30, 45 o 60 min) y qué se acordó.
- `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/alert_attend.dart`: el botón de la llamada, la hora obligatoria en "Voy en camino" y la tarjeta que dice quién, por qué y hasta qué hora. El administrador ve esa misma tarjeta en `lib/screens/admin/alert_views.dart`.
- `lib/screens/admin/escalation_card.dart`: los dos tiempos y la frase "Si nadie responde, a usted le suena a los N minutos".

- Textos que daban por atendido lo que solo se vio: "En atención" pasa a "Vista, sin tomar"; "Atendida en 3 min por…" pasa a "Primera respuesta en 3 min: …"; en la ficha del supervisor, "Los atendió él" pasa a "Respondió primero". "Sin atender" se explica en la tarjeta y en la ficha.

**A quién le suena en los tableros.** No cambia. El aviso de supervisor sin actividad nace por falta de actividad, no por la alerta sin atender: les sigue sonando al propio supervisor, a monitoreo y al administrador. La alerta solo sale como motivo en el texto. Lo que se ve distinto es que los tableros cuentan más alertas sin atender que antes, porque antes escondían las que solo tenían un "ok".

**Versiones y orden de publicación.** No hay función de servidor. La migración funciona con la app anterior: sus botones ya hacen lo nuevo en la base, y un "voy" sin hora recibe la del paso en que va. El APK nuevo hace falta para los textos y el botón de la llamada. La fecha de la migración es posterior a la del PR 225, que entra antes.

**Quién lo abre y quién lo cierra**

| Qué | Lo abre | Lo cierra, y qué lo apaga si nadie lo cierra |
|---|---|---|
| "Entendido" de una persona | Esa persona | Un hecho nuevo en la alerta. No detiene la subida, así que olvidarlo no deja nada callado |
| Compromiso con hora | "Voy en camino", o mandar a alguien a cubrir | Llegar al sitio o resolver. Si no, la hora: `private.attend_tick` y `private.cover_arrival_tick` lo dan por caído |
| Espera por llamada | Supervisor, monitoreo o administrador | El teléfono vuelve a reportar. Si no, la hora elegida: `private.attend_tick` |
| Paso de la escalera | El reloj, cada minuto | Un compromiso, que la causa termine, o que una persona la resuelva |

**Fuera de este diseño**
- Confirmar por llamada en "Puesto sin guarda" y en "No ha iniciado su turno". Irá en otro PR y tiene que ampliar `public.alert_respond`, no abrir otra puerta.
- La espera por falta de internet no comprueba dónde está el guarda: se confía en quien llamó, por eso tiene hora, comentario obligatorio, nombre y una sola vez por alerta.
- La sirena que se repite en una roja se sigue deteniendo a las 24 horas, como hoy. La subida no: esa ya no tiene límite.
- Un aviso naranja que entra a un caso amarillo sin nadie que lo lleve queda en el historial y no suena ("El relevo no llegó" dentro de "No entregó el puesto"). No se arregla aquí: ese aviso tampoco se cierra cuando llega el relevo, así que hacerlo sonar sin corregir su cierre despertaría al administrador con el puesto ya cubierto. Abrir, juntar, subir y cerrar "El relevo no llegó" va completo en otro PR, con una sola dueña.
- `public.alert_arrive` sigue leyendo el tiempo anterior para el plazo de "en el sitio". Deuda anotada.

## Casos

| Caso | Tema | Qué tiene que pasar | Prueba |
|---|---|---|---|
| C201 | Calla solo su teléfono | Nace una roja: suena a los supervisores del sitio, no a monitoreo ni al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C202 | Calla solo su teléfono | Un supervisor toca "Entendido": sigue roja, nueva y sonando a los demás | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C203 | Calla solo su teléfono | A la repetición siguiente le suena al otro supervisor y ya no a quien tocó "Entendido" | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C204 | Calla solo su teléfono | "Lo llamo ahora" tampoco la frena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C205 | Calla solo su teléfono | "Envío apoyo" del administrador tampoco la frena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C206 | Calla solo su teléfono | Dos supervisores tocaron "Entendido" y nadie se comprometió: a los 8 min pasa a monitoreo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C207 | Calla solo su teléfono | Monitoreo manda "voy" (no sale de su zona de trabajo): vale como "la vi" y no frena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C208 | Calla solo su teléfono | Cada respuesta queda escrita en el caso con el nombre de quien la dio | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C209 | Calla solo su teléfono | El supervisor escribe "ya lo estoy viendo" en el chat: sube igual a su hora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C210 | Calla solo su teléfono | El guarda escribe en el chat: su mensaje no vuelve a empezar la cuenta | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C211 | Calla solo su teléfono | Un mensaje escrito en el SOS propio se sigue guardando y avisando como hasta hoy (regla del PR 229, que se conserva) | `supabase/tests/mensajes_del_sos_propio.sql` |
| C212 | Cómo sube | Nadie se compromete en 8 min: pasa a monitoreo, no al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C213 | Cómo sube | A los 9 min de monitoreo el administrador todavía no la oye | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C214 | Cómo sube | A los 10 min de monitoreo pasa al administrador y le suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C215 | Cómo sube | Ya con el administrador, la repetición les suena a los tres pasos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C216 | Cómo sube | El reloj pasa cada minuto: el atraso no se suma; al administrador le suena a los 18 min de nacida, no a los 20 | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C217 | Cómo sube | El reloj estuvo parado: monitoreo conserva su tiempo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C218 | Cómo sube | Una naranja espera el doble en cada paso | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C219 | Cómo sube | Una roja lleva 13 horas abierta sin compromiso: sigue subiendo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C220 | Cómo sube | Sitio sin supervisor: nace con monitoreo, no con el administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C221 | Cómo sube | Sin supervisor y con monitoreo sin teléfono ni página abierta: nace con el administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C222 | Cómo sube | El administrador pone 4 minutos: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C223 | Cómo sube | El administrador pone 61 minutos: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C224 | Cómo sube | El supervisor intenta cambiar los tiempos: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C225 | Cómo sube | Valores dentro del rango: aceptados y anotados en la bitácora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C226 | Cómo sube | La app anterior manda un valor fuera de rango por su función: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C227 | Cómo sube | Alguien escribe los tiempos directo en la tabla: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C228 | Cómo sube | Con 20 minutos configurados, sube a los 20 | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C229 | Cómo sube | La pantalla del administrador dice a los cuántos minutos le suena a él | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C230 | Compromiso | Un supervisor dice "voy" con hora: amarilla y callada para todos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C231 | Compromiso | Otro toca "Entendido" después: el compromiso sigue vigente | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C232 | Compromiso | Con el compromiso vigente no sube | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C233 | Compromiso | No llegó a su hora: vuelve a rojo y suena a supervisores y monitoreo, todavía no al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C234 | Compromiso | El caso dice qué pasó y cuánto tiempo le queda a monitoreo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C235 | Compromiso | Otro se compromete después de la caída: vuelve a quedar tomada y callada | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C236 | Compromiso | Segundo compromiso caído en la misma alerta: al administrador de una vez | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C237 | Compromiso | El guarda enviado toca "No puedo llegar": suena a supervisores y monitoreo, todavía no al administrador | `supabase/tests/quien_va_en_camino.sql` |
| C238 | Compromiso | Van dos y uno avisa que no llega: la alerta sigue amarilla con quien sigue en camino | `supabase/tests/quien_va_en_camino.sql` |
| C239 | Compromiso | Van dos y fallan los dos: es la segunda caída, le suena al administrador de una vez | `supabase/tests/quien_va_en_camino.sql` |
| C240 | Compromiso | El motivo de "No puedo llegar" queda a nombre de quien avisó y sale como mensaje nuevo | `supabase/tests/quien_va_en_camino.sql` |
| C241 | Compromiso | Quien iba deja de ir con el puesto cerrado: callada y sin contar caída | `supabase/tests/quien_va_en_camino.sql` |
| C242 | Compromiso | El puesto vuelve a pedir guarda y sigue vacío: roja a supervisores y monitoreo | `supabase/tests/quien_va_en_camino.sql` |
| C243 | Compromiso | Mandan a otro y tampoco puede: segunda caída, al administrador | `supabase/tests/quien_va_en_camino.sql` |
| C244 | Compromiso | El repaso de un sitio falla: los otros sitios suenan igual | `supabase/tests/quien_va_en_camino.sql` |
| C245 | Llamada | La alerta no es de presencia: la llamada no vale | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C246 | Llamada | El guarda contesta y está en el puesto: lo marca quien llamó (supervisor o monitoreo) y frena para todos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C247 | Llamada | Sin otro motivo, frena 15 minutos | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C248 | Llamada | El teléfono no reportó en ese tiempo: vuelve a rojo, suena y lo dice | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C249 | Llamada | Quieren confirmar por llamada otra vez en la misma alerta: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C250 | Sin internet | Antes de llamar, la alerta dice que no se sabe la causa | `supabase/tests/la_causa_termino.sql` |
| C251 | Sin internet | Sin comentario: no se guarda y la alerta sigue sonando | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C252 | Sin internet | Más de 60 minutos, una hora pasada o sin hora: no se guarda | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C253 | Sin internet | Guarda fuera del puesto, puesto vacío o pánico: el motivo no vale | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C254 | Sin internet | El propio guarda quiere marcarlo: rechazado | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C255 | Sin internet | Con motivo, tiempo y comentario: amarilla y callada para todos hasta la hora elegida | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C256 | Sin internet | Mientras se espera, la alerta no queda resuelta ni por decidir | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C257 | Sin internet | El caso guarda el comentario, por qué se espera y hasta qué hora | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C258 | Sin internet | Ya pasaron los dos tiempos de la escalera y la espera sigue vigente: no suena ni sube | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C259 | Sin internet | El teléfono vuelve antes de la hora: la causa termina sola | `supabase/tests/la_causa_termino.sql` |
| C260 | Sin internet | Llega la hora elegida y el teléfono ya había vuelto: no vuelve a rojo ni suena | `supabase/tests/la_causa_termino.sql` |
| C261 | Sin internet | Se cumple la hora sin señal: vuelve a rojo y suena a supervisores y monitoreo, no al administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C262 | Sin internet | Ese aviso dice el motivo y qué toca hacer | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C263 | Sin internet | Quieren esperar otra vez: rechazado, la llamada vale una vez por alerta | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C264 | Sin internet | Tras esa caída nadie se compromete: pasa al administrador al cumplirse el tiempo de monitoreo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C265 | Sin internet | Es monitoreo quien llama, y elige 60 minutos justos: vale | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C266 | Sin internet | El administrador abre la alerta en espera: lee quién llamó, por qué se espera y hasta qué hora | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C267 | Sin internet | El teléfono ya volvió: la tarjeta deja de decir que se espera | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C268 | Sin internet | La pantalla no deja confirmar sin motivo, ni sin comentario cuando es falta de internet | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C269 | Sin internet | Recorrido en pantalla: el supervisor lo marca y la alerta queda en espera | `auditoria/locales/pr226-sin-internet-confirmado.js` |
| C270 | Sin internet | Recorrido en pantalla: se cumple la hora, vuelve a rojo y ya no ofrece esperar | `auditoria/locales/pr226-sin-internet-confirmado.js` |
| C271 | Lo que no urge o no cambia | La naranja del guarda que ya tenía el administrador, con la roja del puesto encima: va en "Por decidir", no en "Urgente" | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C272 | Lo que no urge o no cambia | Una alerta pasada al administrador que sigue urgente no se tapa: roja, naranja o vencida van en actuar ya | `supabase/tests/que_urge_una_sola_regla.sql` |
| C273 | Lo que no urge o no cambia | Un pánico no sigue esta escalera | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C274 | Una regla, una dueña | Los relojes que suben y repiten preguntan a la única dueña de qué frena | `supabase/tests/una_regla_un_dueno.sql` |
| C275 | Una regla, una dueña | Una función nueva decide con "ya hubo una primera respuesta": la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C276 | Una regla, una dueña | Una función nueva sube una alerta por reloj sin pasar por la dueña: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C277 | Una regla, una dueña | Una función nueva cuenta compromisos caídos por su lado: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C278 | Una regla, una dueña | Una función nueva toca los "Entendido" por persona: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C279 | Una regla, una dueña | Una función nueva lee el tiempo anterior: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C280 | Una regla, una dueña | Aparece otra puerta para la llamada que confirma: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C281 | Tableros | El supervisor escribe "ok" en una roja: en la tarjeta Supervisores sigue sin atender | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C282 | Tableros | En la ficha del supervisor también sigue sin atender y sale en la lista; se conserva que él respondió primero | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C283 | Tableros | En el tablero de Sitios también sigue sin atender | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C284 | Tableros | El supervisor escribió "ok" y dejó de usar la app: el aviso de supervisor sin actividad nombra esa alerta como motivo | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C285 | Tableros | Ese aviso les suena a los mismos que antes: el propio supervisor, monitoreo y administrador | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C286 | Tableros | El supervisor se compromete con hora: deja de contar en todos los tableros | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C287 | Tableros | No llegó a su hora: vuelve a contar en todos los tableros | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C288 | Tableros | Un tablero deja de preguntarle a la dueña: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C289 | Tableros | La etiqueta de una alerta que alguien vio y nadie tomó dice "Vista, sin tomar" | `test/sos_teclado_y_caso_propio_test.dart` |
| C290 | Tableros | "Entendido" en una alerta del sitio con el interruptor apagado: sigue en la burbuja de por atender | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C291 | Tableros | Alguien se comprometió y otro tocó "Entendido" después, con el interruptor apagado: la fila sigue como comprometida | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C292 | Tableros | La ficha separa quién respondió primero de lo que sigue sin atender | `test/una_alerta_no_se_calla_gratis_test.dart` |
| C293 | Compromiso en un puesto | Alguien va en camino y a tiempo, y sale la roja de los 30 minutos del mismo puesto: el caso no vuelve a rojo, no cambia de título y no suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C294 | Compromiso en un puesto | Esa roja queda escrita en el historial del caso | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C295 | Compromiso en un puesto | Quien iba no llegó a su hora: el caso vuelve a rojo y suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C296 | Compromiso en un puesto | Alguien atiende una roja con hora y otro reloj repite el mismo hecho: tampoco suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C297 | Compromiso en un puesto | El puesto queda solo mientras alguien atendía algo menor: eso es peor, y sí suena | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C298 | Compromiso en un puesto | Nadie lo lleva y el hecho se agrava: el caso sube a rojo y suena, como siempre | `supabase/tests/una_alerta_no_se_calla_gratis.sql` |
| C299 | Compromiso en un puesto | La alerta dice "en camino", pero a quien iba le cancelaron el turno: ya no va nadie, así que la roja del puesto vacío sí suena | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
