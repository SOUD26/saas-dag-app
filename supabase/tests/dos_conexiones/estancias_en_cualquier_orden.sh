#!/usr/bin/env bash
# Todos los órdenes con DOS ENVÍOS A LA VEZ, a dos sitios (docs/disenos/estancias-en-el-puesto.md, caso C15e). Es la misma prueba
# supabase/tests/estancias_en_cualquier_orden.sql, repartida: una copia de la base por cada puesto que la persona ya tenía, a la vez.
# De corrido tardaría unos veinte minutos.
# Uso: estancias_en_cualquier_orden.sh <url de la base de pruebas>. LARGO=3 para tres hechos, antes de publicar.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
i=0
for tenia in nada Portón Garita Bodega; do
  i=$((i + 1)); copia "orden_$i"
  psql "$COPIA" -qAt -v largo="${LARGO:-2}" -v modo='dos sitios' -v tenia="$tenia" -f "$RAIZ/supabase/tests/estancias_en_cualquier_orden.sql" > "$TMP/orden_$i" 2>&1 &
done
wait
for i in 1 2 3 4; do
  grep -E ': (ok|FALLA)$' "$TMP/orden_$i" > "$TMP/dice" || echo "orden_$i no llegó al final ($(grep -m1 ERROR "$TMP/orden_$i")): FALLA" > "$TMP/dice"
  r="$r"$'\n'"$(cat "$TMP/dice")"
done
echo "INFORME:$r"
