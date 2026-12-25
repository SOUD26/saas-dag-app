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
| `ordenDeLaEmpresa(desempate: …)` | `sort_order` de menor a mayor y, si empatan, la columna de desempate igual | lo que la empresa ordena a mano |
| `alfabetico(columna)` | de la A a la Z | nombres y claves |
| `primeroLoMasViejo(columna)` | de la fecha más vieja a la más nueva | lo que se lee en el orden en que pasó |
| `primeroLoMasNuevo(columna)` | de la fecha más nueva a la más vieja | historiales y bandejas |

El desempate es el mismo que ya usa el servidor en cada lista: nombre en puestos, implementos y empresas visitantes; fecha de creación en puntos de ronda y de foto. Las filas sin valor van al final, como hoy.

Es el único archivo de `lib/` que llama a `.order(`. Una prueba lee el código y falla si aparece en otro lado, también con el sentido escrito, para que la regla no vuelva a repartirse.

## Qué se borra
- Las llamadas directas a `.order(` de las 59 consultas de `lib/` (31 sin sentido y 28 con él), en 25 archivos. Todas pasan a la dueña. Las 28 que ya decían el sentido salen igual que hoy.

## Qué más cambia
- `lib/screens/admin/shift_face_photo.dart`: pide la primera llegada del turno y hoy recibe la última. Pasa a `primeroLoMasViejo`, que es la misma llegada que `shift_log` muestra en la fila del turno.
- `lib/screens/admin/admin_data.dart`: al súper admin que todavía no eligió empresa se le abre la primera de la lista. Hoy es la última por nombre; pasa a ser la primera.
- `docs/pantallas-y-diseno.md`: una línea con la regla.
- No hay migración, función de servidor, permiso, pantalla ni mensaje nuevo. No cambia quién puede hacer algo, a quién le suena ni quién responde.

**Lo ya guardado no se toca.** Al publicar, el administrador ve el mismo orden que hoy ve el guarda, porque el del guarda sale del servidor. Si alguna lista hubiera quedado volteada, se acomoda una vez en su pantalla y ya no se vuelve a mover sola.

## Fuera de alcance
- Al abrir un sitio para editarlo, `lib/screens/sites/site_data.dart` pone en "el primer puesto" a los guardas asignados sin puesto, y al guardar queda escrito. Con este arreglo caen en el primero de verdad y no en el último, pero la causa es otra: la pantalla decide un puesto que nadie eligió. Es de la regla del puesto y va en su PR.
- El tope de filas de cada consulta queda igual.
- Las funciones de `supabase/functions/`: su librería ordena de menor a mayor por omisión y la única que ordena está bien.

## Casos
Las pruebas de pantalla usan una base de mentira que **obedece el orden que se le pide**, como la de verdad; si no, saldrían en verde con la falla puesta.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Cada una de las cuatro formas pide a la base la columna y el sentido de la tabla de arriba, con su desempate | `test/orden_de_listas_test.dart` |
| C2 | Alguien escribe `.order(` fuera de la dueña, con sentido o sin él, en una línea o partido en dos: la prueba falla y dice archivo y línea | `test/orden_de_listas_test.dart` |
| C3 | Alarma de pánico: los números del sitio salen en el orden que puso la empresa | `test/orden_de_listas_test.dart` |
| C4 | Tarjeta de emergencia: dos números del mismo tipo salen en su orden, y abrir y guardar sin cambiar nada no los voltea | `test/orden_de_listas_test.dart` |
| C5 | Puestos: abrir el sitio y guardar sin cambiar nada manda los puestos en el mismo orden | `test/orden_de_listas_test.dart` |
| C6 | Puntos de ronda: desactivar uno manda los demás en el mismo orden; con dos en el mismo número, va primero el más viejo | `test/orden_de_listas_test.dart` |
| C7 | Puntos de foto: guardar sin cambiar nada los manda en el mismo orden | `test/orden_de_listas_test.dart` |
| C8 | Casas: la lista para editar sale A-1, A-2, A-3 y al guardarla vuelve igual | `test/orden_de_listas_test.dart` |
| C9 | Nombres: guardas, sitios, clientes y personal salen de la A a la Z | `test/orden_de_listas_test.dart` |
| C10 | "Compañeros en camino": primero quien primero dijo "Voy" | `test/orden_de_listas_test.dart` |
| C11 | Detalle de una ronda: las lecturas salen en el orden en que se hicieron | `test/orden_de_listas_test.dart` |
| C12 | Turno con dos llegadas por la app: se muestra la foto de la primera, la misma de la fila del turno | `test/orden_de_listas_test.dart` |
| C13 | Súper admin sin empresa elegida: se abre la primera por nombre; si ya eligió una, se respeta | `test/orden_de_listas_test.dart` |
| C14 | Lo que ya iba del más nuevo al más viejo (alertas, bitácora, pánicos, chat) sigue igual | `test/orden_de_listas_test.dart` |
