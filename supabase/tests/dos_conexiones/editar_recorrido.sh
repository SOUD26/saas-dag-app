#!/usr/bin/env bash
# DOS CONEXIONES A LA VEZ sobre los puntos de ronda de un sitio (docs/disenos/vista-editar-recorridos.md, casos C111 y C112).
# C111: dos personas guardan el recorrido en el mismo instante. Entra una sola lista, y la otra persona se entera.
# C112: en medio de un Guardar alguien confirma un punto con GPS, cambia su código o quita el puesto. Ninguno de los dos se pierde sin
# avisar, no queda un punto en un puesto quitado y ninguno espera sin fin.
# Uso: editar_recorrido.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
VECES="${VECES:-12}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
id() { q -c "select gen_random_uuid()"; }

CO="$(id)"; ADM="$(id)"
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Editar Recorrido')" \
  -c "insert into public.company_modules (company_id, module, enabled) values ('$CO', 'rondas', true) on conflict (company_id, module) do update set enabled = true" \
  -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
      values ('$ADM', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$ADM@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
  -c "insert into public.profiles (id, company_id, role, full_name, email) values ('$ADM', '$CO', 'company_admin', 'Admin Edita', '$ADM@prueba.invalid')" > /dev/null

# Un sitio nuevo con Garita, dos puntos suyos, y la marca con la que los leyó quien edita. Deja S, GARITA, P1, P2 y MARCA.
sitio() {
  S="$(id)"; GARITA="$(id)"; P1="$(id)"; P2="$(id)"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Editar ' || left('$S', 4), 14.6, -90.5, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name) values ('$GARITA', '$CO', '$S', 'Garita')" \
    -c "insert into public.patrol_points (id, company_id, site_id, post_id, name, code, sort_order) values ('$P1', '$CO', '$S', '$GARITA', 'Uno', private.patrol_new_code(), 1), ('$P2', '$CO', '$S', '$GARITA', 'Dos', private.patrol_new_code(), 2)" > /dev/null
  MARCA="$(q -c "select private.patrol_points_mark('$S')")"
}
# Una orden como el administrador, en su propia conexión: la hace, espera $2 segundos sin confirmar y confirma. Imprime "ok" o el rechazo.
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
guardar() { # nombre nuevo del primer punto
  echo "select count(*) from public.save_patrol_points('$S', '[{\"id\": \"$P1\", \"name\": \"$1\", \"post_id\": \"$GARITA\"}, {\"id\": \"$P2\", \"name\": \"Dos\", \"post_id\": \"$GARITA\"}, {\"id\": \"$(id)\", \"name\": \"Nuevo $1\", \"post_id\": \"$GARITA\", \"map_lat\": 14.6001, \"map_lng\": -90.5}]', '$MARCA');"; }
confirmar() { echo "select (public.patrol_point_locate('$P1', 14.6002, -90.5, 5)).id;"; }
codigo() { echo "select public.patrol_regenerate_code('$P1');"; }
# Quitar el puesto como lo hace la ficha del sitio: guardarla con otro puesto en su lugar.
quitar() { echo "select public.save_site('$S', jsonb_build_object('name', 'Editar ' || left('$S', 4), 'lat', 14.6, 'lng', -90.5, 'radius_m', 100, 'posts', jsonb_build_array(jsonb_build_object('name', 'Patio', 'cover_from', '07:00', 'cover_to', '19:00'))));"; }
puntos() { q -c "select string_agg(name || case when lat is not null then ' confirmado' else '' end || case when post_id is null then ' sin puesto' else '' end, ', ' order by sort_order, name) from public.patrol_points where site_id = '$S'"; }
# $1 empieza y tarda en confirmar; $2 llega en medio. Deja A y B con lo que contestó cada uno.
carrera() { como "$1" 1.5 > "$TMP/a" & sleep 0.6; como "$2" 0 > "$TMP/b"; wait; A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"; }

sitio; carrera "$(guardar Ana)" "$(guardar Beto)"
t "C111 dos guardan a la vez: entra la primera y la segunda se entera [$A | $(echo "$B" | cut -c1-80)] $(puntos)" \
  "$([ "$A" = ok ] && echo "$B" | grep -q "Otra persona cambió los puntos" && [ "$(puntos)" = "Ana, Dos, Nuevo Ana" ] && echo 1)"
dos=0; mal=""
for i in $(seq "$VECES"); do
  sitio; a="$(guardar Ana)"; b="$(guardar Beto)"; como "$a" 0 > "$TMP/a" & como "$b" 0 > "$TMP/b"; wait
  A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"; q="$(puntos)"
  if [ "$A" = ok ] && [ "$B" != ok ] && [ "$q" = "Ana, Dos, Nuevo Ana" ]; then dos=$((dos+1)); elif [ "$B" = ok ] && [ "$A" != ok ] && [ "$q" = "Beto, Dos, Nuevo Beto" ]; then dos=$((dos+1)); else mal="[$A | $B | $q]"; fi
done
t "C111 $VECES veces en el mismo instante: siempre queda una sola lista, entera $mal" "$([ "$dos" = "$VECES" ] && echo 1)"

sitio; antes="$(q -c "select code from public.patrol_points where id = '$P1'")"
carrera "$(guardar Ana)" "$(confirmar)"
t "C112 confirman un punto en medio de un Guardar: quedan los dos cambios [$A | $B] $(puntos)" "$([ "$A$B" = okok ] && [ "$(puntos)" = "Ana confirmado, Dos, Nuevo Ana" ] && echo 1)"
sitio; antes="$(q -c "select code from public.patrol_points where id = '$P1'")"
carrera "$(guardar Ana)" "$(codigo)"
t "C112 cambian un código en medio de un Guardar: quedan los dos cambios [$A | $B]" "$([ "$A$B" = okok ] && [ "$(puntos)" = "Ana, Dos, Nuevo Ana" ] && [ "$(q -c "select code from public.patrol_points where id = '$P1'")" != "$antes" ] && echo 1)"
sitio; carrera "$(confirmar)" "$(guardar Ana)"
t "C112 Guardar llega en medio de una confirmación: espera y dice que cambió [$A | $(echo "$B" | cut -c1-60)] $(puntos)" \
  "$([ "$A" = ok ] && echo "$B" | grep -q "Otra persona cambió los puntos" && [ "$(puntos)" = "Uno confirmado, Dos" ] && echo 1)"
sitio; carrera "$(guardar Ana)" "$(quitar)"
t "C112 quitan el puesto en medio de un Guardar: sus puntos quedan sin puesto, también el nuevo [$A | $B] $(puntos)" \
  "$([ "$A$B" = okok ] && [ "$(puntos)" = "Ana sin puesto, Dos sin puesto, Nuevo Ana sin puesto" ] && echo 1)"
sitio; carrera "$(quitar)" "$(guardar Ana)"
t "C112 Guardar llega en medio de quitar el puesto: espera y se rechaza [$A | $(echo "$B" | cut -c1-80)] $(puntos)" \
  "$([ "$A" = ok ] && echo "$B" | grep -q "no es de este sitio" && [ "$(puntos)" = "Uno sin puesto, Dos sin puesto" ] && echo 1)"
tec=0; huerfanos=0
for i in $(seq "$VECES"); do
  sitio; a="$(guardar Ana)"; como "$a" 0 > "$TMP/a" & como "$(quitar)" 0 > "$TMP/b" & como "$(confirmar)" 0 > "$TMP/c"; wait
  grep -qE "deadlock|timeout" "$TMP/a" "$TMP/b" "$TMP/c" && tec=$((tec+1))
  huerfanos=$((huerfanos + $(q -c "select count(*) from public.patrol_points p join public.site_posts sp on sp.id = p.post_id where p.site_id = '$S' and not sp.active")))
done
t "C112 $VECES veces los tres a la vez: nadie espera sin fin y ningún punto queda en un puesto quitado [errores técnicos: $tec | puntos en un puesto quitado: $huerfanos]" "$([ "$tec$huerfanos" = 00 ] && echo 1)"

echo "INFORME:$r"
