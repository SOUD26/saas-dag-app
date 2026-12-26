# Diseño: apagar o cambiar las rondas con una en curso

Contrato de rondas v1.2: R1, R2, R4, R5, R7, R8 y R10. Un solo tema: cuándo se cancela una ronda abierta. Sigue a `docs/disenos/ronda-completa.md`.

## Causa raíz
**Qué pasa.** Beto lleva 1 de 3 puntos. Alguien apaga las rondas del sitio, cambia entre foto y QR, pasa a una ronda por puesto o cambia el horario de fijo a al azar. La ronda se **cancela sin alerta** y a Beto le desaparece de la pantalla. También se borra si Beto entrega el puesto, si le cierran el turno o si quitan el puesto. Todo eso sirve para tapar una ronda sin hacer.

**Por qué.** Nace en SQL, y son tres cosas:
1. **"¿Se cancela esta ronda?" se decide en cuatro lugares:** `public.save_patrol_settings`, `private.patrol_tick` (con dos reglas distintas), `public.set_company_module` y `private.trg_site_post_deactivate`.
2. **La ronda en curso se lee con los ajustes de hoy, no con los suyos.** `public.patrol_guard_state` no la entrega si las rondas están apagadas o si cambió el modo por puesto, y toma de ahí si es con foto o QR.
3. **En un sitio de una sola ronda nadie la hereda.** La ronda por puesto pasa a quien recibe; la del sitio se queda a nombre de quien se fue. Y quién la tiene se busca con `private.photo_duty`, que no se entera si la administración cerró el turno.

**Qué más sale de la misma causa:**
- Un relevo normal, con dos minutos entre entrega y recibo, borra la ronda de un sitio de una sola ronda si el reloj pasa en ese hueco. Si no pasa, el recordatorio y la alerta salen a nombre de Beto, que ya se fue, y no de Juan (contra R1).
- Una ronda vencida que espera al teléfono de Beto ("Sin señales") se borra si después el sistema libera el puesto.
- Quien recibe el puesto con una ronda ya vencida carga con ella (contra R1).
- La ronda única del sitio y la de "Todo el sitio" del modo por puesto ocupan el mismo lugar: una vencida en espera impide hasta 12 horas que nazca la otra.
- Al apagar las rondas, al guarda también le desaparece el aviso de la ronda que ya no hizo.

## Función dueña de la regla
- Qué ronda abierta se cancela, y quién la cancela: `private.patrol_void`
- Qué ronda en curso le toca a quien pregunta: `private.patrol_my_round`
- Quién tiene una ronda ahora, por puesto o de todo el sitio: `private.patrol_people`
- Qué alerta lleva la ronda sin terminar de un puesto que quedó solo: `private.post_empty_case`

## Lo que decidió Isaac
El 26 de diciembre, en el chat del proyecto:
- Apagar las rondas con una a medias: **"Termina, y si falta algo avisa"**. El cambio vale desde la ronda siguiente. Si Beto no la completa, suena "Ronda incompleta" como siempre y dice quién apagó las rondas. La tarjeta decía también que cambiar entre foto y QR hoy la borra.
- **"Quien quita las rondas le debe salir un mensaje del sistema que alguien está realizando esa ronda."**

## Cómo decide
**Una ronda que ya empezó se termina o se juzga; no se borra.** Toda ronda nace con un guarda en el puesto, así que siempre hubo quien la hiciera. `private.patrol_void` recibe una empresa, o ninguna para revisar todas, y cancela solo si el módulo de rondas está apagado en la empresa (R5) o el sitio está apagado. Cambiar ajustes, entregar, cerrar el turno o quitar el puesto ya no la cancelan. No hay plazo de 15 minutos ni "desde cuándo está solo": esa pregunta desaparece.

