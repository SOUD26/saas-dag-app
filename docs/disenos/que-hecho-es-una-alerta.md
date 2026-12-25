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
| Qué significa cada hecho (con qué regla va, si dice que el puesto está vacío, si le falta un guarda, si se resuelve aprobando el teléfono, si avisa una sola vez, si vale decir "voy") | la tabla `private.alert_kinds` (nueva), un renglón por hecho; la leen `private.alert_kind`, `private.case_post_empty`, `private.case_needs_guard`, `private.alert_once`, `private.entry_alert`, `private.attend_applies` y `private.alert_kind_card` |
| Qué le dice el servidor a la pantalla sobre el hecho: cuál es, si se ofrece cubrir y si se aprueba el teléfono | `private.alert_kind_card` (nueva); la llama solo `public.alert_card` |

## Qué más cambia

- `alerts.kind` (columna nueva de la tabla `alerts`): obligatorio, sin valor de fábrica y atado a la tabla. Si alguien crea una alerta sin decir qué hecho es, la base la rechaza, y las pruebas lo ven antes de publicar.
- `private.alert_open` recibe el hecho y lo mismo que hoy lleva cada alta. Crea la alerta o no hace nada: nunca toca una que ya existe. Devuelve la alerta creada, o nada si el aviso ya existía o se juntó a otro caso. Las funciones que preguntan hoy "¿entró?" justo después de insertar pasan a mirar esa respuesta. Las nueve altas que hoy fallan si el aviso se repite siguen fallando igual, el pánico entre ellas.
- **Quién suma al detalle si la alerta ya existía.** La función que avisa, no la dueña: sabe qué línea falta. Hoy lo hacen dos dentro del mismo `insert` (`on conflict do update`): `private.phone_sleep_check` y `private.patrol_record`. Cuando `private.alert_open` no les devuelve nada, cambian solo `detail` de la alerta con esa llave, y con la condición de hoy, letra por letra:
  - `private.phone_sleep_check` agrega su línea al final (tope de 4000 letras) si la alerta no está revisada, resuelta ni cerrada y la línea no está ya escrita.
  - `private.patrol_record` reemplaza el detalle por la lista completa de puntos si la alerta no está revisada ni resuelta. Hoy no mira si el caso está cerrado, y se deja así.
  - Si dos envíos llegan a la vez, el segundo espera a que el primero termine de guardar y después cambia el detalle sobre lo que quedó escrito: no se pierde ninguna línea, igual que hoy.
- `private.alert_fact` recibe el hecho, el título, el detalle y, si toca, la gravedad que hoy ya escribe esa función. No decide la gravedad: eso lo toma el PR 226.
- El hecho que ve la app viaja en `public.alert_card`, que ya acompaña a cada alerta, abierta o cerrada: `kind`, `needs_cover` y `phone_grant`. La app no repite la tabla. Las condiciones completas, iguales a las de hoy:
  - `needs_cover`: tiene sitio, y es de inicio de turno (diga lo que diga) o es del relevo con un hecho al que le falta guarda. La app sigue mirando aparte si está abierta y si ya va alguien.
  - **Sin el dato** (una fila que la app guardó antes de actualizar) hay tres respuestas, no dos: sí, no y "todavía no se sabe". Hoy "Voy en camino" y "Llegué al sitio" salen cuando la alerta **no** necesita que la cubran (`lib/screens/sites/alert_chat.dart` y `lib/screens/sites/site_alerts_card.dart`), así que tomar la falta del dato como un "no" los ofrecería en un puesto vacío. Sin el dato no sale ninguno de los tres botones ni la frase "se cierra sola cuando se corrige"; la app vuelve a pedir la alerta.
  - "A quién llamar" y "Conversación con el guarda que entregó": del relevo **y** `kind` = `puesto_sin_guarda`. Un caso de inicio de turno que ya dice "Puesto sin guarda" sigue sin mostrarlos. Las demás condiciones de esas dos líneas no cambian.
  - `phone_grant`: el hecho se resuelve aprobando el teléfono. La app sigue pidiendo que sea administrador y que el caso no esté cerrado; `public.phone_grant_info`, que haya un guarda.
- **Quién lee la tabla.** `public.alert_card` corre con el permiso de quien mira, y nadie con sesión puede leer `private.alert_kinds` ni ejecutar `private.alert_kind`. Por eso pregunta a `private.alert_kind_card`, que corre con el permiso de la base, recibe una alerta que esa persona ya pudo leer y devuelve solo esas tres respuestas. Es la única función nueva que puede ejecutar una persona con sesión. La tabla queda cerrada a todos los roles.
- `private.alert_kind`, `private.alert_once`, `private.entry_alert` y `private.attend_applies` pasan de `IMMUTABLE` a `STABLE`, porque ahora leen una tabla. Ningún índice, restricción ni política depende de ellas.
- `private.alert_case_sync` sigue sugiriendo la misma falta en una ronda, leyendo el hecho.
- `private.presence_just_track` cuenta las justificaciones por el hecho de la alerta que cada una justificó, no por el texto copiado.
- `ci/anonimizar-reglas.tsv`: `alerts.kind` y las columnas de texto de `private.alert_kinds` se conservan. No son datos personales.
- Los títulos no cambian ni una letra. La app ya instalada los sigue comparando; hasta que todos los teléfonos tengan el APK nuevo, el texto de un título no se toca.

