#!/usr/bin/env bash
# Prueba de ci/ya-paso.sh y de .github/actions/ya-paso: cuándo un trabajo se da por ya probado y cuándo corre de nuevo.
# Uso: bash ci/barrera/ya_paso_prueba.sh
set -u
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; GUION="${GUION:-$RAIZ/ci/ya-paso.sh}"; ACCION="$RAIZ/.github/actions/ya-paso/action.yml"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mal=0
bien() { if [ "$1" = "$2" ]; then echo "ok   $3"; else echo "MAL  $3 (salió '$1', se esperaba '$2')"; mal=1; fi; }
cd "$T" && git init -q repo && cd repo && git config user.email a@b.c && git config user.name x && git config commit.gpgsign false
mkdir -p docs/disenos lib supabase/tests
echo a > lib/app.dart; echo a > supabase/tests/x.sql; echo a > docs/uno.md; echo a > docs/disenos/dos.md; echo a > docs/disenos/dos.modelo.py
echo a > CLAUDE.md; echo a > README.md; echo a > lib/nota.md; echo a > "docs/con espacio y ñ.md"; echo a > "lib/con ñ.dart"
guarda() { git add -A && git commit -qm x; }
guarda
# corre [trabajo] [evento] [intento]: deja llave y buscar, y repone los archivos
corre() { : > "$T/s"; EVENTO="${2-pull_request}" INTENTO="${3:-1}" GITHUB_OUTPUT="$T/s" bash "$GUION" "${1:-build}" > "$T/log" 2>&1; rc=$?
  llave=$(sed -n 's/^llave=//p' "$T/s"); buscar=$(sed -n 's/^buscar=//p' "$T/s"); solo=$(sed -n 's/^solo_documentos=//p' "$T/s"); quedan=$(git ls-files -d | wc -l | tr -d ' '); git checkout -q -- .; }
