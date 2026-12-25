# Diseño: una sola escalera para todas las alertas

PR 226. Reemplaza el diseño anterior de este archivo. Modelo de Isaac (25 dic 2026): se define el tipo de alerta, cómo escala y sus tiempos; suena primero al supervisor del sitio, luego a monitoreo y al final a administración; el administrador cambia los tiempos por sitio; un tipo nuevo se agrega en la base.

## Causa raíz

Nace en la base. Desde el 5 de diciembre existe la tabla de tipos, pasos y minutos (`alert_rules`, `alert_alarm_steps`, `site_alert_timing`), pero **nada que suene la lee**: solo un reloj de prueba. A quién le suena y cuándo lo deciden más de diez funciones, cada una con su lista. De esa causa salen todas las fallas que se venían arreglando una por una: un "Entendido" que calla a todos, un mensaje que detiene la subida, una roja que deja de subir a las 12 horas, un "voy" que se renueva sin fin, un mismo hecho que les suena a personas distintas según qué función lo vio, y un color que se pisa cuando alguien la atiende.

## La tabla

Minutos desde que nace la alerta, de fábrica:

| Fila | Supervisor del sitio | Monitoreo | Administración |
|---|---|---|---|
| Roja | 0 | 8 | 18 |
| Naranja | 0 | 16 | 36 |
| Guarda no responde | 0 | 2 | 5 |
| Sitio sin ningún guarda | 0 | 8 | 18 |
| Avisos de configuración | no | no | 0 |
| Supervisor sin actividad | no (habla de él) | 0 | 0 |
| Llegada por revisar | 0 | no | no |

- **Un tipo es una fila**: nombre, color y, solo si los necesita, pasos propios. Sin pasos propios usa los del color que la alerta tiene en ese momento. Se busca en este orden: tipo en ese sitio, tipo, color en ese sitio, color. Así, cambiar "Roja" en un sitio no toca a los tipos con pasos propios.
- **A quién le suena lo dice solo la fila de fábrica.** El sitio guarda minutos, nunca destinatarios.
- **"Guarda no responde"** queda como fila, sin nadie que la cree todavía: hoy ninguna función detecta ese hecho. Nace con la foto con alarma (contrato v2, sección 7).
- **"Sitio sin ningún guarda"** es el puesto vacío cuando tampoco queda nadie en los demás puestos del sitio. "Puesto sin guarda" queda para cuando otro guarda sigue ahí. Por ahora no tiene pasos propios y usa los de la roja; el PR de "Aplazar" le agrega 0/2/5 y no toca nada más. Así nadie despierta al administrador antes de que exista cómo aplazar.
- La fila lleva un dato más: hasta cuántos minutos vale una llamada que confirma (`call_max_min`: 60 en "Sin señales", 15 en las otras dos de presencia, vacío si no aplica).
- Si solo la calma alguien que va a ese puesto y si se puede decir "voy" ya lo contesta la tabla de hechos del PR 237 (`private.alert_kinds`). Este PR lo lee de ahí y no lo repite.
- **Agregar un tipo** son dos filas y ninguna función: el hecho en `private.alert_kinds` (nombre y qué significa) y su fila en `public.alert_rules` (color y, si los tiene, pasos).
- Una amarilla no tiene pasos: es un aviso para ver, no suena ni sube. Es lo que ya pasa hoy.
- **Referencia, con motor propio que no se toca:** pánico en turno 0/0/2; SOS fuera de turno con sitio 0/2/5 (en su propio PR); SOS sin sitio, monitoreo 0 y administración 5 (PR 225); SOS en ruta 0/0/0.

## Las tres reglas

