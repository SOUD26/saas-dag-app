# Diseño: una sola respuesta a "¿quién está en el puesto?" (paso 2 de 4)

PR 224, paso 2. La parte 1 (`docs/disenos/estancias-en-el-puesto.md`) ya guarda quién tiene o cubre cada puesto en `public.post_stays`, y nadie lo lee. Aquí lo leen todos. **No trae reglas nuevas**: cambia de dónde sale la respuesta, no lo que se hace con ella.

Reemplaza el diseño anterior de este paso, que no pasó dos veces por la misma causa: además de juntar la respuesta, inventaba cuándo termina de cubrir un guarda enviado. Eso no va aquí (ver "Qué no cambia").

Personas de los ejemplos: Ana, Beto, Eva, Juan y Leo son guardas; Sahir es el supervisor.

## Causa raíz

Nace en la base (SQL). Quince funciones contestan por su cuenta quién tiene o cubre un puesto. Cada una vuelve a leer las actas (`post_handovers`), los cierres (`post_holder_ends`) o las llegadas (`shift_events`) con su propia condición, y no contestan lo mismo:

| Función | Qué mira hoy |
|---|---|
| `private.post_occupants` | las últimas actas del puesto, 15 días atrás, con cupo de varios guardas |
| `private.post_holders` | la anterior, y si la recepción venció |
| `private.post_cover` | el turno que dice cubrir y las actas que entraron después |
| `private.post_guards` | las dos anteriores, más "¿recibió después otro puesto?" |
| `private.photo_duty` | la última acta del **sitio**, aunque ya la hayan relevado |
| `private.guard_duty_posts` | las actas de la persona en cada sitio |
| `private.post_held_since` | las actas seguidas de la persona |
| `private.reception_stale` | si una recepción venció a las 14 horas |
| `private.patrol_people` | las llegadas a cubrir, por el turno |
| `private.post_empty` | la última acta, el último cierre y la última cobertura |
| `private.post_manned_since` | actas y llegadas después de una hora |
| `private.relief_check` | la última acta del puesto |
| `private.close_duty_on_deactivation` | la última acta de la persona en cada sitio |
| `private.duty_end` | si hay un acta más nueva en el sitio |
| `private.shift_double` | la última acta de la persona a una hora |

Con eso va pegada otra pregunta: **¿dónde está quien ya llegó a cubrir, en qué sitio y en qué puesto?** Quince funciones la contestan con lo que diga hoy el turno (o el aviso con que lo mandaron), no con el lugar donde llegó:

| Función | Qué le pregunta al turno |
|---|---|
| `private.my_covers` | sitio y puesto. De ahí salen contra qué cerca se mide el teléfono de Sahir, su franja, "Me voy" y qué sitios se le bloquean al llegar |
| `private.guard_turn_site`, `private.guard_covering` | sitio. Contra qué cerca se mide el teléfono de un guarda enviado y qué dice su pantalla |
| `private.cover_release`, `private.cover_stand_down`, `private.cover_end_without_site`, `public.shift_cover_leave` | sitio y puesto de la cobertura que termina |
| `private.cover_fills_post`, `private.alert_who_goes` | qué alerta se da por cubierta |
| `private.cover_off_text`, `private.cover_not_yours` | qué lugar se le dice que ya no cubre |
| `private.cover_off_notify`, `public.my_cover_off_close` | con qué sitio sale ese aviso, y de qué sitio toma el candado al cerrarlo |
| `private.post_no_shift` | si alguien cubrió alguna vez ese puesto |
| `public.guard_place` | si cubre en ese sitio |

El sitio y el puesto son una sola respuesta. Corregir uno y dejar el otro es peor que hoy: el puesto dice "Sahir está" y su teléfono se mide contra la cerca de otro sitio, así que puede irse y nadie se entera.

Fallas que salen de ahí y se ven hoy:
- **Dos puestos a la vez.** Ana recibe en otro sitio sin entregar: la alarma la cuenta en el nuevo, y la tarjeta, el SOS, las fotos y las rondas la siguen teniendo en el viejo.
- **La foto se le pide a quien ya no está.** `private.photo_duty` no mira los cierres: con Ana relevada o con el turno cerrado, le sigue tocando a ella.
- **Editar el turno saca a quien ya está cubriendo.** `private.post_cover` pregunta el puesto al turno: si se lo cambian, Sahir deja de contar sin moverse y sale "Puesto sin guarda" con él ahí.
- **La alerta del otro puesto se da por cubierta.** Con el turno cambiado a Portón, la roja de Portón dice que Sahir lo cubre, y él está en Garita.
- **La roja de un puesto nuevo nace sin el guarda** (pendiente del PR 216). Dos relojes abren la misma falta: uno nombra al guarda del turno y el otro no. Sin él, la alerta no tiene conversación y al guardar "Voy a cubrir" se cierra la pantalla.

## Función dueña de la regla

- Quién está en este puesto: `private.post_people`
- Dónde está quien ya llegó a cubrir, sitio y puesto: `private.cover_place`
- Quién fue el último que estuvo y por qué salió: `private.post_last_out`
- Anotar a quien llegó cuando su turno todavía no tenía puesto: `private.post_stay_place`

## Cómo decide

`private.post_people` sale de la estancia abierta del puesto, y de si la persona sigue ahí según sus reportes (los tiempos de hoy, sin tocar ninguno). Devuelve las nueve columnas que hoy da `private.post_guards`, con el mismo significado y en el mismo orden, y estas al final, para que nadie tenga que volver a las actas:

| Columna nueva | Para qué | Quién la usa |
|---|---|---|
| `held_since` | desde cuándo lo tiene, sin contar las veces que lo volvió a recibir | relevo y cierre de alertas |
| `event_id`, `shift_id`, `cover_until` | qué cobertura es y hasta cuándo va el turno | cubrir y rondas |
| `gone_at`, `inside_at` | cuándo se dio por ido quien cubría y cuándo se le vio adentro por última vez | cierre de coberturas |

`outside` ya existe y no cambia: es verdad solo si el teléfono reportó afuera, no si calló.

