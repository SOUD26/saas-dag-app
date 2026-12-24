#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ de "quien fue enviado a cubrir siempre puede recibir" (contrato de turnos R12 y R17).
# Uso: enviado_a_la_vez.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
#   P1. Lo mandan otra vez justo cuando el reloj cierra su permiso vencido: siempre queda asignado y recibe.
#   P1b. Lo mismo, sin azar: el reloj corre mientras el envío nuevo está hecho y todavía sin guardar.
#   P2. Lo mandan justo cuando entra, atrasada, la salida de su puesto anterior: se acepta y esa salida no es de la cobertura.
#   P3. Lo mandan justo cuando la administración le cierra el turno: nadie recibe "deadlock", se acepta y recibe.
#   P4. Dos sitios mandan al mismo guarda a la vez: gana uno; en el otro sitio no le queda permiso.
#   P5. Lo mandan justo cuando la administración guarda la lista de guardas del sitio: nadie recibe "deadlock" y los dos entran.
#   P5b. Sin azar: quien manda espera la fila del permiso SIN tener tomados los turnos de la empresa (orden único de candados,
#        PR 225: sitio, puestos, asignaciones, turnos). Se ve en que, mientras espera, otra persona puede dar de alta un turno.
set -u
DB="${1:?falta la url de la base}"
AQUI="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
VUELTAS="${VUELTAS:-8}"
awk '/^do \$\$/{exit} {print}' "$AQUI/../mandar_a_cubrir_siempre_se_puede.sql" > "$TMP/apoyo.sql"
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
qs() { psql "$DB" -qAt -v ON_ERROR_STOP=1 -f "$TMP/apoyo.sql" -f - 2>&1 | grep -v "^$" | tail -1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
# Una acción como esa persona ("-" = el servidor), en su propia conexión, \$2 segundos después. Sale "ok" o el error.
como() {
  if [ "$1" = "-" ]; then psql "$DB" -qAt -v ON_ERROR_STOP=1 -c "select pg_sleep($2)" -c "$3" 2>&1 | grep ERROR || echo ok; return; fi
  psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL | grep -E "ERROR|^ok" | head -1
begin;
select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, false) \gset z_
set role authenticated;
select pg_sleep($2) \gset z_
$3 \gset z_
commit;
select 'ok';
SQL
}
manda() { echo "select public.site_cover_open(p_site => '$1', p_covered_by => '$3', p_until => now() + interval '3 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$2')::text as x"; }
acta() { echo "select count(*) as x from public.record_handover(gen_random_uuid(), '$1', '$2', '[]'::jsonb)"; }
espera() { echo "0.0$((RANDOM % 7))"; }

CO="$(q -c "select gen_random_uuid()")"
read -r ADM SUP SUP2 <<<"$(qs <<SQL
  insert into public.companies (id, name) values ('$CO', 'Empresa Enviado A La Vez');
  create temp table p as select gen_random_uuid() adm, gen_random_uuid() sup, gen_random_uuid() sup2;
  select pg_temp.persona(adm, '$CO', 'company_admin', 'Admin Vez'), pg_temp.persona(sup, '$CO', 'supervisor', 'Sahir'), pg_temp.persona(sup2, '$CO', 'supervisor', 'Segundo') from p;
  select adm || ' ' || sup || ' ' || sup2 from p;
SQL
)"
[ -n "${SUP2:-}" ] || { echo "ERROR preparando: $ADM"; exit 1; }
# Sitio con la Garita sola y un segundo puesto (Portón). \$1 = 1: Pedro es del sitio y tiene Portón desde hace 40 min.
sitio() {
  read -r S GARITA PORTON PEDRO <<<"$(qs <<SQL
    create temp table x as select * from pg_temp.vacio('$CO', '$SUP', '$SUP2');
    create temp table y as select pg_temp.puesto('$CO', s, 'Portón') as porton from x;
    insert into public.guard_sites (guard_id, site_id, company_id) select pedro, s, '$CO' from x where $1 = 1;
    begin;
    select coalesce(pg_temp.inicia(pedro, s, 41), pg_temp.acta(pedro, porton, 'reception', 40)) from x, y where $1 = 1;
    commit;
    select s || ' ' || garita || ' ' || porton || ' ' || pedro from x, y;
SQL
)"
}
recibe() { local x; x="$(como "$PEDRO" 0 "$(acta "$GARITA" reception)")"; [ "$x" = ok ] && q -c "select case when exists (select 1 from private.post_guards('$GARITA') g where g.guard_id = '$PEDRO' and g.counts) then 'ok' else 'no cuenta' end" || echo "$x"; }

