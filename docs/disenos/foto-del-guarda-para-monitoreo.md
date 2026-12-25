# Diseño: monitoreo ve la foto de los guardas de su empresa

Isaac dijo que sí el 2026-12-25: en un pánico, monitoreo necesita reconocer a quién buscan.

## Causa raíz
Quién puede ver la foto de perfil de una persona lo decide `private.can_view_person`, que usa solo la política "avatars: ver" de los archivos. Esa función nació antes que monitoreo (Módulo 2) y nunca se le agregó: responde "no" a todo operador. Nace en la base (SQL/RLS), no en la pantalla.

De la misma causa sale otra falla: aunque el archivo se pudiera leer, monitoreo no sabría cuál pedir. La ruta está en `profiles.avatar_path`, y la fila de `profiles` no la ve monitoreo ni debe verla: trae teléfono, correo y otros datos que nadie pidió abrir.

La pantalla de la vista de prueba hoy repite la regla por su cuenta (`if monitoreo, no se pide y se dice que no se puede`). Esa copia se quita.

## Función dueña de la regla
- Quién puede ver la foto de una persona: `private.can_view_person`
- Quién está haciendo de monitoreo, y de qué empresa: `private.monitor_company` (ya existe, no se toca)

## Cómo decide
A lo que ya permite `private.can_view_person` se le suma un caso, y nada de lo anterior cambia: la persona es **guarda**, está **activa** y su empresa es la que devuelve `private.monitor_company` para quien pregunta. Esa función ya exige cuenta y empresa activas, y cuenta también al supervisor mientras cubre monitoreo.

Quedan fuera a propósito: la foto de supervisores, administradores y otros operadores; la de un guarda desactivado; y todo lo que no sea ver (subir, cambiar y borrar las decide `private.can_edit_person`, que no se toca). La cara biométrica está en otra parte y no entra aquí.

## Qué se borra
- La regla repetida en `lib/vista/vista_ficha.dart`: "A monitoreo no se le muestra la foto de los guardas".
- La regla repetida en `lib/vista/vista_datos.dart`: no pedir las personas cuando quien mira es monitoreo.

## Qué más cambia
- `public.person_photos`: función nueva, solo lectura. Recibe hasta 200 personas y devuelve `id` y `avatar_path` de las que `private.can_view_person` permite. No decide nada por su cuenta. Quien no tiene foto sale con la ruta vacía; a quien no se puede ver, no sale. Así la pantalla distingue "no tiene foto" de "no puede verla". Solo la puede llamar quien tiene la sesión abierta.
- `lib/vista/solo_mirar.dart`: `person_photos` entra en la lista cerrada de lo que la vista puede pedir.
- `lib/vista/vista_datos.dart` y `lib/vista/vista_estado.dart`: la foto se pide por `person_photos` para todos los roles, un solo camino. `profiles` queda solo para el nombre, y a monitoreo se le sigue sin pedir.
- `docs/mapa-de-pantallas.md`: la fila de la vista.

Las pantallas de la app real no cambian en este PR: hoy ninguna de monitoreo muestra la foto. El permiso sí llega a la base real con la migración, y sirve cuando esas pantallas la muestren.

## Mensajes
| Cuándo | Quién | Qué se lee |
|---|---|---|
| El guarda no tiene foto | Monitoreo | "No tiene foto. Pídale a la administración que la suba." |
| En el puesto está un supervisor, o alguien que ya no está activo | Monitoreo | "No puede ver su foto: solo se muestra la de los guardas activos de su empresa. Pídala a la administración." |
| Tiene foto anotada, pero el archivo no está o no se puede abrir | Monitoreo | Lo mismo que lee hoy el supervisor |
| No contestó la base | Todos los que miran | "No se pudo actualizar: los nombres y las fotos.", con Reintentar, como hoy. Nunca "No tiene foto" |

Los mensajes de administrador, súper admin y supervisor no cambian.

## Orden de publicación
La vista se publica por un camino aparte y puede salir unos minutos antes que la migración en staging. En ese rato se lee "No se pudo actualizar" con Reintentar, y se arregla sola con la siguiente actualización. No hace falta APK nuevo.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| FM1 | El operador de monitoreo ve el archivo y la ruta de un guarda activo de su empresa | `supabase/tests/foto_para_monitoreo.sql` |
| FM2 | El operador de otra empresa no ve ni el archivo ni la ruta de ese guarda, y al revés | `supabase/tests/foto_para_monitoreo.sql` |
| FM3 | El operador no ve la foto de un supervisor, de un administrador ni de otro operador; la suya sí | `supabase/tests/foto_para_monitoreo.sql` |
| FM4 | El operador no ve la foto de un guarda desactivado | `supabase/tests/foto_para_monitoreo.sql` |
| FM5 | Un operador desactivado, o de una empresa desactivada, no ve ninguna | `supabase/tests/foto_para_monitoreo.sql` |
| FM6 | Un supervisor que no tiene asignado al guarda lo ve solo mientras cubre monitoreo: antes no, y al terminar la cobertura o al vencer, tampoco | `supabase/tests/foto_para_monitoreo.sql` |
| FM7 | Siguen igual: administrador de la empresa, súper admin, supervisor de sus sitios y guarda con sus compañeros sí; cliente y condómino no | `supabase/tests/foto_para_monitoreo.sql` |
| FM8 | El operador sigue sin poder subir, cambiar ni borrar la foto, y sin leer la fila del guarda en `profiles` | `supabase/tests/foto_para_monitoreo.sql` |
| FM9 | `person_photos` sin sesión no se puede llamar; con más de 200 personas se niega y lo dice; quien no tiene foto sale con la ruta vacía y quien no se puede ver no sale | `supabase/tests/foto_para_monitoreo.sql` |
| FM10 | En la vista, monitoreo ve la foto en la lista y en la ficha, y no sale ninguna petición a `profiles` por esas personas | `test/vista/vista_ficha_test.dart` |
| FM11 | En la vista, cada mensaje de la tabla sale en su caso, también para administrador y supervisor | `test/vista/vista_ficha_test.dart` |
| FM12 | La lista cerrada deja pasar `person_photos` y sigue frenando cualquier otra función | `test/vista/solo_mirar_test.dart` |
| FM13 | Entrando como monitoreo en el navegador se ve la foto del guarda | `e2e/vista.js` |
