# Diseño: quien cubre monitoreo ve los sitios de toda la empresa

Confirmado en una base local con las migraciones publicadas. Empresa con tres sitios (Uno, Dos y Tres); el supervisor solo lleva Uno y hay una alerta en Dos. Monitoreo ve los tres sitios. El supervisor que cubre monitoreo recibe la alerta de Dos, pero su lista dice "Sitios (1)" y solo trae Uno.

**Falta el sí de Isaac.** Cambia lo que ve un rol. Él aprobó las fotos y las rondas de toda la empresa "mientras cubre"; de la lista de Sitios no se le ha preguntado. Sin su sí no se fusiona.

## Causa raíz
Con qué papel mira una persona un sitio (como encargada o como monitoreo) no tiene una sola función que lo conteste. `public.supervisor_overview` lo decide por el **rol de la cuenta** (`v_role = 'monitoreo'`), y quien cubre conserva su rol de supervisor. Nace en la base.

De la misma causa salen:
1. `public.my_alert_counts` cuenta por el rol: con una alerta de Dos ya pasada al administrador, monitoreo recibe 1 y quien cubre recibe 0. Hoy ninguna pantalla la usa (sí el simulacro); se corrige para que la lista y el número no se contradigan.
2. `lib/screens/monitor/monitor_home.dart` decide por el rol si abre la ficha completa y si enseña "Visto" y "Cubrir turno". Hoy no se nota porque a quien cubre solo le llegan los suyos. Con la lista completa abriría fichas que la base rechaza y tendría botones que no sirven.
3. La respuesta correcta ya existe, pero escrita dos veces: `private.cover_sender` (quién manda a cubrir) y `private.can_see_rounds` (quién ve las rondas).

Ya preguntan por quién cubre y no se tocan: las alertas y los sitios (permisos de lectura), la bitácora, quién está en el sitio, marcar llegada, pedir foto y la lista de supervisores.

## Función dueña de la regla
- Con qué papel mira esta persona este sitio: `private.site_role`
- Qué sitios salen en la lista y si cada uno es de los suyos: `public.supervisor_overview`

## Cómo decide
`private.site_role(sitio)` es el texto que hoy tiene `private.cover_sender`, sin cambiar la regla:
- `manager`: su administrador, el súper admin o el supervisor que lo tiene asignado (`private.photo_manages_site`).
- `monitor`: no es de los suyos, pero está haciendo de monitoreo en esa empresa (`private.monitor_company`: operador, o supervisor con relevo abierto y sin vencer) y el módulo Monitoreo está encendido (`private.module_on`).
- vacío: no lo ve.

Quien cubre y además lleva el sitio es `manager`: en lo suyo no pierde nada.

`public.supervisor_overview` entrega los `manager` (como hoy, con propuestas y apagados) y los `monitor` que estén activos y aprobados. Suma un dato por sitio, `mine`: verdadero si es `manager`. Las visitas dentro (`inside`) van solo en los suyos, porque monitoreo no ve visitas. Todo lo demás de cada sitio queda igual. Antes de preguntar sitio por sitio se queda con los de la empresa de la persona (el súper admin, con todos), para no preguntar por los de otras empresas.

La app no vuelve a mirar el rol: obedece `mine`. Si el dato no viene, el sitio se trata como hoy.

**Dónde sale la lista completa: solo en la pantalla "Cubriendo monitoreo".** El Inicio del supervisor sigue mostrando los suyos, también si sale de esa pantalla sin tocar "Terminar relevo". Inicio es "mis sitios"; mezclarlos ahí escondería los propios. Los dos usan la misma carga y separan por `mine`, que lo contesta la base.

## Qué se borra
- En `public.supervisor_overview`: las dos preguntas por el rol (`v_role = 'monitoreo'` y `v_role <> 'monitoreo'`).
- En `lib/screens/monitor/monitor_home.dart`: las dos preguntas por el rol (abrir la ficha y `canMarkSeen`).
- En `private.can_see_rounds`: su copia de la regla; queda "`private.site_role` contesta algo".
- En `private.cover_sender`: su copia de la regla; queda una llamada a `private.site_role`. Conserva su nombre porque es la dueña de quién manda a cubrir.

## Qué más cambia
- `public.my_alert_counts`: suma los sitios que la persona mira como monitoreo; los propios se cuentan igual que hoy, una sola vez.
- `lib/screens/supervisor/site_board.dart`: "Visto", "Revisar hora", "Cubrir turno" y decidir qué novedad ve el cliente salen solo si el sitio es de los suyos. "Marcar llegada" sigue en todos, porque la base se lo permite a monitoreo.
- `lib/screens/sites/site_open.dart`: archivo nuevo. Una sola función abre un sitio: si es de los suyos, la ficha; si no, la hoja corta de monitoreo, que se muda aquí desde `lib/screens/monitor/monitor_home.dart`.
- `lib/screens/supervisor/supervisor_home.dart`: Inicio, el número de la pestaña Alertas, las propuestas y el historial de visitas usan los suyos. "Ir al sitio a corregirlo" desde una alerta de un sitio ajeno abre la hoja corta y no una ficha que la base rechaza.
- `supabase/tests/una_regla_un_dueno.sql`: vigila que nadie más junte `private.photo_manages_site` con `private.monitor_company`, que `public.supervisor_overview` pregunte a `private.site_role` y no al rol, y que `private.cover_sender` y `private.can_see_rounds` solo le pregunten a ella.
- `supabase/tests/nucleo_alertas_paso_2.sql`: su empresa de prueba tiene monitoreo con el módulo apagado; se le enciende. Sin eso su punto M2 cae, por C7.
- `supabase/tests/hecho_antes_y_despues.sql`: se vuelve a guardar con su guion. Los únicos renglones distintos deben ser los de `public.supervisor_overview`, por el dato `mine`.
- `docs/supervisor-y-monitoreo.md` y `docs/mapa-de-pantallas.md`: qué ve quien cubre.

