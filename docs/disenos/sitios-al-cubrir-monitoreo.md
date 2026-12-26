# Diseño: quien cubre monitoreo ve los sitios de toda la empresa

Confirmado en una base local con las migraciones publicadas. Empresa con tres sitios (Uno, Dos y Tres); el supervisor solo lleva Uno y hay una alerta en Dos. Monitoreo ve los tres sitios. El supervisor que cubre monitoreo recibe la alerta de Dos, pero su lista dice "Sitios (1)" y solo trae Uno.

Isaac dijo que sí el 25 de diciembre: quien cubre ve todos los sitios activos **mientras cubre**, sin las visitas de los ajenos, y al terminar solo los suyos.

"Sitio ajeno" es aquí el que no tiene asignado. "Relevo" es el permiso de 12 horas que da el código.

## Causa raíz
Con qué papel mira una persona un sitio (como encargada o como monitoreo) no tiene una sola función que lo conteste. Varias lo deciden por el **rol de la cuenta**, y quien cubre conserva su rol de supervisor. Nace en la base y la app lo repite.

Medido en base local, sobre un sitio ajeno:

| Dónde | Operador de monitoreo | Quien cubre |
|---|---|---|
| Lista de sitios (`public.supervisor_overview`) | lo ve | no sale |
| Cuenta de alertas (`public.my_alert_counts`) | la cuenta | 0 |
| Novedades del guarda (`private.novelty_can_see`) | las ve | rechazado, y con la lista completa saldría un "0" falso |
| "Abrir caso (darle número)" (`public.alert_case_open`) | se abre | rechazado |
| Pantallas: abrir la ficha, "Visto", "Voy a cubrir" en persona, "Voy en camino", "Llegué" | la hoja y los botones de monitoreo | los de supervisor, que la base rechaza |

De la misma familia: el relevo sigue vigente al salir de la pantalla o reiniciar el teléfono, pero la app no se lo pregunta a nadie, así que no deja volver ni terminarlo sin otro código, que es de un solo uso.

## Función dueña de la regla
- Con qué papel mira esta persona este sitio: `private.site_role`
- Qué sitios salen en la lista y si cada uno es de los suyos: `public.supervisor_overview`
- Con qué papel atiende esta persona esta alerta: `public.alert_view_role`
- Si puede actuar en un caso, también darle número: `private.case_can_act` (ya existe, no se toca)
- En qué va su relevo de monitoreo: `public.monitor_relief_state`

## Cómo decide
**`private.site_role(sitio)`** es el texto que hoy tiene `private.cover_sender`, sin cambiar la regla:
- `manager`: su administrador, el súper admin o el supervisor que lo tiene asignado (`private.photo_manages_site`).
- `monitor`: no es de los suyos, pero hace de monitoreo en esa empresa (`private.monitor_company`: operador, o supervisor con relevo sin terminar ni vencer) y el módulo Monitoreo está encendido (`private.module_on`).
- vacío: no lo ve.

Quien cubre y además lleva el sitio es `manager`: en lo suyo no pierde nada.

**`public.supervisor_overview`** entrega los `manager` (como hoy, con propuestas y apagados) y los `monitor` que estén activos y aprobados. Suma un dato por sitio, `mine`: verdadero si es `manager`. Las visitas dentro (`inside`) van solo en los suyos. El papel con que cuenta las alertas sale de la misma respuesta. Antes de preguntar sitio por sitio se queda con los de la empresa de la persona (el súper admin, con todos).

**`public.alert_view_role(alerta)`** es un dato más de la alerta, como los que ya le dicen a la app si solo la cierra el administrador. Contesta `admin`, `supervisor` o `monitor`. Al supervisor, en un sitio ajeno, le contesta `monitor`; en los suyos y en un SOS en ruta, `supervisor`.

**`public.monitor_relief_state()`** mira el último relevo de quien pregunta y contesta uno de estos, con su hora de término:

| Contesta | Cuándo |
|---|---|
| `vigente` | sin terminar, sin vencer y con el módulo encendido |
| `vencio` | pasó su hora sin que nadie lo terminara |
| `terminado` | alguien tocó "Terminar relevo", en este teléfono o en otro |
| `modulo_apagado` | sigue abierto, pero la empresa ya no tiene Monitoreo |
| `ninguno` | nunca cubrió, o terminó o venció hace más de 12 horas |

La app no vuelve a mirar el rol ni adivina por el texto de un error.

