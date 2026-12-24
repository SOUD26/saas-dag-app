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
# comenta <id> <hora de edición> <texto> [asociación]
comenta() { python3 -c 'import json,sys; json.dump({"body":sys.argv[3],"updated_at":sys.argv[2],"author_association":sys.argv[4]}, open(sys.argv[5]+"/"+sys.argv[1]+".json","w"))' "$1" "$2" "$3" "${4:-OWNER}" "$C"; }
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
  comenta 1 2026-01-01T11:00:00Z "Revisado.
Diseño: PASA $RUTA $(huella)"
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
caso "una migración que solo agrega una columna, sin dueña: no aplica" 0 "no aplica" "## Función dueña de la regla
Ninguna: solo agrega una nota."
solo() { monta; g checkout -q -B solo base; mkdir -p "$R/docs"; echo b > "$R/$1"; guarda 2026-01-01T12:00:00Z; }
solo lib/panic/panic.dart
caso "la app cambia una regla del pánico: frena" 1 "necesita la sección" "$DUENA"
caso "la app sin sección de dueña: aplica (no se da por «Ninguna»)" 1 "necesita la sección" "hola"
caso "la app y declara «Ninguna: motivo»: no aplica" 0 "no aplica" "## Función dueña de la regla
- **Ninguna:** solo cambia un texto de ayuda."
caso "«Ninguna» y debajo una dueña: aplica" 1 "necesita la sección" "## Función dueña de la regla
- Ninguna: solo cambia un texto.
- Quién suena: lib/panic/panic.dart"
solo lib/widgets/ds.dart; caso "solo piezas de pantalla: no aplica" 0 "no aplica" "$DUENA"
solo docs/x.md; caso "solo documentos: no aplica" 0 "no aplica" "hola"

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
NUM=225; caso "PR ya programado cuando nació la regla: no se mira el orden" 0 "existe, está aprobado" "$APRUEBA"
caso "PR ya programado, sin diseño: frena igual" 1 "necesita la sección" "hola"; NUM=300
con_comentario 2026-01-01T06:00:00-05:00 "**Diseño: PASA** \`$RUTA\` \`$H\`"; caso "otra zona horaria, en negrita y con comillas: pasa" 0 "existe, está aprobado" "$APRUEBA"
monta; echo "- C3: otro. supabase/tests/puesto.sql" >> "$R/$RUTA"; guarda 2026-01-01T13:00:00Z
caso "el diseño cambió después de aprobarse: frena" 1 "como está ahora" "$APRUEBA"
echo '-- C3' >> "$R/supabase/tests/puesto.sql"; guarda 2026-01-01T13:30:00Z
comenta 2 2026-01-01T14:00:00Z "Diseño: PASA $RUTA $(huella)"
caso "el cambio aprobado de nuevo, con las dos aprobaciones: pasa" 0 "existe, está aprobado" "$APRUEBA y $(enlace 2)"
caso "solo la segunda aprobación: parece programado antes, frena" 1 "Se programó antes" "## Diseño aprobado
- $RUTA: $(enlace 2)"

echo "--- El código no se sale del diseño"
extra() { monta "" "$SQL
$1"; }
for q in 'create function private.otra() returns int language sql as $$ select 1 $$;' 'create function suelta() returns int language sql as $$ select 1 $$;' \
  'drop function if exists private.otra();' 'create policy leer on public.t for select using (true);' 'drop policy "ver todo" on public.t;' \
  'create trigger avisar before insert on public.t for each row execute function private.x();' 'alter table public.t add constraint uno_solo check (a > 0);' \
  'create unique index uno_abierto on public.t (a);'; do
  extra "$q"; caso "la migración trae «${q:0:45}» y el diseño no lo nombra: frena" 1 "el diseño aprobado no lo nombra" "$APRUEBA"
done
extra '-- create function private.comentada() returns int
create function pg_temp.ayuda() returns int language sql as $$ select 1 $$;'; caso "lo comentado y lo temporal no cuentan: pasa" 0 "existe, está aprobado" "$APRUEBA"
extra 'create function private.quien_esta_ya() returns int language sql as $$ select 1 $$;'; caso "un nombre que solo empieza igual no cuenta como nombrado: frena" 1 "no lo nombra" "$APRUEBA"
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
cambia 'Nadie llega | `supabase/tests/puesto.sql`' 'Nadie llega | se prueba a mano'; caso "caso sin prueba: frena" 1 "caso C2: no nombra" "$APRUEBA"
cambia 'Nadie llega | `supabase/tests/puesto.sql`' 'Nadie llega | `supabase/tests/no.sql`'; caso "prueba que no existe: frena" 1 "caso C2: no nombra" "$APRUEBA"
monta "$(cat "$RAIZ/docs/disenos/PLANTILLA.md")"; caso "la plantilla sin llenar: frena" 1 "o está vacía" "$APRUEBA"

echo "--- Texto ajeno"
monta "$DISENO"; caso "una ruta que se sale del repositorio: frena" 1 "necesita la sección" "## Diseño aprobado
- docs/disenos/../../../etc/passwd.md $(enlace 1)"
cambia '| C2 |' '| ::error::x $(touch '"$T"'/ejecutado) |'; caso "órdenes dentro del diseño: no se ejecutan" 1 "le falta su número" "$APRUEBA"
n=$((n+1)); if [ -e "$T/ejecutado" ] || grep -v '^::error::' "$T/salida" | grep -q '^::'; then echo "MAL  se ejecutó o se repitió una orden"; mal=1; else echo "ok   nada se ejecutó ni se repitió"; fi

[ "$mal" = 0 ] && echo "Diseño aprobado: los $n casos como se esperaba."
exit "$mal"
