#!/usr/bin/env bash
# PUBLICAR CON GENTE ADENTRO (docs/contrato-y-revision.md §10; casos C44 a C46 de docs/disenos/que-hecho-es-una-alerta.md y C36 de
# docs/disenos/numero-de-caso.md; C104 a C106, C112 y C306 de docs/disenos/una-alerta-no-se-calla-gratis.md; C17 de
# docs/disenos/el-latido-se-guarda-primero.md: el latido que entra mientras se publica no se pierde ni queda a medias).
# Una función que ya empezó sigue con su texto viejo hasta el final, aunque una migración la cambie mientras espera. Aquí cada
# migración que toca alertas o pánico se aplica como lo hace el CI, entera o nada, mientras un guarda pide auxilio y otros mandan
# avisos. Lo que quede tiene que ser lo mismo que si lo hubieran hecho en calma:
#   · empiezan cuando la migración ya hizo todo lo suyo y todavía no lo guarda, con las tablas que tomó sin soltar;
#   · o empezaron antes de publicar y se quedaron esperando otra cosa: siguen con el texto de antes.
# "En calma" vale de dos maneras: hecho con todo publicado, o hecho justo antes de esa migración y publicado después. Una migración que cambia
# una regla a propósito da dos resultados distintos, y los dos son buenos. Pero cada alerta queda entera de una de las dos, con sus colores, sus
# mensajes y a quién se le avisó: una mezcla (que suene por la regla de antes y otra vez por la nueva, o que no suene) es FALLA.
# Y si alguien tiene ocupada una tabla que la migración necesita, el pánico no se queda formado detrás de ella.
# C5 de docs/disenos/saneamiento-paso-1.md: con alert_rules ocupada mientras se publica, ni el pánico ni las alertas se quedan formados
# detrás. El pánico no lee esa tabla y la alerta sí: por eso se miden los dos.
# Las migraciones salen solas de la carpeta: desde la que se anota en base_antes, las últimas 8 que nombran las alertas o el pánico. Las de
# antes ya están publicadas, no se vuelven a publicar y son parte de "lo que ya había".
# Nadie las anota. Un PR con otra acción que pueda quedar a medias la suma en "acciones".
# Cómo termina un cierre con falta a medias: C24 de docs/disenos/quien-decide-la-falta.md, al final. Y un desacuerdo del guarda: C19 de
# docs/disenos/version-del-guarda-en-la-conversacion.md, después.
# Y un "VOY" a medias mientras se crea un índice en la tabla de pánicos: C22 de docs/disenos/una-sola-pregunta-de-panicos.md, al final.
# Uso: publicar_con_gente_adentro.sh <url de la base de pruebas>. Solo usa esa dirección para crear bases aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"; . "$COMUN/base_antes.sh"
cd "$RAIZ"
N=publicando; . "$COMUN/publicar.sh"

panico() { haz "g1: select public.trigger_panic(prueba.n(''sos''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())"; }
telefono() { haz "g2: select public.report_phone_setup(false)"; }
va() { haz "sup: select public.alert_respond((select id from public.alerts where title like ''%Suelta de Guarda Dos''), ''on_way'', ''nota'', now() + interval ''15 minutes'')"; }
no_puede() { haz "sup2: select public.cover_cant_arrive((select shift_id from public.shift_events where event = ''covered'' and covered_by = prueba.u(''sup2'') order by created_at limit 1), ''averia'')"; }
manda() { haz "mon: select public.site_cover_open(p_site => prueba.u(''porton-sitio''), p_covered_by => prueba.u(''g3''), p_until => now() + interval ''5 hours'', p_note => ''nota'', p_post => prueba.u(''porton''), p_eta => now() + interval ''15 minutes'')"; }
acciones() {  # cada una por su lado, a la vez
  panico & haz "${RECHAZO/REINTENTA/false}" & haz "g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')" & telefono & haz "$CORTE" &
  va & no_puede & manda & }

nueva $N; for x in $SIGUEN; do aplica "$x"; done; acciones; wait; quedo > "$TMP/calma"
t "En calma, con todo publicado: las ocho acciones entran ($(grep -c '¦alerta' "$TMP/calma") alertas, $(grep -c '¦aviso' "$TMP/calma") avisos) $(errores)" \
  "$([ -z "$(errores)" ] && [ "$(grep -c '¦alerta' "$TMP/calma")" = 9 ] && grep -q '¦aviso a sup: panic' "$TMP/calma" && grep -q 'Sigue en el caso' "$TMP/calma" && echo 1)"

# Dos personas usan una de las tablas que la migración necesita, como se usa de verdad: escriben en ella, o solo la leen si es una tabla
# en la que ninguna función escribe y nadie con sesión puede (las de tipos: solo las cambia una migración). Mientras tanto llegan pánicos y alertas, uno tras otro. La primera
# empezó antes de publicar, y la segunda cuando la migración ya había contado a quién tenía que esperar.
ocupada() {  # migración, tabla, número de copia
  local x i t0 tardo modo espera=0; nueva "${N}_$3"; B="${DB%/*}/${N}_$3"
  for x in $SIGUEN; do [ "$x" = "$1" ] && break; aplica "$x"; done
  # Si la migración la muda de esquema, aquí todavía está en el de antes.
  set -- "$1" "$(b -c "select coalesce(to_regclass('$2'), to_regclass('public.${2#*.}'), to_regclass('private.${2#*.}'))::text")" "$3"
  modo="$(b -c "select case when exists (select 1 from pg_proc where prosrc ~* ('\m(insert\s+into|update|delete\s+from)\s+(only\s+)?((public|private)\.)?${2#*.}\M'))
    or has_table_privilege('authenticated', '$2', 'insert, update, delete') then 'row exclusive' else 'row share' end")"
  ocupa() { b -c "begin" -c "lock table $2 in $modo mode" -c "select pg_sleep($1)" -c "commit" > "$3"; }
  ocupa 5 "$2" "$TMP/uno$3" & sleep 0.3; ( b -1 -f "$1" > "$TMP/publica$3"; echo $? > "$TMP/rc$3" ) & sleep 0.7; ocupa 8 "$2" "$TMP/dos$3" &
  for i in $(seq 300); do [ -e "$TMP/rc$3" ] && break; sleep 0.2
    for x in "g1: select public.trigger_panic(prueba.n(''sos$i''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())" \
      "g2: select public.report_rejected_op(prueba.n(''otra$i''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''sin motivo'', now(), false)"; do
      t0=$(ms); haz "$x"; tardo=$(( $(ms) - t0 )); [ "$tardo" -gt "$espera" ] && espera=$tardo; done; done; wait
  echo "$2 ($modo)|$espera|$(cat "$TMP/rc$3")|$(errores) $(grep -hm1 ERROR "$TMP/publica$3" "$TMP/uno$3" "$TMP/dos$3")" | sed 's/| *$/|/'; rm -f "$TMP/rc$3"
}

