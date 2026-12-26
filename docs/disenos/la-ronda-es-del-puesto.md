# Diseño: la ronda es del puesto

Contrato de rondas v1.2: R1, R2, R4, R5, R7, R8 y R10. Cambia R1 y R8 y agrega R13. Reemplaza `apagar-con-ronda-en-curso.md`, aprobado y sin programar. Isaac, 26 de diciembre: **"Las rondas pertenecen al puesto, 1 puesto 1 guarda. No entiendo. Seguimos así y caemos con parches"**.

**Depende del paso 2 de la regla del puesto (PR 224):** `private.post_people_at(puesto, hora)` dice quién lo tenía y quién lo cubría, desde cuándo, sin contar a quien cubría y ya se había ido, y contesta igual aunque se pregunte después. La escribe ese paso; rondas solo la llama y no se programa hasta que esté publicado. Si ese paso cambia lo que contesta, este documento se revisa otra vez.

## La regla
1. Toda ronda es de un puesto. No hay ronda "de todo el sitio".
2. Responde quien tiene el puesto. Si alguien lo cubre, es quien cubre.
3. Si el puesto cambia de manos, la ronda sigue en el puesto.
4. Nace una vez y termina como nació: hecha o avisada. Solo se cancela si apagan el sitio o el módulo.

## Causa raíz
Hoy hay **dos clases de ronda**: la del puesto y una única para todo el sitio. La única no es de nadie en particular, así que hubo que inventar de quién era: el último que entró. Cada función lo resolvió por su lado, y cuatro la **cancelan sin avisar** cuando no saben qué hacer: `public.save_patrol_settings`, `private.patrol_tick`, `public.set_company_module` y `private.trg_site_post_deactivate`. De ahí que apagar las rondas, cambiar de foto a QR o entregar el puesto borre una ronda a medias.

El diseño anterior conservaba las dos clases y les buscaba dueño. De la única salían las preguntas que se le hicieron a Isaac sobre a quién le pasaba y a quién le tocaba.

## Función dueña de la regla
- Quién tenía o cubría un puesto a una hora: `private.post_people_at`
- De qué puesto es un punto que no tiene: `private.patrol_points_settle`

`private.post_people_at` devuelve a lo sumo a quien cubre y a quien lo tiene, en ese orden. De cada quien dice si lo tiene o lo cubre y desde qué hora. **La ronda es del primero, y solo suya: la ve, le suena y responde por ella**; el orden no decide quién responde por el puesto en lo demás, que es del PR 224. Quien cubre cuenta desde la hora en que empieza lo que cubre, aunque llegue antes. **Cuándo deja de tener el puesto alguien, y si vuelve al titular, es una pregunta del puesto y no de rondas:** la contesta esa función, y así "Ronda no hecha", "Puesto sin guarda" y las fotos dicen lo mismo. Al cerrar la ronda queda anotado quién respondía (`guard_id`) y no se vuelve a preguntar.

`private.patrol_points_settle` recibe un sitio: si tiene un solo puesto activo, le da los puntos sin puesto; con varios o ninguno, no toca nada. Corre al publicar, al guardar puntos, al encender y al crear, quitar o reactivar un puesto. Esto último, con el disparador nuevo `private.trg_patrol_points_settle` de `public.site_posts`, que corre al terminar de guardar la ficha: quitar Patio y crear Piscina a la vez no le pasa nada a Garita.

## Lo que decidió Isaac y sigue igual
El 26 de diciembre, en tarjetas:
- Apagar o cambiar con una a medias: **"Termina, y si falta algo avisa"**, y el aviso dice quién las apagó.
- **"Sí, avisa siempre"**, aunque Beto entregue o quiten su puesto. Si el puesto quedó solo, va en esa alerta.
- A quien cubre le tocan: **"Sí, mientras esté cubriendo"**, también si se queda esperando al relevo.
- Pasadas 14 horas sin turno cargado: **"Sí, mientras tenga el puesto"**.
- **"Quien quita las rondas le debe salir un mensaje del sistema que alguien está realizando esa ronda."**

**Dejan de hacer falta**, porque eran de la ronda única: "A quien quede en el sitio" y "A otro guarda que siga en turno".