`private.cover_place` contesta sitio y puesto juntos: si ya llegó, donde llegó, que quedó guardado; si va en camino, los que dice el turno. Después de llegar **nunca** se le vuelve a preguntar al turno. Si al llegar el turno no decía cuál puesto (sitio de dos), contesta el sitio y ningún puesto, y nadie se lo inventa. **Cuando el turno ya tiene puesto, cuenta ahí, como hoy.** Hoy cuenta porque cada pantalla se lo vuelve a preguntar al turno; con la estancia guardada, alguien tiene que anotarlo, o quedaría peor que hoy. Lo hace `private.post_stay_place`: toma el puesto de `private.shift_post`, sin deducirlo otra vez, y abre la estancia desde que llegó con la única función que las escribe (`private.post_stay_open`). Quién asigna ese puesto, en qué pantalla y qué lee cada uno no se toca aquí: es el PR siguiente ("Qué no cambia").

La corre `private.cover_arrival_tick`, el reloj de cada minuto que ya mira las llegadas. No la corre quien asigna: ahí la fila del turno o de la ficha ya está tomada, y el candado de la persona tiene que ir primero (`supabase/tests/dos_conexiones/orden_de_candados.sh` lo rechazó al probarlo). Por eso tarda hasta un minuto. Por el mismo orden anota a una persona por pasada, la que llegó primero:
- **Dos esperando:** la segunda entra en la pasada siguiente.
- **La primera se fue antes:** su estancia nace ya terminada, no cuenta en ningún lado y sale de la fila.
- **La primera tiene su candado tomado, o la base la rechaza:** se deshace lo suyo, queda escrito en `public.app_errors` y en esa misma pasada se anota a la siguiente. Ella se vuelve a intentar cada minuto. Un candado tomado se espera lo que espera cualquier reloj, 5 segundos.

`private.cover_at_post` es la misma respuesta en forma de pregunta ("¿esta cobertura es de este puesto?") y no decide nada.

`private.post_last_out` contesta quién fue el último y por qué salió. La usan la alarma de puesto vacío y la ronda de todo el sitio, con el mismo orden y las mismas condiciones; la ronda solo mira a los que lo tenían con acta, como hoy.

**Tenerlo no es lo mismo que estar ahí.** La dueña contesta las dos cosas y cada quien usa una:

| Quién pregunta | Usa |
|---|---|
| La alarma "Puesto sin guarda" y todo lo que cuenta presentes | si está (`counts`), con acta o cubriendo |
| Tarjeta, SOS, fotos, visitas y el teléfono del guarda (`private.guard_duty_now`) | quién lo tiene con acta, aunque haya salido o su teléfono haya callado |
| Rondas del puesto | quién lo tiene con acta, y quien cubre mientras dure el turno que cubre |

La recepción vencida a las 14 horas se decide adentro, con la misma cuenta de hoy: desde la última vez que recibió, no desde `held_since` (la falla 70 la cambia el paso siguiente). "¿Recibió después otro puesto?" desaparece: al recibir otro, su estancia ya terminó.

**Las que conservan su nombre no deciden nada.** Solo recortan la respuesta: `private.post_guards` (las nueve columnas de siempre), `private.post_holders` (los que lo tienen, puesto por puesto de un sitio), `private.photo_duty` (de esos, el último que recibió) y `private.guard_post_held` (los puestos de una persona). Se quedan para no tocar el pánico ni a sus otras lectoras, que siguen con el mismo texto. La sección 1 del contrato de turnos dice que el PR 224 borra `post_holders` y `photo_duty`: es el paso 3, junto con lo que las lee.

**Quién puede leer `public.post_stays`.** Las tres dueñas; `private.guard_post_held`, solo para saber en qué puestos preguntar; y dos que preguntan por algo que ya pasó: `private.post_manned_since` (si alguien entró después de una hora) y `private.shift_double` (qué puesto tenía a la hora de llegar). La regla R21 de `supabase/tests/una_regla_un_dueno.sql` tiene esa lista y falla con cualquier otra.

**Quién puede preguntarle el lugar a un turno.** Dos listas cerradas en la misma regla, una para el puesto (`private.shift_post`) y otra para el sitio. Además de `private.cover_place` y `private.post_people`, quedan solo tres clases, y ninguna habla de quien ya llegó. La lista del sitio mira toda función que lea hechos del turno o coberturas y tome el sitio del turno o del hecho, con los nombres cortos que se usan hoy en el código. Con otro nombre corto no la ve; por eso los casos C40 a C46 y C50 se prueban también cambiando el sitio:

| Clase | Funciones |
|---|---|
| Va en camino, en el momento de llegar, o ya llegó y nadie le había asignado puesto (`private.post_stay_place`) | `private.alert_commit`, `private.alert_ladder_tick`, `private.alert_who_goes`, `private.cover_arrival_tick`, `private.cover_arrive_do`, `private.cover_arrive_lock`, `private.cover_decides`, `private.cover_failed_open`, `private.cover_keep`, `private.cover_link`, `private.cover_moved`, `private.cover_next`, `private.cover_on_way`, `private.cover_temp_assign`, `private.cover_was_first`, `private.post_broken`, `private.post_on_way`, `private.post_stay_open`, `private.shift_cover_do`, `public.cover_cant_arrive`, `public.cover_delay`, `public.my_cover_pending`, `public.my_entry_qr`, `public.shift_cover_arrive` |
| Pregunta por el turno, no por una persona | `private.flag_clock_arrivals`, `private.panic_site_for` (su turno propio), `private.post_empty`, `private.post_no_shift`, `private.shift_apply`, `private.shift_at_post`, `private.shift_cover_refusal`, `private.shift_double`, `private.shift_facts`, `private.shift_for`, `private.start_tick`, `private.track_turn`, `private.guard_turn_site` (su turno propio), `public.alert_contacts`, `public.close_shift_absence`, `public.shift_clock_review`, `public.site_cover_shifts` |
| Contesta a quien nunca mandaron | `private.cover_not_yours` |

**La roja del puesto nuevo.** `private.post_empty` devuelve al guarda del turno que nadie recibió, el mismo que nombra `private.start_tick`. Los dos relojes dejan la alerta igual. Juntarlos en una sola pregunta es del paso 3.

## Qué se borra

