# SaaS-DAG — contexto para Claude

## Quién es el usuario
Isaac es el arquitecto del producto. No programa, pero entiende la lógica completa. Habla solo español.
Claude es el experto técnico. Respuestas directas, en español, con UNA recomendación clara y su razón.
Si ves un camino mejor que el que propone Isaac, dilo y defiéndelo. Si algo tiene fallas, dilo primero.

## Producto
SaaS para empresas de seguridad (Guatemala): monitorear guardias y sitios, y ofrecer a sus clientes
(condominios, residenciales, ofibodegas) control de ingreso de visitantes y vehículos (módulo de pago aparte).

## Stack
- App Android + Web: Flutter (código en `lib/`).
- Base de datos y auth: Supabase, proyecto `tkjgavqmiyinhnvvckvo`. Migraciones en `supabase/migrations`, función `supabase/functions/admin-users`.
- CI y despliegue: `.github/workflows/build.yml`. Web en https://saas-dag.pages.dev (Cloudflare Pages), se actualiza al subir a la rama `app-login`.
- APK: pesa más de 25 MiB (límite de Cloudflare Pages), así que el CI lo sube a GitHub Releases (etiqueta `apk`) y https://saas-dag.pages.dev/descargas/saas-dag.apk (y `saas-dag-32bits.apk`) redirige ahí. Si el repo pasa a privado, hay que mover el APK a otro lugar público.
- Mapas: OpenStreetMap con `flutter_map`. Plano 2D interactivo (3D queda para fase 3).
- Este repo es PÚBLICO: nunca guardar secretos, contraseñas ni datos reales aquí.
- El repo `SOUD26/Saas-DAG` es de otra app: no usar.

## Reglas de Seguridad: dónde se deciden
- **Primera página: `/mnt/project-files/planes/reglas-base.md`** (puesto, rondas, alertas, SOS, cubrir, turnos y sonidos, numeradas). Manda sobre todo lo demás. El detalle está en tres contratos de la misma carpeta: `contrato-turnos.md`, `contrato-rondas.md` y `contrato-unico-alertas-v2.md`.
- Viven en la carpeta del proyecto y no aquí, porque este repo es público. Quien no la tenga se las pide a Isaac antes de tocar una de estas reglas.
- `CLAUDE.md` y `docs/` cuentan cómo funciona el código y no copian esas reglas: las citan como "regla base N". Si una línea de aquí dice otra cosa, manda la página y la línea se corrige.
- Cuando una regla cambia, se cambia allá y se borra lo viejo aquí. No se agrega una nota al lado de la línea vieja.
- Que una regla valga no quiere decir que la app ya la cumpla: la página lo dice en cada una. Lo de su lista "Sin confirmar" no es regla y no se programa.

