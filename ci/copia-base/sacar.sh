#!/usr/bin/env bash
# Copia completa de una base, solo leyendo. Corre dentro de la imagen postgres:17 (la base es 17).
# Uso: PGURL=... PGPASSWORD=... sacar.sh <carpeta de salida>
# Deja: base.dump (estructura, datos y permisos), roles.sql (sin claves), relojes.csv, extensiones.csv y huellas.txt.
# Todo sale del mismo instante: una transacción de solo lectura comparte su foto con pg_dump.
# No van: el historial de corridas de los relojes, la cola de net, ni vault (solo se abre con la llave de Supabase).
set -euo pipefail
aqui="$(cd "$(dirname "$0")" && pwd)"; sal="$1"; mkdir -p "$sal"
export PGOPTIONS="${PGOPTIONS:-}"
esquemas=(-n public -n private -n supabase_migrations -n auth -n storage)
coproc F { psql "$PGURL" -X -qAt -v ON_ERROR_STOP=1 2>"$sal/.err"; }
pid=$F_PID
# read write solo deja crear la vista temporal de huellas.sql; ninguna orden toca una tabla de la base.
echo "begin isolation level repeatable read; select pg_export_snapshot();" >&"${F[1]}"
read -r -t 60 foto <&"${F[0]}" || { echo "No se pudo abrir la lectura" >&2; exit 1; }
pg_dump "$PGURL" -Fc --snapshot="$foto" --lock-wait-timeout=20s "${esquemas[@]}" -f "$sal/base.dump"
{ echo "\\o $sal/huellas.txt"; echo "\\i $aqui/huellas.sql"
  echo "\\o $sal/relojes.csv"; echo "copy (select jobname, schedule, command, active from cron.job order by jobname) to stdout csv header;"
  echo "\\o $sal/extensiones.csv"; echo "copy (select e.extname, n.nspname, e.extversion from pg_catalog.pg_extension e join pg_catalog.pg_namespace n on n.oid = e.extnamespace order by 1) to stdout csv header;"
  echo "\\o"; echo "rollback;"; echo "\\q"; } >&"${F[1]}"
wait "$pid" || { echo "Falló la lectura de huellas" >&2; grep -m1 ERROR "$sal/.err" | cut -c1-200 >&2; exit 1; }
rm -f "$sal/.err"
pg_dumpall -d "$PGURL" --roles-only --no-role-passwords -f "$sal/roles.sql"
[ -s "$sal/base.dump" ] && [ "$(grep -c '^tabla|' "$sal/huellas.txt")" -gt 0 ] && [ "$(wc -l < "$sal/relojes.csv")" -gt 1 ]
