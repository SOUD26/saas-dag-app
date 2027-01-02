#!/usr/bin/env bash
# DOS CONEXIONES A LA VEZ sobre las entradas y cámaras de un sitio (docs/disenos/vista-entradas-y-camaras.md, caso C208).
# Dos personas guardan en el mismo instante: entra una sola lista, y la otra se entera. Una guarda sus cámaras mientras la otra guarda los
# recorridos del mismo sitio: entran las dos y ninguna espera sin fin.
# Uso: editar_marcas.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
VECES="${VECES:-12}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
id() { q -c "select gen_random_uuid()"; }

CO="$(id)"; ADM="$(id)"
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Editar Marcas')" \
  -c "insert into public.company_modules (company_id, module, enabled) values ('$CO', 'rondas', true) on conflict (company_id, module) do update set enabled = true" \
  -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
      values ('$ADM', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$ADM@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
  -c "insert into public.profiles (id, company_id, role, full_name, email) values ('$ADM', '$CO', 'company_admin', 'Admin Marcas', '$ADM@prueba.invalid')" > /dev/null

# Un sitio nuevo con una cámara. Deja S, C1 y la MARCA con que la leyó quien edita.
sitio() {
  S="$(id)"; C1="$(id)"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Marcas ' || left('$S', 4), 14.6, -90.5, 100)" \
    -c "insert into public.site_marks (id, company_id, site_id, kind, name, lat, lng, heading, range_m, sort_order) values ('$C1', '$CO', '$S', 'camara', 'Uno', 14.6, -90.5, 0, 25, 1)" > /dev/null
  MARCA="$(q -c "select private.site_marks_stamp('$S')")"
}
# Una orden como el administrador, en su propia conexión: la hace, espera $2 segundos y confirma. Imprime "ok" o el rechazo.
como() {
  psql "$DB" -qAt 2>&1 <<SQL | grep -E "^ok$|ERROR" | head -1
    begin;
    select set_config('request.jwt.claims', json_build_object('sub', '$ADM', 'role', 'authenticated')::text, true);
    set local role authenticated;
    set local lock_timeout = '15s';
    $1
    select pg_sleep($2);
    commit;
    select 'ok';
SQL
}
guardar() { # nombre nuevo de la cámara
  echo "select public.save_site_marks('$S', '[{\"id\": \"$C1\", \"kind\": \"camara\", \"name\": \"$1\", \"heading\": 0, \"range_m\": 25}, {\"id\": \"$(id)\", \"kind\": \"entrada\", \"name\": \"Nueva $1\", \"heading\": 0, \"lat\": 14.6001, \"lng\": -90.5}]', null, '$MARCA');"; }
no_hay() { echo "select public.save_site_marks('$S', '[{\"id\": \"$C1\", \"kind\": \"camara\", \"name\": \"Uno\", \"heading\": 0, \"range_m\": 25, \"active\": false}]', true, '$MARCA');"; }
recorrido() { echo "select count(*) from public.save_patrol_points('$S', '[{\"name\": \"Punto\", \"map_lat\": 14.6001, \"map_lng\": -90.5}]');"; }
hay() { q -c "select coalesce(string_agg(name, ', ' order by sort_order, name) filter (where active), '') || case when exists (select 1 from public.site_marks_sheets where site_id = '$S' and no_cameras) then ' sin cámaras' else '' end from public.site_marks where site_id = '$S'"; }
carrera() { como "$1" 1.5 > "$TMP/a" & sleep 0.6; como "$2" 0 > "$TMP/b"; wait; A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"; }
otra() { echo "$1" | grep -q "Otra persona cambió las entradas y cámaras"; }

sitio; carrera "$(guardar Ana)" "$(guardar Beto)"
t "C208 dos guardan a la vez: entra la primera y la segunda se entera [$A | $(echo "$B" | cut -c1-90)] $(hay)" "$([ "$A" = ok ] && otra "$B" && [ "$(hay)" = "Ana, Nueva Ana" ] && echo 1)"
sitio; carrera "$(no_hay)" "$(guardar Beto)"
t "C208 una dice que no hay cámaras mientras otra las cambia: no queda una cámara con ese dicho [$A | $(echo "$B" | cut -c1-90)] $(hay)" "$([ "$A" = ok ] && otra "$B" && [ "$(hay)" = " sin cámaras" ] && echo 1)"
sitio; carrera "$(guardar Ana)" "$(recorrido)"
t "C208 guardar los recorridos en medio: espera su turno y entran las dos [$A | $B]" "$([ "$A$B" = okok ] && [ "$(q -c "select count(*) from public.patrol_points where site_id = '$S'")" = 1 ] && [ "$(hay)" = "Ana, Nueva Ana" ] && echo 1)"
una=0; tec=0; mal=""
for i in $(seq "$VECES"); do
  sitio; a="$(guardar Ana)"; b="$(guardar Beto)"; como "$a" 0 > "$TMP/a" & como "$b" 0 > "$TMP/b" & como "$(recorrido)" 0 > "$TMP/c"; wait
  A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"; C="$(cat "$TMP/c")"; h="$(hay)"
  grep -qE "deadlock|timeout" "$TMP/a" "$TMP/b" "$TMP/c" && tec=$((tec+1))
  if [ "$C" = ok ] && { { [ "$A" = ok ] && otra "$B" && [ "$h" = "Ana, Nueva Ana" ]; } || { [ "$B" = ok ] && otra "$A" && [ "$h" = "Beto, Nueva Beto" ]; }; }; then una=$((una+1)); else mal="[$A | $B | $C | $h]"; fi
done
t "C208 $VECES veces en el mismo instante, con los recorridos encima: queda una sola lista, entera [errores técnicos: $tec] $mal" "$([ "$una" = "$VECES" ] && [ "$tec" = 0 ] && echo 1)"

echo "INFORME:$r"
