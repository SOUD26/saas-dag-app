# Diseño: cuándo está completa una ronda

Contrato de rondas v1.2: R1, R2, R3, R4, R8, R10 y R11. Un solo tema: qué puntos tiene una ronda y si le falta alguno.

## Causa raíz
**Qué pasa.** Una ronda tiene los puntos A, B y C. Beto lee A y B. Alguien quita A con la ronda en curso. Al vencer, el reloj la da por **hecha**, sin alerta, aunque nadie leyó C. Reproducido en una base local, por puesto y con una ronda por sitio.

**Por qué.** Nace en SQL, y son dos cosas juntas:
1. **Los puntos de una ronda en curso cambian debajo de ella.** `private.patrol_round_point_ids` contesta con los puntos de hoy hasta que la ronda se cierra. Lo ya leído no cambia. Desde ahí, "leídos" y "le tocan" hablan de listas distintas.
2. **"¿Falta alguno?" se decide en tres lugares.** `private.patrol_tick` compara cantidades; `private.patrol_record` y `private.patrol_notify` buscan cada uno los que faltan.

**Qué más sale de la misma causa:**
- Quitar el punto que falta deja la ronda hecha, sin alerta: sirve para tapar un punto sin leer.
- Beto lee A, quitan A, y a la mitad del plazo le suena "No ha marcado ningún punto". Es falso.
- Beto lee C a tiempo y sin señal, quitan C, y al volver la señal la lectura se rechaza y se pierde (contra R3).
- La alerta dice "1 de 0 puntos", y la vista 3D diría "No hizo la ronda" de quien sí leyó.
- Si quitan un punto en el instante en que el reloj cierra, la alerta dice un total y la ronda guarda otro.

## Función dueña de la regla
- Qué puntos le tocan a una ronda nueva: `private.patrol_points_for`
- Qué puntos tiene una ronda ya abierta: `private.patrol_round_point_ids`
- Si le falta alguno, y cuáles: `private.patrol_round_left`
- Para qué ronda cuenta una lectura: `private.patrol_round_for`
- Qué rondas hay en curso en un sitio, para avisar a quien edita: `private.patrol_open_rounds`

## Lo que decidió Isaac
Las dos respuestas son del 26 de diciembre, en el hilo de este PR y en el chat del proyecto:
- Quitan del recorrido el punto que falta: **"Sigue con sus 3 puntos"**. Agregar o quitar vale desde la ronda siguiente; si no lee el tercero, suena "Ronda incompleta" y dice que lo quitaron a media ronda.
- **"Quien quita las rondas le debe salir un mensaje del sistema que alguien está realizando esa ronda."**

## Cómo decide
**La ronda guarda sus puntos al abrirse, no al cerrarse.** Agregar, quitar o pasar un punto a otro puesto vale desde la ronda siguiente.

- `private.patrol_points_for` recibe sitio, puesto y si va por puestos, y da los puntos activos que tocan ahora. El disparador `patrol_round_points` le pregunta al nacer la ronda y anota `point_ids` y `points_total` de esa misma lectura. Si no hay puntos, la ronda no nace. Nadie más los escribe. El lugar de cada punto (`point_spots`) se sigue anotando al cerrar.
- `private.patrol_round_for` recibe punto, persona y hora: la ronda en curso o vencida en cuyo plazo cae la hora y **que tiene ese punto en su lista**. Se lleva, sin cambiarla, la regla de "puesto ajeno" que hoy está dentro de `private.patrol_record`: la persona tiene el puesto ahora, lo cubre, o lo tenía al leer. Si dos rondas pasan (movieron el punto de puesto y ya abrió la del otro), gana **la del puesto que la persona tenía a la hora de la lectura**; si no tenía ninguno de los dos, la del que tiene ahora. La hora de la lectura manda porque la lectura puede llegar mucho después, con la persona ya en otro puesto.
- Así una lectura solo queda en una ronda que tiene ese punto, y contar los leídos da siempre un número de su propia lista, en cualquier pantalla.
- `private.patrol_round_left` dice el total, cuántos y cuáles faltan en su orden, y si está completa: tiene puntos y no falta ninguno. Al que quitaron le agrega "(lo quitaron con la ronda abierta)". En una ronda por puesto, al que ahora es de otro puesto le agrega "(lo pasaron a otro puesto con la ronda abierta)"; en una por sitio no, porque ahí el puesto del punto no cambia nada.