**Supuesto, sin respuesta de Isaac:** de su regla se saca que la ronda de todo el sitio desaparece y que cada punto queda en un puesto. Se le dijo en el chat y no ha contestado. Antes de fusionar el código se le muestra el resultado.

## Cambio del contrato de rondas
El texto nuevo va en `contrato-rondas.md` con la marca "la app aún no lo cumple: PR 277", que se quita al publicar. La versión anterior se conserva entera en `contratos-anteriores/`. Lo que sale de que no haya ronda de todo el sitio va ahí como "sin confirmar", igual que aquí.

| | Decía (v1.2) | Dirá |
|---|---|---|
| R1 | "La ronda es del PUESTO, no de la persona; nadie carga la culpa de otro (el detalle de la alerta dice quién escaneó qué y cuándo hubo relevo)." | Lo mismo, y: "Toda ronda es de un puesto; no hay ronda de todo el sitio. Responde quien lo tiene al vencer o, si alguien lo cubre, quien cubre." |
| R8 | "Sitio sin zonas funciona exactamente igual que siempre (compatibilidad con APK viejos; no se quitan parámetros de funciones)." | "Un sitio de un solo puesto tiene una sola ronda, con todos sus puntos. Los APK viejos siguen funcionando; no se quitan parámetros de funciones." |
| R13 | No existe | "Una ronda que nació termina hecha o avisada, con el método y los puntos con que nació. Solo la cancela apagar el sitio o el módulo." |
| H13 | "Una ronda se cancela en silencio si el puesto queda 15 min sin nadie. Es intencional" | Resuelto por R13: se anota en "Puesto sin guarda" o suena la suya |
| Sección 1 | "null = "Todo el sitio", regla de siempre"; "sus puntos pasan a "Todo el sitio"" | Quedan "Sin puesto" y no salen en rondas |

## Cómo desaparece la ronda única
Medido en la base real el 26 de diciembre, solo lectura: **ningún sitio tiene rondas encendidas y no hay ninguna abierta.** La ronda única se usó en uno, Casa, de Seguridad Guatemala: seis rondas, la última el 18 de diciembre. Tiene un puesto y dos puntos sin puesto.

| Situación | Qué pasa |
|---|---|
| Sitio con un solo puesto | Sus puntos sin puesto pasan a ese puesto. El guarda hace la misma ronda de siempre |
| Sitio con varios puestos y puntos sin puesto | No se adivina: quedan "Sin puesto" (`post_id` vacío, como hoy), a la vista, y no salen en ninguna ronda. Con uno así no se pueden encender las rondas. Si ya estaban encendidas, siguen, y se puede cambiar el horario o el plazo |
| Quitan un puesto | Si queda uno solo, hereda sus puntos desde la ronda siguiente. Si quedan varios, quedan "Sin puesto", con el mismo aviso. Hoy pasaban a "Todo el sitio" |
| Sitio sin puestos | No se pueden encender: primero se crea el puesto, que recibe los puntos que ya había |
| App o APK viejos | El guarda no nota nada: recibe la ronda de su puesto con los mismos datos. A la administración, el interruptor "Rondas por zona" le queda encendido aunque lo apague |
| Rondas únicas ya cerradas | Se quedan en el historial, con su nombre de entonces |

## Qué pasa si
Beto tiene Garita y una ronda de 2:00 a 2:30 a medias.

| A las 2:10 | De quién es al vencer | Si queda incompleta |
|---|---|---|
| Pedro recibe Garita, con o sin entrega de Beto | De Pedro | "Ronda incompleta", a nombre de Pedro |
| Sahir llega a cubrir, o se queda esperando al relevo | De Sahir | A nombre de Sahir |
| Sahir cubría, y termina o se va sin avisar antes de las 2:30, con Beto todavía en Garita | De Beto: la ronda vuelve a su lista y le suena lo que falte | A nombre de Beto; la alerta dice quién leyó qué |
| Beto entrega y nadie recibe, le cierran el turno o pasa a otro puesto | De nadie | Se anota en "Puesto sin guarda" |
| Se va sin entregar | De Beto | Se anota en "Puesto sin guarda" |
| Entrega y después quitan Garita | De nadie | "Ronda incompleta", "nadie tenía el puesto al vencer" |
| Su teléfono queda sin señal | De Beto | Espera hasta 12 horas, mientras Beto siga con el puesto. Si otro lo recibe o llega a cubrirlo, se juzga ya, a nombre de Beto, y a quien llegó le nace la suya. Lo que ese teléfono traiga después queda "por revisar", como hoy |
| Apagan las rondas, o cambian foto, QR u horario | De Beto; termina como empezó | "Ronda incompleta"; si las apagaron, dice quién y a qué hora |
| Apagan el sitio o el módulo | Se cancela | Ninguna |
| Cualquiera de estas, pero a las 2:31 | De Beto | A nombre de Beto |

