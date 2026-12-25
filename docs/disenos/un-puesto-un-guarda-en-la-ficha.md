# Diseño: un puesto, un guarda, en la ficha del sitio

Regla de Isaac (24 y 25 dic 2026): "un puesto, un guarda". Si un lugar necesita dos guardas al mismo tiempo, son dos puestos. Contrato de turnos, sección 1.b, P1. Este PR adelanta solo esa parte de P1 (cuántos guardas pide un puesto). No cambia quién puede hacer algo, a quién le suena un aviso ni cuándo.

## Causa raíz
La ficha del sitio todavía deja pedir varios guardas en un mismo puesto: el campo "Guardas a la vez" sube hasta 50. Nace en la base: la columna `site_posts.guards_on_duty` acepta de 1 a 50, y la pantalla y `public.save_site` copian ese rango cada una por su lado. La regla nueva solo estaba escrita en el contrato; nada la hacía cumplir.

De lo mismo salen otras tres cosas:
- **La plantilla se confunde con el cupo.** "Plantilla del puesto: 2" se lee como dos guardas a la vez, y son dos que se turnan.
- **"De turno ahora" habla de cupo:** "nadie · 0 de 1", "2 de 1".
- **Horas por turno que no caben en el horario.** Un puesto de 7:00 PM a 11:00 PM con turnos de 8 horas se guarda sin decir nada. Ese número se usa: si no hay turno cargado, el aviso de que falta el relevo sale al cumplirse esas horas, o sea 4 horas tarde.

## Función dueña de la regla
- Cuántos guardas a la vez lleva un puesto (uno): `private.site_post_one_guard`
- Si las horas por turno cuadran con el horario del puesto: `lib/screens/sites/shift_hours.dart`

## Cómo decide
**Un guarda por puesto.** `private.site_post_one_guard` es un disparador de `site_posts`, antes de crear un puesto o de cambiar `guards_on_duty`. Si el valor no es 1, no se guarda y sale el mensaje. Al estar en la tabla vale por cualquier camino: ficha nueva, APK viejo, escritura directa o un permiso futuro. Es un disparador y no una restricción porque el mensaje de una restricción sale en inglés, sin nombre de puesto y sin decir qué hacer; el APK viejo lo mostraría como "Revisa tu conexión", que es mentira.

**Horas por turno.** Se cuenta lo que cubre el puesto ("Desde" igual a "Hasta" son 24 horas; si "Hasta" es menor, cruza la medianoche) y se mira si los turnos caben exactos. Avisa, no bloquea. Con un dato incompleto no dice nada: de eso ya se ocupa el botón Guardar.

## Qué se borra
- La restricción `site_posts_guards_on_duty_check` de `site_posts` (de 1 a 50).
- El recorte de 1 a 50 dentro de `public.save_site`: hoy cambia en silencio lo que le mandan.
- En `lib/screens/sites/site_form.dart`: el campo "Guardas a la vez", su texto y la revisión "la plantilla no alcanza".
- En `lib/screens/sites/site_data.dart`: el dato `guardsOnDuty`. La app deja de leerlo y de mandarlo.
- En `lib/screens/sites/site_detail.dart`: el cupo del encabezado de cada puesto.

**Lo que no se borra aquí.** En la base quedan funciones que leen el cupo: `private.post_holders`, `private.handover_displace`, `private.post_short_tick`, `private.cover_excess`, `private.cover_to_replace`, `private.submit_handover_do` y `public.post_occupancy`. Con el valor siempre en 1 se portan como hoy en un puesto de uno. Las borra el PR 224, acordado con quien lo construye: `private.post_holders` en su etapa 1; las demás, "Falta un guarda en el puesto" y por último la columna, en la etapa 2. Este PR no las toca.

