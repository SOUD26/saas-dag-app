# Diseño: vista de prueba

Pantalla nueva de sitios, guardas y turnos sobre un mapa 3D. La lista de alertas es una **segunda entrega**, con su propio diseño. Vive aparte, en su propia dirección y sobre **staging**. La app de hoy, su web y su APK no cambian. Usarla con la base real queda fuera y llevará su propio diseño. Nació solo para mirar; desde el 2026-12-25 también cambia los recorridos de un sitio (`docs/disenos/vista-editar-recorridos.md`), sus entradas y cámaras (`docs/disenos/vista-entradas-y-camaras.md`) y su contorno (`docs/disenos/vista-contorno.md`), y nada más.

**Desde el 2026-12-25 se entra solo con correo y contraseña:** ya no hay datos de ejemplo ni otra entrada, y un sitio puede traer su propio modelo 3D (`docs/disenos/vista-sitios-modelados.md`).

## Causa raíz
No corrige una falla: es una vista nueva. El riesgo que hay que evitar es el de siempre en este proyecto, la **misma regla decidida en dos lugares**. Una pantalla nueva que calcule por su lado quién está en el puesto o qué urge volvería a crearlo. Por eso esta vista no calcula: enseña lo que ya contestan las dueñas de hoy. Si le falta un dato, lo dice en pantalla.

## Función dueña de la regla
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`
- Quién está de turno, su turno, su relevo, el próximo y si alguien cubre: `public.supervisor_overview`
- Avisos sin respuesta y casos abiertos de cada sitio: `public.sites_attention`
- Último reporte del guarda, dentro o fuera: `public.site_guard_presence`
- Quién va en camino a un puesto: `private.post_on_way`
- Color y palabra de cada sitio: `lib/screens/supervisor/site_board.dart`
- Si la sesión sigue viva: `lib/auth/session_guard.dart`

## Cómo decide
**1. Aparte de verdad.** Otro punto de entrada, `lib/main_vista.dart`, y su carpeta `lib/vista/`. `lib/main.dart` y las pantallas de hoy no importan nada de ahí, así que el APK y la web de hoy no la llevan. No se agrega ninguna librería a `pubspec.yaml`, porque entraría también al APK.

**2. Lista cerrada de lo que puede salir, revisada en cada petición.** Todo lo que pide la vista pasa por `lib/vista/solo_mirar.dart`. La dirección de staging está escrita ahí, fija, y no llega de la compilación. En **cada** petición se compara completa (https, servidor y puerto) y después método y ruta exactos:

| Método | Ruta | Para qué |
|---|---|---|
| `GET` | `/rest/v1/profiles`, `/rest/v1/companies`, `/rest/v1/sites`, `/rest/v1/site_log` | leer esas cuatro tablas, con columnas por nombre. De la bitácora, solo los incidentes (`vista-foto-e-incidentes.md`) |
| `GET` | `/storage/v1/object/avatars/<uuid>/<archivo>`, sin parámetros | la foto de un guarda; ningún otro archivo |
| `POST` | `/rest/v1/rpc/supervisor_overview`, `sites_attention`, `site_guard_presence`, `relief_status`, `person_photos`, `site_rounds` | seis funciones que solo leen. `person_photos` dice dónde está la foto de quien se puede ver (`foto-del-guarda-para-monitoreo.md`); `site_rounds`, las rondas de un sitio, sin el código de los QR (`vista-ver-su-ronda.md`) |
| `POST` | `/rest/v1/rpc/patrol_editor`, `save_patrol_points`, `save_patrol_settings` | leer y cambiar los puntos y ajustes de las rondas de un sitio; quién puede lo decide la base (`vista-editar-recorridos.md`) |
| `POST` | `/rest/v1/rpc/site_marks_view`, `save_site_marks` | leer y cambiar las entradas y cámaras de un sitio; quién puede lo decide la base (`vista-entradas-y-camaras.md`) |
| `POST` | `/rest/v1/rpc/site_outline_view`, `site_outline_outside`, `save_site_outline` | leer el contorno de un sitio, saber qué queda fuera y cambiarlo; quién puede lo decide la base (`vista-contorno.md`) |
| `POST` | `/auth/v1/token` con `grant_type` `password` o `refresh_token` | entrar y renovar |
| `GET` | `/auth/v1/user` | saber si la sesión vive |
| `POST` | `/auth/v1/logout` | salir |

Todo lo demás se corta antes de salir a la red: una función llamada por `GET`, otra tabla, `HEAD`, otro servidor aunque la ruta sea válida, cambiar la contraseña, los demás archivos y funciones de servidor. No usa avisos push, cola del guarda, pánico ni anotador de fallos: todos escriben. Lo único que la vista escribe son los recorridos, las entradas, las cámaras y el contorno.

**Segundo cierre, en el navegador.** El JavaScript del mapa y las conexiones en vivo no pasan por ese cliente. Por eso la página se publica con una política (CSP) cuyo `connect-src` solo permite la propia página, el servidor de staging por https y `https://tiles.openfreemap.org`. Sin `wss:`, así que tampoco hay conexiones en vivo. Los archivos de Flutter, el mapa y la letra van en la propia página, para no abrir más direcciones.