# Lo que habría quedado si las mismas acciones se hicieran en calma justo antes de esa migración, y todo se publicara después.
antes_de() {
  local x; nueva $N
  for x in $SIGUEN; do [ "$x" = "$1" ] && { acciones; wait; }; aplica "$x"; done
  quedo > "$TMP/antes"
}

# Si una de las cuatro del PR 226 no entra, lo que ya entró funciona completo: con la primera sola todo es como antes, y sin la tercera o sin la cuarta todo es
# como después (lo que se conserva hasta ellas no cambia nada).
if [ "${SIGUEN/20261226071300_alertas_lo_viejo_se_borra/}" != "$SIGUEN" ]; then
  nueva $N; acciones; wait; quedo > "$TMP/hoy"
  nueva $N; for x in $SIGUEN; do aplica "$x"; [[ "$x" = *20261226070700* ]] && break; done; acciones; wait; quedo > "$TMP/quedo"
  t "C105 si la segunda no entra, las ocho acciones dejan lo mismo que antes de publicar $(errores) $(diff "$TMP/hoy" "$TMP/quedo" | head -6)" "$([ -z "$(errores)" ] && cmp -s "$TMP/hoy" "$TMP/quedo" && echo 1)"
  nueva $N; for x in $SIGUEN; do aplica "$x"; [[ "$x" = *20261226070900* ]] && break; done; acciones; wait; quedo > "$TMP/quedo"
  t "C106 si la tercera no entra, las ocho acciones dejan lo mismo que con todo publicado $(errores) $(diff "$TMP/calma" "$TMP/quedo" | head -6)" "$([ -z "$(errores)" ] && cmp -s "$TMP/calma" "$TMP/quedo" && echo 1)"
  nueva $N; for x in $SIGUEN; do aplica "$x"; [[ "$x" = *20261226071300* ]] && break; done; acciones; wait; quedo > "$TMP/quedo"
  t "C106 si la cuarta no entra, las ocho acciones dejan lo mismo que con todo publicado $(errores) $(diff "$TMP/calma" "$TMP/quedo" | head -6)" "$([ -z "$(errores)" ] && cmp -s "$TMP/calma" "$TMP/quedo" && echo 1)"
fi

# Las funciones y tareas que ya se estaban usando, y las que llaman a una que la migración borró. Una tarea es un reloj de cron.job o una revisión
# de private.clock_steps, que corre por su nombre (C17 de docs/disenos/relojes-que-comparten-conexion.md): antes de esa migración no hay tabla.
habia() {
  local pasos=""; [ -n "$(b -c "select to_regclass('private.clock_steps')")" ] && pasos="union all select 'la tarea ' || step, 'select private.' || step || '()' from private.clock_steps"
  b -c "create table prueba.habia as select n.nspname || '.' || p.proname as nombre, regexp_replace(p.prosrc, '--[^\n]*', '', 'g') as texto from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private')
    union all select 'la tarea ' || jobname, command from cron.job $pasos" > /dev/null
}
colgadas() {
  b -c "with hay as (select n.nspname || '.' || p.proname as nombre from pg_proc p join pg_namespace n on n.oid = p.pronamespace)
    select string_agg(distinct q.nombre || ' llama a ' || f.nombre, ', ') from prueba.habia f join prueba.habia q on q.nombre <> f.nombre and q.texto ~ ('\m' || replace(f.nombre, '.', '\.') || '\s*\(')
     where f.nombre like 'p%.%' and f.nombre not in (select nombre from hay) and (q.nombre in (select nombre from hay) or q.nombre like 'la tarea %')"
}
nueva $N; for x in $SIGUEN; do aplica "$x"; done; habia; b -c "drop function private.photo_tick()" > /dev/null; colgadas="$(colgadas)"
t "Relojes que comparten conexión, C17: borrar una función que corre un reloj compartido sale en rojo [$colgadas]" "$([ "$colgadas" = "la tarea photo_tick llama a private.photo_tick" ] && echo 1)"

