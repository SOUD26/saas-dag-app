#!/usr/bin/env bash
# Prueba con CONEXIONES SEPARADAS: el latido del guarda queda guardado aunque algo de lo que viene después esté frenado
# (docs/disenos/el-latido-se-guarda-primero.md, casos C2, C3, C4, C14, C18 y C19; los demás, en latido_primero.sql).
# Con el código anterior C3, C4, C18 y C19 fallan: a los 3 s el envío daba error y el latido no quedaba.
# Uso: latido_con_la_base_frenada.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   VECES=20  cuántas veces se repite cada cruce de C14
set -u
DB="${1:?falta la url de la base}"; VECES="${VECES:-20}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
COMUN="$(cd "$(dirname "$0")" && pwd)/comun"
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
q -c "grant usage on schema extensions to public" -f "$COMUN/latido.sql" -c "create table latido.casos (n text primary key, c latido.caso, k2 uuid, tk2 text) with (autovacuum_enabled = false)" > "$TMP/prep" || { echo "INFORME: FALLA no se pudo preparar: $(grep -m1 ERROR "$TMP/prep")"; exit 1; }
nuevo() { q -c "insert into latido.casos select '$1', latido.caso()" -c "update latido.casos set k2 = gen_random_uuid() where n = '$1'" -c "update latido.casos set tk2 = latido.llave((c).g, k2) where n = '$1'" > /dev/null; }
de() { q -c "select $2 from latido.casos where n = '$1'"; }                      # un dato de ese caso
id() { cat /proc/sys/kernel/random/uuid; }
late() { q -c "set statement_timeout = '${PLAZO:-3s}'" -c "select latido.late(c, '$2'${3:+, $3}) from latido.casos where n = '$1'" | grep -m1 -E '^\{|ERROR'; }  # caso, id, (opcional) más datos
guardado() { q -c "select count(*) from public.guard_beats where id = '$1'"; }
pendientes() { q -c "select count(*) from public.guard_beats b join latido.casos x on (x.c).g = b.guard_id where x.n = '$1' and not b.settled"; }
reloj() { q ${1:+-c "set statement_timeout = '$1'"} -c "call private.beat_finish()" 2>&1 | grep ERROR; }
# Otra persona o tarea tiene tomado algo de ese caso durante unos segundos.
frena() {  # caso, qué, segundos
  rm -f "$TMP/frenado"
  { echo "begin; $2"; echo "\\! touch $TMP/frenado"; echo "select pg_sleep($3); rollback;"; } | sed "s/\bCASO\b/from latido.casos where n = '$1'/" | psql "$DB" -qAt -v ON_ERROR_STOP=1 > "$TMP/freno" 2>&1 &
  FRENO=$!; for i in $(seq 200); do [ -e "$TMP/frenado" ] && break; sleep 0.02; done
}

# ── C2: el mismo latido dos veces ──
nuevo c2; a="$(id)"; late c2 "$a" "p_mock => true" > "$TMP/a" & late c2 "$a" "p_mock => true" > "$TMP/b"; wait
t "C2 el mismo latido a la vez: queda uno y a la segunda se le contesta que ya estaba" "$([ "$(guardado "$a")" = 1 ] && [ "$(cat "$TMP/a" "$TMP/b" | grep -c '"already": true')" = 1 ] && [ "$(cat "$TMP/a" "$TMP/b" | grep -c '"on_post": true')" = 1 ] && echo 1)"
j="$(late c2 "$a" "p_mock => true")"
t "C2 ... y si llega después, igual y sin repetir el aviso $j" "$([[ "$j" == *'"already": true'* ]] && [ "$(guardado "$a")" = 1 ] && [ "$(de c2 "(select count(*) from public.alerts a where a.guard_id = (c).g)")" = 1 ] && echo 1)"

