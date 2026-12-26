# Diseño: agregar, mover, editar y quitar recorridos desde el mapa 3D

Isaac, 2026-12-25: "Hay funciónes como agregar, editar o quitar recorridos que no están (…) asignación de recorrido con foto o QR, que los QR agregadaos en el mapa estén en relación con las coordenadas" (`cmsg_01TX43QbsF339eUqDUfQV4WuSu9VjnC65kWUba75MJ1uE4`). Un día antes: "generan las coordenadas y QR de una vez al editar el sitio, sería más fácil desde este plano" (`cmsg_01TX43QbsF339eUqDUfQV4Wu8XZKkPjPiBKJeVK2ES4Dv9`).

Solo en la vista de prueba (web y APK), sobre staging. Las pantallas de la app real no cambian. Cámaras y puntos calientes y fríos van después, cada uno con su diseño. Se apoya en `vista-ver-su-ronda.md` (PR 255), que se publica antes.

## Causa raíz
La vista nació solo para mirar, así que no puede guardar nada: esa es la función que falta. Al querer guardar un punto puesto con el dedo salen además tres huecos de la base, que ya existen:
- **Crear un punto con su lugar son dos llamadas** (`public.save_patrol_points` y después `public.patrol_point_locate`). Si la segunda falla, queda un punto sin lugar y nadie se entera.
- **Un punto nuevo no trae su propio id.** Si la respuesta se pierde y se vuelve a guardar, sale repetido.
- **Un solo lugar por punto, el del GPS.** La base mide contra él si el guarda estuvo ahí (30 m) y, si queda lejos, la lectura no cuenta y se abre una alerta. Un dedo sobre el mapa se equivoca por varios metros: guardarlo ahí haría que el sistema acuse a quien sí llegó. Dejarlo sin lugar tampoco sirve: sin él se mide contra el centro del sitio, y en un sitio grande un punto lejano nunca contaría (H2 del contrato).

Y uno más, que hoy casi no se ve porque editar es raro y con el mapa pasa a ser fácil:
- **Una ronda cerrada guarda qué puntos tenía, pero no dónde estaban.** Si después se mueven, "Ver su ronda" dibujaría al guarda donde no estuvo.

Y uno de la vista: la línea del recorrido viene dibujada de antes dentro del modelo del sitio, con los puntos de ese día. Al mover un punto, seguiría pasando por el lugar viejo.

## Función dueña de la regla
- Crear, cambiar, ordenar y quitar puntos, con su lugar en el mapa: `public.save_patrol_points` (ya existe; se amplía)
- Si los puntos de un sitio cambiaron desde que alguien los leyó: `private.patrol_points_mark`
- Confirmar con el GPS el lugar de un punto: `public.patrol_point_locate` (ya existe; solo cambia a quién le pregunta la distancia)
- Hasta qué distancia del sitio puede quedar un punto: `private.patrol_check_place`
- Dónde se dibuja un punto y si ya está confirmado: `private.patrol_point_spot`
- Contra qué se mide una lectura, y si cuenta: `private.patrol_record` (ya existe; cambia para los puntos sin confirmar)
- Cuándo se cancela, se cumple o se vence una ronda abierta: `private.patrol_tick` (ya existe, no se toca)
- Dónde estaba cada punto de una ronda, abierta o cerrada: `private.patrol_round_point_spot`
- Foto o QR, encender y apagar, y si va por puesto: `public.save_patrol_settings` (ya existe, no se toca)
- Quién puede editar los recorridos de un sitio: `private.photo_manages_site` (ya existe, no se toca)
- Qué puede salir de la vista y hacia qué servidor: `lib/vista/solo_mirar.dart`
- Por dónde va la línea entre dos puntos: `lib/vista/vista_camino.dart`

## Cómo decide
**El lugar del mapa y el del GPS se guardan aparte.** `patrol_points` gana `map_lat` y `map_lng`. `lat` y `lng` siguen siendo solo lo que confirmó un teléfono parado en el punto.

