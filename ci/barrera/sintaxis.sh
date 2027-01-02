#!/usr/bin/env bash
# Barrera 3: los guiones que NO corren en un PR (pruebas nocturnas, staging, publicación) al menos se pueden leer.
# Un error de escritura en uno de ellos hoy solo sale cuando corre: de noche, o al fusionar. Aquí sale en el PR.
# Revisa la sintaxis, no lo que hacen: JavaScript (node --check), bash (bash -n) y Python (compilar sin ejecutar).
# Uso: bash ci/barrera/sintaxis.sh
set -u
mal=0; n=0
while IFS= read -r f; do
  n=$((n+1))
  case "$f" in
    *.js|*.mjs|*.cjs) salida=$(node --check "$f" 2>&1) ;;
    *.sh)             salida=$(bash -n "$f" 2>&1) ;;
    *.py)             salida=$(python3 -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' "$f" 2>&1) ;;
  esac
  if [ $? -ne 0 ]; then
    echo "::error file=$f::No se puede leer (error de sintaxis): $(printf '%s' "$salida" | tr '\n' ' ' | cut -c1-300)"
    mal=1
  fi
done < <(git ls-files -- 'e2e/*' 'auditoria/*' 'maestro/*' 'ci/*' '.github/scripts/*' 'supabase/tests/*' 'supabase/local/*' \
          | grep -E '\.(js|mjs|cjs|sh|py)$')
[ "$n" -gt 0 ] || { echo "::error::No encontré ningún guion que revisar: la lista de carpetas de ci/barrera/sintaxis.sh quedó vieja."; exit 1; }
[ "$mal" = 0 ] && echo "Sintaxis OK: $n guiones de pruebas y de CI se pueden leer."
exit "$mal"
