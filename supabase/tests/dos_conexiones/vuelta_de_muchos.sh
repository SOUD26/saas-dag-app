#!/usr/bin/env bash
# VUELVE LA SEÑAL PARA MUCHOS A LA VEZ (docs/disenos/la-puerta-del-cuaderno.md, caso C22: la medida que aprueba el freno).
# Todos los teléfonos suben lo guardado por la puerta mientras laten, y por su carril entran un pánico y un "Voy" cada pocos segundos.
# Pasa si el pánico y el "Voy" quedan guardados en menos de 1 segundo en 95 de cada 100 y nunca en más de 3; no falla ningún latido; no se pierde ni
# se repite ninguna anotación; y todo sube en menos de 30 minutos. En cada PR corre una vuelta corta, con las mismas exigencias. La medida completa:
#   TELEFONOS=100 NOTAS=200 CADA=5 vuelta_de_muchos.sh <url>   (la base tiene que aceptar unas 130 conexiones)
#   EMPRESAS=1  todos en la misma empresa es lo peor: ahí solo entran 2 a la vez
#   RED=100     milisegundos que tarda el teléfono entre una respuesta y el envío siguiente
# Escribe datos de verdad: SOLO en la réplica local de pruebas o, sola, en staging.
set -u
DB="${1:?falta la url de la base}"; TELEFONOS="${TELEFONOS:-30}"; NOTAS="${NOTAS:-12}"; EMPRESAS="${EMPRESAS:-1}"; CADA="${CADA:-1}"; RED="${RED:-100}"
TMP="$(mktemp -d)"; trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$TMP"' EXIT
COMUN="$(cd "$(dirname "$0")" && pwd)/comun"
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
PGB="$(command -v pgbench || ls /usr/lib/postgresql/*/bin/pgbench 2>/dev/null | tail -1)"; [ -n "$PGB" ] || { echo "INFORME: FALLA falta pgbench"; exit 1; }
TOTAL=$((TELEFONOS * NOTAS))
# Cada teléfono con su guarda, su sitio y sus dos llaves; un compañero del mismo sitio para el "Voy". Las anotaciones, con el id que les puso el teléfono.
q -c "set request.jwt.claims = '{}'" -c "grant usage on schema extensions to public" -f "$COMUN/latido.sql" -f "$COMUN/puerta.sql" -c "grant usage on schema puerta, latido to public" \
  -c "create table puerta.tel (n int primary key, c latido.caso, juan uuid, llave text) with (autovacuum_enabled = false)" \
  -c "insert into puerta.tel (n, c) select i, latido.caso() from generate_series(0, $TELEFONOS - 1) i" \
  -c "set session_replication_role = replica; do \$\$ declare x record; co uuid; begin for x in select * from puerta.tel where n >= $EMPRESAS loop
        select (c).co into co from puerta.tel where n = x.n % $EMPRESAS;
        update public.profiles set company_id = co where company_id = (x.c).co; update public.sites set company_id = co where company_id = (x.c).co; update public.site_posts set company_id = co where company_id = (x.c).co;
        update public.guard_sites set company_id = co where company_id = (x.c).co; update public.supervisor_sites set company_id = co where company_id = (x.c).co; update public.shifts set company_id = co where company_id = (x.c).co;
        update public.post_handovers set company_id = co where company_id = (x.c).co; update private.panic_tickets set company_id = co where company_id = (x.c).co; update public.post_stays set company_id = co where company_id = (x.c).co;
        x.c.co := co; update puerta.tel set c = x.c where n = x.n; end loop; end \$\$; set session_replication_role = origin" \
  -c "select puerta.modulos((c).co) from puerta.tel where n < $EMPRESAS" -c "update public.sites set visitor_control = true" \
  -c "update puerta.tel set juan = puerta.otro_guarda(c), llave = puerta.llave((c).g, (c).k)" \
  -c "insert into public.post_handovers (company_id, site_id, post_id, actor_id, kind, created_at, happened_at) select (c).co, (c).s, (c).po, juan, 'reception', now(), now() from puerta.tel" \
  -c "create table puerta.nota with (autovacuum_enabled = false) as select t.n, i, gen_random_uuid() as id, null::uuid as antes, '' as clase from puerta.tel t, generate_series(1, $NOTAS) i" \
  -c "alter table puerta.nota add primary key (n, i)" \
  -c "update puerta.nota x set clase = case x.i % 4 when 0 then 'entry' when 3 then 'evidence' else 'log' end, antes = (select a.id from puerta.nota a where a.n = x.n and a.i = x.i - 1)" \
  -c "alter table puerta.nota add d jsonb, add dicho interval" \
  -c "update puerta.nota x set dicho = make_interval(secs => ($NOTAS - x.i + 1) * 20 + 60), d = case x.clase when 'log' then puerta.novedad(t.c, x.id, 'Novedad ' || x.i)
        when 'entry' then jsonb_build_object('p_id', x.id, 'p_site_id', (t.c).s, 'p_post_id', (t.c).po, 'p_data', '{\"kind\":\"pedestrian\",\"person_name\":\"Visita\"}'::jsonb)
        else jsonb_build_object('p_id', x.id, 'p_kind', 'log', 'p_ref_id', x.antes, 'p_site_id', (t.c).s, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false) end from puerta.tel t where t.n = x.n" \
  -c "grant select on all tables in schema puerta to public" -c "analyze" > "$TMP/prep" || { echo "INFORME: FALLA no se pudo preparar: $(grep -m1 ERROR "$TMP/prep")"; exit 1; }

