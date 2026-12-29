#!/usr/bin/env bash
# El paso de la copia por staging. Uso: STG_REF=... SUPABASE_ACCESS_TOKEN=<de staging> staging.sh entregar <archivo.age> <minutos> | limpiar
#  entregar: deja el archivo YA CIFRADO en una carpeta privada nueva y escribe el enlace, también cifrado (solo lo abre quien tiene la clave).
#  limpiar:  vacía y borra TODAS las carpetas copias-*, de esta corrida o de otra que se cortó. No depende de que haya archivo.
set -euo pipefail
aqui="$(cd "$(dirname "$0")" && pwd)"; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
. "$aqui/errores.sh"
if [ -z "${LLAVE:-}" ]; then
  supabase projects api-keys --project-ref "$STG_REF" -o json > "$tmp/llaves" 2>"$tmp/err" || falla "Staging no dio su llave" "$tmp/err"
  LLAVE="$(jq -r '[.[] | select(.name=="service_role") | .api_key][0] // empty' "$tmp/llaves")"
fi
[ -n "$LLAVE" ] || { echo "::error::No hay llave de staging"; exit 1; }
[ -z "${GITHUB_ACTIONS:-}" ] || echo "::add-mask::$LLAVE"
api="${API_ALMACEN:-https://$STG_REF.supabase.co/storage/v1}"
pedir() { curl -fsS --retry 3 -H "Authorization: Bearer $LLAVE" -H "apikey: $LLAVE" "$@" 2>"$tmp/err"; }
json=(-H 'Content-Type: application/json')
case "$1" in
entregar)
  archivo="$2"; minutos="$3"; carpeta="copias-$(date +%s)"; peso="$(stat -c %s "$archivo")"
  head -c 21 "$archivo" | grep -q '^age-encryption.org/v1' || { echo "::error::El archivo no está cifrado: no sale de aquí."; exit 1; }
  [ "$peso" -le $((50*1024*1024)) ] || { echo "::error::La copia pesa $((peso/1024/1024)) MB y staging acepta hasta 50 por archivo: no se entregó."; exit 1; }
  pedir -X POST "$api/bucket" "${json[@]}" -d "{\"id\":\"$carpeta\",\"name\":\"$carpeta\",\"public\":false}" >/dev/null || falla "No se creó la carpeta" "$tmp/err"
  pedir -X POST "$api/object/$carpeta/copia.age" -H 'Content-Type: application/octet-stream' --data-binary "@$archivo" >/dev/null || falla "No subió la copia" "$tmp/err"
  pedir -X POST "$api/object/sign/$carpeta/copia.age" "${json[@]}" -d "{\"expiresIn\":$((minutos*60))}" > "$tmp/firma" || falla "No se firmó el enlace" "$tmp/err"
  echo "sha256 $(sha256sum "$archivo" | cut -d' ' -f1)"
  printf %s "$api$(jq -r .signedURL "$tmp/firma")" | age -a -R "$aqui/para-quien.txt"
  echo "Disponible $minutos minutos." ;;
limpiar)
  pedir "$api/bucket" > "$tmp/carpetas" || falla "No se pudo leer qué carpetas hay en staging" "$tmp/err"
  # Si no contesta una lista, no se sabe qué hay: es una falla, no "0 borradas".
  jq -er 'if type == "array" then ([.[].id | select(test("^copias-[0-9]+$"))] | join("\n")) else error("no es una lista") end' "$tmp/carpetas" > "$tmp/nombres" 2>"$tmp/err" \
    || falla "Staging no contestó la lista de carpetas" "$tmp/err"
  mal=0; n=0
  for b in $(cat "$tmp/nombres"); do
    pedir -X DELETE "$api/object/$b" "${json[@]}" -d '{"prefixes":["copia.age"]}' >/dev/null || true   # sin archivo también sigue
    if pedir -X DELETE "$api/bucket/$b" "${json[@]}" -d '{}' >/dev/null; then n=$((n+1)); else mal=1; echo "::error::Quedó la carpeta $b en staging."; fi
  done
  echo "Carpetas borradas de staging: $n"; exit "$mal" ;;
*) echo "entregar o limpiar"; exit 1 ;;
esac
