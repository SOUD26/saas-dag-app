# Diseño: marcar entradas y cámaras en el mapa 3D

Isaac, 2026-12-25: "las camaras tampoco" (`cmsg_01TX43QbsF339eUqDUfQV4WuSu9VjnC65kWUba75MJ1uE4`), dentro de lo que le falta a la vista. Un día antes: "Podemos distinguir los guardas con colores, al igual que la entrada del sitio en verde, salida en rojos, y si es ambos en azul. Al crear el sitio marca las cámaras si las hay ?" (`cmsg_01TX43QbsF339eUqDUfQV4WuRHKq4mCLgb5dQTxG6o6j1K`).

Poner, mover, girar, nombrar y quitar entradas, salidas y cámaras tocando el mapa de la vista de prueba. Solo staging. Va después de editar recorridos (PR 259), porque comparte su manera de editar. No conecta el video de ninguna cámara.

## Causa raíz
La base no tiene dónde guardar una entrada ni una cámara. Las de los sitios de muestra vienen escritas dentro de su modelo 3D (`sites.survey`, clave `modelo`, `marcas`), que se carga a mano. De ahí salen tres cosas:
- **Nadie puede marcarlas ni corregirlas** desde una pantalla, y un sitio sin modelo no puede tenerlas.
- **Lo que ve cada cámara está escrito a mano** (`ve`). Si se mueve una cámara o un puesto, la ficha seguiría diciendo lo de antes, mientras el dibujo dice otra cosa: la misma regla en dos lugares.
- **El guarda y el cliente del sitio pueden leer `sites.survey`** con su cuenta. Dónde no llega ninguna cámara es justo lo que no debe quedar ahí. Está anotado en `docs/disenos/vista-sitios-modelados.md`: sirve para Demo y no quedó aprobado como lugar definitivo. Por eso las marcas no se copian a la tabla: se sacan del modelo.

