#!/usr/bin/env bash
# Fila única para las pruebas que golpean el STAGING o comparten la empresa de prueba (simulacro, maestro-guarda, rondas-zona,
# auditoria-staging, vigilante-prueba, medida-cuaderno y matriz-roles; 2026-12-21: matriz-roles corría encima del simulacro y ahogó el staging).
# Las tres comparten la empresa "PRUEBA Claude (borrar)", al guarda e2eguarda y el reset que cierra todos los casos:
# si corren a la vez se pisan (p. ej. shifts_no_overlap). Con "concurrency" de GitHub solo cabe UNA corrida en espera
# y la otra se cancela; aquí cada corrida espera su turno por número de corrida (la más vieja pasa primero),
# sin límite de cola. Una corrida cancelada o terminada deja de bloquear.
# El orden es por la hora en que ARRANCÓ el intento (run_started_at), no por el número: un "re-run" conserva su número
# viejo y, ordenado por número, se colaba delante de una corrida que ya estaba probando (2026-12-18, PR 144 intento 3).
# SOLO_DE_NOCHE = nombre del flujo: mientras espera y al tocarle el turno se mira si aún alcanza a terminar de noche
# (ci/noche.sh); si no, termina en error sin tocar el staging. Vacío = a cualquier hora.
# Uso: GH_TOKEN=... GITHUB_REPOSITORY=... GITHUB_RUN_ID=... bash ci/fila-e2e.sh
set -uo pipefail
YO="${GITHUB_RUN_ID:?}"
NOMBRES='ajustes-base|simulacro|maestro-guarda|rondas-zona|auditoria-staging|vigilante-prueba|matriz-roles|medida-cuaderno'
MIO=""
for _ in 1 2 3 4 5; do
  MIO=$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${YO}" --jq .run_started_at 2>/dev/null) && [ -n "$MIO" ] && break
  sleep 10
done
# Sin respuesta de GitHub: se toma la hora actual (nunca se adelanta a una corrida que arrancó antes).
[ -n "$MIO" ] || MIO=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "Este intento arrancó ${MIO}"
# Corridas de prueba sin terminar que van delante de esta: un id por línea. Falla si GitHub no contesta bien.
# Se mira la lista general y además por estado: la general es una sola foto (nadie se escapa al pasar de "en cola" a
# "corriendo" entre dos preguntas) y la de estado trae los "re-run" viejos, que en la general quedan muy atrás.
delante() {
  local filtro salida
  for filtro in "" "&status=queued" "&status=in_progress" "&status=waiting" "&status=pending"; do
    salida=$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs?per_page=100${filtro}" \
        --jq ".workflow_runs[] | select(.status != \"completed\") | select(.id != ${YO}) | select(.run_started_at < \"${MIO}\" or (.run_started_at == \"${MIO}\" and .id < ${YO})) | select(.name | test(\"^(${NOMBRES})\$\")) | select(.name != \"ajustes-base\" or .head_branch != \"app-login\") | .id" 2>/dev/null) || return 1
    # Un 5xx puede devolver un JSON de error en vez de números: no cuenta como fila libre.
    [ -z "$salida" ] || ! grep -qvE '^[0-9]+$' <<< "$salida" || return 1
    [ -z "$salida" ] || echo "$salida"
  done
}
# GitHub tarda unos segundos en listar una corrida recién nacida: dos que arrancaron en el mismo segundo no se vieron y
# corrieron a la vez (2026-12-22, PR 203). Por eso la fila tiene que verse libre dos veces seguidas, con 30 s en medio.
LIBRE=0
for i in $(seq 1 170); do
  [ -z "${SOLO_DE_NOCHE:-}" ] || bash "$(dirname "$0")/noche.sh" cabe "$SOLO_DE_NOCHE" || exit 1
  if ids=$(delante); then
    n=$(sort -u <<< "$ids" | grep -c . || true)
  else
    echo "GitHub no respondió la consulta de la fila; la doy por ocupada."; n=1
  fi
  if [ "$n" = "0" ]; then
    LIBRE=$((LIBRE + 1))
    if [ "$LIBRE" = "2" ]; then echo "Mi turno (corrida ${YO}) tras ${i} revisiones."; exit 0; fi
    echo "Fila libre; lo confirmo en 30 s."; sleep 30; continue
  fi
  LIBRE=0
  echo "Hay ${n} prueba(s) de punta a punta más antiguas; espero 1 min (${i}/170)"; sleep 60
done
# Antes seguía de todos modos: corría encima de otra prueba y, desde 2026-12-22, le apagaría los relojes a mitad.
echo "::error::Pasaron 170 min en la fila y no llegó el turno. No se corre: pisaría a la prueba que está en marcha."
exit 1
