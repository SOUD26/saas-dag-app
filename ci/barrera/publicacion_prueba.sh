#!/usr/bin/env bash
# Prueba del camino de publicación (build.yml y staging.yml), leído sin ejecutarlo: lo que la revisión del PR 214 pidió
# que no vuelva a pasar. Uso: bash ci/barrera/publicacion_prueba.sh   (FLUJOS=otra/carpeta para probar otra versión)
set -u
F="${FLUJOS:-.github/workflows}"
mal=0
ok() { echo "ok   $1"; }
no() { echo "MAL  $1"; mal=1; }

# F1: la real recibe TODAS las funciones en cada envío, con la misma regla que staging.
esperadas=$(for d in supabase/functions/*/; do [ -f "${d}index.ts" ] && basename "$d"; done | sort)
listadas=$(SOLO_LISTAR=1 bash ci/publicar-funciones.sh ref-de-prueba | sed -n 's/^supabase functions deploy \([^ ]*\) .*/\1/p' | sort)
[ -n "$esperadas" ] && [ "$esperadas" = "$listadas" ] && ok "publicar-funciones.sh publica todas las funciones de supabase/functions" || no "publicar-funciones.sh no publica todas: esperadas [$esperadas], listadas [$listadas]"
SOLO_LISTAR=1 bash ci/publicar-funciones.sh x | grep -q '^supabase functions deploy gate-link --project-ref x --no-verify-jwt$' \
  && SOLO_LISTAR=1 bash ci/publicar-funciones.sh x | grep -q '^supabase functions deploy resident-invite --project-ref x --no-verify-jwt$' \
  && SOLO_LISTAR=1 bash ci/publicar-funciones.sh x | grep -q '^supabase functions deploy note-photo --project-ref x --no-verify-jwt$' \
  && ! SOLO_LISTAR=1 bash ci/publicar-funciones.sh x | grep -v -e gate-link -e resident-invite -e note-photo | grep -q no-verify-jwt \
  && ok "solo gate-link, resident-invite y note-photo van sin verificación de JWT" || no "las banderas de JWT no son las esperadas"
for f in build.yml staging.yml; do
  grep -q 'ci/publicar-funciones.sh' "$F/$f" && ! grep -q 'supabase functions deploy' "$F/$f" \
    && ok "$f publica las funciones con ci/publicar-funciones.sh (todas, una sola regla)" \
    || no "$f publica funciones por su cuenta: tiene que llamar a ci/publicar-funciones.sh y no a 'supabase functions deploy'"
done
grep -q 'github.event.before' "$F/build.yml" && no "build.yml compara con el envío anterior (github.event.before): un envío fallido deja funciones sin publicar" || ok "build.yml no depende del envío anterior para publicar funciones"

# F5 (segunda revisión): al publicar todas las funciones en cada envío, una librería sin versión exacta cambiaría sola
# (también la del pánico). Toda librería de supabase/functions va con versión exacta.
L="${LIBRERIAS:-ci/barrera/librerias_fijas.py}"
python3 "$L" supabase/functions >/tmp/librerias.out 2>&1 && ok "las funciones de servidor importan todas sus librerías con versión exacta" || { no "hay librerías sin versión exacta en supabase/functions"; sed 's/^/       /' /tmp/librerias.out; }
J=$(mktemp -d)
libreria() { # libreria <nombre del caso> <salida esperada> <línea de código>
  mkdir -p "$J/f/una"; printf '%s\n' "$3" > "$J/f/una/index.ts"
  python3 "$L" "$J/f" >/tmp/librerias.out 2>&1; local dio=$?
  [ "$dio" = "$2" ] && ok "librerías: $1" || { no "librerías: $1 (salió $dio y se esperaba $2)"; sed 's/^/       /' /tmp/librerias.out; }
}
libreria "versión exacta por npm: pasa"                  0 'import { createClient } from "npm:@supabase/supabase-js@2.121.0";'
libreria "solo la versión mayor (@2): frena"             1 'import { createClient } from "npm:@supabase/supabase-js@2";'
libreria "rango (@^2.121.0): frena"                      1 'import { createClient } from "npm:@supabase/supabase-js@^2.121.0";'
libreria "sin versión: frena"                            1 'import { z } from "npm:zod";'
libreria "jsr, aunque sea exacta: frena"                 1 'import { createClient } from "jsr:@supabase/supabase-js@2.121.0";'
libreria "por dirección web: frena"                      1 'import { serve } from "https://deno.land/std/http/server.ts";'
libreria "import suelto sin versión: frena"              1 'import "npm:dotenv/config";'
libreria "import() con una variable: frena"              1 'const m = await import(nombre);'
libreria "import() sin versión exacta: frena"            1 'const m = await import("npm:zod@3");'
libreria "export ... from sin versión: frena"            1 'export * from "npm:zod@3";'
libreria "archivo propio y módulo de Node: pasa"         0 'import { a } from "./comun.ts"; import { b } from "../_compartido/b.ts"; import c from "node:crypto";'
libreria "subruta de una versión exacta: pasa"           0 'import x from "npm:date-fns@4.1.0/locale";'
printf '{ "imports": { "zod": "npm:zod@3" } }\n' > "$J/f/una/deno.json"
libreria "mapa de librerías (deno.json) sin versión exacta: frena" 1 'import { a } from "./comun.ts";'
rm -rf "$J"

# F5: el staging llama a cada función recién publicada ANTES de migrar; si una no arranca, la real no se toca.
A="${ARRANQUE:-ci/arranque-funciones.sh}"
J=$(mktemp -d); mkdir -p "$J/bin"
cat > "$J/bin/curl" <<'FALSO'
#!/usr/bin/env bash
# curl de juguete: responde lo que diga $J/respuestas para la función pedida (por defecto 405).
salida=""; url=""
while [ $# -gt 0 ]; do case "$1" in -o) salida="$2"; shift ;; https://*|http://*) url="$1" ;; esac; shift; done
n="${url##*/}"; echo "$n" >> "$FALSO_DIR/pedidas"; echo "$url" >> "$FALSO_DIR/direcciones"
linea=$(grep "^$n " "$FALSO_DIR/respuestas" 2>/dev/null | head -1)
codigo="${linea#* }"; codigo="${codigo%% *}"; [ -n "$linea" ] || codigo=405
case "$codigo" in 503) echo '{"code":"BOOT_ERROR","message":"Function failed to start"}' > "$salida" ;; *) echo '{}' > "$salida" ;; esac
printf '%s' "$codigo"
FALSO
chmod +x "$J/bin/curl"
arranque() { # arranque <nombre del caso> <salida esperada> <respuestas> [project-ref o dirección local]
  printf '%s' "$3" > "$J/respuestas"; : > "$J/pedidas"; : > "$J/direcciones"
  PATH="$J/bin:$PATH" FALSO_DIR="$J" PAUSA=0 bash "$A" "${4:-ref-de-prueba}" llave-de-prueba >/tmp/arranque.out 2>&1; local dio=$?
  [ "$dio" = "$2" ] && ok "arranque: $1" || { no "arranque: $1 (salió $dio y se esperaba $2)"; sed 's/^/       /' /tmp/arranque.out; }
}
arranque "todas contestan 405 (arrancaron): pasa" 0 ""
[ "$(sort -u "$J/pedidas" 2>/dev/null)" = "$esperadas" ] && ok "arranque: llama a todas las funciones de supabase/functions" || no "arranque: no llamó a todas las funciones"
arranque "send-push no arranca (503): frena" 1 "send-push 503
"
grep -q "send-push" /tmp/arranque.out && ok "arranque: dice cuál no arrancó" || no "arranque: no dice cuál no arrancó"
arranque "panic-escalate contesta otra cosa (500): frena" 1 "panic-escalate 500
"
arranque "una contesta 401 (la llave no sirve: no se sabe si arrancó): frena" 1 "admin-users 401
"
arranque "sin red todo el rato (000): frena" 1 "gate-link 000
"
# matriz-local le pasa la dirección de la base local del CI. Solo vale equipo local y puerto: nada que curl pueda leer como otro sitio.
grep -q '^https://ref-de-prueba\.supabase\.co/functions/v1/' "$J/direcciones" && ok "arranque: con project-ref llama a la nube de ese proyecto" || no "arranque: con project-ref no llamó a https://<ref>.supabase.co"
arranque "dirección de la base local: pasa" 0 "" "http://127.0.0.1:54321"
grep -q '^http://127\.0\.0\.1:54321/functions/v1/' "$J/direcciones" && ! grep -q 'supabase\.co' "$J/direcciones" && ok "arranque: con la dirección local llama solo a la base local" || no "arranque: con la dirección local llamó a otro lado"
for mala in "http://127.0.0.1:1@otro-host" "http://127.0.0.1:54321/x" "https://otro-host" "http://10.0.0.5:54321" "ref con espacio"; do
  arranque "dirección que no es local ni project-ref: frena" 1 "" "$mala"
  [ -s "$J/direcciones" ] && no "arranque: llamó a algo con una dirección rara" || ok "arranque: con una dirección rara no llama a nada"
