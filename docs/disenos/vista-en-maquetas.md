# Diseño: la vista de prueba en maquetas 3D

Cambia **cómo se ve** la vista de prueba (`docs/disenos/vista-de-prueba.md`): del mapa de calles a las maquetas 3D del boceto que Isaac pulió. Isaac lo eligió el 2026-12-24 ("Sí, igual al artefacto", `cmsg_01TX43QbsF339eUqDUfQV4Wu3JyLTJMvJxsPH9sBNzxbaG`). Reemplaza de aquel diseño los puntos 7 y 8, y del punto 6 dónde se dibuja a los guardas. Todo lo demás sigue igual: aparte, solo mirar, lista cerrada, un solo archivo con las respuestas del servidor, quién entra, publicación y fecha límite.

## Causa raíz
La vista tenía que enseñar el diseño del boceto para juzgarlo, y enseña otro. Nace en la pantalla: se cambió la escena 3D por un mapa de calles porque la base solo guarda centro y radio de cada sitio, no sus edificios. Quedó escrito en "Decidido por Claude" del PR y no se le dijo a Isaac. De ahí salen también dos fallas vistas en el teléfono: de lejos los sitios y las iniciales se enciman, y un guarda puede salir dos veces, en su puesto y en su última lectura de QR.

## Función dueña de la regla
Ninguna: cambia el dibujo; quién está, qué urge, su color y su palabra los siguen decidiendo las dueñas de hoy.

## Cómo se ve
**La medida es el boceto.** Con los datos de ejemplo la vista queda igual a él: mismos sitios, maquetas, colores, textos y disposición, en teléfono y en PC. Isaac lo pidió así: "El diseño exactamente como está el artefacto me gusta" (`cmsg_01TX43QbsF339eUqDUfQV4WuEe1kYPV83C81wUNU9J671B`). Lo que queda distinto está en "En qué se aparta del boceto", con su motivo. Con un sitio de verdad, lo que la base no guarda **se dice en pantalla y no se inventa**.

**1. Todos los sitios.** Cada sitio es una maqueta sobre su base. No es un mapa: no dice qué sitio queda cerca de cuál. En PC el ejemplo conserva la composición del boceto; todo lo demás va en filas, lo urgente primero, y la escena prueba cuántas por fila dejan las maquetas más grandes. **Nada tapa a nada:** el letrero de cada sitio va debajo de su base y nunca es más ancho que ella, los avisos se leen en la ficha y no sobre la escena, y los botones van en una sola fila abajo. Si son tantos que cada base quedaría de menos de 48 px, se quedan de 48 y los últimos se ven arrastrando. Rojo y naranja pintan el letrero entero y el borde de la base.

**Cuántos guardas.** En staging el letrero dice "2 de turno" y la ficha "2 guardas de turno", nunca "2 de 3": el servidor cuenta puestos, y un puesto puede pedir dos guardas. El "3 de 4" del ejemplo es un texto del boceto, no una cuenta.

**Siempre en claro**, aunque el teléfono esté en oscuro: "Me gustó el modo blanco más que el negro" (Isaac, `cmsg_01TX43QbsF339eUqDUfQV4WuLATXNXdfRcNwu9nZqEQHfh`).

**2. Un sitio.** Al tocarlo, la cámara va a su maqueta: guardas con un color por persona, puntos de ronda numerados y las lecturas de QR con su hora. Al tocar un guarda se abre su ficha.

**3. De dónde sale cada maqueta**

| Sitio | Edificios y árboles | Entradas, salidas y cámaras | Dónde se dibuja a los guardas |
|---|---|---|---|
| De ejemplo | Maqueta hecha a mano, la del boceto | Sí: con su color y su palabra, y lo que alcanza a ver cada cámara | En su puesto; las posiciones son parte del ejemplo |
| De staging, con ubicación | Edificios, calles y áreas verdes del mapa público alrededor de su centro, y el círculo de su radio | No: la base no las guarda, y la ficha lo dice | En fila, fuera de la maqueta; la escena dice que no se sabe en qué punto están |
| De staging, sin ubicación, o si el mapa público falla | Base vacía, con el círculo si hay radio, y el aviso de por qué | No | Igual, en fila |

Cada guarda se dibuja **una sola vez**, y ninguno entre los edificios de un sitio de staging: una figura ahí se lee como "está en ese lugar". Una lectura de QR marca el punto leído y su hora; no dibuja otra figura. Quien va en camino no se dibuja; quien cubre se nombra en la ficha. El nombre de un guarda de la fila nunca queda encima de la maqueta ni de la figura de otro; si no cabe, queda su figura, y su nombre sale al tocarla y está siempre en la ficha del sitio.

