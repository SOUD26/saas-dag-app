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
- La app (`lib/auth/session_guard.dart`, usado en `auth_gate.dart`) pregunta al servidor con `getUser()` al abrir, al volver a la app y cada 5 min. Solo si el servidor dice que la sesión ya no existe (401/403/session_not_found) cierra la sesión LOCAL y muestra «Su clave cambió» con las llamadas de emergencia; falta de señal nunca la cierra. Turno y cola quedan guardados.
- El cuadro de cambiar clave consulta `guard_duty_for_admin` y avisa «Este guarda está en turno en …».
- Tras fusionar hay que publicar `admin-users` en la real (el CI publica funciones al fusionar; verificar con llamada sin boleto = 401).
