# Diseño: las listas salen en el orden que puso la empresa

## Causa raíz
La librería con la que la app le pide datos a la base ordena **de mayor a menor** si no se le dice el sentido (`order(column, {ascending = false})`, postgrest 2.9.2). En la app hay 59 consultas con orden; 31 no dicen el sentido porque quien las escribió daba por hecho lo contrario, que es lo que hacen SQL y la librería de JavaScript de las funciones de servidor. Nace en la app. El servidor ordena bien: `guard_context`, las rondas y las fotos usan `order by sort_order`, de menor a mayor.

De ahí salen tres fallas:
1. **Lo que ordenó la empresa sale al revés** (13 consultas por `sort_order`): puestos, puntos de ronda, puntos de foto, casas, tipos de implemento, empresas visitantes y números de emergencia. El guarda que aprieta pánico ve bien los números, porque se los manda el servidor; los ve al revés quien recibe la alarma.
2. **Cada guardado voltea el orden.** La pantalla carga la lista al revés, la manda completa y el servidor la numera según llega. Pasa con puestos, puntos de ronda, puntos de foto y casas. Con los números de emergencia pasa solo entre los del mismo tipo, porque la pantalla los agrupa por tipo antes de editar.
3. **Los nombres salen de la Z a la A** en guardas, sitios, clientes, personal, empresas y países, y lo que debía ir del más viejo al más nuevo sale invertido: contactos e implementos del sitio, compañeros que dijeron "Voy" y lecturas de una ronda. Con más filas que el tope de la consulta se pierden las primeras en vez de las últimas.

**¿Alguien lo compensa después?** Ninguna pantalla invierte la lista. Las que vuelven a ordenar (Sitios, el selector de sitios del cliente, permisos) la ordenan completa por su cuenta, así que no dependen de cómo llegue. Las tres que usan `.reversed` piden "del más nuevo al más viejo" a propósito y ya dicen el sentido.

## Función dueña de la regla
- ¿En qué orden sale una lista que se le pide a la base?: `lib/util/orden.dart`

## Cómo decide
Es una extensión de la consulta con cuatro formas de pedir el orden. No hay una quinta ni un sentido por omisión:

| Se escribe | Sale | Para |
|---|---|---|
| `ordenDeLaEmpresa(desempate: …)` | `sort_order` de menor a mayor y, si empatan, la columna de desempate de menor a mayor | lo que la empresa ordena a mano |
| `alfabetico(columna)` | de la A a la Z | nombres y claves |
| `primeroLoMasViejo(columna, desempate: …)` | de la fecha más vieja a la más nueva y, si empatan, la columna de desempate de menor a mayor | lo que se lee en el orden en que pasó |
| `primeroLoMasNuevo(columna)` | de la fecha más nueva a la más vieja | historiales y bandejas |

En las dos que pueden empatar, el desempate es obligatorio: sin él, dos filas iguales podrían salir en un orden distinto cada vez y el siguiente guardado las volvería a numerar así. Las filas sin valor van al final, como hoy.

**Qué forma le toca a cada una de las 31 que no decían el sentido:**

