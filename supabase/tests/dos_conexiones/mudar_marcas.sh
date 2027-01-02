#!/usr/bin/env bash
# LA MUDANZA de las entradas y cámaras que venían dentro del modelo 3D (caso C211 de docs/disenos/vista-entradas-y-camaras.md).
# La base se deja como estaba antes de publicar, con modelos inventados, y se corre la migración de verdad: las marcas tienen que quedar en el
# mismo lugar y con el mismo rumbo, y el resto del modelo igual. El lugar se comprueba con la cuenta que usa la vista para dibujar, al revés.
# Uso: mudar_marcas.sh <url de la base de pruebas>. Trabaja en copias, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
MIGRACION="$RAIZ/supabase/migrations/20261225231900_entradas_y_camaras.sql"

cat > "$TMP/antes.sql" <<'SQL'
drop function public.save_site_marks(uuid, jsonb, boolean, text), public.site_marks_view(uuid), private.site_marks_stamp(uuid);
drop table public.site_marks, public.site_marks_sheets;
alter table public.sites drop constraint sites_modelo_sin_marcas;
insert into public.companies (id, name) values ('00000000-0000-4000-8000-000000000001', 'Empresa Mudanza');
create function public.zz_sitio(n int, modelo jsonb, lat float8 default 14.6) returns void language sql as $f$
  insert into public.sites (id, company_id, name, lat, lng, radius_m, survey) values (('00000000-0000-4000-8000-0000000001' || lpad(n::text, 2, '0'))::uuid,
    '00000000-0000-4000-8000-000000000001', 'Sitio ' || n, lat, -90.5, 100, case when modelo is null then '{"tipo": "bodega", "camaras": "4"}' else jsonb_build_object('tipo', 'bodega', 'modelo', modelo) end) $f$;
-- 1: girado, con una de cada clase. 2: sin giro y "no tiene". 3: sin decir nada. 4: sin modelo. 5: lo que no cabe. 6: 62 entradas.
select public.zz_sitio(1, '{"version": 1, "calles": [[6, [[0, 0], [9, 9]]]], "origen": {"x": -20, "z": 7, "giro": 0.38397}, "marcas": [
  {"tipo": "ambas", "nombre": "Portón inventado", "x": 40, "z": 5, "mira": -1.5708, "ve": ["Cámara patio"]},
  {"tipo": "salida", "nombre": "Salida chica", "x": -3, "z": 90.5},
  {"tipo": "camara", "nombre": "Cámara patio", "x": 0, "z": 10, "mira": 1.72, "alcance": 48, "ve": ["Garita"]}]}');
select public.zz_sitio(2, '{"version": 1, "origen": {"x": 0, "z": 0}, "camaras": "no tiene", "marcas": [{"tipo": "entrada", "nombre": "Portón", "x": 0, "z": -30, "mira": 0}]}');
select public.zz_sitio(3, '{"version": 1, "origen": {"x": 0, "z": 0}}');
select public.zz_sitio(4, null);
select public.zz_sitio(5, jsonb_build_object('version', 1, 'origen', '{"x": 0, "z": 0, "giro": 0}'::jsonb, 'marcas', jsonb_build_array(
  jsonb_build_object('tipo', 'entrada', 'nombre', repeat('Largo ', 12), 'x', 0, 'z', 0), jsonb_build_object('tipo', 'camara', 'nombre', 'A', 'x', 0, 'z', 0, 'alcance', 1),
  jsonb_build_object('tipo', 'camara', 'nombre', 'Lejana', 'x', 0, 'z', 0, 'alcance', 400))));