**3. Un solo archivo con las respuestas del servidor.** `lib/vista/vista_datos.dart` reúne las consultas y los nombres de los campos. Usa lo que ya existe: `loadSiteBoard()` y `SiteLevels`. Los PR 224, 225, 226 y 237 cambian esas respuestas: si algo se mueve, se corrige ahí.

**4. Las alertas, en esta entrega, solo se cuentan.** Cada sitio enseña su color, su palabra y cuántas alertas tiene, tal como los da hoy `SiteLevels`. La lista no se copia ni se imita: en su lugar la vista dice que llega después. El motivo: en qué parte de la lista va cada alerta según el rol lo decide hoy `_part`, encerrada en `lib/screens/sites/site_alerts_card.dart`, y copiarla haría dos dueños. Ver "Segunda entrega".

**5. Quién va en camino.** El nombre sale **solo** de `relief_status` (`going`), que trae a todos los que van y si van tarde. Nunca de `cover_name` de la alerta, que guarda uno solo y puede ser el reemplazado. Esa función hoy trae solo los puestos que esperan relevo o tienen una cobertura abierta, y a monitoreo no se la da. En esos dos casos queda la palabra que ya da `SiteLevels` ("Alguien va en camino a cubrir"), sin nombre, en vez de buscarlo en otro lado.

**6. Lo que no se sabe se dice.** _(Cambió: ver `docs/disenos/vista-en-maquetas.md`.)_
- El servidor contesta si el guarda está dentro del sitio y a cuántos metros del centro, pero **no su punto exacto**. La vista no lo inventa: pone a los guardas en una fila sobre su sitio.
- El último reporte puede tener hasta 24 h. Siempre va con su hora y en pasado: "Último reporte 3:05 PM: dentro del sitio". La vista no decide cuánto es "reciente".
- Un punto en el mapa solo sale de una lectura de QR de ronda, que sí trae coordenada, y con su hora.
- No deduce qué puesto está vacío: el servidor da quiénes están y cuántos puestos hay, no el nombre del que falta. Ese nombre lo trae la alerta, y llega con la segunda entrega.
- _(Cambió: ver `docs/disenos/vista-entradas-y-camaras.md`.)_ Las entradas y cámaras las da la base, con su coordenada, y se ponen desde el mapa.

**7. Mapa.** _(Cambió: ver `docs/disenos/vista-en-maquetas.md`.)_ MapLibre GL JS 6.23.1 (licencia BSD), servido desde nuestra página, con calles y edificios en 3D de OpenFreeMap (datos de OpenStreetMap, sin clave, con su crédito a la vista). Al servicio de mapas solo le llega qué zona se mira; nunca nombres ni datos. Gestos: un dedo mueve; dos dedos acercan, giran e inclinan; la página no se mueve con el dedo sobre el mapa. Los nombres se escriben como texto, nunca como HTML. Sin WebGL2, o si el mapa no carga, se avisa y queda la lista completa.

