#!/usr/bin/env bash
# Prueba con CONEXIONES SEPARADAS: el pánico queda guardado aunque la base esté ocupada (PR 6 del plan, falla H-06).
# Uso: panico_con_la_base_ocupada.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad (una conexión solo ve lo que otra ya CONFIRMÓ): SOLO en la réplica local de pruebas.
# Cada medida se toma desde otra conexión: lo que cuenta es cuándo queda confirmado y cuándo lo VE otro, no el final.
# El primer tiempo es la llamada del teléfono, con el plazo de verdad de una llamada sin sesión (3 s). El segundo tiempo
# es OTRA transacción: en la base real la dispara pg_net al confirmar; aquí pg_net es un anotador (net.llamadas) y
# "segundo" hace esa llamada en su propia conexión, sin sesión y con su boleto, como la haría pg_net.
#   T1-T6  Día normal: la llamada contesta y, al instante, otra conexión ya ve el pánico, la alerta con número y la
#          sirena de supervisor y monitoreo. El compañero suena cuando corre el segundo tiempo, una vez.
#   B1-B8  El segundo tiempo se queda trabado (el aviso a un compañero espera a otra tarea). El primero ya está
#          confirmado y sonando; el reintento del teléfono contesta al instante (el teléfono corta a los 6 s); numerar
#          un caso de OTRA empresa y atender otro pánico no esperan; el segundo tiempo suelta a los 2 s y el reloj lo
#          termina al destrabarse: el compañero suena una vez.
#   P1-P3  Al segundo tiempo se le acaba el plazo: no deshace nada del primero y lo termina el reloj.
#   C1-C2  Al segundo tiempo lo cancelan desde fuera: igual.
#   K1-K2  Al segundo tiempo le matan la conexión (pg_terminate_backend): igual.
#   A1-A2  Alguien atiende el pánico mientras el segundo tiempo calcula a quién le suena: atender no espera y la
#          sirena del compañero, que saldría después de atendido, no sale.
#   O1-O7  Otra tarea tiene tomado el candado de la numeración 6 s (un reloj lento). El pánico no espera: contesta,
#          queda confirmado y sonando, con la alerta sin número. El segundo tiempo hace sonar al compañero sin esperar
#          el número; al soltarse el candado, el reloj se lo pone. Una sola alerta, nadie suena dos veces.
#   V1     Un pánico que lleva más de un minuto a medias aparece en la lista de fallos del servidor.
#   R1-R3  El reloj con varios a medias no retiene la numeración mientras calcula avisos.
#   G1-G3  Otra tarea está borrando boletos vencidos (la limpieza que hace cada aviso): el pánico no la espera.
#   D1-D5  El reloj y alguien que tiene tomada una alerta (pasándola al administrador) no se cruzan: el reloj espera
#          solo por la numeración y nunca por una alerta. Antes la base cortaba a uno ("deadlock detected").
#   L1-L3  Lo mismo que O por la puerta del guarda (la llave del teléfono, sin sesión).
# Con el código anterior (una sola operación) O y L fallan: el pánico no queda guardado.
set -u
DB="${1:?falta la url de la base}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
uno() { [ "$(q -c "select ($1)::int")" = "1" ] && echo 1 || echo 0; }
ahora() { date +%s.%N; }
seg() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", b - a }'; }
menos() { awk -v a="$1" -v b="$2" 'BEGIN { print (a < b) ? 1 : 0 }'; }

# ── Empresa: administrador, supervisor del sitio, monitoreo, guarda A (quien aprieta) y guarda B (compañero). ──
read -r CO CO2 S ADM SUP MON A B <<<"$(q <<'SQL' | tail -1
create temp table x as select gen_random_uuid() co, gen_random_uuid() co2, gen_random_uuid() s, gen_random_uuid() garita,
  gen_random_uuid() adm, gen_random_uuid() sup, gen_random_uuid() mon, gen_random_uuid() a, gen_random_uuid() b;
insert into public.companies (id, name) select co, 'Empresa Base Ocupada' from x union all select co2, 'Empresa Del Reloj Lento' from x;
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
  from x, unnest(array[adm, sup, mon, a, b]) u;
