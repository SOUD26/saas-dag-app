#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ del CANDADO DEL PUESTO (docs/disenos/candado-del-puesto.md, C101 a C116, C121, C127, C128, C130,
# C131, C138, C139 y C145). Cada caso, en orden fijo: la primera persona toca y tarda 1,2 s en guardar; la segunda toca en ese
# hueco. Se mide si la segunda ESPERÓ (más de 600 ms) o no (menos de 300 ms), qué leyó, y cómo quedó todo.
# Y C17 de docs/disenos/ningun-reloj-saca-del-puesto.md: dos ausencias y dos relojes a la vez.
# No basta con contar choques: quitar un candado también da "cero choques", y las dos personas quedan en el mismo puesto.
# Uso: candado_del_puesto.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   SOLO="c101 c105"  solo esos casos     VER=1  imprime lo que contestó cada lado
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
. "$COMUN/dos_a_la_vez.sh"

# Preguntas que se repiten.
en_puesto() { v "(select coalesce(string_agg(p.full_name, ',' order by p.full_name), 'nadie') from private.post_guards(c.$1) g join public.profiles p on p.id = g.guard_id where g.counts)"; }
fines() { v "(select count(*) from public.shift_events e where e.event = 'cover_ended' and e.shift_id = c.$1)"; }

c101() { monta recibe:recibe; dos c.nuevo "$(hace recibe)" c.titular "select public.record_handover(gen_random_uuid(), c.p1, 'reception', '[]'::jsonb)"
  local n; n="$(v "(select count(*) from public.post_handovers h where h.post_id = c.p1 and h.kind = 'reception')")"
  di "C101 dos guardas reciben a la vez un puesto de uno: el segundo espera, quedan dos actas, cuenta solo él y su acta dice que el anterior no entregó" \
     "$([ "$A$B" = okok ] && espero && [ "$n" = 2 ] && [ "$(en_puesto p1)" = Titular ] && [[ "$RB" == *"El turno anterior no entregó el puesto"* && "$RA" != *"no entregó"* ]] && echo 1)" "$n actas, en el puesto $(en_puesto p1), le dice: $RB"; }
c102() { monta recibe:dos; q -f "$COMUN/cupo_de_dos.sql" >/dev/null; arma "update public.site_posts set guards_required = 2, guards_on_duty = 2 where id = (select p1 $(DE))"
  q -c "with n as (select cruces.persona(c.co, 'guard', 'Extra') id, c.s, c.co $(DE)) insert into public.guard_sites (guard_id, site_id, company_id) select id, s, co from n" >/dev/null
  q -c "begin; select cruces.soy(c.titular) $(DE); set local role authenticated; select public.record_handover(gen_random_uuid(), c.p1, 'reception', '[]'::jsonb) $(DE); commit" >/dev/null
  dos c.nuevo "$(hace recibe)" "(select g.id from public.profiles g where g.company_id = c.co and g.full_name = 'Extra')" "select public.record_handover(gen_random_uuid(), c.p1, 'reception', '[]'::jsonb)"
  local e; e="$(en_puesto p1)"
  di "C102 puesto de dos con un lugar libre y dos guardas a la vez: el segundo espera y nunca cuentan tres: entra por quien llevaba más tiempo y su acta lo dice" "$([ "$A$B" = okok ] && espero && [ "$e" = Extra,Nuevo ] && [[ "$RB" == *"no entregó"* ]] && echo 1)" "$e"; }
c103() { monta recibe:quitar; dos c.nuevo "$(hace recibe)" c.adm "$(hace quitar)"
  di "C103 recibe y le quitan el sitio: quitar espera y lee en qué puesto está" "$([ "$A" = ok ] && espero && [[ "$B" == "Nuevo está en Garita"* ]] && [ "$(en_puesto p1)" = Nuevo ] && echo 1)"
  monta quitar:recibe; dos c.adm "$(hace quitar)" c.nuevo "$(hace recibe)"
  di "C103 le quitan el sitio y recibe: recibir espera y lee que ya no lo tiene y a quién llamar" "$([ "$A" = ok ] && espero && [ "$B" = "Usted ya no tiene asignado el sitio Portal 1. Llame a su supervisor para recibir nuevas instrucciones." ] && [ "$(en_puesto p1)" = nadie ] && echo 1)"; }