**8. En staging los sitios están corridos de lugar.** _(Cambió: ver `docs/disenos/vista-en-maquetas.md`.)_ `ci/anonimizar.sql` mueve las coordenadas entre 1 y 4 grados (más de 100 km). Es a propósito, por privacidad, y la vista no intenta deshacerlo: los sitios caerán en otra ciudad o en el mar, y la pantalla lo dice. **El mapa se juzga con la empresa Demo**, que no está corrida; las demás sirven para juzgar los datos y los roles.

**9. Datos de ejemplo.** _(Se quitaron: ver `docs/disenos/vista-sitios-modelados.md`.)_ Isaac pidió una sola entrada. Lo que se mira para juzgar el diseño son los dos sitios de la empresa Demo.

**10. Carga de staging.** Al abrir y cada 60 s, solo con la página a la vista. La presencia y quién va se piden solo del sitio abierto. Cada consulta se corta a los 25 s con el mismo `TimedClient` de la app. Ese tope no alcanza a entrar y renovar (`/auth/v1/`), así que `solo_mirar.dart` les pone el suyo, también de 25 s, sin tocar `TimedClient`. Una renovación cortada cuenta como falta de señal. No se pide otra vuelta mientras la anterior siga.

## Quién entra
Administrador, supervisor, monitoreo y súper admin, con correo y contraseña de staging. Qué ve cada uno lo limita la base, igual que hoy: administrador y supervisor por `private.sees_site`; monitoreo por `private.monitor_company`. La lista de sitios sale **solo** de `supervisor_overview`; la tabla `sites` solo agrega coordenada y empresa a los que vinieron ahí, y nunca suma uno. Las rondas salen de `public.site_rounds`, también para monitoreo (`docs/disenos/vista-ver-su-ronda.md`).
- **Supervisor que cubre monitoreo:** `supervisor_overview` le da solo los sitios que supervisa, aunque la tabla `sites` le deje leer todos. La vista enseña esos y lo dice; no lo arregla por su cuenta.
- **Súper admin:** elige una empresa. Sitios y formato de hora son de esa empresa; al cambiar se borra todo lo anterior y se pregunta de nuevo.
- **Al salir** o entrar con otra cuenta se borra todo lo cargado. La vista no usa lo que la app guarda en memoria sobre el rol (`currentCaseRole`), porque sobrevive al cambio de cuenta.
- **Isaac:** usa las cuentas de la empresa Demo (`docs/ci-y-entorno.md`). Para las demás empresas, las cuentas de la copia anonimizada; la contraseña es la que él mismo guardó en los secretos de GitHub (`STAGING_TEST_PASSWORD`). Si ya no la tiene, pone otra ahí y se vuelve a correr la carga de staging. No se escribe en el PR ni en el chat.

## Publicación
`.github/workflows/vista.yml`, aparte de `build.yml`:
- **En un PR** que toque la vista: compila, corre `e2e/vista.js` contra una base simulada y guarda las capturas. No publica y no usa secretos.
- **Al fusionar en `app-login`:** lo mismo y, si todo pasa, publica en un proyecto aparte de Cloudflare Pages, `saas-dag-vista`. Si algo falla, no publica y queda la versión anterior.
- Tope de 20 minutos. Nadie espera a este flujo: su falla no frena ni atrasa la web, el APK ni las migraciones. No migra ni escribe en staging.
- La página lleva `X-Robots-Tag: noindex` y la política del punto 2.

