#!/usr/bin/env bash
# LA COPIA DE STAGING Y EL CONTORNO (docs/disenos/vista-contorno.md, caso C324).
# Corre ci/anonimizar.sql de verdad sobre una copia con un contorno dibujado: ninguna esquina puede quedar en su lugar real, todas se corren lo
# mismo que su sitio y la forma queda igual.
# Uso: contorno_anonimizado.sh <url de la base de pruebas>. Solo usa esa dirección para crear una base aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
copia contorno_anonimo; B="$COPIA"
b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
b -c "insert into public.companies (id, name) values ('c0000000-0000-4000-8000-000000000001', 'Copia')" \
  -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('c0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000001', 'Copia', 14.6, -90.5, 100)" \
  -c "insert into public.site_outlines (site_id, company_id) values ('c0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000001')" \
  -c "insert into public.site_outline_corners (site_id, corner, lat, lng) values ('c0000000-0000-4000-8000-000000000002', 1, 14.599, -90.501), ('c0000000-0000-4000-8000-000000000002', 2, 14.599, -90.499), ('c0000000-0000-4000-8000-000000000002', 3, 14.6015, -90.5)" \
  -c "create schema aparte; create table aparte.antes as select corner, lat, lng from public.site_outline_corners" > "$TMP/monta" || { echo "INFORME: FALLA no se pudo preparar: $(grep -m1 ERROR "$TMP/monta")"; exit 1; }
grep -v '^#' "$RAIZ/ci/anonimizar-reglas.tsv" > "$TMP/reglas.tsv"
b -c "create schema anon; create table anon.reglas(tabla text, columna text, accion text)" -c "\copy anon.reglas from $TMP/reglas.tsv" > /dev/null
# Lo que otras tablas tengan sin clasificar no es de esta prueba: aquí se da por clasificado. Lo del contorno, no.
b -c "insert into anon.reglas select c.table_schema || '.' || c.table_name, c.column_name, 'keep' from information_schema.columns c
       where c.table_schema in ('public', 'private') and c.table_name !~ '^site_outline' and c.data_type !~ '^(uuid|integer|bigint|boolean|double|real|numeric|date|timestamp|time)'
         and not exists (select 1 from anon.reglas r where r.tabla = c.table_schema || '.' || c.table_name and r.columna = c.column_name)" > /dev/null
b -v pw=clave-inventada -f "$RAIZ/ci/anonimizar.sql" > "$TMP/anon"
t "C324 la copia corre entera, con el contorno clasificado $(grep -m1 ERROR "$TMP/anon" | cut -c1-200)" "$(grep -q ERROR "$TMP/anon" || echo 1)"
t "C324 ninguna esquina queda en su lugar real" "$([ "$(b -c "select min(abs(c.lat - z.lat)) >= 1 and min(abs(c.lng - z.lng)) >= 1 and count(*) = 3 from public.site_outline_corners c join aparte.antes z using (corner)")" = t ] && echo 1)"
t "C324 se corrieron lo mismo que su sitio, y entre una y otra quedan los mismos grados" "$([ "$(b -c "select bool_and(abs((c.lat - z.lat) - (s.lat - 14.6)) < 1e-9 and abs((c.lng - z.lng) - (s.lng + 90.5)) < 1e-9) from public.site_outline_corners c join aparte.antes z using (corner) join public.sites s on s.id = c.site_id")" = t ] && echo 1)"
echo "INFORME:$r"
