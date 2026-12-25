# Diseño: agregar, mover, editar y quitar recorridos desde el mapa 3D

Isaac, 2026-12-25: "Hay funciónes como agregar, editar o quitar recorridos que no están (…) asignación de recorrido con foto o QR, que los QR agregadaos en el mapa estén en relación con las coordenadas" (`cmsg_01TX43QbsF339eUqDUfQV4WuSu9VjnC65kWUba75MJ1uE4`). Un día antes: "generan las coordenadas y QR de una vez al editar el sitio, sería más fácil desde este plano" (`cmsg_01TX43QbsF339eUqDUfQV4Wu8XZKkPjPiBKJeVK2ES4Dv9`).

Solo en la vista de prueba (web y APK), sobre staging. Las pantallas de la app real no cambian. Cámaras y puntos calientes y fríos van después, cada uno con su diseño. Se apoya en `vista-ver-su-ronda.md` (PR 255), que se publica antes.

## Causa raíz
La vista nació solo para mirar, así que no puede guardar nada: esa es la función que falta. Al querer guardar un punto puesto con el dedo salen además tres huecos de la base, que ya existen:
- **Crear un punto con su lugar son dos llamadas** (`public.save_patrol_points` y después `public.patrol_point_locate`). Si la segunda falla, queda un punto sin lugar y nadie se entera.
- **Un punto nuevo no trae su propio id.** Si la respuesta se pierde y se vuelve a guardar, sale repetido.
- **Un solo lugar por punto, el del GPS.** La base mide contra él si el guarda estuvo ahí (30 m) y, si queda lejos, la lectura no cuenta y se abre una alerta. Un dedo sobre el mapa se equivoca por varios metros: guardarlo ahí haría que el sistema acuse a quien sí llegó.

Y uno de la vista: la línea del recorrido viene dibujada de antes dentro del modelo del sitio, con los puntos de ese día. Al mover un punto, seguiría pasando por el lugar viejo.

