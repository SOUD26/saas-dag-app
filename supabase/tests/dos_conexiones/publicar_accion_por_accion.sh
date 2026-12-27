#!/usr/bin/env bash
# PUBLICAR CON GENTE ADENTRO, ACCIÓN POR ACCIÓN (casos C104 y C107 a C111 de docs/disenos/una-alerta-no-se-calla-gratis.md).
# Una acción que se quedó esperando mientras se publica la 20261226070900 termina con su texto viejo: escribe la alerta como antes, y desde ese
# momento la llevan las reglas nuevas. Aquí se hace cada una de las que cambian cómo está una alerta abierta, sola, justo en ese instante, y se
# mira dos veces: un minuto después de publicar, y 71 minutos después con todas las tareas corriendo minuto a minuto. Mirar solo el momento no ve una
# alerta que quedó callada. Lo que queda tiene que ser, alerta por alerta, lo mismo que hecho en calma con todo publicado, o lo mismo que hecho
# en calma justo antes de publicar.
# Cuáles son esas acciones lo dice la base, no esta lista: toda función que escribe el color, el paso, la promesa o a quién le toca, y no solo
# cierra. Un disparador anota cuál escribió de verdad en cada acción; la que ninguna acción haga escribir sale en rojo, salvo que esté en SIN_ACCION
# con su razón.
# Uso: publicar_accion_por_accion.sh <url de la base de pruebas> [acción…]. Solo usa esa dirección para crear bases aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"; shift
. "$(dirname "$0")/comun/preparar.sh"; . "$COMUN/base_antes.sh"
cd "$RAIZ"
N=paso_a_paso; . "$COMUN/publicar.sh"
M1=supabase/migrations/20261226070700_alertas_lo_que_se_agrega.sql
M2=supabase/migrations/20261226070900_una_alerta_no_se_calla_gratis.sql
M3=supabase/migrations/20261226071300_alertas_lo_viejo_se_borra.sql
M4=supabase/migrations/20261226071700_alertas_fin_de_la_publicacion.sql
# Sus cambios ya no se pueden deshacer ni volver a publicar encima de otra migración que toque lo mismo: esta prueba es de esas cuatro.
for x in $M1 $M2 $M3 $M4; do [ -f "$x" ] || mala "no está $x"; done

