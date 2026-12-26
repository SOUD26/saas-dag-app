#!/bin/bash
# Guarda en hecho_antes_y_despues.sql el resultado de hoy, sacado de una base. Nadie lo edita a mano.
# Lo usa a mano quien cambie a propósito cómo se comporta una alerta; en el PR se dice qué renglones cambiaron y por qué.
# Uso: guardar_hecho.sh <url de una base recién armada, sin la prueba> <archivo de la prueba>
set -euo pipefail
base="$1"; archivo="$2"; temp="$(mktemp -d)"; trap 'rm -rf "$temp"' EXIT
ini='-- >>> RESULTADO DE HOY (lo escribe guardar_hecho.sh)'; fin='-- <<< RESULTADO DE HOY'
# La prueba incluye archivos que están a su lado (\ir dos_conexiones/…): su copia temporal los tiene que encontrar igual.
ln -s "$(cd "$(dirname "$archivo")" && pwd)/dos_conexiones" "$temp/dos_conexiones"
sed "/^$ini\$/,\$d" "$archivo" > "$temp/antes.sql"
sed -n "/^$fin\$/,\$p" "$archivo" > "$temp/despues.sql"
[ -s "$temp/despues.sql" ] || { echo "El archivo no tiene las marcas del resultado"; exit 1; }
psql -Xq -v ON_ERROR_STOP=1 "$base" -f "$temp/antes.sql" > /dev/null
faltan="$(psql -XAtq "$base" -c "select caso from prueba.resultados where not llego and caso not in (select caso from prueba.imposibles)")"
[ -z "$faltan" ] || { echo "No se guarda: hay casos a los que no se llegó:"; echo "$faltan"; exit 1; }
psql -XAtq -v ON_ERROR_STOP=1 "$base" -c "copy (select r.renglon, string_agg(c.n || case when r.veces > 1 then 'x' || r.veces else '' end, ' ' order by c.n)
  from prueba.renglones r join prueba.numeros c using (caso) group by 1 order by r.renglon collate \"C\") to stdout" > "$temp/hoy.tsv"
psql -XAtq -v ON_ERROR_STOP=1 "$base" -c "copy (select n, caso from prueba.numeros order by n) to stdout" > "$temp/casos.tsv"
{ cat "$temp/antes.sql"; echo "$ini"
  echo "-- Los casos con su número."; echo "copy prueba.hoy_casos (n, caso) from stdin;"; cat "$temp/casos.tsv"; echo '\.'
  echo "-- Cada renglón distinto, una sola vez, y en qué casos sale."; echo "copy prueba.hoy_renglones (renglon, casos) from stdin;"; cat "$temp/hoy.tsv"; echo '\.'
  cat "$temp/despues.sql"; } > "$temp/nuevo.sql"
cat "$temp/nuevo.sql" > "$archivo"
echo "Guardado: $(wc -l < "$temp/casos.tsv") casos, $(wc -l < "$temp/hoy.tsv") renglones distintos"
