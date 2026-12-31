#!/usr/bin/env bash
# Prueba de ci/noche.sh (y de su freno en la fila) con un `gh` de mentira. Las corridas viven en un archivo, una por línea:
# número, flujo, segundos, rama, resultado y si el paso de revisión corrió. Las preguntas pasan por el jq de verdad.
set -u
AQUI="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cat > "$T/gh" <<'GH'
#!/usr/bin/env bash
# CAIDO: expresión con las preguntas que GitHub no contesta (como en un 502: escribe el error y sale con 1).
[ -z "${CAIDO:-}" ] || ! grep -qE "$CAIDO" <<< "$*" || { echo '{"message":"Server Error"}'; echo "gh: HTTP 502" >&2; exit 1; }
f=$(sed -nE 's#.*/workflows/([a-z-]+)\.yml/.*#\1#p' <<< "$*")
filtro="${@: -1}"
case "$*" in
  *dispatches*) echo "$f" >> "$T/lanzadas"; [ -n "${INVISIBLE:-}" ] || echo "$(( $(wc -l < "$T/corridas") + 100 )) $f $AHORA $GITHUB_REF_NAME null no" >> "$T/corridas" ;;
  *status=completed*) awk -v f="$f" '$2==f && $5!="null" {print $3, $5}' "$T/corridas" | sort -rn \
      | jq -R 'split(" ") | {display_title: "x (diaria)", conclusion: .[1]}' | jq -s '{workflow_runs: .}' | jq -r "$filtro" ;;
  *created=*) r=$(sed -nE 's/.*created=([^ ]+) .*/\1/p' <<< "$*"); rama=$(sed -nE 's/.*branch=([^ ]+) .*/\1/p' <<< "$*")
    awk -v f="$f" -v a="$(date -d "${r%..*}" +%s)" -v b="$(date -d "${r#*..}" +%s)" -v r="$rama" \
      '$2==f && $3>=a && $3<=b && (r=="" || $4==r) {print "{\"id\":" $1 ",\"conclusion\":" ($5=="null" ? "null" : "\"" $5 "\"") "}"}' "$T/corridas" \
      | jq -s '{workflow_runs: .}' | jq -r "$filtro" ;;
  */jobs*) id=$(sed -nE 's#.*/runs/([0-9]+)/jobs.*#\1#p' <<< "$*")
    awk -v i="$id" '$1==i {print $6}' "$T/corridas" | jq -R '{jobs: [{steps: [{name: "Lanzar lo que falte esta noche", conclusion: "success"},
      {name: "Revisión de la mañana", conclusion: (if . == "si" then "failure" else "skipped" end)}]}]}' | jq -r "$filtro" ;;
  *'--jq .run_started_at') echo 2026-01-01T00:00:00Z ;;
esac
GH
printf '#!/bin/sh\n' > "$T/sleep"; chmod +x "$T/gh" "$T/sleep"
export T GITHUB_REPOSITORY=x/y GITHUB_RUN_ID=9 GITHUB_REF_NAME=app-login GITHUB_OUTPUT="$T/salida" PATH="$T:$PATH"
fallas=0
gt() { date -u -d "2026-12-$1 $2:00 UTC + 6 hours" +%s; }   # día y hora de Guatemala
dice() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FALLA: $1 -> [$2], se esperaba [$3]"; fallas=1; fi; }
limpio() { : > "$T/corridas"; : > "$T/lanzadas"; }
D="auditoria-local auditoria-emulador"   # los diarios con base propia: una vez al día, de noche
diarios() { local f; for f in $D; do hubo $f "$1" "$2"; done; }
hubo() { echo "$(( $(wc -l < "$T/corridas") + 100 )) $1 $(gt "$2" "$3") ${4:-app-login} ${5:-success} no" >> "$T/corridas"; }   # flujo día hora [rama] [resultado]
# Un despertar entero, como en noche.yml: queda anotado como corrida, lanza y, si quedó revisada, corre el paso que avisa.
despierta() {
  local id r=0 paso=no
  id=$(( $(wc -l < "$T/corridas") + 100 )); echo "$id noche $(gt "$1" "$2") app-login null no" >> "$T/corridas"
  : > "$T/lanzadas"; : > "$T/salida"
  AHORA=$(gt "$1" "$2") GITHUB_RUN_ID=$id bash "$AQUI/noche.sh" lanzar > "$T/sale" 2>&1 || r=1
  if [ "$r" = 0 ] && grep -qx 'revisada=si' "$T/salida"; then
    paso=si; bash "$AQUI/noche.sh" avisar "$(sed -n 's/^faltan=//p' "$T/salida")" >> "$T/sale" 2>&1 || r=1
  fi
  sed -i "s/^$id .*/$id noche $(gt "$1" "$2") app-login $([ $r = 0 ] && echo success || echo failure) $paso/" "$T/corridas"
  echo "$r $(grep -v '^auditoria-' "$T/lanzadas" | paste -sd' ')"   # los diarios se miran aparte
}
cabe() { AHORA=$(gt 26 "$2") bash "$AQUI/noche.sh" cabe "$1" > "$T/sale" 2>&1 && echo si || echo no; }

