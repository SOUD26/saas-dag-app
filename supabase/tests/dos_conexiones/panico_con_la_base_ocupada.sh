#!/usr/bin/env bash
# Prueba con VARIAS CONEXIONES A LA VEZ: el pánico queda guardado aunque la base esté ocupada (PR 6 del plan, falla H-06).
# Uso: panico_con_la_base_ocupada.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad (dos conexiones solo se ven entre sí lo ya guardado): SOLO en la réplica local de pruebas.
# La base se "ocupa" a propósito de las dos formas que tumbaban un pánico, y la llamada del teléfono corre con el plazo
# de verdad de una llamada sin sesión (3 s):
#   O1-O7  Otra tarea tiene tomado el candado de la numeración de casos durante 6 s (un reloj lento). El pánico no
#          espera: queda guardado, suena a la cadena y a los compañeros, y la alerta nace sin número. Al soltarse el
#          candado, el reloj propio le pone el número. Una sola alerta, nadie suena dos veces.
#   P1-P6  El plazo de la llamada se acaba DURANTE el segundo tiempo (el aviso a un compañero se queda esperando a otra
#          tarea). El primer tiempo no se deshace: pánico, alerta con número y aviso a supervisor y monitoreo quedan
#          guardados; el compañero suena después, una vez.
#   C1-C3  La llamada se corta desde fuera en pleno segundo tiempo (lo que hace la API cuando el teléfono cuelga):
#          igual queda guardado.
#   K1-K2  El teléfono se va (el cliente muere) en pleno segundo tiempo: igual queda guardado y completo.
#   L1-L2  Lo mismo que O por la puerta del guarda (la llave del teléfono, sin sesión).
#   V1     Un pánico que lleva más de un minuto a medias aparece en la lista de fallos del servidor.
# Con el código anterior (una sola operación) O, P, C y L fallan: el pánico no queda guardado. (K ya pasaba: sin plazo y
# sin corte, la base termina sola; se deja para que siga pasando.)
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
insert into public.site_posts (id, company_id, site_id, name, guards_required) select garita, co, s, 'Garita', 2 from x;
update public.site_posts set guards_on_duty = 2 where id = (select garita from x);
insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at)
select co, s, a, now() - interval '1 hour', now() + interval '7 hours' from x;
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

# ── O. El candado de la numeración está tomado ──
P1="$(q -c "select gen_random_uuid()")"
reloj_lento 6; RL=$!; sleep 0.7
t0=$(ahora); out="$(panico "$P1" 3s)"; t1=$(ahora)
t "O1 con la numeración ocupada 6 s el pánico contesta sin esperar  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && menos "$(seg "$t0" "$t1")" 2)"
t "O2 ... queda guardado" "$(guardado "$P1")"
t "O3 ... sonó al supervisor, a monitoreo y al compañero, una vez cada uno" "$([ "$(sirenas "$P1" "$SUP")$(sirenas "$P1" "$MON")$(sirenas "$P1" "$B")" = 111 ] && echo 1 || echo 0)"
t "O4 ... la alerta existe, una sola, todavía sin número, y quedó anotado lo que falta" "$([ "$(alertas "$P1")" = 1 ] && [ "$(numero "$P1")" = 0 ] && [ "$(pendiente "$P1")" = 1 ] && echo 1 || echo 0)"
# Un minuto a medias: aparece en la lista de fallos (se adelanta el reloj de esa fila; el candado sigue tomado).
q -c "update private.panic_todo set created_at = now() - interval '2 minutes' where event_id = '$P1'" >/dev/null
q -c "select private.panic_finish('$P1', false)" >/dev/null
t "V1 a medias más de un minuto: aparece en la lista de fallos del servidor" "$(uno "exists (select 1 from public.app_errors where area = 'panico_a_medias' and created_at > now() - interval '1 minute')")"
wait $RL
out="$(q -c "select private.panic_finish_tick()")"
t "O5 al soltarse el candado, el reloj propio le pone el número  [$out]" "$([ "$(numero "$P1")" = 1 ] && [ "$(pendiente "$P1")" = 0 ] && echo 1 || echo 0)"
t "O6 ... sigue siendo una sola alerta y nadie sonó dos veces" "$([ "$(alertas "$P1")" = 1 ] && [ "$(sirenas "$P1" "$SUP")$(sirenas "$P1" "$MON")$(sirenas "$P1" "$B")" = 111 ] && echo 1 || echo 0)"
out="$(panico "$P1" 3s)"
t "O7 el reintento del teléfono contesta \"ya estaba\" y no duplica nada  [$out]" "$([ "$out" = ok ] && [ "$(alertas "$P1")" = 1 ] && [ "$(sirenas "$P1" "$SUP")" = 1 ] && echo 1 || echo 0)"