**Lo que no cabe en la maqueta se dice.** La base alcanza un poco más que el radio del sitio. Un punto de ronda o una lectura de QR más lejos no se dibuja, y la ficha dice cuál. Qué cae dentro lo decide solo `enMaqueta` (`lib/vista/vista_mapa.dart`), que usan la ficha y la escena.

Del mapa público no se adorna nada: ni árboles, ni ventanas, ni puertas. Los edificios se levantan a la misma escala que el suelo. Uno sin altura en el mapa sale liso, de 5 m, y el aviso dice "alturas aproximadas". En un sitio enorme llevan un alto mínimo, el justo para distinguirse de una calle.

**Si el mapa público falla** se vuelve a pedir solo, con cada actualización de los datos (60 s) y al abrir el sitio. Viendo todos los sitios se piden los edificios de los primeros 40; los demás, al abrir cada uno. Las dos cosas se dicen.

**4. Escala.** Los guardas del sitio grande van a escala, con un mínimo para verse. En staging la fila está fuera del mapa y no lleva su escala: tiene un solo tamaño. La zona de toque es siempre mayor que la figura.

**5. Colores por persona.** Ocho (`kTintes`), ninguno igual a los de estado ni a los de entradas; el mismo en la escena, la lista y la ficha, y no cambia al actualizar. Con más de ocho guardas en un sitio se repiten.

**6. El recorrido.** En el ejemplo, al tocar a un guarda con ronda sale su recorrido numerado. En staging no: la base guarda las lecturas, no por dónde caminó.

**7. Teléfono y PC.** En el teléfono la escena ocupa la pantalla y la ficha sube desde abajo, a media pantalla o completa; con el mapa completo queda recogida y al tocar un guarda vuelve a media. En PC la ficha es una tarjeta a la derecha y sigue ahí con el mapa completo. Arriba hay una sola franja, siempre: qué es, que no suena, qué usar en una emergencia y "Salir". Botones, en el teléfono en una fila encima de la ficha: acercar, alejar, mapa completo, "Ver plano" (desde arriba, con el norte arriba), girar (en PC) y "Volver a encuadrar", que sale cuando la escena se movió.

**8. Gestos.** Un dedo mueve; dos dedos acercan, y giran solo cuando el giro es a propósito. Gira la vuelta entera. En PC, arrastrar mueve, la rueda acerca y con el botón derecho se gira. La página nunca se mueve con el dedo sobre la escena, y la escena no se puede perder de vista. Sin perspectiva (cámara ortográfica), para que arrastrar no se sienta como acercar.

**9. Al actualizar**, cada 60 s: la cámara no se mueve, la ficha no se cierra y no se piden otra vez los cuadros del mapa. Si el guarda abierto salió de turno, su ficha lo dice y suelta sus datos.

## La empresa Demo, viva
Con nadie de turno todos sus sitios salían en naranja. `supabase/staging/demo-viva.sql` (solo staging, después de `demo.sql`) le pone ocho guardas inventados y un reloj, `demo-viva`, que cada 3 minutos hace lo que ya debería haber pasado: crea los turnos de los próximos días, pasa el relevo a las 7:00 y a las 19:00, reporta como el teléfono y lee los puntos de ronda. Así no se vence. Escribe solo en los cuatro puestos de la Demo. **Manda quién tiene el puesto ahora:** si lo recibe una persona, es suyo hasta que lo entregue, y dos minutos después vuelve el inventado. Es la única excepción a "en reposo el staging solo deja relojes diarios" (dueña: `ci/staging-relojes.sql`): tarda unos 30 ms por vuelta.

En reposo no abre alertas, porque los relojes que las abren están apagados en staging. Cuando una prueba los prende:
- **Bodegas** sigue en amarillo: la falta de los bomberos nace con su aviso ya dado (`private.site_emergency_gap`), y no se le abre "Sitio sin números de emergencia".
- **Oficinas** abre "El guarda no ha iniciado su turno" a los 10 minutos de cada cambio de turno, y se cierra sola a los 18, cuando llega: es lo que hace la app con quien llega tarde.
- **Si una persona recibe un puesto** sin que el inventado se lo entregue, sale "Relevo sin entrega", como con cualquier guarda. La cierra el administrador Demo.