- `private.post_occupants`, `private.post_cover`, `private.post_held_since`, `private.reception_stale` y `private.guard_duty_posts`.
- La lectura propia de actas, cierres o llegadas en las otras funciones de la tabla.
- El permiso de `anon`, `authenticated` y `service_role` para llamar a `private.photo_duty`: nació abierto y ninguna pantalla lo usa.
- La marca "FALLA CONOCIDA" del paso 2b de `e2e/simulacro.js`: el paso queda exigido por los dos caminos.

## Qué más cambia

Preguntan a la dueña en vez de a las borradas, y hacen lo mismo con la respuesta:
- Recibir y cambiar de puesto: `private.handover_displace`, `private.submit_handover_do`, `public.rotate_post`.
- Cubrir: `private.cover_allowed`, `private.cover_end_without_site`, `private.cover_excess`, `private.cover_leave`, `private.cover_left_check`, `private.cover_relieved_by`, `private.is_relief_for`, `public.my_cover_active`.
- Alertas: `private.post_empty`, `private.post_manned_since`, `private.post_guard_back`, `private.handover_ends`, `private.relief_check`.
- Dónde está quien cubre: las quince de la segunda tabla le preguntan a `private.cover_place`: `private.my_covers`, `private.guard_turn_site`, `private.guard_covering`, `private.cover_release`, `private.cover_stand_down`, `private.cover_end_without_site`, `public.shift_cover_leave`, `private.cover_fills_post`, `private.cover_off_text`, `private.cover_not_yours`, `private.cover_off_notify`, `public.my_cover_off_close`, `private.post_no_shift`, `public.guard_place` y `private.alert_who_goes` (esta, por medio de `private.cover_at_post`). `private.cover_beat_store`, `public.my_cover_active`, `private.cover_leave` y `private.cover_arrive_lock` toman el sitio de `private.my_covers`: quedan bien sin cambiar esa parte.
- El reloj de las llegadas, `private.cover_arrival_tick`: corre primero `private.post_stay_place`. Lo demás que hace queda igual.
- Turno y cuenta: `private.duty_end`, `private.close_duty_on_deactivation`, `private.shift_double`, `public.guard_duty_for_admin`, `public.password_reset_effects`.
- Rondas: `private.patrol_people`, solo la mitad de quien cubre, con la misma ventana de horas; y `private.patrol_tick`, para que la ronda de todo el sitio que ya empezó siga como hoy (ver abajo).
- Recortes de la dueña: `private.post_guards`, `private.post_holders`, `private.photo_duty`, `private.guard_post_held`.

En `private.submit_handover_do` y `public.rotate_post` esas preguntas están en la rama de varios guardas por puesto, que no corre desde el PR 260. La que sí corre, "el turno anterior no entregó", mira la última acta: es qué pasó, y se queda.

Pruebas: las que nombran lo borrado le preguntan a la dueña, sin quitar ningún caso. Las que simulan que pasaron horas cambiando la hora de un acta recargan las estancias con `supabase/tests/dos_conexiones/comun/mover_los_hechos.sql`; la app nunca cambia un acta, así que la base no lo hace sola. La deducción de hoy queda copiada en `supabase/tests/dos_conexiones/comun/deduccion_de_antes.sql`, solo como juez de las pruebas de la parte 1. Dos pruebas de rondas tenían al mismo guarda en dos puestos a la vez: ahora pasa de uno al otro.

**Velocidad.** La dueña guarda su plan en la conexión en vez de armarlo en cada pregunta. En la misma base local, con 60 relevos: la respuesta baja de 13,4 a 0,8 ms, y a quién le llega el SOS (`private.panic_peers`) queda igual (15,6 y 14,0 ms). Sin eso, el SOS subía a 30.

La app no cambia: sin APK nuevo.

## Publicar, y volver atrás

Dos migraciones en el mismo PR (`docs/contrato-y-revision.md` §10):
1. **La primera** crea `private.post_people`, `private.cover_place`, `private.cover_at_post`, `private.post_last_out` y `private.post_stay_place`, carga el pasado y cambia el texto de las demás. No borra nada, y ninguna función cambia sus parámetros ni sus columnas.
2. **La segunda** espera a que termine lo que ya había empezado (el bloque de `20261224213900_que_hecho_es_una_alerta.sql`) y borra las cinco. Si no entra, todo funciona igual sin ella.

Por eso la dueña tiene nombre nuevo. Agregarle columnas a `private.post_guards` obliga a borrarla y crearla, y lo que iba a la mitad falla con "cache lookup failed": salió al ensayarlo.

**Lo que ya empezó** sigue con su texto viejo hasta el final, y todo lo que usa sigue existiendo. En siete situaciones hoy y después contestan distinto. Vale terminar entero de una de las dos formas:

| Acción a medias | Bien con lo de antes | Bien con lo nuevo |
|---|---|---|
| Pedir una foto, o el reloj de fotos | a quien recibió de último en el sitio | a quien además lo sigue teniendo |
| SOS mientras Ana tiene acta en dos sitios | Ana sale en los dos | sale solo en el nuevo |
| El reloj de "Puesto sin guarda", con el turno cambiado | mira el puesto que dice el turno | mira donde llegó |
| El mismo reloj, puesto nuevo | roja sin nombre | roja con el guarda del turno |
| "Llegué" que entra después de haber entregado | cuenta cubriendo | no cuenta |
| Avisos de visitas | a quien recibió de último | a quien además lo sigue teniendo |
| Reporte del teléfono de quien cubre con el turno cambiado de sitio | se mide contra el sitio nuevo | contra el sitio donde llegó; el reporte siguiente ya entra bien |

El SOS sale igual en los dos casos: solo cambia si Ana aparece también en el sitio que dejó.

**El pasado.** La base guarda estancias desde el 26 de diciembre; en la real hay 13, y 169 recepciones sin la suya (29 de diciembre, solo lectura). La primera migración las anota **todas, también las terminadas**, con su hora y su motivo, con la misma función que escribe las de hoy (`private.post_stay_open`). Así "se entregó a las X y nadie lo ha recibido" sigue diciendo lo mismo en un puesto que no se usa desde antes. Nadie queda como presente por eso: en la real no hay ninguna abierta.

**Las alertas abiertas** siguen siendo las mismas, con su llave y su texto, sea cual sea el motivo (C37).