for m in $TOCAN; do
  n="$(basename "$m" .sql)"; nueva $N; for x in $SIGUEN; do [ "$x" = "$m" ] && break; aplica "$x"; done
  habia
  ( b -1 -f "$m" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
  for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
  # Las tablas que ya existían y que la migración no deja usar mientras se publica.
  tomadas="$(b -c "select string_agg(l.relation::regclass::text, ' ' order by 1) from (select distinct relation from pg_locks where locktype = 'relation' and granted and database = (select oid from pg_database where datname = current_database())
    and mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')) l join pg_class c on c.oid = l.relation and c.relkind = 'r' join pg_namespace s on s.oid = c.relnamespace and s.nspname in ('public', 'private')")"
  acciones; wait
  [ "$(cat "$TMP/publica.rc")" = 0 ] || mala "$n no entró: $(grep -m1 ERROR "$TMP/publica")"
  t "C17 $n: el latido que entró mientras se publicaba quedó guardado y terminado" \
    "$([ "$(b -c "select count(*) from public.guard_beats b where b.id = prueba.u('b2') and coalesce((to_jsonb(b) ->> 'settled')::boolean, true)")" = 1 ] && echo 1)"
  t "C44 $n: el pánico que empieza mientras se publica entra al primer intento, y los avisos y el latido también $(errores)" \
    "$([ -z "$(errores)" ] && [ "$(b -c "select (select count(*) from public.panic_events) || ' ' || (select count(*) from public.guard_beats where id = prueba.u('b2'))")" = "1 1" ] && echo 1)"
  colgadas="$(colgadas)"
  sigue=""; for x in $SIGUEN; do [ -n "$sigue" ] && aplica "$x"; [ "$x" = "$m" ] && sigue=1; done
  quedo > "$TMP/quedo"; mal="$(igual)"; [ -z "$mal" ] || { antes_de "$m"; mal="$(igual "$TMP/antes")"; }
  t "C112 $n: no borra ninguna función que todavía llame algo que ya se estaba usando: quien empezó antes la llama al seguir $colgadas" "$([ -z "$colgadas" ] && echo 1)"
  t "C45 C104 $n: cada alerta queda entera, como en calma antes o después: hechos, colores, números, mensajes y a quién se le avisó $mal" "$([ -z "$mal" ] && echo 1)"
  i=0; for tabla in $tomadas; do i=$((i+1)); COPIAS="$COPIAS ${N}_$i"; ocupada "$m" "$tabla" "$i" > "$TMP/ocupada$i" & done; wait
  for i in $(seq $i); do IFS='|' read -r tabla espera rc falla < "$TMP/ocupada$i"
    t "C36 $n, con $tabla ocupada varios segundos: ningún pánico ni alerta espera más de 3 (el que más, $espera ms), y la migración entra después $falla" \
      "$([ -z "$falla" ] && [ "$espera" -lt 3000 ] && [ "$rc" = 0 ] && echo 1)"; done
done

# La que empezó antes de publicar: espera su propio candado, que otra tarea suelta 4 segundos después, y todavía no llega a las alertas.
nueva $N
( b -c "begin" -c "select pg_advisory_xact_lock(hashtext('dnd:' || prueba.u('g2')::text))" -c "select pg_sleep(4)" -c "commit" >/dev/null ) &
for i in $(seq 100); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and granted")" -ge 1 ] && break; sleep 0.02; done
telefono & for i in $(seq 100); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and not granted")" = 1 ] && break; sleep 0.02; done
t0=$(ms); cayo=""; for x in $SIGUEN; do b -1 -f "$x" > "$TMP/publica" || cayo="$cayo $(basename "$x"): $(grep -m1 ERROR "$TMP/publica")"; done; tardo=$(( $(ms) - t0 ))
wait; panico; haz "${RECHAZO/REINTENTA/false}"; haz "g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')"; haz "$CORTE"; va; no_puede; manda; quedo > "$TMP/quedo"; mal="$(igual)"
t "C46 una acción que empezó antes de publicar termina bien y deja lo mismo que en calma (publicar tardó $tardo ms)$cayo $(errores) $mal" \
  "$([ -z "$cayo$(errores)$mal" ] && echo 1)"