## Reglas que no se rompen
- Vocabulario en pantalla: lo que en código/BD se llama `flagged`/`flag_reason` se muestra como **Alerta**. No renombrar lo interno.
- Roles (nombres de Isaac): Nosotros = `super_admin`, Administradores = `company_admin`, Clientes = `client`, Usuarios = `resident`, más `supervisor` y `guard`.
- El `super_admin` NO tiene acceso a biometría (decisión de diseño, protege a Isaac legalmente).
- Las reglas de permisos viven en SQL (RLS y funciones), no solo en la app. Cambios de permisos = migración + prueba de aislamiento.
- Quitar acceso = `active=false`; nunca borrar. Todo cambio sensible va a `audit_log`.
- Guarda: usuario + contraseña + cara + GPS, sin prueba de vida (decisión de Isaac). Si falla cámara/luz, entra con contraseña + GPS y queda marcado como alerta naranja.
- Color de una alerta en el código (`alerts.severity`): `red`, `orange` y `yellow`. Cuáles suenan, a quién, en qué orden y a los cuántos minutos: reglas base 11 a 19. Nunca se bloquea el inicio de turno por una falla del sistema. Excepciones decididas por Isaac: sin GPS activo no se inicia turno (2026-12-05), y el candado de teléfonos registrados también bloquea iniciar turno y recibir puesto en un teléfono no registrado. El candado NUNCA bloquea pánico, login ni cierre de sesión.
- Supervisor: cara 1:1 contra su propia plantilla (por construir).
- Panel de accesos: cada módulo nuevo que tenga funciones delegables debe insertar sus permisos en la tabla `permissions` (key, label, module, description, grantable_to) en su migración; aparecen solos en el panel. Nunca agregar un permiso que el SQL (RLS/funciones) no haga cumplir: una casilla que no hace nada da falsa seguridad.
- Cada módulo que recolecta datos personales debe registrarlos en el documento `registro-datos-legal` del Project de claude.ai.
- Datos de RR. HH. (DPI, nacimiento, dirección, contacto de emergencia) viven en `staff_records`; los vencimientos y escaneos en `documents`. Nunca en `profiles`. Los ven la persona, el admin de su empresa y el súper admin; el supervisor solo ve teléfono, foto y contacto de emergencia (`staff_emergency_contact`) y el estado de documentos (`document_alerts`) de sus guardas.
- El rol no se cambia nunca (no hay permiso de columna). El admin de empresa no activa/desactiva a otro admin ni a sí mismo (trigger en `profiles`).
- La bitácora anota qué columnas cambiaron en datos personales, nunca los valores.
- Visitantes: la foto del DPI/licencia se guarda (decisión de Isaac, asume el riesgo) en el bucket privado `visitor_docs`; el guarda la sube pero no la ve; solo el admin de la empresa y el súper admin la ven y la borran (borrado a `audit_log`). El guarda no ve el historial de visitas ni el número completo del documento (solo los últimos 4).
- **El guarda trabaja con el teléfono de la empresa y el APK** (Isaac, 2026-11-27), no en la web; en última instancia con su propio teléfono y su propio usuario. Los avisos con pantalla bloqueada solo existen en el APK.
- **Sesión y turno (Isaac, 2026-12-18):** todo cambio que pueda sacar al guarda de la app o cerrarle el turno se prueba también con la app quieta MÁS tiempo del que dura el permiso de entrada (JWT; en staging dura 5 min, en la real 1 h) y sin señal. Un permiso vencido (`bad_jwt`) nunca es "sesión cerrada": solo lo es si la renovación falla (`SessionGuard`).
- App del guarda: todo registro lleva id creado en el teléfono y su hora (`p_happened_at`); se envía por la cola de `guard_store.dart`. Una función nueva que use el guarda debe ser idempotente por ese id.

## Política anti-parches (obligatoria)
Prohibido tapar el síntoma: `try/catch` que se traga el error, timers o esperas arbitrarias, filtros solo en la pantalla para esconder un fallo de SQL/RLS/cola, forzar un estado a mano. Antes de arreglar, diagnosticar la causa raíz y escribirla: en qué capa nace (pantalla, cola/Edge, SQL/RLS), cuál es la corrección estructural y por qué no reaparece. Si descubres otro problema estructural fuera del alcance del PR, va en OTRO PR, no se mezcla.
- **Causa y dueña primero (Isaac, 2026-12-24):** antes de corregir se escribe la causa, qué otras fallas salen de ella y qué función única decide esa regla. Se corrige ahí. Si la regla se decide en varios lugares, primero se junta en uno y se borran los demás.
- **Qué es un parche:** una condición agregada fuera de la función dueña para tapar un caso. NO PASA.
- **Dos veces la misma causa:** si un PR no pasa la revisión dos veces por la misma causa, se detiene y se rediseña.
- **Casos antes que código:** primero la lista completa de casos y después el código.
- **Diseño aprobado antes de programar (Isaac, 2026-12-24):** si un PR cambia una regla de la base, alertas, pánico o turnos, primero se sube solo el diseño (`docs/disenos/<tema>.md`: causa, función dueña, qué se borra y casos con su prueba) y un revisor independiente lo aprueba con un comentario en el PR. Sin eso no se programa. Si algo cambia después, se cambia el diseño y se aprueba de nuevo. `barrera` lo pide a todo PR que toque `supabase/`, `android/` o `lib/`; se libra solo el que no trae migración y dice "Ninguna: motivo" en "Función dueña". Frena si falta, si es el de otro PR, si se programó antes o si una migración toca algo que el diseño no nombra. Pasos y lo que no puede ver: `docs/contrato-y-revision.md` §9.
- **Orden de trabajo (Isaac, 2026-12-26):** un solo PR con código a la vez por tema (puesto y cubrir; alertas y pánico; turnos); el diseño del siguiente puede ir en borrador, sin código, diseños cortos de un solo tema que se publiquen solos, y `app-login` se une una sola vez, al final, con el PASA (antes solo si hay choque o hace falta algo recién publicado). Detalle: `docs/contrato-y-revision.md` §11.
- **No volver a preguntar:** antes de preguntarle algo a Isaac, buscar en el contrato, la memoria y el historial. Lo decidido no se vuelve a preguntar.
- El chequeo `barrera` exige en la descripción "Causa raíz", "Función dueña de la regla" y "Qué se borró" si el PR toca la base, el servidor o la app. "Ninguna" no vale si una migración del PR toca una función, política, restricción o disparador. Solo ve que estén escritas y que la dueña nombrada exista; que sean verdad lo miran el revisor y `supabase/tests/una_regla_un_dueno.sql`.