## Qué hace cada alta si ya hay una

Las 51 altas de las 39 funciones, leídas una por una. Nada de esto cambia. "Nada" quiere decir que no se crea otra ni se toca la que está. "Falla" es el error de hoy por aviso repetido.

| Función | Altas | Si ya hay una abierta | Si ya está cerrada |
|---|---|---|---|
| `private.cover_arrival_tick` | 1 | nada; y si la cobertura nació de una alerta, no crea: esa misma vuelve a rojo | nada |
| `private.duty_end` | 1 | la reemplaza: toma "Puesto sin guarda" y su detalle, y lo anterior queda en el historial | nace otra |
| `private.duty_fault_case` | 1 | la reemplaza: toma "No entregó el puesto" y su detalle, y lo anterior queda en el historial | nada |
| `private.duty_phone_check` | 2 | nada | nada |
| `private.emergency_gap_tick` | 1 | no crea; reemplaza el detalle con lo que falta ahora | nada mientras siga faltando lo mismo; si se corrigió y vuelve a faltar, nace otra |
| `private.entry_alert_open` | 1 | nada | nada |
| `private.entry_insert` | 1 | falla | falla |
| `private.hand_cut_after_close` | 1 | nada | nada |
| `private.location_flag` | 2 | nada | nada |
| `private.monitor_gap_tick` | 1 | no crea: una por cada vez que monitoreo queda solo | igual; la siguiente vez nace otra |
| `private.overstay_tick` | 2 | nada | nada |
| `private.panic_create` | 1 | falla | falla |
| `private.patrol_missed_alert` | 1 | suma su línea al detalle de la abierta de ese puesto y le cambia el título si toca | nace otra |
| `private.patrol_record` | 5 | "fuera del sitio": **reemplaza el detalle** con todos los puntos de la ronda; las otras cuatro, nada | nada |
| `private.phone_sleep_check` | 1 | **suma una línea** al detalle | nace otra |
| `private.photo_request_alert` | 1 | nada; devuelve la que está | nada; devuelve la que está |
| `private.photo_tick` | 3 | nada | nada |
| `private.post_empty_check` | 1 | se junta al caso del puesto; si ese caso se había quedado solo, reemplaza el detalle y vuelve a rojo | nace otra, pasado el plazo del sitio si la cerró una persona |
| `private.post_no_shift_tick` | 1 | nada | nace otra; si la cerró una persona, a las 24 horas |
| `private.post_short_tick` | 1 | nada | nada mientras dure la misma falta |
| `private.presence_check` | 1 | no crea; reemplaza el detalle y, si toca, la pasa de naranja a roja | según el plazo de una alerta cerrada: nada, o nace otra enlazada |
| `private.presence_just_track` | 1 | nada | nada |
| `private.relief_tick` | 2 | nada, o se junta al caso del puesto | nada |
| `private.shift_end_tick` | 1 | nada, o se junta al caso de ese guarda | nada |
| `private.shift_location_tick` | 2 | nada; antes cierra la del inicio de turno, que pasa a ser esta | nada |
| `private.start_tick` | 2 | nada, o se junta al caso del puesto | nada |
| `private.submit_handover_do` | 1 | falla | falla |
| `private.supervisor_idle_tick` | 1 | no crea: cuenta la repetición y la anota en el historial; reemplaza el detalle solo la primera vez que la enlaza a un aviso sin atender | nada por la misma falta de actividad; si es otra, nace otra |
| `private.verification_alert` | 1 | falla | falla |
| `public.add_log_entry` | 1 | falla | falla |
| `public.close_shift_absence` | 1 | nada; enseguida cierra la que está | nada |
| `public.guard_phone_claim` | 1 | nada | nada |
| `public.novelty_to_incident` | 1 | nada; devuelve la que está | nada; devuelve la que está |
| `public.photo_cannot_leave` | 1 | nada | nada |
| `public.photo_submit` | 1 | nada | nada |
| `public.report_phone_setup` | 1 | no crea | no crea hasta 24 horas después de la última; luego nace otra |
| `public.report_rejected_op` | 1 | "Todavía no se guarda" la reemplaza "No se guardó", con su detalle; si se repite el mismo aviso, nada | nada |
| `public.request_works_permit` | 1 | falla | falla |
| `public.submit_incident_report` | 1 | nada si se repite el mismo informe; si el sitio tiene un pánico abierto, el informe se escribe en el historial de ese caso y no nace otra | nada si se repite el mismo informe; si es de un pánico suyo de las últimas 12 horas, se escribe en su historial y no nace otra |

Las que son del puesto (procedencia `relief` o `late_start`) pasan antes por `private.alert_one_case`: si el puesto ya tiene un caso abierto, no nace otra ("Falta un guarda en el puesto" queda fuera de esto, y "No entregó el puesto" solo se junta al caso del mismo guarda). El aviso queda escrito en el historial de ese caso y, si es rojo y el caso no, o dice "Puesto sin guarda" y el caso no, el caso toma su hecho, título y detalle por `private.alert_fact`.

## Los hechos

