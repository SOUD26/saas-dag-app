# Diseño: los guardas en turno en el "Mapa de sitios" de la administración
<!-- Regla base 34, solo la parte de los guardas. Los supervisores y el pánico van aparte. -->

## Causa raíz
El "Mapa de sitios" solo pinta sitios. No es solo de pantalla: las posiciones están en tablas que ninguna sesión puede leer, y la única función que entrega la de un guarda (`public.guard_place`) contesta de a uno. Nace en la base: falta una lectura para todo el mapa.

## Función dueña de la regla
- Quién abre el mapa de todos los guardas (solo la administración, solo su empresa): `public.guard_map` (nueva), con `private.my_admin_company` (ya existe, no se toca)
- Si la empresa guarda y muestra ubicación: `private.module_on` con el módulo `ubicacion` (ya existe, no se toca)
- Quién está en cada puesto, recibido o cubriendo: `private.post_people` (ya existe; no cambia lo que contesta)
- Desde y hasta cuándo vale un recibo: `private.track_turn` (ya existe; no cambia lo que contesta)
- Dónde está hoy el guarda de un recibo: última posición buena, última señal, si está callado, si su horario terminó y no entregó, y por qué no hay posición: `private.track_now` (nueva; sale de `public.guard_place`)
- Dentro, fuera o no se sabe: `private.track_side` (ya existe, no se toca)
- Si se le está siguiendo de cerca: `private.track_mode` (ya existe, no se toca)
- Cada cuánto lee y manda el teléfono: `private.track_limits`
- Cada cuánto pregunta la pantalla: `lib/util/ritmo.dart`

## Qué se borra
- Dentro de `public.guard_place`, estas cuatro decisiones, que pasan a `private.track_now` y las dos funciones la llaman: la última lectura con ubicación y no falsa; la cuenta de "callado"; la de "su horario terminó y ya no se guarda"; y el porqué de no tener posición (sin versión, sin aviso, sin lecturas).

## Qué más cambia
- `public.guard_place`: llama a `private.track_now`. Contesta lo mismo que hoy.
- `public.guard_map`: nueva, solo lectura. Se le quita el permiso a `public` y `anon`, y se da a `authenticated`. Quien no es administrador recibe `42501`.
- `private.track_limits`: `read_s` de 20 a 25 y `send_s` de 60 a 20. Así cada lectura se manda (cada 25 s), como pide la regla 34. Suma envíos a la base solo mientras alguien está en recorrido: 2,4 por cada uno de antes. Se corrige el texto en `docs/disenos/ubicacion-real-del-guarda.md`. El APK no cambia: los números los obedece de la base.
- `private.track_turn`: la condición se parte en dos ramas, para que use índice. Contesta lo mismo.
- `public.post_stays`: índice nuevo `post_stays_post_guard` (puesto, guarda, desde), para la cuenta de "desde cuándo" de `private.post_people`.
- `lib/screens/sites/guard_map_layer.dart` (nuevo): la única pieza que pide y pinta a los guardas, en los dos mapas (`lib/screens/sites/sites_board.dart` y `lib/screens/admin/admin_home.dart`).
- `supabase/tests/una_regla_un_dueno.sql` (R19): la lista de quién lee `guard_track` pasa a tener `track_now`, y se vigila que `guard_map` y `guard_place` no vuelvan a decidir lo que pasó a ella.
- `docs/mapa-de-pantallas.md` y `docs/guarda-y-rondas.md`.
- Ningún permiso de tabla ni política cambia.

## Cómo decide

### Quién sale
`guard_map` recorre los puestos activos de los sitios activos de la empresa del administrador y toma de `post_people` a quien es guarda. No recibe empresa ni sitio como parámetro. Con recibo, le pega `track_turn` de ese recibo y `track_now`. Los dos leen la misma estancia, así que un relevo que se supo tarde no los puede separar; el punto se corta en el fin del recibo. Quien cubre sin haber recibido sale en la lista, sin punto. Sin turno o ya entregado no sale. No se llama a `can_see_rounds`: para un administrador en su empresa ya es siempre cierto.

### Descanso
Quien no está de turno no tiene puesto y no sale. Si su horario terminó, no entregó y su última posición no está **dentro** del sitio (`track_side`), sale en la lista sin punto. Las horas de descanso del puesto (regla 39) no existen todavía; cuando existan, el mapa le pregunta a su dueña.

### Cada cuánto
La app pide con un `Ritmo`: cada 25 s mientras alguien de la respuesta esté en recorrido (`track_mode` = seguir), y cada minuto si no. Solo con el mapa a la vista: montado, su pantalla encima de las demás y la página en primer plano. Los dos mapas comparten la lectura. Al actualizar no mueve el encuadre. La edad de cada punto se cuenta con la hora del servidor que viene en la respuesta y avanza sola.

### Cuánto pesa
Tope: una llamada con 100 guardas de turno y un año de historial tarda menos de 300 ms (caso C18). Lo caro no son las posiciones sino recorrer el historial; se alivia dentro de las dueñas (la rama de `track_turn` y el índice de arriba). Si no llega al tope, no se publica y vuelve a diseño.

## Módulo "ubicacion"
El mapa depende de él (recomendado; falta el sí de Isaac). Apagado, el mapa queda como hoy, con una línea que dice por qué. El latido ya queda en el recorrido, así que el mapa y la ficha leen lo mismo. Una empresa sin el módulo no tiene lo que pide la regla 34, y encendido, un guarda sale con punto solo con la versión nueva y después de tocar "Entendido".

