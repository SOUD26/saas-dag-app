# Diseño: marcar entradas y cámaras en el mapa 3D

Isaac, 2026-12-25: "las camaras tampoco" (`cmsg_01TX43QbsF339eUqDUfQV4WuSu9VjnC65kWUba75MJ1uE4`), dentro de lo que le falta a la vista. Un día antes: "Podemos distinguir los guardas con colores, al igual que la entrada del sitio en verde, salida en rojos, y si es ambos en azul. Al crear el sitio marca las cámaras si las hay ?" (`cmsg_01TX43QbsF339eUqDUfQV4WuRHKq4mCLgb5dQTxG6o6j1K`).

Poner, mover, girar, nombrar y quitar entradas, salidas y cámaras tocando el mapa de la vista de prueba. Solo staging. Va después de editar recorridos (PR 259), porque comparte su manera de editar. No conecta el video de ninguna cámara.

## Causa raíz
La base no tiene dónde guardar una entrada ni una cámara. Las de los sitios de muestra vienen escritas dentro de su modelo 3D (`sites.survey`, clave `modelo`, `marcas`), que se carga a mano. De ahí salen tres cosas:
- **Nadie puede marcarlas ni corregirlas** desde una pantalla, y un sitio sin modelo no puede tenerlas.
- **Lo que ve cada cámara está escrito a mano** (`ve`). Si se mueve una cámara o un puesto, la ficha seguiría diciendo lo de antes, mientras el dibujo dice otra cosa: la misma regla en dos lugares.
- **El guarda y el cliente del sitio pueden leer `sites.survey`** con su cuenta. Dónde no llega ninguna cámara es justo lo que no debe quedar ahí. Está anotado en `docs/disenos/vista-sitios-modelados.md`: sirve para Demo y no quedó aprobado como lugar definitivo.

