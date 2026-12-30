# Diseño: la hora del toque la decide una sola función

Leído sobre `app-login` 13ff72a. Reglas: base 33 (hora verdadera, "hora por revisar", 48 h), base 27, R9 y R10 de turnos, evidencia y R4 de rondas. Es la primera de varias etapas para que no se pierda nada de lo que se anota sin internet; se publica sola y el sistema queda completo con ella. Donde dice "parte 2" o "parte 3" se habla de las etapas que siguen, que tienen su propio diseño. Condominios no se toca. Beto es guarda, Sahir supervisor, Josselyn administradora.

## Causa raíz

Nace en la base. Tres funciones contestan a qué hora pasó lo que llega tarde y una cuarta contesta si llegó tarde. **No coinciden entre sí, y al pasar su límite inventan una hora:**

- `private.device_time` recorta a "hace 2 horas" lo que tenga más de 2.
- `private.entry_at` recorta a "hace 24 horas" lo que tenga más de 24.
- `private.device_time_stale` repite el límite de 2 horas para las rondas.
- `private.is_offline` compara por su cuenta la hora del teléfono con la del servidor.

Beto anota una novedad a las 8:05 sin señal, le vuelve a las 18:10, y queda escrita a las 16:10. Esa hora no existió, y nadie ve que es inventada. De lo mismo salen el ingreso, la salida, el incidente, la foto y el pánico con hora falsa.

Y tres más tienen su propia copia de un pedazo de la regla:

- `private.panic_position_set` evita por su cuenta la hora futura.
- `private.shift_apply` también, para una llegada adelantada más de 5 minutos.
- `private.cover_auto_arrive` repite los 5 minutos de "llegó tarde".

**Esta regla se decide hoy en 7 lugares y queda en 1.** La lista salió de buscar con un patrón, en el texto vigente de todas las funciones, cada comparación entre una hora que llega de fuera y la del servidor. Esa misma búsqueda es la prueba C15.

## Función dueña de la regla

- `private.note_hour`

## Cómo decide

`private.note_hour(dicha, reloj, piso, ahora)` solo calcula. No escribe, no espera y no lee tablas. Contesta cinco cosas:

| Contesta | Qué es |
|---|---|
| `at` | La hora que se escribe y se muestra |
| `decides_at` | La hora con la que se decide un turno. Si no se pudo comprobar, es la de entrada |
| `sure` | Si se pudo comprobar |
| `said` | La hora dicha, ya corregida, nunca del futuro. Solo la usa el pánico |
| `late` | Si el toque fue hace más de 5 minutos. En las filas 7 y 8, siempre sí: una hora vieja que no se comprobó no pasa por reciente. **En inicio, recibir y entregar, "sin señal" se escribe con `sure` y `late` a la vez.** Es lo de hoy: ahí sale de la hora que decide, y sin comprobar esa es la de entrada |

Se mira de arriba abajo y vale la primera fila que se cumpla:

| | Lo que trae | `at` | `decides_at` | `sure` |
|---|---|---|---|---|
| 1 | Sin hora | Ahora | Ahora | Sí |
| 2 | **Con contador del teléfono** (`age_s`): no se reinició desde el toque | Ahora menos lo que contó; si cuadra con la dicha por menos de 1 minuto, la dicha | Igual | Sí |
| | *Desde aquí, sin contador: primero se corrige la hora dicha con `sent`, si vino, y se sigue con la corregida* | | | |
| 3 | Adelantada hasta 5 minutos | Ahora | Ahora | Sí |
| 4 | Adelantada más de 5 minutos | Ahora | Ahora | No |
| 5 | **Trae el último contacto** (`good_at`) o hay piso, y cae entre ese momento, con 1 minuto de tolerancia, y ahora | La corregida | Igual | Sí |
| 6 | No trae contacto ni piso, y es de hasta 2 horas (con el mismo minuto de tolerancia de la fila 5) | La corregida | Igual | Sí |
| 7 | Cualquier otra, de **hasta 48 horas** | La corregida | Ahora | No |
| 8 | Cualquier otra, de **más de 48 horas** | Ahora | Ahora | No |