insert into public.profiles (id, company_id, role, full_name, username, email, phone)
select adm, co, 'company_admin'::public.app_role, 'Admin Ocupada', null, adm || '@prueba.invalid', '50200000001' from x union all
select sup, co, 'supervisor', 'Sup Ocupada', null, sup || '@prueba.invalid', '50200000002' from x union all
select mon, co, 'monitoreo', 'Mon Ocupada', null, mon || '@prueba.invalid', '50200000003' from x union all
select a, co, 'guard', 'Guarda A', 'ocupada' || left(a::text, 8), null, '50200000004' from x union all
select b, co, 'guard', 'Guarda B', 'ocupadb' || left(b::text, 8), null, '50200000005' from x;
insert into public.sites (id, company_id, name, lat, lng, radius_m) select s, co, 'Casa', 14.6, -90.5, 100 from x;
insert into public.supervisor_sites (supervisor_id, site_id, company_id) select sup, s, co from x;
insert into public.guard_sites (guard_id, site_id, company_id) select a, s, co from x union all select b, s, co from x;
insert into public.site_posts (id, company_id, site_id, name, guards_required) select garita, co, s, 'Garita', 1 from x;
insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
select co, s, garita, a, now() - interval '1 hour', now() + interval '20 minutes' from x union all
select co, s, garita, b, now() + interval '20 minutes', now() + interval '8 hours' from x;  -- su relevo, que ya puede recibir
insert into private.panic_tickets (token_hash, guard_id, company_id)
select encode(extensions.digest('llave-base-ocupada-' || a, 'sha256'), 'hex'), a, co from x;
insert into public.company_alert_engine (company_id, new_engine) select co, true from x
on conflict (company_id) do update set new_engine = true;
-- B recibe el puesto: es compañero de A.
grant select on x to authenticated;
select set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, false) from x;
set role authenticated;
select public.record_handover(gen_random_uuid(), garita, 'reception', '[]'::jsonb) from x;
reset role;
select co || ' ' || co2 || ' ' || s || ' ' || adm || ' ' || sup || ' ' || mon || ' ' || a || ' ' || b from x;
SQL
)"
[ -n "${B:-}" ] || { echo "ERROR preparando: $CO"; exit 1; }
LLAVE="llave-base-ocupada-$A"

