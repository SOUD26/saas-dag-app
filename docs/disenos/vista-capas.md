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
La primera versión contaba visitas a los puntos, y la segunda contaba líneas. Las dos fallaban por lo mismo: **lo que no se sabía se leía como "nadie pasó"**. Aquí cada ronda contesta una de tres cosas de cada cuadro: **pasó**, **no pasó** o **no se sabe**. Solo se dice "poco" o "nadie" cuando lo que no se sabe no alcanza para cambiarlo.

**Qué rondas cuentan** (`private.walked_rounds`): las que se abrieron en los últimos 7 días, contando hoy, desde la medianoche en la zona horaria del resumen mensual (`private.photo_tz`); que ya terminaron, no se cancelaron, y en las que alguien leyó al menos un punto. La que nadie hizo no cuenta: no hay camino que falte. La que quedó incompleta sí: la pregunta es por dónde se pasó. La de 11:50 PM a 12:10 AM cuenta entera por el día en que se abrió.

**Qué contesta cada ronda de un cuadro** (`private.round_cells`). Se miran las lecturas de `private.round_reads`, de una en una con la que sigue:

| Entre dos lecturas buenas seguidas | Qué contesta |
|---|---|
| 90 segundos o menos entre ellas, y las dos con margen de 12 m o menos | **Pasó** por los cuadros con el centro a 10 metros o menos de la línea |
| 90 segundos o menos, y alguna con margen de 12 a 40 m | **No se sabe** en la franja de 10 metros más el margen mayor. Fuera de ella, no pasó por ahí |
| Más de 90 segundos (sin lecturas, flojas, falsas o sin ubicación) | **No se sabe** en todo lo que pudo alcanzar a 2 metros por segundo, paso muy rápido, de la primera a la segunda en ese tiempo |
| Más de 90 segundos, pero quieto: a 25 metros o menos una de otra, 4 minutos o menos, y ninguna mala en medio | Se quedó ahí. Quieto, el teléfono lee cada 3 minutos |

| Las orillas | Qué contesta |
|---|---|
| De la hora en que se abrió, o en que ese guarda recibió, a su primera lectura buena, si pasan 4 minutos | **No se sabe** en lo que pudo alcanzar en ese tiempo |
| De su última lectura buena a la hora en que terminó, o en que entregó | Igual |
| Entre el guarda y su relevo | Nunca se unen: cada uno tiene sus dos orillas |
| Un punto lo leyó alguien que no tiene lecturas en esa ronda (un supervisor que cubre, un teléfono viejo, el aviso sin aceptar) | **No se sabe** en ningún cuadro, salvo en los que sí pasó otro |
| Ninguna lectura buena en toda la ronda | **No se sabe** en ningún cuadro |

Lo que no cae en ninguna de esas filas es **no pasó**. Si una ronda dice "pasó" y también "no se sabe" del mismo cuadro, vale "pasó". Dos pasadas en la misma ronda cuentan una, y diez minutos parado también.

Así, donde el GPS falla siempre el cuadro sale "no se sabe", nunca "nadie": no hace falta otra regla para esas zonas.

**Lo usual** es la mediana de las **pasadas**, no de los cuadros: se ordenan los cuadros por cuántas rondas pasaron, y se toma el que llega a la mitad de todas las pasadas. Con la de los cuadros, un error normal del GPS toca muchos cuadros de la orilla con una o dos rondas y la baja tanto que la calle descuidada sale normal.

**Qué sale de cada cuadro** (`private.walk_cells`). *Pasaron* son las rondas que pasaron; *pudieron*, esas más las que no se saben:

| Color | Cuándo, en este orden |
|---|---|
| Mucho | Pasaron vez y media lo usual, o más |
| Normal | Pasaron la mitad de lo usual, o más |
| Nadie pasa (sin color) | Pudieron: ninguna |
| Poco | Pudieron menos de la mitad de lo usual |
| No se sabe (rayado gris) | Lo demás: pasaron pocas que se sepa, y las que faltan podrían cambiarlo |

**Hasta qué error de GPS se confía.** Simulado: 45 rondas por una vuelta, y una calle lateral por la que solo pasaron 15.

| Margen de las lecturas | Lo usual | La vuelta sale normal | La lateral sale poco |
|---|---|---|---|
| Perfecto | 45 | 100 % | 100 % |
| Unos 6 m | 41 | 100 % | 100 % |
| Unos 12 m | 32 | 100 % | 97 % |
| Unos 18 m | 24 | 99 % | 43 % |

Por eso el límite es 12 metros. Con más margen la lectura no dice por qué calle iba, y pasa a "no se sabe".

**Con menos de 5 rondas en las que algo se sepa no hay colores:** se dice cuántas van.

**El resumen mensual cuenta igual.** Hoy `private.track_cleanup_tick` suma una ronda a un cuadro si hubo una lectura dentro. Pasa a preguntarle a `private.round_cells`, antes de borrar, por las rondas de `private.walked_rounds`: suma las que pasaron, también en cuadros sin ninguna lectura. Todavía no hay nada resumido: empieza a los 90 días.

