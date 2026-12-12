# Mapa de pantallas

Qué pantallas tiene la app, qué hace cada una y de dónde saca sus datos. Sale de leer el código en `lib/` (2026-12-01); **no** de verlas funcionando. Las decisiones y reglas del producto están en `CLAUDE.md`: aquí no se repiten.

Cómo leerlo: "RPC" = función de la base de datos que la pantalla llama; "tabla" = consulta directa; "Edge" = función de servidor. Si una pantalla cambia, se actualiza su fila en el mismo PR.

## 1. Cómo se decide qué pantalla ve cada quien

Lo decide `lib/auth/auth_gate.dart`, en este orden:

| Si… | Se ve | Datos |
|---|---|---|
| La dirección trae `?garita=CÓDIGO` | `GateLinkPage`: vincula este navegador como garita de un sitio | Edge `gate-link` |
| La dirección trae `?invitacion=CÓDIGO` | `InvitePage`: alta del condómino por invitación | RPC `member_invite_info`, Edge `resident-invite` |
| No hay sesión | `LoginScreen`: Google o correo/usuario + contraseña | Supabase Auth |
| La sesión es de garita (`app_metadata.kind = gate`, sin perfil) | `GateHome` | RPC `gate_*` |
| El perfil no existe o está inactivo | `NoAccessScreen` | tabla `profiles` |
| Sin señal | Abre con la ficha guardada en el teléfono (`profile_cache.dart`), con SOS; si no hay ninguna, `NoAccessScreen` con las llamadas de emergencia | teléfono |
| Rol `super_admin` | `SuperHome` | — |
| Rol `company_admin` | `AdminHome` (con `PushGate` + `PanicHost`) | — |
| Rol `supervisor` | `SupervisorHome` (con `PushGate` + `PanicHost`) | — |
| Rol `monitoreo` | `MonitorHome` (con `PushGate` + `PanicHost` sin botón) | — |
| Rol `guard` | `GuardHome` (con `PushGate`) | — |
| Rol `client` | `ClientHome` | — |
| Rol `resident` | `ResidentHome` | — |

`RoleScreen` (pantalla vacía por rol) ya no se alcanza desde `AuthGate` porque los 7 roles tienen pantalla; solo se usa como selector de vista previa del súper admin (`RolePreviewPicker`).

## 2. Súper admin ("Nosotros") — `lib/screens/super/`

| Pantalla | Archivo | Qué hace | Datos |
|---|---|---|---|
| Inicio | `super_home.dart` | Lista de todas las empresas de seguridad, con su estado y avisos de documentos Tarjeta "Fallos de la app": avisa en rojo si falla una tarea automática del servidor. | vista `company_summary`; RPC `document_alerts` (vía `super_data.dart`) |
| Ficha de empresa | `company_page.dart` | Administradores de la empresa, crear usuarios, abrir el panel de esa empresa; interruptores de empresa activa y del **módulo de control de visitas** (sin él el administrador no puede encender "Control de visitas" en un sitio) | Edge `admin-users`; tabla `company_modules` (módulo `ingresos`, solo escribe el súper admin); abre `AdminHome` |
| Alta/edición de empresa | `company_form.dart` | Datos, país (de él salen las reglas de placa), NIT, licencia DIGESSP, suscripción; activar/suspender | tablas `companies`, `countries`, `company_subscriptions`, `documents`, `document_types` |
| Vista previa por rol | `role_screen.dart` | Abre la pantalla real del administrador o del supervisor sin cerrar sesión | — |

## 3. Administrador de empresa — `lib/screens/admin/`

`AdminHome` es el centro de mando; abajo (o al lado, en pantalla ancha) tiene 6 secciones: **Panel, Alertas, Sitios, Personal, Turnos, Clientes**. Todas las consultas del panel están en `admin_data.dart`.

