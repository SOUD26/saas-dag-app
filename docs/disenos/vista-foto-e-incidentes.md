# Diseño: la foto y los incidentes del guarda en la vista de prueba

Isaac pidió que al tocar al guarda salgan "horario, nombre, foto, incidente que el reporto" (`cmsg_01TX43QbsF339eUqDUfQV4WuRHKq4mCLgb5dQTxG6o6j1K`). El ejemplo ya los trae; un guarda de verdad no. Amplía `docs/disenos/vista-de-prueba.md` (punto 2, la lista cerrada) y `docs/disenos/vista-en-maquetas.md` ("Qué dice la ficha del guarda"). Sin migración: **no cambia quién puede ver qué**.

## Causa raíz
La base ya guarda los dos datos y sus permisos ya existen. No salen porque la lista cerrada de la vista (`lib/vista/solo_mirar.dart`) no los deja pedir. Capa: solo la vista.

## Función dueña de la regla
Ninguna nueva. Quién ve cada dato lo deciden las políticas de hoy, y la vista no las repite:

| Dato | Dónde está | Dueña del permiso | Administrador y súper admin | Supervisor | Monitoreo |
|---|---|---|---|---|---|
| Foto | `profiles.avatar_path` y bucket privado `avatars` | `profiles_select`; `private.can_view_person` | Sí | Sí, guardas de sus sitios | Sí, guardas activos de su empresa, desde el 25 dic (`foto-del-guarda-para-monitoreo.md`) |
| Incidentes | Bitácora del sitio, `site_log` | `site_log_select`, `site_log_select_monitor` | Sí | Sí, en sus sitios | Sí |

**Por qué la bitácora y no `incident_reports`.** Esa tabla solo guarda el informe que el guarda escribe desde la emergencia. El incidente que reporta desde su Bitácora va únicamente a `site_log`, y `submit_incident_report` también escribe ahí su copia. Leer solo `incident_reports` dejaría incidentes fuera sin decirlo; leer las dos los contaría dos veces.

**Qué cuenta como incidente:** lo que la app ya llama así: `category = 'incidente'`, o una novedad que alguien convirtió con "Esto es un incidente" (`converted_at` con fecha).

## Cómo se ve
**Foto.** En la lista de guardas del sitio y en la ficha, donde hoy va la figura lisa. Se conserva un borde con el color de la persona, que es lo que la une con su figura en la maqueta. Mientras llega, o si no tiene, queda la figura lisa.

**Incidentes en la ficha del guarda.** "Incidentes que reportó en este sitio, últimos 30 días": hora, texto y "Lo ve el cliente" si está marcado. Los cinco más recientes; "Ver los otros 3" abre los demás ahí mismo, porque ya llegaron. Un texto largo se corta en cuatro líneas y se abre al tocarlo.

**Incidentes en la ficha del sitio.** "Incidentes, últimas 24 horas", de cualquier persona, con su nombre. Igual: cinco, y "Ver los otros 3".

**De quién es cada incidente.** `site_log.author_name` llega vacío en los incidentes, así que el nombre sale de `author_id`: si está de turno, de `supervisor_overview`; si no, de `profiles.full_name`, que la base da al administrador, al súper admin y al supervisor para los guardas de sus sitios. Si la base no lo da (monitoreo, o alguien que ya no es de sus sitios), se lee "Quien lo reportó no está de turno aquí ahora". El autor puede ser un supervisor. En la ficha de una persona no hace falta: son los suyos.

## Mensajes
| Cuándo | Quién | Qué se lee |
|---|---|---|
| El guarda no tiene foto | Administrador y súper admin | "No tiene foto. Se sube en su ficha, en la app de siempre." |
| El guarda no tiene foto | Supervisor | "No tiene foto. Pídale a la administración que la suba." |
| La base no da la ficha de esa persona (cubre aquí un guarda de otro sitio, u otro supervisor) | Supervisor | "No puede ver su foto: no es un guarda asignado a sus sitios. Pídala a la administración." |
| Lo mismo, algo que con los permisos de hoy no debería pasar | Administrador y súper admin | "No puede ver su foto: la base no le da la ficha de esta persona. Búsquela en Personal, en la app de siempre. Si no aparece ahí, no es de esta empresa: revise quién la puso de turno." |
| La foto del guarda, desde el 25 dic | Monitoreo | La ve. Sus mensajes están en `foto-del-guarda-para-monitoreo.md` |
| Tiene foto anotada, pero el servidor contesta que el archivo no está | Administrador y súper admin | "Su foto ya no está guardada. Súbala otra vez en su ficha, en la app de siempre." Sin Reintentar |
| Lo mismo | Supervisor | "Su foto ya no está guardada. Pídale a la administración que la suba otra vez." Sin Reintentar |
| El servidor no contestó, o contestó otra cosa | Quien puede verla | "No se pudo actualizar: la foto.", con Reintentar (la franja de siempre) |
| Llegó un archivo que no se puede dibujar | Quien puede verla | "Su foto no se puede abrir." y qué hacer, como en "ya no está guardada" |
| La base no contestó quién es la persona | Administrador, súper admin y supervisor | "No se pudo actualizar: los nombres y las fotos.", con Reintentar. Nunca "No tiene foto" |
| Los incidentes no cargaron | Todos | "No se pudo actualizar: los incidentes.", con Reintentar. Nunca "Ninguno" |
| Cargó y no hay | Todos | "Ninguno en 30 días." En el sitio, "Ninguno en 24 horas." |
| Hay más de cinco | Todos | "Ver los otros 3". Con el tope de filas alcanzado: "Ver los demás", y al final "Puede haber más antiguos que no salen aquí." |
| No hay de esta persona, pero se alcanzó el tope de filas | Todos | "Ninguno entre los más recientes del sitio." Nunca "Ninguno en 30 días" |
| Lo que falta | Todos | "Esta vista todavía no trae su batería, sus faltas, sus documentos ni las fotos de sus incidentes." En la ficha del sitio: "Esta vista tampoco lee los ingresos ni las fotos de los incidentes." |

