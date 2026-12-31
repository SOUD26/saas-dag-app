#!/usr/bin/env bash
# Dos personas cargan un turno EN EL MISMO SEGUNDO (docs/disenos/el-turno-dice-su-puesto.md, C4; regla base 1: un puesto, un guarda por turno).
# Con una sola conexión no se ve: el segundo tiene que chocar aunque el turno del primero todavía no esté guardado.
# Uso: turnos_encimados.sh <url de la base de pruebas>. Trabaja en una copia, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
cd "$RAIZ"
copia turnos_encimados "$COMUN/reloj.sql" "$COMUN/estancias.sql"; BASE="$COPIA"
c() { psql "$BASE" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
# Un administrador carga el turno de alguien en un puesto, con sus permisos, y tarda en guardar.
carga() {  # guarda, puesto, entra, sale (minutos desde el mediodía), segundos que tarda, marca
  printf '%s\n' "set deadlock_timeout = '100ms'; set lock_timeout = '15s'; begin; select est.va(0);" \
    "select 'SALE ' || est.pide('Josselyn', format('insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) select company_id, site_id, id, %L, %L, %L from public.site_posts where id = %L returning ''entró''', est.i('$1'), est.hora($3), est.hora($4), est.i('$2')));" \
    "\\! touch $6" "select pg_sleep($5); commit;" | psql "$BASE" -qAtX 2>&1 | grep -E 'SALE|ERROR|deadlock'
}
a_la_vez() {  # nombre, turno de uno, turno del otro, cuántos quedan, qué lee el que no entra (o vacío)
  local uno dos hay
  c -1 -c "select est.mundo(false)" -c "update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa')" >/dev/null || { t "$1: no se pudo armar" 0; return; }
  rm -f "$TMP"/marca*; carga $2 0.7 "$TMP/marca1" > "$TMP/uno" & while [ ! -e "$TMP/marca1" ]; do sleep 0.02; done
  carga $3 0 "$TMP/marca2" > "$TMP/dos"; wait $!
  uno="$(cat "$TMP/uno")"; dos="$(cat "$TMP/dos")"; hay="$(c -c "select count(*) from public.shifts where company_id = est.i('empresa')")"
  t "$1 ($hay guardados; $uno / $dos)" "$([ "$uno" = "SALE entró" ] && [ "$hay" = "$4" ] && { [ -z "$5" ] && [ "$dos" = "SALE entró" ] || { [ -n "$5" ] && [[ "$dos" == *23P01*"$5"* ]]; }; } && echo 1)"
}
a_la_vez "C4 (regla base 1) dos administradores, dos guardas, el mismo puesto a la misma hora: entra uno" "Ana Garita 0 10080" "Leo Garita 1440 2160" 1 shifts_post_no_overlap
a_la_vez "C4 la misma guarda en dos puestos a la vez: entra uno" "Ana Garita 0 10080" "Ana Portón 1440 2160" 1 shifts_no_overlap
a_la_vez "C4 uno sale a la hora en que entra el otro: entran los dos" "Ana Garita 0 720" "Leo Garita 720 1440" 2 ""
a_la_vez "C4 en dos puestos distintos: entran los dos" "Ana Garita 0 720" "Leo Portón 0 720" 2 ""
# Sin la restricción se guardan los dos: así se sabe que esta prueba lo mira.
c -c "alter table public.shifts drop constraint shifts_post_no_overlap" >/dev/null
antes="$r"; a_la_vez "sin el candado" "Ana Garita 0 10080" "Leo Garita 1440 2160" 1 shifts_post_no_overlap; peor="$r"; r="$antes"
t "C4 quitando la restricción, esta prueba sale en rojo" "$([[ "$peor" == *"sin el candado"*"2 guardados"*FALLA* ]] && echo 1)"
echo "INFORME:$r"
