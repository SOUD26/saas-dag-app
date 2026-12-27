# Administrador, personal y súper admin

> Cuándo leer: Leer si tocas alta de personal, fichas, documentos, panel del admin o del súper admin.
> Texto movido tal cual desde `CLAUDE.md` (sin resumir). Índice: `CLAUDE.md`.

## Estado y pendientes
- Módulo 1 (autenticación y roles): terminado y probado. Cara = módulo aparte.
- Módulo 2 (sitios y personal): hecho y compilando, falta que Isaac lo pruebe en pantalla: pestaña Personal (crear usuario, cuenta activa, funciones extra, cambiar contraseña), Turnos con bitácora del guarda, selector de empresa para el súper admin.
- Fichas (2026-11-14): base de datos lista y probada (empresa + suscripción, cliente, ficha de personal, documentos con vencimiento, buckets privados `avatars`/`logos`/`documents`, bitácora de fichas y de turnos). Pruebas en `supabase/tests/modulo2_fichas_permisos.sql`.
- Formulario de alta y ficha (`lib/screens/admin/staff_form.dart`, datos en `staff_file.dart`): cuenta + foto + ficha + documentos; interruptores porta arma / conduce moto / conduce vehículo vuelven obligatoria la licencia; guardado con `staff_precheck` → cuenta → `save_staff_file` → foto. Tarjeta y lista de documentos en el Panel. Falta: subir escaneos, fichas de empresa y cliente en pantalla.
- Súper admin (`lib/screens/super/`): entra a "Panel general" con sus empresas; crea/edita empresas (datos, NIT, licencia DIGESSP, suscripción), las activa/suspende, crea administradores y usuarios con rol y abre el panel de cada empresa. Nadie se mueve de empresa ni cambia de rol desde la app (a propósito).

## Cambio de clave de otra persona (2026-12-18)
- `admin-users` (reset_password) cambia la clave, borra sus sesiones y llama `password_reset_effects`: aviso push `session_revoked` a la persona y, si es un guarda con puesto recibido sin entregar, aviso `relief_password` a su supervisor (o a los administradores si el sitio no tiene supervisor). No cierra el turno ni toca el pánico.
- La app (`lib/auth/session_guard.dart`, usado en `auth_gate.dart`) pregunta al servidor con `getUser()` al abrir, al volver a la app y cada 5 min. Qué respuesta prueba que la sesión terminó lo decide solo `lib/auth/session_end.dart`; lo demás (sin señal, un error del servidor, un 401 sin código) no la cierra. Si terminó, cierra la sesión LOCAL y la pantalla de entrar dice por qué según el rol, con las llamadas de emergencia. Cada cuánto se vuelve a pedir la renovación: `lib/auth/session_renewal.dart`, 5 a 6 s, menos de lo que aguanta cualquier envío de pánico (lo vigila `test/la_sesion_no_se_pierde_test.dart`). Turno y cola quedan guardados.
- El cuadro de cambiar clave consulta `guard_duty_for_admin` y avisa «Este guarda está en turno en …».
- Tras fusionar hay que publicar `admin-users` en la real (el CI publica funciones al fusionar; verificar con llamada sin boleto = 401).

## Desactivar una cuenta (2026-12-18)
- Disparador `trg_account_deactivated` en `profiles` (vale para cualquier camino: app, súper admin, SQL): cierra todas sus sesiones (`auth.sessions`), borra sus llaves de pánico, avisa al teléfono (`session_revoked`) y, si es guarda, `private.close_duty_on_deactivation` lo saca del puesto con la regla común `private.duty_end` (`post_holder_ends.reason='deactivated'`, con `note` "Cuenta desactivada por X a las HH:MM"), anota en la bitácora del sitio, marca el turno `delivered` vía `manual` con el motivo y abre la roja `Puesto sin guarda` (llave `md5(recepción||'|left')`, la misma del fin de turno estricto) si nadie más tiene el puesto. Llegar el relevo la cierra (`shift_end_close`).
- El administrador ve "Este guarda está en turno en …" antes de confirmar (`guard_duty_for_admin`).
- El pánico de una cuenta desactivada se rechaza siempre (Isaac, 2026-12-18).
- Prueba: `supabase/tests/cuenta_desactivada.sql`.

## Entradas y cámaras de un sitio: quién las ve y quién las cambia (2026-12-25)
Las guardan `site_marks` y `site_marks_sheets`; por ahora solo se usan en la vista de prueba (`docs/disenos/vista-entradas-y-camaras.md`).
- **Las ven** (con los puntos ciegos): administrador, súper admin, el supervisor de ese sitio y monitoreo de la empresa, también el supervisor mientras cubre monitoreo. El guarda, el cliente y el residente, no (Isaac, 2026-12-25). Lo decide `public.site_marks_view`.
- **Las ponen, mueven y quitan**: administrador, súper admin y el supervisor de ese sitio. Lo decide `public.save_site_marks`. Quitar es `active = false`, y queda en `audit_log` quién y cuántas, sin nombres ni lugares.
- **La ubicación del sitio** la corrige quien puede guardar su ficha; al supervisor, en un sitio ya aprobado, la vista le dice que avise a la administración.
- No se guarda video, ni usuario, clave o dirección de ninguna cámara. No son datos personales.

## Foto de perfil: quién la ve (2026-12-25)
**Datos personales** (para `registro-datos-legal`): la foto de perfil de un guarda activo la ve ahora también quien está de monitoreo en su empresa, mientras el módulo Monitoreo esté encendido, para reconocerlo en una emergencia. No se recolecta nada nuevo ni se comparte fuera de la empresa. También ve las rondas de cada guarda de las últimas 24 horas: qué punto leyó, a qué hora, y si no contó, por qué (`public.site_rounds`). Son datos que ya se guardaban.

## Contorno de un sitio: quién lo ve y quién lo cambia (2026-12-26)
Lo guardan `site_outlines` y `site_outline_corners`; por ahora solo se usa en la vista de prueba (`docs/disenos/vista-contorno.md`).
- **Solo de referencia:** la llegada, el latido y las alertas siguen con el círculo del sitio.
- **Lo ven** los mismos que ven las entradas y cámaras. Lo decide `public.site_outline_view`.
- **Lo dibujan, corrigen y quitan**: administrador, súper admin y el supervisor de ese sitio. Lo decide `public.save_site_outline`. Quitar es `active = false`, y queda en `audit_log` quién y cuántas esquinas, sin lugares.
