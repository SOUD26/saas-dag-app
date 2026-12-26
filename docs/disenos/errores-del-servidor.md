# Diseño: errores del servidor en pantalla

## Causa raíz
La respuesta de error del servidor entra a la app tal cual (`message`, `details`, `hint`) y cada pantalla decide por su
cuenta qué mostrar. Hay decenas de puntos que deciden, así que cualquiera nuevo puede mostrar el texto crudo ("no
autorizado", "permission denied for table…", inglés). Capa: la app, entre el transporte y la pantalla. No es SQL: la base
puede seguir contestando como hoy.

Por la misma causa: (a) el guarda ve el motivo crudo en la cola (`guard_checklist.dart`, `guard_home.dart`); (b) el
administrador recibe ese motivo crudo en el aviso de "registro sin entrar"; (c) "No puedo llegar", la llegada al cubrir y
la llegada con QR muestran `message` directo; (d) hay código que DECIDE leyendo ese texto, y se rompe si el texto cambia.

## Función dueña de la regla
- Qué texto de un error del servidor puede llegar a la app: `lib/util/server_error_client.dart` (nuevo): el cliente HTTP con el que se crea Supabase, y ahí mismo la única tabla de frases.

## Qué se borra
- Traducciones de red o de error por pantalla: `_err` de `lib/screens/monitor/monitor_home.dart`, `lib/screens/sites/gate_card.dart`, `lib/screens/sites/guard_assign.dart`, `lib/screens/sites/case_panel.dart` y `lib/screens/admin/company_license.dart`; `_msg` de `lib/screens/sites/alert_attend.dart`; `_friendly` de `lib/screens/login_screen.dart`.
- Los textos propios para 42501 de `lib/screens/admin/client_form.dart`, `lib/screens/admin/time_format_card.dart`, `lib/screens/admin/admin_access.dart`, `lib/screens/admin/monitor_settings_card.dart`, `lib/screens/admin/escalation_card.dart`, `lib/screens/admin/phones_card.dart`, `lib/screens/admin/admin_data.dart`, `lib/screens/sites/phone_grant_box.dart`, `lib/screens/sites/site_supervisors_card.dart`, `lib/screens/sites/photo_request.dart`, `lib/screens/sites/site_data.dart` y `lib/screens/guard/phone_gate.dart`.
- Los filtros de "no autorizado" de `lib/screens/supervisor/shift_cover.dart` y `lib/screens/supervisor/cover_arrive.dart`.
- La traducción de restricciones (DPI, código, NIT, teléfono, correo, fechas, día de cobro) de `lib/screens/admin/staff_file.dart` y `lib/screens/super/super_data.dart`: pasa a la tabla de la dueña con las mismas palabras.
- El texto del servidor en el pánico nativo: `server_message` en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneWork.kt` y su lectura. El guarda ve la frase fija que ya existe ("El sistema no aceptó el pánico. Llame ahora…").

Quedan, porque deciden por el `code` y no por el texto: `monitor_settings_card.dart` (estado de carga), `alert_chat.dart`, `cover_patrol.dart`, `guard_store.dart`, `entry_outbox.dart`, `panic_lane.dart`. Quedan leyendo un texto escrito por nosotros, que llega intacto: `site_board.dart` ("ya no está activo") y `phone_gate.dart` ("Falta preparar"). `lib/screens/condo/` va aparte (separación de módulos).

## Qué más cambia
- `lib/main.dart` y `lib/vista/vista_datos.dart`: crean Supabase por una sola función que pone al dueño (envolviendo `TimedClient`, y en la vista también `SoloMirar`).
- Lo que hoy decide leyendo texto crudo pasa a preguntar a la dueña la clase del error: `guard_store.dart` (permiso vencido y foto repetida), `entry_outbox.dart`, `shift_face_photo.dart`, `vista_datos.dart`, y `error_reporter.dart` (reconocer "sin señal").
- `supabase/functions/admin-users` y `supabase/functions/ocr-reader`: "Espera" y "Escribe" pasan a "Espere" y "Escriba". Sin migración. No cambia quién puede, a quién le suena ni quién responde.

## Cómo decide
**Un solo paso.** La dueña reescribe la respuesta ANTES de que la librería de Supabase la lea, solo en sus textos.

**La marca es la frase.** Cada clase de error tiene una frase que empieza distinto, y viaja en `message`, el único campo que
tienen todas las excepciones (tablas, fotos, funciones y entrada). Quien necesita decidir pregunta a la dueña la clase de
un `message`; nadie compara texto crudo.

**Qué se reescribe y qué se conserva:**
| Servicio | Se reemplaza | Se conserva intacto |
|---|---|---|
| Tablas y funciones SQL | `message`; `details` y `hint` se quitan | `code`, estado y cabeceras |
| Fotos | `message` | `statusCode` de dentro del cuerpo (manda sobre el estado), `error` ("Duplicate", "not_found"), cabeceras |
| Funciones de servidor | `error` | `code`, estado, cabeceras |
| Entrada | `msg`, `message`, `error_description` | `code`, `error_code`, `weak_password`, estado y todas las cabeceras (con `x-supabase-api-version`) |

Solo cambia la cabecera del largo. Cuando un mensaje se deja pasar, `details` y `hint` van intactos (`hint = 'replace'` de
`CV001` y el punto que señala un 22023 en la vista).

**Respuestas sin la forma esperada:**
- Éxito que no es JSON en tablas, entrada, funciones o al subir una foto (portal del wifi): se entrega como falla 502 con la frase "internet de este lugar". La cola reintenta.
- Error de entrada sin JSON, vacío o 500 o más: falla 502 con el cuerpo en texto plano igual a la frase. La librería la trata como "reintentar", nunca como sesión cerrada.
- Bajar una foto (la librería pone el cuerpo entero en `message`): el cuerpo es solo la frase; "la foto no está" es una clase.
- Sin señal o tardó demasiado: la excepción sigue siendo `ClientException` o `TimeoutException`, pero su texto es la frase, sin la dirección del servidor.

**Qué se deja pasar** (escrito por nosotros para la persona):
- Tablas: códigos 22023, P0001, P0002, 42501, CV001, PA001 a PA003 y RP001, y SOLO si el mensaje no trae texto técnico (palabras inglesas propias de Postgres: "cannot", "invalid", "permission", "violates", "not recognized", etc.). "no autorizado" es "sin permiso". El "No se pudo abrir el caso… motivo: …" cae en esa regla cuando lo pegado es técnico.
- Funciones de servidor: `error` con estado menor de 500, o con `code` propio (así el lector conserva "Escriba los datos a mano" en 502 y 504). "No autenticado" es "sesión vencida".
- Los mensajes cortos nuestros ("datos inválidos", "parámetros inválidos") se dejan: son texto fijo en español, no filtran nada y hoy ya se ven; mejorarlos pide migración y va en otro PR.

**Mensajes.** Cada uno dice qué pasó y por qué, y después qué hacer. La cola del guarda muestra solo la primera parte,
porque su ventana ya dice "Quedó guardado, se vuelve a intentar, no lo repita"; al administrador le llega igual.
| Clase | Qué pasó y por qué | Qué hacer (en pantalla) |
|---|---|---|
| Sin permiso | Su cuenta no tiene permiso para esto. | Si debería tenerlo, avise a X. |
| Sesión vencida | Su sesión se está renovando. | Vuelva a intentar en un momento. |
| El sistema falló | El sistema no respondió. | Intente en unos minutos; si sigue, avise a X. |
| Internet del sitio | El internet de este lugar no deja llegar al sistema. | Cambie de red o use sus datos y vuelva a intentar. |
| Sin señal | No hay conexión con el sistema. | Revise su señal y vuelva a intentar. |
| Dato repetido | Ese dato ya existe. | Revíselo. |
| Dato no aceptado | El sistema no aceptó un dato. | Revíselo; si no ve cuál, avise a X. |
| Desconocido | El sistema dio un error que no reconocemos. | Actualice la aplicación; si sigue, avise a X. |
| Demasiados intentos | Demasiados intentos seguidos. | Espere unos minutos. |
| Archivo rechazado | La foto pesa demasiado o no es válida. | Tómela de nuevo. |
| La foto no está | La foto no está disponible. | Vuelva a abrir la pantalla en un momento. |
| Clave mala | Correo o contraseña incorrectos. (El guarda ve, como hoy, "Código de empresa, usuario o contraseña incorrectos".) | Revíselos. |
| Correo sin confirmar | Su correo aún no está confirmado. | Abra el enlace que le enviamos. |

X según quien entró: guarda, "su supervisor"; supervisor y monitoreo, "su administrador"; administrador, "soporte"; súper
admin, "soporte (quedó en Fallos de la app)"; cliente y residente, "su empresa de seguridad"; sin sesión, "quien le dio el acceso".

**Qué se anota en "Fallos de la app":** solo las clases "el sistema falló", "dato no aceptado" y "desconocido", con
servicio, ruta sin parámetros, estado, código y nombre de la restricción. Nunca el mensaje, `details` ni valores.

**Límites:** un motivo crudo ya guardado en un teléfono antes de actualizar se ve hasta que ese registro se reintente; un
texto técnico en español escrito por nosotros pasa; los mensajes del servidor en "tú" necesitan migración y van aparte.

## Casos
Las pruebas pasan respuestas falsas con la forma real de cada servicio por el cliente real de Supabase. Los caminos nuevos
los encuentran C1, C9 y C11 sin lista de pantallas ni de mensajes.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Un texto marcado puesto en cada campo de texto no aparece en ninguna excepción de tablas, fotos (subir y bajar), funciones ni entrada, con cualquier estado, incluido éxito que no es JSON y cuerpo vacío | `test/errores_del_servidor_test.dart` |
| C2 | Un mensaje permitido llega con sus cuatro campos intactos (`hint` 'replace' y `details` del punto) | `test/errores_del_servidor_test.dart` |
| C3 | "no autorizado", "permission denied…", un 22023 propio de Postgres en inglés y el "motivo:" técnico no llegan; P0002 sí | `test/errores_del_servidor_test.dart` |
| C4 | `bad_jwt` con y sin `x-supabase-api-version`, 401 y 403 vacíos o en HTML, y sin señal tras más tiempo que el permiso: nadie sale de la app; solo `session_not_found` y `refresh_token_not_found` cierran | `test/errores_del_servidor_sesion_test.dart` |
| C5 | Foto repetida con HTTP 400 y `statusCode` "409" dentro se da por subida; permiso vencido en fotos reintenta; 403 retiene; 413 rechaza. La foto no se borra en ningún caso nuevo | `test/errores_del_servidor_cola_test.dart` |
| C6 | DPI, código, NIT, teléfono, correo, fechas y día de cobro dicen lo mismo que hoy | `test/errores_del_servidor_test.dart` |
| C7 | La cola muestra al guarda, y manda al administrador, solo qué pasó y por qué, sin contradecir "se vuelve a intentar"; una pantalla de administrador muestra la frase completa con su X | `test/errores_del_servidor_cola_test.dart` |
| C8 | Solo se anotan las tres clases, sin valores; clave mala, foto repetida y sin permiso no gastan el cupo; el fallo del reporte no se reporta | `test/errores_del_servidor_test.dart` |
| C9 | Nadie en `lib/` crea un cliente de Supabase ni de HTTP fuera de la dueña; excepciones escritas con motivo: `panic_ticket.dart` (carril sin sesión, no muestra texto) y `site_region.dart` (mapa público, no es nuestro servidor) | `test/errores_del_servidor_guardiana_test.dart` |
| C10 | La vista sigue distinguiendo "sin permiso", "módulo apagado" y "la foto no está" | `test/vista/vista_datos_test.dart` |
| C11 | Todo código de error que las migraciones levantan está clasificado, y todo mensaje de un código permitido pasa el filtro técnico (se leen las migraciones) | `test/errores_del_servidor_guardiana_test.dart` |
| C12 | Pánico rechazado por el carril nativo: el guarda ve la frase fija; no se guarda texto del servidor | `android/app/src/test/java/com/saasdag/saas_dag_app/PanicLaneTest.kt` |
| C13 | Entrar sin señal, con falla 500 y con clave mala como guarda y como correo: se ve la frase, sin inglés ni dirección | `test/errores_del_servidor_sesion_test.dart` |
| C14 | El lector en 502 y 504 sigue diciendo "Escriba los datos a mano" | `test/errores_del_servidor_test.dart` |
| C15 | Sin señal no se anota como fallo de la app | `test/errores_del_servidor_test.dart` |
