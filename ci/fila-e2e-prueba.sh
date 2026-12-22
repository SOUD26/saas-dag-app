#!/usr/bin/env bash
# Prueba de ci/fila-e2e.sh con un `gh` y un `sleep` de mentira: sin nadie delante pasa; si la fila nunca se libera, termina en error.
set -u
AQUI="$(cd "$(dirname "$0")" && pwd)"
FALSO="$(mktemp -d)"; trap 'rm -rf "$FALSO"' EXIT
printf '#!/bin/sh\ncase "$*" in *run_started_at) echo 2026-01-01T00:00:00Z ;; *) echo "$DELANTE" ;; esac\n' > "$FALSO/gh"
printf '#!/bin/sh\nexit 0\n' > "$FALSO/sleep"
chmod +x "$FALSO/gh" "$FALSO/sleep"
fila() { DELANTE="$1" PATH="$FALSO:$PATH" GITHUB_REPOSITORY=x/y GITHUB_RUN_ID=1 bash "$AQUI/fila-e2e.sh" >/dev/null 2>&1; }
fallas=0
fila 0 && echo "ok: sin nadie delante, pasa" || { echo "FALLA: sin nadie delante debía pasar"; fallas=1; }
fila 1 && { echo "FALLA: se coló sin que le tocara"; fallas=1; } || echo "ok: si no le toca, termina en error y no se cuela"
exit $fallas
