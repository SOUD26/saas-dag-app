#!/usr/bin/env bash
# DOS CONEXIONES A LA VEZ sobre una ronda que se cierra (docs/disenos/ronda-completa.md, caso C18 y "Publicación con gente adentro").
# Quitan un punto, entra una lectura y el reloj cierra la ronda, todo al mismo tiempo: la alerta, el total y los puntos guardados dicen lo
# mismo y nadie espera sin fin. Al final se publica la migración con una lectura a medias, y ni la lectura ni sus puntos se pierden.
# Uso: ronda_y_puntos.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
VECES="${VECES:-12}"
MIGRACION="$RAIZ/supabase/migrations/20261226064100_ronda_completa.sql"
q() { psql "$DB" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
id() { q -c "select gen_random_uuid()"; }

CO="$(id)"; BETO="$(id)"
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Ronda A La Vez')" \
  -c "insert into public.company_modules (company_id, module, enabled) values ('$CO', 'rondas', true) on conflict (company_id, module) do update set enabled = true" \
  -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
      values ('$BETO', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$BETO@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
  -c "insert into public.profiles (id, company_id, role, full_name, username) values ('$BETO', '$CO', 'guard', 'Beto', 'g' || left('$BETO', 8))" > /dev/null

# Un sitio nuevo con Beto en Garita, los puntos A, B y C, y una ronda que ya venció con A y B leídos. Deja S, GA, A, B, C, CC (el código de C) y RR.
sitio() {
  S="$(id)"; GA="$(id)"; A="$(id)"; B="$(id)"; C="$(id)"; RR="$(id)"; CC="$(tr -d - <<< "$C" | cut -c1-16 | tr a-f A-F)"
  q -c "update public.patrol_settings set enabled = false where company_id = '$CO'" \
    -c "insert into public.sites (id, company_id, name, lat, lng, radius_m, status) values ('$S', '$CO', 'Ronda ' || left('$S', 4), 14.6, -90.5, 200, 'approved')" \
    -c "insert into public.site_posts (id, company_id, site_id, name) values ('$GA', '$CO', '$S', 'Garita')" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id, post_id) values ('$BETO', '$S', '$CO', '$GA')" \
    -c "insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at) values ('$CO', '$S', '$GA', 'reception', '$BETO', now() - interval '5 hours', now() - interval '5 hours')" \
    -c "insert into public.patrol_points (id, company_id, site_id, post_id, name, code, sort_order) values ('$A', '$CO', '$S', '$GA', 'Portón', private.patrol_new_code(), 1), ('$B', '$CO', '$S', '$GA', 'Piscina', private.patrol_new_code(), 2), ('$C', '$CO', '$S', '$GA', 'Bodega', '$CC', 3)" \
    -c "insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, method, gps_mode) values ('$S', '$CO', true, now(), 720, 60, true, 'qr', 'validate')" \
    -c "insert into public.patrol_rounds (id, company_id, site_id, post_id, zoned, guard_id, due_at, expires_at) values ('$RR', '$CO', '$S', '$GA', true, '$BETO', now() - interval '40 minutes', now() - interval '6 minutes')" \
    -c "insert into public.patrol_scans (id, company_id, site_id, round_id, point_id, guard_id, scanned_at, method) select gen_random_uuid(), '$CO', '$S', '$RR', x, '$BETO', now() - interval '20 minutes', 'qr' from unnest(array['$A', '$B']::uuid[]) x" > "$TMP/sitio" \
    || { echo "INFORME: FALLA no se pudo armar el sitio: $(grep -m1 ERROR "$TMP/sitio")"; exit 1; }
}
# Una orden en su propia conexión: la hace, espera $2 segundos sin confirmar y confirma. Imprime "ok" o el rechazo.
hace() {
  psql "${3:-$DB}" -qAtX 2>&1 <<SQL | grep -E "^ok$|ERROR" | head -1
    begin;
    set local lock_timeout = '15s';
    $1
    select pg_sleep($2);
    commit;
    select 'ok';
SQL
}
lee() {
  echo "select set_config('request.jwt.claims', json_build_object('sub', '$BETO', 'role', 'authenticated')::text, true);
        set local role authenticated;
        select public.patrol_scan(gen_random_uuid(), '$CC', 14.6, -90.5, now() - interval '10 minutes', null, 8, false);"; }
quita="update public.patrol_points set active = false where id = "
reloj="select private.patrol_tick();"
# Cómo quedó: estado, total, cuántos puntos guardó, cuántos distintos se leyeron, y lo que dice la alerta de los puntos.
quedo() { q -c "select r.status || ' de ' || r.points_total || ', guardó ' || cardinality(r.point_ids) || ', leídos ' || (select count(distinct x.point_id) from public.patrol_scans x where x.round_id = r.id)
    || ' | ' || coalesce((select string_agg((regexp_match(a.detail, '\d+ de \d+ puntos? · faltan: [^·]+[^· ]'))[1] || case when a.detail like '%por revisar%' then ' · por revisar' else '' end, ' + ') from public.alerts a where a.site_id = r.site_id and a.source = 'round'), 'sin alerta')
  from public.patrol_rounds r where r.id = '$RR'"; }
# $1 empieza y tarda en confirmar; $2 llega en medio. Deja X e Y con lo que contestó cada uno.
carrera() { hace "$1" 1.5 > "$TMP/x" & sleep 0.6; hace "$2" 0 > "$TMP/y"; wait; X="$(cat "$TMP/x")"; Y="$(cat "$TMP/y")"; Q="$(quedo)"; }
INCOMPLETA="missed de 3, guardó 3, leídos 2 | 2 de 3 puntos · faltan: Bodega"

sitio; carrera "$quita '$C';" "$reloj"
t "C18 el reloj cierra mientras quitan C: 2 de 3 en la alerta y en la ronda [$X | $Y | $Q]" "$([ "$X$Y" = okok ] && [ "$Q" = "$INCOMPLETA" ] && echo 1)"
sitio; carrera "$reloj" "$quita '$C';"
t "C18 quitan C mientras el reloj cierra: lo mismo [$X | $Y | $Q]" "$([ "$X$Y" = okok ] && [ "$Q" = "$INCOMPLETA" ] && echo 1)"
sitio; carrera "$(lee)" "$reloj"
t "C18 el reloj llega con la lectura de C a medias: la espera, y queda hecha sin alerta [$X | $Y | $Q]" "$([ "$X$Y" = okok ] && [ "$Q" = "done de 3, guardó 3, leídos 3 | sin alerta" ] && echo 1)"
sitio; carrera "$reloj" "$(lee)"
t "C18 la lectura de C llega mientras el reloj cierra: no se pierde y la alerta queda por revisar [$X | $Y | $Q]" "$([ "$X$Y" = okok ] && [ "$Q" = "missed de 3, guardó 3, leídos 3 | 2 de 3 puntos · faltan: Bodega · por revisar" ] && echo 1)"
sitio; carrera "$quita '$C';" "$(lee)"
t "C18 la lectura de C llega mientras lo quitan: cuenta y la ronda queda hecha [$X | $Y | $Q]" "$([ "$X$Y" = okok ] && [ "$Q" = "done de 3, guardó 3, leídos 3 | sin alerta" ] && echo 1)"

tec=0; mal=""
for i in $(seq "$VECES"); do
  sitio; l="$(lee)"
  hace "$quita '$C';" 0 > "$TMP/1" & hace "$reloj" 0 > "$TMP/2" & hace "$l" 0 > "$TMP/3" & hace "$quita '$A';" 0 > "$TMP/4"; wait
  [ "$(cat "$TMP/1" "$TMP/2" "$TMP/3" "$TMP/4" | tr -d '\n')" = okokokok ] || tec=$((tec+1))
  Q="$(quedo)"
  case "$Q" in
    "done de 3, guardó 3, leídos 3 | sin alerta") ;;
    "missed de 3, guardó 3, leídos 3 | 2 de 3 puntos · faltan: Bodega · por revisar" | "missed de 3, guardó 3, leídos 3 | 2 de 3 puntos · faltan: Bodega (lo quitaron con la ronda abierta) · por revisar") ;;
    *) mal="$mal [$Q]";;
  esac
