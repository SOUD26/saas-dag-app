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
- Qué texto de un error del servidor puede llegar a la app: `lib/util/server_error_client.dart` (nuevo), el único cliente HTTP con el que se crea Supabase.

## Qué se borra
- La traducción por pantalla: `_err` de `lib/screens/monitor/monitor_home.dart`, `lib/screens/sites/gate_card.dart`, `lib/screens/sites/guard_assign.dart` y `lib/screens/sites/case_panel.dart`; `_msg` de `lib/screens/sites/alert_attend.dart`.
- Los filtros de "no autorizado" y "permission denied" de `lib/screens/supervisor/shift_cover.dart`, `lib/screens/supervisor/cover_arrive.dart` y `lib/screens/sites/site_data.dart`.
- La traducción de `_friendly` en `lib/screens/login_screen.dart`.

## Qué más cambia
- `lib/main.dart` y `lib/vista/vista_datos.dart`: crean Supabase por una sola función, que pone el cliente dueño (envolviendo `TimedClient`, y en la vista también `SoloMirar`).
- Lo que hoy decide leyendo el texto crudo pasa a decidir por código, estado o marca: `guard_store.dart` (sesión vencida y foto repetida), `entry_outbox.dart`, `shift_face_photo.dart`, `staff_file.dart` y `super_data.dart` (nombre de la restricción), `vista_datos.dart` (sin permiso, foto que no está).
- `supabase/functions/admin-users`: "Espera unos minutos" pasa a "Espere". Sin migración. No cambia quién puede, a quién le suena ni quién responde.

## Cómo decide
**Un solo paso.** Toda respuesta con estado 400 o más de `/rest/v1/` (tablas y funciones SQL), `/storage/v1/`,
`/functions/v1/` y `/auth/v1/` se reescribe ANTES de que la librería de Supabase la lea. La pantalla solo recibe texto ya
apto, así que mostrar `message` directo es seguro y no depende de acordarse de llamar nada.

- **Se deja pasar** lo que nuestras funciones escriben para la persona: códigos 22023, P0001, CV001, PA001 a PA003, RP001,
  y 42501 salvo "no autorizado" y los textos propios de Postgres. En funciones de servidor, el campo `error` con la misma
  salvedad y nunca en un 500.
- **Todo lo demás** se cambia por una de las frases de abajo. `code`, el estado HTTP y el `error` de almacenamiento se
  conservan (de ellos dependen la sesión, los reintentos y los duplicados). `details` y `hint` se reemplazan por una marca:
  la clase del error y, si la hay, el nombre de la restricción. El texto crudo no queda en ningún campo.
- El texto crudo se anota en "Fallos de la app" (sin datos de la petición), sin reportar el fallo del propio reporte.

**Caminos que cubre** (todos pasan por ese cliente): guardar y leer en cualquier pantalla; "No puedo llegar"
(`cover_cant_arrive.dart`); llegada al cubrir (`cover_arrive.dart`) y con QR (`entry_outbox.dart`); recibir y entregar el
puesto y la cola del guarda (`guard_checklist.dart`, `guard_home.dart`, `guard_store.dart`); el aviso al administrador con
ese motivo; pánico y "Voy"; fotos; crear usuarios y vincular garita; entrar; la vista 3D. Android nativo no muestra texto
del servidor (revisado). Los avisos en vivo (websocket) no muestran errores.

**Mensajes** (los ven igual guarda, supervisor, monitoreo, administrador, súper admin y cliente, según lo que cada uno haga):
| Qué pasó | Mensaje: qué pasó, por qué y qué hacer |
|---|---|
| Sin permiso | No se hizo: su cuenta no tiene permiso para esto. Si debería tenerlo, avise a quien administra su cuenta. |
| Sesión vencida | Todavía no se hizo: se está renovando su sesión. Vuelva a intentar en un momento. |
| Falla del servidor (500 o más) | No se hizo: el sistema no respondió. Vuelva a intentar en unos minutos; si sigue, avise a su supervisor. |
| Dato repetido | No se guardó: ese dato ya existe. Revíselo. |
| Dato no aceptado y todo lo demás | No se hizo: el sistema no aceptó un dato. Revíselo; si sigue, avise a su administrador. |
| Demasiados intentos | Demasiados intentos. Espere unos minutos y vuelva a intentar. |
| Archivo rechazado | La foto no se pudo subir: el archivo pesa demasiado o no es válido. Tómela de nuevo. |
| Entrar: clave mala | Correo, usuario o contraseña incorrectos. Revíselos e intente de nuevo. |
| Entrar: correo sin confirmar | Su correo aún no está confirmado. Abra el enlace que le enviamos. |

Donde la pantalla ya dice algo más preciso (restricciones de DPI, código o NIT) se mantiene, leyendo la marca.

**Límites:** un motivo crudo ya guardado en un teléfono antes de actualizar se ve hasta que ese registro se reintente; los
errores sin señal no son del servidor y no cambian; los mensajes del servidor escritos en "tú" necesitan migración y van aparte.

## Casos
Las pruebas pasan respuestas falsas por el cliente real de Supabase. La prueba de "caminos nuevos" es C1 y C9: no listan
pantallas, así que una pantalla o consulta nueva queda cubierta sin tocar la prueba.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Un texto marcado puesto en `message`, `details` y `hint` no aparece en ninguna excepción de tablas, funciones SQL, almacenamiento, funciones de servidor ni entrada, con cualquier estado y código no permitido | `test/errores_del_servidor_test.dart` |
| C2 | Un mensaje 22023, P0001 o 42501 escrito para la persona llega igual, con su código | `test/errores_del_servidor_test.dart` |
| C3 | "no autorizado" y "permission denied…" salen como "Sin permiso" | `test/errores_del_servidor_test.dart` |
| C4 | Sesión vencida conserva el código: la cola reintenta, no rechaza y nadie sale de la app; también tras más tiempo que el permiso y sin señal | `test/errores_del_servidor_sesion_test.dart` |
| C5 | Foto ya subida (409) se sigue tratando como hecha; 403 y 413 retienen o rechazan como hoy | `test/errores_del_servidor_cola_test.dart` |
| C6 | DPI, código y NIT repetidos o mal escritos dicen lo mismo que hoy | `test/errores_del_servidor_test.dart` |
| C7 | Un registro rechazado en la cola muestra al guarda, y manda al administrador, la frase apta | `test/errores_del_servidor_cola_test.dart` |
| C8 | El texto crudo queda en "Fallos de la app" y un fallo al reportarlo no se reporta otra vez | `test/errores_del_servidor_test.dart` |
| C9 | En `lib/` nadie crea un cliente de Supabase ni de HTTP fuera de la función que pone al dueño | `test/errores_del_servidor_guardiana_test.dart` |
| C10 | La vista sigue distinguiendo "sin permiso", "módulo apagado" y "la foto no está" | `test/vista/vista_datos_test.dart` |
