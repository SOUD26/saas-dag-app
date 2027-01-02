#!/usr/bin/env bash
# LA NUMERACIÓN DE CASOS OCUPADA (docs/disenos/numero-de-caso.md: C29, C30, C31, C33 y C34).
# Otra conexión tiene tomada la numeración. Ninguna acción se pierde ni se queda formada: espera 2 segundos una sola vez, se guarda
# sin número, y el reloj se lo pone. Lo que se mide se lee desde otra conexión, cuando ya quedó guardado.
# Uso: numero_ocupado.sh <url de la base de pruebas>. Solo usa esa dirección para crear bases aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
cd "$RAIZ"
mala() { echo "INFORME: FALLA $1"; exit 1; }
sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql > "$TMP/sitio.sql"
echo "select prueba.mundo();" > "$TMP/mundo.sql"
# La segunda empresa: su sitio, su administración, su supervisor y su monitoreo.
cat > "$TMP/otra.sql" <<'SQL'
select prueba.n(x) from unnest(array['otra', 'otro-sitio', 'adm-otra', 'sup-otra', 'mon-otra']) x;
insert into public.companies (id, name, time_format, monitoring_required) values (prueba.u('otra'), 'Empresa Otra', '24h', false);
insert into public.company_alert_engine (company_id, new_engine) values (prueba.u('otra'), true) on conflict (company_id) do update set new_engine = true;
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
select prueba.u(x), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', x || '@prueba.invalid', '', now(), now(), now(), '{}', '{}' from unnest(array['adm-otra', 'sup-otra', 'mon-otra']) x;
insert into public.profiles (id, company_id, role, full_name, email) values (prueba.u('adm-otra'), prueba.u('otra'), 'company_admin', 'Administración Otra', 'adm-otra@prueba.invalid'),
  (prueba.u('sup-otra'), prueba.u('otra'), 'supervisor', 'Supervisor Otra', 'sup-otra@prueba.invalid'),
  (prueba.u('mon-otra'), prueba.u('otra'), 'monitoreo', 'Monitoreo Otra', 'mon-otra@prueba.invalid');