**Recibir una lectura no depende de cómo está el punto hoy.** `public.patrol_scan` y `public.patrol_photo` rechazan un punto desactivado solo si **ninguna ronda de ese sitio lo tuvo nunca**. No hay límite de tiempo: una lectura hecha a tiempo se guarda aunque llegue días después, igual que la de un punto activo. Si cuenta o no lo decide `private.patrol_round_for`, y si la hora es vieja queda "por revisar", como hoy.

**Un punto agregado con la ronda en curso** no está en su lista. Al leerlo, la app le dice "Ese punto es de la próxima ronda": usa la lista `others`, que la app instalada ya sabe mostrar.

**El aviso a quien edita.** Al guardar un cambio que agrega, quita o pasa de puesto un punto, la app pregunta en ese momento a `public.patrol_status` qué rondas hay en curso. Si el cambio toca una, muestra quién la hace, cuántos puntos lleva y qué pasará, con "Guardar" y "Volver". No impide guardar. Si la pregunta falla por falta de señal, no guarda y lo dice. Si una ronda abre justo después del aviso, no pasa nada malo: cada ronda conserva la lista con la que nació. Cambiar el nombre o las instrucciones no avisa.

## Qué se borra
- `private.patrol_tick`: sus cuentas de leídos, total y faltantes, y la comparación de cantidades.
- `private.patrol_record`: su búsqueda de la ronda, la regla de puesto ajeno, su cuenta de faltantes y el total que volvía a contar al cerrar.
- `private.patrol_notify`: sus cuentas de faltantes y de total.
- `private.patrol_schedule_one`: su propia elección y cuenta de los puntos de la ronda nueva.

## Qué más cambia
- `private.trg_patrol_round_points` y el disparador `patrol_round_points` de `public.patrol_rounds`: los puntos al nacer, el lugar al cerrar.
- `public.patrol_scan` y `public.patrol_photo`: el rechazo del punto desactivado.
- `public.patrol_guard_state`: `others` trae también los puntos agregados después, por puesto y por sitio.
- `public.patrol_status`: agrega las rondas en curso. `public.patrol_editor` las recibe de ahí, sin cambiar.
- `lib/screens/sites/patrol.dart`: el aviso antes de guardar.
- `supabase/tests/una_regla_un_dueno.sql`: las cinco dueñas. `supabase/tests/vista_editar_recorridos.sql`: C117 y C118 con la regla nueva. `supabase/tests/demo_viva.sql`: V11 reconoce sus rondas de relleno porque no tienen total, y ahora todas nacen con él; las reconocerá de otra forma y seguirá exigiendo lo mismo.
- `docs/disenos/vista-editar-recorridos.md`, `docs/disenos/vista-ver-su-ronda.md`, `docs/guarda-y-rondas.md` y `docs/mapa-de-pantallas.md`.
- Las funciones nuevas del esquema `private` no las puede llamar nadie desde fuera.

**Quién sigue leyendo por su cuenta, y por qué está bien.** Lista cerrada que cuida C16; ninguna decide si la ronda está completa:
- `public.patrol_status`, `private.patrol_my_missed`, `public.client_patrol_day` y `lib/screens/sites/patrol.dart`: cuentan los leídos para mostrarlos.
- `private.patrol_tick`: cuántos leyó cada guarda, para "escanearon: Beto 1, Juan 1".
- `public.patrol_guard_state` y `public.site_rounds`: dicen de cada punto si se leyó y cuándo.
- `lib/screens/guard/guard_patrol.dart` ("¡Ronda completa!") y `lib/vista/vista_ronda.dart` ("Ronda completa", "No hizo la ronda"): cuentan en la pantalla sobre esa lista de puntos. Como la lista ya no cambia con la ronda abierta, dan lo mismo que la base. No cierran nada: la ronda la cierra la base.

