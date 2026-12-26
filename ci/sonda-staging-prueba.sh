#!/usr/bin/env bash
# Prueba de la sonda del staging contra el Postgres del chequeo (PGURL): sana -> responde; ahogada -> NO responde.
set -u
PGURL="${PGURL:?falta PGURL}"
AQUI="$(cd "$(dirname "$0")" && pwd)"
psql "$PGURL" -qAt -c "create table if not exists public.alerts(id int); create table if not exists public.shifts(id int); create table if not exists public.profiles(id int);" >/dev/null || exit 2
fallas=0
bash "$AQUI/sonda-staging.sh" "$PGURL" && echo "ok: base sana responde" || { echo "FALLA: la base sana debía responder"; fallas=1; }
SONDA_SQL="select pg_sleep(5);" SONDA_TOPE_MS=2000 bash "$AQUI/sonda-staging.sh" "$PGURL" \
  && { echo "FALLA: una consulta lenta (5 s con tope de 2 s) debía contar como caído"; fallas=1; } || echo "ok: consulta lenta cuenta como caído"
bash "$AQUI/sonda-staging.sh" "postgresql://postgres:x@localhost:1/postgres" \
  && { echo "FALLA: una dirección muerta debía contar como caído"; fallas=1; } || echo "ok: sin conexión cuenta como caído"
exit $fallas
