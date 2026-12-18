#!/usr/bin/env bash
# Fila única para las pruebas de punta a punta (simulacro, maestro-guarda, rondas-zona).
# Las tres comparten la empresa "PRUEBA Claude (borrar)", al guarda e2eguarda y el reset que cierra todos los casos:
# si corren a la vez se pisan (p. ej. shifts_no_overlap). Con "concurrency" de GitHub solo cabe UNA corrida en espera
# y la otra se cancela; aquí cada corrida espera su turno por número de corrida (la más vieja pasa primero),
# sin límite de cola. Una corrida cancelada o terminada deja de bloquear.
# Uso: GH_TOKEN=... GITHUB_REPOSITORY=... GITHUB_RUN_ID=... bash ci/fila-e2e.sh
set -uo pipefail
YO="${GITHUB_RUN_ID:?}"
NOMBRES='simulacro|maestro-guarda|rondas-zona'
for i in $(seq 1 170); do
  n=0
  for estado in queued in_progress waiting pending; do
    c=$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs?status=${estado}&per_page=100" \
        --jq "[.workflow_runs[] | select(.id < ${YO}) | select(.name | test(\"^(${NOMBRES})\$\"))] | length" 2>/dev/null || echo 0)
    n=$((n + ${c:-0}))
  done
  if [ "$n" = "0" ]; then echo "Mi turno (corrida ${YO}) tras ${i} revisiones."; exit 0; fi
  echo "Hay ${n} prueba(s) de punta a punta más antiguas; espero 1 min (${i}/170)"; sleep 60
done
echo "::warning::Pasaron 170 min en la fila; sigo de todos modos."