insert into public.company_modules (company_id, module, enabled) values (prueba.u('otra'), 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
insert into auth.sessions (id, user_id) select prueba.u(x), prueba.u(x) from unnest(array['adm-otra', 'sup-otra', 'mon-otra']) x;
insert into public.device_tokens (user_id, company_id, token, session_id) select prueba.u(x), prueba.u('otra'), 'ficha-' || x, prueba.u(x) from unnest(array['adm-otra', 'sup-otra', 'mon-otra']) x;
insert into public.sites (id, company_id, name, lat, lng, radius_m, status) values (prueba.u('otro-sitio'), prueba.u('otra'), 'Sitio Otro', 14.6, -90.5, 100, 'approved');
insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (prueba.u('sup-otra'), prueba.u('otro-sitio'), prueba.u('otra'));
insert into public.company_case_counter (company_id, last_no) values (prueba.u('otra'), 40);
SQL
psql "$DB" -qAtc "grant usage on schema private to authenticated" >/dev/null 2>&1
copia numero_base "$TMP/sitio.sql" "$TMP/mundo.sql" "$TMP/otra.sql"; BASE="$COPIA"
B=""; b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
nueva() { DB="$BASE" copia numero_caso; B="$COPIA"; }
haz() { b -v s="$1" <<< "select prueba.haz(:'s');" > /dev/null; }
dijo() { b -c "select contesta from prueba.pasos order by n desc limit 1"; }
uno() { [ "$(b -c "select ($1)::int")" = 1 ] && echo 1; }
hay() { b -c "select string_agg(kind || ' ' || coalesce('#' || case_no, 'sin número') || ' ' || case_state, ', ' order by created_at, title collate \"C\") from public.alerts"; }
# Hace la orden y dice cuánto tardó, medido afuera (tardo) y por la propia base (base). Si la espera no dura lo que debe, el renglón dice además
# con qué error se quedó sin número: private.alert_number atrapa cualquiera, y sin ese dato no se sabe si fue la espera u otra falla.
mide() {
  local t0; t0=$(ms)
  base="$(printf '%s\n' "select clock_timestamp() as t0 \\gset" "select prueba.haz(:'s') \\g /dev/null" "select round(extract(epoch from clock_timestamp() - :'t0') * 1000)" | b -v s="$1")"
  tardo=$(( $(ms) - t0 ))
}
espero() { echo "$tardo ms; la base midió $base; error guardado: $(b -c "select coalesce(string_agg(distinct last_code || ' ' || last_error, ' / '), 'ninguno') from private.alert_number_todo")"; }
# Otra conexión toma algo durante unos segundos; se sigue cuando ya lo tiene.
ocupa() {  # segundos, qué
  b -c "begin" -c "$2" -c "select pg_sleep($1) as ocupada" -c "commit" > /dev/null &
  local i; for i in $(seq 200); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(%) as ocupada' and state = 'active'")" -ge 1 ] && return; sleep 0.02; done
  mala "no se pudo ocupar la base"
}
NUMERACION="select pg_advisory_xact_lock(hashtextextended('saasdag.numeracion_casos', 0))"
libre() { wait; }
callado() { haz "llave: g1"; haz "calla: g1 21"; haz "reloj: select private.presence_tick()"; }
RELOJ="reloj: select private.alert_number_tick()"

# ── C29: el latido de un teléfono cortado a mano ──
nueva; callado; haz "sup: select public.case_close((select id from public.alerts), 'justified', null, 'nota')"
corte="g1: $(b -c "select prueba.late_llave('g1', 'b2', null, 'apagado_a_mano')")"
ocupa 6 "$NUMERACION"; mide "$corte"
t "C29 el latido se guarda en unos 2 segundos con la numeración ocupada 6 ($(espero)), y la alerta nace sin número: $(hay)" \
  "$([ "$tardo" -ge 1800 ] && [ "$tardo" -lt 3000 ] && uno "exists (select 1 from public.guard_beats where id = prueba.u('b2')) and not exists (select 1 from public.app_errors)
     and (select count(*) = 1 from public.alerts where case_state = 'escalated' and case_no is null) and not exists (select 1 from public.alert_messages where body ~ 'Sigue en el caso')")"
libre; haz "$RELOJ"; haz "$RELOJ"
t "C29 el reloj le pone número y la vieja dice una sola vez en qué caso sigue: $(hay)" \
  "$(uno "(select case_no from public.alerts where case_state = 'escalated') = 1 and (select count(*) = 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
     where a.case_state = 'closed' and m.body like '%Sigue en el caso #1, con el administrador.') and not exists (select 1 from private.alert_number_todo)")"

# ── C30: un reloj de verdad sube cinco alertas de dos empresas ──
cinco() { b -c "select private.alert_open(p_kind => 'no_inicio_turno', p_company_id => prueba.u(e), p_source => 'other', p_source_id => md5('cinco' || i)::uuid, p_severity => 'orange',
  p_title => 'Prueba ' || i, p_site_id => prueba.u(s)) from (values (1, 'empresa', 'garita-sitio'), (2, 'otra', 'otro-sitio'), (3, 'empresa', 'garita-sitio'), (4, 'otra', 'otro-sitio'), (5, 'empresa', 'garita-sitio')) v(i, e, s)" >/dev/null; }
# Les toca subir a administración en la próxima vuelta: a los 16 minutos pasaron a monitoreo, y ya van otros 20.
toca() { haz "pasa: 17"; haz "reloj: select private.alert_ladder_tick()"; haz "pasa: 21"; b -c "truncate public.push_outbox" >/dev/null; }
suben() { b -c "select count(*) from public.push_outbox where user_id = prueba.u('$1')"; }
nueva; cinco; toca; t "C30 (antes) hay cinco alertas sin número ni subir: $(hay)" "$(uno "(select count(*) = 5 from public.alerts where case_no is null and case_state = 'open')")"
ocupa 7 "$NUMERACION"; mide "reloj: select private.alert_ladder_tick()"
avisos="$(suben adm) a una administración y $(suben adm-otra) a la otra"
t "C30 suben las cinco y salen sus avisos ($avisos); espera 2 segundos en total y no por cada una ($(espero)): $(hay)" \
  "$([ "$tardo" -ge 1800 ] && [ "$tardo" -lt 3500 ] && [ "$(suben adm)" -ge 1 ] && [ "$(suben adm-otra)" -ge 1 ] && uno "(select count(*) = 5 from public.alerts where case_no is null and case_state = 'escalated') and (select count(*) = 5 from private.alert_number_todo)")"
libre; haz "$RELOJ"
t "C30 el reloj les pone número, cada empresa con los suyos: $(hay)" \
  "$(uno "(select string_agg(case_no::text, ',' order by case_no) from public.alerts where company_id = prueba.u('empresa')) = '1,2,3' and (select string_agg(case_no::text, ',' order by case_no) from public.alerts where company_id = prueba.u('otra')) = '41,42'")"
t "C30 a cada administración le llegó lo mismo que con la numeración libre" "$(
  antes="$(suben adm) $(suben adm-otra)"; nueva; cinco; toca; haz "reloj: select private.alert_ladder_tick()"; [ "$antes" = "$(suben adm) $(suben adm-otra)" ] && echo 1)"

