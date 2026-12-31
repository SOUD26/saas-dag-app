#!/usr/bin/env bash
# Prueba de ci/barrera/diseno_aprobado.py en un repositorio de juguete, con comentarios guardados en archivos.
# Uso: bash ci/barrera/diseno_aprobado_prueba.sh   (GUION=otra/ruta.py para probar otra versión)
set -u
G="$(cd "$(dirname "${GUION:-ci/barrera/diseno_aprobado.py}")" && pwd)/$(basename "${GUION:-ci/barrera/diseno_aprobado.py}")"
RAIZ="$(pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mal=0; n=0; NUM=300; RUTA=docs/disenos/puesto.md
R="$T/repo"; C="$T/com"; mkdir -p "$C"
g() { git -C "$R" "$@" >/dev/null 2>&1; }
# guarda <hora> : commit de todo lo que haya, con esa hora
guarda() { g add -A; GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git -C "$R" commit -qm x; }
# comenta <id> <hora de edición> <texto> [asociación] (PR=n para que sea de otro PR; por defecto, el que se prueba)
comenta() { python3 -c 'import json,sys; json.dump({"body":sys.argv[3],"updated_at":sys.argv[2],"author_association":sys.argv[4],"issue_url":"https://api.github.com/repos/SOUD26/saas-dag-app/issues/"+sys.argv[6]}, open(sys.argv[5]+"/"+sys.argv[1]+".json","w"))' "$1" "$2" "$3" "${4:-OWNER}" "$C" "${PR:-$NUM}"; }
enlace() { echo "https://github.com/SOUD26/saas-dag-app/pull/300#issuecomment-$1"; }
huella() { git -C "$R" rev-parse "HEAD:$RUTA"; }
SQL='create or replace function private.quien_esta(p uuid) returns int language sql as $$ select 1 $$;
drop function private.copia_vieja(uuid);'
DISENO='# Diseño: puesto
## Causa raíz
El sistema nunca guarda quién tiene el puesto: lo deduce de tres tablas distintas.
## Función dueña de la regla
- Quién está en el puesto: `private.quien_esta`.
## Qué se borra
- `private.copia_vieja`, que respondía lo mismo.
## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto entrega y llega Juan | `supabase/tests/puesto.sql` |
| C2 | Nadie llega | `supabase/tests/puesto.sql` |'
# monta: base, luego el diseño (10:00), aprobado (11:00) y el código (12:00)
monta() {
  rm -rf "$R" "$C"; mkdir -p "$R/supabase/migrations" "$R/supabase/tests" "$R/docs/disenos" "$R/lib/panic" "$R/lib/widgets" "$C"
  git init -q "$R"; g config user.email a@b.c; g config user.name a
  echo 'create function private.copia_vieja(p uuid) returns int language sql as $$ select 2 $$;' > "$R/supabase/migrations/1_a.sql"
  echo a > "$R/lib/panic/panic.dart"; echo a > "$R/lib/widgets/ds.dart"; guarda 2026-01-01T09:00:00Z; g branch base
  printf '%s\n' "${1:-$DISENO}" > "$R/$RUTA"; guarda 2026-01-01T10:00:00Z
  comenta 1 2026-01-01T11:00:00Z "Diseño: PASA $RUTA $(huella)"
  printf '%s\n' "${2:-$SQL}" > "$R/supabase/migrations/2_b.sql"; printf '%s\n' '-- C1 y C2' > "$R/supabase/tests/puesto.sql"
  guarda 2026-01-01T12:00:00Z
}
APRUEBA="## Diseño aprobado
- $RUTA: $(enlace 1)"
DUENA='## Función dueña de la regla
- Quién suena: `lib/panic/panic.dart`'
# caso <nombre> <salida esperada> <texto que debe salir> <descripción>
caso() {
  n=$((n+1)); printf '%s\n' "$4" > "$T/d.md"
  git -C "$R" diff --no-renames --name-only base...HEAD > "$T/tocados"
  python3 "$G" --descripcion "$T/d.md" --archivos "$T/tocados" --base base --numero "$NUM" --raiz "$R" --comentarios "$C" > "$T/salida" 2>&1; local dio=$?
  if [ "$dio" != "$2" ] || ! grep -q -- "$3" "$T/salida"; then
    echo "MAL  $1: salió $dio (se esperaba $2 con «$3»)"; sed 's/^/       /' "$T/salida"; mal=1
  else echo "ok   $1"; fi
}

echo "--- El camino bueno"
monta; caso "diseño, aprobación y después código: pasa" 0 "existe, está aprobado" "$APRUEBA"

