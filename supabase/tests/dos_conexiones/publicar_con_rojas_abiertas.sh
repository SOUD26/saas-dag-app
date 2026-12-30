#!/usr/bin/env bash
# PUBLICAR "¿QUIÉN ESTÁ EN EL PUESTO?" CON ROJAS ABIERTAS Y GENTE A LA MITAD, Y VOLVER ATRÁS (casos C36 a C39 de
# docs/disenos/quien-esta-en-el-puesto.md). Cada prueba lleva su contraprueba: la misma publicación mal hecha tiene que salir mal; si no, no mide nada.
#   · C36 y C37: una roja de cada motivo, nacida con lo de antes de publicar. Se publica y corren los relojes: tiene que seguir siendo una sola, la
#     misma, con su llave y su texto. Cada motivo se hace dos veces: con las estancias guardadas, y sin ninguna, como lo que pasó antes del 26 dic.
#   · C38: una acción que ya preguntó antes de publicar vuelve a preguntar después, sin error; y la segunda migración espera a que termine.
#   · C39: el guion de vuelta atrás deja cada función como estaba, y cada puesto contesta lo mismo que antes de publicar.
# Uso: publicar_con_rojas_abiertas.sh <url de la base de pruebas>. Solo usa esa dirección para crear bases aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"; . "$COMUN/base_antes.sh"
cd "$RAIZ"
M1=supabase/migrations/20261230062300_quien_esta_en_el_puesto_1.sql
M2=supabase/migrations/20261230064100_quien_esta_en_el_puesto_2.sql
VUELTA=supabase/vuelta-atras/quien_esta_en_el_puesto.sql
for x in $M1 $M2 $VUELTA; do [ -f "$x" ] || mala "no está $x"; done
base_antes rojas_antes "$(basename $M1)"
B=""; b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }

# ── C36 y C37 ──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
# Las migraciones con el reloj de la prueba (comun/reloj.sql), y una primera que no carga el pasado: con ella C36 tiene que cambiar.
con_reloj() { sed -E 's/(pg_catalog\.)?\bclock_timestamp\(\)/reloj.clock()/g; s/(^|[^._[:alnum:]])(pg_catalog\.)?now\(\)/\1reloj.now()/g; s/(^|[^._[:alnum:]])(pg_catalog\.)?now\(\)/\1reloj.now()/g' "$1"; }
con_reloj $M1 > "$TMP/uno.sql"; con_reloj $M2 > "$TMP/dos.sql"; con_reloj $VUELTA > "$TMP/vuelta.sql"
grep -v '^select private\.post_stay_open(\|^ where h\.kind = .reception. and h\.actor_id\|^ where a\.event = .cover_arrived. and a\.ref_id' "$TMP/uno.sql" > "$TMP/uno_sin_pasado.sql"
[ "$(($(wc -l < "$TMP/uno.sql") - $(wc -l < "$TMP/uno_sin_pasado.sql")))" = 4 ] || mala "la carga del pasado ya no son cuatro renglones: la contraprueba no se puede armar"
copia_de rojas rojas_antes; COPIAS="$COPIAS rojas"; B="${DB%/*}/rojas"
b -f "$COMUN/reloj.sql" -f "$COMUN/estancias.sql" > "$TMP/monta" || mala "no se pudo armar el mundo: $(grep -m1 ERROR "$TMP/monta")"
cat > "$TMP/rojas.sql" <<'SQL'
create table est.roja (momento text, alerta text, contesta text);
-- La roja de Garita, entera menos la vuelta de la alarma, que sí avanza con los minutos; y lo que contesta la base de ese puesto
-- (sin el guarda del puesto nuevo, que es lo que este cambio agrega: C16).
create function est.foto(p text) returns void language sql as $$
  insert into est.roja select p,
    coalesce((select string_agg(concat_ws(' · ', a.id, a.source, a.source_id, a.case_state, a.severity, a.guard_id, a.detail), ' + ' order by a.id) from public.alerts a where a.post_id = est.i('Garita') and a.detail <> 'prueba'), 'ninguna'),
    coalesce((select concat_ws(' · ', e.reason, e.key, e.since, e.detail) from private.post_empty(est.i('Garita')) e), 'no está vacío') $$;
