#!/usr/bin/env bash
# Levanta una base Supabase NUEVA dentro de esta corrida del CI, con las migraciones del PR. Única regla de cómo se
# levanta: la usan simulacro-local y matriz-local. Nunca toca staging ni la real.
#
# Uso: JWT_EXP=<segundos> [CON_FUNCIONES=1] ci/supabase-local.sh
#   CON_FUNCIONES=1  también sirve las funciones de servidor del PR (supabase/functions), con la misma bandera de
#                    verificación de JWT con que se publican (la dice ci/publicar-funciones.sh, no se repite aquí).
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
  SOLO_LISTAR=1 bash ci/publicar-funciones.sh local | awk '/--no-verify-jwt/ {print $4}' | while read -r n; do
    printf '\n[functions.%s]\nverify_jwt = false\n' "$n" >> supabase/config.toml
    echo "Sin verificación de JWT (como al publicarla): $n"
  done
else
  fuera="$fuera,edge-runtime"
fi
# Lo que la nube ya trae y las migraciones dan por existente (primera migración, solo en este equipo).
cp supabase/local/prelude.sql supabase/migrations/20200101000000_local_prelude.sql
supabase start -x "$fuera"
echo "Supabase local listo en $(( $(date +%s) - T0 )) s"
supabase status -o env > /tmp/sb.env
