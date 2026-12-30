# Diseño: ningún reloj saca a nadie del puesto

Primer paso de la segunda parte de "El turno es del puesto". Quita las 14 horas (falla 70). El segundo paso (el turno dice su puesto y puede durar varios días) lleva su propio diseño y necesita este: sin él, un turno de 7 días dejaría al guarda fuera justo el día del relevo. Se construye sobre "cómo está el puesto" (PR 306) y no se programa antes de que esté publicado.

No cambia quién puede hacer algo. Aplica la regla base 27, que Isaac cerró el 27 y el 29 de diciembre: quien sigue en el puesto sigue contando, así que deja de sonar una roja falsa.

## Causa raíz

**Lo que se vio.** Beto recibe Garita a las 6:00 a. m. y su turno acaba a las 6:00 p. m. Juan no llega y Beto se queda, con el teléfono reportando. A las 8:00 p. m. el sistema deja de aceptar sus reportes, y a las 8:30 lo suelta del puesto y escribe "no reporta desde las 8:00 p. m.", que es falso.

**Por qué.** `private.post_people` marca la recepción como vencida (`stale`) solo por las horas: 14, o las del puesto más 2. No mira si la persona sigue ahí. De esa marca salen dos efectos en cadena: `private.guard_turn_site` contesta que no está en ningún sitio, y sus latidos no se guardan; y como ya no hay latidos, `private.post_release_tick` cree que se fue. El sistema fabrica el silencio que después usa como prueba. Nace en la base.

**La regla es una: ¿un reloj puede sacar a alguien del puesto?** La contesta la regla base 27: no. Hoy se decide en 13 lugares.

| # | Lugar | Qué hace |
|---|---|---|
| 1 | `private.post_people`, `stale` | Da por vencida la recepción a las 14 horas |
| 2 | `private.post_people`, fin del turno | Olvida el turno que terminó hace más de 3 días, y vuelve a contar a quien se fue |
| 3 | `private.post_release_tick` | Saca del puesto a quien venció y calló 30 minutos |
| 4 | `private.guard_turn_site` | No guarda los reportes de quien venció, ni los que llegan con más de 15 minutos |
| 5 | `private.relief_check` | Deja de decir que el relevo no llegó a los 3 días |
| 6 | `private.guard_duty` | Deja de mostrar el turno a las 24 horas de haber terminado |
| 7 | `private.post_stay_over` | Saca a quien cubre a las 12 horas de terminar el turno que cubría |
| 8 | `private.my_covers` | Las mismas 12 horas |
| 9 | `private.cover_release` | Las mismas 12 horas |
| 10 | `private.cover_end_without_site` | Las mismas 12 horas |
| 11 | `private.guard_turn_site`, quien cubre | No guarda los reportes de quien cubre sin recibir desde 30 minutos después del turno |
| 12 | `private.guard_covering` | Le dice al teléfono de quien cubre que ya no cubre cuando termina la hora del turno |
| 13 | `private.beat_settle` y `lib/screens/guard/guard_session.dart` | Apagan los reportes del guarda enviado apenas llega, si no ha recibido |

**Con quien cubre pasa lo mismo que con Beto (los lugares 11 a 13).** A Eva la mandan a Garita, llega, no recibe y se queda. Su teléfono deja de reportar al llegar, y si reportara, desde 30 minutos después del turno la base botaría sus reportes. Ese silencio lo fabrica el sistema: sale una roja falsa y, si se cierra la cobertura de quien calla, queda escrito que se fue con ella adentro. Lo halló la revisión del código.

**Otras fallas de la misma causa:** pasadas las 14 horas no le salen rondas ni fotos, no recibe el pánico de sus compañeros y otro teléfono puede quitarle el turno. Y los reportes que guardó sin señal se descartan.

## Función dueña de la regla

- Quién tiene el puesto, a qué hora le tocaba salir y si sigue ahí: `private.post_people`
- Cuándo el teléfono del guarda suelta su turno: `private.guard_duty_now`

## Cómo decide

**Tener el puesto** no tiene horas. Empieza al recibir y termina cuando otro lo recibe, él lo entrega, recibe otro puesto, la administración cierra su turno o apaga su cuenta. Así lo guarda `public.post_stays` desde el PR 224.