- **Es lo que hoy hace `entry_at`, entero, con tres diferencias:** se va el recorte a 24 horas; la hora sin comprobar se conserva hasta 48 en vez de botarse; y se tolera un adelanto de 5 minutos en vez de 1 o 2. El APK de hoy manda `age_s`, `sent` y `good_at` al iniciar turno, recibir, entregar, cambiar de puesto y cubrir: ahí no pierde ni un minuto de margen.
- **Por qué `at` conserva la hora dicha:** la regla base 33 dice que sin comprobar "se acepta con hora por revisar". Casi siempre es la verdadera. Poner la de entrada escribiría que la novedad de las 8:05 pasó a las 18:10.
- **Por qué 48 horas solo para la que no se comprobó (fila 8):** es el margen de la regla base 33. Más allá no es un guarda sin señal, es un teléfono con la fecha mala: un año atrás, el registro quedaría enterrado un año atrás. Vale la de entrada, y la dicha queda en la constancia. A una hora comprobada con el contador no se le pone tope, porque es la verdadera; si alcanza para un turno lo decide la ventana de siempre.
- **Por qué 5 minutos de adelanto (fila 3):** es el mismo margen con que se dice "sin señal". Un reloj 3 minutos adelantado no ensucia cada anotación con una duda, y adelantarse no le sirve a nadie: vale ahora.
- **Por qué `decides_at` no la usa:** cambiar la hora del teléfono no puede servir para llegar a tiempo. Es lo de hoy.
- **Las filas para el registro de la hora del APK nuevo** (`ClockLog`) no están aquí. Se agregan a esta misma función en la parte 3, que es cuando algún teléfono las manda.

**Lo que no se pudo comprobar deja constancia.** `private.note_take(clase, referencia, sitio, dicha, reloj, piso, ahora)` llama a `note_hour`. Si `sure` es "no", escribe un renglón en `private.note_receipts` con las dos horas. Es la única que escribe ahí. Si es "sí", no escribe nada: la hora ya queda en el hecho. Repetir el mismo envío no hace otro renglón: su id sale de persona, clase, referencia y hora dicha.

**La constancia se deja al escribir el hecho, nunca antes.** La función que necesita la hora antes de saber si va a escribir se la pregunta a `private.note_hour`, y llama a `note_take` después de escribir, con el mismo "ahora" las dos veces. En "No puedo llegar" y en la demora ese "ahora" es la hora de verdad (`clock_timestamp()`) y no la de cuando empezó la acción, como hoy: a quien mandan se le anota con ella, y con la otra parecería mandado después de avisar. Si no, un envío que entró comprobado, perdió la respuesta y se repite 3 horas después dejaría "no se pudo comprobar" para siempre sobre algo que sí se comprobó. Un "Llegué" que solo suma el escaneo a una llegada ya anotada, o que ya no cuenta, deja la duda en el escaneo y no en el turno.

**No se amontona nada por revisar.** Solo dos cosas piden una decisión, y las dos ya tienen dónde:

| Qué | Dónde se ve y quién decide, hoy y después |
|---|---|
| Turno, relevo, cubrir | "Hora por revisar" en Turnos: `public.shift_clock_review`, supervisor del sitio o administración |
| Punto de ronda | No cuenta solo; la alerta de esa ronda sigue abierta y dice "por revisar" |
| Novedad, visita, incidente, foto y respuestas | No piden decisión. El renglón muestra las dos horas |

**Lo que llega tarde se ve arriba, no enterrado.** Tres listas ordenan y cortan por la hora del hecho: trae las 20 más nuevas, y una novedad de ayer que entró recién queda fuera aunque el contador diga "1 nueva". Con una hora verdadera de hace 30 horas pasa igual, así que no se arregla con el tope. **Pasan a ordenar y cortar por la hora de entrada** (`created_at`), que es la que ya usa el contador (`public.novelty_counts`), y siguen mostrando la hora del hecho:

| Lista | Hoy | Queda |
|---|---|---|
| Bitácora del sitio, `site_detail.dart` | 20 por `happened_at` | 20 por `created_at` |
| Bitácora del guarda, `guard_log.dart` | 15 por `happened_at` | 15 por `created_at` |
| Novedades del sitio, `public.site_novelties` | 50 por `happened_at` | 50 por `created_at` |