# ── C3 y C4: algo de la segunda parte está frenado ──
frenado() {  # número y nombre, caso, qué se frena, (opcional) datos del latido, (opcional) qué se arma antes
  nuevo "$2"; late "$2" "$(id)" > /dev/null; q -c "update public.guard_presence set last_beat_at = now() - interval '5 minutes', happened_at = now() - interval '5 minutes' where guard_id = $(de "$2" "quote_literal((c).g)")" > /dev/null
  [ -n "${5:-}" ] && { q -c "$5" > "$TMP/arma" || t "$1: no se armó: $(grep -m1 ERROR "$TMP/arma")" 0; }
  local a j visto; a="$(id)"; frena "$2" "$3" 5; j="$(late "$2" "$a" "${4:-}")"
  visto="$(de "$2" "(select last_beat_at > now() - interval '20 seconds' from public.guard_presence where guard_id = (c).g)")"
  local sigue; kill -0 $FRENO 2>/dev/null && sigue=1 || sigue=
  t "$1: contesta guardado, el latido queda y el guarda sale visto ahora $j$(grep -m1 ERROR "$TMP/freno")" \
    "$([ -n "$sigue" ] && [[ "$j" == *'"kept": true'* && "$j" == *'"stored": true'* ]] && [ "$(guardado "$a")" = 1 ] && [ "$visto" = t ] && [ "$(pendientes "$2")" = 1 ] && echo 1)"
  wait $FRENO; reloj > "$TMP/reloj"
  t "$1: al soltarse, el reloj lo termina $(cat "$TMP/reloj")" "$([ "$(pendientes "$2")" = 0 ] && echo 1)"
}
frenado "C3 candado de la persona" c3 "select private.post_person_lock((c).g) CASO;"
frenado "C4 teléfono del turno" c4_telefono "select 1 from private.guard_duty_phone where guard_id = (select (c).g CASO) for update;"
EVA="update latido.casos set c = latido.va_en_camino(c) where n = 'c4_sitio'"
frenado "C4 sitio y puesto de quien va en camino" c4_sitio "select private.cover_lock((c).s) CASO;" "" "$EVA"
frenado "C4 lista de teléfonos de la empresa" c4_lista "select 1 from public.company_phones where company_id = (select (c).co CASO) for update;" "" \
  "insert into public.company_phones (company_id, phone_key, label, status) select (c).co, (c).k, 'Garita', 'approved' from latido.casos where n = 'c4_lista'"
frenado "C4 alertas" c4_alertas "lock table public.alerts in access exclusive mode;"
frenado "C4 regresos" c4_regresos "lock table public.alert_returns in access exclusive mode;" "" \
  "insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind, created_at)
   select (c).co, (c).s, (c).g, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'prueba', 'sin_senales', now() - interval '1 minute' from latido.casos where n = 'c4_regresos'"

# ── C19: el plazo se vence armando la respuesta ──
nuevo c19; a="$(id)"; q -qAt -c "select pg_get_functiondef('private.guard_perms_missing'::regproc)" > "$TMP/arma.sql"
q -c "create or replace function private.guard_perms_missing(p jsonb) returns text[] language plpgsql as \$\$ begin perform pg_sleep(6); return '{}'; end \$\$" > "$TMP/lenta"
j="$(late c19 "$a")"; q -f "$TMP/arma.sql" > /dev/null
t "C19 el plazo se vence armando la respuesta: guardado y contestado $j $(cat "$TMP/lenta")" "$([[ "$j" == *'"kept": true'* ]] && [ "$(guardado "$a")" = 1 ] && [ "$(pendientes c19)" = 1 ] && echo 1)"
reloj; t "C19 ... y el reloj lo termina" "$([ "$(pendientes c19)" = 0 ] && echo 1)"