**Con datos de verdad:** el CI la aplica primero en staging, que tiene la copia de la real. Además se aplica a la copia recién sacada de la real, recuperada en un contenedor sin red. Ya se ensayó con el prototipo (ver "Comprobado") y se repite con la migración definitiva antes de fusionar.

**Volver atrás:** una migración que repone los textos de hoy (tomados de la base antes de publicar) y las cinco borradas. No se pierde nada: actas, cierres y llegadas se siguen escribiendo igual y son lo único que esas funciones leen. Lo ya cargado en `public.post_stays` se queda: el texto viejo no lo mira. Lo único que no se repone es el permiso abierto de `private.photo_duty`. El guion se deja escrito y probado en el PR, en `supabase/vuelta-atras/`, fuera de la carpeta de migraciones.

## Qué cambia para la gente

Cada cambio cumple una regla ya decidida: ver "Regla por regla".

| Situación | Hoy | Con esto |
|---|---|---|
| Ana recibe en otro sitio y no entregó Garita | La alarma la cuenta en el nuevo; la tarjeta, el SOS, las fotos y las rondas, en los dos | Solo en el nuevo, en todas partes |
| Sahir ya cubre Garita, en Casa, y alguien le cambia el puesto o el sitio a ese turno | Deja de contar en Garita, aparece en el otro, y su franja, "Me voy" y la bitácora dicen el otro. Con otro sitio, además, su teléfono se mide contra la cerca de allá | Sigue contando en Garita mientras su teléfono diga que está en Casa; si se va, a los 5 minutos deja de contar y nace la roja. Su franja, "Me voy", la bitácora y "Usted ya no cubre" dicen Garita. El otro puesto queda en rojo hasta que alguien llegue |
| Lo mismo con Juan, un guarda enviado | Igual que arriba, y su pantalla dice el otro sitio | Igual que arriba, y su pantalla sigue diciendo Casa |
| Juan, un guarda enviado, cubre Garita, en Casa; le cambian el **sitio** del turno a Norte y toca SOS | El pánico sale en Norte: les suena a los supervisores y a los guardas de Norte, donde él no está | Sale en Casa, donde está: les suena a los supervisores y a los guardas de Casa. Monitoreo y administración, igual que hoy. El de Sahir no cambia: va por la persona, sin sitio |
| Con el turno ya cambiado, la administración quiere quitarle un sitio a Sahir | No le deja quitar el otro, donde no está; Casa sí | Al revés: Casa no, mientras cubre ahí; el otro sí |
| A Sahir le mudan el turno a Bodega, en Norte, cuando iba en camino; llega allá y después Leo recibe Bodega | Sahir sigue contando y nadie le avisa | Queda libre y lee "Leo recibió Bodega", como en cualquier otro caso |
| Sahir llegó a cubrir un turno que no decía cuál puesto (sitio de dos), y después el turno ya lo tiene | Empieza a contar en ese | Igual, a más tardar un minuto después, y desde la hora en que llegó |
| Nadie recibió un puesto nuevo que tenía turno | "Puesto sin guarda", sin decir quién faltó | La misma alerta, a los mismos minutos y a los mismos, con el nombre del guarda del turno y su conversación |
| Juan llegó, lo cambiaron por otro y ya había entregado (D6) | Cuenta cubriendo | No cuenta: entregó |
| Ana recibe otro puesto sin señal, y el acta entra cuando la administración ya le cerró el turno en Garita | El motivo de la roja cambia a "Ana recibió otro puesto" | Sigue diciendo que la administración lo cerró |
| Ana lleva 15 días sin volver a recibir y sin turno | Deja de contar por la fecha del acta | Deja de contar por las 14 horas, como cualquiera; si sigue reportando, sigue |

**Le cierran el turno a Ana, desactivan su cuenta o recibe en otro sitio.** Hoy `private.photo_duty` la sigue dando. Tiene once lectoras:

| Quién la lee | Hoy | Con esto |
|---|---|---|
| Foto pedida sin elegir a quién (`public.photo_request`) | Se le pide a Ana | Al último que recibió y sigue teniendo su puesto. Si nadie lo tiene, no se pide y quien la pide lee "no hay guarda de turno en este sitio ahora" |
| Fotos programadas: nacer, avisar y recordar (`private.photo_schedule`, `private.photo_tick`, `private.photo_notify_one`, `private.photo_remind_due`) | Siguen naciendo para Ana | Para quien sigue. Si no hay nadie, no nacen, y la que esperaba se cancela, como hoy cuando el guarda entrega |
| Pantalla de fotos del administrador (`public.photo_overview`) | "De turno: Ana" | Quien sigue, o nadie |
| "No ha salido" y "Trabajador dentro después del cierre" (`private.overstay_tick`) | El aviso al guarda le llega a Ana | A quien sigue; si no hay nadie, a ningún guarda. La alerta a supervisor, monitoreo y administración sale igual |
| "Marque la salida" (`public.entry_resident_reply`) | Le llega a Ana | A quien sigue; si no hay nadie, a nadie |
| Ronda nueva de todo el sitio (`private.patrol_schedule_one`) | Sigue naciendo para Ana | Para quien sigue; si no hay nadie, no nace (contrato de rondas, "Cuándo no hay ronda") |
| Ronda de todo el sitio que ya empezó (`private.patrol_tick`) | Sigue y, al vencer, avisa | **Igual que hoy.** Sigue y avisa (regla base 9). Solo se cancela si el guarda entregó, también como hoy: eso lo cambia el PR 277 |
| Quién sale en esa ronda (`private.patrol_open_rounds`) | Ana | Quien sigue, o nadie |

La ronda del primer caso suena igual para supervisor, monitoreo y administración. La alarma en el teléfono de Ana ya no le suena si está trabajando en otro sitio.

No cambia a qué rol le suena ninguna alerta, ni sus minutos, ni quién puede hacer algo. Sí cambia **a las personas de qué sitio** les suena el SOS de un guarda enviado cuando le cambiaron el sitio del turno: es la fila de Juan de la primera tabla (C50).

## Regla por regla

Comparado con las 35 reglas base y el contrato de turnos completo, versión del 29 de diciembre. "Igual" quiere decir que hace lo mismo que hoy, cumpla o no la regla. En los archivos marcados con ★ el número de la regla va en el nombre de cada caso. Los archivos están en `supabase/tests/`.

