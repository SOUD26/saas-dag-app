#!/usr/bin/env bash
# PUBLICAR CON LA TABLA DE ALERTAS OCUPADA (docs/disenos/que-hecho-es-una-alerta.md, C41).
# Arma una base como estaba antes de 20261224213700_que_hecho_es_una_alerta.sql (las mismas migraciones, hasta la anterior) y le aplica
# esa migración como lo hace el CI, mientras otra conexión tiene ocupada la tabla:
#   · la migración no se queda formada: a los 2 segundos suelta la fila, avisa y vuelve a intentar 3 segundos después;
#   · un pánico que entra entre un intento y otro se guarda sin esperar;
#   · al desocuparse termina, y el pánico que entró en medio también queda con su hecho.
# Uso: hecho_con_la_tabla_ocupada.sh <url de la base de pruebas>. Solo usa esa dirección para crear una base aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
cd "$RAIZ"
N=hecho_ocupada; COPIAS="$COPIAS $N"; B="${DB%/*}/$N"
mala() { echo "INFORME: FALLA $1"; exit 1; }
b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
psql "$ADM" -qAt -c "drop database if exists $N with (force)" -c "create database $N" >/dev/null 2>&1 || mala "no se pudo crear la base de antes"
b -f supabase/tests/replica/stubs.sql >/dev/null || mala "no se pudo preparar la base de antes"
NUEVA=""
for f in supabase/migrations/*.sql; do
  case "$f" in *_que_hecho_es_una_alerta.sql) NUEVA="$f"; break;; esac
  sed -E '/create extension if not exists (pg_cron|pg_net)/d' "$f" | b -1 -f - >"$TMP/mig" || mala "$(basename "$f") no entró: $(grep -m1 ERROR "$TMP/mig")"
done
[ -n "$NUEVA" ] || mala "no encontré la migración"
b -c "grant usage on schema private to authenticated" >/dev/null
sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql > "$TMP/sitio.sql"
b -c "set track_functions = 'all'" -f "$TMP/sitio.sql" -c "select prueba.mundo()" >/dev/null || mala "no se pudo armar el sitio de prueba"
b -c "select prueba.haz('g1: select public.report_rejected_op(prueba.n(''o1''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''sin motivo'', now(), false)')" >/dev/null
antes="$(b -c "select count(*) from public.alerts")"

ms() { date +%s%3N; }
panico() {  # nombre: el pánico del guarda, con su sesión. Deja cuánto tardó y si dio error.
  local t0; t0=$(ms); b -c "select prueba.haz('g1: select public.trigger_panic(prueba.n(''$1''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())')" \
    -c "select coalesce(contesta, 'nada') from prueba.pasos order by n desc limit 1" > "$TMP/$1"; echo $(( $(ms) - t0 )) > "$TMP/$1.ms"
}
# Otra tarea ocupa la tabla 6,5 segundos (escribe una alerta y tarda en guardar).
( b -c "begin" -c "update public.alerts set detail = detail" -c "select pg_sleep(6.5)" -c "commit" >/dev/null ) &
sleep 0.5; t0=$(ms)
# El CI aplica cada migración entera o nada.
( b -1 -f "$NUEVA" > "$TMP/publica"; echo $? > "$TMP/publica.rc"; ms > "$TMP/publica.fin" ) &
for i in $(seq 200); do grep -q "intento 1 de 10" "$TMP/publica" 2>/dev/null && break; sleep 0.05; done
t1=$(( $(ms) - t0 ))
panico sos1
durante="$(b -c "select count(*) from public.alerts where source = 'panic'")"; terminada="$([ -e "$TMP/publica.rc" ] && echo si || echo no)"
wait
tardo=$(( $(cat "$TMP/publica.fin") - t0 )); intentos="$(grep -c 'La tabla de alertas está ocupada' "$TMP/publica")"
t "C41 con la tabla ocupada, la migración espera 2 segundos, suelta la fila y lo dice (a los $t1 ms)" "$([ "$intentos" -ge 1 ] && [ "$t1" -ge 1900 ] && [ "$t1" -lt 6000 ] && echo 1)"
t "C41 un pánico entre un intento y otro se guarda sin esperar ($(cat "$TMP/sos1.ms") ms, con la migración sin terminar: $([ "$terminada" = no ] && echo sí || echo no))" \
  "$([ "$durante" = 1 ] && [ "$terminada" = no ] && [ "$(cat "$TMP/sos1.ms")" -lt 1500 ] && ! grep -q ERROR "$TMP/sos1" && echo 1)"
t "C41 al desocuparse, termina ($tardo ms; la encontró ocupada: $intentos) $(grep -m1 ERROR "$TMP/publica")" "$([ "$(cat "$TMP/publica.rc")" = 0 ] && echo 1)"
t "C41 y cuenta lo que llenó: $(grep -o 'Alertas con su hecho.*' "$TMP/publica")" "$(grep -q "Alertas con su hecho: $((antes + 1)). Con un título que no se reconoce: ninguna" "$TMP/publica" && echo 1)"
t "C41 el pánico que entró en medio y la alerta de antes quedan con su hecho" "$([ "$(b -c "select string_agg(kind, ', ' order by kind) from public.alerts")" = "panic, registro_no_guardado" ] && echo 1)"
b -c "select prueba.pasa(5)" >/dev/null; panico sos2
t "Después de publicar, otro pánico entra igual y nace con su hecho ($(cat "$TMP/sos2.ms") ms)" "$(! grep -q ERROR "$TMP/sos2" && [ "$(b -c "select count(*) from public.alerts where kind = 'panic'")" = 2 ] && echo 1)"
echo "INFORME:$r"
