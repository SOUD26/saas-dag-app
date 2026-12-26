# Diseño: "Ver su ronda" en la vista 3D

Isaac dijo que sí el 2026-12-25: tocar a un guarda y ver su ronda sobre el sitio, igual que en el artefacto. Solo lectura, en la vista de prueba (web y APK). La app real no cambia.

## Causa raíz
No es una falla de pantalla: a la vista le falta el dato. Hoy lee por separado los puntos (`patrol_points`) y las lecturas sueltas (`patrol_scans`), y nunca la ronda (`patrol_rounds`): cuándo empezó, hasta cuándo tenía, qué puntos le tocaban y cómo terminó. Con lecturas sueltas no se puede decir "3 de 6" ni "faltó la Cisterna" sin inventar la regla en la pantalla.

De ahí salen otras tres cosas:
- **Monitoreo no ve ninguna ronda.** El contrato de rondas (P2, resuelta por Isaac el 18 de diciembre) dice "Monitoreo siempre ve el estado completo (rondas, puntos, fotos, quién)", y ninguna función de la base se lo da: `private.photo_manages_site` y las políticas de esas tablas nacieron sin monitoreo. La vista repite esa ausencia en cuatro lugares.
- **Demo no tiene rondas.** Su reloj inserta lecturas a mano, sin ronda.
- **Una ronda cerrada cambia después de cerrada.** `private.patrol_round_point_ids` contesta con los puntos de hoy. De una ronda de 3 con 2 leídos, si después quitan el que faltó o lo pasan a otro puesto, dice 2 puntos, los 2 leídos. Nadie lo ha visto porque hoy ninguna pantalla dice qué puntos faltaron en una ronda cerrada: esta sería la primera, y diría que no faltó ninguno.

**Qué guarda la base y qué no.** Guarda cada punto leído, con su hora y el lugar del teléfono en ese momento. Desde que los recorridos se editan en el mapa, también dónde estaba cada punto al cerrarse la ronda; en una cerrada antes, el punto sale en su lugar de hoy y la pantalla lo dice (`vista-editar-recorridos.md`). No guarda por dónde caminó: `guard_presence` conserva solo la última posición y `guard_beats` no trae coordenadas. Por eso la línea une los puntos leídos y la pantalla lo dice.

## Función dueña de la regla
- Quién puede ver las rondas de un sitio: `private.can_see_rounds`
- Quién administra o supervisa un sitio: `private.photo_manages_site` (ya existe, no se toca)
- Quién está haciendo de monitoreo, y de qué empresa: `private.monitor_company` (ya existe, no se toca)
- Si la empresa tiene encendido un módulo: `private.module_on` (ya existe, no se toca)
- Qué puntos le tocan a una ronda, abierta o cerrada: `private.patrol_round_point_ids` (ya existe; cambia para las cerradas)
- Si una alerta sigue abierta: `private.alert_status` (ya existe, no se toca)
- Si las rondas de un sitio van por puesto: `private.patrol_zoned` (ya existe, no se toca)
- Cuándo se abre, se cumple o se vence una ronda, y qué lectura cuenta: `private.patrol_schedule`, `private.patrol_tick` y `private.patrol_record` (ya existen, no se tocan)

## Cómo decide
`private.can_see_rounds(sitio)` responde que sí a quien `private.photo_manages_site` ya le dice que sí (administrador de la empresa, súper admin, supervisor de ese sitio) y, además, a quien hace de monitoreo en la empresa de ese sitio con el módulo Monitoreo encendido. Es la misma forma que ya usa la foto del guarda. Cliente, condómino y guarda siguen con sus propias funciones, que no se tocan.

**Quién más contesta casi lo mismo, y por qué sigue aparte.** Las políticas de lectura de `patrol_rounds`, `patrol_scans`, `patrol_points`, `patrol_settings` y `patrol_post_settings` dejan leer a administrador, súper admin y supervisor del sitio, con otra fórmula, hecha para resolverse una vez por consulta y no por fila (`docs/estabilidad.md`). `public.patrol_status` y las funciones que guardan ajustes preguntan `private.photo_manages_site`, porque son para administrar rondas y monitoreo no las administra. Ninguna se toca. Que no se separen lo cuida C22: para cada rol y cada sitio, quien lee las tablas también pasa `private.can_see_rounds`, y la única diferencia es monitoreo.