La tercera columna es lo que contesta hoy `private.alert_kind`, para que la regla de cada alerta siga siendo la misma. La comparé con un guion, uno por uno. Los ocho últimos son solo para alertas ya guardadas: `private.alert_open` y `private.alert_fact` no los aceptan.

| Hecho | Título de hoy | Regla | Puesto vacío | Le falta guarda | Aprobar teléfono | Avisa una sola vez | Se puede decir "voy" |
|---|---|---|---|---|---|---|---|
| `panic` | PÁNICO | `panic` |  |  |  |  | no |
| `puesto_sin_guarda` | Puesto sin guarda | `puesto_sin_guarda` | sí | sí |  |  |  |
| `puesto_sigue_sin_guarda` | El puesto sigue sin guarda (30 min) | `puesto_sigue_sin_guarda` | sí | sí |  |  |  |
| `relevo_sigue_sin_llegar` | El relevo no llegó (30 min): … sigue en el puesto | `puesto_sigue_sin_guarda` |  | sí |  |  |  |
| `relevo_no_llego` | El relevo no llegó | `relevo_no_llego` |  |  |  |  |  |
| `relevo_sin_decision` | El relevo no llegó (1 hora sin decisión) | `relevo_no_llego` |  |  |  |  |  |
| `no_inicio_turno` | El guarda no ha iniciado su turno | `no_inicio_turno` |  |  |  |  |  |
| `puesto_no_entregado` | No entregó el puesto | `puesto_no_entregado` |  |  |  |  |  |
| `puesto_incompleto` | Falta un guarda en el puesto | `puesto_incompleto` |  |  |  |  |  |
| `arma_sin_licencia` | Arma sin licencia vigente | `relevo_sin_entrega` |  |  |  |  |  |
| `relevo_no_cuadra` | El relevo no cuadra | `relevo_sin_entrega` |  |  |  |  |  |
| `relevo_sin_entrega` | Relevo sin entrega | `relevo_sin_entrega` |  |  |  |  |  |
| `entrega_con_novedades` | Entrega con novedades | `relevo_sin_entrega` |  |  |  |  |  |
| `inventario_con_novedades` | Inventario con novedades | `relevo_sin_entrega` |  |  |  |  |  |
| `recepcion_con_novedades` | Recepción con novedades | `relevo_sin_entrega` |  |  |  |  |  |
| `sin_senales` | Sin señales del guarda | `sin_senales` |  |  |  |  |  |
| `fuera_del_puesto` | Guarda fuera del puesto | `fuera_del_puesto` |  |  |  |  |  |
| `sin_ubicacion` | Guarda sin ubicación | `sin_ubicacion` |  |  |  |  |  |
| `foto_pedida` | Foto pedida: … | `foto_pedida` |  |  |  |  |  |
| `foto_no_tomada` | El guarda no pudo tomar la foto: … | `foto_no_tomada` |  |  |  |  |  |
| `foto_sin_respuesta` | Solicitud de foto sin respuesta: … | `foto_no_tomada` |  |  |  |  |  |
| `foto_no_atendida` | Solicitud de foto no atendida | `foto_no_tomada` |  |  |  |  |  |
| `foto_no_enviada` | Reporte con foto no enviado | `foto_no_tomada` |  |  |  |  |  |
| `foto_no_pudo_salir` | No pudo salir a tomar la foto | `foto_no_tomada` |  |  |  |  |  |
| `foto_fuera_del_sitio` | Foto tomada fuera del sitio | `foto_no_tomada` |  |  |  |  |  |
| `sitio_sin_foto` | Sitio sin reporte con foto (y el del doble del máximo) | `otro` |  |  |  |  |  |
| `verificacion_inicio` | Inicio de turno … | `verificacion_inicio` |  |  |  |  |  |
| `verificacion_de_nuevo` | Re-verificación … | `verificacion_inicio` |  |  |  |  |  |
| `inicio_fuera_del_sitio` | Inicio de turno fuera del perímetro | `verificacion_inicio` |  |  |  |  |  |
| `inicio_sin_ubicacion` | Inicio de turno sin ubicación (… min) | `verificacion_inicio` |  |  |  |  |  |
| `ronda_no_hecha` | Ronda no hecha | `otro` |  |  |  |  |  |
| `ronda_incompleta` | Ronda incompleta | `otro` |  |  |  |  |  |
| `rondas_no_hechas` | Rondas no hechas (…) | `otro` |  |  |  |  |  |
| `rondas_seguidas` | Dos rondas seguidas sin hacer, Rondas seguidas sin hacer (…) | `otro` |  |  |  |  |  |
| `ronda_fuera_del_sitio` | Ronda escaneada fuera del sitio | `otro` |  |  |  |  |  |
| `ronda_hora_por_revisar` | Escaneo de ronda con hora por revisar | `otro` |  |  |  |  |  |
| `ronda_ubicacion_falsa` | Ronda escaneada con ubicación falsa | `otro` |  |  |  |  |  |
| `ronda_ubicacion_imprecisa` | Escaneo de ronda con ubicación imprecisa | `otro` |  |  |  |  |  |
| `ronda_sin_ubicacion` | Escaneo de ronda sin ubicación | `otro` |  |  |  |  |  |
| `trabajador_tras_el_cierre` | Trabajador dentro después del cierre | `otro` |  |  |  |  |  |
| `no_salio_a_su_hora` | No ha salido a su hora | `otro` |  |  |  |  |  |
| `permiso_obra` | Permiso de obra por aprobar | `permiso_obra` |  |  |  |  |  |
| `quien_cubria_no_llego` | Dijo que cubría y no ha llegado | `otro` |  |  |  |  | no |
| `otro_telefono` | Guarda en otro teléfono | `otro` |  |  |  |  |  |
| `siguio_en_otro_telefono` | Guarda siguió el turno en otro teléfono | `otro` |  |  |  |  |  |
| `telefono_se_reinicio` | Teléfono del guarda se reinició | `otro` |  |  |  |  |  |
| `app_dormida` | Sin señales · teléfono | `otro` |  |  |  |  |  |
| `telefono_no_molestar` | Teléfono sin permiso «No molestar» | `telefono_no_molestar` |  |  |  |  |  |
| `registro_no_aceptado` | Registro no aceptado … (de versiones viejas) | `registro_no_aceptado` |  |  | sí |  |  |
| `telefono_no_registrado` | Teléfono no registrado: … | `registro_no_aceptado` |  |  | sí |  |  |
| `registro_no_guardado` | No se guardó: … | `otro` |  |  | sí |  |  |
| `registro_reintentando` | Todavía no se guarda: … | `otro` |  |  |  |  |  |
| `incidente` | Incidente reportado, Parte del incidente | `incidente` |  |  |  |  |  |
| `informe_del_guarda` | Informe del guarda (y el de heridos o armas) | `otro` |  |  |  |  |  |
| `novedad_a_incidente` | Novedad convertida en incidente | `otro` |  |  |  |  |  |
| `supervisor_sin_actividad` | Supervisor sin actividad: … | `supervisor_sin_actividad` |  |  |  |  | no |
| `sin_monitoreo` | Sin monitoreo | `sin_monitoreo` |  |  |  | sí | no |
| `sitio_sin_emergencia` | Sitio sin números de emergencia | `sitio_sin_emergencia` |  |  |  | sí | no |
| `puesto_sin_turno` | Puesto sin turno programado | `puesto_sin_turno` |  |  |  | sí |  |
| `ubicacion_imprecisa` | Ubicación imprecisa | `ubicacion_imprecisa` |  |  |  |  |  |
| `ubicacion_falsa` | Ubicación falsa detectada | `otro` |  |  |  |  |  |
| `ingreso_con_excepcion` | Ingreso sin … (excepción) | `otro` |  |  |  |  |  |
| `llegada_no_cuadra` | La llegada no cuadra | `otro` |  |  |  | sí |  |
| `llego_sin_qr` | Llegó sin leer el QR | `otro` |  |  |  | sí |  |
| `justificaciones_repetidas` | Justificaciones repetidas | `otro` |  |  |  |  |  |
| `vieja_presencia` | Solo ya guardadas: de presencia, con un título que no se reconoce | `sin_ubicacion` |  |  |  |  |  |
| `viejo_relevo` | Solo ya guardadas: del relevo, con un título que no se reconoce | `relevo_no_llego` |  |  |  |  |  |
| `viejo_inicio` | Solo ya guardadas: de inicio de turno, con un título que no se reconoce | `no_inicio_turno` |  |  |  |  |  |
| `vieja_entrega` | Solo ya guardadas: de una entrega, con un título que no se reconoce | `relevo_sin_entrega` |  |  |  |  |  |
| `vieja_foto` | Solo ya guardadas: de una foto, con un título que no se reconoce | `foto_no_tomada` |  |  |  |  |  |
| `vieja_verificacion` | Solo ya guardadas: de una verificación, con un título que no se reconoce | `verificacion_inicio` |  |  |  |  |  |
| `vieja_obra` | Solo ya guardadas: de una obra, con un título que no se reconoce | `permiso_obra` |  |  |  |  |  |
| `otro` | Solo ya guardadas: las demás, con un título que no se reconoce | `otro` |  |  |  |  |  |

