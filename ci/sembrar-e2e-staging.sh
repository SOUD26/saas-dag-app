#!/usr/bin/env bash
# Deja lista la empresa de prueba en el STAGING antes de una prueba de punta a punta (supabase/staging/seed-e2e.sql).
# Necesita: supabase CLI y psql; SUPABASE_ACCESS_TOKEN y SUPABASE_DB_PASSWORD del staging; E2E_PASSWORD.
# Se niega si la dirección no es la del staging: nunca escribe en la real.
set -euo pipefail
STG_REF=vculwfdymwjfekrhwiwj
for v in SUPABASE_ACCESS_TOKEN SUPABASE_DB_PASSWORD E2E_PASSWORD; do
  [ -n "${!v:-}" ] || { echo "::error::Falta $v (secretos STAGING_*)"; exit 1; }
done
supabase link --project-ref "$STG_REF" --password "$SUPABASE_DB_PASSWORD" >/dev/null
STG="$(cat supabase/.temp/pooler-url)"
case "$STG" in *"$STG_REF"*) ;; *) echo "::error::La dirección no es la del staging"; exit 1 ;; esac
T0=$(date +%s)
if PGPASSWORD="$SUPABASE_DB_PASSWORD" psql "$STG" -v ON_ERROR_STOP=1 -q -v pw="$E2E_PASSWORD" -f supabase/staging/seed-e2e.sql >/tmp/seed-e2e.txt 2>&1; then
  grep -E 'NOTICE' /tmp/seed-e2e.txt | sed 's/^psql:[^ ]* //' || true
else
  CODIGO=$?
  # Sin línea ERROR (conexión cortada, tiempo agotado) el aviso salía vacío (2026-12-21): se dice cuánto tardó y qué dijo psql.
  MSG="$(grep -m1 ERROR /tmp/seed-e2e.txt | sed 's/^psql:[^ ]* //' | cut -c1-200 || true)"
  [ -n "$MSG" ] || MSG="psql terminó con código ${CODIGO} sin línea ERROR tras $(( $(date +%s) - T0 )) s; última salida: $(tail -n 3 /tmp/seed-e2e.txt | tr '\n' ' ' | cut -c1-300)"
  echo "::error::No se pudo preparar la empresa de prueba en el staging: ${MSG}"
  exit 1
fi