Las novedades que ve el cliente (`public.client_novelties`) no se tocan: son pantalla de Condominios, y las ve cuando la administración las marca, no cuando entran. Visitas, rondas y fotos se buscan por su día, y ahí la hora del hecho es la correcta.

## Función por función

**Por dónde le llega el dato, igual para todas:** cada una ya recibe la hora dicha en su parámetro de siempre y se la pasa a la dueña. El reloj solo lo reciben las seis de turnos (`p_clock`); el recorrido lo arma de cada lectura. Las demás no lo reciben: caen en las filas "solo la hora dicha". **Ninguna cambia de nombre ni de parámetros.** Cómo les llegará el reloj a las que no lo reciben es de la parte 2, y no necesita tocarlas otra vez.

**Con `private.note_take`, 17:**

| Función de hoy | Qué hace hoy con la hora, y qué lo pide | Qué usará | Se borra de ella |
|---|---|---|---|
| `public.record_verification` | Inicio con hora del toque, hasta 24 h; sin comprobar, la de entrada y marca `clock_flag` (R9) | `decides_at`, `sure`. La marca sigue | `entry_at`, `is_offline` |
| `public.record_handover` | Lo mismo al recibir y entregar, y nunca antes que su acta anterior (R9) | `decides_at`, `sure`. El orden entre actas sigue igual | `entry_at`, `is_offline` |
| `public.rotate_post` | Cambio de puesto (R7, R9) | `decides_at` | `entry_at` |
| `public.shift_cover_arrive` | "Llegué" con piso en la hora en que lo mandaron (regla base 35, R18) | `decides_at`, `sure`, con el mismo piso | `entry_at` |
| `public.cover_cant_arrive`, `public.cover_delay` | "No puedo llegar" y "Voy tarde" (regla base 15) | `decides_at` | `entry_at` |
| `private.patrol_record` | Más de 2 h: guarda el punto y no lo une a ninguna ronda (R4 de rondas) | Escribe `at`. Si es `late` y no `sure`, no lo une: lo mismo de hoy | `device_time`, `device_time_stale`, `is_offline` |
| `public.photo_submit` | Foto pedida; si se tomó antes del plazo, cierra su alerta | Escribe `at`. Si es `late` y no `sure`, no cierra la alerta | `device_time`, `is_offline` |
| `private.entry_insert`, `public.gate_register_exit`, `public.register_exit` | Visitas; la salida nunca antes que su ingreso | `at`, `late`. Ese tope sigue | `device_time`, `is_offline` |
| `public.add_log_entry`, `public.submit_incident_report`, `public.photo_cannot_leave` | Novedad, incidente, "no puedo dejar el puesto" | `at`, `late` | `device_time`, `is_offline` |
| `public.guard_return_answer`, `public.record_location_evidence`, `public.report_op_saved` | "¿Qué pasó?", ubicación de un registro, "Se guardó a las…" (R7) | `at` | `device_time` |

**Con `private.note_hour` directo, 6. Nunca escriben constancia:**

| Función de hoy | Qué hace hoy | Qué usará |
|---|---|---|
| `private.guard_beat_store` | Un latido de más de 2 h cuenta como "hace 2 h"; el "visto" es ahora | `decides_at`: quien acaba de hablar está vivo ahora. Un teléfono con la fecha atrasada un día **sigue contando**, como hoy. Le pasa `late` a `private.beat_settle` |
| `private.cover_beat_store` | Igual, y puede marcar solo la llegada si el latido tiene menos de 5 minutos | `decides_at`, y le pasa `late` a `private.cover_auto_arrive`. Un latido viejo no puede decir "llegó ahora" |
| `private.track_store` | Guarda la lectura solo si es segura y reciente | Lo mismo |
| `private.panic_create` | "Lo apretó a las…" y la marca de atraso | `said` y `late`. **No cambia si suena, a quién ni cuándo:** `private.panic_admin_tick` y `private.panic_ring` miran esa hora, y con `at` un teléfono con la fecha mala tardaría 2 minutos más en llegar a administración. Lo de hace 10 h dirá su hora y no "hace 2 h". La hora de su ubicación (`p_pos_at`), que hoy también compara por su cuenta, es otro dato: si viene, se le pregunta a la dueña con él y vale su `said`; si no viene, vale la del toque |
| `private.panic_sms_note` | Hora en que salió el SMS | `at` |
| `private.panic_position_set` | Hora de cada posición de un SOS en ruta. Solo evita la del futuro, por su cuenta | `said`: lo mismo de hoy. Con `at`, una posición vieja de un teléfono con la fecha mala pasaría por la de ahora. Se borra su propia comparación. Una posición sigue sin pisar a otra más nueva |

