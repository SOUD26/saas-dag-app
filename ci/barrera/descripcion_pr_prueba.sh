#!/usr/bin/env bash
# Prueba de ci/barrera/descripcion_pr.py con descripciones buenas y malas, y de ci/barrera/archivos_tocados.sh.
# La descripción es texto ajeno: siempre va en un archivo, nunca en la línea de comandos.
# Uso: bash ci/barrera/descripcion_pr_prueba.sh   (GUION=otra/ruta.py y TOCADOS=otra/ruta.sh para probar otra versión)
set -u
G="${GUION:-ci/barrera/descripcion_pr.py}"
TOC="$(cd "$(dirname "${TOCADOS:-ci/barrera/archivos_tocados.sh}")" 2>/dev/null && pwd)/$(basename "${TOCADOS:-ci/barrera/archivos_tocados.sh}")"
PLANTILLA="$(pwd)/.github/pull_request_template.md"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mal=0; n=0
# Repositorio de juguete donde existen las pruebas que nombran las descripciones.
mkdir -p "$T/repo/supabase/tests" "$T/repo/test"; : > "$T/repo/supabase/tests/turnos.sql"; : > "$T/repo/test/cubrir_test.dart"
toca() { printf '%s\n' "$@" > "$T/tocados"; }
# caso <nombre> <salida esperada> [texto que debe salir]   (la descripción llega por la entrada; antes se llama a `toca`)
caso() {
  n=$((n+1)); cat > "$T/d.md"
  python3 "$G" --descripcion "$T/d.md" --archivos "$T/tocados" --raiz "$T/repo" > "$T/salida" 2>&1; local dio=$?
  if [ "$dio" != "$2" ]; then echo "MAL  $1: salió $dio y se esperaba $2"; sed 's/^/       /' "$T/salida"; mal=1; return; fi
  if [ -n "${3:-}" ] && ! grep -q -- "$3" "$T/salida"; then echo "MAL  $1: no dice \"$3\""; sed 's/^/       /' "$T/salida"; mal=1; return; fi
  echo "ok   $1"
}
si() { n=$((n+1)); if eval "$2"; then echo "ok   $1"; else echo "MAL  $1"; mal=1; fi; }
NC='no cambia quién puede, a quién le suena ni quién responde'
VISTO='Isaac lo vio: https://claude.ai/code/project/chan_1?thread=cmsg_1'
R='## Reglas del contrato que toca y su prueba
- R16 turno doble: `supabase/tests/turnos.sql`, caso T4.
'
S="## Supuestos y decidido por Claude
- El aviso sale a los 5 min. $VISTO
- Renombré una variable interna: $NC.
"
O='## Otros arreglos recientes del mismo tema y su causa común
- PR 216 y PR 218: misma causa, el puesto se decidía en dos lugares.
'
BUENA="## Qué cambia
Algo.

$R
$S
$O"

echo "--- A qué PR aplica (F8: se dice qué queda fuera, no qué entra)"
toca lib/screens/guard/guard_home.dart docs/x.md;           caso "toca lib: aplica y la descripción completa pasa" 0 <<<"$BUENA"
toca supabase/migrations/20270101193000_x.sql;              caso "toca la base, sin descripción: frena" 1 "Falta la sección" <<<"hola"
toca supabase/functions/send-push/index.ts;                 caso "toca una función de servidor, sin descripción: frena" 1 "Falta la sección" <<<"hola"
toca android/app/src/main/kotlin/app/PanicLaneRule.kt;      caso "solo código nativo del teléfono (android/, el carril del pánico): frena" 1 "Falta la sección" <<<"hola"
toca .github/workflows/build.yml;                           caso "solo un flujo de GitHub: frena" 1 "Falta la sección" <<<"hola"
toca ci/publicar-funciones.sh;                              caso "solo el guion que publica funciones: frena" 1 "Falta la sección" <<<"hola"
toca pubspec.yaml;                                          caso "solo pubspec.yaml: frena" 1 "Falta la sección" <<<"hola"
toca web/index.html;                                        caso "solo web/: frena" 1 "Falta la sección" <<<"hola"
toca carpeta_nueva/algo.txt;                                caso "una carpeta que hoy no existe: frena (cubierta sola)" 1 "Falta la sección" <<<"hola"
toca supabase/tests/x.sql docs/x.md e2e/simulacro.js test/a_test.dart ci/matriz-roles/matriz.mjs README.md maestro/a.yaml auditoria/locales/a.js android/app/src/test/kotlin/A.kt
caso "solo pruebas y documentos, sin descripción: no aplica" 0 "no aplica" <<<"hola"
toca supabase/tests/x.sql lib/señal.dart;                   caso "pruebas más un archivo de lib con tilde: frena" 1 "Falta la sección" <<<"hola"

