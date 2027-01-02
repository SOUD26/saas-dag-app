# Lo que comparten publicar_con_gente_adentro.sh y publicar_accion_por_accion.sh. Se usa después de preparar.sh y base_antes.sh, con N (el nombre
# de las bases que crea): deja ${N}_antes, un sitio como está antes de publicar, y cómo hacer una acción, publicar y mirar qué quedó.
COPIAS="$COPIAS $N"; B="${DB%/*}/$N"
b() { psql "$B" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }
errores() { cat "$TMP/haz" 2>/dev/null; b -c "select coalesce(string_agg(distinct contesta, ' / '), '') from prueba.pasos where contesta like 'ERROR%'"; }
haz() { local s; s="$(b -c "select prueba.haz('$1')")" || echo "ERROR no corrió: $s" >> "$TMP/haz"; }
RECHAZO="g1: select public.report_rejected_op(prueba.n(''oo''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''sin motivo'', now(), REINTENTA)"

base_antes "${N}_antes" 20261226070700_alertas_lo_que_se_agrega.sql
# PUBLICA cambia las migraciones por otras: sirve para ver que la prueba falla con una forma de publicar que no sirve.
SIGUEN="${PUBLICA:-$SIGUEN}"
TOCAN="$(grep -liE '\balerts?\b|alert_|panic' $SIGUEN | tail -8 | tr '\n' ' ')"
# Las acciones van a la vez: cada una con su número, o la contestación de una taparía el error de otra.
b_antes() { psql "$ANTES" -qAtX -v ON_ERROR_STOP=1 -c "$1" 2>&1; }
b_antes "create sequence prueba.paso start 1000; do \$\$ begin execute replace(pg_get_functiondef('prueba.haz'::regproc), 'coalesce((select max(n) from prueba.pasos), 0) + 1', 'nextval(''prueba.paso'')'); end \$\$; grant usage on sequence prueba.paso to authenticated" >/dev/null
b_antes "select prosrc ~ 'nextval' from pg_proc where oid = 'prueba.haz'::regproc" | grep -qx t || mala "las acciones a la vez se tapan los errores"
# Lo que ya había: un registro que se está reintentando y una foto pedida.
B="$ANTES"; haz "${RECHAZO/REINTENTA/true}"
haz "datos: insert into public.photo_points (id, company_id, site_id, name) values (prueba.u(''fp''), prueba.u(''empresa''), prueba.u(''garita-sitio''), ''Portón'')"
haz "sup: select public.photo_request(prueba.u(''garita-sitio''), prueba.u(''fp''), null, null, ''nota'', null, 5)"
# Un guarda que cortó el teléfono: su "Sin señales" ya la cerró el supervisor, y el teléfono vuelve diciendo que fue a mano.
haz "llave: g1"; haz "calla: g1 21"; haz "reloj: select private.presence_tick()"
haz "sup: select public.case_close((select id from public.alerts where source = ''presence''), ''justified'', null, ''nota'')"
CORTE="g1: $(b -c "select prueba.late_llave('g1', 'b2', null, 'apagado_a_mano')" | sed "s/'/''/g")"
[ "$(b -c "select string_agg(case_state, ',') from public.alerts where source = 'presence'")" = closed ] || mala "la alerta del teléfono cortado no quedó cerrada antes de publicar: $(b -c "select string_agg(contesta, ' / ') from prueba.pasos")"
# Un segundo sitio con dos puestos: a uno ya va el otro supervisor, y al otro nadie. Y una alerta abierta que nadie ha tomado.
haz "datos: insert into public.site_posts (id, company_id, site_id, name, cover_from, cover_to, guards_on_duty, guards_required) select prueba.n(''caseta''), company_id, site_id, ''Caseta'', cover_from, cover_to, 1, 1 from public.site_posts where id = prueba.u(''porton'')"
haz "datos: update public.site_posts set guards_on_duty = 1, guards_required = 1 where id = prueba.u(''porton'')"
haz "datos: insert into public.post_handovers (id, company_id, site_id, post_id, actor_id, kind, created_at) select prueba.n(''entrega-'' || p), prueba.u(''empresa''), prueba.u(''porton-sitio''), prueba.u(p), prueba.u(''g2''), ''delivery'', now() - interval ''8 minutes'' from unnest(array[''caseta'', ''porton'']) p"
haz "reloj: select private.relief_tick()"
haz "datos: insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u(''g3''), prueba.u(''porton-sitio''), prueba.u(''empresa''))"
haz "sup2: select public.site_cover_open(p_site => prueba.u(''porton-sitio''), p_covered_by => null, p_until => now() + interval ''5 hours'', p_note => ''nota'', p_post => prueba.u(''caseta''), p_eta => now() + interval ''20 minutes'')"
haz "g2: select public.report_rejected_op(prueba.n(''suelta''), prueba.u(''garita-sitio''), ''log'', ''Suelta'', ''sin motivo'', now(), false)"
[ -z "$(errores)" ] || mala "lo que ya había no quedó: $(errores)"
B="${DB%/*}/$N"
# Una copia de lo que ya había, con sus horas al día: la que se saca minutos después de otra no puede traer todo minutos más viejo.
b_antes "create table prueba.hecha as select clock_timestamp() as a" > /dev/null
# El aviso "Despertar" que ya salió lleva en su llave la hora del último latido, y la llave no se corre: si la copia se saca justo un minuto después,
# el latido corrido cae otra vez en esa hora y el siguiente "Despertar" no sale. Por eso a esa llave se le quita la hora.
nueva() { copia_de "$1" "${N}_antes"; psql "${DB%/*}/$1" -qAtX -c "select prueba.corre(a - now()) from prueba.hecha; update public.push_outbox set dedupe_key = 'wake:antes:' || id where kind = 'wake'" > /dev/null; }

