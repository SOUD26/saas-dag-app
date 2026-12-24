#!/usr/bin/env bash
# Réplica local de la base + TODAS las pruebas SQL. Variable PGURL: base de administración, p. ej.
#   postgresql://postgres:prueba@localhost:5432/postgres
# Crea la base "replica_pruebas" desde cero, aplica las migraciones en orden y corre cada prueba de supabase/tests/*.sql.
# Una prueba pasa si termina con su INFORME, sin ninguna línea con "FALLA" y con al menos una línea "ok".
# Una línea "PENDIENTE (ref)" es una falla real ya conocida: no rompe el chequeo y se cuenta en el resumen.
# Las pruebas de supabase/tests/replica/omitidas.txt se saltan (con el motivo) y se anotan en el resumen.
set -u
PGURL="${PGURL:?falta PGURL}"
AQUI="$(cd "$(dirname "$0")" && pwd)"; RAIZ="$AQUI/../../.."
BASE="${PGURL%/*}"; DB="$BASE/replica_pruebas"
psql "$PGURL" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists replica_pruebas" -c "create database replica_pruebas" || exit 2
q() { psql "$DB" -v ON_ERROR_STOP=1 -q "$@"; }
q -f "$AQUI/stubs.sql" >/dev/null || { echo "ERROR: no se pudo preparar la réplica"; exit 2; }
for f in "$RAIZ"/supabase/migrations/*.sql; do
  # pg_cron y pg_net no existen en el Postgres del chequeo: sus funciones están en stubs.sql
  sed -E '/create extension if not exists (pg_cron|pg_net)/d' "$f" | q -1 -f - >/dev/null 2>/tmp/mig.err \
    || { echo "ERROR migración $(basename "$f"): $(grep -m1 ERROR /tmp/mig.err)"; exit 2; }
done
q -c "grant usage on schema private to authenticated" >/dev/null 2>&1
fallas=0; pasan=0; omitidas=0; pendientes=0
for t in "$RAIZ"/supabase/tests/*.sql; do
  n="$(basename "$t")"
  if grep -q "^$n" "$AQUI/omitidas.txt" 2>/dev/null; then echo "OMITIDA $n ($(grep -m1 "^$n" "$AQUI/omitidas.txt" | cut -d' ' -f2-))"; omitidas=$((omitidas+1)); continue; fi
  out="$(psql "$DB" -q -f "$t" 2>&1)"
  if echo "$out" | grep -qE "INFORME|RESULTADO" && ! echo "$out" | grep -q "FALL" && echo "$out" | grep -qE ": ok|ok$"; then
    np="$(echo "$out" | grep -c 'PENDIENTE (')"; pendientes=$((pendientes+np))
    echo "PASA    $n ($(echo "$out" | grep -cE ': ok|ok$') ok$( [ "$np" -gt 0 ] && echo ", $np pendientes conocidas"))"; pasan=$((pasan+1))
  else
    echo "FALLA   $n"; echo "$out" | grep -v "^CONTEXT" | head -8 | sed 's/^/   /'; fallas=$((fallas+1))
  fi
done
# Pruebas con dos conexiones a la vez (supabase/tests/dos_conexiones/*.sh). Guardan datos de verdad en esta réplica, por
# eso van al final, cuando las pruebas .sql (que se deshacen solas) ya terminaron. Mismo criterio para pasar.
for t in "$RAIZ"/supabase/tests/dos_conexiones/*.sh; do
  [ -e "$t" ] || continue
  n="dos_conexiones/$(basename "$t")"
  out="$(bash "$t" "$DB" 2>&1)"
  if echo "$out" | grep -q "INFORME" && ! echo "$out" | grep -q "FALL" && echo "$out" | grep -qE ": ok|ok$"; then
    echo "PASA    $n ($(echo "$out" | grep -cE ': ok|ok$') ok)"; pasan=$((pasan+1))
  else
    echo "FALLA   $n"; echo "$out" | head -8 | sed 's/^/   /'; fallas=$((fallas+1))
  fi
done
# Pruebas que necesitan dos conexiones a la vez (PR 218: cruce de puestos).
if DB="$DB" bash "$AQUI/cruce_a_la_vez.sh"; then pasan=$((pasan+1)); else fallas=$((fallas+1)); fi
echo "RESUMEN: pasan=$pasan fallan=$fallas omitidas=$omitidas pendientes_conocidas=$pendientes"
# Las PENDIENTE son fallas reales ya conocidas (con referencia en la prueba); se listan para que no se olviden.
[ "$pendientes" -gt 0 ] && for t in "$RAIZ"/supabase/tests/*.sql; do grep -l "pg_temp.pend(" "$t" >/dev/null 2>&1 && echo "  ver PENDIENTE en $(basename "$t")"; done
[ "$fallas" -eq 0 ]