| Regla base | Qué hace este cambio con ella | Queda | Prueba |
|---|---|---|---|
| 1. Un puesto, un guarda por turno | Quien recibe otro puesto deja de contar en el anterior, para todos | La cumple en "quién está". **No cubierto aquí:** que un turno se pueda cargar sin decir su puesto (PR "El turno es del puesto", el siguiente), y el tope de 24 horas de un turno (paso "quién va a cubrir") | ★ C1 a C5, C12, C32 en `quien_esta_en_el_puesto.sql` |
| 3. Nadie ocupa un puesto que no tiene asignado | Si no se sabe el puesto, el sistema no inventa uno. Quién puede recibir no se toca | Igual en recibir (paso 3) | ★ C48 en `quien_cubre_donde_llego.sql` |
| 4. Sin puesto asignado, llama y se lo asignan | Quien ya llegó a cubrir cuenta en cuanto su turno tiene puesto, como hoy | Igual. **Se cumple en el PR siguiente, "El turno es del puesto":** quién asigna, en qué pantalla y qué lee cada uno. Hoy la franja todavía le dice que lo escoja. Que el guarda sin turno no entre: paso 3 | C48 fija lo de hoy, no la regla |
| 5. El puesto es de quien está ahí | Nada en su caso, "Ya no vaya" | Igual, paso 3. Que editar el turno no saque a quien cubre es de R17, abajo | C9, C35 y C40 a C49 prueban el principio, no "Ya no vaya" |
| 6. El horario del puesto decide si hay alerta | Nada; `private.post_needs_guard` no cambia | Igual, paso 3 | ★ C17 en `quien_esta_en_el_puesto.sql` |
| 7 y 8. Rondas del puesto; las hace quien cubre | La ronda pregunta a la dueña | La cumple igual que hoy | C1 a C4 y ★ C8 en `quien_esta_en_el_puesto.sql` ("ronda" es una de las cinco respuestas); `rondas_contrato.sql` |
| 9. Una ronda a medias siempre avisa | Cerrar el turno, desactivar o recibir en otro sitio no la cancela. Entregar sí, como hoy | Igual; lo de entregar, PR 277 | ★ C33 en `quien_esta_en_el_puesto.sql` |
| 11, 12, 13, 15, 16, 18 y 19. Orden, minutos y quién calla una alerta | Nada: ninguna alerta cambia de color, minuto ni rol | Igual | `hecho_antes_y_despues.sql`, `escalera_de_alertas.sql`, `escalera_quien_va.sql` |
| 17. Puesto vacío: roja a los 5 minutos | Nace a los mismos minutos. La del puesto nuevo trae ahora a su guarda: es el pendiente del PR 216 | La cumple cuando hay turno cargado. Sin turno cargado: igual, paso 3 | ★ C13, C16, C29 en `quien_esta_en_el_puesto.sql`; C41, C48 en `quien_cubre_donde_llego.sql`; C36 y C37 en `publicar_con_rojas_abiertas.sh`; `puesto_vacio_siempre_tiene_alerta.sql` |
| 24. En un pánico manda el GPS | El SOS del guarda enviado sale en el sitio donde llegó, no en el que diga ahora el turno | Más cerca. **No cubierto aquí:** comparar el GPS con el sitio, y "no se acerque solo" (hilo de pánico) | ★ C50 en `quien_cubre_donde_llego.sql` |
| 25. Mover a un guarda: el puesto nuevo sigue sin guarda hasta que recibe | Nada: "Mover" todavía no existe. Cambiarle el puesto en la ficha o en el turno no lo cuenta en el nuevo, y sigue así. Al que mandan a cubrir lo cuenta su llegada (R19) | Igual. El botón, los 30 minutos callados y aplazar no tienen PR todavía | ★ C51 en `quien_cubre_donde_llego.sql`; C3 en `quien_esta_en_el_puesto.sql` |
| 27. El turno termina cuando el relevo recibe | Nada: siguen las 14 horas de hoy | **Sigue sin cumplirse** (falla 70, paso "quién va a cubrir"). Las pruebas fijan lo de hoy, no la regla | C14, C30, C31 en `quien_esta_en_el_puesto.sql` |
| 28. El supervisor queda libre cuando llega el relevo | También si le mudaron el turno | La cumple. La pregunta y el motivo al irse: igual, sin PR | ★ C10 en `quien_esta_en_el_puesto.sql`; C43 y C47 en `quien_cubre_donde_llego.sql` |
| 32. Quién entró y qué puesto le toca, no qué teléfono | Nada | Igual (diseño de teléfonos) | `un_telefono_un_usuario.sql` |
| 33. Trabaja sin servidor | Lo que entra tarde se cuenta por lo guardado, en cualquier orden | Igual | ★ C12 en `quien_esta_en_el_puesto.sql`; C23 en `estancias_en_cualquier_orden.sql` |
| 35. El sistema sabe solo que el supervisor llegó | La llegada por GPS no cambia, y sigue valiendo aunque después editen el turno | La cumple en lo que toca. "Llegué" sin GPS (punto 19 de "Sin confirmar"): no se toca, paso "está en el lugar" | ★ C9 en `quien_esta_en_el_puesto.sql`; C40, C47 en `quien_cubre_donde_llego.sql`; la llegada sola, `turno_doble_y_supervisor_cubre.sql` |

No las toca: 2, 10, 14, 20 a 23, 26, 29 a 31 y 34.

