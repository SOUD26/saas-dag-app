#!/usr/bin/env bash
# PUBLICAR CON GENTE ADENTRO (docs/contrato-y-revision.md §10; casos C44 a C46 de docs/disenos/que-hecho-es-una-alerta.md y C36 de
# docs/disenos/numero-de-caso.md).
# Una función que ya empezó sigue con su texto viejo hasta el final, aunque una migración la cambie mientras espera. Aquí cada
# migración que toca alertas o pánico se aplica como lo hace el CI, entera o nada, mientras un guarda pide auxilio y otros mandan
# avisos. Lo que quede tiene que ser lo mismo que si lo hubieran hecho con todo publicado y en calma:
#   · empiezan cuando la migración ya hizo todo lo suyo y todavía no lo guarda, con las tablas que tomó sin soltar;
#   · o empezaron antes de publicar y se quedaron esperando otra cosa: siguen con el texto de antes.
# Y si alguien tiene ocupada una tabla que la migración necesita, el pánico no se queda formado detrás de ella.
# Las migraciones salen solas de la carpeta: desde la primera que se publicó así, las últimas 8 que nombran las alertas o el pánico.
# Nadie las anota. Un PR con otra acción que pueda quedar a medias la suma en "acciones".
# Uso: publicar_con_gente_adentro.sh <url de la base de pruebas>. Solo usa esa dirección para crear bases aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"; . "$COMUN/base_antes.sh"
cd "$RAIZ"
N=publicando; COPIAS="$COPIAS $N"; B="${DB%/*}/$N"
b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
haz() { b -c "select prueba.haz('$1')" > /dev/null; }
RECHAZO="g1: select public.report_rejected_op(prueba.n(''oo''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''sin motivo'', now(), REINTENTA)"

base_antes "${N}_antes" 20261224213700_el_hecho_se_escribe.sql
# PUBLICA cambia las migraciones por otras: sirve para ver que la prueba falla con una forma de publicar que no sirve.
SIGUEN="${PUBLICA:-$SIGUEN}"
TOCAN=" $(grep -liE '\balerts?\b|alert_|panic' $SIGUEN | tail -8 | tr '\n' ' ')"
# Lo que ya había: un registro que se está reintentando y una foto pedida.
B="$ANTES"; haz "${RECHAZO/REINTENTA/true}"
haz "datos: insert into public.photo_points (id, company_id, site_id, name) values (prueba.u(''fp''), prueba.u(''empresa''), prueba.u(''garita-sitio''), ''Portón'')"
haz "sup: select public.photo_request(prueba.u(''garita-sitio''), prueba.u(''fp''), null, null, ''nota'', null, 5)"
# Un guarda que cortó el teléfono: su "Sin señales" ya la cerró el supervisor, y el teléfono vuelve diciendo que fue a mano.
haz "llave: g1"; haz "calla: g1 21"; haz "reloj: select private.presence_tick()"
haz "sup: select public.case_close((select id from public.alerts where source = ''presence''), ''justified'', null, ''nota'')"
CORTE="g1: $(b -c "select prueba.late_llave('g1', 'b2', null, 'apagado_a_mano')" | sed "s/'/''/g")"
[ "$(b -c "select string_agg(case_state, ',') from public.alerts where source = 'presence'")" = closed ] || mala "la alerta del teléfono cortado no quedó cerrada antes de publicar: $(b -c "select string_agg(contesta, ' / ') from prueba.pasos")"
B="${DB%/*}/$N"

panico() { haz "g1: select public.trigger_panic(prueba.n(''sos''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())"; }
telefono() { haz "g2: select public.report_phone_setup(false)"; }
acciones() {  # cada una por su lado, a la vez
  panico & haz "${RECHAZO/REINTENTA/false}" & haz "g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')" & telefono & haz "$CORTE" & }
