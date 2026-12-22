#!/usr/bin/env bash
# Fila única para las pruebas que golpean el STAGING o comparten la empresa de prueba (simulacro, maestro-guarda, rondas-zona,
# auditoria-staging, vigilante-prueba y matriz-roles; 2026-12-21: matriz-roles corría encima del simulacro y ahogó el staging).
# Las tres comparten la empresa "PRUEBA Claude (borrar)", al guarda e2eguarda y el reset que cierra todos los casos:
# si corren a la vez se pisan (p. ej. shifts_no_overlap). Con "concurrency" de GitHub solo cabe UNA corrida en espera
# y la otra se cancela; aquí cada corrida espera su turno por número de corrida (la más vieja pasa primero),
# sin límite de cola. Una corrida cancelada o terminada deja de bloquear.
# El orden es por la hora en que ARRANCÓ el intento (run_started_at), no por el número: un "re-run" conserva su número
# viejo y, ordenado por número, se colaba delante de una corrida que ya estaba probando (2026-12-18, PR 144 intento 3).
# Uso: GH_TOKEN=... GITHUB_REPOSITORY=... GITHUB_RUN_ID=... bash ci/fila-e2e.sh
set -uo pipefail
YO="${GITHUB_RUN_ID:?}"
NOMBRES='simulacro|maestro-guarda|rondas-zona|auditoria-staging|vigilante-prueba|matriz-roles'
MIO=""
for _ in 1 2 3 4 5; do
  MIO=$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${YO}" --jq .run_started_at 2>/dev/null) && [ -n "$MIO" ] && break
  sleep 10
done
# Sin respuesta de GitHub: se toma la hora actual (nunca se adelanta a una corrida que arrancó antes).
[ -n "$MIO" ] || MIO=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "Este intento arrancó ${MIO}"
for i in $(seq 1 170); do
  n=0
  for estado in queued in_progress waiting pending; do
    c=$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs?status=${estado}&per_page=100" \
        --jq "[.workflow_runs[] | select(.id != ${YO}) | select(.run_started_at < \"${MIO}\" or (.run_started_at == \"${MIO}\" and .id < ${YO})) | select(.name | test(\"^(${NOMBRES})\$\"))] | length" 2>/dev/null)
    # GitHub sin respuesta (5xx) devuelve un JSON de error, no un número: NO cuenta como fila libre (antes daba 0 y
    # se colaba; o rompía la suma y salía del bucle "tras 170 min"). Se cuenta como ocupada y se vuelve a mirar.
    [[ "$c" =~ ^[0-9]+$ ]] || { echo "GitHub no respondió la consulta de la fila (${estado}); la doy por ocupada."; c=1; }
    n=$((n + c))
  done
  if [ "$n" = "0" ]; then echo "Mi turno (corrida ${YO}) tras ${i} revisiones."; exit 0; fi
  echo "Hay ${n} prueba(s) de punta a punta más antiguas; espero 1 min (${i}/170)"; sleep 60
done
# Antes seguía de todos modos: corría encima de otra prueba y, desde 2026-12-22, le apagaría los relojes a mitad.
echo "::error::Pasaron 170 min en la fila y no llegó el turno. No se corre: pisaría a la prueba que está en marcha."
exit 1
