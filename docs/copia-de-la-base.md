# Copia completa de la base real

Para tener de dónde volver si un cambio grande sale mal (la limpieza de la base). Los guiones están en `ci/copia-base/` y el flujo en `.github/workflows/copia-base.yml`.

## Qué trae y qué no
| Trae | De dónde sale |
|---|---|
| Tablas, datos, funciones, permisos, políticas y disparadores de `public`, `private` y `supabase_migrations`; las cuentas (`auth`) y las fichas de las fotos (`storage`) | `base.dump` |
| Las tablas con aviso en vivo (`supabase_realtime`) y los disparadores de evento nuestros | `aparte.sql` |
| Los relojes, y cuáles estaban encendidos | `relojes.sql`, `encender.sql` |
| Roles (sin claves), extensiones y ajustes de la base y de cada rol, para consultar | `roles.sql`, `extensiones.csv`, `ajustes.csv` |

**No trae**, y hay que saberlo antes de necesitarla:
- Los archivos de las fotos y documentos.
- Los secretos: el de vault (`cron_watch_url`), los de las funciones de servidor y los de GitHub. En un proyecto nuevo se ponen a mano.
- La configuración de entrada de Supabase (duración del permiso, SMS, correos): vive en su panel.
- El código de las funciones de servidor: está en este repositorio.
- El historial de corridas de los relojes.

## Sacarla
1. **Antes de la primera copia de verdad, Isaac guarda la clave por su cuenta**, fuera del proyecto y fuera del Drive donde irá la copia (su gestor de contraseñas). Está en la carpeta privada del proyecto, no en este repositorio ni en el chat. Sin la clave, la copia no se abre; quien tenga las dos cosas, la lee.
2. Un cambio de la primera línea de `ci/copia-base-lanzar.txt`, fusionado en `app-login`:
   - `ensayo`: hace todo el camino con un archivo de mentira, sin conectarse a la real. Va primero.
   - `real`: saca la copia. No fusionarlo a la vez que un PR con migración: la copia toma candados de lectura y la migración esperaría.
3. El trabajo `copiar` termina y deja en su registro la huella del archivo y el enlace, cifrado. El archivo cifrado queda 30 minutos en una carpeta privada de staging; el trabajo `borrar` la quita. Si alguien cancela `borrar`, el enlace vence igual y la corrida siguiente limpia lo que quedó.
4. Recogerla. El registro que da GitHub trae la fecha al inicio de cada línea; se le quita:
   `sed -E 's/^[0-9TZ:.-]+ //' registro | tr -d '\r' | sed -n '/^-----BEGIN AGE/,/^-----END AGE/p' | age -d -i clave.txt` da el enlace. Se baja y se compara con `sha256`.
5. Comprobar que se recupera, siempre: `mkdir copia && age -d -i clave.txt copia.age | tar -xC copia && ci/copia-base/probar.sh copia`. La recupera en un contenedor sin red y la compara. Sin "Recuperada igual" no hay copia.
6. El archivo `.age`, así cifrado, va al Drive que indicó Isaac. Nada sin cifrar sale de la computadora donde se comprobó.

## Volver atrás
Lo escrito después de la copia se pierde (turnos, alertas, visitas), así que solo con el sí de Isaac.

- **Una parte** (unas tablas o unas funciones, lo más probable): se recupera la copia en un contenedor con `probar.sh` (`DEJAR=nombre` lo conserva), se saca de ahí lo que falta y entra a la real como una migración revisada.
- **Toda la base sobre la real**: todavía no hay guion aprobado, y **no se hace a mano**: borrar y reponer los esquemas quita permisos de fábrica de Supabase que después no se pueden volver a poner. Va en su propio PR.
