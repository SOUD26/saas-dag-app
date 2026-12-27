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
  python3 "$GUION" --lista "$T/lista.txt" --flujos "$T/f" --accion "$ACCION" --raiz "$T/raiz" ${regla:+--ruleset "$T/regla.json"} > "$T/out" 2>&1; local dio=$?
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
# Las formas de saltarse un paso o un trabajo sin que salga en rojo (la lista está en docs/ci-y-entorno.md).
# con <nombre> <texto que debe salir, o '' si pasa> <el trabajo `uno`, en un renglón> [archivo]
con() {
  FLUJO="${4:-uno.yml}" caso "$1" "$([ -n "$2" ] && echo 1 || echo 0)" "${2:-OK}" <<< "on: { pull_request: { branches: [app-login] }, push: { branches: [app-login, main] }, workflow_dispatch: }
${DEFECTO:-}
jobs:
  uno: { ${EN:-runs-on: ubuntu-latest}, $3 }
  dos: { runs-on: ubuntu-latest, steps: [{ run: 'true' }] }"
}
con "Pasos que corren en todo PR: pasa" "" "steps: [{ run: a }, { if: always(), run: a }, { if: '\${{ !cancelled() }}', run: a }, { if: \"\${{ github.event_name == 'pull_request' }}\", run: a }]"
SALTA="con la que se puede saltar"
for c in "steps.x.outputs.y == 'si'" "github.actor != 'x'" "github.event_name != 'pull_request'" "success() && github.event_name != 'pull_request'" \
  "failure()" "cancelled()" "false" "always() && false" "env.X != ''" "contains(github.event.pull_request.labels.*.name, 'x')" "steps.ya.outputs.paso != 'true'" "steps.ya.outputs.anotar == 'true'"; do
  con "Un paso con \`if: $c\`: frena" "$SALTA" "steps: [{ run: a }, { name: Prueba, if: \"\${{ $c }}\", run: a }]"
done
con "Un paso con \`if: false\` sin llaves: frena" "$SALTA" "steps: [{ if: false, run: a }]"
con "Un paso con \`if\` vacío: frena" "$SALTA" "steps: [{ if: '', run: a }]"
con "Las variables de nuestros guiones: pasa" "" "steps: [{ run: a, env: { PGURL: x, PARTE: x } }]"
con "\`env\` que sale de una expresión: frena" "una expresión" "steps: [{ run: a, env: '\${{ fromJSON(github.event.x) }}' }]"
con "Una acción de otros que se salta: frena" "$SALTA" "steps: [{ uses: denoland/setup-deno@v2, if: failure() }]"
con "Guardar archivos puede saltarse: pasa" "" "steps: [{ run: a }, { uses: actions/upload-artifact@v4, if: failure() }]"
con "Un paso de NO_REVISAN, en otro trabajo: frena" "$SALTA" "steps: [{ name: Registro de Supabase local si falló, if: failure(), run: a }]"
con "Un paso decide el salto sin la acción que lo decide: frena" "$SALTA" "steps: [{ id: ya, run: 'echo paso=true >> x' }, { if: \"\${{ steps.ya.outputs.paso != 'true' }}\", run: a }]"
con "continue-on-error con una expresión: frena" "continue-on-error" "steps: [{ run: a, continue-on-error: '\${{ true }}' }]"
con "Una tubería sin pipefail: frena" "usa una tubería" "steps: [{ run: 'prueba | tee registro' }]"
con "Una tubería con \`shell: sh\`: frena" "usa una tubería" "steps: [{ shell: sh, run: 'prueba | tee registro' }]"
con "Una tubería entre dos apóstrofos: frena" "usa una tubería" "steps: [{ run: \"echo it's; prueba | tee registro; echo it's\" }]"
con "Una tubería con \`shell: bash\`: pasa" "" "steps: [{ shell: bash, run: 'prueba | tee registro' }]"
con "Una tubería con pipefail en la orden y sin \`shell: bash\`: frena" "usa una tubería" 'steps: [{ run: "# nota\nset -euo pipefail\nprueba | tee registro" }]'
con "El trabajo entero con \`shell: bash\`: pasa" "" "defaults: { run: { shell: bash } }, steps: [{ run: 'prueba | tee registro' }]"
con "Un \`||\` no es una tubería: pasa" "" "steps: [{ run: \"a || { echo no; exit 1; }\" }]"
for v in BASH_ENV SHELLOPTS PATH NODE_OPTIONS PYTEST_ADDOPTS CUALQUIERA; do
  con "El paso pone $v: frena" "$v" "steps: [{ run: a, env: { $v: x } }]"
  con "El trabajo pone $v: frena" "$v" "env: { $v: x }, steps: [{ run: a }]"
  DEFECTO="env: { $v: x }" con "El flujo pone $v: frena" "$v" "steps: [{ run: a }]"