**Lo único que contesta distinto por dentro** son los casos de la falla 4, y solo en una pregunta: con qué regla va. Son seis cruces, porque un caso abierto por una procedencia puede tomar el título de la otra:

| Procedencia | Título exacto | Regla hoy | Regla con el dato |
|---|---|---|---|
| `late_start` | "Puesto sin guarda" | `no_inicio_turno` | `puesto_sin_guarda` |
| `late_start` | "El relevo no llegó" | `no_inicio_turno` | `relevo_no_llego` |
| `late_start` | "El relevo no llegó (1 hora sin decisión)" | `no_inicio_turno` | `relevo_no_llego` |
| `late_start` | "No entregó el puesto" | `no_inicio_turno` | `puesto_no_entregado` |
| `relief` | "El puesto sigue sin guarda (30 min)" | `relevo_no_llego` | `puesto_sigue_sin_guarda` |
| `relief` | "El relevo no llegó (30 min): " y lo que siga | `relevo_no_llego` | `puesto_sigue_sin_guarda` |

Los otros dos cruces posibles ("Falta un guarda en el puesto" en un inicio de turno, "El guarda no ha iniciado su turno" en un caso del relevo) no los produce ninguna función: no están en la excepción y detienen la migración.

No se ve en pantalla. Las cinco reglas tienen los mismos destinatarios (supervisor, monitoreo y administrador), y lo demás que sale de la regla solo lo usa `private.alert_ladder_tick`, que escribe una tabla de comparación que nadie lee.

