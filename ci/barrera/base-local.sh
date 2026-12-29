#!/usr/bin/env bash
# Barrera 9: una base de prueba solo se levanta con ci/supabase-local.sh, que cambia la dirección de la base real que traen
# las migraciones. Levantada de otra forma, sus relojes le llaman a la real (unas 25 mil veces al día, 25 dic 2026).
# Mira flujos y guiones; un renglón que es solo comentario no cuenta. Falla si ve `supabase start`, `supabase db start`, un
# `supabase db reset` que no sea `--linked` (ese es el staging) o la imagen de Postgres de Supabase (trae pg_net, que llama).
# Se quita del renglón, y solo eso, esa imagen en un `docker run --network none`: sin red no le llama a nadie (ci/copia-base/probar.sh, que recupera la copia tal cual).
# No ve un comando armado por partes: eso lo frena supabase/local/prelude.sql, si usa el prelude, y si no, el revisor.
# Uso: bash ci/barrera/base-local.sh [carpeta]
set -euo pipefail
cd "${1:-.}"
DUENA=ci/supabase-local.sh
grep -qE '^supabase start ' "$DUENA" || { echo "::error::$DUENA ya no levanta la base: este vigilante quedó viejo."; exit 1; }
mal=0
while IFS= read -r -d '' f; do
  # Un comando partido con \ se junta. Fuera los renglones de comentario y el comentario del final (espacio y #).
  malos="$(sed -e ':a' -e '/\\$/N; s/\\\n/ /; ta' "$f" | sed -E 's/^[[:space:]]*(#|\/\/).*//; s/[[:space:]]#[^"'"'"']*$//; s/docker run [^;&|]*--network none [^;&|]*supabase\/postgres//g' \
    | grep -E 'supabase["'"'"']?[ ,["'"'"']+(-[^ ]+ +([^- ][^ ]* +)?)*(start|db["'"'"', ]+(start|reset))|supabase/postgres' | grep -vE 'db reset [^;&|]*--linked' || true)"
  [ -z "$malos" ] && continue
  echo "::error file=$f::Levanta una base de prueba sin pasar por $DUENA: le llamaría a la base real. Use 'bash $DUENA'."
  mal=1
done < <(find .github ci e2e auditoria maestro supabase -type f \( -name '*.yml' -o -name '*.yaml' -o -name '*.sh' -o -name '*.js' -o -name '*.mjs' -o -name '*.py' \) \
           -not -path '*/node_modules/*' -not -path "$DUENA" -not -path 'ci/barrera/base-local*' -print0 2>/dev/null)
[ "$mal" = 0 ] && echo "Bases de prueba OK: solo las levanta $DUENA."
exit "$mal"