## La vista 3D
La lleva otro hilo, y este PR no toca `lib/vista/`. Dos de sus textos dejan de ser verdad: "Lo que guarde le toca ya a quien la está haciendo" y "Si hay una en curso, saldrá como no hecha". **Este PR no se fusiona hasta que ese hilo tenga listos los textos nuevos y el mismo aviso**, para publicar los dos seguidos. Los textos nuevos están en la tabla.

## Mensajes que ve cada rol
| Quién | Cuándo | Qué ve |
|---|---|---|
| Supervisor, monitoreo y administración | Quitaron A, ya leído, y falta C | "Ronda incompleta", "Ronda de 2:00 PM a 2:30 PM · 2 de 3 puntos · faltan: Bodega" |
| Los mismos | Quitaron el que faltaba | "Ronda incompleta", "… 2 de 3 puntos · faltan: Bodega (lo quitaron con la ronda abierta)" |
| Guarda | Quitan un punto a media ronda | Su lista no cambia: sigue con sus tres puntos y puede leerlos |
| Guarda | Lee uno agregado a media ronda | "Ese punto es de la próxima ronda", "No es de su ronda. Busque los puntos de la lista." |
| Guarda | A la mitad del plazo, con uno leído y después quitado | "Ronda: quedan 15 min", "Faltan 2 puntos." |
| Supervisor, monitoreo y administración | Llega con más de 2 horas de atraso la lectura de un punto ya quitado | La alerta naranja de hoy: "Escaneo de ronda con hora por revisar", "Bodega · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise" |
| Guarda | Venció incompleta | La alarma de hoy, con "2 de 3 puntos" |
| Administración o supervisor que edita | Guarda un cambio de puntos con una ronda en curso | "Beto está haciendo una ronda", "Lleva 2 de 3 puntos y la termina con los que tenía. Si le falta alguno, se avisará. Su cambio vale desde la ronda siguiente." Botones "Guardar" y "Volver" |
| Los mismos | La ronda ya venció y espera al teléfono del guarda | "La ronda de Beto aún no se cierra", con el mismo texto |
| Los mismos | Nadie tiene el puesto en ese momento (entre entrega y recibo) | "Hay una ronda en curso en Garita, sin guarda en este momento", "Lleva 2 de 3 puntos. Quien reciba el puesto la termina con los que tenía. Su cambio vale desde la ronda siguiente." |
| Los mismos | No hay señal al preguntar | "No se pudo guardar. Revise la señal e intente otra vez." |
| Los mismos | Hay varias en curso por puesto | Un renglón por ronda que el cambio toca: "Garita: Beto, 2 de 3 puntos" |
| Los mismos, vista 3D | Hay una ronda en curso | "Hay una ronda en curso: termina con los puntos que tenía. Agregar o quitar vale desde la siguiente." |
| Los mismos, vista 3D | Quitan el último | "Sin puntos no habrá rondas nuevas aquí. La que está en curso termina con los puntos que tenía y, si falta alguno, se avisará." |
| Cliente con detalle | Lista del día | El mismo "2 de 3" |

