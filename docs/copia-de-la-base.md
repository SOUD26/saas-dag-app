# Copia completa de la base real y cómo volver atrás

Para deshacer un cambio grande (la limpieza de la base). Los guiones están en `ci/copia-base/` y el flujo en `.github/workflows/copia-base.yml`.

## Qué trae y qué no
| Trae | De dónde sale |
|---|---|
| Tablas, datos, funciones, permisos, políticas y disparadores de `public`, `private` y `supabase_migrations`; las cuentas (`auth`) y las fichas de las fotos (`storage`) | `base.dump` |
| Las tablas con aviso en vivo (`supabase_realtime`) y los disparadores de evento nuestros | `aparte.sql` |
| Los relojes, y cuáles estaban encendidos | `relojes.sql`, `encender.sql` |
| Roles (sin claves), extensiones y ajustes de la base y de cada rol, para consultar | `roles.sql`, `extensiones.csv`, `ajustes.csv` |

**No trae**, y hay que saberlo antes de necesitarla:
- Los archivos de las fotos y documentos. Volver atrás no los borra ni los repone.
- Los secretos: el de vault (`cron_watch_url`), los de las funciones de servidor y los de GitHub. Volver atrás no los toca. En un proyecto nuevo habría que ponerlos a mano.
- La configuración de entrada de Supabase (duración del permiso, SMS, correos): vive en su panel.
- El código de las funciones de servidor: está en este repositorio.
- El historial de corridas de los relojes.

## Sacarla
1. **Antes de la primera copia de verdad, Isaac guarda la clave por su cuenta**, fuera del proyecto y fuera del Drive donde irá la copia (su gestor de contraseñas). Está en la carpeta privada del proyecto, no en este repositorio ni en el chat. Sin la clave, la copia no se abre; quien tenga las dos cosas, la lee.
2. Un cambio de la primera línea de `ci/copia-base-lanzar.txt`, fusionado en `app-login`:
   - `ensayo`: hace todo el camino con un archivo de mentira, sin conectarse a la real. Va primero.
   - `real`: saca la copia. No fusionarlo a la vez que un PR con migración: la copia toma candados de lectura y la migración esperaría.
3. El trabajo `copiar` termina y deja en su registro la huella del archivo y el enlace, cifrado. El archivo cifrado queda 30 minutos en una carpeta privada de staging; el trabajo `borrar` la quita. Si alguien cancela `borrar`, el enlace vence igual y la corrida siguiente limpia lo que quedó.
4. Recogerla: `sed -n '/BEGIN/,/END/p' registro | age -d -i clave.txt` da el enlace. Se baja y se compara con `sha256`.
5. Comprobar que se recupera, siempre: `mkdir copia && age -d -i clave.txt copia.age | tar -xC copia && ci/copia-base/probar.sh copia`. La recupera en un contenedor sin red y la compara. Sin "Recuperada igual" no hay copia.

## Volver atrás en la real
**Se pierde todo lo escrito después de la copia** (turnos, alertas, visitas). Solo con el sí de Isaac. Ensayado contra una base con datos y cambios encima, y también cuando falla a la mitad: queda como estaba.

Hace falta una computadora con Docker, la copia, la clave de la copia y la contraseña de la base (Supabase, Settings, Database; si no se tiene, ahí se cambia, y se cambia también el secreto de GitHub).

1. Nadie fusiona nada hasta terminar. Se saca otra copia, la de ahora, por si hay que arrepentirse.
2. Se deshacen en `app-login` los PR posteriores a la copia, sin publicar todavía. Si no, la siguiente publicación vuelve a aplicar esas migraciones.
3. Se abre la copia y se comprueba (paso 5 de arriba).
4. Se vuelve. `DIRECCION` es la de "Session pooler" que da Supabase en Connect, sin la contraseña:
   ```
   docker run --rm -e PGURL="DIRECCION" -e PGPASSWORD -e CONFIRMO=tkjgavqmiyinhnvvckvo \
     -v "$PWD/ci/copia-base:/guion:ro" -v "$PWD/copia:/copia:ro" postgres:17 bash /guion/volver.sh /copia
   ```
   Va todo en una sola transacción: o queda igual a la copia ("Volvió igual a la copia") o no cambia nada.
5. Se publica `app-login` ya deshecho, para que la app y las funciones de servidor sean las de esa base.
6. Se entra como administrador, supervisor y guarda, y se mira que una alerta de prueba suene.

Las cuentas creadas después de la copia siguen pudiendo entrar, pero sin ficha: se vuelven a crear.