done
rm -rf "$J"
grep -q 'llave-de-prueba' /tmp/arranque.out && no "arranque: imprime la llave" || ok "arranque: no imprime la llave"
python3 - "$F/staging.yml" <<'PY' || mal=1
import sys, yaml
pasos = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]["aplicar"]["steps"]
def donde(texto):
    return next((i for i, s in enumerate(pasos) if texto in str(s.get("run", ""))), -1)
pub, arr, mig = donde("ci/publicar-funciones.sh"), donde("ci/arranque-funciones.sh"), donde("supabase db push --yes")
bien = 0 <= pub < arr < mig and not pasos[arr].get("continue-on-error") and not pasos[arr].get("if")
print("ok   el staging comprueba que las funciones arrancan después de publicarlas y antes de migrar" if bien
      else "MAL  staging.yml no comprueba el arranque de las funciones entre publicarlas y migrar (o el paso se puede saltar)")
sys.exit(0 if bien else 1)
PY

# Revisión del PR 273: el staging nunca le apunta a la real. La dirección se cambia ANTES de aplicar migraciones (cambiarla
# después lo dejaba llamándole a la real si una fallaba a la mitad) y se comprueba en la base pase lo que pase. En la real, nunca.
direccion() { python3 - "$1" "$2" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]
pasos = d["aplicar"]["steps"]
run = lambda s: str(s.get("run", ""))
def donde(texto):
    return next((i for i, s in enumerate(pasos) if texto in run(s)), -1)
