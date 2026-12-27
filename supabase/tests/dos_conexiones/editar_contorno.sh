#!/usr/bin/env bash
# DOS CONEXIONES A LA VEZ sobre el contorno de un sitio (docs/disenos/vista-contorno.md, caso C309).
# Dos personas guardan en el mismo instante: entra uno, entero, y la otra se entera. Uno guarda el contorno mientras otra guarda los recorridos o
# la ficha del mismo sitio: entran los dos y ninguno espera sin fin.
# Uso: editar_contorno.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
VECES="${VECES:-12}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
id() { q -c "select gen_random_uuid()"; }

CO="$(id)"; ADM="$(id)"
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Editar Contorno')" \
  -c "insert into public.company_modules (company_id, module, enabled) values ('$CO', 'rondas', true) on conflict (company_id, module) do update set enabled = true" \
  -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
      values ('$ADM', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$ADM@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
  -c "insert into public.profiles (id, company_id, role, full_name, email) values ('$ADM', '$CO', 'company_admin', 'Admin Contorno', '$ADM@prueba.invalid')" > /dev/null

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
forma() { echo "[[14.599,-90.501],[14.599,-90.499],[$1,-90.499],[$1,-90.501]]"; }  # hasta dónde llega al norte
guardar() { echo "select public.save_site_outline('$S', '$(forma "$1")', true, '$MARCA');"; }
quitar() { echo "select public.save_site_outline('$S', null, false, '$MARCA');"; }
recorrido() { echo "select count(*) from public.save_patrol_points('$S', '[{\"name\": \"Punto\", \"map_lat\": 14.6001, \"map_lng\": -90.5}]');"; }
ficha() { echo "select count(*) from public.save_site('$S', jsonb_build_object('name', 'Otro nombre', 'lat', 14.6002, 'lng', -90.5, 'radius_m', 90, 'posts', jsonb_build_array(jsonb_build_object('name', 'Garita', 'cover_from', '00:00', 'cover_to', '00:00', 'shift_hours', 12, 'guards_required', 1))), false);"; }
# Un sitio nuevo con su contorno. Deja S y la MARCA con que lo leyó quien edita.
sitio() {
  S="$(id)"; MARCA="$(printf '' | md5sum | cut -d' ' -f1)"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Contorno ' || left('$S', 4), 14.6, -90.5, 100)" > /dev/null
  como "$(guardar 14.601)" 0 > "$TMP/s"
  MARCA="$(q -c "select set_config('request.jwt.claims', json_build_object('sub', '$ADM', 'role', 'authenticated')::text, false)" -c "select public.site_outline_view('$S') ->> 'marca'" | tail -1)"
}
hay() { q -c "select case when o.active then '' else 'quitado ' end || string_agg(c.lat::text, ' ' order by c.corner) from public.site_outlines o join public.site_outline_corners c using (site_id) where o.site_id = '$S' group by o.active"; }
queda() { [ "$(hay)" = "14.599 14.599 $1 $1" ]; }
carrera() { como "$1" 1.5 > "$TMP/a" & sleep 0.6; como "$2" 0 > "$TMP/b"; wait; A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"; }
otra() { echo "$1" | grep -q "Otra persona cambió el contorno"; }

sitio; t "C309 antes de empezar: el sitio tiene su contorno [$(cat "$TMP/s")]" "$(queda 14.601 && echo 1)"
carrera "$(guardar 14.602)" "$(guardar 14.603)"
t "C309 dos guardan a la vez: entra el primero y el segundo se entera [$A | $(echo "$B" | cut -c1-90)] $(hay)" "$([ "$A" = ok ] && otra "$B" && queda 14.602 && echo 1)"
sitio; carrera "$(quitar)" "$(guardar 14.603)"
t "C309 uno lo quita mientras otro lo cambia: queda quitado y el otro se entera [$A | $(echo "$B" | cut -c1-90)] $(hay)" "$([ "$A" = ok ] && otra "$B" && [ "$(hay)" = "quitado 14.599 14.599 14.601 14.601" ] && echo 1)"
sitio; carrera "$(guardar 14.602)" "$(recorrido)"
t "C309 guardar los recorridos en medio: espera su turno y entran los dos [$A | $B]" "$([ "$A$B" = okok ] && [ "$(q -c "select count(*) from public.patrol_points where site_id = '$S'")" = 1 ] && queda 14.602 && echo 1)"
for orden in "la ficha primero" "el contorno primero"; do
  sitio; if [ "$orden" = "la ficha primero" ]; then carrera "$(ficha)" "$(guardar 14.602)"; else carrera "$(guardar 14.602)" "$(ficha)"; fi
  t "C309 guardar la ficha del sitio en medio, $orden: entran los dos [$A | $B]" "$([ "$A$B" = okok ] && [ "$(q -c "select name from public.sites where id = '$S'")" = "Otro nombre" ] && queda 14.602 && echo 1)"
done
una=0; tec=0; mal=""
for i in $(seq "$VECES"); do
  sitio; a="$(guardar 14.602)"; b="$(guardar 14.603)"; como "$a" 0 > "$TMP/a" & como "$b" 0 > "$TMP/b" & como "$(recorrido)" 0 > "$TMP/c" & como "$(ficha)" 0 > "$TMP/d"; wait
  A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"; C="$(cat "$TMP/c")$(cat "$TMP/d")"
  grep -qE "deadlock|timeout" "$TMP/a" "$TMP/b" "$TMP/c" "$TMP/d" && tec=$((tec+1))
  if [ "$C" = okok ] && { { [ "$A" = ok ] && otra "$B" && queda 14.602; } || { [ "$B" = ok ] && otra "$A" && queda 14.603; }; }; then una=$((una+1)); else mal="[$A | $B | $C | $(hay)]"; fi
done
t "C309 $VECES veces en el mismo instante, con los recorridos y la ficha encima: queda un solo contorno, entero [errores técnicos: $tec] $mal" "$([ "$una" = "$VECES" ] && [ "$tec" = 0 ] && echo 1)"

echo "INFORME:$r"
