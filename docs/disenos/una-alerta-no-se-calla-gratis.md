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

- **Un tipo es una fila**: nombre, color y, solo si los necesita, pasos propios. Sin pasos propios usa los de su color. Se busca en este orden: tipo en ese sitio, color en ese sitio, tipo, color.
- **"Guarda no responde"** queda como fila, sin nadie que la cree todavía: hoy ninguna función detecta ese hecho. Nace con la foto con alarma (contrato v2, sección 7).
- **"Sitio sin ningún guarda"** es el puesto vacío cuando tampoco queda nadie en los demás puestos del sitio. "Puesto sin guarda" queda para cuando otro guarda sigue ahí. Por ahora no tiene pasos propios y usa los de la roja; el PR de "Aplazar" le agrega 0/2/5 y no toca nada más. Así nadie despierta al administrador antes de que exista cómo aplazar.
- La fila lleva dos datos más: si solo la calma alguien que va a ese puesto (`needs_cover`), y hasta cuántos minutos vale una llamada que confirma (`call_max_min`: 60 en "Sin señales", 15 en las otras dos de presencia, vacío si no aplica).
- Una amarilla no tiene pasos: es un aviso para ver, no suena ni sube. Es lo que ya pasa hoy.
- **Referencia, con motor propio que no se toca:** pánico en turno 0/0/2; SOS fuera de turno con sitio 0/2/5 (en su propio PR); SOS sin sitio, monitoreo 0 y administración 5 (PR 225); SOS en ruta 0/0/0.

## Las tres reglas

1. **Suena por pasos.** Empieza en el primero que tenga a alguien que pueda oír; un paso sin nadie se salta. Al subir, a los de abajo les sigue sonando. Nunca baja de paso.
2. **Solo la calla una persona con nombre y hora**, una a la vez. Si llega la hora y no cumplió, avisa que no puede, pide una hora más tarde o deja de poder ir, vuelve a sonar y sube al siguiente. Si pidió más tiempo, el siguiente se entera y la alerta calla hasta la hora nueva. Cuando el hecho termina, termina todo.
3. **El administrador cambia los minutos por sitio**, entre el mínimo y el máximo que trae cada paso de la fila (5 a 60 en las normales; en "Guarda no responde" el mínimo es el de fábrica). Los del pánico, no.

Todo lo demás sale de ahí. "Entendido", "Lo llamo", "Envío apoyo", el "voy" de monitoreo y un texto no traen hora: callan solo el teléfono de quien los tocó, hasta que la alerta suba. Mandar a alguien a cubrir, "Voy en camino" y la llamada que confirma sí la traen. Al marcar "Llegué", la hora pasa a ser 15 minutos después, para resolver; otra llegada en el mismo paso no da 15 más. Si otra persona quiere ir, reemplaza a la primera ("Cambiar a quien va") y a esa le llega "Ya no vaya"; si llega más tarde que ella, es pedir más tiempo.

**Por qué no se puede callar sin fin.** Cada hora que no se cumple sube un paso y solo hay tres. El modelo (`docs/disenos/una-alerta-no-se-calla-gratis.modelo.py`) recorre todas las jugadas posibles: con todos de acuerdo en callarla, a administración le suena a más tardar en 2 h 44 min en una roja y 3 h 2 min en una naranja. Si se quita una regla, el modelo encuentra cómo callarla para siempre. El límite: usa 45 minutos para llegar; si la empresa pone más, el máximo crece igual.

## Función dueña de la regla

| Regla | La única que la decide |
|---|---|
| A quién y cuándo suena cada paso | `private.alert_alarm_plan` (ya existe; lee la tabla) |
| Qué calla una alerta | `private.alert_hold` |
| Quién se comprometió y hasta cuándo | `private.alert_commit` |
| Subir de paso y hacer sonar | `private.alert_climb` |
| Los minutos de un sitio | `public.set_site_alert_steps` |
| Si en el sitio queda algún guarda | `private.site_unguarded` (nueva; pregunta por cada puesto a `private.post_guards`) |

El reloj es uno: `private.alert_ladder_tick`, cada minuto. Para cada alerta abierta: si el compromiso no se cumplió, se lo dice a `private.alert_commit`; si le toca subir, a `private.alert_climb`; si es roja y nadie la lleva, la repite.

## Qué se borra

| Hoy decide por su cuenta | Queda en |
|---|---|
| `private.case_escalate_tick`, `private.attend_tick`, `private.alarm_repeat_tick` y sus tres tareas programadas | `private.alert_ladder_tick` |
| `private.alert_auto_escalate`, `private.alert_escalate_unreachable` | `private.alert_climb` |
| `private.alert_recipients`, `private.alert_ring_audience` | `private.alert_alarm_plan` |
| `private.alarm_repeats`, `private.case_left_alone`, `private.attend_applies` | `private.alert_hold` |
| `private.cover_alert_rows`, `private.cover_coming`, `private.cover_alert_tick` | `private.alert_commit` |
| `public.set_alert_escalation`: un tiempo por empresa | `public.set_site_alert_steps`. A la app anterior le contesta que se cambia en la ficha del sitio |

