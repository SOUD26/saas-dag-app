#!/usr/bin/env bash
# El puesto lo cambia quien manda, con DOS PERSONAS A LA VEZ (docs/disenos/el-puesto-lo-cambia-quien-manda.md, caso C18; regla base 3).
# El supervisor y la administración tocan casi en el mismo segundo: manda el último, el turno queda de una pieza por cada puesto y la
# bitácora dice las dos órdenes. Cada cruce va en los dos órdenes, con el primero ya terminado de tocar pero sin guardar, que es cuando el
# segundo no lo ve, y con el teléfono del segundo todavía mostrando el turno de antes.
# Al final se le quita al código cada cuidado, de a uno, y la prueba tiene que salir en rojo con cada uno.
# Uso: cambiar_de_puesto_a_la_vez.sh <url de la base de pruebas>. Trabaja en una copia, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
cd "$RAIZ"
cat > "$TMP/ayuda.sql" <<'SQL'
-- El turno de esa persona como lo mostraba la pantalla antes de que nadie lo cambiara.
create table est.visto (quien text primary key, turno uuid not null);
create function est.dia() returns void language plpgsql as $$
begin
  perform est.mundo(); delete from est.visto; update public.shifts set ends_at = est.hora(600) where id = est.i('turno');
  insert into est.quien values ('Patio', gen_random_uuid()), ('turno de Juan', gen_random_uuid()) on conflict (k) do update set id = excluded.id;
  insert into public.site_posts (id, company_id, site_id, name) values (est.i('Patio'), est.i('empresa'), est.i('Casa'), 'Patio');
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (est.i('turno de Juan'), est.i('empresa'), est.i('Casa'), est.i('Portón'), est.i('Juan'), est.hora(0), est.hora(600));
  insert into est.visto values ('Leo', est.i('turno')), ('Juan', est.i('turno de Juan'));
  perform est.recibe('Leo', 'Garita'); perform est.recibe('Juan', 'Portón');
end $$;
create function est.mueve(p_quien text, p_a text, p_puesto text, p_si boolean default false) returns text language sql as $$
  select case when r like '{%' then r::jsonb ->> 'text' else r end
    from est.pide(p_quien, format('select public.post_move(%L, %L, %L)', (select turno from est.visto where quien = p_a), est.i(p_puesto), p_si)) r $$;
-- De quién es cada puesto desde el cambio, y cuántas partes tiene cada turno.
create function est.queda() returns text language sql stable as $$
  select string_agg(q.n || ' ' || q.puestos, ', ' order by q.n) from (
    select p.full_name as n, string_agg(sp.name, ' y ' order by s.starts_at) as puestos from public.shifts s join public.profiles p on p.id = s.guard_id
      join public.site_posts sp on sp.id = s.post_id where s.company_id = est.i('empresa') and not s.cancelled group by p.full_name) q $$;
create function est.ordenes() returns text language sql stable as $$
  select (select count(*) from public.site_log l where l.company_id = est.i('empresa') and l.category = 'relevo' and l.body like any (array['% pasó a %', '% intercambió a %'])) || ' en la bitácora, '
      || (select count(*) from public.audit_log a where a.company_id = est.i('empresa') and a.action = 'post_moved') || ' en el historial' $$;