**Una sola alerta por hecho.** Si el puesto quedó solo **antes de vencer la ronda** y su "Puesto sin guarda" sigue abierta, la ronda se anota en su historia y no suena otra. Si esa alerta está por salir en ese minuto, espera a la vuelta siguiente del reloj. Si no hay alerta abierta, suena la de la ronda: nunca quedan las dos calladas. La ronda guarda en cuál se anotó (`noted_alert_id`): si después entran las lecturas que faltaban, `private.patrol_record` agrega ahí, una vez, "Escaneos completos recibidos" con su hora y "por revisar", igual que hoy en la alerta de ronda. Que está solo y cuál es su alerta lo dicen `private.post_empty` y `private.post_empty_case`.

**"Dos rondas seguidas", en rojo,** mira la ronda anterior del puesto y solo se salta la cancelada, como hoy, y la que se anotó en "Puesto sin guarda". Una hecha en medio corta la cuenta. Así, la primera incompleta de Juan sale naranja. El guarda tampoco la ve entre sus rondas no hechas.

**Una ronda, una persona.** Mientras Sahir cubre Garita, el puesto es de Sahir: el inicio, el recordatorio y "RONDA NO HECHA" le suenan solo a Sahir, y Beto deja de verla con un mensaje que se lo dice. Lo que Beto lea o tenga guardado en su teléfono también cuenta para la ronda, y la alerta dice quién leyó qué.

**A quien ya no tiene el puesto no le suena nada de la ronda.** Si Beto respondía al vencer y entregó a las 2:31, "RONDA NO HECHA" no le suena a Beto ni a Pedro: la alerta ya la tiene el supervisor, a nombre de Beto. Si se anotó en "Puesto sin guarda", tampoco suena.

**Cuándo nace.** Si alguien tiene o cubre el puesto, no está solo, y el puesto pide guarda ahora y a la hora de vencer (`private.post_needs_guard`).

**Eva tiene Portón y cubre Garita.** Las dos rondas son suyas: ve primero la que vence antes y, al terminarla, la otra.

**Quien recibe con menos de 10 minutos** tiene 10, una vez, como hoy. Se corrige que una ronda ya vencida también se alargara.

## Qué se borra
- `private.patrol_people`, `private.patrol_my_post`, `private.patrol_zoned`: completas. Las reemplaza la dueña.
- `private.patrol_schedule`: su rama de ronda única.
- `private.patrol_schedule_one`: su rama sin puesto y su lectura de `private.photo_duty`.
- `private.patrol_tick`: sus dos cancelaciones, que quedan en una sola por sitio o módulo apagado, y su cambio de dueño.
- `private.trg_patrol_inherit`: su cambio de dueño. Solo le queda el plazo de 10 minutos.
- `public.save_patrol_settings`: su cancelación y el modo por zona.
- `public.set_company_module` y `private.trg_site_post_deactivate`: su cancelación de rondas.
- `public.patrol_guard_state`: sus tres búsquedas de la ronda, que quedan en una, y su salida con las rondas apagadas.
- `private.patrol_points_for`, `private.patrol_round_point_ids`, `private.patrol_round_for`, `private.patrol_round_left`, `private.patrol_notify`, `private.patrol_alarm_missed` y `private.patrol_open_rounds`: su rama de ronda única, y la última también su lectura de `private.photo_duty`.
- `lib/screens/sites/patrol.dart`: el interruptor "Rondas por zona", la opción "Todo el sitio" y las frases "se cancela sin alerta".

**Frente al diseño anterior** ya no hacen falta: `patrol_round_owner`, `patrol_void`, `patrol_my_round`; tres de las cinco columnas nuevas de la ronda; el índice nuevo; la espera al cambiar de modo; pasar la ronda a otro puesto; elegir para quién nace, y la lista de a quién se le recordó. De 24 casos quedan 15.

