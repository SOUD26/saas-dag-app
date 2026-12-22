# CI, entorno y datos de prueba

> Cuándo leer: Leer al correr Flutter/analizador en el entorno, depurar el CI, o desplegar funciones de servidor.
> Texto movido tal cual desde `CLAUDE.md` (sin resumir). Índice: `CLAUDE.md`.

## Cómo trabajar (detalle de entorno)
- Flutter 3.50.1 se puede instalar en el entorno de trabajo (descarga desde storage.googleapis.com) para correr `flutter analyze` y `flutter test` ahí; compilar el APK y la web sigue siendo cosa del CI. Desde el entorno no se ve la app funcionando ni se llega a Supabase.
- Si Flutter no se puede instalar, compilar vía GitHub Actions y leer el resultado con `gh run list --branch <rama>` y `gh run view <id> --log | grep "error •"`.
- Mapa de pantallas (qué hace cada una y qué datos usa): `docs/mapa-de-pantallas.md`. Si se cambia una pantalla, se actualiza su fila en el mismo PR.

## Cómo trabajar (CI, consultas y datos demo)
- El CI usa bash con `pipefail`; el registro completo de cada build queda en la rama `ci-logs` (`git fetch origin ci-logs`, `git show FETCH_HEAD:logs/04-build-apk.txt`). Un plugin nativo nuevo puede romper solo el APK: reglas de R8 en `android/app/proguard-rules.pro` (las regenera `ci/patch_android.py`).
- Desde la terminal no se llega a `*.supabase.co`: probar almacenamiento por SQL (insertar en `storage.objects` como cada rol).
- **Datos demo BORRADOS (2026-11-28, pedido de Isaac):** se eliminó la empresa "Seguridad Demo" con sus 14 usuarios (admin@dag.test, supervisor@dag.test, guardas, cuentas Gmail de prueba), sitios, turnos, visitas, alertas, bitácora y archivos. Solo queda el súper admin `dagcostarica@gmail.com`; Isaac crea todo desde cero. Ya no existen los usuarios de prueba que citan los planes viejos. Archivos sin dueño: Edge Function `storage-orphans` (`private.storage_orphans_tick()`, falta programarla a diario).

## Núcleo nuevo de alertas: funciones de servidor
- **Funciones de servidor (2026-12-17):** al fusionar a `app-login`, el job `migrate` publica en la base REAL solo las carpetas de `supabase/functions/` que cambiaron en ese push (ANTES de aplicar las migraciones, y después de que el staging las publicó todas; **regla desde 2026-12-21: una función nueva tiene que funcionar también con la base de antes**, porque si un paso posterior falla queda función nueva con base vieja, nunca al revés. Motivo: el pánico viaja por `send-push`; con base nueva y función vieja llegaría sin sirena). `gate-link` y `resident-invite` van sin verificación de JWT; el resto con ella. Antes se hacía a mano y se olvidaba. Si una función nueva necesita otra bandera, agregarla al `case` de `build.yml` y de `staging.yml`.

## Auditoría de Gemini (workflow `revision-gemini`)
- **Opcional y solo a mano (2026-12-18, Isaac):** ya no corre sola en cada PR. Aportó poco (PR 61: 3 de 4 hallazgos falsos) y frenaba PR cuando Google fallaba. Para usarla: Actions > revision-gemini > Run workflow con el número del PR. Gemini solo audita, nunca escribe. No es chequeo requerido (los rulesets exigen solo `build`).

## Prueba de coherencia entre roles (2026-12-19)
- `supabase/tests/coherencia_roles.sql` arma datos como los de Seguridad Guatemala (sin turnos programados, puesto de 24 h con cupo 2, guarda fantasma de hace días, alertas viejas, notas del admin, empresa en 12 h) y compara lo que ve cada rol (guarda, supervisor, admin, monitoreo, cliente, condómino) con la verdad de la base: quién tiene el puesto (tarjeta = tablero = teléfono = reloj de alarmas), alertas abiertas y números por rol, cuaderno del guarda, lo que ve el cliente y la hora de los textos del servidor.
- Línea `PENDIENTE (ref)` = falla real ya conocida (`pg_temp.pend`): no rompe el chequeo y se cuenta en el resumen de `correr_todo.sh`. El PR que la arregla verá esa línea pasar a `FALLA: ya funciona…` y debe cambiar `pend(...)` por `t(...)`, para que quede vigilada.
- Si un PR cambia quién ve qué, agrega aquí su caso con datos "viejos" (no en una empresa limpia).

