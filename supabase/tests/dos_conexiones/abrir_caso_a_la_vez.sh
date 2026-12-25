#!/usr/bin/env bash
# "ABRIR CASO" A LA VEZ QUE OTRA ACCIÓN SOBRE LA MISMA ALERTA (docs/disenos/candado-del-puesto.md, C134;
# docs/disenos/numero-de-caso.md, C12).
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
