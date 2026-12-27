# Diseño: el panel pide solo lo que cambió

## Causa raíz
**Qué pasa.** Cada vez que cambia una alerta, y además cada minuto, el panel de administración vuelve a pedir todo: clientes, sitios, guardas, personal, permisos, turnos, alertas… Y al guardar la ficha de un sitio, la web pide otra vez el panel entero y la ficha entera.

Pedidos de toda la pantalla, según la pestaña que esté abierta. Los de hoy salen de contar en base local (27 dic) y de leer el código; los del cambio, de las tablas de abajo:

| Qué pasa | Panel: hoy → cambio | Alertas | Sitios |
|---|---|---|---|
| Cambia una alerta | 17 → 1 | 16 → 1 | 19 → 3 |
| Pasa un minuto sin nada nuevo | 17 → 7 | 16 → 7 | 19 → 10 |
| Se guarda la ficha de un sitio (abierta desde ahí) | 28 → 13 | 27 → 13 | 30 → 16 |
| Se marca una llegada desde la ficha | 28 → 7 | 27 → 8 | 30 → 9 |

Si el sitio controla visitas, hoy son 2 más al guardar.

El 94 % del trabajo que el panel le da a la base son dos pedidos: los turnos de hoy y las alertas. Una ráfaga de 50 pedidos se reparte en 8 conexiones, que pasan de ocupar 25 MB a 71 MB en segundos. La base real tiene muy poca memoria libre.

**Por qué.** Nace en la app. El panel es un solo bloque: `loadAdminData` solo sabe traerlo todo, y nadie dice qué cambió. La ficha del sitio tiene el mismo defecto. Hoy algunos guardados de la ficha ni siquiera avisan al panel (asignar guardas o supervisores, "Cerrar turno", "Cubrir"): lo tapa la recarga de cada minuto.

**Qué más sale de lo mismo.** Con la base lenta, cada alerta nueva agrega pedidos justo cuando menos puede. Si falla la lista de clientes, se descartan también las alertas que sí llegaron. Y quien asigna un guarda puede ver "Sin guardas asignados" hasta la vuelta siguiente.

**Qué no se afirma.** Esto baja la carga; no garantiza que la máquina gratuita alcance. No está probado que guardar una ficha iniciara el atasco del 27 dic.

## Función dueña de la regla
- ¿Qué partes del panel se piden ahora, y qué partes toca cada guardado?: `lib/screens/admin/admin_parts.dart`
- ¿Qué se vuelve a pedir de la ficha de un sitio después de un guardado?: `lib/screens/sites/site_parts.dart`
- ¿Qué guardó esta persona?: `lib/util/saves.dart`
- ¿Cada cuánto se pregunta cada cosa?: `lib/util/ritmo.dart`

## Cómo decide
**Una parte se pide si está marcada.** Se desmarca cuando contesta bien una pregunta que **salió después** de la marca. No se mira ningún reloj ni la edad del dato: una respuesta lenta no hace perder una vuelta.

| Qué pasa | Qué se marca |
|---|---|
| Aviso en vivo de una alerta | Alertas |
| Vuelta de cada minuto (la de hoy, en `alert_live.dart`) | **Grupo del minuto:** alertas, turnos, verificaciones, sitios, guardas por sitio, supervisores por sitio |
| Cada quinta vuelta | Todo. Además del grupo del minuto: quién entró y empresas, clientes, guardas, personal y sus fotos, catálogo de permisos, permisos dados, documentos, revisiones de reincidentes |
| La persona guardó algo | Las partes de ese guardado (tabla siguiente) y alertas |
| Abrir, "Reintentar", deslizar, volver a la app o cambiar de empresa ("traer todo") | Todo |
| Llega una alerta o un turno de un sitio o persona que el panel no conoce | Sitios, guardas y personal, una vez por cada desconocido |

El panel se arma con lo nuevo de lo que se pidió y lo guardado de lo demás. Una recarga a la vez y los 8 s entre avisos siguen en `ritmo.dart`; ahí se escribe también "cada quinta vuelta".