toca lib/a.dart
echo "--- Secciones"
caso "descripción vacía: frena y nombra las tres" 1 "Otros arreglos recientes" <<<""
caso "plantilla sin llenar (solo títulos y comentarios): frena" 1 "está vacía" <<'D'
## Reglas del contrato que toca y su prueba
<!-- qué regla y qué prueba -->

## Supuestos y decidido por Claude
<!-- cada punto con su marca -->

## Otros arreglos recientes del mismo tema y su causa común
<!-- -->
D
sin() { printf '%s' "$BUENA" | sed "s/^## $1.*/## Otra cosa/"; }
caso "falta la sección de supuestos: frena" 1 'Falta la sección "## Supuestos y decidido por Claude"' <<<"$(sin "Supuestos y decidido")"
caso "falta la sección de reglas del contrato: frena" 1 'Falta la sección "## Reglas del contrato' <<<"$(sin "Reglas del contrato")"
caso "falta la sección de otros arreglos: frena" 1 'Falta la sección "## Otros arreglos' <<<"$(sin "Otros arreglos")"
caso "secciones con ### (como el PR 216): pasa (F11)" 0 <<<"$(printf '%s' "$BUENA" | sed 's/^## /### /')"
caso "títulos en mayúsculas, sin tildes y numerados: pasa" 0 <<D
## 1. REGLAS DEL CONTRATO QUE TOCA Y SU PRUEBA
No toca ninguna: el PR solo mueve un archivo de carpeta.
## 2. Supuestos y Decidido por Claude (Isaac lo ve antes de fusionar)
1. Uno, largo,
   que sigue abajo. NO CAMBIA QUIEN PUEDE, A QUIEN LE SUENA NI QUIEN RESPONDE.
2. Dos. $VISTO
## 3. Otros arreglos recientes del mismo tema y su causa comun
Ninguno: es la primera falla de este tema.
D
for envoltura in '```' '<!--'; do
  cierre='```'; [ "$envoltura" = '<!--' ] && cierre='-->'
  caso "las secciones dentro de $envoltura no cuentan: frena" 1 "Falta la sección" <<<"$envoltura
$BUENA
$cierre"
done

