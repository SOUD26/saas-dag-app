#!/usr/bin/env bash
# Recupera una copia en una base vacía y propia (un contenedor sin red) y la compara con lo que se leyó.
# Uso: probar.sh <carpeta con base.dump y huellas.txt>. Sale en rojo si algo falta, sobra o cambió.
# Sin red a propósito: lo copiado trae relojes y funciones que llaman a la base de verdad. Los relojes no se encienden.
set -euo pipefail
dir="$(cd "$1" && pwd)"; aqui="$(cd "$(dirname "$0")" && pwd)"
imagen="${IMAGEN:-public.ecr.aws/supabase/postgres:17.6.1.063}"; c="copia-prueba-$$"
docker run -d --name "$c" --network none -e POSTGRES_PASSWORD=prueba -v "$dir:/copia:ro" -v "$aqui:/guion:ro" "$imagen" >/dev/null
trap 'docker rm -f "$c" >/dev/null' EXIT
sql() { docker exec -i -e PGPASSWORD=prueba "$c" psql -h 127.0.0.1 -U supabase_admin -d postgres -X -q -v ON_ERROR_STOP=1 "$@"; }
listo=0
for _ in $(seq 60); do if sql -Atc 'select 1' >/dev/null 2>&1; then listo=$((listo+1)); [ "$listo" -ge 3 ] && break; else listo=0; fi; sleep 1; done
[ "$listo" -ge 3 ] || { echo "La base de prueba no abrió"; exit 1; }
# Los roles que falten y las extensiones, como estaban. Los esquemas de la copia entran enteros, no encima de los de fábrica.
sql <<'S'
set client_min_messages = error;
create temp table r(l text);
\copy r from program 'grep -oE "^CREATE ROLE .*;" /copia/roles.sql | sed -E "s/CREATE ROLE (.*);/\1/"'
select format('create role %s', l) from r where trim(both '"' from l) not in (select rolname from pg_roles) \gexec
create temp table e(n text, s text, v text);
\copy e from '/copia/extensiones.csv' csv header
select format('create schema if not exists %I', s) from e where s <> 'pg_catalog' \gexec
select format('create extension if not exists %I with schema %I', n, s) from e where n not in ('plpgsql') \gexec
drop schema if exists public, private, supabase_migrations, auth, storage cascade;
S
[ "$(sql -Atc "select count(*) from pg_namespace where nspname in ('public','auth','storage')")" = 0 ]
docker exec -e PGPASSWORD=prueba "$c" pg_restore -h 127.0.0.1 -U supabase_admin -d postgres --exit-on-error --single-transaction /copia/base.dump
sql -f /guion/huellas.sql > /tmp/huellas-recuperada.$$
if diff <(sort "$dir/huellas.txt") <(sort /tmp/huellas-recuperada.$$) > /tmp/dif.$$; then
  echo "Recuperada igual: $(grep -c '^tabla|' "$dir/huellas.txt") tablas, $(awk -F'|' '$1=="tabla"{s+=$3} END{print s}' "$dir/huellas.txt") filas, $(grep -c '^funcion|' "$dir/huellas.txt") funciones, $(grep -c '^politica|' "$dir/huellas.txt") políticas."
else echo "NO es igual: $(wc -l < /tmp/dif.$$) líneas distintas"; cut -d'|' -f1-3 /tmp/dif.$$ | head -40; exit 1; fi