## Qué ve quien cubre
**Pantalla "Cubriendo monitoreo":** todos los sitios. Un sitio suyo abre la ficha; uno ajeno, la hoja corta de monitoreo.

**Inicio del supervisor, con el relevo `vigente`** (después de "atrás" o de reabrir la app): una franja arriba con "Volver a monitoreo" y "Terminar relevo", sin código. Debajo, primero sus sitios y después "Los demás sitios de la empresa". La pestaña Alertas se titula "Alertas de todos los sitios" y su número suma todos: lista y número salen del mismo conjunto. Sin relevo vigente, Inicio queda como hoy.

**Abrir un sitio** pasa siempre por una sola función, desde la lista, una alerta o un aviso del teléfono. Si todavía no tiene la lista, la pide y espera; nunca supone. Si no la consigue, lo dice y ofrece reintentar. Si el sitio no viene en la lista, dice que ya no lo tiene a cargo.

## Qué se borra
- En `public.supervisor_overview` y `private.novelty_can_see`: las preguntas por el rol.
- En `public.alert_case_open`: su propia lista de quién puede; queda una pregunta a `private.case_can_act`, la misma de atender, cerrar y pasar un caso.
- `private.counts_role`: otra copia de la pregunta. Solo la usaba `public.supervisor_overview`.
- En `private.can_see_rounds` y `private.cover_sender`: su copia de la regla. Quedan en una pregunta a `private.site_role`. `private.cover_sender` conserva su nombre porque es la dueña de quién manda a cubrir.
- En `lib/screens/monitor/monitor_home.dart`: las dos preguntas por el rol.
- En `lib/screens/supervisor/shift_cover.dart`: leer el rol de la cuenta para ofrecer "Yo".

## Qué más cambia
- `public.my_alert_counts`: suma los sitios que la persona mira como monitoreo; los propios y el SOS en ruta se cuentan una sola vez.
- `lib/screens/sites/case_panel.dart`, `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/site_alerts_card.dart`: los botones salen de `public.alert_view_role` y no del rol de la cuenta. En una alerta ajena, quien cubre ve "Mandar a alguien" en vez de cubrir en persona, y no ve "Voy en camino" ni "Llegué".
- `lib/screens/supervisor/site_board.dart`: "Visto", "Revisar hora", "Cubrir turno" y decidir qué novedad ve el cliente, solo en los suyos. "Marcar llegada" y convertir una novedad en incidente siguen en todos, porque la base se lo permite a monitoreo.
- `lib/screens/sites/site_open.dart`: archivo nuevo con la función única para abrir un sitio. La hoja corta de monitoreo se muda aquí.
- `lib/screens/supervisor/supervisor_home.dart`: la franja, los dos grupos, y abrir sitios (lista, alertas y avisos del teléfono) por la función única. Las propuestas y el historial de visitas usan solo los suyos.
- `lib/screens/monitor/monitor_home.dart`: pregunta `public.monitor_relief_state` antes que lo demás. Si no es `vigente`, detiene el latido y enseña su mensaje, en vez de "Sin conexión".
- `supabase/tests/una_regla_un_dueno.sql`: ver C16. Su punto R16 pide hoy el texto viejo de `private.can_see_rounds`; pasa a pedir que solo le pregunte a la dueña.
- `supabase/tests/nucleo_alertas_paso_2.sql` y `supabase/tests/tanda1_novedades_telefonos_caso_unico.sql`: sus empresas de prueba tienen un operador de monitoreo con el módulo apagado. Se les enciende; con eso pasan enteras sin tocar nada más (comprobado).
- `supabase/tests/hecho_antes_y_despues.sql`: se vuelve a guardar con su guion. Los únicos renglones distintos deben ser los de `public.supervisor_overview`, por `mine`.
- `docs/supervisor-y-monitoreo.md` y `docs/mapa-de-pantallas.md`: qué ve quien cubre.

`private.site_role` nace sin permiso para nadie de afuera. Las dos funciones `public` nuevas, solo para quien tiene la sesión abierta; `public.monitor_relief_state` no recibe a quién mirar: contesta solo por quien pregunta.

## Las demás funciones que miran el rol o el monitoreo
Lista sacada de la base, no de memoria: toda función que nombra el rol `monitoreo` o pregunta por `private.monitor_company`.