Se vacían de esa decisión y quedan con lo suyo: `private.cover_alert_sync`, `private.cover_arrival_tick`, `private.post_empty_check`, `private.presence_check`, `private.patrol_missed_alert`, `private.relief_coverage_notify`, `private.entry_alert_open`, `private.photo_request_outcome`, `private.supervisor_idle_tick` y `public.submit_incident_report`.

## Qué más cambia

- **Tablas.** `public.alert_rules`: columnas `needs_cover` y `call_max_min`, y las filas `roja`, `naranja` y `llegada_por_revisar`. `public.alert_alarm_steps`: pasos de esas filas; se quitan los de los tipos que usan los de su color. `public.site_alert_timing`: seguridad por fila. `public.alerts`: `alert_step` y `step_at` (en qué paso va y desde cuándo), `attend_how` y `attend_note` (cómo se comprometió y su motivo). `public.companies.alert_escalation_minutes` se queda sin lectores.
- **El hecho "sitio sin ningún guarda".** Un renglón más en `private.alert_kinds` (PR 237), `sitio_sin_guarda`: puesto vacío, le falta guarda, mismo título "Puesto sin guarda" para que la app instalada lo reconozca, y el detalle dice "No queda ningún guarda en el sitio". `private.post_empty_check`, que ya revisa cada puesto cada minuto, le pregunta a `private.site_unguarded` y, si la respuesta cambió, cambia el hecho con `private.alert_fact`, en los dos sentidos. Donde el 237 pregunta por `puesto_sin_guarda` directo, vale también este.
- **Columnas del compromiso.** `attend_*` guarda a la persona; `cover_event` y `cover_shift` dicen con qué cobertura va; el resto de `cover_*` queda como espejo para la app instalada y nadie más lo lee. Fuera del pánico solo las escribe `private.alert_commit`. Que el puesto ya tiene guarda lo dice `cause_ended_at` y no "cubierto". Cada acción queda además en el historial del caso.
- **Color.** `severity` ya no se pinta de amarillo cuando alguien va: el amarillo se calcula al mostrarla (`private.alert_color`) y el servidor lo manda siempre en `public.alert_card`, también con el motor nuevo apagado, para que la app instalada lo pinte igual. Subirlo o cambiar el hecho es solo de `private.alert_fact` (PR 237), que avisa a `private.alert_climb`. Dejan de escribirlo `private.alert_one_case`, `private.duty_end`, `private.cover_link`, `private.cover_arrived_apply`, `private.cover_release`, `private.fault_to_decide` y `private.post_guard_back`.
- **Preguntan a las dueñas:** `private.alert_notify`, `private.alert_ring`, `private.alert_status`, `private.alert_state`, `private.alert_overdue`, `private.cover_alerts`, `private.cover_fills_post`, `private.post_empty_case`, `public.site_cover_open`, `public.alert_contacts`, `private.alert_group`, `private.alert_return_case`, `private.alert_return_settle`, `public.alert_respond`, `public.alert_arrive`, `public.alert_reply`, `public.case_escalate`, `public.cover_cant_arrive`, `private.photo_request_guard_msg`, `private.shift_cover_do`, `public.supervisors_status`, `public.sites_attention`, `public.alert_catalog`.
- **Nueva para leer:** `public.site_alert_steps`, los minutos del sitio y de dónde salen.
- **Pantallas.** En la ficha del sitio, tarjeta "A quién le suena y cuándo", separada de la que ya existe ("Tiempos de alertas" dice cuándo se crea una alerta de presencia, y no cambia). `lib/screens/admin/escalation_card.dart` pierde ese tiempo y enlaza a la ficha. `lib/screens/sites/alert_attend.dart`, `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/call_confirm.dart`: quién va, hasta qué hora y por qué. Dejan de deducir quién va por su cuenta y usan lo que manda el servidor: `lib/screens/sites/alert_cover.dart`, `lib/screens/sites/case_panel.dart`, `lib/screens/sites/site_alerts_card.dart`, `lib/screens/admin/admin_data.dart`, `lib/screens/admin/alert_views.dart` y `lib/screens/admin/relief_contacts.dart`.

**Tiempos ya cambiados.** En la base real no hay ninguno (dos empresas, las dos con el de fábrica, y cero por sitio). Si al publicar alguna empresa lo tuviera distinto, se copia a cada uno de sus sitios como tiempo del supervisor (la mitad en las rojas, igual que hoy) y se anota en la bitácora.

**Mensajes**

