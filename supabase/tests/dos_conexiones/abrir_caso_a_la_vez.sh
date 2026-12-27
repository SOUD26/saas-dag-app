#!/usr/bin/env bash
# "ABRIR CASO" A LA VEZ QUE OTRA ACCIÓN SOBRE LA MISMA ALERTA (docs/disenos/candado-del-puesto.md, C134;
# docs/disenos/numero-de-caso.md, C12). Y a la vez que alguien guarda una nota en ella (docs/disenos/numero-de-caso-no-es-llave.md, C301, C302, C307 y C308).
# La alerta no tiene número todavía. En los dos órdenes: ningún error técnico, un solo número, y lo que lee quien tocó
# "Abrir caso" es el número que quedó guardado. Antes (public.alert_open_case) la alerta se leía sin tomar su fila: con "Subir"
# o "Cerrar" a la vez salía "deadlock detected", y con dos "Abrir caso" a uno le decía un número que no existía.
# Uso: abrir_caso_a_la_vez.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   CRUCES=40  cuántas veces se repite cada pareja soltando las dos a la vez, sin orden fijo
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
. "$COMUN/dos_a_la_vez.sh"
# El caso guardado: su número, si es un solo número en la empresa, y cuántos números se gastaron.
numero() { v "(select a.case_no from public.alerts a where a.id = cruces.caso_abierto(c, $1))"; }
gastados() { v "(select count(*) from public.alerts a where a.company_id = c.co and a.case_no is not null)"; }
prepara() {  # la otra acción
  monta "numera:abre_caso:$1"
  if [ "$1" = reabre_caso ]; then C=true; else C=false; fi
  arma "update public.alerts set case_no = null where company_id = (select co from cruces.caso where pareja = '$P')"
}
abre() { echo "select public.alert_case_open(cruces.caso_abierto(c, $C)) ->> 'message'"; }
QUIEN="c.sup2"
for otra in abre_caso sube_caso cierra_caso responde escribe_caso reabre_caso; do
  for orden in primero después; do
    prepara $otra
    if [ $otra = abre_caso ]; then OTRO="c.adm"; LO="$(abre)"; else OTRO="$(quien $otra)"; LO="$(hace $otra)"; fi
    if [ $orden = primero ]; then dos $QUIEN "$(abre)" "$OTRO" "$LO"; LEYO="$RA"; else dos "$OTRO" "$LO" $QUIEN "$(abre)"; LEYO="$RB"; fi
    n="$(numero $C)"
    di "C134 \"Abrir caso\" $orden contra $otra: sin error, un solo número y lee el que quedó guardado (#$n: $LEYO)" \
      "$([ "$A$B" = okok ] && [ -n "$n" ] && [ "$(gastados)" = 1 ] && [[ "$LEYO" == *"caso #$n"* ]] && echo 1)" "gastados $(gastados), guardado $n"
    [ $otra = abre_caso ] && di "C134 y C12 ... los dos leen el mismo número (el segundo: $RB)" "$([[ "$RA" == "Se abrió el caso #$n." && "$RB" == "El caso #$n ya estaba abierto: lo abrió "*"No se creó otro: siga en este mismo caso." ]] && echo 1)"
  done
done > "$TMP/fijo" 2>&1
r="$r"$'\n'"$(cat "$TMP/fijo")"