A monitoreo no se le abren las tablas porque `patrol_points` guarda el código secreto de cada QR y una política no puede esconder una columna. Lo que ve sale solo por la función de abajo, que no lo entrega.

**Una ronda cerrada conserva sus puntos.** `patrol_rounds` gana la columna `point_ids`. Un disparador la escribe una sola vez, cuando la ronda deja de estar abierta, con lo que en ese momento dice `private.patrol_round_point_ids`. Desde ahí esa misma función contesta con lo guardado. Así no hay que adivinar después cuáles eran, y sirve igual para quien ya la usaba: una lectura que llega tarde a una ronda vencida se compara con los puntos que tenía, no con los de hoy. Desde `docs/disenos/ronda-completa.md` los anota al abrirse, no al cerrarse: agregar o quitar un punto vale desde la ronda siguiente.

## Qué se borra
- En `lib/vista/vista_datos.dart`: las dos lecturas de tablas (`patrol_points` y `patrol_scans`) y el "si es monitoreo, no se pide".
- En `lib/vista/solo_mirar.dart`: `patrol_points` y `patrol_scans` salen de la lista de lo que la vista puede pedir.
- En `lib/vista/vista_persona.dart` y `lib/vista/vista_sitios.dart`: los cuatro "A monitoreo la base no le da los puntos de ronda", y en `lib/vista/vista_mapa.dart` el dato `rondas` que los repetía en la escena.
- En `supabase/staging/demo-viva.sql`: el renglón que inserta lecturas a mano.

## Qué más cambia
- `patrol_rounds`: la columna `point_ids` y el disparador `patrol_round_points`, con su función `private.trg_patrol_round_points`.
- `public.site_rounds`: función nueva, solo lectura, solo con sesión abierta. Recibe un sitio; si `private.can_see_rounds` dice que no, contesta "no autorizado". Devuelve:
  - `estado`: `sin_modulo` (la empresa no tiene Rondas), `apagadas` (el sitio no las tiene encendidas) o `encendidas`. Y `by_post`: si van por puesto o es una sola para todo el sitio, que es como nace un sitio. Y `manages`: si quien pregunta puede encenderlas, que es lo que diga `private.photo_manages_site`; la pantalla no lo deduce del rol.
  - `puntos`: los activos del sitio, en su orden: nombre, puesto y ubicación. Nunca el código del QR.
  - `rondas`: las de las últimas 24 horas y las abiertas, sin las canceladas, de la más nueva a la más vieja, hasta 12 por puesto. Cada una con su puesto (ninguno si es de todo el sitio), su hora, su plazo, cómo va, quién la lleva, si espera señal, cuántos puntos tenía (`points_total` si está cerrada), si su alerta sigue abierta, y sus puntos: los que dice `private.patrol_round_point_ids`, sin agregar ni quitar ninguno.
  - De cada punto: cuándo se leyó, quién, con qué (QR o foto), si llegó tarde por falta de señal y si se leyó lejos. Si no cuenta ninguna lectura, la última que no contó y por qué, tal como la anotó `private.patrol_record`: ubicación falsa, hora vieja, lejos, o leída por quien no tenía ese puesto.
  - `lecturas`: las de 24 horas, hasta 500, para los sitios sin modelo. Es lo que hoy lee la vista.
