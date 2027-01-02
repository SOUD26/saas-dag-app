# Una base como estaba antes de una migración, con el sitio de prueba de hecho_antes_y_despues.sql. Se usa después de preparar.sh.
mala() { echo "INFORME: FALLA $1"; exit 1; }
base_antes() {  # nombre, la primera migración que NO entra. Deja su dirección en ANTES y las que siguen, en orden, en SIGUEN.
  local f; COPIAS="$COPIAS $1"; ANTES="${DB%/*}/$1"; SIGUEN=""
  psql "$ADM" -qAt -c "drop database if exists $1 with (force)" -c "create database $1" >/dev/null 2>&1 || mala "no se pudo crear la base de antes"
  psql "$ANTES" -qAtX -v ON_ERROR_STOP=1 -f supabase/tests/replica/stubs.sql >/dev/null 2>&1 || mala "no se pudo preparar la base de antes"
  for f in supabase/migrations/*.sql; do
    if [ -n "$SIGUEN" ] || [ "$(basename "$f")" = "$2" ]; then SIGUEN="$SIGUEN $f"; continue; fi
    sed -E '/create extension if not exists (pg_cron|pg_net)/d' "$f" | psql "$ANTES" -qAtX -v ON_ERROR_STOP=1 -1 -f - >"$TMP/mig" 2>&1 || mala "$(basename "$f") no entró: $(grep -m1 ERROR "$TMP/mig")"
  done
  [ -n "$SIGUEN" ] || mala "no encontré la migración $2"
  sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql > "$TMP/sitio.sql"
  psql "$ANTES" -qAtX -v ON_ERROR_STOP=1 -c "grant usage on schema private to authenticated" -c "set track_functions = 'all'" -f "$TMP/sitio.sql" -c "select prueba.mundo()" \
    >"$TMP/mundo" 2>&1 || mala "no se pudo armar el sitio de prueba: $(grep -m1 ERROR "$TMP/mundo")"
}
copia_de() {  # nombre, de cuál
  local i; for i in 1 2 3 4 5 6 7 8 9 10; do
    psql "$ADM" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists $1 with (force)" -c "create database $1 template $2" >/dev/null 2>&1 && return; sleep 0.5; done
  mala "no se pudo copiar $2"
}