create function est.latido(p_quien text, p_ultimo numeric, p_fuera numeric default null) returns void language sql as $$
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site, outside_since)
  values (est.i(p_quien), est.i('Casa'), est.i('empresa'), est.hora(p_ultimo), est.hora(p_ultimo), p_fuera is null, est.hora(p_fuera))
  on conflict (guard_id) do update set last_beat_at = excluded.last_beat_at, happened_at = excluded.happened_at, inside_site = excluded.inside_site, outside_since = excluded.outside_since $$;
create function est.relojes(p_min numeric) returns void language plpgsql as $$ begin
  perform est.va(p_min); perform private.relief_tick(); perform private.start_tick(); perform private.post_empty_check(est.i('Garita')); end $$;
-- Lo que pasó en Garita, por las mismas puertas de la app. Devuelve el minuto en que ya pasó todo.
create function est.pasa(p text) returns int language plpgsql as $$
begin
  perform est.mundo(p in ('nadie recibió', 'se fue quien cubría'));
  if p = 'nadie recibió' then return 0;
  elsif p = 'se fue quien cubría' then
    perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir');
    perform est.va(31); perform est.ya('Sahir', format('select public.shift_cover_leave(%L)', est.i('turno')));
    return 0;
  elsif p = 'pasaron 12 horas desde el turno que cubría' then
    -- Juan llegó, calló y nadie recibió; hay otro turno cargado, así que el puesto sigue pidiendo guarda.
    perform est.va(25); perform est.manda('Juan'); perform est.va(30); perform est.llega('Juan');
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (est.i('empresa'), est.i('Casa'), est.i('Garita'), est.i('Eva'), est.hora(960), est.hora(1440));
    perform est.va(960); perform private.post_stay_expire(reloj.now());
    return 960;
  end if;
  if p = 'calló' then
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (est.i('empresa'), est.i('Casa'), est.i('Garita'), est.i('Ana'), est.hora(0), est.hora(20)); end if;
  perform est.recibe('Ana', 'Garita'); perform est.va(20);
  case p when 'entregó' then perform est.entrega('Ana', 'Garita');
         when 'cambió de puesto' then perform est.rota('Ana', 'Garita', 'Portón');
         when 'recibió en otro sitio' then perform est.recibe('Ana', 'Bodega');
         when 'le cerraron el turno' then perform est.cierra('Ana', 'Casa');
         when 'la desactivaron' then perform est.desactiva('Ana');
         when 'salió' then perform est.va(40); perform est.latido('Ana', 40, 25);
         when 'calló' then perform est.latido('Ana', 18); end case;
  return 0;