| Sección / pantalla | Archivo | Qué hace | Datos |
|---|---|---|---|
| Panel | `admin_home.dart` | Tarjeta Supervisores (última actividad y avisos sin responder; el súper admin manda la empresa elegida a `supervisors_status`), minutos de escalado y de inactividad del supervisor (`escalation_card.dart`); tarjeta Perfiles por completar (profile_gaps_card.dart: qué le falta a cada guarda/supervisor y plazo por empresa, profile_gaps y set_profile_grace), indicadores del día y lista "por revisar": alertas, sitios por aprobar, sitios sin guarda o sin supervisor, guardas verificados hoy, documentos por vencer | tablas `alerts`, `shift_verifications`, `shift_log`, `sites`, `guard_sites`, `supervisor_sites` |
| Alertas | `alert_views.dart`, `admin_sheets.dart` | Lista "Por atender" (abiertas y pasadas al admin; rojas, naranjas, amarillas y la más vieja primero) en filas compactas con #caso, sitio y hace cuánto (y "En camino: quién · hora" cuando alguien va a cubrir); buscador (sitio, persona, #caso), botón Tipo (con contador) y botón Ver otras listas (pasados a ti, por revisar, por color, Reincidentes con "Revisado / plan de acción", cerrados por supervisor o monitoreo). Una pendiente nunca desaparece por antigua. Fechas (Hoy, Esta semana, Este mes, rango) y casos cerrados: Expedientes (`sites/alert_history.dart`, filtro Tipo de alerta). "Supervisor sin actividad" suma repeticiones sin abrir otro número | RPC `review_alert`, `review_repeat_guard`, `reopen_alert`, `review_verification`, `reopen_verification`, `case_files` |
| Sitios | `admin_views.dart` | Lista de sitios con estado; abre la ficha del sitio (sección 5) | tabla `sites` |
| Personal | `admin_access.dart` | Lista de personal, activar/desactivar, funciones extra (permisos), cambiar contraseña, "Sitios que supervisa" | tablas `profiles`, `permissions`, `user_permissions`; RPC `set_supervisor_sites`; Edge `admin-users` |
| Alta/ficha de persona | `staff_form.dart`, `staff_file.dart` | Cuenta + foto + ficha de RR. HH. + documentos con vencimiento, en 3 bloques por prioridad: 1) nombres, apellidos, teléfono y cuenta (lo único obligatorio), 2) foto y DPI, 3) lo demás; lo que falte deja el perfil incompleto | RPC `staff_precheck`, `save_staff_file`, `document_alerts`; tablas `profiles`, `staff_records`, `documents`; bucket `avatars` |
| Alertas de documentos | `staff_form.dart` (`DocAlertsPage`) | Documentos vencidos o por vencer de todo el personal; tocar la licencia DIGESSP de la empresa abre su pantalla | RPC `document_alerts` |
| Licencia de operación (DIGESSP) | `company_license.dart` | Estado, subir/ver el documento escaneado, registrar renovación y **Posponer aviso** 30/60/90 días con nota obligatoria (antes de vencer nunca pasa de una semana antes del vencimiento; ya vencida se puede posponer o decidir **No renovar**; el estado sigue "vencida"). La abren el súper admin (ficha de empresa) y el administrador (Documentos) | RPC `snooze_document_alert`, `document_alerts`; tablas `documents`, `document_snoozes`; bucket `documents` |
| Términos de uso | `terms_gate.dart`, `terms_status_panel.dart` | Todos los roles con empresa los aceptan al primer ingreso, cada uno con su texto (borrador pendiente de abogado); si no hay señal no se bloquea, un guarda en turno lo acepta al abrir sin turno, y la pantalla repite el botón de pánico del guarda; el súper admin ve quién aceptó en la ficha de la empresa | RPC `my_terms_status`, `accept_terms`; tabla `terms_acceptances` |
| Teléfonos con código de país | `widgets/phone.dart` | Se escribe el número local; se guarda con +código del país de la empresa y en los detalles se ve con el código; los viejos sin código se siguen leyendo | RPC `my_country`; tabla `countries` (`dial_code`, `phone_digits`) |
| Turnos | `admin_shifts.dart` | Programar turnos y ver la bitácora de llegada de cada guarda. Un turno se puede "Cubrir" (quién cubre y desde qué hora) y una llegada con "Hora por revisar" se resuelve aquí | tablas `shifts`, `shift_log`; RPC `shift_cover`, `shift_clock_review` |
| Relevos cubiertos | `coverage_page.dart` | Quién cubrió un puesto porque el relevo no llegó y cuánto tiempo | tabla `shift_coverages` |
| Clientes | `admin_views.dart` | Lista de clientes (condominios, residenciales, ofibodegas) | tabla `clients` |
| Ficha del cliente | `client_form.dart` | Datos completos del cliente y sus sitios | RPC `save_client`, `set_client_sites` |
| Tarjeta de monitoreo | `monitor_settings_card.dart` | Exigir monitoreo 24/7 y cada cuántos minutos se pregunta si sigue presente | RPC `monitor_status`, `set_monitoring`; tabla `companies` |
| Cubrir monitoreo | `admin_home.dart` | Ícono que abre `MonitorHome` con el usuario del administrador | — |