## Decidido por Claude
Ninguno cambia quién puede, a quién le suena ni quién responde. Se le muestran a Isaac antes de fusionar.
- El aviso de Isaac habla de quien quita las rondas. Aquí se aplica también a agregar, quitar o pasar de puesto un punto. Apagar las rondas y cambiar entre foto y QR lo llevan en el diseño siguiente.
- El aviso informa y deja guardar; no lo impide.
- El texto junto al punto dice "con la ronda abierta" y no "a media ronda", porque también vale si lo quitaron después de vencer y antes de cerrarse.
- Leer un punto agregado a media ronda no cuenta para esa ronda.
- La lectura de un punto quitado se guarda si alguna ronda lo tuvo, sin límite de tiempo. El contrato de rondas no pone ninguno (R3: sin señal no se pierde nada). La regla de 24 horas de Isaac es para la llegada al turno y no se toca. Si llega con más de 2 horas de atraso no cuenta sola: sale la alerta naranja que ya existe para un punto activo, "Escaneo de ronda con hora por revisar", a los mismos de siempre. Hoy, con el punto quitado, se rechaza y nadie se entera.
- Si un punto está en dos rondas abiertas, la lectura cuenta en la del puesto que la persona tenía al leer.
- La alerta dice lo que había **al vencer** y no se reescribe si después llega una lectura hecha a tiempo y sin señal; las pantallas dicen lo de ahora. Cuando llegan todas, se anota "por revisar". Es como funciona hoy.
- El punto que se mueve en el mapa, o cuyo QR se cambia, sigue como hoy: vale de inmediato para la ronda en curso, porque es el mismo punto.

## Publicación con gente adentro
Una migración. Toma `public.patrol_rounds` como lo hizo `20261225184700_ver_su_ronda.sql`: espera 2 segundos, suelta y vuelve a intentar. No toma la tabla de alertas ni nada del pánico.

Con la tabla tomada cambia el disparador y anota los puntos de las rondas **en curso**: los de hoy más los ya leídos en ellas. Ninguna queda sin lista y ninguna lectura queda fuera. Las cerradas no se tocan (R11).

Lo que ya había empezado con el texto viejo:
- El reloj a media vuelta compara los leídos con una lista que ya no cambia, y llega al mismo resultado.
- Una lectura a medias podría quedar en la ronda con un punto agregado en ese instante. Se vería una leída de más en esa ronda; no la completa, porque el texto nuevo pregunta por los que faltan.
- A una ronda que nace la anota el disparador, con cualquiera de los dos textos.

La app instalada sigue funcionando. El aviso antes de guardar necesita la web o el APK nuevos.

**Otros PR.** El 226 no toca estas funciones. El diseño del 224 cambia `private.patrol_record` (quién tenía el puesto a la hora de la lectura) y `private.patrol_alarm_missed`: este va primero y el 224 une su cambio sobre esta versión, dentro de `private.patrol_round_for`.