**Quién dice qué se guardó.** No lo dice cada botón, porque un botón se olvida. Lo dice el único lugar por donde pasan todos los envíos a la base: `lib/util/timed_http.dart` le pasa a `saves.dart` el nombre de la función o tabla. Con las funciones de servidor (crear una persona, cambiar su clave), igual. Así un guardado desde la ficha, un caso, una hoja o una tarjeta le llega al panel sin que nadie lo pase de mano en mano. No se avisa nada fuera de la página ni a otras personas.

**Qué cuenta como guardado: solo los nombres de la tabla siguiente.** Es una lista cerrada, escrita en `admin_parts.dart`. Todo lo demás (lo que solo lee, y lo que guarda algo que el panel no muestra) no avisa, no marca y no pide nada. Así, cargar una pantalla nunca provoca otra carga. Que no falte ninguno lo cuida C5: cada nombre que `lib/` envía tiene que ser de solo lectura en las migraciones (`stable`), estar en la tabla, o estar en la lista de los que el panel no muestra con su motivo. Si no, sale en rojo.

**Cuándo avisa.** Cuando el envío contesta bien, y también cuando no se sabe: pasó el tiempo, se cortó la conexión a media respuesta, o contestó un intermediario (502, 503, 504), porque pudo quedar hecho. No avisa si la base contestó que no.

**Un guardado, una recarga.**
- Marcar y pedir es un solo paso: al llegar el aviso se marca y sale la recarga.
- **"Traer lo marcado"** es lo que llama un formulario al guardar (`reload`). Si la recarga en camino ya salió después de la última marca, espera esa misma; no pide otra. Si no queda nada marcado, contesta enseguida.
- **"Traer todo"** es otra función (`refreshAll`): marca todo y pide. Solo la llaman "Reintentar", deslizar, volver a la app y cambiar de empresa.
- **Un guardado de varios envíos avisa una sola vez, al terminar.** El formulario los envuelve en un grupo de `saves.dart`; se juntan los nombres y se avisa cuando acaba el último, sin esperar ningún tiempo fijo. Si uno falla a la mitad, se avisa de los que sí salieron. Son: crear o editar una persona (cuenta, ficha, nombre, foto), crear o editar una empresa y subir un documento de la empresa (registro y archivo). Una prueba cuenta los envíos de cada formulario y sale en rojo si uno hace más de uno sin grupo.

| Guardado, por su nombre en la base | Partes, además de alertas |
|---|---|
| Responder, llegar o abrir una alerta o su caso, revisar o reabrir una alerta o una verificación, decidir un permiso de teléfono, pasar una novedad a incidente | turnos, verificaciones, guardas por sitio |
| Cubrir un turno, llegar o irse de cubrir, demora, no puedo llegar, decidir un relevo, marcar llegada, "Visto", revisar la hora, cerrar turno o falta, crear o cambiar un turno | turnos, verificaciones, guardas por sitio |
| Confirmar una justificación | verificaciones |
| `save_site`, `approve_site`, `return_site`, y encender o apagar en la tabla `sites` | sitios, clientes, guardas por sitio, supervisores por sitio, turnos si se enciende o apaga |
| `set_site_guards`, `set_guard_sites`, `set_site_supervisors`, `set_supervisor_sites` | guardas por sitio, supervisores por sitio |
| Guardar un cliente, crearlo o elegir sus sitios | clientes, sitios |
| Crear una persona, guardar su ficha, su nombre o su foto | guardas, personal, permisos dados, guardas por sitio, supervisores por sitio, documentos |
| Activar o desactivar a una persona | guardas, personal, permisos dados, guardas por sitio, supervisores por sitio, documentos, turnos |
| Dar o quitar un permiso | permisos dados |
| Subir, renovar o posponer un documento | documentos |
| Revisar a un guarda reincidente | revisiones de reincidentes |
| Encender o apagar un módulo, el motor de alertas o la empresa | todo |

No están en la tabla, y por eso no piden nada, ni alertas: rondas, ajustes de fotos, números de emergencia, aprobar teléfonos, QR, visitas, marcar leído, formato de hora (el panel solo se vuelve a pintar).

**Lo que un guardado mueve por dentro.** Muchos guardados cambian de paso alertas, turnos o la asignación de un guarda, por disparadores de la base. Por eso todo lo que se mueve así está en el grupo del minuto: en el peor caso se ve a la vuelta siguiente, como hoy. Las partes de cada cinco minutos solo cambian por guardados que las nombran, y C6 lo comprueba siguiendo las funciones y sus disparadores en las migraciones.