## Función dueña de la regla
- Crear, mover, girar, nombrar y quitar entradas y cámaras, y decir que un sitio no tiene cámaras: `public.save_site_marks` (nueva)
- Quién puede verlas y qué trae cada una: `public.site_marks_view` (nueva); pregunta a `private.can_see_rounds`, la de las rondas (ya existe, no se toca)
- A qué distancia del sitio puede quedar una marca: `private.patrol_check_place` (nace en el PR 259, no se toca)
- Que un modelo guardado nunca traiga marcas ni diga si hay cámaras: la restricción `sites_modelo_sin_marcas` en `public.sites` (nueva)
- Quién puede cambiarlas: `private.photo_manages_site` (ya existe, no se toca)
- Si cambiaron desde que alguien las leyó: `private.site_marks_stamp` (nueva)
- Qué alcanza a ver una cámara, a qué puestos y a qué entradas, qué calles quedan sin nadie, y cuándo no se puede saber: `vista_web/modelo.js` (`abanico` y `vigilancia`, ya existen; ahora contestan también los puestos y las entradas); con qué palabras se dice: `lib/vista/vista_ven.dart` (nuevo)
- Dónde cae una coordenada en la maqueta, y qué entradas y cámaras salen en ella: `lib/vista/vista_lugares.dart` (nuevo). La escena recibe solo esas y la ficha pregunta solo por esas: es la misma cuenta, no dos. Ahí mismo, una sola vez para los recorridos y para esto, qué se le dice a cada rol cuando el sitio no tiene ubicación o está mal: la corrige quien puede guardar la ficha del sitio (`public.save_site`, ya existe, no se toca)
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`

## Cómo decide
**Una tabla para las dos.** `public.site_marks`: su sitio, qué es (`entrada`, `salida`, `ambas` o `camara`), nombre, latitud y longitud, hacia dónde mira (grados desde el norte, a la derecha), alcance en metros solo en las cámaras, orden, y si está activa. Las dos se ponen en el mismo mapa, con el mismo panel, y una entrada sin su cámara es lo primero que se quiere ver.

**Nadie la lee directo.** Sin permisos de lectura ni escritura sobre la tabla para ninguna cuenta; se entra solo por las dos funciones. Las ven el administrador, el supervisor de ese sitio, monitoreo (y el supervisor mientras lo cubre) y el súper admin. El guarda, el cliente y el residente, no: es el mapa de los puntos ciegos. Si un día otra cuenta ve las rondas por `private.can_see_rounds`, se le abrirían también los puntos ciegos. C206 compara cuenta por cuenta y se pone en rojo antes de que eso se publique.

**No depende de ningún módulo.** Una entrada y una cámara son parte del sitio, como su dirección. Una empresa sin Rondas las marca igual.

**No tiene cámaras no es lo mismo que no las han marcado.** Hoy la vista ya lo distingue y se conserva: `public.site_marks_sheets`, una fila por sitio, guarda "este sitio no tiene cámaras", quién lo dijo y cuándo. Marcarlo con cámaras puestas se rechaza, y poner una cámara lo quita.

**Guardar es todo o nada, como en los recorridos.** Se manda la lista entera, cada una con un id creado en la pantalla, y la marca que se leyó. Repetir un envío que ya entró contesta que sí y no cambia nada. Si otra persona guardó mientras tanto, no se guarda nada y se dice (`RP001`); lo suyo sigue en pantalla para ponerlo sobre lo nuevo o descartarlo. El candado es uno solo por sitio, el mismo que toma `public.save_patrol_points`, y va antes de tocar cualquier fila.

**El lugar viaja solo si cambió.** Una marca nueva o movida lleva sus coordenadas y ahí se mira la distancia al sitio. Las demás van sin lugar y se quedan donde están. Así, si alguien corrige la ubicación del sitio, se puede seguir cambiando un nombre, girando o quitando.

**Un envío sin respuesta queda en duda**, con la regla del diseño de los recorridos ("Un envío sin respuesta queda en duda, y lo sabe el borrador"). El borrador es el mismo código para las dos cosas: Guardar sigue a la vista, salir pregunta, y lo que la persona deshace después se deshace también en la base. Decir que el sitio no tiene cámaras viaja en el mismo envío y sigue la misma regla.

**Límites.** Hasta 60 activas por sitio. Alcance de 3 a 150 metros; una cámara nueva nace con 25. A no más de la distancia que dice `private.patrol_check_place` para un punto de ronda: es la misma regla, "este lugar es de este sitio", y tiene una sola dueña. Nombre de 2 a 40 letras.

**Qué ve cada cámara se calcula, no se escribe.** La escena ya lo hace para dibujar el abanico y los puntos ciegos: 35 grados a cada lado, hasta su alcance y hasta el primer edificio. Con esa misma cuenta contesta qué puestos y qué entradas alcanza, y eso es lo que dice la ficha. Se calcula otra vez al mover una cámara, sin guardar todavía.

**Lo que no se sabe, se dice.** La cuenta contesta tres cosas distintas: la ve, no la ve, o no se sabe por qué. Nunca "Ninguna" en lugar de "no se sabe".
- El lugar de un puesto vive solo en el modelo 3D; la base no lo tiene. En un sitio sin modelo, o con un puesto que el modelo no trae, no se afirma nada de ese puesto. De las entradas sí: su lugar está en la tabla.
- Sin modelo tampoco se cuentan los edificios que tapan: se dibuja el abanico entero y la ficha lo dice.
- La maqueta llega hasta cinco veces el tamaño del sitio. Una marca que quedó más lejos (alguien corrigió la ubicación del sitio, o ya venía así) no se dibuja, y la escena no contesta por ella. Las demás se calculan igual. De la que quedó afuera se dice que no sale, a qué distancia está y qué hacer. En un sitio sin ubicación no sale ninguna, por eso mismo.
- Mientras falte una cámara o una entrada en el mapa, "Ninguna" no se afirma del todo: se dice que es ninguna de las que salen.
- No tener ubicación y no haberla podido leer se dicen distinto.
- Si el equipo no pudo abrir el mapa, no hay respuesta y se dice. Mientras abre, se lee "Calculando…".

**El guarda se toma en su puesto.** "Cámara que lo ve" nombra una cámara solo si el guarda está en su puesto: la base no da su posición exacta. Fuera de él no se sabe cuál lo ve, y así se lee.

**Las de los sitios de muestra se mudan una sola vez, en la migración.** Lee las marcas de cada modelo ya cargado, las pone en la tabla con su lugar y su rumbo, pasa "no tiene cámaras" a su hoja, las quita de `sites.survey` y en ese mismo paso pone la restricción. Como una migración corre una vez, ninguna publicación posterior puede deshacer lo editado ni lo que alguien diga después en la hoja.
- En la base real ningún sitio tiene modelo: no muda nada.
- Un nombre de más de 40 letras se corta ahí, y un alcance fuera de 3 a 150 metros queda en el límite más cercano. La publicación no se detiene: el registro dice cuántas ajustó y en qué sitio, por su id y sin nombres ni lugares. Una marca que no se puede leer detiene la migración, porque perderla callada sería peor; hoy la vista ya rechaza un modelo así, de modo que no puede haber ninguna.
- La distancia al sitio no se mira en la mudanza: ya estaban ahí.
- El guion privado que carga los modelos deja de escribirlas en el modelo. Si el sitio no tiene marcas ni hoja, las pone con `public.save_site_marks`; si ya tiene, no toca nada. Y si un guion viejo las volviera a escribir en el modelo, la base lo rechaza.

## Qué se borra
- En `lib/vista/vista_modelo.dart`: `marcas`, `sinCamaras`, `conCamaras`, `camaraDe` y el `ve` escrito a mano. Un modelo que las traiga se abre igual y no se leen.
- En `sites.survey` de los sitios con modelo: `marcas` y `camaras`.
- En `vista_web/modelo.js`: las marcas dentro del modelo; llegan aparte, con el sitio.

## Qué más cambia
- `ci/anonimizar-reglas.tsv`: las columnas nuevas quedan clasificadas y el nombre se cambia. `ci/anonimizar.sql` no se toca: ya corre con su sitio toda columna que se llame `lat` o `lng`, como la de los puntos de ronda.
- `lib/vista/vista_recorridos.dart` y `lib/vista/vista_borrador.dart`: lo que sirve para las dos cosas (lo que se lleva cambiado, juntarlo con lo de otra persona, la barra de Guardar) se saca a un solo lugar en vez de copiarlo.
- `lib/vista/vista_sitios.dart`, `lib/vista/vista_persona.dart`, `lib/vista/vista_estado.dart`, `lib/vista/vista_datos.dart`, `lib/vista/vista_mapa.dart` y `vista_web/mapa.js`: leen las marcas del sitio y las dejan editar.
- `supabase/tests/una_regla_un_dueno.sql`: falla si alguien más escribe en `public.site_marks`, si otra función las entrega, o si la cuenta de la distancia al sitio aparece en otro lado.
- `supabase/tests/dos_conexiones/comun/orden_de_candados.py` y `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh`: la puerta nueva, cruzada con todas las demás.
- Documentos: `docs/disenos/vista-de-prueba.md`, `docs/disenos/vista-sitios-modelados.md`, `docs/admin-y-personal.md` (quién ve y quién cambia las entradas y cámaras) y `docs/mapa-de-pantallas.md`.

La migración llega también a la base real: dos tablas vacías (`public.site_marks` y `public.site_marks_sheets`), dos funciones que ninguna pantalla de allá usa y una restricción que ningún sitio de allá toca, porque ninguno tiene modelo. No cambia lo que suena, ni a quién.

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
| Cámara que no ve ningún puesto ni entrada, con todos los puestos en el modelo | "No alcanza ningún puesto ni entrada." |
| Lo mismo, y falta el lugar de algún puesto | "No alcanza ninguna entrada. El lugar de los puestos no está marcado: no se sabe si los ve." Si faltan solo algunos, con sus nombres |
| "Cámara que lo ve", con el puesto del guarda sin lugar | "No se sabe: su puesto no está marcado en el mapa" |
| "Cámara que lo ve", con el guarda fuera de su puesto, en un sitio con cámaras | "No se sabe: no está en su puesto" |
| Una entrada o una cámara lejos del sitio, en la lista | "No sale en el mapa" |
| La misma, abierta, al administrador y al súper admin | "Cámara 3 no sale en el mapa: está a 900 m del centro del sitio. Si la ubicación del sitio está mal, corríjala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio. Si está bien, quite Cámara 3 y póngala en su lugar." |
| La misma, abierta, al supervisor | "Cámara 3 no sale en el mapa: está a 900 m del centro del sitio. Si la ubicación del sitio está mal, avise a la administración. Si está bien, quite Cámara 3 y póngala en su lugar." |
| La misma, abierta, a monitoreo | "Cámara 3 no sale en el mapa: está a 900 m del centro del sitio. Avise a la administración." |
| Una entrada o una cámara, en un sitio sin ubicación | En la lista: "No sale en el mapa". Abierta: "Este sitio no tiene ubicación guardada, por eso Cámara 3 no sale en el mapa." Al administrador y al súper admin: "Póngala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio." Al supervisor y a monitoreo: "Avise a la administración." |
| Lo mismo, pero lo que falló fue leer la ubicación | En la lista: "No sale en el mapa". Abierta: "No se pudo leer la ubicación de este sitio, por eso Cámara 3 no sale en el mapa." Nunca que no tiene, ni que la ponga |
| Va a poner una, en un sitio sin ubicación | "Este sitio no tiene ubicación guardada, y sin ella una entrada o una cámara no tiene coordenada." Al administrador y al súper admin: "Póngala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio." Al supervisor: "Avise a la administración." Si lo que falló fue leerla: "No se pudo leer la ubicación de este sitio." Sin los botones. Lo mismo en los recorridos, que hoy mandan al supervisor a una ficha que él no puede editar |
| Entrada que no ve ninguna, y falta alguna cámara en el mapa | "Ninguna cámara de las que salen en el mapa la ve." En la ficha del guarda: "Ninguna de las que salen en el mapa" |
| Cámara que no ve nada, y falta alguna entrada en el mapa | "No alcanza ningún puesto ni entrada de los que salen en el mapa." Si falta el lugar de algún puesto: "No alcanza ninguna entrada de las que salen en el mapa." y lo del puesto |
| "Cámara que lo ve", y ninguna cámara del sitio sale en el mapa | "No se sabe: las cámaras no salen en el mapa" |
| "Qué tanto se vigila de las calles", y falta alguna cámara en el mapa | Debajo de los porcentajes: "No cuenta Cámara 3: no sale en el mapa." Si no sale ninguna, no hay porcentajes |
| El mapa está abriendo | "Calculando qué ven las cámaras…" |
| El mapa no se pudo abrir | "No se pudo calcular qué ven las cámaras: este equipo no abrió el mapa." En la ficha del guarda: "No se pudo calcular" |
| Entrada sin cámara, en un sitio con cámaras | "Ninguna cámara la ve." |
| Sitio sin modelo | "Sin el modelo 3D del sitio no se cuenta lo que tapan los edificios." |
| Quita una | "Quitó Cámara 2." Con Deshacer |
| Marca que no hay cámaras | "Quedará escrito que este sitio no tiene cámaras." |
| Sitio sin cámaras | "Este sitio no tiene cámaras." |
| Nadie las ha marcado | "Las cámaras de este sitio no están marcadas." A quien puede: "Márquelas en Entradas y cámaras." |
| En la ficha de una cámara | "La app sabe dónde está la cámara y hacia dónde mira. No muestra su video." |
| Guardado | "Guardado. 2 entradas y 4 cámaras." |
| Nombre corto, muy lejos, 60, sin permiso, otra persona cambió, no se sabe si se guardó, sale sin confirmarlo, guardó y no pudo volver a leer, sale con cambios | Los mismos de los recorridos, con "entradas y cámaras" en vez de "puntos" |
| Las marcas no cargaron | "No se pudieron leer las entradas y cámaras." Reintentar. Nunca "no tiene" |

## Orden de publicación
Migración y vista van en la misma publicación, en ese orden. En los minutos entre una y otra, y en una vista vieja hasta que se recargue, los sitios de muestra dicen que sus cámaras no están marcadas. Pasa solo en la vista de prueba. La app real no cambia.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C201 | Poner una de cada clase: queda con su id, su lugar, su rumbo, y el alcance solo en la cámara | `supabase/tests/vista_entradas_y_camaras.sql` |
| C202 | El mismo envío dos veces: nada repetido, contesta que sí y no anota otra vez | `supabase/tests/vista_entradas_y_camaras.sql` |
| C203 | Una está mal (nombre, clase, rumbo, alcance, media coordenada, muy lejos, id de otro sitio o repetido): no se guarda ninguna y dice cuál | `supabase/tests/vista_entradas_y_camaras.sql` |
| C204 | Quitar es apagar: sigue en la base y se puede volver a poner. Con 60 activas no entra otra | `supabase/tests/vista_entradas_y_camaras.sql` |
| C205 | "No tiene cámaras" con una puesta se rechaza; poner una lo quita; sin marcar y no tiene se leen distinto | `supabase/tests/vista_entradas_y_camaras.sql` |
| C206 | Quién las ve, escrito cuenta por cuenta y no preguntándole a `private.can_see_rounds`, para que abrir las rondas a alguien no abra los puntos ciegos sin que nadie lo note. Administrador, supervisor del sitio y súper admin ven y cambian. Monitoreo y quien lo cubre, solo ven. Guarda, cliente, residente, supervisor de otro sitio y otra empresa: nada, ni por las funciones ni leyendo las tablas. Sin sesión, nada | `supabase/tests/vista_entradas_y_camaras.sql` |
| C207 | Otra persona agregó, movió, giró, renombró, quitó o dijo que no hay cámaras: no se guarda nada y se dice | `supabase/tests/vista_entradas_y_camaras.sql` |
| C208 | Dos guardan en el mismo instante: entra una, la otra lo sabe y ninguna espera sin fin. Igual cruzada con guardar recorridos y con las demás puertas | `supabase/tests/dos_conexiones/editar_marcas.sh`, `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C209 | `audit_log` dice quién y cuántas puso, movió, cambió y quitó, y cuándo alguien dijo o dejó de decir que el sitio no tiene cámaras. Sin coordenadas ni nombres | `supabase/tests/vista_entradas_y_camaras.sql` |
| C210 | Una sola dueña para cada regla nueva | `supabase/tests/una_regla_un_dueno.sql` |
| C211 | La mudanza, sobre una base de antes de la migración con modelos inventados: las marcas quedan en el mismo lugar y con el mismo rumbo, con giro y sin él; "no tiene" pasa a la hoja; un sitio sin decir nada sigue sin decir nada; lo que no cabe se ajusta y se dice; el resto del modelo queda igual. Publicar Demo otra vez no cambia nada de eso | `supabase/tests/dos_conexiones/mudar_marcas.sh` |
| C212 | Las dos peticiones nuevas salen; leer o escribir las tablas directo se corta | `test/vista/solo_mirar_test.dart` |
| C213 | Un modelo con `marcas` y uno sin ellas se abren igual, y las escritas a mano no se leen | `test/vista/vista_modelo_test.dart` |
| C214 | El borrador: poner, mover, girar, cambiar alcance, nombrar, quitar, deshacer y juntar lo de dos personas. Los recorridos siguen pasando sus mismas pruebas | `test/vista/vista_marcas_test.dart`, `test/vista/vista_borrador_test.dart` |
| C215 | Cada mensaje, en su momento, con cada rol; monitoreo no ve los botones de editar | `test/vista/vista_marcas_test.dart` |
| C216 | En teléfono y PC: poner una cámara tocando, arrastrarla, girarla con el punto blanco y con los botones, y guardar. Lo guardado cae y mira donde se dejó | `e2e/vista.js` |
| C217 | Una cámara frente a un puesto lo ve; con un edificio en medio, no; al girarla, deja de verlo. La ficha y el abanico dicen lo mismo | `e2e/vista.js` |
| C218 | Los porcentajes de vigilancia cambian al mover una cámara antes de guardar, y vuelven si se sale sin guardar | `e2e/vista.js` |
| C219 | El guarda, el cliente y el supervisor piden `survey` de un sitio con modelo: no viene ninguna marca ni si hay cámaras. Volver a cargar un modelo que las traiga se rechaza | `supabase/tests/vista_entradas_y_camaras.sql` |
| C220 | Mueven la ubicación del sitio y las marcas quedan muy lejos: renombrar, girar y quitar entran; mover una a un lugar muy lejos, no | `supabase/tests/vista_entradas_y_camaras.sql` |
| C221 | Una empresa sin el módulo Rondas ve y marca sus entradas y cámaras | `supabase/tests/vista_entradas_y_camaras.sql` |
| C222 | Sitio sin modelo, y modelo al que le falta un puesto: la ficha de la cámara y la del guarda dicen que no se sabe, nunca "Ninguna". De las entradas sí contesta | `test/vista/vista_marcas_test.dart`, `e2e/vista.js` |
| C223 | El mapa no abre, o todavía no abre: se lee que no se pudo calcular o que está calculando, nunca "Ninguna" | `test/vista/vista_marcas_test.dart` |
| C224 | Entró y se perdió la respuesta, y después la persona quitó la que agregó, quitó la última, dejó un nombre como estaba o cambió "no tiene cámaras": Guardar sigue a la vista, salir pregunta, y al guardar la base queda como la pantalla sin culpar a otra persona. Si otra persona guardó en medio, se dice y no se guarda nada | `test/vista/vista_marcas_test.dart` |
| C225 | Pasa un minuto editando: el borrador sigue igual. Cambiar de cuenta o de empresa lo borra. Guardó y no pudo volver a leer: lo dice, no deja editar hasta leer, y salir no pregunta | `test/vista/vista_marcas_test.dart` |
| C226 | Una cámara lejos del sitio, una entrada lejos y un sitio sin ubicación: las demás contestan, ninguna se queda en "Calculando…", y de la que no sale se lee por qué y qué hacer, según quién mira: a nadie se le pide corregir una ubicación que no puede corregir. Si lo que falló fue leer la ubicación, se dice eso. Con una entrada afuera, la cámara que no ve nada habla solo de las que salen. La escena recibe justo las que la ficha espera, antes y después de corregir la ubicación del sitio | `test/vista/vista_marcas_test.dart`, `e2e/vista.js` |
| C227 | El guarda está fuera de su puesto, en un sitio con cámaras: "No se sabe: no está en su puesto", nunca "Ninguna". Sin cámaras, se lee que no hay o que no están marcadas | `test/vista/vista_marcas_test.dart` |
| C228 | Un envío sin respuesta, y se guarda otra vez: las marcas que nadie tocó salen con su rumbo y su alcance tal como están en la base, y `audit_log` no las cuenta | `test/vista/vista_marcas_test.dart`, `test/vista/vista_borrador_test.dart` |

## Decidido por Isaac
**Quién ve las cámaras y los puntos ciegos:** "Administración, supervisor y monitoreo". El guarda y el cliente no las ven; las ponen y las mueven el administrador y el supervisor de ese sitio (2026-12-25, tarjeta `cmsg_01TX43QbsF339eUqDUfQV4WuG3QVZqxfQp1Yjd5BtWnBz8`).

## Decidido por Claude
Ninguno cambia lo que suena ni quién responde.
- Un sitio no necesita ningún módulo para marcar sus entradas y cámaras.
- Quien puede cambiar los recorridos de un sitio puede cambiar sus entradas y cámaras.
- El alcance va de 3 a 150 metros y una cámara abre 70 grados. No se pregunta la marca ni el modelo.
- La vista no muestra video ni guarda usuario, clave o dirección de ninguna cámara.

## Fuera de este diseño
- Ver el video en vivo: depende de la marca y lleva claves.
- Lo que ve el cliente en 3D, que decidirá el administrador.
- El contorno del sitio: va enseguida, con su propio diseño.
- Sacar el modelo 3D de `sites.survey`.