| Quién | Cuándo | Qué lee |
|---|---|---|
| Quien toca "Entendido" | Al tocarlo | "Su teléfono ya no suena por esta alerta. A los demás les sigue sonando hasta que alguien diga a qué hora la atiende." |
| Quien se compromete | Al guardar | "Queda a su nombre hasta las 2:20. Si a esa hora no cumplió, vuelve a sonar y sube a monitoreo." |
| Quien pide más tiempo | Antes de guardar | "Se le avisará a monitoreo que ahora llega a las 2:40. Escriba por qué." |
| Quien dice "voy" en un puesto vacío | Al tocarlo | "Este puesto está sin guarda. Toque 'Voy a cubrir' o mande a alguien." |
| Quien recibe la subida | Al sonar | "[Persona A] dijo que llegaba a las 2:20 y no llegó. Le toca a monitoreo: mande a alguien o llame." |
| Administrador | En la ficha del sitio | "Roja: suena al supervisor de inmediato, a monitoreo a los 8 min y a usted a los 18." |
| Administrador | Pone 4 o 61 | "Este paso va de 5 a 60 minutos." (los números salen de la fila) |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Un tipo inventado, solo con su fila y sin pasos: suena al supervisor, sube a los 8 y a los 18, se calla con nombre y hora, vuelve a sonar si no cumple, y ninguna función de la base cambió | `supabase/tests/escalera_de_alertas.sql` |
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
| C25 | Una naranja pasa a roja: sigue en su paso y desde ahí cuentan los minutos de la roja. Si alguien la lleva, no suena | `supabase/tests/escalera_de_alertas.sql` |
| C26 | Llamada que confirma en "Sin señales": hasta 60 minutos y con comentario; sin comentario, con más, o en otro tipo donde no aplica, se rechaza | `supabase/tests/escalera_de_alertas.sql` |
| C27 | El teléfono vuelve a reportar antes de la hora: termina sola. Si se calla otra vez, empieza en el primer paso | `supabase/tests/la_causa_termino.sql` |
| C28 | El administrador cambia los minutos de un sitio: valen ahí y no en otro sitio de la empresa. Un tipo agregado después también los usa | `supabase/tests/escalera_de_alertas.sql` |
| C29 | Menos de 5 o más de 60, el supervisor, otra empresa, los del pánico, o escribir directo en la tabla: rechazado. Lo aceptado queda en la bitácora | `supabase/tests/escalera_de_alertas.sql` |
| C30 | La pantalla del sitio dice a los cuántos minutos le suena a cada uno y guarda el cambio | `test/escalera_de_alertas_test.dart` |
| C31 | El pánico, el SOS sin sitio y el SOS en ruta suenan igual que antes de este PR | `supabase/tests/escalera_de_alertas.sql` |
| C32 | Aparece una función que decide a quién o cuándo suena una alerta, que escribe el compromiso, que lo lee del espejo o que sube de paso sin ser la dueña: la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C33 | Dos personas se comprometen en el mismo instante, o una justo cuando el reloj la sube: queda una sola persona y un solo paso, sin trabarse | `supabase/tests/dos_conexiones/compromiso_a_la_vez.sh` |
| C34 | Al publicar: las que alguien llevaba siguen con su persona y su hora; las pintadas de amarillo recuperan su color; las demás quedan en el paso que les toca | `supabase/tests/escalera_de_alertas.sql` |
| C35 | Una empresa con otro tiempo antes de publicar: sus sitios lo conservan | `supabase/tests/escalera_de_alertas.sql` |
| C36 | La app anterior dice "voy" sin hora: recibe los minutos del paso en que va | `supabase/tests/escalera_de_alertas.sql` |
| C37 | Los tableros cuentan como sin atender lo mismo que sigue sonando | `supabase/tests/escalera_de_alertas.sql` |
| C39 | "Guarda no responde", creada por la prueba: suena a los 0, 2 y 5; el administrador puede alargarla y no acortarla | `supabase/tests/escalera_de_alertas.sql` |
| C40 | Dos puestos, uno vacío y otro con guarda: "Puesto sin guarda". Se va el segundo: las dos pasan a "Sitio sin ningún guarda", siguen en su paso y suenan 0/8/18. Llega alguien a uno: esa termina y la otra vuelve a "Puesto sin guarda" | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C41 | Sitio de un solo puesto y vacío: "Sitio sin ningún guarda". Un puesto que a esa hora no pide guarda no abre alerta, y un guarda sin señales sigue contando como presente mientras tenga el puesto | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C42 | Se le agregan a la fila "Sitio sin ningún guarda" los pasos 0/2/5: suena así, y ninguna función cambió | `supabase/tests/escalera_de_alertas.sql` |
| C38 | De punta a punta en pantalla: supervisor, monitoreo y administrador ven quién va, hasta qué hora y qué pasó | `e2e/simulacro.js` |

## Fuera de este diseño

- "Aplazar" (con los 0/2/5 de "sitio sin ningún guarda"), "guarda sin turno" y "supervisor que se va sin relevo": cada uno será una fila o un cambio de números cuando se construya. Quien aplaza también da nombre y hora.
- Detectar un hecho nuevo. La fila dice cómo suena; alguien tiene que crear la alerta. Ese detector se escribe una vez y no toca la escalera.
- Abrir, juntar y cerrar alertas de un mismo puesto, y el texto de "Por decidir": van en el PR siguiente. Mientras tanto, dos puestos vacíos del mismo sitio siguen siendo dos alertas, como hoy.