# El pánico del guarda A con sesión, con el plazo $2 (vacío = sin plazo). Sale "ok" o el error.
panico() { psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL | grep -E "ERROR|^ok" | head -1
select set_config('request.jwt.claims', json_build_object('sub', '$A', 'role', 'authenticated')::text, false);
set role authenticated;
${2:+set statement_timeout = '$2';}
select 'ok' from public.trigger_panic('$1', '$S');
SQL
}
# El mismo por la puerta del guarda: la llave del teléfono, sin sesión.
panico_llave() { psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL | grep -E "ERROR|^ok" | head -1
select set_config('request.jwt.claims', json_build_object('role', 'anon')::text, false);
set role anon;
set statement_timeout = '$2';
select 'ok' from public.panic_lane('$LLAVE', '$1');
SQL
}
# Un "reloj lento": toma el candado de la numeración (numera un caso de OTRA empresa) y no termina en $1 s.
reloj_lento() { q -c "begin; select private.next_case_no('$CO2'); select pg_sleep($1); rollback;" >/dev/null & }
# Otra tarea que tiene a medias el aviso de ESE pánico a B durante $2 s: el aviso a B del segundo tiempo espera detrás.
estorbo() { q -c "begin; insert into public.push_outbox (user_id, company_id, kind, title, body, data, dedupe_key, expires_at)
  values ('$B', '$CO', 'panic', 'estorbo', '', '{}', 'panic:$1:1:$B', now() + interval '1 minute'); select pg_sleep($2); rollback;" >/dev/null & }
sirenas() { q -c "select count(*) from public.push_outbox where subject_id = '$1' and kind = 'panic' and user_id = '$2'"; }
guardado() { uno "exists (select 1 from public.panic_events where id = '$1')"; }
alertas() { q -c "select count(*) from public.alerts where source = 'panic' and source_id = '$1'"; }
numero() { uno "exists (select 1 from public.alerts where source = 'panic' and source_id = '$1' and case_no is not null)"; }
pendiente() { uno "exists (select 1 from private.panic_todo where event_id = '$1')"; }
disparos() { q -c "select count(*) from net.llamadas where url like '%/rest/v1/rpc/panic_finish_call' and body ->> 'p_event' = '$1'"; }
# El segundo tiempo de ese pánico, como lo haría pg_net: otra conexión, sin sesión, con el boleto del último disparo.
# $2 = plazo (la API aplica el que la función declara, 8 s). Sale t, f o el error.
segundo() {
  local tk; tk="$(q -c "select body ->> 'p_ticket' from net.llamadas where url like '%/rest/v1/rpc/panic_finish_call' and body ->> 'p_event' = '$1' order by id desc limit 1")"
  psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL | grep -E "ERROR|FATAL|^[tf]$|server closed" | head -1
select set_config('request.jwt.claims', json_build_object('role', 'anon')::text, false);
set role anon;
set statement_timeout = '${2:-8s}';
select public.panic_finish_call('$tk', '$1') /* segundo $1 */;
SQL
}
pid_segundo() { q -c "select pid from pg_stat_activity where datname = current_database() and query like '%/* segundo $1 */%' and pid <> pg_backend_pid() limit 1"; }
nuevo() { q -c "select gen_random_uuid()"; }

# ── T. Día normal ──
P="$(nuevo)"
t0=$(ahora); out="$(panico "$P" 3s)"; t1=$(ahora)
t "T1 la llamada contesta enseguida  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
t "T2 al contestar, otra conexión ya ve el pánico, una alerta con número y la sirena de supervisor y monitoreo" "$([ "$(guardado "$P")" = 1 ] && [ "$(alertas "$P")" = 1 ] && [ "$(numero "$P")" = 1 ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && echo 1 || echo 0)"
t "T3 ... el compañero es del segundo tiempo: anotado y disparado una vez" "$([ "$(sirenas "$P" "$B")" = 0 ] && [ "$(pendiente "$P")" = 1 ] && [ "$(disparos "$P")" = 1 ] && echo 1 || echo 0)"
t0=$(ahora); out="$(segundo "$P")"; t1=$(ahora)
t "T4 el segundo tiempo hace sonar al compañero, una vez, y no deja nada pendiente  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = t ] && [ "$(sirenas "$P" "$B")" = 1 ] && [ "$(pendiente "$P")" = 0 ] && echo 1 || echo 0)"
t "T5 ... sin tocar lo del primero: una alerta y una sirena por persona" "$([ "$(alertas "$P")" = 1 ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && echo 1 || echo 0)"
t0=$(ahora); out="$(panico "$P" 3s)"; t1=$(ahora)
t "T6 el reintento de un pánico completo contesta enseguida y no dispara nada  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && [ "$(disparos "$P")" = 1 ] && menos "$(seg "$t0" "$t1")" 1)"
P0="$P"

# ── B. El segundo tiempo se queda trabado ──
OTRO="$(nuevo)"; panico "$OTRO" 3s >/dev/null   # otro pánico abierto, para atenderlo mientras tanto
P="$(nuevo)"
estorbo "$P" 6; ES=$!; sleep 0.7
t0=$(ahora); out="$(panico "$P" 3s)"; t1=$(ahora)
segundo "$P" > "$TMP/b.out" & SG=$!
sleep 1
t "B1 con el segundo tiempo trabado, la llamada contestó enseguida  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
t "B2 ... y otra conexión ya ve el pánico, la alerta con número y la sirena de supervisor y monitoreo (no espera al segundo)" "$([ "$(guardado "$P")" = 1 ] && [ "$(numero "$P")" = 1 ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && [ "$(sirenas "$P" "$B")" = 0 ] && echo 1 || echo 0)"
t "B3 ... el segundo tiempo de verdad está trabado en este momento" "$([ -n "$(pid_segundo "$P")" ] && echo 1 || echo 0)"
t0=$(ahora); out="$(panico "$P" 3s)"; t1=$(ahora)
t "B4 el reintento del teléfono contesta enseguida aunque el segundo tiempo siga trabado  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
t0=$(ahora); out="$(q -c "begin; set local statement_timeout = '3s'; select private.next_case_no('$CO2') is not null; rollback;" | tail -1)"; t1=$(ahora)
t "B5 numerar un caso de OTRA empresa no espera a este pánico  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = t ] && menos "$(seg "$t0" "$t1")" 1)"
t0=$(ahora); out="$(psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL | grep -E "ERROR|^ok" | head -1
select set_config('request.jwt.claims', json_build_object('sub', '$SUP', 'role', 'authenticated')::text, false);
set role authenticated;
set statement_timeout = '3s';
select 'ok' from public.attend_panic('$OTRO');
SQL
)"; t1=$(ahora)
t "B6 atender OTRO pánico tampoco espera  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
wait $SG; out="$(cat "$TMP/b.out")"
t "B7 el segundo tiempo no se queda esperando: a los 2 s suelta, sin deshacer nada, y lo deja anotado  [$out]" "$([ "$out" = f ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && [ "$(pendiente "$P")" = 1 ] && echo 1 || echo 0)"
wait $ES
q -c "select private.panic_finish_tick()" >/dev/null
t "B8 al destrabarse, el reloj lo termina: el compañero suena una vez y no queda nada pendiente" "$([ "$(sirenas "$P" "$B")" = 1 ] && [ "$(sirenas "$P" "$SUP")" = 1 ] && [ "$(pendiente "$P")" = 0 ] && echo 1 || echo 0)"