cam = donde('bash ci/direccion-de-las-migraciones.sh supabase/migrations "$STG_REF"')
com = donde('-v permitida="$STG_REF" -f ci/sin-direccion-ajena.sql')
aplican = [i for i, s in enumerate(pasos) if "supabase db push --yes" in run(s) or "supabase migration up" in run(s)]
bien = (cam >= 0 and aplican and cam < min(aplican) and max(aplican) < com
        and not any(k in pasos[cam] for k in ("if", "continue-on-error")) and "||" not in run(pasos[cam])
        and pasos[com].get("if") == "always() && steps.migrar.outcome != 'skipped'" and pasos[aplican[0]].get("id") == "migrar"
        and not pasos[com].get("continue-on-error") and "||" not in run(pasos[com]))
bien = bien and "direccion-de-las-migraciones" not in open(sys.argv[2], encoding="utf-8").read()
sys.exit(0 if bien else 1)
PY
}
direccion "$F/staging.yml" "$F/build.yml" && ok "el staging cambia la dirección de la real antes de migrar y la comprueba después, también si la migración falla" \
  || no "staging.yml no cambia la dirección antes de migrar, no la comprueba siempre después, o build.yml la cambia en la real"
J=$(mktemp -d)
rota() { # rota <qué se rompe> <python que cambia la lista pasos>
  python3 - "$F/staging.yml" "$J/staging.yml" "$2" <<'PY'
import sys, yaml
w = yaml.safe_load(open(sys.argv[1], encoding="utf-8")); pasos = w["jobs"]["aplicar"]["steps"]
i = lambda t: next(n for n, s in enumerate(pasos) if t in str(s.get("run", "")))
exec(sys.argv[3]); yaml.safe_dump(w, open(sys.argv[2], "w", encoding="utf-8"), allow_unicode=True)
PY
  [ $? = 0 ] && ! direccion "$J/staging.yml" "$F/build.yml" && ok "dirección: $1: frena" || no "dirección: $1: no frena"
}
rota "cambiarla después de migrar" 'p = pasos.pop(i("direccion-de-las")); pasos.insert(i("push --yes") + 1, p)'
rota "no cambiarla" 'pasos.pop(i("direccion-de-las"))'
rota "poder saltarse el cambio" 'pasos[i("direccion-de-las")]["continue-on-error"] = True'
rota "apagar el cambio (if: false)" 'pasos[i("direccion-de-las")]["if"] = False'
rota "no comprobar si la migración falla" 'pasos[i("sin-direccion-ajena")].pop("if")'
rota "no comprobar" 'pasos.pop(i("sin-direccion-ajena"))'
rm -rf "$J"