| Función | Por qué no cambia |
|---|---|
| `private.case_can_act`, `public.alert_respond`, `public.case_files`, `public.alert_guard_name` | Ya aceptan a quien cubre, en cualquier sitio de la empresa |
| `public.mark_arrival`, `public.site_guard_presence`, `public.shift_entry_scans`, `private.photo_requester_kind`, `private.can_view_incident_photo` | Igual. No miran el módulo, y contestan lo mismo al operador y a quien cubre |
| `private.can_view_person` | Decide por la persona, no por el sitio, y ya mira el módulo |
| `public.supervisors_status`, `public.supervisor_file`, `public.monitor_status`, `public.monitor_beat`, `public.monitor_start`, `public.monitor_end`, `public.monitor_code_create`, `private.monitor_actor_company`, `private.module_require`, `public.my_modules`, `public.alert_engine_on` | Son de la empresa o del turno de monitoreo, no de un sitio |
| `public.monitor_code_redeem`, `public.monitor_cover_end` | Empiezan y terminan el relevo: solo un supervisor lo tiene |
| `private.alert_actor_role`, `private.alert_case_sync`, `private.relief_decision_to_case`, `private.photo_asker` | Solo escriben en el historial con qué cuenta se actuó; quien cubre es supervisor |
| `private.alert_alarm_plan`, `private.alert_auto_escalate`, `private.alert_ring_audience`, `private.attend_tick`, `private.cover_notify`, `private.cover_arrive_do`, `private.supervisor_idle_tick`, `private.monitor_gap_tick`, `public.web_listen` | Deciden a quién le suena. Este PR no lo cambia; es del PR 226 |
| `private.panic_audience`, `private.panic_help_tick`, `private.panic_helper_role`, `public.panic_monitor_ids` | Pánico. La última y `private.panic_helper_role` ya cuentan a quien cubre |
| `private.alert_counts` | Recibe el papel ya decidido |
| `public.company_push_status`, `public.report_phone_setup`, `public.guard_context`, `public.set_company_module`, `public.set_monitoring` | Hablan de teléfonos, contactos o configuración |

Y las que solo aceptan al encargado del sitio (`public.alert_arrive`, `public.mark_late_seen`, `private.novelty_can_manage`, la ficha, las rondas y la configuración) rechazan igual al operador y a quien cubre: es la regla de monitoreo. Por eso la app no les pone el botón.

## Orden con el PR 224
Su diseño también cambia `public.supervisor_overview`: le suma `uncovered` y vuelve a guardar `supabase/tests/hecho_antes_y_despues.sql`. Su paso 1, el que está abierto, no la toca. **Este va primero.** El paso del 224 que la cambie parte del texto publicado aquí. Si parte de uno anterior y borra `mine`, caen C1 y C16. Si fuera al revés y el 224 se publicara antes, este se rehace sobre su texto, y si perdiera `uncovered` caería el caso 240 de su diseño. El PR 226 solo la lee.

## Mensajes
| Cuándo | Quién | Qué se lee |
|---|---|---|
| Entra a cubrir | Supervisor | "Sitios (3)" y debajo "Mientras cubre ve todos los sitios de la empresa. Al terminar el relevo vuelve a ver solo los suyos." |
| Está en Inicio con el relevo vigente | Supervisor que cubre | "Está cubriendo monitoreo hasta las 8:00 PM. Le tocan las alertas de todos los sitios." Botones "Volver a monitoreo" y "Terminar relevo" |
| Grupos de Inicio | Supervisor que cubre | "Sus sitios" y "Los demás sitios de la empresa". Si no lleva ninguno: "No tiene sitios asignados. Mientras cubre ve los de toda la empresa." |
| Toca "Terminar relevo" | Supervisor que cubre | "¿Terminar el relevo? Dejará de ver los demás sitios y sus alertas. Para volver a cubrir necesitará otro código." Botones "Seguir cubriendo" y "Terminar" |
| No se pudo terminar | Supervisor que cubre | "No se pudo terminar el relevo: sigue cubriendo. Revise su conexión y tóquelo otra vez." |
| Toca un sitio ajeno | Supervisor que cubre | "Este sitio no es de los suyos. Puede pedir una foto o tocar el nombre del guarda para llamarlo. La ficha la abren su supervisor y el administrador." |
| Lo mismo con el módulo Fotos apagado | Supervisor que cubre | "Este sitio no es de los suyos. Toque el nombre del guarda para llamarlo. La ficha la abren su supervisor y el administrador." Sin los botones de fotos |
| Vence con la pantalla abierta | Supervisor que cubría | "Su relevo de monitoreo venció a las 8:00 PM. Ya solo ve sus sitios. Para seguir cubriendo, pida otro código a monitoreo o al administrador." Botón "Volver a mis sitios" |
| Lo terminaron en otro teléfono | Supervisor que cubría | "Su relevo de monitoreo ya se terminó. Ya solo ve sus sitios. Para volver a cubrir, pida otro código." Botón "Volver a mis sitios" |
| Apagan el módulo mientras cubre | Supervisor que cubría | "Su empresa ya no tiene activo Monitoreo. Ya solo ve sus sitios. Si cree que es un error, llame al administrador." Botón "Volver a mis sitios"; "Terminar relevo" no sale, porque la base lo rechaza |
| Reabre la app y el relevo venció mientras tanto | Supervisor que cubría | En Inicio, durante las 12 horas siguientes: "Su relevo de monitoreo venció a las 8:00 PM. Ya solo ve sus sitios." |
| Se cae la conexión | Supervisor que cubre | El aviso de hoy, "sin actualizar desde…". No se le dice que terminó |
| Toca un aviso y la lista no carga | Supervisor | "No se pudo abrir el sitio. Revise su conexión." Botón "Reintentar" |
| Toca un aviso viejo de un sitio que ya no ve | Supervisor | "Ya no tiene este sitio a cargo. Si necesita algo, llame a la administración." |