**Lo que pide cada pestaña por su cuenta** también es una parte. Se pide solo con esa pestaña a la vista, y al abrirla:

| Pestaña | Qué | Se marca con |
|---|---|---|
| Panel | Fichas incompletas | Personal |
| Panel | Resumen de fotos | La vuelta de cada minuto |
| Alertas | Justificaciones | Verificaciones |
| Sitios | Estado de cada sitio (2 pedidos) | Alertas, turnos o sitios: no puede decir "en orden" con una alerta nueva |
| Sitios | Fotos pendientes; provincia y orden | La vuelta de cada minuto; sitios |
| Turnos | Historial, si ya se abrió | Un guardado de turnos, o cada quinta vuelta |

**Si algo falla, una sola regla para toda parte:**
- Se conserva lo suyo con su hora, se dice cuál es y se repite en la vuelta de cada minuto, no con cada aviso. **No frena a las alertas**, que siguen a su ritmo y se pintan apenas llegan.
- Si fallan las alertas, la vuelta cuenta como fallida: se dice "No se pudo actualizar" con la hora de las alertas que se ven, y `ritmo.dart` espacia la siguiente, como hoy.
- Mientras una parte esté vieja, ninguna tarjeta que dependa de ella dice "todo en orden" ni escribe un 0 sin confirmar. Para clientes, sitios, guardas, personal, permisos, guardas por sitio y verificaciones vale para el panel entero, como hoy.
- En la primera carga no hay nada que conservar: si falla una de esas siete, no se arma el panel y se ofrece "Reintentar", como hoy.

**La hora es la de cada parte**, y sale de cuándo salió la pregunta que contestó.

**La ficha del sitio** sigue la misma regla: los guardados de esta tabla la marcan y la recargan, sin importar qué tarjeta los hizo.

| Guardado | Qué pide la ficha |
|---|---|
| Guardar la ficha | Los datos del sitio (6 pedidos) y su estado en el tablero (2). Si se encendió el control de visitas, también quién está adentro y los ingresos |
| Asignar guardas o supervisores | Los datos del sitio y su estado en el tablero |
| Marcar llegada, "Visto", revisar la hora, cubrir, llegó quien cubre, relevo, cerrar turno | Su estado en el tablero (2) y su bitácora (1) |
| Aprobar, devolver, encender o apagar el sitio; responder el cuestionario; cambiar un tiempo de alerta; borrar la foto de un visitante | Todo |
| Cualquier otro | Nada: cada tarjeta se actualiza sola, como hoy |

Abrir la ficha, "Reintentar" y deslizar piden todo. `_afterChange` pasa a ser "traer lo marcado": el aviso y esa llamada son una sola recarga.

**Por qué no se pone una fila para que salgan de a poco.** Con 13 a 16 pedidos en vez de 28 a 30 la ráfaga ya es la mitad, y una fila común haría esperar a las lecturas de un pánico detrás de las de una lista.

## Qué se borra
- La recarga completa en cada aviso y en cada vuelta de `lib/screens/admin/admin_home.dart`.
- La división entre partes "obligatorias" y "opcionales" y la conservación aparte de cuatro de ellas, en `lib/screens/admin/admin_data.dart`: "no se pidió" y "falló" usan lo guardado de esa parte.
- La recarga por "el panel es otro objeto" en `lib/screens/admin/profile_gaps_card.dart`, `alert_views.dart`, `sites_view.dart`, `admin_shifts.dart` y en `lib/screens/sites/photo_reports.dart`: ahora miran si llegó su parte.
- La recarga completa de la ficha en `_afterChange`, de `lib/screens/sites/site_detail.dart`, y su aviso de mano en mano al panel del administrador.

