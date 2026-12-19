# Estabilidad

> Cuándo leer: Leer si tocas la cola del guarda, tareas programadas, versión mínima, consultas con límite o apertura sin señal.
> Texto movido tal cual desde `CLAUDE.md` (sin resumir). Índice: `CLAUDE.md`.

## Estabilidad (2026-12-10)
- Cola del guarda (`guard_store.dart`): un rechazo `42501`/`P0001` (o 403 de fotos) **no se descarta**: queda retenido en la cola (`op.error`), junto con lo que depende de él, y se reintenta. Solo se aparta lo inválido (22023, 23505, 23503, 23514, 22P02). El pánico nunca se descarta (`panic_outbox.dart` igual).
- Tareas programadas: `private.cron_watch()` (cada 10 min) anota las que fallan en `app_errors` (área `cron`); el súper admin las ve en su Panel general.
- Lista de fallos (`app_errors`): las versiones de prueba (`APP_BUILD` = `dev` o `maestro`) NO escriben en ella (`isTestBuild` en `error_reporter.dart`); sus fallos quedan en el registro de la prueba. El robot Maestro corre en un emulador sin servicios de Google y llenaba la lista real con `firebase_messaging … MISSING_INSTANCEID_SERVICE` (2026-12-19). Un build de prueba nuevo debe sumarse a `isTestBuild`.
- Los tropiezos de la librería de sesión llegan por `onAuthStateChange` como error: `auth_gate.dart` los atiende (`authReturnNotice`: el regreso vencido de Google es un aviso en la pantalla de entrar, no un fallo).
- Versión mínima: para obligar a actualizar, en el MISMO PR subir `appBuildNumber` (`lib/update/update_gate.dart`) y una migración `update public.app_settings set min_build = N`. Nunca bloquea a quien tiene pánico (solo franja); cliente y condómino sí quedan bloqueados.
- Consultas: toda lista lleva `.limit(kMaxRows)`; los historiales, `kHistoryRows` pidiendo los más nuevos.
- Abrir sin señal: `AuthGate` usa primero la ficha guardada (`lib/auth/profile_cache.dart`; para el guarda basta su contexto guardado) y la confirma con el servidor después; la pantalla de error siempre lleva las llamadas de emergencia. Nunca dejar a quien tiene pánico en una pantalla sin salida. El pánico y los registros leen la ubicación con `readPlace(quiet: true)` para que Android no abra su ventana de ubicación encima.

## Consultas de Supabase: se envían en cada espera (2026-12-19)
- Una consulta de Supabase guardada en una variable NO es un `Future` normal: no sale hasta que alguien la espera y **vuelve a salir en cada espera**. `Future.wait([q])` seguido de `await q` la pide dos veces. Así estuvo el panel del administrador del 6 al 19 de diciembre: cada recarga pedía 9 consultas dos veces, la segunda vuelta una tras otra (3,8 s por recarga en vez de 1,7 s).
- Para lanzar varias consultas a la vez se usa `runOnce(...)` (`lib/util/run_once.dart`): la envía en ese momento y su resultado se lee las veces que haga falta. Prueba: `test/run_once_test.dart`.
- Antes de dar por buena una mejora de velocidad se cuentan las peticiones reales en el navegador (pestaña Red): una consulta por dato y por recarga.
