# Diseño: el panel pide solo lo que cambió

## Causa raíz
**Qué pasa.** Cada vez que cambia una alerta, y además cada minuto, el panel de administración vuelve a pedir todo: clientes, sitios, guardas, personal, permisos, turnos, alertas… Y al guardar la ficha de un sitio, la web pide otra vez el panel entero y la ficha entera.

Los pedidos de hoy, contados en base local (27 dic) con datos parecidos a los de una empresa de 10 guardas; los del cambio, sacados de las tablas de abajo:

| Qué pasa en pantalla | Pedidos hoy | Pedidos con el cambio |
|---|---|---|
| Cambia una alerta | 15 | 1 |
| Pasa un minuto sin nada nuevo | 15 | 4 |
| Se guarda la ficha de un sitio | 26, o 28 si el sitio controla visitas | 11 |
| Se marca una llegada desde la ficha | 26 o 28 | 4 |

El 94 % del trabajo que el panel le da a la base son dos pedidos: los turnos de hoy y las alertas. Una ráfaga de 50 pedidos se reparte en 8 conexiones, que pasan de ocupar 25 MB a 71 MB en segundos. La base real tiene muy poca memoria libre.

**Por qué.** Nace en la app. El panel es un solo bloque: `loadAdminData` solo sabe traerlo todo, y quien avisa ("cambió una alerta", "guardé un cliente") no dice qué cambió. La ficha del sitio tiene el mismo defecto.

**Qué más sale de lo mismo.** Con la base lenta, cada alerta nueva le agrega 15 pedidos justo cuando menos puede. Y si falla cualquiera de los obligatorios (por ejemplo, la lista de clientes), se descartan también las alertas que sí llegaron.

**Qué no se afirma.** Esto baja la carga; no garantiza que la máquina gratuita alcance. No está probado que guardar una ficha iniciara el atasco del 27 dic.

## Función dueña de la regla
- ¿Qué partes del panel se piden ahora?: `lib/screens/admin/admin_parts.dart`
- ¿Qué se vuelve a pedir de la ficha de un sitio después de un cambio?: `lib/screens/sites/site_parts.dart`
- ¿Cada cuánto se pregunta cada cosa?: `lib/util/ritmo.dart`

## Cómo decide
El panel se divide en sus partes. Cada una guarda lo último que llegó y a qué hora. En cada recarga se piden solo las que **tocan**, y el panel se arma con lo nuevo de esas y lo guardado de las demás.

**Una parte toca si:**
1. nunca llegó, o se cambió de empresa;
2. alguien dijo que cambió, y su última respuesta buena salió antes de ese cambio;
3. ya pasó su tiempo.

| Partes | Su tiempo |
|---|---|
| Alertas | Siempre: con cada aviso y cada vuelta |
| Turnos de hoy y próximos, verificaciones, sitios (por los que esperan aprobación) | 50 s: entran en la vuelta de cada minuto, como hoy |
| Quién entró y empresas, clientes, guardas, personal y sus fotos, catálogo de permisos, permisos dados, guardas por sitio, supervisores por sitio, documentos, revisiones de reincidentes | 5 min |

No hay reloj nuevo: la vuelta de cada minuto y los avisos en vivo son los de `alert_live.dart`, y una sola recarga a la vez, los de `ritmo.dart`. Los dos tiempos se escriben en `Every`.

**Lo que hace la propia persona se ve ya.** Quien guarda dice qué cambió:

| Cambio | Partes que se piden. Las alertas van siempre, y también lo que ya tocaba por tiempo |
|---|---|
| Atender, cubrir, cerrar o reabrir una alerta; revisar una verificación o una justificación | alertas, turnos, verificaciones |
| Marcar una llegada; crear, editar, cancelar o cerrar un turno | alertas, turnos |
| Guardar la ficha de un sitio, o crear uno | sitios, guardas por sitio |
| Aprobar, devolver, apagar o prender un sitio | sitios, clientes, guardas por sitio, supervisores por sitio, turnos, alertas |
| Guardar un cliente o sus sitios | clientes, sitios |
| Crear una persona o guardar su ficha | guardas, personal, permisos dados, guardas por sitio, supervisores por sitio, documentos |
| Activar o desactivar a una persona, o cambiar sus permisos | guardas, personal, permisos dados, guardas por sitio, supervisores por sitio, turnos, alertas |
| Cambiar los sitios de un guarda o de un supervisor | guardas por sitio, supervisores por sitio, turnos |
| Revisar a un guarda reincidente | revisiones de reincidentes |
| Cambiar el formato de hora | ninguna: solo se vuelve a pintar |

