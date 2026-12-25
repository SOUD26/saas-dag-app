# Diseño: monitoreo ve la foto de los guardas de su empresa

Isaac dijo que sí el 2026-12-25: en un pánico, monitoreo necesita reconocer a quién buscan.

## Causa raíz
Quién puede ver la foto de perfil de una persona lo decide `private.can_view_person`, que usa solo la política "avatars: ver" de los archivos. Esa función nació antes que monitoreo (Módulo 2) y nunca se le agregó: responde "no" a todo operador. Nace en la base (SQL/RLS), no en la pantalla.

De la misma causa sale otra falla: aunque el archivo se pudiera leer, monitoreo no sabría cuál pedir. La ruta está en `profiles.avatar_path`, y la fila de `profiles` no la ve monitoreo ni debe verla: trae teléfono, correo y otros datos que nadie pidió abrir.

Lo que Isaac pidió, reconocer a quién buscan en un pánico, se termina en dos entregas. Esta abre el permiso y muestra la foto en la vista de prueba. **Queda pendiente, con su propio PR: la foto en la app real de monitoreo**, en la tarjeta del sitio (`lib/screens/supervisor/site_board.dart`, que ya sabe mostrarla) y en la pantalla del pánico. Ahí se decide también qué pasa si desactivan a un guarda con su pánico abierto.

La pantalla de la vista de prueba hoy repite la regla por su cuenta (`if monitoreo, no se pide y se dice que no se puede`). Esa copia se quita.

## Función dueña de la regla
- Quién puede ver la foto de una persona: `private.can_view_person`
- Quién está haciendo de monitoreo, y de qué empresa: `private.monitor_company` (ya existe, no se toca)
- Si la empresa tiene encendido el módulo Monitoreo: `private.module_on` (ya existe, no se toca)

## Cómo decide
A lo que ya permite `private.can_view_person` se le suma un caso, y nada de lo anterior cambia: la persona es **guarda**, está **activa**, su empresa es la que devuelve `private.monitor_company` para quien pregunta y esa empresa tiene **encendido el módulo Monitoreo** (`private.module_on`, como ya hace `private.cover_sender`). El módulo se pregunta aquí porque `private.monitor_company` no lo mira y apagarlo no termina las coberturas abiertas. `private.monitor_company` ya exige cuenta y empresa activas, y cuenta también al supervisor mientras cubre monitoreo.

Quedan fuera a propósito: la foto de supervisores, administradores y otros operadores; la de un guarda desactivado; y todo lo que no sea ver (subir, cambiar y borrar las decide `private.can_edit_person`, que no se toca). La cara biométrica está en otra parte y no entra aquí.

## Qué se borra
- La regla repetida en `lib/vista/vista_ficha.dart`: "A monitoreo no se le muestra la foto de los guardas".
- La regla repetida en `lib/vista/vista_datos.dart`: no pedir las personas cuando quien mira es monitoreo.
- El caso F3 de `test/vista/vista_ficha_test.dart`, que exige que monitoreo no vea la foto: lo reemplaza FM10. La parte de los incidentes de F3 se queda.

## Qué más cambia
- `public.person_photos`: función nueva, solo lectura. Recibe hasta 200 personas y devuelve `id` y `avatar_path` de las que `private.can_view_person` permite. No decide nada por su cuenta. Quien no tiene foto sale con la ruta vacía; a quien no se puede ver, no sale. Así la pantalla distingue "no tiene foto" de "no puede verla". Solo la puede llamar quien tiene la sesión abierta.
- `lib/vista/solo_mirar.dart`: `person_photos` entra en la lista cerrada de lo que la vista puede pedir.
- `lib/vista/vista_datos.dart` y `lib/vista/vista_estado.dart`: la foto se pide por `person_photos` para todos los roles, un solo camino. `profiles` queda solo para el nombre, y a monitoreo se le sigue sin pedir.
- `supabase/tests/una_regla_un_dueno.sql`: suma la regla a las vigiladas. Falla si una política de los archivos de `avatars` decide quién ve sin preguntarle a `private.can_view_person`, o si `public.person_photos` deja de preguntarle.
- Documentos que quedarían al revés: `docs/disenos/vista-foto-e-incidentes.md` (la tabla que dice "No" a monitoreo, su mensaje, "A monitoreo no se le pide la foto" y F3), `docs/disenos/vista-de-prueba.md` (la lista de lo que puede salir), `docs/supervisor-y-monitoreo.md` (qué ve monitoreo) y `docs/mapa-de-pantallas.md` (la fila de la vista).
- `docs/admin-y-personal.md`: el renglón para copiar al documento `registro-datos-legal`: la foto del guarda la ve ahora también monitoreo de su empresa, mientras el módulo esté encendido.

Las pantallas de la app real no cambian en este PR: hoy ninguna de monitoreo muestra la foto. El permiso sí llega a la base real con la migración, y sirve cuando esas pantallas la muestren.

## Mensajes
| Cuándo | Quién | Qué se lee |
|---|---|---|
| El guarda no tiene foto | Monitoreo | "No tiene foto. Pídale a la administración que la suba." |
| En el puesto está un supervisor o alguien que ya no está activo, o la empresa tiene apagado el módulo Monitoreo | Monitoreo | "No puede ver su foto: a monitoreo se le muestra solo la de los guardas activos, y con el módulo Monitoreo encendido. Pídala a la administración." |
| Tiene foto anotada, pero el archivo no está o no se puede abrir | Monitoreo | Lo mismo que lee hoy el supervisor |
| No contestó la base | Monitoreo | "No se pudo actualizar: las fotos.", con Reintentar: sus nombres no se piden. Nunca "No tiene foto" |
| No contestó la base | Administrador, súper admin y supervisor | "No se pudo actualizar: los nombres y las fotos.", con Reintentar, como hoy |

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
| FM13 | Si alguien crea otra política de `avatars` que decide quién ve por su cuenta, o le quita la pregunta a `person_photos`, la prueba falla | `supabase/tests/una_regla_un_dueno.sql` |
| FM14 | Entrando como monitoreo en el navegador se ve la foto del guarda | `e2e/vista.js` |
| FM15 | Con el módulo Monitoreo apagado no ven la foto ni el operador ni el supervisor con la cobertura todavía abierta; al encenderlo, vuelven a verla | `supabase/tests/foto_para_monitoreo.sql` |

## Decidido por Claude
- El supervisor que está cubriendo monitoreo también ve esas fotos, solo mientras cubre. Cambia quién puede: no se fusiona sin el sí de Isaac. Si dice que no, se quita FM6 y el caso exige el rol monitoreo.
- El guarda desactivado no se ve. No cambia a quién le suena ni quién responde.