echo "--- A qué PR aplica"
caso "una migración cambia una función y no hay sección: frena" 1 "necesita la sección" "hola"
caso "«Ninguna» no libra a quien cambia la base" 1 "necesita la sección" "## Función dueña de la regla
Ninguna: solo cambia un texto de ayuda."
caso "sección con cualquier texto, sin diseño ni enlace: frena" 1 "necesita la sección" "## Diseño aprobado
Sí, lo aprobó el revisor en la primera vuelta."
monta "" 'alter table public.t add column nota text;'
caso "C8 una migración que solo agrega una columna, con «Ninguna»: pide diseño" 1 "necesita la sección" "## Función dueña de la regla
Ninguna: solo agrega una nota."
solo() { monta; g checkout -q -B solo base; mkdir -p "$R/$(dirname "$1")"; echo b > "$R/$1"; guarda 2026-01-01T12:00:00Z; }
solo lib/panic/panic.dart
caso "la app cambia una regla del pánico: frena" 1 "necesita la sección" "$DUENA"
caso "la app sin sección de dueña: aplica (no se da por «Ninguna»)" 1 "necesita la sección" "hola"
caso "C21 la app cambia código y declara «Ninguna: motivo»: ya no la libra" 1 "necesita la sección" "## Función dueña de la regla
- **Ninguna:** solo cambia un texto de ayuda."
caso "«Ninguna» y debajo una dueña: aplica" 1 "necesita la sección" "## Función dueña de la regla
- Ninguna: solo cambia un texto.
- Quién suena: lib/panic/panic.dart"
NINGUNA="## Función dueña de la regla
Ninguna: solo cambia un texto de ayuda."
for q in 'grant execute on function private.quien_esta(uuid) to anon;' 'create view public.v as select 1;' "update public.alert_rules set seen_by = '{}';" \
  "select cron.schedule('x', '* * * * *', 'select 1');" 'drop table public.t;'; do
  monta "" "$q"; caso "C8 migración con solo «${q:0:40}» y «Ninguna»: pide diseño" 1 "necesita la sección" "$NINGUNA"
done
for a in lib/widgets/ds.dart lib/screens/gate/g.dart lib/screens/super/s.dart; do
  solo "$a"; caso "C10 $a con una dueña: pide diseño" 1 "necesita la sección" "$DUENA"; caso "C10 $a con «Ninguna: motivo»: pide diseño igual" 1 "necesita la sección" "$NINGUNA"
done
solo lib/theme.dart; caso "C11 solo el tema de colores: libre" 0 "no aplica" "hola"
solo supabase/tests/x.sql; caso "C11 solo pruebas: libre" 0 "no aplica" "hola"
solo docs/x.md; caso "C11 solo documentos: libre" 0 "no aplica" "hola"

echo "--- El carril rápido: solo textos y aspecto (lo decide el código, no la descripción)"
# cambio <ruta> <antes> <después>: la base trae <antes> y el PR lo deja en <después>
cambio() { monta; g checkout -q -B solo base; mkdir -p "$R/$(dirname "$1")"
  printf '%s\n' "$2" > "$R/$1"; guarda 2026-01-01T09:10:00Z; g branch -f base
  printf '%s\n' "$3" > "$R/$1"; guarda 2026-01-01T12:00:00Z; }
W=lib/screens/admin/client_form.dart
rapido() { cambio "${4:-$W}" "$2" "$3"; caso "C22 $1: rápido" 0 "no aplica" "hola"; }
rojo() { cambio "${4:-$W}" "$2" "$3"; caso "C23 $1: rojo" 1 "necesita la sección" "$NINGUNA"; }
rapido "un texto de pantalla" "Text('Guardar')" "Text('Guardar cambios')"
rapido "un texto partido en dos renglones" "Text('Guardar')" "Text('Guardar '
  'cambios')"