## Qué dice la ficha del guarda
- **Ejemplo:** la del boceto, con retrato dibujado, dónde está, horario, relevo, última señal, batería, cámara que lo ve, faltas, documentos, recorrido e incidentes.
- **Staging:** nombre, puesto, desde cuándo, horario, relevo, a quién cubre, último reporte con su hora y lecturas de ronda. Al final, "Lo que falta". Foto e incidentes los pidió Isaac: necesitan que el servidor los entregue y no caben en la lista cerrada de esta vista. Se le dice al entregar.

## En qué se aparta del boceto
| Qué | Por qué |
|---|---|
| Una franja arriba | Dice de quién son los datos (o "Ejemplo: nada de esto existe") y que no suena: sin ella alguien puede creer que lo ve de verdad |
| En el teléfono, los sitios en filas y no en la composición del boceto | A ese ancho se tapaban entre ellos. El boceto se cambió igual |
| Sin las otras pestañas del boceto (alertas, guarda, supervisores, cliente) | Cada una llevará lo suyo |
| Sin botones que cambian o llaman: marcar entradas, cámaras o recorridos, mover, quitar, llamar, escribir | Esta vista solo mira; un botón muerto no se pone |
| Sin los interruptores "Ejemplo de…" | Eran para contar la historia del boceto; la vista ya trae la alerta del ejemplo |
| El sitio grande tiene otro nombre, otra dirección y otra forma | El del boceto es un lugar real y el repositorio es público |
| Otras coordenadas en los puntos de recorrido | Las del boceto también eran de un lugar real |

## Cómo está hecho
- `vista_web/mapa.js` conserva su contrato con `lib/vista/vista_mapa_web.dart`: recibe datos ya resueltos y devuelve toques. No consulta al servidor ni decide colores, palabras o quién está. Todo texto entra con `textContent`.
- three.js 0.160.0 (licencia MIT) servido desde nuestra página, en lugar de MapLibre. No se agrega nada a `pubspec.yaml`.
- El mapa público sigue siendo OpenFreeMap (datos de OpenStreetMap, con su crédito a la vista). `vista_web/plano_publico.js` pide solo los cuadros de zoom 14 alrededor de cada sitio: hasta 9 por sitio, 4 a la vez, con tope de 6 MB por cuadro. Nunca van nombres ni datos. De un sitio muy grande se dibuja lo que cabe en esos cuadros. Con el ejemplo no se pide nada. `connect-src` queda igual.
- Esos cuadros son binarios (MVT). Los lee un lector propio y corto, sin librería: solo números, con topes; lo que venga roto se descarta y queda la base con el círculo.
- La escena se dibuja solo cuando algo cambia. Con "reducir movimiento" la cámara salta sin animación.
- Lo que solo tiene el ejemplo vive aparte de las respuestas del servidor: las maquetas en `vista_web/maquetas.js` y lo que se lee en `MuestraVista` (`lib/vista/muestra.dart`). Con staging es nulo, así que nada de eso puede salir.
- `lib/vista/solo_mirar.dart` no cambia.

## Qué se borra
- La carpeta `vista_web/maplibre/`.
- En `vista_web/mapa.js`: el mapa de calles, el anillo por sitio y las iniciales alrededor del disco.

## Qué más cambia
- `vista_web/mapa.js`, `vista_web/mapa.css`, `vista_web/index.html`: la escena. Nuevos `vista_web/maquetas.js`, `vista_web/plano_publico.js` y `vista_web/three/`.
- `vista_web/_headers`: se quita lo que solo usaba MapLibre (`worker-src`, `blob:` y las imágenes de OpenFreeMap). Se cierra, no se abre.
- `lib/vista/`: la ficha que sube (`vista_hoja.dart`), la del guarda, la cámara y la entrada (`vista_persona.dart`), las piezas del diseño (`vista_piezas.dart`), y los datos del ejemplo (`muestra.dart`, `ejemplo.dart`).
- `e2e/vista-falsos.js`: la base y el mapa de mentira con que corre `e2e/vista.js`.
- Staging: `demo-viva.sql`, y su excepción en `ci/staging-relojes.sql`.
- Migraciones, funciones de servidor, permisos, Android, la web y el APK de siempre: nada.

## Mensajes
Siguen los de `docs/disenos/vista-de-prueba.md`, menos los dos que aquí dicen qué reemplazan. Los leen por igual administrador, supervisor, monitoreo y súper admin.