## Qué más cambia
- `public.patrol_rounds`: columna `method`, que anota al nacer `private.trg_patrol_round_points`, y `noted_alert_id`, que anota `private.patrol_tick` y lee `private.patrol_record`. `guard_id` se anota al cerrar con quien respondía al vencer.
- `public.patrol_settings`: columnas `disabled_at` y `disabled_by`, que escribe `public.save_patrol_settings`.
- `private.patrol_round_left`: si quitaron el puesto de la ronda, dice "(quitaron el puesto con la ronda abierta)" y no que pasaron el punto a otro.
- `private.patrol_notify` y `private.patrol_alarm_missed`: le suenan a una sola persona, la que dice la dueña en ese momento; la segunda, además, solo si es quien respondía al vencer.
- `public.patrol_guard_state`: le da la ronda a esa misma persona, y al que la tenía le dice quién cubre, o que la ronda volvió a ser suya.
- `private.patrol_can_scan`, `public.patrol_status` y `public.site_rounds`: le preguntan a la dueña. Las llaves que leen las apps viejas siguen y dicen siempre "por puesto".
- `public.save_patrol_points` y `public.save_patrol_settings` llaman a `private.patrol_points_settle`. Con varios puestos, una app vieja que mande "Todo el sitio" no recibe error: el punto queda "Sin puesto".
- `by_zone` y `zoned` quedan escritas en `true` para las apps viejas y el historial. Ninguna función decide con ellas.
- `lib/widgets/aviso_ronda_en_curso.dart`: el aviso al apagar o cambiar. `lib/screens/guard/guard_patrol.dart` y `lib/screens/sites/cover_patrol.dart`: el mensaje del punto sin puesto.
- `supabase/staging/demo-viva.sql`, las pruebas de rondas, `supabase/tests/una_regla_un_dueno.sql` (la dueña, y R20 del PR 224), `docs/guarda-y-rondas.md`, `docs/mapa-de-pantallas.md` y `docs/disenos/vista-editar-recorridos.md`.
- Las funciones nuevas del esquema `private` no las puede llamar nadie desde fuera.

**Vista 3D:** la lleva otro hilo. Tiene que quitar "Todo el sitio", el cambio de modo y su frase "se cancela sin alerta" antes de que este PR se fusione.

## Mensajes que ve cada rol
| Quién | Cuándo | Qué ve |
|---|---|---|
| Administración o supervisor del sitio | Apaga con una en curso | "Beto está haciendo una ronda. Lleva 1 de 3 puntos y la termina como empezó, con foto. Si le falta alguno, se avisará." y "No saldrán rondas nuevas. Si esta queda incompleta, el aviso dirá que usted las apagó." Botones "Volver" y "Apagar" |
| Los mismos | Cambia foto, QR u horario con una en curso | La misma primera parte y "La siguiente ya sale con QR." (o "con foto.", o "con el horario nuevo."). Botones "Volver" y "Cambiar" |
| Los mismos | La ronda en curso está sin guarda | "Hay una ronda en curso en Garita, sin guarda en este momento. Quien reciba el puesto la termina." |
| Los mismos | La ronda ya venció y espera al teléfono | "La ronda de Beto ya venció, con 1 de 3 puntos. Se revisará cuando su teléfono vuelva a reportar." |
| Los mismos | Hay varias | "Hay 2 rondas en curso", con un renglón por puesto: "Garita: Beto, 1 de 3 puntos" |
| Los mismos | Sin señal al apagar o cambiar | "No se pudo guardar. Revise la señal e intente otra vez." |
| Los mismos | Apagadas con una en curso | "Apagadas · termina la ronda en curso (1 de 3)" |
| Los mismos | Hay puntos sin puesto | "2 puntos sin puesto: no salen en ninguna ronda. Tóquelos y elija su puesto." |
| Los mismos | Enciende con puntos sin puesto | "Hay 2 puntos sin puesto. Elija de qué puesto es cada uno y vuelva a encender las rondas." |
| Los mismos | Enciende en un sitio sin puestos | "Este sitio no tiene puestos. Cree el puesto del guarda y después encienda las rondas." |
| Guarda | Apagan o cambian a media ronda | Nada cambia: sigue con sus puntos y su cámara o su QR |
| Guarda o quien cubre | Lee un punto sin puesto | "Ese punto no tiene puesto", "No cuenta en su ronda. Avise a su supervisor." Con el APK viejo: "Ese punto es de ningún puesto" |
| Guarda que está en el puesto | Otra persona llega a cubrirlo | "Sahir cubre Garita desde las 2:12 PM. La ronda la termina Sahir." Con el APK viejo, la ronda sale de su lista sin mensaje |
| Guarda que está en el puesto | Quien cubría termina o se va | "Sahir dejó de cubrir Garita a las 2:20 PM. La ronda vuelve a ser suya: faltan 2 puntos." Con el APK viejo, la ronda vuelve a su lista |
| Quien respondía al vencer | Vence incompleta y el puesto sigue siendo suyo | "RONDA NO HECHA · Garita", el mismo aviso de hoy |
| Guarda que recibe Garita | Hay una a medias | La ve en su lista con lo que falta |
| Supervisor, monitoreo y administración | Vence incompleta | "Ronda incompleta · Garita", "Ronda de 2:00 PM a 2:30 PM · 1 de 3 puntos · faltan: Patio, Bodega · escanearon: Beto 1". Según el caso agrega "relevo: Pedro recibió 2:12 PM", "Josselyn apagó las rondas a las 2:10 PM" o "nadie tenía el puesto al vencer" |
| Los mismos | El puesto quedó solo | En la historia de "Puesto sin guarda": "Ronda de 2:00 PM a 2:30 PM sin terminar: 1 de 3 puntos · faltan: Patio, Bodega" |
| Los mismos | Después entran las lecturas que faltaban | En esa misma historia: "Escaneos completos recibidos 3:10 PM: por revisar" |

