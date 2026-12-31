# Diseño: la estancia guarda la hora del toque

Va antes de "entra quien tiene turno" (`docs/disenos/entra-quien-tiene-turno.md`) y después de "la hora del toque la decide una sola función" (`docs/disenos/la-hora-del-toque.md`). Se publica solo.

**No cambia quién puede hacer algo, a quién le suena ni quién responde.** En lo que entra tarde cambia la hora: desde cuándo y hasta cuándo estuvo cada quien en un puesto. Con señal cambia una sola cosa: "Relevo sin entrega" deja de callarse cuando no debía. Los cambios en las alertas los ve Isaac antes de fusionar: ver "Qué alertas cambian contra hoy".

## Causa raíz

**Lo que pasa.** Leo recibe Garita sin señal a las 12:10 y el dato entra a la 1:30. El sistema dice que tiene Garita desde la 1:30. Si Leo trabaja de 12:00 a 2:00, Juan de 2:00 a 6:00, y todo entra a las 8:00 de la noche, queda escrito que los dos estuvieron de 8:00 a 8:00, y que el puesto quedó solo a las 8:00 en vez de a las 6:00.

**Por qué.** Nace en la base. La hora del toque sí llega y se guarda en el acta. Pero `public.post_stays`, de donde salen "quién está" y "quién estaba", copia la hora en que el acta **entró** (`docs/disenos/estancias-en-el-puesto.md` lo dejó dicho como falla pendiente). Quien necesita la hora de verdad la vuelve a deducir de las actas por su cuenta.

**Y manda el orden de entrada.** Si lo de Juan entra antes que lo de Leo, hoy el sistema cree que Leo relevó a Juan: Leo queda con el puesto a las 8:00 de la noche, seis horas después de haberse ido, y el puesto sale con guarda estando solo. No suena nada.

**Y manda el último papel, no quién tenía el puesto.** Beto releva a Ana, que no entregó, y después entra la entrega de Ana. Más tarde Carlos recibe sin que Beto haya entregado: hoy el sistema cree que el anterior es Ana, no sale "Relevo sin entrega" contra Beto y los implementos se comparan con lo que dijo Ana. Pasa igual si a Ana le cerró el turno la administración, y también con señal. Un inventario hecho en medio la calla del mismo modo. Además, la entrega vieja de Ana pisa el estado de los implementos que Beto ya había revisado.

De la misma causa sale que un punto de ronda tocado sin señal se busque en el puesto equivocado, y que una lectura de ubicación caiga en otra persona.

| # | Dónde se decidía desde cuándo o hasta cuándo estuvo alguien | Con qué hora |
|---|---|---|
| 1 | `private.post_stay_open` y `private.post_stay_over` | La de entrada |
| 2 | `private.track_turn` | La del toque, cruzando actas y cierres |
| 3 | `private.patrol_round_for` | La de entrada, cruzando actas |
| 4 | `private.handover_displace`, a quién saca una recepción | La de entrada |
| 5 | `private.submit_handover_do`, a quién releva quien recibe, si le entregó y con qué se comparan los implementos | La de entrada, con el último papel del puesto |

Quedan en uno: quién recibió después de quién lo contesta una sola función, por la hora del toque; lo escribe la estancia y los demás la leen.

## Función dueña de la regla

- Cuándo empieza una estancia: `private.post_stay_open`
- Cuándo termina, y por qué: `private.post_stay_over`
- Quién recibió ese puesto después que esta persona: `private.post_taken_after`

## Cómo decide

