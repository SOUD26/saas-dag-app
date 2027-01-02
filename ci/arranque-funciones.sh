#!/usr/bin/env bash
# Comprueba que cada función de servidor recién publicada ARRANCA, sin pedirle que haga nada.
#
# Cómo: un GET con la llave pública. Las ocho funciones solo aceptan POST y contestan 405 por su propio código, así que
# un 405 prueba que la función cargó (con sus librerías) y llegó a ejecutarse. No escribe nada ni manda avisos.
# Si no arranca (librería que no carga, error al iniciar), Supabase contesta 503 y aquí se frena: en staging.yml este
# paso va después de publicar y antes de migrar, así que una función que no arranca nunca llega a la base real.
# Por qué existe (segunda revisión del PR 214, F5): el staging publicaba las funciones pero ningún paso las llamaba.
# Una función nueva tiene que contestar 405 a un GET para que este chequeo la reconozca.
#
# Uso: ci/arranque-funciones.sh <project-ref | http://127.0.0.1:puerto> <llave pública (anon)>      (PAUSA=segundos entre reintentos de red)
set -uo pipefail
REF="${1:?Falta el project-ref}"
# En la base local del CI (matriz-local) se pasa la dirección completa en vez del project-ref.
# Patrón estricto (solo equipo local y puerto): algo como http://127.0.0.1:1@otro-host no pasa por dirección local.
if [[ "$REF" =~ ^http://(127\.0\.0\.1|localhost):[0-9]+$ ]]; then BASE="$REF"
elif [[ "$REF" =~ ^[a-z0-9-]+$ ]]; then BASE="https://${REF}.supabase.co"
else echo "::error::No es un project-ref ni la dirección de la base local: no se llama a nada."; exit 1; fi
LLAVE="${2:?Falta la llave pública}"
PAUSA="${PAUSA:-5}"
cuerpo=$(mktemp); trap 'rm -f "$cuerpo"' EXIT
mal=0; total=0
for d in supabase/functions/*/; do
  [ -f "${d}index.ts" ] || continue
  n=$(basename "$d"); total=$((total+1)); codigo=000
  # Se repite solo si la red no contestó o falló la puerta de entrada (000, 502, 504): eso no dice nada de la función.
  # Un 503 (no arrancó) o cualquier otra respuesta es definitiva y no se repite.
  for intento in 1 2 3; do
    codigo=$(curl -s -o "$cuerpo" -w '%{http_code}' -m 30 -X GET "${BASE}/functions/v1/${n}" \
      -H "apikey: ${LLAVE}" -H "Authorization: Bearer ${LLAVE}") || true
    case "$codigo" in 000|502|504) [ "$intento" = 3 ] || sleep "$PAUSA" ;; *) break ;; esac
  done
  if [ "$codigo" = 405 ]; then
    echo "arrancó   $n"
  else
    mal=1
    echo "::error::La función $n no arrancó en $REF: contestó $codigo y se esperaba 405. Respuesta: $(head -c 300 "$cuerpo" | tr '\n' ' ')"
  fi
done
[ "$total" -gt 0 ] || { echo "::error::No encontré ninguna función en supabase/functions: no se comprobó nada."; exit 1; }
[ "$mal" = 0 ] && echo "Arrancaron las $total funciones de servidor."
exit "$mal"