1. **Suena por pasos.** Empieza en el primero que tenga a alguien que pueda oír; un paso sin nadie se salta. Al subir, a los de abajo les sigue sonando. **El paso al que llegó un problema no baja mientras el problema siga**, y los minutos cuentan desde que entró en ese paso.
2. **Solo la calla una persona con nombre y hora**, una a la vez. Si llega la hora y no cumplió, avisa que no puede, pide una hora más tarde o deja de poder ir, vuelve a sonar y sube al siguiente. Si pidió más tiempo, el siguiente se entera y la alerta calla hasta la hora nueva. En administración ya no hay siguiente: más tiempo es una hora como mucho y le vuelve a sonar.
3. **El administrador cambia los minutos por sitio**, entre el mínimo y el máximo que trae cada paso de la fila (5 a 60 en las normales; en "Guarda no responde" el mínimo es el de fábrica). Los del pánico, no.

Todo lo demás sale de ahí. "Entendido", "Lo llamo", "Envío apoyo", el "voy" de monitoreo y un texto no traen hora: callan solo el teléfono de quien los tocó, hasta que la alerta suba. Mandar a alguien a cubrir, "Voy en camino" y la llamada que confirma sí la traen. Al marcar "Llegué", la hora pasa a ser 15 minutos después, para resolver; otra llegada en el mismo paso no da 15 más. Si otra persona quiere ir, reemplaza a la primera ("Cambiar a quien va") y a esa le llega "Ya no vaya"; si llega más tarde que ella, es pedir más tiempo.

**Cuándo es el mismo problema.** Mismo hecho y mismo guarda, o mismo puesto si le falta guarda. Termina cuando la causa lleva 30 minutos seguidos sin estar (el tiempo que cada sitio ya tiene para que vuelva una alerta cerrada). Antes de eso, cerrarla con la causa viva, un teléfono que va y viene, un guarda que entra y sale o un cambio de "Puesto sin guarda" a "Sitio sin ningún guarda" la hacen seguir desde su paso. Si al volver ya le tocaba subir, sube un paso, y el siguiente cuenta desde que suena.

**Cuándo es un caso.** Recibe número y pasa a administración (`escalated`) al llegar al último paso, cuando alguien toca "Abrir caso" o cuando queda una falta por decidir. Un aviso que nace en su único paso no llegó a él: no es caso hasta que alguien lo abra, como hoy. Si la causa termina antes de ser caso, la alerta se cierra sola; **si ya es caso, lo cierra una persona**.

**Por qué no se puede callar sin fin.** Cada hora que no se cumple y cada cierre con la causa viva suben un paso, y solo hay tres. El modelo (`docs/disenos/una-alerta-no-se-calla-gratis.modelo.py`) recorre todas las jugadas: con todos de acuerdo en callarla, a administración le suena a más tardar en 3 h 42 min en una roja y 4 h en una naranja, y ya ahí nunca pasa más de 1 h 43 min sin volver a sonar. Si se quita una regla, el modelo encuentra cómo callarla para siempre. El límite: usa 45 minutos para llegar y 30 para volver; si la empresa pone más, el máximo crece igual. Hoy se permite hasta 8 horas para llegar, y la ficha del sitio lo avisa.

**El reloj es uno**, `private.alert_ladder_tick`, cada minuto. Para cada alerta abierta: si el compromiso no se cumplió, se lo dice a `private.alert_commit`; si le toca subir, a `private.alert_climb`; si es roja y nadie la lleva, la repite.

## Función dueña de la regla

| Regla | La única que la decide |
|---|---|
| A quién y cuándo suena cada paso | `private.alert_alarm_plan` (ya existe; lee la tabla) |
| Qué calla una alerta | `private.alert_hold` |
| Quién se comprometió y hasta cuándo | `private.alert_commit` |
| Subir de paso, hacer sonar y pasar a caso | `private.alert_climb` |
| Si es el mismo problema y en qué paso iba | `private.alert_problem` (nueva) |
| Los minutos de un sitio | `public.set_site_alert_steps` |
| Si en el sitio queda algún guarda | `private.site_unguarded` (nueva; pregunta por cada puesto a `private.post_guards`) |

## Qué se borra