c104() { monta recibe:apagar; dos c.nuevo "$(hace recibe)" c.adm "$(hace apagar)"
  di "C104 recibe y apagan el sitio: apagar espera y lee en qué puesto está" "$([ "$A" = ok ] && espero && [[ "$B" == "Nuevo está en Garita"* ]] && [ "$(v "(select active from public.sites where id = c.s)")" = t ] && echo 1)"
  monta apagar:recibe; dos c.adm "$(hace apagar)" c.nuevo "$(hace recibe)"
  di "C104 apagan el sitio y recibe: recibir espera y lee que lo desactivaron y a quién llamar" "$([ "$A" = ok ] && espero && [ "$B" = "El sitio Portal 1 fue desactivado. Llame a su supervisor para recibir nuevas instrucciones." ] && [ "$(en_puesto p1)" = nadie ] && echo 1)"; }
c105() { monta recibe:llega; dos c.nuevo "$(hace recibe)" c.beto "$(hace llega)"
  di "C105 el relevo recibe y quien venía a cubrir toca Llegué: espera y lee que ya no está cubriendo, por qué y a quién llamar" "$([ "$A" = ok ] && espero && [[ "$B" == "Usted no está cubriendo este turno. Su cobertura de Garita, Portal 1 terminó a las "*": ya no le toca ir. Llame a su supervisor para recibir nuevas instrucciones." ]] && [ "$(en_puesto p1)" = Nuevo ] && echo 1)"; }
c106() { monta recibe:manda; dos c.nuevo "$(hace recibe)" c.sup2 "select public.shift_cover(c.sh, c.sup2, null, 'voy', now() + interval '10 minutes', true)"
  di "C106 el relevo recibe y mandan a cubrir: espera y decide viendo la recepción" "$([ "$A" = ok ] && espero && [[ "$B" == *"no hay nada que cubrir."* ]] && [ "$(en_puesto p1)" = Nuevo ] && echo 1)"; }
c107() { monta recibe:se_va; dos c.nuevo "$(hace recibe)" c.sup "$(hace se_va)"
  di "C107 el relevo recibe y quien cubría toca Me voy: espera, y la cobertura termina una sola vez" "$([ "$A" = ok ] && espero && [[ "$B" != *"duplicate"* && "$B" != *deadlock* ]] && [ "$(fines sh)" = 1 ] && [ "$(en_puesto p1)" = Nuevo ] && echo 1)" "fines $(fines sh)"; }
c108() { monta recibe:cambia_sitio; dos c.nuevo "$(hace recibe)" c.sup "$(hace cambia_sitio)"
  local l; l="$(v "(select count(*) from public.shift_events e where e.event = 'cover_arrived' and e.shift_id = c.sh2)")"
  di "C108 el relevo recibe el primer puesto y quien lo cubría marca Llegué en otro sitio: espera, una termina una vez y la otra empieza" "$([ "$A$B" = okok ] && espero && [ "$(fines sh)" = 1 ] && [ "$l" = 1 ] && [ "$(en_puesto p1)" = Nuevo ] && echo 1)" "fines $(fines sh), llegadas $l"; }
# A quién le suena un SOS: rol y nombre, sin repetir.
suena() { v "(select coalesce(string_agg(distinct p.role || ' ' || p.full_name, ', '), 'nadie') from public.panic_events e join public.push_outbox x on x.data ->> 'event_id' = e.id::text join public.profiles p on p.id = x.user_id where e.sender_id = c.$1)"; }
sos() { echo "select public.trigger_panic(gen_random_uuid(), c.s, null, 14.6, -90.5)"; }
sos_mientras() {  # número, montaje, quién hace la otra, qué hace, quién aprieta, texto
  monta "$2:solo"; q -c "begin; select cruces.soy(c.$5) $(DE); set local role authenticated; $(sos) $(DE); commit" >/dev/null; local antes; antes="$(suena "$5")"
  monta "$2"; dos "$3" "$(hace "$4")" "c.$5" "$(sos)"; local s; s="$(suena "$5")"
  di "$1 $6: se acepta, no espera y suena a los mismos que sin el cruce ($s)" "$([ "$A$B" = okok ] && no_espero && [ "$s" = "$antes" ] && [ "$s" != nadie ] && echo 1)" "sin el cruce: $antes"; }
