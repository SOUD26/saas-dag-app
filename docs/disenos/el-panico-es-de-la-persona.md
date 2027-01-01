# Diseño: el pánico es de la persona

Personas de ejemplo: Beto (guarda de Casa que pide auxilio), Ana (supervisora que va), Carlos (monitoreo), Julia (administradora), Pedro (compañero de Beto). Regla base 24. Los puntos de cada uno llegan como dice `docs/disenos/el-camino-de-un-sos.md`, del mismo PR.

**Cambia a quién le suena un pánico, así que Isaac da su sí antes de fusionar.**

Reemplaza los dos diseños viejos, que no pasaron la segunda revisión.

## Causa raíz

**Lo que pasa.** Ana está a 10 metros de Beto, toca "Llegué" y la app contesta "Está a 775 m del sitio". A los 10 minutos la sirena vuelve, con Ana ahí. Al revés también: se acepta "Llegué" en el sitio vacío con Beto a 11 km.

**Por qué.** Dónde está la persona se decide en cinco lugares, y cada uno contesta distinto:

| Lugar | Qué contesta hoy |
|---|---|
| `private.panic_target` ("Llegué") | el centro del sitio; la persona solo si no hay sitio |
| `public.panic_coming` (lo que recibe el compañero) | donde apretó; si no, el último latido |
| `private.panic_ring` (el aviso a los compañeros) | lo mismo, escrito otra vez |
| `private.panic_create` (SOS fuera de turno) | el latido, solo si al apretar no había GPS |
| `lib/panic/panic_route_view.dart` (el mapa) | donde apretó; si no, el sitio |

Ninguno ve que Beto se movió. **Queda en uno.**

**De lo mismo sale:** nadie sabe si Beto está dentro o fuera del sitio, así que a Pedro le suena aunque Beto esté a 5 km, y nadie le dice a Ana que no se acerque sola.

**Aparte, en la pantalla:** "Llegué" con el GPS apagado lo dice después de tocar y esperar. `lib/panic/panic_arrive_gps.dart` ya sabe el motivo, pero solo se le pregunta al tocar.

## Función dueña de la regla

