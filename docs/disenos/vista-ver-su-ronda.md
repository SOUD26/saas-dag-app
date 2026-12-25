# Diseño: "Ver su ronda" en la vista 3D

Isaac dijo que sí el 2026-12-25: tocar a un guarda y ver su ronda sobre el sitio, igual que en el artefacto. Solo lectura, en la vista de prueba (web y APK). La app real no cambia.

## Causa raíz
No es una falla de pantalla: a la vista le falta el dato. Hoy lee por separado los puntos (`patrol_points`) y las lecturas sueltas (`patrol_scans`), y nunca la ronda (`patrol_rounds`): cuándo empezó, hasta cuándo tenía, qué puntos le tocaban y cómo terminó. Con lecturas sueltas no se puede decir "3 de 6" ni "faltó la Cisterna" sin inventar la regla en la pantalla.

De ahí salen otras dos cosas:
- **Monitoreo no ve ninguna ronda.** El contrato de rondas (P2, resuelta por Isaac el 18 de diciembre) dice "Monitoreo siempre ve el estado completo (rondas, puntos, fotos, quién)", y ninguna función de la base se lo da: `private.photo_manages_site` y las políticas de esas tablas nacieron sin monitoreo. La vista repite esa ausencia en cuatro lugares.
- **Demo no tiene rondas.** Su reloj inserta lecturas a mano, sin ronda.

**Qué guarda la base y qué no.** Guarda cada punto leído, con su hora y el lugar del teléfono en ese momento. No guarda por dónde caminó: `guard_presence` conserva solo la última posición y `guard_beats` no trae coordenadas. Por eso la línea une los puntos leídos y la pantalla lo dice.

## Función dueña de la regla
- Quién puede ver las rondas de un sitio: `private.can_see_rounds`
- Quién administra o supervisa un sitio: `private.photo_manages_site` (ya existe, no se toca)
- Quién está haciendo de monitoreo, y de qué empresa: `private.monitor_company` (ya existe, no se toca)
- Si la empresa tiene encendido un módulo: `private.module_on` (ya existe, no se toca)
- Qué puntos le tocan a una ronda: `private.patrol_round_point_ids` (ya existe, no se toca)
- Cuándo se abre, se cumple o se vence una ronda, y qué lectura cuenta: `private.patrol_tick` y `private.patrol_record` (ya existen, no se tocan)

## Cómo decide
`private.can_see_rounds(sitio)` responde que sí a quien `private.photo_manages_site` ya le dice que sí (administrador de la empresa, súper admin, supervisor de ese sitio) y, además, a quien hace de monitoreo en la empresa de ese sitio con el módulo Monitoreo encendido. Es la misma forma que ya usa la foto del guarda. Cliente, condómino y guarda siguen con sus propias funciones, que no se tocan.

Las tablas `patrol_*` siguen cerradas a monitoreo: ahí está el código secreto de cada QR. Lo que ve sale solo por la función de abajo, que no lo entrega.

## Qué se borra
- En `lib/vista/vista_datos.dart`: las dos lecturas de tablas (`patrol_points` y `patrol_scans`) y el "si es monitoreo, no se pide".
- En `lib/vista/solo_mirar.dart`: `patrol_points` y `patrol_scans` salen de la lista de lo que la vista puede pedir.
- En `lib/vista/vista_persona.dart` y `lib/vista/vista_sitios.dart`: los cuatro "A monitoreo la base no le da los puntos de ronda", y en `lib/vista/vista_mapa.dart` el dato `rondas` que los repetía en la escena.
- En `supabase/staging/demo-viva.sql`: el renglón que inserta lecturas a mano.

## Qué más cambia
- `public.site_rounds`: función nueva, solo lectura, solo con sesión abierta. Recibe un sitio; si `private.can_see_rounds` dice que no, contesta "no autorizado". Devuelve:
  - `estado`: `sin_modulo` (la empresa no tiene Rondas), `apagadas` (el sitio no las tiene encendidas) o `encendidas`.
  - `puntos`: los activos del sitio, en su orden: nombre, puesto y ubicación. Nunca el código del QR.
  - `rondas`: las de las últimas 24 horas y las abiertas, sin las canceladas, de la más nueva a la más vieja, hasta 12 por puesto. Cada una con su hora, su plazo, cómo va, quién la tiene, si espera señal, y sus puntos: los que dice `private.patrol_round_point_ids`, sin los creados después de cerrada, más los que se leyeron en ella aunque después se quitaran. De cada punto: cuándo se leyó, quién, con qué (QR o foto), si llegó tarde por falta de señal, y si lo intentó lejos del lugar.
  - `lecturas`: las de 24 horas, hasta 500, para los sitios sin modelo. Es lo que hoy lee la vista.
