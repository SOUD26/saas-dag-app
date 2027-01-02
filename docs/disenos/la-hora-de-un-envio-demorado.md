# Diseño: la hora del toque no cambia porque el envío tarde

Leído sobre la rama del PR 333, unida a `app-login` bc7ecca. Regla: base 33 ("todo sube solo, en orden, sin perderse ni repetirse y con la hora verdadera"). Corrige una parte de `docs/disenos/la-hora-del-toque.md`: su tabla de filas sigue igual, y solo cambia contra qué se compara el reloj del teléfono. Beto es guarda, Sahir supervisor.

## Causa raíz

Nace en la base, en `private.note_hour`. Para saber si el reloj del teléfono está mal, compara lo que el teléfono dice con **la hora en que llegó el envío**, como si el viaje no tardara. Si difieren 60 segundos o más, da por malo el reloj y "corrige" la hora.

Visto en un Redmi con la base real: Beto escribe una nota a las 10:07:09 sin internet. La app la manda en el acto, el envío queda en el aire y entra a las 10:08:11, a los 61 segundos. La base escribe 10:08:11 y dice que está comprobada. Con 50 segundos habría escrito 10:07:09.

Con los datos de hoy no se puede distinguir: un reloj un minuto atrasado y un envío que tardó un minuto se ven iguales. Falta un dato, no una condición.

De lo mismo sale el error en los dos caminos de la función: con el contador del teléfono (`age_s`) y sin él (`sent`). Hoy les puede pasar al inicio, recepción, entrega, cambio de puesto, aviso de que no puede entrar, cubrir y los puntos del recorrido. Las novedades, visitas, fotos y rondas se salvan porque van sin los datos del reloj; con este PR los llevan, y les pasaría también.

## Función dueña de la regla

- `private.note_hour`

## Cómo decide

La regla se decide hoy en un lugar y sigue en uno.

**El dato que falta.** El teléfono agrega a `p_clock` el campo `server`: qué hora es en el servidor en el momento de enviar. `private.note_hour` compara el reloj contra `server` y ya no contra la llegada. Si `server` no viene, compara contra la llegada, como hoy: así siguen las apps ya instaladas.

| Qué se calcula | Hoy | Queda |
|---|---|---|
| Con contador: la hora del toque si el reloj está mal | Llegada menos lo contado | `server` menos lo contado |
| Con contador: ¿cuadra con la dicha por menos de 1 minuto? | Llegada menos dicha, contra lo contado | `server` menos dicha, contra lo contado |
| Sin contador: cuánto está corrido el reloj | Llegada menos `sent` | `server` menos `sent` |
| Si es del futuro, de hace 2 o 48 horas, o si entró tarde | Contra la llegada | Igual |

- **Nunca acepta una hora futura:** un `server` mayor que la llegada vale como la llegada.
- La base le cree `server` al teléfono igual que ya le cree el contador. No abre nada nuevo: quien pudiera inventar uno ya podía inventar el otro.

**De dónde lo saca el teléfono: una sola anotación.** El servidor pone su hora en cada respuesta (el encabezado `date`), también cuando contesta con un error. `PhoneClock` (`lib/phone_clock.dart`) guarda un solo par: la hora del servidor y lo que marcaba el contador del teléfono en ese momento. `server` es esa hora más lo que avanzó el contador desde entonces. El contador no cambia si alguien mueve la hora del teléfono, y sigue contando con el teléfono dormido.

- **Se renueva sola.** Toda respuesta pasa por `TimedClient`, que le entrega la hora a `PhoneClock`. Así un teléfono que no se cierra en semanas, como el fijo de garita, no arrastra lo poco que se corre su contador. Se renueva como mucho una vez por minuto.
- **Solo vale una respuesta que tardó menos de 20 segundos,** medidos con el contador. Se toma la mitad del viaje, así que el error es de 10 segundos como mucho, contra una tolerancia de 60. Las que tardan más, como una foto pesada, no renuevan nada.
- **Solo se pregunta aparte si no ha llegado ninguna desde que abrió la app.** Es el caso de quien la abre sin internet y anota: antes de mandar lo primero, el cartero pide `/auth/v1/health`, que no toca la base. Sirve cualquier respuesta, porque todas traen la hora. Espera 20 segundos, lo mismo que la puerta.
- **`age_s`, `sent` y `server` se toman juntos,** en el mismo instante y después de tener la hora. Hoy el contador se lee antes.
- Donde no hay contador (la web) no se guarda ni se pregunta nada, y vale la regla de hoy. El guarda trabaja con el APK.
- Después de reiniciar el teléfono la app abre de nuevo y empieza sin anotación: el contador volvió a cero y la de antes no sirve.
- El PR 335 saca de esta misma anotación el "último contacto con el servidor". La medida del reloj cambiado (`clock_offset`, en `guard_store.dart`) sigue aparte y no se toca: si se renovara con cada respuesta, una hora movida dejaría de notarse.

**Si al preguntar no hay respuesta.** La nota ya está guardada en el teléfono desde antes, y preguntar no la toca.

| Qué pasa al preguntar | Qué hace el cartero |
|---|---|
| No hay señal, o no contesta en 20 segundos | Lo mismo que si no contestara la puerta: la nota sigue pendiente y se vuelve a intentar con las esperas de siempre |
| Contesta a los 12 segundos | Ya hay hora: la nota sale |
| Contesta con un error, también un 502, 503 o 504 | Trae la hora igual: la nota sale, y lo que pase con ella lo contesta la puerta |
| La respuesta no trae una hora que se entienda | La nota sale sin `server`, con la regla de hoy. Queda reportado como fallo de la app |