## Pruebas que escriben datos: SOLO en el staging (Isaac, 2026-12-19)
- Motivo: dos simulacros a la vez saturaron la base real; un pánico real en ese momento habría recibido error.
- `simulacro`, `maestro-guarda`, `rondas-zona` y `matriz-roles` corren contra el staging (`vculwfdymwjfekrhwiwj`). `e2e/api.js` se niega a arrancar si la dirección es la de la real. La web del simulacro y el APK de Maestro se compilan con `--dart-define=SUPABASE_URL/SUPABASE_KEY` del staging; `rondas-zona` usa https://saas-dag-staging.pages.dev.
- Antes de cada corrida, `ci/sembrar-e2e-staging.sh` corre `supabase/staging/seed-e2e.sql`: devuelve a la empresa "PRUEBA Claude (borrar)" (mismos ids que en la real, vienen en la copia anonimizada) sus nombres, código `AB3F3C` y correos de prueba, con la clave `STAGING_TEST_PASSWORD`. Si el staging no tiene esa empresa, falla con mensaje: relanzar `staging-datos` (que también corre ese archivo al cargar la copia).
- **Cuándo corren (Isaac, 2026-12-22):** `simulacro` ya no corre en los PR y `maestro-guarda` solo si cambia `maestro/`; los dos quedan de noche (01:00 y 02:00 de Guatemala). Frenaban los PR en la fila y no veían la migración del PR. `matriz-roles` sigue en los PR que tocan migraciones o funciones. GitHub dispara lo nocturno desde la rama por defecto del repo, que hoy es `app-login`: sí corren, a veces con horas de atraso (el 22 dic salieron a las 14:44Z y 15:36Z, en plena mañana).
- Las pruebas de Kotlin (`android/app/src/test`) corren en cada PR dentro de `build`, que es exigido.
- Los hilos tampoco corren estos scripts desde su contenedor: solo el CI, en la fila `ci/fila-e2e.sh`.
- La fila `ci/fila-e2e.sh` incluye también `matriz-roles` (desde 2026-12-21): corría encima del simulacro y ahogaba el staging (plan Free). Todo flujo nuevo que escriba o ataque el staging debe esperar en esa fila y sumar su nombre a `NOMBRES`.
- `supabase/tests/una_regla_un_dueno.sql` (réplica de `pruebas-sql`) vigila las reglas con función dueña: titular del puesto, cola de avisos (`push_enqueue`) y título "Sin señales". Si falla, el PR copió la regla: llame a la dueña. Las listas de deuda conocida se achican, no crecen.
- En la real queda solo el job `revision-real` de `build.yml`, de solo lectura, tras publicar: la web servida es la del commit, el acceso responde y el enlace del APK vive. No entra con ninguna cuenta.
- En staging el permiso de entrada dura 5 min: `e2e/api.js` vuelve a entrar antes de que venza.
- En cada PR el chequeo `build` compila también la web y el APK release (sin firma propia, sin publicar): una rotura de Android sale roja en el PR y no al fusionar (2026-12-20).
- Compilar Android: `build` y `build-staging` guardan la caché de Gradle (`actions/cache` en ~/.gradle; sin cambiar el Java del runner: con setup-java 17 falló el lint). Sin ella, Maven Central respondía 429 y el APK fallaba (2026-12-19 20:58Z).

