#!/usr/bin/env bash
# Prueba de ci/fila-e2e.sh con un `gh` y un `sleep` de mentira. FOTOS = lo que hay delante en cada revisión, separado por
# comas (la última se repite): 0 = nadie, un número = esa corrida, error = GitHub devuelve un JSON de error.
set -u
AQUI="$(cd "$(dirname "$0")" && pwd)"
FALSO="$(mktemp -d)"; trap 'rm -rf "$FALSO"' EXIT
cat > "$FALSO/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in *run_started_at) echo 2026-01-01T00:00:00Z; exit ;; esac
IFS=, read -ra F <<< "$FOTOS"
i=$(cat "$DIR/revision"); [ "$i" -lt "${#F[@]}" ] || i=$((${#F[@]} - 1))
case "${F[$i]}" in 0) ;; error) echo '{"message":"Server Error"}'; exit "${SALE:-1}" ;; *) echo "${F[$i]}" ;; esac
GH
printf '#!/bin/sh\necho $(( $(cat "$DIR/revision") + 1 )) > "$DIR/revision"\n' > "$FALSO/sleep"
chmod +x "$FALSO/gh" "$FALSO/sleep"
fallas=0
prueba() { # nombre, FOTOS, revisión en que debe pasar ("no" = termina en error), código de salida de gh ante un error
  echo 0 > "$FALSO/revision"
  local sale hubo
  sale=$(FOTOS="$2" SALE="${4:-1}" DIR="$FALSO" PATH="$FALSO:$PATH" GITHUB_REPOSITORY=x/y GITHUB_RUN_ID=9 bash "$AQUI/fila-e2e.sh" 2>&1) \
    && hubo=$(sed -nE 's/^Mi turno .* tras ([0-9]+) revisiones\.$/\1/p' <<< "$sale") || hubo=no
  if [ "$hubo" = "$3" ]; then echo "ok: $1"; else echo "FALLA: $1 -> [$hubo], se esperaba [$3]"; fallas=1; fi
}
prueba "sin nadie delante pasa, tras confirmarlo" "0" 2
prueba "la otra corrida aparece tarde en la lista: no se cuela" "0,5,5,0" 5
prueba "espera a que termine la de delante" "5,5,0" 4
prueba "GitHub caído cuenta como ocupada" "error,0,error,0" 5
prueba "un JSON de error con salida 0 también" "error,0" 3 0
prueba "si nunca le toca, termina en error" "5" no
exit $fallas