# C25 de docs/disenos/quien-esta-en-el-puesto.md (reglas base 1 y 5): se cambia quién contesta "¿quién está en el puesto?" con guardas entregando y
# recibiendo mientras la migración ya hizo lo suyo y no lo ha guardado, en la primera, entre las dos y en la segunda.
QUIEN="$(ls supabase/migrations/*_quien_esta_en_el_puesto_[12].sql 2>/dev/null)"
if [ -n "$QUIEN" ]; then
  recibe() { haz "$1: select r_id from public.record_handover(gen_random_uuid(), prueba.u(''$2''), ''$3'', ''[]''::jsonb, p_lat => 14.6, p_lng => -90.5)"; }
  nueva $N; for x in $SIGUEN; do [[ "$x" = *_quien_esta_en_el_puesto_1.sql ]] && break; aplica "$x"; done
  b -c "delete from public.guard_sites where guard_id = prueba.u('g3') and site_id <> prueba.u('porton-sitio')" > /dev/null
  recibe g3 porton reception; cayo=""
  for x in $QUIEN; do
    ( b -1 -f "$x" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
    for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
    recibe g1 garita delivery & recibe g3 caseta reception & wait; [ "$(cat "$TMP/publica.rc")" = 0 ] || cayo="$cayo $(grep -m1 ERROR "$TMP/publica")"
    recibe g1 garita reception; recibe g3 porton reception
  done
  sale="$(b -c "select string_agg(sp.name || ': ' || (select count(*) from private.post_people(sp.id) k where k.reception_id is not null and k.guard_id = prueba.u(q.g)) || ' de ' || (select count(*) from private.post_people(sp.id) k where k.reception_id is not null), ', ' order by sp.name)
    from (values ('g1', 'garita'), ('g3', 'porton')) q (g, p) join public.site_posts sp on sp.id = prueba.u(q.p)")"
  sin="$(b -c "select count(*) from public.post_handovers h where h.kind = 'reception' and h.post_id is not null and not exists (select 1 from public.post_stays s where s.reception_id = h.id)")"
  t "C25 (reglas base 1 y 5) con guardas entregando y recibiendo mientras se publica: ninguna acción falla, ningún acta se queda sin anotar y cada puesto tiene al suyo ($sale; sin anotar: $sin)$cayo $(errores)" \
    "$([ -z "$cayo$(errores)" ] && [ "$sin" = 0 ] && [[ "$sale" =~ ^[^:]+:\ 1\ de\ 1,\ [^:]+:\ 1\ de\ 1$ ]] && echo 1)"
fi
# C24 de docs/disenos/quien-decide-la-falta.md (regla base 36): el supervisor cierra con falta mientras se publica quién la decide. En cada una de las
# dos migraciones, uno empezó antes y espera a que suelten esa alerta, y otro empieza con la migración hecha y sin guardar. Cada cierre queda entero:
# la falta puesta por el supervisor, como antes, o reportada y por decidir, como después. Decir "Caso cerrado" en una que quedó por decidir es FALLA.
# Al guarda le llega un solo aviso, y se mira cuál: "Se registró una falta" si quedó como antes; el de dar su versión, por su llave, si quedó como después.
FALTA="$(ls supabase/migrations/*_quien_decide_la_falta_[12].sql 2>/dev/null)"
if [ -n "$FALTA" ]; then
  cierra_con_falta() { haz "sup: select public.case_close(prueba.u(''falta$1''), ''fault'', ''round_missed'', ''No hizo la ronda'')"; }
  nueva $N; for x in $SIGUEN; do [[ "$x" = *_quien_decide_la_falta_1.sql ]] && break; aplica "$x"; done
  b -c "insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, kind, severity, title) select prueba.u('falta' || i), prueba.u('empresa'), prueba.u('garita-sitio'), prueba.u('g1'), 'round', gen_random_uuid(), 'ronda_incompleta', 'orange', 'Ronda ' || i
    from generate_series(1, 5) i" > "$TMP/ins"; cayo="$(grep -m1 ERROR "$TMP/ins")"; i=0
  for x in $FALTA; do
    i=$((i+1)); antes=$i; i=$((i+1))
    ( b -c "begin" -c "select 1 from public.alerts where id = prueba.u('falta$antes') for update" -c "select pg_sleep(4)" -c "commit" > /dev/null ) &
    for k in $(seq 200); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(4)%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
    cierra_con_falta $antes &
    for k in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where not granted and locktype in ('transactionid', 'tuple')")" -ge 1 ] && break; sleep 0.02; done
    ( b -1 -f "$x" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
    for k in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
    cierra_con_falta $i; wait; [ "$(cat "$TMP/publica.rc")" = 0 ] || cayo="$cayo $(grep -m1 ERROR "$TMP/publica")"
  done
  cierra_con_falta 5
  sale="$(b -c "select string_agg(case
      when a.case_state = 'closed' and a.case_outcome = 'fault' and a.closed_by = prueba.u('sup') and not a.review_pending and e.k = 'closed' and m.k like 'Caso cerrado%' and w.k = 'Se registró una falta en tu historial' then 'antes'
      when a.case_state = 'open' and a.case_outcome is null and a.closed_by is null and a.reviewed_at is null and a.review_pending and a.resolved_by = prueba.u('sup') and e.k = 'reported' and m.k like 'Reportó%' and w.llaves = 'fault_pending:' || a.id || ':0' then 'después'
      else 'a medias: ' || a.case_state || ' ' || coalesce(e.k, '-') || ' ' || coalesce(m.k, '-') || ' avisos: ' || coalesce(w.k, 'ninguno') end, ', ' order by a.title)
    from public.alerts a, lateral (select string_agg(kind, '+') as k from public.alert_case_events where alert_id = a.id) e, lateral (select string_agg(body, '+' order by created_at) as k from public.alert_messages where alert_id = a.id) m,
         lateral (select string_agg(title, '+' order by created_at) as k, string_agg(dedupe_key, '+' order by created_at) as llaves from public.push_outbox where user_id = prueba.u('g1') and data ->> 'alert_id' = a.id::text) w where a.title like 'Ronda _'")"
  t "C24 (regla base 36) el supervisor cierra con falta mientras se publica: cada cierre queda entero, como antes o como después ($sale)$cayo $(errores)" \
    "$([ -z "$cayo$(errores)" ] && [[ "$sale" =~ ^(antes|después)(,\ (antes|después)){3},\ después$ ]] && echo 1)"
fi
# C26 de docs/disenos/ningun-reloj-saca-del-puesto.md (regla base 27): Ana recibió Garita hace 10 horas, le tocaba salir hace 60 minutos, se fue sin entregar y
# calla hace 40. El reloj de cada minuto iba a la mitad cuando se publica: sigue con su texto viejo, que llama a las funciones que sacaban del puesto. Tiene
# que terminar sin error y sin sacarla, con la primera migración sola y con las dos (la segunda lo espera).
SACA="$(ls supabase/migrations/*_ningun_reloj_saca_del_puesto_[12].sql 2>/dev/null)"
if [ -n "$SACA" ]; then
  a_la_mitad() {  # las migraciones que entran mientras el reloj está a la mitad. Deja en SALE qué contestó el reloj y cómo quedó ella.
    local x reloj; nueva $N; for x in $SIGUEN; do [[ "$x" = *_ningun_reloj_saca_del_puesto_1.sql ]] && break; aplica "$x"; done
    b -c "update public.site_posts set shift_hours = 9 where id = prueba.u('garita')" -c "delete from public.shifts where guard_id = prueba.u('g1')" \
      -c "update public.post_handovers set created_at = now() - interval '10 hours', happened_at = now() - interval '10 hours' where actor_id = prueba.u('g1') and kind = 'reception'" \
      -c "update public.post_stays set since = now() - interval '10 hours' where guard_id = prueba.u('g1') and ended_at is null" \
      -c "update public.guard_presence set last_beat_at = now() - interval '40 minutes', happened_at = now() - interval '40 minutes', inside_site = false, outside_since = now() - interval '45 minutes' where guard_id = prueba.u('g1')" \
      -c "create function prueba.freno() returns integer language plpgsql as \$\$ begin perform pg_advisory_xact_lock(26); return 0; end \$\$" \
      -c "do \$\$ begin execute replace(pg_get_functiondef('private.shift_rules_tick()'::regprocedure), 'private.post_short_tick()', 'prueba.freno()'); end \$\$" > "$TMP/c26"
    ( b -c "begin" -c "select pg_advisory_xact_lock(26)" -c "select pg_sleep(4) as freno" -c "commit" > /dev/null ) &
    for x in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and granted and objid = 26")" = 1 ] && break; sleep 0.02; done
    b -c "select private.shift_rules_tick()" > "$TMP/c26reloj" &
    for x in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and not granted and objid = 26")" = 1 ] && break; sleep 0.02; done
    for x in "$@"; do b -1 -f "$x" > "$TMP/publica" || echo "ERROR $(grep -m1 ERROR "$TMP/publica")" >> "$TMP/c26"; done; wait
    SALE="$(grep -hm1 ERROR "$TMP/c26" "$TMP/c26reloj" | head -1)$(b -c "select case when count(*) = 1 and bool_and(k.stale and not k.counts) then 'ausente y sigue siendo su turno' else 'la sacaron' end from private.post_people(prueba.u('garita')) k where k.guard_id = prueba.u('g1')") $(b -c "select count(*) from public.post_holder_ends where guard_id = prueba.u('g1')")"
  }
  for q in "$(echo $SACA | cut -d' ' -f1)" "$(echo $SACA)"; do
    a_la_mitad $q; t "C26 (regla base 27) un reloj a la mitad cuando entran $(echo $q | wc -w) de las 2 migraciones: termina bien y no saca a la ausente ($SALE)" "$([ "$SALE" = "ausente y sigue siendo su turno 0" ] && echo 1)"
  done
  # Contraprueba: con el cuerpo de antes en las dos que se borran, ese mismo reloj la saca; con el borrado en la primera, falla.
  awk '/^CREATE OR REPLACE FUNCTION private.post_(release_tick|stay_expire)\(/ { salta = 1 } !salta { print } salta && /^AS \$function\$.*\$function\$;$/ { salta = 0 }' $(echo $SACA | cut -d' ' -f1) > "$TMP/viejo.sql"
  a_la_mitad "$TMP/viejo.sql"; t "C26 contraprueba: si la primera les dejara su cuerpo de antes, la sacaría ($SALE)" "$([[ "$SALE" = "la sacaron 1" ]] && echo 1)"
  { cat "$TMP/viejo.sql"; grep '^drop function' $(echo $SACA | cut -d' ' -f2); } > "$TMP/junto.sql"
  a_la_mitad "$TMP/junto.sql"; t "C26 contraprueba: si se borraran en la primera, el reloj fallaría ($SALE)" "$([[ "$SALE" = *"does not exist"* ]] && echo 1)"
