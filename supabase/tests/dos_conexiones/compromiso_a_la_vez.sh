#!/usr/bin/env bash
# DOS PERSONAS DICEN QUE VAN EN EL MISMO INSTANTE, O UNA JUSTO CUANDO EL RELOJ SUBE LA ALERTA (docs/disenos/una-alerta-no-se-calla-gratis.md, C33).
# En cualquier orden queda una sola persona con una sola hora, la alerta sube a lo más un paso y nadie se traba.
# Uso: compromiso_a_la_vez.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   CRUCES=40  cuántas veces se repite cada pareja soltando las dos a la vez, sin orden fijo
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
. "$COMUN/dos_a_la_vez.sh"
RELOJ="select private.alert_ladder_tick()"
VOY="select public.alert_respond('AL', 'on_way', 'Voy saliendo', now() + interval 'MIN minutes')"
va() { local x="${VOY//AL/$NA}"; echo "${x//MIN/$1}"; }
MANDA="select public.shift_cover(c.sh, c.nuevo, null, 'va él', now() + interval '10 minutes', true)"
CUBRE="select public.shift_cover(c.sh, c.sup, null, 'voy yo', now() + interval '12 minutes', true)"
# Una sola alerta abierta en el sitio, sin nadie en camino. "sena": Sin señales, de un guarda que está en el puesto. "vacio": Puesto sin guarda.
# El segundo dato son los minutos que lleva sonando: con 9 ya le toca subir (roja, 8 minutos): aquí no hay monitoreo, así que pasa a la administración.
alerta() {
  solo "guardas:$1$2"
  arma "do \$\$ declare c record; begin select * into c from cruces.caso where pareja = '$P';
    delete from public.shift_coverages where company_id = c.co; delete from public.shift_events where company_id = c.co;
    delete from public.alert_messages where company_id = c.co; delete from public.alerts where company_id = c.co; end \$\$"
  NA="$(q -c "select md5('$P')::uuid")"; TIPO="$1"
  arma "insert into public.alerts (id, company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind, created_at, step, step_since)
    select '$NA', co, s, case when '$1' = 'vacio' then p1 end, case when '$1' = 'sena' then ana end, case when '$1' = 'sena' then 'presence' else 'relief' end, gen_random_uuid(), 'red',
           case when '$1' = 'sena' then 'Sin señales del guarda' else 'Puesto sin guarda' end, 'prueba', case when '$1' = 'sena' then 'sin_senales' else 'puesto_sin_guarda' end,
           now() - interval '$2 minutes', 1, now() - interval '$2 minutes' from cruces.caso where pareja = '$P'"
}
de() { v "(select $1 from public.alerts a where a.id = '$NA')"; }
estado() { de "concat_ws(' ', 'paso', a.step, a.attend_state, a.attend_how, a.attend_name, private.hora(a.company_id, a.attend_eta), 'abiertas', (select count(*) from public.alerts o where o.company_id = a.company_id and o.case_state <> 'closed'))"; }
# Una sola persona (con lo suyo completo), una sola alerta, y el paso que se espera. Si es una cobertura, un solo envío vivo.
una() {  # pasos que valen
  [ "$(de "coalesce(a.step in ($1) and a.attend_by is not null and a.attend_state in ('en_camino', 'tomada') and a.attend_eta > now() and private.alert_hold(a) > now()
       and a.attend_name = (select p.full_name from public.profiles p where p.id = a.attend_by)
       and (select count(*) from public.alerts o where o.company_id = a.company_id and o.case_state <> 'closed') = 1
       and (select count(*) from private.post_on_way(a.site_id, a.post_id) o) = case when a.attend_how = 'cubre' then 1 else 0 end
       and (a.attend_how <> 'cubre' or a.attend_by = (select o.user_id from private.post_on_way(a.site_id, a.post_id) o)), false)")" = t ] && echo 1; }