## Cómo se acaba
Mientras exista, no recibe funciones que la app no tenga. **Fecha límite: 28 de febrero de 2027.** Desde ese día la página solo dice que la prueba terminó. Alargarla pide cambiar este diseño.
- **Se aprueba:** un diseño nuevo la pasa a la app, empresa por empresa y reversible. Cuando quede probada, el PR final borra lo que reemplaza: para el administrador, la lista y el mapa de Sitios (`lib/screens/admin/sites_view.dart`, `lib/screens/sites/sites_board.dart`); para el supervisor, las tarjetas de su Inicio (`SiteGrid`); para monitoreo, su lista de Sitios. No reemplaza la ficha donde se edita el sitio, la conversación de la alerta ni el turno de monitoreo. En ese mismo PR se borran `lib/main_vista.dart`, `vista.yml`, la app aparte (`vista_android/`, `ci/vista-apk.sh`, `e2e/vista-apk.js`, `vista-apk.yml`), la dirección aparte y `solo_mirar.dart`.
- **Se descarta:** un PR borra `lib/main_vista.dart`, `lib/vista/`, `vista_web/`, `vista.yml`, la app aparte (`vista_android/`, `ci/vista-apk.sh`, `e2e/vista-apk.js`, `vista-apk.yml`), sus pruebas y la dirección.

## Segunda entrega: la lista de alertas
Espera a que se publique el PR 226 y, después, a un PR aparte que mueva `_part` a un lugar que usen la app y la vista, y corrija ahí mismo su falla conocida (supervisor y monitoreo ven en su lista una alerta que es solo del administrador). Llevará su propio diseño, y no se programa nada de ella antes. Ese diseño tiene que resolver: la alerta que ya subió vista por cada rol, la que el servidor da "en curso" aunque naciera roja, la empresa con el motor anterior, el pánico abierto y el aviso cuando hay más alertas que el tope de la consulta. Para leerla se agregarán a la lista cerrada la tabla de alertas y la pregunta del motor.

## Qué se borra
Nada: es una vista aparte y la de hoy sigue igual. Lo que se borra al terminar está en "Cómo se acaba".

## Qué más cambia
- `lib/main_vista.dart`, `lib/vista/`: nuevos.
- `vista_web/`: el mapa en JavaScript, la copia de MapLibre y las cabeceras. El flujo lo agrega solo a la web de la vista.
- `.github/workflows/vista.yml`: nuevo.
- `test/vista/`, `e2e/vista.js`: pruebas nuevas.
- `docs/mapa-de-pantallas.md`: una fila.
- Base de datos, funciones de servidor, permisos y Android: nada.