# ── C14: de qué teléfono es el turno, con dos a la vez ──
OTRO="p_k => k2, p_tk => tk2"
cruce() {  # nombre, qué se arma antes, posición del segundo
  local i a b ja jb si no malos="" uno=0 dos=0; for i in $(seq "$VECES"); do
    nuevo "$1$i"; [ -n "$2" ] && { late "$1$i" "$(id)" > /dev/null; q -c "${2//CASO/$1$i}" > "$TMP/arma" || malos="$malos no se armó: $(grep -m1 ERROR "$TMP/arma")"; }
    a="$(id)"; b="$(id)"; late "$1$i" "$a" > "$TMP/a" & late "$1$i" "$b" "$OTRO" > "$TMP/b"; wait
    ja="$(cat "$TMP/a")"; jb="$(cat "$TMP/b")"
    if [[ "$ja" == *'"stored": true'* && "$jb" == *'"other_phone": true'* ]]; then si="$a"; no="$b"; uno=$((uno+1)); llave="(c).k"
    elif [[ "$jb" == *'"stored": true'* && "$ja" == *'"other_phone": true'* ]]; then si="$b"; no="$a"; dos=$((dos+1)); llave=k2
    else malos="$malos [$ja | $jb]"; continue; fi
    [ "$(guardado "$si")$(guardado "$no")" = 10 ] && [ "$(de "$1$i" "(select phone_key = $llave from private.guard_duty_phone where guard_id = (c).g) and (select phone_key = $llave from public.guard_presence where guard_id = (c).g)")" = t ] \
      || malos="$malos [el turno no quedó en quien recibió el sí]"
  done
  t "$3, $VECES veces: siempre uno sí y otro no, y el turno y la ubicación son de quien recibió el sí ($uno y $dos)$malos" "$([ -z "$malos" ] && [ $((uno + dos)) = "$VECES" ] && echo 1)"
}
cruce nuevos "" "C14 dos teléfonos nuevos a la vez"
cruce callado "update private.guard_duty_phone set since = now() - interval '10 minutes' where guard_id = (select (c).g from latido.casos where n = 'CASO'); update public.guard_beats set received_at = received_at - interval '10 minutes', happened_at = happened_at - interval '10 minutes' where guard_id = (select (c).g from latido.casos where n = 'CASO'); update public.guard_presence set last_beat_at = last_beat_at - interval '10 minutes', happened_at = happened_at - interval '10 minutes' where guard_id = (select (c).g from latido.casos where n = 'CASO')" \
  "C14 el del turno, callado 10 minutos, reporta a la vez que otro lo toma"
# El turno pasa a otro teléfono mientras el latido espera el candado.
nuevo pasa; late pasa "$(id)" > /dev/null; antes="$(de pasa "(select row(p.*)::text from public.guard_presence p where p.guard_id = (c).g)")"; a="$(id)"
{ echo "begin; select 1 from private.guard_duty_phone where guard_id = (select (c).g from latido.casos where n = 'pasa') for update;"; echo "\\! touch $TMP/pasando"
  echo "select pg_sleep(1.5); update private.guard_duty_phone set phone_key = (select k2 from latido.casos where n = 'pasa'), since = clock_timestamp() where guard_id = (select (c).g from latido.casos where n = 'pasa'); commit;"; } | psql "$DB" -qAt > /dev/null 2>&1 &
while [ ! -e "$TMP/pasando" ]; do sleep 0.02; done; j="$(late pasa "$a")"; wait
t "C14 el turno pasa a otro teléfono mientras entra el latido: other_phone, no queda, la última ubicación es la de antes y un solo aviso $j" \
  "$([[ "$j" == *'"other_phone": true'* ]] && [ "$(guardado "$a")" = 0 ] && [ "$(de pasa "(select row(p.*)::text from public.guard_presence p where p.guard_id = (c).g)")" = "$antes" ] \
     && [ "$(de pasa "(select count(*) from public.alerts a where a.guard_id = (c).g and a.kind = 'otro_telefono')")" = 1 ] && echo 1)"