SUELTA="(select id from public.alerts where title like ''%Suelta de Guarda Dos'')"
CASETA="(select id from public.alerts where post_id = prueba.u(''caseta'') and source = ''relief'' order by created_at limit 1)"
PORTON="(select id from public.alerts where post_id = prueba.u(''porton'') and source = ''relief'' order by created_at limit 1)"
TURNO_DE() { echo "prueba.turno_de(''$1'')"; }
TURNO="$(TURNO_DE sup2)"
manda() { echo "$1: select public.site_cover_open(p_site => prueba.u(''porton-sitio''), p_covered_by => $2, p_until => now() + interval ''5 hours'', p_note => ''nota'', p_post => prueba.u(''$3''), p_eta => now() + interval ''$4 minutes'', p_replace => $5)"; }
recibe() { echo "$1: select * from public.record_handover(prueba.n(''recibo''), prueba.u(''$2''), ''reception'', ''[]'', null, null, null, false, 14.6, -90.5, now())"; }
VOY="sup: select public.alert_respond($SUELTA, ''on_way'', ''nota'', now() + interval ''15 minutes'')"
CIERRA="sup: select public.case_close($SUELTA, ''justified'', null, ''nota'')"
# Cada acción, y lo que tuvo que pasar antes (separado por |).
declare -A HACE PREP
HACE[dice_que_va]="$VOY"
HACE[llega_al_sitio]="sup: select public.alert_arrive($SUELTA, 14.6, -90.5)";                      PREP[llega_al_sitio]="$VOY"
HACE[llega_a_un_panico]="sup: select public.alert_arrive((select id from public.alerts where source = ''panic''), 14.6, -90.5)"
PREP[llega_a_un_panico]="g1: select public.trigger_panic(prueba.n(''sos''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())|sup: select public.attend_panic(prueba.n(''sos''))"
HACE[entendido]="sup: select public.alert_respond($SUELTA, ''ack'', null, null)"
HACE[pasa_a_administracion]="sup: select public.case_escalate($SUELTA, ''nota larga'')"
HACE[reabre]="adm: select public.case_reopen($SUELTA, ''motivo largo'')";                          PREP[reabre]="$CIERRA"
HACE[reabre_con_alguien_en_camino]="adm: select public.case_reopen($CASETA, ''motivo largo'')";    PREP[reabre_con_alguien_en_camino]="adm: select public.case_close($CASETA, ''justified'', null, ''nota'')"
HACE[manda_a_cubrir]="$(manda mon "prueba.u(''g3'')" porton 15 false)"
HACE[cambia_a_quien_va]="$(manda sup "prueba.u(''g3'')" caseta 10 true)"
HACE[corre_la_hora]="sup2: select public.shift_cover($TURNO, null, null, ''nota'', now() + interval ''28 minutes'')"
HACE[no_puede_llegar]="sup2: select public.cover_cant_arrive($TURNO, ''averia'')"
HACE[no_puede_llegar_ya_tarde]="${HACE[no_puede_llegar]}";                                         PREP[no_puede_llegar_ya_tarde]="pasa: 21"
HACE[llega_quien_cubre]="sup2: select public.shift_cover_arrive($TURNO, 14.6, -90.5, 10::real, false)"
HACE[ya_estaba_quien_cubria]="sup2: select prueba.ya_estaba()"
PREP[ya_estaba_quien_cubria]="$(manda sup "prueba.u(''g3'')" caseta 10 true)"
HACE[recibe_quien_no_iba]="$(recibe g3 caseta)"
HACE[recibe_el_puesto_vacio]="$(recibe g3 porton)"
HACE[recibe_ya_con_administracion]="$(recibe g3 porton)";                                          PREP[recibe_ya_con_administracion]="sup: select public.case_escalate($PORTON, ''nota larga'')"
HACE[nadie_llego]="reloj: select private.cover_arrival_tick()";                                    PREP[nadie_llego]="pasa: 21"
HACE[nadie_llego_y_estaba_cerrada]="${HACE[nadie_llego]}"
PREP[nadie_llego_y_estaba_cerrada]="adm: select public.case_close($CASETA, ''justified'', null, ''nota'')|pasa: 21"
HACE[sigue_vacio]="reloj: select private.relief_tick()"
PREP[sigue_vacio]="sup: select public.case_close($PORTON, ''justified'', null, ''nota'')|pasa: 31"
HACE[vuelve_a_pedir_guarda]="reloj: select private.relief_tick()"
PREP[vuelve_a_pedir_guarda]="datos: update public.site_posts set cover_from = (now() at time zone ''America/Guatemala'' + interval ''2 hours'')::time, cover_to = (now() at time zone ''America/Guatemala'' + interval ''3 hours'')::time where id = prueba.u(''caseta'')|${HACE[no_puede_llegar]}|datos: update public.site_posts c set cover_from = o.cover_from, cover_to = o.cover_to from public.site_posts o where c.id = prueba.u(''caseta'') and o.id = prueba.u(''porton'')"
HACE[sube_por_tiempo]="reloj: select private.case_escalate_tick()";                                PREP[sube_por_tiempo]="pasa: 17"
HACE[vence_su_hora]="reloj: select private.attend_tick()";                                         PREP[vence_su_hora]="$VOY|pasa: 16"
HACE[vuelve_a_sonar]="reloj: select private.alarm_repeat_tick()";                                  PREP[vuelve_a_sonar]="pasa: 6"
HACE[calla_el_telefono]="reloj: select private.presence_tick()";                                   PREP[calla_el_telefono]="calla: g1 21"
HACE[sigue_callado]="${HACE[calla_el_telefono]}"
PREP[sigue_callado]="pasa: 31|g1: $(B="$ANTES" b -c "select prueba.late('b5')" | sed "s/'/''/g")|calla: g1 8|${HACE[calla_el_telefono]}|calla: g1 25"
HACE[corto_el_telefono]="$CORTE"
HACE[registro_no_entro]="${RECHAZO/REINTENTA/false}"
HACE[foto_no_tomada]="g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')"
HACE[parte_con_heridos]="g1: select public.submit_incident_report(prueba.n(''parte''), prueba.u(''garita-sitio''), null, ''{\"what\":\"Texto\",\"injured\":true}'', now())"
# En el minuto que tarda el reloj, alguien toca un botón de los nuevos sobre la alerta que dejó a medias el texto viejo (C110): además de quedar
# bien, los mensajes tienen que nombrar a quien va ahora y no al de antes.
declare -A DESPUES
for c in recibe entendido pasa no_puede llega; do HACE[cambia_a_quien_va_y_$c]="${HACE[cambia_a_quien_va]}"; done
DESPUES[cambia_a_quien_va_y_recibe]="$(recibe g3 caseta)"
DESPUES[cambia_a_quien_va_y_entendido]="sup: select public.alert_respond($CASETA, ''ack'', null, null)"
DESPUES[cambia_a_quien_va_y_pasa]="sup: select public.case_escalate($CASETA, ''nota larga'')"
DESPUES[cambia_a_quien_va_y_no_puede]="g3: select public.cover_cant_arrive($(TURNO_DE g3), ''averia'')"
DESPUES[cambia_a_quien_va_y_llega]="g3: select public.shift_cover_arrive($(TURNO_DE g3), 14.6, -90.5, 10::real, false)"
# Lo mismo tras reabrir un caso con alguien en camino a cubrir: el envío sigue diciendo que va, y la alerta también (C114).
for c in llega atrasa no_puede otro; do HACE[reabre_y_$c]="${HACE[reabre_con_alguien_en_camino]}"; PREP[reabre_y_$c]="${PREP[reabre_con_alguien_en_camino]}"; done
DESPUES[reabre_y_llega]="${HACE[llega_quien_cubre]}"
DESPUES[reabre_y_atrasa]="${HACE[corre_la_hora]}"
DESPUES[reabre_y_no_puede]="${HACE[no_puede_llegar]}"
DESPUES[reabre_y_otro]="${HACE[cambia_a_quien_va]}"
# Las tareas que la 20261226070900 junta en una sola: con todo publicado ya no existen, y lo que hacían lo hace la escalera.
SOLO_ANTES=" sube_por_tiempo vence_su_hora vuelve_a_sonar "
declare -A SIN_ACCION=(
  [public.submit_incident_report]="solo cambia el color de un pánico: el parte se suma al caso del SOS"
  [public.attend_panic]="solo pánicos: alert_old_settle no los toca"
  [private.panic_arrive_do]="solo pánicos"
  [private.panic_help_tick]="solo pánicos"
  [private.panic_case_to_admin]="solo pánicos"
)