# Un teléfono: manda la primera que le falta y, si le contestan "otra vez", espera lo que le digan. Como en la vida real, no se rinde.
cat > "$TMP/sube.sql" <<SQL
\\if :n > $NOTAS
  \\sleep 500 ms
\\else
  select id, clase, d, (extract(epoch from dicho))::int as hace, llave from puerta.nota join puerta.tel using (n) where n = :client_id and i = :n \\gset
  set role anon;
  select set_config('request.jwt.claims', '{"role": "anon"}', false);
  select (j ->> 'answer' in ('aplicada', 'no_aplicada', 'por_revisar'))::int as entro, coalesce((j ->> 'wait_s')::int, 0) as espera
    from (select public.note_send(:id::uuid, :clase::text, :d::jsonb, now() - make_interval(secs => :hace::int), jsonb_build_object('age_s', :hace::int), :llave::text) as j) x \\gset
  \\if :entro = 1
    \\set n :n + 1
    \\sleep $RED ms
  \\else
    \\set espera greatest(:espera, 1)
    \\sleep :espera s
  \\endif
\\endif
SQL
# Los latidos de todos, uno por minuto cada uno, por su carril de siempre.
cat > "$TMP/late.sql" <<SQL
\\set k random(0, $TELEFONOS - 1)
select (c).tk as tk, (c).k as phone from puerta.tel where n = :k \\gset
set role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', false);
select coalesce(j ->> 'stored', 'false')::boolean::int as bien from (select public.guard_beat_ticket(:tk::text, gen_random_uuid(), now(), 14.6, -90.5, 10::real, 80, false, jsonb_build_object('location', 'ok', 'gps_on', true), false, :phone::uuid, '9', null, 'x', '10', null) as j) x \\gset
select 1 / :bien::int;
SQL
ini=$SECONDS
"$PGB" "$DB" -n -M prepared -c "$TELEFONOS" -j 4 -T 1900 -D n=1 -f "$TMP/sube.sql" > "$TMP/sube" 2>&1 & SUBE=$!
"$PGB" "$DB" -n -M prepared -c 4 -j 1 -T 1900 -R "$(( (TELEFONOS + 59) / 60 ))" -f "$TMP/late.sql" > "$TMP/late" 2>&1 & LATE=$!
# El pánico y el "Voy": cada uno abre su conexión, como un teléfono; se mide desde que lo toca hasta que quedó guardado.
( i=0; while [ ! -e "$TMP/fin" ]; do k=$((i % TELEFONOS)); i=$((i+1)); p="$(cat /proc/sys/kernel/random/uuid)"
    psql "$DB" -qAt 2>&1 <<SQL | grep -E "^Time|ERROR|FATAL" | sed "s/^Time: \([0-9]*\).*/\1/" | tr '\n' ' ' >> "$TMP/panicos"
select (c).tk as tk, (c).s as s, (c).po as po, juan from puerta.tel where n = $k \\gset
set role anon;
\\timing on
select public.trigger_panic_ticket(:'tk', '$p', :'s', :'po', 14.6, -90.5, now());
\\timing off
set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', :'juan', 'role', 'authenticated')::text, false);
\\timing on
select public.panic_coming('$p');
SQL
    echo >> "$TMP/panicos"; sleep "$CADA"; done ) & SOS=$!
