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
- Qué rondas se caminaron: `private.walked_rounds` (nueva)
- Si una ronda pasó por un cuadro, no pasó, o no se sabe: `private.round_cells` (nueva)
- Qué cuadro es caliente o frío, y de cuál no se puede decir: `private.walk_cells` (nueva)
- Qué capas se pueden pedir y quién las ve: `public.site_layer` (nueva)
- Quién puede ver las rondas de un sitio: `private.can_see_rounds` (ya existe, no se toca)
- Los límites: `private.track_limits` (ya existe; suma los de este diseño)
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`

## Qué se borra
- En `private.zone_quality`: su cuenta propia de lecturas y sus porcentajes.
- En `public.round_path`: su propia selección de lecturas y de huecos.
- En `private.track_cleanup_tick`: la cuenta del cuadro, que pasa a `private.track_cell`, y la de cuántas rondas pasaron, que pasa a `private.round_cells`.

## Cómo decide

### El cuadro
El sitio se parte en cuadros de 10 metros, los mismos del resumen mensual: contados desde el ecuador y el meridiano cero, así que mover el pin del sitio no los corre. Las capas muestran los que quedan dentro del círculo del sitio más 100 metros. Ese corte es solo de `public.site_layer`: la ficha de un guarda que se alejó más sigue contestando con el historial de donde está.

### Calientes y frías
Las tres primeras versiones fallaron por lo mismo: **lo que no se sabía se leía como "nadie pasó"**. La tercera ya tenía tres respuestas, pero la de fábrica era "no pasó", y cada caso olvidado acusaba a un guarda. Aquí se da vuelta: la respuesta de fábrica es **no se sabe**. "Pasó" y "no pasó" hay que probarlos. Un caso que falte deja un rayado de más; nunca una acusación.

**Qué rondas cuentan** (`private.walked_rounds`): las que se abrieron en los últimos 7 días, contando hoy, desde la medianoche en la zona horaria del resumen mensual (`private.photo_tz`); que ya terminaron, no se cancelaron, y en las que alguien leyó al menos un punto. La que nadie hizo no cuenta: no hay camino que falte. La que quedó incompleta sí: la pregunta es por dónde se pasó. La de 11:50 PM a 12:10 AM cuenta entera por el día en que se abrió.

**Qué contesta cada ronda de un cuadro** (`private.round_cells`):
- **Pasó:** alguna línea segura llegó a 10 metros o menos de su centro.
- **No pasó:** todo el tiempo de la ronda, desde que se abrió hasta que terminó, está cubierto por tramos, y en ninguno pudo llegar a ese cuadro.
- **No se sabe:** todo lo demás.

El tiempo de la ronda se parte en tramos, de una lectura buena a la siguiente, sin dejar ningún rato fuera. El primero sale de la última buena **de antes de abrirse**, del mismo recibo; el último llega hasta que la ronda terminó o ese guarda entregó. No hay reglas aparte para las orillas:

| Tramo | Dónde pudo estar |
|---|---|
| Una lectura detrás de otra: 30 segundos o menos (`read_s` y media) | En la línea, si las dos tienen margen de 12 m o menos: **línea segura**. Si alguna tiene de 12 a 40, en la franja de 10 metros más el margen mayor |
| De 30 a 90 segundos: faltaron una, dos o tres | La misma línea segura o franja, **y además** hasta donde alcanzó a ir y llegar, como en más de 90 segundos |
| Quieto: el teléfono venía siguiendo y ya llevaba quieto lo que dice `still_s` (2 minutos de lecturas a 25 metros o menos), y la que sigue llega antes de 4 minutos, a 25 metros o menos y sin ninguna mala en medio | Ahí mismo: línea segura si las dos tienen margen de 12 m o menos; si no, la franja |
| Más de 90 segundos | Hasta donde alcanzó a ir y llegar en ese tiempo, al paso máximo, más 20 metros por el error. Si el tramo empezó antes de abrirse la ronda, solo cuenta lo que alcanzó después |
| Con una lectura en una sola punta (no hay buena antes de abrir, o no hay después de la última) | Lo que alcanzó desde esa punta |
| Más de 30 segundos, y entre las dos puntas fue más rápido que el paso máximo; o no hay ninguna lectura buena | En cualquier parte |

**La línea prueba dónde pasó; dónde no pasó lo dice siempre el alcance.** Si faltan dos lecturas al doblar una esquina, la recta corta por dentro: prueba la recta, y la esquina queda en "no se sabe".

Las filas se leen en orden, y la de quieto va primero. **El paso máximo** es 2 metros por segundo, o vez y cuarto lo más rápido que se le vio en esa ronda en tramos de 90 segundos o menos: si va en bicicleta, su hueco alcanza más.

**Quién caminó.** Cada persona con el puesto durante la ronda tiene sus tramos, desde que recibió o se abrió la ronda, y nunca se unen con los de otra. Si un punto lo leyó alguien sin lecturas en esa ronda (un supervisor que cubre, un teléfono viejo, el aviso sin aceptar), esa persona pudo estar en cualquier parte. También si hubo un rato sin nadie en el puesto. "No pasó" pide que ninguna haya podido llegar.

Dos pasadas en la misma ronda cuentan una, y diez minutos parado también. Donde el GPS falla siempre sale "no se sabe" sin regla aparte.

**Lo usual es una proporción:** en cada cuadro, de las rondas de las que se sabe, cuántas pasaron. Se toma la mediana de esas proporciones pesada por las pasadas, y solo con cuadros de los que se sabe en 5 rondas o más. Pesada, para que la orilla que toca el error del GPS no la baje. En proporción, para que tampoco la baje un sitio donde el GPS falla mucho: si pasan 45 de 45 y se ven 15, lo usual sigue siendo todas.

**Qué sale de cada cuadro** (`private.walk_cells`). Sobre todas las rondas caminadas, *lo menos* es la parte que se sabe que pasó, y *lo más*, esa más las que no se saben. **Un color sale solo si es el mismo con lo menos y con lo más:**

| Color | Cuándo |
|---|---|
| Mucho | Lo menos llega a vez y media lo usual |
| Normal | Lo menos llega a la mitad de lo usual, y lo más no llega a vez y media |
| Poco | Lo más no llega a la mitad de lo usual |
| Nadie pasa (sin color) | Lo más es cero |
| No se sabe (rayado gris) | Todo lo demás |

**Probado en una simulación** de 45 rondas, antes de escribirlo:

| Qué pasó | Qué sale |
|---|---|
| Todo bien, 4 m de error | Toda la vuelta normal |
| El teléfono empieza a seguir con el latido, 0 a 3 min tarde | Los primeros 100 m rayados; el resto normal |
| Sin ubicación buena los primeros o los últimos 3 minutos y medio | Ese pedazo rayado; el resto normal |
| Bicicleta a 4 m/s, con un hueco de 100 segundos | Todo el tramo del hueco rayado; donde se le vio, normal |
| Faltan 1, 2, 3 o 4 lecturas seguidas al doblar una esquina, siempre ahí | De 1 a 11 pedazos rayados en la esquina; el resto normal |
| Batería baja, solo el latido | Todo rayado |
| El GPS falla siempre en un tramo | Ese tramo rayado |
| Una calle lateral con 15 de 45, sitio grande, error de 0, 4 y 8 m | La vuelta normal y la lateral poco |
| Igual, con 12 m de error (unos 18 de margen, que el diseño ya no acepta como línea segura) | La vuelta normal y la lateral poco |
| En casi todo el sitio se ven 15 de 45 por GPS malo; una calle descuidada tiene 10 de 45, sabidas | Lo visto a medias, rayado; la descuidada, poco |

| La misma lateral en un sitio de un tercio del tamaño (40 m de calle), 8 m de error | La vuelta normal; de tres pedazos, uno poco, uno rayado y uno normal: tan cerca de la vuelta no se distinguen |

En ninguna salió "poco" ni "nadie" donde sí pasaron.

**Lo que cuesta, y se acepta.** Si el guarda no abre la ronda en su pantalla, el teléfono empieza a seguir con el siguiente latido, y lo cercano a la garita se queda rayado. En un sitio chico puede ser casi todo lo que no se camina. Por eso la leyenda dice cómo mejorarlo. Que el teléfono sepa de antemano a qué hora se abre la ronda lo quitaría de raíz: es del seguimiento, no de esta capa, y va en su propio PR.

**Con menos de 5 rondas en las que algo se sepa no hay colores:** se dice cuántas van.

**El resumen mensual cuenta igual.** Hoy `private.track_cleanup_tick` suma una ronda a un cuadro si hubo una lectura dentro. Pasa a preguntarle a `private.round_cells`, antes de borrar, por las rondas de `private.walked_rounds`: suma solo las que pasaron, sin calcular lo que se pudo alcanzar, también en cuadros sin ninguna lectura. Todavía no hay nada resumido: empieza a los 90 días.

**"Ver su ronda" usa las mismas lecturas.** Hoy mide el hueco contra la lectura anterior, buena o floja, y une dos buenas aunque entre ellas haya varios minutos flojos. Pasa a medirlo entre buenas: ahí la línea sale cortada y dice "Sin ubicación buena entre 4:10 y 4:14 PM". Las lecturas flojas se siguen entregando igual.

### Internet y GPS
Los mismos tres niveles, límites y 30 días que ya usa la ficha del guarda (diseño del PR 265): "casi nunca falla", "a veces falla", "falla seguido", y "sin datos" con menos de 20 lecturas o de menos de 3 días. **Sin datos nunca se pinta como bueno.**

**Una sola cuenta para la ficha y la capa.** La zona de un cuadro son los cuadros cuyo centro queda a 25 metros o menos del suyo. `private.zone_quality` pasa a contestar lo del cuadro donde está el guarda. Antes medía 25 metros desde el punto exacto: puede cambiar en la orilla de una zona, por unos metros, y a cambio la ficha y el mapa nunca dicen cosas distintas del mismo lugar.

**El internet es por compañía telefónica,** como en la ficha: una calle puede ser buena con una y mala con otra. Si hay lecturas de varias, se escoge arriba de la leyenda; empieza en la que más lecturas tiene.

### Lo que sale de la base
Por cuadro: su centro, su nivel, cuántas lecturas o cuántas rondas pasaron y de cuántas no se sabe, y la última vez que se sabe que pasó una. **Ni guardas, ni horas de cada lectura, ni caminos.** Las lecturas de después de entregar no cuentan, aunque todavía no se hayan borrado (C543 del PR 265).

### Cuánto tarda
Medido en una base local con datos inventados: 5 puestos, 180 mil lecturas en 30 días, 8 rondas al día en cada puesto. Internet y GPS, 30 días: 0.1 s. Calientes y frías, 7 días y unas 280 rondas: 1.6 s si una de cada seis tiene un hueco largo, y 3 s si lo tienen todas, de más de tres minutos; en las dos, además, faltan lecturas sueltas. Con 30 días tardó 4.7 s: por eso son solo 7, los de la muestra. Los cuadros se calculan solo dentro del corte de la capa. Se pide al encenderla, dice "Buscando…" y no se repite cada minuto. No se guarda una copia aparte.

## Cómo se ve
Igual a la muestra. Un botón **Capas** sobre el mapa del sitio abre la lista con un interruptor por capa. Cámaras se enciende sola o junto con otra; las otras tres pintan las calles y va una a la vez.
- **Con modelo 3D que trae calles,** se pintan solo las calles: cada pedazo lleva el nivel de su cuadro. Así la orilla que toca el error del GPS no se ve ni cuenta. **Sin calles,** se pintan en el suelo, debajo de edificios, puntos y guardas, los cuadros por los que se sabe que pasó alguna ronda, o con lecturas suficientes.
- **Un color por capa, más fuerte cuanto más pasa o más falla:** morado, verde azulado y café, los de la muestra. Ninguno es de alertas (rojo, naranja, amarillo) ni de entradas (verde, rojo, azul). Siempre con su palabra en la leyenda.
- **Tocar una calle pintada** dice su dato en palabras.
- **Debajo del interruptor encendido, hasta cinco lugares:** los más grandes de "falla seguido" y luego "a veces falla"; en calientes y frías, los pedazos de calle de "nadie pasa" y "poco". Sin calles, calientes y frías no trae lista: no se sabría separar un lugar descuidado de la orilla de un camino. Cada uno con el nombre del punto de ronda o la entrada más cercana, a 150 m o menos ("Cerca de Portón norte"), y al tocarlo el mapa lo busca. Así se entiende sin distinguir colores y sin mover el mapa en el teléfono.
- Con una ronda abierta o editando, las capas se esconden y vuelven al salir. Se quedan encendidas al pasar de un sitio a otro, y se apagan al cerrar sesión.

## Mensajes
Iguales para administrador, supervisor de ese sitio, monitoreo (y el supervisor mientras lo cubre) y súper admin. El guarda, el cliente y el residente no ven nada nuevo.

| Cuándo | Qué se lee |
|---|---|
| Lista de capas | "Encienda lo que quiera ver sobre el mapa." |
| Calientes y frías, encendida | "Por dónde pasó la ronda en 7 días. Se caminaron 45 rondas; lo usual es que por un mismo lugar pasen 32. Es aproximado: cada cuadro mide 10 metros." |
| Hay rondas de las que falta algo | "De 8 rondas falta parte del camino o todo." Al tocarlo: "El teléfono estuvo sin ubicación buena, o quien caminó no la estaba guardando." |
| Hay lugares en "no se sabe" | "Rayado: no se sabe si se pasa. No cuente ese lugar como descuidado. Se sabe más si el guarda abre la ronda en su pantalla antes de salir." |
| Sitio sin calles | "Donde no hay color no se vio pasar ninguna ronda." |
| Pocas rondas | "Van 3 rondas con camino guardado en 7 días. Los colores salen desde la quinta." |
| Ninguna ronda caminada | "No hay rondas hechas en estos 7 días." |
| Se caminaron, y de ninguna se sabe nada | "Se caminaron 45 rondas y de ninguna se guardó el camino. Abra la ficha del guarda: ahí dice qué le falta." |
| Tocar una calle | "Poco: pasaron 4 de 45 rondas. Lo usual aquí son 32. La última, hoy 3:10 AM." · "Ninguna ronda pasó por aquí en 7 días." |
| Tocarla, y de algunas no se sabe | Se agrega: "De 3 no se sabe." |
| Tocar una rayada | "No se sabe: se vio pasar a 4 de 45 rondas, y de otras 30 no se sabe. Aquí la ubicación falló o no se guardó." |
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
- **Vista de prueba:** `lib/vista/vista_ronda.dart` (el hueco entre lecturas buenas y su texto), `lib/vista/vista_capas.dart` (nuevo: la lista, los textos y los lugares), `lib/vista/vista_datos.dart`, `lib/vista/vista_estado.dart`, `lib/vista/vista_mapa.dart`, `vista_web/mapa.js`, `vista_web/modelo.js`.
- `supabase/tests/una_regla_un_dueno.sql`: suma las dueñas. Falla si otra función cuenta cuadros, calidad de zona, lecturas de una ronda o qué rondas se caminaron, si un límite aparece escrito fuera de `private.track_limits`, o si algo de alertas, turnos o pánico pregunta por una capa.
- `supabase/staging/demo-viva.sql`, solo staging: la Demo ya camina de verdad (PR 265); suma una zona donde falla el internet y otra donde falla el GPS.
- Documentos: `docs/disenos/vista-de-prueba.md`, `docs/disenos/ubicacion-real-del-guarda.md` (quién contesta por una zona, el hueco entre buenas y cómo cuenta el resumen) y `docs/mapa-de-pantallas.md`.

La app real y su APK no cambian.

## Orden de publicación
Migración y vista en la misma publicación, en ese orden. Una vista vieja abierta sigue igual hasta que se recargue.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C401 | Una ronda que pasa dos veces por un cuadro cuenta una; tres rondas, tres. Un guarda parado 10 minutos, una, y nada alrededor queda en "no se sabe" | `supabase/tests/vista_capas.sql` |
| C402 | Dos lecturas a 25 metros: los cuadros de en medio también cuentan; a 9 metros del centro cuenta y a 11 no, también en la fila de arriba. Entre el guarda y su relevo, no se unen | `supabase/tests/vista_capas.sql` |
| C403 | 30 segundos: la línea sola. 31 y 90: la línea y además "no se sabe" hasta donde alcanzó. 91: solo lo segundo. Hueco falso, flojo o sin ubicación: "no se sabe" hasta donde alcanzó, y "no pasó" justo fuera. Con margen de 12 m es línea segura; de 13, "no se sabe" en la franja | `supabase/tests/vista_capas.sql` |
| C404 | Las orillas: la orden de seguir que llega 1, 2 y 3 minutos tarde, 3 minutos y medio sin GPS al salir y al terminar, sin ninguna lectura antes de abrir, y relevo a media ronda. Lo que pudo alcanzar, "no se sabe" | `supabase/tests/vista_capas.sql` |
| C428 | Ningún rato sin respuesta: en cada ronda de la prueba, los tramos de cada persona suman exactamente el tiempo de la ronda; al quitar una, dos o tres lecturas seguidas, en cualquier lugar y también en una esquina, ningún cuadro pasa de "pasó" o "no se sabe" a "no pasó". Con el paso máximo fijo, porque quitar la más rápida lo baja | `supabase/tests/vista_capas.sql` |
| C429 | Más rápido que el paso máximo: "no se sabe" en todo. En bicicleta a 4 m/s, el hueco alcanza según su paso y no sale "nadie" donde pasó | `supabase/tests/vista_capas.sql` |
| C430 | Ida y vuelta por una calle entre dos latidos, con batería baja: "no se sabe". Quieto de verdad, siguiendo y con 2 minutos quieto: ahí mismo, y nada alrededor en "no se sabe". Quieto con margen de 13 m: la franja | `supabase/tests/vista_capas.sql` |
| C405 | 7 días cortan a la medianoche de `private.photo_tz`; la ronda de 11:50 PM a 12:10 AM entra entera por el día en que se abrió | `supabase/tests/vista_capas.sql` |
| C406 | Cuáles se caminaron: hecha e incompleta con un punto, sí. Cancelada, abierta ahora, y sin ningún punto leído, no | `supabase/tests/vista_capas.sql` |
| C421 | El supervisor que cubre lee los puntos mientras el guarda sigue en la garita con su teléfono: esa ronda es "no se sabe" fuera de la garita, nunca "no pasó". Igual con teléfono viejo o aviso sin aceptar | `supabase/tests/vista_capas.sql` |
| C422 | Zona donde el GPS falla siempre, con 45 rondas que sí pasaron: "no se sabe". Nunca "nadie" ni "poco" | `supabase/tests/vista_capas.sql` |
| C423 | Los cuatro colores en su límite exacto, con lo menos y lo más a cada lado: uno que cruza da "no se sabe". Casi todo el sitio con 15 vistas de 45 y 30 sin saber: lo usual no baja, la calle con 10 de 45 sale "poco" y lo demás rayado | `supabase/tests/vista_capas.sql` |
| C424 | 45 rondas por una vuelta y 15 por la lateral, con margen de 0, 6 y 12 metros (lecturas fijas, sacadas de la simulación): la vuelta normal y la lateral poco | `supabase/tests/vista_capas.sql` |
| C425 | Con 4 rondas en que algo se sabe no hay niveles y dice cuántas van; con 5, sí | `supabase/tests/vista_capas.sql` |
| C407 | Internet y GPS: los límites de 5 y 20 %, 19 lecturas, 200 de un solo día, internet apagado a mano, lectura sin ubicación, y por compañía | `supabase/tests/vista_capas.sql` |
| C408 | La ficha del guarda y la capa dicen lo mismo en cada cuadro del sitio, con cada compañía. Las pruebas de zona del PR 265 (C526 a C529) siguen pasando | `supabase/tests/vista_capas.sql`, `supabase/tests/ubicacion_real.sql` |
| C409 | El camino de una ronda entrega las mismas lecturas que antes, con relevo y flojas. Cambia solo el hueco: 3 minutos flojos entre dos buenas lo son | `supabase/tests/ubicacion_real.sql` |
| C426 | El resumen mensual y la capa dicen el mismo número de rondas en cada cuadro, con las mismas rondas; también donde pasó la línea y no hubo lectura | `supabase/tests/vista_capas.sql` |
| C427 | "Ver su ronda" con 3 minutos flojos: la línea sale cortada y dice entre qué horas | `test/vista/vista_ronda_test.dart` |
| C410 | Mover el pin del sitio no corre los cuadros. Lo que queda a más de 100 metros del círculo no sale en la capa; la ficha de un guarda a 300 metros, con historial ahí, contesta igual que antes | `supabase/tests/vista_capas.sql` |
| C411 | Administrador, supervisor del sitio, súper admin, monitoreo y quien lo cubre, sí. Guarda, cliente, residente, supervisor de otro sitio, otra empresa y sin sesión, no. Módulo apagado: lo dice y no entrega nada | `supabase/tests/vista_capas.sql` |
| C412 | La respuesta no trae ningún guarda, ronda, compañero ni hora de lectura, fuera de la última vez que se sabe que pasó una ronda | `supabase/tests/vista_capas.sql` |
| C413 | Con muchas lecturas de pocos recibos, `private.track_turn` se llama una vez por recibo y no por lectura, en las tres capas. El tiempo se mide aparte y se escribe en el PR | `supabase/tests/vista_capas.sql` |
| C414 | Una sola dueña de cada cuenta, y ninguna función de alertas, turnos o pánico pregunta por ellas | `supabase/tests/una_regla_un_dueno.sql` |
| C415 | Cada mensaje en su momento. Falló la base: Reintentar, nunca "nadie" ni un mapa sin pintar y callado. "Donde no hay color…" solo en sitio sin calles | `test/vista/vista_capas_test.dart` |
| C416 | Los cinco lugares, solo de calles en calientes y frías: junta cuadros vecinos, del más grande al más chico, con el nombre más cercano; sin nombre a 150 m, "Al norte del sitio" | `test/vista/vista_capas_test.dart` |
| C417 | Una capa que pinta apaga a la otra; Cámaras es aparte. Cambiar de sitio con la capa encendida pide la del nuevo y nunca pinta la del anterior. Una respuesta que llega tarde no pisa a la nueva | `test/vista/vista_capas_test.dart` |
| C418 | La petición nueva sale; ninguna otra se abre | `test/vista/solo_mirar_test.dart` |
| C419 | En teléfono y PC, con calles y sin ellas: se pinta lo que contestó la base, en su lugar; tocar dice su dato; apagarla deja el mapa como estaba; "no se sabe" se distingue de "nadie pasa"; con una ronda abierta o editando se esconde y vuelve | `e2e/vista.js` |
| C420 | Los colores de las capas no son los de las alertas ni los de las entradas, y se distinguen entre sí sobre las calles | `e2e/vista.js` |

## Decidido por Claude
Ninguno cambia lo que suena ni quién responde.
- **Quién las ve:** los mismos que ven las rondas y la ubicación. Es ver algo nuevo: se le muestra a Isaac antes de fusionar.
- Calientes y frías cuenta rondas y no tiempo, y compara con lo usual del sitio.
- Los límites: la mitad y vez y media, 5 rondas para dar colores, 7 días, margen de 12 metros para decir por qué calle iba, 2 metros por segundo como paso máximo si no se le vio ir más rápido.
- El rayado de "no se sabe", que la muestra no traía.
- "Ver su ronda" corta la línea también cuando hubo varios minutos sin ubicación buena.
- El internet se ve por compañía telefónica.
- No dice qué guarda pasó ni cuál faltó: eso está en cada ronda, con su contexto.

## Fuera de este diseño
- **La capa de incidentes:** su propio PR, después de este.
- **La tarjeta en texto para el supervisor** en la app normal y el permiso del 3D: su propio PR.
- Calientes y frías de más de 7 días, y los meses anteriores, que quedan en el resumen mensual.
- Avisar o alertar por una zona fría o sin señal.
- Lo que ve el cliente.