| Lista | Forma | Desempate y por qué |
|---|---|---|
| Puestos (`site_data.dart`, `guard_assign.dart` dos veces, `patrol.dart`) | `ordenDeLaEmpresa` | `name`. Los activos no empatan: `save_site` los numera todos cada vez |
| Puntos de ronda (`patrol.dart`, `vista_datos.dart`) y de foto (`photo_reports.dart`) | `ordenDeLaEmpresa` | `created_at`, como las rondas y las fotos en el servidor. Empatan con los puntos ya desactivados, que conservan su número viejo |
| Tipos de implemento (`site_data.dart`) y empresas visitantes (`visitor_companies.dart`, `guard_session.dart`) | `ordenDeLaEmpresa` | `name`. Si no se les pone número, todos nacen con el 100 |
| Casas (`site_data.dart`) | `ordenDeLaEmpresa` | `label`, como `residents_overview`. Empatan siempre que hay varios niveles: `save_area_units` numera cada nivel desde 1 |
| Números de emergencia (`panic.dart`, `emergency_card.dart`) | `ordenDeLaEmpresa` | `id`. No empatan: cada guardado los crea de nuevo, numerados |
| Contactos del sitio (`site_data.dart`) | `primeroLoMasViejo` | `full_name`. Los creados en un mismo guardado tienen la misma hora |
| Implementos del sitio (`site_data.dart`) | `primeroLoMasViejo` | `id`. Igual que los contactos, pero la etiqueta puede faltar |
| Compañeros que dijeron "Voy" (`panic.dart`) | `primeroLoMasViejo` | `user_name` |
| Lecturas de una ronda (`patrol.dart`) y llegada con foto (`shift_face_photo.dart`) | `primeroLoMasViejo` | `id` |
| Guardas, sitios, clientes, personal, supervisores, empresas y países (`admin_data.dart` cinco veces, `super_data.dart` dos, `vista_datos.dart`, `client_form.dart`, `guard_assign.dart`, `site_supervisors_card.dart`) | `alfabetico` por el nombre | |
| Permisos por clave (`admin_data.dart`) y lugares por `id` (`vista_datos.dart`) | `alfabetico` | |

De las 28 que ya decían el sentido, 27 son `primeroLoMasNuevo` y una, los turnos de hoy en adelante, es `primeroLoMasViejo` con desempate `shift_id`, que es como se llama el identificador en la vista `shift_log`.

Es el único archivo de `lib/` que llama a `.order(`. Una prueba lee el código y falla si aparece en otro lado, también con el sentido escrito, para que la regla no vuelva a repartirse. La misma prueba lleva la tabla de las 59 consultas (archivo, tabla de la base, columna, forma y desempate) y falla si una cambia, sobra o falta: así tampoco pasa una forma mal elegida, como pedir la licencia más vieja en vez de la vigente.

Una base de mentira acepta cualquier columna, y la de verdad rechaza la consulta entera si la columna no existe o si la persona no tiene permiso de leerla. Por eso las columnas de esa tabla se escriben en `supabase/tests/orden_de_las_listas.sql`, que las busca en la base que arman las migraciones; la prueba de la app lee ese mismo archivo y falla si no coincide con el código. Hay una sola lista.

## Qué se borra
- Las llamadas directas a `.order(` de las 59 consultas de `lib/` (31 sin sentido y 28 con él), en 25 archivos. Todas pasan a la dueña. Las 28 que ya decían el sentido salen igual que hoy.

## Qué más cambia
- `lib/screens/admin/shift_face_photo.dart`: pide la primera llegada del turno y hoy recibe la última. Pasa a `primeroLoMasViejo`, que es la misma llegada que `shift_log` muestra en la fila del turno.
- `lib/screens/admin/admin_data.dart`: al súper admin que todavía no eligió empresa se le abre la primera de la lista. Hoy es la última por nombre; pasa a ser la primera.
- `lib/vista/vista_estado.dart`: lo mismo en la vista de prueba, que abre la primera empresa de `lib/vista/vista_datos.dart`. El archivo no cambia; cambia cuál es la primera.
- `docs/pantallas-y-diseno.md`: una línea con la regla.
- No hay migración, función de servidor, permiso, pantalla ni mensaje nuevo. No cambia quién puede hacer algo, a quién le suena ni quién responde.

**Lo ya guardado no se toca.** Al publicar, el administrador ve el mismo orden que hoy ve el guarda, porque el del guarda sale del servidor, y ya no se vuelve a mover solo.

Un guardado viejo pudo dejar una lista volteada o revuelta: con Garita, Ronda y Parqueo, agregar Lobby la dejaba en Parqueo, Ronda, Garita, Lobby. Se contó en la base real el 25 de diciembre, solo leyendo: ninguna lista con más de un elemento está así, de modo que no hay nada que reparar. Como hasta publicar se puede seguir guardando al revés, el conteo se repite justo antes de publicar y, si aparece alguna, se avisa cuál es antes de tocarla.

