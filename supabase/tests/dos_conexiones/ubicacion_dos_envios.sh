#!/usr/bin/env bash
# DOS CONEXIONES A LA VEZ sobre el recorrido de un guarda (docs/disenos/ubicacion-real-del-guarda.md, caso C536).
# El teléfono manda, no le llega la respuesta y manda otra vez mientras el primero sigue en camino: cada lectura entra una sola vez, a los dos
# se les contesta lo mismo, y ninguno falla. Dos guardas a la vez no se esperan.
# Uso: ubicacion_dos_envios.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
VECES="${VECES:-12}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
id() { q -c "select gen_random_uuid()"; }

CO="$(id)"
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Dos Envíos')" \
  -c "insert into public.company_modules (company_id, module, enabled) values ('$CO', 'ubicacion', true) on conflict (company_id, module) do update set enabled = true" > /dev/null

# Un guarda que recibió hace dos horas en su propio sitio, con el aviso aceptado. Deja G; su llave es "llave-G".
guarda() {
  G="$(id)"; local s p; s="$(id)"; p="$(id)"
  q -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
        values ('$G', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$G@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
    -c "insert into public.profiles (id, company_id, role, full_name, username) values ('$G', '$CO', 'guard', 'Guarda', 'g' || left('$G', 8))" \
    -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$s', '$CO', 'Sitio ' || left('$s', 4), 14.6, -90.5, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name) values ('$p', '$CO', '$s', 'Garita')" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$G', '$s', '$CO')" \
    -c "insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key) values (encode(extensions.digest('llave-$G', 'sha256'), 'hex'), '$G', '$CO', '$G')" \
    -c "insert into private.guard_track_notice (guard_id, version, accepted_at) select '$G', notice_version, now() from private.track_limits()" \
    -c "insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, result, happened_at, created_at) values ('$CO', '$s', '$p', 'reception', '$G', 'ok', now() - interval '2 hours', now() - interval '2 hours')" \
    -c "insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, phone_key, perms) values (gen_random_uuid(), '$G', '$CO', '$s', now() - interval '1 hour', '$G', '{}')" > /dev/null
}
# Cinco lecturas seguidas, con el id que les puso el teléfono.
lecturas() { q -c "select jsonb_agg(jsonb_build_object('id', gen_random_uuid(), 'at', now() - make_interval(mins => i), 'age_s', i * 60, 'lat', 14.6 + i / 1e5, 'lng', -90.5, 'acc', 10, 'net', 'con')) from generate_series(1, 5) i"; }
# Un envío en su propia conexión: manda, espera $3 segundos y confirma. Imprime cuántas le dijo que guardó, o el error.
manda() { # guarda lecturas espera
  psql "$DB" -qAt 2>&1 <<SQL | grep -E "^[0-9]+$|ERROR" | head -1
    begin;
    set local role anon;
    set local lock_timeout = '15s';
    select count(*) from jsonb_each_text(public.guard_track_send('llave-$1', 1000, '$2', now()) -> 'lecturas') where value = 'guardada';
    select from pg_sleep($3);
    commit;
SQL
}
hay() { q -c "select count(*) from private.guard_track where guard_id = '$1'"; }

guarda; L="$(lecturas)"
manda "$G" "$L" 1.5 > "$TMP/a" & sleep 0.6; manda "$G" "$L" 0 > "$TMP/b"; wait
A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"
t "C536 el mismo envío otra vez, con el primero todavía en camino: a los dos se les dice que se guardaron, y hay una de cada una [$A | $B | $(hay "$G")]" "$([ "$A$B$(hay "$G")" = 555 ] && echo 1)"

guarda; UNO="$G"; L1="$(lecturas)"; guarda; L2="$(lecturas)"
manda "$UNO" "$L1" 3 > "$TMP/a" & sleep 0.6
ini="$(date +%s%N)"; B="$(manda "$G" "$L2" 0)"; ms=$(( ($(date +%s%N) - ini) / 1000000 )); wait; A="$(cat "$TMP/a")"
t "C536 dos guardas a la vez: ninguno espera al otro [$A | $B, $ms ms]" "$([ "$A$B" = 55 ] && [ "$ms" -lt 2000 ] && echo 1)"

una=0; mal=""
for i in $(seq "$VECES"); do
  guarda; L="$(lecturas)"
  for k in 1 2 3; do manda "$G" "$L" 0 > "$TMP/$k" & done; wait
  x="$(cat "$TMP/1" "$TMP/2" "$TMP/3" | tr '\n' ' ')$(hay "$G")"
  if [ "$x" = "5 5 5 5" ]; then una=$((una+1)); else mal="[$x]"; fi
done
t "C536 $VECES veces, el mismo envío tres veces en el mismo instante: ni error ni duplicado $mal" "$([ "$una" = "$VECES" ] && echo 1)"

echo "INFORME:$r"