**`stale` deja de significar "lleva muchas horas" y significa "ausente":** ya pasó su hora de salida hace 30 minutos o más **y** lleva 30 minutos o más sin aparecer (fuera del sitio, o callado). Los 30 minutos son los de R19, y ya existían en `private.post_release_tick`; quedan escritos solo aquí. Si vuelve a reportar desde el sitio, deja de estar ausente.

**Su hora de salida** sale de lo mismo que hoy, sin tope de días:
1. Tiene un turno en curso: no le toca salir.
2. Llegó antes de su hora (la ventana la dice `private.arrival_from`) y su turno todavía no empieza: tampoco.
3. Su último turno terminado después de recibir: esa hora.
4. Sin turno: la hora en que recibió más las horas del puesto.

"Desde que recibió" es desde que lo tiene sin soltarlo. **Recibir otra vez el mismo puesto no le corre la hora de salida.** Hoy sí: a quien ya terminó y toca recibir de nuevo le empiezan otras 12 horas, y si en ese rato calla, el puesto sigue "con guarda" y no suena nada.

**Si cuenta o no en el puesto no cambia:** con la hora cumplida, 5 minutos sin aparecer; a mitad de turno, el tiempo rojo de "fuera del puesto". Se quita `stale` de esa cuenta porque ya queda adentro.

**Un guarda sin un solo reporte desde que recibió** cuenta mientras no le toque salir. Pasada su hora, no hay nada que diga que está: deja de contar. Hoy cuenta hasta las 14 horas.

**De qué sitio es un reporte.** `private.guard_turn_site` contesta primero el puesto que tenía o cubría a esa hora, según `public.post_stays`, y después el turno, como hoy. Vale igual para quien recibió y para quien llegó a cubrir. Con eso:
- el reporte del ausente se guarda, y así se sabe que volvió;
- lo que juntó sin señal entra con su hora, aunque llegue tarde;
- el reporte de quien cubre se guarda hasta que termine su cobertura, no hasta la hora del turno;
- quien espera a su relevo en Casa y tiene turno en otro sitio en media hora sigue reportando en Casa. Hoy sus reportes se van al otro sitio.

**`private.post_absent_tick` reemplaza al reloj que lo sacaba.** No saca a nadie. Escribe una vez por ausencia, en la bitácora del sitio y en el caso, que el puesto queda sin guarda y el turno sigue abierto, y cierra la cuenta de su "Guarda fuera del puesto", como ya hace hoy (R19).

**Lo que lee el teléfono.** Son dos preguntas distintas y cada una tiene su nombre en `private.guard_duty_now`:
- `stale`, ausente: su turno ya no es solo de ese teléfono, y puede trabajar desde otro. Lo leen `private.duty_phone_check`, `private.duty_phone_says` y `public.guard_phone_claim`, como hoy.
- `let_go`, suelte: está ausente **y** su propio teléfono lo reportó fuera del sitio. Callado no basta. `public.guard_context` solo lo pasa, en el campo que el APK ya lee.

Quien estaba sin señal no recibe la orden de soltar: primero entran sus reportes. No hay que cambiar el APK para que la regla de quien recibió valga, y el teléfono de quien se fue a su casa deja de mandar su ubicación a los 30 minutos. Va en `private.guard_duty_now` y no como columna de `private.post_people`: una columna nueva obliga a borrar esa función con gente adentro, y las llamadas a medias fallan.

**Cómo vuelve quien ya soltó.** Va al sitio y toca "Iniciar turno", el mismo botón de siempre: registra su llegada con el GPS y recibe. Funciona a las 16 horas y al octavo día, también con inicio estricto: la app pide otra llegada cuando la última tiene más de 2 horas, y esa es la que mira R13. Desde su casa no puede: se lo rechaza por estar fuera del sitio. Al recibir conserva su hora de salida, así que si se vuelve a ir o calla suena a los 5 minutos.

**Si vuelve al día siguiente, en un sitio sin turnos cargados.** Leo recibe a las 12:00, le tocaba salir a medianoche y se va sin entregar. Al otro día toca "Iniciar turno" y recibe: cuenta y el puesto sale con guarda. Pero para la regla base 27 sigue en el turno que nunca entregó: su hora de salida es la de ayer y, si su teléfono calla 5 minutos, suena la roja (el primer día, a mitad de sus horas, no). Se arregla cerrando el turno de ayer: con administración cerrándolo antes de que vuelva a recibir, o con un turno cargado para ese día, empieza cuenta nueva. No se adivina por las horas si "ya es otro día": eso sería otra vez un reloj decidiendo por la persona.

