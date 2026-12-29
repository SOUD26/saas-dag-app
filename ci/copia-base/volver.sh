#!/usr/bin/env bash
# Vuelve atrás una base QUE YA TIENE COSAS: deja public, private y la lista de migraciones exactamente como en la copia.
# Todo en una sola transacción: si algo falla, la base queda como estaba. Lo escrito después de la copia SE PIERDE.
# No toca las cuentas (auth) ni las fotos (storage); de storage solo repone los permisos que dependen de nuestras funciones.
# Uso, dentro de la imagen postgres:17: PGURL=... PGPASSWORD=... CONFIRMO=<trozo de la dirección> volver.sh <carpeta de la copia>
# Pasos completos: docs/copia-de-la-base.md
set -euo pipefail
aqui="$(cd "$(dirname "$0")" && pwd)"; dir="$(cd "$1" && pwd)"; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
. "$aqui/errores.sh"
[ -n "${CONFIRMO:-}" ] && [[ "$PGURL" == *"$CONFIRMO"* ]] || { echo "Falta CONFIRMO con el nombre del proyecto que se va a reemplazar" >&2; exit 1; }
# De la copia: todo lo de los tres esquemas y los permisos de storage.objects. Los permisos de fábrica de supabase_admin siguen puestos.
pg_restore -l "$dir/base.dump" | grep -E '^[0-9]+; [0-9]+ [0-9]+ ([A-Z ]+ (public|private|supabase_migrations) |(SCHEMA|ACL|COMMENT) - (SCHEMA )?(public|private|supabase_migrations) |POLICY storage objects )' \
  | grep -vE 'DEFAULT ACL .* supabase_admin$' > "$tmp/lista"
pg_restore -L "$tmp/lista" -f "$tmp/base.sql" "$dir/base.dump"
{ cat <<'S'
set client_min_messages = error; set lock_timeout = '30s'; set statement_timeout = 0;
select cron.unschedule(jobid) from cron.job;
select format('drop policy %I on storage.objects', policyname) from pg_policies where schemaname = 'storage' and tablename = 'objects' \gexec
drop schema public, private, supabase_migrations cascade;
S
  cat "$tmp/base.sql"; echo "reset search_path;"; cat "$dir/aparte.sql" "$dir/relojes.sql" "$dir/encender.sql"; } > "$tmp/todo.sql"
psql "$PGURL" -X -q -1 -v ON_ERROR_STOP=1 -o /dev/null -f "$tmp/todo.sql" 2>"$tmp/err" || falla "No se volvió atrás; la base quedó como estaba" "$tmp/err"
psql "$PGURL" -X -q -v ON_ERROR_STOP=1 -f "$aqui/huellas.sql" > "$tmp/ahora" 2>"$tmp/err" || falla "Volvió, pero no se pudo comparar" "$tmp/err"
nuestras() { grep -E '^[a-z-]+\|(public|private|supabase_migrations)\.|^politica\|storage\.objects |^(en-vivo|disparador-evento|reloj)\|' "$1" | sort; }
if diff <(nuestras "$dir/huellas.txt") <(nuestras "$tmp/ahora") > "$tmp/dif"; then echo "Volvió igual a la copia: $(nuestras "$tmp/ahora" | wc -l) cosas comparadas."
else echo "NO quedó igual: $(wc -l < "$tmp/dif") líneas distintas"; cut -d'|' -f1-3 "$tmp/dif" | head -40; exit 1; fi
