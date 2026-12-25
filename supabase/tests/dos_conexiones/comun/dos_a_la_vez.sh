# Dos personas a la vez, en orden fijo, sobre los casos de montaje.sql. Se usa después de preparar.sh, con DB a la vista.
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
q -f "$COMUN/montaje.sql" >/dev/null || { echo "INFORME: FALLA no se pudo preparar"; exit 1; }

DE() { echo "from cruces.caso c where c.pareja = '$P' and c.i = 1"; }
v() { q -c "select $1 $(DE)"; }                       # un dato de cómo quedó el caso
# Cada caso lleva un nombre que no se repite: con un número al azar de 0 a 32767, unos 250 casos chocaban en 1 de cada 7 corridas.
monta() { local e; P="$1:$(cat /proc/sys/kernel/random/uuid)"; e="$(q -c "select cruces.montar('$P', 1)")" || echo "no se pudo montar $P ($(grep -m1 ERROR <<< "$e")): FALLA"; }
# Los relojes recorren todos los sitios encendidos: antes de medir uno se apagan los de los casos ya hechos (si no, tarda por lento).
solo() { q -c "set session_replication_role = replica" -c "update public.sites set active = false where id in (select s from cruces.caso union select s2 from cruces.caso)" \
  -c "update public.alerts set case_state = 'closed', resolved_at = coalesce(resolved_at, now()) where case_state <> 'closed'" >/dev/null; monta "$1"; }
arma() { local e; e="$(q -c "set session_replication_role = replica" -c "$1")" || echo "no se pudo armar $P ($(grep -m1 ERROR <<< "$e")): FALLA"; }
# Lo que toca una persona. Quién: un nombre de cruces.caso (c.beto) o "" = el servidor. Qué: "select …" sobre el caso c.
hace() { echo "select cruces.hace(c, '$1')"; }
quien() { local x; x="$(q -c "select cruces.quien(c, '$1') $(DE)")"; echo "${x:+'$x'}"; }
lado() {  # quién, qué, archivo, segundos que tarda en guardar, marca que pone al terminar de tocar, (opcional) qué más antes
  { echo "set deadlock_timeout = '100ms'; set lock_timeout = '15s'; begin;"
    [ -n "$1" ] && echo "select cruces.soy($1) $(DE); set local role authenticated;"
    [ -n "${6:-}" ] && echo "$6;"
    echo "\\echo INI"; echo "\\timing on"; echo "$2 $(DE);"; echo "\\timing off"; echo "\\echo FIN"
    echo "\\! touch $5"; echo "select pg_sleep($4); commit;"; } | psql "$DB" -qAt 2>&1 | sed -n '/^INI$/,/^FIN$/p' | sed '1d;$d' > "$3"
}
# Los dos a la vez. Deja A y B (qué leyó cada uno: "ok" o el rechazo), RA y RB (qué les contestó) y MB (cuánto esperó el segundo).
dos() {  # quién, qué, quién, qué, (opcional) lo que el primero hace antes de tocar
  local f="$TMP/$BASHPID"; rm -f "$f".*
  lado "$1" "$2" "$f.a" 1.2 "$f.listo" "${5:-}" &
  while [ ! -e "$f.listo" ]; do sleep 0.02; done; sleep 0.1
  lado "$3" "$4" "$f.b" 0 "$f.nada"; wait $!
  RA="$(grep -v '^Time' "$f.a" | tr '\n' ' ' | sed 's/ $//')"; RB="$(grep -v '^Time' "$f.b" | tr '\n' ' ' | sed 's/ $//')"
  A=ok; B=ok; grep -q ERROR "$f.a" && A="$(grep -m1 ERROR "$f.a" | sed 's/^.*ERROR: *//')"; grep -q ERROR "$f.b" && B="$(grep -m1 ERROR "$f.b" | sed 's/^.*ERROR: *//')"
  MB="$(sed -nE 's/^Time: ([0-9]+).*/\1/p' "$f.b" | tail -1)"; MB="${MB:-0}"
  [ -n "${VER:-}" ] && printf '   [%s] A=%s (%s) | B=%s (%s) | %s ms\n' "$P" "$A" "$RA" "$B" "$RB" "$MB" >&2
}
espero() { [ "$MB" -gt 600 ]; }
no_espero() { [ "$MB" -lt 300 ]; }
di() { # número y qué, condiciones ya evaluadas ("1" = bien), cómo salió
  if [ "$2" = 1 ]; then echo "$1: ok"; else echo "$1 [primero: $A | segundo: $B | $MB ms | ${3:-}]: FALLA"; fi; }
bien() { "$@" >/dev/null 2>&1 && echo 1; }