# ── C31: el reloj no espera por una alerta que otro tiene, ni por la vieja de un corte a mano ──
nueva; callado; haz "sup: select public.case_close((select id from public.alerts), 'justified', null, 'nota')"; cinco
corte="g1: $(b -c "select prueba.late_llave('g1', 'b2', null, 'apagado_a_mano')")"
ocupa 5 "$NUMERACION"; haz "$corte"; b -c "update public.alerts set case_state = 'escalated', escalated_at = now() where title like 'Prueba %'" >/dev/null; libre
t "C31 (antes) las seis esperan número: $(hay)" "$(uno "(select count(*) = 6 from private.alert_number_todo)")"
ocupa 4 "select 1 from public.alerts where title = 'Prueba 3' or case_state = 'closed' for update"; t0=$(ms); haz "$RELOJ"; tardo=$(( $(ms) - t0 ))
t "C31 alguien tiene tomada una de las que esperan, y también la vieja del corte: el reloj no espera ($tardo ms), numera las otras cuatro y deja esas dos: $(hay)" \
  "$([ "$tardo" -lt 700 ] && uno "(select count(*) = 4 from public.alerts where case_no is not null) and (select count(*) = 2 from private.alert_number_todo) and (select case_no is null from public.alerts where title = 'Prueba 3')")"
libre; haz "$RELOJ"
t "C31 a la vuelta siguiente las numera, sin saltar ninguno: $(hay)" \
  "$(uno "not exists (select 1 from private.alert_number_todo) and (select count(distinct case_no) = 4 and max(case_no) = 4 from public.alerts where company_id = prueba.u('empresa')) and exists (select 1 from public.alert_messages where body ~ 'Sigue en el caso #')")"

# ── C33: "Abrir caso" ──
nueva; callado; ocupa 5 "$NUMERACION"; haz "sup: select public.alert_case_open((select id from public.alerts))"; v="$(dijo)"
t "C33 \"Abrir caso\" con la numeración ocupada: $v" "$([ "$v" = "ERROR 22023 No se pudo abrir el caso porque el sistema está ocupado en este momento. No cambió nada: espere unos segundos y tóquelo otra vez." ] && echo 1)"
libre; haz "$RELOJ"
t "C33 no queda nada a medias ni un número gastado: $(hay)" "$(uno "(select case_no is null and case_state = 'open' from public.alerts) and not exists (select 1 from private.alert_number_todo) and not exists (select 1 from public.company_case_counter where company_id = prueba.u('empresa')) and not exists (select 1 from public.audit_log where action = 'alert_open_case')")"
haz "sup: select public.alert_case_open((select id from public.alerts))"
t "C33 lo toca otra vez y se abre: $(dijo)" "$(uno "(select case_no = 1 from public.alerts)")"

# ── C34: un pánico que nació sin número ──
nueva; ocupa 2 "$NUMERACION"; t0=$(ms); haz "g1: select public.trigger_panic(prueba.n('sos'), prueba.u('garita-sitio'), prueba.u('garita'), 14.6, -90.5, now())"; tardo=$(( $(ms) - t0 ))
t "C34 el pánico no espera la numeración ($tardo ms) y nace sin número: $(hay)" "$([ "$tardo" -lt 1500 ] && uno "(select case_no is null from public.alerts)")"
libre; haz "sup: select public.case_escalate((select id from public.alerts), 'nota')"
t "C34 alguien lo sube antes de que pase su reloj: recibe número en esa misma acción: $(hay)" "$(uno "(select case_no = 1 and case_state = 'escalated' from public.alerts)")"
haz "reloj: select private.panic_finish_tick()"; haz "$RELOJ"
t "C34 el reloj del pánico no le da otro: $(hay)" "$(uno "(select case_no = 1 from public.alerts) and (select last_no = 1 from public.company_case_counter where company_id = prueba.u('empresa'))")"
echo "INFORME:$r"
