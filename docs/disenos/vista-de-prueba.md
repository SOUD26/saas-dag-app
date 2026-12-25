# Diseño: vista de prueba, solo para mirar

Pantalla nueva de sitios, guardas, turnos y alertas sobre un mapa 3D. Vive aparte, en su propia dirección y sobre **staging**. La app de hoy, su web y su APK no cambian. Encenderla para una empresa, editar desde el mapa y usarla con la base real quedan fuera: cada cosa llevará su propio diseño.

## Causa raíz
No corrige una falla: es una vista nueva. El riesgo que hay que evitar es el de siempre en este proyecto, la **misma regla decidida en dos lugares**. Una pantalla nueva que calcule por su lado quién está en el puesto o qué urge volvería a crearlo. Por eso esta vista no calcula: enseña lo que ya contestan las dueñas de hoy. Si le falta un dato, lo dice en pantalla.

## Función dueña de la regla
- Qué puede salir de la vista hacia el servidor (solo lecturas): `lib/vista/solo_mirar.dart`
- A qué base se conecta (solo staging): `lib/vista/solo_mirar.dart`
- Quién está de turno, su turno, su relevo y el próximo: `public.supervisor_overview`
- Avisos sin respuesta y casos abiertos de cada sitio: `public.sites_attention`
- Si el guarda está dentro del sitio y cuándo dio señal: `public.site_guard_presence`
- Grupo, color y puesto de cada alerta: `public.alert_card`
- Color y palabra de cada sitio: `lib/screens/supervisor/site_board.dart`
- Qué sitios y alertas ve cada persona: `private.sees_site`

## Cómo decide
**1. Aparte de verdad.** Otro punto de entrada, `lib/main_vista.dart`, y su carpeta `lib/vista/`. `lib/main.dart` y las pantallas de hoy no importan nada de ahí, así que el APK y la web de hoy no la llevan. No se agrega ninguna librería a `pubspec.yaml`, porque entraría también al APK.

**2. Solo mirar, por construcción.** Todo lo que la vista pide pasa por un único cliente, `lib/vista/solo_mirar.dart`, con una lista cerrada:
- leer tablas (`GET`);
- las funciones de lectura `supervisor_overview`, `sites_attention`, `site_guard_presence` y `alert_engine_on`;
- entrar, renovar la sesión y salir.

Cualquier otra petición se corta en el teléfono o la PC, antes de salir a la red. No depende de que nadie olvide quitar un botón. No usa avisos push, cola del guarda, pánico ni anotador de fallos: todos escriben.

**3. Solo staging.** Si la compilación no trae la dirección de staging, la vista no arranca y dice por qué. Los valores de fábrica de `lib/config.dart` son los de la base real, y ese olvido es el que se cierra aquí.

**4. Un solo archivo con las respuestas del servidor.** `lib/vista/vista_datos.dart` reúne las consultas y los nombres de los campos. Usa lo que ya existe: `loadSiteBoard()`, `SiteLevels`, `AlertCard` y `AlertEngine`. Los PR 224, 225, 226 y 237 cambian esas respuestas: si algo se mueve, se corrige en ese archivo y en ningún otro.

**5. Lo que no se sabe se dice.** El servidor contesta si el guarda está dentro del sitio y a cuántos metros del centro, pero **no su punto exacto**. La vista no lo inventa: pone a los guardas en una fila sobre su sitio y escribe "Dentro del sitio, a 12 m del centro, hace 2 min". Un punto en el mapa solo sale de una lectura de QR de ronda, que sí trae coordenada, y con su hora. Entradas y cámaras no existen en la base y no se dibujan.

Tampoco deduce qué puesto está vacío: el servidor da quiénes están y cuántos puestos hay, no el nombre del que falta. Ese nombre lo trae la alerta "Puesto sin guarda · Portón" (`alert_card`), y de ahí se toma. Quién va en camino sale de la puntualidad del sitio y de la propia alerta.

**6. Mapa.** MapLibre GL JS 6.23.1 (licencia BSD), servido desde nuestra propia dirección, con calles y edificios en 3D de OpenFreeMap (datos de OpenStreetMap, sin clave). Gestos: un dedo mueve; dos dedos acercan, giran e inclinan. Al servicio de mapas solo le llega qué zona se mira, igual que hoy con OpenStreetMap; nunca nombres ni datos. Si el teléfono no puede con el 3D, o el mapa no carga, se avisa y queda la lista completa, que no depende del mapa.

**7. Datos de ejemplo.** Los turnos de staging son una copia vieja y casi todo saldrá "sin guarda". Para poder mirar la pantalla llena, la entrada ofrece "Ver con datos de ejemplo": respuestas inventadas, guardadas en la app con la misma forma que las del servidor. No tocan la red ni escriben en staging, y una franja fija dice "Datos de ejemplo". Las mismas respuestas sirven para las pruebas.

**8. Carga de staging.** Al abrir y cada 60 s, solo con la página a la vista. La presencia se pide solo del sitio abierto. Sin conexiones en vivo.

**9. Su dirección.** Un flujo nuevo, `.github/workflows/vista.yml`, compila `lib/main_vista.dart` y lo publica en un proyecto aparte de Cloudflare Pages, `saas-dag-vista`. No toca `build.yml`, no migra y no escribe en staging.

## Quién entra
Administrador, supervisor, monitoreo y súper admin, con correo y contraseña de staging. Cada uno ve lo mismo que hoy, porque lo limita la base. Guarda, cliente y residente ven un mensaje y nada más. Monitoreo no ve los puntos de ronda, porque hoy la base no se los da; la ficha lo dice.

## Qué se borra
Nada: es una vista aparte y la de hoy sigue igual. La de hoy se borrará en el PR que haga el cambio.