for h in 23:00 03:50; do dice "simulacro cabe a las $h" "$(cabe simulacro $h)" si; done
for h in 22:59 03:51 04:59 05:00 08:27 14:00; do dice "simulacro no cabe a las $h" "$(cabe simulacro $h)" no; done
dice "y lo dice claro" "$(grep -c 'NO SE PROBÓ NADA' "$T/sale")" 1
dice "la medida del cuaderno, solo a mano, cabe a las 04:00" "$(cabe medida-cuaderno 04:00)" si
for h in 22:59 04:01 14:00; do dice "la medida del cuaderno no cabe a las $h" "$(cabe medida-cuaderno $h)" no; done
dice "un flujo que no está en la lista no pasa" "$(cabe otro 23:30)" no

limpio; dice "de noche lanza las tres, en orden" "$(despierta 25 23:23)" "0 simulacro maestro-guarda matriz-roles"
dice "el siguiente despertar no repite, tampoco pasada la medianoche" "$(despierta 26 00:23)" "0 "
dice "la noche siguiente vuelve a lanzar" "$(despierta 26 23:23)" "0 simulacro maestro-guarda matriz-roles"
limpio; dice "si despierta tarde lanza solo lo que cabe en fila" "$(despierta 26 03:20)" "0 simulacro"
limpio; dice "a las 02:10 caben las dos primeras" "$(despierta 26 02:10)" "0 simulacro maestro-guarda"
limpio; dice "a las 04:20 solo la corta" "$(despierta 26 04:20)" "0 matriz-roles"

limpio; dice "de día no lanza y avisa que anoche no corrió nada" "$(despierta 27 07:50)" "1 "
dice "nombra las tres de staging" "$(grep -c 'NO corrió anoche' "$T/sale")" 3
dice "el aviso sale una sola vez" "$(despierta 27 08:50)" "0 "
limpio; for f in simulacro maestro-guarda matriz-roles; do hubo $f 26 23:23; done
dice "si corrieron todas, de día verde" "$(despierta 27 05:10)" "0 "
limpio; for f in simulacro matriz-roles; do hubo $f 27 01:23; done
dice "si faltó una, rojo" "$(despierta 27 05:10)" "1 "
limpio; for f in simulacro maestro-guarda; do hubo $f 27 01:23; done; hubo matriz-roles 27 02:00 app-login cancelled
dice "una cancelada no cuenta como corrida" "$(despierta 27 05:10)" "1 "
limpio; dice "el día antes de la primera noche no acusa" "$(despierta 25 10:23)" "0 "

# Los diarios: una vez al día, de noche; de día solo si pasaron dos noches sin lanzarse. Un rojo de la anterior se avisa.
lanzados() { grep '^auditoria-' "$T/lanzadas" | paste -sd' '; }
limpio; diarios 27 00:00; despierta 27 14:00 > /dev/null; dice "de día no lanza los diarios" "$(lanzados)" ""
despierta 27 23:23 > /dev/null; dice "de noche sí" "$(lanzados)" "$D"
despierta 28 00:23 > /dev/null; dice "no los repite la misma noche" "$(lanzados)" ""
limpio; diarios 27 04:23; despierta 27 23:23 > /dev/null; dice "lanzados de madrugada, la noche siguiente vuelven aunque no pasen 20 h" "$(lanzados)" "$D"
dice "sin rojo anterior no avisa" "$(grep -x 'rojas=.*' "$T/salida")" "rojas="
limpio; diarios 26 00:00; despierta 27 14:00 > /dev/null; dice "una sola noche perdida no los lanza de día" "$(lanzados)" ""
despierta 28 14:00 > /dev/null; dice "con dos noches perdidas los lanza a la hora que sea" "$(lanzados)" "$D"
despierta 28 18:00 > /dev/null; dice "y no los repite ese día" "$(lanzados)" ""
limpio; despierta 27 14:00 > /dev/null; dice "si nunca corrieron, los lanza" "$(lanzados)" "$D"
limpio; hubo auditoria-local 26 10:00 app-login failure; hubo auditoria-emulador 26 10:00
despierta 27 23:23 > /dev/null; dice "avisa la diaria que salió en rojo" "$(grep -x 'rojas=.*' "$T/salida")" "rojas=auditoria-local"
despierta 28 00:23 > /dev/null; dice "y la avisa una sola vez" "$(grep -x 'rojas=.*' "$T/salida")" "rojas="