- `lib/vista/vista_ronda.dart`, nuevo: la ficha de la ronda y su reproductor. `lib/vista/vista_estado.dart` guarda qué ronda está abierta y por qué minuto va. `lib/vista/vista_pantalla.dart` pone el reproductor abajo en el teléfono y arriba en la PC, como en el artefacto.
- `vista_web/mapa.js`: con una ronda abierta, los números cambian de color, sale la línea punteada, la figura del guarda va al último punto leído y aparece la leyenda.
- `supabase/tests/una_regla_un_dueno.sql`: suma la regla. Falla si `public.site_rounds` deja de preguntarle a `private.can_see_rounds`, si esta decide por su cuenta quién administra o monitorea, o si alguien más escribe `point_ids`.
- `supabase/staging/demo-viva.sql`, solo staging: enciende las rondas por puesto en el primer sitio (cada 3 horas, con 2 horas de plazo).
  - En staging el reloj de rondas está apagado casi siempre, y `private.patrol_tick` recorre todas las empresas. Por eso `demo.poner_al_dia` le pide la ronda a `private.patrol_schedule`, la misma función que usa ese reloj, solo para los sitios de Demo.
  - El guarda inventado que tiene el puesto lee con `private.patrol_record`, la función del teléfono. Al terminar de leer se devuelve la identidad que había, para que nada más corra a su nombre.
  - Si todo estuvo parado, lee lo atrasado con la hora que le tocaba, nunca de hace más de 110 minutos (a las 2 horas la base duda de la hora) ni después del plazo.
  - Una ronda de Demo abierta más de 10 minutos después de vencer quiere decir que no hay reloj que la cierre: se cancela, y el puesto puede tener otra.
  - La ronda de una persona que entra como guarda de Demo es suya: nadie la lee por ella.
- Documentos: `docs/disenos/vista-de-prueba.md` (lo que puede salir), `docs/disenos/vista-en-maquetas.md` (el recorrido), `docs/disenos/vista-sitios-modelados.md` (M14b), `docs/supervisor-y-monitoreo.md`, `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`. `docs/admin-y-personal.md`: el renglón para `registro-datos-legal`, porque monitoreo ve ahora las rondas de cada guarda de su empresa.

La migración llega también a la base real. Ahí `public.site_rounds` queda lista y nada la usa todavía. Lo que sí cambia es que las rondas que se cierren desde ese momento conservan sus puntos. No cambia ninguna alerta, ningún aviso ni qué lectura cuenta; solo que "Escaneos completos recibidos: por revisar" se anota cuando llegaron todos los que la ronda tenía, y no los que quedan hoy.

## Cómo se ve
Al final de la ficha del guarda, el botón negro **Ver su ronda**. Abre la más nueva suya: una abierta empieza a reproducirse desde el principio hasta ahora; una terminada sale completa y se puede repetir.

**Cuál es "su ronda".** Primero se mira si hay alguna; los puntos de su puesto, después. Es suya la que lleva a cargo, aquella donde leyó algún punto, y la que está abierta en su puesto o en todo el sitio aunque la lleve otro: ahí la ficha dice quién la lleva. El título dice siempre de qué es: "Ronda de Garita" o "Ronda de todo el sitio".

- **Reproductor:** botón, barra y hora. Va del comienzo de la ronda a su última lectura, o a ahora si sigue abierta. Entre una lectura y la siguiente la figura se queda en el último punto; cuando llega la nueva, se desliza hasta ahí. Con "reducir movimiento" en el equipo, salta.
- **Línea punteada:** entre dos puntos seguidos del recorrido usa el camino del modelo; si se saltó alguno, o el sitio no tiene modelo, va recta. Nunca pasa por un punto que no leyó como si hubiera estado ahí.
- **Lista de puntos,** cada uno con su hora, y **Rondas de las últimas 24 horas** para cambiar de una a otra.
- **Volver** regresa a la ficha del guarda; el botón atrás del teléfono, también.

La actualización de cada minuto no reinicia lo que se está reproduciendo ni cambia la ronda abierta.

## Mensajes
Son iguales para administrador, supervisor, monitoreo y súper admin, salvo donde se indica.