## Qué más cambia
- `lib/main_vista.dart`, `lib/vista/`: nuevos.
- `vista_web/`: el mapa en JavaScript y la copia de MapLibre. El flujo lo agrega solo a la web de la vista.
- `.github/workflows/vista.yml`: nuevo.
- `test/vista/`, `e2e/vista.js`: pruebas nuevas.
- `docs/mapa-de-pantallas.md`: una fila.
- Base de datos, funciones de servidor, permisos y Android: nada.

## Mensajes
| Cuándo | Qué se lee |
|---|---|
| Siempre, arriba | "Vista de prueba, solo para mirar. Lo que ve es de la base de pruebas." |
| Con datos de ejemplo | "Datos de ejemplo: ni los sitios ni las personas existen." |
| Entra un guarda, cliente o residente | "Esta vista es para administrador, supervisor y monitoreo. Use la app de siempre." |
| Correo o contraseña mal | "El correo o la contraseña no coinciden. Aquí van los de la base de pruebas, no los de siempre." |
| No cargó | La franja de siempre: "No se pudo actualizar", la hora del último dato bueno y Reintentar |
| Sin mapa 3D | "Este equipo no pudo abrir el mapa. La lista de sitios sigue completa." |
| Sitio sin coordenadas | "Este sitio no tiene ubicación guardada, por eso no sale en el mapa." |
| Guarda sin señal reciente | "Sin ubicación reciente" y la hora de la última señal, si la hay |
| Alerta abierta en la ficha | "Para atenderla, use la app de siempre: aquí solo se mira." |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| V1 | Un `POST`, `PATCH`, `PUT` o `DELETE` a una tabla, una función fuera de la lista, una función de servidor o un archivo: se corta antes de salir a la red | `test/vista/solo_mirar_test.dart` |
| V2 | Leer una tabla, las cuatro funciones de lectura, entrar, renovar y salir: pasan | `test/vista/solo_mirar_test.dart` |
| V3 | Compilada con la dirección de la base real, o sin dirección: no arranca, no pide nada y dice por qué | `test/vista/solo_mirar_test.dart` |
| V4 | Ningún archivo de `lib/` fuera de `lib/vista/` y `lib/main_vista.dart` importa la vista | `test/vista/aparte_test.dart` |
| V5 | Dentro de `lib/vista/`, solo `vista_datos.dart` consulta al servidor o nombra campos de sus respuestas | `test/vista/aparte_test.dart` |
| V6 | El color y la palabra de cada sitio son los mismos que da `SiteLevels` con los mismos datos | `test/vista/vista_datos_test.dart` |
| V7 | Una alerta que nació roja y el servidor contesta "en curso": sale en "En curso" con el color del servidor, no en rojo | `test/vista/vista_datos_test.dart` |
| V8 | Empresa con el motor nuevo apagado (sin grupo ni color): sigue la regla de siempre de `AlertCard` | `test/vista/vista_datos_test.dart` |
| V9 | Sitio con dos puestos y dos guardas: salen los dos nombres, cada uno en su puesto | `test/vista/vista_datos_test.dart` |
| V10 | Dos puestos, un guarda y alerta de puesto sin guarda con alguien en camino: sale el guarda presente, la alerta con su puesto y quién va, y quien va no cuenta como presente. Sin esa alerta, la vista no dice que falta nadie | `test/vista/vista_datos_test.dart` |
| V11 | Guarda sin señal en 24 h: "Sin ubicación reciente", sin punto en el mapa | `test/vista/vista_datos_test.dart` |
| V12 | Falla una carga, entera o en parte: se conserva lo visto, sale la franja y ningún sitio queda en verde | `test/vista/vista_pantalla_test.dart` |
| V13 | Lista vacía por carga buena y lista vacía por fallo: se leen distinto | `test/vista/vista_pantalla_test.dart` |
| V14 | Entra un guarda, un cliente o un residente: mensaje y ninguna consulta de sitios | `test/vista/vista_pantalla_test.dart` |
| V15 | A 360 y 1280 px, con nombres largos, muchos sitios y ninguno: nada se corta ni se sale | `test/vista/vista_pantalla_test.dart` |
| V16 | Sitio sin coordenadas: está en la lista, no en el mapa, y dice por qué | `test/vista/vista_datos_test.dart` |
| V17 | Datos de ejemplo: cero peticiones a staging y la franja siempre a la vista | `e2e/vista.js` |
| V18 | Tocar un sitio en el mapa o en la lista abre la misma ficha; mapa completo y volver funcionan en teléfono y en PC | `e2e/vista.js` |
| V19 | El mapa no carga: aviso, y la lista sigue sirviendo | `e2e/vista.js` |
| V20 | Con la página oculta no se pide nada; al volver, se actualiza | `test/vista/vista_pantalla_test.dart` |
| V21 | Sesión vencida: se renueva sola; si no se puede, vuelve a la entrada y lo dice | `test/vista/vista_pantalla_test.dart` |

## Decidido por Claude
Ninguno cambia quién puede hacer algo, a quién le suena ni quién responde.
- Datos de ejemplo dentro de la app, en lugar de sembrar turnos en staging.
- Mapa con MapLibre y OpenFreeMap, en lugar de llevar el 3D dibujado a mano del diseño: así cualquier sitio sale con sus calles y edificios. OpenFreeMap no promete disponibilidad; para una prueba alcanza y antes del cambio definitivo se decide de nuevo.
- Entrada solo con correo y contraseña; Google pide registrar la dirección nueva.
- Sin fotos de las personas en esta primera versión: van las iniciales.
- Dirección pública, pero sin datos sin entrar: quien no tenga cuenta solo puede ver el ejemplo.