SQL
copia cambio_vez "$COMUN/reloj.sql" "$COMUN/estancias.sql" "$TMP/ayuda.sql"; BASE="$COPIA"
c() { psql "$BASE" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
arma() { local e; e="$(c -1 -c "select est.dia()" -c "delete from est.quien where k = 'ahora'")" || r="$r"$'\n'"no se pudo armar el caso ($(grep -m1 ERROR <<< "$e")): FALLA"; }
lado() {  # orden, segundos que tarda en guardar, marca, archivo, minuto en que tocó
  printf '%s\n' "set deadlock_timeout = '100ms'; set lock_timeout = '15s'; begin; select est.va($5);" "$1;" "\\! touch $3" "select pg_sleep($2); commit;" | psql "$BASE" -qAtX > "$4" 2>&1
}
# El segundo tocó un instante antes que el primero, pero le toca esperar: su hora es anterior a la del cambio que ya quedó.
cruza() {  # nombre, lo que hace uno, lo que hace el otro, cómo queda si el otro va de último, cómo queda si uno va de último
  local o uno dos sale espera
  for o in 1 2; do
    arma; [ $o = 1 ] && { uno="$2"; dos="$3"; espera="$4"; } || { uno="$3"; dos="$2"; espera="$5"; }
    rm -f "$TMP"/marca*; lado "$uno" 0.6 "$TMP/marca1" "$TMP/uno" 50 & while [ ! -e "$TMP/marca1" ]; do sleep 0.02; done
    lado "$dos" 0 "$TMP/marca2" "$TMP/dos" 49.999; wait $!
    sale="$(c -c "select est.queda() || ' / ' || est.ordenes()")"
    t "$1, orden $o ($sale; al segundo le dice: $(grep -v '^$' "$TMP/dos" | tail -1))" "$(! grep -qE 'deadlock|40P01|55P03|XX000' "$TMP/uno" "$TMP/dos" && [ "$sale" = "$espera" ] && echo 1)"
  done
}
DOS=" / 2 en la bitácora, 2 en el historial"; UNA=" / 1 en la bitácora, 1 en el historial"
A_PATIO="select est.mueve('Sahir', 'Leo', 'Patio')"
INTERCAMBIO="select est.mueve('Josselyn', 'Leo', 'Portón', true)"
todos() {
  cruza "C18 uno pasa a Leo a Patio y el otro lo intercambia con Juan" "$A_PATIO" "$INTERCAMBIO" "Juan Portón y Patio, Leo Garita y Portón$DOS" "Juan Portón y Garita, Leo Garita y Patio$DOS"
  cruza "C18 los dos pasan a Leo a Patio" "$A_PATIO" "select est.mueve('Josselyn', 'Leo', 'Patio')" "Juan Portón, Leo Garita y Patio$UNA" "Juan Portón, Leo Garita y Patio$UNA"
  cruza "C18 los dos hacen el mismo intercambio, cada uno desde un guarda" "$INTERCAMBIO" "select est.mueve('Sahir', 'Juan', 'Garita', true)" "Juan Portón y Garita, Leo Garita y Portón$UNA" "Juan Portón y Garita, Leo Garita y Portón$UNA"
  cruza "C18 cada uno pasa a un guarda distinto al mismo puesto libre" "$A_PATIO" "select est.mueve('Josselyn', 'Juan', 'Patio')" "Juan Portón, Leo Garita y Patio$UNA" "Juan Portón y Patio, Leo Garita$UNA"
  # Uno deja Portón libre y el otro lo pide: si llega primero el que lo pide, le pregunta si los intercambia.
  cruza "C18 uno pasa a Juan a Patio y el otro pasa a Leo a Portón" "select est.mueve('Sahir', 'Juan', 'Patio')" "select est.mueve('Josselyn', 'Leo', 'Portón')" "Juan Portón y Patio, Leo Garita y Portón$DOS" "Juan Portón y Patio, Leo Garita$UNA"
}
todos

# La prueba se prueba: sin cada cuidado de public.post_move, algún cruce tiene que quedar mal.
c -c "create table est.antes as select pg_get_functiondef('public.post_move'::regproc) as def" > /dev/null
sin() {  # qué se quita, el texto, lo que queda en su lugar
  local bien="$r" mal nota
  nota="$(c -v a="$2" -v b="$3" -f - <<'SQL'
select case when cardinality(string_to_array(def, :'a')) = 2 then replace(def, :'a', :'b')
            else 'do $x$ begin raise exception ''lo que se quita no está, o está más de una vez''; end $x$' end from est.antes \gexec
SQL
)" || { t "no se pudo quitar: $1 ($nota)" 0; return; }
  r=""; todos; mal="$(grep -c 'FALLA$' <<< "$r")"; r="$bien"
  t "C18 $1, la prueba lo ve ($mal cruces mal)" "$([ "$mal" -gt 0 ] && echo 1)"
}
sin "si no busca la última parte del turno" "unnest(private.shift_parts(p_shift)) with" "unnest(array[p_shift]) with"
sin "si usa la hora en que tocó y no la del cambio anterior" "and k.part_of <> k.id" "and false"
sin "si lee de quién es cada puesto sin esperar a nadie" "perform private.cover_lock(st.id);
  -- El turno para escribir turnos se pide aquí, antes de leer de quién es cada puesto: así lo que se lee ya no cambia.
  perform private.shift_write_lock(st.company_id);" ""
echo "INFORME:$r"; grep -q 'FALLA' <<< "$r" && exit 1; exit 0