| Cuándo | Dónde | Qué se lee | Reemplaza |
|---|---|---|---|
| Dentro, con una empresa | Franja | "Vista de prueba, Demo" (el nombre de la empresa) y "No suena. Emergencias: la app de siempre." | Las dos franjas de antes |
| Dentro, con el ejemplo | Franja | "Ejemplo: nada de esto existe" y "No suena. Emergencias: la app de siempre." | "Datos de ejemplo…" |
| Edificios del mapa público | Ficha | "Edificios del mapa público, con alturas aproximadas. Algunos sitios de prueba están corridos de lugar: pueden no ser los suyos." | "En la base de pruebas los sitios están corridos de lugar a propósito." Los de Demo no lo están |
| Sitio sin ubicación | Ficha | "Este sitio no tiene ubicación guardada, por eso su maqueta está vacía." | "Este sitio no tiene ubicación guardada, por eso no sale en el mapa." |
| No se pudo leer la ubicación | Ficha | "No se pudo leer la ubicación de este sitio." | Nada |
| El mapa público no contesta o contesta mal | Ficha de un sitio | "No se pudieron cargar los edificios de este sitio. Se vuelven a pedir solos cada minuto." | Nada |
| Lo mismo, viendo todos los sitios | Ficha, lista | "No se pudieron cargar los edificios de 2 de 5 sitios. Se vuelven a pedir solos cada minuto." | Nada |
| Más de 40 sitios a la vista | Ficha | "Los edificios de los demás sitios (3) salen al abrir cada uno." | Nada |
| Todos los puntos de ronda caben | Ficha de un sitio | "3 puntos con ubicación, con su número en la maqueta." | Nada |
| Alguno no cabe | Ficha de un sitio | "3 puntos con ubicación. 1 no sale en la maqueta porque queda lejos del centro del sitio: Quebrada." | Nada |
| Hay puntos y el sitio no tiene ubicación | Ficha de un sitio | "3 puntos con ubicación. Sin la ubicación del sitio no se pueden poner en la maqueta." | Nada |
| Una lectura de QR no cabe | Ficha de un sitio | "Ana leyó Quebrada (no sale en la maqueta)" | Nada |
| El mapa público no trae edificios ahí | Ficha | "El mapa público no tiene edificios dibujados en este lugar." | Nada |
| Sitio de staging con guardas | Ficha | "Los guardas van en fila, afuera: no se sabe en qué punto están." | Nada |
| Ficha de un sitio de staging | Ficha | "La base todavía no guarda las entradas ni las cámaras del sitio, ni en qué punto está cada guarda: se dibujan en fila, junto a la maqueta." | Nada |
| Ficha de un guarda de staging | Ficha | "Esta vista todavía no trae su foto, su batería, sus faltas, sus documentos ni los incidentes que reportó." | Nada |
| El guarda abierto salió de turno | Ficha | "Ya no está de turno en este sitio." | Nada |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C40 | Ejemplo, en teléfono y PC: una maqueta y un letrero por sitio, la franja siempre a la vista, y ninguna petición sale de la propia página | `e2e/vista.js` |
| C41 | En staging el letrero dice "2 de turno", nunca "de cuántos", y la palabra de `SiteLevels` cuando no está en orden, con su color | `test/vista/vista_datos_test.dart` |
| C42 | 6 y 30 sitios con nombres largos y dos rojos, y un sitio con cinco guardas a 360 px: ningún letrero encima de otro ni cortado; lo urgente sale primero y al último se llega arrastrando; a los cinco guardas se les puede tocar; si la letra llega tarde, se vuelven a acomodar | `e2e/vista.js` |
| C43 | Tocar un guarda en la escena o en la ficha del sitio abre la misma ficha, y "atrás" vuelve al sitio | `e2e/vista.js` |
| C44 | Un guarda de staging con lectura de QR sale una sola vez, y la lectura con su hora | `e2e/vista.js` |
| C45 | Sitio de staging: a la escena no le llegan entradas, cámaras, posiciones ni recorrido, y la ficha dice qué falta | `test/vista/vista_datos_test.dart`, `test/vista/vista_pantalla_test.dart` |
| C46 | Los datos de ejemplo sí las llevan, y al pasar a staging no queda ninguna (junto con C34) | `test/vista/vista_datos_test.dart` |
| C47 | Sitio de staging con ubicación: pide solo los cuadros de su zona, enseña el crédito, y al actualizar no mueve la cámara, no cierra la ficha ni los pide otra vez | `e2e/vista.js` |
| C48 | El mapa público no contesta, contesta basura, un cuadro enorme o uno vacío: su aviso, y la escena y la ficha siguen | `e2e/vista.js` |
| C49 | A 360 px: un dedo mueve la escena y no la página ni la ficha; dos dedos acercan sin girar; girar pide un giro; y la vuelta entera regresa al mismo lugar | `e2e/vista.js` |
| C50 | A 360 px: la ficha sube y baja con el dedo y con su botón, y la lista de adentro se mueve sola | `test/vista/vista_pantalla_test.dart` |
| C51 | "Ver plano" pone la cámara desde arriba con el norte arriba, y vuelve | `e2e/vista.js` |
| C52 | Quieta, la escena no dibuja: cero dibujos en 2 segundos | `e2e/vista.js` |
| C53 | Sin WebGL2, o si el 3D se cae a medio uso: el aviso de siempre, y la lista completa sirve | `e2e/vista.js` |
| C54 | Un sitio, un guarda, un puesto, un punto y una lectura con etiquetas en el nombre: se leen tal cual | `e2e/vista.js` |
| C55 | Entrar a otra empresa: no queda ninguna maqueta de la anterior, ni un cuadro que llegue tarde | `e2e/vista.js` |
| C56 | La política publicada no permite nada que la anterior no permitiera, y la página abre sin errores con ella | `e2e/vista.js` |
| C57 | Un color por persona: distinto en su sitio, igual al actualizar, y ninguno es de estado ni de entrada | `test/vista/vista_datos_test.dart` |
| C58 | El guarda abierto sale de turno: su ficha lo dice y suelta sus datos | `test/vista/vista_datos_test.dart` |
| C59 | Una empresa como la Demo (tres sitios, nadie de turno) con administrador, supervisor y monitoreo: los tres letreros se leen, no se inventa a nadie y no queda ningún mensaje viejo | `e2e/vista.js` |
| C60 | El punto ciego que dice la ficha del ejemplo es el que dibuja la escena | `e2e/vista.js` |
| C61 | Con 1, 5 y 9 guardas en un sitio de staging, a 360 px y en PC, en 3D y en plano: todas las figuras y todos los nombres que se leen quedan fuera de la maqueta, y a todos se les puede tocar | `e2e/vista.js` |
| C62 | Un punto de ronda o una lectura más allá de la base no se manda a dibujar, y la ficha dice cuál; sin ubicación del sitio, también | `test/vista/vista_datos_test.dart` |
| C63 | El mapa público falla y vuelve: se dice en un sitio y viendo todos, se pide otra vez al actualizar o al abrir el sitio y no con cada toque, los edificios salen y el aviso se va; con más de 40 sitios se dice cuántos faltan | `e2e/vista.js` |
| C64 | Un edificio se levanta a la misma escala que el suelo | `e2e/vista.js` |
| C66 | Con 1, 3 y 7 sitios, a 392 px, 360 px y PC, en 3D y en plano: ningún aviso, botón ni nombre tapa un sitio ni otro nombre | `e2e/vista.js` |
| C67 | Con el teléfono en oscuro la vista sale en claro | `e2e/vista.js` |
| V1 a V10 | La empresa Demo trabaja sola: a cualquier hora un guarda en cada puesto, tres estados distintos, ninguna alerta con los relojes de verdad corriendo, y lo que una persona hace o cambia a mano manda | `supabase/tests/demo_viva.sql`, `ci/staging-relojes-prueba.sh` |

