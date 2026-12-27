#!/usr/bin/env bash
# Corre cada acción, sola y en su propia operación, en la copia donde está el espía (montaje.sql y espia.sql). La llama
# orden_de_candados.sh. Solo imprime errores: una acción que se cae no probó nada.
set -u
D="${1:?falta la url de la copia}"
PUERTAS="$(sed -n 's/^PUERTAS="\(.*\)"$/\1/p' "$(dirname "$0")/../orden_de_candados_por_parejas.sh")"
[ -n "$PUERTAS" ] || echo "no se encontró la lista de puertas de la matriz"
# Cada puerta de la matriz, normal y con inicio de turno estricto.
for e in "" estricto:; do for p in $PUERTAS cruza; do n="$e$p"; m="$n"; [ $p = cruza ] && m="${e}cambia_sitio:cruza"
psql "$D" -qAt -c "select cruces.montar('$m', 1)" 2>&1 | grep ERROR
srv=1; [[ $p == reloj* || $p == libera ]] && srv=
{ echo "begin; set local espia.puerta = '$n';"; [ -n "$srv" ] && echo "select cruces.soy(cruces.quien(c, '$p')) from cruces.caso c where pareja = '$m' and i=1; set local role authenticated;"
echo "select cruces.hace(c, '$p') from cruces.caso c where pareja = '$m' and i=1; commit;"; } | psql "$D" -qAt 2>&1 | grep ERROR | sed "s/^/$n: /" | cut -c1-200
done; done
# Los caminos que las puertas de la matriz no recorren solas.
psql "$D" -qAt -c 'grant usage on schema cruces to anon; grant select on cruces.caso to anon; grant execute on all functions in schema cruces to anon'
m() { psql "$D" -qAt -c "select cruces.montar('$1', 1)" 2>&1 | grep ERROR; C="from cruces.caso c where pareja = '$1' and i = 1"; }
x() { psql "$D" -qAt -c "$1" 2>&1 | grep ERROR; }                      # preparar, sin mirar
o() { # nombre, quién ('' = el servidor, 'visitante' = sin sesión), qué
  { echo "begin; set local espia.puerta = '$1';"
    case "$2" in "") ;; visitante) echo "set local role anon;";; *) echo "select cruces.soy($2) $C; set local role authenticated;";; esac
    echo "$3 $C; commit;"; } | psql "$D" -qAt 2>&1 | grep ERROR | sed "s/^/$1: /" | cut -c1-260; }
