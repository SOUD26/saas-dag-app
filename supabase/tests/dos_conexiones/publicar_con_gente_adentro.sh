#!/usr/bin/env bash
# PUBLICAR CON GENTE ADENTRO (docs/contrato-y-revision.md §10; casos C44 a C46 de docs/disenos/que-hecho-es-una-alerta.md).
# Una función que ya empezó sigue con su texto viejo hasta el final, aunque una migración la cambie mientras espera. Aquí cada
# migración que toca alertas o pánico se aplica como lo hace el CI, entera o nada, mientras un guarda pide auxilio y otros mandan
# avisos. Lo que quede tiene que ser lo mismo que si lo hubieran hecho con todo publicado y en calma:
#   · empiezan cuando la migración ya hizo todo lo suyo y todavía no lo guarda, con las tablas que tomó sin soltar;
#   · o empezaron antes de publicar y se quedaron esperando otra cosa: siguen con el texto de antes.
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
B="${DB%/*}/$N"

panico() { haz "g1: select public.trigger_panic(prueba.n(''sos''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())"; }
telefono() { haz "g2: select public.report_phone_setup(false)"; }
acciones() {  # cada una por su lado, a la vez
  panico & haz "${RECHAZO/REINTENTA/false}" & haz "g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')" & telefono & }
aplica() { b -1 -f "$1" > "$TMP/publica" || mala "$(basename "$1") no entró: $(grep -m1 ERROR "$TMP/publica")"; }
errores() { b -c "select coalesce(string_agg(distinct contesta, ' / '), '') from prueba.pasos where contesta like 'ERROR%'"; }
# Todo lo que quedó: cada alerta con todos sus datos menos códigos, horas y detalle, si tiene número, y a quién se le avisó qué.
quedo() { b -c "select x from (
    select 'alerta: ' || a.title || ' · ' || (select string_agg(k || ' ' || v, ', ' order by k collate \"C\") from jsonb_each_text(to_jsonb(a) - '{title,detail,case_no}'::text[]) j(k, v)
                                                where v is not null and v !~ '^[0-9a-f]{8}-[0-9a-f]{4}-' and v !~ '^\d{4}-\d\d-\d\dT')
           || ' · número ' || (a.case_no is not null) from public.alerts a
    union all select 'aviso a ' || n.nombre || ': ' || p.kind || ' · ' || p.title from public.push_outbox p left join prueba.nombres n on n.id = p.user_id
    union all select 'falla anotada: ' || e.area || ' ' || e.message from public.app_errors e) y(x) order by x collate \"C\""; }
distinto() { diff "$TMP/calma" "$TMP/quedo" | grep '^[<>]' | sed 's/^</en calma:/; s/^>/publicando:/' | head -4 | cut -c1-400; }

copia_de $N ${N}_antes; for x in $SIGUEN; do aplica "$x"; done; acciones; wait; quedo > "$TMP/calma"
t "En calma, con todo publicado: el pánico y los tres avisos entran ($(grep -c '^alerta' "$TMP/calma") alertas, $(grep -c '^aviso' "$TMP/calma") avisos) $(errores)" \
  "$([ -z "$(errores)" ] && [ "$(grep -c '^alerta' "$TMP/calma")" = 4 ] && grep -q '^aviso a sup: panic' "$TMP/calma" && echo 1)"

for m in $TOCAN; do
  n="$(basename "$m" .sql)"; copia_de $N ${N}_antes; for x in $SIGUEN; do [ "$x" = "$m" ] && break; aplica "$x"; done
  ( b -1 -f "$m" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
  for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
  acciones; wait
  [ "$(cat "$TMP/publica.rc")" = 0 ] || mala "$n no entró: $(grep -m1 ERROR "$TMP/publica")"
  t "C44 $n: el pánico que empieza mientras se publica entra al primer intento, y los avisos también $(errores)" "$([ -z "$(errores)" ] && [ "$(b -c "select count(*) from public.panic_events")" = 1 ] && echo 1)"
  sigue=""; for x in $SIGUEN; do [ -n "$sigue" ] && aplica "$x"; [ "$x" = "$m" ] && sigue=1; done
  quedo > "$TMP/quedo"
  t "C45 $n: queda lo mismo que en calma: hechos, colores, números y a quién se le avisó $(distinto)" "$(cmp -s "$TMP/calma" "$TMP/quedo" && echo 1)"
done

# La que empezó antes de publicar: espera su propio candado, que otra tarea suelta 4 segundos después, y todavía no llega a las alertas.
copia_de $N ${N}_antes
( b -c "begin" -c "select pg_advisory_xact_lock(hashtext('dnd:' || prueba.u('g2')::text))" -c "select pg_sleep(4)" -c "commit" >/dev/null ) &
for i in $(seq 100); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and granted")" -ge 1 ] && break; sleep 0.02; done
telefono & for i in $(seq 100); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and not granted")" = 1 ] && break; sleep 0.02; done
t0=$(date +%s%3N); cayo=""; for x in $SIGUEN; do b -1 -f "$x" > "$TMP/publica" || cayo="$cayo $(basename "$x"): $(grep -m1 ERROR "$TMP/publica")"; done; tardo=$(( $(date +%s%3N) - t0 ))
wait; panico; haz "${RECHAZO/REINTENTA/false}"; haz "g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')"; quedo > "$TMP/quedo"
t "C46 una acción que empezó antes de publicar termina bien y deja lo mismo que en calma (publicar tardó $tardo ms)$cayo $(errores) $(distinto)" \
  "$([ -z "$cayo$(errores)" ] && cmp -s "$TMP/calma" "$TMP/quedo" && echo 1)"
echo "INFORME:$r"