## 4. Supervisor y monitoreo

| Pantalla | Archivo | Qué hace | Datos |
|---|---|---|---|
| Inicio del supervisor | `supervisor/supervisor_home.dart` | Barra flotante de 2 opciones: **Inicio** (sus sitios en tarjetas del mismo tamaño, dos por fila, el más grave primero y con el color de su problema más grave; fotos de los guardas de turno con anillo; al tocar, el detalle se abre debajo de la fila) y **Más** (proponer sitio, historial de visitas, cubrir monitoreo con un código, propuestas, cerrar sesión) | RPC `supervisor_overview` (recarga por avisos de alertas como mucho cada 8 s: `coalesced_loader.dart`), `sites_attention`, `supervisor_beat` (avisa cada minuto que el supervisor está usando la app, solo si tocó la pantalla hace menos de 3 min), `monitor_code_redeem`; tabla `profiles` (foto) y bucket `avatars` |
| Tarjeta de sitio | `supervisor/site_board.dart` | De turno, puntualidad, próximo relevo, reportes con foto, números de emergencia, visitas dentro. La comparten supervisor y monitoreo. "Cubrir turno" (supervisor/admin): el guarda no llega o se retira, se anota quién cubre y desde qué hora. "Revisar hora": el teléfono del guarda cambió de reloj. Si el guarda llegó tarde, el supervisor/administrador la cierra con "Visto" (la tarjeta vuelve a verde; monitoreo solo la ve). Si el guarda no inició turno: "Marcar llegada" con motivo (supervisor, admin, monitoreo). Pendientes cuentan igual en tarjeta y lista; lo pasado al admin sale aparte. Un aviso sin respuesta (aunque ya haya pasado al admin) pone la tarjeta en naranja con "N avisos sin respuesta · supervisor sin responder": nunca dice "Todo en orden" con avisos callados | datos de `supervisor_overview`; al tocar un guarda: fila "Teléfono" (visto hace, batería, en el sitio, permisos que faltan) con RPC `site_guard_presence`; RPC `mark_late_seen`, `mark_arrival`, `shift_cover_candidates`, `shift_cover`, `shift_clock_review`; tablas `late_arrival_seen`, `arrival_marks` |
| Central de monitoreo | `monitor/monitor_home.dart` | Turno con latido y pregunta de presencia, tablero de alertas de todos los sitios, código de relevo; sirena en la web y pantalla encendida; recarga agrupada (1 vez cada 8 s como máximo, `alerts/coalesced_loader.dart`) | tarjeta Supervisores (`admin/supervisors_status_card.dart`: última actividad, "sin actividad", avisos sin responder); RPC `supervisors_status`, `monitor_start`, `monitor_beat`, `monitor_end`, `monitor_status`, `monitor_code_create`, `monitor_cover_end`, `supervisor_overview`; tabla `monitor_shifts` |

## 5. Sitios (lo usan administrador y supervisor) — `lib/screens/sites/`

