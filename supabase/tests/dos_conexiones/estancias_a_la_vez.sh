#!/usr/bin/env bash
# Quién está en cada puesto, guardado, con DOS PERSONAS (o dos teléfonos) EN EL MISMO SEGUNDO y publicando con gente adentro
# (docs/disenos/estancias-en-el-puesto.md, casos C21 a C24). Después de cada cruce, lo guardado tiene que ser lo que hoy se deduce.
# Hay dos maneras de cruzarse, y cada una ve daños que la otra no:
#   · cruza: en los dos órdenes, con el primero ya terminado de tocar pero sin guardar, que es cuando el segundo no lo ve.
#   · juntos: los dos tocan en el mismo instante, muchas veces. Solo así se ve a dos que toman los puestos en orden contrario.
# Al final se le quita al código cada candado, de a uno, y la prueba tiene que salir en rojo con cada uno.
# Uso: estancias_a_la_vez.sh <url de la base de pruebas>. Trabaja en copias, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
cd "$RAIZ"; . "$COMUN/base_antes.sh"
copia estancias_vez "$COMUN/reloj.sql" "$COMUN/estancias.sql"; BASE="$COPIA"
c() { psql "$BASE" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
# La puerta (private.entry_gate) queda abierta en esta copia. Aquí se miden los candados del puesto y de la persona, y ella solo lee: no toma ninguno.
# Con ella cerrada no se podría armar lo peor, que es una persona recibiendo dos puestos en el mismo segundo. Los cruces con turno, y con la puerta
# puesta, están en candado_del_puesto.sh, cambiar_de_puesto_a_la_vez.sh y recibir_y_quitar_del_sitio.sh.
c -c "create or replace function private.entry_gate(p_guard uuid, p_site uuid, p_post uuid, p_at timestamptz) returns uuid language sql stable as 'select null::uuid'" > "$TMP/puerta"
[ -s "$TMP/puerta" ] && mala "no se pudo abrir la puerta: $(head -1 "$TMP/puerta")"
# Un mundo nuevo y lo que pasa antes, guardado de verdad.
arma() { local e; e="$(c -1 -c "select est.mundo()" -c "$1" -c "delete from est.quien where k = 'ahora'")" || r="$r"$'\n'"no se pudo armar el caso ($(grep -m1 ERROR <<< "$e")): FALLA"; }
# Un lado: toca, avisa que terminó y tarda en guardar. A las 12:50 del reloj de prueba.
lado() {  # orden, segundos que tarda en guardar, marca, archivo
  printf '%s\n' "set deadlock_timeout = '100ms'; set lock_timeout = '15s'; begin; select est.va(50);" "$1;" "\\! touch $3" "select pg_sleep($2); commit;" | psql "$BASE" -qAtX > "$4" 2>&1
}
# Los dos a la vez, y dice si alguno vio un error y cómo quedó.
cruza() {  # nombre, lo de antes, lo que hace uno, lo que hace el otro, cómo tiene que quedar: una de las dos (según quién entre primero)
  local o uno dos mal sale
  for o in 1 2; do
    arma "$2"; [ $o = 1 ] && { uno="$3"; dos="$4"; } || { uno="$4"; dos="$3"; }
    rm -f "$TMP"/marca*; lado "$uno" 0.6 "$TMP/marca1" "$TMP/uno" & while [ ! -e "$TMP/marca1" ]; do sleep 0.02; done
    lado "$dos" 0 "$TMP/marca2" "$TMP/dos"; wait $!
    mal="$(cat "$TMP/uno" "$TMP/dos" | grep -m1 -E 'ERROR|deadlock')"
    sale="$(c -1 -c "do \$\$ begin perform est.va(51); end \$\$" -c "select est.abiertas() || ' / ' || est.difs()")"
    t "$1, orden $o ($sale${mal:+; $mal})" "$([ -z "$mal" ] && { [ "$sale" = "$5 / igual" ] || [ "$sale" = "$6 / igual" ]; } && echo 1)"
  done
}
# Los dos en el mismo instante, tantas veces. Deja VUELTAS (las que se corrieron) y MALAS; con "hasta la primera" para al ver una.
juntos() {  # lo de antes, lo que hace uno, lo que hace el otro, cómo tiene que quedar, veces, hasta la primera (o vacío)
  local ini sale; VUELTAS=0; MALAS=0; DICE=""
  toca() { printf '%s\n' "set deadlock_timeout = '100ms'; set lock_timeout = '15s'; begin; select est.va(50);" \
    "select pg_sleep(greatest(0, $ini + random() * 0.012 - extract(epoch from pg_catalog.clock_timestamp())));" "$1; commit;" | psql "$BASE" -qAtX 2>&1; }
  while [ $VUELTAS -lt "$5" ]; do
    arma "$1"; VUELTAS=$((VUELTAS + 1)); ini="$(c -c "select extract(epoch from pg_catalog.clock_timestamp()) + 0.15")"
    toca "$2" > "$TMP/uno" & toca "$3" > "$TMP/dos"; wait $!
    sale="$(grep -hoE 'ERROR [0-9A-Z]{5} .*|ERROR:.*' "$TMP/uno" "$TMP/dos" | sed 's/.*ERROR \([0-9A-Z]\{5\} \)/ERROR \1/' | head -1)"
    sale="${sale:-$(c -1 -c "do \$\$ begin perform est.va(51); end \$\$" -c "select est.abiertas() || ' / ' || est.difs()")}"
    [ "$sale" = "$4 / igual" ] && continue
    MALAS=$((MALAS + 1)); DICE="; $sale"; [ -n "${6:-}" ] && return
  done
}

ENVIO="select est.va(20); select est.manda('Juan');"
cruza "C21 Ana y Beto se cruzan de puesto" "select est.recibe('Ana', 'Garita'); select est.recibe('Beto', 'Portón');" \
  "select est.recibe('Ana', 'Portón')" "select est.recibe('Beto', 'Garita')" "Ana tiene Portón | Beto tiene Garita" -
CRUCE=("select est.recibe('Ana', 'Garita'); select est.recibe('Beto', 'Portón');" "select est.recibe('Ana', 'Portón')" "select est.recibe('Beto', 'Garita')" "Ana tiene Portón | Beto tiene Garita")
juntos "${CRUCE[@]}" 40
t "C21 Ana y Beto se cruzan de puesto en el mismo instante ($MALAS mal de $VUELTAS veces$DICE)" "$([ $MALAS = 0 ] && echo 1)"
CAMBIO=("${CRUCE[0]}" "select est.rota('Ana', 'Garita', 'Portón')" "select est.rota('Beto', 'Portón', 'Garita')" "${CRUCE[3]}")
juntos "${CAMBIO[@]}" 20
t "C21 lo mismo, con \"Cambiar de puesto\" ($MALAS mal de $VUELTAS veces$DICE)" "$([ $MALAS = 0 ] && echo 1)"
cruza "C22 Ana recibe dos puestos desde dos teléfonos" "select 1" \
  "select est.recibe('Ana', 'Garita')" "select est.recibe('Ana', 'Portón')" "Ana tiene Garita" "Ana tiene Portón"
cruza "C22b Juan llega a cubrir Garita y la recibe" "$ENVIO" "select est.llega('Juan')" "select est.recibe('Juan', 'Garita')" "Juan tiene Garita" -
cruza "C22b Juan llega a cubrir Garita y recibe Portón" "$ENVIO" "select est.llega('Juan')" "select est.recibe('Juan', 'Portón')" "Juan tiene Portón" -
cruza "C22b lo mismo, y había tocado Llegué antes, sin señal" "$ENVIO" "select est.llega('Juan', 40)" "select est.recibe('Juan', 'Portón')" "Juan tiene Portón" -
cruza "C22b Juan llega a cubrir Garita y recibe Bodega, en otro sitio" "$ENVIO" "select est.llega('Juan')" "select est.recibe('Juan', 'Bodega')" "Juan tiene Bodega" -
cruza "C22b lo mismo, y había tocado Llegué antes, sin señal" "$ENVIO" "select est.llega('Juan', 40)" "select est.recibe('Juan', 'Bodega')" "Juan tiene Bodega" -
EVA="select est.recibe('Eva', 'Portón'); select est.va(20); select est.manda('Eva');"
RELOJ="select private.post_absent_tick()"
cruza "C23 Eva llega a cubrir mientras Leo recibe ese puesto" "$EVA" "select est.llega('Eva')" "select est.recibe('Leo', 'Garita')" "Eva tiene Portón | Leo tiene Garita" -
cruza "C23 Eva llega a cubrir mientras Ana recibe el que ella deja" "$EVA" "select est.llega('Eva')" "select est.recibe('Ana', 'Portón')" "Ana tiene Portón | Eva cubre Garita" -
cruza "C23 Eva llega a cubrir mientras corre el reloj" "$EVA" "select est.llega('Eva')" "$RELOJ" "Eva cubre Garita | Eva tiene Portón" -
cruza "C23 Ana cambia de puesto mientras corre el reloj" "select est.recibe('Ana', 'Garita')" "select est.rota('Ana', 'Garita', 'Portón')" "$RELOJ" "Ana tiene Portón" -
cruza "C23 Ana entrega mientras Beto recibe" "select est.recibe('Ana', 'Garita')" "select est.entrega('Ana', 'Garita')" "select est.recibe('Beto', 'Garita')" "Beto tiene Garita" -
cruza "C23 desactivan a Ana mientras recibe otro puesto" "select est.recibe('Ana', 'Garita')" "select est.recibe('Ana', 'Portón')" "select est.desactiva('Ana')" "nadie" "Ana tiene Portón"

# Le asignan el puesto a quien ya había llegado sin que se supiera cuál (C48 de docs/disenos/quien-esta-en-el-puesto.md, reglas base 1 y 4).
# Un turno sin puesto solo puede ser de los de antes (regla base 1): se carga como dato ya guardado.
SIN="set session_replication_role = replica; update public.shifts set post_id = null where id = est.i('turno'); set session_replication_role = origin; update public.guard_sites set post_id = null where guard_id = est.i('Leo'); select est.va(20); select est.manda('Juan'); select est.va(30); select est.llega('Juan');"
ASIGNA="update public.shifts set post_id = est.i('Portón') where id = est.i('turno');"
LLEGO="select private.cover_arrival_tick()"
cruza "C48 el reloj anota a Juan en Portón mientras él recibe Bodega" "$SIN $ASIGNA" "$LLEGO" "select est.recibe('Juan', 'Bodega')" "Juan tiene Bodega" -
cruza "C48 el reloj anota a Juan en Portón mientras él recibe Garita" "$SIN $ASIGNA" "$LLEGO" "select est.recibe('Juan', 'Garita')" "Juan tiene Garita" -
cruza "C48 el reloj corre dos veces a la vez" "$SIN $ASIGNA" "$LLEGO" "$LLEGO" "Juan cubre Portón" -
cruza "C48 el reloj anota a Juan mientras vuelve a entrar su \"Llegué\"" "$SIN $ASIGNA" "$LLEGO" "select est.llega('Juan')" "Juan cubre Portón" -
# C52: la primera de la fila tiene su candado tomado (su teléfono está a media acción y no termina). El reloj no la espera más de lo que tiene
# para esperar (5 segundos en private.clock_lap; aquí medio): entra Juan, y ella en la pasada siguiente.
arma "set session_replication_role = replica; update public.shifts set post_id = null where id = est.i('turno'); set session_replication_role = origin; update public.guard_sites set post_id = null where guard_id = est.i('Leo'); select est.va(20); select est.manda('Sahir'); select est.va(25); select est.llega('Sahir');
  insert into est.quien values ('otro', gen_random_uuid()); set session_replication_role = replica; insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (est.i('otro'), est.i('empresa'), est.i('Norte'), null, est.i('Eva'), est.hora(0), est.hora(120)); set session_replication_role = origin;
  insert into public.site_posts (company_id, site_id, name) values (est.i('empresa'), est.i('Norte'), 'Rampa');
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind) values (est.i('empresa'), est.i('Norte'), est.i('Bodega'), est.i('Eva'), 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
  select est.ya('Josselyn', format('select public.shift_cover(%L, %L, null, ''prueba'', %L, false)', est.i('otro'), est.i('Juan'), reloj.now() + interval '15 minutes')); select est.va(30); select est.llega('Juan', null, est.i('otro'));
  update public.shifts set post_id = est.i('Portón') where id = est.i('turno'); update public.shifts set post_id = est.i('Bodega') where id = est.i('otro');"
rm -f "$TMP"/marca*; lado "select private.post_person_lock(est.i('Sahir'))" 2 "$TMP/marca1" "$TMP/uno" & while [ ! -e "$TMP/marca1" ]; do sleep 0.02; done
c -1 -c "set local lock_timeout = '500ms'" -c "select est.va(50)" -c "$LLEGO" > /dev/null; sale="$(c -c "select est.abiertas()")"; wait $!
c -1 -c "select est.va(51)" -c "$LLEGO" > /dev/null; despues="$(c -c "select est.abiertas()")"
t "C52 la primera de la fila tiene su candado tomado: Juan entra igual ($sale), y ella en la pasada siguiente ($despues)" "$([ "$sale" = "Juan cubre Bodega" ] && [ "$despues" = "Juan cubre Bodega | Sahir cubre Portón" ] && echo 1)"

# La prueba se prueba: se le quita al código un candado a la vez, sobre la función de verdad, y algún cruce tiene que salir mal.
# Un candado nuevo de esta parte se agrega aquí con el cruce que lo cuida.
sin() {  # función, lo que se le quita, lo que queda en su lugar
  c -v f="$1" -v a="$2" -v b="$3" -f - > "$TMP/sin" <<'SQL'
create table if not exists est.antes (f text primary key, def text not null);
insert into est.antes values (:'f', pg_get_functiondef(:'f'::regproc));
select case when cardinality(string_to_array(def, :'a')) = 2 then replace(def, :'a', :'b')
            else 'do $x$ begin raise exception ''lo que se quita no está, o está más de una vez''; end $x$' end from est.antes where f = :'f' \gexec
SQL
  [ $? = 0 ] || mala "no se pudo quitar el candado de $1: $(grep -m1 ERROR "$TMP/sin")"
}
devuelve() { c -c "do \$\$ declare v text; begin for v in select def from est.antes loop execute v; end loop; delete from est.antes; end \$\$" > /dev/null || mala "no se pudo devolver el candado"; }
# Cuántos cruces hacen el daño que ese candado evita: alguien queda donde no va, o la base le rechaza su segundo puesto con un error (la
# regla de "uno solo" de post_stays). Otro error no cuenta: sería la prueba rota.
ve() {  # qué se quitó, lo de cruza (cinco datos por cruce)
  local que="$1" bien="$r" mal todos; shift; r=""
  while [ $# -gt 0 ]; do cruza "sin candado" "$1" "$2" "$3" "$4" "$5"; shift 5; done
  mal="$(grep 'FALLA$' <<< "$r" | grep -cE '^[^;]*$|post_stays_one_held')"; todos="$(grep -c 'sin candado' <<< "$r")"; r="$bien"
  t "$que, la prueba lo ve ($mal de $todos cruces mal)" "$([ "$mal" -gt 0 ] && echo 1)"
}
PERSONA="perform private.post_person_lock"
sin private.post_move_lock "$PERSONA(p_guard)" "null"
ve "C22 si recibir no toma a la persona" "select 1" "select est.recibe('Ana', 'Garita')" "select est.recibe('Ana', 'Bodega')" "Ana tiene Garita" "Ana tiene Bodega"
devuelve
sin private.cover_arrive_lock "$PERSONA(p_user)" "null"
ve "C22b si llegar a cubrir no toma a la persona" "$ENVIO" "select est.llega('Juan')" "select est.recibe('Juan', 'Bodega')" "Juan tiene Bodega" - \
  "$ENVIO" "select est.llega('Juan', 40)" "select est.recibe('Juan', 'Bodega')" "Juan tiene Bodega" -
devuelve
sin private.post_stay_place "$PERSONA(c.covered_by)" "null"
ve "C48 si el reloj no toma a la persona" "$SIN $ASIGNA" "$LLEGO" "select est.recibe('Juan', 'Bodega')" "Juan tiene Bodega" -
devuelve
sin private.post_move_lock "st.guard_id = p_guard" "false"
juntos "${CRUCE[@]}" 40 "hasta la primera"
t "C21 si recibir no toma el puesto que se deja, la prueba lo ve ($MALAS mal en $VUELTAS veces$DICE)" "$([[ "$DICE" == *40P01* ]] && echo 1)"
# "Cambiar de puesto" lo toma dos veces: por lo guardado y porque el teléfono dice de cuál sale. Se ve al quitar las dos.
sin public.rotate_post "array[p_from_post, p_to_post]" "array[p_to_post]"
juntos "${CAMBIO[@]}" 40 "hasta la primera"
t "C21 si cambiar de puesto tampoco lo toma, la prueba lo ve ($MALAS mal en $VUELTAS veces$DICE)" "$([[ "$DICE" == *40P01* ]] && echo 1)"
devuelve

# C24: PUBLICAR CON GENTE ADENTRO. La base como estaba antes, con seis guardas que reciben, cambian y entregan sin parar y con el reloj de verdad.
UNA=20261226083300_estancias_lo_que_se_agrega.sql; DOS=20261226083700_estancias_desde_ahora.sql
base_antes estancias_antes "$UNA"
cat > "$TMP/gente.sql" <<'SQL'
create schema gente; grant usage on schema gente to authenticated;
create table gente.g (n int primary key, id uuid default gen_random_uuid(), sitio uuid default gen_random_uuid(), garita uuid default gen_random_uuid(), porton uuid default gen_random_uuid());
insert into gente.g (n) select generate_series(1, 8);
insert into public.companies (id, name) values ('00000000-0000-4000-8000-000000000224', 'Publicar');
insert into public.company_shift_rules (company_id, strict_start) values ('00000000-0000-4000-8000-000000000224', false) on conflict (company_id) do update set strict_start = false;
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
select id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', id || '@prueba.invalid', '', now(), now(), now(), '{}', '{}' from gente.g;
insert into public.profiles (id, company_id, role, full_name, username) select id, '00000000-0000-4000-8000-000000000224'::uuid, 'guard', 'Guarda ' || n, 'p' || left(replace(id::text, '-', ''), 14) from gente.g;
insert into public.sites (id, company_id, name, lat, lng, radius_m) select sitio, '00000000-0000-4000-8000-000000000224'::uuid, 'Sitio ' || n, 14.6, -90.5, 100 from gente.g;
insert into public.site_posts (id, company_id, site_id, name) select garita, '00000000-0000-4000-8000-000000000224'::uuid, sitio, 'Garita' from gente.g union all select porton, '00000000-0000-4000-8000-000000000224'::uuid, sitio, 'Portón' from gente.g;
insert into public.guard_sites (guard_id, site_id, company_id) select id, sitio, '00000000-0000-4000-8000-000000000224'::uuid from gente.g;
-- Lo que hace el guarda n en su vuelta k: recibe Garita, recibe Portón, y cada cinco vueltas entrega.
create function gente.toca(p_n int, p_k int) returns uuid language plpgsql as $$
declare x gente.g; v uuid;
begin
  select * into x from gente.g where n = p_n;
  perform set_config('request.jwt.claims', json_build_object('sub', x.id, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select r_id into v from public.record_handover(gen_random_uuid(), case when p_k % 2 = 0 then x.garita else x.porton end, case when p_k % 5 = 4 then 'delivery' else 'reception' end, '[]'::jsonb, p_lat => 14.6, p_lng => -90.5);
  reset role;
  return v;
end $$;
SQL
psql "$ANTES" -qAtX -v ON_ERROR_STOP=1 -1 -f "$TMP/gente.sql" >"$TMP/gente" 2>&1 || mala "no se pudo armar la gente: $(grep -m1 ERROR "$TMP/gente")"
# Lo guardado contra lo que hoy se deduce, con la hora, y que cada acta nueva tenga su estancia.
cat > "$TMP/mira.sql" <<'SQL'
with hoy as (
  select sp.id as post, o.guard_id as guard, true as tiene, o.since from public.site_posts sp cross join lateral private.post_occupants(sp.id) o
  union all select sp.id, c.user_id, false, null from public.site_posts sp cross join lateral private.post_cover(sp.id) c),
g as (select post_id as post, guard_id as guard, reception_id is not null as tiene, case when reception_id is not null then since end as since from public.post_stays where ended_at is null)
select (select count(*) from hoy) || ' en su puesto, ' || (select count(*) from hoy h full join g on (g.post, g.guard, g.tiene) = (h.post, h.guard, h.tiene) and g.since is not distinct from h.since
  where h.post is null or g.post is null) || ' distintos';
SQL
publica() {  # la segunda migración que se prueba. Deja SALE, TARDA, ERRORES y QUEDA
  local n k gente="" lenta
  copia_de estancias_publica estancias_antes; local b="${DB%/*}/estancias_publica"; COPIAS="$COPIAS estancias_publica"
  p() { psql "$b" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
  rm -f "$TMP/fin" "$TMP"/dice*; SALE=publicada; TARDA=""
  for n in 1 2 3 4 5 6; do
    ( k=0; while [ ! -e "$TMP/fin" ]; do p -c "begin; select gente.toca($n, $k); select pg_sleep(0.01); commit;" >> "$TMP/dice$n"; k=$((k + 1)); done ) & gente="$gente $!"
  done
  sleep 1
  local f t0; for f in "supabase/migrations/$UNA" "$1"; do
    # Dos guardas con mala señal: su acta empieza antes de publicar y tarda en guardarse.
    lenta=""; for n in 7 8; do p -c "begin; select gente.toca($n, 0); select pg_sleep($((n - 5)).5); commit;" >> "$TMP/dice$n" & lenta="$lenta $!"; sleep 0.3; done
    t0="$(ms)"; p -1 -f "$f" > "$TMP/publica" || SALE="$(grep -m1 ERROR "$TMP/publica")"; TARDA="$TARDA $(( $(ms) - t0 )) ms"
    wait $lenta
  done
  sleep 1; touch "$TMP/fin"; wait $gente
  ERRORES="$(cat "$TMP"/dice* | grep -c ERROR) errores en $(cat "$TMP"/dice* | grep -cE '^[0-9a-f-]{36}$') actas"
  QUEDA="$(p -f "$TMP/mira.sql")"
}
publica "supabase/migrations/$DOS"
t "C24 seis guardas sin parar y dos con mala señal mientras se publica: nadie ve un error y queda quien está ($SALE;$TARDA; $ERRORES; $QUEDA)" \
  "$([ "$SALE" = publicada ] && [[ "$ERRORES" == "0 errores"* ]] && [[ "$QUEDA" =~ ^[1-9].*,\ 0\ distintos$ ]] && echo 1)"
# Si cargara antes de tomar las tablas, el acta que venía en camino se quedaría sin estancia.
python3 - "supabase/migrations/$DOS" "$TMP/mal.sql" <<'PY' || mala "no se pudo armar la migración mal ordenada"
import sys
t = open(sys.argv[1]).read(); carga = "select private.post_stay_load(now());\n"
assert t.count(carga) == 1 and t.count("do $$\n") >= 1
open(sys.argv[2], "w").write(t.replace(carga, "").replace("do $$\n", carga + "do $$\n", 1))
PY
publica "$TMP/mal.sql"
t "C24 cargando antes de tomar las tablas alguien se quedaría afuera: la prueba lo ve ($SALE; $ERRORES; $QUEDA)" "$([[ "$QUEDA" != *", 0 distintos" ]] && echo 1)"
echo "INFORME:$r"