# GitHub no contesta: nunca verde, y ese despertar no cuenta como revisión.
limpio; dice "GitHub caído de noche no pasa por bueno" "$(CAIDO=. despierta 27 00:23)" "1 "
limpio; dice "GitHub caído de día no pasa por bueno" "$(CAIDO=. despierta 27 05:23)" "1 "
dice "y lo dice" "$(grep -c 'GitHub no respondió' "$T/sale")" 1
dice "si sigue caído al preguntar por el despertar anterior, tampoco" "$(CAIDO=/jobs despierta 27 06:23)" "1 "
dice "cuando vuelve, el siguiente sí revisa" "$(despierta 27 07:23)" "1 "
dice "y nombra las tres" "$(grep -c 'NO corrió anoche' "$T/sale")" 3
for f in simulacro maestro-guarda matriz-roles; do
  limpio; dice "si solo falla la pregunta por $f, no lo da por corrido" "$(CAIDO="workflows/$f" despierta 27 05:23)" "1 "
  dice "ni por revisado" "$(despierta 27 06:23; grep -c 'NO corrió anoche' "$T/sale")" "1 
3"
done

# Lo de otra rama no es lo de la noche.
limpio; for f in maestro-guarda matriz-roles; do hubo $f 27 00:10 feat/ana; done
dice "una prueba de otra rama no impide lanzar la de la noche" "$(despierta 27 00:23)" "0 simulacro maestro-guarda matriz-roles"
limpio; for f in simulacro maestro-guarda matriz-roles; do hubo $f 27 00:10 feat/ana; done
dice "ni cuenta como corrida al revisar" "$(despierta 27 05:23)" "1 "

# Silencio largo de GitHub.
limpio; hubo noche 26 20:23
dice "dos noches sin despertar: avisa, no dice que no existía" "$(despierta 28 06:23)" "1 "

# Recién lanzada, GitHub tarda en mostrarla.
limpio; diarios 26 23:00; dice "si la corrida no llega a verse, no se da por lanzada" "$(INVISIBLE=1 despierta 26 23:23)" "1 simulacro"

fila() { AHORA=$(gt 26 "$1") SOLO_DE_NOCHE="$2" bash "$AQUI/fila-e2e.sh" > "$T/sale" 2>&1 && echo pasa || echo frena; }
dice "la fila frena de día a la nocturna" "$(fila 08:27 simulacro)" frena
dice "la fila la deja pasar de noche" "$(fila 00:30 simulacro)" pasa
dice "sin la marca, la fila no mira la hora" "$(fila 08:27 '')" pasa

# Cada prueba de la lista: el flujo existe, no tiene horario propio y pasa su nombre a la fila. Y nadie más toca staging por horario.
F="$AQUI/../.github/workflows"
for f in $(sed -nE 's/^(PRUEBAS|A_MANO)="(.*)"/\2/p' "$AQUI/noche.sh" | tr ' ' '\n' | sed 's/:.*//'); do
  dice "$f pasa su nombre a la fila" "$(grep -c "SOLO_DE_NOCHE: .*&& '$f' ||" "$F/$f.yml")" 1
done
# El paso que da la noche por revisada se busca por su nombre: tiene que ser el mismo en los dos archivos.
dice "noche.yml tiene el paso que busca noche.sh" "$(grep -cxF "      - name: $(sed -nE 's/^REVISION="(.*)".*/\1/p' "$AQUI/noche.sh")" "$F/noche.yml")" 1
dice "noche.yml sale en rojo con lo que noche.sh anota" "$(grep -c "steps.noche.outputs.rojas != ''" "$F/noche.yml")" 1
for f in $D; do dice "$f se llama (diaria) cuando lo lanza noche.sh" "$(grep -c "inputs.diaria && ' (diaria)'" "$F/$f.yml")" 1; done
dice "solo noche.yml tiene horario" "$(grep -lE '^\s+- cron:' "$F"/*.yml | xargs -n1 basename | paste -sd' ')" "noche.yml"
exit $fallas
