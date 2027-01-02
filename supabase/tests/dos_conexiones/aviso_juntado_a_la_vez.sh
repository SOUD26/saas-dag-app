#!/usr/bin/env bash
# UN AVISO SE JUNTA A UN CASO EN EL MOMENTO EN QUE ALGUIEN LO CIERRA (docs/disenos/una-alerta-no-se-calla-gratis.md, C310).
# Garita está sin guarda y ya tiene su roja; el titular tampoco llegó, y el reloj junta su tardanza a ese caso (private.alert_one_case). En ese
# instante otro guarda recibe el puesto, o el administrador cierra el caso. En cualquier orden la tardanza queda: en el caso, por decidir, o con
# su propia alerta. Antes, juntada a un caso que se estaba cerrando, desaparecía: ni alerta ni falta, tampoco en la vuelta siguiente del reloj.
# Uso: aviso_juntado_a_la_vez.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   CRUCES=40  cuántas veces se repite cada pareja soltando las dos a la vez, sin orden fijo
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
. "$COMUN/dos_a_la_vez.sh"
RELOJ="select private.start_tick()"
# La roja nació hace 3 minutos; el titular debía entrar hace 15 y no tiene ninguna alerta todavía.
garita() {
  solo "guardas:$1"
  arma "do \$\$ declare c record; begin select * into c from cruces.caso where pareja = '$P';
    delete from public.shift_coverages where company_id = c.co; delete from public.shift_events where company_id = c.co;
    delete from public.alert_messages where company_id = c.co; delete from public.alerts where company_id = c.co;
    update public.shifts set starts_at = now() - interval '15 minutes' where id = c.sh; end \$\$"
  NA="$(q -c "select md5('$P')::uuid")"
  arma "insert into public.alerts (id, company_id, site_id, post_id, source, source_id, severity, title, detail, kind, created_at)
    select '$NA', co, s, p1, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda', now() - interval '3 minutes' from cruces.caso where pareja = '$P'"
}
alguien() {  # quién es la otra persona y qué hace
  if [ "$1" = cierra_caso ]; then OTRO=c.adm; LO="select public.case_close('$NA', 'justified', null, 'Ya lo vi')"; else OTRO="$(quien "$1")"; LO="$(hace "$1")"; fi
}
hay() { v "(select string_agg(a.kind || ' ' || a.case_state || case when a.review_pending then ' por decidir' else '' end || ' con ' || (select count(*) from public.alert_merged g where g.case_alert = a.id), ', ' order by a.created_at) from public.alerts a where a.company_id = c.co)"; }
# Dónde quedó la tardanza del titular: "caso" (juntada y a la espera de una persona, o ya vista por quien lo cerró) o "propia" (su alerta).
quedo() {
  v "(select case when exists (select 1 from public.alerts a where a.company_id = c.co and a.id <> '$NA' and a.source = 'late_start' and a.guard_id = c.titular) then 'propia'
              when exists (select 1 from public.alerts a join public.alert_merged g on g.case_alert = a.id where a.id = '$NA' and (a.review_pending or a.case_state <> 'closed')) then 'caso'
              when exists (select 1 from public.alerts a join public.alert_merged g on g.case_alert = a.id where a.id = '$NA' and a.closed_by is not null and g.merged_at <= a.closed_at) then 'vista'
              else 'perdida' end)"
}
queda() { [ "$A$B" = okok ] && [ "$(quedo)" != perdida ] && echo 1; }
{
  for otra in recibe cierra_caso; do
    garita $otra; alguien $otra
    dos "" "$RELOJ" "$OTRO" "$LO"
    di "C310 el reloj está juntando la tardanza y en medio alguien $otra: lo espera y la tardanza queda ($(quedo))" "$([ "$(queda)" = 1 ] && espero && echo 1)" "$(hay)"
    garita $otra; alguien $otra
    dos "$OTRO" "$LO" "" "$RELOJ"
    di "C310 alguien $otra y en medio el reloj quiere juntar la tardanza: nace con su propia alerta" "$([ "$(queda)" = 1 ] && [ "$(quedo)" = propia ] && echo 1)" "$(quedo): $(hay)"
  done
} > "$TMP/fijo" 2>&1
r="$r"$'\n'"$(cat "$TMP/fijo")"

# Sin orden fijo: las dos se sueltan a la vez.
suelta() {  # quién, qué, archivo
  { echo "set deadlock_timeout = '100ms'; begin;"; [ -n "$1" ] && echo "select cruces.soy($1) $(DE); set local role authenticated;"
    echo "\\! while [ ! -e $TMP/ya.$NA ]; do sleep 0.002; done"; echo "$2 $(DE);"; echo "commit;"; } | psql "$DB" -qAt > "$3" 2>&1
}
mal=0; err=""
for i in $(seq "${CRUCES:-40}"); do
  garita recibe; suelta "" "$RELOJ" "$TMP/s.a" & suelta "$(quien recibe)" "$(hace recibe)" "$TMP/s.b" & sleep 0.08; touch "$TMP/ya.$NA"; wait
  if grep -q ERROR "$TMP/s.a" "$TMP/s.b" || [ "$(quedo)" = perdida ]; then mal=$((mal+1)); err="$(cat "$TMP/s.a" "$TMP/s.b" | grep -m1 ERROR) $(hay)"; fi
done
t "C310 la tardanza y \"Recibir\" a la vez, ${CRUCES:-40} veces: nunca desaparece ($mal mal $err)" "$([ $mal = 0 ] && echo 1)"
echo "INFORME:$r"