# ── C18: pendientes con las tres alertas de un latido, y cada alerta ocupada hasta vencer el plazo ──
# "Ocupada": otra operación está abriendo esa misma alerta y no termina. El corte a mano necesita su "Sin señales" cerrada por el supervisor.
# Cada uno nace pendiente con el candado de la persona frenado, justo antes de su turno: el reloj termina todos los que encuentra.
nuevo c18_ubicacion; nuevo c18_dormido; nuevo c18_corte; nuevo c18_mudo
for x in c18_corte c18_mudo; do late $x "$(id)" > /dev/null
  q -c "update public.guard_beats set received_at = received_at - interval '390 seconds', happened_at = happened_at - interval '390 seconds' where guard_id = $(de $x "quote_literal((c).g)")" \
    -c "update public.guard_presence set last_beat_at = last_beat_at - interval '390 seconds', happened_at = happened_at - interval '390 seconds' where guard_id = $(de $x "quote_literal((c).g)")" > /dev/null; done
q -c "select private.presence_check((c).g) from latido.casos where n = 'c18_corte'" > /dev/null
q -c "begin; select set_config('request.jwt.claims', json_build_object('sub', (c).sup, 'role', 'authenticated')::text, true) from latido.casos where n = 'c18_corte'; create temp table la on commit drop as select a.id from public.alerts a, latido.casos x where x.n = 'c18_corte' and a.guard_id = (x.c).g; grant select on la to authenticated; set local role authenticated; select public.case_close(id, 'justified', null, 'Lo llamé y contestó') from la; commit;" > "$TMP/cierra" || t "C18 no se pudo cerrar la alerta: $(grep -m1 ERROR "$TMP/cierra")" 0
pone() { frena "$1" "select private.post_person_lock((c).g) CASO;" 2; PLAZO=1s late "$1" "$(id)" "$2" > /dev/null; wait $FRENO; }
cuantas() { de "$1" "(select count(*) from public.alerts a where a.guard_id = (c).g and a.kind = '$2')"; }
tapa() {  # caso, la llave de la alerta que va a nacer, cuál, cuántas hay antes
  local antes n
  frena "$1" "set local session_replication_role = replica; insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, kind) select (c).co, (c).s, (c).g, $2 CASO;" 60
  reloj 2s > "$TMP/r1"; antes="$(pendientes "$1") $(cuantas "$1" "$3")"
  [ "$1" = c18_corte ] && { q -c "select private.presence_tick()" > /dev/null; MUDO="$(kill -0 $FRENO 2>/dev/null && cuantas c18_mudo sin_senales)"; }
  q -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(60)%'" > /dev/null; wait $FRENO 2>/dev/null
  reloj; reloj; n="$(pendientes "$1") $(cuantas "$1" "$3")"
  t "C18 $1: con su alerta ocupada hasta vencer el plazo sigue pendiente [$antes]$(grep -m1 ERROR "$TMP/freno" | grep -v terminat); en la vuelta siguiente se termina y la alerta nace una sola vez [$n]" "$([ "$antes" = "1 $4" ] && [ "$n" = "0 $(($4 + 1))" ] && echo 1)"
}
DIA="(select to_char(b.happened_at at time zone private.photo_tz(), 'FORMA') from public.guard_beats b where b.guard_id = (c).g and not b.settled)"
pone c18_ubicacion "p_mock => true"
tapa c18_ubicacion "'other', md5('mock|' || (c).g || '|' || ${DIA/FORMA/YYYY-MM-DD})::uuid, 'red', 'x', 'ubicacion_falsa'" ubicacion_falsa 0
pone c18_dormido "p_dormido => now() - interval '10 minutes'"
tapa c18_dormido "'other', md5('telefono_duerme|' || (c).g || '|' || (c).s || '|' || ${DIA/FORMA/YYYYMMDD})::uuid, 'orange', 'x', 'app_dormida'" app_dormida 0
pone c18_corte "p_corte => jsonb_build_object('reason', 'apagado_a_mano', 'from', now() - interval '6 minutes')"
tapa c18_corte "'presence', md5('hand_cut|' || (select a.id from public.alerts a where a.guard_id = (c).g and a.kind = 'sin_senales'))::uuid, 'orange', 'x', 'sin_senales'" sin_senales 1
t "C18 mientras tanto, \"Sin señales\" de otro guarda sale a su hora" "$([ "${MUDO:-}" = 1 ] && echo 1)"
echo "INFORME:$r"
