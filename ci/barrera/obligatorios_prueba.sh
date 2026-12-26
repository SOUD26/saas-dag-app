#!/usr/bin/env bash
# Prueba de ci/barrera/obligatorios.py con flujos de juguete: qué frena y qué deja pasar.
# Uso: bash ci/barrera/obligatorios_prueba.sh
set -u
GUION="${GUION:-$(cd "$(dirname "$0")" && pwd)/obligatorios.py}"
ACCION="$(cd "$(dirname "$0")/../.." && pwd)/.github/actions/ya-paso/action.yml"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mal=0
# caso <nombre> <salida esperada> <texto que debe salir, o ''> [--ruleset]   (el flujo llega por stdin)
caso() {
  local nombre="$1" espera="$2" busca="$3" regla="${4:-}"
  rm -rf "$T/f"; mkdir -p "$T/f"; cat > "$T/f/${FLUJO:-uno.yml}"
  printf 'uno\npendiente: dos\n' > "$T/lista.txt"
  python3 "$GUION" --lista "$T/lista.txt" --flujos "$T/f" --accion "$ACCION" ${regla:+--ruleset "$T/regla.json"} > "$T/out" 2>&1; local dio=$?
  if [ "$dio" != "$espera" ]; then echo "MAL  $nombre: salió $dio y se esperaba $espera"; sed 's/^/       /' "$T/out"; mal=1
  elif [ -n "$busca" ] && ! grep -qF -- "$busca" "$T/out"; then echo "MAL  $nombre: no dijo '$busca'"; sed 's/^/       /' "$T/out"; mal=1
  else echo "ok   $nombre"; fi
}
regla() { printf '{"name":"proteger-app-login","enforcement":"%s","rules":[{"type":"required_status_checks","parameters":{"required_status_checks":[%s]}}]}' "$1" "$2" > "$T/regla.json"; }
BIEN='on:
  pull_request:
    branches: [app-login]
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
'
caso "Dos trabajos que corren en todo PR: pasa" 0 "OK" <<< "$BIEN"
caso "Filtro de rutas en un chequeo obligatorio: frena" 1 "paths" <<'YML'
on:
  pull_request:
    branches: [app-login]
    paths: ['supabase/**']
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "paths-ignore también: frena" 1 "paths-ignore" <<'YML'
on:
  pull_request:
    paths-ignore: ['README.md']
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "No corre hacia app-login: frena" 1 "no incluye la rama app-login" <<'YML'
on:
  pull_request:
    branches: [main]
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Solo de noche, no en PR: frena" 1 "no corre en pull request" <<'YML'
on:
  schedule: [{ cron: '0 8 * * *' }]
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Falta el trabajo de un chequeo de la lista: frena" 1 "ningún trabajo" <<'YML'
on: pull_request
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Condición que puede saltarlo: frena" 1 "condición" <<'YML'
on: pull_request
jobs:
  uno: { runs-on: ubuntu-latest, if: "${{ github.head_ref != 'x' }}", steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Depende de un trabajo que no es obligatorio: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno: { runs-on: ubuntu-latest, needs: previo, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Junta las partes de otro: corre siempre y se cae si no pasaron: pasa" 0 "Chequeos obligatorios OK" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, strategy: { matrix: { parte: [1, 2] } }, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Junta las partes pero no corre siempre: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, strategy: { matrix: { parte: [1, 2] } }, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Corre siempre pero no mira cómo le fue al otro: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, strategy: { matrix: { parte: [1, 2] } }, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - run: "true"
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Mira cómo le fue al otro pero no se cae: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, strategy: { matrix: { parte: [1, 2] } }, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó"; exit 1; } || true
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Acepta que el otro se haya saltado: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, strategy: { matrix: { parte: [1, 2] } }, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" != failure ] || { echo "no pasó"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El paso que mira al otro puede saltarse: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, strategy: { matrix: { parte: [1, 2] } }, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - if: github.actor == 'x'
        env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El trabajo del que depende tiene continue-on-error: frena" 1 "nunca saldría en rojo" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, continue-on-error: true, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Un paso del trabajo del que depende tiene continue-on-error: frena" 1 "sale verde igual" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "false", continue-on-error: true }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El trabajo del que depende corre con otro intérprete: frena" 1 "otro intérprete" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "false", shell: "true {0}" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El trabajo del que depende llama a otro flujo: frena" 1 "llama a otro flujo" <<'YML'
on: pull_request
jobs:
  previo: { uses: ./.github/workflows/otro.yml }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Dos trabajos más atrás hay un continue-on-error: frena" 1 "No se acepta una cadena" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, needs: antes, steps: [{ run: "true" }] }
  antes: { runs-on: ubuntu-latest, steps: [{ run: "false", continue-on-error: true }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El de en medio corre aunque falle el anterior: frena" 1 "No se acepta una cadena" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, needs: antes, if: "${{ !cancelled() }}", steps: [{ run: "true" }] }
  antes: { runs-on: ubuntu-latest, steps: [{ run: "false" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El de en medio corre siempre con success() || true: frena" 1 "No se acepta una cadena" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, needs: antes, if: "${{ success() || true }}", steps: [{ run: "true" }] }
  antes: { runs-on: ubuntu-latest, steps: [{ run: "false" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Una cadena normal, aunque el de en medio se salte si falla el anterior: frena" 1 "No se acepta una cadena" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, needs: antes, steps: [{ run: "true" }] }
  antes: { runs-on: ubuntu-latest, steps: [{ run: "false" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El primer paso sale bien antes de caerse: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { exit 0; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El primer paso tiene otra salida: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { true; } || { echo; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El mensaje lleva una orden adentro: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "$(kill $$)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El primer paso corre con otro intérprete: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        shell: "true {0}"
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El primer paso puede fallar sin rojo: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        continue-on-error: true
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El trabajo cambia el intérprete: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    defaults: { run: { shell: "true {0}" } }
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El flujo cambia el intérprete: frena" 1 "depende de" <<'YML'
on: pull_request
defaults: { run: { shell: "true {0}" } }
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El trabajo final corre en un contenedor: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    container: otra
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El trabajo final trae variables que cambian la orden: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    env: { BASH_ENV: /x }
    steps:
      - env: { PARTES: "${{ needs.previo.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "El primer paso trae otra variable: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.previo.result }}", BASH_ENV: /x }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Mira a otro trabajo y no al que necesita: frena" 1 "depende de" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  uno:
    runs-on: ubuntu-latest
    needs: [previo]
    if: ${{ always() }}
    steps:
      - env: { PARTES: "${{ needs.dos.result }}" }
        run: |
          [ "$PARTES" = success ] || { echo "no pasó ($PARTES)"; exit 1; }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Un obligatorio corre con otro intérprete: frena" 1 "otro intérprete" <<'YML'
on: pull_request
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "false", shell: "true {0}" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "continue-on-error: frena" 1 "continue-on-error" <<'YML'
on: pull_request
jobs:
  uno: { runs-on: ubuntu-latest, continue-on-error: true, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Un paso con continue-on-error: frena" 1 "continue-on-error" <<'YML'
on: pull_request
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "exit 1", continue-on-error: true }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Solo al etiquetar (types sin synchronize): frena" 1 "types" <<'YML'
on:
  pull_request:
    types: [labeled]
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
YML
caso "Nombre con matriz" 0 "OK" <<'YML'
on: pull_request
jobs:
  a:
    name: ${{ matrix.n }}
    strategy: { matrix: { n: [uno, dos] } }
    runs-on: ubuntu-latest
    steps: [{ run: "true" }]
YML
# El salto por «ya pasó con este mismo código» (.github/actions/ya-paso): una sola forma. Cada caso cambia UNA cosa del bueno.
# Es el trabajo `local` de simulacro-local.yml en pequeño: solo los de PUEDEN_SALTAR pueden saltar.
FLUJO=simulacro-local.yml
SALTO='on: pull_request
jobs:
  local:
    runs-on: ubuntu-latest
    strategy: { matrix: { jwt: [1, 2] } }
    name: uno
    steps:
      - uses: actions/checkout@v4
      - id: ya
        uses: ./.github/actions/ya-paso
        with: { trabajo: "local-${{ matrix.jwt }}" }
      - name: Probar
        if: ${{ steps.ya.outputs.paso != '"'true'"' }}
        run: "true"
      - name: Capturas
        if: ${{ always() && steps.ya.outputs.paso != '"'true'"' }}
        run: "true"
      - name: Anotar que pasó
        if: ${{ steps.ya.outputs.anotar == '"'true'"' }}
        uses: actions/cache/save@v4
        with: { path: "${{ runner.temp }}/ya-paso", key: "${{ steps.ya.outputs.llave }}" }
      - name: Registro
        if: failure()
        run: "true"
  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }
'
# salto <nombre> <texto que debe salir> <busca> <pon>   (cambia una sola cosa del flujo bueno; frena siempre)
salto() {
  local malo="${SALTO/"$3"/"$4"}"
  [ "$malo" != "$SALTO" ] || { echo "MAL  $1: el caso no cambió nada"; mal=1; return; }
  caso "$1" 1 "$2" <<< "$malo"
}
SI_YA="if: \${{ steps.ya.outputs.paso != 'true' }}"
REGISTRO='      - name: Registro
        if: failure()'
caso "Se salta lo que ya pasó, bien escrito: pasa" 0 "OK" <<< "$SALTO"
salto "La prueba se salta al revés: frena" "tiene que llevar" "paso != 'true'" "paso == 'true'"
salto "La prueba con otra condición: frena" "tiene que llevar" "$SI_YA" "if: \${{ github.actor == 'x' }}"
salto "Un paso antes de anotar sin condición: frena" "tiene que llevar" "$SI_YA
        run" "run"
salto "La matriz tiene otro eje que no entra en el nombre: frena" "cada valor de la matriz" 'jwt: [1, 2]' 'jwt: [1, 2], z: [1, 11]'
salto "Anota con otro nombre: frena" "con el nombre" 'local-${{ matrix.jwt }}' 'build'
salto "Anota aunque algo falle: frena" "una sola vez" "if: \${{ steps.ya.outputs.anotar == 'true' }}" "if: \${{ always() && steps.ya.outputs.anotar == 'true' }}"
salto "Anota con otra llave: frena" "una sola vez" 'key: "${{ steps.ya.outputs.llave }}"' 'key: "fija"'
salto "Nunca anota: frena" "una sola vez" "uses: actions/cache/save@v4" "uses: actions/otra@v4"
for c in "$SI_YA" "if: \${{ always() && steps.ya.outputs.paso != 'true' }}" "if: always()" "if: \${{ !cancelled() }}" "name: Otra prueba"; do
  salto "Una prueba después de anotar ($c): frena" "después de anotar" "$REGISTRO" "      - name: Prueba
        ${c/name: Otra prueba/timeout-minutes: 5}"
done
salto "El paso que decide lleva condición: frena" "va una sola vez" "- id: ya" "- id: ya
        if: failure()"
salto "El paso que decide tiene otro id: frena" "va una sola vez" "- id: ya" "- id: otro"
salto "Una prueba antes de decidir, saltada por otro paso: frena" "antes de decidir" "      - id: ya" "      - { id: x, run: 'true' }
      - { if: \"\${{ steps.x.outputs.y == 'si' }}\", run: 'true' }
      - id: ya"
DOS='  dos: { runs-on: ubuntu-latest, steps: [{ run: "true" }] }'
salto "Otro trabajo quiere saltar con el nombre de uno que sí puede: frena" "no está en PUEDEN_SALTAR" "$DOS" '  dos: { runs-on: ubuntu-latest, steps: [{ uses: ./.github/actions/ya-paso, id: ya, with: { trabajo: "local-300" } }] }'
salto "Un trabajo que no es obligatorio también: frena" "no está en PUEDEN_SALTAR" "$DOS" "$DOS"'
  corto: { runs-on: ubuntu-latest, steps: [{ uses: ./.github/actions/ya-paso, id: ya, with: { trabajo: "local-300" } }] }'
salto "Un trabajo pide la llave por su cuenta: frena" "no está en PUEDEN_SALTAR" "$DOS" '  dos: { runs-on: ubuntu-latest, steps: [{ id: h, run: "bash ci/ya-paso.sh build" }] }'
FLUJO=otro.yml caso "El mismo trabajo en otro archivo: frena" 1 "no está en PUEDEN_SALTAR" <<< "$SALTO"
unset FLUJO
# La acción que decide, cable por cable: cada cambio deja verde algo que no se probó.
BUENA="$ACCION"
cable() {
  ACCION="$T/accion.yml"
  python3 - "$BUENA" "$ACCION" "$2" "$3" <<'PY' || { echo "MAL  $1: el caso no cambió nada"; mal=1; ACCION="$BUENA"; return; }
import sys
t = open(sys.argv[1], encoding="utf-8").read()
if t.count(sys.argv[3]) != 1: sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(t.replace(sys.argv[3], sys.argv[4]))
PY
  caso "$1" 1 "cambió cómo se conecta" <<< "$BIEN"; ACCION="$BUENA"
}
cable "Acción: \`paso\` siempre true: frena" '${{ steps.decide.outputs.paso }}' "'true'"
cable "Acción: \`anotar\` siempre true: frena" '${{ steps.decide.outputs.anotar }}' "'true'"
cable "Acción: ENCONTRADO fijo: frena" '${{ steps.antes.outputs.cache-hit }}' "'true'"
cable "Acción: INTENTO fijo: frena" '${{ github.run_attempt }}' "1"
cable "Acción: TRABAJO fijo: frena" '${{ inputs.trabajo }}' "build"
cable "Acción: EVENTO fijo: frena" '${{ github.event_name }}' "pull_request"
cable "Acción: busca siempre: frena" "\${{ steps.huella.outputs.buscar == 'true' }}" "always()"
cable "Acción: vale una llave parecida: frena" '        key: ${{ steps.huella.outputs.llave }}' '        key: ${{ steps.huella.outputs.llave }}
        restore-keys: probado-'
cable "Acción: la orden que decide mira otra cosa: frena" 'if [ "$ENCONTRADO" = true ]' 'if [ "${{ github.actor }}" = x ]'
ACCION="$T/no-existe.yml" caso "Acción: no existe: frena" 1 "no se puede leer la acción" <<< "$BIEN"
regla active '{"context":"uno"}'
caso "La regla exige lo de la lista; el pendiente avisa y no frena" 0 "todavía NO lo exige" x <<< "$BIEN"
regla active '{"context":"uno"},{"context":"dos"}'
caso "El pendiente ya está en la regla: avisa que se quite la palabra" 0 "quita \"pendiente:\"" x <<< "$BIEN"
regla active '{"context":"dos"}'
caso "Alguien quitó de la regla un chequeo obligatorio: frena" 1 "la regla de GitHub no lo exige" x <<< "$BIEN"
regla active '{"context":"uno"},{"context":"tres"}'
caso "La regla exige uno que nadie vigila: frena" 1 "no está en" x <<< "$BIEN"
regla disabled '{"context":"uno"}'
caso "La regla está apagada: frena" 1 "no está activa" x <<< "$BIEN"
[ "$mal" = 0 ] && echo "Chequeos obligatorios: todos los casos como se esperaba."
exit "$mal"
