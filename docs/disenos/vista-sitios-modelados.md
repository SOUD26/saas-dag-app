# Diseño: una sola entrada a la vista de prueba, y sitios con su propio modelo 3D

Isaac: "No quiero tener dos opciones para ingresar en la vista con 3D. Quiero iniciar sesión y ver los cambios en las web y APK y desde allí ir modificando" (`cmsg_01TX43QbsF339eUqDUfQV4Wu8uR2YiiNXhX7ngk2nfz2xX`) y "verifica que sea una colita exacta al artefacto, si hay diferencia dime" (`cmsg_01TX43QbsF339eUqDUfQV4WuQSSXcBDbhg5Kk42bBie2sK`). Cambia `vista-de-prueba.md` (la portada y los datos de ejemplo) y `vista-en-maquetas.md` (de dónde salen las maquetas). Solo la vista de prueba y staging: **no toca la base real, la app de siempre ni quién puede ver qué**.

## Causa raíz
El detalle del artefacto (edificios, entradas, cámaras, puestos, recorridos) vive en el código de la vista, dentro de los datos de ejemplo. Un sitio de la base no tiene dónde decir cómo es, así que al iniciar sesión sale con edificios del mapa público y sus guardas en fila. Por eso hacían falta dos entradas. Capa: datos, y la vista que los lee.

## Función dueña de la regla
Ninguna: quién ve un sitio y quién guarda su levantamiento lo siguen decidiendo las políticas y funciones de hoy, y no se tocan.

## Dónde queda cada cosa
- **Dónde vive el modelo, por ahora:** en `sites.survey`, la columna del levantamiento, clave `modelo`. Sin migración ni tabla nueva. **Sirve para Demo y no queda aprobado como lugar definitivo:** `sites_select` da la fila completa también al guarda y al cliente de ese sitio, que con su cuenta podrían pedir por fuera entradas, cámaras y zonas sin cámara. Antes de usarlo en la base real se decide qué ve cada rol, con su propio diseño y migración.
- **Quién lo escribe:** `public.save_site`, con la cuenta de administrador Demo de staging. La vista sigue sin escribir nada.
- **Quién decide si el modelo sirve:** una sola función, `ModeloSitio.leer` (`lib/vista/vista_modelo.dart`). La ficha usa su resultado, y la escena recibe solo un modelo ya aceptado: no lo juzga. Si la escena no logra dibujarlo, lo avisa, y la ficha deja de usarlo también. No hay dos lectores.
- **Cómo se pide:** `solo_mirar.dart` admite, para `sites`, un renglón exacto más: `select=id,updated_at,modelo:survey->modelo`. No pasa `survey` completo, ni otra clave suya, ni ese renglón con algo agregado: ahí están las respuestas de seguridad del levantamiento.
- **Cuándo se vuelve a pedir:** `lugares` trae `updated_at`, que el disparador `sites_before_write` cambia en toda escritura del sitio, también cuando `save_site_survey` borra el modelo (esa no toca `survey_at`). Si cambió, se pide otra vez. No se pide cada minuto: pesa unos 40 KB en un sitio grande.

**Trampa de la app de siempre:** `save_site_survey`, que usa el botón Levantamiento, conserva solo las preguntas que conoce y borra `modelo`. La vista lo nota en la siguiente vuelta, suelta el modelo y lo dice. Se repone con el guion de carga.

## El modelo
En metros, `x` al este y `z` al sur, con giro. **La ubicación la da el sitio:** `origen` dice qué punto del modelo cae en su pin y no lleva latitud ni longitud. Si el sitio se mueve, el modelo se mueve con él. Los puntos de ronda tienen su propia coordenada en la base y quedan donde están, como hoy en la app.

| Parte | Qué lleva |
|---|---|
| `version`, `origen`, `vista`, `medidas` | 1; el punto del pin y el giro; a qué tamaño y desde dónde se abre; y los datos medidos, con su nota |
| `suelo`, `calles`, `afuera`, `redondos`, `arboles` | Terrenos y patios, calles con su ancho, verdes y agua |
| `casas`, `naves`, `piezas` | Casas, naves de dos aguas (alto al hombro y a la punta, giro, láminas claras) y piezas sueltas |
| `muros`, `portones`, `puente` | Los cierres |
| `marcas`, `camaras` | _(Ya no se leen de aquí.)_ Las entradas y cámaras viven en la base, con su coordenada, y se ponen desde el mapa: `vista-entradas-y-camaras.md`. La migración pasó las que había |
| `puestos`, `recorridos`, `zonas` | El lugar de cada puesto por su nombre, por dónde pasa cada recorrido (`ruta`, o `camino` en los modelos viejos: solo para calcular qué parte vigilan las cámaras; los puntos los guarda la base y se editan en el mapa, `vista-editar-recorridos.md`), y las partes a las que lleva cada botón |
| `toque`, `fuente`, `credito` | Textos: qué se puede tocar, de dónde salen las formas y el crédito que va en la esquina del mapa |
| `muestra` | Solo en la empresa Demo (abajo) |

