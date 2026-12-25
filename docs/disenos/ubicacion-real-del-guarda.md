# Diseño: la ubicación real del guarda, con su margen de error

Isaac lo pidió el 2026-12-25: saber la última ubicación real de un guarda que salió, hacia dónde iba, qué tan buena era la lectura, y que la línea de la ronda sea el camino que caminó y no una recta entre puntos. Su ejemplo, confirmado: "última ubicación a las 4:05, por la calle de la Fase 2, con margen de error de 15 metros, y una flecha que dice que iba hacia el puente. Es aproximado, y la pantalla lo diría".

Este diseño trae el dato y dos lugares donde se ve: la ficha del guarda y "Ver su ronda", en la vista de prueba. Las capas (calor, internet, GPS, incidentes) y la tarjeta de la app normal van en sus propios PR, encima de esto.

## Causa raíz
La base no guarda dónde estuvo el guarda. `guard_presence` tiene solo la última posición y cada latido pisa la anterior; `guard_beats` conserva la distancia y la precisión, sin coordenadas. Con una sola posición no hay dirección, no hay camino y no hay forma de saber qué zonas fallan. Nace en los datos, no en la pantalla.

De lo mismo salen cuatro cosas: "Fuera del sitio" sin decir hacia dónde, la línea recta de la ronda, el mapa de calor inventado y no poder distinguir un guarda que se fue de un GPS que falló.

El teléfono sí lee la posición cada 3 minutos. Se pierde al llegar.

