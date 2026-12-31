#!/usr/bin/env bash
# Horario de las pruebas nocturnas del STAGING. La ventana, la lista y sus minutos se deciden solo aquí.
# Por qué: el horario de GitHub llega horas tarde (del 22 al 25 dic, unas 7 h y media): lo programado para la 1 a.m. corría a
# las 8:30 a.m. y dejaba el staging sin contestar justo cuando Isaac lo mira. El horario de GitHub no se puede creer, así que
# `noche.yml` despierta cada hora y la hora se mira en el reloj: con cualquier atraso, varios despertares caen de noche.
# Uso: noche.sh lanzar        lanza lo que falte esta noche y quepa; de día revisa, una vez, qué no corrió anoche
#      noche.sh avisar "…"    sale en rojo con los flujos que no corrieron; vacío = corrieron todos
#      noche.sh cabe FLUJO    sale con 0 si FLUJO alcanza a terminar antes de que cierre la ventana
# Necesita para lanzar: GH_TOKEN (actions: write), GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_REF_NAME, GITHUB_OUTPUT. AHORA = segundos (pruebas).
set -euo pipefail
ABRE=23; CIERRA=5   # hora de Guatemala (UTC-6 todo el año)
# flujo y minutos que puede ocupar el staging, desde su turno hasta apagar los relojes. En orden de importancia.
# Son la suma de los topes de sus pasos: si se sube uno, se sube aquí.
PRUEBAS="simulacro:70 maestro-guarda:85 matriz-roles:35"
# Solo a mano: usan la misma ventana, pero no se lanzan solas ni se echan de menos en la mañana.
A_MANO="medida-cuaderno:60"
# Recorridos de fallas ya corregidas: una vez al día, de noche, para no quitarles máquina a los PR (GitHub corre 20 trabajos a
# la vez). Si pasan dos noches sin lanzarse (GitHub no despertó), se lanzan a la hora que sea: no se pierden callados.
# Traen su propia base, así que no hacen fila ni tienen minutos.
DIARIAS="auditoria-local auditoria-emulador"
NACIO=$(date -u -d 2026-12-26T05:00:00Z +%s)   # primera noche con este horario: las anteriores no se revisan
REVISION="Revisión de la mañana"               # nombre del paso de noche.yml que da la noche por revisada

