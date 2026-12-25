# Diseño: puntos calientes y fríos en el mapa 3D

Isaac, 2026-12-25: "puntos calientes y frío" (`cmsg_01TX43QbsF339eUqDUfQV4WuSu9VjnC65kWUba75MJ1uE4`), dentro de lo que le falta a la vista.

Ver sobre el sitio qué puntos de ronda se visitan más y cuáles menos. Solo lectura, en la vista de prueba (web y APK). La app real no cambia. Va después de editar recorridos (PR 259), porque usa el lugar de cada punto que nace ahí.

**Qué no es.** No es por dónde camina el guarda: la base todavía no guarda ese camino. Entre un punto y otro no se pinta nada, y la pantalla lo dice. El mapa de calor del camino llega cuando la app guarde la ubicación durante la ronda, que Isaac ya aprobó y va en su propio diseño.

## Causa raíz
A la vista le falta el dato. `public.site_rounds` contesta las rondas de las últimas 24 horas, y con un día no se sabe si un lugar está descuidado. Sumar varios días en la pantalla obligaría a bajar miles de lecturas al teléfono y a decidir ahí qué visita cuenta, que ya lo decide la base.

## Función dueña de la regla
- Cuántas veces se visitó cada punto en un período y en cuántas rondas faltó: `public.site_points_visits` (nueva)
- Quién puede verlo: `private.can_see_rounds` (ya existe, no se toca)
- Qué lectura cuenta para una ronda: `private.patrol_record` (ya existe, no se toca)
- Qué puntos le tocaban a cada ronda: `private.patrol_round_point_ids` (ya existe, no se toca)
- Dónde está un punto y dónde estaba en cada ronda: `private.patrol_point_spot` y `private.patrol_round_point_spot` (nacen en el PR 259, no se tocan)
- De qué color va cada punto: `lib/vista/vista_calor.dart` (nuevo); el mapa pinta lo que ahí se decide
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`

## Cómo decide
**Una visita es una ronda en la que ese punto se leyó y contó.** Dos lecturas del mismo punto en la misma ronda son una visita. Un intento que no contó (lejos, ubicación falsa, hora vieja) no suma. Una lectura que llegó tarde por falta de señal, sí: la persona estuvo ahí.

**Dos datos distintos, y no se mezclan.**
- **El color dice cada cuánto pasa alguien:** visitas por día, comparadas con el punto más visitado del sitio.
- **El texto dice si se cumplió:** en cuántas de las rondas que le tocaban faltó.

Hacen falta los dos. Un punto con una sola ronda por noche puede cumplir todas y aun así ser el rincón del sitio donde menos se ve a un guarda. Con un solo color, o se acusa a quien cumplió, o se esconde el rincón.

**Tres colores, con su palabra.** Caliente: 70 % o más de las visitas por día del punto más visitado. Tibio: de 35 a 70 %. Frío: menos de 35 %, y siempre que nadie haya pasado. Si todos quedan entre 70 y 100 %, se lee "Todos se visitan parecido" y ninguno sale frío: comparar siempre obligaría a que alguno saliera mal.

**Solo cuenta lo de su lugar de hoy.** Un punto que se cambió de lugar no hereda las visitas del sitio anterior: cuentan las rondas en que estaba a 15 metros o menos de donde está ahora. Las visitas por día se sacan desde la primera de esas rondas, para que un punto nuevo no salga frío por ser nuevo. Con menos de un día, no lleva color: "Es nuevo: aún no hay suficiente".

**Qué rondas cuentan para "faltó".** Las cumplidas y las vencidas. Una abierta todavía puede hacerse y una cancelada no se le debe a nadie; pero si en alguna de ellas leyeron el punto, esa visita suma.

**Período:** 7 días o 30. Empieza en 7. Los puntos quitados no salen.

**La base devuelve cuentas, no lecturas.** Por punto: visitas, rondas que le tocaban, en cuántas faltó, desde cuándo se cuenta y la última visita. Ni guardas, ni fotos, ni códigos de QR. No dice quién faltó: eso ya está en cada ronda, con su contexto.

## Qué se borra
Nada.

## Qué más cambia
- `lib/vista/vista_datos.dart`, `lib/vista/vista_estado.dart`, `lib/vista/vista_sitios.dart`, `lib/vista/vista_mapa.dart` y `vista_web/mapa.js`: lo piden al tocarlo y lo pintan.
- `supabase/tests/una_regla_un_dueno.sql`: falla si otra función cuenta las visitas de un punto.
- Documentos: `docs/disenos/vista-de-prueba.md` y `docs/mapa-de-pantallas.md`.

La migración llega también a la base real: una función de lectura que ninguna pantalla de allá usa. No crea tablas, no toma candados y no cambia lo que suena, ni a quién.

## Cómo se ve
En la ficha del sitio, un botón: **Calientes y fríos**. Al tocarlo:
- Cada punto de ronda lleva un círculo suave en el suelo: rojo el caliente, amarillo el tibio y azul el frío. El círculo es del punto y mide lo mismo en todos: no dice que esa zona entera esté cuidada.
- Junto al nombre va su número de visitas, para no depender del color.
- La ficha lista los puntos del más frío al más caliente. Tocar uno lo busca en el mapa.
- Arriba de la lista, **7 días** y **30 días**. Abajo, la leyenda.
- Se apaga con el mismo botón. Con una ronda abierta en el mapa no se muestran los dos a la vez: abrir uno cierra el otro.

## Mensajes
Iguales para administrador, supervisor de ese sitio, monitoreo (y el supervisor mientras lo cubre) y súper admin. El guarda, el cliente y el residente no ven nada nuevo.

| Cuándo | Qué se lee |
|---|---|
| Siempre, bajo la lista | "Cuenta los puntos de ronda leídos. No dice por dónde caminó el guarda entre uno y otro." |
| Un punto | "42 visitas en 7 días · la última, hoy 3:10" y debajo "No faltó en ninguna ronda" o "Faltó en 3 de 45 rondas" |
| Un punto que nadie visitó | "Nadie ha pasado en 7 días" y en cuántas rondas faltó |
| Un punto nuevo o recién movido | "Es nuevo: aún no hay suficiente" o "Se movió el 20 dic: cuenta desde ese día" |
| Todos parecidos | "Todos se visitan parecido." |
| Sin puntos | "Este sitio no tiene puntos de ronda." A quien puede: "Agréguelos en Editar recorridos." |
| Sin rondas en el período | "No hubo rondas en estos 7 días." Si están apagadas: "Las rondas están apagadas." |
| Un punto sin lugar en el mapa | Sale en la lista, con "Sin lugar en el mapa" |
| La empresa no tiene el módulo Rondas | El mismo mensaje de los recorridos |
| Buscando | "Contando visitas…" |
| La base no contesta | "No se pudieron contar las visitas." Reintentar. Nunca cero |

## Orden de publicación
Migración y vista van en la misma publicación, en ese orden. Una vista vieja abierta no muestra el botón hasta que se recargue. La app real no cambia.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C401 | Cuenta una visita por ronda y punto: dos lecturas en la misma ronda son una; una lejos, falsa o con hora vieja, ninguna; una que llegó tarde por la señal, una | `supabase/tests/vista_calientes_y_frios.sql` |
| C402 | Faltó: cuentan cumplidas y vencidas; una abierta o cancelada, no. La visita hecha en ellas sí suma | `supabase/tests/vista_calientes_y_frios.sql` |
| C403 | Cada ronda solo pesa en los puntos que le tocaban cuando se cerró, por puesto y de todo el sitio | `supabase/tests/vista_calientes_y_frios.sql` |
| C404 | Un punto movido no hereda visitas de otro lugar; confirmarlo a menos de 15 metros no le borra las suyas; uno nuevo cuenta desde su primera ronda | `supabase/tests/vista_calientes_y_frios.sql` |
| C405 | 7 y 30 días cortan donde deben; otro período se rechaza. Los puntos quitados no salen | `supabase/tests/vista_calientes_y_frios.sql` |
| C406 | Administrador, supervisor del sitio, súper admin, monitoreo y quien lo cubre, sí. Guarda, cliente, residente, supervisor de otro sitio, otra empresa y sin sesión, no. Módulo apagado: lo dice | `supabase/tests/vista_calientes_y_frios.sql` |
| C407 | La respuesta no trae guardas, fotos ni códigos | `supabase/tests/vista_calientes_y_frios.sql` |
| C408 | 60 puntos, 24 rondas por día y 30 días: contesta en menos de 1 segundo | `supabase/tests/vista_calientes_y_frios.sql` |
| C409 | Una sola dueña de la cuenta | `supabase/tests/una_regla_un_dueno.sql` |
| C410 | Los colores en sus límites (35 y 70 %), cero visitas, todos parecidos, un solo punto, y uno nuevo sin color | `test/vista/vista_calor_test.dart` |
| C411 | Cada mensaje, en su momento. Falló la base: nunca cero ni "nadie ha pasado" | `test/vista/vista_calor_test.dart` |
| C412 | La petición nueva sale y no abre ninguna otra | `test/vista/solo_mirar_test.dart` |
| C413 | En teléfono y PC: tocar el botón pinta cada punto con su color y su número; pasar a 30 días cambia; abrir una ronda lo quita; apagarlo deja el mapa como estaba. Con modelo y sin él | `e2e/vista.js` |

## Decidido por Claude
Ninguno cambia lo que suena, quién responde ni quién puede ver las rondas.
- El color compara visitas por día dentro del mismo sitio; lo que faltó va en texto, aparte.
- Los límites son 35 y 70 %, y el período, 7 o 30 días.
- Un punto movido más de 15 metros empieza su cuenta de nuevo.
- No dice qué guarda faltó.

## Fuera de este diseño
- El calor del camino entre puntos: depende de guardar la ubicación durante la ronda.
- Avisar o alertar por un punto frío.
- Comparar sitios entre sí, y lo que ve el cliente.
