#!/usr/bin/env bash
# SOLO LECTURA sobre el STAGING: cada 15 s anota qué hace la base mientras corre una prueba. Uso: staging-medir.sh ARCHIVO
# Se deja corriendo de fondo; quien la lanza la para al terminar la prueba, y si no, termina sola a los 55 min. Sirve para saber
# qué se agota primero cuando el staging se pone lento: si todo espera disco es el disco; si trabaja sin esperar es CPU; si casi
# nada trabaja, la fila está antes de la base.
# Si no puede medir lo dice y termina bien: nunca frena la prueba. Prueba: ci/staging-medir-prueba.sh.
set -uo pipefail
SALIDA="${1:?falta el archivo}"
CADA="${MEDIR_CADA:-15}"; DURA="${MEDIR_DURA:-3300}"
STG_REF=vculwfdymwjfekrhwiwj
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
cd "$TMP" || exit 0
anota() { echo "$(date -u +%H:%M:%S) $1" >> "$SALIDA"; }
supabase link --project-ref "$STG_REF" --password "$SUPABASE_DB_PASSWORD" >/dev/null 2>&1 || { anota "no se pudo medir: el staging no respondió al enlazar"; exit 0; }
STG="$(cat supabase/.temp/pooler-url)"
case "$STG" in *"$STG_REF"*) ;; *) anota "no se midió: la dirección no es la del staging"; exit 0 ;; esac
rm -rf supabase
# El disco es un total que solo sube: se guarda el de la vuelta anterior en la sesión y se anota cuánto subió. También el total:
# si la base deja de contestar, la sesión se pierde y solo con él se sabe cuánto se leyó en ese rato.
cat > medir.sql <<'SQL'
set default_transaction_read_only = on;
set statement_timeout = :tope;
with disco as materialized (
  select blks_read as leido, nullif(current_setting('medir.leido', true), '')::bigint as antes from pg_stat_database where datname = current_database()
), a as (
  select *, state = 'active' and backend_type <> 'autovacuum worker' as activa, backend_type = 'autovacuum worker' as limpieza
    from pg_stat_activity
   where pid <> pg_backend_pid() and backend_type in ('client backend', 'background worker', 'pg_cron', 'autovacuum worker')
)
select to_char(clock_timestamp() at time zone 'utc', 'HH24:MI:SS') || ' trabajando ' || count(*) filter (where activa)
    || ' (web ' || count(*) filter (where activa and usename = 'authenticator') || ', relojes ' || count(*) filter (where activa and application_name like 'pg_cron%') || ')'
    || ' | esperan disco ' || count(*) filter (where activa and wait_event_type = 'IO')
    || ', candado ' || count(*) filter (where activa and wait_event_type = 'Lock')
    || ', otra cosa ' || count(*) filter (where activa and wait_event_type is not null and wait_event_type not in ('IO', 'Lock'))
    || ', CPU ' || count(*) filter (where activa and wait_event_type is null)
    || ' | la más larga ' || coalesce(round(extract(epoch from max(clock_timestamp() - query_start) filter (where activa)))::int, 0) || ' s'
    || ' | limpieza automática ' || count(*) filter (where limpieza)
    || ' | leído del disco ' || coalesce((select '+' || round((leido - antes) * 8 / 1024.0, 1) || ' MB' from disco), 'primera vuelta')
    || ' (total ' || (select round(leido * 8 / 1024.0, 1) from disco) || ' MB)'
    || left(set_config('medir.leido', (select leido from disco)::text, false), 0)
  from a
SQL
echo "\\watch $CADA" >> medir.sql
# \watch se corta si una vuelta falla. Tres finales distintos: se acabó el tiempo, la base no contestó, u otro error (con su motivo).
FIN=$(( SECONDS + DURA ))   # --foreground: así psql se para junto con el guion
while [ "$SECONDS" -lt "$FIN" ]; do
  PGPASSWORD="$SUPABASE_DB_PASSWORD" PGCONNECT_TIMEOUT=20 timeout --foreground $(( FIN - SECONDS )) \
    psql "$STG" -XwqAt -v ON_ERROR_STOP=1 -v tope="$(( CADA * 1000 - 500 ))" -f medir.sql 2>error.txt | grep --line-buffered trabajando >> "$SALIDA"
  fin=${PIPESTATUS[0]}
  [ "$fin" != 124 ] || break
  # Se copia solo lo que dijo el servidor (ERROR o FATAL): los mensajes de conexión de psql llevan la dirección.
  motivo="$(grep -m1 -oE '(ERROR|FATAL): .*' error.txt | cut -c1-120)"
  if grep -qiE 'statement timeout|terminating connection|starting up|shutting down|timeout expired|timed out|refused|closed the connection|connection to server was lost|translate host|network' error.txt; then
    anota "la base no contestó la medición"
  else
    anota "no se pudo medir, y no es que la base no contestara: ${motivo:-psql terminó con código $fin}"
  fi
  sleep $(( CADA / 3 + 1 ))
done
anota "fin de la medición: se cumplió su tiempo"