| Hoy decide por su cuenta | Queda en |
|---|---|
| `private.case_escalate_tick`, `private.attend_tick`, `private.alarm_repeat_tick` y sus tres tareas programadas | `private.alert_ladder_tick` |
| `private.alert_auto_escalate`, `private.alert_escalate_unreachable` | `private.alert_climb` |
| `private.alert_recipients`, `private.alert_ring_audience` | `private.alert_alarm_plan` |
| `private.alarm_repeats`, `private.case_left_alone`, `private.attend_applies` | `private.alert_hold` |
| `private.cover_alert_rows`, `private.cover_coming`, `private.cover_alert_tick` | `private.alert_commit` |
| `private.cover_notify`: su lista de administradores y monitoreo | `private.alert_climb` |
| `private.alert_level` y el color guardado dentro del compromiso (`attend_orig_sev`) | `severity`, que ya no se pinta |
| `private.alert_once` y su columna en `private.alert_kinds` | Los pasos: una fila de un solo paso no sube ni se repite |
| `public.set_alert_escalation`: un tiempo por empresa | `public.set_site_alert_steps`. A la app anterior le contesta que se cambia en la ficha del sitio |

Se vacían de esa decisión y quedan con lo suyo: `private.cover_alert_sync`, `private.cover_arrival_tick`, `private.post_empty_check`, `private.presence_check`, `private.patrol_missed_alert`, `private.relief_coverage_notify`, `private.entry_alert_open`, `private.photo_request_outcome`, `private.supervisor_idle_tick`, `private.alert_cause_resume`, `private.alert_return_join` y `public.submit_incident_report`.

**"Dijo que cubría y no ha llegado"** deja de nacer ya subida. Si el puesto tiene una alerta abierta, es un compromiso que no se cumplió: sube esa. Si no tiene ninguna, nace como una roja más, en su primer paso.

**No son escalera** y siguen igual, en una lista cerrada con su razón que lee la prueba C32: lo que se le dice al guarda sobre lo suyo (rondas, fotos, relevo, su turno), lo que se le contesta a quien preguntó o mandó, y los avisos de algo que ya pasó (`private.cover_arrive_do`, `private.cover_end_without_site`, `public.case_reopen`).

## Qué más cambia