Desde el 25 dic la ruta de la foto se pide para todos los roles con `person_photos`, y a monitoreo solo se le dejan de pedir los nombres (`foto-del-guarda-para-monitoreo.md`).

## Cómo está hecho
**La lista cerrada crece en dos renglones exactos:**
1. `GET /rest/v1/site_log`, con la regla de hoy (columnas por nombre, sin otras tablas colgadas). Se pide `id, author_id, body, happened_at, client_visible`. **El filtro va en la petición, no en la pantalla:** `site_id` del sitio, `happened_at` de 30 días y `or=(category.eq.incidente,converted_at.not.is.null)`, del más nuevo al más viejo, con el tope de `kHistoryRows`. Así las demás anotaciones nunca gastan ese tope. No se pide `photo_path`: la foto del incidente no se muestra.
2. `GET /storage/v1/object/avatars/<uuid>/<archivo>`: solo ese bucket, dos tramos (el primero, un uuid) y ningún parámetro (la librería puede dejar un "?" vacío al final: se mira que no haya contenido). Ningún otro bucket, ni listar, firmar o subir. La foto llega con la sesión de quien mira y no se crea ningún enlace que se pueda compartir.

`profiles` ya está en la lista; se agrega pedir `id, full_name` de quienes están de turno en el sitio abierto y de los autores de sus incidentes. A monitoreo no se le pide. La ruta de la foto sale de `person_photos`, no de aquí.

- El tope de 25 s de la entrada cubre también la foto: hoy solo cubre `/rest/` y `/auth/`.
- "Reintentar" dice "Actualizando…" hasta que terminen las fotos que se están pidiendo, hasta 25 segundos si el servidor no contesta. La actualización de cada minuto no las espera.
- La foto se pide al abrir el sitio, dos a la vez, y una sola vez por ruta si llegó o si el archivo no está. La que no tuvo respuesta se vuelve a pedir con Reintentar y con cada actualización. Vive en la memoria de la página y se suelta al salir de la cuenta, al cambiar de empresa y al cerrar la vista.
- **"No está" y "no contestó" son distintos.** Medido en staging: si el archivo no está o la persona no puede verlo, llega `400` con `error: not_found`. Con un permiso malo también llega un 404, pero con `error: Bucket not found`. Solo `not_found` cuenta como "no está"; todo lo demás es "no contestó" y se reintenta.
- **La copia del navegador.** La vista no guarda la foto, pero el navegador sí puede: medido en staging, llega con `private, max-age` igual a lo que le queda al permiso de entrada (5 minutos en staging). En ese rato la copia puede seguir en ese teléfono aunque la persona salga. Se acepta: es de quien ya podía verla, y la app de siempre la pide por el mismo servicio.
- Los nombres de campos nuevos quedan solo en `lib/vista/vista_datos.dart`.
- Si el guarda sale de turno con su ficha abierta, su foto y sus incidentes se sueltan con lo demás.
- _El ejemplo se quitó (`vista-sitios-modelados.md`)._ En la empresa Demo, un guarda sin foto lleva el retrato dibujado, y su ficha no pide que la suba.

## Datos personales
Foto y nombre ya están registrados y solo los recibe quien hoy los ve en la app. La copia anónima de staging no trae los archivos de fotos. En la empresa Demo va un **retrato dibujado**, nunca la foto de una persona.