**Quien no dice qué cambió pide todo.** También piden todo abrir el panel, "Reintentar", deslizar para actualizar y cambiar de empresa. Si a la tabla le faltara algo, el error posible es verlo tarde (50 s o 5 min), nunca perderlo.

**Un nombre que no se conoce se pide ya.** Si llega una alerta o un turno de un sitio o de una persona que el panel no tiene (recién creados por otro), se piden sitios, guardas y personal en ese momento. Una sola vez por cada desconocido: si sigue sin aparecer, espera su tiempo. Así no queda "Sitio sin nombre" cinco minutos ni se pide en círculo.

**Si algo falla:**
- Una parte obligatoria: la vuelta cuenta como fallida, se ve lo anterior con su hora y esas partes siguen tocando. **Las alertas que sí llegaron se pintan igual**, si ya había un panel en pantalla.
- Una parte opcional (turnos, documentos, supervisores por sitio, revisiones): como hoy, se conserva lo suyo y se dice cuál es vieja. Se repite a los 50 s, no con cada aviso.
- Un cambio hecho mientras una recarga va en camino: esa salió antes, no cuenta, y al terminar sale otra con esa parte.

**La hora que se muestra es la de cada parte.** "Turnos: último dato 8:05" sale de cuándo llegaron los turnos, no de la última vuelta.

**La ficha del sitio:**

| Cambio | Qué pide la ficha |
|---|---|
| Guardar la ficha | los datos del sitio (6 pedidos) y su estado en el tablero (2). Si con eso se encendió el control de visitas, también quién está adentro y los ingresos |
| Marcar una llegada | su estado en el tablero |
| Aprobar, devolver, apagar o prender | todo, menos el catálogo de implementos |
| Abrir, "Reintentar", cambiar sus tiempos de alerta | todo |

**Por qué no se pone una fila para que salgan de a poco.** Con 11 pedidos en vez de 26 ya no hay ráfaga que repartir, y una fila común haría esperar a las lecturas de un pánico detrás de las de una lista.

## Qué se borra
- La recarga completa en cada aviso y en cada vuelta de `lib/screens/admin/admin_home.dart`.
- La conservación aparte de las cuatro partes opcionales (`seen`) en `lib/screens/admin/admin_data.dart`: "no se pidió" y "falló" pasan a ser lo mismo, se usa lo guardado de esa parte.
- La recarga completa de la ficha en `_afterChange`, de `lib/screens/sites/site_detail.dart`.

## Qué más cambia
- `lib/screens/admin/admin_data.dart`: cómo se trae cada parte y cómo se arma el panel con ellas. Mismas consultas, columnas y topes.
- `lib/alerts/alert_live.dart`: cuando la propia persona atendió algo, le dice a la lista que fue por eso, para que pida también los turnos.
- `lib/screens/admin/admin_sheets.dart`, `client_form.dart`, `staff_form.dart`, `admin_access.dart`, `admin_shifts.dart`, `alert_views.dart`, `sites_view.dart`, `admin_views.dart` y `profile_gaps_card.dart`, de la misma carpeta: cada uno dice qué cambió.
- `lib/screens/super/company_page.dart`: usa las mismas partes al volver de una ficha.
- `docs/estabilidad.md` y las filas del panel y de la ficha en `docs/mapa-de-pantallas.md`.
- Sin migración y sin función de servidor. Necesita web y APK nuevos.

