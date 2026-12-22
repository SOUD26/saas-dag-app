#!/usr/bin/env bash
# Prende o apaga los relojes (pg_cron) del STAGING. Uso: bash ci/staging-relojes.sh prender|vigilante|apagar|igual
# Por qué: el plan gratis da poca CPU y los relojes la gastaban día y noche aunque nadie probara; tras dos pruebas
# seguidas el staging se ahogó y no pudo recuperarse (2026-12-22). Regla y detalle: ci/staging-relojes.sql.
# Necesita: supabase CLI y psql; SUPABASE_ACCESS_TOKEN y SUPABASE_DB_PASSWORD del staging.
# Se niega si la dirección no es la del staging: nunca toca los relojes de la real.
set -euo pipefail
ACCION="${1:-}"
case "$ACCION" in prender|vigilante|apagar|igual) ;; *) echo "::error::Uso: staging-relojes.sh prender|vigilante|apagar|igual"; exit 1 ;; esac
STG_REF=vculwfdymwjfekrhwiwj
AQUI="$(cd "$(dirname "$0")" && pwd)"
for v in SUPABASE_ACCESS_TOKEN SUPABASE_DB_PASSWORD; do
  [ -n "${!v:-}" ] || { echo "::error::Falta $v (secretos STAGING_*)"; exit 1; }
done
# El enlace se hace en una carpeta propia y se borra: la dirección no queda al alcance de los pasos siguientes.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
for i in 1 2 3 4 5; do
  if supabase link --project-ref "$STG_REF" --password "$SUPABASE_DB_PASSWORD" >/dev/null 2>"$TMP/error.txt"; then
    STG="$(cat supabase/.temp/pooler-url)"
    case "$STG" in *"$STG_REF"*) ;; *) echo "::error::La dirección no es la del staging"; exit 1 ;; esac
    if PGPASSWORD="$SUPABASE_DB_PASSWORD" PGCONNECT_TIMEOUT=30 psql "$STG" -qAt -v accion="$ACCION" -f "$AQUI/staging-relojes.sql" 2>"$TMP/error.txt"; then
      exit 0
    fi
  fi
  echo "Intento $i de 5: el staging no respondió ($(grep -m1 -iE 'error|timeout|failed' "$TMP/error.txt" | sed 's/^psql:[^ ]* //; s#postgres[a-z]*://[^ ]*#[dirección]#g' | cut -c1-160))"
  [ "$i" = 5 ] || sleep 20
done
echo "::error::No se pudo $ACCION los relojes del staging"
exit 1