c109() { sos_mientras C109 quitar:panico c.adm quitar nuevo "SOS de quien está perdiendo el sitio"; }
c110() { sos_mientras C110 apagar:panico c.adm apagar titular "SOS mientras apagan el sitio"; }
c111() { sos_mientras C111 ficha:panico c.adm ficha ana "SOS de quien está en su puesto mientras guardan la ficha"
         sos_mientras C111 recibe:panico c.nuevo recibe ana "SOS de quien está en su puesto mientras otro recibe"; }
c112() { monta recibe:alta_turno; dos c.nuevo "$(hace recibe)" c.adm "$(hace alta_turno)"
  di "C112 alta de un turno del puesto mientras alguien recibe: se guarda y no espera" "$([ "$A$B" = okok ] && no_espero && [ "$(v "(select count(*) from public.shifts x where x.site_id = c.s and x.starts_at > now() + interval '20 hours')")" = 1 ] && echo 1)"; }
c113() { local o w hecho orden
  for o in se_va cambia_sitio recibe rota apagar; do for orden in caso_despues caso_antes; do
    monta "cierra_caso:$o"; w="$(quien "$o")"
    if [ $orden = caso_despues ]; then dos "$w" "$(hace "$o")" c.adm "$(hace cierra_caso)"; else dos c.adm "$(hace cierra_caso)" "$w" "$(hace "$o")"; fi
    case $o in se_va) hecho="$(v "not exists (select 1 from private.post_guards(c.p1) g where g.guard_id = c.sup and g.counts)")";;
      cambia_sitio) hecho="$(v "exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.shift_id = c.sh2)")";;
      recibe) hecho="$([ "$(en_puesto p1)" = Nuevo ] && echo t)";; rota) hecho="$([ "$(en_puesto p1)" = Ana ] && echo t)";;
      apagar) hecho="$(v "(select not active from public.sites where id = c.s)")";; esac
    local cerrado; cerrado="$(v "(select bool_and(a.case_state = 'closed') from public.alerts a where a.id = cruces.caso_abierto(c))")"
    di "C113 Cerrar caso y $o, $orden: los dos quedan hechos" "$([ "$A$B" = okok ] && [ "$hecho" = t ] && [ "$cerrado" = t ] && echo 1)" "hecho $hecho, cerrado $cerrado"
  done; done; }
c114() {  # el sitio menor tiene el puesto mayor: quien ordene solo por puesto los pide al revés
  local i d=0 m f="$TMP/$BASHPID"; for i in 1 2 3; do monta desactiva_dos:orden
    m="$(v "case when c.s < c.s2 then c.s2 else c.s end")"
    psql "$DB" -qAt -c "begin; select private.cover_lock('$m'); select pg_sleep(1); commit" >/dev/null 2>&1 & sleep 0.2
    psql "$DB" -qAt -c "set deadlock_timeout = '100ms'; begin; select private.sites_lock(array[c.s, c.s2]) $(DE); commit" >"$f.x" 2>&1 & sleep 0.3
    psql "$DB" -qAt -c "set deadlock_timeout = '100ms'; begin; select private.posts_lock(array(select sp.id from public.site_posts sp where sp.site_id in (c.s, c.s2))) $(DE); commit" >"$f.y" 2>&1 & wait
    grep -qE ERROR "$f.x" "$f.y" && d=$((d+1)); done
  di "C114 una toma los dos sitios y otra los dos puestos, con los puestos en orden contrario: 3 veces, $d choques" "$([ $d = 0 ] && echo 1)"; }