| El punto | Dónde se dibuja | Contra qué se mide al guarda |
|---|---|---|
| Puesto en el mapa, sin confirmar | Donde se puso | A lo más cercano entre el centro del sitio y ese lugar, con el radio del sitio |
| Confirmado con GPS | Donde dio el GPS | Ese punto, con su radio (30 m), como hoy |
| Confirmado y después movido en el mapa | En el lugar nuevo | Como uno sin confirmar, hasta que se confirme otra vez |
| Sin ningún lugar (los de siempre) | No se dibuja, y se dice | El centro del sitio, con su radio, como hoy |

La cuenta la hace `private.patrol_record` y nadie más. Para un punto sin confirmar nunca es más estricta que la de hoy: quien leyó en el punto cuenta, aunque quede a 300 m del centro y el dedo se haya equivocado por varios metros. A cambio prueba menos, y por eso la pantalla insiste en confirmarlo. El teléfono del guarda no cambia: solo avisa "está lejos" con los confirmados.

Se confirma con lo que ya existe: "Marcar el lugar", en Rondas, en la ficha del sitio. Como los puntos de la vista están en la base de pruebas, se hace en la **app de pruebas** (`saas-dag-staging.pages.dev`), no en la de siempre.

**El QR no depende del lugar.** El código nace con el punto y no cambia al moverlo, renombrarlo ni cambiarlo de orden: el pegado en la pared sigue sirviendo.

**Un solo envío.** Nada se guarda mientras se edita: agregar, mover, cambiar de orden, renombrar y quitar se ven en el mapa, y **Guardar** los manda juntos. O entra todo o no entra nada.
- Cada punto nuevo lleva el id que le puso la vista. Guardar dos veces no lo repite. Un id que ya es de otro sitio, o que viene dos veces, se rechaza.
- Va siempre la lista completa de los puntos activos del sitio, con los del puesto editado en su lugar. Mandar solo los del puesto les daría los mismos números de orden que a los demás, y en un sitio con una sola ronda se mezclarían.
- Los datos que la vista no cambió (instrucciones, puesto) van como llegaron. Un lugar solo se manda si el punto es nuevo o se movió.

- El tope de 60 es de puntos activos **después** de guardar. Con 60, cambiar uno por otro se puede.
- Foto o QR, encender, y un recorrido por puesto **no** esperan a Guardar: se guardan al confirmarlos, cada uno solo, y a `public.save_patrol_settings` le llega únicamente el dato que cambió.

**Dos personas a la vez.** `private.patrol_points_mark` resume todos los puntos del sitio, activos y quitados: id, código, nombre, instrucciones, puesto, orden, si está activo, lugar del mapa, lugar del GPS y radio. `public.patrol_editor` entrega esa marca y `public.save_patrol_points` la recibe de vuelta en `p_seen`.
1. Guardar toma un turno por sitio (`pg_advisory_xact_lock`), después los puestos del sitio y después sus puntos. En ese orden, que es el mismo de quien quita un puesto, para que ninguno se quede esperando al otro sin fin.
2. Calcula la marca, guarda, y la vuelve a calcular.
3. Si la de antes no es la que trajo la persona **y** lo enviado cambió algo, se deshace todo y dice que otra persona lo cambió. Si no cambió nada es que ya estaba guardado: contesta que sí, sin anotar nada en `audit_log`.

Con el paso 3, un envío repetido, o uno cuya respuesta se perdió, termina en "Guardado" sin que la vista tenga que adivinar cómo recortó la base los textos.
- **Después de guardar, la vista vuelve a pedir `public.patrol_editor`** y sigue desde ahí, con la marca nueva: el segundo Guardar no choca con el primero. Si guardó y esa lectura falla, dice "Guardado" y no deja seguir editando hasta volver a leer.
- **Los otros tres que escriben puntos** (`public.patrol_point_locate`, `public.patrol_regenerate_code` y `private.trg_site_post_deactivate`) no toman el turno: tocan la fila, y Guardar ya las tiene tomadas. El que llega durante un Guardar espera y se aplica encima, sobre lo recién guardado. El que llegó antes cambia la marca, y Guardar lo dice. Quitar un puesto mientras alguien le pone un punto: Guardar espera, ve el puesto quitado y lo rechaza.
- La app de siempre no manda la marca y sigue como hoy: manda lo último.