# Los relojes que terminan los latidos y mueven las alertas, como en la vida real.
( while [ ! -e "$TMP/fin" ]; do q -c "call private.beat_finish()" -c "select private.alert_ladder_tick()" | grep ERROR >> "$TMP/relojes"; sleep 10; done ) &
while kill -0 $SUBE 2>/dev/null && [ $((SECONDS - ini)) -lt 1800 ]; do sleep 1
  grep -q aborted "$TMP/sube" && break
  [ "$(q -c "select count(*) from private.note_inbox where answer is not null")" -ge "$TOTAL" ] && break; done
tardo=$((SECONDS - ini)); while [ "$(wc -l < "$TMP/panicos")" -lt 20 ]; do sleep 1; done
touch "$TMP/fin"; kill $SUBE $LATE 2>/dev/null; wait $SOS $SUBE $LATE

entraron="$(q -c "select count(*) from private.note_inbox where answer = 'aplicada'")"; otras="$(q -c "select string_agg(distinct answer || ' ' || coalesce(reason, ''), ' / ') from private.note_inbox where answer <> 'aplicada'")"
hechos="$(q -c "select (select count(*) from public.site_log l join puerta.nota x on x.id = l.id join puerta.tel t using (n) where l.author_id = (t.c).g) + (select count(*) from public.access_entries e join puerta.nota x on x.id = e.id)
  + (select count(*) from public.location_evidence e join puerta.nota x on x.id = e.id)")"
intentos="$(q -c "select sum(tries) from private.note_inbox")"
t "C22 $TELEFONOS teléfonos con $NOTAS anotaciones cada uno: entran las $TOTAL, una vez cada una y a nombre de su dueño, en $tardo s ($entraron contestadas, $hechos registros, $intentos intentos${otras:+; $otras}) $(grep -m1 -i "error\|abort" "$TMP/sube")" \
  "$([ "$entraron" = "$TOTAL" ] && [ "$hechos" = "$TOTAL" ] && [ "$tardo" -lt 1800 ] && ! grep -qi "abort" "$TMP/sube" && echo 1)"
for x in "1 el pánico" "2 el \"Voy\""; do col="${x%% *}"
  m="$(awk -v c="$col" '{print ($c ~ /^[0-9]+$/) ? $c : 99999}' "$TMP/panicos" | sort -n)"; n="$(wc -l <<< "$m")"; p95="$(sed -n "$(( (n * 95 + 99) / 100 ))p" <<< "$m")"; mx="$(tail -1 <<< "$m")"
  t "C22 mientras tanto, ${x#* }: $n, 95 de cada 100 en $p95 ms o menos y el peor en $mx ms $(grep -m1 -o "ERROR.*" "$TMP/panicos")" "$([ "$p95" -lt 1000 ] && [ "$mx" -lt 3000 ] && echo 1)"; done
lat="$(q -c "select count(*) from public.guard_beats where happened_at > now() - interval '40 minutes' and received_at > now() - interval '40 minutes'")"
t "C22 ... y ningún latido falla ($lat guardados) $(grep -m1 -i "error\|abort" "$TMP/late") $(head -1 "$TMP/relojes" 2>/dev/null)" "$([ "$lat" -gt 0 ] && ! grep -qi "error\|abort" "$TMP/late" && [ ! -s "$TMP/relojes" ] && echo 1)"
echo "INFORME:$r"