# Un sitio donde Pedro ya había sido enviado una vez y ese permiso venció.
vencido() {
  sitio 0
  qs >/dev/null <<SQL
    begin;
    select pg_temp.manda('$SUP', '$S', '$GARITA', '$PEDRO');
    select pg_temp.no_llego('$PEDRO', pg_temp.cobertura('$S', '$PEDRO'), 'averia');
    select pg_temp.envejece('$S', 400);
    commit;
SQL
}
malos=""
for i in $(seq "$VUELTAS"); do
  vencido
  como - "$(espera)" "select private.temp_assign_tick()" > "$TMP/a" & como "$SUP" "$(espera)" "$(manda "$S" "$GARITA" "$PEDRO")" > "$TMP/b"; wait
  q -c "select private.temp_assign_tick()" >/dev/null
  x="$(cat "$TMP/a")|$(cat "$TMP/b")|$(recibe)"; [ "$x" = "ok|ok|ok" ] || malos="$malos [$x]"
done
t "P1 $VUELTAS cruces de mandarlo con el cierre de su permiso vencido: siempre queda asignado y recibe${malos}" "$([ -z "$malos" ] && echo 1)"

vencido
como "$SUP" 0 "$(manda "$S" "$GARITA" "$PEDRO") \gset z_
select pg_sleep(1.5) as y" > "$TMP/b" & sleep 0.7; como - 0 "select private.temp_assign_tick()" > "$TMP/a"; wait
x="$(cat "$TMP/a")|$(cat "$TMP/b")|$(recibe)"
t "P1b el reloj corre mientras el envío nuevo está a medio guardar: no le quita el permiso [$x]" "$([ "$x" = "ok|ok|ok" ] && echo 1)"

malos=""
for i in $(seq "$VUELTAS"); do
  sitio 1
  como "$PEDRO" "$(espera)" "$(acta "$PORTON" delivery)" > "$TMP/a" & como "$SUP" "$(espera)" "$(manda "$S" "$GARITA" "$PEDRO")" > "$TMP/b"; wait
  # La salida es de la cobertura solo si la tocó después de que lo mandaron; nunca una de antes.
  y="$(q -c "select count(*) from public.shift_events e join public.shifts sh on sh.id = e.shift_id where sh.site_id = '$S' and sh.guard_id = '$PEDRO' and sh.notes like 'Cobertura:%' and e.event in ('arrival', 'delivered') and e.happened_at < sh.starts_at")"
  x="$(cat "$TMP/a")|$(cat "$TMP/b")|$y|$(recibe)"; [ "$x" = "ok|ok|0|ok" ] || malos="$malos [$x]"
done
t "P2 $VUELTAS cruces de mandarlo con la salida de su puesto anterior: se acepta, no la hereda y recibe${malos}" "$([ -z "$malos" ] && echo 1)"

malos=""
for i in $(seq "$VUELTAS"); do
  sitio 1
  REC="$(q -c "select id from public.post_handovers where post_id = '$PORTON' and kind = 'reception'")"
  como "$ADM" "$(espera)" "select public.duty_close_by_admin('$REC', 'Lo mueven de puesto')::text as x" > "$TMP/a" & como "$SUP" "$(espera)" "$(manda "$S" "$GARITA" "$PEDRO")" > "$TMP/b"; wait
  x="$(cat "$TMP/a")|$(cat "$TMP/b")|$(recibe)"; [ "$x" = "ok|ok|ok" ] || malos="$malos [$x]"
