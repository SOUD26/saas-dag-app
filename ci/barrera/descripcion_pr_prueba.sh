#!/usr/bin/env bash
# Prueba de ci/barrera/descripcion_pr.py con descripciones buenas y malas.
# La descripción es texto ajeno: siempre va en un archivo, nunca en la línea de comandos.
# Uso: bash ci/barrera/descripcion_pr_prueba.sh   (GUION=otra/ruta.py para probar otra versión)
set -u
G="${GUION:-ci/barrera/descripcion_pr.py}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mal=0
printf 'lib/screens/guard/guard_home.dart\ndocs/x.md\n' > "$T/toca-lib"
printf 'supabase/migrations/20270101193000_x.sql\n' > "$T/toca-base"
printf 'supabase/functions/send-push/index.ts\n' > "$T/toca-funcion"
printf 'supabase/tests/x.sql\ndocs/x.md\n.github/workflows/barrera.yml\ne2e/simulacro.js\n' > "$T/solo-pruebas"
# caso <nombre> <salida esperada> <archivos tocados> [texto que debe salir]   (la descripción llega por la entrada)
caso() {
  cat > "$T/d.md"
  python3 "$G" --descripcion "$T/d.md" --archivos "$T/$3" > "$T/salida" 2>&1; local dio=$?
  if [ "$dio" != "$2" ]; then echo "MAL  $1: salió $dio y se esperaba $2"; sed 's/^/       /' "$T/salida"; mal=1; return; fi
  if [ -n "${4:-}" ] && ! grep -q -- "$4" "$T/salida"; then echo "MAL  $1: no dice \"$4\""; sed 's/^/       /' "$T/salida"; mal=1; return; fi
  echo "ok   $1"
}
BUENA='## Qué cambia
Algo.

## Reglas del contrato que toca y su prueba
- R16 turno doble: `supabase/tests/turnos.sql`, caso T4.

## Supuestos y decidido por Claude
- El aviso sale a los 5 min. Isaac lo vio: https://claude.ai/code/project/x?thread=cmsg_1
- Renombré una variable interna: no cambia quién puede, a quién le suena ni quién responde.

## Otros arreglos recientes del mismo tema y su causa común
- PR 216 y PR 218: misma causa, el puesto se decidía en dos lugares.
'
# sin <trozo del título>: la descripción buena con ese título cambiado por otro.
sin() { printf '%s' "$BUENA" | sed "s/^## $1.*/## Otra cosa/"; }
caso "descripción completa: pasa" 0 toca-lib <<<"$BUENA"
caso "la misma, en un PR de base: pasa" 0 toca-base <<<"$BUENA"
caso "la misma, en un PR de funciones de servidor: pasa" 0 toca-funcion <<<"$BUENA"
caso "PR de solo pruebas y documentos, sin nada: no aplica" 0 solo-pruebas "no aplica" <<<"hola"
caso "descripción vacía en un PR de lib: frena y nombra las tres" 1 toca-lib "Otros arreglos recientes" <<<""
caso "plantilla sin llenar (solo títulos y comentarios): frena" 1 toca-lib "está vacía" <<'D'
## Reglas del contrato que toca y su prueba
<!-- qué regla y qué prueba -->

## Supuestos y decidido por Claude
<!-- cada punto con su marca -->

## Otros arreglos recientes del mismo tema y su causa común
<!-- -->
D
caso "falta la sección de supuestos: frena" 1 toca-lib 'Falta la sección "## Supuestos y decidido por Claude"' <<<"$(sin "Supuestos y decidido")"
caso "falta la sección de reglas del contrato: frena" 1 toca-lib 'Falta la sección "## Reglas del contrato' <<<"$(sin "Reglas del contrato")"
caso "falta la sección de otros arreglos: frena" 1 toca-lib 'Falta la sección "## Otros arreglos' <<<"$(sin "Otros arreglos")"
caso "un punto sin marca: frena y dice cuál" 1 toca-lib "punto 2" <<'D'
## Reglas del contrato que toca y su prueba
- R1: prueba A.
## Supuestos y decidido por Claude
- Uno. No cambia quién puede, a quién le suena ni quién responde.
- El supervisor ya no recibe la sirena de noche.
## Otros arreglos recientes del mismo tema y su causa común
- Ninguno en los últimos 30 días: es la primera falla de este tema.
D
caso "«Isaac lo vio» sin enlace: frena" 1 toca-lib "punto 1" <<'D'
## Reglas del contrato que toca y su prueba
- R1: prueba A.
## Supuestos y decidido por Claude
- Cambié el plazo. Isaac lo vio: ayer por teléfono
## Otros arreglos recientes del mismo tema y su causa común
- Ninguno.
D
caso "«Isaac lo vio» con enlace que no es https: frena" 1 toca-lib "punto 1" <<'D'
## Reglas del contrato que toca y su prueba
- R1: prueba A.
## Supuestos y decidido por Claude
- Cambié el plazo. Isaac lo vio: javascript:alert(1)
## Otros arreglos recientes del mismo tema y su causa común
- Ninguno.
D
caso "supuestos en un párrafo, sin lista: frena" 1 toca-lib "tiene que ser una lista" <<'D'
## Reglas del contrato que toca y su prueba
- R1: prueba A.
## Supuestos y decidido por Claude
Asumí varias cosas, todas menores, no cambia quién puede, a quién le suena ni quién responde.
## Otros arreglos recientes del mismo tema y su causa común
- Ninguno.
D
caso "la marca escrita una vez arriba no vale para todos los puntos: frena" 1 toca-lib "texto antes de la lista" <<'D'
## Reglas del contrato que toca y su prueba
- R1: prueba A.
## Supuestos y decidido por Claude
Nada de esto cambia quién puede, a quién le suena ni quién responde:
- Uno.
- Dos.
## Otros arreglos recientes del mismo tema y su causa común
- Ninguno.
D
caso "títulos en mayúsculas, sin tildes, numerados y con subpuntos: pasa" 0 toca-lib <<'D'
## 1. REGLAS DEL CONTRATO QUE TOCA Y SU PRUEBA
Ninguna: el PR solo mueve un archivo.
## 2. Supuestos y Decidido por Claude (Isaac lo ve antes de fusionar)
1. Uno, largo,
   que sigue abajo. NO CAMBIA QUIEN PUEDE, A QUIEN LE SUENA NI QUIEN RESPONDE.
   - un subpunto sin marca propia