| Cuándo | Qué se lee |
|---|---|
| Siempre, con una ronda abierta en pantalla | "La línea une los puntos que leyó. No es el camino exacto: la app no guarda por dónde caminó." |
| La lleva otro (dos guardas en un puesto, o una sola ronda por sitio) | "La ronda de Garita la lleva Pedro." o "La ronda de todo el sitio la lleva Pedro."; si ya terminó, "la llevó". Con el botón |
| Ninguna ronda suya, y ni su puesto ni el sitio tienen puntos | Por puesto: "Este puesto no tiene recorrido." Una sola por sitio: "Este sitio no tiene puntos de ronda." Sin botón |
| Hay puntos y ninguna ronda suya en 24 horas | "No tiene rondas en las últimas 24 horas." Sin botón |
| Las rondas del sitio están apagadas | "Las rondas de este sitio están apagadas." A quien puede encenderlas (administrador, súper admin, supervisor de ese sitio): "Se encienden en Editar recorridos, en la ficha del sitio." A monitoreo y a quien lo cubre: "Pídale al administrador que las encienda." Si hizo alguna antes de apagarlas, el botón sigue |
| La empresa no tiene el módulo | "Esta empresa no tiene el módulo Rondas." Al súper admin: "Se enciende en Súper admin, en los módulos de la empresa." Al administrador: "Pídalo a SaaS-DAG." A los demás: "Pídaselo al administrador." Sin botón |
| "no autorizado" con la vista abierta (terminó la cobertura, le quitaron el sitio o apagaron Monitoreo) | "Ya no tiene permiso para ver las rondas de este sitio. Si debe verlas, pídaselo al administrador." Sin Reintentar, y lo que había en pantalla se quita |
| No contestó la base | "No se pudo actualizar: la ronda.", con Reintentar. Nunca "no tiene" |
| Abierta, sin ninguna lectura | "Todavía no lee ningún punto." y "Tiene hasta las 4:30 PM. Si no la termina, se avisa a su supervisor." |
| Abierta, a medias | "3 de 6 puntos", "Leyó Parque" y el mismo aviso del plazo |
| Más de 5 minutos después de una lectura, sin otra | "Sin lecturas desde Parque. Se queda en el último punto que leyó: no se sabe por dónde va." |
| Vencida hace menos de 5 minutos | "El plazo terminó a las 4:30 PM. Se espera 5 minutos por si llega algo sin señal." |
| Vencida hace más de 5 minutos, abierta y sin estar en espera | "El plazo terminó a las 4:30 PM y la ronda sigue abierta: el sistema debió cerrarla a las 4:35 PM. Si no cambia en unos minutos, avise a SaaS-DAG." |
| En espera porque el teléfono está sin señales | "En espera: su teléfono no reporta. Se revisa cuando vuelva." |
| Completa | "Ronda completa", "6 puntos en 18 min." |
| Terminó con puntos sin leer | "Faltó Cisterna" o "Faltaron 2 puntos", y "Pregunte a Juan por qué." El punto sale en naranja: "No lo leyó" |
| Terminó, y lo que falta tiene una lectura que no contó | "Cisterna no contó" o "2 puntos no contaron", y "Vea por qué en la lista de puntos." Si además hay otro sin leer, manda "Faltaron…" |
| Terminó sin ninguna lectura | "No hizo la ronda", y "Pregunte a Juan por qué." |
| Venció y ya están todos los puntos | "Los puntos llegaron después del plazo, por falta de señal. Los leyó a tiempo." Con la alerta abierta: "Falta revisar su alerta." Cerrada: "Su alerta ya está cerrada." |
| Faltó un punto que la base ya no puede nombrar (ronda cerrada antes de este cambio) | "Faltó 1 punto que ya no está en el recorrido." |
| Punto que no contó: lejos | "Lo leyó lejos de su lugar: no cuenta." |
| Punto que no contó: ubicación falsa | "Su teléfono dio una ubicación falsa: no cuenta. Hay una alerta." |
| Punto que no contó: hora vieja | "Llegó una lectura con hora de hace más de 2 horas: no cuenta, y no se sabe de qué ronda es. Hay una alerta." |
| Punto que no contó: otro puesto | "Lo leyó Pedro, que no tenía este puesto: no cuenta." |
| Punto leído lejos en un sitio que solo registra el GPS | "Lo leyó lejos de su lugar. En este sitio cuenta." |
| Una lectura llegó tarde | En ese punto: "llegó tarde, sin señal" |
| Un punto lo leyó otra persona | En ese punto: "lo leyó Pedro", o "lo leyó otro guarda" si la base no da su nombre |
| Un punto sin ubicación, o lejos del sitio | "No sale en el mapa: Cisterna no tiene ubicación guardada." o "…queda lejos del sitio." |
| La ronda que se está mirando ya no llega | "Esta ronda ya no está en la lista: se canceló, pasaron más de 24 horas o hay otras más nuevas." y Volver |