done
con "Corre en un contenedor: frena" "container" "container: otra, steps: [{ run: a }]"
EN="runs-on: windows-latest" con "Corre en otra máquina: frena" "no corre en" "steps: [{ run: a }]"
con "Un paso con una clave nueva de GitHub: frena" "no se conoce" "steps: [{ run: a, background: true }]"
con "Un trabajo sin pasos: frena" "no tiene pasos" "steps: []"
M="name: '\${{ matrix.n }}', steps: [{ run: a }]"
con "Matriz con valores escritos: pasa" "" "strategy: { matrix: { n: [uno] } }, $M"
con "Matriz con \`exclude\`: frena" "la matriz" "strategy: { matrix: { n: [uno, tres], exclude: [{ n: tres }] } }, $M"
con "Matriz con \`include\`: frena" "solo lo calcula GitHub" "strategy: { matrix: { n: [uno], include: [{ n: uno, z: 1 }] } }, $M"
con "Matriz que sale de una expresión: frena" "la matriz" "strategy: { matrix: '\${{ fromJSON(needs.x.outputs.y) }}' }, name: uno, steps: [{ run: a }]"
con "Dos combinaciones con el mismo nombre: frena" "lo producen varios" "strategy: { matrix: { n: [1, 2] } }, name: uno, steps: [{ run: a }]"
con "Matriz sin \`name\`: el chequeo sale con otro nombre: frena" "ningún trabajo" "strategy: { matrix: { n: [1] } }, steps: [{ run: a }]"
con "El nombre lo calcula GitHub: frena" "solo lo calcula GitHub" "name: \"\${{ 'uno' }}\", steps: [{ run: a }]"
con "Otro trabajo podría salir con el mismo nombre: frena" "solo lo calcula GitHub" "steps: [{ run: a }] }
  tres: { runs-on: ubuntu-latest, name: 'un\${{ github.x }}', steps: [{ run: a }]"
con "Otro trabajo con un nombre calculado que no se puede parecer: pasa" "" "steps: [{ run: a }] }
  tres: { runs-on: ubuntu-latest, name: 'guion \${{ github.x }}', steps: [{ run: a }]"
# Qué acciones y con qué.
con "Una acción propia escrita con su nombre completo: frena" "no está en ACCIONES" "steps: [{ uses: soud26/saas-dag-app/.github/actions/buena@app-login }]"
for u in ./.github/actions/buena/ ./.github/actions/../otra ./otra/buena '.github/actions/buena' 'docker://otra' 'otra/accion@v1' 'actions/checkout@otra-rama'; do
  con "\`uses: $u\`: frena" "no está en ACCIONES" "steps: [{ uses: '$u' }]"
done
con "checkout del PR: pasa" "" "steps: [{ uses: actions/checkout@v4, with: { fetch-depth: 0 } }, { run: a }]"
for w in 'ref: app-login' 'repository: otro/repo' 'path: otra' 'sparse-checkout: ci'; do
  con "checkout con \`$w\`: frena" "no está en ACCIONES" "steps: [{ uses: actions/checkout@v4, with: { $w } }]"
done
con "\`with\` que sale de una expresión: frena" "no está en ACCIONES" "steps: [{ uses: actions/checkout@v4, with: '\${{ fromJSON(github.event.x) }}' }]"
# NO_REVISAN perdona a un paso, una vez y solo lo suyo. Es el trabajo matriz-local en pequeño, con el nombre de la lista.
R="name: Registro de Supabase local si falló"
no_revisa() { FLUJO=matriz-local.yml caso "$1" "$([ -n "$2" ] && echo 1 || echo 0)" "${2:-OK}" <<< "on: pull_request
jobs:
  matriz-local: { runs-on: ubuntu-latest, name: uno, steps: [{ run: a }, $3] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: a }] }"; }
no_revisa "Un paso de NO_REVISAN, tal cual: pasa" "" "{ $R, if: failure(), run: a }"
no_revisa "Otro paso con el mismo nombre de NO_REVISAN: frena" "solo puede haber uno" "{ $R, if: failure(), run: a }, { $R, if: failure(), run: a }"
no_revisa "Un paso de NO_REVISAN con otra condición: frena" "$SALTA" "{ $R, if: false, run: a }"
no_revisa "Un paso de NO_REVISAN con continue-on-error de más: frena" "continue-on-error" "{ $R, if: failure(), continue-on-error: true, run: a }"
# Lo mismo dentro de una acción del repositorio.
accion() { mkdir -p "$T/raiz/.github/actions/$1"; cat > "$T/raiz/.github/actions/$1/action.yml"; }
accion buena <<< 'runs: { using: composite, steps: [{ shell: bash, run: "a | b" }, { if: "${{ steps.c.outputs.cache-hit }}", uses: actions/cache/save@v4 }] }'
accion salta <<< "runs: { using: composite, steps: [{ shell: bash, if: \"\${{ inputs.x == 'si' }}\", run: a }] }"
accion traga <<< 'runs: { using: composite, steps: [{ shell: bash, run: a, continue-on-error: true }] }'
accion anida <<< 'runs: { using: composite, steps: [{ uses: ./.github/actions/salta }] }'
accion node <<< 'runs: { using: node24, main: x.js }'
con "Acción del repositorio que prueba todo: pasa" "" "steps: [{ uses: ./.github/actions/buena }]"
con "Acción que se salta un paso: frena" "$SALTA" "steps: [{ uses: ./.github/actions/salta }]"
con "Acción que se traga una falla: frena" "continue-on-error" "steps: [{ uses: ./.github/actions/traga }]"
con "Acción que llama a otra que se salta un paso: frena" "$SALTA" "steps: [{ uses: ./.github/actions/anida }]"
con "Acción que no es una lista de pasos: frena" "no se puede leer" "steps: [{ uses: ./.github/actions/node }]"
con "Acción que no existe: frena" "no se puede leer" "steps: [{ uses: ./.github/actions/no-existe }]"
caso "El trabajo del que depende se salta un paso: frena" 1 "$SALTA" <<'YML'
on: pull_request
jobs:
  previo: { runs-on: ubuntu-latest, steps: [{ if: "${{ github.actor == 'x' }}", run: "true" }] }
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
# El mismo nombre, producido por otro disparador que GitHub también cuenta para el PR.
for d in "merge_group:" "issue_comment:" "push:" "push: { branches: [app-login, 'claude/**'] }" "push: { branches: [main], tags: ['*'] }" "pull_request_target:" "pull_request_review:" "deployment:"; do
  caso "También corre con \`$d\`: frena" 1 "también lo produce" <<< "on: { pull_request: , $d }
jobs:
  uno: { runs-on: ubuntu-latest, steps: [{ run: a }] }
  dos: { runs-on: ubuntu-latest, steps: [{ run: a }] }"
done
# El salto por «ya pasó con este mismo código» (.github/actions/ya-paso): una sola forma. Cada caso cambia UNA cosa del bueno.
# Es el trabajo `local` de simulacro-local.yml en pequeño: solo los de PUEDEN_SALTAR pueden saltar.
FLUJO=simulacro-local.yml
SALTO='on: pull_request
jobs:
  local:
    runs-on: ubuntu-latest
    strategy: { matrix: { jwt: [uno] } }
    name: ${{ matrix.jwt }}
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
      - name: Registro de Supabase local si falló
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
REGISTRO='      - name: Registro de Supabase local si falló
        if: failure()'
caso "Se salta lo que ya pasó, bien escrito: pasa" 0 "OK" <<< "$SALTO"
salto "La prueba se salta al revés: frena" "tiene que llevar" "paso != 'true'" "paso == 'true'"
salto "La prueba con otra condición: frena" "tiene que llevar" "$SI_YA" "if: \${{ github.actor == 'x' }}"
salto "Un paso antes de anotar sin condición: frena" "tiene que llevar" "$SI_YA
        run" "run"
salto "La matriz tiene otro eje que no entra en el nombre: frena" "cada valor de la matriz" 'jwt: [uno]' 'jwt: [uno], z: [1, 11]'
salto "Anota con otro nombre: frena" "con el nombre" 'local-${{ matrix.jwt }}' 'build'
salto "Anota aunque algo falle: frena" "una sola vez" "if: \${{ steps.ya.outputs.anotar == 'true' }}" "if: \${{ always() && steps.ya.outputs.anotar == 'true' }}"
salto "Anota con otra llave: frena" "una sola vez" 'key: "${{ steps.ya.outputs.llave }}"' 'key: "fija"'
salto "Nunca anota: frena" "una sola vez" "uses: actions/cache/save@v4" "uses: actions/otra@v4"
for c in "$SI_YA" "if: \${{ always() && steps.ya.outputs.paso != 'true' }}" "if: always()" "if: \${{ !cancelled() }}" "name: Otra prueba"; do
  salto "Una prueba después de anotar ($c): frena" "después de anotar" "$REGISTRO" "      - name: Prueba
        ${c/name: Otra prueba/timeout-minutes: 5}"
done
salto "Una prueba que solo corre si otra falló, antes de anotar: frena" "$SALTA" "$SI_YA" "if: failure()"
salto "Una prueba que solo corre fuera de un PR, antes de anotar: frena" "$SALTA" "$SI_YA" "if: \${{ github.event_name != 'pull_request' }}"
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