- **Tablas.** `public.alert_rules`: columna `call_max_min`, y las filas `roja`, `naranja` (que no salen en `public.alert_catalog`, no son tipos), `llegada_por_revisar`, `guarda_no_responde` y `sitio_sin_guarda`. En `private.alert_kinds`, "La llegada no cuadra" y "Llegó sin leer el QR" pasan de la regla `otro` a `llegada_por_revisar`. `public.alert_alarm_steps`: pasos de esas filas; se quitan los de los tipos que usan los de su color. `public.site_alert_timing`: seguridad por fila, y se ata al tipo y no al paso, para que un tipo sin pasos propios también pueda tener minutos en un sitio. `public.alerts`: `alert_step` y `step_at` (en qué paso va y desde cuándo), `attend_how` y `attend_note` (cómo se comprometió y su motivo). `public.companies.alert_escalation_minutes` se queda sin lectores.
- **El hecho "sitio sin ningún guarda".** Un renglón más en `private.alert_kinds` (PR 237), `sitio_sin_guarda`: puesto vacío, le falta guarda, mismo título "Puesto sin guarda" para que la app instalada lo reconozca, y el detalle dice "No queda ningún guarda en el sitio". `private.post_empty_check`, que ya revisa cada puesto cada minuto, le pregunta a `private.site_unguarded` y, si la respuesta cambió, cambia el hecho con `private.alert_fact`, en los dos sentidos. Donde el 237 pregunta directo por `puesto_sin_guarda`, se pregunta por la columna "Puesto vacío".
- **Columnas del compromiso.** `attend_*` guarda a la persona; `cover_event` y `cover_shift` dicen con qué cobertura va; el resto de `cover_*` queda como espejo para la app instalada y nadie más lo lee. Fuera del pánico solo las escribe `private.alert_commit`. `attend_state` gana el valor `cumplido`: quien iba ya está en el puesto. `private.alert_status` lo muestra como hoy "cubierto", y "falta decidir si fue falta" sigue saliendo de `review_pending`. `cause_ended_at` sigue siendo solo "volvió sola", de las de presencia. `private.cover_keep` deja de escribir en la alerta y se lo pide a la dueña. Cada acción queda además en el historial del caso.
- **Color.** `severity` ya no se pinta de amarillo cuando alguien va: el amarillo se calcula al mostrarla (`private.alert_color`) y el servidor lo manda siempre en `public.alert_card`, también con el motor nuevo apagado, para que la app instalada lo pinte igual. Subirlo o cambiar el hecho es solo de `private.alert_fact` (PR 237), que avisa a `private.alert_climb`. Dejan de escribirlo `private.alert_one_case`, `private.duty_end`, `private.cover_link`, `private.cover_arrived_apply`, `private.cover_release`, `private.fault_to_decide` y `private.post_guard_back`.
- **Siguen leyendo si es caso, sin cambiar:** `private.alert_owner`, `private.alert_becomes_case`, `private.alert_cause_over`, `private.alert_needs_person`, `private.post_case_filled` y `public.supervisor_overview`. Lo que cambia es que solo `private.alert_climb` lo escribe.
- **Preguntan a las dueñas:** `private.alert_notify`, `private.alert_ring`, `private.alert_status`, `private.alert_state`, `private.alert_overdue`, `private.cover_alerts`, `private.cover_fills_post`, `private.post_empty_case`, `public.site_cover_open`, `public.alert_contacts`, `private.alert_group`, `private.alert_return_case`, `private.alert_return_settle`, `public.alert_respond`, `public.alert_arrive`, `public.alert_reply`, `public.case_escalate`, `public.cover_cant_arrive`, `private.photo_request_guard_msg`, `private.shift_cover_do`, `public.supervisors_status`, `public.sites_attention`, `public.alert_catalog`.
- **Nueva para leer:** `public.site_alert_steps`, los minutos del sitio y de dónde salen.
- **Pantallas.** En la ficha del sitio, tarjeta "A quién le suena y cuándo", tipo por tipo, con "todas las rojas" y "todas las naranjas" arriba (dice cuáles no cambian por tener pasos propios), separada de la que ya existe ("Tiempos de alertas" dice cuándo se crea una alerta de presencia, y no cambia). `lib/screens/admin/escalation_card.dart` pierde ese tiempo y enlaza a la ficha. `lib/screens/sites/alert_attend.dart`, `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/call_confirm.dart`: quién va, hasta qué hora y por qué. Dejan de deducir quién va por su cuenta y usan lo que manda el servidor: `lib/screens/sites/alert_cover.dart`, `lib/screens/sites/case_panel.dart`, `lib/screens/sites/site_alerts_card.dart`, `lib/screens/admin/admin_data.dart`, `lib/screens/admin/alert_views.dart` y `lib/screens/admin/relief_contacts.dart`.

**Tiempos ya cambiados.** En la base real no hay ninguno (dos empresas, las dos con el de fábrica, y cero por sitio). Si al publicar alguna empresa lo tuviera distinto, se copia a cada uno de sus sitios como tiempo del supervisor (la mitad en las rojas, igual que hoy) y se anota en la bitácora.

**Choques con lo que ya estaba escrito**

| Estaba | Queda |
|---|---|
| Lo que ya subió al administrador lo cierra una persona (`docs/alertas-y-panico.md`) | Igual. Cambia cuándo sube: antes a la vez que a monitoreo, ahora en el último paso |
| Nace un caso al llegar al último paso, con falta por decidir o al tocar "Abrir caso" (contrato v2, sección 8) | Igual |
| "Puesto sin guarda" cerrada con el puesto vacío vuelve a los 30 minutos (Isaac, 23 dic) | Vuelve igual, y ahora en el paso siguiente. **Isaac lo ve antes de fusionar** |
| Quien iba no llega la primera vez: el administrador espera 10 minutos (Isaac, 24 dic) | Solo si iba con el supervisor. Si ya iba con monitoreo, le suena de una vez. **Isaac lo ve antes de fusionar** |
| La llamada que confirma vale una vez (N9) | Se puede repetir, pero cada vez sube |