rapido "título y ayuda" "F(title: 'a', hintText: 'b')" "F(title: 'c', hintText: 'd')"
rapido "solo el comentario del texto con dato" "Text('Hola \$nombre') // x" "Text('Buenas \$nombre') // y"
rapido "márgenes y letra" "P(padding: EdgeInsets.all(8), s: TextStyle(fontSize: 12), b: SizedBox(width: 4))" "P(padding: EdgeInsets.all(12), s: TextStyle(fontSize: 14), b: SizedBox(width: 6))"
rapido "color e ícono" "I(Icons.add, color: Colors.blue, c: Color(0xFF000000))" "I(Icons.edit, color: Colors.teal, c: Color(0xFF111111))"
rojo "un nombre de función de la base" "rpc('a_uno')" "rpc('a_dos')"
rojo "el dato que va dentro del texto" "Text('Hola \$nombre')" "Text('Hola \$otro')"
rojo "una condición" "if (a == 1) x();" "if (a == 2) x();"
rojo "una comparación con texto" "if (s == 'abierta') x();" "if (s == 'cerrada') x();"
rojo "un tiempo" "Duration(seconds: 30)" "Duration(seconds: 90)"
rojo "un tope que no es medida" "F(limit: 10)" "F(limit: 99)"
rojo "un botón menos" "C([a, b])" "C([a])"
rojo "color donde el color es la gravedad" "c = a.severity == 'red' ? Colors.red : Colors.orange;" "c = a.severity == 'red' ? Colors.orange : Colors.red;"
rojo "esconder con un color transparente" "B(color: Colors.blue)" "B(color: Colors.transparent)"
rojo "código escondido tras un comentario de bloque" "/* x */ f();" "/* x */ g();"
for a in lib/panic/x.dart lib/screens/guard/x.dart lib/screens/sites/shift_hours.dart lib/screens/sites/post_state.dart lib/screens/admin/escalation_call.dart; do
  rojo "un texto en $a" "Text('a b')" "Text('c d')" "$a"
done
rojo "un archivo nativo" "val a = 1" "val a = 2" android/app/src/main/kotlin/X.kt
monta; g checkout -q -B solo base; echo "Text('a')" > "$R/lib/widgets/nuevo.dart"; guarda 2026-01-01T12:00:00Z
caso "C24 un archivo nuevo de la app: rojo" 1 "necesita la sección" "$NINGUNA"
cambio lib/condominio/x.dart "a();" "b();"; caso "C25 solo Condominios con «Ninguna: motivo»: como antes, libre" 0 "no aplica" "$NINGUNA"

echo "--- 1.ª revisión (31 dic): solo lo nombrado va rápido, y «aspecto» no esconde ni invierte"
for a in lib/widgets/app_nav.dart lib/place.dart lib/screens/sites/site_form.dart lib/screens/super/company_rules_card.dart lib/screens/admin/justifications_view.dart lib/widgets/qr_scan_page.dart lib/algo_nuevo.dart; do
  rojo "C32 un texto en $a, que no está en la lista corta" "Text('a b')" "Text('c d')" "$a"
done
rojo "C33 un margen de 9000" "P(padding: EdgeInsets.fromLTRB(14, 0, 14, 14))" "P(padding: EdgeInsets.fromLTRB(9000, 0, 14, 14))"
rojo "C33 un ícono de tamaño 0" "Icon(Icons.add, size: 25)" "Icon(Icons.add, size: 0)"
rojo "C33 letra de tamaño 0" "TextStyle(fontSize: 14)" "TextStyle(fontSize: 0)"
rojo "C33 una caja que aplasta a su hijo" "SizedBox(height: 40, child: b)" "SizedBox(height: 2, child: b)"
rojo "C33 un tope llamado size" "traer(size: 50)" "traer(size: 20)"
rojo "C34 un texto vacío" "Text('Pedir auxilio')" "Text('')"
rojo "C34 el rótulo de un botón" "FilledButton(onPressed: f, child: Text('Confirmar'))" "FilledButton(onPressed: f, child: Text('Rectificar'))"
rojo "C34 label:" "F(label: 'Confirmar')" "F(label: 'Rectificar')"
rojo "C34 dos textos intercambiados" "C([Text('Confirmar'), Text('Rectificar')])" "C([Text('Rectificar'), Text('Confirmar')])"
rojo "C34 un dato con título fuera de una pieza de pantalla" "crear(title: 'norte')" "crear(title: 'sur')"
rojo "C35 color transparente por su número" "B(color: Color(0xFF0000FF))" "B(color: Color(0x000000FF))"
rojo "C35 Color.fromARGB" "B(color: Color.fromARGB(255, 0, 0, 0))" "B(color: Color.fromARGB(0, 0, 0, 0))"
rojo "C35 un color casi invisible" "B(color: Colors.black)" "B(color: Colors.black12)"
rojo "C36 colores invertidos en una condición" "c = grave ? Colors.red : Colors.green;" "c = grave ? Colors.green : Colors.red;"
rojo "C36 un texto dentro de un if" "C([if (x) Text('Sí llegó')])" "C([if (x) Text('No llegó')])"
rojo "C36 un texto dentro de un switch" "f(e) => switch (e) { 1 => Text('Abierta'), _ => Text('x y') };" "f(e) => switch (e) { 1 => Text('Cerrada'), _ => Text('x y') };"
rojo "C36 la comparación que decide un margen" "P(padding: EdgeInsets.all(n > 5 ? 8 : 0))" "P(padding: EdgeInsets.all(n > 9 ? 8 : 0))"
rojo "C36 comparar contra un color, fuera de un if" "F(c == Colors.red)" "F(c == Colors.green)"
rojo "C36 comparar contra un ícono" "F(x == Icons.add)" "F(x == Icons.edit)"
rapido "C37 un margen y un ícono razonables dentro de una pieza" "W build(BuildContext c) => Card(child: Padding(padding: EdgeInsets.all(8), child: Icon(Icons.add, size: 20)));" "W build(BuildContext c) => Card(child: Padding(padding: EdgeInsets.all(12), child: Icon(Icons.add, size: 24)));"

