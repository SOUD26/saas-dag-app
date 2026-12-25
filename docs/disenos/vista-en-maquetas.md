# Diseño: la vista de prueba en maquetas 3D

Cambia **cómo se ve** la vista de prueba (`docs/disenos/vista-de-prueba.md`): del mapa de calles a las maquetas 3D del boceto que Isaac pulió. Isaac lo eligió el 2026-12-24 ("Sí, igual al artefacto", `cmsg_01TX43QbsF339eUqDUfQV4Wu3JyLTJMvJxsPH9sBNzxbaG`). Reemplaza de aquel diseño los puntos 7 y 8, y del punto 6 dónde se dibuja a los guardas. Todo lo demás sigue igual: aparte, solo mirar, lista cerrada, un solo archivo con las respuestas del servidor, quién entra, publicación y fecha límite.

## Causa raíz
La vista tenía que enseñar el diseño del boceto para juzgarlo, y enseña otro. Nace en la pantalla: se cambió la escena 3D por un mapa de calles porque la base solo guarda centro y radio de cada sitio, no sus edificios. Quedó escrito en "Decidido por Claude" del PR y no se le dijo a Isaac. De ahí salen también dos fallas vistas en el teléfono: de lejos los sitios y las iniciales se enciman, y un guarda puede salir dos veces, en su puesto y en su última lectura de QR.

## Función dueña de la regla
Ninguna: cambia el dibujo; quién está, qué urge, su color y su palabra los siguen decidiendo las dueñas de hoy.

## Cómo se ve
**1. Todos los sitios.** Cada sitio es una maqueta sobre su base de esquinas redondas, todas del mismo tamaño y en cuadrícula, en el orden de la lista (los que urgen primero). No es un mapa: no dice qué sitio queda cerca de cuál. Encima, su letrero: el nombre y "2 de 3" (guardas de turno y puestos), o la palabra de `SiteLevels` cuando no está en orden. Rojo y naranja pintan el letrero entero. Si dos letreros se enciman queda a la vista el del sitio que va primero; el otro sale al acercarse.

**2. Un sitio.** Al tocarlo, la cámara va a su maqueta: guardas con un color por persona y su nombre, puntos de ronda numerados y las lecturas de QR con su hora. Al tocar un guarda se abre su ficha, con lo mismo que hoy se lee de él en la del sitio.

**3. De dónde sale cada maqueta**

| Sitio | Edificios y árboles | Entradas, salidas y cámaras | Dónde se dibuja a los guardas |
|---|---|---|---|
| De ejemplo | Maqueta hecha a mano, las del boceto | Sí: verde, rojo, azul, y lo que alcanza a ver cada cámara | En su puesto; las posiciones son parte del ejemplo |
| De staging, con ubicación | Edificios, calles y áreas verdes del mapa público alrededor de su centro, con el mismo estilo, y el círculo de su radio | No: la base no las guarda, y la ficha lo dice | Juntos en el centro; la ficha dice que la base no da su punto exacto |
| De staging, sin ubicación | Base vacía | No | Juntos en el centro |
| De staging, si el mapa público no contesta | Base con el círculo del radio | No | Juntos en el centro |

Cada guarda se dibuja **una sola vez**. Una lectura de QR marca el punto leído y su hora; no dibuja otra figura.

**4. El recorrido.** En el ejemplo, al tocar a un guarda con ronda se dibuja la línea de puntos que une sus lecturas. En staging no se dibuja: la base guarda las lecturas, no por dónde caminó.

**5. Teléfono y PC.** En el teléfono la escena ocupa la pantalla y abajo hay un panel que sube con la lista o la ficha; el panel nunca tapa la escena: la escena se achica. En PC el panel va a la derecha. Botones sobre la escena: acercar, alejar, mapa completo y "Ver plano" (la misma escena vista desde arriba, con el norte arriba).

**6. Gestos.** Un dedo mueve; dos dedos acercan y giran, y el giro empieza solo cuando es a propósito. En PC, arrastrar mueve, la rueda acerca y con el botón derecho se gira. La página nunca se mueve con el dedo sobre la escena. La cámara no tiene perspectiva (ortográfica), para que arrastrar no se sienta como acercar.

## Cómo está hecho
- `vista_web/mapa.js` conserva su contrato con `lib/vista/vista_mapa_web.dart`: recibe datos ya resueltos y devuelve toques. No consulta al servidor ni decide colores, palabras o quién está. Todo texto entra con `textContent`.
- three.js 0.160.0 (licencia MIT) servido desde nuestra página, en lugar de MapLibre. No se agrega nada a `pubspec.yaml`.
- El mapa público sigue siendo OpenFreeMap (datos de OpenStreetMap, con su crédito a la vista cuando se dibuja un sitio con ellos). Se piden solo los cuadros alrededor de cada sitio, por la misma dirección que la política (CSP) ya permite; nunca nombres ni datos. Con los datos de ejemplo no se pide nada. La política no se abre: `connect-src` queda igual.
- Lo que trae el cuadro se trata como dato ajeno: solo se leen números, con topes de edificios y de tamaño; lo que venga roto se descarta y queda la base con el círculo.
- El dibujo se rehace solo cuando algo cambia, no de continuo, para no gastar batería. Con "reducir movimiento" la cámara salta sin animación.
- En staging los sitios anonimizados están corridos de lugar: sus edificios son los de otro lugar, y la pantalla lo dice.
- Las posiciones y marcas del ejemplo viven en `vista_web/maquetas.js`, separadas de las respuestas inventadas (`lib/vista/ejemplo.dart`), porque el servidor no las da. Se usan solo si la fuente es el ejemplo.

