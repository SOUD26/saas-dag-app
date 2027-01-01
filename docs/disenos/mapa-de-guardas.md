# Diseño: los guardas en turno en el "Mapa de sitios" de la administración
<!-- Regla base 34, solo la parte de los guardas. Los supervisores y el pánico van aparte. -->

## Causa raíz
El "Mapa de sitios" solo pinta sitios. No es solo de pantalla: las posiciones están en tablas que ninguna sesión puede leer, y la única función que entrega la de un guarda (`public.guard_place`) contesta de a uno. Nace en la base: falta una lectura para todo el mapa.

## Función dueña de la regla
- Quién puede ver dónde está un guarda en un sitio: `private.can_see_rounds` (ya existe, no se toca)
- Quién abre el mapa de todos los guardas (solo la administración, solo su empresa): `public.guard_map` (nueva), con `private.my_admin_company` (ya existe)
- Si la empresa guarda y muestra ubicación: `private.module_on` con el módulo `ubicacion` (ya existe, no se toca)
- Quién tiene puesto recibido ahora: `private.post_holders` (ya existe, no se toca)
- Cuál es la última posición buena de un recibo y si el teléfono está callado: `private.track_last` (nueva; sale de `public.guard_place`)

## Qué se borra
- Dentro de `public.guard_place`: la consulta de la última lectura con ubicación y no falsa, y la cuenta de "callado". Pasan a `private.track_last` y las dos funciones la llaman.

## Qué más cambia
- `public.guard_place`: llama a `private.track_last`. Contesta lo mismo que hoy.
- `public.guard_map`: función nueva, de solo lectura, con permiso de ejecutar para `authenticated`. Una llamada trae todos los puntos.
- `lib/screens/sites/sites_board.dart` y `lib/screens/admin/admin_home.dart`: pintan los puntos en los dos mapas de la administración.
- Ninguna tabla, política ni permiso de tabla cambia. El teléfono no cambia.

## Cómo decide
`guard_map` recorre los sitios activos de la empresa del administrador que pasan `can_see_rounds`, toma de `post_holders` a quien tiene puesto recibido y es guarda, y le pega lo de `track_last`. Devuelve nombre, puesto, sitio, latitud, longitud, hora del punto, si está callado y si su horario ya terminó. A cualquier otro rol le devuelve apagado y vacío, sin error.

"Callado" es lo mismo que en la ficha: más tiempo sin reportar que el de "Sin señales" de ese sitio.

La app la pide solo con el mapa a la vista, al abrir y a lo sumo una vez por minuto. Al actualizar no mueve el encuadre.

## Módulo "ubicacion"
El mapa depende de él (recomendado; falta el sí de Isaac). Apagado, el mapa queda como hoy, con una línea que dice por qué. Con él encendido, el latido de 3 minutos ya queda en el recorrido, así que el mapa lee la misma fuente que la ficha del guarda y no pueden decir dos lugares distintos.

Lo que enciende ese interruptor, además del mapa (`docs/disenos/ubicacion-real-del-guarda.md`):
- Cada guarda ve el aviso "Su teléfono guarda por dónde camina" y toca "Entendido". Sin eso no se guarda su posición.
- En ronda, o hasta 30 minutos fuera del sitio, el teléfono lee cada 20 segundos y manda cada 60. Quieto, apaga el GPS. Con batería baja, solo el latido.
- Se guarda el recorrido 90 días.
- Administración, supervisor del sitio y monitoreo ven la ubicación en la ficha del guarda y el camino en "Ver su ronda" (vista de prueba).
- No cambia ninguna alerta, ni el latido, el pánico, las rondas o los turnos.

## Mensajes (solo administración)
- Bajo el mapa: "Cada punto es la última posición que mandó el teléfono. Llega cada 3 minutos; en una ronda, cada minuto. Mire la hora."
- En cada guarda: "Beto · Garita · hace 2 min".
- Callado: "Beto · Garita · sin reportar hace 18 min. Llámelo." El punto sale gris, donde se le vio por última vez.
- Sin posición: "Beto · Garita: su teléfono no ha dado ubicación en este turno. Llámelo."
- Sin aceptar el aviso: "Beto · Garita: no ha aceptado el aviso de ubicación. Pídale que abra la app y toque Entendido."
- Horario terminado: "Su turno terminó y no ha entregado. Si salió del sitio, ya no se guarda dónde está."
- Módulo apagado: "Para ver a los guardas aquí falta encender 'Ubicación y recorridos'. Lo enciende el proveedor del sistema."
- No se pudo preguntar: "No se pudo actualizar. Los puntos son de las 4:08 PM."

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | El administrador ve a sus dos guardas con puesto recibido, con nombre, puesto, hora y posición | `supabase/tests/mapa_de_guardas.sql` |
| C2 | El administrador de otra empresa no ve a ninguno de los dos | `supabase/tests/mapa_de_guardas.sql` |
| C3 | Supervisor, monitoreo, guarda, cliente y súper admin reciben vacío | `supabase/tests/mapa_de_guardas.sql` |
| C4 | Módulo apagado: vacío, y dice que está apagado | `supabase/tests/mapa_de_guardas.sql` |
| C5 | Quien no ha recibido puesto, o ya entregó, no sale | `supabase/tests/mapa_de_guardas.sql` |
| C6 | Fuera del sitio y dentro de su horario: sale donde está | `supabase/tests/mapa_de_guardas.sql` |
| C7 | Callado: su último punto con su hora, marcado callado | `supabase/tests/mapa_de_guardas.sql` |
| C8 | Sin lecturas o sin aceptar el aviso: sale en la lista, sin punto inventado | `supabase/tests/mapa_de_guardas.sql` |
| C9 | Una lectura falsa no mueve el punto | `supabase/tests/mapa_de_guardas.sql` |
| C10 | `guard_place` contesta igual que antes | `supabase/tests/ubicacion_real.sql` |
| C11 | Dos guardas en el mismo punto: se leen los dos nombres | `test/mapa_guardas_test.dart` |
| C12 | Sitio y persona tienen forma distinta, no solo color | `test/mapa_guardas_test.dart` |
| C13 | Al actualizar, la vista del mapa no salta | `test/mapa_guardas_test.dart` |
| C14 | Se pide a lo sumo una vez por minuto, y nunca sin el mapa a la vista | `test/mapa_guardas_test.dart` |
| C15 | Si falla la consulta, se conservan los puntos con su hora y se dice | `test/mapa_guardas_test.dart` |