echo "--- 1.ª revisión: el orden no se borra"
antes_en() { monta; g checkout -q -B solo base; mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "$2" > "$R/$1"; guarda 2026-01-01T09:30:00Z
  mkdir -p "$R/docs/disenos" "$R/supabase/tests" "$R/supabase/migrations"; printf '%s\n' "$DISENO" > "$R/$RUTA"; printf '%s\n' '-- C1 y C2' > "$R/supabase/tests/puesto.sql"; guarda 2026-01-01T10:00:00Z
  comenta 1 2026-01-01T11:00:00Z "Diseño: PASA $RUTA $(huella)"; }
antes_en supabase/migrations/2_b.sql "$SQL"; g mv supabase/migrations/2_b.sql supabase/migrations/3_b.sql; guarda 2026-01-01T12:00:00Z
caso "C38 la migración escrita antes solo se renombra: frena" 1 "Se programó antes" "$APRUEBA"
antes_en lib/panic/n.dart "regla();"; g mv lib/panic/n.dart lib/panic/m.dart; printf '%s\n' "$SQL" > "$R/supabase/migrations/2_b.sql"; guarda 2026-01-01T12:00:00Z
caso "C38 el .dart del pánico escrito antes solo se renombra: frena" 1 "Se programó antes" "$APRUEBA"
lateral() { antes_en supabase/migrations/2_b.sql "$SQL"; g checkout -q -b lado base; mkdir -p "$R/lib/widgets"; echo z > "$R/lib/widgets/z.dart"; guarda 2026-01-01T11:10:00Z; g rm -q lib/widgets/z.dart; guarda 2026-01-01T11:20:00Z; }
lateral; g merge --no-edit solo; caso "C39 una rama lateral que pone y quita no borra la memoria: frena" 1 "Se programó antes" "$APRUEBA"
lateral; g checkout -q solo; g merge --no-edit lado; caso "C39 la principal une la lateral: frena" 1 "Se programó antes" "$APRUEBA"
monta; echo '# otro' > "$R/docs/disenos/otro.md"; guarda 2026-01-01T12:30:00Z
caso "C40 un diseño tocado y no listado: frena" 1 "otro.md" "$APRUEBA"

echo "--- La aprobación"
con_comentario() { monta; comenta 1 "$1" "$2" "${3:-OWNER}"; }
monta; caso "sin enlace: frena" 1 "falta el enlace" "## Diseño aprobado
- $RUTA, aprobado"
caso "enlace a un comentario que no existe: frena" 1 "no existe en este repositorio" "## Diseño aprobado
- $RUTA: $(enlace 99)"
caso "enlace a otro repositorio: frena" 1 "falta el enlace" "## Diseño aprobado
- $RUTA: https://github.com/otro/repo/pull/1#issuecomment-1"
con_comentario 2026-01-01T11:00:00Z "Diseño: NO PASA $RUTA $(huella)"; caso "el comentario dice NO PASA: frena" 1 "Ningún comentario" "$APRUEBA"
con_comentario 2026-01-01T11:00:00Z "Me gusta, pasa."; caso "comentario sin la huella: frena" 1 "Ningún comentario" "$APRUEBA"
con_comentario 2026-01-01T11:00:00Z "Diseño: PASA docs/disenos/otro.md $(huella)"; caso "aprueba otro diseño: frena" 1 "Ningún comentario" "$APRUEBA"
monta; H=$(huella); con_comentario 2026-01-01T11:00:00Z "Diseño: PASA $RUTA $H" NONE; caso "lo escribió un extraño: frena" 1 "sin permiso" "$APRUEBA"
con_comentario 2026-01-01T13:00:00Z "Diseño: PASA $RUTA $H"; caso "aprobado (o editado) después de programar: frena" 1 "Se programó antes" "$APRUEBA"
for NUM in 224 225 226; do con_comentario 2026-01-01T13:00:00Z "Diseño: PASA $RUTA $H"
caso "C16 PR $NUM, ya programado cuando nació la regla: no se mira el orden" 0 "existe, está aprobado" "$APRUEBA"
caso "C16 PR $NUM sin diseño: frena igual" 1 "necesita la sección" "hola"; done; NUM=300
con_comentario 2026-01-01T06:00:00-05:00 "Diseño: PASA $RUTA $H"; caso "otra zona horaria: pasa" 0 "existe, está aprobado" "$APRUEBA"
RENGLON="Diseño: PASA $RUTA $H"
con_comentario 2026-01-01T11:00:00Z "$RENGLON


