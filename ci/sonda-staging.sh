#!/usr/bin/env bash
# Sonda del staging: ¿acepta la conexión Y responde a tiempo? (2026-12-21, decisión de Isaac: un staging caído NO frena la
# publicación a la real). "Select 1" no basta: un staging Free ahogado conecta pero tarda minutos en responder lo demás.
# Uso: PGPASSWORD=... bash ci/sonda-staging.sh <url-de-postgres>   (salida 0 = responde; otra = caído o ahogado)
# SONDA_SQL y SONDA_TOPE_MS existen solo para probar la sonda (ci/sonda-staging-prueba.sh).
set -u
URL="${1:?falta la url}"
TOPE_MS="${SONDA_TOPE_MS:-15000}"
SQL="${SONDA_SQL:-select count(*) from public.alerts; select count(*) from public.shifts; select count(*) from public.profiles;}"
# Solo lectura y con tope de tiempo por consulta; además un tope total del proceso por si la conexión misma se cuelga.
{ echo "begin read only; set local statement_timeout = ${TOPE_MS};"; echo "$SQL"; echo "rollback;"; } \
  | PGCONNECT_TIMEOUT=20 timeout $(( TOPE_MS / 1000 * 3 + 20 )) psql "$URL" -X -q -v ON_ERROR_STOP=1 >/dev/null 2>&1