# ── P. El plazo se acaba durante el segundo tiempo ──
P2="$(q -c "select gen_random_uuid()")"
estorbo "$P2" 6; ES=$!; sleep 0.7
t0=$(ahora); out="$(panico "$P2" 3s)"; t1=$(ahora)
t "P1 el plazo de 3 s se acaba en el segundo tiempo y la llamada NO da error  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && echo 1 || echo 0)"
t "P2 ... de verdad esperó hasta el plazo (la prueba cortó en el segundo tiempo)" "$(menos 2.5 "$(seg "$t0" "$t1")")"
t "P3 ... el pánico quedó guardado, con su alerta y su número" "$([ "$(guardado "$P2")" = 1 ] && [ "$(alertas "$P2")" = 1 ] && [ "$(numero "$P2")" = 1 ] && echo 1 || echo 0)"
t "P4 ... y el aviso a supervisor y monitoreo también quedó" "$([ "$(sirenas "$P2" "$SUP")$(sirenas "$P2" "$MON")" = 11 ] && echo 1 || echo 0)"
t "P5 ... el compañero todavía no, y quedó anotado" "$([ "$(sirenas "$P2" "$B")" = 0 ] && [ "$(pendiente "$P2")" = 1 ] && echo 1 || echo 0)"
wait $ES
q -c "select private.panic_finish_tick()" >/dev/null
t "P6 el reloj propio hace sonar al compañero, una vez, y no queda nada pendiente" "$([ "$(sirenas "$P2" "$B")" = 1 ] && [ "$(sirenas "$P2" "$SUP")" = 1 ] && [ "$(pendiente "$P2")" = 0 ] && echo 1 || echo 0)"

# ── C. La llamada se corta desde fuera en pleno segundo tiempo ──
P3="$(q -c "select gen_random_uuid()")"
estorbo "$P3" 6; ES=$!; sleep 0.7
panico "$P3" "" > "$TMP/c.out" & PC=$!
sleep 1.5
n="$(q -c "select count(*) from (select pg_cancel_backend(pid) from pg_stat_activity where datname = current_database() and query like '%trigger_panic(''$P3''%' and pid <> pg_backend_pid()) c")"
wait $PC; out="$(cat "$TMP/c.out")"
t "C1 la llamada cortada en el segundo tiempo no da error  [$out, cortadas: $n]" "$([ "$out" = ok ] && [ "$n" = 1 ] && echo 1 || echo 0)"
t "C2 ... el pánico, su alerta y el aviso a supervisor y monitoreo quedaron guardados" "$([ "$(guardado "$P3")" = 1 ] && [ "$(alertas "$P3")" = 1 ] && [ "$(sirenas "$P3" "$SUP")$(sirenas "$P3" "$MON")" = 11 ] && echo 1 || echo 0)"
wait $ES
q -c "select private.panic_finish_tick()" >/dev/null
t "C3 ... y el reloj propio termina lo que faltaba" "$([ "$(sirenas "$P3" "$B")" = 1 ] && [ "$(pendiente "$P3")" = 0 ] && echo 1 || echo 0)"

# ── K. El teléfono se va en pleno segundo tiempo ──
P4="$(q -c "select gen_random_uuid()")"
estorbo "$P4" 4; ES=$!; sleep 0.7
( psql "$DB" -qAt >/dev/null 2>&1 <<SQL
select set_config('request.jwt.claims', json_build_object('sub', '$A', 'role', 'authenticated')::text, false);
set role authenticated;
select public.trigger_panic('$P4', '$S');
SQL
) & PK=$!
sleep 1.5; pkill -9 -P $PK psql 2>/dev/null; kill -9 $PK 2>/dev/null; wait $PK 2>/dev/null
wait $ES; sleep 1
t "K1 el teléfono se fue en pleno segundo tiempo: el pánico quedó guardado con su alerta y su aviso" "$([ "$(guardado "$P4")" = 1 ] && [ "$(alertas "$P4")" = 1 ] && [ "$(sirenas "$P4" "$SUP")$(sirenas "$P4" "$MON")" = 11 ] && echo 1 || echo 0)"
q -c "select private.panic_finish_tick()" >/dev/null
t "K2 ... y completo: el compañero sonó una vez y no queda nada pendiente" "$([ "$(sirenas "$P4" "$B")" = 1 ] && [ "$(pendiente "$P4")" = 0 ] && echo 1 || echo 0)"

# ── L. Por la puerta del guarda (la llave del teléfono, sin sesión) ──
P5="$(q -c "select gen_random_uuid()")"
reloj_lento 5; RL=$!; sleep 0.7
t0=$(ahora); out="$(panico_llave "$P5" 3s)"; t1=$(ahora)
t "L1 con la llave y la numeración ocupada: contesta sin esperar y queda guardado  [$out, $(seg "$t0" "$t1") s]" "$([ "$out" = ok ] && [ "$(guardado "$P5")" = 1 ] && [ "$(sirenas "$P5" "$SUP")$(sirenas "$P5" "$B")" = 11 ] && menos "$(seg "$t0" "$t1")" 2)"
wait $RL
out="$(panico_llave "$P5" 3s)"
t "L2 ... y el reintento del teléfono le pone el número  [$out]" "$([ "$out" = ok ] && [ "$(numero "$P5")" = 1 ] && [ "$(alertas "$P5")" = 1 ] && [ "$(pendiente "$P5")" = 0 ] && echo 1 || echo 0)"

echo "INFORME$r"