**Quien cubre** tampoco sale por las horas que lleve. Deja de cubrir cuando lo relevan, recibe o entrega, toca "Me voy", o se va y no vuelve en 30 minutos (R17: con el APK, 30 minutos callado cuenta como que se fue, y termina si pasan otros 30). Eso último hoy no vale para el guarda enviado (está anotado como pendiente en R17): `private.cover_left_check` lo cierra igual que al supervisor. Quien va en camino no cambia.

**El teléfono de quien cubre reporta desde que va en camino hasta que termina su cobertura**, haya recibido o no y aunque pase la hora del turno. Si sigue ahí lo contesta `private.guard_covering` con un campo nuevo, `here`, que sale de su estancia abierta. Lo leen los dos que encienden y apagan los reportes: `private.beat_settle` (el servicio del teléfono) y `lib/screens/guard/guard_session.dart` (la app). Cuando lo relevan o se va, `here` se apaga y el teléfono deja de mandar su ubicación. En la app sigue viendo "Cubriendo a Leo desde las 12:00".

**Quien tiene recibido un puesto en otro sitio y cubre aquí sin recibir:** sus reportes se miden contra el puesto recibido, como hoy, así que de aquí no hay con qué saber si se fue. No cuenta, como hoy, pero tampoco se escribe que se fue ni se le termina la cobertura. Se resuelve al recibir. Cuál de los dos manda es de "quién va a cubrir" (`docs/disenos/quien-esta-en-el-puesto.md`).

## Qué se borra

- `private.post_release_tick`: entera
- `private.post_stay_expire`: entera; solo servía para las 12 horas de quien cubre
- `private.post_people`: las 14 horas, los 3 días y la condición que las salvaba
- `private.guard_turn_site`: la rama que preguntaba si la recepción estaba vencida, con sus 15 minutos, y la condición de recepción que dejaba fuera a quien cubre
- `private.guard_covering`: la hora del turno para quien ya llegó
- `private.relief_check`: los 3 días
- `private.guard_duty`: las 24 horas
- `private.post_stay_over`, `private.my_covers`, `private.cover_release` y `private.cover_end_without_site`: las 12 horas para quien ya llegó

De 13 lugares queda 1. El motivo `abandoned` se queda en la tabla por lo ya escrito; nada nuevo lo usa.

## Qué más cambia

- `private.post_absent_tick`: nueva, deja escrito al ausente
- `private.shift_rules_tick`: llama a la nueva
- `public.guard_context`: pasa al teléfono el `let_go` de su dueña
- `private.beat_settle`: el teléfono de quien cubre sin haber recibido sigue reportando
- `lib/screens/guard/guard_session.dart`: lo mismo, con la app abierta; y sigue mostrando que cubre
- `private.shift_end_close`: si quien recibe es el mismo que se había ido, el caso dice que volvió y no "llegó el relevo"
- `private.photo_duty`: no le pide foto al ausente, igual que `private.photo_on_duty`
- `private.trg_site_post_deactivate`: no deja apagar un puesto con un turno abierto, aunque su guarda esté ausente. Hoy lo dejaba pasadas las 14 horas; con el turno abierto, el teléfono del guarda se quedaría sin puesto y sin explicación
- `private.cover_left_check`: cierra también la cobertura del guarda enviado que no volvió
- `lib/screens/guard/guard_home.dart`: el texto de quien se fue sin entregar
- `supabase/tests/una_regla_un_dueno.sql`: una regla nueva, que ninguna otra función decida por horas quién tiene un puesto, con su función plantada que la viola; `private.guard_turn_site` entra a la lista de quién lee las estancias, porque pregunta de qué sitio era un reporte y no quién está, y no puede volver a ponerle horas ni mirar solo a quien recibió; `private.guard_covering` también entra, porque le dice a su teléfono si sigue cubriendo; ninguna otra función decide cuándo suelta el teléfono; y sale de las listas lo que se borra

## Qué cambia para la gente

