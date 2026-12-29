#!/usr/bin/env bash
# Entrega un archivo YA CIFRADO sin pasarlo por GitHub: lo deja en una carpeta privada del almacenamiento de staging,
# escribe en el registro el enlace (también cifrado, solo lo abre quien tiene la clave) y lo borra al rato.
# Uso: STG_REF=... SUPABASE_ACCESS_TOKEN=<de staging> entregar.sh <archivo.age> [minutos]
set -euo pipefail
archivo="$1"; minutos="${2:-20}"; aqui="$(cd "$(dirname "$0")" && pwd)"; carpeta="copias-$(date +%s)"
head -c 21 "$archivo" | grep -q '^age-encryption.org/v1' || { echo "::error::El archivo no está cifrado: no sale de aquí."; exit 1; }
llave="$(supabase projects api-keys --project-ref "$STG_REF" -o json | jq -r '[.[] | select(.name=="service_role") | .api_key][0] // empty')"
[ -n "$llave" ] || { echo "::error::No hay llave de staging"; exit 1; }
echo "::add-mask::$llave"
api="https://$STG_REF.supabase.co/storage/v1"
pedir() { curl -fsS --retry 3 -H "Authorization: Bearer $llave" -H "apikey: $llave" "$@"; }
borrar() { pedir -X DELETE "$api/object/$carpeta/copia.age" >/dev/null && pedir -X DELETE "$api/bucket/$carpeta" >/dev/null \
  && echo "Borrada de staging." || { echo "::error::Quedó la carpeta $carpeta en staging: borrarla a mano."; exit 1; }; }
pedir -X POST "$api/bucket" -H 'Content-Type: application/json' -d "{\"id\":\"$carpeta\",\"name\":\"$carpeta\",\"public\":false}" >/dev/null
trap borrar EXIT
pedir -X POST "$api/object/$carpeta/copia.age" -H 'Content-Type: application/octet-stream' --data-binary "@$archivo" >/dev/null
enlace="$api$(pedir -X POST "$api/object/sign/$carpeta/copia.age" -H 'Content-Type: application/json' -d "{\"expiresIn\":$((minutos*60))}" | jq -r .signedURL)"
echo "::add-mask::$enlace"
echo "sha256 $(sha256sum "$archivo" | cut -d' ' -f1)"
printf %s "$enlace" | age -a -R "$aqui/para-quien.txt"
echo "Disponible $minutos minutos."
sleep $((minutos*60))