# ── P. Al segundo tiempo se le acaba el plazo ──
P="$(nuevo)"
estorbo "$P" 5; ES=$!; sleep 0.7
panico "$P" 3s >/dev/null
out="$(segundo "$P" 1s)"
t "P1 al segundo tiempo se le acabó el plazo  [$out]" "$(echo "$out" | grep -q "statement timeout" && echo 1 || echo 0)"
t "P2 ... el primero sigue entero: pánico, alerta con número y sirena de supervisor y monitoreo; el compañero queda anotado" "$([ "$(guardado "$P")" = 1 ] && [ "$(numero "$P")" = 1 ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && [ "$(sirenas "$P" "$B")" = 0 ] && [ "$(pendiente "$P")" = 1 ] && echo 1 || echo 0)"
wait $ES
q -c "select private.panic_finish_tick()" >/dev/null
t "P3 el reloj lo termina: el compañero suena una vez y no queda nada pendiente" "$([ "$(sirenas "$P" "$B")" = 1 ] && [ "$(sirenas "$P" "$SUP")" = 1 ] && [ "$(pendiente "$P")" = 0 ] && echo 1 || echo 0)"

# ── C. Al segundo tiempo lo cancelan desde fuera ──
P="$(nuevo)"
estorbo "$P" 5; ES=$!; sleep 0.7
panico "$P" 3s >/dev/null
segundo "$P" > "$TMP/c.out" & SG=$!
sleep 0.8; n="$(q -c "select pg_cancel_backend($(pid_segundo "$P"))")"
wait $SG; wait $ES
t "C1 segundo tiempo cancelado desde fuera: el primero sigue entero  [$(cat "$TMP/c.out"), cancelado: $n]" "$([ "$n" = t ] && [ "$(guardado "$P")" = 1 ] && [ "$(numero "$P")" = 1 ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && [ "$(pendiente "$P")" = 1 ] && echo 1 || echo 0)"
q -c "select private.panic_finish_tick()" >/dev/null
t "C2 ... y el reloj lo termina" "$([ "$(sirenas "$P" "$B")" = 1 ] && [ "$(pendiente "$P")" = 0 ] && echo 1 || echo 0)"