echo "--- Reglas del contrato (F9.1)"
con_r() { printf '%s\n%s\n%s' "## Reglas del contrato que toca y su prueba
$1" "$S" "$O"; }
for relleno in '-' 'N/A' '<br>' '- [ ]' "$(printf '\342\200\213')" '- R16'; do
  caso "reglas del contrato = «$(printf '%s' "$relleno" | tr -cd '[:print:]')»: frena" 1 "Reglas del contrato" <<<"$(con_r "$relleno")"
done
caso "regla con una prueba que no existe en el repositorio: frena" 1 "no nombra un archivo de prueba que exista" <<<"$(con_r '- R16: `supabase/tests/no_existe.sql`')"
caso "dos reglas, la segunda sin prueba: frena y dice cuál" 1 "renglón 2" <<<"$(con_r '- R16: `supabase/tests/turnos.sql`
- R17: se probó a mano')"
caso "reglas en tabla, cada fila con su prueba: pasa" 0 <<<"$(con_r '| Regla | Prueba |
|---|---|
| R16 turno doble | `supabase/tests/turnos.sql` |
| R17 cubrir | test/cubrir_test.dart (3 casos) |')"
caso "tabla con una fila sin prueba: frena" 1 "renglón 2" <<<"$(con_r '| Regla | Prueba |
|---|---|
| R16 | `supabase/tests/turnos.sql` |
| R17 | pendiente |')"
caso "«No toca ninguna» sin motivo: frena" 1 "tiene que decir por qué" <<<"$(con_r 'No toca ninguna.')"
caso "«No toca ninguna: motivo»: pasa" 0 <<<"$(con_r 'No toca ninguna: solo cambia un texto de ayuda.')"
caso "ruta que se sale del repositorio (../): frena" 1 "Reglas del contrato" <<<"$(con_r '- R1: `../../etc/passwd`')"

# Quinta revisión, F12: "no toca ninguna" solo vale al comienzo de la sección y sin reglas en lista o tabla.
caso "«no toca ninguna» en medio de un renglón no perdona la sección: frena" 1 "renglón 1" <<<"$(con_r '- R16: cambia la sirena; no toca ninguna pantalla del guarda en turno
- R17: se probó a mano')"
caso "«No toca ninguna: motivo» seguido de una regla en lista sin prueba: frena" 1 "Reglas del contrato" <<<"$(con_r 'No toca ninguna: solo cambia un texto de ayuda.
- R17: se probó a mano')"
# Quinta revisión, F13: la prueba nombrada tiene que ser un ARCHIVO de prueba.
mkdir -p "$T/repo/lib" "$T/repo/docs" "$T/repo/ci/barrera"; : > "$T/repo/lib/main.dart"; : > "$T/repo/docs/alertas-y-panico.md"; : > "$T/repo/ci/barrera/obligatorios_prueba.sh"; : > "$T/repo/ci/publicar-funciones.sh"
caso "la «prueba» es un archivo de la app (lib/main.dart): frena" 1 "renglón 1" <<<"$(con_r '- R16: lib/main.dart')"
caso "la «prueba» es un documento: frena" 1 "renglón 1" <<<"$(con_r '- R16: ver docs/alertas-y-panico.md')"
caso "la «prueba» es la carpeta de pruebas, no un archivo: frena" 1 "renglón 1" <<<"$(con_r '- R16: supabase/tests')"
caso "la «prueba» es un guion de CI que no es prueba: frena" 1 "renglón 1" <<<"$(con_r '- R16: ci/publicar-funciones.sh')"
caso "prueba de un guion de CI (ci/…prueba.sh): pasa" 0 <<<"$(con_r '- Chequeo obligatorio corre siempre: `ci/barrera/obligatorios_prueba.sh`')"
caso "sin lista ni tabla, nombrando un documento: frena" 1 "Reglas del contrato" <<<"$(con_r 'R16 queda cubierta, ver docs/alertas-y-panico.md')"

echo "--- Supuestos y decidido por Claude (F9.2, F9.3 y F11)"
con_s() { printf '%s\n%s\n%s' "$R" "## Supuestos y decidido por Claude
$1" "$O"; }
caso "un punto sin marca: frena y dice cuál" 1 "punto 2" <<<"$(con_s "- Uno. $NC.
- El supervisor ya no recibe la sirena de noche.")"
caso "subpunto sin marca debajo de un punto con marca: frena" 1 "punto 2" <<<"$(con_s "- Cambio menor de nombres: $NC.
  - El supervisor ya no recibe la sirena de noche.")"
caso "punto sin marca con un subpunto que sí la trae: frena" 1 "punto 1" <<<"$(con_s "- El supervisor ya no recibe la sirena de noche.
  - $NC")"
caso "párrafo después de la lista: frena" 1 "texto fuera de la lista" <<<"$(con_s "- Uno: $NC.

Además, el supervisor ya no recibe la sirena de noche.")"
caso "decisión escondida bajo un subtítulo ###: frena" 1 "texto fuera de la lista" <<<"$(con_s "- Uno: $NC.

### Detalle
El supervisor ya no recibe la sirena de noche.")"
caso "la marca escrita una vez arriba no vale para todos: frena" 1 "texto fuera de la lista" <<<"$(con_s "Nada de esto $NC:
- Uno.
- Dos.")"
caso "supuestos en un párrafo, sin lista: frena" 1 "tiene que ser una lista" <<<"$(con_s "Asumí varias cosas menores, $NC.")"
caso "las dos marcas en el mismo punto (plantilla copiada): frena" 1 "trae las dos marcas" <<<"$(con_s "- Cambié el plazo. $VISTO o $NC")"
caso "la marca sola, sin decir qué se decidió: frena" 1 "no dice qué se asumió" <<<"$(con_s "- $NC")"
caso "«Isaac lo vio» sin enlace: frena" 1 "tiene que enlazar" <<<"$(con_s "- Cambié el plazo. Isaac lo vio: ayer por teléfono")"
caso "«Isaac lo vio: https://...» (puntos suspensivos): frena" 1 "tiene que enlazar" <<<"$(con_s "- A Sahir ya no le suena. Isaac lo vio: https://...")"
caso "«Isaac lo vio» con enlace a otro sitio: frena" 1 "tiene que enlazar" <<<"$(con_s "- A Sahir ya no le suena. Isaac lo vio: https://example.com/x")"
caso "«Isaac lo vio» con un sitio que imita a claude.ai: frena" 1 "tiene que enlazar" <<<"$(con_s "- A Sahir ya no le suena. Isaac lo vio: https://claude.ai.example.com/x")"
caso "«Isaac lo vio» con enlace que no es https: frena" 1 "tiene que enlazar" <<<"$(con_s "- Cambié el plazo. Isaac lo vio: javascript:alert(1)")"
caso "enlace en forma [texto](https://…): pasa" 0 <<<"$(con_s "- Cambié el plazo. Isaac lo vio: [mensaje](https://claude.ai/code/project/chan_1?thread=cmsg_1)")"
caso "marca en negrita **Isaac lo vio:** https://…: pasa" 0 <<<"$(con_s "- Cambié el plazo. **Isaac lo vio:** https://claude.ai/code/project/chan_1?thread=cmsg_1")"
caso "enlace entre < >, a un comentario de este repositorio: pasa" 0 <<<"$(con_s "- Cambié el plazo. Isaac lo vio: <https://github.com/SOUD26/saas-dag-app/pull/1#issuecomment-1>")"
caso "lista con un espacio delante y con casillas: pasa" 0 <<<"$(con_s " - [x] Cambié el plazo. $VISTO
 - [ ] Renombré una variable: $NC.")"
caso "subpuntos, cada uno con su marca: pasa" 0 <<<"$(con_s "- Cambios de nombre: $NC.
  - En la pantalla del guarda: $NC.
  - El plazo nuevo. $VISTO")"
# Quinta revisión, F14: un renglón que empieza por #216 no es un título, y una sección repetida también se revisa.
caso "«#216 …» al comienzo de un renglón no corta la sección: la decisión sin marca frena" 1 "sirena" <<<"$(con_s "- Uno: $NC.
#216 trae lo mismo
- El supervisor ya no recibe la sirena de noche.")"
caso "sección de supuestos repetida: la segunda también se revisa" 1 "sirena" <<<"$BUENA
## Supuestos y decidido por Claude
- El supervisor ya no recibe la sirena de noche."
caso "«Ninguno» con su marca: pasa" 0 <<<"$(con_s "- Ninguno: $NC.")"

echo "--- Otros arreglos (F9.4)"
con_o() { printf '%s\n%s\n%s' "$R" "$S" "## Otros arreglos recientes del mismo tema y su causa común
$1"; }
for relleno in '-' 'N/A' '- [ ]' 'Ninguno.' 'Varios, ver arriba.'; do
  caso "otros arreglos = «$relleno»: frena" 1 "Otros arreglos" <<<"$(con_o "$relleno")"
done
caso "«Ninguno: motivo»: pasa" 0 <<<"$(con_o "Ninguno: es la primera falla de este tema.")"
caso "«#216 y #218: …» al comienzo del renglón: pasa (no es un título)" 0 <<<"$(con_o "#216 y #218: misma causa de fondo")"
caso "nombra un PR con #: pasa" 0 <<<"$(con_o "- #216, misma causa.")"

echo "--- Texto ajeno"
caso "descripción con órdenes dentro: frena y no ejecuta nada" 1 "punto 1" <<D
$R
## Supuestos y decidido por Claude
- \$(touch $T/ejecutado) \`touch $T/ejecutado\` ; touch $T/ejecutado
::error::esto lo escribió un extraño
::add-mask::abc
$O
D
si "nada de la descripción se ejecutó" '[ ! -e "$T/ejecutado" ]'
si "la salida no repite órdenes escritas en la descripción" '! grep -v "^::error::Descripción del PR: " "$T/salida" | grep -q "^::" && ! grep -q "extraño\|add-mask\|\$(\|\`touch" "$T/salida"'
BUENA="$BUENA" python3 -c 'import json,os,sys; json.dump({"pull_request":{"body":os.environ["BUENA"]}}, open(sys.argv[1],"w"))' "$T/evento.json"
si "lee la descripción del evento de GitHub" 'python3 "$G" --descripcion "$T/evento.json" --archivos "$T/tocados" --raiz "$T/repo" >/dev/null 2>&1'
printf '{"pull_request":{"body":null}}' > "$T/evento.json"
python3 "$G" --descripcion "$T/evento.json" --archivos "$T/tocados" >/dev/null 2>&1; dio=$?
si "PR sin descripción (null): frena" '[ "$dio" = 1 ]'

echo "--- La plantilla del repositorio"
python3 "$G" --descripcion "$PLANTILLA" --archivos "$T/tocados" > "$T/salida" 2>&1; dio=$?
si "trae las tres secciones y, sin llenar, no pasa" '[ "$dio" = 1 ] && ! grep -q "Falta la sección" "$T/salida"'

echo "--- Qué archivos toca el PR (F10)"
( cd "$T" && git init -q pr && cd pr && git config user.email a@b.c && git config user.name a \
  && mkdir -p lib docs && echo a > lib/viejo.dart && echo b > docs/a.md && git add -A && git commit -qm base && git branch -q base \
  && git mv lib/viejo.dart docs/movido.md && echo c > "lib/señal.dart" && git add -A && git commit -qm cambio ) >/dev/null 2>&1
( cd "$T/pr" && bash "$TOC" base > "$T/lista" 2>"$T/lista.err" )
si "un archivo con tilde sale con su nombre, sin comillas" 'grep -qx "lib/señal.dart" "$T/lista"'
si "un archivo movido fuera de lib también cuenta en su lugar de origen" 'grep -qx "lib/viejo.dart" "$T/lista"'
( cd "$T/pr" && git checkout -q base && git checkout -qb solo-mover && git mv lib/viejo.dart docs/movido.md && git commit -qm mover ) >/dev/null 2>&1
( cd "$T/pr" && bash "$TOC" base > "$T/tocados" )
caso "PR que solo saca un archivo de lib hacia docs/: aplica y frena" 1 "Falta la sección" <<<"hola"

[ "$mal" = 0 ] && echo "Descripción del PR: los $n casos como se esperaba."
exit "$mal"