**Tope:** 200 KB, 4,000 piezas, 2 km desde el origen y 120 letras por texto (600 la nota de medidas). Pasado eso no se dibuja, y se dice.

**El guarda se dibuja en su puesto.** La base solo dice dentro o fuera y a cuántos metros del centro, así que la ficha dice: "Cada guarda se dibuja en su puesto: no es dónde está su teléfono." Si su último reporte es de fuera del sitio, o su puesto no está en el modelo, va en la fila de afuera, como hoy. Dos en el mismo puesto se dibujan uno al lado del otro.

## Lo verdadero manda, y lo de muestra se dice
**Cambia una regla de `vista-de-prueba.md`:** decía que nada inventado aparece junto a datos de staging. Ahora sí, solo en la empresa Demo (donde todo es inventado), porque Isaac pidió la copia exacta. En cualquier otra empresa `muestra` se ignora, aunque venga en el modelo: ni se lee, así que uno mal escrito tampoco le quita el modelo al sitio.

- **Salen de la base, siempre:** nombre y dirección del sitio, quién está de turno, horario, relevo, desde cuándo, última señal, batería (`site_guard_presence` ya la da), rondas, alertas e incidentes. Para que se parezcan al artefacto se cambian los datos de Demo, no la pantalla.
- **Son de muestra, porque la vista no los lee:** faltas, documentos, ingresos, supervisor y un aviso de "Fuera del puesto". Cada ficha que los use termina con "Son de muestra: …", y nombra cuáles.
- **El aviso de muestra dice "de muestra" en su propio texto** en la lista, el letrero, la ficha del sitio y la del guarda, y al tocar al guarda en el mapa. Se suma en un solo lugar (`VistaDatos`), así todos dicen lo mismo. Donde se cuentan alertas la cuenta también lo dice, y también sale de ahí: "1 alerta (de muestra)" en la fila de la lista y en el letrero, "1 abierta (de muestra)" en la ficha. No crea ninguna alerta en la base: no suena.
- La hora de lo de muestra se calcula: nunca enseña algo que todavía no pasó.
- Cuánto se vigila lo calcula la escena con la geometría. Deja de estar escrito a mano.

## Una sola entrada
- La página abre en "Entrar a la base de pruebas"; con la sesión guardada, directo en los sitios. Se van la portada, "Ver con datos de ejemplo", "Salir del ejemplo" y toda frase que los nombre.
- Se borran del código `ejemplo.dart` y `maquetas.js`: los sitios inventados dejan de ir en la página.
- Atrás: en la entrada, sale de la página o de la app. En los sitios, igual que hoy en staging.

## Demo en staging
**De la Demo de hoy a la nueva, una sola vez.** Hoy `demo-viva.sql` prepara sus guardas solo si no existe ninguno, así que un cambio ahí no llegaría a la Demo que ya está. Se agrega `demo.pasos` (nombre y hora, en el esquema `demo`): el paso corre si no está anotado y queda anotado en la misma transacción. Lo da siempre `demo.poner_al_dia`, al empezar una vuelta; publicar solo da una vuelta. Una Demo vacía pasa por el mismo paso, así hay un solo camino.