**Un envío sin respuesta queda en duda, y lo sabe el borrador.** Que la base no conteste no dice si guardó. `Borrador` recuerda cada envío desde que sale hasta que la base contesta:
- Mientras haya uno en duda, **Guardar** sigue a la vista y salir pregunta, aunque lo escrito sea igual a lo que había al abrir: lo mandado puede estar ya en la base.
- El siguiente Guardar primero lee, y contesta dos preguntas distintas:
  1. **¿Lo que hay es uno de sus propios envíos, cualquiera de los que siguen en duda?** Se sabe comparándolo entero, también una lista vacía. Entonces nadie más tocó nada y no hay nada que juntar: vale completo lo que la persona tiene en pantalla, con su orden. De la base se toma solo lo que pone ella: el código del QR, y si el punto está confirmado con GPS mientras siga en ese lugar. Lo que está activo allá y la persona ya no tiene, se quita. Así, lo que deshizo después de mandarlo se deshace también en la base, y da igual cuál de los envíos entró.
  2. **¿Hay algo más?** Es que otra persona guardó, y se dice. Solo ahí se junta dato por dato, si la persona lo escoge.
- Un envío en duda puede entrar tarde, mientras viaja el siguiente. Antes de decir que fue otra persona, se vuelve a mirar una vez si era suyo.
- Si la base contesta que no, ese envío no entró y deja de estar en duda.

**Lo suyo no se pierde.** Cuando otra persona cambió algo, la vista lee lo nuevo y deja escoger:
- **Poner lo mío sobre lo nuevo:** los datos que la persona cambió quedan como ella los puso, y lo demás como lo dejó la otra. Lo que ella agregó se agrega; lo que quitó, se quita. Un punto que la otra quitó queda quitado. Si ella cambió el orden, vale el suyo y lo nuevo de la otra va al final. No se guarda solo: lo ve en el mapa y toca Guardar.
- **Descartar lo mío:** pide confirmar.

**Una ronda conserva sus lugares.** El disparador que al cerrarse anota sus puntos (`private.trg_patrol_round_points`) anota también dónde estaba cada uno, en `patrol_rounds.point_spots`. `private.patrol_round_point_spot` contesta con lo anotado, o con el lugar de hoy si sigue abierta. De una cerrada antes de este cambio no se sabe: usa el de hoy, y si el punto se movió después, la ficha lo dice.

**Una ronda abierta que se queda sin puntos sigue como hoy:** al vencer sale "Ronda no hecha" con su alerta. Cancelarla en silencio serviría para tapar una ronda que nadie hizo quitándole los puntos. La vista lo avisa antes de guardar.

**Quitar es apagar.** `active = false`: su historia queda. Los quitados salen en una lista aparte, con "Volver a poner".

**Foto o QR se elige por sitio,** como dice el contrato de rondas (R7b; mezclar los dos en un sitio no se permite). Lo mismo encender, apagar y si el recorrido es por puesto o uno solo. Los tres los guarda `public.save_patrol_settings`, que cancela sin alerta la ronda en curso cuando cambia el método o el modo: la vista lo pregunta antes. Los horarios se siguen cambiando en Rondas, en la app de pruebas.

**La línea** se calcula con los puntos que hay: por las calles del modelo; en un sitio sin calles, rodeando los edificios; sin modelo, recta. De ahí salen también los metros y los minutos caminando. La misma cuenta sirve para el recorrido del puesto y para "Ver su ronda".

**Los QR de aquí son de prueba.** Un código creado en staging no existe en la base real: pegado en un sitio de verdad, el guarda no podría marcarlo. Lo dicen la pantalla y la hoja impresa.

**Qué puede escribir la vista.** `solo_mirar.dart` agrega tres renglones exactos: `patrol_editor` (lee), `save_patrol_points` y `save_patrol_settings` (escriben). Nada más. El servidor sigue fijo en staging. El código del QR solo llega por `patrol_editor`, a quien puede editar, y solo se usa para dibujarlo.

