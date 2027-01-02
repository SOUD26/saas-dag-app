#!/usr/bin/env bash
# Única regla de a qué base le llaman las migraciones cuando NO se aplican en la real. Traen escrita la dirección de la real
# (y su llave pública): aquí se cambian en la copia de este equipo ANTES de aplicarlas, así la base nunca le apunta a la real,
# ni siquiera si una migración falla a la mitad. La usan ci/supabase-local.sh y staging.yml. NUNCA antes de migrar la real.
#
# Uso: ci/direccion-de-las-migraciones.sh <carpeta>                           ninguna base de la nube (base local)
#      LLAVE=<llave pública> ci/direccion-de-las-migraciones.sh <carpeta> <ref>    solo la base <ref> (staging)
set -euo pipefail
carpeta="${1:?falta la carpeta de migraciones}"; ref="${2:-}"
# <ref>.supabase.co y sus otras formas: <ref>.functions.supabase.co, <ref>.storage.supabase.co, .in
nube='[a-z0-9]{20}\.(([a-z]+\.)?supabase\.(co|in))'
shopt -s nullglob
archivos=("$carpeta"/*.sql)
[ "${#archivos[@]}" -gt 0 ] || { echo "::error::No hay migraciones en $carpeta."; exit 1; }
if [ -z "$ref" ]; then
  sed -i -E "s#$nube#base-de-prueba.invalid#g" "${archivos[@]}"
else
  [[ "$ref" =~ ^[a-z0-9]{20}$ ]] || { echo "::error::'$ref' no es la referencia de una base."; exit 1; }
  [[ "${LLAVE:-}" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "::error::Falta la llave pública de la base $ref (LLAVE)."; exit 1; }
  sed -i -E "s#$nube#$ref.\1#g; s#Bearer eyJ[A-Za-z0-9_.-]+#Bearer $LLAVE#g" "${archivos[@]}"
fi
echo "Migraciones listas para ${ref:-una base local}: ${#archivos[@]} archivos, ninguno le apunta a la real."