## Cuándo detenerse y avisar al coordinador
Detente y avisa (con lo que ya sabes) si el fallo: cruza 3 o más capas (pantalla + cola/Edge + SQL/RLS), toca pánico, escalamiento, turnos o cierres, o reincide tras un arreglo anterior. El coordinador decide si abre un hilo en Opus. Un hilo no cambia de modelo por su cuenta ni sigue adelante "a ver si sale".

## Cierre obligatorio de cada PR (en el cuerpo del PR y en el aviso final)
1. Causa raíz y capas tocadas, función dueña de la regla y qué se borró.
2. Qué cambia, y si necesita migración, función de servidor o APK nuevo; y los mensajes que verá cada rol.
3. Supuestos (lista corta; ver punto 6).
4. Estado textual: **"verificado en pantalla"** o **"compila, sin ver en pantalla"**.
5. Pasos cortos y exactos para probarlo.
6. Reglas del contrato que toca y la prueba de cada una; supuestos y lo decidido por Claude, cada punto con `Isaac lo vio: <enlace>` o `no cambia quién puede, a quién le suena ni quién responde`; y otros arreglos recientes del mismo tema con su causa común. Las reglas se nombran con la ruta de su prueba; los supuestos van solo en lista, también los subpuntos con su marca. El chequeo `barrera` frena todo PR que toque algo más que pruebas o documentos si falta una sección, una prueba que exista o una marca; comprueba la forma, no que sea verdad: eso lo mira el revisor.

## Cuándo pedir permiso (Isaac, 2026-12-18; fusión: 2026-12-24)
Isaac solo quiere ver resultados, sugerencias, mejoras o fallos. Los demás permisos no tienen sentido.
- **Fusión:** el PR se fusiona solo, sin esperar a Isaac, con el PASA por escrito del revisor independiente y los chequeos en verde. **Excepción:** si cambia quién puede hacer algo, a quién le suena o quién responde, primero se le muestra a Isaac y se espera su sí.
- **Decidido por Claude:** todo lo que se decidió sin estar en el contrato se lista aparte y se le muestra a Isaac antes de fusionar.
- **NO pedir permiso** para: subir ramas, abrir PR (en borrador), correr pruebas, leer archivos o la base.
- **SÍ preguntar (tarjeta, toque directo de Isaac) antes de**: cambios en la base real fuera de una migración de PR, publicar funciones de servidor en la real fuera del CI, cambiar claves o rulesets, y gastos.
- Los PR que solo tocan pruebas o documentos se fusionan solos con el chequeo verde, sin revisor.

