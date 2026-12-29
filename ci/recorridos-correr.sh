#!/usr/bin/env bash
# Corre en fila los recorridos de un grupo de ci/recorridos.txt, cada uno con una base local nueva y la misma web compilada.
# Uso (solo en el CI): ci/recorridos-correr.sh <grupo>. Sale en rojo si alguno falla; los demás corren igual.
# En un pull request, si el cambio no toca el tema del grupo sale en verde y dice que NO SE PROBÓ. La decisión vive aquí y no
# en condiciones `if` del flujo, para que ci/barrera/obligatorios.py pueda exigir estos chequeos.
set -uo pipefail
grupo="${1:?falta el grupo}"
lista="${RECORRIDOS_LISTA:-ci/recorridos.txt}"
guiones="$(awk -v g="$grupo" '!/^#/ && $1 == g { print $3 }' "$lista")"
tema="$(awk -v g="$grupo" '!/^#/ && $1 == g { print $2; exit }' "$lista")"
[ -n "$guiones" ] && [ -n "$tema" ] || { echo "::error::El grupo '$grupo' no tiene recorridos"; exit 1; }
if [ "${GITHUB_EVENT_NAME:-}" = pull_request ]; then
  # El código ya es "lo que quedaría al fusionar": el primer padre es app-login.
  temas="$(git diff --name-only --no-renames HEAD^1 HEAD | bash ci/recorridos-temas.sh)" || { echo "::error::No se pudo saber qué toca el cambio"; exit 1; }
  case " $temas " in
    *" $tema "*) ;;
    *) echo "::notice::NO SE PROBÓ: el cambio no toca $tema."; echo "**NO SE PROBÓ $grupo:** el cambio no toca $tema." >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; exit 0 ;;
  esac
fi
export NODE_PATH="$PWD/e2e/node_modules" AUD_MODO=simular
malos=(); rm -f /tmp/compilada
python3 -m http.server 8080 --directory "$PWD/build/web" > /tmp/web.log 2>&1 &
web=$!; trap 'kill $web 2>/dev/null' EXIT

uno() ( # en un subproceso con set -e: un paso que falla termina este recorrido, no los demás
  set -euo pipefail
  supabase stop --no-backup >/dev/null 2>&1 || true
  rm -f supabase/config.toml
  bash ci/supabase-local.sh
  . /tmp/sb.env
  echo "::add-mask::$ANON_KEY"; echo "::add-mask::$SERVICE_ROLE_KEY"
  export E2E_API_URL="$API_URL" E2E_SUPABASE_URL="$API_URL" E2E_SUPABASE_KEY="$ANON_KEY" E2E_SERVICE_KEY="$SERVICE_ROLE_KEY" E2E_DB_URL="$DB_URL"
  E2E_PASSWORD="$(openssl rand -hex 12)"; export E2E_PASSWORD; echo "::add-mask::$E2E_PASSWORD"
  if [ ! -f /tmp/compilada ]; then
    flutter build web --release --pwa-strategy=none --dart-define=SUPABASE_URL="$API_URL" --dart-define=SUPABASE_KEY="$ANON_KEY"
    echo "$API_URL $ANON_KEY" > /tmp/compilada
  fi
  # La web quedó compilada con la dirección y la llave de la primera base: las siguientes tienen que ser iguales.
  [ "$(cat /tmp/compilada)" = "$API_URL $ANON_KEY" ] || { echo "::error::La base nueva cambió de dirección o llave"; exit 1; }
  bash ci/sembrar-e2e-local.sh
  GITHUB_ENV=/tmp/cuentas.env; : > "$GITHUB_ENV"; export GITHUB_ENV
  bash ci/sembrar-auditoria-local.sh
  AUD_CUENTAS="$(sed -n 's/^AUD_CUENTAS=//p' "$GITHUB_ENV")"; export AUD_CUENTAS
  export E2E_OUT="$PWD/auditoria/salida/$1/capturas"; mkdir -p "$E2E_OUT"
  timeout 45m node auditoria/correr.js "auditoria/locales/$1.js" 2>&1 | sed -E 's/eyJ[A-Za-z0-9_.-]+/[OCULTO]/g'
)

for g in $guiones; do
  echo "::group::$g"
  # Sin `||` ni `if`: dentro de ellos bash ignora el `set -e` del subproceso y un paso fallido no lo detendría.
  uno "$g"; [ $? = 0 ] || malos+=("$g")
  # El informe lo deja el guion un nivel arriba de sus capturas.
  cat "auditoria/salida/$g/informe-auditoria.md" >> "${GITHUB_STEP_SUMMARY:-/dev/null}" 2>/dev/null || true
  echo "::endgroup::"
done
if [ "${#malos[@]}" != 0 ]; then echo "::error::Recorridos en rojo: ${malos[*]}"; exit 1; fi
echo "Recorridos en verde: $(echo $guiones)"