## Función dueña de la regla
- Crear, mover, girar, nombrar y quitar entradas y cámaras, y decir que un sitio no tiene cámaras: `public.save_site_marks` (nueva)
- Quién puede verlas y qué trae cada una: `public.site_marks_view` (nueva); pregunta a `private.can_see_rounds`, la de las rondas (ya existe, no se toca)
- Quién puede cambiarlas: `private.photo_manages_site` (ya existe, no se toca)
- Si cambiaron desde que alguien las leyó: `private.site_marks_stamp` (nueva)
- Qué alcanza a ver una cámara, a qué puestos y a qué entradas, y qué calles quedan sin nadie: `vista_web/modelo.js` (`abanico` y `vigilancia`, ya existen; ahora contestan también los puestos y las entradas)
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`

## Cómo decide
**Una tabla para las dos.** `public.site_marks`: su sitio, qué es (`entrada`, `salida`, `ambas` o `camara`), nombre, latitud y longitud, hacia dónde mira (grados desde el norte, a la derecha), alcance en metros solo en las cámaras, orden, y si está activa. Las dos se ponen en el mismo mapa, con el mismo panel, y una entrada sin su cámara es lo primero que se quiere ver.

**Nadie la lee directo.** Sin permisos de lectura ni escritura sobre la tabla para ninguna cuenta; se entra solo por las dos funciones. Las ven el administrador, el supervisor de ese sitio, monitoreo (y el supervisor mientras lo cubre) y el súper admin. El guarda, el cliente y el residente, no: es el mapa de los puntos ciegos.

**No tiene cámaras no es lo mismo que no las han marcado.** Hoy la vista ya lo distingue y se conserva: `public.site_marks_sheets`, una fila por sitio, guarda "este sitio no tiene cámaras", quién lo dijo y cuándo. Marcarlo con cámaras puestas se rechaza, y poner una cámara lo quita.

**Guardar es todo o nada, como en los recorridos.** Se manda la lista entera, cada una con un id creado en la pantalla, y la marca que se leyó. Repetir un envío que ya entró contesta que sí y no cambia nada. Si otra persona guardó mientras tanto, no se guarda nada y se dice (`RP001`); lo suyo sigue en pantalla para ponerlo sobre lo nuevo o descartarlo. Los candados van siempre en este orden: el sitio y después sus marcas.

**Límites.** Hasta 60 activas por sitio. Alcance de 3 a 150 metros; una cámara nueva nace con 25. A no más de la distancia que dice `private.patrol_check_place` para un punto de ronda: es la misma regla, "este lugar es de este sitio", y tiene una sola dueña. Nombre de 2 a 40 letras.

**Qué ve cada cámara se calcula, no se escribe.** La escena ya lo hace para dibujar el abanico y los puntos ciegos: 35 grados a cada lado, hasta su alcance y hasta el primer edificio. Con esa misma cuenta contesta qué puestos y qué entradas alcanza, y eso es lo que dice la ficha. Se calcula otra vez al mover una cámara, sin guardar todavía. Un sitio sin modelo no tiene edificios dibujados a mano que la tapen: se dibuja el abanico entero y la ficha dice que ahí no se cuenta lo que tapa.

**El guarda se toma en su puesto.** "Cámara que lo ve" sigue saliendo solo si el guarda está en su puesto: la base no da su posición exacta.

**Las de los sitios de muestra no se pierden.** `supabase/staging/demo.sql` pasa a la tabla las que traen los modelos de Demo, una sola vez por sitio: si el sitio ya tiene alguna marca, activa o quitada, no toca nada. Corre en la misma publicación, después de la migración. Los nombres y lugares de sitios reales no entran al repo: los lee del modelo ya cargado.

## Qué se borra
- En `lib/vista/vista_modelo.dart`: `marcas`, `sinCamaras`, `conCamaras`, `camaraDe` y el `ve` escrito a mano. Un modelo que las traiga se abre igual y no se leen.
- En `vista_web/modelo.js`: las marcas dentro del modelo; llegan aparte, con el sitio.

## Qué más cambia
- `ci/anonimizar-reglas.tsv` y `ci/anonimizar.sql`: las columnas nuevas quedan clasificadas; en la copia de staging se corren con el sitio, como los puntos de ronda, y el nombre se cambia.
- `lib/vista/vista_recorridos.dart` y `lib/vista/vista_borrador.dart`: lo que sirve para las dos cosas (lo que se lleva cambiado, juntarlo con lo de otra persona, la barra de Guardar) se saca a un solo lugar en vez de copiarlo.
- `lib/vista/vista_sitios.dart`, `lib/vista/vista_persona.dart`, `lib/vista/vista_estado.dart`, `lib/vista/vista_datos.dart`, `lib/vista/vista_mapa.dart` y `vista_web/mapa.js`: leen las marcas del sitio y las dejan editar.
- `supabase/tests/una_regla_un_dueno.sql`: falla si alguien más escribe en `public.site_marks`, si otra función las entrega, o si la cuenta de la distancia al sitio aparece en otro lado.
- `supabase/tests/dos_conexiones/comun/orden_de_candados.py`: el orden nuevo.
- Documentos: `docs/disenos/vista-de-prueba.md`, `docs/disenos/vista-sitios-modelados.md`, `docs/admin-y-personal.md` y `docs/mapa-de-pantallas.md`.

La migración llega también a la base real: dos tablas vacías y dos funciones que ninguna pantalla de allá usa. No cambia lo que suena, ni a quién.

## Cómo se ve
Igual que en el artefacto. En la ficha del sitio, junto a **Editar recorridos**: **Entradas y cámaras**. Dentro del panel, dos pestañas: Entradas y cámaras, y Recorridos.
- Cuatro botones: Entrada, Salida, Ambas y Cámara. Se escoge uno y se toca el mapa: queda puesta y elegida.
- Con una elegida: su nombre, qué es, hacia dónde mira y **Quitar**. Se arrastra para moverla. Un punto blanco la gira; en una cámara, además, dice hasta dónde alcanza.
- En el teléfono el punto blanco mide 44 px y la ficha baja al arrastrar. Todo lo que se hace arrastrando se puede hacer también con botones: girar 15 grados a cada lado, y más o menos alcance.
- Una cámara nueva mira hacia el centro del sitio; una entrada, hacia adentro.
- **Este sitio no tiene cámaras:** un interruptor, solo cuando no hay ninguna puesta.
- **Guardar** y **Salir sin guardar**, con la misma pregunta al salir con cambios.

## Mensajes
Iguales para administrador, supervisor de ese sitio y súper admin. Monitoreo las ve y no las edita.

| Cuándo | Qué se lee |
|---|---|
| Sin nada elegido | "Elija qué va a marcar." |
| Escogió una | "Toque en el mapa dónde está la entrada." (salida, entrada y salida, cámara) |
| Una entrada elegida | "Arrastre la flecha a su lugar. El punto blanco la gira." |
| Una cámara elegida | "Arrastre la cámara a su lugar. Luego arrastre el punto blanco hasta donde alcanza a ver." |
| Cámara que no ve ningún puesto ni entrada | "No alcanza ningún puesto ni entrada." |
| Entrada sin cámara, en un sitio con cámaras | "Ninguna cámara la ve." |
| Sitio sin modelo | "Sin el modelo 3D del sitio no se cuenta lo que tapan los edificios." |
| Quita una | "Quitó Cámara 2." Con Deshacer |
| Marca que no hay cámaras | "Quedará escrito que este sitio no tiene cámaras." |
| Sitio sin cámaras | "Este sitio no tiene cámaras." |
| Nadie las ha marcado | "Las cámaras de este sitio no están marcadas." A quien puede: "Márquelas en Entradas y cámaras." |
| En la ficha de una cámara | "La app sabe dónde está la cámara y hacia dónde mira. No muestra su video." |
| Guardado | "Guardado. 2 entradas y 4 cámaras." |
| Nombre corto, muy lejos, 60, sin ubicación, sin permiso, otra persona cambió, la base no contesta, sale con cambios | Los mismos de los recorridos, con "entradas y cámaras" en vez de "puntos" |
| Las marcas no cargaron | "No se pudieron leer las entradas y cámaras." Reintentar. Nunca "no tiene" |

## Orden de publicación
Migración, datos de Demo y vista van en la misma publicación, en ese orden. Una vista vieja abierta sigue leyendo las del modelo hasta que se recargue: las ve, no las edita. La app real no cambia.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C201 | Poner una de cada clase: queda con su id, su lugar, su rumbo, y el alcance solo en la cámara | `supabase/tests/vista_entradas_y_camaras.sql` |
| C202 | El mismo envío dos veces: nada repetido, contesta que sí y no anota otra vez | `supabase/tests/vista_entradas_y_camaras.sql` |
| C203 | Una está mal (nombre, clase, rumbo, alcance, media coordenada, muy lejos, id de otro sitio o repetido): no se guarda ninguna y dice cuál | `supabase/tests/vista_entradas_y_camaras.sql` |
| C204 | Quitar es apagar: sigue en la base y se puede volver a poner. Con 60 activas no entra otra | `supabase/tests/vista_entradas_y_camaras.sql` |
| C205 | "No tiene cámaras" con una puesta se rechaza; poner una lo quita; sin marcar y no tiene se leen distinto | `supabase/tests/vista_entradas_y_camaras.sql` |
| C206 | Administrador, supervisor del sitio y súper admin ven y cambian. Monitoreo y quien lo cubre, solo ven. Guarda, cliente, residente, supervisor de otro sitio y otra empresa: nada, ni por las funciones ni leyendo las tablas. Sin sesión, nada | `supabase/tests/vista_entradas_y_camaras.sql` |
| C207 | Otra persona agregó, movió, giró, renombró, quitó o dijo que no hay cámaras: no se guarda nada y se dice | `supabase/tests/vista_entradas_y_camaras.sql` |
| C208 | Dos guardan en el mismo instante: entra una, la otra lo sabe y ninguna espera sin fin | `supabase/tests/dos_conexiones/editar_marcas.sh` |
| C209 | `audit_log` dice quién y cuántas puso, movió y quitó, sin coordenadas ni nombres | `supabase/tests/vista_entradas_y_camaras.sql` |
| C210 | Una sola dueña para cada regla nueva | `supabase/tests/una_regla_un_dueno.sql` |
| C211 | Demo: las del modelo pasan una vez, en el mismo lugar y con el mismo rumbo, con giro y sin él. Una segunda vuelta no deshace lo editado ni revive lo quitado | `supabase/tests/demo_staging.sql` |
| C212 | Las dos peticiones nuevas salen; leer o escribir las tablas directo se corta | `test/vista/solo_mirar_test.dart` |
| C213 | Un modelo con `marcas` y uno sin ellas se abren igual, y las escritas a mano no se leen | `test/vista/vista_modelo_test.dart` |
| C214 | El borrador: poner, mover, girar, cambiar alcance, nombrar, quitar, deshacer y juntar lo de dos personas. Los recorridos siguen pasando sus mismas pruebas | `test/vista/vista_marcas_test.dart`, `test/vista/vista_borrador_test.dart` |
| C215 | Cada mensaje, en su momento, con cada rol; monitoreo no ve los botones de editar | `test/vista/vista_marcas_test.dart` |
| C216 | En teléfono y PC: poner una cámara tocando, arrastrarla, girarla con el punto blanco y con los botones, y guardar. Lo guardado cae y mira donde se dejó | `e2e/vista.js` |
| C217 | Una cámara frente a un puesto lo ve; con un edificio en medio, no; al girarla, deja de verlo. La ficha y el abanico dicen lo mismo | `e2e/vista.js` |
| C218 | Los porcentajes de vigilancia cambian al mover una cámara antes de guardar, y vuelven si se sale sin guardar | `e2e/vista.js` |

## Decidido por Claude
Ninguno cambia lo que suena ni quién responde.
- **Quién ve las cámaras y los puntos ciegos:** los mismos que ven las rondas. El guarda, el cliente y el residente, no. Es quién puede ver algo nuevo: se le muestra a Isaac antes de fusionar y se espera su sí.
- Quien puede cambiar los recorridos de un sitio puede cambiar sus entradas y cámaras.
- El alcance va de 3 a 150 metros y una cámara abre 70 grados. No se pregunta la marca ni el modelo.
- La vista no muestra video ni guarda usuario, clave o dirección de ninguna cámara.

## Fuera de este diseño
- Ver el video en vivo: depende de la marca y lleva claves.
- Lo que ve el cliente en 3D, que decidirá el administrador.
- El contorno del sitio: va enseguida, con su propio diseño.
- Sacar el modelo 3D de `sites.survey`.