- Dónde está la persona, desde cuándo, y si se mueve, salió del sitio o su teléfono calló: `private.panic_where`
- Si alguien ya está junto a ella ("Llegué" y el aviso al acercarse): `private.panic_reach`
- A qué compañeros les suena: `private.panic_peers_ring`
- Qué ve quien tiene el caso o el mapa abierto: `public.panic_live`
- Si el teléfono de quien va puede marcar llegada, y qué le falta: `lib/panic/panic_arrive_gps.dart`
- Quién va hacia ella: `private.panic_goes`, del otro diseño. Ninguna función de aquí lo vuelve a decidir
- Si le toca vibrar y preguntar a quien va: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackRule.kt`
- Las palabras: `lib/panic/panic_screens.dart`

## Cómo decide

### Dónde está (`private.panic_where`)

Sale de tres partes: el camino del SOS, donde apretó, y el último latido de su turno. Uno simulado no cuenta. El centro del sitio **nunca** se usa como si fuera la persona.

**Cuál gana.** El más nuevo no siempre es el mejor: bajo techo, a un punto de 12 m le sigue uno de 1500 m.

1. El **bueno** más nuevo, si tiene 2 minutos o menos. Bueno: precisión de 100 m o mejor.
2. Si no hay, el más nuevo con precisión de 500 m o mejor.
3. Si tampoco, el más nuevo que haya.

Siempre se dice su hora y su precisión. Además contesta, y las demás funciones **solo leen esto**:

| Dato | Cuándo |
|---|---|
| **Parece fuera** | todavía sin confirmar: el último punto bueno, de 2 minutos o menos, está afuera aun restándole su error (`private.track_side`) |
| **Fuera, confirmado** | hubo dos puntos buenos seguidos afuera, leídos en momentos distintos, y desde entonces ningún punto bueno adentro. **No vence:** ni porque el teléfono calle ni por un punto malo |
| **Dentro** | el último punto bueno está adentro, también con su error |
| **No se sabe** | todo lo demás, y siempre que no haya sitio o el sitio no tenga coordenadas |
| **Se está moviendo** | dos puntos buenos seguidos a más de 150 m, y a más de 4 veces su error, del ancla: el punto bueno más viejo de los últimos 5 minutos. No se compara cada punto con el anterior, porque eso da "se mueve" con alguien quieto |
| **Dejó de reportar** | pasaron los minutos de "sin señales" de ese sitio (regla 34: el mismo número del guarda, 6 de fábrica) sin ninguna vuelta |
| **Responde sin ubicación** | sigue dando vueltas, pero sin posición: GPS apagado o sin permiso |
| **Se terminó el seguimiento** | pasaron las 12 horas. No es "dejó de reportar": se apagó a propósito |

La hora del punto se ve siempre, aunque sea de hace 30 segundos. Así nadie espera 6 minutos para saber que es viejo.

### "Llegué" y el aviso al acercarse (`private.panic_reach`)

Mide de quien llega al punto de `private.panic_where`. El margen es el de hoy para un SOS en ruta: 100 m, o la precisión del punto si es peor, hasta 500 m.

- **Nunca hubo un punto de Beto:** se acepta con el GPS de Ana y el caso dice que no se pudo comparar, como hoy en ruta. No se mide contra el sitio.
- **Al acercarse:** la respuesta a cada punto de Ana dice si ya está dentro del margen. Con una posición de Ana peor a 100 m, no lo dice. Su teléfono vibra y pregunta, con dos botones: "SÍ, YA LLEGUÉ" y "TODAVÍA NO". Pregunta una vez; si dice que no o no contesta y sigue cerca, otra a los 3 minutos, y no más hasta que se aleje y vuelva. El GPS solo nunca marca la llegada.
- **Quién se acuerda de que ya preguntó:** el teléfono de Ana, junto a lo que está siguiendo. La base no lleva cuenta: contesta "cerca" en cada vuelta. Si una respuesta se pierde por la señal, la siguiente, 20 segundos después, la trae.
- **El teléfono de Beto está en otro lado (robo):** Ana encuentra a Beto y su teléfono va a 2 km. Hoy quedaría rechazada para siempre y la sirena volvería cada 10 minutos. Por eso, debajo de ese rechazo sale "ESTOY CON BETO, SIN SU TELÉFONO" (regla base 24). Cuenta como llegada: la sirena no vuelve, el caso dice a cuántos metros estaba del teléfono y todos los que lo ven lo leen, y el teléfono se sigue rastreando. No abre otra alerta ni suena. La base lo acepta solo con el GPS de Ana, solo si "Llegué" se rechazaría en ese momento por la distancia, y solo si Ana está **a 1 km o menos de algún punto del camino de Beto** desde que apretó: al ladrón lo siguen, pero a Beto le quitaron el teléfono en algún lugar de ese camino. Así nadie calla la sirena desde 40 km. Al teléfono de Beto no le llega "Ana ya llegó", porque lo puede estar leyendo el ladrón.

### A quién le suena (`private.panic_peers_ring`)

| Beto, al sonar | Compañeros | Supervisor, monitoreo, administración |
|---|---|---|
| Dentro, o no se sabe | Sí, como hoy | Como hoy (regla 12) |
| Parece fuera, sin confirmar | No por ahora | Como hoy (regla 12) |
| Fuera, confirmado | No, aunque su teléfono calle, hasta que un punto **bueno** lo ponga adentro | Como hoy (regla 12) |

**Confirmado fuera, callar no lo regresa.** Si se llevan a Beto y apagan su teléfono, a Pedro no le suena al minuto ni cuando el pánico vuelve a sonar a los 10: dejaría su puesto por alguien que está a 5 km (regla base 24). Un punto malo tampoco lo cambia.

Para no hacer sonar basta con que **parezca** fuera: esperar otro punto, 20 segundos, sería hacer sonar y después callar.

**Ante la duda, suena. Duda es solo un punto afuera sin confirmar.** Si a Pedro no le sonó y el pánico sigue sin atender, cada punto nuevo de Beto lo vuelve a mirar: en cuanto un punto bueno lo pone adentro, a los compañeros les suena en ese momento, una vez, por `private.panic_ring`. Un salto del GPS al apretar cuesta 20 segundos, no el aviso. Lo mismo si pasa un minuto sin que otro punto bueno lo confirme: lo mira el reloj del pánico (`private.panic_finish_tick`). Ese minuto no cuenta cuando ya está confirmado. Que a los compañeros no les sonó queda anotado en la fila de Beto en `private.panic_track_people`.

Si Ana ya lo atendió, a los compañeros no les suena, igual que hoy. Si el pánico vuelve a sonar, se mira otra vez. Al que ya dijo "Voy" no se le quita nada.

### "No se acerque solo"

Lo manda la base, al guardar el punto que deja **confirmado** que está fuera (`private.panic_point_store`). Es un aviso con vibración, sin sirena, por `private.push_enqueue`, a los supervisores a quienes les sonó ese pánico, hayan tocado "VOY" o no, y al administrador que va. Sale una vez por pánico: la llave del aviso (`panic_out:` y el pánico) no deja repetirlo, y la base ya la respeta. Si sale tarde por la señal, igual es cierto.

Aparte, mientras siga fuera, la pantalla del pánico lo dice fijo: lo trae `public.panic_live`. Pedro, si va, también lo lee ahí. Monitoreo y administración leen "Sígalo en el mapa".

### Qué se ve (`public.panic_live`)

Una sola pregunta, cada 20 segundos, **solo mientras alguien tenga abierto ese pánico, su caso o su mapa**. Trae a Beto (nombre, punto, hora, su estado y su camino), a quienes van según `private.panic_goes` (nombre, punto, hora; también si volvió a sonar) y el sitio. El camino se pide desde el último punto que ya se tiene.

- **La ven:** quien puede atender ese pánico (`private.panic_helper_role`) y los compañeros que dijeron "Voy".
- **Beto no.** Si le robaron el teléfono, el ladrón vería por dónde viene Ana. Beto sigue leyendo en su pantalla que Ana va.
- **Sin SOS abierto no contesta posiciones,** solo el camino guardado, dentro de su caso.
- **Mientras no contesta,** el mapa enseña el punto que trajo el aviso, diciendo que es donde apretó y a qué hora.

**El mapa de todos los días (PR 338)** contesta dónde está un guarda en `private.track_now`. Con un SOS abierto de ese guarda, `private.track_now` le pregunta a `private.panic_where` y no decide: Julia ve a Beto en el mismo lugar en las dos pantallas, y se mueve cada 20 segundos, como pide la regla base 34. Lo conecta el que entre segundo, y `supabase/tests/una_regla_un_dueno.sql` lo vigila.

El mapa es el de `flutter_map` que ya usa la app: Beto en rojo, quien va en azul, el camino en línea, el contorno del sitio. El botón "Ubicación" sigue, para abrir Google Maps o Waze con el punto de ahora.

### "Llegué" con el GPS apagado

Con el pánico abierto, la app pregunta a `lib/panic/panic_arrive_gps.dart` al mostrarse, al volver a la app y en cada vuelta. Si falta algo, en lugar de "LLEGUÉ" sale lo que falta y un botón que lleva a arreglarlo. Nunca queda un botón que se sabe que va a fallar.

## Qué se borra

- `private.panic_target`.
- La búsqueda del punto dentro de `public.panic_coming`, `private.panic_ring` y `private.panic_create`.
- `target`, `targetIsOld` y `_posAt` de `lib/panic/panic_route_view.dart`.
- "LLEGUÉ AL SITIO", "del sitio" y el margen del sitio en un pánico: queda "LLEGUÉ" para todos.
- El punto de quien pidió auxilio y los textos de llegada escritos aparte en `lib/screens/sites/alert_attend.dart`.

## Qué más cambia

- `private.panic_ring` y `private.panic_finish_tick`: los compañeros que quedaron pendientes.
- `private.track_now` (PR 338): con un SOS abierto pregunta a `private.panic_where`.
- `private.panic_arrive_do`: pregunta a la dueña. `public.panic_arrive` y `public.alert_arrive` no cambian por fuera.
- `public.panic_arrive_without_phone`: nueva. Entra por `private.panic_arrive_do`, que es donde se decide toda llegada.
- `public.panic_peer_ids` y `private.panic_audience`: los compañeros salen de `private.panic_peers_ring`. `private.panic_peers` sigue diciendo quién es compañero.
- `public.attend_panic` y `private.panic_help_tick`: el renglón del caso dice "Llegué". Mismo plazo de 10 minutos.
- `lib/panic/panic.dart`, `lib/panic/panic_open_banner.dart`, `lib/screens/sites/case_panel.dart`: el mapa y los avisos. `lib/panic/panic_map.dart`: nuevo.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackService.kt` y `PanicTrackRule.kt`: vibra y pregunta. `PanicScreens.kt` la escribe `tool/pantallas_del_panico.dart`.
- `supabase/tests/una_regla_un_dueno.sql`: nadie más lee el camino ni mide una llegada.
- Pruebas que esperan "del sitio": `supabase/tests/sos_en_ruta.sql`, `supabase/tests/panico_companeros.sql`, `supabase/tests/hecho_antes_y_despues.sql`, `e2e/simulacro.js`.
- `docs/alertas-y-panico.md`, `docs/mapa-de-pantallas.md`.