c115() { monta cambia_sitio:cruza; dos c.sup "$(hace cambia_sitio)" c.sup2 "$(hace cruza)"
  local n; n="$(v "(select string_agg(k.full_name || ' ' || k.n, ', ' order by k.full_name) from (select p.full_name, count(*) n from public.site_posts sp, private.post_guards(sp.id) g join public.profiles p on p.id = g.guard_id where sp.site_id in (c.s, c.s2) and g.counts and g.guard_id in (c.sup, c.sup2) group by 1) k)")"
  di "C115 dos personas se cambian de sitio a la vez, cada una al de la otra: sin error y cada una en un solo puesto" "$([ "$A$B" = okok ] && [ "$n" = "Sahir 1, Sonia 1" ] && echo 1)" "$n"; }
# Candados de ese sitio que se quedó el reloj aunque no pudo con todos.
SIN_CANDADOS="(select count(*) from pg_locks l where l.pid = pg_backend_pid() and l.locktype = 'advisory' and l.granted and (l.classid::bigint << 32 | l.objid::bigint) = hashtextextended('cover:' || c.s::text, 0))"
c116() { local p
  solo estricto:manda:relojes; arma "update public.guard_temp_assignments set valid_until = now() - interval '1 minute' where site_id = (select s $(DE)) and ended_at is null"
  p="(select count(*) from public.guard_temp_assignments g where g.site_id = c.s and g.ended_at is null)"; [ "$(v "$p")" = 1 ] || echo "C116 no se armó el permiso vencido: FALLA"
  dos c.ana "$(hace entrega)" "" "select private.temp_assign_tick()::text || ' ' || $SIN_CANDADOS"
  local a1; a1="$(v "$p")"; q -c "select private.temp_assign_tick()" >/dev/null
  di "C116 el reloj de los permisos encuentra ocupado un puesto del sitio: no espera, no se queda con ningún candado y lo hace en la siguiente pasada" "$([ "$A$B" = okok ] && no_espero && [ "$RB" = "0 0" ] && [ "$a1" = 1 ] && [ "$(v "$p")" = 0 ] && echo 1)" "$RB, antes $a1, después $(v "$p")"
  solo recibe:reloj_fuera; dos c.ana "$(hace entrega)" "" "select private.cover_left_check(c.p1)::text || ' ' || $SIN_CANDADOS"; a1="$(fines sh)"; q -c "select private.cover_left_check(c.p1) $(DE)" >/dev/null
  di "C116 el reloj de quien salió y no volvió, igual" "$([ "$A$B" = okok ] && no_espero && [ "$RB" = "0 0" ] && [ "$a1$(fines sh)" = 01 ] && echo 1)" "$RB, fines $a1 y $(fines sh)"
  solo ausente:uno; dos "" "select private.posts_lock(array[c.p2])" "" "select private.post_absent_tick()::text || ' ' || $SIN_CANDADOS"; a1="$(notas)"; q -c "select private.post_absent_tick()" >/dev/null
  di "C116 el reloj que anota al que se fue sin entregar, igual" "$([ "$A$B" = okok ] && no_espero && [ "$RB" = "0 0" ] && [ "$a1$(notas)" = 01 ] && echo 1)" "$RB, notas $a1 y $(notas)"; }