# F6 (segunda revisión): como una publicación ya no se cancela, un trabajo colgado retendría la fila hasta 6 horas.
python3 - "$F/build.yml" "$F/staging.yml" <<'PY' || mal=1
import sys, yaml
mal = 0
for ruta in sys.argv[1:]:
    for nombre, t in yaml.safe_load(open(ruta, encoding="utf-8"))["jobs"].items():
        if "uses" in t:
            continue  # llama a otro flujo: el tope lo ponen los trabajos de ese flujo
        tope = t.get("timeout-minutes")
        bien = isinstance(tope, int) and 0 < tope <= 60
        print(f"ok   {ruta.split('/')[-1]}: {nombre} tiene tope de {tope} min" if bien
              else f"MAL  {ruta.split('/')[-1]}: {nombre} no tiene tope de tiempo (timeout-minutes de 60 o menos): colgado retendría la fila de publicación hasta 6 h")
        mal |= (not bien)
sys.exit(mal)
PY

python3 - "$F/build.yml" <<'PY' || mal=1
import sys, yaml
w = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
j = w["jobs"]
mal = 0
def chk(cond, bien, malo):
    global mal
    print(("ok   " + bien) if cond else ("MAL  " + malo))
    mal |= (not cond)
def lista(x): return [x] if isinstance(x, str) else (x or [])
# F2: la sonda de staging corre justo antes de usar staging, no antes de compilar.
chk("build" in lista(j["staging-sonda"].get("needs")), "la sonda de staging espera a build (no queda vieja)", "staging-sonda no espera a build: su respuesta queda vieja mientras se compila")
# Orden: nada toca una base sin compilar, y nada se publica sin migrar.
chk("build" in lista(j["staging"].get("needs")) and "build" in lista(j["migrate"].get("needs")), "staging y migrate esperan a build", "staging o migrate no esperan a build")
chk("needs.build.result == 'success'" in j["migrate"]["if"], "migrate exige que build haya pasado", "migrate no exige build en verde")
chk("migrate" in lista(j["publicar"].get("needs")), "publicar espera a migrate", "publicar no espera a migrate")
chk(not j["build"].get("needs"), "build no depende de nada", "build depende de otro trabajo")
# M1: una fusión nueva no cancela una publicación en marcha.
c = w.get("concurrency") or {}
chk(str(c.get("cancel-in-progress")).replace(" ", "") == "${{github.event_name=='pull_request'}}", "solo se cancelan corridas de PR, nunca una publicación en marcha", f"cancel-in-progress = {c.get('cancel-in-progress')}: una fusión nueva cancelaría una publicación a medias")
# M2: publicar solo al subir a la rama, nunca a mano desde otra rama.
chk("!cancelled() && github.event_name == 'push' &&" in j["publicar"]["if"] and "workflow_dispatch" not in j["publicar"]["if"], "publicar solo corre al subir a la rama (no con Run workflow)", "publicar puede correr a mano, sin migrar")
# M3: el registro ci-logs no frena la publicación.
pasos = [s for s in j["build"]["steps"] if "ci-logs" in str(s.get("name", ""))]
chk(pasos and all(s.get("continue-on-error") is True for s in pasos), "un fallo al guardar el registro ci-logs no frena la migración ni la publicación", "el paso del registro ci-logs puede dejar build en rojo y frenar la publicación")
sys.exit(mal)
PY
[ "$mal" = 0 ] && echo "Publicación: todo como se esperaba."
exit "$mal"