## Qué se borra
- En `public.patrol_point_locate`: su cuenta de la distancia al sitio, que pasa a `private.patrol_check_place`.
- En `lib/vista/vista_modelo.dart`: los puntos y el camino guardados dentro del modelo (`recorridos.puntos`, `recorridos.camino`), que eran una segunda versión del recorrido. Queda `ruta`, que solo sirve para calcular qué parte vigilan las cámaras; en un modelo sin `ruta` se sigue usando su `camino` para eso y para nada más. Los modelos ya cargados se abren igual, sin volver a cargarlos.
- En `vista_web/modelo.js`: `entre`, que buscaba el tramo dentro de ese camino.

## Qué más cambia
- `public.patrol_points`: columnas `map_lat`, `map_lng` (las dos o ninguna) y `map_at`, cuándo se puso ahí.
- `public.patrol_rounds`: columna `point_spots`, y `private.trg_patrol_round_points`, que la escribe.
- `public.save_patrol_points`: se borra la de dos parámetros y se crea con un tercero opcional, `p_seen`. Se le vuelven a dar los permisos de hoy: solo con sesión. Quien la llama con dos, como la app de hoy, no nota nada. Acepta `map_lat` y `map_lng` en cada punto; con ellos, si estaba confirmado, deja de estarlo. A `audit_log` va cuántos se crearon, movieron y quitaron, sin coordenadas.
- `public.patrol_editor`: función nueva, solo lectura, solo con sesión. Pregunta primero a `private.photo_manages_site`. Devuelve los ajustes de `public.patrol_status`, todos los puntos (también los quitados) con su código, su lugar y si está confirmado, y la marca.
- `public.site_rounds`: el lugar de los puntos del sitio sale de `private.patrol_point_spot`, y el de los de una ronda, de `private.patrol_round_point_spot`, con un dato que dice si el punto se movió después de una ronda que no anotó sus lugares. Sigue sin entregar el código.
- `supabase/staging/demo-viva.sql`: el guarda inventado lee en el lugar que diga `private.patrol_point_spot`, y con foto o QR según el sitio. Los recorridos cambiados a mano ya se respetan.
- `lib/vista/vista_recorridos.dart` (nuevo): el panel. `lib/vista/vista_borrador.dart` (nuevo): lo que se lleva cambiado, el orden y qué se manda. `lib/vista/vista_estado.dart`, `lib/vista/vista_datos.dart`, `lib/vista/vista_mapa.dart`, `lib/vista/vista_persona.dart`, `lib/vista/vista_sitios.dart` y `lib/vista/vista_pantalla.dart` lo conectan.
- `vista_web/mapa.js`: editando, tocar el suelo pone un punto y arrastrar un número lo mueve; el resto de los gestos sigue igual. Devuelve metros desde el pin del sitio; la coordenada la calcula la vista, con la cuenta inversa de la que ya usa para dibujar.
- `supabase/tests/una_regla_un_dueno.sql`: falla si alguien más escribe `map_lat`, `map_lng` o `point_spots`, si la marca se calcula en otro lado, si `public.site_rounds` o `public.patrol_editor` deciden el lugar por su cuenta, o si la distancia al sitio se vuelve a escribir en otro lado.
- `lib/vista/vista_ronda.dart`: con las rondas apagadas ya no manda a otra app, porque ahora se encienden en la vista.
- Documentos: `docs/disenos/vista-de-prueba.md` (lo que puede salir y la franja), `docs/disenos/vista-sitios-modelados.md` (el modelo sin recorridos), `docs/disenos/vista-ver-su-ronda.md` (los lugares de una ronda y el mensaje de rondas apagadas), `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`.

La migración llega también a la base real. Ahí `map_lat` queda vacío hasta que una pantalla lo use, así que ninguna lectura se mide distinto. Lo único que cambia es que las rondas que se cierren anotan dónde estaban sus puntos. Lo que suena, y a quién, queda igual.

