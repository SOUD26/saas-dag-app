# Diseño: la hora del toque no cambia porque el envío tarde

Leído sobre la rama del PR 333, unida a `app-login` bc7ecca. Regla: base 33 ("todo sube solo, en orden, sin perderse ni repetirse y con la hora verdadera"). Corrige una parte de `docs/disenos/la-hora-del-toque.md`: su tabla de filas sigue igual, y solo cambia contra qué se compara el reloj del teléfono. Beto es guarda, Sahir supervisor.

## Causa raíz

Nace en la base, en `private.note_hour`. Para saber si el reloj del teléfono está mal, compara lo que el teléfono dice con **la hora en que llegó el envío**, como si el viaje no tardara. Si difieren 60 segundos o más, da por malo el reloj y "corrige" la hora.

Visto en un Redmi con la base real: Beto escribe una nota a las 10:07:09 sin internet. La app la manda en el acto, el envío queda en el aire y entra a las 10:08:11, a los 61 segundos. La base escribe 10:08:11 y dice que está comprobada. Con 50 segundos habría escrito 10:07:09.

Con los datos de hoy no se puede distinguir: un reloj un minuto atrasado y un envío que tardó un minuto se ven iguales. Falta un dato, no una condición.

De lo mismo sale el error en los dos caminos de la función: con el contador del teléfono (`age_s`) y sin él (`sent`). Hoy les puede pasar al inicio, recepción, entrega, cambio de puesto, aviso de que no puede entrar y cubrir. Las novedades, visitas, fotos y rondas se salvan porque van sin los datos del reloj; con este PR los llevan, y les pasaría también.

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

**De dónde lo saca el teléfono.** Solo `PhoneClock` (`lib/phone_clock.dart`) lo calcula:

1. La primera vez desde que abre la app, antes de mandar lo primero, le pregunta la hora a `public.server_now`. Anota la hora contestada y su contador interno a mitad de la pregunta. Así el error es la mitad de lo que tardó la respuesta, y a los 8 segundos se deja de esperar: 4 segundos como mucho, contra una tolerancia de 60.
2. Desde ahí no vuelve a preguntar: `server` es esa hora más lo que avanzó el contador. El contador no cambia si alguien mueve la hora del teléfono, y sigue contando con el teléfono dormido.
3. Donde no hay contador (la web), pregunta en cada envío.

Después de reiniciar el teléfono la app abre de nuevo, así que pregunta de nuevo. No queda ningún envío de la app nueva sin una hora buena, salvo el caso de abajo.

**Si la pregunta falla.** La nota ya está guardada en el teléfono desde antes de preguntar, y preguntar no la toca.

| Qué pasa al preguntar | Qué hace el cartero |
|---|---|
| No hay señal, o no contesta en 8 segundos | Lo mismo que si no contestara la puerta: la nota sigue pendiente y vuelve a intentar con las esperas de siempre. Sin señal, el envío tampoco habría entrado |
| La sesión venció | Lo mismo que con la puerta: la renueva y repite |
| El servidor contesta con un error de esa función | La nota sale igual, sin `server`, y vale la regla de hoy. Queda reportado como fallo de la app. La próxima nota vuelve a preguntar |

**El pánico no espera nada de esto.** El pánico, "Voy" y el latido no pasan por el cartero ni usan `PhoneClock.toSend`. El parte sigue esperando a su pánico, no al revés.

## Qué se borra

Nada: la regla ya estaba en un solo lugar, y lo que cambia es contra qué compara.

## Qué más cambia

- `public.server_now`: nace. Contesta la hora del servidor y nada más. No lee ni escribe tablas. La puede llamar quien tiene sesión y quien no la tiene, porque lo guardado también se puede mandar con la llave del teléfono.
- `lib/phone_clock.dart`: guarda la última hora contestada y agrega `server` a lo que manda.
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
| C97 | Primera nota después de abrir: pregunta la hora una vez. Las siguientes no preguntan. Si mueven la hora del teléfono entre una y otra, `server` no se mueve. Sin contador, pregunta en cada envío | `test/phone_clock_test.dart` |
| C98 | Sin señal al preguntar, o sin respuesta en 8 segundos: la nota sigue pendiente, no se mandó nada y vuelve a intentar sola | `test/phone_clock_test.dart` |
| C99 | La función de la hora contesta con error: la nota sale igual, sin `server`, y queda reportado. La siguiente vuelve a preguntar | `test/phone_clock_test.dart` |
| C100 | La sesión venció al preguntar: se trata como sesión vencida en la puerta, se renueva y la nota sale | `test/phone_clock_test.dart` |
| C101 | El pánico, "Voy" y el latido no preguntan la hora ni esperan a quien la pregunta | `test/phone_clock_test.dart` |
| C102 | `public.server_now` contesta con sesión y sin ella, y no devuelve nada más que la hora | `supabase/tests/hora_del_toque.sql` |

Salen en rojo con el código de hoy: C91, C92, C93, C96 a C100 y C102.

Antes de decir "hecho": repetir en el Redmi la nota escrita sin internet.

## Decidido por Claude

Todos: no cambia quién puede, a quién le suena ni quién responde.

- El teléfono le pregunta la hora al servidor una vez cada vez que se abre la app, antes de mandar lo primero.
- Si esa pregunta contesta con error, la nota sale igual con la regla de hoy: llegar con un minuto de diferencia es mejor que no llegar.
- Las apps ya instaladas siguen con la regla de hoy hasta que se actualicen.

## Lo que queda sin comprobar

Es lectura de código más una nota real. No se ha corrido ninguna prueba de esto.
