#!/usr/bin/env bash
# Atender un pánico desde la pantalla bloqueada con el caso OCUPADO (C34 de docs/disenos/atender-avisa-antes-de-callar.md).
# Entra por HTTP, como el teléfono: el plazo escrito en public.panic_answer (8 s) lo aplica PostgREST, la puerta que usa Supabase.
# Con psql ese plazo no cambia nada de la llamada, y la prueba no probaría nada. Una llamada sin sesión tiene 3 s, como en la real.
# Uso: atender_avisa_antes.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas.
set -u
DB="${1:?falta la url de la base}"
VERSION=v12.2.3; SUMA=9f71269e61ac3a940281e93ff415760f5957e430e475ba4c3889f3ede7d5527c
PUERTO="${PUERTO_API:-3917}"; API="http://127.0.0.1:$PUERTO"
TMP="$(mktemp -d)"; PG=""
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
limpiar() { [ -n "$PG" ] && kill "$PG" 2>/dev/null; q -c "alter role anon reset statement_timeout" -c "revoke anon from current_user" >/dev/null; rm -rf "$TMP"; }
trap limpiar EXIT
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }

# ── PostgREST, con versión y suma fijas. ──
curl -sSLf --retry 5 --retry-all-errors --retry-delay 3 -o "$TMP/p.tar.xz" \
  "https://github.com/PostgREST/postgrest/releases/download/$VERSION/postgrest-$VERSION-linux-static-x64.tar.xz" || { echo "ERROR: no se pudo bajar PostgREST"; exit 1; }
echo "$SUMA  $TMP/p.tar.xz" | sha256sum -c --quiet || { echo "ERROR: PostgREST no es el esperado"; exit 1; }
tar -xJf "$TMP/p.tar.xz" -C "$TMP" || exit 1
arrancar() {
  [ -n "$PG" ] && { kill "$PG" 2>/dev/null; wait "$PG" 2>/dev/null; }
  PGRST_DB_URI="$DB" PGRST_DB_SCHEMAS=public PGRST_DB_ANON_ROLE=anon PGRST_SERVER_HOST=127.0.0.1 PGRST_SERVER_PORT="$PUERTO" PGRST_LOG_LEVEL=crit \
    "$TMP/postgrest" >"$TMP/api.log" 2>&1 & PG=$!
  for _ in $(seq 60); do [ "$(curl -s -o /dev/null -w '%{http_code}' "$API/rpc/zz_plazo" -H 'Content-Type: application/json' -d '{}')" = 200 ] && return 0; sleep 0.5; done
  echo "ERROR: PostgREST no arrancó"; tail -3 "$TMP/api.log"; exit 1
}

# ── Beto pide auxilio; Ana es la supervisora y Carlos monitoreo. ──
read -r E ANA CARLOS <<<"$(q <<'SQL' | tail -1
create temp table x as select gen_random_uuid() co, gen_random_uuid() s, gen_random_uuid() garita, gen_random_uuid() ana, gen_random_uuid() carlos, gen_random_uuid() beto, gen_random_uuid() e;
insert into public.companies (id, name) select co, 'Empresa Atender' from x;
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}' from x, unnest(array[ana, carlos, beto]) u;
insert into public.profiles (id, company_id, role, full_name, username, email)
select ana, co, 'supervisor'::public.app_role, 'Ana', null, ana || '@prueba.invalid' from x union all
select carlos, co, 'monitoreo', 'Carlos', null, carlos || '@prueba.invalid' from x union all
select beto, co, 'guard', 'Beto', 'at' || left(beto::text, 8), null from x;
insert into public.sites (id, company_id, name, lat, lng, radius_m) select s, co, 'Casa', 14.6, -90.5, 100 from x;
insert into public.supervisor_sites (supervisor_id, site_id, company_id) select ana, s, co from x;
insert into public.guard_sites (guard_id, site_id, company_id) select beto, s, co from x;
insert into public.site_posts (id, company_id, site_id, name) select garita, co, s, 'Garita' from x;
insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id) select co, s, garita, 'reception', beto from x;
insert into auth.sessions (id, user_id) select u, u from x, unnest(array[ana, carlos]) u;
insert into public.device_tokens (user_id, company_id, token, session_id) select u, co, 'ficha-' || u, u from x, unnest(array[ana, carlos]) u;
grant select on x to authenticated;
select set_config('request.jwt.claims', json_build_object('sub', beto, 'role', 'authenticated')::text, false) from x;
set role authenticated;
select public.trigger_panic(e, s) from x;
reset role;
-- Solo de esta prueba: una llamada que tarda lo que se le pida, sin plazo propio.
create function public.zz_plazo(s double precision default 0) returns text language plpgsql as $f$ begin perform pg_sleep(s); return current_setting('statement_timeout'); end $f$;
grant execute on function public.zz_plazo(double precision) to anon;
-- Como en la base real: 3 s para quien no tiene sesión. PostgREST lee ese plazo de los roles de quien se conecta.
alter role anon set statement_timeout = '3s';
grant anon to current_user;
select e || ' ' || ana || ' ' || carlos from x;
SQL
)"
[ -n "${CARLOS:-}" ] || { echo "ERROR preparando: $E"; exit 1; }
llave() { q -c "select data ->> 'answer_key' from public.push_outbox where user_id = '$1' and kind = 'panic' and subject_id = '$E' limit 1"; }
# El teléfono: manda la respuesta por HTTP. Deja lo que contestó en $TMP/$1 y el estado y los segundos en $TMP/$1.s
manda() { curl -s -m 12 -o "$TMP/$1" -w '%{http_code} %{time_total}' "$API/rpc/panic_answer" -H 'Content-Type: application/json' \
  -d "{\"p_event\":\"$E\",\"p_key\":\"$2\",\"p_answer\":\"attend\"}" > "$TMP/$1.s"; }
