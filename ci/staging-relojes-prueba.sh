#!/usr/bin/env bash
# Prueba de ci/staging-relojes.sql en el Postgres del chequeo (PGURL), con una tabla cron.job de mentira,
# y de que ci/staging-relojes.sh se niega si la dirección no es la del staging.
set -euo pipefail
PGURL="${PGURL:?falta PGURL}"
AQUI="$(cd "$(dirname "$0")" && pwd)"
fallas=0
sql() { psql "$PGURL" -qAt -v ON_ERROR_STOP=1 -c "$1"; }
relojes() { psql "$PGURL" -qAt -v accion="$1" -f "$AQUI/staging-relojes.sql" >/dev/null; }
espera() { # nombre, relojes que deben quedar prendidos
  local hay; hay="$(sql "select coalesce(string_agg(jobname, ' ' order by jobname), '') from cron.job where active")"
  if [ "$hay" = "$2" ]; then echo "ok: $1"; else echo "FALLA: $1 -> prendidos [$hay], se esperaba [$2]"; fallas=1; fi
}
sql "drop schema if exists staging_ci cascade; drop schema if exists cron cascade; create schema cron;
  create table cron.job(jobid bigserial primary key, jobname text unique, schedule text, active boolean not null default true);
  create function cron.alter_job(job_id bigint, schedule text default null, command text default null, database text default null,
    username text default null, active boolean default null) returns void language sql
    as 'update cron.job j set active = coalesce(\$6, j.active) where j.jobid = \$1';
  insert into cron.job(jobname, schedule) values ('cron-watch','56 seconds'), ('limpieza','23 8 * * *'), ('marcas','17 * * * *'),
    ('panico','30 seconds'), ('push','* * * * *'), ('turnos','*/5 * * * *');" 2>/dev/null
CORRIENTES="marcas panico push turnos"

relojes igual;     espera "sin nada pedido quedan apagados (menos el diario)" "limpieza"
relojes prender;   espera "prender: todos menos el del vigilante" "limpieza $CORRIENTES"
sql "update cron.job set active = true"
relojes igual;     espera "publicar durante una prueba no la apaga ni despierta al vigilante" "limpieza $CORRIENTES"
relojes vigilante; espera "vigilante: todos" "cron-watch limpieza $CORRIENTES"
relojes apagar;    espera "apagar" "limpieza"
sql "delete from cron.job where jobname = 'push'; insert into cron.job(jobname, schedule) values ('push', '* * * * *'), ('nuevo', '30 seconds')"
relojes igual;     espera "tras migrar se apagan los que la migración volvió a crear" "limpieza"
relojes prender; sql "update staging_ci.relojes set desde = now() - interval '4 hours'"
relojes igual;     espera "a las 4 h sigue prendido" "limpieza marcas nuevo panico push turnos"
sql "update staging_ci.relojes set desde = now() - interval '6 hours'"
relojes igual;     espera "una corrida que murió sin apagar vence a las 5 h" "limpieza"
relojes inventado 2>/dev/null && { echo "FALLA: aceptó una acción inventada"; fallas=1; } || echo "ok: acción inventada, rechazada"
espera "la acción inventada no cambió nada" "limpieza"

# La guarda: con un `supabase` de mentira que enlaza OTRA base, no debe llegar a psql.
FALSO="$(mktemp -d)"; trap 'rm -rf "$FALSO"' EXIT
printf '#!/bin/sh\nmkdir -p supabase/.temp; echo "postgresql://postgres.otrabase@localhost:1/postgres" > supabase/.temp/pooler-url\n' > "$FALSO/supabase"
printf '#!/bin/sh\ntouch "%s/llego"\n' "$FALSO" > "$FALSO/psql"
chmod +x "$FALSO/supabase" "$FALSO/psql"
if PATH="$FALSO:$PATH" SUPABASE_ACCESS_TOKEN=x SUPABASE_DB_PASSWORD=x bash "$AQUI/staging-relojes.sh" apagar >/dev/null 2>&1 || [ -e "$FALSO/llego" ]; then
  echo "FALLA: aceptó una dirección que no es la del staging"; fallas=1
else echo "ok: otra base, rechazada sin tocarla"; fi
exit $fallas