| Contrato de turnos | Qué hace este cambio | Prueba |
|---|---|---|
| P1 y R7, una persona, un puesto; responde quien lo tiene | La cumple en alarma, tarjeta, SOS, fotos, visitas y rondas. Eva, con puesto propio y otro cubierto: igual, paso "quién va a cubrir" | C5, ★ C34, C11 en `quien_esta_en_el_puesto.sql` |
| P5, responde hasta que otro lo reciba | Igual: salir o callar no le quita el puesto, solo deja de contar para la alarma | C29 y C30 en `quien_esta_en_el_puesto.sql` |
| P7, R9 y R10, lo que entra tarde | Igual | C12; C23; `estancias_en_el_puesto.sql` |
| R1, una sola fuente | La cumple: es el centro de este cambio | C21 en `una_regla_un_dueno.sql` |
| R2, el teléfono dice lo que dice el servidor | Con el turno cerrado o en otro sitio ya no se cree en Garita | C32 en `quien_esta_en_el_puesto.sql` |
| R15, cerrar turno desde la web | Quien quedó sin puesto ya no recibe fotos ni avisos de visitas | ★ C6, C7 en `quien_esta_en_el_puesto.sql` |
| R16, turno doble | Igual | `turno_doble_y_supervisor_cubre.sql` |
| R17, quien cubre cuenta desde que llega; si pasa a otro puesto deja el anterior | La cumple aunque editen el turno | ★ C8, C13 en `quien_esta_en_el_puesto.sql`; C40 a C48 en `quien_cubre_donde_llego.sql` |
| R18, QR | Igual | `llegada_con_qr.sql` |
| R19, un puesto vacío siempre tiene su roja; el enviado cuenta desde que llega | La cumple, con el guarda del turno en la del puesto nuevo | ★ C5, C16, C29; C37 |
| R20, no se quita el sitio a quien tiene un puesto; "si llegó, su SOS es del sitio" | La cumple con el sitio donde está | ★ C46, C50 en `quien_cubre_donde_llego.sql`; `panico_sin_sitio_y_guarda_con_puesto.sql` |

P2, P3, P4 (parte de entrar), P6, P8 sin turno, P9, R3 a R6, R8 y R11 a R14 no se tocan. Lo que dicen de quién puede entrar es el paso 3.

## Textos que se corrigen en el mismo PR

`docs/modulos-y-turnos.md`, `docs/guarda-y-rondas.md`, `docs/alertas-y-panico.md` y `docs/contrato-y-revision.md` (nombran a las borradas o a la dueña anterior). Del contrato de turnos, fuera del repositorio: sección 1 y las tablas de dueñas de R16 a R20.

## Mensajes

Ninguno nuevo y ningún texto se reescribe. La roja del puesto nuevo dice lo mismo; ahora trae al guarda. Con el turno cambiado, estos nombran el lugar donde la persona está, no el que dice el turno:

| Quién | Qué lee |
|---|---|
| Supervisor o administrador que cubre | "Está cubriendo Garita, Casa desde las 12:30 PM…" · "✋ Usted ya no cubre Garita. Leo recibió Garita a las 12:40 PM. Usted queda libre…" · "Usted dejó de cubrir Garita, Casa a las 12:40 PM" |
| Guarda enviado | En su pantalla, que cubre en Casa; "✋ Usted ya no cubre Garita…" |
| Administración, al quitarle el sitio | "Sahir está cubriendo Garita. No se le puede quitar el sitio hasta que termine de cubrir ese puesto…" |

## Qué no cambia, y por qué