hoy="now() + interval '3 hours'"; eta="now() + interval '10 minutes'"
# 1. La tarjeta de relevo cubre el turno del que no llegó: nadie va ya por él.
m relevo:r1; o r1a c.beto "select public.cover_cant_arrive(c.sh, 'averia')"; o relevo_turno c.sup2 "select public.relief_decide(c.p1, 'supervisor', 'El relevo no llegó', true)"
# 2. La tarjeta de relevo abre una cobertura sin turno, y otra persona la reemplaza.
m relevo:r2; o r2a c.beto "select public.cover_cant_arrive(c.sh, 'averia')"; x "update public.shift_coverages set missing_shift_id = null where shift_id in (select sh_ana $C)"
x "update public.shifts set cancelled = true where id in (select sh $C)"
o relevo_sin_turno c.sup2 "select public.relief_decide(c.p1, 'supervisor', 'El relevo no llegó', true)"
o relevo_reemplaza c.sup "select public.relief_decide(c.p1, 'supervisor', 'Voy yo', true)"
# 3. Mandar sin turno, cambiarlo por otro, y el primero ya había llegado sin señal: se queda él.
m abre:r3; o r3a c.beto "select public.cover_cant_arrive(c.sh, 'averia')"; x "update public.shifts set cancelled = true where id in (select sh $C)"
abre="select public.site_cover_open(p_site => c.s, p_until => $hoy, p_note => 'va él', p_eta => $eta, p_post => c.p1, p_replace => true, p_covered_by =>"
o abre_sin_turno c.sup2 "$abre c.beto)"; x "insert into private.panic_tickets (token_hash, guard_id, company_id) select encode(extensions.digest('r3', 'sha256'), 'hex'), c.beto, c.co $C"
T="$(psql "$D" -qAt -c "select clock_timestamp()")"; sleep 0.3; o abre_reemplaza c.sup2 "$abre c.nuevo)"
S="$(psql "$D" -qAt -c "select t.id from public.shifts t, cruces.caso c where c.pareja = 'abre:r3' and t.site_id = c.s and t.notes like 'Cobertura:%'")"
o llego_antes c.beto "select public.shift_cover_arrive('$S', 14.6, -90.5, 5, false, 'r3', jsonb_build_object('at', '$T'), jsonb_build_object('age_s', extract(epoch from clock_timestamp() - '$T'::timestamptz), 'sent', now()))"
# 4. El latido: supervisora en camino (con sesión y con la llave del teléfono) y guarda en camino con la llave.
for k in latido_sup llave_sup llave_guarda; do m "manda:$k"
  [ $k = llave_guarda ] && q=c.beto || { q=c.sup2; o ${k}_va c.sup2 "select public.shift_cover(c.sh, c.sup2, null, 'voy', $eta, true)"; }
  x "insert into private.panic_tickets (token_hash, guard_id, company_id) select encode(extensions.digest('$k', 'sha256'), 'hex'), $q, c.co $C"
  if [ $k = latido_sup ]; then o $k $q "select public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 5, 80, false, '{}'::jsonb, false, null)"
  else o $k visitante "select public.guard_beat_ticket('$k', gen_random_uuid(), now(), 14.6, -90.5, 5)"; fi; done
# 5. Quien ya tiene el puesto inicia turno: suelta a la supervisora que cubría y al guarda que venía. Por las dos funciones de inicio.
for v in record register; do for q in se_va manda; do m "$q:r5$v"
  x "set session_replication_role = replica; insert into public.post_handovers (id, company_id, site_id, post_id, actor_id, kind, created_at, happened_at) select gen_random_uuid(), c.co, c.s, c.p1, c.titular, 'reception', now(), now() $C"
  if [ $v = record ]; then o inicia_$q c.titular "select public.record_verification(gen_random_uuid(), c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now())"
  else o inicia_vieja_$q c.titular "select public.register_verification(c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null)"; fi; done; done
# 7. Le quitan el sitio a la supervisora que va en camino: su ida termina y la alerta vuelve a sonar. Por las dos fichas.
m manda:quita_sup1; o quita_sup1_va c.sup2 "select public.shift_cover(c.sh, c.sup2, null, 'voy', $eta, true)"; o quita_sup_sitio c.adm "select public.set_site_supervisors(c.s, array[c.sup])"
m manda:quita_sup2; o quita_sup2_va c.sup2 "select public.shift_cover(c.sh, c.sup2, null, 'voy', $eta, true)"; o quita_sup_persona c.adm "select public.set_supervisor_sites(c.sup2, '{}'::uuid[])"
# 6. El reloj completo quita un permiso vencido.
m estricto:relojes:r6; o reloj_reglas "" "select private.shift_rules_tick()"
# 8. Aprobar un teléfono cierra su caso con public.case_close: el sitio ya está tomado, y case_close no lo pide porque el caso no es de un puesto.
m cierra_caso:telefono; x "select private.alert_open(p_kind => 'telefono_no_registrado', p_company_id => c.co, p_site_id => c.s, p_post_id => c.p1, p_guard_id => c.beto, p_source => 'verification', p_source_id => gen_random_uuid(), p_severity => 'orange', p_title => 'Teléfono no registrado', p_detail => 'Intentó desde un teléfono no registrado') $C"
o aprueba_telefono c.adm "select public.phone_grant_decide((select a.id from public.alerts a where a.site_id = c.s and a.kind = 'telefono_no_registrado'), 'uses', 1, null)"