## Lo que no entra aquí
- Apagar las rondas, cambiar entre foto y QR o cambiar el modo por puesto cancela sin alerta la ronda en curso. Va en el diseño siguiente, con la respuesta de Isaac para el apagado ("Termina, y si falta algo avisa") y con su aviso, junto con la ronda ya vencida que se cancela porque el guarda entregó el puesto en los 5 minutos de margen.
- Desactivar un puesto cancela su ronda, como hoy: solo se puede sin guarda en turno.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Lee A y B; quitan A; vence: incompleta, 2 de 3, una alerta que dice que falta C. Por puesto y por sitio. Con el código de antes sale hecha | `supabase/tests/ronda_completa.sql` |
| C2 | Lee A y B; quitan C; vence: incompleta, 2 de 3, "C (lo quitaron con la ronda abierta)". Por puesto y por sitio. "(lo pasaron a otro puesto…)" sale por puesto y no sale por sitio | `supabase/tests/ronda_completa.sql` |
| C3 | Lee A y B; quitan C; lee C antes de vencer: se acepta, y queda hecha, 3 de 3, sin alerta. Con QR y con foto | `supabase/tests/ronda_completa.sql` |
| C4 | Lee C a tiempo y sin señal; quitan C; llega después, con la ronda en curso o ya vencida: se guarda. En curso la completa; vencida queda "por revisar", con su alerta abierta | `supabase/tests/ronda_completa.sql` |
| C5 | Un punto quitado que ninguna ronda tuvo: se rechaza con el mensaje de hoy. Si alguna lo tuvo: se guarda, no cuenta para la nueva, y da igual que llegue 25 horas o 10 días después: queda "por revisar", igual que con el punto activo. Con QR y con foto | `supabase/tests/ronda_completa.sql` |
| C6 | Agregan D a media ronda: no le toca, leerlo no la completa ni la cambia, y el guarda ve "la próxima ronda". La siguiente sí lo trae. Por puesto y por sitio | `supabase/tests/ronda_completa.sql` |
| C7 | Pasan A de Garita a Patio: sigue en la ronda en curso de Garita y no en la de Patio; en las siguientes, al revés. Con las dos abiertas y A en ambas, la lectura de cada guarda cuenta en la del puesto que tenía al leer. Beto lee A en Garita sin señal, pasan A a Patio, Beto pasa a Patio y Juan recibe Garita; llega la lectura: cuenta en Garita, que sale hecha, y nada queda a nombre de Juan ni en Patio | `supabase/tests/ronda_completa.sql` |
| C8 | Lee A; quitan los tres: sigue con 3 y sale "Ronda incompleta", 1 de 3. Sin leer nada: "Ronda no hecha", 0 de 3. Ningún texto dice "de 0" | `supabase/tests/ronda_completa.sql` |
| C9 | Con la anterior sin hacer, quitan todos y no la completa: sube a roja, porque sí le faltaron. Con el recorrido vacío no nace otra; al volver a poner puntos, nace con esos | `supabase/tests/ronda_completa.sql` |
| C10 | Lee A, quitan A, mitad del plazo: el aviso dice que faltan 2, sin alarma. Sin leer nada: la alarma de hoy | `supabase/tests/ronda_completa.sql` |
| C11 | Nadie cambia nada: hecha, incompleta, no hecha, en espera por "Sin señales" y completada tarde salen igual que hoy | `supabase/tests/ronda_completa.sql` |
| C12 | Vence con 1 de 3 y llega B a tiempo y sin señal: la alerta conserva "1 de 3" y las pantallas dicen 2 de 3. Llegan todas: "por revisar" | `supabase/tests/ronda_completa.sql` |
| C13 | Lecturas que no cuentan (lejos, ubicación falsa, hora vieja, otro puesto) y leer dos veces el mismo punto no suman | `supabase/tests/ronda_completa.sql` |
| C14 | Por puesto, con relevo: Beto lee A, Juan lee C, quitan A. Dice "escanearon: Beto 1, Juan 1", y falta B | `supabase/tests/ronda_completa.sql` |
| C15 | Supervisor, administrador, guarda, monitoreo y cliente leen el mismo "N de M", en curso y al vencer, con puntos quitados y agregados | `supabase/tests/ronda_completa.sql` |
| C16 | Falla si otra función escribe los puntos de una ronda, elige los de una nueva, decide cuáles faltan o busca la ronda de una lectura; o si alguien fuera de la lista cerrada cuenta los leídos | `supabase/tests/una_regla_un_dueno.sql` |
| C17 | Al publicar, una ronda en curso con A leído y ya quitado queda con A, B y C: ni pierde la lectura ni se completa sola. Las cerradas no cambian | `supabase/tests/ronda_completa.sql` |
| C18 | Dos conexiones: quitan C mientras el reloj cierra, y mientras entra una lectura. La alerta, el total y los puntos guardados dicen lo mismo, y nadie espera sin fin | `supabase/tests/dos_conexiones/ronda_y_puntos.sh` |
| C19 | Agregar, quitar o pasar de puesto un punto con una ronda en curso muestra el aviso con nombre y cuenta; "Volver" no guarda y "Guardar" sí. Con el puesto sin guarda en ese momento, lo dice sin nombre; si no hay señal al preguntar, no guarda y lo dice. Sin ronda, con la de otro puesto o al cambiar solo el nombre, no sale | `test/aviso_ronda_en_curso_test.dart` |
| C20 | Las rondas en curso que da la base traen a quien la tiene ahora, también tras un relevo; las ve quien maneja el sitio, y nadie de otra empresa | `supabase/tests/ronda_completa.sql` |
| C21 | Las dueñas nuevas no las puede llamar nadie desde fuera | `supabase/tests/ronda_completa.sql` |
