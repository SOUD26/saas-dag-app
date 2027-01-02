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
caso frena ci/otro.sh 'docker run -d supabase/postgres:17.6.1' 'un contenedor de esa imagen, con red'
caso frena ci/otro.sh 'docker run --network none alpine; docker run -d supabase/postgres:17.6.1' 'sin red el de al lado, no el de la base'
caso frena ci/otro.sh 'docker run -d supabase/postgres:17.6.1; docker run --network none supabase/postgres:17.6.1' 'dos de esa imagen en un renglón y una con red'
caso pasa ci/otro.sh 'docker run -d --network none -v "$d:/copia" public.ecr.aws/supabase/postgres:17.6.1' 'un contenedor de esa imagen sin red no le llama a nadie'
caso pasa $F '          bash ci/supabase-local.sh' 'por el camino bueno'
caso pasa $F '          # antes: supabase start' 'nombrarla en un comentario'
caso pasa $F '          supabase db reset --linked --no-seed --yes' 'vaciar el staging'
caso pasa $F '        image: postgres:16' 'un Postgres común no tiene pg_net'
caso pasa $F '          supabase db push --yes' 'aplicar migraciones al staging'
# Y el camino bueno sigue haciendo lo suyo, en este orden: cambia la dirección, levanta y comprueba.
# Se corre de verdad, con un `supabase` y un `psql` de mentira que anotan lo que ven.
REAL=tkjgavqmiyinhnvvckvo; OTRA=aaaaaaaaaaaaaaaaaaaa
mkdir -p "$T/bin"
cat > "$T/bin/supabase" <<'FALSO'
#!/usr/bin/env bash
case "$1" in
  init) mkdir -p supabase; printf 'jwt_expiry = 1\nmajor_version = 1\n' > supabase/config.toml ;;
  start) echo start >> "$ANOTA"; mkdir -p "$VISTAS"; cp supabase/migrations/*.sql "$VISTAS/"
         [ "$CASO" = corte ] && { kill -TERM "$PPID"; sleep 1; }
         [ "$CASO" != no-levanta ] ;;
  status) echo 'DB_URL="postgresql://de-mentira"' ;;
  stop) echo stop >> "$ANOTA" ;;
esac
FALSO
cat > "$T/bin/psql" <<'FALSO'
#!/usr/bin/env bash
case "$*" in *permitida=\ *sin-direccion-ajena.sql*) echo comprueba >> "$ANOTA" ;; esac
[ "$CASO" != apunta-a-la-nube ]
FALSO
chmod +x "$T/bin/supabase" "$T/bin/psql"
dice() { n=$((n+1)); if eval "$2"; then echo "ok    $1"; else echo "FALLA $1"; mal=1; fi; }
levantar() { # <caso>: corre el guion en un repositorio de mentira; deja la salida en $rc y lo anotado en $T/anota
  rm -rf "$T/g" "$T/vistas" "$T/antes" "$T/anota"; mkdir -p "$T/g/ci" "$T/g/supabase/local" "$T/g/supabase/migrations"
  cp "$AQUI/../supabase-local.sh" "$AQUI/../direccion-de-las-migraciones.sh" "$AQUI/../sin-direccion-ajena.sql" "$T/g/ci/"
  echo '-- prelude' > "$T/g/supabase/local/prelude.sql"
  printf "select 'https://%s.supabase.co/functions/v1/send-push';\nselect 'https://%s.functions.supabase.co/x';\n" $REAL $REAL > "$T/g/supabase/migrations/20260101000000_una.sql"
  cp -a "$T/g/supabase/migrations" "$T/antes"; : > "$T/anota"
  (cd "$T/g" && PATH="$T/bin:$PATH" CASO="$1" ANOTA="$T/anota" VISTAS="$T/vistas" bash ci/supabase-local.sh) >"$T/salida" 2>&1; rc=$?
}
iguales() { diff -r "$T/antes" "$T/g/supabase/migrations" >/dev/null; }
levantar bien
dice 'levanta y comprueba después, y termina bien' '[ $rc = 0 ] && [ "$(tr "\n" " " < "$T/anota")" = "start comprueba " ]'
dice 'al levantar, ninguna migración lleva una dirección de la nube' '[ -f "$T/vistas/20260101000000_una.sql" ] && ! grep -rqE "supabase\.(co|in)" "$T/vistas"'
dice 'el candado de la base local entra antes que toda migración' '[ "$(ls "$T/vistas" | head -1)" = 20200101000000_local_prelude.sql ]'
dice 'al terminar, las migraciones quedan como estaban' iguales
levantar no-levanta
dice 'si la base no levanta: sale en rojo y las migraciones quedan como estaban' '[ $rc != 0 ] && iguales'
levantar apunta-a-la-nube
dice 'si la comprobación falla: sale en rojo, apaga la base y las migraciones quedan como estaban' '[ $rc != 0 ] && [ "$(tr "\n" " " < "$T/anota")" = "start comprueba stop " ] && iguales'
levantar corte
dice 'si lo cortan a la mitad: sale en rojo y las migraciones quedan como estaban' '[ $rc != 0 ] && iguales'
# La dueña de la regla, para el staging: dirección y llave.
D="$AQUI/../direccion-de-las-migraciones.sh"
migra() { rm -rf "$T/s"; mkdir "$T/s"; printf "'https://%s.supabase.co/a' 'https://%s.functions.supabase.co/b' 'Bearer eyJabc.DEF-1_2'\n" $REAL $REAL > "$T/s/1.sql"; }
migra; LLAVE=llave-stg bash "$D" "$T/s" $OTRA >/dev/null
dice 'staging: la dirección, en sus dos formas, y la llave quedan las del staging' '[ "$(cat "$T/s/1.sql")" = "'"'https://$OTRA.supabase.co/a' 'https://$OTRA.functions.supabase.co/b' 'Bearer llave-stg'"'" ]'
migra; dice 'staging: sin la llave, frena' '! LLAVE= bash "$D" "$T/s" $OTRA >/dev/null 2>&1'
migra; dice 'staging: con una referencia mal escrita, frena' '! LLAVE=x bash "$D" "$T/s" otra >/dev/null 2>&1'
rm -f "$T/s/1.sql"; dice 'sin migraciones en la carpeta, frena' '! bash "$D" "$T/s" >/dev/null 2>&1'
echo "$n casos."; exit "$mal"
