#!/usr/bin/env bash
# Quién está en cada puesto, guardado, con DOS PERSONAS (o dos teléfonos) EN EL MISMO SEGUNDO y publicando con gente adentro
# (docs/disenos/estancias-en-el-puesto.md, casos C21 a C24). Después de cada cruce, lo guardado tiene que ser lo que hoy se deduce.
# Cada cruce se corre en los dos órdenes y con el primero ya terminado de tocar pero sin guardar, que es cuando el segundo no lo ve.
# Uso: estancias_a_la_vez.sh <url de la base de pruebas>. Trabaja en copias, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
copia estancias_vez "$COMUN/reloj.sql" "$COMUN/estancias.sql"; BASE="$COPIA"
c() { psql "$BASE" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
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

ENVIO="select est.va(20); select est.manda('Juan');"
cruza "C21 Ana y Beto se cruzan de puesto" "select est.recibe('Ana', 'Garita'); select est.recibe('Beto', 'Portón');" \
  "select est.recibe('Ana', 'Portón')" "select est.recibe('Beto', 'Garita')" "Ana tiene Portón | Beto tiene Garita" -
cruza "C22 Ana recibe dos puestos desde dos teléfonos" "select 1" \
  "select est.recibe('Ana', 'Garita')" "select est.recibe('Ana', 'Portón')" "Ana tiene Garita" "Ana tiene Portón"
cruza "C22b Juan llega a cubrir Garita y la recibe" "$ENVIO" "select est.llega('Juan')" "select est.recibe('Juan', 'Garita')" "Juan tiene Garita" -
cruza "C22b Juan llega a cubrir Garita y recibe Portón" "$ENVIO" "select est.llega('Juan')" "select est.recibe('Juan', 'Portón')" "Juan tiene Portón" -
cruza "C22b lo mismo, y había tocado Llegué antes, sin señal" "$ENVIO" "select est.llega('Juan', 40)" "select est.recibe('Juan', 'Portón')" "Juan tiene Portón" -
EVA="select est.recibe('Eva', 'Portón'); select est.va(20); select est.manda('Eva');"
RELOJ="select private.post_release_tick()"
cruza "C23 Eva llega a cubrir mientras Leo recibe ese puesto" "$EVA" "select est.llega('Eva')" "select est.recibe('Leo', 'Garita')" "Eva tiene Portón | Leo tiene Garita" -
cruza "C23 Eva llega a cubrir mientras Ana recibe el que ella deja" "$EVA" "select est.llega('Eva')" "select est.recibe('Ana', 'Portón')" "Ana tiene Portón | Eva cubre Garita" -
cruza "C23 Eva llega a cubrir mientras corre el reloj" "$EVA" "select est.llega('Eva')" "$RELOJ" "Eva cubre Garita | Eva tiene Portón" -
cruza "C23 Ana cambia de puesto mientras corre el reloj" "select est.recibe('Ana', 'Garita')" "select est.rota('Ana', 'Garita', 'Portón')" "$RELOJ" "Ana tiene Portón" -
cruza "C23 Ana entrega mientras Beto recibe" "select est.recibe('Ana', 'Garita')" "select est.entrega('Ana', 'Garita')" "select est.recibe('Beto', 'Garita')" "Beto tiene Garita" -
cruza "C23 desactivan a Ana mientras recibe otro puesto" "select est.recibe('Ana', 'Garita')" "select est.recibe('Ana', 'Portón')" "select est.desactiva('Ana')" "nadie" "Ana tiene Portón"

# La prueba se prueba: sin el candado de la persona, un teléfono no ve al otro.
bien="$r"; r=""
c -c "create or replace function private.post_person_lock(p_guard uuid) returns void language sql security definer set search_path to '' as 'select null::void'" >/dev/null
cruza "sin candado" "select 1" "select est.recibe('Ana', 'Garita')" "select est.recibe('Ana', 'Portón')" "Ana tiene Garita" "Ana tiene Portón"
cruza "sin candado" "$ENVIO" "select est.llega('Juan', 40)" "select est.recibe('Juan', 'Portón')" "Juan tiene Portón" -
mal="$(grep -c 'FALLA$' <<< "$r")"; r="$bien"
t "C22 sin el candado de la persona, la prueba lo ve ($mal de 4 cruces mal)" "$([ "$mal" -ge 2 ] && echo 1)"

# C24: PUBLICAR CON GENTE ADENTRO. La base como estaba antes, con seis guardas que reciben, cambian y entregan sin parar y con el reloj de verdad.
cd "$RAIZ"; . "$COMUN/base_antes.sh"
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
