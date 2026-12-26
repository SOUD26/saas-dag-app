#!/usr/bin/env bash
# Levanta una base Supabase NUEVA dentro de esta corrida del CI, con las migraciones del PR. Única regla de cómo se
# levanta: la usan simulacro-local, matriz-local, auditoria-local y auditoria-emulador (lo vigila ci/barrera/base-local.sh).
# Nunca toca staging ni la real, y tampoco le llama: las migraciones traen escrita la dirección de la real, y aquí se cambia
# por una que no existe ANTES de aplicarlas, porque los relojes corren desde que su migración los crea.
#
# Uso: JWT_EXP=<segundos> [CON_FUNCIONES=1] ci/supabase-local.sh
#   CON_FUNCIONES=1  también sirve las funciones de servidor del PR (supabase/functions), sin la verificación de JWT de
#                    la puerta de entrada (abajo dice por qué).
# Deja las direcciones y llaves de ESTA base en /tmp/sb.env (API_URL, DB_URL, ANON_KEY, SERVICE_ROLE_KEY).
set -euo pipefail
JWT_EXP="${JWT_EXP:-3600}"
T0=$(date +%s)
# La configuración se genera aquí: no se guarda en el repositorio para no cambiar lo que ya usan los otros flujos.
supabase init >/dev/null
sed -i "s/^jwt_expiry = .*/jwt_expiry = ${JWT_EXP}/; s/^major_version = .*/major_version = 17/" supabase/config.toml
grep -nE "jwt_expiry|major_version" supabase/config.toml
fuera="studio,imgproxy,logflare,vector,mailpit,postgres-meta,supavisor"
if [ "${CON_FUNCIONES:-}" = 1 ]; then
  # La puerta de entrada local no sabe verificar las sesiones que emite el Auth local: a una sesión buena le contesta
  # 401 "Invalid JWT" antes de llegar a la función (visto en matriz-local, 2026-12-24). Con eso ninguna regla de permisos
  # de la función se probaba. Aquí se apaga para todas: cada función valida la sesión por sí misma (admin-users con
  # auth.getUser), y eso es lo que se ataca. Lo que NO se prueba aquí es esa puerta de la nube; la bandera con que se
  # publica cada función la sigue diciendo ci/publicar-funciones.sh.
  for d in supabase/functions/*/; do
    [ -f "${d}index.ts" ] || continue
    printf '\n[functions.%s]\nverify_jwt = false\n' "$(basename "$d")" >> supabase/config.toml
  done
else
  fuera="$fuera,edge-runtime"
fi
# Las migraciones se cambian solo mientras se levanta la base; al salir quedan como estaban, también si algo falla.
guardadas="$(mktemp -d)"; cp -a supabase/migrations "$guardadas/"
trap 'rm -rf supabase/migrations && mv "$guardadas/migrations" supabase/migrations && rmdir "$guardadas"' EXIT
sed -i -E 's#[a-z0-9]{20}\.supabase\.(co|in)#base-de-prueba.invalid#g' supabase/migrations/*.sql
# Lo que la nube ya trae y las migraciones dan por existente (primera migración, solo en este equipo).
cp supabase/local/prelude.sql supabase/migrations/20200101000000_local_prelude.sql
supabase start -x "$fuera"
echo "Supabase local listo en $(( $(date +%s) - T0 )) s"
supabase status -o env > /tmp/sb.env
# Se comprueba en la base ya levantada, no en los archivos. Si algo apunta a la nube, se apaga y sale en rojo.
DB_URL="$(sed -n 's/^DB_URL="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' /tmp/sb.env)"
psql "$DB_URL" -X -q -v ON_ERROR_STOP=1 -v permitida= -f "$(dirname "$0")/sin-direccion-ajena.sql" \
  || { supabase stop --no-backup >/dev/null; echo "::error::La base de prueba apunta a una base de la nube (arriba dice qué función o reloj). Se apagó."; exit 1; }