Monitoreo, administrador y súper admin no leen nada distinto. Las horas salen en el formato de la empresa.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Empieza a cubrir: ve los tres sitios; Uno sale como suyo, Dos y Tres no | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C2 | Termina el relevo: la siguiente carga trae solo Uno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C3 | Le vence el relevo sin tocar nada: la siguiente carga trae solo Uno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C4 | Código inválido, vencido o ya usado: no empieza a cubrir y sigue viendo solo Uno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C5 | Tiene sitios propios: Uno conserva visitas y número de alertas iguales a los de antes de cubrir; sus propuestas y sitios apagados siguen saliendo | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C6 | No tiene ningún sitio propio: cubriendo ve los tres; al terminar, ninguno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C7 | Módulo Monitoreo apagado con el relevo abierto: quien cubre ve solo Uno y el operador ninguno (la app ya no lo deja entrar). Al encenderlo vuelven | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C8 | Sitio ajeno con control de visitas: sale sin cuántas visitas hay dentro | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C9 | Sitios ajenos apagados o sin aprobar: no salen | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C10 | Otra empresa: ninguno de sus sitios sale, cubra quien cubra | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C11 | Monitoreo con el módulo encendido, administrador, súper admin y un supervisor que no cubre reciben los mismos sitios que hoy; guarda y cliente siguen rechazados | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C12 | Cuenta de alertas: quien cubre recibe lo mismo que monitoreo; lo propio y el SOS en ruta no se cuentan dos veces; al terminar, solo lo suyo | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C13 | Dos supervisores y solo uno cubre: el otro no ve nada nuevo | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C14 | Desactivan la cuenta de quien cubre: la base lo rechaza | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C15 | Mandar a cubrir y ver rondas contestan igual que antes para cada rol, con el relevo abierto, vencido y con el módulo apagado | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C16 | Toda función o política nueva que decida por el rol `monitoreo` o por `private.monitor_company` y no esté en la lista de arriba, cae; también si `public.supervisor_overview` deja de dar `mine` o si `private.cover_sender`, `private.can_see_rounds`, `private.novelty_can_see` o `public.alert_case_open` dejan de preguntar a su dueña | `supabase/tests/una_regla_un_dueno.sql` |
| C17 | Novedades de Dos: operador y quien cubre reciben el mismo número y la misma lista, y pueden marcarlas vistas y volverlas incidente; ninguno decide qué ve el cliente. Al terminar, rechazado | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C18 | "Abrir caso" en una alerta de Dos: operador y quien cubre pueden; un supervisor que no cubre ni lleva Dos, no; otra empresa, no. En un SOS en ruta puede el supervisor de la empresa, como ya puede atenderlo | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C19 | Papel en cada alerta: Uno `supervisor`, Dos `monitor`, SOS en ruta `supervisor`; operador siempre `monitor`; administrador `admin` | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C20 | Cada estado del relevo contesta el suyo: `vigente`, `vencio`, `terminado`, `modulo_apagado`, `ninguno`; dos relevos seguidos, manda el último; pasadas 12 horas, `ninguno`; nadie ve el de otro | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C21 | Toca un sitio ajeno: hoja corta, con y sin el módulo Fotos. Toca uno suyo: ficha completa | `test/sitios_al_cubrir_test.dart` |
| C22 | En la tarjeta de un sitio ajeno no salen "Visto", "Revisar hora" ni "Cubrir turno"; "Marcar llegada" sí. En el suyo, todos | `test/sitios_al_cubrir_test.dart` |
| C23 | En una alerta ajena: "Mandar a alguien" sin la opción "Yo", y sin "Voy en camino" ni "Llegué". En la suya, los de supervisor | `test/sitios_al_cubrir_test.dart` |
| C24 | Sale con "atrás": Inicio enseña la franja y los dos grupos, y vuelve a "Cubriendo monitoreo" sin código | `test/sitios_al_cubrir_test.dart` |
| C25 | Cierra y reabre la app con el relevo vigente: lo mismo que C24 | `test/sitios_al_cubrir_test.dart` |
| C26 | Termina desde Inicio: la franja se va y queda solo lo suyo. Si falla, sigue cubriendo y lo dice | `test/sitios_al_cubrir_test.dart` |
| C27 | Reabre la app y venció mientras estaba cerrada: su mensaje y solo sus sitios | `test/sitios_al_cubrir_test.dart` |
| C28 | El número de Alertas es la suma de los mismos sitios que trae la lista, cubriendo y sin cubrir | `test/sitios_al_cubrir_test.dart` |
| C29 | Con la pantalla abierta vence, lo terminan en otro teléfono o apagan el módulo: cada uno su mensaje, el latido se detiene y no dice "Sin conexión". Si solo falla la conexión, no dice que terminó | `test/sitios_al_cubrir_test.dart` |
| C30 | Aviso "No puedo llegar" del guarda que mandó a Dos, tocado con la app abierta: hoja corta. De un sitio suyo: ficha | `test/sitios_al_cubrir_test.dart` |
| C31 | El mismo aviso abre la app cerrada: espera la lista y después abre lo que toca; si la carga falla, lo dice y reintenta; si el sitio ya no es suyo, lo dice | `test/sitios_al_cubrir_test.dart` |
| C32 | Los textos y botones caben a 360 y a 1280 de ancho | `test/sitios_al_cubrir_test.dart` |

