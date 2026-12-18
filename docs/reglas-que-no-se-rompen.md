# Reglas que no se rompen

> Cuándo leer: Leer SIEMPRE antes de tocar permisos, SQL, datos personales, alertas o el flujo del guarda.
> Texto movido tal cual desde `CLAUDE.md` (sin resumir). Índice: `CLAUDE.md`.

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
