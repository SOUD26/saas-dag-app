# Diseño: qué hecho es una alerta se guarda como dato

PR propio, entre el 225 y el 226. Contrato: no cambia ninguna regla. Nadie ve nada distinto, a nadie le suena distinto y nadie puede hacer más ni menos.

En una frase: hoy el sistema sabe qué pasó leyendo el título de la alerta; aquí pasa a saberlo por un dato propio, y el título queda solo para que lo lea la gente.

## Causa raíz

Nace en la base: la alerta guarda qué pasó solo como texto. Cada función que necesita saberlo compara ese texto a su manera, y la app repite la comparación. Cambiar una palabra del título cambia lo que el sistema decide, sin que nada avise.

Fallas que salen de esa causa, comprobadas en la base local:

1. El título "Parte del incidente" pasó a ser "Informe del guarda", y `private.alert_kind` todavía busca el viejo. Por eso ese informe, también el de heridos o armas, cuenta como "otro" y nace sin número de caso; "Incidente reportado" sí lo lleva.
2. "Novedad convertida en incidente" tiene el mismo problema.
3. "No se guardó" cuenta como registro no aceptado para aprobar el teléfono y como "otro" para todo lo demás.
4. Un caso de "no inició turno" que ya dice "Puesto sin guarda" es puesto vacío para una función y "no inició turno" para otra.

Este PR quita la causa. **No corrige las fallas 1 y 2**: darles número de caso se vería en pantalla. Con el dato guardado es cambiar un renglón de la tabla, y se decide aparte.

## Función dueña de la regla

| Regla | Dueña |
|---|---|
| Crear una alerta y decir qué hecho es | `private.alert_open` (nueva), la única que inserta en `public.alerts` |
| Cambiar el hecho y el título de una que ya existe | `private.alert_fact` (nueva), la única que los actualiza |
| Qué significa cada hecho (con qué regla va, si dice que el puesto está vacío, si le falta un guarda, si se resuelve aprobando el teléfono) | la tabla `private.alert_kinds` (nueva), un renglón por hecho; la leen `private.alert_kind`, `private.case_post_empty` y `private.case_needs_guard` |

## Qué más cambia

- `alerts.kind` (columna nueva de la tabla `alerts`): obligatorio, sin valor de fábrica y atado a la tabla. Si alguien crea una alerta sin decir qué hecho es, la base la rechaza, y las pruebas lo ven antes de publicar.
- `private.alert_open` recibe el hecho y lo mismo que hoy lleva cada alta. Devuelve la alerta, o nada si el aviso ya existía o se juntó a otro caso. Las funciones que preguntan hoy "¿entró?" justo después de insertar pasan a mirar esa respuesta. Las nueve altas que hoy fallan si el aviso se repite siguen fallando igual, el pánico entre ellas.
- `private.alert_fact` recibe el hecho, el título, el detalle y, si toca, la gravedad que hoy ya escribe esa función. No decide la gravedad: eso lo toma el PR 226.
- El hecho que ve la app viaja en `public.alert_card`, que ya acompaña a cada alerta: `kind`, `needs_cover` y `phone_grant`. La app no repite la tabla.
- Los títulos no cambian ni una letra. La app ya instalada los sigue comparando; hasta que todos los teléfonos tengan el APK nuevo, el texto de un título no se toca.

## Los hechos

La tercera columna es lo que contesta hoy `private.alert_kind`, para que la regla de cada alerta siga siendo la misma. La comparé con un guion, uno por uno.