# Alguien guarda una nota en la alerta y todavía no termina: ponerle número no lo espera ni choca con él.
# La alerta se anota en NA antes de empezar: algunas acciones la cierran.
nota() {  # segundos que tarda, qué hace después de anotar
  { echo "set deadlock_timeout = '100ms'; begin;"
    echo "insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body) select a.company_id, a.id, a.site_id, 'Reloj', 'system', 'note', 'Nota a medias' from public.alerts a where a.id = '$NA';"
    echo "\\! touch $TMP/nota"; echo "select pg_sleep($1);"; echo "$2;"; echo "commit;"; } | psql "$DB" -qAt > "$TMP/nota.sale" 2>&1
}
con_nota() {  # segundos, qué hace después, quién, qué toca
  rm -f "$TMP/nota"; nota "$1" "$2" &
  while [ ! -e "$TMP/nota" ]; do sleep 0.02; done
  lado "$3" "$4" "$TMP/s.a" 0 "$TMP/nada"; wait $!
  A="$(grep -m1 ERROR "$TMP/nota.sale")"; A="${A:-ok}"; B="$(grep -m1 ERROR "$TMP/s.a")"; B="${B:-ok}"; RB="$(grep -v '^Time' "$TMP/s.a" | head -1)"
  MB="$(sed -nE 's/^Time: ([0-9]+).*/\1/p' "$TMP/s.a" | tail -1)"; MB="${MB:-9999}"; n="$(numero false)"
  notas="$(q -c "select count(*) from public.alert_messages m where m.alert_id = '$NA' and m.body = 'Nota a medias'")"
}
VUELVE() { echo "update public.alerts a set review_note = 'tocada' where a.id = '$NA'"; }
tocada() { [ "$(q -c "select review_note = 'tocada' from public.alerts where id = '$NA'")" = t ]; }
{
  for caso in "C301 1.2" "C302 3"; do
    prepara escribe_caso; NA="$(v "cruces.caso_abierto(c)")"
    con_nota ${caso#* } "$([ "${caso% *}" = C301 ] && VUELVE || echo "select 1")" c.adm "$(abre)"
    todo="$([ "$A$B" = okok ] && [ -n "$n" ] && [ "$(gastados)" = 1 ] && [ "$RB" = "Se abrió el caso #$n." ] && [ "$notas" = 1 ] && [ "$MB" -lt 600 ] && echo 1)"
    if [ "${caso% *}" = C301 ]; then
      di "C301 un reloj anota algo, el administrador toca \"Abrir caso\" y el reloj vuelve a tocar la alerta: terminan los dos y el número es el que quedó guardado (#$n: $RB)" "$([ "$todo" = 1 ] && tocada && echo 1)" "notas $notas, guardado $n"
    else
      di "C302 con una nota a medio guardar durante 3 segundos, \"Abrir caso\" contesta en $MB ms y la nota queda" "$todo" "$RB; notas $notas, guardado $n"
    fi
  done
  # Las demás puertas que toman la alerta, contra cada alerta abierta del puesto.
  for puerta in recibe llega latido sube_caso cierra_caso; do
    for k in 1 2; do
      case $puerta in recibe) monta "numera_sup:recibe:nota" ;; *) monta "numera:$puerta:nota" ;; esac
      NA="$(v "(select x.id from (select a.id, row_number() over (order by a.created_at, a.id) as k from public.alerts a where a.company_id = c.co and a.site_id = c.s and a.case_state <> 'closed') x where x.k = $k)")"
      [ -n "$NA" ] || { echo "C307 no hay alerta $k para $puerta: FALLA"; continue; }
      con_nota 1.2 "$(VUELVE)" "$(quien $puerta)" "$(hace $puerta)"
      di "C307 un reloj anota algo en la alerta $k y la vuelve a tocar, y en medio \"$puerta\": terminan los dos, sin esperarse ($MB ms)" \
        "$([ "$A$B" = okok ] && [ "$notas" = 1 ] && [ "$MB" -lt 600 ] && tocada && echo 1)" "notas $notas"
    done
  done
  # Al revés: la acción ya tomó la alerta y llega la nota.
  monta "numera:cierra_caso:nota"; NA="$(v "cruces.caso_abierto(c)")"
  dos c.adm "$(hace cierra_caso)" "" "insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body) select c.co, cruces.caso_abierto(c), c.s, 'Reloj', 'system', 'note', 'Nota a medias'"
  notas="$(q -c "select count(*) from public.alert_messages m where m.alert_id = '$NA' and m.body = 'Nota a medias'")"
  di "C308 alguien está cerrando el caso y entra una nota: la nota no espera ($MB ms), queda, y el caso queda cerrado" \
    "$([ "$A$B" = okok ] && [ "$notas" = 1 ] && no_espero && [ "$(q -c "select case_state from public.alerts where id = '$NA'")" = closed ] && echo 1)" "notas $notas"
  monta "numera:sube_caso:cierra_caso"; NA="$(v "cruces.caso_abierto(c)")"
  dos "$(quien sube_caso)" "$(hace sube_caso)" c.adm "$(hace cierra_caso)"
  di "C308 ... y dos personas que toman la misma alerta se siguen esperando ($MB ms): sube y después se cierra" \
    "$([ "$A$B" = okok ] && espero && [ "$(q -c "select case_state || ' ' || (escalated_at is not null) from public.alerts where id = '$NA'")" = "closed true" ] && echo 1)"
} > "$TMP/nota.casos" 2>&1
r="$r"$'\n'"$(cat "$TMP/nota.casos")"

# Sin orden fijo: las dos se sueltan a la vez.
suelta() {  # quién, qué, archivo
  { echo "set deadlock_timeout = '100ms'; begin; select cruces.soy($1) $(DE); set local role authenticated;"
    echo "\\! while [ ! -e $TMP/ya.$P ]; do sleep 0.002; done"; echo "\\echo INI"; echo "$2 $(DE);"; echo "commit;"; } | psql "$DB" -qAt 2>&1 | sed '1,/^INI$/d' > "$3"
}
for otra in abre_caso sube_caso cierra_caso responde escribe_caso reabre_caso; do
  mal=0; err=""
  for i in $(seq "${CRUCES:-40}"); do
    prepara $otra
    if [ $otra = abre_caso ]; then OTRO="c.adm"; LO="$(abre)"; else OTRO="$(quien $otra)"; LO="$(hace $otra)"; fi
    suelta $QUIEN "$(abre)" "$TMP/s.a" & suelta "$OTRO" "$LO" "$TMP/s.b" & sleep 0.08; touch "$TMP/ya.$P"; wait
    n="$(numero $C)"
    if grep -q ERROR "$TMP/s.a" "$TMP/s.b" || [ -z "$n" ] || [ "$(gastados)" != 1 ] || ! grep -q "caso #$n" "$TMP/s.a"; then mal=$((mal+1)); err="$(cat "$TMP/s.a" "$TMP/s.b" | grep -m1 ERROR)"; fi
  done
  t "C134 \"Abrir caso\" y $otra a la vez, ${CRUCES:-40} veces: ningún error ni número perdido ($mal mal $err)" "$([ $mal = 0 ] && echo 1)"
done
echo "INFORME:$r"
