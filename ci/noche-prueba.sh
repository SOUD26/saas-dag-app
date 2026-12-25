#!/usr/bin/env bash
# Prueba de ci/noche.sh (y de su freno en la fila) con un `gh` de mentira que guarda las corridas en un archivo "flujo segundos".
set -u
AQUI="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cat > "$T/gh" <<'GH'
#!/usr/bin/env bash
[ -z "${CAIDO:-}" ] || exit 1
f=$(sed -nE 's#.*/workflows/([a-z-]+)\.yml/.*#\1#p' <<< "$*")
case "$*" in
  *dispatches*) echo "$f" >> "$T/lanzadas"; echo "$f $AHORA" >> "$T/corridas" ;;
  *created=*) r=$(sed -nE 's/.*created=([^ ]+) .*/\1/p' <<< "$*"); a=$(date -d "${r%..*}" +%s); b=$(date -d "${r#*..}" +%s)
    awk -v f="$f" -v a="$a" -v b="$b" '$1==f && $2>=a && $2<=b {n++} END {print n+0}' "$T/corridas" ;;
  *'--jq .run_started_at') echo 2026-01-01T00:00:00Z ;;
esac
GH
printf '#!/bin/sh\n' > "$T/sleep"; chmod +x "$T/gh" "$T/sleep"
export T GITHUB_REPOSITORY=x/y GITHUB_RUN_ID=9 GITHUB_REF_NAME=app-login PATH="$T:$PATH"
fallas=0
gt() { date -u -d "2026-12-$1 $2:00 UTC + 6 hours" +%s; }   # día y hora de Guatemala
dice() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FALLA: $1 -> [$2], se esperaba [$3]"; fallas=1; fi; }
limpio() { : > "$T/corridas"; : > "$T/lanzadas"; }
hubo() { echo "$1 $(gt "$2" "$3")" >> "$T/corridas"; }
despierta() { : > "$T/lanzadas"; AHORA=$(gt "$1" "$2") bash "$AQUI/noche.sh" lanzar > "$T/sale" 2>&1; echo "$? $(paste -sd' ' "$T/lanzadas")"; }
cabe() { AHORA=$(gt 26 "$2") bash "$AQUI/noche.sh" cabe "$1" > "$T/sale" 2>&1 && echo si || echo no; }

for h in 23:00 03:55; do dice "simulacro cabe a las $h" "$(cabe simulacro $h)" si; done
for h in 22:59 03:56 04:59 05:00 08:27 14:00; do dice "simulacro no cabe a las $h" "$(cabe simulacro $h)" no; done
dice "y lo dice claro" "$(grep -c 'NO SE PROBÓ NADA' "$T/sale")" 1
dice "un flujo que no está en la lista no pasa" "$(cabe otro 23:30)" no

limpio; dice "de noche lanza las tres, en orden" "$(despierta 25 23:23)" "0 simulacro maestro-guarda matriz-roles"
dice "el siguiente despertar no repite, tampoco pasada la medianoche" "$(despierta 26 00:23)" "0 "
dice "la noche siguiente vuelve a lanzar" "$(despierta 26 23:23)" "0 simulacro maestro-guarda matriz-roles"
limpio; dice "si despierta tarde lanza solo lo que cabe en fila" "$(despierta 26 03:20)" "0 simulacro"
limpio; dice "a las 02:20 caben las dos primeras" "$(despierta 26 02:20)" "0 simulacro maestro-guarda"
limpio; dice "a las 04:20 solo la corta" "$(despierta 26 04:20)" "0 matriz-roles"

limpio; hubo noche 25 10:23; dice "de día no lanza y avisa que anoche no corrió nada" "$(despierta 26 07:50)" "1 "
dice "nombra las tres" "$(grep -c 'NO corrió anoche' "$T/sale")" 3
hubo noche 26 07:50; dice "el aviso sale una sola vez" "$(despierta 26 08:50)" "0 "
limpio; for f in noche simulacro maestro-guarda matriz-roles; do hubo $f 25 23:23; done
dice "si corrieron todas, de día verde" "$(despierta 26 05:10)" "0 "
limpio; for f in noche simulacro matriz-roles; do hubo $f 26 01:23; done
dice "si faltó una, rojo" "$(despierta 26 05:10)" "1 "
limpio; dice "el primer día, sin noche anterior, no acusa" "$(despierta 26 10:23)" "0 "
dice "GitHub caído no pasa por bueno" "$(CAIDO=1 despierta 26 00:23)" "1 "

fila() { AHORA=$(gt 26 "$1") SOLO_DE_NOCHE="$2" bash "$AQUI/fila-e2e.sh" > "$T/sale" 2>&1 && echo pasa || echo frena; }
dice "la fila frena de día a la nocturna" "$(fila 08:27 simulacro)" frena
dice "la fila la deja pasar de noche" "$(fila 00:30 simulacro)" pasa
dice "sin la marca, la fila no mira la hora" "$(fila 08:27 '')" pasa

# Cada prueba de la lista: el flujo existe, no tiene horario propio y pasa su nombre a la fila. Y nadie más toca staging por horario.
F="$AQUI/../.github/workflows"
for f in $(sed -nE 's/^PRUEBAS="(.*)"/\1/p' "$AQUI/noche.sh" | tr ' ' '\n' | sed 's/:.*//'); do
  dice "$f pasa su nombre a la fila" "$(grep -c "SOLO_DE_NOCHE: .*&& '$f' ||" "$F/$f.yml")" 1
done
dice "solo noche.yml tiene horario" "$(grep -lE '^\s+- cron:' "$F"/*.yml | xargs -n1 basename | paste -sd' ')" "noche.yml"
exit $fallas
