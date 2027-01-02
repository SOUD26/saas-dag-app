#!/usr/bin/env bash
# De los recorridos de una carpeta (locales o emulador), cuáles corren en la corrida diaria: todos menos los que
# ci/recorridos.txt marca "falla". Sale un nombre por línea. Uso: ci/recorridos-diarios.sh locales|emulador
set -euo pipefail
carpeta="${1:?falta la carpeta}"; lista="${RECORRIDOS_LISTA:-ci/recorridos.txt}"
for f in auditoria/"$carpeta"/*.js; do
  n="$(basename "$f" .js)"; en_lista="$n"
  # Un nombre repetido en las dos carpetas: el del teléfono se anota como "<nombre>.emulador".
  if [ "$carpeta" = emulador ] && awk -v g="$n.emulador" '!/^#/ && $3 == g { e = 1 } END { exit !e }' "$lista"; then en_lista="$n.emulador"; fi
  awk -v g="$en_lista" '!/^#/ && $1 == "falla" && $3 == g { e = 1 } END { exit e }' "$lista" && echo "$n"
done
exit 0