**"Ver su ronda" usa las mismas lecturas.** Hoy mide el hueco contra la lectura anterior, buena o floja, y une dos buenas aunque entre ellas haya varios minutos flojos. Pasa a medirlo entre buenas: ahí la línea sale cortada y dice "Sin ubicación buena entre 4:10 y 4:14 PM". Las lecturas flojas se siguen entregando igual.

### Internet y GPS
Los mismos tres niveles, límites y 30 días que ya usa la ficha del guarda (diseño del PR 265): "casi nunca falla", "a veces falla", "falla seguido", y "sin datos" con menos de 20 lecturas o de menos de 3 días. **Sin datos nunca se pinta como bueno.**

**Una sola cuenta para la ficha y la capa.** La zona de un cuadro son los cuadros cuyo centro queda a 25 metros o menos del suyo. `private.zone_quality` pasa a contestar lo del cuadro donde está el guarda. Antes medía 25 metros desde el punto exacto: puede cambiar en la orilla de una zona, por unos metros, y a cambio la ficha y el mapa nunca dicen cosas distintas del mismo lugar.

**El internet es por compañía telefónica,** como en la ficha: una calle puede ser buena con una y mala con otra. Si hay lecturas de varias, se escoge arriba de la leyenda; empieza en la que más lecturas tiene.

### Lo que sale de la base
Por cuadro: su centro, su nivel, cuántas lecturas o cuántas rondas pasaron y de cuántas no se sabe, y la última vez que se sabe que pasó una. **Ni guardas, ni horas de cada lectura, ni caminos.** Las lecturas de después de entregar no cuentan, aunque todavía no se hayan borrado (C543 del PR 265).

### Cuánto tarda
Medido en una base local con datos inventados: 5 puestos, 180 mil lecturas en 30 días, y una de cada seis rondas con un hueco. Calientes y frías, 7 días y unas 280 rondas: 1.1 s. Internet y GPS, 30 días: 0.1 s. Calientes y frías con 30 días tardó 4.7 s: por eso son solo 7, los de la muestra. Se pide al encender la capa y no se repite cada minuto. No se guarda una copia aparte.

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
| Calientes y frías, encendida | "Por dónde pasó la ronda en 7 días. Se caminaron 45 rondas; lo usual es que pasen 32 por un mismo lugar. Es aproximado: cada cuadro mide 10 metros." |
| Hay rondas de las que falta algo | "De 8 rondas falta parte del camino o todo." Al tocarlo: "El teléfono estuvo sin ubicación buena, o quien caminó no la estaba guardando." |
| Hay lugares en "no se sabe" | "Rayado: no se sabe si se pasa. No cuente ese lugar como descuidado." |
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
| C403 | Hueco de 91 segundos, tramo flojo, falso o sin ubicación: "no se sabe" en lo que pudo alcanzar, y "no pasó" justo fuera. Con margen de 12 m, pasó; de 13, no se sabe en la franja | `supabase/tests/vista_capas.sql` |
| C404 | La primera parte sin internet y nunca llegada, la última lectura mucho antes de terminar, y el relevo a media ronda: cada orilla da "no se sabe" en su alcance | `supabase/tests/vista_capas.sql` |
| C405 | 7 días cortan a la medianoche de `private.photo_tz`; la ronda de 11:50 PM a 12:10 AM entra entera por el día en que se abrió | `supabase/tests/vista_capas.sql` |
| C406 | Cuáles se caminaron: hecha e incompleta con un punto, sí. Cancelada, abierta ahora, y sin ningún punto leído, no | `supabase/tests/vista_capas.sql` |
| C421 | El supervisor que cubre lee los puntos mientras el guarda sigue en la garita con su teléfono: esa ronda es "no se sabe" fuera de la garita, nunca "no pasó". Igual con teléfono viejo o aviso sin aceptar | `supabase/tests/vista_capas.sql` |
| C422 | Zona donde el GPS falla siempre, con 45 rondas que sí pasaron: "no se sabe". Nunca "nadie" ni "poco" | `supabase/tests/vista_capas.sql` |
| C423 | Los límites exactos: vez y media, la mitad, y pudieron. Una ronda más de "no se sabe" que cruza la mitad cambia de "poco" a "no se sabe". Con una sola de "no se sabe" y ninguna pasada, no dice "nadie" | `supabase/tests/vista_capas.sql` |
| C424 | 45 rondas por una vuelta y 15 por la lateral, con margen de 0, 6 y 12 metros (lecturas fijas, sacadas de la simulación): la vuelta normal y la lateral poco. Una garita con diez veces más rondas no vuelve "poco" al resto | `supabase/tests/vista_capas.sql` |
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
- Los límites: la mitad y vez y media, 5 rondas para dar colores, 7 días, margen de 12 metros para decir por qué calle iba, 2 metros por segundo como paso más rápido.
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
