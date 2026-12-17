#!/usr/bin/env bash
# Compara dos volcados de esquema (base REAL y STAGING). Solo lee archivos.
# Uso: ci/comparar-esquemas.sh <volcado_real.sql> <volcado_staging.sql>
# Se ignora lo que por diseño es distinto: la dirección y llave pública de cada proyecto.
set -euo pipefail
REAL_REF="${REAL_REF:-tkjgavqmiyinhnvvckvo}"
STG_REF="${STG_REF:-vculwfdymwjfekrhwiwj}"

normalizar() {
  sed -E "s/$REAL_REF/PROYECTO/g; s/$STG_REF/PROYECTO/g; s/Bearer eyJ[A-Za-z0-9_.-]+/Bearer LLAVE/g" "$1" \
    | grep -vE '^--|^\\(un)?restrict' | sed -E '/^[[:space:]]*$/d' | sort
}
normalizar "$1" > /tmp/n-real.txt
normalizar "$2" > /tmp/n-staging.txt

if diff -q /tmp/n-real.txt /tmp/n-staging.txt >/dev/null; then
  echo "Esquemas IGUALES ($(wc -l < /tmp/n-real.txt) líneas comparadas)."
else
  echo "Esquemas DISTINTOS. Diferencias (< real, > staging):"
  diff /tmp/n-real.txt /tmp/n-staging.txt | head -80
  exit 1
fi
