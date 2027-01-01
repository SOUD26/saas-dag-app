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
- Las palabras: `lib/panic/panic_screens.dart`

## Cómo decide

### Dónde está (`private.panic_where`)

El punto de hora más nueva entre tres: el camino del SOS, donde apretó, y el último latido de su turno. Uno simulado no cuenta. El centro del sitio **nunca** se usa como si fuera la persona. Además del punto contesta:

| Dato | Cuándo |
|---|---|
| **Fuera del sitio** | dos puntos buenos seguidos del lado de afuera. Bueno: precisión de 100 m o mejor, y afuera aun restándole su error (`private.track_side`). Uno solo no basta |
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
- **Al acercarse:** la respuesta a cada punto de Ana trae si ya está dentro del margen. Su teléfono vibra y pregunta, con dos botones: "SÍ, YA LLEGUÉ" y "TODAVÍA NO". Pregunta una vez; si dice que no o no contesta y sigue cerca, otra a los 3 minutos, y no más hasta que se aleje y vuelva. El GPS solo nunca marca la llegada. Con una posición de Ana peor a 100 m no pregunta.
- **El teléfono de Beto está en otro lado (robo):** Ana encuentra a Beto y su teléfono va a 2 km. Hoy quedaría rechazada para siempre y la sirena volvería cada 10 minutos. Por eso, debajo de ese rechazo sale "ESTOY CON BETO, SIN SU TELÉFONO" (regla base 24). Cuenta como llegada: la sirena no vuelve, el caso dice a cuántos metros estaba del teléfono y todos los que lo ven lo leen, y el teléfono se sigue rastreando. No abre otra alerta ni suena. La base lo acepta solo con el GPS de Ana y solo si "Llegué" se rechazaría en ese momento por la distancia: no es un atajo. Al teléfono de Beto no le llega "Ana ya llegó", porque lo puede estar leyendo el ladrón.

### A quién le suena

| Beto, al sonar | Compañeros | Supervisor, monitoreo, administración |
|---|---|---|
| Dentro, o no se sabe | Sí, como hoy | Como hoy (regla 12) |
| Fuera del sitio | No | Como hoy (regla 12) |

Al sonar por primera vez suele haber un solo punto. Si ese punto es bueno y está afuera, basta: esperar otro, 20 segundos, sería hacer sonar y después callar. Dos puntos se piden para avisar "No se acerque solo", que sí se puede esperar. Si vuelve a sonar, se mira otra vez. Al compañero que ya dijo "Voy" no se le quita nada.

### Qué se ve (`public.panic_live`)

Una sola pregunta, cada 20 segundos, **solo mientras alguien tenga abierto ese pánico, su caso o su mapa**. Trae a Beto (nombre, punto, hora, su estado y su camino), a quienes van (nombre, punto, hora) y el sitio. El camino se pide desde el último punto que ya se tiene.

- **La ven:** quien puede atender ese pánico (`private.panic_helper_role`) y los compañeros que dijeron "Voy".
- **Beto no.** Si le robaron el teléfono, el ladrón vería por dónde viene Ana. Beto sigue leyendo en su pantalla que Ana va.
- **Sin SOS abierto no contesta posiciones,** solo el camino guardado, dentro de su caso.
- **Mientras no contesta,** el mapa enseña el punto que trajo el aviso, diciendo que es donde apretó y a qué hora.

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