2. Dos. Isaac lo vio: <https://github.com/SOUD26/saas-dag-app/pull/1#issuecomment-1>
## 3. Otros arreglos recientes del mismo tema y su causa comun
Ninguno.
D
caso "las secciones dentro de un bloque de código no cuentan: frena" 1 toca-lib "Falta la sección" <<'D'
```
## Reglas del contrato que toca y su prueba
- x
## Supuestos y decidido por Claude
- x no cambia quién puede, a quién le suena ni quién responde
## Otros arreglos recientes del mismo tema y su causa común
- x
```
D
caso "las secciones dentro de un comentario no cuentan: frena" 1 toca-lib "Falta la sección" <<'D'
<!--
## Reglas del contrato que toca y su prueba
- x
## Supuestos y decidido por Claude
- x no cambia quién puede, a quién le suena ni quién responde
## Otros arreglos recientes del mismo tema y su causa común
- x
-->
D
# Texto ajeno: órdenes de consola y órdenes para el registro de GitHub dentro de la descripción.
caso "descripción con órdenes dentro: frena y no ejecuta nada" 1 toca-lib "punto 1" <<D
## Reglas del contrato que toca y su prueba
- R1.
## Supuestos y decidido por Claude
- \$(touch $T/ejecutado) \`touch $T/ejecutado\` ; touch $T/ejecutado
::error::esto lo escribió un extraño
::add-mask::abc
## Otros arreglos recientes del mismo tema y su causa común
- x
D
[ ! -e "$T/ejecutado" ] && echo "ok   nada de la descripción se ejecutó" || { echo "MAL  se ejecutó texto de la descripción"; mal=1; }
if grep -v '^::error::Descripción del PR: ' "$T/salida" | grep -q '^::' || grep -q 'extraño\|add-mask\|\$(\|`' "$T/salida"; then
  echo "MAL  la salida repite texto de la descripción que GitHub tomaría como orden"; sed 's/^/       /' "$T/salida"; mal=1
else echo "ok   la salida no repite órdenes escritas en la descripción"; fi
# Leída del evento de GitHub (así la recibe el flujo).
BUENA="$BUENA" python3 -c 'import json,os,sys; json.dump({"pull_request":{"body":os.environ["BUENA"]}}, open(sys.argv[1],"w"))' "$T/evento.json"
python3 "$G" --descripcion "$T/evento.json" --archivos "$T/toca-lib" >/dev/null 2>&1 && echo "ok   lee la descripción del evento de GitHub" || { echo "MAL  no lee la descripción del evento"; mal=1; }
printf '{"pull_request":{"body":null}}' > "$T/evento.json"
python3 "$G" --descripcion "$T/evento.json" --archivos "$T/toca-lib" >/dev/null 2>&1; [ $? = 1 ] && echo "ok   PR sin descripción (null): frena" || { echo "MAL  un PR sin descripción pasa"; mal=1; }
# La plantilla del repositorio trae las tres secciones (con títulos que el chequeo reconoce) y, sin llenar, no pasa.
python3 "$G" --descripcion .github/pull_request_template.md --archivos "$T/toca-lib" > "$T/salida" 2>&1; dio=$?
if [ "$dio" = 1 ] && ! grep -q 'Falta la sección' "$T/salida"; then echo "ok   la plantilla trae las tres secciones y sin llenar no pasa"
else echo "MAL  la plantilla del PR no trae las tres secciones, o pasa sin llenar"; sed 's/^/       /' "$T/salida"; mal=1; fi
[ "$mal" = 0 ] && echo "Descripción del PR: todos los casos como se esperaba."
exit "$mal"