## Módulos separados: Condominios no toca Seguridad (Isaac, 2026-12-18)
Isaac decidió: esto es un SaaS con módulos. El módulo **Condominios** (residentes, administradores del condominio, garita del condominio y demás) NO puede dañar, romper ni modificar lo que ya funciona en Seguridad. Dos personas trabajan en él (Isaac y su hermano, que además lleva el front end); el código debe quedar limpio, bien estructurado y escalable.
- **Carpeta propia:** todo lo nuevo de Condominios vive en `lib/condominio/` (pantallas, datos, widgets propios). Lo que ya existe en `lib/screens/condo/` (cliente, condómino, visitas) se queda donde está y solo se mueve en un PR aparte dedicado a eso, nunca mezclado con funciones nuevas.
- **Base de datos propia:** tablas, funciones y vistas nuevas con prefijo `condo_` (p. ej. `condo_units`, `condo_notice_publish`). Migraciones con el nombre `<fecha>_condo_<tema>.sql`. Cada tabla con RLS y su prueba de aislamiento (una empresa o condominio nunca ve a otro). Sus permisos van a `permissions` con `module = 'condominio'`.
- **Qué es un PR de Condominios:** el que toca código del módulo (`lib/condominio/`, `test/condominio/`, `supabase/tests/condo*`, `supabase/functions/condo*`, una migración que define objetos `condo_*`) o viene de una rama `condo/*`. Lo decide el chequeo `candado-condominio` por lo que el PR toca, no por nombres. Una migración de Condominios que además define o cambia un objeto que no es `condo_*` es compartida (etiqueta y contrato).
- **Prohibido en un PR de Condominios:** editar archivos de Seguridad (guarda, supervisor, monitoreo, alertas, turnos, rondas, pánico) ni funciones/tablas de Seguridad. Si hace falta algo de ahí, se detiene y se avisa al coordinador (va en su propio PR con contrato).
- **Lo compartido** (login, empresas, roles, sitios, módulos por empresa, `permissions`, `audit_log`) solo se cambia con contrato escrito y con las pruebas de Seguridad (simulacro y aislamiento) en verde. Cambio compartido = PR aparte, pequeño, que no trae funciones de Condominios.
- **Conexión con Seguridad:** solo a través de funciones SQL con nombre claro o de la tabla `sites`; nada de leer tablas internas de alertas o turnos desde Condominios. El módulo se enciende por empresa como los demás y apagado no debe cambiar ni una pantalla de Seguridad.
- **Ramas (dos personas):** `condo/<quien>/<tema>` para Condominios (p. ej. `condo/isaac/visitas`, `condo/hermano/pases`) y `front/<quien>/<tema>` para trabajo solo de pantallas/diseño. Una rama = un tema = un PR hacia `app-login`. Nadie sube a la rama de otro; si se necesita lo del otro, se espera a que fusione y se hace `git merge app-login`. Cada quien toca su carpeta: el front no edita migraciones y Condominios-backend no edita el tema/diseño global (`lib/theme.dart`, `lib/widgets/`) sin avisar.
- **Código:** archivos cortos, un tema por archivo, sin copiar y pegar de Seguridad (si algo se repite, se pide extraerlo a lo compartido en un PR aparte). Aplica la política anti-parches de arriba.

## Contrato primero y revisor independiente (Isaac, 2026-12-19)
Detalle en `docs/contrato-y-revision.md`. Resumen:
- **Una regla, un lugar:** cada regla de negocio vive en una sola función definida en el contrato del módulo. Antes de escribirla, buscar si ya existe (`grep` en `supabase/migrations` y `lib`) y reutilizarla. Prohibido duplicarla.
- **Revisor independiente:** todo PR, salvo los que solo tocan pruebas o documentos, pasa por otro Claude (Opus, decisión 2026-12-20) que no participó; recibe solo el PR y el contrato. Sin "pasa" por escrito, no se fusiona. El hilo que construye lo pide al coordinador.
- **Requisito sin botón, pantalla, rol y prueba de punta a punta no se construye; lo que toca vida solo es "hecho" visto en el móvil real en Seguridad Guatemala. Tabla abre/cierra/llega con acuse, prueba que falla primero y orden de publicación: `docs/contrato-y-revision.md` §5 a 8. PR de alertas/turnos/relojes sin contrato: se detiene y avisa al coordinador.**
- **Pruebas de coherencia:** todo PR que cambie lo que ve un rol debe dejarlas en verde (qué ve cada rol vs. la base, con datos como Seguridad Guatemala).

## Mensajes, tiempos y vigilancia de reglas (todo PR)
- **Mensajes claros (Isaac, 2026-12-24):** el sistema guía a la persona en cada paso: qué pasó, qué pasa si sigue y qué le toca hacer ahora. Si algo no se puede, dice por qué y cómo resolverlo. Cada PR lista en su descripción los mensajes que verá cada rol; si falta uno o no se entiende, el revisor dice NO PASA.
- **Tiempos de alertas:** quién los cambia y cuáles son fijos, reglas base 12 y 13; mínimos y máximos, contrato de alertas, sección 2. Un valor así no se escribe suelto en el código: sale de un solo lugar.
- **Vigilancia:** todo PR que toque una regla de negocio que nadie vigila la suma a `supabase/tests/una_regla_un_dueno.sql` con su dueña.