## Mensajes
| Cuándo | Qué se lee |
|---|---|
| Siempre, arriba | "Vista de prueba: no suena. Si hay una emergencia, use la app de siempre." |
| Con datos de staging, en el mapa | "En la base de pruebas los sitios están corridos de lugar a propósito." |
| Entra un guarda, cliente o residente | "Esta vista es para administrador, supervisor y monitoreo. Use la app de siempre." |
| Cuenta sin ficha, o cuenta o empresa desactivada | "Esta cuenta no está activa en la base de pruebas. Entre con otra." |
| Entra un supervisor, sobre la lista | "Ve los sitios que supervisa. Mientras cubre monitoreo salen todos los de la empresa." |
| Un supervisor mientras cubre monitoreo, sobre la lista | "Cubre monitoreo: ve todos los sitios de la empresa. Al terminar, solo los que supervisa." |
| Un supervisor mientras cubre, en la ficha de un sitio que no es suyo | Lo mismo que el operador de monitoreo: sin "En camino". Si no puede ver una foto, el texto de monitoreo |
| Supervisor sin sitios | "No tiene sitios asignados en la base de pruebas." |
| Correo o contraseña mal | "El correo o la contraseña no coinciden. Aquí van los de la base de pruebas, no los de siempre." |
| Staging caído o lento al entrar | "La base de pruebas no responde. No es su contraseña: intente en unos minutos." |
| La sesión se cerró | "Su sesión se cerró. Entre otra vez." |
| No cargó | La franja de siempre: "No se pudo actualizar", la hora del último dato bueno y Reintentar |
| Sin mapa 3D | "Este equipo no pudo abrir el mapa. La lista de sitios sigue completa." |
| Sitio sin coordenadas | "Este sitio no tiene ubicación guardada, por eso no sale en el mapa." |
| Guarda que reporta sin ubicación | "Último reporte 3:05 PM: sin ubicación." |
| Guarda sin reporte en 24 h | "Sin reportes en las últimas 24 horas." |
| Donde irá la lista de alertas | "La lista de alertas llega después. Aquí solo ve cuántas hay por sitio; para leerlas y atenderlas, use la app de siempre." |
| Pasada la fecha límite | "La vista de prueba terminó. Use la app de siempre." |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | `POST`, `PATCH`, `PUT` o `DELETE` a una tabla, archivos o una función de servidor: se corta antes de la red | `test/vista/solo_mirar_test.dart` |
| C2 | Cada renglón de la lista cerrada pasa | `test/vista/solo_mirar_test.dart` |
| C3 | Función por `GET` (también una de la lista), función fuera de la lista, tabla fuera de la lista (también la de alertas) y `HEAD`: se cortan | `test/vista/solo_mirar_test.dart` |
| C4 | Ruta válida en otro servidor, en la base real, por http o en otro puerto: se corta | `test/vista/solo_mirar_test.dart` |
| C5 | Cambiar la contraseña (`PUT /auth/v1/user`) y entrar por otro `grant_type`: se cortan | `test/vista/solo_mirar_test.dart` |
| C6 | Con la política puesta, un WebSocket y una petición de JavaScript a otra dirección: los bloquea el navegador. La dirección es inventada, no la real | `e2e/vista.js` |
| C7 | Ningún archivo de `lib/` fuera de `lib/vista/` y `lib/main_vista.dart` importa la vista | `test/vista/aparte_test.dart` |
| C8 | En `lib/vista/`, solo `vista_datos.dart` consulta al servidor o nombra campos de sus respuestas, y nunca nombra `cover_name` ni el código del QR | `test/vista/aparte_test.dart` |
| C9 | El color y la palabra de cada sitio son los que da `SiteLevels` con los mismos datos | `test/vista/vista_datos_test.dart` |
| C10 | Ficha del sitio: donde irá la lista sale su mensaje, y no se piden alertas ni se enseña ninguna inventada | `test/vista/vista_pantalla_test.dart` |
| C11 | Dos puestos y dos guardas: salen los dos nombres, cada uno en su puesto | `test/vista/vista_datos_test.dart` |
| C12 | Dos en camino y uno tarde: salen los dos y cuál va tarde; ninguno cuenta como presente | `test/vista/vista_datos_test.dart` |
| C13 | A Dos le dijeron "Ya no vaya" y `relief_status` ya no lo trae: Dos no aparece en ninguna parte | `test/vista/vista_datos_test.dart` |
| C14 | Alguien va y `relief_status` no trae el puesto, o quien mira es monitoreo: la palabra de `SiteLevels`, sin nombre, y monitoreo ni lo pide | `test/vista/vista_datos_test.dart` |
| C15 | Supervisor que cubre y ya llegó: sale "Cubre Ana desde 3:05 PM", tal como lo da el servidor, y el sitio no dice que alguien va en camino | `test/vista/vista_datos_test.dart` |
| C16 | Sitio en rojo: la franja que dice que esta vista no suena está a la vista en la lista, la ficha y el mapa completo | `test/vista/vista_pantalla_test.dart` |
| C17 | Reporte de hace 9 h "dentro": se lee en pasado y con su hora. Reporte sin ubicación y sin reportes: cada uno su mensaje. Ninguno pone un punto en el mapa | `test/vista/vista_datos_test.dart` |
| C18 | Falla una carga, entera o en parte: se conserva lo visto, sale la franja y ningún sitio queda en verde | `test/vista/vista_pantalla_test.dart` |
| C19 | Lista vacía por carga buena y por fallo: se leen distinto | `test/vista/vista_pantalla_test.dart` |
| C20 | Entra un guarda, un cliente o un residente: mensaje y ninguna consulta de sitios | `test/vista/vista_pantalla_test.dart` |
| C21 | Cuenta sin ficha, cuenta desactivada, empresa desactivada y supervisor sin sitios: cada uno su mensaje | `test/vista/vista_pantalla_test.dart` |
| C22 | Supervisor que cubre monitoreo: la lista y el mapa enseñan los que da `supervisor_overview` (los suyos; mientras cubre, todos los activos, con `mine` en falso en los ajenos), y la pantalla dice por qué. En la ficha de un sitio ajeno no se pide quién va en camino ni los nombres (la base no se los da a monitoreo) y no sale ningún error; si el relevo termina con ella abierta, vuelve a la lista | `test/vista/vista_datos_test.dart`, `test/vista/vista_pantalla_test.dart` |
| C23 | Súper admin cambia de empresa: sitios y formato de hora se piden de nuevo y no queda nada de la anterior, ni una respuesta que llegue tarde | `test/vista/vista_datos_test.dart` |
| C24 | Sale y entra otra cuenta: no queda nada de la primera, ni una respuesta que llegue tarde | `test/vista/vista_datos_test.dart` |
| C25 | Consulta que no contesta: se corta a los 25 s, y mientras siga no sale otra vuelta | `test/vista/vista_datos_test.dart` |
| C26 | Staging caído al entrar, y staging que no contesta (se corta a los 25 s): no dice que la contraseña está mal | `test/vista/vista_pantalla_test.dart` |
| C27 | Página quieta más de lo que dura el permiso: se renueva sola y sigue. Si la sesión se cerró, vuelve a la entrada y lo dice. Sin señal, o con una renovación que no contesta y se corta a los 25 s, no saca a nadie | `test/vista/vista_pantalla_test.dart` |
| C28 | Con la página oculta no se pide nada; al volver, se actualiza | `test/vista/vista_pantalla_test.dart` |
| C29 | Empresa en 12 h y en 24 h: todas las horas salen en su formato | `test/vista/vista_pantalla_test.dart` |
| C30 | A 360 y 1280 px, con nombres largos, muchos sitios y ninguno: nada se corta ni se sale | `test/vista/vista_pantalla_test.dart` |
| C31 | Sitio sin coordenadas: está en la lista, no en el mapa, y dice por qué | `test/vista/vista_datos_test.dart` |
| C32 | _Cambió: es M17 en `vista-sitios-modelados.md`._ | `test/vista/ejemplo_test.dart` |
| C33 | Ninguna petición sale de la página salvo a la base de pruebas, y la franja se lee en la lista, la ficha y el mapa completo | `e2e/vista.js` |
| C34 | _Se quitó con el ejemplo: son M2 y M12 en `vista-sitios-modelados.md`._ | `test/vista/vista_datos_test.dart` |
| C35 | Tocar un sitio en el mapa o en la lista abre la misma ficha | `e2e/vista.js` |
| C36 | A 360 px: arrastrar sobre el mapa mueve el mapa y no la página; arrastrar la lista no mueve el mapa; el mapa completo tiene su salida a la vista | `e2e/vista.js` |
| C37 | Sin WebGL2, o el mapa no carga: aviso, y la lista sigue sirviendo | `e2e/vista.js` |
| C38 | Un sitio llamado `<b>Ejemplo</b>`: se lee tal cual, no se interpreta | `e2e/vista.js` |
| C39 | Un día antes de la fecha límite funciona; ese día solo dice que terminó y no pide nada | `test/vista/vista_pantalla_test.dart` |

## Decidido por Claude
Ninguno cambia quién puede hacer algo, a quién le suena ni quién responde.
- Mapa con MapLibre y OpenFreeMap, en lugar del 3D dibujado a mano del diseño. OpenFreeMap no promete disponibilidad: para una prueba alcanza, y antes del cambio definitivo se decide de nuevo.
- Entrada solo con correo y contraseña; Google pide registrar la dirección nueva.
- Sin fotos de las personas: van las iniciales. (Después Isaac pidió la foto: `vista-foto-e-incidentes.md`.)
- Dirección pública: quien no tenga cuenta solo ve la entrada.
- La fecha límite del 28 de febrero de 2027.
