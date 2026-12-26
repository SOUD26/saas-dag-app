# Diseño: las capas del mapa 3D

Isaac, 2026-12-25: "básicamente el modelo 3D mostraría capas […] las cámaras. Una capa donde esté la parte caliente y parte fría según los recorridos del guarda. Otra capa donde esté el tema de cobertura y señal. Otra capa donde esté las señales de GPS. Entonces podemos diagnosticar de forma más sencilla o rápida si Marvin está realmente fuera del puesto" (`cmsg_01TX43QbsF339eUqDUfQV4WuCdRA9Lv6p9ah98eSpNxPQk`). Vio la muestra y le puso 👍.

Se encienden sobre el sitio, en la vista de prueba:

| Capa | Qué contesta |
|---|---|
| **Zonas calientes y frías** | Por dónde pasa más y menos la ronda |
| **Cobertura de internet** | Dónde se cae la señal |
| **Calidad del GPS** | Dónde la ubicación falla |
| **Cámaras** | Dónde están y hasta dónde ven (ya se dibujan: aquí se pueden apagar) |

La de incidentes es la quinta y va en su propio PR. Este reemplaza el diseño de "puntos calientes y fríos" (`793512f0…`, NO PASA): contaba visitas a los puntos porque la base no guardaba el camino. Con la ubicación real (PR 265) ya lo guarda. Va después de ese PR, y ese documento se borra.

## Causa raíz
El dato nace con el PR 265 (`private.guard_track`), pero solo se contesta de un lugar a la vez: `private.zone_quality` dice si falla **donde está un guarda**, y `public.round_path` da **una** ronda. Nadie contesta por el sitio entero. Hacerlo en la pantalla obligaría a bajar miles de ubicaciones de personas al teléfono y a decidir ahí, por segunda vez, cuándo una zona falla.