**No cambia:** los minutos, quién atiende, quién cierra, que 10 minutos sin "Llegué" vuelven a sonar, ni cubrir un puesto (regla 35).

**APK viejo con base nueva:** "Llegué" ya se mide bien, porque lo mide la base. El mapa y la pregunta al acercarse piden el APK nuevo.

**Después del PR 341,** que también cambia `public.attend_panic`: este parte de esa versión. El APK se publica el mismo día que la base, para que el punto de un SOS en ruta no se quede quieto en teléfonos viejos.

**Con el PR 337** (pantallas), que cambia "Usted va en camino" en la misma tabla de textos: este sale después y no repite esos.

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Ana, Carlos, Julia, Pedro si va | El punto de Beto | "Beto · 3:42 PM, hace 20 s · precisión 12 m" |
| Los mismos | Fuera del sitio | "El teléfono de Beto está fuera de Casa." |
| Los mismos | Además se mueve | "El teléfono de Beto se está moviendo." |
| Ana, con vibración, una vez | Fuera del sitio | "No se acerque solo. El teléfono de Beto está fuera de Casa. Llame a monitoreo y a la policía." |
| Carlos, Julia | Lo mismo | "El teléfono de Beto está fuera de Casa. Sígalo en el mapa y dele la ubicación a la policía." |
| Pedro, si va | Fuera del sitio | "No se acerque solo. El teléfono de Beto está fuera de Casa." |
| Todos ellos | Calló | "El teléfono de Beto dejó de reportar. Última ubicación: 3:42 PM. Puede ser la señal, la batería o que lo apagaron. Llámelo." |
| Los mismos | Responde sin ubicación | "El teléfono de Beto responde, pero tiene la ubicación apagada. Última: 3:42 PM." |
| Los mismos | Nunca hubo punto | "Sin ubicación de Beto. Llámelo. Su turno es en Casa." |
| Los mismos | 12 horas | "El seguimiento terminó a las 12 horas. Última ubicación: 3:42 AM." |
| Ana | Al acercarse | "Está cerca de Beto. ¿Ya está con él?" · "SÍ, YA LLEGUÉ" · "TODAVÍA NO" |
| Ana | Al acercarse, con el punto viejo | "Está cerca de la última ubicación de Beto, de las 3:42 PM. ¿Ya está con él?" |
| Ana | "Llegué" lejos | "Está a 320 m de Beto. Acérquese a menos de 100 m y toque otra vez." |
| Ana | "Llegué" lejos, con el punto viejo | "Está a 320 m de la última ubicación de Beto, de las 3:42 PM." |
| Ana | Debajo del rechazo por distancia | "¿Está con Beto y él no tiene su teléfono?" · "ESTOY CON BETO, SIN SU TELÉFONO" |
| Ana | Después de tocarlo | "Su llegada quedó marcada. El teléfono de Beto está a 2.1 km y se sigue rastreando." |
| Ana | "Sin su teléfono", lejos de todo el camino | "Está a 40 km de donde estuvo Beto. Vaya hacia él. Si ya lo vio a salvo, llame a monitoreo para que cierre el caso." |
| El caso | Esa llegada | "La ayuda llegó: Ana está con Beto, sin su teléfono (3:50 PM). El teléfono estaba a 2.1 km, ubicación de las 3:49 PM. Se sigue rastreando." |
| Ana | GPS apagado, antes de tocar | "Para marcar que llegó, encienda la ubicación." · "ENCENDER UBICACIÓN" |
| Ana | Sin permiso, antes de tocar | "Para marcar que llegó, la app necesita permiso de ubicación." · "DAR PERMISO" |
| Ana | Sin internet al tocar | "La llegada NO quedó marcada: no hubo respuesta. Toque de nuevo." (como hoy) |
| Beto | Ana llegó | "Ana ya llegó." (como hoy) |
| El caso | Llegada | "La ayuda llegó: Ana marcó llegada a las 3:50 PM (a 10 m de Beto, ubicación de las 3:49 PM)." |

