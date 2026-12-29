#!/usr/bin/env bash
# Qué temas toca un cambio. Única dueña de la regla. Entra la lista de archivos (uno por línea); sale "turnos alertas panico",
# una parte o nada. Todo archivo que no esté nombrado abajo toca los tres: saltarse un recorrido es peor que correr uno de más.
# Prueba: ci/recorridos-prueba.sh.
set -euo pipefail
turnos=; alertas=; panico=
todos() { turnos=1; alertas=1; panico=1; }
while IFS= read -r f; do
  case "$f" in
    '') ;;
    ci/recorridos*|ci/supabase-local.sh|ci/sembrar-*local.sh|.github/workflows/recorridos.yml) todos ;;
    e2e/api.js|e2e/ui.js|e2e/candado-auditoria.js|e2e/package.json|e2e/package-lock.json) todos ;;
    # Lo que ningún recorrido de este flujo usa: documentos, otras pruebas, Condominios y el resto del CI.
    docs/*|*.md|test/*|supabase/tests/*|lib/condominio/*|android/app/src/test/*|maestro/*|e2e/*|auditoria/emulador/*|ci/*|.github/*) ;;
    lib/panic/*|android/*) panico=1 ;;
    auditoria/locales/*.js)
      t="$(awk -v g="$(basename "$f" .js)" '!/^#/ && $3 == g { print $2; exit }' "$(dirname "$0")/recorridos.txt")"
      case "$t" in turnos) turnos=1 ;; alertas) alertas=1 ;; panico) panico=1 ;; *) ;; esac ;;
    *) todos ;;
  esac
done
echo ${turnos:+turnos} ${alertas:+alertas} ${panico:+panico}