| Hecho | Título de hoy | Regla | Puesto vacío | Le falta guarda | Aprobar teléfono |
|---|---|---|---|---|---|
| `panic` | PÁNICO | `panic` |  |  |  |
| `puesto_sin_guarda` | Puesto sin guarda | `puesto_sin_guarda` | sí | sí |  |
| `puesto_sigue_sin_guarda` | El puesto sigue sin guarda (30 min) | `puesto_sigue_sin_guarda` | sí | sí |  |
| `relevo_sigue_sin_llegar` | El relevo no llegó (30 min): … sigue en el puesto | `puesto_sigue_sin_guarda` |  | sí |  |
| `relevo_no_llego` | El relevo no llegó | `relevo_no_llego` |  |  |  |
| `relevo_sin_decision` | El relevo no llegó (1 hora sin decisión) | `relevo_no_llego` |  |  |  |
| `no_inicio_turno` | El guarda no ha iniciado su turno | `no_inicio_turno` |  |  |  |
| `puesto_no_entregado` | No entregó el puesto | `puesto_no_entregado` |  |  |  |
| `puesto_incompleto` | Falta un guarda en el puesto | `puesto_incompleto` |  |  |  |
| `arma_sin_licencia` | Arma sin licencia vigente | `relevo_sin_entrega` |  |  |  |
| `relevo_no_cuadra` | El relevo no cuadra | `relevo_sin_entrega` |  |  |  |
| `relevo_sin_entrega` | Relevo sin entrega | `relevo_sin_entrega` |  |  |  |
| `entrega_con_novedades` | Entrega con novedades | `relevo_sin_entrega` |  |  |  |
| `inventario_con_novedades` | Inventario con novedades | `relevo_sin_entrega` |  |  |  |
| `recepcion_con_novedades` | Recepción con novedades | `relevo_sin_entrega` |  |  |  |
| `sin_senales` | Sin señales del guarda | `sin_senales` |  |  |  |
| `fuera_del_puesto` | Guarda fuera del puesto | `fuera_del_puesto` |  |  |  |
| `sin_ubicacion` | Guarda sin ubicación | `sin_ubicacion` |  |  |  |
| `foto_pedida` | Foto pedida: … | `foto_pedida` |  |  |  |
| `foto_no_tomada` | El guarda no pudo tomar la foto: … | `foto_no_tomada` |  |  |  |
| `foto_sin_respuesta` | Solicitud de foto sin respuesta: … | `foto_no_tomada` |  |  |  |
| `foto_no_atendida` | Solicitud de foto no atendida | `foto_no_tomada` |  |  |  |
| `foto_no_enviada` | Reporte con foto no enviado | `foto_no_tomada` |  |  |  |
| `foto_no_pudo_salir` | No pudo salir a tomar la foto | `foto_no_tomada` |  |  |  |
| `foto_fuera_del_sitio` | Foto tomada fuera del sitio | `foto_no_tomada` |  |  |  |
| `sitio_sin_foto` | Sitio sin reporte con foto (y el del doble del máximo) | `otro` |  |  |  |
| `verificacion_inicio` | Inicio de turno … | `verificacion_inicio` |  |  |  |
| `verificacion_de_nuevo` | Re-verificación … | `verificacion_inicio` |  |  |  |
| `inicio_fuera_del_sitio` | Inicio de turno fuera del perímetro | `verificacion_inicio` |  |  |  |
| `inicio_sin_ubicacion` | Inicio de turno sin ubicación (… min) | `verificacion_inicio` |  |  |  |
| `ronda_no_hecha` | Ronda no hecha | `otro` |  |  |  |
| `ronda_incompleta` | Ronda incompleta | `otro` |  |  |  |
| `rondas_no_hechas` | Rondas no hechas (…) | `otro` |  |  |  |
| `rondas_seguidas` | Dos rondas seguidas sin hacer, Rondas seguidas sin hacer (…) | `otro` |  |  |  |
| `ronda_fuera_del_sitio` | Ronda escaneada fuera del sitio | `otro` |  |  |  |
| `ronda_hora_por_revisar` | Escaneo de ronda con hora por revisar | `otro` |  |  |  |
| `ronda_ubicacion_falsa` | Ronda escaneada con ubicación falsa | `otro` |  |  |  |
| `ronda_ubicacion_imprecisa` | Escaneo de ronda con ubicación imprecisa | `otro` |  |  |  |
| `ronda_sin_ubicacion` | Escaneo de ronda sin ubicación | `otro` |  |  |  |
| `trabajador_tras_el_cierre` | Trabajador dentro después del cierre | `otro` |  |  |  |
| `no_salio_a_su_hora` | No ha salido a su hora | `otro` |  |  |  |
| `permiso_obra` | Permiso de obra por aprobar | `permiso_obra` |  |  |  |
| `quien_cubria_no_llego` | Dijo que cubría y no ha llegado | `otro` |  |  |  |
| `otro_telefono` | Guarda en otro teléfono | `otro` |  |  |  |
| `siguio_en_otro_telefono` | Guarda siguió el turno en otro teléfono | `otro` |  |  |  |
| `telefono_se_reinicio` | Teléfono del guarda se reinició | `otro` |  |  |  |
| `app_dormida` | Sin señales · teléfono | `otro` |  |  |  |
| `telefono_no_molestar` | Teléfono sin permiso «No molestar» | `telefono_no_molestar` |  |  |  |
| `registro_no_aceptado` | Registro no aceptado … (de versiones viejas) | `registro_no_aceptado` |  |  | sí |
| `telefono_no_registrado` | Teléfono no registrado: … | `registro_no_aceptado` |  |  | sí |
| `registro_no_guardado` | No se guardó: … | `otro` |  |  | sí |
| `registro_reintentando` | Todavía no se guarda: … | `otro` |  |  |  |
| `incidente` | Incidente reportado, Parte del incidente | `incidente` |  |  |  |
| `informe_del_guarda` | Informe del guarda (y el de heridos o armas) | `otro` |  |  |  |
| `novedad_a_incidente` | Novedad convertida en incidente | `otro` |  |  |  |
| `supervisor_sin_actividad` | Supervisor sin actividad: … | `supervisor_sin_actividad` |  |  |  |
| `sin_monitoreo` | Sin monitoreo | `sin_monitoreo` |  |  |  |
| `sitio_sin_emergencia` | Sitio sin números de emergencia | `sitio_sin_emergencia` |  |  |  |
| `puesto_sin_turno` | Puesto sin turno programado | `puesto_sin_turno` |  |  |  |
| `ubicacion_imprecisa` | Ubicación imprecisa | `ubicacion_imprecisa` |  |  |  |
| `ubicacion_falsa` | Ubicación falsa detectada | `otro` |  |  |  |
| `ingreso_con_excepcion` | Ingreso sin … (excepción) | `otro` |  |  |  |
| `llegada_no_cuadra` | La llegada no cuadra | `otro` |  |  |  |
| `llego_sin_qr` | Llegó sin leer el QR | `otro` |  |  |  |
| `justificaciones_repetidas` | Justificaciones repetidas | `otro` |  |  |  |
| `otro` | Cualquier alerta vieja cuyo título ya nadie crea | `otro` |  |  |  |