ahora() { echo "${FIJA:-$(date -u +%s)}"; }
FIJA="${AHORA:-}"
AHORA=$(ahora)
LARGO=$(( (CIERRA - ABRE + 24) % 24 * 60 ))
VA=$(( (AHORA / 60 + (24 - 6 - ABRE + 24) * 60) % 1440 ))   # minutos desde que abrió la última ventana
ABRIO=$(( AHORA - AHORA % 60 - VA * 60 ))
CERRO=$(( ABRIO + LARGO * 60 ))
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
hora() { date -u -d "@$(( $1 - 6 * 3600 ))" +%H:%M; }
minutos() {
  local p; for p in $PRUEBAS $A_MANO; do [ "${p%%:*}" != "$1" ] || { echo "${p##*:}"; return; }; done
  echo "::error::$1 no está en la lista de ci/noche.sh" >&2; return 1
}
# Las preguntas a GitHub. Sin respuesta no hay "todo bien": quien pregunta guarda la respuesta en una variable, y si falló el
# guion termina en error (dentro de un `[ ]` la falla quedaría vacía y pasaría por buena).
corridas() { # flujo, desde, hasta: ids de las corridas de esta rama creadas en ese rato, sin contar las canceladas ni esta
  local r
  r=$(gh api -X GET "repos/${GITHUB_REPOSITORY}/actions/workflows/$1.yml/runs" -f per_page=100 -f branch="$GITHUB_REF_NAME" \
    -f created="$(iso "$2")..$(iso "$3")" \
    --jq ".workflow_runs[] | select(.conclusion != \"cancelled\" and .id != ${GITHUB_RUN_ID}) | .id") || return 1
  # Un 5xx puede devolver un JSON de error en vez de números.
  [ -z "$r" ] || ! grep -qvE '^[0-9]+$' <<< "$r" || return 1
  echo "$r"
}
reviso() { # id de un despertar de hoy: "si" si llegó a revisar la noche (uno que no pudo preguntar no cuenta)
  gh api "repos/${GITHUB_REPOSITORY}/actions/runs/$1/jobs" \
    --jq "if any(.jobs[].steps[]; .name == \"$REVISION\" and (.conclusion == \"success\" or .conclusion == \"failure\")) then \"si\" else \"no\" end"
}
lanzar_flujo() { # flujo, desde cuándo buscar la corrida, y lo que se le pasa al flujo
  local vista="" f="$1" desde="$2"; shift 2
  gh api -X POST "repos/${GITHUB_REPOSITORY}/actions/workflows/$f.yml/dispatches" -f ref="$GITHUB_REF_NAME" "$@"
  # GitHub tarda unos segundos en listarla. Se espera a verla: así consta que nació y el siguiente despertar no la repite.
  for _ in $(seq 1 12); do
    vista=$(corridas "$f" "$desde" $(( $(ahora) + 60 ))) || vista=""
    [ -z "$vista" ] || break
    sleep 10
  done
  [ -n "$vista" ] || { echo "::error::$f se pidió pero GitHub no muestra la corrida."; exit 1; }
  echo "::notice::$f: lanzada a las $(hora "$AHORA") de Guatemala."
}
sin_respuesta() { echo "::error::GitHub no respondió: no se sabe si las pruebas corrieron. El próximo despertar lo intenta otra vez."; exit 1; }
ultima_diaria() { # cómo terminó la última corrida diaria de este flujo en esta rama ("" = no hay)
  gh api -X GET "repos/${GITHUB_REPOSITORY}/actions/workflows/$1.yml/runs" -f per_page=50 -f branch="$GITHUB_REF_NAME" -f status=completed \
    --jq '[.workflow_runs[] | select(.conclusion != "cancelled" and (.display_title // "" | endswith("(diaria)")))][0].conclusion // ""'
}
# Los recorridos diarios (base propia: no estorban al staging). Al lanzar la de hoy se mira la anterior: si salió en rojo se
# avisa, una vez al día.
diarias() { # desde cuándo una corrida cuenta como ya lanzada
  local f hay antes rojas=""
  for f in $DIARIAS; do
    hay=$(corridas "$f" "$1" "$AHORA") || sin_respuesta
    if [ -n "$hay" ]; then echo "$f: no toca lanzarla."; continue; fi
    antes=$(ultima_diaria "$f") || sin_respuesta
    lanzar_flujo "$f" $(( AHORA - 60 )) -f "inputs[diaria]=true"
    [ -z "$antes" ] || [ "$antes" = success ] || rojas="$rojas $f"
  done
  echo "rojas=${rojas# }" >> "$GITHUB_OUTPUT"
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
      hay=$(corridas "$f" "$ABRIO" "$AHORA") || sin_respuesta
      if [ -n "$hay" ]; then echo "$f: ya se lanzó esta noche."; continue; fi
      # Se hacen fila entre ellas (ci/fila-e2e.sh): cada una cuenta los minutos de las que van delante.
      if [ $(( va + m )) -gt "$LARGO" ]; then echo "::warning::$f: ya no alcanza a terminar antes de las 0$CIERRA:00; no se lanza."; continue; fi
      lanzar_flujo "$f" "$ABRIO"
      va=$(( va + m + 5 ))   # 5 min para cambiar de turno
    done
    diarias $(( AHORA - 20 * 3600 ))
    exit 0
  fi
  # De día, solo si no se lanzó ni anoche ni anteanoche.
  diarias $(( ABRIO - 86400 ))
  echo "Son las $(hora "$AHORA") de Guatemala: de día no se lanzan pruebas del staging."
  [ "$ABRIO" -ge "$NACIO" ] || { echo "Anoche este horario todavía no existía."; exit 0; }
  hoy=$(corridas noche "$CERRO" "$AHORA") || sin_respuesta
  for id in $hoy; do
    r=$(reviso "$id") || sin_respuesta
    [ "$r" != si ] || { echo "Lo de anoche ya se revisó en otro despertar."; exit 0; }
  done
  faltan=""
  for p in $PRUEBAS; do
    f="${p%%:*}"
    hay=$(corridas "$f" "$ABRIO" "$CERRO") || sin_respuesta
    [ -n "$hay" ] || faltan="$faltan $f"
  done
  # Solo aquí consta que se pudo revisar todo: el paso "$REVISION" corre con esto y es el que sale en rojo si faltó algo.
  { echo "revisada=si"; echo "faltan=${faltan# }"; } >> "$GITHUB_OUTPUT" ;;
avisar)
  [ -n "${2:-}" ] || { echo "Anoche corrieron todas. Si pasaron o no lo dice cada corrida."; exit 0; }
  for f in $2; do echo "::error::$f NO corrió anoche en ${GITHUB_REF_NAME}: GitHub no despertó este horario a tiempo o ya no cabía."; done
  exit 1 ;;
*) echo "::error::Uso: noche.sh lanzar | avisar \"FLUJOS\" | cabe FLUJO"; exit 1 ;;
esac