aplica() { b -1 -f "$1" > "$TMP/publica" || mala "$(basename "$1") no entró: $(grep -m1 ERROR "$TMP/publica")"; b -c "select prueba.ver_horas()" > /dev/null; }
# Los relojes que terminan un pánico, ponen el número que no se pudo dar en el momento (dos acciones a la vez se turnan la numeración) y hacen
# sonar lo que le toca a cada alerta (antes, mientras se publica el PR 226, dejan como la escalera las deja las que escribió un texto viejo).
relojes() { local x; for x in panic_finish_tick alert_number_tick alert_old_settle alert_ladder_tick; do
  [ -n "$(b -c "select to_regproc('private.$x')")" ] && b -c "select private.$x()" > /dev/null; done; }
# Todo lo que quedó: cada alerta con todos sus datos menos códigos, horas y detalle, si tiene número, y a quién se le avisó qué. Cada renglón
# empieza con la alerta de la que habla: así se ve si una quedó mitad de una manera y mitad de la otra.
# Una hora de otro día se escribe con su fecha (26/12 23:51): cerca de medianoche, una copia la lleva y la otra no, y es la misma hora.
quedo() { relojes; b -c "select k || '¦' || x from (
    select a.title || coalesce(' en ' || o.name, '') as k, 'alerta: ' || (select string_agg(j.k || ' ' || regexp_replace(j.v, '(\d\d/\d\d )?\d+:\d+', 'N:N', 'g'), ', ' order by j.k collate \"C\") from jsonb_each_text(to_jsonb(a) - '{title,detail,case_no}'::text[]) j(k, v)
                                                where v is not null and v not in ('false', '0') and v !~ '^[0-9a-f]{8}-[0-9a-f]{4}-' and v !~ '^\d{4}-\d\d-\d\dT')
           || ' · número ' || (a.case_no is not null) as x from public.alerts a left join public.site_posts o on o.id = a.post_id
    union all select coalesce(a.title || coalesce(' en ' || o.name, ''), p.title), 'aviso a ' || n.nombre || ': ' || p.kind || case when p.data ? 'ring' then ' que suena' else '' end || ' · ' || regexp_replace(p.title, '(\d\d/\d\d )?\d+(:\d+)?', 'N', 'g') from public.push_outbox p left join prueba.nombres n on n.id = p.user_id
      left join public.alerts a on a.id::text = p.data ->> 'alert_id' left join public.site_posts o on o.id = a.post_id
    union all select a.title || coalesce(' en ' || o.name, ''), 'mensaje de ' || m.author_name || ': ' || regexp_replace(m.body, '(\d\d/\d\d )?\d+', 'N', 'g') from public.alert_messages m join public.alerts a on a.id = m.alert_id left join public.site_posts o on o.id = a.post_id
    union all select 'falla', 'falla anotada: ' || e.area || ' ' || e.message from public.app_errors e) y order by k || '¦' || x collate \"C\""; }
# Lo mismo que en calma, alerta por alerta: entera como con todo publicado, o entera como antes de la migración ($1, si se pasa). Escribe lo que no.
igual() {  # archivo de lo hecho en calma antes de esa migración
  awk -F'¦' -v conotro="${1:-}" 'function pon(i) { L[i, $1] = L[i, $1] $0 "\n"; todas[$1] = 1 }
    FILENAME == ARGV[1] { pon(1); next } FILENAME == ARGV[2] { pon(2); next } { pon(3) }
    END { for (k in todas) if (L[1, k] != L[2, k] && (conotro == "" || L[1, k] != L[3, k]))
      printf "[%s] quedó: %s con todo publicado: %s%s\n", k, L[1, k], L[2, k], conotro == "" ? "" : " antes: " L[3, k] }' \
    "$TMP/quedo" "${CALMA:-$TMP/calma}" ${1:+"$1"} | tr '\n' ' ' | cut -c1-1500; }