aplica() { b -1 -f "$1" > "$TMP/publica" || mala "$(basename "$1") no entró: $(grep -m1 ERROR "$TMP/publica")"; }
errores() { b -c "select coalesce(string_agg(distinct contesta, ' / '), '') from prueba.pasos where contesta like 'ERROR%'"; }
# Los relojes que terminan un pánico y ponen el número que no se pudo dar en el momento (dos acciones a la vez se turnan la numeración).
relojes() { b -c "select private.panic_finish_tick()" -c "select 1 from pg_proc where oid = to_regproc('private.alert_number_tick')" | grep -q 1 && b -c "select private.alert_number_tick()" > /dev/null; }
# Todo lo que quedó: cada alerta con todos sus datos menos códigos, horas y detalle, si tiene número, y a quién se le avisó qué.
quedo() { relojes; b -c "select x from (
    select 'alerta: ' || a.title || ' · ' || (select string_agg(k || ' ' || v, ', ' order by k collate \"C\") from jsonb_each_text(to_jsonb(a) - '{title,detail,case_no}'::text[]) j(k, v)
                                                where v is not null and v !~ '^[0-9a-f]{8}-[0-9a-f]{4}-' and v !~ '^\d{4}-\d\d-\d\dT')
           || ' · número ' || (a.case_no is not null) from public.alerts a
    union all select 'aviso a ' || n.nombre || ': ' || p.kind || ' · ' || p.title from public.push_outbox p left join prueba.nombres n on n.id = p.user_id
    union all select 'mensaje de ' || m.author_name || ' en ' || a.title || ': ' || regexp_replace(m.body, '\d+', 'N', 'g') from public.alert_messages m join public.alerts a on a.id = m.alert_id
    union all select 'falla anotada: ' || e.area || ' ' || e.message from public.app_errors e) y(x) order by x collate \"C\""; }
distinto() { diff "$TMP/calma" "$TMP/quedo" | grep '^[<>]' | sed 's/^</en calma:/; s/^>/publicando:/' | head -4 | cut -c1-400; }

copia_de $N ${N}_antes; for x in $SIGUEN; do aplica "$x"; done; acciones; wait; quedo > "$TMP/calma"
t "En calma, con todo publicado: el pánico, los tres avisos y el latido con el corte a mano entran ($(grep -c '^alerta' "$TMP/calma") alertas, $(grep -c '^aviso' "$TMP/calma") avisos) $(errores)" \
  "$([ -z "$(errores)" ] && [ "$(grep -c '^alerta' "$TMP/calma")" = 6 ] && grep -q '^aviso a sup: panic' "$TMP/calma" && grep -q 'Sigue en el caso' "$TMP/calma" && echo 1)"

# Dos personas usan una de las tablas que la migración necesita, como se usa de verdad: escriben en ella, o solo la leen si es una tabla
# en la que ninguna función escribe y nadie con sesión puede (las de tipos: solo las cambia una migración). Mientras tanto llegan pánicos, uno tras otro. La primera
# empezó antes de publicar, y la segunda cuando la migración ya había contado a quién tenía que esperar.
ocupada() {  # migración, tabla, número de copia
  local x i t0 tardo modo espera=0; copia_de "${N}_$3" "${N}_antes"; B="${DB%/*}/${N}_$3"
  for x in $SIGUEN; do [ "$x" = "$1" ] && break; aplica "$x"; done
  modo="$(b -c "select case when exists (select 1 from pg_proc where prosrc ~* ('\m(insert\s+into|update|delete\s+from)\s+(only\s+)?((public|private)\.)?${2#*.}\M'))
    or has_table_privilege('authenticated', '$2', 'insert, update, delete') then 'row exclusive' else 'row share' end")"
  ocupa() { b -c "begin" -c "lock table $2 in $modo mode" -c "select pg_sleep($1)" -c "commit" > "$3"; }
  ocupa 5 "$2" "$TMP/uno$3" & sleep 0.3; ( b -1 -f "$1" > "$TMP/publica$3"; echo $? > "$TMP/rc$3" ) & sleep 0.7; ocupa 8 "$2" "$TMP/dos$3" &
  for i in $(seq 300); do [ -e "$TMP/rc$3" ] && break; sleep 0.2; t0=$(date +%s%3N)
    haz "g1: select public.trigger_panic(prueba.n(''sos$i''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())"
    tardo=$(( $(date +%s%3N) - t0 )); [ "$tardo" -gt "$espera" ] && espera=$tardo; done; wait
  echo "$2 ($modo)|$espera|$(cat "$TMP/rc$3")|$(errores) $(grep -hm1 ERROR "$TMP/publica$3" "$TMP/uno$3" "$TMP/dos$3")" | sed 's/| *$/|/'; rm -f "$TMP/rc$3"
}