| Qué | Hoy | Queda |
|---|---|---|
| Primer sitio | Puestos 21 y 22, guardas 51, 52, 55 y 56 | Puestos 21, 22, 25 y 26 (ids fijos, los que busca `demo.guardas()`): Garita y Fase 1 a 3, todos de 7 a 7 y a tiempo |
| 54 y 58 | En el tercer sitio, 18 min tarde | Pasan al puesto 25. Sus turnos que no han terminado, también el que está en curso, se mudan con ellos con el mismo id |
| 59 y 60 | No existen | Se crean para el puesto 26, también sin clave y con la cuenta cerrada |
| Segundo sitio | 53 de día, 57 de noche; falta el número de bomberos | 53 y 57 se alternan en estadías de 7 días, en turnos seguidos de 24 h, que es el tope de la base. El número vuelve |
| Tercer sitio | Activo | Sus guardas entregan el puesto, reciben el 25 y el sitio se apaga (`active = false`), todo en el mismo paso, para que no quede un puesto vacío que abra una alerta |
| Puntos de ronda 31 a 34 | En el primer sitio | Se apagan. Los nuevos los guarda la carga con `save_patrol_points`, cada uno con su puesto, y los ubica con `patrol_point_locate`. El reloj lee los que haya en el puesto de cada guarda: ya no nombra un puesto fijo |
| Incidentes | Ninguno | Tres inventados al día en la bitácora, con id calculado: no se repiten |

- **Estadías de 7 días.** El reloj sigue el patrón que encuentra: el siguiente turno empieza donde termina el último del puesto, y lo lleva el mismo guarda hasta completar 7 días seguidos; después, el otro. Los crea con 9 días de anticipación, así siempre existe el primer turno del que releva y `duty` da solo la fecha del cambio y quién llega. El día y la hora no están escritos aquí: salen de los turnos que haya.
- **El paso espera a que no haya un cambio de turno.** Un paso a medias de un relevo deja un puesto en manos de quien ya sale, y los relojes de alertas lo ven. Un solo lugar decide si se puede, `demo.en_calma`:
  - (a) ningún turno de los inventados empieza o termina entre 30 minutos antes y 30 después;
  - (b) quien lleva el turno en curso tiene su puesto, salvo que lo tenga una persona;
  - (c) todo inventado que tiene un puesto tiene ahí su turno en curso.

  Si no se cumple, sigue la Demo de antes y lo intenta la vuelta siguiente, 3 minutos después. Mientras espera, el mismo código la atiende: 53 y 57 trabajan 12 h, de día y de noche, hasta que el paso esté anotado. Una Demo vacía no espera, porque no tiene a quién mover.
  - **Qué ve Isaac mientras tanto:** los tres sitios de antes. A más tardar unos 70 minutos si se publica en un cambio de turno; hasta 12 horas si alguien canceló o movió a mano el turno en curso, que es cuando ese turno acaba.
  - **Si el paso falla, se ve.** El error no se atrapa: la publicación que da la primera vuelta falla con él, y si pasa en el reloj queda en su historial (`cron.job_run_details`) y lo repite la publicación siguiente. Cada publicación dice si el paso quedó dado o pendiente.
  - **La carga de los dos sitios va después del paso.** Su guion se detiene y lo dice si el paso no está dado (lo sabe porque falta el puesto 26, que solo el paso crea).
  - Se pensó en armar la Demo desde cero en una operación. No se hace: habría que borrar o contradecir las entregas y llegadas que ya existen, y pisaría el puesto que tenga una persona.
- **Los turnos en curso no se pierden.** Quien está de turno en el tercer sitio lo entrega en ese momento y ahí mismo recibe el puesto 25 con su mismo turno: si lo recibiera la vuelta siguiente del reloj, la base vería tres minutos de Fase 2 sin guarda y abriría "Puesto sin guarda". En el segundo sitio el turno en curso termina a su hora y quien lo lleva empieza ahí su estadía; los de 12 horas que no habían empezado se cancelan, porque los reemplazan los de 24. El puesto 26 lo recibe en la primera vuelta quien toque a esa hora.
- **Una entrega al día que no es de verdad.** Quien lleva una estadía de varios días vuelve a recibir su puesto un minuto después de empezar cada turno de 24 h. En la vida real lo recibe una sola vez; hoy la base busca la llegada por turno y no por estadía, y al segundo día abriría "El guarda no ha iniciado su turno". Se quita con el arreglo de turnos, que va en su propio PR.
- **Los turnos de 12 h se crean 12 horas antes de empezar, y no con dos días.** La base (`private.guard_duty`) junta los turnos de un guarda separados por menos de 18 h y los llama una estadía. Entre el de hoy y el de mañana hay 12, así que con el de mañana ya creado "Lo releva" daba la fecha de pasado mañana. Le pasa a cualquier empresa con turnos de 12 h diarios y se corrige en el arreglo de turnos, en su propio PR. **Se retira con ese arreglo:** entonces se vuelve a crear con dos días.
  - Los que ya están creados en staging con más de 12 h de anticipación, si siguen a su hora, el paso los cancela con la nota "Demo: se crea 12 horas antes de empezar", y el reloj crea el suyo cuando toca. Uno que canceló una persona sigue cancelado; uno movido a mano no se toca.
  - Ningún reloj de la base avisa por eso: M16 corre los 23 después del paso, a cada hora.
