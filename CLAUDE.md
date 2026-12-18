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

## Índice: qué leer según la tarea (lee SOLO lo que toques)
Todo lo que estaba en este archivo sigue existiendo, movido tal cual a `docs/`. Tabla antigua→nueva: `docs/equivalencias-claude-md.md`.
- **`docs/reglas-que-no-se-rompen.md`** — vocabulario, roles, permisos/RLS, datos personales, alertas de 3 niveles, cola del guarda. LEER SIEMPRE que toques SQL, permisos, datos o alertas.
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