## Lo que sigue igual
- El panel no hace sonar nada: el pánico, las alarmas de la página y los avisos al teléfono van por su lado y no se tocan.
- La cuenta de alertas de la pestaña, su orden y sus colores.
- El tablero del supervisor, el de monitoreo y el módulo Condominios.
- Los textos en pantalla: ningún mensaje nuevo ni cambiado.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Llega un aviso de alerta con el panel recién cargado: sale un pedido, el de alertas | `test/panel_por_partes_test.dart` |
| C2 | Pasa un minuto: salen alertas, turnos, verificaciones y sitios, y nada más | `test/panel_por_partes_test.dart` |
| C3 | Muchas alertas seguidas durante 3 minutos: los turnos se piden una vez por minuto, no con cada alerta, y ninguna vuelta se queda sin pedirlos | `test/panel_por_partes_test.dart` |
| C4 | Pasan 5 minutos: se piden las demás partes, una vez | `test/panel_por_partes_test.dart` |
| C5 | Cada cambio de la tabla pide sus partes y ninguna otra | `test/panel_por_partes_test.dart` |
| C6 | Quien no dice qué cambió, "Reintentar" y deslizar: se pide todo | `test/panel_por_partes_test.dart` |
| C7 | El súper admin cambia de empresa: se pide todo, no se ve nada de la anterior y lo que venía de ella no pinta | `test/panel_por_partes_test.dart` |
| C8 | Guarda un cliente mientras una recarga va en camino: al terminar sale otra con clientes y sitios, y se ve el nombre nuevo | `test/panel_por_partes_test.dart` |
| C9 | Falla la lista de clientes cuando toca y las alertas llegan: se ven las alertas nuevas, el resto como estaba, y dice "No se pudo actualizar" | `test/panel_por_partes_test.dart` |
| C10 | Después de C9, la vuelta siguiente vuelve a pedir clientes | `test/panel_por_partes_test.dart` |
| C11 | Falla la primera carga: no se arma un panel a medias ni dice "todo atendido" | `test/panel_por_partes_test.dart` |
| C12 | Fallan los turnos: se conservan los de antes con su hora, y no se repiten con cada aviso de alerta sino a los 50 s | `test/panel_por_partes_test.dart` |
| C13 | Una parte que no se pidió no sale como vieja ni como fallida | `test/panel_por_partes_test.dart` |
| C14 | Llega una alerta de un sitio que otro acaba de crear: se piden sitios, guardas y personal, y sale el nombre. Si sigue sin aparecer, no se vuelve a pedir hasta su tiempo | `test/panel_por_partes_test.dart` |
| C15 | El administrador manda a alguien a cubrir desde el caso: la lista pide ya alertas y turnos | `test/panel_por_partes_test.dart` |
| C16 | La app vuelve después de 10 minutos en pausa: se pide todo lo que pasó de su tiempo, de una vez | `test/panel_por_partes_test.dart` |
| C17 | Al teléfono le corrigen la hora hacia atrás: ninguna parte se queda sin pedir | `test/panel_por_partes_test.dart` |
| C18 | Guarda la ficha de un sitio: salen los pedidos de la tabla, 11 en total, y la ficha y la lista muestran el nombre nuevo | `test/ficha_por_partes_test.dart` |
| C19 | Marca una llegada desde la ficha: sale el tablero, y del panel alertas y turnos | `test/ficha_por_partes_test.dart` |
| C20 | Apaga un sitio: la ficha pide todo menos el catálogo, y el panel sus turnos y alertas | `test/ficha_por_partes_test.dart` |
| C21 | Falla el tablero al guardar la ficha: se ve lo guardado y dice que no se pudo actualizar | `test/ficha_por_partes_test.dart` |
| C22 | Enciende el control de visitas al guardar la ficha: aparecen quién está adentro y los ingresos, sin volver a abrirla | `test/ficha_por_partes_test.dart` |
| C23 | El supervisor o monitoreo guardan desde la ficha: su lista de atrás se recarga como hoy | `test/ficha_por_partes_test.dart` |
| C24 | Con el panel abierto, la pestaña Alertas y las demás pantallas dan el mismo número que hoy | `supabase/tests/coherencia_contadores.sql`, `test/panel_por_partes_test.dart` |

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- Lo que cambie **otra** persona en clientes, personal, permisos o documentos puede tardar hasta 5 minutos en verse en un panel que ya estaba abierto (hoy, hasta 1 minuto). Con "Reintentar" o al deslizar se ve ya.
- Si una alerta se cierra porque el guarda llegó, la tarjeta de turnos puede tardar hasta un minuto en decirlo; la alerta cambia en segundos, como hoy.