- **No se crea un turno cuyo relevo ya llegó:** nadie lo recibiría y la base diría "El guarda no ha iniciado su turno". Pasaría con el puesto 26 si el paso corre poco antes de las 7.
- **La hora de actividad del Supervisor Demo se mantiene al día**, porque nadie usa esa cuenta y saldría "Supervisor sin actividad".
- **Cada guarda inventado está en el puesto que diga su asignación (`guard_sites`).** Es lo que se cambia a mano; no hay otra lista que la contradiga.
- **Lo cambiado a mano manda.** Cada renglón se aplica solo si lo que toca sigue como lo creó la Demo: un nombre, un puesto o un sitio que alguien cambió se queda igual, y un turno movido o cancelado también. Nada se borra.
- **Ya no hay un naranja en Demo por llegar tarde.** El caso V5 pasa a exigir los dos sitios en orden. Que una llegada tarde se vea naranja lo sigue cuidando `test/vista/vista_datos_test.dart`.
- **Los nombres, la dirección, la ubicación y las formas de los dos sitios de muestra se cargan una vez en staging, con sesión iniciada, desde un guion privado en la carpeta de archivos del proyecto (`disenos/vista-sitios-modelados/privado/`).** El guion lee el sitio completo (puestos, implementos, contactos, cliente, rondas, visitas y las demás respuestas del levantamiento), cambia solo nombre, dirección, ubicación, radio y `modelo`, lo envía completo y lo vuelve a leer: si algo más cambió, se detiene y lo dice. Con el sitio ya movido, guarda los puntos de ronda, los ubica uno por uno y comprueba que todos quedaron con coordenada. Antes guarda lo que había. Si `staging-datos` vuelve a llenar staging, se corre otra vez.
- Aquí, en el PR, en las pruebas y en sus capturas solo hay sitios inventados.

## Mensajes
| Cuándo | Qué se lee |
|---|---|
| Al abrir | "Entrar a la base de pruebas", correo y contraseña |
| La base no responde | "La base de pruebas no responde. No es su contraseña: intente en unos minutos." Con Reintentar si ya había entrado |
| Cuenta inactiva | "Esta cuenta no está activa en la base de pruebas. Entre con otra." |
| El modelo no se pudo leer del servidor | "No se pudo cargar el modelo de este sitio. Se vuelve a pedir solo cada minuto." Con los edificios del mapa público mientras |
| El modelo no se entiende o es de otra versión | "El modelo de este sitio está incompleto. Se ven los edificios del mapa público." |
| El modelo pasa el tope | "El modelo de este sitio es demasiado grande. Se ven los edificios del mapa público." |
| Alguien borró el modelo con la vista abierta | "El modelo de este sitio ya no está en la base. Se ven los edificios del mapa público." |
| Un sitio con modelo | "Cada guarda se dibuja en su puesto: no es dónde está su teléfono." |
| Un puesto que el modelo no tiene | "El puesto Caseta norte no está marcado en este plano: su guarda se dibuja afuera." |
| Su último reporte es de fuera | "Ana: su teléfono reportó fuera del sitio, se dibuja afuera." |
| Aviso de muestra | "Fuera del puesto, 7 min (de muestra)"; en la lista y en el letrero del sitio, "1 alerta (de muestra)", y si también hay una verdadera, "2 alertas (1 de muestra)"; en la ficha del sitio, "1 abierta (de muestra)" o "2 abiertas (1 de muestra)" |
| El sitio no tiene cámaras | "Este sitio no tiene cámaras." |
| Hay datos de muestra | "Son de muestra: faltas, documentos e ingresos. La vista todavía no los lee de la base." |

## Qué se borra
`ejemplo.dart`, `maquetas.js`, la portada, `verEjemplo` y todo `esEjemplo`; en `mapa.js`, el dibujo de las maquetas chicas, su composición a mano para PC y sus reglas de cámara. Queda un solo dibujo para sitios con modelo y el del mapa público para los demás.