## Qué se borra
- `vista_web/maplibre/maplibre-gl.mjs`, `vista_web/maplibre/maplibre-gl-shared.mjs`, `vista_web/maplibre/maplibre-gl-worker.mjs`, `vista_web/maplibre/maplibre-gl.css` y `vista_web/maplibre/LICENSE.txt`.
- En `vista_web/mapa.js`: el mapa de calles, el anillo por sitio y las iniciales alrededor del disco.

## Qué más cambia
- `vista_web/mapa.js`, `vista_web/mapa.css`, `vista_web/index.html`: la escena. Nuevos `vista_web/maquetas.js` (las del ejemplo), `vista_web/plano_publico.js` (edificios del mapa público) y `vista_web/three/`.
- `vista_web/_headers`: se quita lo que solo usaba MapLibre (`worker-src`, `blob:` y las imágenes de OpenFreeMap). Se cierra, no se abre.
- `lib/vista/vista_pantalla.dart`, `lib/vista/vista_sitios.dart`, `lib/vista/vista_mapa.dart`, `lib/vista/vista_estado.dart`: el panel, la ficha del guarda y los datos que recibe la escena.
- `lib/vista/ejemplo.dart`: puestos y puntos que casan con las maquetas.
- `docs/disenos/vista-de-prueba.md`: una nota en los puntos 6, 7 y 8 que manda aquí. `docs/mapa-de-pantallas.md`: su fila.
- Base de datos, funciones de servidor, permisos, Android, la web y el APK de siempre: nada.

## Mensajes
Todos los de `docs/disenos/vista-de-prueba.md` siguen, menos dos que cambian y cuatro que se agregan. Los leen por igual administrador, supervisor, monitoreo y súper admin.

| Cuándo | Qué se lee |
|---|---|
| Sitio de staging con edificios del mapa público | "Edificios del mapa público. En la base de pruebas algunos sitios están corridos de lugar, así que pueden no ser los suyos." |
| Sitio sin ubicación | "Este sitio no tiene ubicación guardada, por eso su maqueta está vacía." |
| Sitio de staging, en la ficha | "Las entradas y las cámaras todavía no se guardan en la base." |
| Sitio de staging con guardas | "La base no da el punto exacto de cada guarda: se dibujan juntos en el centro." |
| El mapa público no contesta | "No se pudieron cargar los edificios de este sitio." |
| Ficha de una cámara del ejemplo | "La app no muestra el video." |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C40 | Ejemplo, con teléfono y PC: hay una maqueta y un letrero por cada sitio de la lista, también el que no tiene ubicación, y ninguna petición sale de la propia página | `e2e/vista.js` |
| C41 | El letrero dice "2 de 3" con el sitio en orden y la palabra de `SiteLevels` cuando no; su color es el que manda la vista | `test/vista/vista_datos_test.dart` |
| C42 | Letreros encimados, con 6 y con 30 sitios: queda el que va primero, y ninguno sale cortado del borde | `e2e/vista.js` |
| C43 | Tocar un guarda en la escena o en la ficha del sitio abre la misma ficha de guarda, y "atrás" vuelve al sitio | `e2e/vista.js` |
| C44 | Un guarda con lectura de QR sale una sola vez en la escena, y la lectura con su hora | `e2e/vista.js` |
| C45 | Sitio de staging: a la escena no le llegan entradas, cámaras, posiciones de guardas ni recorrido, y la ficha dice qué falta | `test/vista/vista_pantalla_test.dart` |
| C46 | Los datos de ejemplo sí las llevan, y al pasar a staging no queda ninguna | `test/vista/vista_datos_test.dart` |
| C47 | Sitio de staging con ubicación: pide solo los cuadros de su zona, dibuja edificios y enseña el crédito del mapa | `e2e/vista.js` |
| C48 | El mapa público no contesta, contesta basura o contesta un cuadro enorme: queda la base con el círculo, el aviso, y la escena y la lista siguen | `e2e/vista.js` |
| C49 | A 360 px: un dedo mueve la escena y no la página ni el panel; dos dedos acercan; girar pide un giro a propósito | `e2e/vista.js` |
| C50 | A 360 px: el panel sube y baja con el dedo y con un botón, y nunca tapa la escena | `e2e/vista.js` |
| C51 | "Ver plano" pone la cámara desde arriba con el norte arriba, y vuelve | `e2e/vista.js` |
| C52 | Quieta, la escena no dibuja: cero cuadros en 2 segundos | `e2e/vista.js` |
| C53 | Sin WebGL2, o si el 3D se cae a medio uso: el aviso de siempre, y la lista completa sirve | `e2e/vista.js` |
| C54 | Un sitio, un guarda y un punto llamados `<b>Ejemplo</b>`: se leen tal cual | `e2e/vista.js` |
| C55 | Entrar a otra empresa o salir: no queda ninguna maqueta de la anterior, ni un cuadro que llegue tarde | `e2e/vista.js` |
| C56 | La política publicada no permite nada que la anterior no permitiera, y la página abre sin errores con ella | `e2e/vista.js` |

## Decidido por Claude
Ninguno cambia quién puede hacer algo, a quién le suena ni quién responde. Se le muestran a Isaac antes de fusionar.
- Los sitios van en cuadrícula, no en su lugar geográfico, como en el boceto.
- Los edificios de los sitios verdaderos salen del mapa público, sin dibujarlos a mano.
- Las lecturas de QR en lugar de una segunda figura del guarda.
- El sitio grande del boceto no entra: es un lugar real y el repositorio es público. En su lugar queda uno inventado.
- La ronda caminando con su hora, la ruta del supervisor, marcar entradas y cámaras, y "qué ve el cliente" no entran aquí: son otras pantallas del boceto y cada una llevará lo suyo.
- Solo modo claro, como la app.
