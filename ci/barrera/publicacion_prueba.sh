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
  && ! SOLO_LISTAR=1 bash ci/publicar-funciones.sh x | grep -v -e gate-link -e resident-invite | grep -q no-verify-jwt \
  && ok "solo gate-link y resident-invite van sin verificación de JWT" || no "las banderas de JWT no son las esperadas"
for f in build.yml staging.yml; do
  grep -q 'ci/publicar-funciones.sh' "$F/$f" && ! grep -q 'supabase functions deploy' "$F/$f" \
    && ok "$f publica las funciones con ci/publicar-funciones.sh (todas, una sola regla)" \
    || no "$f publica funciones por su cuenta: tiene que llamar a ci/publicar-funciones.sh y no a 'supabase functions deploy'"
done
grep -q 'github.event.before' "$F/build.yml" && no "build.yml compara con el envío anterior (github.event.before): un envío fallido deja funciones sin publicar" || ok "build.yml no depende del envío anterior para publicar funciones"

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