- **Empieza** a la hora del acta con que recibió, o del "Llegué" con que cubre. Esa hora ya viene decidida por `private.note_hour`: la del toque si se pudo comprobar, y si no, la de entrada. Aquí no se vuelve a juzgar.
- **Termina** a la hora del acta con que entregó, recibió otro puesto o volvió a recibir.
- **Si otro lo recibió después,** termina a la hora en que ese otro lo recibió. "Después" es por la hora del toque, no por la de entrada, y lo dice `private.post_taken_after`: el primero que recibió ese puesto después que él, en un puesto de un guarda. Vale igual si lo del otro entró antes que lo suyo.
- **Si el toque del otro es anterior al suyo,** el puesto es suyo: el otro termina a la hora en que él lo recibió. Hoy gana el último que entró (`docs/disenos/ubicacion-real-del-guarda.md`, C543); con esto gana el último que lo tocó.
- **Si lo cerró la administración,** a la hora del cierre, igual que hoy.
- **Quien cubría y se fue sin decirlo** termina a la hora en que se le vio por última vez, no una hora después, cuando el sistema lo dio por ido (regla base 27: sus horas cuentan hasta que se fue). Esa hora ya se guardaba; la estancia no la usaba.
- **Una recepción que entra tarde y ya venía relevada** no saca a nadie: se anota como relevada por quien la siguió, para que su teléfono se lo diga, y no nace ninguna alerta de "no entregó". Su entrega puede venir detrás.
- **Lo que entra tarde corrige lo ya cerrado.** Si la hora nueva cae dentro de una estancia terminada de esa persona, o de quien tenía ese puesto, `private.post_stay_write` la vuelve a cerrar con la hora que ahora corresponde. Es el único momento en que se toca una estancia cerrada.
- **A quién releva quien recibe** lo contestan las dos que ya existen: `private.post_people` (quién lo tiene) y, si no hay nadie, `private.post_last_out` (quién fue el último y si lo entregó). La entrega de quien ya no lo tenía se guarda, como manda la regla base 33, pero no libra a quien lo tiene ahora. Si es él mismo, vuelve a recibir y no se le reclama nada.
- **Los implementos se comparan** con la entrega de esa persona o con un inventario posterior, el último de los dos. Un acta que entra tarde queda con lo que dijo, y no cambia el estado de un implemento si otra acta tocada después ya lo dijo.
- **El orden entre las actas de una persona** también es el de la hora del toque, no el de entrada. Un solo teléfono las manda en fila y da lo mismo; con dos teléfonos, lo que trabajó antes puede entrar después. Lo mismo al cubrir: una recepción tocada antes de "Llegué" no lo saca de donde cubre.

**Con esto da lo mismo en qué orden entren los datos de dos o tres teléfonos.** Se midieron 8 historias en todos los órdenes en que pueden entrar (73 en total; lo de un mismo teléfono entra siempre en su orden): relevo con entrega y sin ella, tres guardas seguidos, dos que se cambian de puesto, uno que vuelve a recibir el mismo y uno que pasa por otro puesto y regresa. En cada historia quedan escritas las mismas horas y la misma persona en el puesto, en todos los órdenes. Hoy la de tres guardas deja 16 distintas en 30 órdenes.

**El caso de la revisión: a Leo lo relevan sin que entregue.** Leo recibe a las 12:00 y no entrega; Juan recibe a las 2:00 y entrega a las 6:00; todo entra a las 8:00 de la noche. En los dos órdenes: Leo de 12:00 a 2:00, relevado; Juan de 2:00 a 6:00; el puesto solo desde las 6:00; y a las 8:07 una roja "Puesto sin guarda" a nombre de Juan.

**El guarda con dos teléfonos.** Leo trabaja en Garita de 12:00 a 2:00 con un teléfono sin señal, y a las 2:00 recibe Portón con otro que sí tiene. A las 3:00 el primero sube lo de Garita. Hoy, y en la primera versión de este diseño, eso le cierra Portón: queda sin puesto estando ahí, y suena "Puesto sin guarda". Con esto queda Garita de 12:00 a 1:59, entregada, y sigue en Portón desde las 2:00, en cualquier orden en que entren. Si la hora de lo que entra tarde no se pudo comprobar, vale la de entrada, como siempre, y ahí sí cuenta como lo último que hizo.

**Qué se ve distinto, solo en lo que entra tarde.** "Está desde", "Sin guarda desde" y la hora de la roja dicen la verdadera. Con señal las dos horas son la misma.

**Son dos horas y cada una contesta una pregunta.** La estancia guarda también cuándo **supo** el sistema que empezó (`known_since`) y que terminó (`known_end`): la hora en que entró ese hecho.

| Pregunta | Con qué hora |
|---|---|
| ¿Desde cuándo y hasta cuándo estuvo? | La del toque |
| ¿Este dato cierra una alerta, o libera a quien iba a cubrir? | La que se supo |

**Por qué hace falta la segunda.** A las 12:20 suena "Puesto sin guarda" y mandan a Eva. A la 1:30 entra que Leo había recibido a las 12:10. Comparando con la hora del toque, Leo estaba antes de la alerta y del envío: no cerraría la alerta ni liberaría a Eva. Se vio en las pruebas al armar el prototipo.