**Cuando el puesto quedó solo, no suenan dos alertas (R10).** Al juzgar una ronda incompleta, si nadie la tiene y ya hay una alerta abierta de "Puesto sin guarda" en ese puesto (la da `private.post_empty_case`, sin importar cómo se fue el guarda) **que nació antes de que la ronda venciera**, la ronda queda "no hecha" y se anota **dentro de esa alerta**, sin sonar otra. Es lo mismo que ya se hace con "Sin señales". Si no hay esa alerta, o nació después de vencer, suena la de la ronda a nombre de quien la tenía: a esa hora sí había guarda, y el puesto vacío de después no lo tapa. En una ronda de todo el sitio, vale cuando nadie tiene ningún puesto, y se anota en la más antigua de esas alertas. Así siempre queda una de las dos (hueco H13 del contrato).

**No nace una ronda que terminaría con el puesto ya sin horario.** Si a la hora de vencer el puesto ya no pide guarda (`private.post_needs_guard`) y ahora sí, no se abre. Un sitio contratado hasta las 6 PM no abre a las 5:50 una ronda que vence a las 6:20, que saldría incompleta sin culpa de nadie.

**Quién queda a cargo (R1).** Mientras la ronda está en plazo: si quien la tenía ya no tiene puesto y alguien recibe, pasa a quien recibe, con al menos 10 minutos para terminarla (una vez), igual por puesto y por sitio. Si sigue habiendo quien la tenía, no cambia. Ya vencida, no cambia de manos ni se alarga: es de quien la tenía al vencer. El recordatorio y la alerta van a nombre de quien está a cargo, y la alerta dice quién leyó cada punto y quién recibió.

`private.patrol_people` recibe el puesto, o ninguno para todo el sitio, y reemplaza a `private.photo_duty` en las rondas. Las fotos siguen con la suya.

**La ronda guarda cómo se marca.** Al nacer, el mismo disparador que anota sus puntos anota si es con foto o con QR. El teléfono y los avisos leen el de la ronda.

**`private.patrol_my_round`** da la ronda en curso de quien pregunta, sin mirar los ajustes: la del puesto que tiene; si no hay, la de todo el sitio. Si hay una en plazo y otra vencida, la que está en plazo.

**No se enciman dos rondas por cambiar de modo.** Al pasar de una sola a una por puesto, o al revés, no nace ninguna del modo nuevo mientras haya en el sitio una del modo anterior **en plazo**. Una vencida que espera al teléfono no detiene a nadie: el índice `patrol_rounds_one_open_zone_uq` y `private.patrol_schedule_one` pasan a contar una abierta por sitio, **modo** y puesto.

**Quién las apagó.** Al apagar, las rondas en curso **que no han vencido** anotan quién y a qué hora. Si vence incompleta, la alerta lo agrega. Si las vuelven a encender, lo anotado se queda, porque pasó; si las apagan otra vez, vale la última.

**El aviso a quien cambia.** Antes de apagar, cambiar entre foto y QR, cambiar el modo por puesto o cambiar entre horario fijo y al azar, la app pregunta en ese momento qué rondas hay en curso y muestra el mismo aviso del PR anterior, con "Volver" y el botón de lo que va a hacer. No impide hacerlo. Si la pregunta falla por falta de señal, no cambia nada y lo dice. Los demás ajustes (cada cuánto, plazo, GPS) no avisan: tampoco cancelaban.

## Qué se borra
- `public.save_patrol_settings`: su regla de cuándo reiniciar y su cancelación.
- `private.patrol_tick`: sus dos cancelaciones y su plazo de 15 minutos.
- `public.set_company_module`: su cancelación de rondas; le pregunta a la dueña.
- `private.trg_site_post_deactivate`: su cancelación. No le pregunta a nadie: quitar un puesto ya no cancela.
- `public.patrol_guard_state`: su salida temprana con las rondas apagadas y sus tres búsquedas de la ronda.
- `lib/screens/sites/patrol.dart`: las tres frases que dicen "se cancela sin alerta".