for m in $TOCAN; do
  n="$(basename "$m" .sql)"; copia_de $N ${N}_antes; for x in $SIGUEN; do [ "$x" = "$m" ] && break; aplica "$x"; done
  ( b -1 -f "$m" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
  for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
  # Las tablas que ya existían y que la migración no deja usar mientras se publica.
  tomadas="$(b -c "select string_agg(l.relation::regclass::text, ' ' order by 1) from (select distinct relation from pg_locks where locktype = 'relation' and granted and database = (select oid from pg_database where datname = current_database())
    and mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')) l join pg_class c on c.oid = l.relation and c.relkind = 'r' join pg_namespace s on s.oid = c.relnamespace and s.nspname in ('public', 'private')")"
  acciones; wait
  [ "$(cat "$TMP/publica.rc")" = 0 ] || mala "$n no entró: $(grep -m1 ERROR "$TMP/publica")"
  t "C44 $n: el pánico que empieza mientras se publica entra al primer intento, y los avisos y el latido también $(errores)" \
    "$([ -z "$(errores)" ] && [ "$(b -c "select (select count(*) from public.panic_events) || ' ' || (select count(*) from public.guard_beats where id = prueba.u('b2'))")" = "1 1" ] && echo 1)"
  sigue=""; for x in $SIGUEN; do [ -n "$sigue" ] && aplica "$x"; [ "$x" = "$m" ] && sigue=1; done
  quedo > "$TMP/quedo"
  t "C45 $n: queda lo mismo que en calma: hechos, colores, números, mensajes y a quién se le avisó $(distinto)" "$(cmp -s "$TMP/calma" "$TMP/quedo" && echo 1)"
  i=0; for tabla in $tomadas; do i=$((i+1)); COPIAS="$COPIAS ${N}_$i"; ocupada "$m" "$tabla" "$i" > "$TMP/ocupada$i" & done; wait
  for i in $(seq $i); do IFS='|' read -r tabla espera rc falla < "$TMP/ocupada$i"
    t "C36 $n, con $tabla ocupada varios segundos: ningún pánico espera más de 3 (el que más, $espera ms), y la migración entra después $falla" \
      "$([ -z "$falla" ] && [ "$espera" -lt 3000 ] && [ "$rc" = 0 ] && echo 1)"; done
done

# La que empezó antes de publicar: espera su propio candado, que otra tarea suelta 4 segundos después, y todavía no llega a las alertas.
copia_de $N ${N}_antes
( b -c "begin" -c "select pg_advisory_xact_lock(hashtext('dnd:' || prueba.u('g2')::text))" -c "select pg_sleep(4)" -c "commit" >/dev/null ) &
for i in $(seq 100); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and granted")" -ge 1 ] && break; sleep 0.02; done
telefono & for i in $(seq 100); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and not granted")" = 1 ] && break; sleep 0.02; done
t0=$(date +%s%3N); cayo=""; for x in $SIGUEN; do b -1 -f "$x" > "$TMP/publica" || cayo="$cayo $(basename "$x"): $(grep -m1 ERROR "$TMP/publica")"; done; tardo=$(( $(date +%s%3N) - t0 ))
wait; panico; haz "${RECHAZO/REINTENTA/false}"; haz "g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')"; haz "$CORTE"; quedo > "$TMP/quedo"
t "C46 una acción que empezó antes de publicar termina bien y deja lo mismo que en calma (publicar tardó $tardo ms)$cayo $(errores) $(distinto)" \
  "$([ -z "$cayo$(errores)" ] && cmp -s "$TMP/calma" "$TMP/quedo" && echo 1)"
echo "INFORME:$r"
