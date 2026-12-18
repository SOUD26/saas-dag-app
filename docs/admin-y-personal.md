# Administrador, personal y súper admin

> Cuándo leer: Leer si tocas alta de personal, fichas, documentos, panel del admin o del súper admin.
> Texto movido tal cual desde `CLAUDE.md` (sin resumir). Índice: `CLAUDE.md`.

## Estado y pendientes
- Módulo 1 (autenticación y roles): terminado y probado. Cara = módulo aparte.
- Módulo 2 (sitios y personal): hecho y compilando, falta que Isaac lo pruebe en pantalla: pestaña Personal (crear usuario, cuenta activa, funciones extra, cambiar contraseña), Turnos con bitácora del guarda, selector de empresa para el súper admin.
- Fichas (2026-11-14): base de datos lista y probada (empresa + suscripción, cliente, ficha de personal, documentos con vencimiento, buckets privados `avatars`/`logos`/`documents`, bitácora de fichas y de turnos). Pruebas en `supabase/tests/modulo2_fichas_permisos.sql`.
- Formulario de alta y ficha (`lib/screens/admin/staff_form.dart`, datos en `staff_file.dart`): cuenta + foto + ficha + documentos; interruptores porta arma / conduce moto / conduce vehículo vuelven obligatoria la licencia; guardado con `staff_precheck` → cuenta → `save_staff_file` → foto. Tarjeta y lista de documentos en el Panel. Falta: subir escaneos, fichas de empresa y cliente en pantalla.
- Súper admin (`lib/screens/super/`): entra a "Panel general" con sus empresas; crea/edita empresas (datos, NIT, licencia DIGESSP, suscripción), las activa/suspende, crea administradores y usuarios con rol y abre el panel de cada empresa. Nadie se mueve de empresa ni cambia de rol desde la app (a propósito).