Cómo se hace el conteo, solo leyendo: se listan los sitios que tienen más de un puesto, punto de ronda, punto de foto o casa por nivel, o más de un número de emergencia del mismo tipo, con sus nombres en el orden guardado y la hora en que se creó cada uno. Está volteado o revuelto si algo creado después va antes. Lo creado en un mismo guardado tiene la misma hora, así que esas listas se miran por nombre, una por una.

## Fuera de alcance
- **Botones para subir y bajar** puestos, puntos y números de emergencia. Hoy no existen: esas listas quedan en el orden en que se crearon, y solo las casas se acomodan, porque se escriben como texto. Es una función nueva, no parte de esta falla, y no hace falta para reparar nada. Queda anotada para que Isaac decida.
- Al abrir un sitio para editarlo, `lib/screens/sites/site_data.dart` pone en "el primer puesto" a los guardas asignados sin puesto, y al guardar queda escrito. Con este arreglo caen en el primero de verdad y no en el último, pero la causa es otra: la pantalla decide un puesto que nadie eligió. Es de la regla del puesto y va en su PR.
- El tope de filas de cada consulta queda igual.
- Las funciones de `supabase/functions/`: su librería ordena de menor a mayor por omisión y la única que ordena está bien.

## Casos
Las pruebas de pantalla usan una base de mentira que **obedece el orden que se le pide**, como la de verdad; si no, saldrían en verde con la falla puesta.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Cada una de las cuatro formas pide a la base la columna y el sentido de la tabla de arriba, con su desempate | `test/orden_de_listas_test.dart` |
| C2 | La tabla de las 59 consultas coincide con el código: si una cambia de forma, de columna o de desempate, sobra o falta, la prueba falla. Y si alguien escribe `.order(` fuera de la dueña, con sentido o sin él, en una línea o partido en dos, falla y dice archivo y línea | `test/orden_de_listas_test.dart` |
| C3 | Alarma de pánico: los números del sitio salen en el orden que puso la empresa | `test/orden_de_listas_test.dart` |
| C4 | Tarjeta de emergencia: dos números del mismo tipo salen en su orden, y abrir y guardar sin cambiar nada no los voltea | `test/orden_de_listas_test.dart` |
| C5 | Puestos: abrir el sitio y guardar sin cambiar nada manda los puestos en el mismo orden; agregar Lobby a Garita, Ronda y Parqueo la deja de última | `test/orden_de_listas_test.dart` |
| C6 | Puntos de ronda: desactivar uno manda los demás en el mismo orden; con dos en el mismo número, va primero el más viejo | `test/orden_de_listas_test.dart` |
| C7 | Puntos de foto: guardar sin cambiar nada los manda en el mismo orden | `test/orden_de_listas_test.dart` |
| C8 | Casas: la lista para editar sale A-1, A-2, A-3 y al guardarla vuelve igual; con dos niveles numerados desde 1, A-1 y B-1 salen siempre en ese orden | `test/orden_de_listas_test.dart` |
| C9 | Nombres: guardas, sitios, clientes y personal salen de la A a la Z | `test/orden_de_listas_test.dart` |
| C10 | "Compañeros en camino": primero quien primero dijo "Voy" | `test/orden_de_listas_test.dart` |
| C11 | Detalle de una ronda: las lecturas salen en el orden en que se hicieron | `test/orden_de_listas_test.dart` |
| C12 | Turno con dos llegadas por la app: se muestra la foto de la primera, la misma de la fila del turno | `test/orden_de_listas_test.dart` |
| C13 | Súper admin sin empresa elegida, en el panel y en la vista de prueba: se abre la primera por nombre; si ya eligió una, se respeta | `test/orden_de_listas_test.dart` |
| C14 | Lo que ya iba del más nuevo al más viejo (alertas, bitácora, pánicos, chat, licencia vigente) sigue igual | `test/orden_de_listas_test.dart` |
| C15 | Dos contactos creados en el mismo guardado, con la misma hora: salen siempre en el mismo orden, por nombre | `test/orden_de_listas_test.dart` |
| C16 | Cada columna de orden y de desempate de las 59 consultas existe en su tabla o vista, y quien entra a la app puede leerla | `supabase/tests/orden_de_las_listas.sql` |
