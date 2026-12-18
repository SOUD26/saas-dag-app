#!/usr/bin/env bash
# Falla si una migración NUEVA de este PR tiene fecha menor o igual a la última migración de la rama base.
# Motivo: el CI migra staging y la base real en orden de fecha; una migración "vieja" nueva rompe el despliegue (PR 127 vs 124).
# Uso: ci/revisar-fechas-migraciones.sh origin/app-login
set -euo pipefail
BASE="${1:-origin/app-login}"
DIR=supabase/migrations
ultima=$(git ls-tree --name-only "$BASE" "$DIR/" | sed 's#.*/##' | grep -E '^[0-9]{14}_' | cut -c1-14 | sort | tail -1)
nuevas=$(git diff --name-only --diff-filter=A "$BASE"...HEAD -- "$DIR" | sed 's#.*/##' | sort)
[ -z "$nuevas" ] && { echo "Sin migraciones nuevas: nada que revisar."; exit 0; }
mal=0
for f in $nuevas; do
  v=${f:0:14}
  if ! [[ "$v" =~ ^[0-9]{14}$ ]]; then echo "::error file=$DIR/$f::Nombre inválido: debe empezar con 14 dígitos (AAAAMMDDHHMMSS)."; mal=1; continue; fi
  if [ "$v" -le "$ultima" ]; then
    sug=$(date -u +%Y%m%d%H%M%S); [ "$sug" -le "$ultima" ] && sug=$((ultima+1))
    echo "::error file=$DIR/$f::Fecha vieja: $v no es posterior a la última de la rama base ($ultima). Renombra el archivo a algo como ${sug}_${f:15} (git mv) y vuelve a subir."
    mal=1
  fi
done
dup=$(ls "$DIR" | cut -c1-14 | sort | uniq -d || true)
[ -n "$dup" ] && { echo "::error::Fechas repetidas en migraciones: $dup"; mal=1; }
[ $mal -eq 0 ] && echo "Fechas de migraciones OK (última en la base: $ultima)."
exit $mal