## Decidido por Claude
Se le muestra a Isaac antes de fusionar. Las cinco primeras cambian el color o a quién le suena algo; cada una dice de qué regla suya sale:
- Ronda única que desaparece: le suena al guarda del puesto que tenga los puntos, y no al último que entró. "Las rondas pertenecen al puesto". Hoy no hay ningún sitio así.
- Mientras Sahir cubre Garita, los avisos son solo de Sahir. Hoy les llegan a los dos. "1 puesto 1 guarda" y "Sí, mientras esté cubriendo".
- No nace una ronda con el puesto solo, fuera de su horario, ni una que venza fuera de él. La ronda es del puesto, y fuera de su horario el puesto no genera alertas.
- "RONDA NO HECHA" le suena a quien respondía, si el puesto sigue siendo suyo. Hoy le suena a quien lo tenga en ese momento. "Las rondas pertenecen al puesto": sin el puesto, ya no hay ronda que hacer.
- Una ronda anotada en "Puesto sin guarda" no cuenta para "Dos rondas seguidas". Hoy sí cuenta la de quien se fue sin entregar. "Si el puesto quedó solo, va en esa alerta": ya avisó ahí.
- Los puntos sin puesto no se reparten solos cuando hay varios puestos.
- Si encienden y apagan otra vez, en la alerta vale el nombre de quien apagó al último.

## Límites
- Si Beto se va caminando en los últimos minutos del plazo, la alerta del puesto tarda más que la de la ronda y salen las dos.
- Una ronda vencida que espera al teléfono detiene las siguientes de ese puesto hasta 12 horas, como hoy, pero solo mientras nadie más lo reciba o lo cubra.

## Lo que no entra aquí
- Las fotos al azar siguen con `private.photo_duty`, y a quién se le cuenta una lectura sin señal justo antes de un relevo: los dos son del paso 2 del PR 224, igual que un relevo recibido sin señal, que hoy figura con hora tardía.

