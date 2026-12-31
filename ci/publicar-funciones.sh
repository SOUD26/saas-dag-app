#!/usr/bin/env bash
# Publica TODAS las funciones de servidor (supabase/functions/*) en un proyecto de Supabase. Única regla de cómo se
# publican: la usan staging.yml (staging) y build.yml (real). Si una función nueva necesita otra bandera, va aquí.
#
# Por qué todas y no solo las que cambiaron (revisión del PR 214, F1): "las que cambiaron en este envío" se pierde si
# ese envío falla antes de publicar (compilación rota, staging caído, corrida cancelada). El envío siguiente ya no ve
# el cambio y la real se queda con la función vieja y la base nueva, p. ej. un pánico que llega sin sirena. Publicando
# todas, cada envío que llega hasta aquí deja la real con las funciones de ese commit, sin depender del anterior.
#
# Uso: ci/publicar-funciones.sh <project-ref>
#      SOLO_LISTAR=1 ci/publicar-funciones.sh <project-ref>   (dice qué haría; no publica nada)
set -euo pipefail
REF="${1:?Falta el project-ref}"
n_total=0
for d in supabase/functions/*/; do
  [ -f "${d}index.ts" ] || continue
  n=$(basename "$d")
  flag=""
  # Sin verificación de JWT: las abre gente sin cuenta (enlace de garita, invitación del condómino)
  # o un teléfono con la app cerrada, con su llave del cuaderno (note-photo).
  case "$n" in gate-link|resident-invite|note-photo) flag="--no-verify-jwt" ;; esac
  if [ "${SOLO_LISTAR:-}" = 1 ]; then
    echo "supabase functions deploy $n --project-ref $REF${flag:+ $flag}"
  else
    # shellcheck disable=SC2086
    supabase functions deploy "$n" --project-ref "$REF" $flag
    [ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "- $n" >> "$GITHUB_STEP_SUMMARY"
  fi
  n_total=$((n_total+1))
done
[ "$n_total" -gt 0 ] || { echo "::error::No encontré ninguna función en supabase/functions: no se publicó nada."; exit 1; }
echo "Funciones de servidor: $n_total."
