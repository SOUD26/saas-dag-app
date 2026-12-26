#!/usr/bin/env bash
# Prueba de ci/barrera/base-local.sh: qué frena y qué deja pasar. No usa ninguna base. Uso: bash ci/barrera/base-local-prueba.sh
set -u
AQUI="$(cd "$(dirname "$0")" && pwd)"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; mal=0; n=0
caso() { # <pasa|frena> <archivo> <contenido> <qué se prueba>
  rm -rf "$T/r"; mkdir -p "$T/r/ci" "$T/r/$(dirname "$2")"; n=$((n+1))
  echo 'supabase start -x "$fuera"' > "$T/r/ci/supabase-local.sh"; printf '%b\n' "$3" > "$T/r/$2"
  if bash "$AQUI/base-local.sh" "$T/r" >/dev/null 2>&1; then r=pasa; else r=frena; fi
  [ "$r" = "$1" ] && echo "ok    $4" || { echo "FALLA $4: esperaba $1 y salió $r"; mal=1; }
}
F=.github/workflows/x.yml
caso frena $F '        run: supabase start -x studio' 'un flujo la levanta directo'
caso frena $F '          supabase db start' 'solo la base, sin lo demás'
caso frena $F '          supabase --debug start' 'con una opción antes'
caso frena $F '          supabase --workdir /tmp/x start' 'con otra carpeta'
caso frena $F '          supabase \\\n            start' 'el comando partido en dos renglones'
caso frena $F '          supabase db reset --local' 'la vuelve a crear en el equipo'
caso frena $F '          supabase db reset' 'reset sin decir dónde es el local'
caso frena $F '        image: supabase/postgres:17.6.1' 'la imagen con pg_net como servicio'
caso frena ci/otro.sh 'npx supabase start' 'otro guion del CI'
caso frena e2e/y.js 'spawn("supabase", ["start"])' 'un guion de JavaScript'
caso frena $F '          supabase start # aquí va' 'con un comentario al final'
caso pasa $F '          bash ci/supabase-local.sh' 'por el camino bueno'
caso pasa $F '          # antes: supabase start' 'nombrarla en un comentario'
caso pasa $F '          supabase db reset --linked --no-seed --yes' 'vaciar el staging'
caso pasa $F '        image: postgres:16' 'un Postgres común no tiene pg_net'
caso pasa $F '          supabase db push --yes' 'aplicar migraciones al staging'
# Y el camino bueno sigue haciendo lo suyo, en este orden: cambia la dirección, levanta y comprueba.
orden="$(grep -nE '^sed -i .*base-de-prueba\.invalid.* supabase/migrations/\*\.sql$|^cp supabase/local/prelude\.sql|^supabase start |sin-direccion-ajena\.sql' "$AQUI/../supabase-local.sh" | grep -v ':#' | sed -E 's/^[0-9]+:(sed|cp|supabase|psql).*/\1/; s/^[0-9]+:.*sin-direccion.*/psql/' | tr '\n' ' ')"
n=$((n+1)); [ "$orden" = "sed cp supabase psql " ] && echo "ok    supabase-local.sh cambia la dirección, levanta y comprueba, en ese orden" || { echo "FALLA orden de supabase-local.sh: $orden"; mal=1; }
echo "$n casos."; exit "$mal"