## Función dueña de la regla
- Cuándo el teléfono sigue el camino de cerca y cuándo no: `private.track_mode`
- En qué sitio estaba de turno el guarda a la hora de una lectura, y si se acepta: `private.track_site`
- Qué lectura se guarda, con qué hora, y qué se descarta: `private.track_store`
- Hacia dónde iba, o "dirección desconocida": `private.track_heading`
- Si en un lugar suele fallar el GPS o el internet: `private.zone_quality`
- La frase que ayuda a decidir: `private.place_advice`
- Qué se borra a los 90 días y qué resumen queda: `private.track_cleanup_tick`
- En el teléfono, cuándo el guarda está quieto y se apaga el GPS: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/TrackRule.kt`
- Si una lectura está dentro del sitio: `private.fix_inside` (ya existe, no se toca)
- Quién puede ver a un guarda en un sitio: `private.can_see_rounds` (ya existe, no se toca)
- Qué puesto tiene el guarda ahora: `private.guard_duty_now` (ya existe, no se toca)
- Si la empresa lo tiene encendido: `private.module_on` (ya existe, no se toca)

## Qué se borra
- En `lib/vista/vista_ronda.dart` y `vista_web/mapa.js`: la recta entre puntos y su frase "No es el camino exacto", solo cuando la ronda tiene camino guardado. Una ronda sin camino las conserva: siguen siendo verdad.

## Cómo decide

### Qué guarda cada lectura
Posición, margen de error en metros, hora, si el GPS era falso, y cómo estaba el internet en ese momento. También se guarda la lectura que **no** consiguió ubicación: si solo llegaran las buenas, la zona donde el GPS falla saldría "sin datos", que es justo lo que se quiere saber.

El internet se anota así: `con`, `sin`, `apagado` (el guarda lo cortó o puso modo avión, según `PhoneReady.switchedOff`) y `no_llega` (hay red, pero el último envío falló). `apagado` no cuenta contra la zona. Se guardan también las barras y la compañía telefónica, porque una calle puede ser buena con una compañía y mala con otra.

### La hora
El teléfono no manda su hora: manda **hace cuánto** tomó la lectura, medido con el reloj interno que no se puede cambiar a mano. El servidor resta. Si el teléfono se reinició en medio, usa la hora normal y la lectura queda marcada `hora_dudosa`.

`private.device_time` no sirve aquí: a todo lo que tiene más de 2 horas le pone "hace 2 horas", y seis horas sin señal quedarían amontonadas en un minuto. Esa función sigue decidiendo los registros del guarda, que no se tocan.

### Cada cuánto
| Situación | Qué hace el teléfono | Por qué |
|---|---|---|
| De turno, sin ronda y dentro del sitio | Nada nuevo: guarda la posición del latido de 3 min | No gasta más GPS |
| Con una ronda abierta y puntos por leer | Una lectura cada 20 s mientras camina | "cada 15 a 30 s mientras camina" |
| Última lectura fuera del sitio | Una cada 20 s, hasta 30 min seguidos; después, vuelve al latido | Saber hacia dónde salió |
| Quieto 2 min, en cualquiera de las dos | Apaga el GPS. Lo despierta el sensor de movimiento, sin permiso nuevo; si el teléfono no lo tiene, una lectura por minuto | "casi nada quieto" |
| Batería en 20 % o menos y sin cargar | Solo la del latido | La carga que queda es para el pánico |

Lo decide `private.track_mode` y el teléfono obedece: la app no repite la regla. El teléfono la conoce al enviar, o sea con cada latido, y al momento cuando el guarda lee un punto o abre su ronda. Por eso el seguimiento de una salida empieza **hasta 3 minutos después** de salir. Sin internet sigue como venía, hasta 30 min.

Quieto quiere decir que en 2 minutos ninguna lectura se alejó de la primera más que la suma de los dos márgenes.

### Hacia dónde iba
`private.track_heading` toma la última lectura buena (margen de 40 m o menos, no falsa) y busca hacia atrás, hasta 5 minutos, la primera separada por **más que los dos márgenes sumados**. Esa pareja da la dirección. Si no hay pareja, dice "Dirección desconocida" y no hay flecha. Nunca se inventa.

Lo que diga "hacia" es un nombre solo si hay un punto de ronda del sitio a menos de 150 m y dentro de 30 grados de la flecha; el más cercano. Si no, el rumbo: "hacia el sur". Las entradas y los puentes se suman cuando existan en la base (`vista-entradas-y-camaras.md`, PR 261).

### Si la zona suele fallar
`private.zone_quality` mira las lecturas de 30 días a 25 m o menos de ese lugar, de todos los guardas del sitio. Con menos de 20 lecturas o de menos de 3 días distintos contesta **"sin datos"**, nunca "buena". Con suficientes: "casi nunca falla" (menos de 5 %), "a veces falla" (de 5 a 20 %) o "falla seguido" (más de 20 %).

- El GPS falla si no dio ubicación o el margen pasa de 40 m. La que no dio ubicación cuenta en el lugar de la última buena del mismo guarda, si es de 2 minutos antes o menos.
- El internet falla con `sin` o `no_llega`. Se cuenta por compañía telefónica: la del guarda si alcanza; si no, sin datos.

### La frase
`private.place_advice` es la única que la decide. La usan esta ficha, la tarjeta del supervisor y las capas. Gana el primer renglón que se cumpla:

| Qué pasa | Frase |
|---|---|
| Última lectura con GPS falso | "El teléfono manda una ubicación falsa. Llámelo." |
| Más de 6 min sin ninguna lectura, y ahí el internet casi nunca falla | "Aquí la señal casi nunca falla y dejó de reportar. Llámelo ya." |
| Más de 6 min sin ninguna lectura, en otra zona | "Su última ubicación es de hace 25 min. Confírmelo con una llamada." |
| Está dentro del sitio | "Su última ubicación está dentro del sitio." |
| Fuera, y el margen pasa de 40 m, no hubo ubicación, o ahí el GPS falla a veces o seguido | "En esta zona el GPS falla. Confírmelo con una llamada." |
| Fuera, GPS bueno y zona sin datos | "Faltan datos de esta zona. Confírmelo con una llamada." |
| Fuera, GPS bueno y zona que casi nunca falla | "GPS bueno y señal buena. Es probable que sí esté fuera." |

Debajo siempre dice: "Le ayuda a decidir. La alerta sigue igual." **No cambia el color, no calla y no cierra ninguna alerta**, y ninguna función de alertas la lee (C531).

"Fuera" es fuera del **sitio**, igual que la alerta de hoy. La base no sabe dónde queda cada puesto; decir "fuera del puesto" necesita guardarlo y va en otro PR.

### Quién lo ve
Lo que diga `private.can_see_rounds` para el sitio donde está de turno: administrador, súper admin, supervisor de ese sitio y monitoreo. El guarda, el cliente y el condómino, no. Es la misma respuesta para la ronda y para quien la camina: con otra regla se vería la ronda y no el camino, o al revés.

### Solo durante el turno
El teléfono lee solo con el servicio de turno encendido. El servidor lo vuelve a comprobar en `private.track_site`: acepta una lectura si a esa hora el guarda tenía el puesto recibido en ese sitio, según `post_handovers` y `post_holder_ends`. Lo demás se descarta sin guardarlo. Así una lectura que llega tarde, con el puesto ya entregado, entra si es de antes de entregarlo y no entra si es de después.

### Cuánto se guarda
La lectura completa, 90 días (Isaac, 2026-12-25). Al cumplirlos, `private.track_cleanup_tick` suma el día al resumen del mes y lo borra, en el mismo paso: o pasan las dos cosas o ninguna. El resumen es por cuadros de 10 m: cuántas lecturas, cuántas sin buen GPS, cuántas sin internet y cuántas rondas pasaron. **No dice qué guarda fue**, así que puede quedarse sin fecha de borrado. Es la única excepción a "el historial no se borra", y es decisión de Isaac.

## Qué más cambia
**Base** (migración nueva; no toca alertas, latido, pánico, rondas ni turnos)
- `private.guard_track`: las lecturas. En `private` a propósito: ninguna sesión la puede leer directo, solo por las dos funciones de abajo.
- `private.site_track_month`: el resumen por cuadros, sin guarda.
- `public.guard_track_send`: la única puerta de entrada. Recibe la llave del teléfono (la misma del latido) y hasta 100 lecturas, cada una con su id creado en el teléfono; repetir el envío no duplica. Contesta qué ids ya puede borrar el teléfono y el modo que toca. Si el guarda tiene el turno en otro teléfono, según `private.guard_duty_phone`, descarta y no abre ninguna alerta: de eso avisa el latido.
- `public.guard_place`: última ubicación con hora y margen, las de los 30 minutos anteriores, hacia dónde iba, GPS, internet, zona y frase.
- `public.round_path`: el camino de una ronda, en orden, con cada hueco marcado.
- Módulo `ubicacion` en `modules`, **apagado para todas las empresas**. Lo enciende el súper admin donde ya enciende los demás. Apagado, el teléfono no guarda ni manda nada y las pantallas quedan como hoy.
- Tarea diaria `track-cleanup`, a una hora sin otra tarea.
- `ci/anonimizar-reglas.tsv`: la tabla no se copia a staging.
- `supabase/tests/una_regla_un_dueno.sql`: suma las siete dueñas. Falla si otra función escribe en `guard_track`, si alguna de alertas, turnos o pánico la lee, o si la frase se arma en otro lado.
- `supabase/staging/demo-viva.sql`, solo staging: los guardas de Demo caminan de verdad entre sus puntos, por `private.track_store`.

**Teléfono** (APK nuevo)
- `TrackRule.kt`: las reglas puras (quieto, cuándo leer, cuándo parar), probadas sin teléfono.
- `TrackStore.kt`: la cola en el teléfono. Hasta 3,000 lecturas; si se llena, salen las más viejas.
- `TrackLane.kt`: lee y manda, en **su propio hilo**. Si se cuelga o falla, el latido y el pánico siguen.
- `DutyService.kt`: enciende y apaga el carril con el turno. `BeatSender.kt`: un renglón que le deja al carril la posición que ya leyó. Lo que manda el latido, cuándo y a quién no cambia (C512).
- `lib/screens/guard/guard_home.dart`: el aviso al guarda. Los que ya aceptaron el anterior ven este antes de que salga la primera lectura.

**Vista de prueba**
- `vista_web/mapa.js`: círculo del margen, puntos anteriores, flecha y camino real, como en la muestra. `lib/vista/vista_persona.dart` y `lib/vista/vista_ronda.dart`: los datos y la frase. `lib/vista/solo_mirar.dart`: las dos funciones nuevas entran a la lista de lo que la vista puede pedir.
- En "Ver su ronda", la línea va por el camino guardado. Donde pasaron más de 90 s sin lectura sale punteada: "Sin lecturas entre 4:10 y 4:14". Una lectura con margen de más de 40 m no dobla la línea.

**Documentos:** `docs/guarda-y-rondas.md`, `docs/alertas-y-panico.md`, `docs/estabilidad.md`, `docs/mapa-de-pantallas.md` y la entrada para `registro-datos-legal`.

## Qué cuesta
Estimado; se mide antes de encenderlo a una empresa.

| | Por guarda, turno de 12 h con 2 h de rondas | Con 5 puestos | Con 100 puestos |
|---|---|---|---|
| Lecturas | unas 600 | 6,000 al día | 120,000 al día |
| Base, con 90 días | unos 0.14 MB | unos 125 MB | unos 2.5 GB |
| Datos del teléfono | alrededor de 1 MB | | |

Cabe en el plan de hoy de la base con el primer cliente, no con cien puestos.

**Batería.** El gasto está en el GPS encendido, no en enviar. No hay cifra honesta sin medirla: en el Redmi, un turno igual con el módulo apagado y otro encendido, misma ronda, mirando el porcentaje por hora. **Se activa para una empresa si gasta hasta 2 puntos más por hora de ronda y 1 punto más en el resto del turno.** Si pasa, se sube a 30 s y se mide otra vez.

## Mensajes
| Quién | Cuándo | Qué se lee |
|---|---|---|
| Guarda | Una vez, antes de la primera lectura | "Su teléfono guarda por dónde camina. Durante el turno se guarda su ubicación cada 3 minutos. En las rondas, o si sale del sitio, cada 20 segundos. La ven su supervisor, monitoreo y la administración. Se borra a los 90 días. Fuera del turno no se guarda nada." Botón "Entendido" |
| Guarda | Mientras sigue el camino | La notificación fija suma: "Guardando su recorrido" |
| Quien puede verlo | Hay ubicación | "4:11 PM, margen de 15 m. Es aproximado." |
| | No hay dirección | "Dirección desconocida" |
| | La lectura no dio ubicación | "A las 4:11 PM el GPS no dio ubicación. La última es de las 4:08 PM." |
| | Llegó tarde | "Tomada sin internet a las 4:11 PM. Llegó a las 4:40 PM." |
| | De turno y sin ninguna lectura | "Todavía no hay ubicaciones de este turno." |
| | Módulo apagado | Nada nuevo: la ficha queda como hoy |
| | El guarda entra por la web o con un APK anterior | "Su teléfono no manda el recorrido. Necesita la versión nueva de la app." |
| | No contestó la base | "No se pudo actualizar: la ubicación.", con Reintentar |

## Qué hechos ya guardan posición (para la capa de incidentes)
| Hecho | ¿Tiene posición? |
|---|---|
| Pánicos (`panic_events`), llegadas (`shift_verifications`), relevos (`post_handovers`), lecturas de ronda (`patrol_scans`) | Sí |
| Incidentes y novedades (`site_log`) | No |
| Salidas del sitio (alertas de presencia) | No |

Con este diseño los dos que faltan se ubican por la hora: la lectura del guarda más cercana, hasta 3 minutos antes o después. No hace falta tocar la bitácora ni las alertas. Los de antes de encender el módulo quedan "sin lugar", y la capa lo dirá.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C501 | Módulo apagado: el envío contesta "apagado", no se guarda nada y el teléfono deja de leer | `supabase/tests/ubicacion_real.sql` |
| C502 | De turno sin ronda y dentro del sitio: modo latido | `supabase/tests/ubicacion_real.sql` |
| C503 | Ronda abierta con puntos por leer: modo seguir; al leer el último, latido | `supabase/tests/ubicacion_real.sql` |
| C504 | Ronda del mismo puesto que lleva otro guarda: no sigue a este | `supabase/tests/ubicacion_real.sql` |
| C505 | Última lectura fuera: seguir; a los 30 min seguidos, latido; si entra y vuelve a salir, seguir otra vez | `supabase/tests/ubicacion_real.sql` |
| C506 | Lectura con margen de más de 100 m o falsa: no dispara "fuera" | `supabase/tests/ubicacion_real.sql` |
| C507 | Quieto 2 min: apaga el GPS; se mueve: lo enciende; sin sensor: una por minuto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C508 | GPS que baila parado, con margen de 20 m: cuenta como quieto | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C509 | Batería en 20 % sin cargar: solo latido; cargando: normal | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C510 | Sin internet más de 30 min siguiendo: vuelve a latido y sigue guardando esas | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C511 | Cola llena: salen las más viejas, nunca las nuevas | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C512 | Con el módulo encendido y el envío roto o colgado, el latido sale igual, a su hora y con lo mismo | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/TrackRuleTest.kt` |
| C513 | El mismo envío dos veces: una sola lectura | `supabase/tests/ubicacion_real.sql` |
| C514 | Seis horas sin señal: cada lectura con su hora, marcada como llegada tarde | `supabase/tests/ubicacion_real.sql` |
| C515 | Reloj del teléfono adelantado o atrasado: la hora sale bien; reinicio en medio: `hora_dudosa` | `supabase/tests/ubicacion_real.sql` |
| C516 | Lectura de más de 24 h, o del futuro: no entra | `supabase/tests/ubicacion_real.sql` |
| C517 | Lectura tomada después de entregar el puesto: no entra; antes de entregarlo y llegada tarde: entra | `supabase/tests/ubicacion_real.sql` |
| C518 | Camino a su casa, con turno por empezar o recién terminado: no entra | `supabase/tests/ubicacion_real.sql` |
| C519 | Turno en otro teléfono: descarta y no abre ninguna alerta | `supabase/tests/ubicacion_real.sql` |
| C520 | Llave vencida, inventada o de cuenta desactivada: "no autorizado" y nada guardado | `supabase/tests/ubicacion_real.sql` |
| C521 | Lectura tardía más vieja que la última: no la reemplaza en la ficha | `supabase/tests/ubicacion_real.sql` |
| C522 | Dos lecturas separadas por más que sus márgenes: flecha con el rumbo correcto | `supabase/tests/ubicacion_real.sql` |
| C523 | Una sola lectura, se movió menos que el margen, o la pareja tiene más de 5 min: "Dirección desconocida" | `supabase/tests/ubicacion_real.sql` |
| C524 | Fue y volvió: la flecha dice hacia dónde iba al final, no al principio | `supabase/tests/ubicacion_real.sql` |
| C525 | Punto de ronda delante: su nombre; ninguno delante: el rumbo | `supabase/tests/ubicacion_real.sql` |
| C526 | 19 lecturas, o 200 del mismo día: "sin datos" | `supabase/tests/ubicacion_real.sql` |
| C527 | Lugar donde el GPS no da ubicación: sale que falla, no "sin datos" | `supabase/tests/ubicacion_real.sql` |
| C528 | Internet apagado a mano: no cuenta contra la zona | `supabase/tests/ubicacion_real.sql` |
| C529 | Buena con una compañía y mala con otra: contesta la del guarda | `supabase/tests/ubicacion_real.sql` |
| C530 | Las siete frases, y cuál gana si se cumplen dos | `supabase/tests/ubicacion_real.sql` |
| C531 | La misma jornada con y sin lecturas: mismas alertas, colores, avisos y cierres | `supabase/tests/ubicacion_real.sql` |
| C532 | Administrador, súper admin, supervisor del sitio y monitoreo ven; supervisor de otro sitio, otra empresa, guarda, cliente y condómino, no | `supabase/tests/ubicacion_real.sql` |
| C533 | Nadie con sesión lee ni escribe las tablas directo | `supabase/tests/ubicacion_real.sql` |
| C534 | Día 90 sigue; día 91 pasa al resumen y se borra. Si falla a mitad, no pasa ninguna de las dos. Correrlo dos veces no suma doble | `supabase/tests/ubicacion_real.sql` |
| C535 | El resumen no permite saber qué guarda fue | `supabase/tests/ubicacion_real.sql` |
| C536 | Dos envíos del mismo guarda a la vez: ni error ni duplicado | `supabase/tests/dos_conexiones/ubicacion_dos_envios.sh` |
| C537 | Ficha: círculo, flecha, frase y hora; sin dirección, sin flecha | `e2e/vista.js` |
| C538 | "Ver su ronda" con camino, con un hueco y sin camino | `e2e/vista.js` |
| C539 | Los textos de cada fila de Mensajes, al ancho del teléfono | `test/vista/vista_ubicacion_test.dart` |
| C540 | El guarda que aceptó el aviso anterior ve el nuevo antes de la primera lectura | `test/guard_track_notice_test.dart` |

Además, en el Redmi y antes de encenderlo a una empresa: batería, pantalla apagada, app fuera de recientes, una hora sin señal y una salida caminando.

## Orden
1. Base, con el módulo apagado: no cambia nada para nadie.
2. Teléfono y vista de prueba, en el mismo PR. Demo encendido en staging.
3. Medición en el Redmi con Seguridad Guatemala. Encenderlo a otra empresa es un paso aparte.

## Decidido por Claude, para mostrar a Isaac
- Seguir cada 20 s también al salir del sitio, hasta 30 min.
- No seguir con la batería en 20 % o menos.
- Guardar barras y compañía telefónica.
- El módulo viene apagado y lo enciende el súper admin. Si se cobra aparte lo decide Isaac.
- Los límites: 40 m para "malo", 20 lecturas de 3 días para opinar de una zona, 5 % y 20 %.
