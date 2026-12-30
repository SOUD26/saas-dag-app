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
# Cómo termina un cierre con falta a medias: C24 de docs/disenos/quien-decide-la-falta.md, al final.
# Uso: publicar_con_gente_adentro.sh <url de la base de pruebas>. Solo usa esa dirección para crear bases aparte, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"; . "$COMUN/base_antes.sh"
cd "$RAIZ"
N=publicando; . "$COMUN/publicar.sh"

# C24 de docs/disenos/quien-decide-la-falta.md (regla base 36): el supervisor cierra con falta mientras se publica quién la decide. En cada una de las
# dos migraciones, uno empezó antes y espera a que suelten esa alerta, y otro empieza con la migración hecha y sin guardar. Cada cierre queda entero:
# la falta puesta por el supervisor, como antes, o reportada y por decidir, como después. Decir "Caso cerrado" en una que quedó por decidir es FALLA.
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
      when a.case_state = 'closed' and a.case_outcome = 'fault' and a.closed_by = prueba.u('sup') and not a.review_pending and e.k = 'closed' and m.k like 'Caso cerrado%' and w.n = 1 then 'antes'
      when a.case_state = 'open' and a.case_outcome is null and a.closed_by is null and a.reviewed_at is null and a.review_pending and a.resolved_by = prueba.u('sup') and e.k = 'reported' and m.k like 'Reportó%' and w.n = 0 then 'después'
      else 'a medias: ' || a.case_state || ' ' || coalesce(e.k, '-') || ' ' || coalesce(m.k, '-') || ' avisos ' || w.n end, ', ' order by a.title)
    from public.alerts a, lateral (select string_agg(kind, '+') as k from public.alert_case_events where alert_id = a.id) e, lateral (select string_agg(body, '+' order by created_at) as k from public.alert_messages where alert_id = a.id) m,
         lateral (select count(*) as n from public.push_outbox where user_id = prueba.u('g1') and data ->> 'alert_id' = a.id::text) w where a.title like 'Ronda _'")"
  t "C24 (regla base 36) el supervisor cierra con falta mientras se publica: cada cierre queda entero, como antes o como después ($sale)$cayo $(errores)" \
    "$([ -z "$cayo$(errores)" ] && [[ "$sale" =~ ^(antes|después)(,\ (antes|después)){3},\ después$ ]] && echo 1)"
fi
echo "INFORME:$r"