## Qué se borra

| Dónde | Qué se quita | Qué queda |
|---|---|---|
| Altas directas en `private.cover_arrival_tick`, `private.duty_end`, `private.duty_fault_case`, `private.duty_phone_check`, `private.emergency_gap_tick`, `private.entry_alert_open`, `private.entry_insert`, `private.hand_cut_after_close`, `private.location_flag`, `private.monitor_gap_tick`, `private.overstay_tick`, `private.panic_create`, `private.patrol_missed_alert`, `private.patrol_record`, `private.phone_sleep_check`, `private.photo_request_alert`, `private.photo_tick`, `private.post_empty_check`, `private.post_no_shift_tick`, `private.post_short_tick`, `private.presence_check`, `private.presence_just_track`, `private.relief_tick`, `private.shift_end_tick`, `private.shift_location_tick`, `private.start_tick`, `private.submit_handover_do`, `private.supervisor_idle_tick`, `private.verification_alert`, `public.add_log_entry`, `public.close_shift_absence`, `public.guard_phone_claim`, `public.novelty_to_incident`, `public.photo_cannot_leave`, `public.photo_submit`, `public.report_phone_setup`, `public.report_rejected_op`, `public.request_works_permit`, `public.submit_incident_report` | cada `insert` en `public.alerts` | llaman a `private.alert_open` |
| Cambios de título en `private.alert_one_case`, `private.duty_end`, `private.duty_fault_case`, `private.patrol_missed_alert`, `private.photo_request_outcome`, `private.post_guard_back`, `public.report_rejected_op` | cada `update` del título | llaman a `private.alert_fact` |
| Comparaciones con el título en `private.alert_kind`, `private.case_post_empty`, `private.case_needs_guard`, `private.alert_escalate_unreachable`, `private.alert_one_case`, `private.case_escalate_tick`, `private.cover_allowed`, `private.cover_arrive_do`, `private.cover_end_without_site`, `private.cover_release`, `private.duty_end`, `private.emergency_gap_tick`, `private.emergency_numbers_changed`, `private.entry_scan_add`, `private.hand_cut_after_close`, `private.location_marks_tick`, `private.patrol_tick`, `private.post_no_shift_tick`, `private.post_short_tick`, `private.presence_check`, `private.shift_cover_do`, `private.shift_end_close`, `private.supervisor_idle_tick`, `public.phone_grant_decide`, `public.phone_grant_info`, `public.report_phone_setup`, `public.report_rejected_op`, `public.set_company_module`, `public.set_monitoring`, `public.shift_cover_arrive`, `public.supervisor_file`, `private.presence_just_track`, `private.alert_notify`, `private.alert_once`, `private.entry_alert`, `private.attend_applies`, `private.alert_case_sync` | todas | leen `alerts.kind` o la tabla |
| `lib/screens/sites/alert_cover.dart` | los tres títulos que deciden si se ofrece cubrir | `needs_cover` del servidor |
| `lib/screens/sites/alert_chat.dart` y `lib/screens/sites/site_alerts_card.dart` | la respuesta de sí o no al ofrecer "Voy en camino" y "Llegué al sitio" | la de tres respuestas |
| `lib/screens/admin/alert_views.dart` | los títulos que deciden supervisor sin actividad, "Dijo que cubría", a quién llamar y la conversación con quien entregó | `kind` del servidor, con la procedencia donde hoy se mira |
| `lib/screens/sites/case_panel.dart` | los tres títulos de registro no aceptado | `phone_grant` del servidor |

**Cómo salió esta lista: por dos caminos.** El primero busca la palabra "title" en el cuerpo de las 758 funciones de la base, con el PR 225 puesto. El segundo le cambia el nombre a la columna en una base local y revisa todas las sentencias de cada función contra esa base (`plpgsql_check`, y volver a crear las que son solo SQL): dice cuáles se rompen aunque ninguna prueba pase por ahí. Es más completo que ejecutarlas, porque ejecutar solo recorre un camino de cada una.

- El segundo encuentra 95 funciones y el primero las mismas 95. Ninguna aparece solo al cambiar el nombre.
- El primero trae 13 más, que nombran otro título y no el de una alerta: `private.cover_alert_sync`, `private.cover_notify`, `private.panic_ring`, `private.presence_rule`, `private.push_enqueue`, `public.my_notices`, `public.publish_notice`, `public.save_site`, `public.site_alert_timing_history`, `public.site_alert_timings`, `public.site_alerts_off`, `public.site_notices_admin`, `public.web_listen`. Son títulos de avisos del teléfono, avisos de condominio, nombres de los tiempos por sitio y el cargo de un contacto.
- La lista cerrada de la prueba incluye también esas 13, con su razón; si no, saldría en rojo desde el primer día.
- De las 95, 68 crean, cambian o deciden, y están en la tabla de arriba. Las otras 27 solo lo muestran o lo copian a un mensaje, y son la lista de abajo.
- Lo que ningún camino ve se buscó aparte: ninguna función arma consultas al vuelo, y ninguna política, índice, vista ni restricción usa el título.
- La app, igual. Al cambiar el nombre del campo en `AAlert` se rompen nueve lugares, todos en `alert_views.dart`; los demás leen la fila directo y salen buscando `['title']`. Deciden `alert_views.dart`, `alert_cover.dart` y `case_panel.dart`.