## Orden de publicación
La vista puede salir unos minutos antes que la migración en staging. En ese rato la ficha dice "No se pudo actualizar: la ronda" con Reintentar, y se arregla sola. No hace falta APK nuevo de la app real; el de la vista se actualiza solo.

**Con gente adentro.** La migración solo agrega: una columna que puede ir vacía, un disparador y dos funciones, y cambia por dentro `private.patrol_round_point_ids`, que contesta lo mismo para toda ronda abierta. Un cierre que ya había empezado termina bien con cualquiera de los dos textos; si se cierra sin pasar por el disparador, queda sin `point_ids` y se lee como hasta hoy. No toma la tabla de alertas ni nada del pánico. Para agregar la columna espera a `patrol_rounds` 2 segundos como mucho, la suelta y vuelve a intentar.

**Las rondas cerradas antes** no tienen `point_ids` y su lista se contesta con los puntos de hoy. El total sale de `points_total`, y si falta uno se dice sin nombre. Dura 24 horas: después ya no salen.

**En Demo,** la primera ronda de cada puesto se abre al publicar si su guarda ya lleva 3 horas en él; si no, cuando las cumpla. Se completa unos minutos después según cuántos puntos tenga, a 4 minutos por punto.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Administrador de la empresa, súper admin, supervisor del sitio y operador de monitoreo reciben las rondas del sitio | `supabase/tests/rondas_para_la_vista.sql` |
| C2 | Los de otra empresa, el supervisor de otro sitio, el guarda, el cliente y el condómino reciben "no autorizado"; sin sesión no se puede llamar | `supabase/tests/rondas_para_la_vista.sql` |
| C3 | El supervisor de otro sitio las ve solo mientras cubre monitoreo; al terminar, ya no | `supabase/tests/rondas_para_la_vista.sql` |
| C4 | Con el módulo Monitoreo apagado, monitoreo no las ve; un operador desactivado, tampoco | `supabase/tests/rondas_para_la_vista.sql` |
| C5 | Monitoreo sigue sin leer las tablas de rondas. En la respuesta no aparece el valor de ningún código de QR del sitio, ni su huella, con ningún nombre | `supabase/tests/rondas_para_la_vista.sql` |
| C6 | Los puntos salen en su orden, con los apagados fuera; en una ronda por puesto, solo los de ese puesto | `supabase/tests/rondas_para_la_vista.sql` |
| C7 | Ronda hecha con `private.patrol_record`: cada punto con su primera lectura, quién y con qué; un segundo escaneo no cambia la hora | `supabase/tests/rondas_para_la_vista.sql` |
| C8 | Lo que no cuenta sale sin hora de lectura y con su razón: lejos, ubicación falsa, hora vieja (solo en rondas que ya habían empezado) y otro puesto. Si después lo lee bien, queda la lectura y se va la razón. Con `gps_mode = record`, leer lejos cuenta y sale marcado. Una atrasada cuenta y sale marcada | `supabase/tests/rondas_para_la_vista.sql` |
| C9 | Vencida con `private.patrol_tick`: los puntos sin leer salen sin hora. Después de cerrada no cambia: si apagan el punto que faltó, lo pasan a otro puesto, traen uno de otro puesto o crean uno nuevo, siguen los mismos y el mismo total. Si lo que faltaba llega tarde, sale leído, con su alerta abierta o cerrada. De una cerrada antes de este cambio, el total no cambia | `supabase/tests/rondas_para_la_vista.sql` |
| C10 | Las canceladas y las de más de 24 horas no salen; la abierta sí, aunque sea más vieja; nunca más de 12 por puesto | `supabase/tests/rondas_para_la_vista.sql` |
| C11 | `estado` dice sin módulo, apagadas o encendidas | `supabase/tests/rondas_para_la_vista.sql` |
| C12 | La prueba falla si alguien le quita la pregunta a `public.site_rounds`, si `private.can_see_rounds` decide sola quién administra o monitorea, si alguien más escribe `point_ids`, o si `public.site_rounds` elige los puntos por su cuenta | `supabase/tests/una_regla_un_dueno.sql` |
| C13 | La vista puede pedir `site_rounds` y ya no puede pedir `patrol_points` ni `patrol_scans` | `test/vista/solo_mirar_test.dart` |
| C14 | Cada mensaje de la tabla sale en su caso y con el texto de cada rol, también cada razón de C8 en los dos modos de GPS | `test/vista/vista_ronda_test.dart` |
| C15 | El botón sale solo si hay ronda suya; abre la más nueva; Volver y el botón atrás regresan a la ficha del guarda. Con una sola ronda por sitio sale aunque el puesto no tenga puntos | `test/vista/vista_ronda_test.dart` |
| C16 | La abierta se reproduce hasta ahora y se detiene; la terminada sale completa; repetir empieza de cero; pausar y mover la barra funcionan | `test/vista/vista_ronda_test.dart` |
| C17 | Llega una actualización mientras se reproduce: sigue en el mismo minuto y en la misma ronda. Si falla, se conserva lo que había y se dice. Si contesta "no autorizado", se quita y no se ofrece Reintentar | `test/vista/vista_ronda_test.dart` |
| C18 | Con relevo a media ronda, cada punto dice quién lo leyó, y la ronda sale en la ficha de los dos. Con dos guardas en el puesto, la abierta sale en la de los dos y dice quién la lleva | `test/vista/vista_ronda_test.dart` |
| C19 | En la escena: leídos en verde, faltantes en naranja, pendientes en blanco; la línea sigue el camino entre seguidos y va recta si se saltó uno; la figura está en el último leído | `e2e/vista.js` |
| C20 | Se ve entero a 360, 392 y 1280 px, en la escena 3D y en el plano, y entrando como monitoreo | `e2e/vista.js` |
| C21 | En Demo, los guardas inventados hacen sus rondas completas y a tiempo, y no nace ninguna alerta: solo con `demo-viva` (seguido, parado 1 hora y parado 3 horas a media ronda) y con todos los relojes (seguido y parado 1 hora). Tras una parada larga ningún puesto se queda sin ronda. Una persona que toma un puesto tiene su ronda, nadie la lee por ella, y al vencer el puesto vuelve a tener otra. Si alguien las apaga, no se vuelven a encender | `supabase/tests/demo_viva.sql` |
| C22 | Para cada rol y cada sitio: quien lee las tablas de rondas también pasa `private.can_see_rounds`, y lo único que se suma es monitoreo en su empresa | `supabase/tests/rondas_para_la_vista.sql` |
| C23 | Con una sola ronda para todo el sitio, trae los puntos de todos los puestos y quién la lleva, y `by_post` lo dice. Con rondas por puesto, cada una dice el nombre del suyo; la que no tiene puesto es la de todo el sitio y trae solo sus puntos. `manages` es verdadero solo para quien puede encenderlas | `supabase/tests/rondas_para_la_vista.sql` |

