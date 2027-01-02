#!/usr/bin/env bash
# LOS RELOJES QUE COMPARTEN CONEXIÓN (docs/disenos/relojes-que-comparten-conexion.md, C1 a C8 y C13; los demás casos, en
# historial_relojes_y_vigilante.sql, una_regla_un_dueno.sql, tareas_escalonadas.sql y las otras de esta carpeta).
# Cada vuelta corre como la corre pg_cron: una conexión propia y una sola orden, "call private.clock_lap('…')". Las revisiones son las de verdad;
# en cada caso se cambia el texto de la que tiene que fallar, trabarse o tardar. Cada caso va en su copia de la base, y todos a la vez.
# Uso: relojes_que_comparten_conexion.sh <url de la base de pruebas>. No escribe en ella: trabaja en copias que borra al terminar.
#   SOLO="c3 c4"  solo esos
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
CASOS="${SOLO:-c1 c2 c3 c4 c5 c6 c7 c8 c13_sigue c13_cortan}"

# El sitio de prueba de siempre (hecho_antes_y_despues.sql), con un guarda de turno. "hizo" anota lo que hacen las revisiones cambiadas.
sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' "$RAIZ/supabase/tests/hecho_antes_y_despues.sql" > "$TMP/sitio.sql"
cat >> "$TMP/sitio.sql" <<'S'
grant usage on schema private to authenticated;
select prueba.mundo();
create table prueba.hizo (step text, a timestamptz not null default clock_timestamp());
create table prueba.filas (n int primary key, v int not null default 0);
insert into prueba.filas values (1), (2), (3);
-- Cambia lo que hace una revisión. Lo que anota en "hizo" se guarda solo si la revisión termina bien.
create function prueba.cambia(p_step text, p_hace text) returns void language plpgsql as $f$
declare v text := (select pg_get_function_result(p.oid) from pg_proc p where p.oid = ('private.' || p_step || '()')::regprocedure);
begin
  execute format('create or replace function private.%I() returns %s language plpgsql security definer set search_path to '''' as %L', p_step, v,
                 'declare i int; begin insert into prueba.hizo (step) values (''' || p_step || '''); ' || p_hace || case v when 'void' then ' end' else ' return null; end' end);
end $f$;
-- A estas les toca primero en la vuelta siguiente.
create function prueba.primero(variadic p_steps text[]) returns void language sql as $f$
  update private.clock_steps set started_at = case when step = any(p_steps) then null else now() - interval '1 second' end $f$;
S
copia relojes_molde "$TMP/sitio.sql"
for x in $CASOS c5_sano; do COPIAS="$COPIAS relojes_$x"; done

# Dentro de un caso: B es su copia.
b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
vuelta() { b ${2:+-c "set statement_timeout = '$2'"} -c "call private.clock_lap('$1')"; }             # reloj, (opcional) plazo de la base
# Prepara algo; si no se pudo, lo dice (y la prueba sale en rojo).
arma() { b "$@" | grep ERROR; }
marca() { b -c "select clock_timestamp()"; }
sin_terminar() { b -c "select coalesce(string_agg(step, ' ' order by step), '') from private.clock_steps where ${2:+clock = '$2' and} coalesce(done_at, '-infinity') < '$1'"; }  # desde cuándo, (opcional) reloj
sin_empezar() { b -c "select coalesce(string_agg(step, ' ' order by step), '') from private.clock_steps where clock = 'reloj-minuto' and coalesce(started_at, '-infinity') < '$1'"; }
anotadas() { b -c "select coalesce(string_agg(message, ' / ' order by message), '') from public.app_errors where area = 'cron'"; }
espera() { local i; for i in $(seq 300); do [ "$(b -c "$1")" = t ] && return; sleep 0.05; done; return 1; }  # hasta que sea verdad
andando="select exists (select 1 from pg_stat_activity where datname = current_database() and state = 'active' and query like"
haz() { b -c "select prueba.haz('$1')"; }
sos() { haz "$1: select public.trigger_panic(prueba.n(''$2''), prueba.u(''garita-sitio''), null, 14.6, -90.5, now())"; }

c1() {
  local a e; a="$(marca)"; e="$(vuelta reloj-urgente)$(vuelta reloj-minuto)"
  t "C1 una vuelta de cada reloj termina bien $e" "$([ -z "$e" ] && echo 1)"
  t "C1 corrieron las trece y cada una dice cuándo terminó: faltan [$(sin_terminar "$a")]" "$([ -z "$(sin_terminar "$a")" ] && [ "$(b -c "select count(*) from private.clock_steps where done_at >= started_at")" = 13 ] && echo 1)"
}
# A quién se le avisó de un pánico o una alerta, y desde qué minuto. Lo que suena por sí solo es de los tres relojes que quedaron aparte.
solos() { b -c "select private.panic_admin_tick()" -c "select private.panic_help_tick()" -c "select private.alert_ladder_tick()"; }
suena_adm() { b -c "select count(*) from public.push_outbox where user_id = prueba.u('adm') and subject_id = $1"; }
c2() {
  local e x n1 n2
  e="$(b -c "select schedule || ' ' || command from cron.job where jobname = 'panic-admin' and active")"
  t "C2 el pánico sigue subiendo en su propio reloj, cada 30 s [$e]" "$([ "$e" = "30 seconds select private.panic_admin_tick()" ] && echo 1)"
  sos g1 sos1 >/dev/null; vuelta reloj-urgente >/dev/null; solos >/dev/null
  x="$(b -c "select count(distinct user_id) from public.push_outbox where subject_id = prueba.u('sos1') and user_id in (prueba.u('sup'), prueba.u('mon'))")"
  b -c "select prueba.corre('119 seconds'::interval - (now() - created_at)) from public.panic_events" >/dev/null; b -c "select private.panic_admin_tick()" >/dev/null; n1="$(suena_adm "prueba.u('sos1')")"
  b -c "select prueba.corre('2 seconds')" >/dev/null; b -c "select private.panic_admin_tick()" >/dev/null; n2="$(suena_adm "prueba.u('sos1')")"
  t "C2 le suena de una vez a supervisor y monitoreo ($x), a administración antes de los 2 minutos no ($n1) y a los 2 minutos sí ($n2)" "$([ "$x" = 2 ] && [ "$n1" = 0 ] && [ "$n2" -ge 1 ] && echo 1)"
}
c3() {
  local a e
  arma -c "select prueba.cambia('cover_arrival_tick', ''), prueba.cambia('supervisor_idle_tick', ''), prueba.cambia('photo_tick', 'raise exception ''se rompió la foto'';')"
  # Una alerta que nace siendo un caso pide su número al guardar, y ahí es donde falla.
  arma -c "create or replace function private.alert_number_last() returns trigger language plpgsql as \$\$ begin raise exception 'se rompió la numeración'; end \$\$" \
    -c "select prueba.cambia('relief_tick', 'insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, kind) values (prueba.u(''empresa''), prueba.u(''garita-sitio''), ''other'', gen_random_uuid(), ''orange'', ''Sin número'', ''prueba'', ''otro'');')"
  a="$(marca)"; e="$(vuelta reloj-minuto)"
  t "C3 fallan dos y las otras ocho terminan [$(sin_terminar "$a" reloj-minuto)]" "$([ "$(sin_terminar "$a" reloj-minuto)" = "photo_tick relief_tick" ] && echo 1)"
  t "C3 lo que hicieron las otras queda guardado, y de las que fallaron no queda nada a medias" \
    "$([ "$(b -c "select string_agg(step, ' ' order by step) from prueba.hizo")" = "cover_arrival_tick supervisor_idle_tick" ] && [ "$(b -c "select count(*) from public.alerts where title = 'Sin número'")" = 0 ] && echo 1)"
  t "C3 la vuelta termina en error con el nombre de las dos y su motivo, también la que falla al guardar: $(head -1 <<<"$e")" "$([[ "$e" == *ERROR*"photo_tick: se rompió la foto"* && "$e" == *"relief_tick: se rompió la numeración"* ]] && echo 1)"
}
c4() {
  local k a antes e malas="" cortes=0
  arma -c "select prueba.cambia('photo_tick', 'perform pg_sleep(60);')"; antes="$(marca)"
  for k in 1 2 3; do
    a="$(marca)"; e="$(vuelta reloj-minuto 3s)"; [[ "$e" == *ERROR*photo_tick:* ]] && cortes=$((cortes+1))
    # Con el plazo acabado no empieza ninguna más: ya correría sin plazo.
    [ "$(b -c "select step from private.clock_steps where clock = 'reloj-minuto' order by started_at desc nulls last limit 1")" = photo_tick ] || malas="$malas vuelta $k: empezó otra después del corte;"
    # Desde que empezó la vuelta de antes, cada una de las otras terminó al menos una vez.
    [ $k -gt 1 ] && [ "$(sin_terminar "$antes" reloj-minuto)" != photo_tick ] && malas="$malas vuelta $k: $(sin_terminar "$antes" reloj-minuto);"
    [ $k -gt 1 ] && antes="$a"
  done
  t "C4 una se traba hasta el plazo en tres vueltas seguidas ($cortes) y todas las demás corren en esa vuelta o en la siguiente$malas" "$([ $cortes = 3 ] && [ -z "$malas" ] && echo 1)"
  t "C4 la trabada queda anotada con su nombre: $(anotadas)" "$([[ "$(anotadas)" == 'Falló la tarea automática "photo_tick": '* ]] && echo 1)"
}
# Un pánico que nadie atiende, otro que atendieron y la ayuda no llegó, y una alerta naranja: en qué minuto le suena a administración cada uno.
sube() {  # base, trabados o nada
  local m x; B="${DB%/*}/$1"; copia_de_aqui "$1"
  if [ -n "$2" ]; then arma -c "select prueba.cambia('monitor_gap_tick', 'perform pg_sleep(120);'), prueba.cambia('photo_tick', 'perform pg_sleep(120);')" -c "select prueba.primero('monitor_gap_tick', 'photo_tick')"
    vuelta reloj-urgente >/dev/null & vuelta reloj-minuto >/dev/null &
    espera "select count(*) = 2 from pg_stat_activity where datname = current_database() and state = 'active' and wait_event = 'PgSleep'" || echo "no se trabaron"; fi
  sos g1 sos1 >/dev/null; sos g2 sos2 >/dev/null; haz "sup: select public.attend_panic(prueba.u(''sos2''))" >/dev/null
  haz "datos: insert into public.alerts (id, company_id, site_id, source, source_id, severity, title, detail, kind) values (prueba.n(''naranja''), prueba.u(''empresa''), prueba.u(''garita-sitio''), ''other'', gen_random_uuid(), ''orange'', ''Naranja de prueba'', ''prueba'', ''otro'')" >/dev/null
  for m in $(seq 0 40); do
    [ -z "$2" ] && { vuelta reloj-urgente; vuelta reloj-minuto; }; solos >/dev/null
    for x in sos1 sos2 naranja; do [ "$(suena_adm "prueba.u('$x')")" -gt 0 ] && [ ! -e "$TMP/$1.$x" ] && echo "$m" > "$TMP/$1.$x"; done
    b -c "select prueba.pasa(1)" >/dev/null
  done
  [ -n "$2" ] && [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and state = 'active' and wait_event = 'PgSleep'")" != 2 ] && echo "se destrabaron antes de tiempo"
  [ -n "$2" ] && b -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = current_database() and wait_event = 'PgSleep'" >/dev/null
  echo "$(for x in sos1 sos2 naranja; do cat "$TMP/$1.$x" 2>/dev/null || echo nunca; done)" | tr '\n' ' '
}
c5() {
  sube relojes_c5_sano "" > "$TMP/sano" & sube relojes_c5 si > "$TMP/trabado"; wait
  t "C5 con los dos relojes trabados, a administración le suenan en el mismo minuto que con los dos sanos (sin atender, sin llegada y naranja: $(cat "$TMP/sano")y trabados: $(cat "$TMP/trabado"))" \
    "$(! grep -q nunca "$TMP/sano" && cmp -s "$TMP/sano" "$TMP/trabado" && [[ "$(cat "$TMP/sano")" =~ ^[23]\ [0-9]+\ [0-9]+\ $ ]] && echo 1)"
}
c6() {
  local a e t0 una tres
  b -c "begin" -c "select 1 from prueba.filas for update" -c "select pg_sleep(40)" >/dev/null &
  espera "$andando 'select pg_sleep(40)%')"
  arma -c "select prueba.cambia('photo_tick', 'update prueba.filas set v = 1 where n = 1;')"
  a="$(marca)"; t0=$(ms); e="$(vuelta reloj-minuto)"; una=$(( $(ms) - t0 ))
  t "C6 una fila ocupada: la espera se corta a los 5 s (la vuelta, $una ms), falla esa y siguen las demás [$(sin_terminar "$a" reloj-minuto)]" \
    "$([ "$una" -ge 4900 ] && [ "$una" -lt 8000 ] && [[ "$e" == *"photo_tick: canceling statement due to lock timeout"* ]] && [ "$(sin_terminar "$a" reloj-minuto)" = photo_tick ] && echo 1)"
  arma -c "select prueba.cambia('photo_tick', 'for i in 1..3 loop begin update prueba.filas set v = 1 where n = i; exception when lock_not_available then null; end; end loop;')"
  a="$(marca)"; t0=$(ms); e="$(vuelta reloj-minuto)"; tres=$(( $(ms) - t0 ))
  t "C6 tres filas ocupadas que la revisión va dejando: hasta 15 s ($tres ms) y siguen todas $e" "$([ "$tres" -ge 14900 ] && [ "$tres" -lt 18000 ] && [ -z "$e$(sin_terminar "$a" reloj-minuto)" ] && echo 1)"
  b -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(40)%'" >/dev/null
}
c7() {
  local a faltan; arma -c "select prueba.cambia('presence_tick', 'perform pg_sleep(60);'), prueba.cambia('cover_arrival_tick', '')"
  a="$(marca)"; vuelta reloj-minuto >/dev/null &
  espera "$andando 'call private.clock_lap%' and wait_event = 'PgSleep')"; b -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = current_database() and query like 'call private.clock_lap%'" >/dev/null; wait
  faltan="$(sin_empezar "$a")"
  t "C7 matan la conexión a mitad: lo ya hecho queda, y faltaron [$faltan]" "$([ -n "$faltan" ] && [ "$(b -c "select string_agg(step, ' ') from prueba.hizo")" = cover_arrival_tick ] && [ "$(b -c "select count(*) from private.clock_steps where clock = 'reloj-minuto' and done_at > '$a'")" -ge 1 ] && echo 1)"
  arma -c "select prueba.cambia('presence_tick', '')"; a="$(marca)"; vuelta reloj-minuto >/dev/null
  t "C7 la vuelta siguiente empieza por las que faltaron y termina todas" "$([ "$(empiezan $(wc -w <<<"$faltan"))" = "$faltan" ] && [ -z "$(sin_terminar "$a" reloj-minuto)" ] && echo 1)"
}
empiezan() { b -c "select string_agg(step, ' ' order by step) from (select step from private.clock_steps where clock = 'reloj-minuto' order by started_at limit $1) x"; }
c8() {
  local a faltan e; arma -c "select prueba.cambia('cover_arrival_tick', 'perform pg_sleep(21);'), prueba.cambia('patrol_tick', 'perform pg_sleep(21);')"
  a="$(marca)"; e="$(vuelta reloj-minuto)"; faltan="$(sin_empezar "$a")"
  t "C8 pasados los 40 s no empieza otra y la vuelta termina bien $e: faltaron [$faltan]" "$([ -z "$e" ] && [ "$(wc -w <<<"$faltan")" = 7 ] && echo 1)"
  arma -c "select prueba.cambia('cover_arrival_tick', ''), prueba.cambia('patrol_tick', '')"; vuelta reloj-minuto >/dev/null
  t "C8 las que faltaron van primero en la vuelta siguiente" "$([ "$(empiezan 7)" = "$faltan" ] && echo 1)"
}
vieja() { arma -c "select prueba.cambia('start_tick', 'perform pg_sleep($1);')"; b -c "select private.start_tick()" > "$TMP/vieja.$1" & espera "$andando 'select private.start_tick()%' and wait_event = 'PgSleep')"; }
c13_sigue() {
  local a; vieja 6; a="$(marca)"; vuelta reloj-minuto >/dev/null
  t "C13 la revisión del reloj viejo sigue corriendo: la vuelta nueva la salta y corre las demás [$(sin_terminar "$a" reloj-minuto)]" "$([ "$(sin_terminar "$a" reloj-minuto)" = start_tick ] && [ "$(sin_empezar "$a")" = start_tick ] && echo 1)"
  wait; t "C13 la vieja termina y lo suyo queda" "$([ "$(b -c "select count(*) from prueba.hizo where step = 'start_tick'")" = 1 ] && echo 1)"
  arma -c "select prueba.cambia('start_tick', '')"; vuelta reloj-minuto >/dev/null
  t "C13 y va primera en la vuelta siguiente" "$([ "$(empiezan 1)" = start_tick ] && echo 1)"
  # El nombre se compara entero, con su paréntesis: otra función que empieza igual no la hace saltar.
  b -c "create function private.start_tick_otra() returns void language sql as 'select pg_sleep(20)'" >/dev/null
  b -c "select private.start_tick_otra()" >/dev/null 2>&1 & espera "$andando 'select private.start_tick_otra()%' and wait_event = 'PgSleep')"; a="$(marca)"; vuelta reloj-minuto >/dev/null
  t "C13 una función con el nombre parecido no la hace saltar" "$([ -z "$(sin_terminar "$a" reloj-minuto)" ] && echo 1)"
  b -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = current_database() and query like 'select private.start_tick_otra%'" >/dev/null
}
c13_cortan() {
  local a; vieja 60; b -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = current_database() and query like 'select private.start_tick()%'" >/dev/null; wait
  t "C13 si cortan la vieja, no queda nada a medias" "$([ "$(b -c "select count(*) from prueba.hizo")" = 0 ] && echo 1)"
  arma -c "select prueba.cambia('start_tick', '')"; a="$(marca)"; vuelta reloj-minuto >/dev/null
  t "C13 y la primera vuelta la corre entera" "$([ -z "$(sin_terminar "$a" reloj-minuto)" ] && [ "$(b -c "select count(*) from prueba.hizo")" = 1 ] && echo 1)"
}
copia_de_aqui() { local i; for i in $(seq 40); do psql "$ADM" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists $1 with (force)" -c "create database $1 template relojes_molde" >/dev/null 2>&1 && return; sleep 0.3; done; echo "no se pudo copiar"; }
for x in $CASOS; do ( trap - EXIT; r=""; B="${DB%/*}/relojes_$x"; [ $x = c5 ] || copia_de_aqui relojes_$x; $x > "$TMP/dijo.$x" 2>&1; echo "$r" > "$TMP/r.$x" ) & done; wait
for x in $CASOS; do s="$(cat "$TMP/r.$x" 2>/dev/null)"; r="$r${s:-$'\n'$x no contestó: FALLA}"; [ -s "$TMP/dijo.$x" ] && r="$r"$'\n'"$x dijo de más ($(head -c 300 "$TMP/dijo.$x")): FALLA"; done
echo "INFORME:$r"