| Se queda | Motivo |
|---|---|
| Cómo termina la cobertura de un guarda enviado; Eva con un puesto propio y otro cubierto | Es "quién va a cubrir", el cambio siguiente. Aquí contesta lo mismo que hoy |
| Las 14 horas (falla 70) | Cambio siguiente |
| Qué coberturas tiene abiertas una persona (`private.my_covers`), cuál manda si un guarda tiene varias (`private.guard_covering`) y si pesa más su turno propio (`private.guard_turn_site`) | Es "quién va a cubrir". Aquí solo se corrige el lugar |
| Fotos y visitas toman a una sola persona por sitio | Regla base 1: lo cambia el paso 3 |
| El cupo de `private.handover_displace` y `private.submit_handover_do` | Es "¿cabe uno más?", no quién está. Un puesto ya lleva uno solo (PR 260); las líneas viejas salen con las demás que lo leen, en el paso 3 |
| Qué teléfono es el del turno | Tiene su propia dueña y su propio diseño |
| `private.patrol_round_for`, `private.track_turn`, `private.track_round` | Preguntan dónde estaba alguien a la hora en que **tocó** el punto; la estancia guarda la hora de entrada. Las lleva el PR 277 |
| **Sahir sigue contando en un puesto que otro ya recibió.** Beto recibió Portón y después el turno que cubre Sahir queda en Portón: cuentan los dos, y si Beto entrega, no hay roja | Es una falla de hoy contra R17 ("queda libre si otro lo recibe"). Va con ese nombre a la lista del paso "quién va a cubrir", que decide quién sobra |
| Que un turno se pueda cargar sin decir su puesto, y qué pasa con quien llega a uno así (regla base 4) | Va entero en su propio PR, el siguiente: "El turno es del puesto". Ahí van quién asigna, en qué pantalla y en la ficha de quién (hoy solo sirve la de quien faltó, y ninguna pantalla lo pone en el turno), qué lee quien asigna, qué lee quien espera (el guarda enviado no tiene franja) y la nota en la bitácora. Rechazar el turno aquí dejaría a Josselyn sin poder guardar, porque su pantalla no pregunta el puesto. En la real no hay hoy ningún turno así por venir: los dos que faltan son de sitios de un solo puesto, y no hay sitio activo con dos. A los viejos no se les inventa puesto |
| `private.patrol_tick`: 15 minutos después de un cambio de guarda | Es un plazo desde un acta, no quién está |
| `private.guard_duty_lost`, `public.guard_duty_ended`, `public.my_cover_off`, `private.cover_was_first`, `private.shift_end_close`, y lo que leen de las actas `private.cover_release`, `private.cover_off_text`, `private.alert_who_goes` y `private.post_no_shift`; la última acta en `public.guard_context` | Cuentan qué pasó (quién lo relevó, a qué hora, qué dijo el acta), no quién está |
| "¿Falta alguien?", el letrero "Sin guarda" del tablero y `private.post_short_tick` | Paso 3 |
| Lo que dice el **turno** en el tablero ("lo cubre Sahir") aunque se lo hayan cambiado | Habla del turno, no del puesto. El puesto sale en rojo |
| El código del pánico: `private.panic_site_for`, `private.panic_peers` y lo demás | Mismo texto. Recibe la lista corregida de `private.post_holders` y el sitio corregido de `private.guard_post_held`; lo que eso cambia está en "Qué cambia para la gente" |
| Mandar a otra persona por el turno que Sahir ya cubre | Se rechaza, como hoy, aunque el turno diga ahora otro puesto. El otro puesto se cubre desde su propia alerta |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Nadie ha recibido Garita: alarma, tarjeta, SOS, foto y ronda dicen que no hay nadie. Ana recibe: las cinco dicen Ana | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C2 | Beto recibe con Ana ahí: las cinco dicen Beto, y la foto sin elegir a quién se le pide a él | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C3 | Beto cambia de Garita a Portón: Garita queda sin nadie y Portón con Beto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C4 | Beto entrega: no queda nadie y no se le pide foto a nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C5 | Ana recibe en otro sitio sin entregar: en Garita ya no está para nadie y en Bodega está para todas; si se pregunta por ella, tiene un solo puesto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C6 | La administración le cierra el turno a Ana: no está y no se le pide foto. Si queda otro guarda en el sitio, se le pide a él | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C7 | Desactivan la cuenta de Ana: no está en ningún puesto | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C8 | Sahir va en camino: no está. Llega: cuenta para la alarma y la ronda. Sin acta no lo tiene a su cargo: ni SOS del puesto ni foto, como hoy | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C9 | Le cambian el puesto al turno que Sahir ya cubre: sigue contando donde está, y no aparece en el otro | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C10 | Leo recibe el puesto que cubre Sahir: Sahir deja de cubrir y las cinco dicen Leo | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C11 | Eva tiene Portón y cubre Garita: cuenta en los dos, como hoy | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C12 | Juan toca "Llegué" sin señal, entrega, y después entra el aviso: ya no está | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C13 | Sahir sale del sitio: a los 4 minutos cuenta, a los 6 no, y si vuelve cuenta otra vez | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C14 | Sin turno, la recepción vence a las 14 horas: a las 13:59 no, a las 14:01 sí | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C15 | Ana vuelve a recibir su puesto dos veces: lo tiene desde la primera | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C16 | Un puesto nuevo que nadie recibió, con turno: por los dos relojes y en los dos órdenes, la alerta trae al guarda del turno, el puesto y la misma falta | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C17 | Un puesto nuevo sin turno: no se nombra a nadie | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C18 | Ningún rol puede llamar a la dueña ni a sus recortes | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C19 | Ninguna función nombra a las cinco borradas | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C20 | Ana recibió hace 16 días: sin turno y sin reportar no cuenta; con turno en curso, sigue siendo su puesto para todas | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C21 | Una función nueva que lea actas, cierres, llegadas o estancias para decidir quién está, o que le pregunte el puesto o el sitio a un turno: el vigilante la encuentra. Y si una de la lista deja de leerlas, pide tacharla | `supabase/tests/una_regla_un_dueno.sql` |
| C22 | Una recepción y una llegada de antes del 26 de diciembre, sin estancia: la migración las anota con su hora, y la dueña las cuenta | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C23 | Todos los órdenes en que pueden entrar los hechos de una persona: la dueña contesta lo que quedó guardado | `supabase/tests/estancias_en_cualquier_orden.sql` |
| C24 | Dos personas reciben, llegan o entregan en el mismo segundo: nadie queda en dos puestos ni se traba | `supabase/tests/dos_conexiones/estancias_a_la_vez.sh` |
| C25 | Se publica con guardas recibiendo y alertas abiertas: ninguna acción falla, ni entre la primera migración y la segunda | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C26 | Las alertas de hoy y las de después son las mismas, salvo el guarda que ahora trae la del puesto nuevo | `supabase/tests/hecho_antes_y_despues.sql` |
| C27 | Cada rol ve lo mismo del mismo puesto. Queda la diferencia ya anotada ahí como pendiente (P5): la tarjeta esconde una recepción vencida y el reloj la ve; es del paso 3 | `supabase/tests/coherencia_roles.sql` |
| C29 | Ana sale del sitio a mitad de turno sin entregar: pasado el tiempo rojo no cuenta para la alarma; tarjeta, SOS, foto, ronda y su teléfono la siguen teniendo | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C30 | Ana terminó su turno, no entregó y su teléfono calló hace 6 minutos: lo mismo | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C31 | Ana, sin turno, vuelve a recibir a las 13 horas: a las 15 sigue contando, porque las 14 horas van desde la última vez | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C32 | Lo que cree el teléfono de Ana: Garita; al recibir en otro sitio, el nuevo; con el turno cerrado, ninguno | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C33 | Ronda de todo el sitio a medias y a Ana le cierran el turno, la desactivan o recibe en otro sitio: sigue, y al vencer avisa. Si entrega, se cancela, como hoy | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C34 | Visita que no ha salido y a Ana le cerraron el turno: el aviso le llega a Beto, que sigue en Portón. Sin nadie, a ningún guarda, y la alerta sale igual | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C35 | Le cambian el puesto al turno que Sahir cubre: su franja sigue diciendo Garita, "Me voy" termina Garita, y la roja del otro puesto no se cierra diciendo que él lo cubre ni nace otra vez | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C40 | Cambian el puesto, o el sitio, del turno que cubre Sahir, y lo mismo con Juan, un guarda enviado. Sigue reportando desde Casa: a los 14 minutos cuenta en Garita, sin roja, y no aparece en el otro | `supabase/tests/quien_cubre_donde_llego.sql` |
| C41 | Igual, y se va de verdad (a ningún lado, o al sitio que dice ahora el turno): deja de contar en Garita y nace la roja con su nombre | `supabase/tests/quien_cubre_donde_llego.sql` |
| C42 | Igual: la franja de Sahir dice Garita, Casa | `supabase/tests/quien_cubre_donde_llego.sql` |
| C43 | Igual, y Leo recibe Garita: Sahir queda libre y lee "Usted ya no cubre Garita" y "Leo recibió Garita" | `supabase/tests/quien_cubre_donde_llego.sql` |
| C44 | Igual, y toca "Me voy": termina Garita, la bitácora lo anota en Garita, y si vuelve a tocar "Llegué" lee que dejó de cubrir Garita, Casa | `supabase/tests/quien_cubre_donde_llego.sql` |
| C45 | Igual: la roja del otro puesto no dice que Sahir la cubre | `supabase/tests/quien_cubre_donde_llego.sql` |
| C46 | Igual, y le quitan un sitio: Norte se puede, Casa no mientras cubre ahí. Con Sahir ya lejos, quitarle Casa termina su cobertura | `supabase/tests/quien_cubre_donde_llego.sql` |
| C47 | Le mudan el turno de sitio cuando va en camino: llega y cuenta allá, no en Garita. Cuando Leo recibe ese puesto, Sahir queda libre, lee ese puesto y el aviso de su teléfono lleva ese sitio | `supabase/tests/quien_cubre_donde_llego.sql` |
| C48 | Sahir, o Juan, llegó sin que se supiera el puesto: no cuenta en ninguno. El turno ya lo tiene (en el turno, en la ficha de Leo, o queda uno solo): en la siguiente pasada cuenta ahí desde que llegó, y no hay roja. "Me voy" termina ese puesto. Si en el mismo segundo recibe otro, queda solo en ese (`supabase/tests/dos_conexiones/estancias_a_la_vez.sh`) | `supabase/tests/quien_cubre_donde_llego.sql` |
| C52 | Dos esperando a la vez, en el mismo sitio y en sitios distintos: uno por pasada. La primera se fue antes: sale de la fila y la otra entra. La base rechaza a la primera, o su candado está tomado (`supabase/tests/dos_conexiones/estancias_a_la_vez.sh`): la otra entra en esa misma pasada, y ella cuando se pueda | `supabase/tests/quien_cubre_donde_llego.sql` |
| C51 | Ana tiene Garita y la mueven a Portón: Portón sigue sin guarda hasta que ella recibe; entonces cuenta ahí y Garita queda sola | `supabase/tests/quien_cubre_donde_llego.sql` |
| C49 | Juan cubre Garita y le mudan el turno a Norte: su teléfono sigue diciendo Casa y se mide contra Casa, y quien mira su ubicación lee que cubre en Casa | `supabase/tests/quien_cubre_donde_llego.sql` |
| C50 | A Juan, que cubre Garita, le cambian el puesto o el sitio del turno y toca SOS: sale en Casa, donde está. El de Sahir sale por la persona, sin sitio | `supabase/tests/quien_cubre_donde_llego.sql` |
| C36 | El último guarda entregó antes del 26 de diciembre: después de publicar, la roja dice "se entregó a las X y nadie lo ha recibido", con la misma llave | `supabase/tests/dos_conexiones/publicar_con_rojas_abiertas.sh` |
| C37 | Una roja abierta al publicar, por cada motivo: entregó, cambió de puesto, recibió en otro sitio, le cerraron el turno, la desactivaron, salió, calló, se fue quien cubría, pasaron 12 horas desde el turno que cubría, nadie recibió. Sigue siendo una sola, la misma, con su llave y su texto | `supabase/tests/dos_conexiones/publicar_con_rojas_abiertas.sh` |
| C38 | Una acción que preguntó antes de publicar vuelve a preguntar después, en la misma transacción: no da error | `supabase/tests/dos_conexiones/publicar_con_rojas_abiertas.sh` |
| C39 | La vuelta atrás deja los textos de hoy, y las respuestas de cada puesto son las de antes de publicar | `supabase/tests/dos_conexiones/publicar_con_rojas_abiertas.sh` |
| C28 | En la web: "Puesto sin guarda" de un puesto nuevo abre con su conversación, y al guardar "Voy a cubrir" la pantalla sigue abierta, nazca del reloj que nazca | `e2e/simulacro.js` |