# Otra tarea tiene tomado ese pánico $1 segundos.
ocupa() { q -c "begin; select 1 from public.panic_events where id = '$E' for update; select pg_sleep($1); rollback;" >/dev/null & sleep 0.7; }
tardo() { awk -v a="$(cut -d' ' -f2 "$TMP/$1.s")" -v d="$2" -v h="$3" 'BEGIN { print (a >= d && a < h) ? 1 : 0 }'; }
KA="$(llave "$ANA")"; KC="$(llave "$CARLOS")"

arrancar
curl -s -m 12 -o "$TMP/z" "$API/rpc/zz_plazo" -H 'Content-Type: application/json' -d '{"s":5}'
t "C34 una llamada sin sesión y sin plazo propio se corta a los 3 s  [$(cut -c1-60 "$TMP/z")]" "$(grep -q '"57014"' "$TMP/z" && echo 1 || echo 0)"

# Sin el plazo escrito en la función, el caso ocupado corta la respuesta: es lo que ese plazo evita.
q -c "alter function public.panic_answer(uuid, text, text) reset statement_timeout" >/dev/null; arrancar
ocupa 5; manda sin "$KA"; wait $!
t "C34 sin su plazo, la puerta se corta a los 3 s: error 500 de la base  [$(cat "$TMP/sin.s") $(cut -c1-60 "$TMP/sin")]" "$(grep -q '^500 ' "$TMP/sin.s" && grep -q '"57014"' "$TMP/sin" && tardo sin 2 4)"
q -c "alter function public.panic_answer(uuid, text, text) set statement_timeout = '8s'" >/dev/null; arrancar

ocupa 5; manda ana "$KA"; wait $!
t "C34 con el caso ocupado 5 s, la puerta espera y registra  [$(cat "$TMP/ana.s") $(cat "$TMP/ana")]" "$(grep -q '^200 ' "$TMP/ana.s" && grep -q '"registrado"' "$TMP/ana" && tardo ana 3.5 7)"
t "C34 y quedó en la base, a nombre de Ana" "$(q -c "select (attended_by = '$ANA')::int from public.panic_events where id = '$E'")"

# Lo que el teléfono sabe leer por HTTP: el rechazo trae su código, 42501, y no es un error 500.
manda carlos "$KC"
t "C10 Carlos, después: ya lo atiende Ana  [$(cat "$TMP/carlos.s") $(cat "$TMP/carlos")]" "$(grep -q '"otro"' "$TMP/carlos" && grep -q '"Ana"' "$TMP/carlos" && echo 1 || echo 0)"
manda falsa "$ANA.$(printf '0%.0s' $(seq 64))"
t "C22 llave falsa: rechazo con código 42501  [$(cat "$TMP/falsa.s") $(cut -c1-70 "$TMP/falsa")]" "$(grep -q '^40[13] ' "$TMP/falsa.s" && grep -q '"42501"' "$TMP/falsa" && echo 1 || echo 0)"

echo "RESULTADO:$r"