| Pasa esto | Hoy | Con esto |
|---|---|---|
| Beto se queda porque Juan no llega, y su teléfono reporta | A las 14 horas se queda sin puesto y suena una roja falsa | Sigue en Garita, con sus rondas, fotos y SOS, las horas que sean |
| Beto terminó y se fue sin entregar | Roja a los 5 minutos. A las 14 horas, además, el sistema lo saca | La misma roja, a la misma hora. A los 30 minutos queda escrito que el turno sigue abierto |
| Beto se quedó y pierde la señal | Suena la roja; a las 14 horas lo saca y al volver sus reportes se botan | Suena la roja igual. Al volver la señal entran sus reportes, y si están completos la roja se apaga |
| El nombre de Beto en "en turno", en la tarjeta del sitio, si se fue sin entregar | Sale hasta las 14 horas, con el puesto en rojo | Sale hasta los 30 minutos. Su turno abierto lo sigue diciendo el caso y su ficha, donde se cierra |
| Beto ya había terminado, sale, vuelve y recibe otra vez | Le empiezan otras 12 horas; si calla no suena nada | Conserva su hora de salida; si calla o se va, roja a los 5 minutos |
| Sin turnos cargados, Leo no entregó ayer y hoy recibe otra vez | Le empiezan otras 12 horas; si calla no suena | Cuenta igual, con la hora de salida de ayer: si calla, roja a los 5 minutos, hasta que cierren el turno de ayer |
| Turno de 7 días: es miércoles, terminó y Juan no llega | (no se puede cargar) | Beto sigue en Garita y sale "El relevo no llegó", naranja |
| Sahir cubre y pasan 12 horas del turno que cubría | El sistema lo saca aunque esté ahí | Sigue hasta que lo releven o se vaya |
| A Eva la mandaron a cubrir, llegó, no recibe y se queda | Su teléfono se calla al llegar; roja falsa a los 30 minutos | Su teléfono sigue reportando y el puesto sale con guarda, las horas que sean |
| A Pedro lo mandaron a cubrir, llegó, no recibió y se fue | Su cobertura queda abierta hasta 12 horas | Termina a los 30 minutos, como la del supervisor |

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Supervisor, monitoreo y administración, en la bitácora del sitio y en el caso | A los 30 minutos de ausente | "Garita: Beto debía salir a las 6:00 PM, no entregó y no reporta desde las 8:10 PM. El puesto queda sin guarda y su turno sigue abierto." Si estaba afuera: "está fuera del sitio desde las 8:10 PM". Si la hora de salida no es de hoy, sale con su fecha: "debía salir a las 06/06 12:00 AM" (la pone `private.hora`, como en el resto de la app) |
| Los mismos, al cubrir | El guarda enviado se fue y no volvió en 30 minutos | "Pedro dejó de cubrir Garita a las 8:10 PM. No volvió al sitio." |
| Supervisor, monitoreo y administración, en el caso | Beto vuelve al sitio, o entran los reportes que guardó sin señal | "Beto volvió al sitio. El relevo sigue sin llegar." (ya existe) |
| Los mismos | Beto recibe otra vez | "Beto volvió y recibió el puesto otra vez: ya tiene guarda." Hoy dice "Llegó el relevo (Beto)" |
| Guarda | Abre la app después de irse sin entregar | "Usted salió de Garita sin entregar el puesto y su turno sigue abierto. Si va a seguir ahí, vuelva al sitio y toque Iniciar turno. Si ya terminó, avise a su supervisor." |
| Administración | Apaga un puesto con un turno abierto | "El puesto «Garita» tiene un turno abierto: primero mueva o releve al guarda, o cierre su turno." |

La nota de los 30 minutos no se borra si después aparecen los reportes: a esa hora nadie sabía dónde estaba. El renglón de que volvió queda debajo, en el mismo caso.

La roja, la naranja y las pantallas del puesto no cambian de texto. Se quita "El sistema liberó el puesto: …".

## Publicar, y volver atrás