# Cuántas veces quedó escrito que alguien se fue sin entregar, en los puestos de ese sitio.
notas() { v "(select count(*) from public.site_log l where l.site_id = c.s and l.body like '%no entregó y%su turno sigue abierto.')"; }
en_acta() { v "(select count(*) from public.post_holder_ends x join public.post_handovers h on h.id = x.reception_id where h.post_id = c.p2 and h.actor_id = c.ana)"; }
c121() { local p="(select count(*) from public.guard_temp_assignments g where g.site_id = c.s and g.guard_id = c.beto and g.ended_at is null)"
  monta estricto:manda:t; q -c "begin; select cruces.soy(c.beto) $(DE); set local role authenticated; $(hace llega) $(DE); commit" >/dev/null
  q -c "begin; set local session_replication_role = replica; insert into public.post_handovers (id, company_id, site_id, post_id, actor_id, kind, created_at, happened_at) select gen_random_uuid(), c.co, c.s, c.p1, c.beto, 'reception', now(), now() $(DE); select hechos.recarga(c.co) $(DE); update public.guard_temp_assignments set valid_until = now() - interval '1 minute' where site_id = (select s $(DE)) and ended_at is null; commit" >/dev/null
  q -c "select private.temp_assign_tick()" >/dev/null; A=ok; B=ok; MB=0
  di "C121 vence el permiso de quien tiene el puesto: no se le quita" "$([ "$(v "$p")" = 1 ] && [ "$(v "(select g.active from public.guard_sites g where g.site_id = c.s and g.guard_id = c.beto)")" = t ] && echo 1)" "permisos $(v "$p")"
  monta estricto:manda:u; arma "update public.guard_temp_assignments set valid_until = now() - interval '1 minute' where site_id = (select s $(DE)) and ended_at is null"
  q -c "begin; select cruces.soy(c.beto) $(DE); set local role authenticated; $(hace no_llega) $(DE); commit" >/dev/null
  dos c.sup2 "select public.shift_cover(c.sh, c.beto, null, 'otra vez', now() + interval '10 minutes', true)" "" "select private.temp_assign_tick()"; q -c "select private.temp_assign_tick()" >/dev/null
  di "C121 y si en ese instante lo mandan otra vez, el reloj no espera y el permiso nuevo queda" "$([ "$A$B" = okok ] && no_espero && [ "$(v "$p")" = 1 ] && [ "$(v "(select g.active from public.guard_sites g where g.site_id = c.s and g.guard_id = c.beto)")" = t ] && echo 1)" "permisos $(v "$p")"; }
c127() { local w orden; for w in recibe_otro primero; do for orden in desactiva_antes desactiva_despues; do
    monta "desactiva_dos:recibe_otro:$w"; local s="$(hace recibe_otro)"; [ $w = primero ] && s="select public.record_handover(gen_random_uuid(), c.p2, 'reception', '[]'::jsonb)"
    if [ $orden = desactiva_antes ]; then dos c.adm "$(hace desactiva_dos)" c.nuevo "$s"; else dos c.nuevo "$s" c.adm "$(hace desactiva_dos)"; fi
    local n; n="$(v "(select coalesce(string_agg(p.full_name, ','), 'nadie') from public.site_posts sp, private.post_guards(sp.id) g join public.profiles p on p.id = g.guard_id where sp.site_id in (c.s, c.s2) and g.counts)")"
    di "C127 desactivan a quien tiene puestos en dos sitios y otro recibe ($w, $orden): sin error, ella sin ninguno y él con el suyo" "$([ "$A$B" = okok ] && [ "$n" = Nuevo ] && echo 1)" "$n"
  done; done; }
c128() { local o; for o in se_va recibe; do
    monta "$o:reloj_fuera"; dos "$(quien $o)" "$(hace $o)" "" "$(hace reloj_fuera)"; q -c "$(hace reloj_fuera) $(DE)" >/dev/null
    di "C128 $o y después el reloj de quien salió: el reloj no espera y la cobertura termina una sola vez" "$([ "$A$B" = okok ] && no_espero && [ "$(fines sh)" = 1 ] && echo 1)" "fines $(fines sh)"
    monta "$o:reloj_fuera"; dos "" "$(hace reloj_fuera)" "$(quien $o)" "$(hace $o)"
    di "C128 el reloj de quien salió y después $o: sin error técnico y termina una sola vez" "$([ "$A" = ok ] && espero && [[ "$B" != *duplicate* && "$B" != *deadlock* ]] && { [ $o = se_va ] || [ "$B" = ok ]; } && [ "$(fines sh)" = 1 ] && echo 1)" "fines $(fines sh)"
  done; }
