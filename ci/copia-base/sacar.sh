#!/usr/bin/env bash
# Copia completa de una base, solo leyendo. Corre dentro de la imagen postgres:17 (la base es 17).
# Uso: PGURL=... PGPASSWORD=... sacar.sh <carpeta de salida>
# Deja: base.dump (estructura, datos y permisos), aparte.sql y relojes.sql (lo que pg_dump no saca por no ser de un esquema),
#       encender.sql (los relojes que estaban activos), roles.sql (sin claves), extensiones.csv, ajustes.csv y huellas.txt.
# Todo sale del mismo instante: una transacción `read only` comparte su foto con pg_dump, que abre la suya también `read only`.
# Escribir en la base no es que el guion no lo pida: Postgres lo rechaza.
set -euo pipefail
aqui="$(cd "$(dirname "$0")" && pwd)"; sal="$1"; mkdir -p "$sal"
. "$aqui/errores.sh"
esquemas=(-n public -n private -n supabase_migrations -n auth -n storage)
coproc F { psql "$PGURL" -X -qAt -v ON_ERROR_STOP=1 2>"$sal/.err"; }
pid=$F_PID
echo "begin isolation level repeatable read read only; select pg_export_snapshot();" >&"${F[1]}"
read -r -t 60 foto <&"${F[0]}" || { falla "No se pudo abrir la lectura" "$sal/.err"; }
pg_dump "$PGURL" -Fc --snapshot="$foto" --lock-wait-timeout=20s "${esquemas[@]}" -f "$sal/base.dump" 2>"$sal/.err2" || falla "Falló la copia" "$sal/.err2"
{ echo "\\o $sal/huellas.txt"; echo "\\i $aqui/huellas.sql"; echo "\\pset fieldsep ''"
  sed "s#:sal#$sal#g" "$aqui/aparte.sql"
  echo "\\o"; echo "rollback;"; echo "\\q"; } >&"${F[1]}"
wait "$pid" || falla "Falló la lectura de huellas" "$sal/.err"
rm -f "$sal/.err" "$sal/.err2"
[ -s "$sal/base.dump" ] && [ "$(grep -c '^tabla|' "$sal/huellas.txt")" -gt 0 ] && [ -s "$sal/relojes.sql" ] && [ -s "$sal/roles.sql" ]