- **Dos migraciones seguidas,** sin tocar datos (`docs/contrato-y-revision.md` §10). La primera cambia la regla: las funciones que otras usan se reemplazan sin borrarlas y con las mismas columnas. La segunda espera a que termine lo que ya había empezado y borra `private.post_release_tick` y `private.post_stay_expire`.
- **Lo que ya había empezado:** a las dos que se borran solo las llama el reloj de cada minuto, `private.shift_rules_tick`. Si ese reloj iba a la mitad cuando entra la primera, sigue con su texto viejo y las llama. Con el borrado en la misma migración, esa vuelta falla. Con su cuerpo de antes, leería el `stale` nuevo y sacaría a alguien a los 30 minutos. Por eso la primera les cambia el cuerpo: `private.post_release_tick` solo llama a `private.post_absent_tick` y `private.post_stay_expire` ya no saca a nadie. Si la segunda no entra, todo funciona igual.
- **Con gente adentro:** quien tenga un puesto recibido lo conserva. Nadie cambia de estado por publicar, salvo quien ya pasaba de 14 horas y sigue reportando desde el sitio: vuelve a contar.
- **Quien ya fue sacado antes** no se revive: su recepción está cerrada y el historial no se toca. Recibe de nuevo.
- **APK viejo:** funciona igual y muestra el texto anterior, con un límite: con la app abierta, su teléfono todavía se calla al llegar a cubrir, hasta que reciba o actualice. Hoy eso ya pone la roja a los 30 minutos; con esto, además, a la hora termina su cobertura, que es la regla de R17 para quien calla. Se arregla al recibir el puesto o al instalar el APK nuevo.
- **Volver atrás:** otra migración con los textos anteriores. Lo que haya quedado abierto más de 14 horas se cerraría solo, como antes.

## Regla por regla

Se leyeron las reglas base 1 a 41 y el contrato de turnos completo. Estas son las que toca.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 1, un turno dura de una hora a varios días | Nada en quién tiene el puesto supone cuánto dura. El tope de 24 horas al cargarlo es del paso siguiente | C3 |
| Base 7 y 8, rondas del puesto | Le siguen saliendo pasadas las 14 horas (tarjeta de Isaac, 26 dic). Al ausente no | C5 |
| Base 16 y P5, quien está responde hasta que otro reciba | La cumple | C1, C2 |
| Base 17 y R19, puesto vacío, roja a los 5 minutos | Igual, con la misma hora y la misma llave. A los 30 minutos ausente queda escrito y la roja sigue | C4, C6, C7 |
| Base 20 y 24, SOS | Quien sigue en el puesto pide SOS como guarda en turno, y a sus compañeros les llega. Para el ausente, el sitio del SOS sale igual que hoy | C9 |
| Base 22, el puesto por asignar | Sin construir. No estorba: el puesto se deja al recibir otro | |
| Base 27, el turno termina cuando el relevo recibe | Cumple "ningún reloj saca a nadie" y "turno abierto no quiere decir puesto cuidado". Faltan las otras partes de la regla: la pregunta al salir, los 10 minutos del relevo, el aviso a las 4 horas y las extras | C1 a C8 |
| Base 28 y R17, quien cubre | Queda libre cuando llega el relevo o se va, no por un reloj. Cierra el pendiente del guarda enviado | C11, C12, C27, C28 |
| Base 30, 31 y 39 | Sin construir. La regla 30 dice que el sistema nunca lo saca solo: igual que esto | |
| Base 33, sin señal | Sus reportes atrasados se guardan con su hora | C8 |
| Base 36 y R15, la falta | Nadie la decide aquí. Cerrar un turno ajeno sigue siendo solo de administración | C10 |
| R13, recibir pide haber iniciado turno en las últimas 14 horas | No se toca y no estorba a quien vuelve: "Iniciar turno" registra una llegada nueva | C21, C22 |
| R16, turno doble | Igual | C13 |
| R20, no se apaga un sitio con un puesto en la mano | Vale también para apagar un puesto | C10 |

**Decidido por Claude:**
- un guarda sin ningún reporte deja de contar al cumplir su hora, y no a las 14 horas;
- al que se fue, su teléfono le deja de mandar la ubicación a los 30 minutos de estar fuera, aunque su turno siga abierto: ya terminó su jornada, y seguirlo en su casa trae un problema legal;
- si vuelve después de eso, tiene que abrir la app y recibir otra vez;
- no se puede apagar un puesto con un turno abierto;
- quien no entregó ayer y hoy recibe otra vez sigue en el turno de ayer, hasta que administración lo cierre o tenga un turno cargado hoy;
- la cobertura del guarda enviado termina a los 30 minutos, como la del supervisor;
- el teléfono de quien llegó a cubrir reporta su ubicación aunque no haya tocado "Recibir", mientras siga a cargo del puesto.

Ninguna cambia quién puede entrar a un puesto ni a quién le suena una alerta.

## Qué no cambia, y por qué