tramos() { v "(select count(*) from public.shift_coverages x where x.post_id = c.p2 and x.ended_at is null)"; }
c130() { local visto="select public.relief_ack(c.p2)"
  solo visto:a; dos c.sup "$visto" c.sup2 "$visto"
  di "C130 Visto y Visto: el segundo espera, queda un solo tramo y lee que ya está visto" "$([ "$A$B" = okok ] && espero && [ "$(tramos)" = 1 ] && [[ "$RB" == *already* ]] && [[ "$RA" != *already* ]] && echo 1)" "$RB, tramos $(tramos)"
  solo visto:b; dos c.sup "$visto" c.sup2 "select public.relief_decide(c.p2, 'stay')"
  di "C130 Visto y la decisión de otro supervisor: espera, sin error y un solo tramo" "$([ "$A$B" = okok ] && espero && [ "$(tramos)" -le 1 ] && echo 1)" "tramos $(tramos)"
  solo visto:c; dos c.sup2 "select public.relief_decide(c.p2, 'stay')" c.sup "$visto"
  di "C130 la decisión y después Visto: espera, sin error técnico y un solo tramo" "$([ "$A" = ok ] && espero && [[ "$B" != *duplicate* && "$B" != *deadlock* ]] && [ "$(tramos)" -le 1 ] && echo 1)" "tramos $(tramos)"
  solo visto:d; dos c.sup "$visto" "" "select private.relief_tick()"
  di "C130 Visto y después el reloj: el reloj no espera y queda un solo tramo" "$([ "$A$B" = okok ] && no_espero && [ "$(tramos)" = 1 ] && echo 1)" "tramos $(tramos)"
  solo visto:e; dos "" "select private.relief_tick()" c.sup "$visto"
  di "C130 el reloj y después Visto: espera, sin error y un solo tramo, visto por él" "$([ "$A$B" = okok ] && espero && [ "$(tramos)" = 1 ] && [ "$(v "(select bool_and(x.acked_by = c.sup) from public.shift_coverages x where x.post_id = c.p2 and x.ended_at is null)")" = t ] && echo 1)" "tramos $(tramos)"; }
c131() { solo ausente:cierra_turno; dos c.adm "$(hace cierra_turno)" "" "select private.post_absent_tick()" ; q -c "select private.post_absent_tick()" >/dev/null
  di "C131 el administrador le cierra el turno y el reloj anota al ausente: un solo cierre, el reloj no espera y no anota a quien ya no lo tiene" "$([ "$A$B" = okok ] && no_espero && [ "$(en_acta)$(notas)" = 10 ] && echo 1)" "cierres $(en_acta), notas $(notas)"
  solo ausente:cierra_turno; dos "" "select private.post_absent_tick()" c.adm "$(hace cierra_turno)" "select private.next_case_no(c.co) $(DE)"
  di "C131 el reloj, con la numeración ya tomada, lo anota y el administrador le cierra el turno: una nota y un solo cierre, sin error técnico" "$([ "$A" = ok ] && [[ "$B" != *deadlock* && "$B" != *duplicate* ]] && [ "$(en_acta)$(notas)" = 11 ] && echo 1)" "cierres $(en_acta), notas $(notas)"; }
# C17 de docs/disenos/ningun-reloj-saca-del-puesto.md: Ana, en Fase 1, y el titular, en Garita, se fueron hace horas sin entregar.
dos_ausentes() { solo "ausente:$1"; q -c "begin; set local session_replication_role = replica; insert into public.post_handovers (company_id, site_id, post_id, actor_id, kind, created_at, happened_at) select c.co, c.s, c.p1, c.titular, 'reception', now() - interval '40 hours', now() - interval '40 hours' $(DE); update public.shifts set starts_at = now() - interval '40 hours', ends_at = now() - interval '30 hours' where id = (select sh $(DE)); insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m, outside_since) select c.titular, c.co, c.s, now() - interval '3 hours', now() - interval '3 hours', 14.6, -90.5, false, 400, now() - interval '5 hours' $(DE); select hechos.recarga(c.co) $(DE); commit" >/dev/null; }
c17() { local r="select private.post_absent_tick()" n
  dos_ausentes 17a; dos "" "$r" "" "$r"; n="$(notas)"; q -c "$r" >/dev/null
  di "C17 dos ausentes y dos relojes a la vez: el segundo no espera, cada uno queda escrito una sola vez y los dos siguen con su puesto" "$([ "$A$B" = okok ] && no_espero && [ "$RA$RB" = 20 ] && [ "$n$(notas)" = 22 ] && [ "$(v "(select count(*) from public.post_stays s where s.site_id = c.s and s.ended_at is null and s.reception_id is not null)")" = 2 ] && echo 1)" "$RA y $RB, notas $n y $(notas)"
  dos_ausentes 17b; dos c.nuevo "$(hace recibe)" "" "$r"; q -c "$r" >/dev/null
  di "C17 reciben el puesto del ausente y pasa el reloj: no espera, gana quien recibe y del que ya no lo tiene no se escribe nada" "$([ "$A$B" = okok ] && no_espero && [ "$RB" = 1 ] && [ "$(en_puesto p1)" = Nuevo ] && [ "$(notas)" = 1 ] && echo 1)" "$RB, en el puesto $(en_puesto p1), notas $(notas)"
  dos_ausentes 17c; dos "" "$r" c.nuevo "$(hace recibe)"
  di "C17 pasa el reloj y en ese segundo reciben: espera a que quede escrito y gana quien recibe" "$([ "$A$B" = okok ] && espero && [ "$(en_puesto p1)" = Nuevo ] && [ "$(notas)" = 2 ] && echo 1)" "en el puesto $(en_puesto p1), notas $(notas)"; }
