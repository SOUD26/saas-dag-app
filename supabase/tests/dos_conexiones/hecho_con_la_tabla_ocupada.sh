#!/usr/bin/env bash
# PUBLICAR CON LA TABLA DE ALERTAS OCUPADA (docs/disenos/que-hecho-es-una-alerta.md, C41).
# Sobre una base como estaba antes del hecho, aplica las dos migraciones como lo hace el CI mientras otra conexión tiene ocupada la
# tabla, una vez al llegar la primera y otra al llegar la segunda:
#   · la migración no se queda formada: a los 2 segundos suelta la fila, avisa y vuelve a intentar 3 segundos después;
#   · un pánico que entra entre un intento y otro se guarda sin esperar;
#   · al desocuparse termina, y el pánico que entró en medio también queda con su hecho.
# Lo que entra con la tabla ya tomada lo mira publicar_con_gente_adentro.sh.
# Uso: hecho_con_la_tabla_ocupada.sh <url de la base de pruebas>. Solo usa esa dirección para crear bases aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"; . "$COMUN/base_antes.sh"
cd "$RAIZ"
N=hecho_ocupada; COPIAS="$COPIAS $N"; B="${DB%/*}/$N"
b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
ms() { date +%s%3N; }
panico() {  # nombre: el pánico del guarda, con su sesión. Deja cuánto tardó y si dio error.
  local t0; t0=$(ms); b -c "select prueba.haz('g1: select public.trigger_panic(prueba.n(''$1''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())')" \
    -c "select coalesce(contesta, 'nada') from prueba.pasos order by n desc limit 1" > "$TMP/$1"; echo $(( $(ms) - t0 )) > "$TMP/$1.ms"
}
base_antes "${N}_antes" 20261224213700_el_hecho_se_escribe.sql
set -- $SIGUEN; UNO="$1"; DOS="$2"
B="$ANTES"; b -c "select prueba.haz('g1: select public.report_rejected_op(prueba.n(''o1''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''sin motivo'', now(), false)')" >/dev/null
B="${DB%/*}/$N"; antes="$(psql "$ANTES" -qAtXc "select count(*) from public.alerts")"
for paso in 1 2; do
  copia_de $N ${N}_antes; rm -f "$TMP"/publica*
  if [ $paso = 1 ]; then m="$UNO"; else m="$DOS"; b -1 -f "$UNO" >/dev/null || mala "el paso 1 no entró"; fi
  ocupa() { b -c "begin" -c "update public.alerts set detail = detail" -c "select pg_sleep(6.5)" -c "commit" >/dev/null; }  # escribe una alerta y tarda en guardar
  # La segunda espera primero a lo que ya venía de antes: mientras lo espera, otra tarea ocupa la tabla.
  if [ $paso = 1 ]; then ocupa & sleep 0.5; else ( b -c "begin" -c "select 1" -c "select pg_sleep(2)" -c "commit" >/dev/null ) & sleep 0.5; ( sleep 0.7; ocupa ) & fi
  t0=$(ms); ( b -1 -f "$m" > "$TMP/publica"; echo $? > "$TMP/publica.rc"; ms > "$TMP/publica.fin" ) &
  if [ $paso = 2 ]; then sleep 0.3; panico sos0; t "C41 paso 2: mientras espera a lo que venía de antes no ocupa nada: un pánico se guarda sin esperar ($(cat "$TMP/sos0.ms") ms)" \
    "$([ "$(cat "$TMP/sos0.ms")" -lt 600 ] && ! grep -q ERROR "$TMP/sos0" && [ ! -e "$TMP/publica.rc" ] && echo 1)"; b -c "select prueba.pasa(5)" >/dev/null; fi
  for i in $(seq 200); do grep -q "intento 1 de 10" "$TMP/publica" 2>/dev/null && break; sleep 0.05; done
  t1=$(( $(ms) - t0 )); panico sos1
  durante="$(b -c "select count(*) from public.alerts where source = 'panic'")"; terminada="$([ -e "$TMP/publica.rc" ] && echo si || echo no)"
  wait
  tardo=$(( $(cat "$TMP/publica.fin") - t0 )); intentos="$(grep -c 'La tabla de alertas está ocupada' "$TMP/publica")"
  t "C41 paso $paso: con la tabla ocupada espera 2 segundos, suelta la fila y lo dice (a los $t1 ms)" "$([ "$intentos" -ge 1 ] && [ "$t1" -ge 1900 ] && [ "$t1" -lt 8000 ] && echo 1)"
  t "C41 paso $paso: un pánico entre un intento y otro se guarda sin esperar ($(cat "$TMP/sos1.ms") ms, con la migración sin terminar: $([ "$terminada" = no ] && echo sí || echo no))" \
    "$([ "$durante" = "$paso" ] && [ "$terminada" = no ] && [ "$(cat "$TMP/sos1.ms")" -lt 1500 ] && ! grep -q ERROR "$TMP/sos1" && echo 1)"
  t "C41 paso $paso: al desocuparse, termina ($tardo ms; la encontró ocupada: $intentos) $(grep -m1 ERROR "$TMP/publica")" "$([ "$(cat "$TMP/publica.rc")" = 0 ] && echo 1)"
  [ $paso = 2 ] || b -1 -f "$DOS" > "$TMP/publica" || mala "el paso 2 no entró"
  t "C41 paso $paso: cuenta lo que llenó: $(grep -o 'Alertas con su hecho.*' "$TMP/publica")" "$(grep -q "Alertas con su hecho: $((antes + paso)). Con un título que no se reconoce: ninguna" "$TMP/publica" && echo 1)"
  t "C41 paso $paso: lo que entró en medio y la alerta de antes quedan con su hecho" "$([ "$(b -c "select string_agg(distinct kind, ', ' order by kind) from public.alerts")" = "panic, registro_no_guardado" ] && echo 1)"
  b -c "select prueba.pasa(5)" >/dev/null; panico sos2
  t "Después de publicar, otro pánico entra igual y nace con su hecho ($(cat "$TMP/sos2.ms") ms)" "$(! grep -q ERROR "$TMP/sos2" && [ "$(b -c "select count(*) from public.alerts where kind = 'panic'")" = $((paso + 1)) ] && echo 1)"
done
echo "INFORME:$r"