- `private.panic_arrive_do`: pregunta a la dueña. `public.panic_arrive` y `public.alert_arrive` no cambian por fuera.
- `public.panic_arrive_without_phone`: nueva. Entra por `private.panic_arrive_do`, que es donde se decide toda llegada.
- `public.panic_peer_ids` y `private.panic_audience`: los compañeros salen de `private.panic_peers_ring`. `private.panic_peers` sigue diciendo quién es compañero.
- `public.attend_panic` y `private.panic_help_tick`: el renglón del caso dice "Llegué". Mismo plazo de 10 minutos.
- `lib/panic/panic.dart`, `lib/panic/panic_open_banner.dart`, `lib/screens/sites/case_panel.dart`: el mapa y los avisos. `lib/panic/panic_map.dart`: nuevo.
- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackService.kt`: vibra y pregunta. `PanicScreens.kt` la escribe `tool/pantallas_del_panico.dart`.
- `supabase/tests/una_regla_un_dueno.sql`: nadie más lee el camino ni mide una llegada.
- Pruebas que esperan "del sitio": `supabase/tests/sos_en_ruta.sql`, `supabase/tests/panico_companeros.sql`, `supabase/tests/hecho_antes_y_despues.sql`, `e2e/simulacro.js`.
- `docs/alertas-y-panico.md`, `docs/mapa-de-pantallas.md`.

**No cambia:** los minutos, quién atiende, quién cierra, que 10 minutos sin "Llegué" vuelven a sonar, ni cubrir un puesto (regla 35).

**APK viejo con base nueva:** "Llegué" ya se mide bien, porque lo mide la base. El mapa y la pregunta al acercarse piden el APK nuevo.

**Con el PR 337** (pantallas), que cambia "Usted va en camino" en la misma tabla de textos: este sale después y no repite esos.

## Mensajes

| Quién | Cuándo | Texto |
|---|---|---|
| Ana, Carlos, Julia, Pedro si va | El punto de Beto | "Beto · 3:42 PM, hace 20 s · precisión 12 m" |
| Los mismos | Fuera del sitio | "El teléfono de Beto está fuera de Casa." |
| Los mismos | Además se mueve | "El teléfono de Beto se está moviendo." |
| Ana, con vibración, una vez | Fuera del sitio | "No se acerque solo. El teléfono de Beto está fuera de Casa. Llame a monitoreo y a la policía." |
| Carlos, Julia | Lo mismo | "El teléfono de Beto está fuera de Casa. Sígalo en el mapa y dele la ubicación a la policía." |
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
| El caso | Esa llegada | "La ayuda llegó: Ana está con Beto, sin su teléfono (3:50 PM). El teléfono estaba a 2.1 km, ubicación de las 3:49 PM. Se sigue rastreando." |
| Ana | GPS apagado, antes de tocar | "Para marcar que llegó, encienda la ubicación." · "ENCENDER UBICACIÓN" |
| Ana | Sin permiso, antes de tocar | "Para marcar que llegó, la app necesita permiso de ubicación." · "DAR PERMISO" |
| Ana | Sin internet al tocar | "La llegada NO quedó marcada: no hubo respuesta. Toque de nuevo." (como hoy) |
| Beto | Ana llegó | "Ana ya llegó." (como hoy) |
| El caso | Llegada | "La ayuda llegó: Ana marcó llegada a las 3:50 PM (a 10 m de Beto, ubicación de las 3:49 PM)." |

"Él" se usa como lo escribió Isaac en la regla 24.

## Casos

En la base: `supabase/tests/panico_de_la_persona.sql`. En pantalla: `test/panico_de_la_persona_test.dart`. P1, P2, P3, P8, P17, P18 y P24 fallan con el código de hoy.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| P1 | Beto a 775 m del sitio y Ana a 10 m de él: "Llegué" se acepta | `supabase/tests/panico_de_la_persona.sql` |
| P2 | Ana en el sitio vacío, Beto a 11 km: se rechaza y dice la distancia a Beto | `supabase/tests/panico_de_la_persona.sql` |
| P3 | Beto se movió después de apretar: se mide contra donde está ahora | `supabase/tests/panico_de_la_persona.sql` |
| P4 | El teléfono calló: se mide contra la última, y la respuesta y el caso dicen su hora | `supabase/tests/panico_de_la_persona.sql` |
| P5 | Nunca hubo punto: se acepta con el GPS de Ana y queda escrito que no se pudo comparar. Sin GPS de Ana, no | `supabase/tests/panico_de_la_persona.sql` |
| P6 | Punto con precisión de 300 m: margen de 300. De 2 km: margen de 500 | `supabase/tests/panico_de_la_persona.sql` |
| P7 | Posición simulada de Beto: no cuenta, se usa la anterior | `supabase/tests/panico_de_la_persona.sql` |
| P8 | La web del caso, la pantalla roja, "Llegué", el aviso al compañero y "Voy" dicen el mismo punto | `supabase/tests/panico_de_la_persona.sql` |
| P9 | SOS en ruta de un supervisor y de un guarda fuera de turno: todo igual que hoy, con la misma dueña | `supabase/tests/panico_de_la_persona.sql` |
| P10 | Un punto bueno afuera: todavía no se avisa. Dos seguidos: "No se acerque solo", una sola vez | `supabase/tests/panico_de_la_persona.sql` |
| P11 | Punto malo afuera (precisión de 400 m), o afuera por menos que su error: no se sabe | `supabase/tests/panico_de_la_persona.sql` |
| P12 | Vuelve al sitio: deja de decir "fuera" | `supabase/tests/panico_de_la_persona.sql` |
| P13 | Una hora quieto con el GPS brincando 30 m: nunca dice que se mueve. En carro: lo dice en menos de 2 minutos | `supabase/tests/panico_de_la_persona.sql` |
| P14 | Beto sin señal 3 minutos: se ve la hora del punto, no "dejó de reportar". A los 6: sí. Al volver, se quita | `supabase/tests/panico_de_la_persona.sql` |
| P15 | GPS apagado: "responde, pero tiene la ubicación apagada". A las 12 horas: "el seguimiento terminó" | `supabase/tests/panico_de_la_persona.sql` |
| P16 | Sitio sin coordenadas: nunca dice fuera, y "Llegué" se mide igual contra Beto | `supabase/tests/panico_de_la_persona.sql` |
| P17 | Beto aprieta fuera del sitio: a Pedro no le suena. A Ana y a Carlos al instante, a Julia a los 2 minutos | `supabase/tests/panico_de_la_persona.sql` |
| P18 | Beto aprieta adentro, sin GPS, o con precisión mala: a Pedro le suena como hoy | `supabase/tests/panico_de_la_persona.sql` |
| P19 | Apretó adentro, Pedro dijo "Voy" y Beto sale: Pedro sigue viendo el mapa. Si vuelve a sonar, a los demás compañeros no | `supabase/tests/panico_de_la_persona.sql` |
| P20 | Ana entra al margen: la base dice "cerca" una vez y otra a los 3 minutos, y no marca llegada. Sale y vuelve: pregunta de nuevo | `supabase/tests/panico_de_la_persona.sql` |
| P21 | Carlos atiende a distancia: nunca se le pregunta si llegó | `supabase/tests/panico_de_la_persona.sql` |
| P22 | Otro supervisor, sin ese sitio, o de otra empresa: no ve nada. Pedro sin decir "Voy": tampoco. Beto: tampoco | `supabase/tests/panico_de_la_persona.sql` |
| P23 | Caso cerrado: no hay posiciones en vivo de nadie; el camino de Beto queda en el caso | `supabase/tests/panico_de_la_persona.sql` |
| P24 | Ana con el GPS apagado: no ve "LLEGUÉ", ve qué le falta y el botón para arreglarlo. Lo enciende y vuelve: sale "LLEGUÉ" | `test/panico_de_la_persona_test.dart` |
| P25 | El mapa enseña a Beto y a quien va, con nombre y hora, y se mueve sin recargar | `test/panico_de_la_persona_test.dart` |
| P26 | Con el mapa cerrado no sale ninguna pregunta de posición | `test/panico_de_la_persona_test.dart` |
| P27 | La pregunta al acercarse: "SÍ" marca llegada con el GPS de ese momento; "TODAVÍA NO" la quita y no marca nada | `test/panico_de_la_persona_test.dart` |
| P28 | Ana toca "Llegué" sin "VOY" antes: queda como quien atiende solo si se acepta | `supabase/tests/panico_de_la_persona.sql` |
| P29 | El pánico se cierra, o lo toma otro, mientras se le pregunta: la pregunta se quita | `test/panico_de_la_persona_test.dart` |
| P30 | Cubrir un puesto: "Llegué" sigue midiéndose contra el sitio (regla 35) | `supabase/tests/panico_de_la_persona.sql` |
| P31 | Ana a 2 km del teléfono de Beto: "Llegué" se rechaza y "sin su teléfono" se acepta. Cuenta como llegada, la sirena no vuelve, el caso dice los metros, el rastreo sigue y a Beto no le llega aviso | `supabase/tests/panico_de_la_persona.sql` |
| P32 | "Sin su teléfono" cuando "Llegué" sí se aceptaría, sin GPS de Ana, sin haber rechazo por distancia, o de alguien que no puede atender: la base no lo acepta y dice por qué | `supabase/tests/panico_de_la_persona.sql` |
| P33 | El botón sale solo después del rechazo por distancia, y se quita si Ana se acerca al teléfono o el caso se cierra | `test/panico_de_la_persona_test.dart` |

## Lo que queda fuera

- **Mapa de guardas y supervisores sin SOS:** otro trabajo (PR 338).
- **"Llegué" a un pánico sin señal guardado en el cuaderno:** el cuaderno del PR 333 deja el pánico fuera a propósito. Va en su propio diseño; hoy la pantalla dice que no quedó marcada.
- **Comprobar con una llamada un SOS cancelado,** y el aviso corto a quien iba al cerrar: son reglas de la 24, no de dónde está la persona.

## Decidido por Claude

- Con un solo punto bueno afuera ya no suena a los compañeros; para "No se acerque solo" se piden dos. Cambia a quién le suena: se le muestra a Isaac.
- Si no se sabe dónde está, a los compañeros les suena. No cambia a quién le suena: es lo de hoy.
- Beto no ve por dónde viene la ayuda. No cambia quién puede, a quién le suena ni quién responde.
- La pregunta al acercarse se repite una vez, a los 3 minutos. No cambia quién puede, a quién le suena ni quién responde.
- Al teléfono robado de Beto no le llega "Ana ya llegó". No cambia quién puede, a quién le suena ni quién responde.
- "Estoy con Beto, sin su teléfono" solo vale después de un rechazo por distancia y con el GPS de Ana. No cambia quién puede, a quién le suena ni quién responde.