- `lib/vista/vista_ronda.dart`, nuevo: la ficha de la ronda y su reproductor. `lib/vista/vista_estado.dart` guarda qué ronda está abierta y por qué minuto va. `lib/vista/vista_pantalla.dart` pone el reproductor abajo en el teléfono y arriba en la PC, como en el artefacto.
- `vista_web/mapa.js`: con una ronda abierta, los números cambian de color, sale la línea punteada, la figura del guarda va al último punto leído y aparece la leyenda.
- `supabase/tests/una_regla_un_dueno.sql`: suma la regla. Falla si `public.site_rounds` deja de preguntarle a `private.can_see_rounds`, o si esta decide por su cuenta quién administra o monitorea.
- `supabase/staging/demo-viva.sql`: enciende las rondas por puesto en el primer sitio (cada 3 horas, con 2 horas de plazo) y sus guardas inventados las hacen con `private.patrol_record`, la misma función que usa el teléfono. Las abre y las cierra el reloj de siempre. Solo staging.
- Documentos: `docs/disenos/vista-de-prueba.md` (lo que puede salir), `docs/disenos/vista-en-maquetas.md` (el recorrido), `docs/disenos/vista-sitios-modelados.md` (M14b), `docs/supervisor-y-monitoreo.md`, `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`. `docs/admin-y-personal.md`: el renglón para `registro-datos-legal`, porque monitoreo ve ahora las rondas de cada guarda de su empresa.

La migración llega también a la base real, donde la función queda lista y nada la usa todavía.

## Cómo se ve
Al final de la ficha del guarda, el botón negro **Ver su ronda**. Abre la más nueva suya: una abierta empieza a reproducirse desde el principio hasta ahora; una terminada sale completa y se puede repetir. "Su ronda" es la que tiene a cargo o donde leyó algún punto.

- **Reproductor:** botón, barra y hora. Va del comienzo de la ronda a su última lectura, o a ahora si sigue abierta. Entre una lectura y la siguiente la figura se queda en el último punto; cuando llega la nueva, se desliza hasta ahí. Con "reducir movimiento" en el equipo, salta.
- **Línea punteada:** entre dos puntos seguidos del recorrido usa el camino del modelo; si se saltó alguno, o el sitio no tiene modelo, va recta. Nunca pasa por un punto que no leyó como si hubiera estado ahí.
- **Lista de puntos,** cada uno con su hora, y **Rondas de las últimas 24 horas** para cambiar de una a otra.
- **Volver** regresa a la ficha del guarda; el botón atrás del teléfono, también.

La actualización de cada minuto no reinicia lo que se está reproduciendo ni cambia la ronda abierta.

## Mensajes
Son iguales para administrador, supervisor, monitoreo y súper admin, salvo donde se indica.

| Cuándo | Qué se lee |
|---|---|
| Siempre, con una ronda abierta | "La línea une los puntos que leyó. No es el camino exacto: la app no guarda por dónde caminó." |
| El puesto no tiene puntos | "Este puesto no tiene recorrido." Sin botón |
| Tiene puntos y ninguna ronda suya en 24 horas | "No tiene rondas en las últimas 24 horas." Sin botón |
| Las rondas del sitio están apagadas | "Las rondas de este sitio están apagadas. Se encienden en Rondas, en la ficha del sitio de la app." Sin botón. Si hizo alguna antes de apagarlas, el botón sigue |
| La empresa no tiene el módulo | "Su empresa no tiene el módulo Rondas." Sin botón |
| No contestó la base | "No se pudo actualizar: la ronda.", con Reintentar. Nunca "no tiene" |
| Abierta, sin ninguna lectura | "Todavía no lee ningún punto." y "Tiene hasta las 4:30 PM. Si no la termina, se avisa a su supervisor." |
| Abierta, a medias | "3 de 6 puntos", "Leyó Parque" y el mismo aviso del plazo |
| Más de 5 minutos después de una lectura, sin otra | "Sin lecturas desde Parque. Se queda en el último punto que leyó: no se sabe por dónde va." |
| Vencida hace menos de 5 minutos | "El plazo terminó a las 4:30 PM. Se espera 5 minutos por si llega algo sin señal." |
| En espera porque el teléfono está sin señales | "En espera: su teléfono no reporta. Se revisa cuando vuelva." |
| Completa | "Ronda completa", "6 puntos en 18 min." |
| Terminó con puntos sin leer | "Faltó Cisterna" o "Faltaron 2 puntos", y "Pregunte a Juan por qué." El punto sale en naranja: "No lo leyó" |
| Terminó sin ninguna lectura | "No hizo la ronda", y "Pregunte a Juan por qué." |
| Venció y después llegaron todos los puntos | "Llegó completa después del plazo. Está por revisar en la alerta." |
| Leyó un punto lejos de su lugar | En ese punto: "Lo leyó lejos, no cuenta" |
| Una lectura llegó tarde | En ese punto: "llegó tarde, sin señal" |
| Un punto lo leyó otra persona | En ese punto: "lo leyó Pedro", o "lo leyó otro guarda" si la base no da su nombre |
| Un punto sin ubicación, o lejos del sitio | "No sale en el mapa: Cisterna no tiene ubicación guardada." o "…queda lejos del sitio." |
| La ronda abierta en pantalla ya no está en la lista | "Esta ronda ya tiene más de 24 horas." y Volver |