## Qué más cambia
- `public.patrol_rounds`: columnas `method`, `off_by` y `off_at`, y el índice `patrol_rounds_one_open_zone_uq` con el modo.
- `private.trg_patrol_round_points`: anota también `method` al nacer.
- `private.patrol_schedule`: espera a que cierre la del modo anterior. `private.patrol_schedule_one`: el freno por modo, el horario del puesto y quién la tiene.
- `private.trg_patrol_inherit`: hereda también la de todo el sitio, y nunca una vencida.
- `private.patrol_notify`: "(foto en cada punto)" o "(QR en cada punto)" según la ronda.
- `private.patrol_open_rounds`: el nombre de quien está a cargo.
- `private.patrol_my_missed`: marca "dos seguidas" solo por alertas de ronda, no por la de "Puesto sin guarda".
- `lib/screens/sites/patrol.dart` y `lib/widgets/aviso_ronda_en_curso.dart`: el aviso al apagar o cambiar, y la tarjeta que dice que la ronda sigue.
- `supabase/tests/una_regla_un_dueno.sql`: las dueñas. Las pruebas de rondas que esperan la cancelación, con la regla nueva.
- `docs/guarda-y-rondas.md`, `docs/mapa-de-pantallas.md`, `docs/disenos/vista-editar-recorridos.md`.
- Las funciones nuevas del esquema `private` no las puede llamar nadie desde fuera.

`public.patrol_scan` y `public.patrol_photo` no cambian: ya reciben la lectura con las rondas apagadas, y no miran si el sitio es de foto o QR. `public.site_rounds` ya muestra la ronda en curso con las rondas apagadas.

## La vista 3D
La lleva otro hilo, y este PR no toca `lib/vista/`. Su frase "La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio." deja de ser verdad. **Este PR no se fusiona hasta que ese hilo tenga listo el cambio**, con el mismo aviso, para publicar los dos seguidos.

## Mensajes que ve cada rol
El aviso a quien cambia tiene un título según cómo está la ronda, un renglón de estado y uno del cambio.

| Cómo está la ronda | Título | Renglón de estado |
|---|---|---|
| Beto la está haciendo | "Beto está haciendo una ronda" | "Lleva 1 de 3 puntos y la termina como empezó, con foto. Si le falta alguno, se avisará." |
| En plazo, sin guarda en ese momento | "Hay una ronda en curso en Garita, sin guarda en este momento" | "Lleva 1 de 3 puntos. Quien reciba el puesto la termina como empezó, con foto. Si falta alguno, se avisará." |
| Ya venció y espera al teléfono | "La ronda de Beto aún no se cierra" | "Ya venció, con 1 de 3 puntos. Se revisará cuando su teléfono vuelva a reportar. Si falta alguno, se avisará." |
| Varias a la vez | "Hay 2 rondas en curso" | "Garita: Beto, 1 de 3 puntos", "Patio: Juan, 2 de 2 puntos", "Terminan como empezaron. Si a alguna le falta un punto, se avisará." |

| Qué cambia | Renglón del cambio | Botones |
|---|---|---|
| Apagar | "No saldrán rondas nuevas. Si esta queda incompleta, el aviso dirá que usted las apagó." Si todas ya vencieron, solo la primera frase | "Volver" y "Apagar" |
| Foto o QR | "La siguiente ya sale con QR." (o "con foto.") | "Volver" y "Cambiar" |
| Por puesto, o una sola | "Las rondas por puesto empiezan cuando esta termine." (o "La ronda única empieza cuando estas terminen.") | "Volver" y "Cambiar" |
| Fijo o al azar | "El horario nuevo vale desde la ronda siguiente." | "Volver" y "Cambiar" |