**Cuándo suena la roja no cambia.** Los 5 minutos de la regla base 17 siguen corriendo desde que el sistema supo que el puesto quedó solo, como hoy. Si contaran desde la hora verdadera, al volver la señal sonaría una roja falsa: entra la entrega de Leo de las 2:00, y la recepción de Juan viene un minuto detrás, en otro teléfono. La alerta dice la hora verdadera y suena a su tiempo. A quien cubría y se fue no se le suma esa espera: que se fue lo dijo su propio teléfono.

## Qué alertas cambian contra hoy

Las cuatro primeras, solo con datos que entran tarde y en desorden. Las dos últimas, también con señal. A quién le suenan no cambia.

| Pasa esto | Hoy | Con esto |
|---|---|---|
| Entra primero lo de Juan (2:00 a 6:00) y después la recepción de Leo (12:00). El puesto está solo | Leo queda contado y el puesto sale con guarda. No suena nada | "Puesto sin guarda" a los 5 minutos de saberse. Es la alerta que faltaba |
| Lo mismo, con Juan todavía en el puesto | "Relevo sin entrega", naranja, contra Juan, que sigue ahí. El sistema da el puesto a Leo | Nada: Juan sigue en su puesto |
| Entra primero lo de Leo, que no entregó, y después lo de Juan | "Relevo sin entrega" por Leo | Igual |
| Leo recibió Portón con señal, y después entra lo que hizo antes en Garita con otro teléfono | Portón queda sin nadie y suena "Puesto sin guarda", con Leo ahí | Nada: Leo sigue en Portón |
| Beto tiene el puesto, entra la entrega de Ana, que ya no lo tenía, y Carlos recibe sin que Beto entregue | Nada contra Beto | "Relevo sin entrega", naranja, por Beto. Es la alerta que faltaba |
| El supervisor hace un inventario mientras Beto tiene el puesto, y Carlos recibe sin que Beto entregue | Nada contra Beto | "Relevo sin entrega", naranja, por Beto. Es la alerta que faltaba |

**Lo que sigue dependiendo del orden, a propósito:** la naranja "Relevo sin entrega" por Leo sale cuando su recepción entró antes que la de Juan. Si entra después no se avisa, porque el relevo ya pasó y ya está escrito. En la historia queda "relevado" en los dos casos, y quién debe la falta lo decide la administración como siempre (regla base 36).

## Qué se borra

- En `private.track_turn`: su cuenta del final con las actas siguientes y con quien lo desplazó
- En `private.patrol_round_for`: sus dos búsquedas de la última acta
- El caso C4 de la primera versión de este diseño y el C543 de `docs/disenos/ubicacion-real-del-guarda.md`, "lo suyo dura hasta que se supo": los reemplaza la hora del toque
- En la vigilancia, las excepciones que esas dos tenían

## Qué más cambia