- `private.guard_duty_lost`: es el aviso "otro guarda recibió su puesto" para el APK viejo; no decide quién tiene el puesto.
- `public.record_handover`: sus 14 horas son R13.
- Los topes de 24 horas y de 12 horas que miran turnos sin empezar o a quien va en camino. Los de turnos largos (`shifts_check1`, `private.site_punctuality`, `private.start_tick` y los demás) son del paso siguiente.
- `private.post_stay_place`: pone puesto a una llegada; no saca a nadie.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto se queda y reporta desde el sitio: a las 13, 15, 30 y 80 horas tiene Garita, cuenta, sus reportes se guardan y no hay roja. Con turno cargado y sin él, y en un puesto de 24 horas | `supabase/tests/ningun_reloj_saca.sql` |
| C2 | Juan recibe a las 16 horas: Beto termina a esa hora y su teléfono lee que Juan recibió | `supabase/tests/ningun_reloj_saca.sql` |
| C3 | Turno de 7 días: cuenta del día 1 al 7; termina, Juan no llega y Beto sigue: cuenta, con naranja y sin roja, también 4 días después. La prueba quita el tope de 24 horas dentro de su transacción | `supabase/tests/ningun_reloj_saca.sql` |
| C4 | Beto cumplió su hora, se quedó y calla: a los 5 minutos la roja, como hoy; a los 30 queda ausente y escrito una sola vez; a las 20 horas su turno sigue abierto | `supabase/tests/ningun_reloj_saca.sql` |
| C5 | Con 16 horas en el puesto le salen ronda y foto. Ausente, no | `supabase/tests/ningun_reloj_saca.sql` |
| C6 | Se fue sin entregar y reporta desde afuera: roja, ausente a los 30 minutos, y "Guarda fuera del puesto" cierra su cuenta. Lo mismo si se va 4 días después de su hora | `supabase/tests/ningun_reloj_saca.sql` |
| C7 | Vuelve al sitio antes de que su teléfono suelte: deja de estar ausente y el caso pasa a "El relevo no llegó". Se va otra vez: se anota otra vez | `supabase/tests/ningun_reloj_saca.sql` |
| C8 | Sin señal 3 horas, pasadas las 14, y todos sus reportes entran juntos: se guardan con su hora y en su sitio. El teléfono que pregunta antes de mandarlos no recibe la orden de soltar | `supabase/tests/ningun_reloj_saca.sql` |
| C9 | SOS a las 16 horas en el puesto: sale con su sitio y a sus compañeros en turno les llega. Al ausente no se le pide apoyo | `supabase/tests/ningun_reloj_saca.sql` |
| C10 | Administración cierra el turno del ausente: queda cerrado con motivo. Apagar el puesto antes de eso se rechaza | `supabase/tests/ningun_reloj_saca.sql` |
| C11 | Sahir cubre y sigue ahí 13 horas después del turno: cubre. Se va: a los 30 minutos termina | `supabase/tests/ningun_reloj_saca.sql` |
| C12 | Pedro, enviado, llegó sin recibir y se fue: a los 30 minutos termina, queda escrito y, si vuelve a ir otro, no le dice "Ya no vaya" | `supabase/tests/ningun_reloj_saca.sql` |
| C27 | Eva, enviada, llega sin recibir y se queda, por el turno de Leo y por un puesto sin turno: 2 días después cubre, cada reporte se guarda, su teléfono no recibe la orden de callar, no hay roja ni queda escrito que se fue. Se va: a los 30 minutos termina y su teléfono deja de mandar su ubicación. La relevan: igual, de una vez. Todo por `public.guard_beat` | `supabase/tests/ningun_reloj_saca.sql`, `test/cubriendo_sigue_reportando_test.dart` |
| C28 | Eva tiene recibida Bodega, en otro sitio, y llega a cubrir Garita sin recibir: no se escribe que dejó de cubrir ni se le termina | `supabase/tests/ningun_reloj_saca.sql` |
| C13 | Turno doble: en el hueco sigue contando; con el segundo turno empezado, también | `supabase/tests/ningun_reloj_saca.sql` |
| C14 | Beto reporta desde otro teléfono con el primero vivo, a las 16 horas: el turno sigue en el primero. Ausente, puede entrar desde otro | `supabase/tests/ningun_reloj_saca.sql` |
| C15 | Beto espera su relevo en Casa y tiene turno en Bodega en 20 minutos: sus reportes son de Casa hasta que reciba en Bodega | `supabase/tests/ningun_reloj_saca.sql` |
| C16 | Sin ningún reporte desde que recibió: cuenta hasta su hora de salida; después, no | `supabase/tests/ningun_reloj_saca.sql` |
| C21 | Beto se fue a las 16 horas, su teléfono soltó, vuelve y toca "Iniciar turno", con inicio estricto y sin él: la llegada y la recepción se aceptan, cuenta, la roja se cierra diciendo que volvió, y su hora de salida es la de antes. Igual al terminar un turno de 7 días | `supabase/tests/ningun_reloj_saca.sql` |
| C22 | Lo mismo desde su casa, con inicio estricto: se rechazan las dos cosas y la roja sigue | `supabase/tests/ningun_reloj_saca.sql` |
| C23 | Recibió otra vez y calla, o se va: roja a los 5 minutos, ausente a los 30 y otra nota | `supabase/tests/ningun_reloj_saca.sql` |
| C24 | Volvió a recibir 1 hora antes de su turno siguiente en el mismo puesto: no le toca salir | `supabase/tests/ningun_reloj_saca.sql` |
| C25 | Sin turnos cargados, Leo no entrega y vuelve al día siguiente: "Iniciar turno" y recibir se aceptan y el puesto sale con guarda, con la hora de salida de ayer. Calla 6 minutos: sin guarda, en rojo. Calla 39: ausente, y la nota dice la fecha si la hora no es de hoy. Vuelve la señal: con guarda. Con el turno de ayer cerrado por administración antes de recibir, o con turno cargado hoy, su hora de salida es la nueva y callar 6 minutos no pone roja | `supabase/tests/ningun_reloj_saca.sql` |
| C17 | Dos ausencias y dos relojes a la vez: una sola anotación, y quien recibe en ese segundo gana | `supabase/tests/dos_conexiones/candado_del_puesto.sh` |
| C18 | Una función nueva que saque por horas, o que decida por su cuenta cuándo suelta el teléfono, sale en rojo. También si `private.guard_turn_site` vuelve a ponerle horas o a mirar solo a quien recibió | `supabase/tests/una_regla_un_dueno.sql` |
| C19 | Las 152 pruebas de la base que ya existen, antes y después con el prototipo: 137 dan lo mismo y 15 cambian, todas explicadas abajo | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C20 | El texto de quien se fue sin entregar, completo a 360 píxeles | `test/ningun_reloj_saca_test.dart` |
| C26 | El reloj de cada minuto iba a la mitad cuando se publica, con Beto ausente hace 40 minutos y a menos de 14 horas de recibir: termina sin error y no lo saca, ni con la primera migración sola ni con las dos | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |

## Pruebas que cambian (C19)

Ninguna por una falla del cambio:
- fijaban que el sistema suelta a las 14 o a las 12 horas, y se reescriben con la regla 27: `quien_esta_en_el_puesto`, `una_regla_quien_tiene_el_puesto`, `puesto_vacio_siempre_tiene_alerta`, `estancias_en_el_puesto`, `estancias_en_cualquier_orden` y `hecho_antes_y_despues`;
- su guarda pasó su hora de salida sin un solo reporte y la prueba lo daba por presente: se le pone el reporte que tendría. Con él dan lo mismo que hoy: `cerrar_turno_caso_ya_abierto`, `cerrar_turno_desde_la_web`, `cubrir_por_puesto`, `turnos_inicio_estricto` y `turno_doble_y_supervisor_cubre`;
- su guarda enviado llegó y pasó 70 minutos sin un reporte, y ahora su cobertura termina como la del supervisor: se le ponen los reportes: `quien_va_en_camino`;
- su guarda, cumplido hace una hora y callado hace 40 minutos, seguía como "en turno" en la tarjeta del sitio: ahora está ausente: `coherencia_roles`;
- cambia el texto al apagar un puesto: `rondas_por_zona`;
- lista de funciones dueñas: `una_regla_un_dueno`.

## Textos que se corrigen en el mismo PR

`docs/modulos-y-turnos.md` (puesto abandonado, la salida automática y el pendiente de la tarjeta), `docs/alertas-y-panico.md` y `docs/guarda-y-rondas.md` donde dicen "vencido". Al publicar, en la carpeta del proyecto: R19 y la sección 1 del contrato de turnos ("la app aún no lo cumple: falla 70") y el renglón "En la app" de la regla base 27.