## Cómo llega a la empresa Demo
Solo en staging, a mano y una vez; no entra en `demo.sql`, que no toca una Demo que ya existe y no puede subir un archivo.
- **Retrato:** ya está subido el del guarda Demo, con la cuenta de administrador Demo y por el mismo camino que la app (archivo en `avatars` y su ruta en la ficha). Es el dibujo de los datos de ejemplo. Si alguien lo cambia, queda lo que puso.
- **Turno e incidentes:** al probar en vivo, con la cuenta del guarda Demo y las funciones que usa la app: inicia turno, reporta un incidente y una novedad, y el supervisor Demo convierte la novedad. Las alertas que nazcan las cierra el administrador Demo con su nota; nada se borra.
- Si un día la empresa Demo se vuelve a crear desde cero, sale sin foto y sin incidentes, y la vista lo dice con sus mensajes normales.

## Qué se borra
"Su foto" y "los incidentes que reportó" de `kLoQueNoTrae`, y "ni los incidentes" del texto del sitio, que pasa a decir lo de la tabla de mensajes.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| F1 | La lista cerrada deja pasar solo esos dos renglones. No pasan: otro bucket, `sign`, `list`, `public`, `..` escrito de cualquier forma, tres tramos, un parámetro, otro método, `site_log` con `*` ni con otra tabla colgada | `test/vista/solo_mirar_test.dart` |
| F2 | Administrador, súper admin y supervisor: foto e incidentes en la ficha | `test/vista/vista_ficha_test.dart`, `e2e/vista.js` |
| F3 | Monitoreo: incidentes sí. La foto también, desde el 25 dic: es C10 de `foto-del-guarda-para-monitoreo.md` | `test/vista/vista_ficha_test.dart` |
| F4 | Sin foto: figura lisa y el mensaje de cada rol | `test/vista/vista_ficha_test.dart` |
| F4b | Un guarda de otro sitio, u otro supervisor, que cubre aquí, visto por el supervisor: dice que no puede ver su foto, no que no tiene | `test/vista/vista_ficha_test.dart` y en vivo contra staging |
| F5 | La foto no tiene respuesta (sin red, tardó, permiso malo, error del servidor): se dice, lo demás sigue, y Reintentar la vuelve a pedir y la trae | `test/vista/vista_ficha_test.dart` |
| F5b | Tiene ruta y el archivo no está: "ya no está guardada", sin Reintentar, y no se vuelve a pedir | `test/vista/vista_ficha_test.dart` |
| F6 | Fallan los incidentes: se dice y nunca se lee "Ninguno"; si ya se veían, se conservan | `test/vista/vista_ficha_test.dart` |
| F7 | Una novedad convertida sale; una sin convertir, no; el informe de emergencia sale una sola vez | `test/vista/vista_ficha_test.dart` y en vivo contra staging |
| F7b | La petición lleva el filtro escrito: con más de 500 anotaciones de otro tipo más nuevas que un incidente, el incidente sale | `test/vista/vista_ficha_test.dart` (la petición exacta; que el servidor la entienda se ve en vivo con F7) |
| F7c | Autor que ya no está de turno: con su nombre para administrador y supervisor; para monitoreo, el texto que lo dice. Igual si el autor es un supervisor | `test/vista/vista_ficha_test.dart` |
| F8 | Seis o más incidentes: cinco, y "Ver los otros N" los abre ahí mismo, en la ficha de la persona y en la del sitio. Con el tope alcanzado no se dice un número ni "Ninguno en 30 días" | `test/vista/vista_ficha_test.dart` |
| F9 | Un archivo que no es una imagen: figura lisa y "no se puede abrir", sin romper la ficha | `test/vista/vista_ficha_test.dart` |
| F10 | Al salir, al cambiar de empresa o si el guarda sale de turno, la foto y los incidentes se sueltan | `test/vista/vista_ficha_test.dart` |
| F11 | Al actualizar cada 60 s la foto no se vuelve a pedir; si cambió la ruta, sí | `test/vista/vista_ficha_test.dart` |
| F12 | A 360 px y en PC, con un incidente de 2,000 letras, nada se corta ni se encima | `test/vista/vista_ficha_test.dart`, `e2e/vista.js` |
| F13 | La página publicada deja ver la foto con su política de seguridad (CSP) tal cual está | `e2e/vista.js` |

## Decidido por Claude
Ninguno cambia quién puede hacer algo, a quién le suena ni quién responde.
- Los incidentes salen de la bitácora y son los de este sitio, no los que el guarda reportó en otros.
- 30 días y cinco en la ficha del guarda; 24 horas en la del sitio.
- Una novedad convertida en incidente cuenta como incidente de quien la escribió.
- La foto que acompaña a un incidente no se muestra todavía, y se dice en pantalla.
- Monitoreo no veía la foto porque era la regla de ese día. Isaac dijo que sí el 25 dic: `foto-del-guarda-para-monitoreo.md`.
