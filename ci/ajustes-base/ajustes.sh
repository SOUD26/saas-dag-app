#!/usr/bin/env bash
# Ajustes de memoria de la base (Isaac, 2026-12-30): cuánta memoria aparta Postgres (shared_buffers) y cuántas conexiones abre la
# API de la app (db_pool). ÚNICO lugar que los cambia; los valores, en ci/ajustes-base/valores.json. Una base que no está en ese
# archivo no se toca. Quitar un valor del archivo no lo devuelve. Volver atrás: shared_buffers en null (automático) y db_pool en 10, que
# es lo que Supabase abría solo; db_pool no acepta null por la API (contesta 400), y el automático solo vuelve vaciando el campo en el panel.
# Por qué: la máquina gratis tiene 434 MB, Postgres apartaba 224 para una base de 80 y la API abría 10 conexiones de unos 18 MB.
# AL SUBIR DE MÁQUINA: shared_buffers en null, quitar db_pool de aquí y vaciar "Pool size" en el panel (Data API). Un valor fijo manda sobre el automático y la máquina nueva quedaría desaprovechada.
# Uso: SUPABASE_ACCESS_TOKEN=... ajustes.sh staging|real ver|memoria|falta|aplicar|contesta
#   ver: lo que hay y lo pedido.  memoria: lo que dice la máquina.  aplicar: cambia solo lo distinto y comprueba. Reinicia la base si
#   cambia shared_buffers (segundos).  falta: qué haría aplicar: "nada", "sin reinicio" o "reinicia".
#   contesta: espera hasta 5 min a que la base responda por la API de la app (CLAVE = la clave pública de la app).
# Prueba: ci/ajustes-base/ajustes_prueba.sh.
set -euo pipefail
shopt -s inherit_errexit # si Supabase no contesta, también frena dentro de $(...)
CUAL="${1:-}"; QUE="${2:-}"
USO="Uso: ajustes.sh staging|real ver|memoria|falta|aplicar|contesta"
case "$CUAL" in staging) REF=vculwfdymwjfekrhwiwj ;; real) REF=tkjgavqmiyinhnvvckvo ;; *) echo "::error::$USO"; exit 1 ;; esac
[ "$QUE" = contesta ] || [ -n "${SUPABASE_ACCESS_TOKEN:-}" ] || { echo "::error::Falta SUPABASE_ACCESS_TOKEN de $CUAL"; exit 1; }
VALORES="${VALORES:-$(cd "$(dirname "$0")" && pwd)/valores.json}"
API="https://api.supabase.com/v1/projects/$REF"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# Nunca imprime la respuesta entera: la de la API trae la clave de los permisos de entrada (jwt_secret).
pedir() { # pedir MÉTODO ruta [cuerpo] -> deja la respuesta en $TMP/r
  local codigo
  codigo=$(curl -sS -m 60 -o "$TMP/r" -w '%{http_code}' -X "$1" "$API/$2" -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" \
    -H 'Content-Type: application/json' ${3:+--data "$3"}) || codigo=000
  case "$codigo" in 2*) return 0 ;; esac
  echo "::error::Supabase contestó $codigo a $1 $2: $(jq -r '.message? // empty' "$TMP/r" 2>/dev/null | cut -c1-200)"; return 1
}
hay() { # hay CAMPO: el valor puesto a mano, o null si lo decide Supabase
  case "$1" in
    shared_buffers) pedir GET config/database/postgres; jq -c '.shared_buffers // null' "$TMP/r" ;;
    db_pool) pedir GET postgrest; jq -c '.db_pool // null' "$TMP/r" ;;
  esac
}