fi
# C16 de docs/disenos/la-hora-del-toque.md (regla base 33): se cambia quién decide a qué hora pasó algo mientras entran a la vez un pánico, un acta de
# hace 30 h con su contador y una novedad de hace 10 h. Cada una queda una vez y con una hora entera: la de antes (recortada a 24 h y a 2 h) o la verdadera.
HORA="$(ls supabase/migrations/*_la_hora_del_toque_[12].sql 2>/dev/null)"
if [ -n "$HORA" ]; then
  tarde() {
    panico & haz "g3: select r_id from public.record_handover(prueba.n(''acta''), prueba.u(''porton''), ''reception'', ''[]''::jsonb, p_lat => 14.6, p_lng => -90.5, p_happened_at => now() - interval ''30 hours'', p_clock => ''{\"age_s\": 108000}'')" &
    haz "g1: select public.add_log_entry(prueba.n(''tarde''), prueba.u(''garita-sitio''), prueba.u(''garita''), ''novedad'', ''nota'', now() - interval ''10 hours'')" &
  }
  horas() { b -c "select concat_ws(' ', (select count(*) from public.panic_events),
    (select string_agg(round(extract(epoch from now() - happened_at) / 3600)::text, ',') from public.post_handovers where client_id = prueba.u('acta')),
    (select string_agg(round(extract(epoch from now() - happened_at) / 3600)::text, ',') from public.site_log where id = prueba.u('tarde')))"; }
  for m in $HORA; do
    n="$(basename "$m" .sql)"; nueva $N; for x in $SIGUEN; do [ "$x" = "$m" ] && break; aplica "$x"; done
    ( b -1 -f "$m" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
    for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
    tarde; wait; sale="$(horas)"
    t "C16 $n: el pánico, el acta y la novedad entran una vez, cada una con la hora de antes entera o la nueva entera ($sale) $(errores)" \
      "$([ "$(cat "$TMP/publica.rc")" = 0 ] && [ -z "$(errores)" ] && [[ "$sale" =~ ^1\ (24|30)\ (2|10)$ ]] && echo 1)"
  done
  # Con todo publicado entra quien tiene turno: g3 lo tenía en el Portón hace 30 horas.
  nueva $N; for x in $SIGUEN; do aplica "$x"; done
  b -c "insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (prueba.u('empresa'), prueba.u('porton-sitio'), prueba.u('porton'), prueba.u('g3'), now() - interval '31 hours', now() - interval '20 hours')" > /dev/null
  tarde; wait; sale="$(horas)"
  t "C16 con todo publicado: el acta queda hace 30 h y la novedad hace 10 h ($sale) $(errores)" "$([ -z "$(errores)" ] && [ "$sale" = "1 30 10" ] && echo 1)"
fi
# C19 de docs/disenos/version-del-guarda-en-la-conversacion.md (regla base 36): el guarda no acepta la consecuencia mientras se publica quién lee su
# versión. En cada una de las dos migraciones, uno empezó antes y espera a que suelten esa alerta, y otro empieza con la migración hecha y sin
# guardar. Se mira lo que quedó escrito: con el texto de antes, en la consecuencia y en el historial; con el nuevo, solo en el historial. En los dos,
# un mensaje en la conversación y un aviso a la administración. Con todo publicado ya no queda ninguna copia, y no se perdió ninguna.
VERSION="$(ls supabase/migrations/*_version_del_guarda_[12].sql 2>/dev/null)"
if [ -n "$VERSION" ]; then
  no_acepta() { haz "g1: select public.case_consequence_answer(prueba.u(''version$1''), ''disagree'', ''No fui yo $1'')"; }
  escrito() { b -c "select string_agg(case when c.state = 'disagreed' and e.k = 'No fui yo ' || i and m.k = 'No estoy de acuerdo con la consecuencia: No fui yo ' || i and w.k = 1
        then case when c.guard_comment is null then 'después' when c.guard_comment = e.k then 'antes' else 'a medias: otra copia' end
      else 'a medias: ' || c.state || ' ' || coalesce(e.k, '-') || ' ' || coalesce(m.k, '-') || ' avisos ' || w.k end, ', ' order by i)
    from generate_series(1, $1) i join public.case_consequences c on c.alert_id = prueba.u('version' || i), lateral (select string_agg(note, '+') as k from public.case_consequence_events where alert_id = c.alert_id and kind = 'disagreed') e,
         lateral (select string_agg(body, '+') as k from public.alert_messages where alert_id = c.alert_id and kind = 'fault_reply') m,
         lateral (select count(*) as k from public.push_outbox where user_id = prueba.u('adm') and data ->> 'alert_id' = c.alert_id::text and dedupe_key like 'case_consequence_answer:%') w"; }
  nueva $N; for x in $SIGUEN; do [[ "$x" = *_version_del_guarda_1.sql ]] && break; aplica "$x"; done
  b -c "insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, kind, severity, title) select prueba.u('version' || i), prueba.u('empresa'), prueba.u('garita-sitio'), prueba.u('g1'), 'round', gen_random_uuid(), 'ronda_incompleta', 'orange', 'Versión ' || i
    from generate_series(1, 5) i" -c "insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, state, decided_by) select prueba.u('version' || i), prueba.u('empresa'), prueba.u('garita-sitio'), prueba.u('g1'), 'verbal', 'Nota', 'notified', prueba.u('adm')
    from generate_series(1, 5) i" > "$TMP/ins"; cayo="$(grep -m1 ERROR "$TMP/ins")"; i=0; sale=""
  for x in $VERSION; do
    i=$((i+1)); antes=$i; i=$((i+1))
    ( b -c "begin" -c "select 1 from public.alerts where id = prueba.u('version$antes') for update" -c "select pg_sleep(4)" -c "commit" > /dev/null ) &
    for k in $(seq 200); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(4)%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
    no_acepta $antes &
    for k in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where not granted and locktype in ('transactionid', 'tuple')")" -ge 1 ] && break; sleep 0.02; done
    ( b -1 -f "$x" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
    for k in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
    no_acepta $i; wait; [ "$(cat "$TMP/publica.rc")" = 0 ] || cayo="$cayo $(grep -m1 ERROR "$TMP/publica")"
    sale="$sale$(escrito $i); "
  done
  no_acepta 5; sale="$sale$(escrito 5)"
  t "C19 (regla base 36) el guarda no acepta la consecuencia mientras se publica: su versión queda entera, como antes o como después, y al final sin copias ($sale)$cayo $(errores)" \
    "$([ -z "$cayo$(errores)" ] && [[ "$sale" =~ ^antes,\ (antes|después)\;\ después(,\ después){3}\;\ después(,\ después){4}$ ]] && echo 1)"
fi
# C33 de docs/disenos/la-puerta-del-cuaderno.md (regla base 33): se cambia quién lee la hora de lo que llega tarde mientras un "No puedo llegar" y un "no puedo
# dejar el puesto", los dos con una hora que no se puede comprobar, ya empezaron y esperan. Terminan con el texto de antes, y dejan la misma alerta y la
# misma constancia que en calma. Otros dos empiezan con la migración hecha y sin guardar.
PUERTA="$(ls supabase/migrations/*_la_puerta_del_cuaderno.sql 2>/dev/null)"
if [ -n "$PUERTA" ]; then
  sin_hora() {
    haz "sup2: select public.cover_cant_arrive((select shift_id from public.shift_events where event = ''covered'' and covered_by = prueba.u(''sup2'') order by created_at limit 1), ''averia'', null, now() - interval ''3 hours'', null)" &
    haz "g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'', now() - interval ''3 hours'')" & }
  # Lo mandaron hace 4 horas: el toque de hace 3 es de después.
  hace_rato="update public.shift_events set created_at = created_at - interval '4 hours', happened_at = happened_at - interval '4 hours' where event = 'covered' and covered_by = prueba.u('sup2')"
  constancias() { b -c "select count(*) || ' constancias: ' || coalesce(string_agg(n.kind || ' hace ' || round(extract(epoch from now() - n.said_at) / 60) || ' min', ', ' order by n.kind), 'ninguna') from private.note_receipts n"; }
  nueva $N; for x in $SIGUEN; do aplica "$x"; done; b -c "$hace_rato" > /dev/null; sin_hora; wait; quedo > "$TMP/calma33"; c33="$(constancias)"
  t "C33 en calma: los dos entran, con su constancia ($c33) $(errores)" "$([ -z "$(errores)" ] && [[ "$c33" = "2 constancias"* ]] && echo 1)"
  for cuando in antes durante; do
    nueva $N; for x in $SIGUEN; do [ "$x" = "$PUERTA" ] && break; aplica "$x"; done; b -c "$hace_rato" > /dev/null
    if [ $cuando = antes ]; then
      ( b -c "begin" -c "select private.cover_lock(site_id) from (select distinct site_id from public.shift_events where covered_by = prueba.u('sup2')) s" -c "select 1 from public.photo_tasks for update" -c "select pg_sleep(5)" -c "commit" > /dev/null ) &
      for i in $(seq 300); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(5)%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
      sin_hora; for i in $(seq 100); do esperan="$(b -c "select count(*) from pg_stat_activity where datname = current_database() and wait_event_type = 'Lock'")"; [ "$esperan" -ge 2 ] && break; sleep 0.02; done
    fi
    ( b -1 -f "$PUERTA" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
    if [ $cuando = durante ]; then
      for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
      sin_hora; esperan=2
    fi
    wait; quedo > "$TMP/quedo"; sale="$(constancias)"
    t "C33 $([ $cuando = antes ] && echo "empezaron antes de publicar y terminan después" || echo "empiezan con la migración hecha y sin guardar"): la misma alerta y la misma constancia que en calma ($sale; esperaban $esperan) $(errores) $(diff "$TMP/calma33" "$TMP/quedo" | head -6)" \
      "$([ "$(cat "$TMP/publica.rc")" = 0 ] && [ -z "$(errores)" ] && [ "$esperan" -ge 2 ] && [ "$sale" = "$c33" ] && cmp -s "$TMP/calma33" "$TMP/quedo" && echo 1)"
  done
fi
# "Lo que ya había empezado", de docs/disenos/el-turno-dice-su-puesto.md (regla base 1): monitoreo iba a la mitad de mandar a cubrir el Portón cuando se publica. Sigue con su
# texto viejo, que no marca la cobertura; la segunda migración lo espera y la marca. Y quien manda entre una y otra ya la marca solo.
PUESTO="$(ls supabase/migrations/*_el_turno_dice_su_puesto_[12].sql 2>/dev/null)"
if [ -n "$PUESTO" ]; then
  envio_a_la_mitad() {  # la primera y la segunda. El envío sigue cuando la segunda ya lo espera, o cuando ya terminó. Deja en SALE cómo quedó la cobertura.
    local x; nueva $N; for x in $SIGUEN; do [[ "$x" = *_el_turno_dice_su_puesto_1.sql ]] && break; aplica "$x"; done; : > "$TMP/c31"; rm -f "$TMP/publica.rc"
    b -c "create table prueba.suelta ()" > /dev/null
    ( b -c "begin" -c "select private.cover_lock(prueba.u('porton-sitio'))" -c "do \$\$ begin for i in 1..1200 loop exit when exists (select 1 from prueba.suelta); perform pg_sleep(0.05); end loop; end \$\$" -c "commit" > /dev/null ) &
    for x in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and granted")" -ge 1 ] && break; sleep 0.02; done
    manda & for x in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and not granted")" -ge 1 ] && break; sleep 0.02; done
    b -1 -f "$1" > "$TMP/publica" || grep -m1 ERROR "$TMP/publica" >> "$TMP/c31"
    ( b -1 -f "$2" > "$TMP/publica" || grep -m1 ERROR "$TMP/publica" >> "$TMP/c31"; echo 1 > "$TMP/publica.rc" ) &
    for x in $(seq 1200); do [ -e "$TMP/publica.rc" ] && break
      [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like '%v_antes%' and query not like '%pg_stat_activity where%' and wait_event = 'PgSleep'")" -ge 1 ] && break; sleep 0.05; done
    b -c "insert into prueba.suelta default values" > /dev/null; wait
    SALE="$(cat "$TMP/c31")$(b -c "select coalesce(string_agg(case when sh.is_cover then 'marcada' else 'sin marcar' end || case when sh.post_id = prueba.u('porton') then ' en su puesto' else ' en otro puesto' end
        || case when exists (select 1 from public.shift_events e where e.shift_id = sh.id and e.event = 'covered' and e.covered_by = prueba.u('g3')) then ' y va g3' else ' y no va nadie' end, ', '), 'ninguna')
      from public.shifts sh where sh.guard_id = prueba.u('g3') and sh.notes like 'Cobertura:%' and not sh.cancelled") $(errores)"
  }
  envio_a_la_mitad $PUESTO; t "ENVIO (regla base 1) un envío a cubrir a la mitad cuando entran las dos migraciones: queda entero y marcado como cobertura ($SALE)" "$([ "$SALE" = "marcada en su puesto y va g3 " ] && echo 1)"
  nueva $N; for x in $SIGUEN; do aplica "$x"; [[ "$x" = *_el_turno_dice_su_puesto_1.sql ]] && manda; done
  SALE="$(b -c "select coalesce(string_agg(is_cover::text, ','), 'ninguna') from public.shifts where guard_id = prueba.u('g3') and not cancelled") $(errores)"
  t "ENVIO quien manda a cubrir entre una y otra: marcada ($SALE)" "$([ "$SALE" = "true " ] && echo 1)"
  # Contraprueba: si la segunda no esperara a lo que venía de antes, esa cobertura quedaría sin marcar o el envío fallaría.
  awk '/^-- .* 1\. Que termine/ { salta = 1 } /^-- .* 2\. Quién/ { salta = 0 } !salta' $(echo $PUESTO | cut -d' ' -f2) > "$TMP/sin_espera.sql"
  envio_a_la_mitad $(echo $PUESTO | cut -d' ' -f1) "$TMP/sin_espera.sql"; t "ENVIO contraprueba: si la segunda no lo esperara, no quedaría así ($SALE)" "$([ "$SALE" != "marcada en su puesto y va g3 " ] && echo 1)"