done
t "C18 $VECES veces todos a la vez: nadie espera sin fin y las cuentas siempre coinciden [errores técnicos: $tec]$mal" "$([ "$tec" = 0 ] && [ -z "$mal" ] && echo 1)"

# Publicar con gente adentro: una ronda en curso de las de antes (sin puntos anotados), con A leído y ya quitado, y Beto leyendo C.
sitio
q -c "update public.patrol_rounds set due_at = now() - interval '20 minutes', expires_at = now() + interval '30 minutes' where id = '$RR'" -c "delete from public.patrol_scans where round_id = '$RR' and point_id = '$B'" -c "$quita '$A'" > /dev/null
cat > "$TMP/antes.sql" <<SQL
drop trigger patrol_round_points on public.patrol_rounds;
update public.patrol_rounds set point_ids = null, points_total = 2 where id = '$RR';
SQL
copia publicar_ronda "$TMP/antes.sql"
hace "$(lee)" 4 "$COPIA" > "$TMP/x" & sleep 0.6; t0="$(ms)"
psql "$COPIA" -qAtX -v ON_ERROR_STOP=1 -1 -f "$MIGRACION" > "$TMP/y" 2>&1; rc=$?; tardo=$(( $(ms) - t0 )); wait
ESPERO="$(grep -c "ocupada: intento" "$TMP/y")"
Q="$(psql "$COPIA" -qAtX -c "select r.status || ' de ' || r.points_total || ', con A ' || ('$A' = any (r.point_ids)) || ', leídos ' || (select count(distinct x.point_id) from public.patrol_scans x where x.round_id = r.id and x.point_id = any (r.point_ids)) from public.patrol_rounds r where r.id = '$RR'")"
t "Publicar con una lectura a medias: suelta, vuelve a intentar, y no pierde ni la lectura ni el punto quitado [$(cat "$TMP/x") | intentos fallidos: $ESPERO, $tardo ms | $Q]" \
  "$([ "$(cat "$TMP/x")" = ok ] && [ "$rc" = 0 ] && [ "$ESPERO" -ge 1 ] && [ "$Q" = "pending de 3, con A true, leídos 2" ] && echo 1)"
echo "INFORME:$r"
