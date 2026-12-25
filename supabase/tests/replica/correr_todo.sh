#!/usr/bin/env bash
# Réplica local de la base + TODAS las pruebas SQL. Variable PGURL: base de administración, p. ej.
#   postgresql://postgres:prueba@localhost:5432/postgres
# Crea la base desde cero, aplica las migraciones en orden (queda como molde "replica_molde") y corre cada prueba de
# supabase/tests/*.sql en una copia nueva del molde ("replica_pruebas").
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
  # pg_cron y pg_net no existen en el Postgres del chequeo: sus funciones, y la constancia de que pg_cron está, están en stubs.sql
  sed -E '/create extension if not exists (pg_cron|pg_net)/d' "$f" | q -1 -f - >/dev/null 2>/tmp/mig.err \
    || { echo "ERROR migración $(basename "$f"): $(grep -m1 ERROR /tmp/mig.err)"; exit 2; }
done
q -c "grant usage on schema private to authenticated" >/dev/null 2>&1
# CADA PRUEBA ARRANCA DE UNA COPIA LIMPIA (2026-12-24). Causa medida del chequeo lento (de 17 min a 2 h 16 min): las
# pruebas se deshacen solas, pero dejan en la réplica páginas de filas muertas, y la limpieza automática de Postgres
# (autovacuum) pasaba EN MEDIO de la prueba siguiente, veía solo filas sin confirmar y anotaba "0 filas en N páginas".
# Desde ahí el planificador creía vacías esas tablas y todo lo que seguía iba por el camino lento (turno_doble: de 3 min
# a 19, y fallaba por lenta). Un "vacuum" entre pruebas no lo arregla: anota "0 filas" igual, y la prueba de mezclas pasó
# de 9 min a más de 20. Corrección: la base migrada queda como molde, sin limpieza automática en sus tablas, y cada
# prueba corre en una copia nueva del molde (0,1 s): todas ven la misma base, sin importar cuál corrió antes.
q -c "do \$\$ declare r record; begin for r in select c.oid::regclass t from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.relkind = 'r' and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_toast' loop execute format('alter table %s set (autovacuum_enabled = false)', r.t); end loop; end \$\$" >/dev/null \
  || { echo "ERROR: no se pudo apagar la limpieza automática de la réplica"; exit 2; }