- `private.track_turn` y `private.patrol_round_for`: leen la estancia
- `private.post_taken_after`: nueva
- `private.handover_displace`: una recepción que ya venía relevada no saca a nadie; queda anotada
- `private.submit_handover_do`: a quién releva se lo pregunta a `private.post_people` y a `private.post_last_out`; deja de tomar el último papel. Y un acta tardía no pisa el estado de un implemento que otra posterior ya dijo
- Disparador `trg_handover_displace`: pasa a llamarse `b_handover_displace`, para que corra antes de `trg_cover_release_handover`. Corren por nombre. Al revés, soltar la cobertura vuelve a cerrar las estancias de esa persona, que ya sale fuera del puesto, y nadie le avisa "Ya no tiene el puesto". Lo encontró `supabase/tests/estancias_en_cualquier_orden.sql`: 3 hechos de 1.756
- `private.post_stay_write`: vuelve a cerrar lo que un dato tardío corrige
- `public.post_stays`: columnas `known_since` y `known_end`. Las escriben `private.post_stay_open` y `private.post_stay_close`; `private.post_stay_over` devuelve la segunda, y por eso se quita y se vuelve a crear
- `private.post_need`: los 5 minutos de la roja corren desde `known_end`
- `private.post_known_since`: nueva, desde cuándo sabe el sistema que alguien tiene un puesto sin soltarlo
- `private.is_relief_for`, `private.cover_relieved_by`, `private.handover_ends` y `private.post_manned_since`: para comparar con una alerta o con quien va en camino, preguntan cuándo se supo. Hoy usan la hora de la estancia, que hasta ahora era esa misma
- `private.post_known_since`, `private.post_taken_after` y `private.post_stay_over` quedan cerradas para todos los roles, como las demás de esta familia. Al quitar y volver a crear una función se pierde ese cierre: lo detectó C18 de `supabase/tests/estancias_en_el_puesto.sql`
- Las estancias que ya existen se corrigen una vez en la migración, con la hora de sus propias actas. Solo cambian `since` y `ended_at`; las dos columnas nuevas toman las horas que tenían. No se borra ninguna
- `supabase/tests/una_regla_un_dueno.sql`: ninguna función compara horas de `public.post_handovers` para saber quién tenía un puesto; y solo leen `known_since` y `known_end` quien las escribe, la espera de la roja y quien compara con una alerta. Cada una con su función plantada. Y fija que `a_post_stay` corra antes que `b_handover_displace`, porque depende del nombre
- `supabase/tests/dos_conexiones/comun/estancias.sql`: lo que se deducía antes se compara con cuándo se supo, que es la hora que usaba, y nombra D7, la diferencia de los dos teléfonos
- `supabase/tests/dos_conexiones/comun/mover_los_hechos.sql`: cuando una prueba corre la hora de un hecho, corre las dos. Hoy corría una sola y armaba hechos que no pueden existir

Se quedan como están, porque preguntan otra cosa: `public.record_handover` (que un acta no quede antes que la anterior, R9), `private.shift_end_close` (si el relevo llegó a los 5 minutos), `private.cover_was_first` (quién entró primero al sistema) y `private.cover_off_text` (escribe la hora de un acta en un texto).

## Mensajes