## Casos y su prueba
Las pruebas entran por la pantalla de entrada contra una base simulada (`e2e/vista-falsos.js`), con dos sitios inventados en el formato nuevo (`e2e/vista-modelos.js`: un residencial grande y unas bodegas). Las que hoy usan el ejemplo pasan a esos dos, ninguna se quita sin su reemplazo.

| Caso | Prueba |
|---|---|
| M1 Solo hay una entrada; "ejemplo" no aparece en ninguna pantalla ni en la página publicada | `test/vista/vista_pantalla_test.dart`, `e2e/vista.js` |
| M2 Con sesión guardada abre en los sitios | `test/vista/vista_datos_test.dart` |
| M3 Un sitio con modelo dibuja edificios, entradas, cámaras y a cada guarda en su puesto; no pide el mapa público | `e2e/vista.js` |
| M4 Sin modelo, ilegible, de otra versión, con medidas imposibles o pasado del tope: se ve como hoy y dice cuál | `test/vista/vista_modelo_test.dart`, `e2e/vista.js` |
| M4b La escena falla al dibujar un modelo aceptado: vuelve el mapa público y la ficha deja de enseñar sus cámaras y puestos | `test/vista/vista_datos_test.dart`, `e2e/vista.js` |
| M5 El modelo se pide una vez; otra solo si cambia `updated_at`; si falla, se dice y se vuelve a pedir | `test/vista/vista_datos_test.dart` |
| M5b Lo borran desde Levantamiento con la vista abierta: lo suelta y lo dice | `test/vista/vista_datos_test.dart`; que `save_site_survey` cambia `updated_at`, `supabase/tests/demo_viva.sql` |
| M5c Sale el renglón exacto del modelo; no sale `survey`, otra clave suya ni ese renglón con algo más | `test/vista/solo_mirar_test.dart` |
| M6 Un sitio con modelo pero sin `muestra` no enseña ningún dato inventado; con `muestra` pero fuera de la empresa Demo, tampoco, y ahí una mal escrita no le quita el modelo | `test/vista/vista_pantalla_test.dart`, `test/vista/vista_datos_test.dart` |
| M7 Lo verdadero gana: con batería, señal, turno, rondas o alertas en la base, sale lo de la base | `test/vista/vista_datos_test.dart` |
| M8 Un aviso de muestra dice "de muestra" y se ve en lista, letrero, ficha del sitio y del guarda, también donde se cuentan alertas; no enciende la barra de alertas de la base; y desaparece si nadie está en ese puesto | `test/vista/vista_datos_test.dart`, `test/vista/vista_pantalla_test.dart`, `e2e/vista.js` |
| M9 Nada de muestra tiene una hora que no ha llegado: solo hace cuántos minutos | `test/vista/vista_modelo_test.dart` |
| M10 Un puesto con otro nombre que el del modelo: su guarda va a la fila de afuera, y se dice qué puesto falta | `e2e/vista.js` |
| M10b Reporte de fuera del sitio: se dibuja afuera y se dice | `test/vista/vista_datos_test.dart`, `e2e/vista.js` |
| M10c Dos guardas en el mismo puesto: se ven y se tocan los dos | `e2e/vista.js` |
| M10d El sitio cambia de ubicación: el modelo va con él, y los puntos de ronda quedan en su coordenada | `e2e/vista.js` |
| M11 Sin cámaras y cámaras sin marcar se leen distinto | `test/vista/vista_pantalla_test.dart` |
| M12 Cambiar de cuenta o de empresa suelta el modelo anterior, también el que llegue tarde | `test/vista/vista_datos_test.dart` |
| M13 Un nombre o texto del modelo con etiquetas se lee tal cual | `e2e/vista.js` |
| M14 El súper admin ve modelos de la empresa elegida, nunca de otra | `test/vista/vista_datos_test.dart` |
| M14b Administrador, supervisor y monitoreo abren un sitio con modelo; a monitoreo no le sale quién va en camino, como hoy; las rondas sí, desde `docs/disenos/vista-ver-su-ronda.md` | `test/vista/vista_datos_test.dart`, y con las tres cuentas Demo al publicar |
| M15 El APK: abrir, entrar, tocar sitio y guarda, y atrás, con la base simulada (abajo) | `e2e/vista-apk.js` |
| M16 **Partiendo de la Demo de hoy** (la crea la prueba con el `demo-viva.sql` de antes, guardado como fixture) y también de una vacía: las dos llegan a lo mismo; cuatro puestos con guarda de día y de noche; los incidentes una vez al día. La Demo de antes se llena vuelta a vuelta, se publica a una hora y los relojes de alertas de verdad corren a otra. En calma (03:00, 07:35, 12:00, 19:35, 23:59) el paso se da en la primera vuelta. Con el cambio siguiente recién pasado (publicada a las 06:25 y 18:25, relojes a las 07:12 y 19:12) no se abre nada. Sin calma (06:35, 06:50, 06:57, 07:01, 07:10, 07:25, 18:50, 18:58 y 19:10) no se da, los puestos siguen con guarda y no se abre nada; adelantando vueltas se da antes de 70 minutos. Un puesto que recibió una persona no lo frena y sigue siendo de ella. Con el turno en curso cancelado a mano, o con el reloj parado varias horas, espera y lo da después. En todos sigue un día entero con cinco puestos cubiertos. Los relojes solo saben la hora de este momento, así que la prueba no mueve la hora: mueve la zona de la Demo | `supabase/tests/demo_viva.sql` |
| M16c La estadía: en cualquiera de sus días "Lo releva" da el otro guarda y la fecha correcta, y el cambio ocurre | `supabase/tests/demo_viva.sql` |
| M16d A quien trabaja 12 h lo releva el otro ese mismo día, recién dado el paso y dos días después | `supabase/tests/demo_viva.sql` |
| M16b Lo cambiado a mano antes del paso se respeta, y el paso no corre dos veces | `supabase/tests/demo_viva.sql` |
| M17 En el repositorio no hay nombres ni coordenadas fuera de la lista de inventados | `test/vista/ejemplo_test.dart`, que pasa a mirar los modelos de prueba |