## Función dueña de la regla
- Crear, cambiar, ordenar y quitar puntos, con su lugar en el mapa: `public.save_patrol_points` (ya existe; se amplía)
- Confirmar con el GPS el lugar de un punto: `public.patrol_point_locate` (ya existe; solo cambia a quién le pregunta la distancia)
- Hasta qué distancia del sitio puede quedar un punto: `private.patrol_check_place`
- Dónde se dibuja un punto y si ya está confirmado: `private.patrol_point_spot`
- Contra qué se mide una lectura, y si cuenta: `private.patrol_record` (ya existe, no se toca)
- Foto o QR, encender y apagar, y si va por puesto: `public.save_patrol_settings` (ya existe, no se toca)
- Quién puede editar los recorridos de un sitio: `private.photo_manages_site` (ya existe, no se toca)
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`
- Por dónde va la línea entre dos puntos: `lib/vista/vista_camino.dart`

## Cómo decide
**El lugar del mapa y el del GPS se guardan aparte.** `patrol_points` gana `map_lat` y `map_lng`. `lat` y `lng` siguen siendo solo lo que confirmó un teléfono parado en el punto.

| El punto | Dónde se dibuja | Contra qué se mide al guarda |
|---|---|---|
| Puesto en el mapa, sin confirmar | Donde se puso | El radio del sitio, como hoy cualquier punto sin lugar marcado |
| Confirmado con GPS | Donde dio el GPS | Ese punto, con su radio (30 m) |
| Confirmado y después movido en el mapa | En el lugar nuevo | El radio del sitio, hasta que se confirme otra vez |

Así `private.patrol_record` no cambia ni una línea y ningún guarda queda "fuera del punto" por un dedo. Se confirma con lo que ya existe: "Marcar el lugar", en Rondas, en la ficha del sitio de la app.

**El QR no depende del lugar.** El código nace con el punto y no cambia al moverlo, renombrarlo ni cambiarlo de orden: el pegado en la pared sigue sirviendo.

**Un solo envío.** Nada se guarda mientras se edita: agregar, mover, cambiar de orden, renombrar y quitar se ven en el mapa, y **Guardar** los manda juntos. O entra todo o no entra nada.
- Cada punto nuevo lleva el id que le puso la vista. Guardar dos veces no lo repite. Un id que ya es de otro sitio se rechaza.
- Va siempre la lista completa de los puntos activos del sitio, con los del puesto editado en su lugar. Mandar solo los del puesto les daría los mismos números de orden que a los demás, y en un sitio con una sola ronda se mezclarían.
- Los datos que la vista no cambió (instrucciones, puesto) van como llegaron. Un lugar solo se manda si el punto es nuevo o se movió.

**Dos personas a la vez.** `public.patrol_editor` entrega una marca de cómo estaban los puntos, y `public.save_patrol_points` la recibe de vuelta en `p_seen`. Si ya no es la misma, no guarda y lo dice. La comparación y la escritura van dentro de un turno por sitio (`pg_advisory_xact_lock`), también con la lista vacía. La app de siempre no manda la marca y sigue como hoy: manda lo último.
- Si lo guardado llegó pero la respuesta se perdió, al reintentar la marca ya no coincide. La vista vuelve a leer: si lo que hay es lo suyo, dice "Guardado".

**Quitar es apagar.** `active = false`: su historia queda. Los quitados salen en una lista aparte, con "Volver a poner".

**Foto o QR se elige por sitio,** como dice el contrato de rondas (R7b; mezclar los dos en un sitio no se permite). Lo mismo encender, apagar y si el recorrido es por puesto o uno solo. Los tres los guarda `public.save_patrol_settings`, que cancela sin alerta la ronda en curso cuando cambia el método o el modo: la vista lo pregunta antes. Los horarios se siguen cambiando en la app.

**La línea** se calcula con los puntos que hay: por las calles del modelo; en un sitio sin calles, rodeando los edificios; sin modelo, recta. De ahí salen también los metros y los minutos caminando. La misma cuenta sirve para el recorrido del puesto y para "Ver su ronda".

**Qué puede escribir la vista.** `solo_mirar.dart` agrega tres renglones exactos: `patrol_editor` (lee), `save_patrol_points` y `save_patrol_settings` (escriben). Nada más. El servidor sigue fijo en staging. El código del QR solo llega por `patrol_editor`, a quien puede editar, y solo se usa para dibujarlo.

## Qué se borra
- En `public.patrol_point_locate`: su cuenta de la distancia al sitio, que pasa a `private.patrol_check_place`.
- En `lib/vista/vista_modelo.dart`: los puntos y el camino guardados dentro del modelo (`recorridos.puntos`, `recorridos.camino`), que eran una segunda versión del recorrido. Queda `ruta`, que solo sirve para calcular qué parte vigilan las cámaras.
- En `vista_web/modelo.js`: `entre`, que buscaba el tramo dentro de ese camino.

## Qué más cambia
- `public.patrol_points`: columnas `map_lat` y `map_lng`, las dos o ninguna.
- `public.save_patrol_points`: se borra la de dos parámetros y se crea con un tercero opcional, `p_seen`. Quien la llama con dos, como la app de hoy, no nota nada. Acepta `map_lat` y `map_lng` en cada punto; con ellos, si estaba confirmado, deja de estarlo. A `audit_log` va cuántos se crearon, movieron y quitaron, sin coordenadas.
- `public.patrol_editor`: función nueva, solo lectura, solo con sesión. Pregunta primero a `private.photo_manages_site`. Devuelve los ajustes de `public.patrol_status`, todos los puntos (también los quitados) con su código, su lugar y si está confirmado, y la marca.
- `public.site_rounds`: el lugar de cada punto sale de `private.patrol_point_spot`. Sigue sin entregar el código.
- `supabase/staging/demo-viva.sql`: el guarda inventado lee en el lugar que diga `private.patrol_point_spot`, y con foto o QR según el sitio. Los recorridos cambiados a mano ya se respetan.
- `lib/vista/vista_recorridos.dart` (nuevo): el panel. `lib/vista/vista_borrador.dart` (nuevo): lo que se lleva cambiado, el orden y qué se manda. `lib/vista/vista_estado.dart`, `lib/vista/vista_datos.dart`, `lib/vista/vista_mapa.dart`, `lib/vista/vista_persona.dart`, `lib/vista/vista_sitios.dart` y `lib/vista/vista_pantalla.dart` lo conectan.
- `vista_web/mapa.js`: editando, tocar el suelo pone un punto y arrastrar un número lo mueve; el resto de los gestos sigue igual. Devuelve metros desde el pin del sitio; la coordenada la calcula la vista, con la cuenta inversa de la que ya usa para dibujar.
- `supabase/tests/una_regla_un_dueno.sql`: falla si alguien más escribe `map_lat` o `map_lng`, si `public.site_rounds` o `public.patrol_editor` deciden el lugar por su cuenta, o si la distancia al sitio se vuelve a escribir en otro lado.
- Documentos: `docs/disenos/vista-de-prueba.md` (lo que puede salir y la franja), `docs/disenos/vista-sitios-modelados.md` (el modelo sin recorridos), `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`.

La migración llega también a la base real. Ahí no cambia nada de lo que se ve: las columnas quedan vacías hasta que una pantalla las use.

## Cómo se ve
Igual que en el artefacto. En la ficha del guarda, bajo el recorrido de su puesto: **Cambiar el recorrido** o **Crear su recorrido**. En la ficha del sitio: **Editar recorridos**. Solo le salen a quien puede.
- Arriba, el puesto que se edita y "Todo el sitio". Con una sola ronda por sitio no hay que escoger puesto.
- **Poner puntos:** cada toque en el mapa agrega "Punto 1", "Punto 2"… En el teléfono la ficha baja para dejar el mapa libre. **Terminar de poner puntos** vuelve a la lista.
- Con un punto elegido: su número, su nombre, qué revisar ahí, su coordenada, su QR en grande, **Pasa antes**, **Pasa después** y **Quitar**. Se mueve arrastrándolo.
- **Cómo se marca cada punto:** Foto o QR. **Rondas:** encendidas o apagadas, con su horario. **Un recorrido por puesto:** sí o no.
- **Ver los QR para imprimir:** todos los del recorrido. En la web, además, Imprimir. En el APK, uno por uno en pantalla: ahí no se puede imprimir y se dice.
- **Guardar**, y **Salir sin guardar**. El botón atrás del teléfono pregunta si hay cambios.

La actualización de cada minuto no toca lo que se está editando.

## Mensajes
Iguales para administrador, supervisor de ese sitio y súper admin. Monitoreo, y el supervisor en un sitio que no es suyo, no ven los botones. El guarda no ve nada nuevo: su lista de puntos llega como siempre.

| Cuándo | Qué se lee |
|---|---|
| La franja de arriba, siempre | "Vista de prueba: no suena. Si hay una emergencia, use la app de siempre." |
| Al abrir | "El recorrido es del puesto. Si cambia el guarda, el nuevo lo recibe igual." Con una sola ronda: "Este sitio tiene una sola ronda con los puntos de todos los puestos." |
| Sin puntos | "Este puesto no tiene recorrido." y "Toque en el mapa el primer punto." |
| Poniendo puntos | "Toque el lugar del siguiente punto." |
| Punto sin confirmar | "Sin confirmar. Al pegar el QR, párese ahí y toque Marcar el lugar, en Rondas de la app. Mientras tanto solo se comprueba que el guarda esté dentro del sitio." Con foto: "Sin confirmar. Párese ahí y toque Marcar el lugar…" |
| Punto confirmado | "Confirmado con GPS. Se acepta a 30 m o menos." |
| Se mueve uno confirmado | "Lo movió: hay que volver a confirmarlo parado ahí. El QR sigue siendo el mismo." |
| Se quita uno | "Se quita del recorrido al guardar. Su historial queda, y su QR deja de aceptarse." Con Deshacer |
| Quita el último, con las rondas encendidas | "Sin puntos nadie tendrá que hacer ronda aquí." |
| Hay una ronda en curso ahí | "Hay una ronda en curso. Lo que guarde le toca ya a quien la está haciendo." |
| Cambia entre foto y QR, o el modo por puesto, con las rondas encendidas | "La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio." Cambiar o Cancelar |
| Pasa a foto | "El guarda toma una foto en cada punto. No hay nada que imprimir." |
| Pasa a QR | "Imprima y pegue un QR en cada punto. Hasta entonces nadie podrá marcarlos." |
| Rondas apagadas | "Las rondas de este sitio están apagadas: nadie tiene que hacer el recorrido." Encender |
| Encender sin haber elegido | "Elija primero cómo se marca cada punto: foto o QR." |
| Encender sin puntos guardados | "Ponga y guarde al menos un punto antes de encender las rondas." |
| Guardado | "Guardado. 5 puntos en Fase 1." |
| No contestó la base | "No se guardó: la base de pruebas no respondió. Sus cambios siguen aquí; toque Guardar otra vez." |
| Otra persona cambió los puntos | "Otra persona cambió este recorrido mientras usted editaba. No se guardó lo suyo, para no borrar lo de ella." Ver lo nuevo |
| Le quitaron el permiso | "Ya no tiene permiso para editar los recorridos de este sitio. Si debe hacerlo, pídaselo al administrador." |
| Nombre de menos de 2 letras | "Póngale un nombre de 2 letras o más, para que el guarda sepa cuál es." |
| Punto muy lejos | "Ese lugar queda a 2,400 m del sitio. Póngalo más cerca." |
| Llega a 60 puntos | "Un sitio puede tener hasta 60 puntos." |
| El sitio no tiene ubicación | "Este sitio no tiene ubicación guardada, y sin ella un punto no tiene coordenada. Póngala en la ficha del sitio de la app." Sin Poner puntos |
| La empresa no tiene el módulo | "Esta empresa no tiene el módulo Rondas." Al súper admin: "Se enciende en Súper admin, en los módulos de la empresa." Al administrador: "Pídalo a SaaS-DAG." Al supervisor: "Pídaselo al administrador." |
| Sale con cambios | "Tiene cambios sin guardar." Seguir editando o Salir sin guardar |
| QR en el APK | "Para imprimirlos, abra la vista en una computadora." |

## Orden de publicación
La vista puede salir unos minutos antes que la migración en staging. En ese rato editar dice "No se pudo abrir el recorrido", con Reintentar, y se arregla solo. No hace falta APK nuevo de la app real; el de la vista se actualiza solo.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| E1 | Punto nuevo con su lugar: queda con su id, su código, `map_lat`/`map_lng`, sin `lat`, y sin confirmar | `supabase/tests/vista_editar_recorridos.sql` |
| E2 | El mismo envío dos veces: un solo punto, con el mismo código | `supabase/tests/vista_editar_recorridos.sql` |
| E3 | Un id que es de otro sitio, de la misma empresa o de otra: se rechaza y ninguno cambia | `supabase/tests/vista_editar_recorridos.sql` |
| E4 | Uno de la lista está mal (nombre, puesto ajeno, muy lejos, una sola coordenada): no se guarda ninguno | `supabase/tests/vista_editar_recorridos.sql` |
| E5 | Mover uno confirmado: deja de estarlo y el código no cambia. Cambiarle el nombre o el orden: sigue confirmado | `supabase/tests/vista_editar_recorridos.sql` |
| E6 | Lectura a 60 m de un punto sin confirmar, dentro del sitio: cuenta y no abre alerta. El mismo punto ya confirmado: no cuenta | `supabase/tests/vista_editar_recorridos.sql` |
| E7 | La marca ya no es la misma (otro guardó, renombró, confirmó o quitó): no guarda. También si los dos empezaron con la lista vacía | `supabase/tests/vista_editar_recorridos.sql` |
| E8 | Dos que guardan en el mismo instante: entra uno solo, y el otro lo sabe | `supabase/tests/dos_conexiones/editar_recorrido.sh` |
| E9 | La llamada de la app de siempre (dos parámetros, sin id en los nuevos, sin lugar): igual que hoy, y no toca el lugar | `supabase/tests/vista_editar_recorridos.sql`, `supabase/tests/rondas_contrato.sql` |
| E10 | Administrador de la empresa, supervisor del sitio y súper admin editan. Monitoreo, supervisor de otro sitio (también si cubre monitoreo), guarda, cliente, residente, otra empresa y sin sesión: no leen `patrol_editor` ni guardan | `supabase/tests/vista_editar_recorridos.sql` |
| E11 | `site_rounds` da el lugar del mapa, y el del GPS cuando lo hay; nunca el código, a ningún rol | `supabase/tests/vista_editar_recorridos.sql` |
| E12 | Quitar uno: sale de la ronda siguiente, su QR ya no se acepta y sus lecturas siguen. Volver a ponerlo: mismo código | `supabase/tests/vista_editar_recorridos.sql` |
| E13 | Módulo apagado: no guarda y lo dice | `supabase/tests/vista_editar_recorridos.sql` |
| E14 | Queda en `audit_log` cuántos se crearon, movieron y quitaron, sin coordenadas | `supabase/tests/vista_editar_recorridos.sql` |
| E15 | Una sola dueña para cada regla nueva | `supabase/tests/una_regla_un_dueno.sql` |
| E16 | Demo: el guarda inventado lee un punto sin confirmar en su lugar, y con foto si el sitio va con foto. Una vuelta del reloj no deshace lo editado | `supabase/tests/demo_viva.sql` |
| E17 | Las tres peticiones nuevas salen; cualquier otra que escriba, `patrol_point_locate` y `patrol_regenerate_code` se cortan | `test/vista/solo_mirar_test.dart` |
| E18 | El borrador: agregar, mover, ordenar, renombrar, quitar, deshacer y volver a poner; se manda la lista entera en su orden, el lugar solo de los nuevos y movidos, y las instrucciones como estaban | `test/vista/vista_borrador_test.dart` |
| E19 | De metros a coordenada y de vuelta da el mismo lugar, con giro y sin él, a menos de 10 cm | `test/vista/vista_borrador_test.dart` |
| E20 | La línea va por las calles, rodea los edificios y, al mover un punto, cambia. Sin modelo, recta. Dos puntos sin camino entre ellos: recta | `test/vista/vista_camino_test.dart` |
| E21 | Pasa un minuto editando: el borrador sigue igual. Cambiar de cuenta o de empresa lo borra | `test/vista/vista_recorridos_test.dart` |
| E22 | Cada mensaje de la tabla, en su momento, con cada rol | `test/vista/vista_recorridos_test.dart` |
| E23 | Falla al guardar: el borrador queda. La respuesta se perdió y ya estaba guardado: dice "Guardado" | `test/vista/vista_recorridos_test.dart` |
| E24 | A monitoreo y al supervisor de otro sitio no les salen los botones | `test/vista/vista_recorridos_test.dart` |
| E25 | En teléfono y PC: poner tres puntos tocando el mapa, arrastrar uno, guardar; lo enviado cae donde se tocó. Mover y acercar el mapa no pone puntos | `e2e/vista.js` |
| E26 | Los QR en pantalla se leen con un lector y dan el código de su punto. Imprimir abre la hoja en la web; en el APK no sale el botón | `e2e/vista.js` |
| E27 | Atrás con cambios sin guardar pregunta; sin cambios, sale | `e2e/vista.js` |

**Al publicar** se mira en Demo, como administrador y como supervisor, en teléfono y PC, al lado del artefacto: poner, mover, quitar, foto y QR, y que monitoreo no vea los botones.

## Decidido por Claude
Ninguno cambia quién puede, a quién le suena ni quién responde.
- El lugar puesto con el dedo se guarda aparte y no se usa para rechazar lecturas hasta confirmarlo con GPS.
- Confirmar con GPS sigue en la app de siempre; la vista no pide la ubicación del teléfono.
- Cambiar el código de un QR y los horarios también siguen en la app.
- Si dos editan a la vez, entra el primero y al otro se le avisa.
- La vista deja de ser solo para mirar en esto y en nada más.

## Fuera de este diseño
- Si se quita un punto ya leído con la ronda abierta, el reloj de rondas (`private.patrol_tick`) puede darla por hecha con otro sin leer. Existe hoy con la app de siempre y va en su propio PR. Aquí se avisa que hay una ronda en curso.