De `docs/disenos/vista-de-prueba.md` cambia C32: los nombres del ejemplo son los inventados del boceto y ya no llevan la palabra "Ejemplo"; la prueba fija la lista completa y que ni el ejemplo ni las maquetas lleven coordenadas de un lugar verdadero: todas las de sus recorridos quedan a menos de 5 km del centro inventado.

## Decidido por Claude
Ninguno cambia quién puede hacer algo, a quién le suena ni quién responde. Se le muestran a Isaac antes de fusionar.
- Todo lo de "En qué se aparta del boceto".
- En staging, guardas en fila fuera de la maqueta y "2 guardas de turno" sin "de cuántos".
- Los edificios de los sitios verdaderos salen del mapa público, sin dibujarlos a mano.
- En staging la ficha del guarda no trae foto ni incidentes, y lo dice.
- El ejemplo está detenido a las 4:12 PM, la hora del boceto.
- Un punto de ronda lejos del sitio no se dibuja; la ficha dice cuál.
- Los edificios de los primeros 40 sitios, y los demás al abrirlos.
- Los letreros debajo de su sitio, los avisos en la ficha y una sola franja arriba.
- En la Demo, ocho guardas inventados que no pueden entrar, con turnos de 7 a 7, y un sitio en orden, uno por completar y uno con llegada tarde. Ninguno en rojo: "rojo" es actuar ya, y en una empresa de ejemplo nadie va a actuar.

Lo de solo modo claro lo decidió Isaac (enlace arriba, en "Siempre en claro").