nuevo_sitio() { echo "select (public.save_site(null, jsonb_build_object('name', '$1', 'lat', 14.6, 'lng', -90.5, 'radius_m', 100, 'assign_guards', true, 'posts', jsonb_build_array(jsonb_build_object('name', 'Entrada', 'cover_from', '00:00', 'cover_to', '00:00', 'shift_hours', 12, 'guards_required', 1, 'guards', jsonb_build_array(c.nuevo)))), false) is not null)"; }
c138() { monta ficha:nueva; dos c.adm "$(nuevo_sitio Uno)" c.adm "$(nuevo_sitio Dos)"
  local n; n="$(v "(select count(distinct s.name) || ' ' || count(distinct sp.id) || ' ' || count(distinct (g.guard_id, g.site_id)) from public.sites s left join public.site_posts sp on sp.site_id = s.id left join public.guard_sites g on g.site_id = s.id and g.active where s.company_id = c.co and s.name in ('Uno', 'Dos'))")"
  di "C138 dos sitios nuevos a la vez, cada uno con su puesto y su guarda: quedan completos y ninguno espera" "$([ "$A$B" = okok ] && no_espero && [ "$n" = "2 2 2" ] && echo 1)" "sitios, puestos y guardas: $n"; }
c139() { monta recibe:llega; dos c.nuevo "$(hace recibe)" c.ana "$(hace llega)"
  di "C139 a quien nunca mandaron, Llegué le contesta sin esperar aunque alguien esté recibiendo" "$([ "$A" = ok ] && no_espero && [[ "$B" == "Usted no está cubriendo este turno"* ]] && echo 1)"; }
