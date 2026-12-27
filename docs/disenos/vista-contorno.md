# Diseño: dibujar el contorno del sitio

Isaac, 2026-12-25, por voz: "la geocerca puede ser con forma abstracta, o a juro la geocerca tiene que ser circular […] por ser de tan gran magnitud, la geocerca abarcaría mucho más espacio de lo que se necesita" (`cmsg_01TX43QbsF339eUqDUfQV4WuWmBXMD3usWCJoTkfZprPuh`) y "En la vista 3D podemos poner una opción de agregar, editar o modificar la geocerca y poder simplemente dibujar el contorno del proyecto" (`cmsg_01TX43QbsF339eUqDUfQV4WuQQBJPgmYV25tr5nMZv4WEd`).

Esta entrega **solo guarda y muestra** el contorno, en la vista de prueba. La llegada, el latido y las alertas siguen con el círculo de hoy, y la pantalla lo dice. Va después de editar recorridos (PR 259) y de entradas y cámaras (PR 261), porque comparte su manera de editar.

## Causa raíz
Un sitio es, en la base, un punto y un radio (`sites.lat`, `sites.lng`, `sites.radius_m`). No hay dónde guardar otra forma. Para que quepa entero un sitio alargado o en dos bloques, el círculo tiene que ser tan grande que también cuenta como "adentro" la calle y los terrenos vecinos: el guarda puede salirse sin que nadie lo sepa.

Y hoy once funciones de la base miden con ese radio cada una por su lado (`public.record_verification`, `public.shift_cover_arrive`, `private.guard_beat_store` y otras). Por eso el contorno no puede empezar a decidir en este PR: primero hay que juntar esas cuentas en una sola dueña, y eso toca llegada, latido y alertas. Esa dueña ya empezó: `private.site_fix_inside`, que hoy usan `public.record_verification` y `public.shift_cover_arrive`. Cuando el contorno decida, será ella quien le pregunte a `private.outline_has`; no nace una segunda regla de "está en el sitio". Aquí nace la función que contesta "¿está dentro?", y por ahora solo la usa el aviso de antes de guardar.