## Comprobado antes de pedir la revisión

En una base local, con un prototipo (no está en el repositorio):
- Los casos de `quien_esta_en_el_puesto.sql`: en rojo con lo de hoy C5, C6, C9, C12, C15, C16, C18, C19, C20, C32, C34 y C35; los demás ya están bien hoy y tienen que seguir así. Con el cambio, todos en verde.
- C48 y C52, con la migración definitiva, en verde; al quitarle el candado de la persona, en rojo. El orden de candados, en verde. Con lo de hoy, C48 cuenta igual, y al instante.
- C51 ya está bien hoy y sigue igual.
- C40 a C47, C49 y C50, con el puesto y con el sitio del turno cambiados, y con los reportes entrando por la puerta de verdad del teléfono: todos en verde con el cambio. Con lo de hoy, en rojo los diez.
- C36 y C37: los diez motivos, con las estancias de hoy y sin ninguna. La alerta es la misma en las veinte corridas. Una salió distinta en el ensayo (quien cubría y pasaron 12 horas) y se corrigió.
- C39: repuestos los textos de hoy, las funciones quedan idénticas.
- 124 recorridos de turno completos en las dos versiones, comparando cada alerta, aviso, mensaje y pantalla. Cuatro ya no se pueden armar (piden dos guardas en un puesto). De los otros 120, cambian ocho: tres donde Ana deja el puesto sin entregar (otro sitio, cierre, cuenta desactivada), cuatro donde le cambian el turno a quien ya cubre, y el acta que entra tarde. Las ocho están en la tabla de arriba. Además, la roja del puesto nuevo trae a su guarda. No cuentan dos cosas que ya hoy salen en cualquier orden: el tablero del supervisor entre turnos que empiezan a la misma hora, y los puntos de una ronda sin lugar en la lista.
- La copia de la real del 29 de diciembre: entran las 183 recepciones y las 2 coberturas, cada una con su estancia, y ninguna queda abierta. Ninguna alerta cambia. Con un turno puesto a esa hora en cada puesto activo (dentro de la copia, y deshecho después), los dos puestos de sitios activos que tienen historia dicen el mismo motivo, llave y texto antes y después.
- Las pruebas SQL (unas 150) y siete de dos conexiones (`candado_del_puesto`, `cubrir_a_la_vez`, `estancias_a_la_vez`, `estancias_en_cualquier_orden`, `recibir_y_quitar_del_sitio`, `compromiso_a_la_vez`, `dos_envios_misma_persona`): en verde. `publicar_con_rojas_abiertas` (C36 a C39) pasó con la migración. Las demás de publicar se corren con el código. La única que marca diferencias es `hecho_antes_y_despues.sql`, porque la roja del puesto nuevo ahora trae a su guarda (C26).
