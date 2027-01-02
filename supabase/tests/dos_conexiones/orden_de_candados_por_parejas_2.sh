#!/usr/bin/env bash
# La otra mitad de orden_de_candados_por_parejas.sh: la misma prueba, con las parejas de puertas que aquella no cruza.
# Antes de cruzar comprueba que entre las dos mitades están todas las parejas, una sola vez.
# También cruza su mitad de C34 (docs/disenos/la-puerta-del-cuaderno.md): la acción "cuaderno" contra las que no cruzó la primera.
# Uso: orden_de_candados_por_parejas_2.sh <url de la base de pruebas>
set -u
P="$(cd "$(dirname "$0")" && pwd)/orden_de_candados_por_parejas.sh"
una="$(YA_PREPARADA=1 SOLO_REPARTO=1 MITAD=1 bash "$P" "$1" | sort)"; otra="$(YA_PREPARADA=1 SOLO_REPARTO=1 MITAD=2 bash "$P" "$1" | sort)"
n() { grep -c . <<<"$1"; }
juntas="$(sort -u <<<"$una"$'\n'"$otra")"
if [ "$(n "$una")" -lt 100 ] || [ "$(n "$otra")" -lt 100 ] || [ "$(n "$juntas")" != $(( $(n "$una") + $(n "$otra") )) ]; then
  echo "INFORME: FALLA las dos mitades no se reparten todas las parejas ($(n "$una") + $(n "$otra"), $(n "$juntas") distintas)"; exit 1
fi
MITAD=2 exec bash "$P" "$1"