## Función dueña de la regla
- Dibujar, cambiar, quitar y volver a poner el contorno de un sitio: `public.save_site_outline` (nueva)
- Qué forma sirve como contorno: `private.outline_check` (nueva)
- Si un lugar queda dentro de una forma: `private.outline_has` (nueva; la usará después la llegada, sin repetir la cuenta)
- Quién puede verlo y si cambió desde que alguien lo leyó: `public.site_outline_view` (nueva); pregunta a `private.can_see_rounds`, la de las rondas (ya existe, no se toca)
- Qué lugares quedan fuera de lo que se está dibujando: `public.site_outline_outside` (nueva); busca ella los puntos de ronda y las entradas, y pregunta a `private.outline_has`
- Quién puede cambiarlo: `private.photo_manages_site` (ya existe, no se toca)
- A qué distancia del sitio puede quedar una esquina: `private.patrol_check_place` (nace en el PR 259, no se toca)
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`

## Cómo decide
**Una fila por sitio y una por esquina.** `public.site_outlines`: el sitio, si está activo, quién lo cambió y cuándo. `public.site_outline_corners`: el sitio, el número de la esquina y sus columnas `lat` y `lng`. Van en columnas con esos nombres, y no en una lista, porque así las corre `ci/anonimizar.sql` junto con todo lo del sitio, sin una regla aparte que alguien pueda olvidar. No va en `sites` para que ninguna función que hoy lee el radio pueda tomarlo por error antes de tiempo.

**Nadie lee ni escribe las tablas directo.** Se entra solo por las funciones. Lo ven quienes ven las rondas de ese sitio: administrador, supervisor del sitio, monitoreo (y el supervisor mientras lo cubre) y súper admin. Lo cambian los mismos que cambian los recorridos: administrador, supervisor de ese sitio y súper admin.

**Una sola forma, cerrada y sin cruces.**
- De 3 a 100 esquinas. La última se une sola con la primera.
- Los lados no se cruzan ni se tocan, y no hay dos esquinas en el mismo lugar (menos de 1 metro). Tampoco entra una punta sin ancho (un lado que se devuelve sobre el anterior), una esquina que cae sobre otro lado, ni todas las esquinas en la misma recta. Siempre se dice cuál esquina. Tres esquinas seguidas en línea sí valen: es un lado recto con un punto de más.
- Encierra al menos 100 metros cuadrados.
- Cada esquina nueva o movida, a no más de la distancia que ya se permite para un punto de ronda del sitio. Las que no se tocaron no se vuelven a medir: si alguien corrigió la ubicación del sitio, se puede arreglar una esquina sin rehacerlas todas.
- Un sitio en dos bloques se dibuja en una sola forma que pasa por el puente o la calle que los une. Dos contornos en un sitio, o un hueco adentro, no entran en esta entrega.

La cuenta se hace en metros desde la primera esquina de la propia forma, nunca desde el pin del sitio: la respuesta depende solo de la forma y del lugar, y no cambia si alguien mueve el pin. A esas distancias la curva de la tierra mueve menos de un metro.

**Sobre la línea es a 10 centímetros o menos de un lado, y cuenta como dentro.** Sin esa medida, en un lado inclinado los decimales decidirían por azar. No es el margen del GPS: ese va en el PR que haga decidir al contorno. Se hace con SQL propio, sin instalar nada en la base real.

**Lo que queda fuera se avisa, no se prohíbe.** Al tocar Guardar, la vista manda la forma y la base contesta qué queda fuera. Los puntos de ronda, las entradas, las cámaras y el pin del sitio los busca la base en ese momento, así que no depende de lo que la pantalla alcanzó a cargar ni de hace cuánto. La pantalla manda solo el lugar de los puestos, que vive en el modelo 3D. Si el sitio no tiene modelo, o le falta algún puesto, lo dice: no afirma que quedaron dentro. Se guarda si la persona insiste: puede haber un punto de ronda afuera a propósito. La pantalla marca en rojo los que quedan fuera.

**Dos personas a la vez**, igual que en los recorridos: se manda lo que se leyó, y si otra persona guardó mientras tanto no se guarda nada y se dice (`RP001`). Un contorno no se junta con otro: se escoge el propio o el de la otra persona. Repetir un envío que ya entró contesta que sí y no cambia ni anota nada. El candado es uno solo por sitio, el mismo que toma `public.save_patrol_points`, y va antes de tocar cualquier fila.

**Un envío sin respuesta queda en duda**, con la regla y el código del borrador de los recorridos: Guardar sigue a la vista, salir pregunta, y lo que la persona deshace o quita después se deshace o se quita también en la base.

**Quitar es apagar.** La forma queda guardada y se puede volver a poner. Al volver a ponerla se revisa otra vez qué queda fuera, con lo que haya hoy en la base. Si mientras tanto movieron la ubicación del sitio, se lee que esa ubicación queda fuera del contorno, y la persona decide. `audit_log` dice quién lo dibujó, lo cambió o lo quitó y con cuántas esquinas, sin coordenadas.

**El círculo no se esconde nunca.** Mientras la llegada siga con él, un sitio con contorno muestra siempre los dos, se esté editando o no: la línea del contorno, y el círculo punteado con "Este círculo es el que cuenta hoy". La ficha lo dice a todos los que lo ven, también a monitoreo, que nunca edita: ante un guarda fuera de la línea y dentro del círculo no va a sonar nada, y nadie debe esperar que suene. Un sitio sin contorno se ve como ahora.

## Qué se borra
Nada. La cuenta repetida del círculo se borra cuando el contorno decida, en su propio PR.

## Qué más cambia
- `ci/anonimizar-reglas.tsv` y `ci/anonimizar.sql`: las columnas quedan clasificadas. `lat` y `lng` de cada esquina las mueve la regla que ya existe, con la misma distancia que al sitio: todas las esquinas se corren los mismos grados y la forma queda igual, en otro lugar (a lo ancho cambia menos de 3 %, porque un grado mide distinto más al norte o al sur).
- `lib/vista/vista_datos.dart`, `lib/vista/vista_estado.dart`, `lib/vista/vista_sitios.dart`, `lib/vista/vista_mapa.dart`, `vista_web/mapa.js`: lo leen, lo dibujan y lo dejan editar, con la misma maquinaria de borrador y de Guardar de los recorridos y las cámaras.
- `supabase/staging/demo.sql`: el sitio de muestra inventado nace con su contorno, una sola vez: si ya tiene uno, activo o quitado, no lo toca.
- `supabase/tests/una_regla_un_dueno.sql`: falla si alguien más escribe en `public.site_outlines` o `public.site_outline_corners`, si otra función lo entrega, o si alguien más cuenta si un lugar está dentro de una forma.
- `supabase/tests/dos_conexiones/comun/orden_de_candados.py` y `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh`: la puerta nueva, cruzada con todas las demás.
- Documentos: `docs/disenos/vista-de-prueba.md` y `docs/mapa-de-pantallas.md`.

La migración llega también a la base real: dos tablas vacías y funciones que ninguna pantalla de allá usa. No cambia lo que suena, a quién, ni quién puede iniciar turno.

## Cómo se ve
En la ficha del sitio, junto a **Editar recorridos** y **Entradas y cámaras**: **Contorno del sitio**. Al abrirlo, el mapa se pone visto desde arriba y con el norte arriba, y al salir vuelve a como estaba. Sirve igual en un sitio con modelo 3D y en uno sin él.
- Se toca cada esquina del terreno, en orden. Al tocar otra vez la primera, o **Cerrar**, queda la forma, con su relleno claro.
- Cerrada, cada esquina se arrastra. En la mitad de cada lado hay un punto más pequeño: al arrastrarlo nace una esquina ahí. Con una elegida: **Quitar esquina**.
- **Deshacer** devuelve lo último, hasta como estaba al entrar.
- Mover, acercar y girar el mapa funciona igual mientras se dibuja, y no pone esquinas.
- En el teléfono las esquinas se agarran en 44 px y la ficha baja al arrastrar. Para quien no puede arrastrar: con una esquina elegida, cuatro botones la mueven 1 metro.
- La ficha dice cuánto encierra ("23.4 hectáreas", o metros cuadrados si es menos de una) y el largo de la orilla.

## Mensajes
Iguales para administrador, supervisor de ese sitio y súper admin. Monitoreo lo ve y no lo edita. El guarda, el cliente y el residente no ven nada nuevo.

| Cuándo | Qué se lee |
|---|---|
| En la ficha del sitio, a todos los que lo ven, monitoreo también | "Contorno: solo de referencia. La llegada y las alertas usan el círculo de 100 m." (con el radio de ese sitio) |
| Al editarlo, siempre | "Por ahora solo se ve. La llegada y las alertas siguen usando el círculo de 100 m." (con el radio de ese sitio) |
| Sin contorno | "Toque en el mapa la primera esquina del terreno." |
| Con una o dos esquinas | "Toque la siguiente esquina." |
| Con tres o más, sin cerrar | "Siga por la orilla. Para terminar, toque la primera esquina o Cerrar." |
| Cerrado | "Arrastre una esquina para moverla. Arrastre el punto de en medio para agregar otra." |
| Los lados se cruzan | "La línea se cruza. Mueva la esquina marcada en rojo." No deja guardar |
| Muy pequeño | "Es muy pequeño para ser un sitio. Aléjelo o agregue esquinas." |
| Esquina repetida | "Hay dos esquinas en el mismo lugar. Quite una." |
| Con 100 esquinas | "Ya tiene 100 esquinas, que es el máximo. Quite una para agregar otra." |
| Una punta sin ancho, o una esquina sobre otro lado | "La esquina 4 cae sobre otro lado. Muévala o quítela." No deja guardar |
| Todas en la misma recta | "Las esquinas están en línea recta y no encierran nada. Mueva la esquina 3." No deja guardar |
| Esquina muy lejos | El mismo de los recorridos: "Ese lugar queda a 3,200 m del sitio. Póngalo más cerca." |
| Algo queda fuera | "Quedan fuera del contorno: Garita y 2 puntos de ronda." **Guardar así** o **Corregir** |
| Faltan lugares de puestos | "No se revisaron los puestos: su lugar no está marcado en este sitio. Mire que queden adentro." Si faltan solo algunos, con sus nombres. **Guardar así** o **Corregir** |
| El pin del sitio queda fuera | "La ubicación del sitio queda fuera del contorno. Desde ahí se mide la llegada. Corríjala en la ficha del sitio." **Guardar así** o **Corregir** |
| No se pudo revisar qué queda fuera | "No se pudo revisar qué queda fuera. No se guardó nada." **Reintentar** |
| Quitar el contorno | "El sitio vuelve a verse con su círculo. Puede volver a ponerlo cuando quiera." **Quitar** o **Cancelar** |
| Uno quitado antes | "Este sitio tuvo un contorno." **Volver a ponerlo** |
| Otra persona lo cambió | "Otra persona cambió el contorno mientras usted editaba. No se guardó nada." **Usar el mío** o **Usar el nuevo** |
| Guardado | "Contorno guardado." |
| Sitio sin ubicación, sin permiso, no se sabe si se guardó, sale sin confirmarlo, guardó y no pudo volver a leer, sale con cambios | Los mismos de los recorridos |
| No cargó | "No se pudo leer el contorno." **Reintentar**. Nunca "no tiene" |

## Orden de publicación
Migración, Demo y vista van en la misma publicación, en ese orden. Una vista vieja abierta no lo muestra hasta que se recargue. La app real no cambia.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C301 | Guardar una forma: quedan sus esquinas en orden, activa, con quién y cuándo | `supabase/tests/vista_contorno.sql` |
| C302 | El mismo envío dos veces: contesta que sí, no cambia ni anota nada | `supabase/tests/vista_contorno.sql` |
| C303 | Sí entra un lado recto con una esquina de más. No entra: menos de 3 o más de 100, lados que se cruzan o se tocan, dos esquinas juntas, una punta sin ancho, una esquina sobre otro lado, todas en la misma recta, menos de 100 m², muy lejos, coordenada mala o a medias, sitio sin ubicación. Dice cuál esquina y no guarda nada | `supabase/tests/vista_contorno.sql` |
| C304 | Dentro o fuera: forma con entrante (el hueco de una L está fuera aunque esté dentro del círculo), sobre un lado recto y sobre uno inclinado (a 5 cm hacia afuera está dentro; a 20 cm, fuera), en una esquina, a la altura exacta de una esquina, y da igual hacia qué lado se dibujó. Mover el pin del sitio no cambia ninguna respuesta | `supabase/tests/vista_contorno.sql` |
| C305 | Dice qué queda fuera. Los puntos de ronda, las entradas, las cámaras y el pin los encuentra aunque nadie los mande, también uno agregado hace un instante por otra persona. Los quitados no cuentan. De los puestos contesta por los que le mandan | `supabase/tests/vista_contorno.sql` |
| C306 | Administrador, supervisor del sitio y súper admin ven y cambian. Monitoreo y quien lo cubre, solo ven. Guarda, cliente, residente, supervisor de otro sitio y otra empresa: nada, ni por las funciones ni leyendo la tabla. Sin sesión, nada | `supabase/tests/vista_contorno.sql` |
| C307 | Quitar es apagar: la forma sigue en la base y se vuelve a poner igual. Si movieron la ubicación del sitio, se puede volver a poner y dice que esa ubicación queda fuera. Con el sitio movido, corregir una esquina entra; ponerla muy lejos, no | `supabase/tests/vista_contorno.sql` |
| C308 | Otra persona lo cambió o lo quitó: no se guarda nada y se dice | `supabase/tests/vista_contorno.sql` |
| C309 | Dos guardan en el mismo instante, o uno guarda mientras otro cambia la ficha del sitio: entra uno, el otro lo sabe y ninguno espera sin fin. Igual cruzado con guardar recorridos, marcas y las demás puertas | `supabase/tests/dos_conexiones/editar_contorno.sh`, `supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh` |
| C310 | `audit_log` dice quién y con cuántas esquinas, sin coordenadas | `supabase/tests/vista_contorno.sql` |
| C311 | **Con contorno guardado, nada más cambia:** iniciar turno, marcar llegada, punto de ronda y la salida del perímetro que mide el latido dan lo mismo que sin él, dentro del círculo y fuera del contorno, y al revés | `supabase/tests/vista_contorno.sql` |
| C312 | Una sola dueña para cada regla nueva, y ninguna función de llegada, latido o alerta lee el contorno | `supabase/tests/una_regla_un_dueno.sql` |
| C313 | Demo: el contorno nace una vez; una segunda vuelta no deshace lo editado ni revive lo quitado | `supabase/tests/demo_staging.sql` |
| C314 | Las tres peticiones nuevas salen; leer o escribir la tabla directo se corta | `test/vista/solo_mirar_test.dart` |
| C315 | El borrador: poner, cerrar, mover, agregar en un lado, quitar esquina, deshacer hasta el principio, y escoger el propio o el de otra persona. Los recorridos y las cámaras siguen pasando sus mismas pruebas | `test/vista/vista_contorno_test.dart` |
| C316 | Cada mensaje, en su momento, con cada rol; monitoreo no ve el botón de editar | `test/vista/vista_contorno_test.dart` |
| C317 | En teléfono y PC: tocar cuatro esquinas, cerrar, arrastrar una, agregar otra desde un lado y guardar. Lo guardado cae donde se tocó, con modelo girado y sin modelo | `e2e/vista.js` |
| C318 | Mover y acercar el mapa mientras se dibuja no pone esquinas. Al salir, la vista vuelve a como estaba | `e2e/vista.js` |
| C319 | Un punto que queda fuera se ve en rojo, se dice antes de guardar, y se puede guardar igual | `e2e/vista.js` |
| C320 | Monitoreo, sin editar nada: ve la línea y el círculo punteado, y la ficha le dice que cuenta el círculo, con el radio de ese sitio. También administrador y supervisor | `test/vista/vista_contorno_test.dart`, `e2e/vista.js` |
| C321 | Sitio sin modelo, y modelo al que le falta un puesto: antes de guardar dice que esos puestos no se revisaron | `test/vista/vista_contorno_test.dart` |
| C322 | Entró y se perdió la respuesta, y después la persona toca Guardar otra vez, deshace hasta el principio o quita el contorno: Guardar sigue a la vista, salir pregunta, y al guardar la base queda como la pantalla sin culpar a otra persona. Si otra persona guardó en medio, se dice y no se guarda nada | `test/vista/vista_contorno_test.dart` |
| C323 | Pasa un minuto editando: el dibujo sigue igual. Cambiar de cuenta o de empresa lo borra. Guardó y no pudo volver a leer: lo dice, no deja editar hasta leer, y salir no pregunta | `test/vista/vista_contorno_test.dart` |
| C324 | La copia de staging: ninguna esquina queda en su lugar real, se movieron lo mismo que su sitio, y entre una esquina y otra quedan los mismos grados que antes | `supabase/tests/dos_conexiones/contorno_anonimizado.sh` |

## Decidido por Claude
Ninguno cambia lo que suena ni quién responde.
- **Quién lo ve y quién lo cambia:** los mismos de los recorridos. El guarda y el cliente, no. Es ver algo nuevo: se le muestra a Isaac antes de fusionar.
- Un lugar fuera del contorno se avisa y se puede guardar igual.
- Una sola forma por sitio, de 3 a 100 esquinas.
- Se dibuja solo en la vista de prueba. En la ficha del sitio de la app de siempre no aparece todavía: allá un contorno que no decide nada haría creer que ya cuida la orilla. Entra con el PR que lo hace decidir.

## Fuera de este diseño
- **Que el contorno decida** dentro o fuera en la llegada, el latido y las alertas: PR aparte, después del 226 y del 224, con una sola función dueña, su margen para la falla del GPS, revisión independiente y prueba caminando.
- Un contorno por puesto o por fase, dos contornos en un sitio y huecos adentro.