# ── K. Al segundo tiempo le matan la conexión ──
P="$(nuevo)"
estorbo "$P" 5; ES=$!; sleep 0.7
panico "$P" 3s >/dev/null
segundo "$P" > "$TMP/k.out" & SG=$!
sleep 0.8; n="$(q -c "select pg_terminate_backend($(pid_segundo "$P"))")"
wait $SG; wait $ES
t "K1 conexión del segundo tiempo terminada por el servidor: el primero sigue entero  [terminada: $n]" "$([ "$n" = t ] && [ "$(guardado "$P")" = 1 ] && [ "$(numero "$P")" = 1 ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && [ "$(pendiente "$P")" = 1 ] && echo 1 || echo 0)"
q -c "select private.panic_finish_tick()" >/dev/null
t "K2 ... y el reloj lo termina" "$([ "$(sirenas "$P" "$B")" = 1 ] && [ "$(pendiente "$P")" = 0 ] && echo 1 || echo 0)"

# ── A. Alguien lo atiende mientras el segundo tiempo calcula a quién le suena ──
P="$(nuevo)"
estorbo "$P" 2.5; ES=$!; sleep 0.7
panico "$P" 3s >/dev/null
q -c "select private.panic_finish_tick()" >/dev/null & TK=$!
sleep 0.8
t0=$(ahora); out="$(psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL | grep -E "ERROR|^ok" | head -1
select set_config('request.jwt.claims', json_build_object('sub', '$SUP', 'role', 'authenticated')::text, false);
set role authenticated;
set statement_timeout = '3s';
select 'ok' from public.attend_panic('$P');
SQL
)"; t1=$(ahora)
t "A1 atender un pánico cuyo segundo tiempo está en marcha no espera  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
wait $ES; wait $TK
t "A2 ... y la sirena del compañero, que iba a salir después de atendido, no sale; no queda nada pendiente" "$([ "$(sirenas "$P" "$B")" = 0 ] && [ "$(pendiente "$P")" = 0 ] && echo 1 || echo 0)"

# ── O. El candado de la numeración está tomado ──
P1="$(nuevo)"
reloj_lento 6; RL=$!; sleep 0.7
t0=$(ahora); out="$(panico "$P1" 3s)"; t1=$(ahora)
t "O1 con la numeración ocupada 6 s el pánico contesta sin esperar  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
t "O2 ... otra conexión ya lo ve guardado y con la sirena de supervisor y monitoreo" "$([ "$(guardado "$P1")" = 1 ] && [ "$(sirenas "$P1" "$SUP")$(sirenas "$P1" "$MON")" = 11 ] && echo 1 || echo 0)"
t "O4 ... la alerta existe, una sola, todavía sin número, y quedó anotado lo que falta" "$([ "$(alertas "$P1")" = 1 ] && [ "$(numero "$P1")" = 0 ] && [ "$(pendiente "$P1")" = 1 ] && echo 1 || echo 0)"
t0=$(ahora); out="$(segundo "$P1")"; t1=$(ahora)
t "O3 el segundo tiempo hace sonar al compañero sin esperar por el número  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = f ] && [ "$(sirenas "$P1" "$B")" = 1 ] && [ "$(numero "$P1")" = 0 ] && [ "$(pendiente "$P1")" = 1 ] && menos "$(seg "$t0" "$t1")" 1)"
# Un minuto a medias: aparece en la lista de fallos (se adelanta el reloj de esa fila; el candado sigue tomado).
q -c "update private.panic_todo set created_at = now() - interval '2 minutes' where event_id = '$P1'" >/dev/null
q -c "select private.panic_finish('$P1', 'todo', false)" >/dev/null
t "V1 a medias más de un minuto: aparece en la lista de fallos del servidor" "$(uno "exists (select 1 from public.app_errors where area = 'panico_a_medias' and created_at > now() - interval '1 hour')")"
wait $RL
out="$(q -c "select private.panic_finish_tick()")"
t "O5 al soltarse el candado, el reloj le pone el número  [$out]" "$([ "$(numero "$P1")" = 1 ] && [ "$(pendiente "$P1")" = 0 ] && echo 1 || echo 0)"
t "O6 ... sigue siendo una sola alerta y nadie sonó dos veces" "$([ "$(alertas "$P1")" = 1 ] && [ "$(sirenas "$P1" "$SUP")$(sirenas "$P1" "$MON")$(sirenas "$P1" "$B")" = 111 ] && echo 1 || echo 0)"
out="$(panico "$P1" 3s)"
t "O7 el reintento del teléfono contesta \"ya estaba\" y no duplica nada  [$out]" "$([ "$out" = ok ] && [ "$(alertas "$P1")" = 1 ] && [ "$(sirenas "$P1" "$SUP")" = 1 ] && echo 1 || echo 0)"

