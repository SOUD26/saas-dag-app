#!/usr/bin/env bash
# Corre un guion de auditoria/emulador/ con el emulador ya encendido (lo llama el flujo auditoria-emulador).
set -uo pipefail
mkdir -p auditoria/salida/capturas
node auditoria/correr.js "$1" 2>&1 | sed -E 's/eyJ[A-Za-z0-9_.-]+/[OCULTO]/g'
salida=${PIPESTATUS[0]}
timeout 20 adb logcat -b radio -d > auditoria/salida/radio.txt 2>/dev/null || true
exit "$salida"