# El turno que alguien va a cubrir: su teléfono lo sabe, y aquí se busca con permiso de verlo todo.
b_antes "create function prueba.turno_de(p text) returns uuid language sql stable security definer as \$\$ select shift_id from public.shift_events where event = 'covered' and covered_by = prueba.u(p) order by created_at desc limit 1 \$\$" > /dev/null
# Llegó sin señal antes de que lo cambiaran, y su llegada entra después: lo que hace shift_cover_arrive con un QR ya leído, en una sola acción.
b_antes "create function prueba.envio(p text) returns uuid language sql stable security definer as \$\$ select id from public.shift_events where event = 'covered' and covered_by = prueba.u(p) order by created_at desc limit 1 \$\$;
  create function prueba.se_queda() returns uuid language sql security definer as \$\$ select private.cover_keep(prueba.envio('sup2'), prueba.envio('g3'), now() - interval '5 minutes') \$\$;
  create function prueba.ya_estaba() returns jsonb language plpgsql as \$\$ begin perform prueba.se_queda(); return public.shift_cover_arrive(prueba.turno_de('sup2'), 14.6, -90.5, 10::real, false); end \$\$" > /dev/null
# Quién escribió en la alerta: la función más de adentro del rastro de llamadas, si cambió algo de lo que la escalera mira.
psql "$ANTES" -qAtX -v ON_ERROR_STOP=1 >/dev/null 2>"$TMP/anota" <<'SQL' || mala "no se pudo poner quién escribe: $(head -1 "$TMP/anota")"
create table prueba.escribio (funcion text) with (autovacuum_enabled = false);
create function prueba.anota() returns trigger language plpgsql security definer set search_path = '' as $f$
declare v text; m text;
begin
  get diagnostics v = pg_context;
  select x[1] into m from regexp_matches(v, 'function (?:"?(?:public|private)"?\.)?"?(\w+)"?(?:\(| statement)', 'g') x where x[1] <> 'anota' limit 1;
  insert into prueba.escribio values (m);
  return null;