| Quién | Cuándo | Qué ve |
|---|---|---|
| Administración o supervisor del sitio | No hay señal al preguntar | "No se pudo guardar. Revise la señal e intente otra vez." |
| Los mismos | Tarjeta del sitio, apagadas con una en curso | "Apagadas · termina la ronda en curso (1 de 3)" |
| Guarda | Apagan o cambian a media ronda | Nada cambia: sigue con su ronda, sus puntos y su cámara o su QR |
| Guarda que recibe, sitio de una sola ronda | Hereda la ronda a medias | La ve en su lista con lo que falta; a mitad del plazo, el recordatorio de hoy le llega a él |
| Supervisor, monitoreo y administración | Vence incompleta tras apagar | "Ronda incompleta", "Ronda de 2:00 PM a 2:30 PM · 1 de 3 puntos · faltan: Patio, Bodega · Josselyn apagó las rondas a las 2:10 PM" |
| Los mismos | Beto se fue sin terminar y Juan recibió | "Ronda incompleta", a nombre de Juan, "… 1 de 3 puntos · faltan: Patio, Bodega · escanearon: Beto 1 · relevo: Juan recibió 2:12 PM" |
| Los mismos | Beto se fue sin terminar y el puesto quedó solo | No suena otra. En la de "Puesto sin guarda": "Ronda de 2:00 PM a 2:30 PM sin terminar: 1 de 3 puntos · faltan: Patio, Bodega" |

## Por confirmar con Isaac
Pregunta hecha el 26 de diciembre, con esta recomendación: **una ronda a medias avisa siempre**, también si Beto entrega el puesto o lo quitan, y también en sitios de una sola ronda; solo la cancelan apagar el sitio o el módulo. Cambia la sección 1 y R8 del contrato, y hace sonar rondas que hoy se borran. No se programa sin su respuesta; si dice que no, este diseño se corrige y se revisa otra vez.

## Decidido por Claude
Se le muestran a Isaac antes de fusionar.
- Lo que Isaac decidió para apagar y para foto o QR se aplica igual al modo por puesto y al horario fijo o al azar: hoy los cuatro cancelan en la misma línea.
- Si el puesto quedó solo, la ronda se anota en la alerta que ya existe y no suena otra.
- No nace una ronda que vencería con el puesto ya fuera de horario.
- En sitios de una sola ronda, quien recibe la hereda con al menos 10 minutos, como ya pasa por puesto.
- El nombre de quien apagó sale en la alerta; el de quien cambió lo demás queda en la bitácora, como hoy.
- Al cambiar el modo por puesto, las rondas nuevas esperan a que cierre la que está en plazo.

## Lo que no entra aquí
- Cambiar entre "Validar GPS" y "Solo registrar" vale de inmediato para la ronda en curso, como hoy. No la cancela.

