# Estabilidad

> Cuándo leer: Leer si tocas la cola del guarda, tareas programadas, versión mínima, consultas con límite o apertura sin señal.
> Texto movido tal cual desde `CLAUDE.md` (sin resumir). Índice: `CLAUDE.md`.

## Estabilidad (2026-12-10)
- Cola del guarda (`guard_store.dart`): un rechazo `42501`/`P0001` (o 403 de fotos) **no se descarta**: queda retenido en la cola (`op.error`), junto con lo que depende de él, y se reintenta. Solo se aparta lo inválido (22023, 23505, 23503, 23514, 22P02). El pánico nunca se descarta (`panic_outbox.dart` igual).
- Tareas programadas: `private.cron_watch()` anota las que fallan o se quedan paradas en `app_errors` (área `cron`); el súper admin las ve en su Panel general. Detalle abajo, en "Relojes: historial y vigilante externo".
- Lista de fallos (`app_errors`): las versiones de prueba (`APP_BUILD` = `dev` o `maestro`) NO escriben en ella (`isTestBuild` en `error_reporter.dart`); sus fallos quedan en el registro de la prueba. El robot Maestro corre en un emulador sin servicios de Google y llenaba la lista real con `firebase_messaging … MISSING_INSTANCEID_SERVICE` (2026-12-19). Un build de prueba nuevo debe sumarse a `isTestBuild`.
- Los tropiezos de la librería de sesión llegan por `onAuthStateChange` como error: `auth_gate.dart` los atiende (`authReturnNotice`: el regreso vencido de Google es un aviso en la pantalla de entrar, no un fallo).
- Versión mínima: para obligar a actualizar, en el MISMO PR subir `appBuildNumber` (`lib/update/update_gate.dart`) y una migración `update public.app_settings set min_build = N`. Nunca bloquea a quien tiene pánico (solo franja); cliente y condómino sí quedan bloqueados.
- Consultas: toda lista lleva `.limit(kMaxRows)`; los historiales, `kHistoryRows` pidiendo los más nuevos.
- Abrir sin señal: `AuthGate` usa primero la ficha guardada (`lib/auth/profile_cache.dart`; para el guarda basta su contexto guardado) y la confirma con el servidor después; la pantalla de error siempre lleva las llamadas de emergencia. Nunca dejar a quien tiene pánico en una pantalla sin salida. El pánico y los registros leen la ubicación con `readPlace(quiet: true)` para que Android no abra su ventana de ubicación encima.

## Consultas de Supabase: se envían en cada espera (2026-12-19)
- Una consulta de Supabase guardada en una variable NO es un `Future` normal: no sale hasta que alguien la espera y **vuelve a salir en cada espera**. `Future.wait([q])` seguido de `await q` la pide dos veces. Así estuvo el panel del administrador del 6 al 19 de diciembre: cada recarga pedía 9 consultas dos veces, la segunda vuelta una tras otra (3,8 s por recarga en vez de 1,7 s).
- Para lanzar varias consultas a la vez se usa `runOnce(...)` (`lib/util/run_once.dart`): la envía en ese momento y su resultado se lee las veces que haga falta. Prueba: `test/run_once_test.dart`.
- Antes de dar por buena una mejora de velocidad se cuentan las peticiones reales en el navegador (pestaña Red): una consulta por dato y por recarga.

## Relojes: historial y vigilante externo (2026-12-21)
- **Historial (`cron.job_run_details`):** la regla de qué se conserva vive en `private.cron_history_cut()`: lo que salió bien, 3 días; los fallos, 30 días. `private.cron_history_cleanup()` la aplica a diario (reloj `cron-history-cleanup`, 02:23 de Guatemala). La tabla es de Supabase: no se le puede crear índice ni cambiar columnas; sí borrar y vaciar.
- **El vigilante no lee por fecha.** `private.cron_watch()` (reloj `cron-watch`, cada 56 s) deja una marca en `private.cron_watch_marks` (hora y último número de corrida) y lee solo las corridas posteriores a la marca, por la llave primaria. Quien necesite "lo que pasó en los últimos N minutos" usa `private.cron_problems()`; no escribir otra consulta por `start_time`.
- **Qué es un problema** (`private.cron_problems()`): una corrida fallida, o un reloj activo de cada minuto o menos que lleva 2 min sin arrancar (se compara por comando: reprogramar un reloj con el mismo comando no lo hace ver parado). Un reloj nuevo de cada minuto con comando nuevo puede salir "parado" una vez si el vigilante corre antes de su primera corrida.
- **Vigilante externo ("hombre muerto"):** en cada corrida `cron_watch` manda una señal a la dirección guardada en Vault (`cron_watch_url`): POST a la dirección = todo bien; POST a `<dirección>/fail` = hay un problema de los últimos 2 min (convención de healthchecks.io). Si la base, pg_cron o pg_net se caen, la señal deja de llegar y el servicio externo avisa al teléfono. La revisión del servicio se configura con periodo 1 min y gracia 1 min.
- **La dirección es un secreto** y este repo es público: nunca va en una migración. La pone el CI con `private.cron_watch_set_url()` desde los secretos de GitHub `CRON_WATCH_URL` (base real, job `migrate` de `build.yml`) y `STAGING_CRON_WATCH_URL` (staging, opcional). Sin dirección, `cron_watch` lo recuerda una vez al día en `app_errors`.
- **Staging:** conviene dejar su revisión en pausa en el servicio externo salvo durante una prueba; un simulacro puede saturar el staging y dispararía avisos. La copia anonimizada no trae las marcas de la real (`ci/anonimizar.sql`).
- **Probar que avisa:** workflow `vigilante-prueba` (a mano): apaga todos los relojes del staging 3 minutos y los vuelve a encender. Debe llegar el aviso de caída y luego el de recuperación.
- El reloj `alert-ladder-shadow` se apagó (nadie leía su tabla). `private.alert_ladder_tick()` y `alert_ladder_shadow` siguen existiendo hasta el PR de limpieza de código muerto (H-52).