## Orden de publicación
La vista puede salir unos minutos antes que la migración en staging. En ese rato la ficha dice "No se pudo actualizar: la ronda" con Reintentar, y se arregla sola. No hace falta APK nuevo de la app real; el de la vista se actualiza solo. En Demo, la primera ronda se abre al publicar y tarda unos 40 minutos en completarse.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Administrador de la empresa, súper admin, supervisor del sitio y operador de monitoreo reciben las rondas del sitio | `supabase/tests/rondas_para_la_vista.sql` |
| C2 | Los de otra empresa, el supervisor de otro sitio, el guarda, el cliente y el condómino reciben "no autorizado"; sin sesión no se puede llamar | `supabase/tests/rondas_para_la_vista.sql` |
| C3 | El supervisor de otro sitio las ve solo mientras cubre monitoreo; al terminar, ya no | `supabase/tests/rondas_para_la_vista.sql` |
| C4 | Con el módulo Monitoreo apagado, monitoreo no las ve; un operador desactivado, tampoco | `supabase/tests/rondas_para_la_vista.sql` |
| C5 | Monitoreo sigue sin leer las tablas `patrol_*`, y la respuesta no trae el código de ningún QR | `supabase/tests/rondas_para_la_vista.sql` |
| C6 | Los puntos salen en su orden, con los apagados fuera; en una ronda por puesto, solo los de ese puesto | `supabase/tests/rondas_para_la_vista.sql` |
| C7 | Ronda hecha con `private.patrol_record`: cada punto con su primera lectura, quién y con qué; un segundo escaneo no cambia la hora | `supabase/tests/rondas_para_la_vista.sql` |
| C8 | Una lectura lejos del lugar sale como intento, no como leída; una atrasada sale marcada; una con hora vieja o ubicación falsa no cuenta | `supabase/tests/rondas_para_la_vista.sql` |
| C9 | Vencida con `private.patrol_tick`: los puntos sin leer salen sin hora. Un punto creado después no aparece; uno leído y luego quitado, sí | `supabase/tests/rondas_para_la_vista.sql` |
| C10 | Las canceladas y las de más de 24 horas no salen; la abierta sí, aunque sea más vieja; nunca más de 12 por puesto | `supabase/tests/rondas_para_la_vista.sql` |
| C11 | `estado` dice sin módulo, apagadas o encendidas | `supabase/tests/rondas_para_la_vista.sql` |
| C12 | Si alguien le quita la pregunta a `public.site_rounds`, o `private.can_see_rounds` decide sola quién administra o monitorea, la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| C13 | La vista puede pedir `site_rounds` y ya no puede pedir `patrol_points` ni `patrol_scans` | `test/vista/solo_mirar_test.dart` |
| C14 | Cada mensaje de la tabla sale en su caso, también para monitoreo | `test/vista/vista_ronda_test.dart` |
| C15 | El botón sale solo si hay ronda suya; abre la más nueva; Volver y el botón atrás regresan a la ficha del guarda | `test/vista/vista_ronda_test.dart` |
| C16 | La abierta se reproduce hasta ahora y se detiene; la terminada sale completa; repetir empieza de cero; pausar y mover la barra funcionan | `test/vista/vista_ronda_test.dart` |
| C17 | Llega una actualización mientras se reproduce: sigue en el mismo minuto y en la misma ronda; si falla, se conserva lo que había y se dice | `test/vista/vista_ronda_test.dart` |
| C18 | Con relevo a media ronda, cada punto dice quién lo leyó, y la ronda sale en la ficha de los dos | `test/vista/vista_ronda_test.dart` |
| C19 | En la escena: leídos en verde, faltantes en naranja, pendientes en blanco; la línea sigue el camino entre seguidos y va recta si se saltó uno; la figura está en el último leído | `e2e/vista.js` |
| C20 | Se ve entero a 360, 392 y 1280 px, en la escena 3D y en el plano, y entrando como monitoreo | `e2e/vista.js` |
| C21 | En Demo, los guardas inventados hacen sus rondas completas, a tiempo y sin que nazca ninguna alerta, también si el reloj estuvo parado una hora | `supabase/tests/demo_viva.sql` |

## Qué queda distinto del artefacto
- La figura no camina minuto a minuto: va de punto leído a punto leído. En el artefacto se ve una posición por minuto, que la base no guarda.
- "Movimiento", "Pasos", "Piso" y "Precisión del GPS" no salen: son datos que la app no tiene o que esta vista no lee.
- "3 rondas de ahora" y los botones para saltar de un sitio a otro no salen: se llega por el guarda.
- La lista dice "Rondas de las últimas 24 horas" y no "Rondas de hoy", para que un turno de noche se vea entero.

## Decidido por Claude
- Monitoreo ve las rondas en esta vista. Lo dice el contrato de rondas (P2, resuelta por Isaac) y lo pidió para la vista el 25 de diciembre; hasta hoy la base no lo cumplía.
- El supervisor que cubre monitoreo también, mientras cubre: la misma regla que Isaac eligió para la foto.
- Las fotos de los puntos no se muestran en esta vista. No cambia quién puede, a quién le suena ni quién responde.
- Hasta 12 rondas por puesto y 24 horas. No cambia quién puede, a quién le suena ni quién responde.