`private.site_role` nace sin permiso para nadie de afuera: solo la usan otras funciones de la base.

## Mensajes
| Cuándo | Quién | Qué se lee |
|---|---|---|
| Entra a cubrir | Supervisor | "Sitios (3)" y debajo "Mientras cubre ve todos los sitios de la empresa. Al terminar el relevo vuelve a ver solo los suyos." |
| Toca un sitio ajeno | Supervisor que cubre | "Este sitio no es de los suyos. Puede pedir fotos y llamar al guarda tocando su nombre. La ficha la abren su supervisor y el administrador." |
| Vence su relevo con la pantalla abierta | Supervisor que cubría | "Su relevo de monitoreo terminó. Ya solo ve sus sitios. Para seguir cubriendo, pida otro código a monitoreo o al administrador." y el botón "Volver a mis sitios" |
| Apagan el módulo mientras cubre | Supervisor que cubría | "Monitoreo ya no está activo en su empresa. Ya solo ve sus sitios. Si cree que es un error, llame al administrador." y el botón "Volver a mis sitios" |
| Se cae la conexión | Supervisor que cubre | El aviso de hoy, "sin actualizar desde…". No se le dice que terminó. |

Monitoreo, administrador y súper admin no leen nada distinto. Si el módulo Fotos está apagado, la hoja corta no ofrece ni nombra las fotos.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Empieza a cubrir: ve los tres sitios; Uno sale como suyo, Dos y Tres no | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C2 | Termina el relevo: la siguiente carga trae solo Uno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C3 | Le vence el relevo (12 horas) sin tocar nada: la siguiente carga trae solo Uno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C4 | Código inválido, vencido o ya usado: no empieza a cubrir y sigue viendo solo Uno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C5 | Tiene sitios propios: Uno conserva visitas y número de alertas iguales a los de antes de cubrir; sus propuestas y sitios apagados siguen saliendo | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C6 | No tiene ningún sitio propio: cubriendo ve los tres; al terminar, ninguno | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C7 | Módulo Monitoreo apagado con el relevo abierto: quien cubre ve solo Uno y el operador de monitoreo ninguno (la app ya no lo deja entrar). Al encenderlo vuelven | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C8 | Sitio ajeno con control de visitas: sale sin cuántas visitas hay dentro | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C9 | Sitios ajenos apagados o sin aprobar: no salen | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C10 | Otra empresa: ninguno de sus sitios sale, cubra quien cubra | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C11 | Monitoreo, administrador, súper admin y un supervisor que no cubre reciben los mismos sitios que hoy; guarda y cliente siguen rechazados | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C12 | `public.my_alert_counts`: quien cubre recibe lo mismo que monitoreo; lo propio y el SOS en ruta no se cuentan dos veces; al terminar, solo lo suyo | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C13 | Dos supervisores y solo uno cubre: el otro no ve nada nuevo | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C14 | Desactivan la cuenta de quien cubre: la base lo rechaza | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C15 | Mandar a cubrir y ver rondas contestan igual que antes para cada rol, con el relevo abierto, vencido y con el módulo apagado | `supabase/tests/sitios_al_cubrir_monitoreo.sql` |
| C16 | Nadie más decide con qué papel se mira un sitio | `supabase/tests/una_regla_un_dueno.sql` |
| C17 | Toca un sitio ajeno: hoja corta. Toca uno suyo: ficha completa | `test/sitios_al_cubrir_test.dart` |
| C18 | En un sitio ajeno no salen "Visto", "Revisar hora" ni "Cubrir turno"; "Marcar llegada" sí. En el suyo salen todos | `test/sitios_al_cubrir_test.dart` |
| C19 | Sale con "atrás" sin terminar el relevo: Inicio y el número de Alertas muestran solo lo suyo | `test/sitios_al_cubrir_test.dart` |
| C20 | El relevo vence o apagan el módulo con la pantalla abierta: sale su mensaje; si solo falla la conexión, no | `test/sitios_al_cubrir_test.dart` |
| C21 | El dato `mine` no viene: el sitio se abre y se ve como hoy | `test/sitios_al_cubrir_test.dart` |
| C22 | Los textos y botones caben a 360 y a 1280 de ancho | `test/sitios_al_cubrir_test.dart` |

La prueba de la base se corre primero sin el cambio: C1, C6, C7 y C12 tienen que caer.

## Al publicar
- La base se publica antes que la app. Mientras un supervisor tenga abierta la versión anterior y esté cubriendo, verá los sitios ajenos también en su Inicio, y al abrir uno le dirá que no está autorizado. No ve de más: esos datos ya los tiene permitidos mientras cubre. Se quita al actualizar.
- La migración no toca tablas ni datos; solo reescribe funciones.
- Velocidad medida con 1.000 sitios en la base, 100 de su empresa: monitoreo pasa de 120 a 167 ms, el administrador de 104 a 125, y quien cubre recibe los 100 en 205.

## Fuera de este PR
- **Apagar el módulo Monitoreo no termina los relevos abiertos**, y con el módulo apagado tampoco se dejan terminar. Aquí la lista vuelve a los propios, pero las alertas de los demás sitios le siguen llegando hasta que el relevo venza. Se corrige donde se apaga el módulo, en su propio PR.
- `private.can_view_person` (la foto) decide por la persona y no por el sitio; no es una copia de esta regla.
- La vista de prueba 3D lee la misma lista: a quien cubre le saldrán todos los sitios, y su frase "Si está cubriendo monitoreo, los demás no salen aquí" quedará falsa. La cambia el hilo de la vista.
