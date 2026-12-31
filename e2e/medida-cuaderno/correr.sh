#!/usr/bin/env bash
# La medida del cuaderno de punta a punta: crea su empresa, mide por internet, revisa la base y cierra lo que creó, también si algo falla.
# Uso: DB_URL=… API_URL=… ANON_KEY=… [TELEFONOS=100 NOTAS=200 CADA=5] correr.sh [cerrar]     (cerrar = solo el cierre)
# Escribe datos: SOLO una base local o el staging. Se niega con cualquier otra.
set -euo pipefail
STG_REF=vculwfdymwjfekrhwiwj
AQUI="$(cd "$(dirname "$0")" && pwd)"
case "$DB_URL" in *"$STG_REF"*|*@127.0.0.1:*|*@localhost:*) ;; *) echo "::error::La base no es la local ni el staging: no se mide."; exit 1 ;; esac
sql() { psql "$DB_URL" -XqAt -v ON_ERROR_STOP=1 "$@"; }
if [ "${1:-}" = cerrar ]; then sql -f "$AQUI/cerrar.sql"; exit; fi
case "$API_URL" in "https://$STG_REF.supabase.co"|http://127.0.0.1:*|http://localhost:*) ;; *) echo "::error::La dirección no es la local ni la del staging: no se mide."; exit 1 ;; esac
# El caso lleva las llaves de los teléfonos: se queda en una carpeta propia que se borra al terminar.
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"; sql -f "$AQUI/cerrar.sql"' EXIT
CLAVE="$(openssl rand -hex 24)"; export CLAVE API_URL ANON_KEY
sql -v telefonos="${TELEFONOS:-100}" -v clave="$CLAVE" -f "$AQUI/preparar.sql" > "$TMP/caso.json"
node "$AQUI/medir.mjs" "$TMP/caso.json" "$TMP/medida.json"
sql -v empresa="$(node -p 'JSON.parse(require("fs").readFileSync(process.argv[1])).empresa' "$TMP/caso.json")" -f "$AQUI/revisar.sql" > "$TMP/base.json"
node "$AQUI/informe.mjs" "$TMP/medida.json" "$TMP/base.json" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
