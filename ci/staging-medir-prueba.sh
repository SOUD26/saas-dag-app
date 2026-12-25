#!/usr/bin/env bash
# Prueba de ci/staging-medir.sh en el Postgres del chequeo (PGHOST, PGPORT, PGPASSWORD), con un `supabase` de mentira que entrega
# la dirección. Para la base que falla o no contesta se le pone delante una vista `pg_stat_activity` propia.
set -uo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"
: "${PGHOST:?}" "${PGPORT:?}" "${PGPASSWORD:?}"
export PGUSER=postgres PGDATABASE=postgres
T="$(mktemp -d)"
trap 'psql -Xqc "drop schema if exists medir_mal, medir_lenta cascade" 2>/dev/null; rm -rf "$T"' EXIT
cat > "$T/supabase" <<'CLI'
#!/bin/sh
[ -z "${ENLACE_CAIDO:-}" ] || exit 1
mkdir -p supabase/.temp && printf '%s' "$DIRECCION" > supabase/.temp/pooler-url
CLI
chmod +x "$T/supabase"
export PATH="$T:$PATH" SUPABASE_DB_PASSWORD="$PGPASSWORD" MEDIR_CADA=1 MEDIR_DURA=4
psql -Xq -v ON_ERROR_STOP=1 <<'SQL' || exit 1
set client_min_messages = warning;
drop schema if exists medir_mal, medir_lenta cascade;
create schema medir_mal; create view medir_mal.pg_stat_activity as select 1 as pid;
create schema medir_lenta; create view medir_lenta.pg_stat_activity as select a.* from pg_catalog.pg_stat_activity a, (select pg_sleep(5)) s;
SQL
fallas=0
dice() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FALLA: $1 -> [$2], se esperaba [$3]"; sed 's/^/    /' "$T/sale"; fallas=1; fi; }
B="postgresql://postgres@$PGHOST:$PGPORT/postgres?application_name=vculwfdymwjfekrhwiwj"
mide() { : > "$T/sale"; DIRECCION="$1" bash "$AQUI/staging-medir.sh" "$T/sale"; dice "$2: termina bien" $? 0; }
hay() { grep -qE "$1" "$T/sale" && echo si || echo no; }

mide "$B" "base sana"
dice "anota varias vueltas" "$([ "$(grep -c ' trabajando ' "$T/sale")" -ge 2 ] && echo si)" si
dice "la primera no inventa cuánto disco se leyó" "$(head -1 "$T/sale" | grep -c 'leído del disco primera vuelta (total [0-9.]* MB)$')" 1
dice "las demás dicen cuánto subió" "$(sed -n 2p "$T/sale" | grep -cE 'leído del disco \+[0-9.]+ MB \(total [0-9.]+ MB\)$')" 1
dice "al cumplirse el tiempo lo dice" "$(tail -1 "$T/sale" | grep -c 'fin de la medición')" 1
dice "y no acusa a la base" "$(hay 'no contestó|no se pudo')" no

mide "$B&options=-csearch_path%3Dmedir_lenta,pg_catalog" "base que tarda más que el tope"
dice "dice que no contestó" "$(hay 'la base no contestó la medición')" si
dice "y no lo confunde con otro error" "$(hay 'no se pudo medir')" no

mide "$B&options=-csearch_path%3Dmedir_mal,pg_catalog" "error en la consulta"
dice "dice que es otro error, con el motivo" "$(hay 'no es que la base no contestara: ERROR: +column')" si
dice "y no dice que no contestó" "$(hay 'la base no contestó la medición')" no

mide "postgresql://postgres@127.0.0.1:1/postgres?application_name=vculwfdymwjfekrhwiwj" "sin conexión"
dice "dice que no contestó" "$(hay 'la base no contestó la medición')" si
dice "sin la dirección" "$(hay '127\.0\.0\.1|postgres')" no

SUPABASE_DB_PASSWORD="" mide "$B" "clave que falta"
dice "no acusa a la base" "$(hay 'no es que la base no contestara')" si

# Como en simulacro.yml: se lanza en su propio grupo y se para entera.
: > "$T/sale"; DIRECCION="$B" MEDIR_DURA=60 MEDIR_CADA=20 setsid bash "$AQUI/staging-medir.sh" "$T/sale" & pid=$!
sleep 3; kill -- "-$pid"; wait "$pid" 2>/dev/null; antes=$(wc -l < "$T/sale"); sleep 2
dice "al pararla no queda ninguna conexión" "$(psql -XqAtc "select count(*) from pg_stat_activity where application_name = 'vculwfdymwjfekrhwiwj'")" 0
dice "al pararla deja de escribir" "$([ "$antes" -ge 1 ] && [ "$(wc -l < "$T/sale")" = "$antes" ] && echo si)" si

ENLACE_CAIDO=1 mide "$B" "no se pudo enlazar"
dice "lo dice" "$(hay 'no respondió al enlazar')" si
mide "postgresql://postgres@$PGHOST:$PGPORT/postgres" "otra base"
dice "no la mide" "$(hay 'la dirección no es la del staging')" si
exit $fallas