## Qué más cambia
- `public.save_site`: pasa el número tal como llega y deja que la dueña decida. Si no viene (app nueva), el puesto conserva el suyo y uno nuevo nace con 1, como hoy.
- `site_posts`: gana el disparador `site_post_one_guard`. Corre solo al crear un puesto o al escribir `guards_on_duty`: apagar un puesto o editar sus consignas no pasa por él.
- `supabase/tests/una_regla_un_dueno.sql`: vigila la regla. Falla si una función nueva lee `guards_on_duty` o si aparece otra restricción sobre esa columna. La lista de excepciones son las funciones de arriba y solo se achica.
- **Pruebas que arman un puesto de dos.** Miden código que sigue vivo hasta la etapa 2 del PR 224, así que no se borran ni se saltan: apagan el disparador en su propia base de prueba con una línea común, marcada para irse con el cupo.
- `docs/guarda-y-rondas.md` y `docs/modulos-y-turnos.md`: dicen la regla nueva.

## Mensajes
| Quién | Cuándo | Qué lee |
|---|---|---|
| Administrador, y supervisor que propone un sitio | Siempre, junto a "Agregar puesto" | "¿Necesita dos guardas al mismo tiempo? Agregue dos puestos, por ejemplo Garita 1 y Garita 2." |
| Los mismos | En cada puesto, donde decía "Plantilla del puesto" | "Guardas que se turnan este puesto" y debajo "Está uno a la vez. Cuente también al descansero." |
| Los mismos | Los turnos son más largos que el horario | "El puesto cubre 4 horas (7:00 PM a 11:00 PM) y cada turno dura 8. Ponga 4 en «Horas/turno» o alargue el horario. Puede guardarlo así, pero el aviso de que falta el relevo podría salir a una hora equivocada." |
| Los mismos | Los turnos no caben exactos | "El puesto cubre 10 horas (7:00 AM a 5:00 PM) y con turnos de 4 quedan 2 horas sin turno. Ponga 2 o 5 en «Horas/turno», o cambie el horario. Puede guardarlo así, pero…" |
| Los mismos | El horario no son horas completas | "El puesto cubre 11 horas y 30 minutos (7:00 AM a 6:30 PM) y los turnos se cuentan en horas completas. Cambie «Desde» o «Hasta». Puede guardarlo así, pero…" |
| Quien guarda 2 con un APK viejo | Al tocar Guardar | "El puesto «Garita» lleva un solo guarda a la vez. Deje «Guardas a la vez» en 1. Si necesita dos guardas al mismo tiempo, agregue otro puesto, por ejemplo Garita 1 y Garita 2." No se guarda nada a medias. |
| Administrador, supervisor y monitoreo | "De turno ahora", con varios puestos y uno sin nadie | "Sin guarda", con el mismo color de hoy. Con alguien, su nombre debajo, sin contar cupo. Cuándo sale en naranja según el horario lo resuelve el PR 224; aquí cambia solo el texto. |

Las horas siguen el formato de la empresa (12 o 24 horas).