select public.zz_sitio(6, jsonb_build_object('version', 1, 'origen', '{"x": 0, "z": 0}'::jsonb, 'marcas', (select jsonb_agg(jsonb_build_object('tipo', 'entrada', 'nombre', 'Entrada ' || k, 'x', k, 'z', 0)) from generate_series(1, 62) k)));
create table public.zz_antes as select id, survey, updated_at from public.sites;
SQL
c() { psql "$COPIA" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
publicar() { psql "$COPIA" -qAtX -1 -v ON_ERROR_STOP=1 -f "$MIGRACION" 2>&1; }
s() { echo "'00000000-0000-4000-8000-0000000001$(printf %02d "$1")'"; }

copia mudar_marcas "$TMP/antes.sql"
SALE="$(publicar)"
t "C211 la migración entra $(echo "$SALE" | grep -m1 ERROR | cut -c1-200)" "$(echo "$SALE" | grep -q ERROR || echo 1)"
# De la tabla de vuelta al modelo: la cuenta de vista_mapa.dart (_metros) y la de vista_modelo.dart (dePin).
VUELTA="with m as (select k.*, (k.lng - s.lng) * 111320 * cos(radians(s.lat)) as este, (s.lat - k.lat) * 110540 as sur,
    coalesce((a.survey #>> '{modelo,origen,giro}')::float8, 0) as g, (a.survey #>> '{modelo,origen,x}')::float8 as ox, (a.survey #>> '{modelo,origen,z}')::float8 as oz,
    a.survey #> array['modelo', 'marcas', (k.sort_order - 1)::text] as q
  from public.site_marks k join public.sites s on s.id = k.site_id join public.zz_antes a on a.id = k.site_id)
  select count(*) || '|' || count(*) filter (where abs(ox + este * cos(g) + sur * sin(g) - (q ->> 'x')::float8) < 0.01 and abs(oz + sur * cos(g) - este * sin(g) - (q ->> 'z')::float8) < 0.01)
    || '|' || count(*) filter (where abs(sin(radians(180 - heading) + g - coalesce((q ->> 'mira')::float8, 0))) < 0.0001 and cos(radians(180 - heading) + g - coalesce((q ->> 'mira')::float8, 0)) > 0) from m"
V="$(c -c "$VUELTA")"
t "C211 las 69 quedan en el mismo lugar y mirando a donde miraban, con giro y sin él [$V]" "$([ "$V" = '69|69|69' ] && echo 1)"
V="$(c -c "select string_agg(kind || ':' || name || ':' || coalesce(range_m::text, '-') || ':' || active, ',' order by sort_order) from public.site_marks where site_id = $(s 1)")"
t "C211 con su clase, su nombre y su alcance [$V]" "$([ "$V" = 'ambas:Portón inventado:-:true,salida:Salida chica:-:true,camara:Cámara patio:48:true' ] && echo 1)"
V="$(c -c "select string_agg(right(site_id::text, 2) || ':' || no_cameras, ',') from public.site_marks_sheets")"
t "C211 \"no tiene\" pasa a la hoja, y quien no dijo nada sigue sin decir nada [$V]" "$([ "$V" = '02:true' ] && echo 1)"
V="$(c -c "select string_agg(name || ':' || coalesce(range_m::text, '-'), ',' order by sort_order) from public.site_marks where site_id = $(s 5)")"
t "C211 un nombre largo se corta, el de una letra se completa y el alcance queda en el límite [$V]" "$([ "$V" = 'Largo Largo Largo Largo Largo Largo Larg:-,Cámara A:3,Lejana:150' ] && echo 1)"
V="$(c -c "select count(*) filter (where active) || '|' || count(*) from public.site_marks where site_id = $(s 6)")"
t "C211 de 62 entran 60 y las otras dos quedan quitadas, no perdidas [$V]" "$([ "$V" = '60|62' ] && echo 1)"
V="$(echo "$SALE" | grep -c NOTICE)"
t "C211 el registro dice cuántas mudó y ajustó por sitio, sin nombres ni lugares" "$(echo "$SALE" | grep -q "0105: 3 entradas y cámaras mudadas; ajustados 2 nombres y 2 alcances; 0 quedaron" && echo "$SALE" | grep -q "0106: 62 .*; 2 quedaron quitadas" && ! echo "$SALE" | grep -qE "Portón|Largo|Lejana|14\.6|90\.5" && echo 1)"
V="$(c -c "select count(*) from public.sites s join public.zz_antes a using (id) where s.survey is distinct from (a.survey #- '{modelo,marcas}' #- '{modelo,camaras}')")"
t "C211 el resto del modelo queda igual [$V distintos]" "$([ "$V" = 0 ] && echo 1)"
V="$(c -c "select count(*) from public.sites where survey -> 'modelo' ?| array['marcas', 'camaras']")"
E="$(c -c "update public.sites s set survey = a.survey from public.zz_antes a where a.id = s.id and s.id = $(s 1)" | grep -c sites_modelo_sin_marcas)"
t "C211 ningún modelo las conserva, y volver a cargarlas se rechaza" "$([ "$V" = 0 ] && [ "$E" = 1 ] && echo 1)"

# Lo que no se puede leer detiene la publicación entera, diciendo el sitio y nada de lo que trae.
mal=""
probar() {  # qué, modelo
  { cat "$TMP/antes.sql"; echo "select public.zz_sitio(9, '$2');"; } > "$TMP/mal.sql"
  copia mudar_mal "$TMP/mal.sql"
  local sale queda; sale="$(publicar)"; queda="$(c -c "select to_regclass('public.site_marks') is null and not exists (select 1 from public.sites s join public.zz_antes a using (id) where s.survey is distinct from a.survey)")"
  { echo "$sale" | grep -q "Mudanza de entradas y cámaras, sitio 00000000-0000-4000-8000-000000000109: .* No se cambió nada" && [ "$queda" = t ] && ! echo "$sale" | grep -qE "Secreta|77\.7"; } || mal="$mal [$1: $(echo "$sale" | grep -m1 ERROR | cut -c1-160)]"
}
O='"origen": {"x": 0, "z": 0}'; M='"nombre": "Secreta", "x": 77.7, "z": 0'
probar "clase desconocida" "{$O, \"marcas\": [{\"tipo\": \"porton\", $M}]}"
probar "sin lugar" "{$O, \"marcas\": [{\"tipo\": \"entrada\", \"nombre\": \"Secreta\", \"x\": 77.7}]}"
probar "cámara sin alcance" "{$O, \"marcas\": [{\"tipo\": \"camara\", $M}]}"
probar "rumbo que no es número" "{$O, \"marcas\": [{\"tipo\": \"entrada\", $M, \"mira\": \"norte\"}]}"
probar "sin nombre" "{$O, \"marcas\": [{\"tipo\": \"entrada\", \"nombre\": \" \", \"x\": 77.7, \"z\": 0}]}"
probar "una marca que no es marca" "{$O, \"marcas\": [\"Secreta\"]}"
probar "marcas que no son lista" "{$O, \"marcas\": \"Secreta\"}"
probar "modelo sin origen" "{\"marcas\": [{\"tipo\": \"entrada\", $M}]}"
probar "dice que no tiene y trae una" "{$O, \"camaras\": \"no tiene\", \"marcas\": [{\"tipo\": \"camara\", $M, \"alcance\": 20}]}"
probar "no se entiende si tiene" "{$O, \"camaras\": \"Secreta\"}"
t "C211 una marca que no se puede leer detiene todo: no cambia nada y el registro no la muestra$mal" "$([ -z "$mal" ] && echo 1)"

echo "INFORME:$r"