## Índice: qué leer según la tarea (lee SOLO lo que toques)
Todo lo que estaba en este archivo sigue existiendo, movido tal cual a `docs/`. Tabla antigua→nueva: `docs/equivalencias-claude-md.md`.
- `docs/pantallas-y-diseno.md` — léelo cuando toques cualquier pantalla (texto en filas, botones, prueba a 360/1280 px, horas 12/24 h).
- `docs/guarda-y-rondas.md` — léelo cuando toques la app del guarda (puestos, relevo, rondas por zona, fotos, garita, teléfonos registrados, novedades, caso único).
- `docs/alertas-y-panico.md` — léelo cuando toques avisos push, pánico, presencia/GPS o el núcleo de alertas (contrato v2).
- `docs/supervisor-y-monitoreo.md` — léelo cuando toques pantallas o funciones del supervisor o de monitoreo.
- `docs/admin-y-personal.md` — léelo cuando toques fichas, personal, documentos o súper admin.
- `docs/modulos-y-turnos.md` — léelo cuando toques módulos por empresa, estado del turno, cubrir o el reloj.
- `docs/estabilidad.md` — léelo cuando toques la cola sin señal, tareas programadas, versión mínima o límites de consultas.
- `docs/ci-y-entorno.md` — léelo cuando necesites instalar Flutter, leer logs del CI, consultar Supabase, datos demo o desplegar funciones.
- `docs/contrato-y-revision.md` — léelo cuando toques base, alertas o turnos, o vayas a pedir revisión de un PR (§10: cómo se publica una migración de alertas o pánico).
- `docs/estado-y-pendientes.md` — léelo cuando vayas a planear qué falta antes del lanzamiento (histórico).
- `docs/mapa-de-pantallas.md` — léelo cuando cambies una pantalla (actualiza su fila: qué hace y qué datos usa).

## Flujo y reglas de CI/migraciones (siempre)
- **Recorridos de fallas ya corregidas:** qué corre en cada PR y qué una vez al día, en `docs/ci-y-entorno.md` y `ci/recorridos.txt`.
- La auditoría de Gemini (`revision-gemini`) es opcional y solo a mano; no corre sola en los PR (2026-12-18).
- **Flujo de ramas** (Isaac y su hermano): `app-login` es lo que usa la gente (cada subida se publica en la web y en el APK), así que nadie sube directo a ella. Una rama por tarea, creada desde `app-login` (`fix/…`, `feat/…`), PR pequeño hacia `app-login`, el chequeo automático en verde, y el PASA del revisor independiente antes de fusionar (ver "Cuándo pedir permiso"). `main` y `front` no se tocan desde una tarea (`front` se pone al día con un merge aparte). Para que se cumpla de verdad: proteger `app-login` en GitHub (Settings → Branches → exigir pull request y el chequeo `build-app`).
- **CI** (`.github/workflows/build.yml`): en un pull request analiza, prueba y compila web y APK (sin firmar ni publicar); si falla, el error exacto (archivo y línea) sale en la página del PR y en el resumen del build. Al subir a `app-login` va en este orden: compila, migra staging, migra la real y recién entonces publica lo que compiló; si no compila, no se toca ninguna base. La versión de Flutter se escribe solo en `.github/actions/flutter/action.yml` y las librerías salen de `pubspec.lock`; subir cualquiera es un PR propio (`docs/ci-y-entorno.md`). El registro de los PR queda en la rama `ci-logs-pr`.
- **Barrera de fusión** (detalle en `docs/ci-y-entorno.md`): los chequeos obligatorios están en `ci/chequeos-obligatorios.txt` y corren en todo PR. **No se fusiona con ningún chequeo en rojo, sea obligatorio o no**: si el rojo no es del PR, se dice por escrito en el PR de quién es antes de fusionar. Una migración que reescribe una función y le quita algo lo declara (`-- barrera: quita líneas de esquema.funcion: motivo`). Una migración que ya está en `app-login` no se edita. Las funciones de servidor importan sus librerías con versión exacta (`npm:paquete@X.Y.Z`): el CI las publica todas en cada envío, y subir una librería es un PR a propósito.
- **Las migraciones solo las aplica el CI al fusionar** (primero staging, luego la real). Nunca aplicarlas a mano ni por MCP en la base real. El archivo en `supabase/migrations` lleva una fecha posterior a la última existente; no se renombra una migración ya aplicada.
- Nunca imprimir tokens en logs (el repo es público). El workflow ya oculta `cfut_…` y `Bearer …`.
- Fechas de migración: antes de fusionar, revisar que ninguna otra migración de `app-login` tenga la misma versión (2026-12-17: el paso 2 chocó dos veces, con `20261217140000` y `20261217150000`; staging frenó ambas). Usar una hora poco común (p. ej. `…193000`).