## Publicación con gente adentro
Una migración, después del paso 2 del PR 224. Toma `public.patrol_rounds` y `public.patrol_points` esperando poco, suelta y vuelve a intentar. A una ronda en curso le anota su método. Una ronda única que estuviera abierta (hoy no hay) se cierra como cancelada, con nota en `public.audit_log`. Es la única excepción a "solo se cancela si apagan", una sola vez: moverla a un puesto puede chocar con la que ese puesto ya tiene. Un sitio de varios puestos con las rondas encendidas sigue: las de cada puesto con sus puntos, y los que no tienen puesto dejan de salir, con el aviso a la vista en la ficha. No toca alertas ni pánico. El aviso nuevo necesita la web o el APK nuevos; con los viejos la ronda tampoco se cancela.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Lee A; apagan; la sigue viendo, lee B y C: hecha, sin alerta, y no nace otra. Con el código de antes se cancela | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C2 | Lee A; apagan; vence: "Ronda incompleta" con quién las apagó y a qué hora. Encienden y vuelven a apagar: la última | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C3 | Cambian foto por QR, y fijo por al azar: termina como empezó; la siguiente sale con lo nuevo | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C4 | Cada fila de "Qué pasa si": de quién es antes y al vencer, y una sola alerta donde dice la tabla | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C5 | Un guion arma los órdenes de hasta tres hechos (recibir, entregar, cambiar de puesto, cerrar el turno, llegar y dejar de cubrir), antes y después de vencer. Siempre: responde uno solo, que tenía o cubría el puesto a esa hora; una sola alerta, salvo lo dicho en Límites; y preguntar más tarde contesta lo mismo | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C6 | Cierran "Puesto sin guarda" antes de juzgar la ronda: suena la de la ronda. Una anotada ahí y la siguiente de Juan incompleta: naranja. Dos que sonaron, con una anotada o cancelada en medio: roja; con una hecha en medio: naranja. Beto se va sin entregar y sus lecturas entran después de anotada: "por revisar" en la historia de "Puesto sin guarda", una vez, y la ronda sigue sin cerrarse como hecha | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C7 | Vence en espera por "Sin señales". Nadie llega: se juzga al volver el teléfono o a las 12 horas. Juan recibe, o Sahir llega a cubrir: se juzga en la vuelta siguiente a nombre de Beto, sin alargarse, y a quien llegó le nace la suya | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C8 | "RONDA NO HECHA" suena una vez a Beto si el puesto sigue siendo suyo; a nadie si entregó a las 2:31, si Pedro recibió o Sahir empezó a cubrir después, o si se anotó en "Puesto sin guarda". Apagan el módulo o el sitio: se cancela sin alerta, y no toca a otra empresa | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C9 | Sahir cubre: antes de su hora sigue siendo de Beto; después, inicio, recordatorio y "RONDA NO HECHA" le suenan solo a Sahir, y solo Sahir la ve; Beto ve quién cubre y sus lecturas cuentan. Se queda esperando al relevo: sigue siendo de Sahir. Con Beto todavía en Garita, Sahir se va sin avisar antes de vencer: vuelve a Beto y le suena el recordatorio; se va después de vencer: a nombre de Sahir; se va y regresa antes de vencer: de Sahir; termina de cubrir: vuelve a Beto. Nunca les suena a dos, y preguntar más tarde contesta lo mismo | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C10 | Eva con Portón y Garita: ve la que vence primero y después la otra; lo que lee cuenta en la que toca | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C11 | Nacer: puesto solo, fuera de horario o que cierra antes de vencer, no. Puesto de 24 horas sin turnos cargados, y guarda con más de 14 horas que aún lo tiene, sí | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C12 | Publicar: un solo puesto recibe los puntos; con varios quedan sin puesto y no se puede encender. Una única abierta se cancela con nota, también junto a la de un puesto. Las cerradas no cambian. Quitan Patio y queda Garita: hereda sus puntos. Quitan Patio y crean Piscina a la vez: no. Crean el primer puesto con puntos ya puestos: se puede encender. Encendidas con puntos sin puesto: se guarda el horario. La app vieja que manda `by_zone` en falso no revive la única | `supabase/tests/la_ronda_es_del_puesto.sql` |
| C13 | Falla si otra función cancela rondas, decide con `by_zone` o `zoned`, crea una ronda sin puesto o lee las estancias sin pasar por la dueña | `supabase/tests/una_regla_un_dueno.sql` |
| C14 | Dos conexiones: apagan, o alguien recibe, mientras el reloj cierra. Queda en un solo estado y nadie espera sin fin | `supabase/tests/dos_conexiones/ronda_y_puntos.sh` |
| C15 | Los avisos salen con una ronda en curso; "Volver" no cambia nada; sin señal no cambia y lo dice; los puntos sin puesto se ven; leer uno dice que no tiene puesto | `test/aviso_ronda_en_curso_test.dart` |