# C145: candados que no cambian el orden y por eso el guion no los echa de menos. Aquí se ve qué pasa si alguien los quita.
c145() { local ev="(select e.id from public.shift_events e where e.event = 'covered' and e.shift_id = c.sh order by e.happened_at desc limit 1)"
  # Lo que se guarda mientras: la ida de Beto terminó. Quien pone al día la alerta tiene que esperar a leerlo.
  local fin="insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason, ref_id, source_id) select c.co, c.s, c.sh, c.titular, 'cover_ended', 'app', clock_timestamp(), c.adm, 'Admin', 'admin', 'prueba', $ev, $ev"
  local a="(select cover_state from public.alerts where id = cruces.caso_abierto(c))"
  monta manda:vence; q -c "update public.shift_cover_eta set eta = now() - interval '1 minute' where event_id = (select $ev $(DE))" >/dev/null
  dos "" "$fin" "" "select private.alert_commit('vence', p_event => $ev)" "select private.cover_lock(c.s) $(DE)"
  local dice="(select count(*) from public.alert_messages m where m.alert_id = cruces.caso_abierto(c) and m.body like '%y no llegó.%')"
  di "C145 el reloj da por vencida una ida que otro está terminando: espera, ve que ya terminó y no dice que no llegó" "$([ "$A$B" = okok ] && espero && [ "$(v "$dice")" = 0 ] && echo 1)" "$RB"
  q -c "select private.alert_ladder_tick()" >/dev/null
  di "C145 y a la vuelta siguiente la alerta vuelve a sonar, porque ya nadie va" "$([ "$(v "$a")" = tarde ] && echo 1)" "$(v "$a")"
  monta manda:llegada; dos "" "$fin" "" "select private.cover_arrive_do(c.beto, c.sh, $ev, null, false, false)" "select private.cover_lock(c.s) $(DE)"
  local l; l="$(v "(select count(*) from public.shift_events e where e.event = 'cover_arrived' and e.shift_id = c.sh)")"
  di "C145 marcar una llegada: espera, ve que esa ida ya terminó y no la marca" "$([ "$A$B" = okok ] && espero && [ "$RB" = f ] && [ "$l" = 0 ] && echo 1)" "contestó $RB, llegadas $l"
  monta llega:tarde; arma "update public.shift_events set happened_at = now() - interval '2 hours' where shift_id = (select sh $(DE)); update public.shift_cover_eta set eta = now() - interval '1 hour' where event_id in (select id from public.shift_events where shift_id = (select sh $(DE)))"
  dos c.beto "$(hace llega)" "" "select private.cover_arrival_tick()"; q -c "select private.cover_arrival_tick()" >/dev/null
  local s; s="$(v "(select count(*) from public.alert_messages m where m.site_id = c.s and m.body like 'Vuelve a rojo%')")"
  di "C145 el reloj de quien no llegó a su hora: si está marcando su llegada, no espera y no dice que no llegó" "$([ "$A$B" = okok ] && no_espero && [ "$s" = 0 ] && [ "$(v "$a")" = cubierto ] && echo 1)" "avisos $s, $(v "$a")"
  monta recibe:vacio; arma "delete from public.alerts where site_id = (select s $(DE)); update public.shift_events set happened_at = now() - interval '3 hours' where shift_id = (select sh $(DE)); update public.shifts set starts_at = now() - interval '3 hours' where id = (select sh $(DE))"
  dos c.nuevo "$(hace recibe)" "" "select private.post_empty_check(c.p1)"; s="$(v "(select count(*) from public.alerts x where x.site_id = c.s and x.post_id = c.p1 and x.title like 'Puesto sin guarda%')")"
  di "C145 el reloj del puesto vacío: si alguien lo está recibiendo, no espera y no suena" "$([ "$A$B" = okok ] && no_espero && [ "$RB" = f ] && [ "$s" = 0 ] && echo 1)" "contestó $RB, alertas $s"
  monta qr:qr; dos c.adm "$(hace qr)" c.adm "$(hace qr)"; s="$(v "(select count(*) filter (where x.replaced_at is null) || ' de ' || count(*) from private.site_entry_qr x where x.site_id = c.s)")"
  di "C145 dos QR nuevos de la misma entrada a la vez: el segundo espera y queda uno solo que sirve" "$([ "$A$B" = okok ] && espero && [ "$s" = "1 de 2" ] && echo 1)" "$s"; }

corre() { (trap - EXIT; $1) > "$TMP/caso.$1" 2>&1; }
TODOS="c101 c102 c103 c104 c105 c106 c107 c108 c109 c110 c111 c112 c113 c114 c115 c121 c127 c128 c138 c139 c145"
# Estos relojes recorren TODOS los sitios de la base: van de a uno, para que no se midan con los casos de los demás a medias.
SOLOS="c116 c130 c131 c17"
n=0; for x in ${SOLO:-$TODOS}; do n=$((n+1)); corre $x & [ $((n % 3)) = 0 ] && wait; done; wait
[ -n "${SOLO:-}" ] || for x in $SOLOS; do corre $x; done
for x in ${SOLO:-$TODOS $SOLOS}; do r="$r"$'\n'"$(cat "$TMP/caso.$x")"; [ -s "$TMP/caso.$x" ] || r="$r"$'\n'"$x no contestó: FALLA"; done
echo "INFORME:$r"