igual() { [ -n "$llave" ] && [ "$llave" = "$L0" ] && echo salta || echo corre; }
hoy="$(date -u +%Y%m%d)"
corre; L0="$llave"; bien "$([[ "$L0" == probado-build-$hoy-* ]] && echo sí)" sí "la llave nombra el trabajo y el día"
bien "$buscar" true "en un PR se busca una corrida anterior"
bien "$quedan" 5 "los documentos se borran de la copia: una prueba que lea uno falla ahí mismo"
corre; bien "$(igual)" salta "mismo código: salta"
echo b >> docs/uno.md; echo b >> docs/disenos/dos.md; echo b >> CLAUDE.md; echo b >> README.md; echo n > docs/nuevo.md; rm "docs/con espacio y ñ.md"; guarda
corre; bien "$(igual)" salta "solo documentos (cambiar, agregar y borrar): salta"
antes=$(git rev-parse HEAD)
cambia() { git reset -q --hard "$antes"; eval "$2"; guarda; corre; bien "$(igual)" corre "$1: corre"; }
cambia "cambió la app" "echo b >> lib/app.dart"
cambia "cambió una prueba" "echo b >> supabase/tests/x.sql"
cambia "archivo nuevo de código" "echo b > lib/otro.dart"
cambia "se borró un archivo de código" "rm lib/app.dart"
cambia "cambió un archivo con tilde o ñ en el nombre" "echo b >> 'lib/con ñ.dart'"
cambia "un guion dentro de docs/" "echo b >> docs/disenos/dos.modelo.py"
cambia "un .md dentro de una carpeta de código" "echo b >> lib/nota.md"
cambia "código y documento a la vez" "echo b >> lib/app.dart; echo c >> docs/uno.md"
cambia "solo cambió el permiso de ejecutar" "chmod +x supabase/tests/x.sql"
cambia "un código movido a documentos" "git mv lib/app.dart docs/app.md"
# Un PR se prueba unido con app-login: si app-login trajo código, corre; si solo trajo documentos, salta.
git reset -q --hard "$antes"; git checkout -qb base; echo z > lib/publicado.dart; guarda; git checkout -q -; echo c >> docs/uno.md; guarda; git merge -q --no-edit base
corre; bien "$(igual)" corre "app-login trajo código nuevo: corre"
git reset -q --hard "$antes"; git branch -qD base; git checkout -qb base; echo z > docs/publicado.md; guarda; git checkout -q -; echo c >> docs/uno.md; guarda; git merge -q --no-edit base
corre; bien "$(igual)" salta "app-login solo trajo documentos: salta"
corre local-300; a="$llave"; corre local-3600; bien "$([ "$a" != "$llave" ] && echo sí)" sí "otra combinación de la matriz no sirve de prueba: corre"
corre build pull_request 2; bien "$buscar" false "repetir a mano la corrida obliga a correr todo"
for e in push workflow_dispatch schedule ''; do corre build "$e"; bien "$rc:$llave:$buscar:$quedan" "0::false:0" "evento '$e': nunca salta, no anota y no borra nada"; done
corre "a b"; bien "$rc" 1 "nombre de trabajo inválido: rojo"
mkdir -p "$T/bin"; printf '#!/bin/sh\necho 20990101\n' > "$T/bin/date"; chmod +x "$T/bin/date"; PATH="$T/bin:$PATH" corre; bien "$(igual)" corre "otro día: corre"
# Un PR de puros documentos no tiene código que probar. En GitHub, HEAD es la unión y su primer padre es app-login.
git reset -q --hard "$antes"; git branch -qD base 2>/dev/null; git checkout -qb base
# union <cambio>: sobre app-login (base) une una rama con ese cambio, como lo hace GitHub
union() { git checkout -q base; git reset -q --hard "$antes"; git checkout -qB pr; eval "$1"; guarda; git checkout -q base; git merge -q --no-ff --no-edit pr; }
union "echo d >> docs/uno.md; echo d >> CLAUDE.md"; corre; bien "$solo" true "PR de puros documentos: no hay código que probar"
corre build pull_request 2; bien "$solo" false "repetir a mano obliga a correr todo"
corre build push; bien "$solo" false "al publicar nunca se salta"
union "echo d >> docs/uno.md; echo d >> lib/app.dart"; corre; bien "$solo" false "documentos y código: corre"
union "echo d >> lib/nota.md"; corre; bien "$solo" false "un .md en carpeta de código: corre"
git reset -q --hard "$antes"; echo d >> docs/uno.md; guarda; corre; bien "$solo" false "sin unión con app-login no se sabe: corre"
git checkout -q -f -B base "$antes"
mkdir "$T/vacio" && cd "$T/vacio"; : > "$T/s"; EVENTO=pull_request INTENTO=1 GITHUB_OUTPUT="$T/s" bash "$GUION" build >/dev/null 2>&1; bien "$?:$(tr '\n' ' ' < "$T/s")" "0:llave= buscar=false solo_documentos=false " "no se puede leer el código: corre todo"
# Lo que decide la acción, con la orden que trae escrita: se corre tal cual. Sus cables los mira ci/barrera/obligatorios.py.
python3 -c 'import sys, yaml; print({x["id"]: x for x in yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["runs"]["steps"]}["decide"]["run"])' "$ACCION" > "$T/decide.sh" || mal=1
# decide <encontrado> <llave> [solo documentos]
decide() { rm -rf "$T/r"; mkdir -p "$T/r/ya-paso"; echo antes > "$T/r/ya-paso/corrida.txt"; : > "$T/s"; : > "$T/res"
  ENCONTRADO="$1" LLAVE="$2" SOLO_DOCUMENTOS="${3:-false}" RUNNER_TEMP="$T/r" GITHUB_OUTPUT="$T/s" GITHUB_STEP_SUMMARY="$T/res" GITHUB_SERVER_URL=u GITHUB_REPOSITORY=r GITHUB_RUN_ID=1 bash -e "$T/decide.sh" >/dev/null; tr '\n' ' ' < "$T/s"; }
bien "$(decide true k)" "paso=true anotar=false " "encontrada: salta y no vuelve a anotar"
bien "$(decide false k)" "paso=false anotar=true " "no encontrada: corre y anota si pasa"
bien "$(decide '' k)" "paso=false anotar=true " "GitHub no contestó: corre"
bien "$(decide '' '')" "paso=false anotar=false " "sin llave: corre y no anota"
bien "$(decide '' k true)" "paso=true anotar=false " "puros documentos: salta y no anota que pasó"
[ "$mal" = 0 ] && echo "Ya pasó: todos los casos como se esperaba."
exit "$mal"