# ── R. El reloj con varios a medias no retiene la numeración mientras calcula avisos ──
PA="$(nuevo)"; PB="$(nuevo)"
estorbo "$PB" 4; ES=$!; sleep 0.7
panico "$PA" 3s >/dev/null; panico "$PB" 3s >/dev/null
q -c "update public.alerts set case_no = null where source = 'panic' and source_id in ('$PA', '$PB')" >/dev/null
q -c "select private.panic_finish_tick()" > "$TMP/r.out" & TK=$!
sleep 1.2
t0=$(ahora); out="$(q -c "begin; set local statement_timeout = '3s'; select private.next_case_no('$CO2') is not null; rollback;" | tail -1)"; t1=$(ahora)
t "R1 con el reloj trabado en un aviso, numerar un caso de OTRA empresa no espera  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = t ] && menos "$(seg "$t0" "$t1")" 1)"
t0=$(ahora); out="$(psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL | grep -E "ERROR|^ok" | head -1
select set_config('request.jwt.claims', json_build_object('sub', '$SUP', 'role', 'authenticated')::text, false);
set role authenticated;
set statement_timeout = '3s';
select 'ok' from public.attend_panic('$PA');
SQL
)"; t1=$(ahora)
t "R2 ... y atender el otro pánico a medias tampoco  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
wait $ES; wait $TK
q -c "select private.panic_finish_tick()" >/dev/null
t "R3 al final los dos quedan con número distinto y sin nada pendiente  [$(cat "$TMP/r.out")]" "$([ "$(q -c "select count(distinct case_no) from public.alerts where source = 'panic' and source_id in ('$PA', '$PB')")" = 2 ] && [ "$(pendiente "$PA")$(pendiente "$PB")" = 00 ] && echo 1 || echo 0)"

# ── G. Otra tarea está borrando boletos vencidos (la limpieza que hace cada aviso) ──
q -c "insert into private.push_tickets (fn, event_id, kind, created_at) values ('send-push', null, 'flush', now() - interval '2 hours')" >/dev/null
q -c "begin; select private.push_ticket('send-push', null, 'flush'); select pg_sleep(5); rollback;" >/dev/null & LG=$!
sleep 0.7
P="$(nuevo)"
t0=$(ahora); out="$(panico_llave "$P" 3s)"; t1=$(ahora)
t "G1 con otra tarea borrando boletos vencidos, el pánico contesta sin esperarla  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 1)"
t "G2 ... y otra conexión ya lo ve guardado, con su alerta y la sirena de supervisor y monitoreo" "$([ "$(guardado "$P")" = 1 ] && [ "$(alertas "$P")" = 1 ] && [ "$(sirenas "$P" "$SUP")$(sirenas "$P" "$MON")" = 11 ] && echo 1 || echo 0)"
out="$(segundo "$P")"
t "G3 ... el segundo tiempo tampoco la espera  [$out]" "$([ "$out" = t ] && [ "$(sirenas "$P" "$B")" = 1 ] && echo 1 || echo 0)"
wait $LG
q -c "delete from private.push_tickets where created_at < now() - interval '1 hour'" >/dev/null

