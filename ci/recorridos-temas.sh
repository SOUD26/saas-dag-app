#!/usr/bin/env bash
# Qué temas toca un cambio. Única dueña de la regla. Entra la lista de archivos (uno por línea); sale "turnos alertas panico",
# una parte o nada. Ante la duda, los tres: saltarse un recorrido es peor que correr uno de más.
set -euo pipefail
turnos=; alertas=; panico=
todos() { turnos=1; alertas=1; panico=1; }
while IFS= read -r f; do
  case "$f" in
    ''|docs/*|*.md|test/*|supabase/tests/*|lib/condominio/*) ;;
    lib/panic/*|android/*) panico=1 ;;
    lib/alerts/*|lib/errors/*) alertas=1 ;;
    lib/push/*) alertas=1; panico=1 ;;
    auditoria/locales/*.js)
      t="$(awk -v g="$(basename "$f" .js)" '!/^#/ && $3 == g { print $2 }' "$(dirname "$0")/recorridos.txt")"
      case "$t" in turnos) turnos=1 ;; alertas) alertas=1 ;; panico) panico=1 ;; esac ;;
    lib/*|supabase/*|auditoria/*.js|e2e/api.js|e2e/ui.js|pubspec.*|ci/recorridos*|ci/supabase-local.sh|ci/sembrar-*local.sh|.github/workflows/recorridos.yml) todos ;;
  esac
done
echo ${turnos:+turnos} ${alertas:+alertas} ${panico:+panico}
