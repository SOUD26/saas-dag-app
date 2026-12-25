#!/usr/bin/env bash
# Deja lista la empresa Demo (cuentas fáciles para mirar) en el STAGING: supabase/staging/demo.sql,
# y la pone a trabajar sola: supabase/staging/demo-viva.sql.
# Necesita: psql, el staging ya enlazado (supabase/.temp/pooler-url), SUPABASE_DB_PASSWORD del staging y DEMO_PASSWORD
# (secreto STAGING_DEMO_PASSWORD). Nunca imprime la clave. Se niega si la dirección no es la del staging.
set -euo pipefail
STG_REF=vculwfdymwjfekrhwiwj
[ -n "${SUPABASE_DB_PASSWORD:-}" ] || { echo "::error::Falta SUPABASE_DB_PASSWORD del staging"; exit 1; }
[ -n "${DEMO_PASSWORD:-}" ] || { echo "::error::Falta el secreto STAGING_DEMO_PASSWORD: la empresa Demo no se creó ni cambió"; exit 1; }
STG="$(cat supabase/.temp/pooler-url)"
case "$STG" in *"$STG_REF"*) ;; *) echo "::error::La dirección no es la del staging"; exit 1 ;; esac
SALIDA="$(mktemp)"; trap 'rm -f "$SALIDA"' EXIT
if PGPASSWORD="$SUPABASE_DB_PASSWORD" PGCONNECT_TIMEOUT=30 psql "$STG" -v ON_ERROR_STOP=1 -q -v pw="$DEMO_PASSWORD" \
     -f supabase/staging/demo.sql -f supabase/staging/demo-viva.sql >"$SALIDA" 2>&1; then
  echo "::notice::Empresa Demo lista en el staging"
else
  echo "::error::No se pudo preparar la empresa Demo: $(grep -m1 ERROR "$SALIDA" | sed 's/^psql:[^ ]* //' | cut -c1-200 || true)"
  exit 1
fi