## Función dueña de la regla
- En qué cuadro de 10 metros cae un lugar, y dónde queda su centro: `private.track_cell` (nueva)
- Si en cada cuadro falla el GPS o el internet: `private.zone_cells` (nueva)
- Si falla donde está un guarda: `private.zone_quality` (ya existe; deja de contar por su cuenta y le pregunta a la anterior)
- Qué lecturas forman la línea de una ronda, y dónde se corta: `private.round_reads` (nueva)
- El camino de una ronda: `public.round_path` (ya existe; deja de escogerlas por su cuenta y le pregunta a la anterior)
- Cuántas rondas pasaron por cada cuadro y cuál es caliente o frío: `private.walk_cells` (nueva)
- Qué capas se pueden pedir y quién las ve: `public.site_layer` (nueva)
- Quién puede ver las rondas de un sitio: `private.can_see_rounds` (ya existe, no se toca)
- Los límites: `private.track_limits` (ya existe; suma los de este diseño)
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`

## Qué se borra
- En `private.zone_quality`: su cuenta propia de lecturas y sus porcentajes.
- En `public.round_path`: su propia selección de lecturas y de huecos.
- En `private.track_cleanup_tick`: la cuenta del cuadro, que pasa a `private.track_cell`.

## Cómo decide

### El cuadro
El sitio se parte en cuadros de 10 metros, los mismos del resumen mensual: contados desde el ecuador y el meridiano cero, así que mover el pin del sitio no los corre. Solo se contestan los que quedan dentro del círculo del sitio más 100 metros: sirve para ver por dónde sale alguien y no pinta la ciudad.

### Calientes y frías
**Lo que se cuenta son rondas, no tiempo.** Un guarda parado diez minutos en la garita no la calienta. Por un cuadro pasó una ronda si su línea, medida como línea y no por sus puntas, llegó a 10 metros o menos del centro del cuadro: así entra siempre el cuadro que pisa, y el de al lado cuando caminó por la orilla. La distancia se mide en metros y no contando cuadros vecinos, porque el ancho de los cuadros se calcula fila por fila y los de arriba no quedan justo encima. Pasar dos veces en la misma ronda cuenta una.

**La línea es la misma que se dibuja en "Ver su ronda":** las lecturas buenas (margen de 40 m o menos, no falsas), unidas solo si no hay un hueco de más de 90 segundos entre ellas, y nunca la de un guarda con la del que lo relevó. Hace falta unirlas porque el teléfono lee cada 20 segundos, y en 20 segundos se caminan unos 25 metros: sin la línea, media calle saldría como "nadie pasó".

**Se compara con lo usual del propio sitio.** Lo usual es la mediana de los cuadros por los que pasó alguna ronda.

| Color | Cuándo |
|---|---|
| Mucho | Vez y media lo usual, o más |
| Normal | Entre la mitad y vez y media |
| Poco | Menos de la mitad |
| Sin pintar | No pasó ninguna ronda con camino guardado |

Con la mediana, y no con el lugar más visitado, la garita por donde pasan todas las rondas no vuelve "poco" al resto, y si todo se camina parecido todo sale "normal": nadie sale mal solo por comparar.

**Período:** 7 días o 30, contando hoy, desde la medianoche en la zona horaria del resumen mensual (`private.photo_tz`). Una ronda entra por el día en que **se abrió**, igual que en el resumen mensual: la de 11:50 PM a 12:10 AM cuenta entera en el primero. Cuentan todas las rondas que alguien caminó, también las que no se completaron: la pregunta es por dónde se pasó, no si se cumplió.

**Con menos de 5 rondas con camino no hay colores:** se dice cuántas hay y cuántas faltan. Y siempre se dice cuántas rondas del período **no** tienen camino (teléfono viejo, aviso sin aceptar, módulo recién encendido): si no, una calle sin pintar acusaría a quien sí caminó.

### Internet y GPS
Los mismos tres niveles, límites y 30 días que ya usa la ficha del guarda (diseño del PR 265): "casi nunca falla", "a veces falla", "falla seguido", y "sin datos" con menos de 20 lecturas o de menos de 3 días. **Sin datos nunca se pinta como bueno.**

**Una sola cuenta para la ficha y la capa.** La zona de un cuadro son los cuadros cuyo centro queda a 25 metros o menos del suyo. `private.zone_quality` pasa a contestar lo del cuadro donde está el guarda. Antes medía 25 metros desde el punto exacto: puede cambiar en la orilla de una zona, por unos metros, y a cambio la ficha y el mapa nunca dicen cosas distintas del mismo lugar.

**El internet es por compañía telefónica,** como en la ficha: una calle puede ser buena con una y mala con otra. Si hay lecturas de varias, se escoge arriba de la leyenda; empieza en la que más lecturas tiene.

### Lo que sale de la base
Por cuadro: su centro, su nivel, cuántas rondas o lecturas y, en calientes y frías, la última vez. **Ni guardas, ni horas de cada lectura, ni caminos.** Las lecturas de después de entregar no cuentan, aunque todavía no se hayan borrado (C543 del PR 265).

### Cuánto tarda
Con 180 mil lecturas (5 puestos, 30 días), en una base local: calientes y frías con 1,200 rondas, 0.9 s; internet y GPS, 0.1 s. Midiendo mal, la misma cuenta tardó 3.4 s: el código sigue la forma ya medida, y C413 la vigila. Se pide solo al encender la capa y no se repite cada minuto. Si en el código pasa de 2 segundos con esos datos, se rediseña; no se guarda una copia aparte.

## Cómo se ve
Igual a la muestra. Un botón **Capas** sobre el mapa del sitio abre la lista con un interruptor por capa. Cámaras se enciende sola o junto con otra; las otras tres pintan las calles y va una a la vez.
- **Con modelo 3D que trae calles,** se pintan las calles: cada pedazo lleva el nivel de su cuadro. **Sin calles,** se pintan los cuadros en el suelo, debajo de edificios, puntos y guardas.
- **Un color por capa, más fuerte cuanto más pasa o más falla:** morado, verde azulado y café, los de la muestra. Ninguno es de alertas (rojo, naranja, amarillo) ni de entradas (verde, rojo, azul). Siempre con su palabra en la leyenda.
- **Tocar una calle pintada** dice su dato en palabras.
- **Debajo del interruptor encendido, hasta cinco lugares:** los más grandes de "poco", o de "falla seguido" y luego "a veces falla". Cada uno con el nombre del punto de ronda o la entrada más cercana, a 150 m o menos ("Cerca de Portón norte"), y al tocarlo el mapa lo busca. Así se entiende sin distinguir colores y sin mover el mapa en el teléfono.
- Con una ronda abierta o editando, las capas se esconden y vuelven al salir. Se quedan encendidas al pasar de un sitio a otro, y se apagan al cerrar sesión.

## Mensajes
Iguales para administrador, supervisor de ese sitio, monitoreo (y el supervisor mientras lo cubre) y súper admin. El guarda, el cliente y el residente no ven nada nuevo.

| Cuándo | Qué se lee |
|---|---|
| Lista de capas | "Encienda lo que quiera ver sobre el mapa." |
| Calientes y frías, encendida | "Por dónde pasó la ronda en 7 días. Lo usual aquí: 12 rondas por lugar. Es aproximado: cada cuadro mide 10 metros." |
| Hay rondas sin camino | "8 de 45 rondas no guardaron su camino: donde no hay color, pudo pasar alguien." |
| Todas tienen camino | "Donde no hay color no pasó ninguna ronda." |
| Pocas rondas | "Van 3 rondas con camino guardado. Los colores salen desde la quinta." |
| Ninguna ronda en el período | "No hubo rondas en estos 7 días." |
| Hubo, y ninguna guardó camino | "Ninguna de las 45 rondas guardó su camino. El guarda tiene que tocar Entendido en el aviso de ubicación y tener la app nueva." |
| Tocar una calle, calientes y frías | "Poco: pasaron 4 rondas en 7 días. Lo usual aquí son 12. La última, hoy 3:10 AM." |
| Internet, encendida | "Dónde falló el internet en 30 días, con Tigo." |
| GPS, encendida | "Dónde falló la ubicación en 30 días." |
| Siempre en esas dos | "Donde no hay color faltan datos: no quiere decir que la señal sea buena." |
| Tocar una calle, internet o GPS | "Falla seguido: 18 de 60 lecturas sin internet." · "A veces falla: 5 de 60 lecturas sin una ubicación buena." |
| Todo casi nunca falla | "No hay zonas que fallen." |
| Todavía sin datos en ningún cuadro | "Todavía faltan datos. Hacen falta 20 lecturas de 3 días distintos en un mismo lugar." |
| La empresa no tiene el módulo | "Las capas de recorrido, internet y GPS necesitan el módulo Ubicación y recorridos." Cámaras sigue |
| Buscando | "Buscando…" |
| La base no contesta | "No se pudo cargar la capa." Reintentar. Nunca un mapa vacío sin decirlo |
| Sitio sin ubicación | El mismo de los recorridos |

Ninguna capa cambia el color de una alerta, ni la calla, ni la cierra.

## Qué más cambia
- **Base** (migración nueva): las funciones de arriba. No crea tablas, no toma candados de tablas en uso y no toca alertas, latido, pánico ni turnos. Llega también a la base real, donde ninguna pantalla llama a `public.site_layer`.
- **Vista de prueba:** `lib/vista/vista_capas.dart` (nuevo: la lista, los textos y los lugares), `lib/vista/vista_datos.dart`, `lib/vista/vista_estado.dart`, `lib/vista/vista_mapa.dart`, `vista_web/mapa.js`, `vista_web/modelo.js`.
- `supabase/tests/una_regla_un_dueno.sql`: suma las dueñas. Falla si otra función cuenta cuadros, calidad de zona o lecturas de una ronda, si un límite aparece escrito fuera de `private.track_limits`, o si algo de alertas, turnos o pánico pregunta por una capa.
- `supabase/staging/demo-viva.sql`, solo staging: la Demo ya camina de verdad (PR 265); suma una zona donde falla el internet y otra donde falla el GPS.
- Documentos: `docs/disenos/vista-de-prueba.md`, `docs/disenos/ubicacion-real-del-guarda.md` (quién contesta por una zona) y `docs/mapa-de-pantallas.md`.

La app real y su APK no cambian.

## Orden de publicación
Migración y vista en la misma publicación, en ese orden. Una vista vieja abierta sigue igual hasta que se recargue.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C401 | Una ronda que pasa dos veces por un cuadro cuenta una; tres rondas, tres. Un guarda parado 10 minutos, una | `supabase/tests/vista_capas.sql` |
| C402 | Dos lecturas a 25 metros: los cuadros de en medio también cuentan; a 9 metros del centro cuenta y a 11 no, también en la fila de arriba. Con un hueco de más de 90 s, no. Entre el guarda y su relevo, no | `supabase/tests/vista_capas.sql` |
| C403 | Lecturas falsas, flojas, sin ubicación, fuera de ronda o de después de entregar: no cuentan para calientes y frías | `supabase/tests/vista_capas.sql` |
| C404 | La mediana y sus límites exactos (la mitad y vez y media). Una garita con diez veces más rondas no vuelve "poco" al resto. Todo parecido: todo normal | `supabase/tests/vista_capas.sql` |
| C405 | 7 y 30 días cortan a la medianoche de `private.photo_tz`; la ronda de 11:50 PM a 12:10 AM entra entera por el día en que se abrió; otro período se rechaza | `supabase/tests/vista_capas.sql` |
| C406 | Con 4 rondas no hay niveles y dice cuántas van; con 5, sí. Dice cuántas rondas no guardaron camino, y ninguna de esas suma ni resta en los colores | `supabase/tests/vista_capas.sql` |
| C407 | Internet y GPS: los límites de 5 y 20 %, 19 lecturas, 200 de un solo día, internet apagado a mano, lectura sin ubicación, y por compañía | `supabase/tests/vista_capas.sql` |
| C408 | La ficha del guarda y la capa dicen lo mismo en cada cuadro del sitio, con cada compañía. Las pruebas de zona del PR 265 (C526 a C529) siguen pasando | `supabase/tests/vista_capas.sql`, `supabase/tests/ubicacion_real.sql` |
| C409 | El camino de una ronda contesta igual que antes de este cambio, con huecos, relevo y lecturas flojas; y el resumen mensual, igual | `supabase/tests/ubicacion_real.sql` |
| C410 | Mover el pin del sitio no corre los cuadros. Lo que queda a más de 100 metros del círculo no sale | `supabase/tests/vista_capas.sql` |
| C411 | Administrador, supervisor del sitio, súper admin, monitoreo y quien lo cubre, sí. Guarda, cliente, residente, supervisor de otro sitio, otra empresa y sin sesión, no. Módulo apagado: lo dice y no entrega nada | `supabase/tests/vista_capas.sql` |
| C412 | La respuesta no trae ningún guarda, ronda, compañero ni hora de lectura, fuera de la última vez que pasó una ronda | `supabase/tests/vista_capas.sql` |
| C413 | 180 mil lecturas en 30 días: cada capa contesta en menos de 2 segundos | `supabase/tests/vista_capas.sql` |
| C414 | Una sola dueña de cada cuenta, y ninguna función de alertas, turnos o pánico pregunta por ellas | `supabase/tests/una_regla_un_dueno.sql` |
| C415 | Cada mensaje en su momento. Falló la base: Reintentar, nunca "no pasó ninguna ronda" ni un mapa sin pintar y callado | `test/vista/vista_capas_test.dart` |
| C416 | Los cinco lugares: junta cuadros vecinos, del más grande al más chico, con el nombre más cercano; sin nombre a 150 m, "Al norte del sitio" | `test/vista/vista_capas_test.dart` |
| C417 | Una capa que pinta apaga a la otra; Cámaras es aparte. Cambiar de sitio con la capa encendida pide la del nuevo y nunca pinta la del anterior. Una respuesta que llega tarde no pisa a la nueva | `test/vista/vista_capas_test.dart` |
| C418 | La petición nueva sale; ninguna otra se abre | `test/vista/solo_mirar_test.dart` |
| C419 | En teléfono y PC, con calles y sin ellas: se pinta lo que contestó la base, en su lugar; tocar dice su dato; apagarla deja el mapa como estaba; con una ronda abierta o editando se esconde y vuelve | `e2e/vista.js` |
| C420 | Los colores de las capas no son los de las alertas ni los de las entradas, y se distinguen entre sí sobre las calles | `e2e/vista.js` |

## Decidido por Claude
Ninguno cambia lo que suena ni quién responde.
- **Quién las ve:** los mismos que ven las rondas y la ubicación. Es ver algo nuevo: se le muestra a Isaac antes de fusionar.
- Calientes y frías cuenta rondas y no tiempo, y compara con lo usual del sitio.
- Los límites: la mitad y vez y media, 5 rondas para dar colores, 7 o 30 días.
- El internet se ve por compañía telefónica.
- No dice qué guarda pasó ni cuál faltó: eso está en cada ronda, con su contexto.

## Fuera de este diseño
- **La capa de incidentes:** su propio PR, después de este.
- **La tarjeta en texto para el supervisor** en la app normal y el permiso del 3D: su propio PR.
- Los meses anteriores a los 30 días, que quedan en el resumen mensual.
- Avisar o alertar por una zona fría o sin señal.
- Lo que ve el cliente.