## Cómo se ve
Igual que en el artefacto. En la ficha del guarda, bajo el recorrido de su puesto: **Cambiar el recorrido** o **Crear su recorrido**. En la ficha del sitio: **Editar recorridos**. Solo le salen a quien puede.
- Arriba, el puesto que se edita y "Todo el sitio". Con una sola ronda por sitio no hay que escoger puesto.
- **Poner puntos:** cada toque en el mapa agrega "Punto 1", "Punto 2"… En el teléfono la ficha baja para dejar el mapa libre. **Terminar de poner puntos** vuelve a la lista.
- Con un punto elegido: su número, su nombre, qué revisar ahí, su coordenada, su QR en grande, **Pasa antes**, **Pasa después** y **Quitar**. Se mueve arrastrándolo.
- **Cómo se marca cada punto:** Foto o QR. **Rondas:** encendidas o apagadas, con su horario. **Un recorrido por puesto:** sí o no.
- **Ver los QR para imprimir:** todos los del recorrido. En la web, además, Imprimir. En el APK, uno por uno en pantalla: ahí no se puede imprimir y se dice.
- **Guardar** (solo los puntos), y **Salir sin guardar**. El botón atrás del teléfono pregunta si hay cambios.

La actualización de cada minuto no toca lo que se está editando.

## Mensajes
Iguales para administrador, supervisor de ese sitio y súper admin. Monitoreo, y el supervisor en un sitio que no es suyo, no ven los botones. El guarda no ve nada nuevo: su lista de puntos llega como siempre.

| Cuándo | Qué se lee |
|---|---|
| La franja de arriba, siempre | "Vista de prueba: no suena. Si hay una emergencia, use la app de siempre." |
| Al abrir | "El recorrido es del puesto. Si cambia el guarda, el nuevo lo recibe igual." Con una sola ronda: "Este sitio tiene una sola ronda con los puntos de todos los puestos." |
| Sin puntos | "Este puesto no tiene recorrido." y "Toque en el mapa el primer punto." |
| Poniendo puntos | "Toque el lugar del siguiente punto." |
| Punto sin confirmar | "Sin confirmar con GPS: por ahora se acepta dentro del sitio o cerca de donde lo puso. Para exigir 30 m, párese en el punto con la app de pruebas (saas-dag-staging.pages.dev) y toque Marcar el lugar, en Rondas." |
| Punto confirmado | "Confirmado con GPS. Se acepta a 30 m o menos." |
| Se mueve uno confirmado | "Lo movió: hay que confirmarlo otra vez con GPS. El QR sigue siendo el mismo." |
| Se quita uno | "Se quita del recorrido al guardar. Su historial queda, y su QR deja de aceptarse." Con Deshacer. Con una ronda en curso que lo tiene, su QR se acepta para terminarla |
| Quita el último, con las rondas encendidas | "Sin puntos no habrá rondas nuevas aquí. La que está en curso termina con los puntos que tenía y, si falta alguno, se avisará." |
| Hay una ronda en curso ahí | "Hay una ronda en curso: termina con los puntos que tenía. Agregar o quitar vale desde la siguiente." |
| Cambia entre foto y QR, o el modo por puesto, con las rondas encendidas | "La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio." Cambiar o Cancelar |
| Pasa a foto | "El guarda toma una foto en cada punto. No hay nada que imprimir." |
| Pasa a QR | "Cada punto necesita su QR impreso y pegado. Hasta entonces nadie podrá marcarlos." |
| Con los QR en pantalla y en la hoja impresa | "Son de prueba. No los pegue en un sitio real: ahí no sirven." |
| Rondas apagadas | "Las rondas de este sitio están apagadas: nadie tiene que hacer el recorrido." Encender. En la ficha de la ronda, a quien puede: "Se encienden en Editar recorridos, en la ficha del sitio." |
| Encender sin haber elegido | "Elija primero cómo se marca cada punto: foto o QR." |
| Encender sin puntos guardados | "Ponga y guarde al menos un punto antes de encender las rondas." |
| Guardado | "Guardado. 5 puntos en Fase 1." |
| No contestó la base | "No sabemos si se guardó: la base de pruebas no respondió. Lo suyo sigue aquí; toque Guardar otra vez para confirmarlo." |
| Sale sin haberlo confirmado | "No sabemos si se guardó lo último que mandó. Para confirmarlo, siga editando y toque Guardar." Seguir editando o Salir así |
| Otra persona cambió los puntos | "Otra persona cambió los puntos de este sitio mientras usted editaba. Lo suyo sigue aquí, sin guardar." Poner lo mío sobre lo nuevo, o Descartar lo mío |
| Toca Descartar lo mío | "Se pierden los 5 puntos que cambió." Descartar o Cancelar |
| Puso lo suyo sobre lo nuevo | "Revise el recorrido en el mapa y toque Guardar." Si algo suyo ya no cabe: "Quitaron Cisterna: su cambio ahí no se puede poner." |
| Guardó, y no se pudo volver a leer | "Guardado. No se pudo volver a leer el recorrido." Reintentar |
| Una ronda vieja con un punto que se movió | "Cisterna se movió después de esta ronda: en el mapa sale en su lugar de hoy." |
| Le quitaron el permiso | "Ya no tiene permiso para editar los recorridos de este sitio. Si debe hacerlo, pídaselo al administrador." |
| Nombre de menos de 2 letras | "Póngale un nombre de 2 letras o más, para que el guarda sepa cuál es." |
| Punto muy lejos | "Ese lugar queda a 2,400 m del sitio. Póngalo más cerca." |
| Llega a 60 puntos | "Un sitio puede tener hasta 60 puntos." |
| El sitio no tiene ubicación | "Este sitio no tiene ubicación guardada, y sin ella un punto no tiene coordenada. Póngala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio." Al supervisor, que no puede cambiarla: "Avise a la administración." Si lo que falló fue leerla: "No se pudo leer la ubicación de este sitio." Sin Poner puntos |
| La empresa no tiene el módulo | "Esta empresa no tiene el módulo Rondas." Al súper admin: "Se enciende en Súper admin, en los módulos de la empresa." Al administrador: "Pídalo a SaaS-DAG." Al supervisor: "Pídaselo al administrador." |
| Sale con cambios | "Tiene cambios sin guardar." Seguir editando o Salir sin guardar |
| QR en el APK | "Para imprimirlos, abra la vista en una computadora." |