end $f$;
create trigger zzz_prueba_anota after update on public.alerts for each row
  when (new.case_state <> 'closed' and new.reviewed_at is null and new.resolved_at is null
        and (old.severity, old.case_state, old.attend_state, old.attend_by, old.attend_eta, old.attend_orig_sev, old.cover_state, old.cover_event, old.cover_by, old.cover_eta, old.escalated_at)
            is distinct from (new.severity, new.case_state, new.attend_state, new.attend_by, new.attend_eta, new.attend_orig_sev, new.cover_state, new.cover_event, new.cover_by, new.cover_eta, new.escalated_at))
  execute function prueba.anota();
SQL
# Las que hay que hacer escribir: todas las que en su texto cambian algo de eso y no es para cerrar.
ESCRIBEN="$(psql "$ANTES" -qAtX -c "select distinct n.nspname || '.' || p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  cross join lateral regexp_matches(p.prosrc, 'update\s+(?:only\s+)?public\.alerts\M([^;]*);', 'gi') u
  cross join lateral regexp_matches(regexp_replace(u[1], '\mwhere\M.*', '', 'i'), '\m(severity|attend_(?:state|by|eta|orig_sev)|cover_(?:state|event|by|eta)|escalated_at|case_state)\s*=\s*(''?\w*)', 'g') c
  where n.nspname in ('public', 'private') and c[2] <> '''closed'")"

minutos() {  # cuántos: pasan uno por uno, con las tareas en el orden en que corren
  local i x hay=""; for x in presence_tick relief_tick cover_arrival_tick panic_finish_tick alert_number_tick alert_old_settle alert_ladder_tick; do
    [ -n "$(b -c "select to_regproc('private.$x')")" ] && hay="$hay select private.$x();"; done
  for i in $(seq "$1"); do echo "select prueba.pasa(1); ${hay//;/;$'\n'}"; done > "$TMP/minutos"; b -f "$TMP/minutos" > "$TMP/corrida" || echo "ERROR en los minutos: $(grep -m1 ERROR "$TMP/corrida")" >> "$TMP/haz"; }
sin_corregir() { b -c "select 'sin corregir: ' || a.title from public.alerts a where not private.alert_settled(a)" >> "$TMP/sin"; }
previo() {  # lo que pasó antes de la acción; con "mirando", tras cada paso se ve que lo nuevo deja la alerta como la escalera la deja
  local p P; IFS='|' read -ra P <<< "${PREP[$1]:-}"
  for p in ${P[@]+"${P[@]}"}; do case "$p" in pasa:*) b -c "select prueba.pasa(${p#pasa: })" > /dev/null;; *) haz "$p"; [ -z "${2:-}" ] || sin_corregir;; esac; done; }
prepara() {  # deja la base con la primera puesta y lo que pasó antes de la acción
  rm -f "$TMP/haz"; nueva "$ESTA"; aplica "$M1"; previo "$1"; b -c "truncate prueba.escribio" > /dev/null; }
mira() { relojes; minutos 1; quedo > "$TMP/$1"; minutos 70; quedo > "$TMP/$1.71"; errores > "$TMP/$1.mal"; }

accion() {  # nombre, número de base: deja en $TMP/dice lo que hay que contar
  ESTA="${N}_$2"; B="${DB%/*}/$ESTA"; TMP="$TMP/$1"; mkdir -p "$TMP"; local h="${HACE[$1]}" d="${DESPUES[$1]:-}" i cual mal=""
  prepara "$1"; aplica "$M2"; aplica "$M3"; aplica "$M4"; [[ "$SOLO_ANTES" = *" $1 "* ]] || haz "$h"; [ -z "$d" ] || haz "$d"; mira calma
  prepara "$1"; haz "$h"; b -c "select distinct funcion from prueba.escribio" > "$TMP/escribio"; aplica "$M2"; [ -z "$d" ] || haz "$d"; aplica "$M3"; aplica "$M4"; mira antes
  prepara "$1"; ( b -1 -f "$M2" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/rc" ) &
  for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
  haz "$h"; wait; [ "$(cat "$TMP/rc")" = 0 ] || mala "la segunda no entró: $(grep -m1 ERROR "$TMP/publica")"
  [ -z "$d" ] || haz "$d"; relojes; sin_corregir; aplica "$M3"; aplica "$M4"; mira medio
  for cual in "" .71; do
    cp "$TMP/medio$cual" "$TMP/quedo"; cp "$TMP/calma$cual" "$TMP/calma_"; mal="$mal$(CALMA="$TMP/calma_" igual "$TMP/antes$cual")"; done
  echo "$(cat "$TMP/calma.mal" "$TMP/antes.mal" "$TMP/medio.mal" "$TMP/sin" | tr '\n' ' ')$mal" | sed 's/^ *$//' > "$TMP/dice"
  # Lo nuevo, paso a paso: si el corrector diera por mala una alerta que dejó una acción nueva, pisaría algo bueno.
  [[ "$SOLO_ANTES" = *" $1 "* ]] || { : > "$TMP/sin"; rm -f "$TMP/haz"; nueva "$ESTA"; aplica "$M1"; aplica "$M2"; previo "$1" mirando; haz "$h"; sin_corregir; [ -z "$d" ] || { haz "$d"; sin_corregir; }
    echo "$(errores; cat "$TMP/sin")" | tr '\n' ' ' | sed 's/^ *$//' > "$TMP/pisa"; }
  # Cerrada con lo de antes, y reabierta con todo publicado: como si todo hubiera pasado con lo nuevo.
  [[ "$1" != reabre* ]] || { rm -f "$TMP/haz"; nueva "$ESTA"; aplica "$M1"; aplica "$M2"; aplica "$M3"; aplica "$M4"; previo "$1"; haz "$h"; [ -z "$d" ] || haz "$d"; mira nuevo; mal="$(cat "$TMP/nuevo.mal" | tr '\n' ' ')"
    for cual in "" .71; do cp "$TMP/calma$cual" "$TMP/quedo"; cp "$TMP/nuevo$cual" "$TMP/calma_"; mal="$mal$(CALMA="$TMP/calma_" igual)"; done; echo "$mal" | sed 's/^ *$//' > "$TMP/cerrada"; }
}

LISTA="${*:-$(printf '%s\n' "${!HACE[@]}" | sort)}"; n=0; CON=()
for c in $LISTA; do n=$((n + 1)); COPIAS="$COPIAS ${N}_$n"; accion "$c" "$n" & CON+=($!)
  [ $((n % 4)) = 0 ] && { wait "${CON[@]}"; CON=(); }; done; wait
for c in $LISTA; do mal="$(cat "$TMP/$c/dice" 2>/dev/null || echo "no terminó")"
  t "C104 C108 $c: termina a medio publicar y queda entera, al minuto y 71 minutos después $mal" "$([ -z "$mal" ] && echo 1)"
  [[ "$SOLO_ANTES" = *" $c "* ]] || { mal="$(cat "$TMP/$c/pisa" 2>/dev/null || echo "no terminó")"
    t "C111 $c: hecha con lo nuevo, el corrector no tiene nada que corregir $mal" "$([ -z "$mal" ] && echo 1)"; }
  [[ "$c" != reabre* ]] || { mal="$(cat "$TMP/$c/cerrada" 2>/dev/null || echo "no terminó")"
    t "C109 $c: cerrada antes de publicar y reabierta después, suena y sube como una de ahora $mal" "$([ -z "$mal" ] && echo 1)"; }
  [[ "$c" != cambia_* || -z "${DESPUES[$c]:-}" ]] || { mal="$(grep -E '^Puesto sin guarda en Caseta' "$TMP/$c/medio" | diff - <(grep -E '^Puesto sin guarda en Caseta' "$TMP/$c/calma"))"
    t "C110 $c: antes de que pase el reloj, los mensajes nombran a quien va $mal" "$([ -z "$mal" ] && [ -s "$TMP/$c/medio" ] && echo 1)"; }
done
if [ $# = 0 ]; then
  escribieron="$(cat "$TMP"/*/escribio | sort -u)"; faltan=""; sobran=""
  for f in $ESCRIBEN; do grep -qx "${f#*.}" <<< "$escribieron" || [ -n "${SIN_ACCION[$f]:-}" ] || faltan="$faltan $f"; done
  for f in $escribieron; do grep -q "\.$f\$" <<< "$ESCRIBEN" || sobran="$sobran $f"; done
  t "C107 las $(wc -w <<< "$ESCRIBEN") funciones que cambian cómo está una alerta abierta escriben en alguna acción de esta prueba; faltan:$faltan; la búsqueda no vio:$sobran" "$([ -z "$faltan$sobran" ] && [ -n "$escribieron" ] && echo 1)"
fi
[ -n "${GUARDA:-}" ] && { rm -rf "$GUARDA"; cp -r "$TMP" "$GUARDA"; }
echo "INFORME:$r"