Ninguno nuevo. Los que ya dicen una hora ("está desde las…", "Sin guarda desde las…") dicen la del toque.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Leo recibe sin señal a las 12:10 y entra a la 1:30: tiene Garita desde las 12:10, igual en "ahora" y en la lista | `supabase/tests/estancias_en_el_puesto.sql` |
| C2 | Leo y Juan trabajan uno después del otro sin señal, y todo entra a las 8:00, en los dos órdenes: mismas horas y puesto solo desde las 6:00 | `supabase/tests/estancias_en_el_puesto.sql` |
| C3 | El relevo recibió sin señal a las 6:00 y se supo a las 8:00: lo del anterior termina a las 6:00 | `supabase/tests/ubicacion_real.sql` |
| C4 | El toque del otro es anterior al suyo y entra después: el puesto es suyo, y el otro termina a la hora en que él recibió | `supabase/tests/ubicacion_real.sql` |
| C18 | A Leo lo relevan sin que entregue y todo entra tarde, en los dos órdenes: las mismas horas y la misma roja. Con Juan todavía en el puesto, no nace nada contra él | `supabase/tests/estancias_en_el_puesto.sql` |
| C19 | Las 8 historias de dos y tres guardas, en sus 73 órdenes: una sola historia y la misma persona en el puesto | `supabase/tests/estancias_en_cualquier_orden.sql` |
| C20 | Ana sale sin entregar, porque la relevan o porque la administración la cierra; Beto recibe; entra la entrega de Ana; Carlos recibe sin que Beto entregue: "Relevo sin entrega" por Beto, y no se compara con lo de Ana. Lo mismo con un inventario en medio. Si Beto sí entrega, nada | `supabase/tests/cerrar_turno_por_puesto.sql` |
| C21 | La entrega de Ana, tocada antes de que Beto recibiera, dice "dañado" y entra después: queda escrita, y el implemento sigue como lo dejó Beto | `supabase/tests/cerrar_turno_por_puesto.sql` |
| C22 | Quien tenía y además cubría el mismo puesto, y otro lo recibe: queda "desplazado" y le llega "Ya no tiene el puesto", como hoy | `supabase/tests/estancias_en_cualquier_orden.sql` |
| C23 | Leo recibió Portón con señal, y después entran la recepción y la entrega viejas de Garita, de otro teléfono: sigue en Portón, y la historia es la misma en los dos órdenes. Quien cubre no deja de cubrir por una recepción que tocó antes de llegar | `supabase/tests/estancias_en_el_puesto.sql` |
| C5 | Punto de ronda tocado sin señal, y su recepción también: cuenta en la ronda de su puesto. Cinco minutos de margen, como hoy | `supabase/tests/rondas_por_zona.sql` |
| C6 | "Llegué" a cubrir sin señal: su estancia empieza cuando lo tocó | `supabase/tests/estancias_en_el_puesto.sql` |
| C7 | Teléfono con la fecha mala: la hora no se comprobó, vale la de entrada y queda "Hora por revisar" | `supabase/tests/estancias_en_el_puesto.sql` |
| C8 | Todos los órdenes en que pueden entrar los hechos de una persona: una sola abierta, ninguna termina antes de empezar | `supabase/tests/estancias_en_cualquier_orden.sql` |
| C9 | La entrega de las 2:00 entra a las 8:00. Si la recepción del relevo entra 1 minuto después, no suena nada. Si no entra, una roja a las 8:05 que dice "desde las 2:00" | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C10 | Turno de 7 días con un día sin señal en medio: sigue siendo una sola estancia desde el primer día | `supabase/tests/quien_esta_en_el_puesto.sql` |
| C11 | Al publicar, las estancias viejas quedan con la hora de su acta, y volver a correrlo da lo mismo | `supabase/tests/estancias_en_el_puesto.sql` |
| C13 | Suena "Puesto sin guarda" a las 12:20 y a la 1:30 entra que Leo había recibido a las 12:10: la alerta se cierra | `supabase/tests/puesto_vacio_siempre_tiene_alerta.sql` |
| C14 | Lo mismo con Eva en camino, o ya cubriendo: Eva queda libre y avisada (regla base 28) | `supabase/tests/cubrir_por_puesto.sql` |
| C15 | Quien cubría se fue y el puesto queda solo: suena a la misma hora que hoy | `supabase/tests/sin_sitio_no_hay_cobertura.sql` |
| C16 | A quien relevaron sin firmar su salida, el punto que toque todavía le cuenta a la ronda de ese puesto, como hoy | `supabase/tests/rondas_para_la_vista.sql` |
| C17 | Se publica mientras varios guardas reciben y entregan: ninguna acta falla ni se pierde | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C12 | Una función nueva que saque de las actas quién tenía un puesto, o que use cuándo se supo para decir desde cuándo está alguien, sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |

El caso de Leo y Juan (C2, C9), C4, C18, C19, C12 y las pruebas que se nombran abajo corrieron en el prototipo. C13 y C14 salen de pruebas que ya existían y que se pusieron en rojo con el primer intento, que tenía una sola hora. C10, C11 y C17 nacen con el código. C7 se mide encima del PR 311, que es quien trae `private.note_hour`.

## Pruebas que cambian

Se corrieron las 160 pruebas de la base antes y después de este cambio, encima de los dos diseños anteriores. **148 dan lo mismo, renglón por renglón. 12 cambian,** y son estas; ninguna otra:

| Prueba | Qué cambia |
|---|---|
| `estancias_en_el_puesto` | En 11 renglones de "Llegué" sin señal la hora esperada pasa de la de entrada a la del toque: "Juan cubrió Garita 12:45 a 12:45" ahora dice 12:25 a 12:30. Y en C12, quien cubría y calló a las 14:00 sale cubriendo hasta las 14:00, no hasta las 15:00. Cuatro renglones nuevos (C23): tres salen en rojo sin el arreglo y verdes con él |
| `hecho_antes_y_despues` | C38, lo guardado sin señal: "Puesto sin guarda" dice que se entregó 20 minutos antes de lo que decía. Suena en el mismo momento y a los mismos |
| `estado_del_puesto` | C13 compara la hora de la alerta al milisegundo; las dos horas de esa prueba difieren unos segundos |
| `una_regla_un_dueno` | `private.patrol_round_for` deja de leer las actas, se declara quién lee la estancia y la dueña nueva, y nace la vigilancia de "cuándo se supo" |
| `ubicacion_real` | C543: gana el último que tocó, no el último que entró |
| `quien_va_en_camino` | Solo el dato, C38e: Pedro entregó y el relevo recibe 8 minutos después. A los 5 suena "Puesto sin guarda" (regla base 17) y pasa a administración, como hoy. La prueba no lo veía porque quien estaba antes salía con la hora de la máquina y no con la del caso, y el puesto parecía recién vaciado. El relevo pasa a recibir a los 3 minutos, que es lo que el caso quiere medir: dan igual antes y después |
| `una_regla_quien_tiene_el_puesto` y `ajustes_del_inicio_de_turno` | Solo el dato: armaban un relevo de hace 9 horas con una entrega de hace 3 minutos, o un acta tocada antes de entrar |
| `cerrar_turno_por_puesto` | Seis renglones nuevos (C20 y C21): cinco salen en rojo sin el arreglo y verdes con él |
| `estancias_en_cualquier_orden` | Sigue sin diferencias, pero en dos arranques recorre 105 hechos menos. Es un solo camino: Juan tenía Garita, lo mandan a cubrirla y Beto la recibe. Hoy el envío de Juan queda abierto aunque Beto ya lo sacó; ahora termina ahí, como el de cualquiera a quien relevan (regla base 28), y su "Llegué" de después ya no cuenta |
| `varios_guardas_por_puesto` y `fallas_pruebas_pr_a` | Solo el dato: anotaban varias actas con el mismo instante, o a dos guardas recibiendo a la vez. Usan el ayudante de las horas |

`una_regla_un_dueno` sale en rojo en 5 renglones, los mismos antes y después: son las listas que completa "el puesto lo cambia quien manda", que va debajo de este en la base de medida. En las otras 148, lo que cambia de una corrida a otra son horas, números al azar y el orden de listas sin orden. `quien_va_en_camino` se midió dos veces: con el dato de antes sale distinta en ese renglón, y con el corregido sale igual en las dos versiones.

## Publicar, y volver atrás

- Una migración, sin APK ni web. Nadie tiene que hacer nada.
- **Con gente adentro:** la migración toma primero las tres tablas de hechos, igual que cuando se encendieron las estancias. Quien esté firmando un acta en ese momento termina antes, o espera y entra con lo nuevo. Así nadie se queda a la mitad mientras `private.post_stay_over` se quita y se vuelve a crear.
- **Volver atrás:** otra migración con las funciones de antes. Las horas corregidas se quedan: son las de las actas.

## Regla por regla

Se leyeron las reglas base 1 a 41 y el contrato de turnos completo.

| Regla | Con esto | Prueba |
|---|---|---|
| Base 7 y 9 | La ronda es de quien tenía el puesto a la hora en que tocó el punto | C5 |
| Base 36 | La falta la decide la administración. Aquí solo cambia cuándo nace la alerta | C18 |
| Base 17 | Dice desde cuándo está solo de verdad, y suena a los 5 minutos de saberse, como hoy | C2, C9, C18 |
| Base 28 | Quien cubre queda libre cuando se sabe que el dueño recibió | C14 |
| Base 27 | "Se cierra el turno del anterior con la hora real del cambio" | C2, C3, C18 |
| Base 33 y P7 | Todo sube con la hora verdadera. "Vale quien lo recibió primero" llega con "entra quien tiene turno" | C1, C2, C6, C7 |
| R9 | Una entrega nunca queda antes que su recepción, como hoy. Entre puestos distintos manda la hora del toque | C8, C23 |

**Decidido por Claude, para que Isaac lo vea antes de fusionar:**
- si dos guardas recibieron el mismo puesto sin señal, lo tiene el último que lo tocó, no el último cuyo dato entró. La regla base 33 dice que vale quien lo recibió primero: hoy no se cumple, y con esto todavía tampoco. Hace falta saber a quién le tocaba, para no confundirlo con un relevo, y eso lo trae "entra quien tiene turno";
- la alerta "Puesto sin guarda" suena en el caso en que hoy el sistema creía que había alguien;
- no nace "Relevo sin entrega" contra quien sigue en el puesto por un dato viejo que entró tarde;
- quien ya recibió otro puesto no lo pierde porque entre tarde lo que hizo antes con otro teléfono, y no suena "Puesto sin guarda" por eso;
- **también con señal:** nace "Relevo sin entrega", naranja, contra quien tenía el puesto y no lo entregó, aunque en medio haya entrado la entrega de otro o un inventario. Hoy se calla. Es una alerta más para las mismas personas a las que ya les suena.