"Él" se usa como lo escribió Isaac en la regla 24.

## Casos

En la base: `supabase/tests/panico_de_la_persona.sql`. En pantalla: `test/panico_de_la_persona_test.dart`. C1, C2, C3, C7, C9, C18, C21 y C29 fallan con el código de hoy.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto a 775 m del sitio y Ana a 10 m de él: "Llegué" se acepta | `supabase/tests/panico_de_la_persona.sql` |
| C2 | Ana en el sitio vacío, Beto a 11 km: se rechaza y dice la distancia a Beto | `supabase/tests/panico_de_la_persona.sql` |
| C3 | Beto se movió después de apretar: se mide contra donde está ahora | `supabase/tests/panico_de_la_persona.sql` |
| C4 | El teléfono calló: se mide contra la última, y la respuesta y el caso dicen su hora | `supabase/tests/panico_de_la_persona.sql` |
| C5 | Nunca hubo punto: se acepta con el GPS de Ana y queda escrito que no se pudo comparar. Sin GPS de Ana, no | `supabase/tests/panico_de_la_persona.sql` |
| C6 | Solo un punto de 300 m: margen de 300. Solo uno de 2 km: margen de 500 | `supabase/tests/panico_de_la_persona.sql` |
| C7 | Uno de 12 m hace 20 segundos y uno de 1500 m ahora: gana el de 12 m, y Ana, a su lado, llega. Tres minutos después, sin otro bueno, gana el más nuevo de 500 m o mejor | `supabase/tests/panico_de_la_persona.sql` |
| C8 | Posición simulada de Beto: no cuenta, se usa la anterior | `supabase/tests/panico_de_la_persona.sql` |
| C9 | La web del caso, la pantalla roja, "Llegué", el aviso al compañero y "Voy" dicen el mismo punto | `supabase/tests/panico_de_la_persona.sql` |
| C10 | SOS en ruta de un supervisor y de un guarda fuera de turno: todo igual que hoy, con la misma dueña | `supabase/tests/panico_de_la_persona.sql` |
| C11 | Un punto bueno afuera: todavía no se avisa. Dos: "No se acerque solo", una sola vez, también a la supervisora que no ha tocado "VOY". Entra y vuelve a salir: no se repite | `supabase/tests/panico_de_la_persona.sql` |
| C12 | Punto malo afuera (precisión de 400 m), o afuera por menos que su error: no se sabe | `supabase/tests/panico_de_la_persona.sql` |
| C13 | Vuelve al sitio: deja de decir "fuera" | `supabase/tests/panico_de_la_persona.sql` |
| C14 | Una hora quieto con el GPS brincando 30 m: nunca dice que se mueve. En carro: lo dice en menos de 2 minutos | `supabase/tests/panico_de_la_persona.sql` |
| C15 | Beto sin señal 3 minutos: se ve la hora del punto, no "dejó de reportar". A los 6: sí. Al volver, se quita | `supabase/tests/panico_de_la_persona.sql` |
| C16 | GPS apagado: "responde, pero tiene la ubicación apagada". A las 12 horas: "el seguimiento terminó" | `supabase/tests/panico_de_la_persona.sql` |
| C17 | Sitio sin coordenadas: nunca dice fuera, y "Llegué" se mide igual contra Beto | `supabase/tests/panico_de_la_persona.sql` |
| C18 | Beto aprieta fuera del sitio, con precisión y lectura reciente: a Pedro no le suena. A Ana y a Carlos al instante, a Julia a los 2 minutos | `supabase/tests/panico_de_la_persona.sql` |
| C19 | El primer punto sale afuera por un salto y el segundo, adentro: a Pedro le suena en ese momento, una vez. Ya atendido: no | `supabase/tests/panico_de_la_persona.sql` |
| C20 | El primer punto sale afuera y en un minuto no llega otro bueno, o solo llegan malos: a Pedro le suena | `supabase/tests/panico_de_la_persona.sql` |
| C21 | Beto aprieta adentro, sin GPS, o con precisión mala: a Pedro le suena como hoy | `supabase/tests/panico_de_la_persona.sql` |
| C22 | Apretó adentro, Pedro dijo "Voy" y Beto sale: Pedro sigue viendo el mapa. Si vuelve a sonar, a los demás compañeros no | `supabase/tests/panico_de_la_persona.sql` |
| C41 | Fuera, confirmado, a 5 km, y el teléfono se apaga: a Pedro no le suena al minuto, ni a los 2, ni cuando vuelve a sonar a los 10. A Ana y a Carlos sí les vuelve a sonar | `supabase/tests/panico_de_la_persona.sql` |
| C42 | Fuera, confirmado, y después un punto malo (precisión de 400 m), adentro o afuera: sigue fuera y a Pedro no le suena. Un punto bueno adentro, sin atender todavía: a Pedro le suena, una vez | `supabase/tests/panico_de_la_persona.sql` |
| C23 | Ana entra al margen: la base contesta "cerca" en cada vuelta y no marca llegada. Con posición mala de Ana, no lo dice | `supabase/tests/panico_de_la_persona.sql` |
| C24 | Su teléfono pregunta una vez y otra a los 3 minutos; sale y vuelve: pregunta de nuevo. Se pierde la primera respuesta: pregunta con la segunda | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicTrackRuleTest.kt` |
| C25 | A los 10 minutos vuelve a sonar: Ana sigue en el mapa y le sigue preguntando | `supabase/tests/panico_de_la_persona.sql` |
| C26 | Carlos atiende a distancia: nunca se le pregunta si llegó | `supabase/tests/panico_de_la_persona.sql` |
| C27 | Otro supervisor, sin ese sitio, o de otra empresa: no ve nada. Pedro sin decir "Voy": tampoco. Beto: tampoco | `supabase/tests/panico_de_la_persona.sql` |
| C28 | Caso cerrado: no hay posiciones en vivo de nadie; el camino de Beto queda en el caso | `supabase/tests/panico_de_la_persona.sql` |
| C29 | Ana con el GPS apagado: no ve "LLEGUÉ", ve qué le falta y el botón para arreglarlo. Lo enciende y vuelve: sale "LLEGUÉ" | `test/panico_de_la_persona_test.dart` |
| C30 | El mapa enseña a Beto y a quien va, con nombre y hora, y se mueve sin recargar | `test/panico_de_la_persona_test.dart` |
| C31 | Con el mapa cerrado no sale ninguna pregunta de posición | `test/panico_de_la_persona_test.dart` |
| C32 | La pregunta al acercarse: "SÍ" marca llegada con el GPS de ese momento; "TODAVÍA NO" la quita y no marca nada | `test/panico_de_la_persona_test.dart` |
| C33 | Ana toca "Llegué" sin "VOY" antes: queda como quien atiende solo si se acepta | `supabase/tests/panico_de_la_persona.sql` |
| C34 | El pánico se cierra, o alguien más llega, mientras se le pregunta: la pregunta se quita | `test/panico_de_la_persona_test.dart` |
| C35 | Cubrir un puesto: "Llegué" sigue midiéndose contra el sitio (regla 35) | `supabase/tests/panico_de_la_persona.sql` |
| C36 | Ana a 2 km del teléfono de Beto: "Llegué" se rechaza y "sin su teléfono" se acepta. Cuenta como llegada, la sirena no vuelve, el caso dice los metros, el rastreo sigue y a Beto no le llega aviso | `supabase/tests/panico_de_la_persona.sql` |
| C37 | "Sin su teléfono" cuando "Llegué" sí se aceptaría, sin GPS de Ana, o de alguien que no puede atender: la base no lo acepta y dice por qué | `supabase/tests/panico_de_la_persona.sql` |
| C38 | "Sin su teléfono" a 40 km de todo el camino de Beto: no se acepta y dice qué hacer. Cerca de donde apretó, con el teléfono ya a 15 km: se acepta | `supabase/tests/panico_de_la_persona.sql` |
| C39 | El botón sale solo después del rechazo por distancia, y se quita si Ana se acerca al teléfono o el caso se cierra | `test/panico_de_la_persona_test.dart` |
| C40 | Con SOS abierto, el mapa de todos los días y el del pánico dan el mismo punto. Cerrado, vuelve el del latido | `supabase/tests/panico_de_la_persona.sql` |

## Lo que queda fuera

- **Mapa de guardas y supervisores sin SOS:** otro trabajo (PR 338).
- **"Llegué" a un pánico sin señal guardado en el cuaderno:** el cuaderno del PR 333 deja el pánico fuera a propósito. Va en su propio diseño; hoy la pantalla dice que no quedó marcada.
- **Comprobar con una llamada un SOS cancelado,** y el aviso corto a quien iba al cerrar: son reglas de la 24, no de dónde está la persona.

## Decidido por Claude

- Basta que un punto bueno parezca afuera para que no les suene a los compañeros. Si en un minuto nadie lo confirma, les suena. Confirmado fuera, no les suena más, aunque el teléfono calle. Para "No se acerque solo" se piden dos. Cambia a quién le suena: se le muestra a Isaac.
- Los compañeros que dicen "Voy" ven en el mapa a Beto y a quienes van. Cambia quién ve: se le muestra a Isaac.
- "Sin su teléfono" solo vale a 1 km o menos del camino de Beto. Cambia quién puede: se le muestra a Isaac.
- Si no se sabe dónde está, a los compañeros les suena. No cambia a quién le suena: es lo de hoy.
- Beto no ve por dónde viene la ayuda. No cambia quién puede, a quién le suena ni quién responde.
- La pregunta al acercarse se repite una vez, a los 3 minutos. No cambia quién puede, a quién le suena ni quién responde.
- Al teléfono robado de Beto no le llega "Ana ya llegó". No cambia quién puede, a quién le suena ni quién responde.
- "Estoy con Beto, sin su teléfono" pide un rechazo por distancia y el GPS de Ana. No cambia quién puede, a quién le suena ni quién responde.