## Datos y contraseñas
- El historial (`audit_log`, alertas, bitácoras, expedientes) NUNCA se borra ni se limpia; lo viejo se cierra con nota.
- Los hilos no escriben contraseñas (ni de prueba) en chats, archivos ni PR. Las cuentas de prueba viven fuera del repo.

## Reglas de trabajo (2026-12-01)
Valen para Claude y para cualquiera que toque el código.
1. **Nunca dejar un botón o interruptor muerto.** Si la función no está lista, el botón no se muestra, o se muestra deshabilitado diciendo por qué ("Próximamente"). Prohibido `onPressed: () {}` o `onPressed: null` sin motivo. Un switch que no hace nada tampoco (misma lógica que las casillas del panel de accesos).
2. **Correr `flutter analyze` antes de dar algo por terminado**, y `flutter test` si hay pruebas. Los *warnings* rompen el CI; los *infos* no.
3. **"Hecho" = visto funcionando en pantalla.** Si solo se compiló o pasó el analizador, se dice textualmente: **"compila, sin ver en pantalla"**. Nada de "listo" a secas.
   - **Dónde se mira (Isaac, 2026-12-19):** "verificado en pantalla" = captura en la empresa **Seguridad Guatemala** con el **rol real** (admin, supervisor o guarda; el súper admin no cuenta, porque los avisos por rol no le llegan) y con la versión de la app visible. PRUEBA Claude (todo encendido, datos limpios) solo sirve para el simulacro.
   - El cuerpo del PR dice **de qué interruptores por empresa depende** (motor nuevo, inicio/fin estricto, módulos) y en qué estado están en Seguridad Guatemala. Si el arreglo toca **datos que ya existen**, se prueba también con la copia de datos reales de staging.
4. **Avisar qué se asumió.** Toda suposición que no se pudo verificar (una regla del producto, el estado de la base, el comportamiento de un teléfono) va escrita en la respuesta, en una lista corta al final.
5. **Antes de decir "listo": revisar el flujo completo contra la tabla de ciclo de vida de alertas y que el simulacro automático pase.** El simulacro (`e2e/`, workflow `simulacro-local.yml`, exigido) corre solo en cada PR: compila la web del PR, entra con las cuentas de la empresa "PRUEBA Claude (borrar)" **en una base propia con las migraciones del PR** (sitio "PRUEBA Sitio B"; nunca en la base real, ver `docs/ci-y-entorno.md`) y recorre el ciclo de vida de una alerta con administrador, supervisor y monitoreo mirando la pantalla; falla si algo no se ve y deja las capturas de cada paso como archivo "simulacro-local-capturas-…" (1 día). Si cambias un flujo, agrega o ajusta su paso en `e2e/simulacro.js` en el mismo PR. En staging (`simulacro.yml`) corre de noche, no en los PR. Solo cubre lo que se ve en la web: el APK del guarda (cámara, GPS real, avisos con pantalla bloqueada) sigue necesitando teléfono.

## Simulacro y paso 3 del núcleo de alertas (2026-12-18)
- El simulacro exige: el aviso nace sin número de caso; el número del supervisor baja al tocar "Voy a cubrir"; monitoreo lo ve en "En curso"; "Abrir caso" da número (se mira en el expediente: el aviso flotante queda tapado por la hoja); al pasar al administrador recibe número; el pánico nace con número y el administrador lo cierra.