case "$QUE" in
  ver)
    for c in shared_buffers db_pool; do v=$(hay "$c"); echo "$CUAL $c: puesto a mano = $v, pedido = $(jq -c --arg b "$CUAL" --arg c "$c" 'if .[$b] | has($c)? then .[$b][$c] else "no se toca" end' "$VALORES")"; done ;;
  memoria)
    pedir GET analytics/metrics || exit 1
    awk -v b="$CUAL" '/^#/{next} {n=$1; sub(/\{.*/,"",n); v=$NF}
      n=="node_memory_MemTotal_bytes"{t=v} n=="node_memory_MemAvailable_bytes"{d=v} n=="node_memory_SwapTotal_bytes"{st=v} n=="node_memory_SwapFree_bytes"{sf=v}
      n=="node_vmstat_pswpin"{pi=v} n=="node_vmstat_pswpout"{po=v} n=="node_memory_Committed_AS_bytes"{c=v}
      END{ if(!t){print "::error::La máquina no dio su memoria"; exit 1}
        printf "%s memoria: total %d MB, disponible %d MB, prestada del disco %d MB, comprometida %d MB; paginas traidas %d, llevadas %d\n", b, t/1048576, d/1048576, (st-sf)/1048576, c/1048576, pi, po }' "$TMP/r" ;;
  contesta)
    # 42501 es Postgres diciendo "sin permiso" a quien entra sin cuenta: contestó la base, no solo la puerta de Supabase.
    for _ in $(seq 1 30); do
      codigo=$(curl -sS -m 10 -o "$TMP/r" -w '%{http_code}' "https://$REF.supabase.co/rest/v1/companies?select=id&limit=1" -H "apikey: ${CLAVE:?falta CLAVE}") || codigo=000
      if [ "$codigo" = 200 ] || grep -q '"42501"' "$TMP/r" 2>/dev/null; then echo "$CUAL: la base contesta"; exit 0; fi
      sleep "${PAUSA:-10}"
    done
    echo "::error::LA BASE $CUAL NO CONTESTA (último código: $codigo). Mirar el panel de Supabase y volver atrás: docs/ci-y-entorno.md, \"Memoria de la base\"."; exit 1 ;;
  falta)
    r=nada
    for c in db_pool shared_buffers; do
      jq -e --arg b "$CUAL" --arg c "$c" '.[$b] // {} | has($c)' "$VALORES" >/dev/null || continue
      quiero=$(jq -c --arg b "$CUAL" --arg c "$c" '.[$b][$c]' "$VALORES"); habia=$(hay "$c")
      [ "$quiero" = "$habia" ] || { [ "$c" = db_pool ] && r="sin reinicio" || r=reinicia; }
    done
    echo "$r" ;;
  aplicar)
    jq -e --arg b "$CUAL" '.[$b] == null or (.[$b] | type == "object" and (keys - ["shared_buffers","db_pool"] | length == 0)
        and ((has("db_pool") | not) or (.db_pool | type == "number" and . >= 4 and . <= 20))
        and ((has("shared_buffers") | not) or .shared_buffers == null or (.shared_buffers | type == "string" and test("^[0-9]+MB$") and (rtrimstr("MB") | tonumber) >= 96)))' "$VALORES" >/dev/null \
      || { echo "::error::valores.json: solo shared_buffers (desde 96MB, o null = automático) y db_pool (4 a 20; no acepta null)"; exit 1; }
    for c in db_pool shared_buffers; do # db_pool primero: con la base recién reiniciada, la API no alcanza a tomarlo y contesta 500
      if ! jq -e --arg b "$CUAL" --arg c "$c" '.[$b] // {} | has($c)' "$VALORES" >/dev/null; then echo "$CUAL $c: no está en valores.json, no se toca"; continue; fi
      quiero=$(jq -c --arg b "$CUAL" --arg c "$c" '.[$b][$c]' "$VALORES"); habia=$(hay "$c")
      if [ "$quiero" = "$habia" ]; then echo "$CUAL $c: ya está en $quiero"; continue; fi
      if [ "$c" = shared_buffers ]; then # el PUT reemplaza todo lo puesto a mano: se manda lo que ya había con este valor cambiado, o sin él
        pedir GET config/database/postgres
        pedir PUT config/database/postgres "$(jq -c --argjson v "$quiero" 'del(.shared_buffers) + (if $v == null then {} else {shared_buffers: $v} end) + {restart_database: true}' "$TMP/r")"
      else pedir PATCH postgrest "{\"db_pool\":$quiero}"; fi
      ahora=$(hay "$c")
      [ "$ahora" = "$quiero" ] || { echo "::error::$CUAL $c: se pidió $quiero y quedó $ahora"; exit 1; }
      echo "$CUAL $c: de $habia a $quiero"
    done ;;
  *) echo "::error::$USO"; exit 1 ;;
esac