## Al publicar
- **Si algún puesto tiene más de uno, la migración se cancela** y dice cuántos son. No los baja sola: ese sitio necesita otro puesto y eso lo decide una persona. En la base real, mirada en solo lectura el 25 dic, todos tienen 1. Se vuelve a mirar antes de fusionar, también en staging: el CI la migra primero, y cancelarse ahí detendría la publicación de todos.
- **Lo que ya había empezado.** Un guardado a medias con el texto viejo de `public.save_site` termina bien: el recorte viejo y el disparador nuevo se llevan. Con 1 o sin número entra; con 2 sale el mensaje. No hay mezcla posible, así que va en una sola migración.
- **Tomar la tabla.** Quitar la restricción detiene un instante a quien lee los puestos. Se pide con 2 segundos de límite y se vuelve a intentar, para que nadie haga fila detrás.
- **App vieja con base nueva:** funciona; solo recibe el mensaje si alguien sube el número. **App nueva con base vieja:** no manda el número y el puesto conserva el suyo.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C301 | La app nueva crea un sitio sin mandar el número: cada puesto queda con un guarda a la vez | `supabase/tests/un_puesto_un_guarda.sql` |
| C302 | Un APK viejo manda 1: se guarda como hoy | `supabase/tests/un_puesto_un_guarda.sql` |
| C303 | Un APK viejo manda 2 en un puesto que ya existe: no se guarda nada del sitio, y el mensaje nombra el puesto y dice qué hacer | `supabase/tests/un_puesto_un_guarda.sql` |
| C304 | Lo mismo en un puesto nuevo, y en el segundo de dos puestos: nombra el que es | `supabase/tests/un_puesto_un_guarda.sql` |
| C305 | Escribir 2, 0 o vacío directo en la tabla, como administrador de la empresa o como dueño de la base: tampoco entra | `supabase/tests/un_puesto_un_guarda.sql` |
| C306 | Cambiar el nombre, el horario o las consignas, o apagar un puesto, no pasa por el disparador | `supabase/tests/un_puesto_un_guarda.sql` |
| C307 | Un supervisor propone un sitio con 2: el mismo mensaje | `supabase/tests/un_puesto_un_guarda.sql` |
| C308 | Dos puestos en el mismo sitio, Garita 1 y Garita 2, uno por guarda: se guarda y cada uno pide el suyo | `supabase/tests/un_puesto_un_guarda.sql` |
| C309 | `guards_required` sigue igual: 0 no pide guarda, 3 se turnan tres | `supabase/tests/un_puesto_un_guarda.sql` |
| C310 | Con un puesto de 2 ya guardado, la migración se cancela y lo dice; sin ninguno, sigue | `supabase/tests/un_puesto_un_guarda.sql` |
| C311 | Una función nueva que lea el cupo, o una restricción nueva sobre esa columna, pone la prueba en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C312 | La ficha no tiene "Guardas a la vez"; tiene la ayuda junto a "Agregar puesto" y "Guardas que se turnan este puesto" con su línea | `test/ficha_un_puesto_un_guarda_test.dart` |
| C313 | Lo que manda la ficha no lleva `guards_on_duty` | `test/ficha_un_puesto_un_guarda_test.dart` |
| C314 | 7:00 PM a 11:00 PM con turnos de 8: avisa y sugiere 4. Se puede guardar igual | `test/ficha_un_puesto_un_guarda_test.dart` |
| C315 | 24 horas con turnos de 24, 12, 8 o 6; de noche 6:00 PM a 6:00 AM con 12; y los cinco horarios de la lista: no avisa | `test/ficha_un_puesto_un_guarda_test.dart` |
| C316 | 7:00 AM a 5:00 PM con turnos de 4: dice que quedan 2 horas y sugiere 2 o 5. 24 horas con 10: sugiere 8 o 12 | `test/ficha_un_puesto_un_guarda_test.dart` |
| C317 | 7:00 AM a 6:30 PM: pide horas completas | `test/ficha_un_puesto_un_guarda_test.dart` |
| C318 | Horas por turno vacías, 0 o 30, o una hora mal escrita: no avisa; al guardar sale el mensaje de siempre | `test/ficha_un_puesto_un_guarda_test.dart` |
| C319 | El aviso cambia al escribir, sin tener que guardar, y se quita al corregir | `test/ficha_un_puesto_un_guarda_test.dart` |
| C320 | "De turno ahora": puesto sin nadie, "Sin guarda"; con una o dos personas, sus nombres y ningún número | `test/varios_guardas_layout_test.dart` |
| C321 | En la web con administrador: se crea un sitio con dos puestos, se ve la ayuda, el aviso de las horas, y el sitio guardado muestra los dos puestos | `auditoria/locales/un-puesto-un-guarda.js` |

## Decidido por Claude
- El aviso de las horas va en el formulario, debajo de los campos, y no detiene el guardado.
- "Sin guarda" reemplaza a "nadie · 0 de 1" en "De turno ahora".
- Si un puesto tuviera más de uno, la publicación se detiene en vez de bajarlo sola.

Ninguna cambia quién puede, a quién le suena ni quién responde.
