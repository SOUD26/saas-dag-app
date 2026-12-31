#!/usr/bin/env bash
# Corre correr.sh contra el staging. La dirección de la base se pide en una carpeta propia y se borra. Los mismos argumentos que correr.sh.
set -euo pipefail
: "${STG_REF:?}" "${SUPABASE_ACCESS_TOKEN:?}" "${SUPABASE_DB_PASSWORD:?}"
AQUI="$(cd "$(dirname "$0")" && pwd)"; ENLACE="$(mktemp -d)"; trap 'rm -rf "$ENLACE"' EXIT
cd "$ENLACE"
supabase link --project-ref "$STG_REF" --password "$SUPABASE_DB_PASSWORD" >/dev/null 2>&1 || { echo "::error::El staging no respondió: no se midió nada."; exit 1; }
DB_URL="$(cat supabase/.temp/pooler-url)"; export DB_URL PGPASSWORD="$SUPABASE_DB_PASSWORD" PGCONNECT_TIMEOUT=30
cd - >/dev/null
bash "$AQUI/correr.sh" "$@"
