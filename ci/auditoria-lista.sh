#!/usr/bin/env bash
# Qué guiones corre auditoria-local o auditoria-emulador. Única dueña de la regla. Sale la lista en JSON.
#   a mano     todos; la diaria, todos menos los marcados "falla" (ci/recorridos-diarios.sh).
#   al subir   solo lo que la RAMA cambia contra app-login, no lo que trae al ponerse al día ni el primer envío entero: esos
#              guiones no son obligatorios y le quitan máquina a los chequeos de los PR (GitHub corre 20 trabajos a la vez).
#              En locales, si no cambia ningún guion pero sí una ayuda común, todos.
# Uso: GITHUB_EVENT_NAME=<evento> DIARIA=<true|false> ci/auditoria-lista.sh locales|emulador
set -euo pipefail
carpeta="${1:?falta la carpeta}"; base="${BASE:-origin/app-login}"
if [ "${DIARIA:-}" = true ]; then G=$(bash "$(dirname "$0")/recorridos-diarios.sh" "$carpeta")
elif [ "${GITHUB_EVENT_NAME:-}" != push ]; then G=$(ls auditoria/"$carpeta"/*.js)
else
  G=$(git diff --name-only --diff-filter=d "$base...HEAD" -- "auditoria/$carpeta/*.js")
  if [ -z "$G" ] && [ "$carpeta" = locales ]; then
    comun=$(git diff --name-only "$base...HEAD" -- ':(glob)auditoria/*.js' ci/sembrar-auditoria-local.sh .github/workflows/auditoria-local.yml)
    [ -z "$comun" ] || G=$(ls auditoria/locales/*.js)
  fi
fi
echo "$G" | xargs -r -n1 basename -s .js | jq -Rsc 'split("\n")[:-1]'