**Lo único que contesta distinto por dentro:** los casos de la falla 4. Hoy la regla sale de quién abrió el caso; ahora sale de lo que el caso dice. No se ve: esas reglas tienen los mismos destinatarios, y lo demás solo lo usa `private.alert_ladder_tick`, que escribe una tabla de comparación que nadie lee.

## Qué se borra

| Dónde | Qué se quita | Qué queda |
|---|---|---|
| Altas directas en `private.cover_arrival_tick`, `private.duty_end`, `private.duty_fault_case`, `private.duty_phone_check`, `private.emergency_gap_tick`, `private.entry_alert_open`, `private.entry_insert`, `private.hand_cut_after_close`, `private.location_flag`, `private.monitor_gap_tick`, `private.overstay_tick`, `private.panic_create`, `private.patrol_missed_alert`, `private.patrol_record`, `private.phone_sleep_check`, `private.photo_request_alert`, `private.photo_tick`, `private.post_empty_check`, `private.post_no_shift_tick`, `private.post_short_tick`, `private.presence_check`, `private.presence_just_track`, `private.relief_tick`, `private.shift_end_tick`, `private.shift_location_tick`, `private.start_tick`, `private.submit_handover_do`, `private.supervisor_idle_tick`, `private.verification_alert`, `public.add_log_entry`, `public.close_shift_absence`, `public.guard_phone_claim`, `public.novelty_to_incident`, `public.photo_cannot_leave`, `public.photo_submit`, `public.report_phone_setup`, `public.report_rejected_op`, `public.request_works_permit`, `public.submit_incident_report` | cada `insert` en `public.alerts` | llaman a `private.alert_open` |
| Cambios de título en `private.alert_one_case`, `private.duty_end`, `private.duty_fault_case`, `private.patrol_missed_alert`, `private.photo_request_outcome`, `private.post_guard_back`, `public.report_rejected_op` | cada `update` del título | llaman a `private.alert_fact` |
| Comparaciones con el título en `private.alert_kind`, `private.case_post_empty`, `private.case_needs_guard`, `private.alert_one_case`, `private.cover_allowed`, `private.cover_arrive_do`, `private.cover_release`, `private.duty_end`, `private.emergency_gap_tick`, `private.emergency_numbers_changed`, `private.entry_scan_add`, `private.hand_cut_after_close`, `private.location_marks_tick`, `private.patrol_tick`, `private.post_no_shift_tick`, `private.post_short_tick`, `private.presence_check`, `private.shift_cover_do`, `private.shift_end_close`, `private.supervisor_idle_tick`, `public.phone_grant_decide`, `public.phone_grant_info`, `public.report_phone_setup`, `public.report_rejected_op`, `public.set_company_module`, `public.set_monitoring`, `public.shift_cover_arrive`, `public.supervisor_file`, `private.presence_just_track`, `private.alert_notify` | todas | leen `alerts.kind` o la tabla |
| `lib/screens/sites/alert_cover.dart` | los tres títulos que deciden si se ofrece cubrir | `needs_cover` del servidor |
| `lib/screens/admin/alert_views.dart` | los títulos que deciden supervisor sin actividad, "Dijo que cubría" y a quién llamar | `kind` del servidor |
| `lib/screens/sites/call_confirm.dart` | el título de "Sin señales" | `kind` del servidor |
| `lib/screens/sites/case_panel.dart` | los tres títulos de registro no aceptado | `phone_grant` del servidor |