## Orden de publicación
La vista puede salir unos minutos antes que la migración en staging. En ese rato editar dice "No se pudo abrir el recorrido", con Reintentar, y se arregla solo. No hace falta APK nuevo de la app real; el de la vista se actualiza solo.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C101 | Punto nuevo con su lugar: queda con su id, su código, su lugar del mapa, sin `lat`, y sin confirmar | `supabase/tests/vista_editar_recorridos.sql` |
| C102 | El mismo envío dos veces, con la marca de la primera: un solo punto, el mismo código, contesta que sí y no anota nada nuevo en `audit_log`. También con espacios de más y textos de más de 80 y 300 letras | `supabase/tests/vista_editar_recorridos.sql` |
| C103 | Guardar, volver a leer y guardar otro cambio: entran los dos | `supabase/tests/vista_editar_recorridos.sql` |
| C104 | Un id de otro sitio, de la misma empresa o de otra, y el mismo id dos veces: se rechaza y ninguno cambia | `supabase/tests/vista_editar_recorridos.sql` |
| C105 | Uno de la lista está mal (nombre, puesto ajeno o quitado, muy lejos, una sola coordenada): no se guarda ninguno | `supabase/tests/vista_editar_recorridos.sql` |
| C106 | Mover uno confirmado: deja de estarlo y el código no cambia. Cambiarle el nombre o el orden: sigue confirmado | `supabase/tests/vista_editar_recorridos.sql` |
| C107 | Sitio de 100 m de radio y punto a 300 m del centro, sin confirmar, leído ahí: cuenta y no abre alerta. Leído a 300 m del otro lado: no cuenta | `supabase/tests/vista_editar_recorridos.sql` |
| C108 | El mismo punto confirmado y después movido 20 m en el mapa: leído donde estaba, cuenta. Confirmado y sin mover, leído a 60 m: no cuenta, como hoy | `supabase/tests/vista_editar_recorridos.sql` |
| C109 | Un punto sin ningún lugar se mide igual que hoy, dentro y fuera del radio del sitio | `supabase/tests/vista_editar_recorridos.sql` |
| C110 | La marca ya no es la misma porque otro agregó, renombró, movió, ordenó, confirmó, quitó, o cambió el puesto, el radio o un código, y lo enviado cambia algo: no guarda nada. También si los dos empezaron con la lista vacía | `supabase/tests/vista_editar_recorridos.sql` |
| C111 | Dos que guardan en el mismo instante: entra uno solo, y el otro lo sabe | `supabase/tests/dos_conexiones/editar_recorrido.sh` |
| C112 | En medio de un Guardar llega una confirmación por GPS, un código nuevo o alguien quita el puesto: ninguno se pierde, no queda un punto en un puesto quitado y ninguno espera sin fin | `supabase/tests/dos_conexiones/editar_recorrido.sh` |
| C113 | La llamada de la app de siempre (dos parámetros, sin id en los nuevos, sin lugar): igual que hoy, y no toca el lugar | `supabase/tests/vista_editar_recorridos.sql`, `supabase/tests/rondas_contrato.sql` |
| C114 | Administrador de la empresa, supervisor del sitio y súper admin editan. Monitoreo, supervisor de otro sitio (también si cubre monitoreo), guarda, cliente, residente y otra empresa: no leen `patrol_editor` ni guardan. Sin sesión ninguna de las dos se puede llamar | `supabase/tests/vista_editar_recorridos.sql` |
| C115 | `site_rounds` da el lugar del mapa, y el del GPS cuando lo hay; nunca el código, a ningún rol | `supabase/tests/vista_editar_recorridos.sql` |
| C116 | Ronda cerrada y después se mueve un punto: la ronda lo da donde estaba. El que solo se puso en el mapa, donde se puso. Una cerrada antes de este cambio: donde está hoy, y dice que se movió | `supabase/tests/vista_editar_recorridos.sql` |
| C117 | Quitar uno: sale de la ronda siguiente; la que está en curso lo conserva y su QR sirve para terminarla (`docs/disenos/ronda-completa.md`). Sus lecturas siguen. Volver a ponerlo: mismo código | `supabase/tests/vista_editar_recorridos.sql` |
| C118 | Se quitan todos los puntos con una ronda abierta, por puesto y con una sola por sitio: no se cancela y conserva los puntos con los que nació; al vencer, si le falta alguno, sale con su alerta (`docs/disenos/ronda-completa.md`). Si queda uno, la ronda sigue. En `audit_log` queda quién los quitó y cuándo | `supabase/tests/vista_editar_recorridos.sql` |
| C119 | Con 60 activos: agregar uno se rechaza; quitar uno y agregar otro entra; volver a poner uno quitado se rechaza. Un sitio que ya tenía más de 60 puede corregir un nombre, pero no agregar | `supabase/tests/vista_editar_recorridos.sql` |
| C120 | Módulo apagado: no guarda y lo dice | `supabase/tests/vista_editar_recorridos.sql` |
| C121 | Queda en `audit_log` cuántos se crearon, movieron y quitaron, sin coordenadas | `supabase/tests/vista_editar_recorridos.sql` |
| C122 | Una sola dueña para cada regla nueva | `supabase/tests/una_regla_un_dueno.sql` |
| C123 | Demo: el guarda inventado lee un punto sin confirmar en su lugar, y con foto si el sitio va con foto. Una vuelta del reloj no deshace lo editado | `supabase/tests/demo_viva.sql` |
| C124 | Las tres peticiones nuevas salen; cualquier otra que escriba, `patrol_point_locate` y `patrol_regenerate_code` se cortan | `test/vista/solo_mirar_test.dart` |
| C125 | El borrador: agregar, mover, ordenar, renombrar, quitar, deshacer y volver a poner; se manda la lista entera en su orden, el lugar solo de los nuevos y movidos, y las instrucciones como estaban | `test/vista/vista_borrador_test.dart` |
| C126 | Poner lo mío sobre lo nuevo: la otra persona renombró, movió, agregó, quitó y cambió el orden; quedan los cambios de las dos, y se dice el que no se pudo poner | `test/vista/vista_borrador_test.dart` |
| C127 | De metros a coordenada y de vuelta da el mismo lugar, con giro y sin él, a menos de 10 cm | `test/vista/vista_borrador_test.dart` |
| C128 | La línea va por las calles, rodea los edificios y, al mover un punto, cambia. Sin modelo, recta. Dos puntos sin camino entre ellos: recta | `test/vista/vista_camino_test.dart` |
| C129 | Un modelo con `ruta`, uno solo con `camino` y uno sin ninguno se abren, y la vigilancia de las cámaras da lo mismo que hoy | `test/vista/vista_modelo_test.dart` |
| C130 | Pasa un minuto editando: el borrador sigue igual. Cambiar de cuenta o de empresa lo borra | `test/vista/vista_recorridos_test.dart` |
| C131 | Cada mensaje de la tabla, en su momento, con cada rol. Ninguno manda a la app de siempre | `test/vista/vista_recorridos_test.dart` |
| C132 | Falla al guardar: el borrador queda, no afirma que no se guardó y Guardar otra vez sirve. Entró y se perdió la respuesta, y después la persona quitó lo que agregó, dejó un nombre como estaba o había quitado el último: Guardar sigue a la vista, salir pregunta, y al guardar la base queda como la pantalla sin culpar a otra persona. Con dos o tres envíos sin respuesta, entre el que entre, la base queda como la pantalla: ningún punto cambia, desaparece ni se mueve solo. Si otra persona guardó en medio, se dice y no se guarda nada. El envío perdido entra tarde: tampoco culpa a nadie. Mientras guarda no se cambia nada. Guardó y no pudo volver a leer: lo dice, no deja editar hasta leer, y salir no pregunta | `test/vista/vista_recorridos_test.dart`, `test/vista/vista_borrador_test.dart` |
| C133 | Otra persona cambió los puntos: lo suyo sigue en pantalla, y descartarlo pide confirmar | `test/vista/vista_recorridos_test.dart` |
| C134 | Foto o QR, encender y por puesto: se manda solo ese dato, al confirmarlo, y los puntos sin guardar siguen en el borrador | `test/vista/vista_recorridos_test.dart` |
| C135 | A monitoreo y al supervisor de otro sitio no les salen los botones | `test/vista/vista_recorridos_test.dart` |
| C136 | En teléfono y PC: poner tres puntos tocando el mapa, arrastrar uno, guardar; lo enviado cae donde se tocó. Mover y acercar el mapa no pone puntos | `e2e/vista.js` |
| C137 | Los QR en pantalla se leen con un lector y dan el código de su punto, con el aviso de que son de prueba también en la hoja. Imprimir abre la hoja en la web; en el APK no sale el botón | `e2e/vista.js` |
| C138 | Atrás con cambios sin guardar pregunta; sin cambios, sale | `e2e/vista.js` |

