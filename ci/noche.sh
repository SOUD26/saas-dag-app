#!/usr/bin/env bash
# Horario de las pruebas nocturnas del STAGING. La ventana, la lista y sus minutos se deciden solo aquí.
# Por qué: el horario de GitHub llega horas tarde (del 22 al 25 dic, unas 7 h y media): lo programado para la 1 a.m. corría a
# las 8:30 a.m. y dejaba el staging sin contestar justo cuando Isaac lo mira. El horario de GitHub no se puede creer, así que
# `noche.yml` despierta cada hora y la hora se mira en el reloj: con cualquier atraso, varios despertares caen de noche.
# Uso: noche.sh lanzar        lanza lo que falte esta noche y quepa; de día avisa, una vez, qué no corrió anoche
#      noche.sh cabe FLUJO    sale con 0 si FLUJO alcanza a terminar antes de que cierre la ventana
# Necesita para lanzar: GH_TOKEN (actions: write), GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_REF_NAME. AHORA = segundos (pruebas).
set -euo pipefail
ABRE=23; CIERRA=5   # hora de Guatemala (UTC-6 todo el año)
# flujo y minutos que puede ocupar el staging, desde su turno hasta apagar los relojes. En orden de importancia.
PRUEBAS="simulacro:65 maestro-guarda:75 matriz-roles:35"

AHORA="${AHORA:-$(date -u +%s)}"
LARGO=$(( (CIERRA - ABRE + 24) % 24 * 60 ))
VA=$(( (AHORA / 60 + (24 - 6 - ABRE + 24) * 60) % 1440 ))   # minutos desde que abrió la última ventana
ABRIO=$(( AHORA - AHORA % 60 - VA * 60 ))
CERRO=$(( ABRIO + LARGO * 60 ))
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
hora() { date -u -d "@$(( $1 - 6 * 3600 ))" +%H:%M; }
minutos() {
  local p; for p in $PRUEBAS; do [ "${p%%:*}" != "$1" ] || { echo "${p##*:}"; return; }; done
  echo "::error::$1 no está en la lista de ci/noche.sh" >&2; return 1
}
corridas() { # flujo, desde, hasta: corridas creadas en ese rato, sin contar las canceladas ni esta
  gh api -X GET "repos/${GITHUB_REPOSITORY}/actions/workflows/$1.yml/runs" -f per_page=100 -f created="$(iso "$2")..$(iso "$3")" \
    --jq "[.workflow_runs[] | select(.conclusion != \"cancelled\" and .id != ${GITHUB_RUN_ID})] | length"
}

case "${1:-}" in
cabe)
  m=$(minutos "${2:?falta el flujo}")
  [ $(( VA + m )) -le "$LARGO" ] && exit 0
  echo "::error::NO SE PROBÓ NADA. Son las $(hora "$AHORA") de Guatemala y $2 puede ocupar el staging $m min: solo corre entre las $ABRE:00 y las 0$CIERRA:00. Para correrlo ya, a mano: marcar \"a_cualquier_hora\"."
  exit 1 ;;
lanzar)
  if [ "$VA" -lt "$LARGO" ]; then
    va=$VA
    for p in $PRUEBAS; do
      f="${p%%:*}"; m="${p##*:}"
      n=$(corridas "$f" "$ABRIO" "$AHORA")
      if [ "$n" != 0 ]; then echo "$f: ya se lanzó esta noche."; continue; fi
      # Se hacen fila entre ellas (ci/fila-e2e.sh): cada una cuenta los minutos de las que van delante.
      if [ $(( va + m )) -gt "$LARGO" ]; then echo "::warning::$f: ya no alcanza a terminar antes de las 0$CIERRA:00; no se lanza."; continue; fi
      gh api -X POST "repos/${GITHUB_REPOSITORY}/actions/workflows/$f.yml/dispatches" -f ref="$GITHUB_REF_NAME"
      echo "::notice::$f: lanzada a las $(hora "$AHORA") de Guatemala."
      va=$(( va + m + 5 ))   # 5 min para cambiar de turno
    done
    exit 0
  fi
  echo "Son las $(hora "$AHORA") de Guatemala: de día no se lanza nada."
  [ "$(corridas noche "$CERRO" "$AHORA")" = 0 ] || { echo "Lo de anoche ya se revisó en otro despertar."; exit 0; }
  [ "$(corridas noche $(( ABRIO - 86400 )) "$CERRO")" != 0 ] || { echo "Anoche este horario todavía no existía."; exit 0; }
  mal=0
  for p in $PRUEBAS; do
    f="${p%%:*}"
    [ "$(corridas "$f" "$ABRIO" "$CERRO")" != 0 ] || { echo "::error::$f NO corrió anoche: GitHub no despertó este horario a tiempo o ya no cabía."; mal=1; }
  done
  exit $mal ;;
*) echo "::error::Uso: noche.sh lanzar | cabe FLUJO"; exit 1 ;;
esac