end $$;
SQL
b -f "$TMP/rojas.sql" > "$TMP/monta" || mala "no se pudo armar el mundo: $(grep -m1 ERROR "$TMP/monta")"
# Un motivo, de principio a fin, en una transacción que se deshace: nace la roja, se publica ($3), pasan 7 minutos con los relojes, y se vuelve atrás.
motivo() {  # qué pasó, "sin" para borrar las estancias, la primera migración
  { echo "begin; create temp table m as select est.pasa('$1') as b; select est.relojes(b + 45), est.foto('antes') from m;"
    [ "$2" = sin ] && echo "delete from public.post_stays;"
    cat "$3" "$TMP/dos.sql"
    echo "select est.foto('publicado'); select est.relojes(b + 47) from m; select est.relojes(b + 52), est.foto('después') from m;"
    cat "$TMP/vuelta.sql"
    echo "select est.va(b + 45), est.foto('devuelto') from m;
      select 'SALE|' || (select alerta from est.roja where momento = 'antes') || '|' || (select count(distinct alerta) from est.roja)
        || '|' || (select count(distinct contesta) from est.roja where momento in ('antes', 'publicado')) || '|' || (select count(distinct contesta) from est.roja where momento in ('antes', 'devuelto'))
        || '|' || (select count(*) from public.alerts where post_id = est.i('Garita') and detail <> 'prueba') || '|' || (select string_agg(momento || ': ' || contesta, ' / ') from est.roja); rollback;"
  } | psql "$B" -qAtX -v ON_ERROR_STOP=1 -f - > "$TMP/motivo" 2>&1
  IFS='|' read -r _ ROJA ALERTAS PUBLICADO DEVUELTO CUANTAS CONTESTA < <(grep '^SALE|' "$TMP/motivo" || echo "|ERROR $(grep -m1 ERROR "$TMP/motivo")|||||")
}
devueltas=0; van=0; malas=""
while read -r m; do for e in con sin; do
  motivo "$m" $e "$TMP/uno.sql"; van=$((van+1))
  if [ "$DEVUELTO" = 1 ]; then devueltas=$((devueltas+1)); else malas="$malas [$m, $e estancias: $CONTESTA]"; fi
  ok="$([ "$ALERTAS/$PUBLICADO/$CUANTAS" = 1/1/1 ] && [[ "$ROJA" == *"· red ·"* ]] && echo 1)"
  t "C37 $m, $([ $e = con ] && echo con sus estancias || echo sin ninguna guardada): la roja es la misma al publicar y 7 minutos después [${ROJA##* · }$([ -n "$ok" ] || echo " — $CUANTAS alertas; $CONTESTA")]" "$ok"
  [ "$m$e" = entregósin ] && t "C36 el último entregó antes del 26 de diciembre: la roja sigue diciendo a qué hora se entregó [${ROJA##* · }]" \
    "$([ -n "$ok" ] && [[ "$ROJA" =~ "se entregó a las 12:20".*"y nadie lo ha recibido" ]] && echo 1)"
done; done <<'FIN'
entregó
cambió de puesto
recibió en otro sitio
le cerraron el turno
la desactivaron
salió
calló
se fue quien cubría
pasaron 12 horas desde el turno que cubría
nadie recibió
FIN
motivo entregó sin "$TMP/uno_sin_pasado.sql"
t "C36 contraprueba: sin cargar el pasado, ese puesto contestaría otra cosa, y la prueba lo ve ($PUBLICADO respuestas distintas)" "$([ "$PUBLICADO" = 2 ] && echo 1)"
t "C39 después de volver atrás, Garita contesta lo mismo que antes de publicar en los $van recorridos ($devueltas)$malas" "$([ "$devueltas" = 20 ] && [ "$van" = 20 ] && echo 1)"

# ── C38 ───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
# Ana está en una transacción que pregunta por todas las puertas de antes. Entre una pregunta y la otra se publica la primera migración, y la
# segunda se queda esperando a que ella termine. PREGUNTA lleva las cinco que se borran y las que las llaman.
P="prueba.u('garita')"; G="prueba.u('g1')"
PREGUNTA="select (select count(*) from private.post_occupants($P)) + (select count(*) from private.post_cover($P)) + (select count(private.post_held_since($G, $P)))
  + (select count(private.reception_stale($G, $P, now(), 12))) + (select count(*) from private.guard_duty_posts($G)) + (select count(*) from private.post_guards($P))
  + (select count(*) from private.guard_post_held($G)) + (select count(*) from private.post_empty($P)) + (select count(*) from private.panic_peers($G, prueba.u('garita-sitio')));"
