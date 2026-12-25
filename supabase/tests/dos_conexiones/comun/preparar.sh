# Lo que comparten las pruebas de candados con varias copias de la base. Se usa con: . "$(dirname "$0")/comun/preparar.sh"
# Espera DB (la base de la prueba) y deja: COMUN, RAIZ, TMP, copia, copias_fuera, r, t.
COMUN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; RAIZ="$(cd "$COMUN/../../../.." && pwd)"
TMP="$(mktemp -d)"; ADM="${DB%/*}/postgres"; COPIAS=""
copias_fuera() { local c; for c in $COPIAS; do psql "$ADM" -qAt -c "drop database if exists $c with (force)" >/dev/null 2>&1; done; rm -rf "$TMP"; }
trap copias_fuera EXIT
# Una copia de la base de la prueba, con los archivos .sql que se le pasen encima. Deja su dirección en COPIA.
copia() {  # nombre, archivos
  local n="$1" i; shift; COPIAS="$COPIAS $n"; COPIA="${DB%/*}/$n"
  # Postgres no copia una base mientras otra copia la está leyendo: se insiste, y si no se pudo, se dice.
  for i in 1 2 3 4 5 6 7 8 9 10; do
    psql "$ADM" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists $n with (force)" -c "create database $n template \"${DB##*/}\"" >/dev/null 2>"$TMP/copia" && break
    [ "$i" = 10 ] && { echo "INFORME: FALLA no se pudo copiar la base: $(tail -1 "$TMP/copia")"; exit 1; }; sleep 1
  done
  for i in "$@"; do
    psql "$COPIA" -qAt -v ON_ERROR_STOP=1 -f "$i" >/dev/null 2>"$TMP/copia" || { echo "INFORME: FALLA $(basename "$i") no entró: $(grep -m1 ERROR "$TMP/copia")"; exit 1; }
  done
}
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
# La hora en milisegundos, para medir cuánto tarda algo. No con "date +%s%3N": en las máquinas de GitHub (Ubuntu 26.04, date de uutils) "%3N" se
# come los ceros de adelante (el milisegundo 51 sale 515), y una espera de 2 segundos salía medida entre 1,2 y 2,9.
ms() { local t="${EPOCHREALTIME/[^0-9]/}"; echo "${t%???}"; }