Lo que enciende ese interruptor, además del mapa (`docs/disenos/ubicacion-real-del-guarda.md`):
- Cada guarda ve el aviso "Su teléfono guarda por dónde camina" y toca "Entendido". Sin eso no se guarda su posición.
- En ronda, o hasta 30 minutos fuera del sitio, el teléfono lee y manda seguido. Quieto, apaga el GPS. Con batería baja, solo el latido.
- Se guarda el recorrido 90 días.
- Administración, supervisor del sitio y monitoreo ven la ubicación en la ficha del guarda y el camino en "Ver su ronda" (vista de prueba).
- No cambia ninguna alerta, ni el latido, el pánico, las rondas o los turnos.
- Aquel diseño pide medir la batería en un teléfono antes de encenderlo. No consta que se haya hecho: va antes de encender, no de este PR.

## Mensajes (solo administración)
Debajo del mapa: "Cada punto es la última posición que mandó el teléfono. Llega cada 3 minutos; en una ronda o si sale del sitio, cada 25 segundos. Mire la hora de cada uno."

| Estado | Lo que lee |
|---|---|
| Normal | "Beto · Garita · hace 2 min" |
| Callado | "Beto · Garita · sin reportar hace 18 min; el punto es de las 4:08 PM. Llámelo." (punto gris) |
| Ubicación falsa | "Beto · Garita: el teléfono manda una ubicación falsa. Llámelo." |
| Reporta sin GPS | "Beto · Garita: reporta, pero el GPS no da su ubicación. El punto es de las 4:08 PM. Llámelo." |
| Sin ninguna posición | "Beto · Garita: su teléfono no ha dado ubicación en este turno. Llámelo." |
| Sin aceptar el aviso | "Beto · Garita: no ha aceptado el aviso de ubicación. Pídale que abra la app y toque Entendido." |
| Sin la app nueva, o entró por la web | "Beto · Garita: su teléfono no tiene la versión de la app que manda ubicación. Pídale que instale la última." |
| Cubre sin recibir | "Beto · Garita: está cubriendo sin haber recibido el puesto. Pídale que lo reciba en la app." |
| Horario terminado, fuera | "Beto · Garita: su turno terminó y no ha entregado. Ya no se guarda dónde está. Llámelo." |
| Módulo apagado | "Para ver a los guardas aquí falta encender 'Ubicación y recorridos'. Lo enciende el proveedor del sistema." |
| No se pudo preguntar | "No se pudo actualizar. Los puntos son de las 4:08 PM." |

Tocar a un guarda abre su renglón con "Llamar" y "Abrir sitio". El súper admin que abre este panel no ve guardas ni la línea del módulo.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | El administrador ve a sus dos guardas con puesto recibido, con nombre, puesto, hora y posición | `supabase/tests/mapa_de_guardas.sql` |
| C2 | El administrador de otra empresa no ve a ninguno | `supabase/tests/mapa_de_guardas.sql` |
| C3 | Con el módulo encendido y puntos guardados: supervisor, monitoreo, guarda, cliente, súper admin y sin sesión reciben `42501` | `supabase/tests/mapa_de_guardas.sql` |
| C4 | Módulo apagado: el administrador recibe "apagado" y ningún guarda | `supabase/tests/mapa_de_guardas.sql` |
| C5 | Quien no ha recibido puesto, o ya entregó, no sale | `supabase/tests/mapa_de_guardas.sql` |
| C6 | Fuera del sitio y dentro de su horario: sale donde está | `supabase/tests/mapa_de_guardas.sql` |
| C7 | Callado: su último punto, la hora de la última señal y la del punto | `supabase/tests/mapa_de_guardas.sql` |
| C8 | Sin lecturas, sin aviso y sin versión: en la lista, sin punto, cada uno con su motivo | `supabase/tests/mapa_de_guardas.sql` |
| C9 | Lectura falsa o sin GPS: el punto no se mueve y viene el motivo | `supabase/tests/mapa_de_guardas.sql` |
| C10 | `guard_place` contesta igual que antes | `supabase/tests/ubicacion_real.sql` |
| C11 | Dos guardas en el mismo punto, y doce: se leen todos los nombres, a 360 y 1280 px | `test/mapa_guardas_test.dart` |
| C12 | Sitio y persona tienen forma distinta, no solo color | `test/mapa_guardas_test.dart` |
| C13 | Al actualizar, la vista del mapa no salta | `test/mapa_guardas_test.dart` |
| C14 | 25 s con alguien en recorrido, 60 s si no, nunca sin el mapa a la vista, una sola lectura para los dos mapas | `test/mapa_guardas_test.dart` |
| C15 | Si falla la consulta, se conservan los puntos con su hora y se dice | `test/mapa_guardas_test.dart` |
| C16 | Horario terminado, sin entregar: fuera, sin punto; dentro, con punto | `supabase/tests/mapa_de_guardas.sql` |
| C17 | Relevo que se supo tarde: sale quien lo tiene, y ninguna lectura del otro | `supabase/tests/mapa_de_guardas.sql` |
| C18 | 100 guardas y un año de historial: menos de 300 ms | `supabase/tests/mapa_de_guardas.sql` |
| C19 | Quien cubre sin recibir: en la lista, sin punto | `supabase/tests/mapa_de_guardas.sql` |
| C20 | En recorrido, el teléfono manda cada lectura | `supabase/tests/mapa_de_guardas.sql` |
| C21 | Cada estado muestra su texto, y la pantalla dice cada cuánto se mueve | `test/mapa_guardas_test.dart` |
