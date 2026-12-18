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

## Reglas que no se rompen
- Vocabulario en pantalla: lo que en código/BD se llama `flagged`/`flag_reason` se muestra como **Alerta**. No renombrar lo interno.
- Roles (nombres de Isaac): Nosotros = `super_admin`, Administradores = `company_admin`, Clientes = `client`, Usuarios = `resident`, más `supervisor` y `guard`.
- El `super_admin` NO tiene acceso a biometría (decisión de diseño, protege a Isaac legalmente).
- Las reglas de permisos viven en SQL (RLS y funciones), no solo en la app. Cambios de permisos = migración + prueba de aislamiento.
- Quitar acceso = `active=false`; nunca borrar. Todo cambio sensible va a `audit_log`.
- Guarda: usuario + contraseña + cara + GPS, sin prueba de vida (decisión de Isaac). Si falla cámara/luz, entra con contraseña + GPS y queda marcado como alerta naranja.
- Alertas en 3 niveles para toda la app (`alerts.severity`): red = actuar ya, orange = revisar hoy, yellow = revisar cuando se pueda. Nunca se bloquea el inicio de turno por una falla del sistema; la única excepción es el GPS del teléfono del guarda (decisión de Isaac, 2026-12-05): sin ubicación activa y con permiso no se inicia turno.
- Supervisor: cara 1:1 contra su propia plantilla (por construir).
- Panel de accesos: cada módulo nuevo que tenga funciones delegables debe insertar sus permisos en la tabla `permissions` (key, label, module, description, grantable_to) en su migración; aparecen solos en el panel. Nunca agregar un permiso que el SQL (RLS/funciones) no haga cumplir: una casilla que no hace nada da falsa seguridad.
- Cada módulo que recolecta datos personales debe registrarlos en el documento `registro-datos-legal` del Project de claude.ai.
- Datos de RR. HH. (DPI, nacimiento, dirección, contacto de emergencia) viven en `staff_records`; los vencimientos y escaneos en `documents`. Nunca en `profiles`. Los ven la persona, el admin de su empresa y el súper admin; el supervisor solo ve teléfono, foto y contacto de emergencia (`staff_emergency_contact`) y el estado de documentos (`document_alerts`) de sus guardas.
- El rol no se cambia nunca (no hay permiso de columna). El admin de empresa no activa/desactiva a otro admin ni a sí mismo (trigger en `profiles`).
- La bitácora anota qué columnas cambiaron en datos personales, nunca los valores.
- Visitantes: la foto del DPI/licencia se guarda (decisión de Isaac, asume el riesgo) en el bucket privado `visitor_docs`; el guarda la sube pero no la ve; solo el admin de la empresa y el súper admin la ven y la borran (borrado a `audit_log`). El guarda no ve el historial de visitas ni el número completo del documento (solo los últimos 4).
- **El guarda trabaja con el teléfono de la empresa y el APK** (Isaac, 2026-11-27), no en la web; en última instancia con su propio teléfono y su propio usuario. Los avisos con pantalla bloqueada solo existen en el APK.
- App del guarda: todo registro lleva id creado en el teléfono y su hora (`p_happened_at`); se envía por la cola de `guard_store.dart`. Una función nueva que use el guarda debe ser idempotente por ese id.

## Cuándo pedir permiso (Isaac, 2026-12-18)
Isaac solo quiere ver resultados, sugerencias, mejoras o fallos, y dar su toque para fusionar. Los demás permisos no tienen sentido.
- **NO pedir permiso** para: subir ramas, abrir PR (en borrador), correr pruebas, leer archivos o la base.
- **SÍ preguntar (tarjeta, toque directo de Isaac) antes de**: fusionar, cambios en la base real, publicar funciones de servidor en la real, cambiar claves o rulesets, y gastos.
- Los PR que SOLO tocan pruebas (`supabase/tests`, CI de pruebas) o documentos se fusionan solos con el chequeo verde.

## Índice: qué leer según la tarea (lee SOLO lo que toques)
Todo lo que estaba en este archivo sigue existiendo, movido tal cual a `docs/`. Tabla antigua→nueva: `docs/equivalencias-claude-md.md`.
- `docs/pantallas-y-diseno.md` — texto en filas, botones, prueba de diseño a 360/1280 px, horas 12/24 h. Al tocar cualquier pantalla.
- `docs/guarda-y-rondas.md` — app del guarda, puestos, varios guardas, relevo, rondas por zona, fotos, garita, teléfonos registrados, novedades, caso único.
- `docs/alertas-y-panico.md` — avisos push, pánico, presencia/GPS, núcleo nuevo de alertas (pasos 0-3, contrato v2).
- `docs/supervisor-y-monitoreo.md` — pantallas y funciones del supervisor y de la central de monitoreo.
- `docs/admin-y-personal.md` — fichas, personal, documentos, súper admin.
- `docs/modulos-y-turnos.md` — módulos por empresa, estado del turno, cubrir, reloj.
- `docs/estabilidad.md` — cola sin señal, tareas programadas, versión mínima, límites de consultas.
- `docs/ci-y-entorno.md` — instalar Flutter, logs del CI, consultas a Supabase, datos demo, despliegue de funciones.
- `docs/estado-y-pendientes.md` — qué falta antes del lanzamiento (histórico).
- `docs/mapa-de-pantallas.md` — qué hace cada pantalla y qué datos usa (actualizar la fila al cambiar una pantalla).