**Mensajes**

| Quién | Cuándo | Qué lee |
|---|---|---|
| Quien toca "Entendido" | Al tocarlo | "Su teléfono ya no suena por esta alerta. A los demás les sigue sonando hasta que alguien diga a qué hora la atiende." |
| Quien se compromete | Al guardar | "Queda a su nombre hasta las 2:20. Si a esa hora no cumplió, vuelve a sonar y sube a monitoreo." |
| Quien pide más tiempo | Antes de guardar | "Se le avisará a monitoreo que ahora llega a las 2:40. Escriba por qué." |
| Quien dice "voy" en un puesto vacío | Al tocarlo | "Este puesto está sin guarda. Toque 'Voy a cubrir' o mande a alguien." |
| Quien recibe la subida | Al sonar | "[Persona A] dijo que llegaba a las 2:20 y no llegó. Le toca a monitoreo: mande a alguien o llame." |
| Quien la cierra con la causa viva | Antes de cerrar | "El puesto sigue sin guarda. Si la cierra, vuelve a sonar a los 30 minutos y le toca a monitoreo." |
| Administrador | Pide más tiempo | "Le volverá a sonar a las 3:10. Lo más que puede esperar es una hora." |
| Administrador | En la ficha del sitio | "Roja: suena al supervisor de inmediato, a monitoreo a los 8 min y a usted a los 18." |
| Administrador | Pone 4 o 61 | "Este paso va de 5 a 60 minutos." (los números salen de la fila) |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Un tipo inventado, con sus dos filas y sin pasos: suena al supervisor, sube a los 8 y a los 18, se calla con nombre y hora, vuelve a sonar si no cumple, y ninguna función de la base cambió | `supabase/tests/escalera_de_alertas.sql` |
| C2 | Ese tipo inventado sale en la lista y en el expediente con su nombre y su color | `test/escalera_de_alertas_test.dart` |
| C3 | El tipo inventado con pasos propios usa los suyos y no los de su color | `supabase/tests/escalera_de_alertas.sql` |
| C4 | Cada tipo que existe hoy tiene su fila, y sus pasos dan los minutos de la tabla de este diseño | `supabase/tests/escalera_de_alertas.sql` |
| C5 | Roja que nadie toma: supervisor a los 0, monitoreo a los 8, administración a los 18 | `supabase/tests/escalera_de_alertas.sql` |
| C6 | Naranja que nadie toma: 0, 16 y 36 | `supabase/tests/escalera_de_alertas.sql` |
| C7 | Una amarilla no suena ni sube | `supabase/tests/escalera_de_alertas.sql` |
| C8 | Sin supervisor asignado: suena a monitoreo desde el minuto 0 | `supabase/tests/escalera_de_alertas.sql` |
| C9 | Supervisor asignado sin teléfono ni página abierta: suena a monitoreo desde el minuto 0. Si monitoreo tampoco oye, a administración | `supabase/tests/escalera_de_alertas.sql` |
| C10 | Nadie puede oír: sigue abierta, el caso lo dice una vez y suena cuando alguien se conecta | `supabase/tests/escalera_de_alertas.sql` |
| C11 | El reloj pasó tarde: el atraso de un paso no se suma al siguiente | `supabase/tests/escalera_de_alertas.sql` |
| C12 | Roja con 13 horas abierta: sigue subiendo | `supabase/tests/escalera_de_alertas.sql` |
| C13 | "Entendido", "Lo llamo", "Envío apoyo", el "voy" de monitoreo y un texto: callan solo ese teléfono y la alerta sube a su hora | `supabase/tests/escalera_de_alertas.sql` |
| C14 | "Voy en camino" con hora: no suena ni sube para nadie hasta esa hora | `supabase/tests/escalera_de_alertas.sql` |
| C15 | Llegó la hora y no cumplió, con la alerta en el supervisor: suena a supervisor y monitoreo, y a administración 10 minutos después | `supabase/tests/escalera_de_alertas.sql` |
| C16 | No cumplió y la alerta ya iba con monitoreo: suena a administración de una vez | `supabase/tests/escalera_de_alertas.sql` |
| C17 | "No puedo llegar": lo mismo que no cumplir, con el motivo | `supabase/tests/quien_va_en_camino.sql` |
| C18 | Pide una hora más tarde: sube, suena una vez al siguiente y calla hasta la hora nueva. Adelantarla no suena | `supabase/tests/escalera_de_alertas.sql` |
| C19 | Otra persona lo reemplaza: queda ella, al primero le llega "Ya no vaya". Si llega antes no suena; si llega después, sube | `supabase/tests/quien_va_en_camino.sql` |
| C20 | A quien iba lo desactivan, le quitan el sitio o le cancelan el turno: al minuto vuelve a sonar y sube, y a él le llega el porqué | `supabase/tests/quien_va_en_camino.sql` |
| C21 | Llegó y a los 15 minutos sigue sin resolver: vuelve a sonar y sube. Que llegue otra persona no da 15 más | `supabase/tests/escalera_de_alertas.sql` |
| C22 | "Voy en camino" en un puesto vacío: se rechaza y dice qué tocar | `supabase/tests/escalera_de_alertas.sql` |
| C23 | Alguien atendía "El relevo no llegó" y el puesto queda vacío: suena de una vez; ese "voy" ya no la calla | `supabase/tests/escalera_de_alertas.sql` |
| C24 | Alguien va a cubrir a tiempo y otro reloj repite que el puesto sigue vacío: no suena ni abre otra alerta | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C25 | Una naranja pasa a roja: sigue en su paso, con los minutos de la roja contados desde que entró en él. Si alguien la lleva, no suena | `supabase/tests/escalera_de_alertas.sql` |
| C26 | Llamada que confirma en "Sin señales": hasta 60 minutos y con comentario; sin comentario, con más, o en otro tipo donde no aplica, se rechaza | `supabase/tests/escalera_de_alertas.sql` |
| C27 | El teléfono vuelve antes de ser caso: se cierra sola. Si se calla otra vez antes de 30 minutos, sigue en su paso; después, empieza en el primero | `supabase/tests/la_causa_termino.sql` |
| C28 | El administrador cambia los minutos de un sitio: valen ahí y no en otro sitio de la empresa. Un tipo agregado después también los usa | `supabase/tests/escalera_de_alertas.sql` |
| C29 | Menos de 5 o más de 60, el supervisor, otra empresa, los del pánico, o escribir directo en la tabla: rechazado. Lo aceptado queda en la bitácora | `supabase/tests/escalera_de_alertas.sql` |
| C30 | La pantalla del sitio dice a los cuántos minutos le suena a cada uno y guarda el cambio | `test/escalera_de_alertas_test.dart` |
| C31 | El pánico, el SOS sin sitio y el SOS en ruta suenan igual que antes de este PR | `supabase/tests/escalera_de_alertas.sql` |
| C32 | Aparece una función que manda un aviso y no es la dueña ni está en la lista cerrada, que escribe el compromiso o `escalated`, o que lee el espejo: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C33 | Dos personas se comprometen en el mismo instante, o una justo cuando el reloj la sube: queda una sola persona y un solo paso, sin trabarse | `supabase/tests/dos_conexiones/compromiso_a_la_vez.sh` |
| C34 | Al publicar: las que alguien llevaba siguen con su persona y su hora; las pintadas de amarillo recuperan su color; las demás quedan en el paso que les toca | `supabase/tests/escalera_de_alertas.sql` |
| C35 | Una empresa con otro tiempo antes de publicar: sus sitios lo conservan | `supabase/tests/escalera_de_alertas.sql` |
| C36 | La app anterior dice "voy" sin hora: recibe los minutos del paso en que va | `supabase/tests/escalera_de_alertas.sql` |
| C37 | Los tableros cuentan como sin atender lo mismo que sigue sonando | `supabase/tests/escalera_de_alertas.sql` |
| C39 | "Guarda no responde", creada por la prueba: suena a los 0, 2 y 5; el administrador puede alargarla y no acortarla | `supabase/tests/escalera_de_alertas.sql` |
| C40 | Dos puestos, uno vacío y otro con guarda: "Puesto sin guarda". Se va el segundo: las dos pasan a "Sitio sin ningún guarda", siguen en su paso y con su cuenta, y suenan 0/8/18. Llega alguien a uno: esa termina y la otra vuelve a "Puesto sin guarda" | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C41 | Sitio de un solo puesto y vacío: "Sitio sin ningún guarda". Un puesto que a esa hora no pide guarda no abre alerta, y un guarda sin señales sigue contando como presente mientras tenga el puesto | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C42 | Se le agregan a la fila "Sitio sin ningún guarda" los pasos 0/2/5: suena así, y ninguna función cambió | `supabase/tests/escalera_de_alertas.sql` |
| C43 | El administrador cambia "todas las rojas" y "todas las naranjas" de un sitio: "Guarda no responde", "Supervisor sin actividad" y los avisos de configuración suenan a los mismos y a la misma hora | `supabase/tests/escalera_de_alertas.sql` |
| C44 | El supervisor cierra una roja con el puesto vacío: vuelve a los 30 minutos y le suena a monitoreo; si la cierran otra vez, a administración | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C45 | Un teléfono que reporta un momento cada 15 minutos, y un guarda que entra y sale del puesto: la alerta llega a monitoreo y a administración | `supabase/tests/la_causa_termino.sql` |
| C46 | Ya en administración, piden más tiempo: vuelve a sonarle, y más de 60 minutos se rechaza | `supabase/tests/escalera_de_alertas.sql` |
| C47 | Con el supervisor y con monitoreo no hay número de caso ni sale como "En manos del administrador"; al llegar a administración, sí. Sin supervisor ni monitoreo que oigan, nace caso. Un aviso de configuración, no | `supabase/tests/escalera_de_alertas.sql` |
| C48 | La causa termina siendo ya caso: deja de contarse como vacío, pero sigue abierto hasta que una persona lo cierre | `supabase/tests/la_causa_termino.sql` |
| C49 | Quien iba a cubrir está en el puesto: sale "Cubierto", no "volvió sola", y si hubo ausencia queda por decidir con su número | `supabase/tests/quien_va_en_camino.sql` |
| C50 | Dijo que cubría y no llegó, sin otra alerta del puesto: nace roja en el primer paso. Con otra: sube esa y no nace una segunda | `supabase/tests/quien_va_en_camino.sql` |
| C51 | Llegada por revisar: le suena solo al supervisor, y si no la mira no sube | `supabase/tests/escalera_de_alertas.sql` |
| C38 | De punta a punta en pantalla: supervisor, monitoreo y administrador ven quién va, hasta qué hora y qué pasó | `e2e/simulacro.js` |

## Fuera de este diseño

- "Aplazar" (con los 0/2/5 de "sitio sin ningún guarda"), "guarda sin turno" y "supervisor que se va sin relevo": cada uno será una fila o un cambio de números cuando se construya. Quien aplaza también da nombre y hora.
- Detectar un hecho nuevo. La fila dice cómo suena; alguien tiene que crear la alerta. Ese detector se escribe una vez y no toca la escalera.
- Abrir, juntar y cerrar alertas de un mismo puesto, y el texto de "Por decidir": van en el PR siguiente. Mientras tanto, dos puestos vacíos del mismo sitio siguen siendo dos alertas, como hoy.
