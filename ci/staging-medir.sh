#!/usr/bin/env bash
# SOLO LECTURA sobre el STAGING: cada 15 s anota qué hace la base mientras corre una prueba. Uso: staging-medir.sh ARCHIVO
# Se deja corriendo de fondo y termina solo a los 40 min. Sirve para saber qué se agota primero cuando el staging se pone lento:
# si todo espera por IO es disco; si trabaja sin esperar es CPU; si casi nada trabaja, la fila está antes de la base.
# Si no puede medir lo dice y termina bien: nunca frena la prueba.
set -uo pipefail
SALIDA="${1:?falta el archivo}"
STG_REF=vculwfdymwjfekrhwiwj
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
cd "$TMP" || exit 0
supabase link --project-ref "$STG_REF" --password "$SUPABASE_DB_PASSWORD" >/dev/null 2>&1 || { echo "No se pudo medir: el staging no respondió al enlazar" >> "$SALIDA"; exit 0; }
STG="$(cat supabase/.temp/pooler-url)"
case "$STG" in *"$STG_REF"*) ;; *) echo "No se midió: la dirección no es la del staging" >> "$SALIDA"; exit 0 ;; esac
rm -rf supabase
cat > medir.sql <<'SQL'
set default_transaction_read_only = on;
set statement_timeout = '14s';
select to_char(clock_timestamp() at time zone 'utc', 'HH24:MI:SS') || ' trabajando ' || count(*) filter (where activa)
    || ' (web ' || count(*) filter (where activa and usename = 'authenticator') || ', relojes ' || count(*) filter (where activa and application_name like 'pg_cron%') || ')'
    || ' | esperan disco ' || count(*) filter (where activa and wait_event_type = 'IO')
    || ', candado ' || count(*) filter (where activa and wait_event_type = 'Lock')
    || ', otra cosa ' || count(*) filter (where activa and wait_event_type is not null and wait_event_type not in ('IO', 'Lock'))
    || ', nada ' || count(*) filter (where activa and wait_event_type is null)
    || ' | la más larga ' || coalesce(round(extract(epoch from max(clock_timestamp() - query_start) filter (where activa)))::int, 0) || ' s'
    || ' | leído del disco ' || (select blks_read from pg_stat_database where datname = current_database())
    || ' en memoria ' || (select blks_hit from pg_stat_database where datname = current_database())
  from (select *, state = 'active' as activa from pg_stat_activity where pid <> pg_backend_pid() and backend_type in ('client backend', 'background worker', 'pg_cron')) a
\watch 15
SQL
# \watch se corta si una vuelta falla (p. ej. la base no contesta en 14 s): se anota y se sigue.
FIN=$(( SECONDS + 2400 ))
while [ "$SECONDS" -lt "$FIN" ]; do
  PGPASSWORD="$SUPABASE_DB_PASSWORD" PGCONNECT_TIMEOUT=20 timeout $(( FIN - SECONDS )) psql "$STG" -XqAt -v ON_ERROR_STOP=1 -f medir.sql 2>/dev/null | grep --line-buffered trabajando >> "$SALIDA"
  echo "$(date -u +%H:%M:%S) la base no contestó la medición" >> "$SALIDA"
  sleep 5
done