**Lo que se queda, con su razón.** La prueba lleva esta lista cerrada:
- `alertTypeOfTitle` (`lib/screens/sites/alert_history.dart`) agrupa textos para el filtro "Tipo de alerta". No decide nada, y pasarlo al dato cambiaría la lista que se ve.
- `private.alert_post_name` mira si el título ya trae el nombre del puesto, para no escribirlo dos veces.
- `private.post_guard_back` y `private.patrol_record` leen una frase del detalle, no del título. En el primero es la misma causa: por qué quedó vacío el puesto ya lo contesta `private.post_empty`, y pasa a ese dato con el PR 224, que es su dueño.
- `private.late_start_close` busca un mensaje del historial por su texto, para no escribirlo dos veces.

## Alertas ya guardadas

La migración llena el dato una sola vez, a partir de la procedencia y el título, y esa comparación se borra en la misma migración. Se llena reescribiendo la columna y no con una actualización: así no se dispara ningún aviso, no se escribe historial y los teléfonos abiertos no reciben cientos de cambios. Lo que no se reconozca queda como "otro", igual que hoy. Comparé la lista con los títulos que ya existen (solo lectura): nada abierto queda como "otro" que hoy no lo sea.

Mientras corre la migración, la tabla queda ocupada: un pánico que entre en ese momento espera, y si tarda, el teléfono reintenta como hace hoy. Por eso todo lo pesado va antes de tomar la tabla, y la migración se da un máximo de 5 segundos para tomarla: si no puede, falla entera y se repite. Se mide cuánto la tiene ocupada con una copia del tamaño de la real antes de pedir la revisión.

## Publicación y encaje

- Orden: 225, este, 226, 224. Al entrar el 225 se repite el guion sobre `app-login`, porque ese PR reescribe funciones de estas listas.
- Los PR 226 y 224 crean y cambian alertas solo por las dos dueñas. Si traen un `insert` viejo, la prueba los frena.
- Primero la base y después la web y el APK, como siempre. La app anterior funciona con la base nueva. No hay función de servidor.
- Las pruebas que hoy crean alertas a mano (82 altas en 48 archivos) dicen también su hecho. Es un cambio mecánico y no toca lo que comprueban.
- Antes de pedir la revisión del código se corre la suite completa con un vigilante temporal: en cada alerta que nazca o cambie, el dato nuevo tiene que dar la misma respuesta que la función vieja.

## Mensajes por rol

Ninguno nuevo y ninguno cambia. Administrador, supervisor, monitoreo y guarda leen exactamente lo mismo.

## Casos