La prueba de la base se corre primero sin el cambio: C1, C6, C7, C12, C17 y C18 tienen que caer.

## Al publicar
- La base se publica antes que la app. Mientras un supervisor tenga abierta la versión anterior y esté cubriendo, verá los sitios ajenos también en su Inicio, y al abrir uno le dirá que no está autorizado. No ve de más: esos datos ya los tiene permitidos mientras cubre. Se quita al actualizar.
- La migración no toca tablas ni datos. `private.counts_role` se borra en una segunda migración del mismo PR, que espera a que terminen las consultas que empezaron antes de la primera, para que ninguna la busque y falle.
- Velocidad medida con 1.000 sitios en la base, 100 de su empresa: monitoreo pasa de 120 a 168 ms, el administrador de 104 a 122, y quien cubre recibe los 100 en 199.

## Decidido por Claude
- En Inicio, los sitios ajenos salen aparte y debajo de los suyos, solo con el relevo vigente.
- Con el módulo Monitoreo apagado, la base deja de entregar sitios y novedades al operador de monitoreo (C7). La app ya no lo dejaba entrar.
- La cuenta de `public.my_alert_counts` se corrige aunque hoy solo la use el simulacro.
- Quien cubre también podrá, en los sitios ajenos y mientras cubre, darle número a un caso, marcar novedades como vistas y volverlas incidente, igual que el operador. Isaac dijo sí a ver los sitios; esto cambia quién puede hacer algo, así que **se le muestra aparte y se espera su sí antes de fusionar**.
- "Abrir caso" en un SOS en ruta lo podrá tocar cualquier supervisor de la empresa, como ya puede atenderlo y cerrarlo (C18). También cambia quién puede: se le muestra junto con lo anterior.

## Fuera de este PR
- **Apagar el módulo Monitoreo no termina los relevos abiertos**, y así tampoco se dejan terminar. Mientras tanto, quien cubría lee el mensaje de la tabla y ve solo sus sitios, pero las alertas de los demás le siguen saliendo en la lista, sin contar en el número, hasta que el relevo venza. Se corrige donde se apaga el módulo, en su propio PR, ya anotado.
- La vista de prueba 3D lee la misma lista: a quien cubre le saldrán todos los sitios, y su frase "Si está cubriendo monitoreo, los demás no salen aquí" quedará falsa. La cambia el hilo de la vista.
