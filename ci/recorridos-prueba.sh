#!/usr/bin/env bash
# Prueba de ci/recorridos.txt, recorridos-temas.sh, recorridos-diarios.sh y del freno de recorridos-correr.sh.
set -u
AQUI="$(cd "$(dirname "$0")" && pwd)"; RAIZ="$AQUI/.."
cd "$RAIZ" || exit 1
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mal=0
dice() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FALLA: $1 -> [$2], se esperaba [$3]"; mal=1; fi; }

# Cada archivo está en la lista una vez, con grupo conocido y, si no corre en cada PR, con su motivo.
esperados="$({ ls auditoria/locales/*.js | xargs -n1 basename -s .js
  for f in auditoria/emulador/*.js; do n="$(basename "$f" .js)"; [ -f "auditoria/locales/$n.js" ] && n="$n.emulador"; echo "$n"; done; } | sort)"
dice "todos los recorridos están en la lista, una vez cada uno" "$(awk '!/^#/ && NF { print $3 }' ci/recorridos.txt | sort)" "$esperados"
dice "no hay grupos desconocidos" "$(awk '!/^#/ && NF && $1 !~ /^(turnos|cubrir|alertas|panico|diario|falla)$/' ci/recorridos.txt)" ""
dice "lo que no corre en cada PR dice por qué" "$(awk '!/^#/ && ($1 == "diario" || $1 == "falla") && NF < 4' ci/recorridos.txt)" ""
dice "los grupos de la lista son los del flujo" "$(awk '!/^#/ && NF && $1 != "diario" && $1 != "falla" { print $1 }' ci/recorridos.txt | uniq | paste -sd' ')" \
  "$(sed -nE 's/^ *grupo: \[(.*)\]/\1/p' .github/workflows/recorridos.yml | tr -d ,)"
dice "la diaria no lleva los marcados falla" "$( { bash ci/recorridos-diarios.sh locales; bash ci/recorridos-diarios.sh emulador; } | grep -cxE 'base-lenta-sin-fila|pr218-213-guarda-cambio-de-puesto')" 0
dice "la diaria lleva todos menos los marcados falla" "$( { bash ci/recorridos-diarios.sh locales; bash ci/recorridos-diarios.sh emulador; } | wc -l)" \
  "$(awk '!/^#/ && NF && $1 != "falla"' ci/recorridos.txt | wc -l)"

temas() { printf '%s\n' "$@" | bash ci/recorridos-temas.sh; }
T3="turnos alertas panico"
for f in lib/alerts/a.dart lib/errors/a.dart lib/push/a.dart lib/screens/x.dart lib/main.dart supabase/migrations/1.sql supabase/functions/send-push/index.ts \
  web/index.html assets/x.png e2e/candado-auditoria.js e2e/package.json auditoria/lib.js pubspec.yaml ci/supabase-local.sh ci/recorridos.txt \
  .github/workflows/recorridos.yml .github/workflows/build.yml e2e/en-vuelo.js e2e/simulacro.js ci/sin-direccion-ajena.sql \
  ci/noche.sh auditoria/emulador/x.js archivo-nuevo.txt; do dice "$f toca los tres" "$(temas "$f")" "$T3"; done
for f in docs/a.md CLAUDE.md test/a_test.dart supabase/tests/a.sql lib/condominio/a.dart android/app/src/test/A.kt; do dice "$f no toca ninguno" "$(temas "$f")" ""; done
dice "lib/panic es pánico" "$(temas lib/panic/panic.dart)" "panico"
dice "el código Android es pánico" "$(temas android/app/src/main/A.kt)" "panico"
dice "un guion toca su tema" "$(temas auditoria/locales/reloj-del-latido.js)" "alertas"
dice "varios archivos se suman" "$(temas lib/panic/panic.dart auditoria/locales/un-puesto-un-guarda.js)" "turnos panico"

# recorridos-correr.sh: un paso que falla detiene ESE recorrido y sigue con el siguiente, y sale en rojo.
mkdir -p "$T/r/ci" "$T/bin"; cp ci/recorridos-correr.sh "$T/r/ci/"
printf 'g  turnos  uno\ng  turnos  dos\n' > "$T/r/ci/recorridos.txt"
printf 'echo "base" >> %s/pasos; exit 1\n' "$T" > "$T/r/ci/supabase-local.sh"
printf 'echo "siembra" >> %s/pasos\n' "$T" > "$T/r/ci/sembrar-e2e-local.sh"
printf '#!/bin/sh\n' > "$T/bin/supabase"; printf '#!/bin/sh\n' > "$T/bin/python3"; chmod +x "$T/bin/"*
(cd "$T/r" && env -u GITHUB_EVENT_NAME -u GITHUB_STEP_SUMMARY PATH="$T/bin:$PATH" bash ci/recorridos-correr.sh g > "$T/sale" 2>&1); dice "sale en rojo" "$?" 1
dice "no sigue los pasos tras uno fallido, y prueba el segundo recorrido" "$(paste -sd' ' "$T/pasos")" "base base"
dice "nombra los dos" "$(grep -c 'Recorridos en rojo: uno dos' "$T/sale")" 1

# auditoria-lista.sh: al subir corre solo lo que la rama cambia contra app-login.
a="$T/a"; mkdir -p "$a/auditoria/locales" "$a/auditoria/emulador" "$a/ci"; cp ci/auditoria-lista.sh ci/recorridos-diarios.sh ci/recorridos.txt "$a/ci/"
g() { git -C "$a" -c user.email=a@b.c -c user.name=x -c commit.gpgsign=false "$@"; }
pon() { echo "$RANDOM$RANDOM" >> "$a/$1"; g add -A; g commit -qm x; }
g init -q; for f in auditoria/locales/uno auditoria/locales/dos auditoria/emulador/tel auditoria/lib; do echo a > "$a/$f.js"; done; g add -A; g commit -qm x
g branch base
lista() { (cd "$a" && BASE=base GITHUB_EVENT_NAME="${2:-push}" DIARIA=false bash ci/auditoria-lista.sh "$1"); }
rama() { g checkout -q -B r base; }
rama; pon otro.txt; dice "una rama que no toca guiones no corre ninguno" "$(lista locales) $(lista emulador)" "[] []"
g checkout -q base; pon auditoria/locales/dos.js; pon auditoria/lib.js; rama; g reset -q --hard HEAD~2; pon otro.txt; g merge -q --no-edit base
dice "lo que trae app-login al unirla no corre" "$(lista locales)" "[]"
rama; pon auditoria/locales/uno.js; pon otro.txt; dice "corre el guion que la rama cambia, aunque no sea del último envío" "$(lista locales)" '["uno"]'
dice "y en el teléfono nada" "$(lista emulador)" "[]"
rama; pon auditoria/lib.js; dice "una ayuda común corre todos los locales" "$(lista locales)" '["dos","uno"]'
dice "a mano, todos" "$(lista emulador workflow_dispatch)" '["tel"]'
for f in auditoria-local auditoria-emulador; do dice "$f pregunta la lista a auditoria-lista.sh" "$(grep -c 'ci/auditoria-lista.sh ' .github/workflows/$f.yml)" 1; done

[ "$mal" = 0 ] && echo "Recorridos: todos los casos como se esperaba."
exit "$mal"