## Relojes del staging: solo durante una prueba (2026-12-22)
- **Por qué:** el staging es el plan gratis: 0,5 GB de memoria y disco de 5 MB/s, con un cupo para los picos que, si se agota, deja solo esa velocidad ([límites](https://supabase.com/docs/guides/platform/compute-and-disk)). Los relojes (pg_cron) eran el mayor trabajo de la base, día y noche, sin que nadie probara. El 22 dic, tras varias pruebas largas seguidas, el **disco** quedó ahogado: un cálculo en memoria tardaba 0,1 s y el mismo pasando por disco, de 14 a 28 s. La publicación se cayó dos veces. Para saber si es disco o CPU: sección 8 de `staging-diagnostico`.
- **Regla (dueña: `ci/staging-relojes.sql`, se usa por `ci/staging-relojes.sh`):** en reposo solo quedan prendidos los diarios. Cada prueba los prende tras su turno en la fila y los apaga al final, aunque falle o se cancele. `staging.yml` repone lo pedido antes y después de migrar (`igual`), porque una migración vuelve a crear relojes prendidos. **Se apaga solo:** el reloj `staging-relojes` (cada hora, solo existe en staging) repone lo pedido y apaga lo que lleve más de 5 h prendido, aunque la corrida haya muerto o el apagado haya fallado.
- La fila (`ci/fila-e2e.sh`) termina en error a los 170 min (antes dejaba pasar) y tiene que verse libre dos veces seguidas: dos corridas nacidas en el mismo segundo no se veían y una le apagó los relojes a la otra.
- `matriz-roles` corre con los relojes apagados (no los necesita) y con tope de 25 min.
- `cron-watch` solo se prende en `vigilante-prueba`; así el staging no manda avisos de caída al teléfono por estar en reposo.
- **Si un flujo nuevo prueba algo contra staging y espera que nazca, suba o se repita una alerta:** debe llamar a `ci/staging-relojes.sh prender` y luego `apagar`. Para mirar el staging a mano con los relojes andando no hay botón: use `simulacro-local` o `auditoria-local`.
- La real no se toca: el guion se niega si la dirección no es la del staging. Prueba: `ci/staging-relojes-prueba.sh` (en `pruebas-sql`).

## Auditoría en staging (2026-12-20)
- Flujo `auditoria-staging`: un guion en `auditoria/guiones/<nombre>.js` subido a una rama `claude/**` corre en el CI contra staging, por la fila, solo con cuentas de las empresas permitidas (copia de Seguridad Guatemala y "STAGING Seguridad (prueba)"), en modo lectura salvo `// modo: simular`. Devuelve informe y capturas como archivo `auditoria-resultados`. Ayudas: `auditoria/lib.js`. Las barandas viven en `e2e/candado-auditoria.js` y las aplican `e2e/api.js` y `e2e/ui.js` por dentro (no se saltan con otras ayudas): lista cerrada de cuentas; en modo lectura solo pasan GET, entrar/renovar y las funciones STABLE/IMMUTABLE del staging (Postgres no las deja escribir; el flujo calcula la lista); se cortan tablas, subidas, funciones Edge y funciones VOLATILE, y cada corte sale en el informe. Son barandas contra descuidos, no contra mala intención: el guion es un programa con la clave de staging, por eso la clave se cambia tras cada auditoría. Pasos para auditores: /mnt/project-files/auditoria-2026-12-20/COMO-SIMULAR-EN-STAGING.md.

## Simulacro en base local desechable (2026-12-21)
- Flujo `simulacro-local`: cada corrida levanta su propia base con `supabase start` dentro del CI (≈100 s), aplica las migraciones del PR, siembra la empresa "PRUEBA Claude (borrar)" desde cero (`supabase/local/seed-e2e-local.sql` + `ci/sembrar-e2e-local.sh`, mismos ids y correos que usa `e2e/`) y corre `e2e/simulacro.js` contra una web compilada para esa base. No usa staging ni la fila: varias corridas a la vez. Se corre con permiso de entrada de 1 h y de 5 min (matriz).
- Es chequeo EXIGIDO para fusionar a `app-login` (ruleset `proteger-app-login`: `local (permiso 300 s)` y `local (permiso 3600 s)`, junto a `build` y `candado-condominio`) y corre en todo PR, sin filtro de rutas. El simulacro de staging no se exige (Isaac, 2026-12-21) ni corre en los PR (2026-12-22).
- `supabase/local/prelude.sql` = lo que la nube trae y las migraciones dan por existente (`rls_auto_enable`); el CI lo copia como primera migración solo en su equipo. La config de Supabase se genera con `supabase init` en el CI (no está en el repo).
- NO cubre: funciones de servidor (`send-push`…), push al teléfono, SMS, ni la lentitud con datos reales. El paso 8 del simulacro (pánico sube al administrador) sí corre aquí desde 2026-12-21: la subida la hace la base. El turno sin llegada lo carga el propio simulacro cuando las tres páginas ya escuchan (paso 0); `setup.js` solo limpia.
- Si la siembra cambia, comparar con lo que espera el simulacro: una alerta de más en el Sitio B (p. ej. "Sitio sin números de emergencia" o "Supervisor sin actividad") rompe el paso 4. Por eso la siembra pone números de emergencia y actividad previa del supervisor.
- Medidor de solo lectura de staging: `ci/staging-diagnostico.sql` + flujo `staging-diagnostico` (transacción `read only`).

## Staging inalcanzable no frena la publicación (2026-12-21, "cambio 2")
- `build.yml` corre primero `staging-sonda`: 3 intentos de conectar al staging (`select 1`). Si contesta, todo igual que antes (staging primero, luego la real). Si NO contesta, se salta el job `staging`, la real se migra igual y el resumen del run muestra "Staging inalcanzable: NO probado en staging".
- Si el staging contesta y rechaza una migración, `staging` falla y la real NO se toca (esa protección sigue).
- Faltan llaves STAGING_* = error de configuración, frena (no se confunde con staging caído).
- Al volver el staging, la siguiente publicación le aplica todo lo pendiente. `comparar-esquemas` y `build-staging` solo corren si el staging se aplicó.