No hay una función de la base que pueda fallar: la hora viene con cualquier respuesta.

**El pánico no espera nada de esto.** El pánico, "Voy" y el latido no pasan por el cartero ni usan `PhoneClock.toSend`. Anotar la hora de una respuesta se hace después de entregarla, sin que nadie la espere. El parte sigue esperando a su pánico, no al revés.

**Qué queda fuera, de la misma causa.** Dos lugares más comparan contra la llegada. No los cambia este PR y siguen como hoy. Van juntos en un PR propio, después del 335, porque el primero lo manda Android sin la app y necesita su propia anotación:

- `private.track_store`, los puntos del recorrido: con 60 segundos o más de viaje, los corre. `TrackJob.kt` tendrá que mandar `server`.
- `public.guard_clock_check`: con más de 3 minutos de viaje da el reloj por malo y manda a revisar llegadas.

## Qué se borra

Nada: la regla ya estaba en un solo lugar, y lo que cambia es contra qué compara.

## Qué más cambia

- `lib/phone_clock.dart`: la anotación, la pregunta y `server` en lo que se manda.
- `lib/util/timed_http.dart`: `TimedClient` le entrega a `PhoneClock` la hora de cada respuesta.
- `lib/notebook/note_door.dart`: pide el reloj dentro del mismo camino que traduce las fallas del servidor, para la nota y para su foto.

No cambia ninguna tabla. `private.note_inbox` y `private.note_receipts` ya guardan `p_clock` entero, así que al repetir o al tocar "Aplicar" sale la misma hora. Las horas ya escritas se quedan.

## Mensajes

Ninguno nuevo. El guarda ve lo mismo que hoy cuando no hay señal: su nota guardada y por enviar. Sahir ve la nota con la hora en que se escribió.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C91 | La nota del Redmi: escrita 10:07:09, enviada en el acto, entra a los 61 segundos con `server`. Queda 10:07:09, comprobada. Igual si entra a los 20 minutos | `supabase/tests/hora_del_toque.sql` |
| C92 | Lo mismo sin contador, solo con `sent` y `server`: queda 10:07:09 | `supabase/tests/hora_del_toque.sql` |
| C93 | El reloj sí está mal (3 horas adelantado, 3 horas atrasado y 2 minutos atrasado) y además el envío tarda 5 minutos: queda la hora verdadera, con contador y sin él | `supabase/tests/hora_del_toque.sql` |
| C94 | `server` mayor que la llegada, también por un año: vale la llegada y nunca sale una hora futura | `supabase/tests/hora_del_toque.sql` |
| C95 | Sin `server`: todas las combinaciones dan lo mismo que antes de este cambio | `supabase/tests/hora_del_toque_igual_que_antes.sql` |
| C96 | La misma nota por la puerta: una novedad que tarda 61 segundos queda en la bitácora con su hora, y repetida no cambia ni se duplica | `supabase/tests/hora_del_toque.sql` |
| C97 | Una respuesta reciente evita la pregunta. Sin ninguna, se pregunta una sola vez, y las notas que siguen no preguntan. Si mueven la hora del teléfono entre una y otra, `server` no se mueve | `test/phone_clock_test.dart` |
| C98 | Sin señal al preguntar, o sin respuesta en 20 segundos: la nota sigue pendiente, no se mandó nada, y sale sola cuando vuelve | `test/note_sender_test.dart` |
| C99 | El servidor contesta a los 12 segundos: la nota sale, con su hora. Contesta 401, 500, 502, 503 o 504: sale igual, con `server` | `test/note_sender_test.dart` |
| C100 | La respuesta no trae hora o no se entiende: la nota sale sin `server` y queda reportado. La siguiente vuelve a preguntar. Las demás no se detienen | `test/note_sender_test.dart` |
| C101 | El pánico, "Voy" y el latido no preguntan la hora ni esperan a quien la pregunta | `test/phone_clock_test.dart` |
| C102 | Semanas sin cerrar la app: cada respuesta renueva la anotación, como mucho una vez por minuto. Una que tardó 20 segundos o más no la renueva | `test/phone_clock_test.dart` |
| C103 | `age_s`, `sent` y `server` cuadran entre sí aunque la pregunta haya tardado 12 segundos | `test/phone_clock_test.dart` |
| C104 | Sin contador: ni guarda ni pregunta, y se manda como hoy | `test/phone_clock_test.dart` |

Salen en rojo con el código de hoy: C91 a C93, C96, C97, C99, C102 y C103.

Antes de decir "hecho": repetir en el Redmi la nota escrita sin internet.

## Decidido por Claude

Todos: no cambia quién puede, a quién le suena ni quién responde.

- La hora del servidor sale de las respuestas que ya llegan. Solo se pregunta aparte si la app abrió sin señal y todavía no llega ninguna.
- Si la respuesta no trae hora, la nota sale igual con la regla de hoy: llegar con un minuto de diferencia es mejor que no llegar.
- Los puntos del recorrido y la revisión del reloj quedan para un PR propio.
- Las apps ya instaladas siguen con la regla de hoy hasta que se actualicen.

## Lo que queda sin comprobar

Es lectura de código, una nota real y una respuesta real del servidor, que trae `date` también con un 401. No se ha corrido ninguna prueba de esto.