---
_Generated by [Claude Code](https://claude.ai/code)_"; caso "C4 el renglón y la firma automática: pasa" 0 "existe, está aprobado" "$APRUEBA"
for t in "> $RENGLON
No, NO PASA: faltan casos." "> $RENGLON" "\`\`\`
$RENGLON
\`\`\`" "$RENGLON
Diseño: NO PASA $RUTA $H" "Revisado, me gusta.
$RENGLON" "**$RENGLON**"; do
  con_comentario 2026-01-01T11:00:00Z "$t"; caso "C3 el renglón dentro de «$(tr '\n' ' ' <<<"${t:0:22}")…»: frena" 1 "Ningún comentario" "$APRUEBA"
done
PR=299 con_comentario 2026-01-01T11:00:00Z "$RENGLON"; caso "C2 el comentario es de otro PR: frena" 1 "es de otro PR" "$APRUEBA"
monta; echo "- C3: otro guarda recibe. supabase/tests/puesto.sql" >> "$R/$RUTA"; guarda 2026-01-01T13:00:00Z
caso "el diseño cambió después de aprobarse: frena" 1 "como está ahora" "$APRUEBA"
echo '-- C3' >> "$R/supabase/tests/puesto.sql"; guarda 2026-01-01T13:30:00Z
comenta 2 2026-01-01T14:00:00Z "Diseño: PASA $RUTA $(huella)"
caso "el cambio aprobado de nuevo, con las dos aprobaciones: pasa" 0 "existe, está aprobado" "$APRUEBA y $(enlace 2)"
caso "solo la segunda aprobación: parece programado antes, frena" 1 "Se programó antes" "## Diseño aprobado
- $RUTA: $(enlace 2)"

# amplia <texto en vez de «## Casos»> <hora> <hora del PASA>: cambia el diseño, lo sube y lo aprueba con el comentario 2
amplia() { python3 - "$R/$RUTA" "$1" <<'PY'
import sys
t = open(sys.argv[1]).read(); open(sys.argv[1], "w").write(t.replace("## Casos", sys.argv[2] + "\n## Casos"))
PY
  guarda "$2"; comenta 2 "$3" "Diseño: PASA $RUTA $(huella)"; }
nueva() { echo 'create function private.nueva() returns int language sql as $$ select 1 $$;' > "$R/supabase/migrations/3_c.sql"; guarda "$1"; }
MAS='## Qué más cambia
- `private.nueva`, para avisar.'
monta; nueva 2026-01-01T12:30:00Z; amplia "$MAS" 2026-01-01T13:00:00Z 2026-01-01T14:00:00Z
caso "C6 función programada, y el diseño que la nombra aprobado después: frena" 1 "private.nueva. se programó antes" "$APRUEBA y $(enlace 2)"
monta; amplia "$MAS" 2026-01-01T13:00:00Z 2026-01-01T14:00:00Z; nueva 2026-01-01T15:00:00Z
caso "C7 diseño ampliado, aprobado y después programada: pasa" 0 "existe, está aprobado" "$APRUEBA y $(enlace 2)"
# temprano <diseño flojo>: se aprueba a las 11, se programa a las 12, y el bueno se aprueba a las 14
temprano() { monta "$1"; printf '%s\n' "$DISENO" > "$R/$RUTA"; guarda 2026-01-01T13:00:00Z; comenta 2 2026-01-01T14:00:00Z "Diseño: PASA $RUTA $(huella)"; }
temprano '# vacio'; caso "C5 aprobado un diseño vacío y el bueno después de programar: frena" 1 "Se programó antes" "$APRUEBA y $(enlace 2)"
temprano '## Causa raíz
causa
## Función dueña de la regla
dueña
## Qué se borra
nada
## Casos
casos'; caso "C19 aprobada una palabra por sección y el bueno después: frena" 1 "Se programó antes" "$APRUEBA y $(enlace 2)"
# H2: una función escrita dentro del commit que une app-login, antes de aprobar el diseño que la nombra.
une() { g branch -f otra base; g checkout -q otra; echo b > "$R/otro.md"; guarda 2026-01-01T09:30:00Z; g branch -f base; g checkout -q -; g merge -q --no-ff --no-commit otra; }
rama() { g checkout -q -B rama; }
monta; rama; une; nueva 2026-01-01T12:30:00Z; amplia "$MAS" 2026-01-01T13:00:00Z 2026-01-01T14:00:00Z
caso "H2 función escrita en un commit de unión antes de aprobarse: frena" 1 "private.nueva. se programó antes" "$APRUEBA y $(enlace 2)"
monta; rama; une; guarda 2026-01-01T10:30:00Z; caso "H2 una unión limpia antes del PASA no cuenta como programar: pasa" 0 "existe, está aprobado" "$APRUEBA"
# Otro PR ya publicó el diseño y su código; este vuelve a cambiar la misma función sin diseño nuevo.
monta; g branch -f base; echo 'create or replace function private.quien_esta(p uuid) returns int language sql as $$ select 9 $$;
drop function private.copia_vieja(uuid);' > "$R/supabase/migrations/4_d.sql"; guarda 2026-02-01T12:00:00Z
caso "C1 diseño y PASA de un PR ya fusionado: frena" 1 "ya estaba publicado" "$APRUEBA"

echo "--- Varios diseños en un PR"
R2=docs/disenos/aviso.md
D2="${DISENO//puesto/aviso}"; D2="${D2//quien_esta/quien_oye}"; D2="${D2//copia_vieja/copia_dos}"; D2="${D2//aviso.sql/puesto.sql}"
# dos <hora del segundo PASA> <hora del código>
dos() { monta; g checkout -q -B solo base; mkdir -p "$R/docs/disenos" "$R/supabase/tests"; printf '%s\n' "$DISENO" > "$R/$RUTA"; printf '%s\n' "$D2" > "$R/$R2"; guarda 2026-01-01T10:00:00Z
  comenta 1 2026-01-01T11:00:00Z "Diseño: PASA $RUTA $(huella)"; comenta 2 "$1" "Diseño: PASA $R2 $(git -C "$R" rev-parse "HEAD:$R2")"
  printf '%s\n' "$SQL" 'create function private.quien_oye(p uuid) returns int language sql as $$ select 1 $$;' 'drop function private.copia_dos(uuid);' > "$R/supabase/migrations/2_b.sql"
  printf '%s\n' '-- C1 y C2' > "$R/supabase/tests/puesto.sql"; guarda "$2"; }
AMBOS="## Diseño aprobado
- $RUTA: $(enlace 1)
- $R2: $(enlace 2)"
dos 2026-01-01T11:30:00Z 2026-01-01T12:00:00Z; caso "C26 dos diseños aprobados antes del código: pasa" 0 "existe, está aprobado" "$AMBOS"
dos 2026-01-01T13:00:00Z 2026-01-01T12:00:00Z; caso "C27 el segundo se aprobó después del código: frena" 1 "Se programó antes" "$AMBOS"
dos 2026-01-01T11:30:00Z 2026-01-01T12:00:00Z; caso "C28 uno de los dos sin aprobación: frena" 1 "Diseño: PASA $R2" "## Diseño aprobado
- $RUTA: $(enlace 1)
- $R2"

echo "--- Se programó antes: la salida sin reescribir la historia"
# salida <hora del PASA>: código 09:30, se quita a las 10:30, diseño aprobado, y se vuelve a poner a las 12
salida() { monta; g checkout -q -B solo base; mkdir -p "$R/supabase/migrations"; printf '%s\n' "$SQL" > "$R/supabase/migrations/2_b.sql"; guarda 2026-01-01T09:30:00Z
  g rm -q supabase/migrations/2_b.sql; guarda 2026-01-01T09:40:00Z
  mkdir -p "$R/docs/disenos" "$R/supabase/tests" "$R/supabase/migrations"
  printf '%s\n' "$DISENO" > "$R/$RUTA"; guarda 2026-01-01T10:00:00Z; comenta 1 "$1" "Diseño: PASA $RUTA $(huella)"
  printf '%s\n' "$SQL" > "$R/supabase/migrations/2_b.sql"; printf '%s\n' '-- C1 y C2' > "$R/supabase/tests/puesto.sql"; guarda 2026-01-01T12:00:00Z; }
salida 2026-01-01T11:00:00Z; caso "C29 quitado, aprobado y vuelto a poner: pasa" 0 "existe, está aprobado" "$APRUEBA"
salida 2026-01-01T13:00:00Z; caso "C30 vuelto a poner antes del PASA: frena" 1 "Se programó antes" "$APRUEBA"
monta; g checkout -q -B solo base; printf '%s\n' "$SQL" > "$R/supabase/migrations/2_b.sql"; guarda 2026-01-01T09:30:00Z
mkdir -p "$R/docs/disenos" "$R/supabase/tests"; printf '%s\n' "$DISENO" > "$R/$RUTA"; printf '%s\n' '-- C1 y C2' > "$R/supabase/tests/puesto.sql"; guarda 2026-01-01T10:00:00Z; comenta 1 2026-01-01T11:00:00Z "Diseño: PASA $RUTA $(huella)"
caso "C31 sin quitar el código, sigue frenado" 1 "Se programó antes" "$APRUEBA"

echo "--- El código no se sale del diseño"
extra() { monta "" "$SQL
$1"; }
for q in 'create function private.otra() returns int language sql as $$ select 1 $$;' 'create function suelta() returns int language sql as $$ select 1 $$;' \
  'grant select on public.permisos to anon;' 'create view public.v as select 1;' 'drop table public.permisos;' 'drop function private.quien_esta(uuid), private.otra();' \
  'drop function if exists private.otra();' 'create policy leer on public.t for select using (true);' 'drop policy "ver todo" on public.t;' \
  'create trigger avisar before insert on public.t for each row execute function private.x();' 'alter table public.t add constraint uno_solo check (a > 0);' \
  'create unique index uno_abierto on public.t (a);'; do
  extra "$q"; caso "C9 la migración trae «${q:0:45}» y el diseño no lo nombra: frena" 1 "ningún diseño aprobado lo nombra" "$APRUEBA"
done
extra '-- create function private.comentada() returns int
create function pg_temp.ayuda() returns int language sql as $$ select 1 $$;'; caso "lo comentado y lo temporal no cuentan: pasa" 0 "existe, está aprobado" "$APRUEBA"
extra 'create function private.quien_esta_ya() returns int language sql as $$ select 1 $$;'; caso "C12 un nombre que solo empieza igual no cuenta como nombrado: frena" 1 "lo nombra" "$APRUEBA"
NOTA="${DISENO/lo deduce/no se toca \`private.otra\`; lo deduce}"; monta "$NOTA" "$SQL
create function private.otra() returns int language sql as \$\$ select 1 \$\$;"; caso "C12 «no se toca private.otra» en la causa no cuenta como nombrarla: frena" 1 "lo nombra" "$APRUEBA"
monta "${DISENO/\#\# Casos/## Qué más cambia
- \`public.suelta\`, para avisar.
## Casos}" "$SQL
create function suelta() returns int language sql as \$\$ select 1 \$\$;
create function pg_temp.ayuda() returns int language sql as \$\$ select 1 \$\$;"; caso "C20 suelta y public.suelta son el mismo nombre, y pg_temp no cuenta: pasa" 0 "existe, está aprobado" "$APRUEBA"
CORTO='## Causa raíz
La ficha del sitio no tiene dónde guardar una nota.
## Función dueña de la regla
Ninguna: solo agrega una columna sin condiciones.
## Qué se borra
Nada: no hay otra nota en la base.
## Qué más cambia
- La tabla `public.t`, columna `nota`.
## Casos
- C1: la nota se guarda y se lee. `supabase/tests/puesto.sql`'
monta "$CORTO" 'alter table public.t add column nota text;'; caso "C18 solo agrega una columna, con diseño corto aprobado: pasa" 0 "existe, está aprobado" "$APRUEBA"
FILAS="update public.alert_rules set seen_by = '{}' where kind = 'x';"
monta "$CORTO" "$FILAS"; caso "C17 solo escribe filas, después del PASA: pasa" 0 "existe, está aprobado" "$APRUEBA"
monta "$CORTO" 'alter table public.t add column nota text;'; printf '%s\n' "$DISENO" "## Qué más cambia
- La tabla \`public.t\`, columna \`nota\`." > "$R/$RUTA"; guarda 2026-01-01T13:00:00Z
comenta 2 2026-01-01T14:00:00Z "Diseño: PASA $RUTA $(huella)"; printf '%s\n' "$SQL" > "$R/supabase/migrations/3_c.sql"; guarda 2026-01-01T15:00:00Z
caso "H3 empezó con «Ninguna» y una columna, y amplió bien su diseño: pasa" 0 "existe, está aprobado" "$APRUEBA y $(enlace 2)"
monta "${DISENO/- Quién está/- **Quién está**}" "$SQL
grant select on all tables in schema public to anon;"; caso "H1 permiso a todo el esquema, y el diseño solo trae asteriscos: frena" 1 "toca .public" "$APRUEBA"
monta "$CORTO" "$FILAS"
comenta 1 2026-01-01T13:00:00Z "Diseño: PASA $RUTA $(huella)"; caso "C17 solo escribe filas, antes del PASA: frena" 1 "Se programó antes" "$APRUEBA"
monta "" "${SQL%%$'\n'*}"; caso "el diseño dice que se borra y nadie lo toca: frena" 1 "se borra o se quita" "$APRUEBA"
monta "${DISENO/, que respondía lo mismo./ y la copia de \`lib/panic/panic.dart\`.}"; caso "dice que quita algo de un archivo que el PR no toca: frena" 1 "no toca ese archivo" "$APRUEBA"

echo "--- El diseño"
sin() { monta "$(printf '%s' "$DISENO" | sed "s/^## $1.*/## Otra cosa/")"; caso "sin la sección $1: frena" 1 'no trae la sección' "$APRUEBA"; }
sin "Causa"; sin "Función"; sin "Qué se borra"; sin "Casos"
cambia() { monta "${DISENO/"$1"/"$2"}"; }
cambia '`private.quien_esta`' 'la de siempre'; caso "la dueña no existe: frena" 1 "Función dueña" "$APRUEBA"
cambia '| C2 |' '| Otro |'; caso "caso sin número: frena" 1 "le falta su número" "$APRUEBA"
cambia '| C2 |' '| C1 |'; caso "número repetido: frena" 1 "repetido" "$APRUEBA"
cambia '| C2 |' '| C9 |'; caso "la prueba no menciona el caso: frena" 1 "no menciona C9" "$APRUEBA"
cambia '| C2 | Nadie llega |' '| C2 | |'; caso "C13 un caso que no dice qué tiene que pasar: frena" 1 "caso C2: no dice" "$APRUEBA"
cambia 'Nadie llega | `supabase/tests/puesto.sql`' 'Nadie llega | se prueba a mano'; caso "caso sin prueba: frena" 1 "caso C2: no nombra" "$APRUEBA"
cambia 'Nadie llega | `supabase/tests/puesto.sql`' 'Nadie llega | `supabase/tests/no.sql`'; caso "prueba que no existe: frena" 1 "caso C2: no nombra" "$APRUEBA"
# La prueba de una función de servidor vale en "Casos", al aprobar (todavía puede no existir) y al revisar (ya existe).
con_archivo() { mkdir -p "$R/$(dirname "$1")"; echo '// C1 y C2' > "$R/$1"; guarda 2026-01-01T12:30:00Z; }
prueba_c2() { cambia 'Nadie llega | `supabase/tests/puesto.sql`' "Nadie llega | \`$1\`"; }
F=supabase/functions/send-push
prueba_c2 $F/mensaje_test.ts; con_archivo $F/mensaje_test.ts; caso "caso probado junto a su función de servidor: pasa" 0 "existe, está aprobado" "$APRUEBA"
prueba_c2 $F/mensaje_test.ts; caso "la prueba de la función no se escribió: frena" 1 "caso C2: no nombra" "$APRUEBA"
for f in $F/index.ts $F/mensaje.ts supabase/functions/suelta_test.ts \
  supabase/functions/./suelta_test.ts supabase/functions/.oculta/a_test.ts; do
  prueba_c2 $f; con_archivo $f; caso "caso que nombra $f como prueba: frena" 1 "caso C2: no nombra" "$APRUEBA"
done
monta "$(cat "$RAIZ/docs/disenos/PLANTILLA.md")"; caso "la plantilla sin llenar: frena" 1 "o está vacía" "$APRUEBA"

echo "--- Texto ajeno"
monta "$DISENO"; caso "una ruta que se sale del repositorio: frena" 1 "necesita la sección" "## Diseño aprobado
- docs/disenos/../../../etc/passwd.md $(enlace 1)"
cambia '| C2 |' '| ::error::x $(touch '"$T"'/ejecutado) |'; caso "órdenes dentro del diseño: no se ejecutan" 1 "le falta su número" "$APRUEBA"
n=$((n+1)); if [ -e "$T/ejecutado" ] || grep -v '^::error::' "$T/salida" | grep -q '^::'; then echo "MAL  se ejecutó o se repitió una orden"; mal=1; else echo "ok   nada se ejecutó ni se repitió"; fi

[ "$mal" = 0 ] && echo "Diseño aprobado: los $n casos como se esperaba."
exit "$mal"
