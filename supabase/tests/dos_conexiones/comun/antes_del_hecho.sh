#!/usr/bin/env bash
# Escribe, tal como están en las migraciones, las funciones que se pidan en su última versión anterior a 20261224213700_que_hecho_es_una_alerta.sql.
# Así la prueba compara con lo que había de verdad y no con una copia escrita a mano. Se corre desde la raíz del repositorio.
# Uso: antes_del_hecho.sh private.alert_kind private.alert_once …
set -euo pipefail
for f in "$@"; do
  m=""
  for x in supabase/migrations/*.sql; do
    case "$x" in *_que_hecho_es_una_alerta.sql) break;; esac
    if grep -qiE "^ *create (or replace )?function ${f/./\\.}\(" "$x"; then m="$x"; fi
  done
  [ -n "$m" ] || { echo "No encontré $f en las migraciones de antes" >&2; exit 1; }
  # Desde "create function" hasta la segunda marca de dólares; si la función sale dos veces en el archivo, vale la última.
  awk -v f="$f" '
    !dentro && index(tolower($0), "function " f "(") && tolower($0) ~ /^ *create / { dentro = 1; marcas = 0; t = "" }
    dentro { l = $0; if (t == "") sub(/^ *[Cc][Rr][Ee][Aa][Tt][Ee] +([Oo][Rr] +[Rr][Ee][Pp][Ll][Aa][Cc][Ee] +)?/, "create or replace ", l); t = t l "\n"
      marcas += gsub(/\$[a-z_]*\$/, "", l); if (marcas >= 2) { dentro = 0; sub(/;?[ ]*\n$/, ";\n", t); ultima = t } }
    END { printf "%s", ultima }' "$m"
done