## Flujo y reglas de CI/migraciones (siempre)
- **Flujo de ramas** (Isaac y su hermano): `app-login` es lo que usa la gente (cada subida se publica en la web y en el APK), así que nadie sube directo a ella. Una rama por tarea, creada desde `app-login` (`fix/…`, `feat/…`), PR pequeño hacia `app-login`, el chequeo automático en verde, y el otro de los dos lo revisa antes de fusionar. `main` y `front` no se tocan desde una tarea (`front` se pone al día con un merge aparte). Para que se cumpla de verdad: proteger `app-login` en GitHub (Settings → Branches → exigir pull request y el chequeo `build-app`).
- **CI** (`.github/workflows/build.yml`): en un pull request solo instala dependencias, corre `flutter analyze` y `flutter test` (sin compilar ni publicar); si falla, el error exacto (archivo y línea) sale en la página del PR y en el resumen del build. Al subir a `app-login` o `main` hace todo: compila web y APK y publica. Flutter está fijado en 3.50.1; para cambiarlo, hacerlo en su propio PR. El registro de los PR queda en la rama `ci-logs-pr`.
- Cada migración SQL se aplica en Supabase y se guarda también en `supabase/migrations`, **con la misma versión (fecha) que quedó en la base** (`list_migrations` o `select version, name from supabase_migrations.schema_migrations`). Si el archivo lleva otra fecha, `supabase db push` intentaría aplicarla otra vez (pasó con 19 archivos, corregido el 2026-12-01).
- Nunca imprimir tokens en logs (el repo es público). El workflow ya oculta `cfut_…` y `Bearer …`.
- Fechas de migración: antes de fusionar, revisar que ninguna otra migración de `app-login` tenga la misma versión (2026-12-17: el paso 2 chocó dos veces, con `20261217140000` y `20261217150000`; staging frenó ambas). Usar una hora poco común (p. ej. `…193000`). Un PR que solo toca `supabase/` no corre el chequeo `build` que exige la protección de `app-login`.

## Reglas de trabajo (2026-12-01)
Valen para Claude y para cualquiera que toque el código.
1. **Nunca dejar un botón sin función.** Si la función no está lista, el botón no se muestra, o se muestra deshabilitado diciendo por qué ("Próximamente"). Prohibido `onPressed: () {}` o `onPressed: null` sin motivo. Un switch que no hace nada tampoco (misma lógica que las casillas del panel de accesos).
2. **Correr `flutter analyze` antes de dar algo por terminado**, y `flutter test` si hay pruebas. Los *warnings* rompen el CI; los *infos* no.
3. **"Hecho" = visto funcionando en pantalla.** Si solo se compiló o pasó el analizador, se dice textualmente: **"compila, sin ver en pantalla"**. Nada de "listo" a secas.
4. **Avisar qué se asumió.** Toda suposición que no se pudo verificar (una regla del producto, el estado de la base, el comportamiento de un teléfono) va escrita en la respuesta, en una lista corta al final.
5. **Antes de decir "listo": revisar el flujo completo contra la tabla de ciclo de vida de alertas y que el simulacro automático pase.** El simulacro (`e2e/`, workflow `simulacro.yml`) corre solo en cada PR que toca `lib/`, `web/` o `e2e/`: compila la web del PR, entra con las cuentas de la empresa "PRUEBA Claude (borrar)" (sitio "PRUEBA Sitio B") y recorre el ciclo de vida de una alerta con administrador, supervisor y monitoreo mirando la pantalla; falla si algo no se ve y deja las capturas de cada paso como archivo "simulacro-capturas" (1 día). Si cambias un flujo, agrega o ajusta su paso en `e2e/simulacro.js` en el mismo PR. Pide la contraseña de prueba en el secreto `E2E_PASSWORD`; el guarda del simulacro (`e2eguarda`) lo crea `e2e/bootstrap-guard.js`. Solo cubre lo que se ve en la web: el APK del guarda (cámara, GPS real, avisos con pantalla bloqueada) sigue necesitando teléfono.