**La prueba va al revés: no busca formas de comparar.** Lista toda función que nombra un título y solo admite las de una lista cerrada, con su razón y cuántas veces lo nombra. Una nueva, o una mención más en una conocida, sale en rojo aunque la comparación esté escrita de otra forma. En la app, lo mismo por archivo.

**Lista cerrada: solo lo muestran o lo copian.** `private.alert_auto_escalate`, `private.alert_cause_resume`, `private.alert_post_name`, `private.alert_return_case`, `private.alert_return_join`, `private.alert_return_settle`, `private.alert_ring`, `private.attend_tick`, `private.cover_arrived_apply`, `private.cover_link`, `private.outside_to_case`, `private.panic_message_notify`, `private.photo_request_guard_msg`, `public.alert_arrive`, `public.alert_open_case`, `public.alert_reply`, `public.alert_respond`, `public.alert_unread`, `public.case_change`, `public.case_close`, `public.case_escalate`, `public.case_files`, `public.case_reopen`, `public.fault_reply`, `public.guard_alert_threads`, `public.guard_context`, `public.guard_faults`.

**Lista cerrada: además lo escriben o miran texto, con su razón.**
- Las que crean o cambian una alerta dicen el título que se verá; el hecho va aparte.
- `private.alert_one_case`, `private.duty_end` y `private.shift_end_close` copian el título a `alert_merged` y al historial del caso.
- `private.presence_just_track` lo copia a la justificación, que lo muestra, y arma con él la clave que evita dos avisos "Justificaciones repetidas" en un turno. Cambiar esa clave repetiría el aviso en los turnos abiertos al publicar.
- `alertTypeOfTitle` (`lib/screens/sites/alert_history.dart`) agrupa textos para el filtro "Tipo de alerta". No decide nada, y pasarlo al dato cambiaría la lista que se ve.
- `private.alert_post_name` mira si el título ya trae el nombre del puesto, para no escribirlo dos veces.
- `private.post_guard_back` y `private.patrol_record` leen una frase del detalle, no del título. En el primero es la misma causa: por qué quedó vacío el puesto ya lo contesta `private.post_empty`, y pasa a ese dato con el PR 224, que es su dueño.
- `private.late_start_close` busca un mensaje del historial por su texto, para no escribirlo dos veces.

## Alertas ya guardadas

La migración llena el dato una sola vez, a partir de la procedencia y el título, y esa comparación se borra en la misma migración. Se llena reescribiendo la columna y no con una actualización: así no se dispara ningún aviso, no se escribe historial y los teléfonos abiertos no reciben cientos de cambios. Reconoce el título exacto; solo mira el comienzo en los que llevan algo al final (el puesto, el punto, un nombre o los minutos).

Un título que no reconoce no se adivina: la alerta queda como vieja de su procedencia (`vieja_presencia`, `viejo_relevo`, `viejo_inicio`, `vieja_entrega`, `vieja_foto`, `vieja_verificacion`, `vieja_obra`; un pánico siempre es `panic`; las demás, `otro`), con la regla que hoy le toca. La migración escribe en su resumen cuántas quedaron así, por procedencia, y después se pueden contar por el hecho.

**La comparación.** En la misma migración, antes de borrar las comparaciones viejas, a cada alerta, abierta o cerrada, se le hacen las mismas preguntas con el título y con el dato. Se compara solo la parte que mira el título: el estado, el sitio y quién va quedan fuera, porque con ellos una alerta cerrada contesta "no" a todo y no se probaría nada. La lista de preguntas es cerrada:

1. Las columnas de la tabla: con qué regla va, si dice que el puesto está vacío, si le falta un guarda, si se resuelve aprobando el teléfono, si avisa una sola vez y si se puede decir "voy".
2. Cada hecho que una función o la app compara directo, con la procedencia donde hoy la mira: Puesto sin guarda; Falta un guarda en el puesto; No entregó el puesto; Dijo que cubría y no ha llegado; Supervisor sin actividad; Sin monitoreo; Sitio sin números de emergencia; Puesto sin turno programado; Llegó sin leer el QR; Llegó sin leer el QR o la llegada no cuadra; Ubicación imprecisa; Teléfono sin permiso «No molestar»; Sin señales del guarda; Sin señales, por el comienzo; Guarda fuera del puesto; Guarda sin ubicación; Ronda escaneada fuera del sitio; Escaneo de ronda sin ubicación.

La migración se detiene entera, y dice qué alerta y qué pregunta, si una sola respuesta es distinta, salvo esta excepción: la pregunta es la de la regla **y** la procedencia y el título son uno de los seis cruces de arriba **y** las dos reglas son las de su renglón. Si un cruce difiere en otra pregunta, también se detiene.