**M15, la base simulada dentro del APK.** Lo que se publica no cambia: sigue aceptando solo la dirección fija de staging, en la lista cerrada y en la política de la página. La prueba contesta desde afuera, por el depurador de la ventana web, con las mismas respuestas que `e2e/vista.js`; solo el APK de prueba es depurable. Para que ninguna petición se adelante, la prueba deja que la página cargue y retiene su programa hasta tener puestas esas respuestas; si la dejara a medio cargar, el depurador no la entregaría y los dos se esperarían sin fin. El caso que abre la página publicada sigue llegando solo a la pantalla de entrada.

**Lo que ninguna prueba automática ve:** el parecido con el artefacto. Se compara a mano, publicado y con sesión iniciada, a 392 px y en PC, pantalla por pantalla, y se le entrega a Isaac la lista de diferencias.

## Decidido por Claude
Ninguno cambia quién puede, a quién le suena ni quién responde.
- La cámara que ve a un guarda sale de las cámaras de la base y de los edificios del modelo (`vista-entradas-y-camaras.md`), y los porcentajes de vigilancia solo se dicen si el modelo trae calles y hay cámaras puestas.
- "Dónde está" dice solo dentro o fuera del sitio, que es lo que sabe la base.
- Las lecturas de QR de un sitio con modelo se leen en la ficha y no se dibujan encima.
- Los sitios apagados no salen.
- Lo que rodea al sitio (calles de afuera) llega hasta 2 km.
- El modelo va en `sites.survey` por ahora, solo para Demo, y no en una tabla nueva.
- En la empresa Demo se mezclan datos de muestra con los de la base, siempre dichos.
- El aviso inventado lleva "de muestra" aunque en el artefacto no lo diga.
- El tercer sitio de Demo se apaga, y ya nadie llega tarde a propósito.
- Los turnos de 12 h de Demo se crean 12 horas antes de empezar, hasta el arreglo de turnos.
- Tres incidentes inventados al día en la bitácora de Demo.
- El guarda se dibuja en su puesto, y se dice que no es dónde está su teléfono.
- Si el modelo falla, se ven los edificios del mapa público y se dice por qué.
- Los botones del artefacto que hacen algo (marcar entradas, llamar, escribir, "qué ve el cliente") no salen: la vista no tiene dónde guardarlos, y un botón muerto está prohibido. Van en la lista de diferencias.

La cuenta de Demo tiene clave sencilla y con ella se ve la ubicación de los dos sitios. Mostrarla lo decidió Isaac (`cmsg_01TX43QbsF339eUqDUfQV4WuQSSXcBDbhg5Kk42bBie2sK`). El riesgo se le dice en una línea **antes** de cargarlos, sin volver a preguntarle.