| N.º | Tema | Qué pasa | Prueba |
|---|---|---|---|
| C1 | Al nacer | Cada función que crea alertas crea la suya: el hecho guardado es el de la tabla, y su título, color y destinatarios son los de hoy | `supabase/tests/hecho_de_la_alerta.sql` |
| C2 | Al nacer | Una función nueva crea una alerta sin decir qué hecho es, o con uno que no existe: la base la rechaza y la prueba nombra la función | `supabase/tests/hecho_de_la_alerta.sql` |
| C3 | Al nacer | Se manda dos veces el mismo aviso (sin señal, el teléfono reintenta): queda una sola alerta y nadie oye dos | `supabase/tests/hecho_de_la_alerta.sql` |
| C4 | Al nacer | Pánico con y sin sitio: nace igual, con número de caso, suena a los mismos y en el mismo orden | `supabase/tests/hecho_de_la_alerta.sql` |
| C5 | Al nacer | Falla al guardar un pánico repetido: responde igual que hoy, no se calla el error | `supabase/tests/hecho_de_la_alerta.sql` |
| C6 | Al nacer | Un aviso se junta al caso abierto del mismo puesto: no nace otra alerta y la función que lo mandó sigue igual que hoy | `supabase/tests/hecho_de_la_alerta.sql` |
| C7 | Cambia | La naranja del puesto pasa a "Puesto sin guarda" al juntarse la roja: cambia el hecho a la vez que el título | `supabase/tests/hecho_de_la_alerta.sql` |
| C8 | Cambia | El guarda se va y el caso abierto pasa a "Puesto sin guarda"; vuelve, y pasa a "El relevo no llegó": el hecho sigue al título en los dos pasos | `supabase/tests/hecho_de_la_alerta.sql` |
| C9 | Cambia | La foto pedida pasa a "sin respuesta" o a "no pudo tomarla": cambia el hecho | `supabase/tests/hecho_de_la_alerta.sql` |
| C10 | Cambia | "Todavía no se guarda" pasa a "No se guardó": cambia el hecho y sigue siendo la misma alerta | `supabase/tests/hecho_de_la_alerta.sql` |
| C11 | Cambia | Ronda no hecha que se repite: pasa a "Rondas seguidas" sin abrir otra | `supabase/tests/hecho_de_la_alerta.sql` |
| C12 | Ya guardadas | Todas las alertas anteriores quedan con su hecho, abiertas y cerradas; ninguna cambia de título, color, estado ni fecha | `supabase/tests/hecho_de_la_alerta.sql` |
| C13 | Ya guardadas | Llenarlas no le suena a nadie, no escribe en ningún historial y no manda nada a los teléfonos abiertos | `supabase/tests/hecho_de_la_alerta.sql` |
| C14 | Ya guardadas | Una alerta vieja con un título que ya nadie crea queda como "otro", como hoy | `supabase/tests/hecho_de_la_alerta.sql` |
| C15 | Se decide igual | Con cada hecho, la respuesta a "¿dice que el puesto está vacío?" y "¿le falta un guarda?" es la de hoy | `supabase/tests/hecho_de_la_alerta.sql` |
| C16 | Se decide igual | Un caso de "no inició turno" que ya dice "Puesto sin guarda" sigue tratándose como puesto vacío | `supabase/tests/hecho_de_la_alerta.sql` |
| C17 | Se decide igual | Supervisor sin actividad, foto, ronda, módulo apagado, monitoreo encendido y sitio con números de emergencia: cada uno cierra solo su propio aviso | `supabase/tests/hecho_de_la_alerta.sql` |
| C18 | Se decide igual | El administrador aprueba el teléfono desde "Teléfono no registrado", "No se guardó" y "Registro no aceptado"; en otra alerta no puede | `supabase/tests/hecho_de_la_alerta.sql` |
| C19 | El título no manda | Se cambia a mano el título de una alerta: subida, cierre, botones y a quién le suena siguen igual | `supabase/tests/hecho_de_la_alerta.sql` |
| C20 | El título no manda | Alguien agrega en la base una comparación con el título: la prueba sale en rojo y dice en qué función | `supabase/tests/una_regla_un_dueno.sql` |
| C21 | El título no manda | Alguien agrega en la app una comparación con el título: la prueba sale en rojo y dice en qué archivo | `test/hecho_de_la_alerta_test.dart` |
| C22 | El título no manda | Una función distinta de `private.alert_open` crea una alerta, o una distinta de `private.alert_fact` cambia el hecho o el título: sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C23 | App | Administrador, supervisor y monitoreo ven "Voy a cubrir" o "Mandar a alguien" en las mismas alertas que hoy | `test/hecho_de_la_alerta_test.dart` |
| C24 | App | "Sin señales" sigue preguntando por qué no reporta; las demás no | `test/hecho_de_la_alerta_test.dart` |
| C25 | App | El administrador ve a quién llamar, supervisor sin actividad y "Dijo que cubría" igual que hoy | `test/hecho_de_la_alerta_test.dart` |
| C26 | App | La fila llega sin el dato (la app la guardó antes de actualizar): no adivina por el título; vuelve a pedirla y mientras tanto no ofrece el botón | `test/hecho_de_la_alerta_test.dart` |
| C27 | App ya instalada | La app anterior lee la alerta con los mismos títulos y las mismas columnas: ve los mismos botones | `supabase/tests/hecho_de_la_alerta.sql` |
| C28 | App ya instalada | El guarda con la app anterior manda lo que tenía guardado sin señal: entra igual, porque ninguna función cambia de nombre ni de datos | `supabase/tests/hecho_de_la_alerta.sql` |
| C29 | Permisos | Nadie con sesión puede crear una alerta directo ni cambiarle el hecho; una empresa no ve el de otra | `supabase/tests/hecho_de_la_alerta.sql` |