## Qué más cambia
- `lib/screens/admin/admin_data.dart`: cómo se trae cada parte y cómo se arma el panel. Mismas consultas, columnas y topes.
- `lib/util/timed_http.dart`: avisa a `saves.dart` el nombre de cada envío. No cambia cuánto espera, qué cancela ni qué manda. Si ese aviso falla, el envío sigue igual.
- `lib/alerts/alert_live.dart`: a quien la sigue le dice por qué avisa (aviso, vuelta de minuto, acción propia o vuelta a la app). Cuándo avisa no cambia.
- `lib/screens/admin/staff_form.dart` y `company_license.dart`, de la misma carpeta: agrupan sus envíos. Las pantallas que deslizan para actualizar llaman a "traer todo".
- `lib/screens/super/super_data.dart`: agrupa los envíos de una empresa.
- `lib/screens/super/company_page.dart`: usa las mismas partes al volver de una ficha.
- `docs/estabilidad.md` y las filas del panel y de la ficha en `docs/mapa-de-pantallas.md`.
- Sin migración y sin función de servidor. Necesita web y APK nuevos.

## Mensajes
La franja que ya existe para turnos y documentos vale ahora para toda parte, con las mismas palabras: "No se pudo actualizar", el nombre de la parte, la hora de su último dato y "Reintentar". Los nombres nuevos: "clientes", "sitios", "guardas", "personal", "permisos", "guardas de cada sitio", "verificaciones" y "datos de la empresa". Solo los ven el administrador y el súper admin.

## Lo que sigue igual
- El panel no hace sonar nada: el pánico, las alarmas de la página y los avisos al teléfono van por su lado y no se tocan.
- La cuenta de alertas de la pestaña, su orden y sus colores.
- El tablero del supervisor, el de monitoreo y el módulo Condominios.