## Qué queda distinto del artefacto
- La figura no camina minuto a minuto: va de punto leído a punto leído. En el artefacto se ve una posición por minuto, que la base no guarda.
- "Movimiento", "Pasos", "Piso" y "Precisión del GPS" no salen: son datos que la app no tiene o que esta vista no lee.
- "3 rondas de ahora" y los botones para saltar de un sitio a otro no salen: se llega por el guarda.
- La lista dice "Rondas de las últimas 24 horas" y no "Rondas de hoy", para que un turno de noche se vea entero.

## Qué queda pendiente del contrato
P2 dice que monitoreo ve también las fotos de los puntos. Aquí no salen para nadie: la base todavía no se las da a monitoreo, y mostrarlas es otro permiso, sobre los archivos. Va en su propio PR.

En Demo, si todo estuvo parado más de 2 horas a media ronda **con los relojes prendidos**, el reloj cierra la ronda como incompleta y abre su alerta, igual que en cualquier empresa. Es verdad y no se tapa: la cierra el administrador de Demo. Lo mismo si una persona toma un puesto y no hace la ronda.

## Decidido por Claude
- Monitoreo ve las rondas en esta vista. Lo dice el contrato de rondas (P2, resuelta por Isaac) y lo pidió para la vista el 25 de diciembre; hasta hoy la base no lo cumplía.
- El supervisor que cubre monitoreo también, mientras cubre: la misma regla que Isaac eligió para la foto.
- Hasta 12 rondas por puesto y 24 horas. No cambia quién puede, a quién le suena ni quién responde.