done
t "P3 $VUELTAS cruces de mandarlo con el cierre de su turno por la administración: se acepta y recibe${malos}" "$([ -z "$malos" ] && echo 1)"

malos=""
for i in $(seq "$VUELTAS"); do
  sitio 0; S1="$S"; G1="$GARITA"; P1="$PEDRO"; sitio 0
  como "$SUP" "$(espera)" "$(manda "$S1" "$G1" "$P1")" > "$TMP/a" & como "$SUP2" "$(espera)" "$(manda "$S" "$GARITA" "$P1")" > "$TMP/b"; wait
  n="$(cat "$TMP/a" "$TMP/b" | grep -c '^ok')"; m="$(cat "$TMP/a" "$TMP/b" | grep -c 'ya tiene un turno a esa hora')"
  y="$(q -c "select count(*) from public.guard_sites g where g.guard_id = '$P1' and g.active and exists (select 1 from private.post_on_way(g.site_id, case g.site_id when '$S' then '$GARITA'::uuid else '$G1'::uuid end) o where o.user_id = g.guard_id)")/$(q -c "select count(*) from public.guard_sites where guard_id = '$P1' and active")"
  [ "$n$m$y" = "111/1" ] || malos="$malos [$n $m $y $(cat "$TMP/a" "$TMP/b" | tr '\n' ' ')]"
done
t "P4 $VUELTAS veces dos sitios lo mandan a la vez: gana uno y solo ahí tiene permiso${malos}" "$([ -z "$malos" ] && echo 1)"

lista() { echo "select public.set_site_guards('$S', '$1'::jsonb)::text as x"; }
malos=""
for i in $(seq "$VUELTAS"); do
  sitio $((i % 2))
  A="$(q -c "select guard_id from public.guard_sites where site_id = '$S' and guard_id <> '$PEDRO' limit 1")"
  # La lista trae a Pedro (si no lo trae, la administración lo está quitando del sitio, y eso manda).
  L="[{\"guard_id\":\"$PEDRO\"},{\"guard_id\":\"$A\"}]"
  como "$ADM" "$(espera)" "$(lista "$L")" > "$TMP/a" & como "$SUP" "$(espera)" "$(manda "$S" "$GARITA" "$PEDRO")" > "$TMP/b"; wait
  x="$(cat "$TMP/a")|$(cat "$TMP/b")|$(recibe)"; [ "$x" = "ok|ok|ok" ] || malos="$malos [$x]"
done
t "P5 $VUELTAS cruces de mandarlo con guardar la lista de guardas del sitio: los dos entran y recibe${malos}" "$([ -z "$malos" ] && echo 1)"

vencido
OTRO="$S"; read -r OP OG <<<"$(q -c "select sp.id || ' ' || gs.guard_id from public.site_posts sp join public.guard_sites gs on gs.site_id = sp.site_id and gs.guard_id <> '$PEDRO' where sp.site_id = '$S' limit 1")"
sitio 1
como "$ADM" 0 "$(lista "[{\"guard_id\":\"$PEDRO\"}]") \gset z_
select pg_sleep(3) as y" > "$TMP/a" &
sleep 0.7; como "$SUP" 0 "$(manda "$S" "$GARITA" "$PEDRO")" > "$TMP/b" &
sleep 1.4; c="$(q -c "set statement_timeout = '700ms'" -c "insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values ('$CO', '$OTRO', '$OP', '$OG', now() + interval '20 days', now() + interval '20 days 8 hours')" | grep ERROR || echo ok)"
wait
x="$(cat "$TMP/a")|$(cat "$TMP/b")|$c|$(recibe)"
t "P5b mientras espera que se guarde la lista no frena los turnos de los demás; después entra y recibe [$x]" "$([ "$x" = "ok|ok|ok|ok" ] && echo 1)"

echo "INFORME:$r"