## Casos
Los de pantalla usan un servidor de mentira que **guarda** lo que se envía y contesta con lo guardado: se toca el botón real y se mira lo que queda escrito en pantalla y la lista de todos los pedidos que salieron.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Llega un aviso de alerta: salen los pedidos de la primera tabla para la pestaña Panel, Alertas y Sitios, contados todos, y ninguno más | `test/panel_por_partes_test.dart` |
| C2 | Pasa un minuto en cada pestaña: salen los de la tabla y ninguno más | `test/panel_por_partes_test.dart` |
| C3 | Alertas seguidas durante 3 minutos y respuestas que tardan 15 s: los turnos se piden en cada vuelta de minuto, ni más ni menos | `test/panel_por_partes_test.dart` |
| C4 | A la quinta vuelta se pide todo, una vez | `test/panel_por_partes_test.dart` |
| C5 | Se recorre `lib/`: toda función de la base es de solo lectura en su última migración, o está en la tabla de guardados, o en la lista de los que el panel no muestra, con su motivo; igual los envíos a tablas y a funciones de servidor. Uno sin clasificar sale en rojo, y también uno de solo lectura puesto en la tabla | `test/guardados_clasificados_test.dart` |
| C6 | Se siguen las funciones y disparadores de las migraciones: ningún guardado cambia una tabla de las partes de cinco minutos sin nombrar esa parte | `test/guardados_clasificados_test.dart` |
| C7 | Asigna un guarda desde la ficha, por sus dos tarjetas, y vuelve: el panel ya no dice "Sin guardas asignados" y su cuenta baja, sin esperar la vuelta | `test/panel_por_partes_test.dart` |
| C8 | Asigna un supervisor desde la ficha y desde Accesos: lo mismo | `test/panel_por_partes_test.dart` |
| C9 | Manda a un guarda de otro sitio a cubrir, desde la ficha y desde el caso: el panel muestra su turno y su sitio | `test/panel_por_partes_test.dart` |
| C10 | "Cerrar turno" desde la ficha: el panel deja de contarlo de turno | `test/panel_por_partes_test.dart` |
| C11 | Desactiva a una persona con un documento vencido: la tarjeta de documentos baja ya | `test/panel_por_partes_test.dart` |
| C12 | Crea un cliente, un turno, una persona y un permiso; cancela un turno; revisa a un reincidente; aprueba, apaga y prende un sitio: cada uno se ve ya, con una sola recarga: se cuentan los pedidos y son los de su renglón | `test/panel_por_partes_test.dart` |
| C13 | Guarda un cliente mientras una recarga va en camino: al terminar sale otra y se ve el nombre nuevo | `test/panel_por_partes_test.dart` |
| C14 | Un guardado pasa los 25 s sin respuesta, o se corta la conexión a media respuesta, pero quedó hecho: el panel lo pide igual. Si la base contestó que no, no pide nada | `test/panel_por_partes_test.dart` |
| C15 | Falla la lista de clientes y las alertas llegan: se ven las nuevas a su ritmo, dice "clientes" con su hora, nada dice "todo en orden" y clientes se repite a la vuelta siguiente | `test/panel_por_partes_test.dart` |
| C16 | Fallan las alertas: "No se pudo actualizar" con la hora de las que se ven, y se espacia como hoy | `test/panel_por_partes_test.dart` |
| C17 | Falla la primera carga: no se arma un panel a medias | `test/panel_por_partes_test.dart` |
| C18 | Una parte que no se pidió no sale como vieja | `test/panel_por_partes_test.dart` |
| C19 | El súper admin cambia de empresa: se pide todo, no queda nada de la anterior y lo que venía de ella no pinta | `test/panel_por_partes_test.dart` |
| C20 | Llega una alerta de un sitio que otro acaba de crear: sale su nombre. Si sigue sin aparecer, no se pide en círculo | `test/panel_por_partes_test.dart` |
| C21 | Vuelve a la app, toca "Reintentar" o desliza: se pide todo | `test/panel_por_partes_test.dart` |
| C22 | Cambia de pestaña: la nueva pide lo suyo al abrirse y la anterior deja de pedir | `test/panel_por_partes_test.dart` |
| C23 | Con Sitios abierto entra una alerta: su sitio deja de decir "en orden" con ese mismo aviso | `test/panel_por_partes_test.dart` |
| C24 | Guarda la ficha de un sitio: salen los pedidos de la tabla y se ve el nombre nuevo en la ficha y en la lista | `test/ficha_por_partes_test.dart` |
| C25 | Enciende el control de visitas al guardar: aparecen quién está adentro y los ingresos | `test/ficha_por_partes_test.dart` |
| C26 | Marca llegada, "Visto", revisa la hora, cubre y llega quien cubre: cambian el estado y la bitácora de la ficha | `test/ficha_por_partes_test.dart` |
| C27 | Responde el cuestionario, cambia un tiempo de alerta o borra la foto de un visitante: la ficha pide todo, una vez | `test/ficha_por_partes_test.dart` |
| C28 | Falla el tablero al guardar la ficha: se ve lo guardado y dice que no se pudo actualizar | `test/ficha_por_partes_test.dart` |
| C29 | El supervisor o monitoreo guardan desde la ficha: su lista de atrás se recarga como hoy | `test/ficha_por_partes_test.dart` |
| C30 | Un pánico, un "Voy" y un guardado cualquiera salen igual aunque quien escucha los guardados falle | `test/ritmo_test.dart` |
| C31 | Panel y ficha abiertos y quietos, con todas sus tarjetas cargadas: ningún aviso de guardado y ningún pedido hasta la vuelta de minuto | `test/panel_por_partes_test.dart`, `test/ficha_por_partes_test.dart` |
| C32 | Aprueba un teléfono, cambia un QR o marca leído: ni el panel ni la ficha piden nada | `test/panel_por_partes_test.dart` |
| C33 | Crea una persona con ficha y foto: sale una sola recarga, al terminar. Si la foto falla, la persona se ve igual en la lista | `test/panel_por_partes_test.dart` |
| C34 | Guarda la ficha de un sitio: el aviso y la llamada del formulario son una sola recarga del panel y una sola de la ficha | `test/ficha_por_partes_test.dart` |
| C35 | Un formulario que hace más de un envío sin agruparlos sale en rojo | `test/guardados_clasificados_test.dart` |
| C36 | El número de la pestaña Alertas sigue siendo el de la base | `supabase/tests/coherencia_contadores.sql`, `test/panel_por_partes_test.dart` |

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- Lo que cambie **otra** persona en clientes, personal, permisos o documentos puede tardar hasta 5 minutos en verse en un panel que ya estaba abierto (hoy, 1). Con "Reintentar", deslizar o volver a la app se ve ya.
- Si una alerta se cierra porque el guarda llegó, los turnos lo dicen en la vuelta siguiente, un minuto como mucho más lo que tarde la respuesta. La alerta cambia en segundos, como hoy.
- Si falla una lista como la de clientes, las alertas nuevas se muestran igual, y se dice qué lista quedó vieja. Hoy se descartan.