**Pierden su copia de la regla, 3.** No llaman a la dueña: reciben la respuesta ya dada.

| Función de hoy | Qué hace hoy | Qué queda | Se borra de ella |
|---|---|---|---|
| `private.cover_auto_arrive` | "Si el latido tiene más de 5 minutos, no marca la llegada" | Recibe `late` y no compara nada. Sus demás condiciones siguen | `p_at < now() - interval '5 minutes'` |
| `private.beat_settle` | Le pasa a la anterior la hora del latido guardado, y esa hora la frena | Recibe `late` de `private.guard_beat_store` y se lo pasa. Sin esto, un teléfono con la fecha atrasada marcaría la llegada solo, porque su hora ya viene como "ahora" | |
| `private.shift_apply` | Una llegada del futuro pasa a "ahora" y deja "Hora por revisar" | Nada: quien la llama ya le da una hora que no puede ser del futuro, y ya deja esa marca si no se comprobó (`public.record_verification`, `public.record_handover`) | Esa condición, su marca y la variable `v_future` |

**Quien toca una hora del teléfono y no decide a qué hora pasó algo.** Se quedan como están y C15 las nombra una por una:

| Función | Por qué no es la misma regla |
|---|---|
| `private.entry_last` | No decide: recibe la hora ya decidida y le aplica la misma corrección a la última ubicación conocida |
| `public.report_rejected_op` | Escribe "Hora del teléfono: 8:05" como texto. Es lo que dijo, y lo dice así |
| `public.report_clock_jump`, `private.flag_clock_arrivals` | Avisan que el reloj está mal. Leerán el registro de la hora en la parte 3 |
| `public.guard_clock_check` | Mide cuánto se aparta el reloj (más de 3 minutos) para avisarle al guarda y marcar sus llegadas. No le pone hora a nada |
| `private.guard_turn_site` | Recibe la hora ya decidida y pregunta si es de los últimos 15 minutos. Es la regla de quién está de turno sin horario |
| `private.shift_cover_do`, `public.site_cover_open`, `public.alert_respond`, `private.alert_commit`, `public.entry_resident_reply` | Es una hora que elige una persona hacia adelante: a qué hora llego, hasta cuándo vale. No dice cuándo pasó algo |
| `private.guard_duty`, `public.case_files` | Es un "desde cuándo buscar", no la hora de un toque |
| `private.power_clean` y "estuve dormido desde" en `private.guard_beat_store` | Miden cuánto duró algo entre dos horas del mismo reloj |

`private.panic_create` compara además la hora dicha con la baja de la cuenta (`private.account_was_off_at`). Es otra regla, sigue igual, y recibe `said`: lo mismo de hoy.

**El candado del teléfono registrado no se afloja.** Hoy no se exige a un inicio que llega tarde, y por eso no puede bastar con atrasar el reloj. La condición es `sure` y `late` a la vez: sin comprobar, se exige.

## Qué se borra

- `private.device_time`
- `private.device_time_stale`
- `private.entry_at`
- `private.is_offline`
- Las comparaciones propias de `private.cover_auto_arrive`, `private.shift_apply`, `private.panic_position_set` y `private.panic_create`.

## Qué más cambia