a_la_mitad() {  # nombre de la copia, la segunda migración. Deja ANA (qué le contestó), ESPERO y SALE (cómo entró la segunda).
  copia_de "$1" rojas_antes; COPIAS="$COPIAS $1"; B="${DB%/*}/$1"
  local tubo="$TMP/tubo_$1" i; rm -f "$tubo"; mkfifo "$tubo"
  b < "$tubo" > "$TMP/ana" & local ana=$!
  exec 7> "$tubo"
  echo "begin; $PREGUNTA select pg_advisory_lock(301);" >&7
  for i in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and objid = 301")" = 1 ] && break; sleep 0.1; done
  b -1 -f $M1 > "$TMP/uno" || SALE="la primera no entró: $(grep -m1 ERROR "$TMP/uno")"
  ( b -1 -f "$2" > "$TMP/dos"; echo $? > "$TMP/dos.rc" ) & local dos=$!
  sleep 2; ESPERO=$([ -e "$TMP/dos.rc" ] && echo no || echo sí)
  echo "$PREGUNTA commit;" >&7; exec 7>&-; wait $ana $dos
  ANA="$(tr '\n' ' ' < "$TMP/ana")"; SALE="${SALE:-}$([ "$(cat "$TMP/dos.rc")" = 0 ] && echo entró || grep -m1 ERROR "$TMP/dos")"; rm -f "$TMP/dos.rc"
}
SALE=""; a_la_mitad rojas_mitad $M2
t "C38 lo que empezó antes de publicar vuelve a preguntar después y no falla; la segunda espera a que termine (esperó: $ESPERO; $SALE) $ANA" \
  "$([[ "$ANA" != *ERROR* ]] && [ "$(grep -cE '^[0-9]+$' "$TMP/ana")" = 2 ] && [ "$ESPERO$SALE" = síentró ] && echo 1)"
sed '/^do \$\$/,/^end \$\$;/d' $M2 > "$TMP/dos_sin_espera.sql"
SALE=""; a_la_mitad rojas_mitad "$TMP/dos_sin_espera.sql"
t "C38 contraprueba: si la segunda no esperara, la pregunta fallaría y la prueba lo ve (esperó: $ESPERO; $(grep -om1 'ERROR.*' "$TMP/ana"))" "$([ "$ESPERO" = no ] && [[ "$ANA" == *ERROR* ]] && echo 1)"

# ── C39 ───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
# Cada función con su texto, su dueño, sus permisos y su descripción, antes de publicar y después de volver atrás.
TEXTOS="select p.oid::regprocedure || ' ~ ' || md5(pg_get_functiondef(p.oid)) || ' ~ ' || p.proowner::regrole || ' ~ ' ||
    (select string_agg(x::text, ',' order by x::text) from unnest(coalesce(p.proacl, acldefault('f', p.proowner))) x) || ' ~ ' || coalesce(obj_description(p.oid), '')
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'private') and p.prokind = 'f' order by 1"
copia_de rojas_vuelta rojas_antes; COPIAS="$COPIAS rojas_vuelta"; B="${DB%/*}/rojas_vuelta"; cayo=""
b -c "$TEXTOS" > "$TMP/textos_antes"; b -1 -f $M1 > "$TMP/x" || cayo="$(grep -m1 ERROR "$TMP/x")"; b -1 -f $M2 > "$TMP/x" || cayo="$cayo $(grep -m1 ERROR "$TMP/x")"
b -c "$TEXTOS" > "$TMP/textos_nuevos"; b -1 -f $VUELTA > "$TMP/x" || cayo="$cayo $(grep -m1 ERROR "$TMP/x")"; b -c "$TEXTOS" > "$TMP/textos_devueltos"
cambian=$(diff "$TMP/textos_antes" "$TMP/textos_nuevos" | grep -c '^[<>]'); quedan="$(diff "$TMP/textos_antes" "$TMP/textos_devueltos" | grep '^[<>]' | cut -d'~' -f1 | sort -u | tr '\n' ' ')"
t "C39 al volver atrás las $(wc -l < "$TMP/textos_antes") funciones quedan como estaban, menos el permiso de private.photo_duty, que nadie usa (publicar cambió $cambian renglones) [$quedan] $cayo" \
  "$([ -z "$cayo" ] && [ "$cambian" -gt 80 ] && [ "$quedan" = "< private.photo_duty(uuid)  > private.photo_duty(uuid)  " ] && [ "$(grep -h 'photo_duty(uuid)' "$TMP/textos_antes" | cut -d'~' -f2)" = "$(grep -h 'photo_duty(uuid)' "$TMP/textos_devueltos" | cut -d'~' -f2)" ] && echo 1)"
echo "INFORME:$r"