es() { [ "$(de "a.attend_by")" = "$(v "$1")" ] && echo 1; }
{
  # Dos personas, en orden fijo.
  alerta sena 2; dos c.sup "$(va 20)" c.sup2 "$(va 15)"
  di "C33 dos supervisores tocan \"Voy en camino\" a la vez: el segundo espera y queda uno solo, el último que lo dijo" \
     "$([ "$A$B" = okok ] && espero && [ "$(una 1)" = 1 ] && [ "$(es c.sup2)" = 1 ] && echo 1)" "$(estado)"
  alerta sena 2; dos c.sup "$(va 15)" c.sup2 "select public.alert_respond('$NA', 'ack')"
  di "C33 uno toca \"Voy en camino\" y en medio otro toca \"Entendido\": sigue a nombre del que va" \
     "$([ "$A$B" = okok ] && [ "$(una 1)" = 1 ] && [ "$(es c.sup)" = 1 ] && echo 1)" "$(estado)"
  alerta vacio 2; dos c.sup "$CUBRE" c.sup2 "$MANDA"
  di "C33 una supervisora va a cubrir y en medio otro manda a un guarda: espera, y queda un solo envío" "$(espero && [ "$(una 1)" = 1 ] && echo 1)" "$(estado)"
  alerta vacio 2; dos c.sup2 "$MANDA" c.sup "$CUBRE"
  di "C33 lo mismo al revés" "$(espero && [ "$(una 1)" = 1 ] && echo 1)" "$(estado)"
  # Una persona y el reloj que la sube.
  alerta sena 9; dos c.sup "$(va 15)" "" "$RELOJ"
  di "C33 dice que va y en medio el reloj quiere subirla: el reloj no espera y no la sube" "$([ "$A$B" = okok ] && no_espero && [ "$(una 1)" = 1 ] && echo 1)" "$(estado)"
  alerta sena 9; dos "" "$RELOJ" c.sup "$(va 15)"
  di "C33 el reloj la está subiendo y en medio dice que va: espera, queda en administración y a su nombre" "$([ "$A$B" = okok ] && espero && [ "$(una 3)" = 1 ] && [ "$(es c.sup)" = 1 ] && echo 1)" "$(estado)"
  alerta vacio 9; dos c.sup2 "$MANDA" "" "$RELOJ"
  di "C33 manda a un guarda y en medio el reloj quiere subirla: no la sube" "$([ "$A$B" = okok ] && [ "$(una 1)" = 1 ] && [ "$(es c.nuevo)" = 1 ] && echo 1)" "$(estado)"
  alerta vacio 9; dos "" "$RELOJ" c.sup2 "$MANDA"
  di "C33 el reloj la está subiendo y en medio mandan a un guarda: espera, queda en administración y a nombre del que va" "$([ "$A$B" = okok ] && espero && [ "$(una 3)" = 1 ] && [ "$(es c.nuevo)" = 1 ] && echo 1)" "$(estado)"
} > "$TMP/fijo" 2>&1
r="$r"$'\n'"$(cat "$TMP/fijo")"

# Sin orden fijo: las dos se sueltan a la vez.
suelta() {  # quién, qué, archivo
  { echo "set deadlock_timeout = '100ms'; begin;"; [ -n "$1" ] && echo "select cruces.soy($1) $(DE); set local role authenticated;"
    echo "\\! while [ ! -e $TMP/ya.$NA ]; do sleep 0.002; done"; echo "$2 $(DE);"; echo "commit;"; } | psql "$DB" -qAt > "$3" 2>&1
}
vez() {  # nombre, alerta, minutos, pasos que valen, quién, qué, quién, qué
  local i mal=0 err=""
  for i in $(seq "${CRUCES:-40}"); do
    alerta "$2" "$3"
    suelta "$5" "${6//AL/$NA}" "$TMP/s.a" & suelta "$7" "${8//AL/$NA}" "$TMP/s.b" & sleep 0.08; touch "$TMP/ya.$NA"; wait
    if grep -qi "deadlock\|lock timeout" "$TMP/s.a" "$TMP/s.b" || [ "$(una "$4")" != 1 ]; then mal=$((mal+1)); err="$(cat "$TMP/s.a" "$TMP/s.b" | grep -m1 ERROR) $(estado)"; fi
  done
  t "C33 $1 a la vez, ${CRUCES:-40} veces: una persona, sin trabarse ($mal mal $err)" "$([ $mal = 0 ] && echo 1)"
}
vez "dos \"Voy en camino\"" sena 2 1 c.sup "${VOY//MIN/20}" c.sup2 "${VOY//MIN/15}"
vez "\"Voy en camino\" y el reloj" sena 9 1,3 c.sup "${VOY//MIN/15}" "" "$RELOJ"
vez "dos que mandan a cubrir" vacio 2 1 c.sup "$CUBRE" c.sup2 "$MANDA"
vez "mandar a cubrir y el reloj" vacio 9 1,3 c.sup2 "$MANDA" "" "$RELOJ"
echo "INFORME:$r"