Ya corrí esa comparación en la base local con cada título y cada procedencia, cruzados: fuera de los que ninguna función produce, solo salieron esos seis, y solo en la regla. En la base real solo leí los títulos por procedencia, sin escribir nada: 1.025 alertas, ninguno de los cruces, y sin reconocer solo dos, las dos de procedencia `other`, de prueba y cerradas, que hoy también son "otro".

No se detiene solo por no reconocer un título, y es a propósito: en la copia de pruebas los títulos están reemplazados por "texto de prueba" para no llevar datos personales, y la migración pasa primero por ahí. Se detendría siempre.

Mientras corre la migración, la tabla queda ocupada: un pánico que entre en ese momento espera, y si tarda, el teléfono reintenta como hace hoy. Por eso todo lo pesado va antes de tomar la tabla, y la migración espera como mucho 2 segundos para tomarla. Si no puede, la suelta, deja pasar 3 segundos para que entre lo que hacía fila y vuelve a intentar, hasta 10 veces; si tampoco, falla entera sin cambiar nada. El teléfono corta a los 8 segundos, así que un pánico nunca pierde su intento por esta espera. Se mide cuánto la tiene ocupada con una copia del tamaño de la real antes de pedir la revisión.

## Publicación y encaje

- Orden: 225, este, 226, 224. La lista ya se sacó con el 225 puesto, `private.cover_end_without_site` incluida. Al entrar a `app-login` se repiten los dos caminos por si cambió.
- **Justo antes de fusionar se corre la comparación en la base real, solo lectura.** Staging no prueba que se reconozcan los títulos, porque allá todos dicen "texto de prueba": solo prueba la salida por procedencia, el tiempo y la espera de la tabla. Los títulos se prueban en la base local (cada uno con cada procedencia) y en la real con esa lectura. Si sale una diferencia fuera de los seis cruces, no se fusiona. El resultado, con cuántas quedaron sin reconocer y de qué procedencia, va en el PR.
- Fecha de la migración: `20261224213700`, después de la del 225 (`20261224193700`) y antes de las del 226 (`20261224233700`) y el 224 (`20261224235100`). Ninguno de los otros tiene que cambiar la suya.
- Para el 226, porque ese código solo existe allá: `lib/screens/sites/call_confirm.dart`, `private.alert_climb` y `private.alert_climbs` pasan al dato en ese PR.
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
| C7 | Ya hay una | La app del guarda se durmió otra vez el mismo día y "Sin señales · teléfono" sigue abierta: la misma alerta, con una línea más. Si llega dos veces la misma línea, se escribe una | `supabase/tests/hecho_de_la_alerta.sql` |
| C8 | Ya hay una | La app se durmió otra vez y esa alerta ya se cerró: la cerrada no cambia y nace otra | `supabase/tests/hecho_de_la_alerta.sql` |
| C9 | Ya hay una | Otro punto de la misma ronda escaneado fuera del sitio, con la alerta abierta: la misma alerta, y su detalle dice todos los puntos | `supabase/tests/hecho_de_la_alerta.sql` |
| C10 | Ya hay una | Otro punto de la misma ronda escaneado fuera del sitio, con la alerta ya revisada o resuelta: no cambia y no nace otra | `supabase/tests/hecho_de_la_alerta.sql` |
| C11 | Ya hay una | Dos teléfonos o dos envíos a la vez del mismo aviso: queda una alerta y no se pierde ninguna línea del detalle | `supabase/tests/hecho_de_la_alerta.sql` |
| C12 | Ya hay una | Las demás altas, una por una, con una alerta abierta igual y con una cerrada: pasa lo que dice la tabla "Qué hace cada alta si ya hay una" | `supabase/tests/hecho_de_la_alerta.sql` |
| C13 | Cambia | La naranja del puesto pasa a "Puesto sin guarda" al juntarse la roja: cambia el hecho a la vez que el título | `supabase/tests/hecho_de_la_alerta.sql` |
| C14 | Cambia | El guarda se va y el caso abierto pasa a "Puesto sin guarda"; vuelve, y pasa a "El relevo no llegó": el hecho sigue al título en los dos pasos | `supabase/tests/hecho_de_la_alerta.sql` |
| C15 | Cambia | La foto pedida pasa a "sin respuesta" o a "no pudo tomarla": cambia el hecho | `supabase/tests/hecho_de_la_alerta.sql` |
| C16 | Cambia | "Todavía no se guarda" pasa a "No se guardó": cambia el hecho y sigue siendo la misma alerta | `supabase/tests/hecho_de_la_alerta.sql` |
| C17 | Cambia | Ronda no hecha que se repite: pasa a "Rondas seguidas" sin abrir otra | `supabase/tests/hecho_de_la_alerta.sql` |
| C18 | Ya guardadas | Todas las alertas anteriores quedan con su hecho, abiertas y cerradas; ninguna cambia de título, color, estado ni fecha | `supabase/tests/hecho_de_la_alerta.sql` |
| C19 | Ya guardadas | Llenarlas no le suena a nadie, no escribe en ningún historial y no manda nada a los teléfonos abiertos | `supabase/tests/hecho_de_la_alerta.sql` |
| C20 | Ya guardadas | Una alerta vieja con un título que ya nadie crea queda marcada como vieja de su procedencia y contesta lo mismo que hoy a todas las preguntas; se cuenta cuántas quedaron así | `supabase/tests/hecho_de_la_alerta.sql` |
| C21 | Ya guardadas | Una alerta nueva dice que es un hecho de los que solo valen para las ya guardadas: la base la rechaza | `supabase/tests/hecho_de_la_alerta.sql` |
| C22 | Ya guardadas | Cada pregunta de la lista, con cada título y cada procedencia, contestada con el título y con el dato: solo difieren los seis cruces escritos, y solo en la regla | `supabase/tests/hecho_de_la_alerta.sql` |
| C23 | Se decide igual | Con cada hecho, la respuesta a "¿dice que el puesto está vacío?" y "¿le falta un guarda?", "¿avisa una sola vez?", "¿vale decir voy?" y "¿se aprueba el teléfono?" es la de hoy | `supabase/tests/hecho_de_la_alerta.sql` |
| C24 | Se decide igual | Un caso de "no inició turno" que ya dice "Puesto sin guarda" sigue tratándose como puesto vacío | `supabase/tests/hecho_de_la_alerta.sql` |
| C25 | Se decide igual | Supervisor sin actividad, foto, ronda, módulo apagado, monitoreo encendido y sitio con números de emergencia: cada uno cierra solo su propio aviso | `supabase/tests/hecho_de_la_alerta.sql` |
| C26 | Se decide igual | El administrador aprueba el teléfono desde "Teléfono no registrado", "No se guardó" y "Registro no aceptado"; en otra alerta no puede | `supabase/tests/hecho_de_la_alerta.sql` |
| C27 | El título no manda | Se cambia a mano el título de una alerta de cada hecho: siguen igual la subida, la repetición, el aviso único, si vale decir "voy", la falta que se sugiere, el cierre, los botones y a quién le suena | `supabase/tests/hecho_de_la_alerta.sql` |
| C28 | El título no manda | Una función que no está en la lista cerrada nombra un título (el de una alerta o cualquier otro), o una de la lista lo nombra una vez más: sale en rojo y dice cuál, sin importar cómo esté escrita la comparación | `supabase/tests/una_regla_un_dueno.sql` |
| C29 | El título no manda | Un archivo de la app que no está en la lista cerrada lee el título de una alerta, o uno de la lista lo lee una vez más: sale en rojo y dice cuál | `test/hecho_de_la_alerta_test.dart` |
| C30 | El título no manda | Una función distinta de `private.alert_open` crea una alerta, o una distinta de `private.alert_fact` cambia el hecho o el título, también si los cambia junto con el color en una sola asignación: sale en rojo | `supabase/tests/una_regla_un_dueno.sql` |
| C31 | App | Administrador, supervisor y monitoreo ven "Voy a cubrir" o "Mandar a alguien" en las mismas alertas que hoy: en toda alerta de inicio de turno, diga lo que diga, y en las del relevo solo con un puesto al que le falta guarda; sin sitio, nunca | `test/hecho_de_la_alerta_test.dart` |
| C32 | App | El botón de aprobar el teléfono le sale al administrador en los mismos tres avisos, y no con el caso cerrado | `test/hecho_de_la_alerta_test.dart` |
| C33 | App | "A quién llamar" sale con "Puesto sin guarda" en un caso del relevo y no en uno de inicio de turno que dice lo mismo; supervisor sin actividad y "Dijo que cubría", igual que hoy | `test/hecho_de_la_alerta_test.dart` |
| C34 | App | La fila llega sin el dato (la app la guardó antes de actualizar): no adivina por el título; vuelve a pedirla y mientras tanto no ofrece "Voy a cubrir", "Voy en camino" ni "Llegué al sitio", ni dice que se cierra sola | `test/hecho_de_la_alerta_test.dart` |
| C35 | App ya instalada | La app anterior lee la alerta con los mismos títulos y las mismas columnas: ve los mismos botones | `supabase/tests/hecho_de_la_alerta.sql` |
| C36 | App ya instalada | El guarda con la app anterior manda lo que tenía guardado sin señal: entra igual, porque ninguna función cambia de nombre ni de datos | `supabase/tests/hecho_de_la_alerta.sql` |
| C37 | Permisos | Administrador, supervisor, monitoreo y guarda, cada uno con su sesión y no como dueño de la base, abren sus alertas: la tarjeta carga con el dato y ninguna contesta "permiso denegado" | `supabase/tests/hecho_de_la_alerta.sql` |
| C38 | Ya guardadas | Una alerta guardada, abierta o cerrada, contestaría distinto con el dato nuevo fuera de los seis cruces: la migración se detiene entera y dice cuál y en qué pregunta; no queda nada a medias | `supabase/tests/hecho_de_la_alerta.sql` |
| C39 | Ya guardadas | La tabla está ocupada al publicar: la migración la suelta y vuelve a intentar; un pánico que entra entre un intento y otro se guarda sin esperar | `supabase/tests/hecho_de_la_alerta.sql` |
| C40 | Copia de pruebas | La copia sin datos personales conserva el hecho de cada alerta y no se detiene por una columna sin clasificar | `supabase/tests/una_regla_un_dueno.sql` |
| C41 | Permisos | Nadie con sesión puede crear una alerta directo ni cambiarle el hecho; una empresa no ve el de otra | `supabase/tests/hecho_de_la_alerta.sql` |