- `private.note_take`, nueva.
- `private.note_receipts`, tabla nueva, sin acceso desde la app: persona, empresa, sitio, clase, referencia, hora dicha, reloj y hora de entrada. Que haya renglón ya dice que no se pudo comprobar. No guarda lo que decía la anotación. Entra a `registro-datos-legal`.
- `public.note_doubts`, nueva: para las referencias que se están mirando, da las dos horas. Solo supervisor del sitio, administración y monitoreo de esa empresa.
- Las 26 funciones de las tres tablas (las 22 que llaman a las viejas y las cuatro que tienen o cargan una copia), solo sus líneas de hora: `public.record_verification`, `public.record_handover`, `public.rotate_post`, `public.shift_cover_arrive`, `public.cover_cant_arrive`, `public.cover_delay`, `private.patrol_record`, `public.photo_submit`, `private.entry_insert`, `public.gate_register_exit`, `public.register_exit`, `public.add_log_entry`, `public.submit_incident_report`, `public.photo_cannot_leave`, `public.guard_return_answer`, `public.record_location_evidence`, `public.report_op_saved`, `private.guard_beat_store`, `private.cover_beat_store`, `private.track_store`, `private.panic_create`, `private.panic_sms_note`, `private.panic_position_set`, `private.cover_auto_arrive`, `private.beat_settle`, `private.shift_apply`. `private.cover_auto_arrive` y `private.beat_settle` ganan un parámetro; las llaman las funciones de esta lista y, a la segunda, también el procedimiento `private.beat_finish`, que termina lo que quedó a medias y nunca marca llegadas. Por eso el parámetro nuevo de `private.beat_settle` vale "sí llegó tarde" si no se lo dicen: quien no sabe, no marca una llegada. `private.beat_finish` no se toca.
- `public.site_novelties`, `lib/screens/sites/site_detail.dart` y `lib/screens/guard/guard_log.dart`: el orden de las listas. Un índice nuevo de `public.site_log` por sitio y hora de entrada.
- `lib/screens/sites/site_detail.dart`, `visit_history.dart` y `photo_reports.dart`: donde ya dice "sin señal", agregan las dos horas si hay duda. `patrol.dart` no: un punto con hora sin comprobar no queda en ninguna ronda (R4), así que su duda se dice en la alerta, que es donde se decide. La web lo trae al publicar; el APK, con el siguiente. Ninguna regla depende de eso.
- `private.hora` y, en la app, `fmtWhen` (`lib/util/clock.dart`): si la hora es de hace más de medio año, dicen también el año. Hoy dicen el día y el mes, y la de un teléfono con la fecha un año atrás se lee como de hoy.
- `supabase/tests/una_regla_un_dueno.sql`: entra `private.note_hour`. `supabase/tests/una_sola_regla_de_hora.sql` pasa a los nombres nuevos.
- `public.alert_reply`, `public.fault_reply` y `public.case_consequence_answer` **no están aquí:** hoy no reciben ninguna hora. Van en la parte 2.

## Mensajes

| Quién | Dónde | Dice |
|---|---|---|
| Supervisor, administración, monitoreo | Novedad, visita o foto con hora sin comprobar | "8:05 según su teléfono. Llegó al sistema a las 18:10. No se pudo comprobar la hora" |
| Supervisor, administración | Turnos | "Hora por revisar", el de hoy |
| Supervisor, administración, monitoreo | Alerta de una ronda con hora sin comprobar | "Garita · hora del teléfono: 29/12 8:05, sin comprobar · no cuenta para la ronda hasta que alguien lo revise". Con el día si no es de hoy, y con el año si es de hace más de medio año. Hoy dice "hace más de 2 horas", que deja de ser el límite |
| Guarda | | Nada nuevo |

## Qué pasa si