fi
# C11 y C17 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md (reglas base 27 y 33): antes de publicar entró, con 3 horas de atraso, que g3 recibió el Portón y lo
# entregó una hora después. Mientras se publica, g1 entrega Garita y g3 recibe la Caseta sin señal. Ninguna acta falla ni se queda sin anotar, cada estancia
# queda con la hora de sus actas, y volver a correr esa corrección no cambia nada.
ESTANCIA="$(ls supabase/migrations/*_la_estancia_guarda_la_hora_del_toque.sql 2>/dev/null)"
if [ -n "$ESTANCIA" ]; then
  firma() { haz "$1: select r_id from public.record_handover(gen_random_uuid(), prueba.u(''$2''), ''$3'', ''[]''::jsonb, p_lat => 14.6, p_lng => -90.5, p_happened_at => now() - interval ''$4 minutes'', p_clock => ''{\"age_s\": $(($4 * 60))}'')"; }
  # Lo que dice cada estancia contra sus actas: "bien" si empieza y termina a la hora en que se tocaron.
  estancias() { b -c "select concat_ws(' ', count(*), 'estancias,', count(*) filter (where s.since is distinct from coalesce(h.happened_at, h.created_at) or z.id is not null and s.ended_at is distinct from greatest(coalesce(z.happened_at, z.created_at), s.since)), 'con otra hora,',
      (select count(*) from public.post_handovers x where x.kind = 'reception' and x.post_id is not null and not exists (select 1 from public.post_stays y where y.reception_id = x.id)), 'sin anotar')
    from public.post_stays s join public.post_handovers h on h.id = s.reception_id left join public.post_handovers z on z.id = s.ended_ref and s.reason in ('delivered', 'moved', 'renewed')"; }
  foto() { b -c "select md5(string_agg(s::text, '|' order by s.id)) from public.post_stays s"; }
  nueva $N; for x in $SIGUEN; do [ "$x" = "$ESTANCIA" ] && break; aplica "$x"; done
  b -c "delete from public.guard_sites where guard_id = prueba.u('g3') and site_id <> prueba.u('porton-sitio')" > /dev/null
  firma g3 porton reception 180; firma g3 porton delivery 120; antes="$(estancias)"
  ( b -1 -f "$ESTANCIA" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
  for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
  firma g1 garita delivery 0 & firma g3 caseta reception 30 & wait; cayo=""; [ "$(cat "$TMP/publica.rc")" = 0 ] || cayo="$(grep -m1 ERROR "$TMP/publica")"
  sale="$(estancias)"; foto="$(foto)"
  t "C17 la estancia guarda la hora del toque: con guardas firmando mientras se publica, ninguna acta falla ni se pierde, y todas dicen su hora (antes: $antes; ahora: $sale)$cayo $(errores)" \
    "$([ -z "$cayo$(errores)" ] && [[ "$antes" != *" 0 con otra hora"* ]] && [[ "$sale" = *" 0 con otra hora, 0 sin anotar" ]] && echo 1)"
  sed -n '/^-- Las estancias que ya existen/,$p' "$ESTANCIA" > "$TMP/corrige.sql"; b -1 -f "$TMP/corrige.sql" > "$TMP/publica" || cayo="$(grep -m1 ERROR "$TMP/publica")"
  t "C11 volver a corregir las estancias que ya existían no cambia ninguna $cayo" "$([ -z "$cayo" ] && grep -q '^update' "$TMP/corrige.sql" && [ "$(foto)" = "$foto" ] && echo 1)"
fi
# "Lo que ya había empezado", de docs/disenos/entra-quien-tiene-turno.md (reglas base 1, 3 y 4; C22): se pone la puerta mientras g2, que tiene turno, inicia y recibe
# Garita, y g3, que no tiene ninguno, recibe el Portón. Quien empezó antes espera su candado, termina con el texto de antes y se queda con su puesto. Quien toca
# con la migración hecha y sin guardar se juzga con la puerta puesta. Nadie ve otro error, ni se queda la migración esperando a un guarda que la espera a ella.
PUERTA="$(ls supabase/migrations/*_entra_quien_tiene_turno.sql 2>/dev/null)"
if [ -n "$PUERTA" ]; then
  acta() { haz "$1: select r_id from public.record_handover(gen_random_uuid(), prueba.u(''$2''), ''$3'', ''[]''::jsonb, p_lat => 14.6, p_lng => -90.5)"; }
  quien() { b -c "select string_agg(sp.name || ': ' || coalesce((select string_agg(pr.full_name, ' y ' order by pr.full_name) from public.post_stays s join public.profiles pr on pr.id = s.guard_id where s.post_id = sp.id and s.ended_at is null), 'nadie'), ', ' order by sp.name)
    from public.site_posts sp where sp.id in (prueba.u('garita'), prueba.u('porton'))"; }
  for cuando in antes durante; do
    nueva $N; for x in $SIGUEN; do [ "$x" = "$PUERTA" ] && break; aplica "$x"; done; rm -f "$TMP/publica.rc"
    b -c "create table prueba.suelta ()" -c "update public.shifts set ends_at = now() where guard_id = prueba.u('g1') and ends_at > now()" \
      -c "insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (prueba.u('empresa'), prueba.u('garita-sitio'), prueba.u('garita'), prueba.u('g2'), now(), now() + interval '8 hours')" \
      -c "delete from public.guard_sites where guard_id = prueba.u('g3') and site_id <> prueba.u('porton-sitio')" > "$TMP/ins"; cayo="$(grep -m1 ERROR "$TMP/ins")"
    if [ $cuando = antes ]; then
      ( b -c "begin" -c "select private.post_person_lock(prueba.u('g2'))" -c "select private.post_person_lock(prueba.u('g3'))" -c "do \$\$ begin for i in 1..1200 loop exit when exists (select 1 from prueba.suelta); perform pg_sleep(0.05); end loop; end \$\$" -c "commit" > /dev/null ) &
      for i in $(seq 200); do [ "$(b -c "select count(*) from pg_locks where locktype = 'advisory' and granted")" -ge 2 ] && break; sleep 0.02; done
      acta g2 garita reception & acta g3 porton reception &
      for i in $(seq 200); do esperan="$(b -c "select count(*) from pg_locks where locktype = 'advisory' and not granted")"; [ "$esperan" -ge 2 ] && break; sleep 0.02; done
      b -1 -f "$PUERTA" > "$TMP/publica"; echo $? > "$TMP/publica.rc"; b -c "insert into prueba.suelta default values" > /dev/null
    else
      ( b -1 -f "$PUERTA" -c "select pg_sleep(1.5) as publicando" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
      for i in $(seq 1500); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(1.5) as publicando%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
      b -c "select prueba.haz('g2: ' || prueba.inicia('g2', 'garita-sitio', 'inicia-g2'))" > /dev/null & acta g2 garita reception & acta g3 porton reception &
      for i in $(seq 60); do esperan="$(b -c "select count(*) from pg_stat_activity where datname = current_database() and wait_event_type = 'Lock'")"; [ "$esperan" -ge 2 ] && break; sleep 0.02; done
    fi
    wait; sale="$(quien)"; cayo="$cayo$(errores)"; [ "$(cat "$TMP/publica.rc")" = 0 ] || cayo="$cayo $(grep -m1 ERROR "$TMP/publica")"
    if [ $cuando = antes ]; then
      t "PUERTA (C22) quien estaba recibiendo desde antes de publicar entra, con turno o sin él, y a nadie se le quita ($sale; esperaban $esperan)$cayo" \
        "$([ -z "$cayo" ] && [ "$esperan" -ge 2 ] && [ "$sale" = "Garita: Guarda Dos, Portón: Guarda Tres" ] && echo 1)"
      acta g3 porton delivery; cayo="$(errores)"; acta g3 porton reception; sale="$(quien)"
      t "PUERTA (C22) con la puerta puesta, g3 entrega y ya no puede volver a recibir sin turno ($sale; lee: $(errores))$cayo" \
        "$([ -z "$cayo" ] && [ "$sale" = "Garita: Guarda Dos, Portón: nadie" ] && [[ "$(errores)" = *"No tiene turnos asignados en "* ]] && echo 1)"
    else
      t "PUERTA (C22) quien toca con la migración hecha y sin guardar espera y se juzga con la puerta puesta: g2 inicia y entra, y g3 lee por qué no ($sale; esperaban $esperan)$cayo" \
        "$([[ "$cayo" =~ ^ERROR\ 42501\ No\ tiene\ turnos\ asignados\ en\ [^/]*$ ]] && [ "$esperan" -ge 2 ] && [ "$sale" = "Garita: Guarda Dos, Portón: nadie" ] && echo 1)"
    fi
  done
fi
# C22 de docs/disenos/una-sola-pregunta-de-panicos.md: se publica el índice de los pánicos abiertos con un "VOY" a medias, que tiene ocupada la fila
# de su pánico 3 segundos, y mientras tanto entran más SOS. El "VOY" queda, ningún SOS se pierde y ninguno espera más que un intento corto.
INDICE="$(ls supabase/migrations/*_indice_de_panicos_abiertos.sql 2>/dev/null)"
if [ -n "$INDICE" ]; then
  nueva $N; for x in $SIGUEN; do [ "$x" = "$INDICE" ] && break; aplica "$x"; done
  panico
  ( b -c "begin" -c "select prueba.haz('sup: select public.attend_panic(prueba.n(''sos''))')" -c "select pg_sleep(3) as voy" -c "commit" > /dev/null ) &
  for i in $(seq 200); do [ "$(b -c "select count(*) from pg_stat_activity where datname = current_database() and query like 'select pg_sleep(3) as voy%' and state = 'active'")" = 1 ] && break; sleep 0.02; done
  rm -f "$TMP/publica.rc"; ( b -1 -f "$INDICE" > "$TMP/publica"; echo $? > "$TMP/publica.rc" ) &
  espera=0; entran=0; for i in $(seq 60); do t0=$(ms); haz "g2: select public.trigger_panic(prueba.n(''mas$i''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())"
    tardo=$(( $(ms) - t0 )); [ "$tardo" -gt "$espera" ] && espera=$tardo; entran=$i; [ -e "$TMP/publica.rc" ] && break; sleep 0.1; done; wait
  sale="$(b -c "select (select attended_by = prueba.u('sup') from public.panic_events where id = prueba.n('sos')) || ' ' || (select count(*) from public.panic_events p where p.id in (select prueba.n('mas' || g) from generate_series(1, $entran) g))
    || ' ' || (select indisvalid from pg_index where indexrelid = to_regclass('public.panic_events_unclosed_idx'))") $(cat "$TMP/publica.rc") $(errores)"
  t "C22 el índice de los pánicos abiertos se publica con un VOY a medias y $entran SOS entrando: el VOY queda, entran todos y el que más esperó fue $espera ms ($sale)" \
    "$([ "$sale" = "true $entran true 0 " ] && [ "$espera" -lt 1500 ] && [ "$entran" -ge 3 ] && echo 1)"
fi
echo "INFORME:$r"
