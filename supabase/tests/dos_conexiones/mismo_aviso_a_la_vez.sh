#!/usr/bin/env bash
# DOS ENVÍOS A LA VEZ DEL MISMO AVISO (docs/disenos/que-hecho-es-una-alerta.md, C14).
# Dos conexiones de verdad. El mismo aviso mandado dos veces a la vez (el teléfono reintenta) deja una sola alerta y no le suena dos
# veces a nadie; y dos avisos distintos que se suman a la misma alerta a la vez dejan las dos líneas en su detalle.
# Uso: mismo_aviso_a_la_vez.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   CRUCES=40  cuántas veces se repite cada pareja soltando las dos a la vez, sin orden fijo
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
. "$COMUN/dos_a_la_vez.sh"
cuantas() { v "(select count(*) from public.alerts a where a.company_id = c.co and a.kind = '$1')"; }
avisos() { v "(select count(*) from public.push_outbox x where x.company_id = c.co and x.data ->> 'alert_id' in (select a.id::text from public.alerts a where a.company_id = c.co and a.kind = '$1'))"; }
personas() { v "(select count(distinct x.user_id) from public.push_outbox x where x.company_id = c.co and x.data ->> 'alert_id' in (select a.id::text from public.alerts a where a.company_id = c.co and a.kind = '$1'))"; }
MANDA="select public.report_rejected_op(md5('aviso' || c.pareja)::uuid, c.s, 'log', 'Novedad', 'sin motivo', now(), false)"

# Las rondas vencidas de Garita: una ya abrió su alerta, y otras dos vencen a la vez.
rondas() { arma "insert into public.patrol_rounds (id, company_id, site_id, post_id, guard_id, due_at, expires_at, status)
  select md5(c.pareja || n)::uuid, c.co, c.s, c.p2, c.ana, now() - make_interval(mins => 60 - n), now() - make_interval(mins => 30 - n), 'missed'
    from cruces.caso c, generate_series(0, 2) n where c.pareja = '$P' and c.i = 1"
  q -c "select private.patrol_missed_alert(md5(c.pareja || 0)::uuid, true, 'Fase 1', 'línea 0', false) $(DE)" >/dev/null; }
falta() { echo "select private.patrol_missed_alert(md5(c.pareja || $1)::uuid, true, 'Fase 1', 'línea $1', true)"; }
detalle() { v "(select string_agg(a.kind || ' · ' || a.detail, ' ## ') from public.alerts a where a.company_id = c.co and a.source = 'round')"; }
lineas() { [ "$(detalle)" = "rondas_seguidas · línea 0 | línea 1 | línea 2" ] || [ "$(detalle)" = "rondas_seguidas · línea 0 | línea 2 | línea 1" ]; }

monta "aviso"; dos c.ana "$MANDA" c.ana "$MANDA"
di "C14 el mismo aviso dos veces a la vez, el segundo mientras el primero se guarda: una sola alerta, y nadie oye dos" \
  "$([ "$A$B" = okok ] && [ "$(cuantas registro_no_guardado)" = 1 ] && [ "$(avisos registro_no_guardado)" = "$(personas registro_no_guardado)" ] && [ "$(personas registro_no_guardado)" -gt 0 ] && echo 1)" \
  "$(cuantas registro_no_guardado) alertas, $(avisos registro_no_guardado) avisos a $(personas registro_no_guardado) personas" > "$TMP/fijo"
monta "rondas"; rondas; dos "" "$(falta 1)" "" "$(falta 2)"
di "C14 dos rondas que faltan se suman a la vez a la misma alerta: queda una, con las dos líneas" "$([ "$A$B" = okok ] && bien lineas)" "$(detalle)" >> "$TMP/fijo"
r="$r"$'\n'"$(cat "$TMP/fijo")"

# Sin orden fijo: las dos se sueltan a la vez.
suelta() {  # quién, qué, archivo
  { echo "set deadlock_timeout = '100ms'; begin;"; [ -n "$1" ] && echo "select cruces.soy($1) $(DE); set local role authenticated;"
    echo "\\! while [ ! -e $TMP/ya.$P ]; do sleep 0.002; done"; echo "$2 $(DE);"; echo "commit;"; } | psql "$DB" -qAt > "$3" 2>&1
}
malas=0; malr=0; err=""
for i in $(seq "${CRUCES:-40}"); do
  monta "aviso"; suelta c.ana "$MANDA" "$TMP/s.a" & suelta c.ana "$MANDA" "$TMP/s.b" & sleep 0.08; touch "$TMP/ya.$P"; wait
  if grep -q ERROR "$TMP/s.a" "$TMP/s.b" || [ "$(cuantas registro_no_guardado)" != 1 ] || [ "$(avisos registro_no_guardado)" != "$(personas registro_no_guardado)" ]; then malas=$((malas+1)); err="$(cat "$TMP/s.a" "$TMP/s.b" | grep -m1 ERROR)"; fi
  monta "rondas"; rondas; suelta "" "$(falta 1)" "$TMP/s.a" & suelta "" "$(falta 2)" "$TMP/s.b" & sleep 0.08; touch "$TMP/ya.$P"; wait
  if grep -q ERROR "$TMP/s.a" "$TMP/s.b" || ! lineas; then malr=$((malr+1)); err="$(cat "$TMP/s.a" "$TMP/s.b" | grep -m1 ERROR) $(detalle)"; fi
done
t "C14 el mismo aviso a la vez, ${CRUCES:-40} veces sin orden fijo: siempre una alerta y un aviso por persona ($malas mal $err)" "$([ $malas = 0 ] && echo 1)"
t "C14 dos rondas a la vez, ${CRUCES:-40} veces sin orden fijo: nunca se pierde una línea ($malr mal $err)" "$([ $malr = 0 ] && echo 1)"
echo "INFORME:$r"