| Rol | Caso | Qué pasa |
|---|---|---|
| Guarda | Anota sin señal y le vuelve a las 10 horas, con el APK de hoy | Queda con la hora de su teléfono, las dos a la vista, y arriba en la lista |
| Guarda | Inicia turno sin señal y entra a las 20 horas, sin reiniciar | Su hora, segura, como hoy |
| Guarda | Lo mismo, a las 30 horas | Su hora verdadera. Hoy diría "hace 24 h". Si cuenta o no para el turno lo sigue decidiendo la ventana de siempre |
| Guarda | Adelantó el reloj 3 horas para parecer puntual | El contador lo descubre: vale la real |
| Guarda | Su teléfono tiene la fecha un año atrás | La novedad queda con la hora de entrada, se ve arriba, y dice qué hora marcaba el teléfono |
| Guarda | Su reloj está 3 minutos adelantado | Nada que revisar |
| Guarda | Reinició, sin último contacto | Turno: la de entrada y "Hora por revisar" |
| Guarda | Foto tomada a tiempo hace más de 2 horas, con el plazo ya vencido | Queda con su hora. **La alerta no se cierra sola:** la hora no está comprobada. Hoy a veces se cierra, apoyada en una hora inventada. Con la parte 3 vuelve a cerrarse sola, con prueba |
| Garita | Salida sin señal de hace 5 horas | Su hora, nunca antes del ingreso |
| Supervisor | Latido viejo cerca del puesto que va a cubrir | No le marca la llegada |
| Administración | Mira una lista con 40 novedades de una caída | Una sola consulta para las que dicen "sin señal" |
| Quien pide auxilio | Un pánico que no había podido salir en 10 horas | Suena igual que hoy y dice la hora de su teléfono |
| Quien pide auxilio | Su teléfono tiene la fecha un año atrás | Suena igual que hoy, a los mismos y en los mismos minutos |

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Novedad, ingreso, salida, incidente, foto y "¿Qué pasó?" de hace 10 h, solo con hora dicha: `at` es la dicha, y hay constancia con las dos horas | `supabase/tests/hora_del_toque.sql` |
| C2 | **Lo de antes contra lo de ahora:** todas las combinaciones de hora (también adelantada), contador, reinicio, contacto y piso. Hasta 24 h con reloj y hasta 2 h sin reloj, mismo resultado que `entry_at` y `device_time`. Las únicas diferencias son las filas de este diseño | `supabase/tests/hora_del_toque_igual_que_antes.sql` |
| C3 | Inicio, relevo, cambio de puesto y cubrir de hace 20 h con contador: su hora. De hace 30 h: su hora, sin recorte | `supabase/tests/hora_del_toque.sql` |
| C4 | Reloj 3 h adelantado al tocar y corregido al subir: vale la real | `supabase/tests/hora_del_toque.sql` |
| C5 | Reinicio con último contacto: segura. Sin contacto y de más de 2 h: `decides_at` es la entrada, y sale "Hora por revisar" | `supabase/tests/hora_del_toque.sql` |
| C6 | "Llegué" sin comprobar, con el piso de la hora en que lo mandaron: igual que hoy | `supabase/tests/hora_del_toque.sql` |
| C7 | Punto de ronda de hace 3 h sin reloj: se guarda con su hora, no se une, y la alerta sigue | `supabase/tests/hora_del_toque.sql` |
| C8 | Foto con hora sin comprobar: queda y no cierra la alerta. Comprobada y a tiempo: la cierra | `supabase/tests/hora_del_toque.sql` |
| C9 | Teléfono con la fecha un día atrasada: su latido cuenta y no suena "Sin señales" | `supabase/tests/hora_del_toque.sql` |
| C10 | Latido viejo, y latido de un teléfono con la fecha un día atrasada, junto al puesto por cubrir: no marcan la llegada, ni por el camino del guarda ni por el de quien cubre | `supabase/tests/hora_del_toque.sql` |
| C11 | Atrasar el reloj no libra del teléfono registrado | `supabase/tests/hora_del_toque.sql` |
| C12 | Pánico de hace 10 h, y de un teléfono con la fecha un año atrás: entra, suena a los mismos, dice su hora y no deja constancia. De una cuenta que estaba de baja a esa hora: no entra, como hoy | `supabase/tests/hora_del_toque.sql` |
| C13 | El mismo envío dos veces: una constancia. El que entró comprobado y se repite horas después (ubicación, punto de ronda, demora, "No puedo llegar", "Llegué"), y un "Llegué" que no se acepta: ninguna | `supabase/tests/hora_del_toque.sql` |
| C14 | `public.note_doubts`: Sahir ve lo de sus sitios; ni un guarda, ni un cliente, ni otra empresa ven nada | `supabase/tests/hora_del_toque.sql` |
| C15 | Búsqueda por patrón en todas las funciones vigentes. Fuera de la dueña y de las excepciones nombradas arriba una por una, ninguna función compara una hora del teléfono con la del servidor, y las cuatro de antes ya no existen | `supabase/tests/una_regla_un_dueno.sql` |
| C16 | Un pánico, un acta y una novedad que entran a la vez que se publica: la hora de antes entera o la nueva entera, nunca un error. Con la bitácora, los sitios o las empresas ocupadas, el pánico no espera más de 3 segundos (lo mide C36 de esa prueba, por cada tabla que toma la migración) | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C18 | Sin comprobar: de 47 h vale la dicha; de 49 h y de un año, la de entrada, y la constancia guarda la dicha. Comprobada con contador, de 60 h: la suya | `supabase/tests/hora_del_toque.sql` |
| C19 | Una novedad de hace 30 h entra con 25 más nuevas ya escritas: sale primera en las listas del sitio y del guarda, y coincide con el contador | `supabase/tests/hora_del_toque_listas.sql` |
| C20 | Reloj 3 minutos adelantado: sin constancia. 3 horas adelantado, sin contador y con `sent`: corregida y segura. Sin `sent`: ahora y constancia | `supabase/tests/hora_del_toque.sql` |
| C21 | Inicio y relevo sin comprobar: "sin señal" se escribe como hoy | `supabase/tests/hora_del_toque_igual_que_antes.sql` |
| C22 | Posición de un SOS: la adelantada vale ahora, la vieja no pisa a la nueva, y la de hace un año no se muestra como de ahora | `supabase/tests/hora_del_toque.sql` |
| C23 | Llegada con el reloj adelantado 3 h y sin comprobar: hora de entrada y **una sola** marca "Hora por revisar", con `private.shift_apply` ya sin su copia | `supabase/tests/hora_del_toque_igual_que_antes.sql` |
| C17 | Las pantallas dicen las dos horas cuando hay duda, y solo entonces | `test/hora_sin_comprobar_test.dart` |