Van desde C101 para que ninguno se confunda con los de los otros diseños de la vista, que comparten archivo de prueba.

**Al publicar** se mira en Demo, como administrador y como supervisor, en teléfono y PC, al lado del artefacto: poner, mover, quitar, foto y QR, y que monitoreo no vea los botones.

## Decidido por Claude
Ninguno cambia quién puede, a quién le suena ni quién responde.
- El lugar puesto con el dedo no exige los 30 m hasta confirmarlo con GPS: mientras tanto se acepta dentro del radio del sitio o a esa misma distancia del lugar puesto. Se le muestra a Isaac antes de fusionar, porque pidió los QR "en relación con las coordenadas".
- Confirmar con GPS, cambiar el código de un QR y los horarios siguen en Rondas, en la app de pruebas; la vista no pide la ubicación del teléfono.
- Si dos editan a la vez, entra el primero; el otro conserva lo suyo y decide.
- La vista deja de ser solo para mirar en esto y en nada más.

## Fuera de este diseño
- Apagar las rondas de un sitio, o cambiar entre foto y QR, cancela sin alerta la ronda abierta (`public.save_patrol_settings`). Existe hoy en la app de siempre y puede tapar una ronda no hecha. Va en su propio PR, y lo decide Isaac.
- Si se quita un punto ya leído con la ronda abierta, el reloj de rondas (`private.patrol_tick`) puede darla por hecha con otro sin leer. Corregido en `docs/disenos/ronda-completa.md`: la ronda guarda sus puntos al abrirse.