## Publicación con gente adentro
Una migración. Toma `public.patrol_rounds` como `20261226064100_ronda_completa.sql`: espera 2 segundos, suelta y vuelve a intentar. A las rondas en curso les anota el método que tiene hoy su sitio; las cerradas quedan sin él. No toca alertas ni pánico. La app instalada del guarda sigue sirviendo: ya muestra la ronda que le manda la base, aunque estén apagadas. El aviso necesita la web o el APK nuevos; con la app vieja, la ronda tampoco se cancela.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Lee A; apagan; el guarda la sigue viendo, lee B y C: hecha, sin alerta. No nace otra. Por puesto y por sitio. Con el código de antes se cancela | `supabase/tests/apagar_con_ronda.sql` |
| C2 | Lee A; apagan; vence: "Ronda incompleta", 1 de 3, con quién las apagó y a qué hora, a los mismos de siempre. Sin leer nada: "Ronda no hecha" | `supabase/tests/apagar_con_ronda.sql` |
| C3 | Apagan y vuelven a encender a media ronda: es la misma ronda, no nace otra al lado, y si vence incompleta dice quién las apagó. Apagan dos veces: la última | `supabase/tests/apagar_con_ronda.sql` |
| C4 | Cambian de foto a QR y de QR a foto: el guarda la termina como empezó, sus avisos lo dicen así y cuenta. La siguiente sale con lo nuevo | `supabase/tests/apagar_con_ronda.sql` |
| C5 | De una sola a por puesto, y al revés: la que está en curso se termina y se juzga; las nuevas nacen cuando cierra. Con una vencida que espera al teléfono nacen todas, también la de "Todo el sitio" | `supabase/tests/apagar_con_ronda.sql` |
| C6 | De fijo a al azar y al revés: la ronda en curso sigue | `supabase/tests/apagar_con_ronda.sql` |
| C7 | Beto deja el puesto sin terminar y hay "Puesto sin guarda" abierta desde antes de vencer: la ronda queda no hecha, anotada en esa alerta, y no suena otra. Con los cinco finales: entrega, le cierran el turno, el sistema lo libera, la recepción caduca y se va quien cubría. Por puesto y por sitio | `supabase/tests/apagar_con_ronda.sql` |
| C8 | Los mismos cinco finales sin esa alerta (la cerraron, el reloj de la ronda pasó antes, o nació después de vencer): suena la de la ronda. Nunca quedan sin ninguna | `supabase/tests/apagar_con_ronda.sql` |
| C9 | Relevo con dos minutos en medio y el reloj pasa en ese hueco: la ronda sigue y es de quien recibe; el recordatorio le llega a él y la alerta dice quién leyó y quién recibió. Por puesto y por sitio. En un sitio con dos guardas, si quien la tiene sigue, el recibo del otro no la cambia | `supabase/tests/apagar_con_ronda.sql` |
| C10 | Vencida y en espera por "Sin señales"; después liberan el puesto o lo recibe Juan: no se cancela, no se alarga, no pasa a Juan, y se juzga al volver el teléfono o a las 12 horas | `supabase/tests/apagar_con_ronda.sql` |
| C11 | Apagan el módulo o el sitio: se cancela, sin alerta; el módulo de una empresa no toca las rondas de otra. Quitan el puesto un minuto después de que Beto entrega: no se cancela y sale su alerta | `supabase/tests/apagar_con_ronda.sql` |
| C12 | Apagadas y con una ronda ya no hecha: el guarda conserva su aviso hasta que se cierre la alerta | `supabase/tests/apagar_con_ronda.sql` |
| C13 | Con dos guardas por puesto, cada uno ve solo la suya; quien no tiene ninguna ve la de todo el sitio; nadie de otra empresa ve nada | `supabase/tests/apagar_con_ronda.sql` |
| C14 | Guardar solo cada cuánto, plazo o GPS no toca la ronda en curso ni anota que las apagaron | `supabase/tests/apagar_con_ronda.sql` |
| C15 | Falla si otra función cancela rondas, busca por su cuenta la ronda de quien pregunta o decide quién tiene una ronda | `supabase/tests/una_regla_un_dueno.sql` |
| C16 | Dos conexiones: apagan mientras el reloj cierra. La ronda queda en un solo estado y nadie espera sin fin | `supabase/tests/dos_conexiones/ronda_y_puntos.sh` |
| C17 | Al publicar, una ronda en curso conserva sus puntos y anota el método de su sitio; las cerradas no cambian | `supabase/tests/apagar_con_ronda.sql` |
| C18 | Apagar o cambiar con una ronda en curso muestra el aviso; "Volver" no cambia nada y "Apagar" sí. Sin ronda en curso no sale. Sin señal, no cambia y lo dice | `test/aviso_ronda_en_curso_test.dart` |
| C19 | La tarjeta del sitio dice que las rondas están apagadas y que termina la que está en curso | `test/aviso_ronda_en_curso_test.dart` |
| C20 | Las dueñas nuevas no las puede llamar nadie desde fuera | `supabase/tests/apagar_con_ronda.sql` |
| C21 | Puesto con horario hasta las 6 PM: no nace una ronda que vencería después; la que cabe, sí. Puesto de 24 horas o sin turnos cargados: igual que hoy | `supabase/tests/apagar_con_ronda.sql` |
| C22 | Apagan una que ya venció y espera al teléfono: la alerta no dice quién las apagó | `supabase/tests/apagar_con_ronda.sql` |