psql "$PGURL" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists replica_molde" -c "alter database replica_pruebas rename to replica_molde" || exit 2
auto=""
# Antes de cada prueba: anota si la limpieza automática tocó la copia anterior (vigilancia de la causa) y hace la copia nueva.
nueva() {
  local a; a="$(psql "$DB" -qAt -c "select coalesce(string_agg(schemaname || '.' || relname, ', '), '') from pg_stat_all_tables where schemaname not in ('pg_catalog', 'information_schema') and schemaname !~ '^pg_toast' and autovacuum_count + autoanalyze_count > 0" 2>/dev/null)"
  [ -n "$a" ] && auto="$auto $a"
  psql "$PGURL" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists replica_pruebas with (force)" -c "create database replica_pruebas template replica_molde" \
    || { echo "ERROR: no se pudo copiar el molde de la réplica"; exit 2; }
}
# Tope por prueba: si una prueba pasa de TOPE_PRUEBA_S segundos es una FALLA (rojo), nunca un chequeo que no termina.
TOPE_PRUEBA_S="${TOPE_PRUEBA_S:-1200}"
cortar() { psql "$PGURL" -qAt -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = 'replica_pruebas' and pid <> pg_backend_pid()" >/dev/null 2>&1; sleep 2; }
fallas=0; pasan=0; omitidas=0; pendientes=0
for t in "$RAIZ"/supabase/tests/*.sql; do
  n="$(basename "$t")"
  if grep -q "^$n" "$AQUI/omitidas.txt" 2>/dev/null; then echo "OMITIDA $n ($(grep -m1 "^$n" "$AQUI/omitidas.txt" | cut -d' ' -f2-))"; omitidas=$((omitidas+1)); continue; fi
  nueva; s0=$(date +%s)
  out="$(timeout "$TOPE_PRUEBA_S" psql "$DB" -q -f "$t" 2>&1)"; rc=$?; seg=$(( $(date +%s) - s0 ))
  if [ "$rc" -eq 124 ]; then
    cortar; echo "FALLA   $n: pasó del tope de $TOPE_PRUEBA_S s y se cortó"; fallas=$((fallas+1)); continue
  fi
  if echo "$out" | grep -qE "INFORME|RESULTADO" && ! echo "$out" | grep -q "FALL" && echo "$out" | grep -qE ": ok|ok$"; then
    np="$(echo "$out" | grep -c 'PENDIENTE (')"; pendientes=$((pendientes+np))
    echo "PASA    $n ($(echo "$out" | grep -cE ': ok|ok$') ok, $seg s$( [ "$np" -gt 0 ] && echo ", $np pendientes conocidas"))"; pasan=$((pasan+1))
  else
    echo "FALLA   $n"; echo "$out" | grep -v "^CONTEXT" | head -8 | sed 's/^/   /'; fallas=$((fallas+1))
  fi
done
# Pruebas con dos conexiones a la vez (supabase/tests/dos_conexiones/*.sh). Guardan datos de verdad en esta réplica, por
# eso van al final, cuando las pruebas .sql (que se deshacen solas) ya terminaron. Mismo criterio para pasar.
for t in "$RAIZ"/supabase/tests/dos_conexiones/*.sh; do
  [ -e "$t" ] || continue
  n="dos_conexiones/$(basename "$t")"
  nueva
  out="$(timeout "$TOPE_PRUEBA_S" bash "$t" "$DB" 2>&1)"; rc=$?
  if [ "$rc" -eq 124 ]; then cortar; echo "FALLA   $n: pasó del tope de $TOPE_PRUEBA_S s y se cortó"; fallas=$((fallas+1)); continue; fi
  if echo "$out" | grep -q "INFORME" && ! echo "$out" | grep -q "FALL" && echo "$out" | grep -qE ": ok|ok$"; then
    echo "PASA    $n ($(echo "$out" | grep -cE ': ok|ok$') ok)"; pasan=$((pasan+1))
  else
    echo "FALLA   $n"; echo "$out" | head -8 | sed 's/^/   /'; fallas=$((fallas+1))
  fi
done
# Pruebas que necesitan dos conexiones a la vez (PR 218: cruce de puestos).
nueva
if DB="$DB" timeout "$TOPE_PRUEBA_S" bash "$AQUI/cruce_a_la_vez.sh"; then pasan=$((pasan+1)); else echo "FALLA   cruce_a_la_vez.sh (falló o pasó del tope de $TOPE_PRUEBA_S s)"; cortar; fallas=$((fallas+1)); fi
# Vigilancia de la causa de arriba: si la limpieza automática tocó alguna copia de la réplica durante las pruebas, es FALLA.
nueva
if [ -z "$auto" ]; then echo "PASA    réplica sin limpieza automática a mitad de prueba"; pasan=$((pasan+1))
else echo "FALLA   la limpieza automática tocó tablas de la réplica durante las pruebas:$auto"; fallas=$((fallas+1)); fi
echo "RESUMEN: pasan=$pasan fallan=$fallas omitidas=$omitidas pendientes_conocidas=$pendientes"
# Las PENDIENTE son fallas reales ya conocidas (con referencia en la prueba); se listan para que no se olviden.
[ "$pendientes" -gt 0 ] && for t in "$RAIZ"/supabase/tests/*.sql; do grep -l "pg_temp.pend(" "$t" >/dev/null 2>&1 && echo "  ver PENDIENTE en $(basename "$t")"; done
[ "$fallas" -eq 0 ]