| Pantalla | Archivo | Qué hace | Datos |
|---|---|---|---|
| Ficha del sitio | `site_detail.dart` | Sitio aprobado: bloque "Ahora" (alertas y guardas de turno con llamada) y "Revisar" (filas Puestos, Reportes con foto, Visitas, Bitácora, Rondas, Garita; la fila con problema se tiñe del color de su alerta y junto a "Revisar" va un círculo con número por nivel); cada fila abre su pantalla. Puestos dice «Falta asignar N guardas» o «Nadie de turno ahora», y dentro explica qué falta y deja asignar (admin). Arriba va la tarjeta de Ubicación (mini mapa, coordenadas, "Google Maps" y "Waze"; la misma pareja de botones sale en la conversación de cada alerta y en la pantalla de pánico). El botón "Información del sitio" (supervisor, solo lectura; el admin lo ve como "Información y editar") abre Personas, Números de emergencia, Datos y reglas, Levantamiento y Activar/Desactivar. Sitio pendiente o devuelto: lista completa con Aprobar/Devolver | RPC `supervisor_overview`, `site_inside`, `approve_site`, `return_site`; tablas `access_entries`, `site_log` |
| Formulario del sitio | `site_form.dart` | Datos, mapa y perímetro, puestos (horario con reloj de 24 h, `widgets/time_field.dart`), consignas, implementos, casas | RPC `save_site`, `save_site_units`, `set_site_mode`, `set_site_vehicle_doc_rule` (vía `site_data.dart`) |
| Levantamiento de seguridad | `site_survey_page.dart` | Cuestionario del sitio, llenado por supervisor o administrador | RPC `save_site_survey` |
| Alertas del sitio | `site_alerts_card.dart` | Alertas rojas y naranjas (las amarillas, plegadas en "Para revisar cuando pueda"; "Ubicación imprecisa" se cierra sola a las 24 h); "Entendido" / "Voy en camino"; el caso abre con lo que reportó el guarda (texto y foto, `case_panel.dart`) | tabla `alerts`; RPC `alert_respond` |
| Segundo reloj de la alerta | `alert_attend.dart` (usado en `alert_chat.dart` y `site_alerts_card.dart`) | "Voy en camino" pide la hora de llegada; "Llegué al sitio" con GPS en toda alerta que se resuelve en el lugar; tarjeta amarilla (en camino / tomada / en el sitio) y, si vence, la misma alerta vuelve a rojo y sube al administrador | RPC `alert_respond`, `alert_arrive`; tarea `attend_tick`; columnas `alerts.attend_*` |
| Consecuencias del caso | `case_panel.dart` (admin y supervisor), `guard_faults_page.dart` (guarda), `alert_history.dart` (filtro "Falta consecuencia") | Caso con número (#N). Una falta cerrada recibe consecuencia (ninguna, verbal, escrita, daño registrado, otra) que el guarda firma o contradice con su versión. Solo registro: sin descuentos (eso es de planilla) | tablas `case_consequences`, `case_consequence_events`, `alerts.case_no`; RPC `case_consequence_set`, `case_consequence_answer`, `guard_faults`, `case_files` |
| Relevo no llegó | `relief_card.dart` | Aparece solo si un puesto espera relevo; decidir que el guarda siga o lo cubra el supervisor | RPC `relief_status`, `relief_ack`, `relief_decide` |
| Guardas del sitio | `guard_assign.dart` | Asignar guardas a puestos | RPC `set_site_guards`, `set_guard_sites`; tablas `guard_sites`, `site_posts`, `profiles` |
| Supervisores del sitio | `sites/site_supervisors_card.dart` | Asignar supervisores (sin supervisor, las alertas van al administrador) | RPC `site_supervisors`, `set_site_supervisors` |
| Números de emergencia | `emergency_card.dart` | PNC, bomberos, hospital, encargado del cliente | RPC `save_site_emergency`; tabla `site_emergency_numbers` |
| Garita | `gate_card.dart` | Porteros con PIN, dispositivos vinculados, código/QR de vinculación | RPC `gatekeepers_list`, `gatekeeper_save`, `gate_devices_list`, `gate_link_create`, `gate_device_revoke` |
| Reportes con foto | `photo_reports.dart` | Puntos de foto, horarios, retención, pedir una foto en cualquier sitio (lugar libre, la pide el admin/supervisor o un contacto), ver fotos y "último reporte hace X"; avisos opcionales por sitio; "Marcar como revisado" para los que faltaron. Cada solicitud tiene su conversación (misma de las alertas): el guarda responde foto o razón y le llega a quien la pidió con aviso que no se quita hasta abrirlo; si no responde en el plazo, "sin respuesta" | RPC `photo_overview`, `review_photo_misses`, `save_photo_settings`, `save_photo_points`, `set_site_photo_retention`, `photo_request`; tablas `photo_*`; bucket `photo_reports` |
| Rondas con QR (admin y supervisor) | `patrol.dart`, `patrol_print*.dart` | Puntos de ronda con código automático (crear, renombrar, desactivar, cambiar código), ver e imprimir QR, horario de rondas, últimas rondas | RPC `save_patrol_points`, `patrol_regenerate_code`, `save_patrol_settings`, `patrol_status`; tablas `patrol_*` (lectura) |
| Historial de visitas | `visit_history.dart` | Buscador único por placa, DPI, nombre o empresa | RPC `search_visits` |
| Empresas que visitan | `visitor_companies.dart` | Lista que el guarda elige al registrar un ingreso | tabla `visitor_companies` |
| Fotos de documentos | `visitor_photos.dart` | Ver y borrar fotos de DPI/licencia (solo administrador y súper admin) | RPC `clear_entry_photos`; tabla `access_entries`; bucket `visitor_docs` |
| Catálogo de implementos | `implement_catalog.dart` | Tipos de implemento y su nivel de alerta | tabla `implement_types` |

## 6. Guarda (APK, funciona sin señal) — `lib/screens/guard/`

Todo lo que hace el guarda se guarda primero en el teléfono (`guard_store.dart`, cola con id y hora) y se envía solo cuando hay señal.

| Pantalla | Archivo | Qué hace | Datos |
|---|---|---|---|
| Inicio | `guard_home.dart` | Turno con GPS, consignas, cambiar de sitio, supervisor con foto y llamada, botón de pánico (fijo en la barra). Una sola acción principal: Iniciar turno, o Entregar el puesto cuando faltan 30 min. Si el servidor da por vencida la recepción (sin turno cargado: las horas del puesto + 2, mínimo 14 h) el teléfono la olvida y vuelve a pedir Iniciar turno (`dutyExpired`). Los mensajes van juntos en una tarjeta con contador. De turno, el APK muestra "Turno activo en Sitio X" y pide quitar el límite de batería. Latido (`guard_beat.dart`): una vez se explica qué manda el teléfono; de turno, cada 5 min envía ubicación aproximada, batería y permisos; si falta otro permiso sale el aviso naranja "Falta activar en el teléfono". La ubicación tiene su propio aviso naranja con tres casos (`gps_status.dart`): GPS apagado (abre los ajustes de ubicación), permiso por dar (lo pide en pantalla) y permiso bloqueado (abre la información de la app); se revisa al instante cuando el teléfono cambia el interruptor de ubicación, cada 45 s y al volver a la app, y se quita solo. Al apagarse la ubicación (o quitarse el permiso) sale un latido de inmediato y otro de confirmación a los 35 s; al reactivarla sale otro enseguida. **No se puede iniciar turno sin ubicación** (explica qué falta y el botón lo arregla). El servidor abre alertas de presencia (GPS apagado: naranja a los 30 s y roja a los 10 min, se quita al instante al reactivar; fuera del perímetro; sin señales; `presence_check`, se ejecuta en cada latido y en `presence_tick`) Los registros que el servidor no acepta por permisos quedan "retenidos" (no se borran) y se reintentan. | RPC `guard_context` (vía `guard_session.dart`), `record_verification`, `guard_beat`; tablas `panic_events`, `guard_presence`, `guard_beats`; bucket `avatars` |
| Ingreso | `guard_entry.dart` | El guarda no elige el tipo: según el modo del sitio (`entry_mode`) abre en la placa (solo vehículos), en el documento (solo peatones) o, en mixta, con una foto que decide (placa = vehículo, si no = a pie; corrección con un toque). Placa (foto o teclado; marca solo carro o moto según el prefijo y el país de la empresa) → documento (foto) → de dónde viene → guardar; también lo usa la garita | RPC `my_country`, `register_entry`, `recognize_plate`, `site_passes_now`; Edge `ocr-reader` (vía `cloud_reader.dart`); bucket `visitor_docs` (al subir, vía `guard_store.dart`) |
| Quién está dentro | `guard_inside.dart` | Lista de dentro, un toque en "Salió" | RPC `register_exit`, `site_inside` |
| Bitácora | `guard_log.dart` | Novedades del sitio; el incidente lleva una foto opcional (cola sin señal, op `log_photo`) | RPC `add_log_entry`, `set_log_photo`; tabla `site_log`; bucket `incident_photos` |
| Relevo | `guard_checklist.dart` | El que entra recibe y el que sale entrega, a ciegas | RPC `post_checklist`, `record_handover` |
| Parte del incidente | `guard_incident.dart` | Se llena después del pánico, ya a salvo. Si el caso ya está cerrado se agrega a su expediente sin abrir alerta (salvo heridos o armas) | RPC `submit_incident_report` |
| Reportes con foto | `guard_reports.dart` | Avisos de foto de punto: tomar, posponer, "No puedo tomar la foto ahora" (razones rápidas + texto libre que le llega a quien la pidió) | RPC `photo_guard_tasks`, `photo_submit`, `photo_postpone`, `photo_cannot_leave` |
| Ronda con QR | `guard_patrol.dart`, `patrol_code.dart` | Tarjeta "Toca la ronda" con los puntos, escanear con la cámara (valida sin señal con md5), cola sin señal | RPC `patrol_guard_state`, `patrol_scan` (cola `patrol_scan`) |
| Relevo atrasado | `guard_relief.dart` | Aviso si el relevo no llegó a la hora | RPC `guard_relief_status` |

## 7. Garita (computadora o teléfono del sitio, sin perfil) — `lib/screens/gate/`

| Pantalla | Archivo | Qué hace | Datos |
|---|---|---|---|
| Vincular | `gate_link_page.dart` | Vincula el navegador con el código del administrador (10 min, un solo uso) | Edge `gate-link` |
| Garita | `gate_home.dart` | Portero elige su nombre y pone su PIN; registra ingresos y salidas, ve quién está dentro y las cámaras USB | RPC `gate_context`, `gate_start`, `gate_end`, `gate_inside`, `gate_register_entry`, `gate_register_exit`, `gate_recognize_plate`, `gate_passes_now` (vía `gate_session.dart`) |

## 8. Condominios — `lib/screens/condo/`

| Pantalla | Archivo | Qué hace | Datos |
|---|---|---|---|
| Inicio del cliente | `client_home.dart` | Administración del condominio (rol `client`): saludo y sus sitios en tarjetas; entra a la administración | RPC `my_client_sites` |
| Administración del condominio | `residents_page.dart` | Pestañas **Casas** (fases/torres, casas, titulares, invitaciones por WhatsApp), **Obras** (aprobar permisos, hora de cierre de trabajadores), **Avisos** (publicar y retirar); solo para la cuenta del cliente y con el módulo de visitas: **Visitas** (`client_visits.dart`, solo lectura, solo su sitio, documento a 4 dígitos, sin fotos) | RPC `residents_overview`, `save_site_area`, `save_area_units`, `save_unit_member`, `create_member_invite`, `review_works_permit`, `set_workers_curfew`, `publish_notice`, `retract_notice`, `client_visits` |
| App del condómino | `resident_home.dart` | Barra flotante de 3 opciones (Visitas, Avisos, Mi casa; `widgets/app_nav.dart`). Anunciar visitas y trabajadores, quién está dentro de su casa, responder si alguien no ha salido, avisos, familia, permisos de obra | RPC `my_homes`, `my_unit_activity`, `my_notices`, `save_visit_pass`, `cancel_visit_pass`, `entry_resident_reply`, `request_works_permit`, `mark_notice_read`, `save_unit_member` |
| Invitación | `invite_page.dart` | Alta del condómino con el enlace de un solo uso | RPC `member_invite_info`; Edge `resident-invite` |

## 9. Transversales

| Pieza | Archivo | Qué hace |
|---|---|---|
| Botón y alarma de pánico | `panic/panic.dart`, `panic/panic_outbox.dart` | El pánico SALE al instante al completar el gesto (2 s); después hay 5 s con "FUE UN ERROR": la cancelación llega como evento (`panic_guard_cancel`, nota en la alerta y en la pantalla de quien lo recibe) y NO frena el pánico ya enviado. Supervisor/administrador usan una cola propia con reintento y SMS de respaldo (`panic_sms_contacts`); alarma a supervisor/administrador/monitoreo; llamadas de emergencia (`emergency_calls.dart`). Atender = "Voy en camino" (10 min) y "Llegué al sitio" con GPS; si nadie llega vuelve a sonar. Si el servidor rechaza un botón de la pantalla roja (lejos del sitio, sin GPS, sin señal) el motivo sale escrito dentro de ella. La pantalla roja se dibuja encima de cualquier pantalla abierta (`widgets/top_layer.dart`, en `MaterialApp.builder`). El pánico tiene su propio "cerrado" (`closed_at`): se cierra solo cuando se cierra su caso y entonces la pantalla roja y la sirena se apagan en todos los teléfonos. RPC `trigger_panic`, `attend_panic`, `panic_arrive` |
| Latido con la app cerrada | `MainActivity.kt` + `DutyService.kt` | Con turno activo, deslizar la app de recientes cierra la pantalla pero deja vivo el motor de Flutter (caché de motor), así el reloj del latido sigue; al terminar el turno se libera | — |
| Permisos y avisos del teléfono | `push/push.dart`, `native_alarm.dart`, `notice_router.dart` | Puerta de permisos (notificaciones, alarma; guarda y supervisor también ubicación y SMS de respaldo), "No molestar" y SMS se pueden saltar con "Continuar de todos modos" y avisa al administrador (`report_phone_setup`), registro del teléfono (`register_device_token`), alarma de prueba, abrir el aviso tocado (avisos de caso: abre ese caso en su expediente, guarda, supervisor y administrador; `alert_id` pasa por `GuardNotice.kt`) |
| Inicio de sesión | `login_screen.dart` | Google o correo/usuario + contraseña |
| Sin acceso | `no_access_screen.dart` | Cuenta sin perfil, desactivada o con error de carga |
| Piezas comunes | `lib/widgets/`, `theme.dart` | Campo de fecha en español, formatos, marca, colores |

- **Cubrir turno (supervisor/admin):** botón en la tarjeta del sitio (tablero) y en la ficha del sitio, bloque «Ahora». Usa `site_cover_shifts(sitio)`; si el sitio no tiene turno que cubrir (o se elige «Otro caso: el sitio está sin guarda») crea un turno de cobertura con `site_cover_open`. El diálogo de `shift_cover.dart` ofrece «Yo», los guardas del sitio y los demás guardas de la empresa. Al guardar el turno queda **«Cubierto, en camino»**; quien cubre marca **«Llegué al sitio»** (GPS dentro del radio, `shift_cover_arrive`) desde el aviso fijo `CoverPendingBanner` (supervisor y administrador) o desde su inicio de guarda. Recién ahí pasa a **«Cubierto, en el sitio»**. Si no llega en N minutos (`companies.cover_arrival_minutes`, 45; se cambia en el panel del administrador) se abre la alerta roja «Dijo que cubría y no ha llegado».
- **«Voy a cubrir» desde la alerta (2026-12-04):** en la conversación de «Puesto sin guarda» / «El guarda no ha iniciado su turno» (supervisor y administrador; monitoreo no cubre) el atajo «Voy a cubrir» reemplaza a «Voy en camino» y abre el mismo diálogo de cubrir, que ahora pide los minutos hasta llegar (hora estimada, tope = `cover_arrival_minutes`). Al guardar, las alertas abiertas del sitio bajan a amarillo «En camino» (siguen abiertas) y muestran quién va y a qué hora llega (tarjeta en la conversación y línea en la lista); administrador y monitoreo reciben aviso. Si pasa la hora estimada la MISMA alerta vuelve a rojo y sube al administrador (sin caso nuevo). Al marcar «Llegué al sitio» queda «Cubierto», sale de «por atender» del supervisor y el caso pasa al administrador «por decidir» (falta tipo «Ausencia» para el guarda del turno, o justificada); solo el administrador recibe ese aviso. Datos: `alerts.cover_*`, tabla `shift_cover_eta`; prueba `supabase/tests/voy_a_cubrir_alerta.sql`.
| Evidencia honesta | `place.dart`, `guard_store.dart` | Cada registro del guarda (ingreso, salida, inicio de turno, relevo, bitácora, incidente, reporte, pánico) manda por la misma cola su ubicación con precisión y marca de GPS falso (`record_location_evidence`). GPS falso = alerta roja "Ubicación falsa detectada"; precisión > 100 m = alerta amarilla (no es prueba de presencia). La hora del teléfono se recorta a 2 h; un escaneo de ronda con hora vieja no cierra la ronda y una ronda vencida no se resuelve sola | RPC `record_location_evidence`, `patrol_scan`, `guard_beat`; tablas `location_evidence`, `patrol_scans`, `guard_beats` |
| Fallos de la app | `errors/error_reporter.dart`, `admin/app_errors_card.dart` | `ErrorReporter` (intercambiable) guarda los fallos en nuestra base: versión, plataforma, empresa, rol y error, sin datos personales; se borran a los 30 días. Tarjeta de solo lectura en el panel del administrador (su empresa) y del súper admin (todas), agrupada por mensaje | RPC `report_app_error`, `app_errors_overview`; tabla `app_errors` |
