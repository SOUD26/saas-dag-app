#!/usr/bin/env bash
# Réplica local de la base + TODAS las pruebas SQL. Variable PGURL: base de administración, p. ej.
#   postgresql://postgres:prueba@localhost:5432/postgres
# Crea la base desde cero, aplica las migraciones en orden (queda como molde "replica_molde") y corre cada prueba de
# supabase/tests (cuáles: repartir.py) en una copia nueva del molde ("replica_pruebas").
# Una prueba pasa si termina con su INFORME, sin ninguna línea con "FALLA" y con al menos una línea "ok".
# Una línea "PENDIENTE (ref)" es una falla real ya conocida: no rompe el chequeo y se cuenta en el resumen.
# Las pruebas de supabase/tests/replica/omitidas.txt se saltan (con el motivo) y se anotan en el resumen.
# PARTE=2/3 corre solo esa parte (en GitHub van tres a la vez, cada una con su base); sin PARTE, todas.
# ANOTAR=<archivo> guarda qué corrió y cómo le fue, para el trabajo final.
set -u
PGURL="${PGURL:?falta PGURL}"
AQUI="$(cd "$(dirname "$0")" && pwd)"; RAIZ="$AQUI/../../.."
BASE="${PGURL%/*}"; DB="$BASE/replica_pruebas"
if [ -n "${PARTE:-}" ]; then PRUEBAS="$(python3 "$AQUI/repartir.py" parte "$PARTE")" || exit 2; else PRUEBAS="$(python3 "$AQUI/repartir.py" lista)" || exit 2; fi
[ -n "${ANOTAR:-}" ] && : > "$ANOTAR"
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
# Una prueba terminó: se dice en pantalla y se anota (nombre, segundos, cómo) para que el trabajo final compruebe que
# corrieron todas, una sola vez (repartir.py revisar).
termina() { [ -n "${ANOTAR:-}" ] && printf '%s\t%s\t%s\n' "$t" "$seg" "$1" >> "$ANOTAR"
  case "$1" in PASA) pasan=$((pasan+1));; OMITIDA) omitidas=$((omitidas+1));; *) fallas=$((fallas+1));; esac; }
# Las .sql se deshacen solas; las de dos_conexiones/ usan dos conexiones a la vez y guardan datos de verdad en su copia.
for t in $PRUEBAS; do
  seg=0; f="$RAIZ/supabase/tests/$t"
  if grep -q "^$t" "$AQUI/omitidas.txt" 2>/dev/null; then echo "OMITIDA $t ($(grep -m1 "^$t" "$AQUI/omitidas.txt" | cut -d' ' -f2-))"; termina OMITIDA; continue; fi
  nueva; s0=$(date +%s)
  case "$t" in
    *.sql) out="$(timeout "$TOPE_PRUEBA_S" psql "$DB" -q -f "$f" 2>&1)";;
    *)     out="$(DB="$DB" timeout "$TOPE_PRUEBA_S" bash "$f" "$DB" 2>&1)";;
  esac; rc=$?; seg=$(( $(date +%s) - s0 ))
  if [ "$rc" -eq 124 ]; then cortar; echo "FALLA   $t: pasó del tope de $TOPE_PRUEBA_S s y se cortó"; termina FALLA; continue; fi
  bien=no
  case "$t" in
    replica/cruce_a_la_vez.sh) [ "$rc" -eq 0 ] && bien=si;;  # este dice cómo le fue con su salida, no con un INFORME
    *) echo "$out" | grep -qE "INFORME|RESULTADO" && ! echo "$out" | grep -q "FALL" && echo "$out" | grep -qE ": ok|ok$" && bien=si;;
  esac
  if [ "$bien" = si ]; then
    np="$(echo "$out" | grep -c 'PENDIENTE (')"; pendientes=$((pendientes+np))
    echo "PASA    $t ($(echo "$out" | grep -cE ': ok|ok$') ok, $seg s$( [ "$np" -gt 0 ] && echo ", $np pendientes conocidas"))"; termina PASA
  else
    echo "FALLA   $t"; echo "$out" | grep -v "^CONTEXT" | head -8 | sed 's/^/   /'; termina FALLA
  fi
done
# Vigilancia de la causa de arriba: si la limpieza automática tocó alguna copia de la réplica durante las pruebas, es FALLA.
nueva
if [ -z "$auto" ]; then echo "PASA    réplica sin limpieza automática a mitad de prueba"; pasan=$((pasan+1))
else echo "FALLA   la limpieza automática tocó tablas de la réplica durante las pruebas:$auto"; fallas=$((fallas+1)); fi
echo "RESUMEN: pasan=$pasan fallan=$fallas omitidas=$omitidas pendientes_conocidas=$pendientes"
# Las PENDIENTE son fallas reales ya conocidas (con referencia en la prueba); se listan para que no se olviden.
[ "$pendientes" -gt 0 ] && for t in $PRUEBAS; do case "$t" in *.sql) t="$RAIZ/supabase/tests/$t";; *) continue;; esac; grep -l "pg_temp.pend(" "$t" >/dev/null 2>&1 && echo "  ver PENDIENTE en $(basename "$t")"; done
[ "$fallas" -eq 0 ]