# ── D. El reloj y alguien que tiene tomada una alerta no se cruzan (antes: "deadlock detected") ──
# El orden es fijo: el reloj espera solo por la numeración y NUNCA por una alerta.
PA="$(nuevo)"; PB="$(nuevo)"
panico "$PA" 3s >/dev/null; panico "$PB" 3s >/dev/null
segundo "$PA" >/dev/null; segundo "$PB" >/dev/null
q -c "update public.alerts set case_no = null where source = 'panic' and source_id in ('$PA', '$PB')" >/dev/null
q -c "insert into private.panic_todo (event_id, peers_at) values ('$PA', now()), ('$PB', now())" >/dev/null
ULT="$(q -c "select last_no from public.company_case_counter where company_id = '$CO'")"
# (a) Alguien tiene tomada la alerta de PB (la está pasando al administrador) y además espera la numeración.
q -c "begin; select id from public.alerts where source = 'panic' and source_id = '$PB' for update; select pg_sleep(2); select private.next_case_no('$CO'); rollback;" > "$TMP/d.out" 2>&1 & LD=$!
sleep 0.7
t0=$(ahora); out="$(q -c "select private.panic_finish_tick()")"; t1=$(ahora)
t "D1 con una alerta tomada por otro, el reloj no la espera: termina enseguida y sin error  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = 1 ] && menos "$(seg "$t0" "$t1")" 1)"
t "D2 ... numeró el otro pánico y dejó este para la vuelta siguiente, sin gastar número" "$([ "$(numero "$PA")" = 1 ] && [ "$(numero "$PB")" = 0 ] && [ "$(pendiente "$PB")" = 1 ] && [ "$(q -c "select last_no from public.company_case_counter where company_id = '$CO'")" = "$((ULT + 1))" ] && echo 1 || echo 0)"
wait $LD
t "D3 ... y quien tenía la alerta consiguió la numeración sin que la base cortara a nadie  [$(grep -c -i "deadlock" "$TMP/d.out")]" "$(grep -qi "error" "$TMP/d.out" && echo 0 || echo 1)"
# (b) Al revés: la numeración está tomada 4 s. El reloj la espera (hasta 3 s) sin tener ninguna alerta tomada.
reloj_lento 4; RL=$!; sleep 0.7
q -c "select private.panic_finish_tick()" > "$TMP/d2.out" 2>&1 & TK=$!
sleep 0.8
t0=$(ahora); out="$(q -c "begin; set local statement_timeout = '3s'; select 1 from public.alerts where source = 'panic' and source_id = '$PB' for update; rollback;" | tail -1)"; t1=$(ahora)
t "D4 mientras el reloj espera la numeración, la alerta de ese pánico está libre para quien la necesite  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = 1 ] && menos "$(seg "$t0" "$t1")" 1)"
wait $TK; wait $RL
q -c "select private.panic_finish_tick()" >/dev/null
t "D5 al soltarse la numeración queda con su número, distinto del otro, y sin nada pendiente  [$(cat "$TMP/d2.out" | tail -1)]" "$([ "$(q -c "select count(distinct case_no) from public.alerts where source = 'panic' and source_id in ('$PA', '$PB')")" = 2 ] && [ "$(pendiente "$PA")$(pendiente "$PB")" = 00 ] && echo 1 || echo 0)"

# ── L. Por la puerta del guarda (la llave del teléfono, sin sesión) ──
P5="$(nuevo)"
reloj_lento 5; RL=$!; sleep 0.7
t0=$(ahora); out="$(panico_llave "$P5" 3s)"; t1=$(ahora)
t "L1 con la llave y la numeración ocupada: contesta sin esperar; otra conexión lo ve guardado y sonando a la cadena  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && [ "$(guardado "$P5")" = 1 ] && [ "$(sirenas "$P5" "$SUP")$(sirenas "$P5" "$MON")" = 11 ] && menos "$(seg "$t0" "$t1")" 1)"
t0=$(ahora); out="$(panico_llave "$P5" 3s)"; t1=$(ahora)
t "L2 ... el reintento con la llave contesta enseguida, sin trabajar  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && [ "$(numero "$P5")" = 0 ] && menos "$(seg "$t0" "$t1")" 1)"
wait $RL
segundo "$P5" >/dev/null
t "L3 ... y el segundo tiempo lo completa: compañero, número, una sola alerta, nada pendiente" "$([ "$(sirenas "$P5" "$B")" = 1 ] && [ "$(numero "$P5")" = 1 ] && [ "$(alertas "$P5")" = 1 ] && [ "$(pendiente "$P5")" = 0 ] && echo 1 || echo 0)"

echo "INFORME$r"