Salen en rojo con la base de hoy: C1, C3 a 30 h, C8, C12 en la hora que dice, C13 a C15, C17, C18 y C19. Los demás cuidan lo que no puede cambiar.

## Publicar

Dos migraciones (`docs/contrato-y-revision.md`, §10). La primera crea lo nuevo y cambia las 26 funciones. Lo que ocupa tablas de todos va al final: el índice de `public.site_log` y las llaves de `private.note_receipts` a empresas y sitios. Un pánico nuevo escribe en la bitácora, así que esa tabla se toma esperando 2 segundos como mucho y soltándola para volver a intentar. La segunda espera a que termine lo que ya había empezado y borra las cuatro, y las versiones de `private.cover_auto_arrive` y `private.beat_settle` sin el parámetro nuevo: hasta ahí se quedan, porque un latido que ya venía a medias las sigue llamando. No recalcula nada viejo: las horas ya escritas se quedan. Sirve al APK de hoy sin instalar nada; solo el orden nuevo de la bitácora que ve el guarda (`guard_log.dart`) llega con el siguiente APK. Volver atrás: otra migración con el texto anterior; las constancias se quedan. Va después de los PR 304, 306, 308 y 310. Ninguno cambia alguna de las 26 funciones; el 306 sí toca dos de las pantallas (`site_detail.dart` y `photo_reports.dart`), y se parte de cómo las deje. Si otro PR cambia una de las 26 antes, se parte del texto de ese día.

## Contratos que se corrigen con esta parte

Turnos: la lista de códigos de la sección 1, R9, R18 y R19, y la fila "¿A qué hora llegó, recibió o entregó?" pasan de `private.entry_at` a `private.note_hour`. Rondas, evidencia y R4: "más de 2 horas" pasa a "hora sin comprobar".

## Decidido por Claude

Todos menos el segundo: `no cambia quién puede, a quién le suena ni quién responde`.

- La hora sin comprobar se muestra tal como la dijo el teléfono, con la de entrada al lado.
- Una foto con hora sin comprobar ya no cierra sola su alerta. **Cambia a quién le suena:** hoy se cierra sola si la foto dice ser de hace más de 2 horas y el plazo venció hace menos de 2; con esto sigue abierta y sube como cualquiera. Espera el sí de Isaac.
- La constancia de una hora sin comprobar se queda siempre.
- Se tolera un adelanto de hasta 5 minutos en todos. Hoy es 2 en unas y 1 en otras.
- Las listas de bitácora y novedades se ordenan por cuándo entró cada una.
- Pasadas 48 horas sin poder comprobar la hora, vale la de entrada.

## Qué no se comprobó

Es lectura de código. No se corrió ninguna prueba.
