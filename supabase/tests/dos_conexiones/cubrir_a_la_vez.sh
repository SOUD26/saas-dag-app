#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ de "quién va en camino a un puesto" (contrato de turnos R17, PR 213, 5.ª vuelta).
# Las pruebas .sql corren en una sola conexión y no pueden ver lo que pasa cuando dos personas tocan casi a la vez.
# Uso: cubrir_a_la_vez.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad (dos conexiones solo se ven entre sí lo ya guardado): por eso corre de última y SOLO en la
# réplica local de pruebas, nunca en staging ni en la base real.
#   D1. Mandar a otro y "No puedo llegar" casi a la vez (caso 4 del revisor): el envío no nace anulado.
#   D2. Tarjeta de relevo y cambio por el puesto a la vez (caso 5): nadie recibe "deadlock".
#   D4. Llegar a la vez que "No puedo llegar": nadie recibe "deadlock".
#   D7. Llegar justo cuando lo cambian por otra persona, por los TRES caminos (turno, puesto y tarjeta de relevo; punto 1
#       de la 6.ª vuelta): queda como si hubiera pasado en orden. O llegó antes y cuenta en el puesto, o lo cambiaron
#       antes y lee el rechazo en palabras; nunca queda él contado en el puesto con la otra persona en camino, ni el
#       caso cerrado solo.
#   D8. El reloj no espera por la fila de un puesto que otro tiene tomada (menor de la 6.ª vuelta).
#   D9. El guarda INICIA TURNO justo cuando llega quien cubre, en un sitio sin puestos (lo dejó anotado el revisor del
#       PR 213): nadie recibe "deadlock", no queda ningún fallo guardado y la cobertura termina en cualquier orden (20 cruces).
#   D10. Mandaron a un guarda y marca "Llegué" justo cuando el relevo RECIBE el puesto: queda como en orden. O llegó antes
#       (su llegada cuenta y nadie le dice "Ya no vaya"), o el relevo recibió antes (lee el rechazo en palabras, le llega
#       "Ya no vaya" y queda libre). Nunca las dos cosas.
#   D5. Un guarda RECIBE el puesto justo cuando corre el reloj (caso 1 de la 5.ª vuelta): el reloj no pisa el "Cubierto"
#       con una roja.
#   D6. El reloj de llegadas y el de la regla a la vez, con 15 coberturas vencidas (caso 3 de la 5.ª vuelta): ninguno
#       se queda esperando al otro.
#   D3. Parejas de acciones al azar a la vez (incluye recibir el puesto y el reloj), en puestos de 1 y 2: después de cada pareja se cumplen las reglas
#       (ninguna alerta "en camino" sin nadie yendo, ninguna que no suba cuando quien iba falla, nunca más gente que el cupo) y ninguna
#       acción revienta con un error que no sea un rechazo dicho en palabras.
set -u
DB="${1:?falta la url de la base}"
AQUI="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
RANDOM=213
# Las mismas funciones de apoyo que la prueba de una conexión (todo lo que está antes de su bloque principal).
awk '/^do \$\$/{exit} !/^\\ir /{print}' "$AQUI/../quien_va_en_camino.sql" > "$TMP/apoyo.sql"
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
# Varias órdenes en una misma conexión, con las funciones de apoyo cargadas. Devuelve la última línea que sale.
qs() { psql "$DB" -qAt -v ON_ERROR_STOP=1 -f "$TMP/apoyo.sql" -f - 2>&1 | grep -v "^$" | tail -1; }
q -f "$AQUI/comun/cupo_de_dos.sql" >/dev/null  # se borra con el cupo (PR 224)
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }

# Empresa y personas (guardado de verdad).
CO="$(q -c "select gen_random_uuid()")"
read -r ADM SUP SUP2 MON <<<"$(qs <<SQL
  insert into public.companies (id, name) values ('$CO', 'Empresa A La Vez');
  insert into public.company_modules (company_id, module, enabled) values ('$CO', 'monitoreo', true) on conflict do nothing;
  create temp table p as select gen_random_uuid() adm, gen_random_uuid() sup, gen_random_uuid() sup2, gen_random_uuid() mon;
  select pg_temp.persona(adm, '$CO', 'company_admin', 'Admin Vez'), pg_temp.persona(sup, '$CO', 'supervisor', 'Sahir'),
         pg_temp.persona(sup2, '$CO', 'supervisor', 'Segundo'), pg_temp.persona(mon, '$CO', 'monitoreo', 'Moni') from p;
  select adm || ' ' || sup || ' ' || sup2 || ' ' || mon from p;
SQL
)"
[ -n "${MON:-}" ] || { echo "ERROR preparando: $ADM"; exit 1; }

# Un sitio con la Garita sin guarda (cupo \$1) y, si \$2 = 1, un relevo que no llegó. Deja S, GARITA, PEDRO, JUAN, ALERTA y TURNO.
sitio() {
  read -r S GARITA PEDRO JUAN ALERTA TURNO <<<"$(qs <<SQL
    update public.shifts set cancelled = true where company_id = '$CO' and notes like 'Cobertura:%' and not cancelled;
    create temp table x as select * from pg_temp.vacio('$CO', '$SUP', '$SUP2');
    update public.site_posts set guards_on_duty = $1, guards_required = $1 where id = (select garita from x);
    select s || ' ' || garita || ' ' || pedro || ' ' || juan || ' ' || alerta || ' ' ||
           coalesce(case when $2 = 1 then pg_temp.relevo('$CO', s, garita, 'Relevo', 20, 400)::text end, '-') from x;
SQL
)"
}
# Una acción como esa persona, en su propia conexión. \$1 = quién, \$2 = espera antes (s), \$3 = sql. Sale "ok" o el error.
como() {
  if [ "$1" = "-" ]; then { sleep "$2"; q -c "$3" >/dev/null && echo ok; } 2>&1 | grep -E "ERROR|^ok" | head -1; return; fi
  psql "$DB" -qAt -v ON_ERROR_STOP=1 -v VERBOSITY=verbose 2>&1 <<SQL | grep -E "ERROR|^ok" | head -1
begin;
select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, false) \gset z_
set role authenticated;
select pg_sleep($2) \gset z_
$3 \gset z_
commit;
select 'ok';
SQL
}
relojes() { q -c "select private.alert_ladder_tick(), private.cover_arrival_tick()" >/dev/null; }
van() { q -c "select coalesce(string_agg(o.name, ',' order by o.name), '') from private.post_on_way('$S', '$GARITA') o"; }
# Las reglas que deben cumplirse siempre en este sitio. Vacío = todo bien.
reglas() {
  q -c "
   select string_agg(m, '; ') from (
    select 'alerta en camino sin nadie yendo' as m from public.alerts a
     where a.site_id = '$S' and a.cover_state = 'en_camino' and a.resolved_at is null and a.case_state <> 'closed'
       and not private.alert_cause_over(a) and not exists (select 1 from private.post_on_way(a.site_id, a.post_id) o where not o.late)
    union all
    select 'quien iba falló y la alerta no subió un paso' from public.alerts a
     where a.site_id = '$S' and a.source in ('relief', 'late_start') and a.cover_state = 'tarde' and a.resolved_at is null
       and a.case_state <> 'closed' and coalesce(a.step, 0) < 2 and not private.alert_cause_over(a)
    union all
    select 'roja de ya no va nadie con un guarda que recibió el puesto' from public.alerts a
     where a.site_id = '$S' and a.source in ('relief', 'late_start') and a.cover_state = 'tarde' and a.resolved_at is null
       and a.case_state <> 'closed'
       and exists (select 1 from private.post_guards('$GARITA') g where g.counts and (g.ends_at is null or g.ends_at > now()))
    union all
    select 'van ' || count(*) || ' y el cupo es $1' from private.post_on_way('$S', '$GARITA') having count(*) > $1
) z"
}
# Un rechazo dicho en palabras a quien tocó (sin permiso 42501, dato que no vale 22023, "ya va alguien" CV001, regla del
# negocio P0001) es una respuesta correcta. Cualquier otro error (interbloqueo 40P01, una restricción de la base que
# reventó, un fallo interno) es una falla. Se decide por el CÓDIGO del error, no por una lista de textos: con la lista,
# un rechazo correcto que no estaba anotado ("Usted no está cubriendo este turno.") hacía fallar la prueba a ratos.
malo() { echo "$1" | grep -E "ERROR" | grep -vE "ERROR:  (42501|22023|CV001|P0001):" ; }

# ── D1: mandar a otro y "No puedo llegar" casi a la vez. La petición que manda EMPIEZA antes y guarda después.
ok=1; det=""
for i in 1 2 3; do
  sitio 1 1
  a="$(como "$SUP" 0 "select public.shift_cover('$TURNO', '$PEDRO', null, 'Lo mando yo', now() + interval '10 minutes')")"
  como "$SUP" 0.5 "select public.shift_cover('$TURNO', '$JUAN', null, 'Va Juan', now() + interval '10 minutes', true)" > "$TMP/a" &
  sleep 0.2
  como "$PEDRO" 0 "select public.cover_cant_arrive('$TURNO', 'averia')" > "$TMP/b"
  wait; relojes
  v="$(van)"; m="$(reglas 1)"
  if [ "$v" != "Juan" ] || [ -n "$m" ] || [ "$(cat "$TMP/a")" != "ok" ] || [ "$(cat "$TMP/b")" != "ok" ]; then
    ok=0; det=" (van=$v; $m; manda=$(cat "$TMP/a" | cut -c1-120); nopuedo=$(cat "$TMP/b" | cut -c1-120))"
  fi
done
t "D1 mandar a otro y \"No puedo llegar\" casi a la vez: el envío cuenta y la alerta queda con quien va$det" $ok

# ── D2: uno cambia a quien va por el puesto mientras otro toca "Voy a cubrir yo" en la tarjeta de relevo.
ok=1; det=""
for i in 1 2 3; do
  sitio 1 0
  a="$(como "$SUP" 0 "select public.relief_decide('$GARITA', 'supervisor', 'voy yo')")"
  como "$SUP2" 0 "select pg_advisory_xact_lock(hashtextextended('cover:$S', 0)); select pg_sleep(0.5) \gset w_
select public.site_cover_open(p_site => '$S', p_covered_by => '$JUAN', p_until => now() + interval '4 hours', p_note => 'Va Juan', p_eta => now() + interval '10 minutes', p_post => '$GARITA', p_replace => true)" > "$TMP/a" &
  sleep 0.2
  como "$ADM" 0 "select public.relief_decide('$GARITA', 'supervisor', 'voy yo', true)" > "$TMP/b"
  wait; relojes
  m="$(reglas 1)"
  if grep -qi "deadlock" "$TMP/a" "$TMP/b" || [ -n "$(malo "$(cat "$TMP/a" "$TMP/b")")" ] || [ -n "$m" ] || [ -z "$(van)" ] || [ "$a" != "ok" ]; then
    ok=0; det=" (inicio=$a; puesto=$(cut -c1-120 "$TMP/a"); tarjeta=$(cut -c1-120 "$TMP/b"); van=$(van); $m)"
  fi
done
t "D2 cambio por el puesto y tarjeta de relevo a la vez: nadie se queda esperando al otro (sin \"deadlock\")$det" $ok

# ── D4: la misma persona marca "Llegué" y "No puedo llegar" casi a la vez (su llegada automática por GPS se cruza con su
# toque): ninguna petición se queda esperando a la otra.
ok=1; det=""
for i in 1 2 3; do
  sitio 1 0
  a="$(como "$SUP" 0 "select public.site_cover_open(p_site => '$S', p_covered_by => '$PEDRO', p_until => now() + interval '4 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$GARITA')")"
  T="$(q -c "select o.shift_id from private.post_on_way('$S', '$GARITA') o")"
  como "$PEDRO" 0.1 "select public.cover_cant_arrive('$T', 'averia')" > "$TMP/a" &
  como "$PEDRO" 0.1 "select public.shift_cover_arrive('$T', 14.6, -90.5)" > "$TMP/b"
  wait; relojes
  m="$(reglas 1)"
  if grep -qi "deadlock" "$TMP/a" "$TMP/b" || [ -n "$(malo "$(cat "$TMP/a" "$TMP/b")")" ] || [ -n "$m" ] || [ "$a" != "ok" ]; then
    ok=0; det=" (vuelta $i: uno=$(cut -c1-120 "$TMP/a"); llega=$(cut -c1-120 "$TMP/b"); $m)"
  fi
done
t "D4 llegar a la vez que \"No puedo llegar\": ninguna petición se queda esperando a la otra$det" $ok

# ── D7: Sahir va a cubrir y marca "Llegué" justo cuando Segundo lo cambia por otra persona. Por los tres caminos:
# 1 = por el TURNO (shift_cover), 2 = por el PUESTO (site_cover_open), 3 = TARJETA de relevo (relief_decide: va Segundo).
# Solo valen los dos finales que tendría en orden:
#   A) llegó primero: su cobertura sigue en pie, cuenta en el puesto, la alerta dice "Cubierto" con él y nadie le dice
#      "Ya no vaya" (después, por el puesto o la tarjeta sí se puede mandar a alguien a relevarlo; por el turno se rechaza);
#   B) lo cambiaron primero: lee "Usted no está cubriendo este turno.", no cuenta en el puesto y va la otra persona.
# Lo que pasaba: su llegada se marcaba igual, quedaba contado en el puesto con "Ya no vaya" en su teléfono y el caso cerrado.
for camino in 1 2 3; do
  ok=1; det=""; cruces=0
  for i in 1 2 3 4 5 6; do
    case $camino in
      1) sitio 1 1
         a="$(como "$SUP" 0 "select public.shift_cover('$TURNO', null, null, 'Voy yo', now() + interval '10 minutes')")"
         CAMBIO="select public.shift_cover('$TURNO', '$JUAN', null, 'Va Juan', now() + interval '10 minutes', true)"; OTRO="Juan";;
      2) sitio 1 0
         a="$(como "$SUP" 0 "select public.site_cover_open(p_site => '$S', p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Voy yo', p_eta => now() + interval '10 minutes', p_post => '$GARITA')")"
         CAMBIO="select public.site_cover_open(p_site => '$S', p_covered_by => '$JUAN', p_until => now() + interval '4 hours', p_note => 'Va Juan', p_eta => now() + interval '10 minutes', p_post => '$GARITA', p_replace => true)"; OTRO="Juan";;
      3) sitio 1 0
         a="$(como "$SUP" 0 "select public.relief_decide('$GARITA', 'supervisor', 'voy yo')")"
         CAMBIO="select public.relief_decide('$GARITA', 'supervisor', 'voy yo', true)"; OTRO="Segundo";;
    esac
    read -r T EV <<<"$(q -c "select o.shift_id || ' ' || o.event_id from private.post_on_way('$S', '$GARITA') o where o.user_id = '$SUP'")"
    como "$SUP2" 0.1 "$CAMBIO" > "$TMP/a" &
    como "$SUP" "0.1$((RANDOM % 5))" "select public.shift_cover_arrive('$T', 14.6, -90.5)" > "$TMP/b"
    wait; relojes
    m="$(reglas 1)"; v="$(van)"; llega="$(cat "$TMP/b")"; cambia="$(cat "$TMP/a")"
    read -r enpuesto sigue yanovaya marcada estado <<<"$(q -F' ' -c "select
      (select count(*) from private.post_guards('$GARITA') g where g.counts and g.guard_id = '$SUP'),
      private.cover_open('$EV'),
      (select count(*) from public.push_outbox o where o.user_id = '$SUP' and o.title like '%Ya no vaya%' and o.data ->> 'site_id' = '$S'),
      (select count(*) from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = '$EV'),
      (select coalesce(a.cover_state, '-') || '/' || a.case_state || '/' || coalesce(a.cover_name, '-') from public.alerts a where a.id = '$ALERTA')")"
    mal=""
    if [ "$llega" = "ok" ]; then
      [ "$enpuesto $sigue $yanovaya $marcada" = "1 t 0 1" ] && [ "${estado%%/*}" = "cubierto" ] && [ "${estado##*/}" = "Sahir" ] \
        || mal="llegó, pero: en el puesto=$enpuesto, su cobertura sigue=$sigue, le dijeron Ya no vaya=$yanovaya, alerta=$estado"
      if [ "$camino" = 1 ]; then echo "$cambia" | grep -q "22023:" || mal="$mal; por el turno el cambio debía rechazarse: $(echo "$cambia" | cut -c1-100)"; fi
    else
      cruces=$((cruces + 1))
      echo "$llega" | grep -q "42501: Usted no está cubriendo este turno" || mal="rechazo sin palabras: $(echo "$llega" | cut -c1-120)"
      [ "$enpuesto $sigue $marcada" = "0 f 0" ] && [ "$v" = "$OTRO" ] && [ "$cambia" = "ok" ] && [ "$estado" = "en_camino/open/$OTRO" ] \
        || mal="$mal lo cambiaron, pero: en el puesto=$enpuesto, su cobertura sigue=$sigue, llegada marcada=$marcada, van=$v, alerta=$estado, cambio=$(echo "$cambia" | cut -c1-80)"
    fi
    if [ -n "$mal" ] || [ -n "$m" ] || [ "${estado#*/closed/}" != "$estado" ] || [ "$a" != "ok" ] || grep -qi "deadlock" "$TMP/a" "$TMP/b" || [ -n "$(malo "$cambia")" ]; then
      [ $ok = 1 ] && det=" (vuelta $i: $mal; $m; inicio=$a)"
      ok=0
    fi
  done
  t "D7 camino $camino (1 turno, 2 puesto, 3 tarjeta): llegar justo cuando lo cambian queda como en orden, 6 veces$det" $ok
done

# ── D8: otro tiene tomada la fila de un puesto (una recepción lenta) y corre el reloj: no se queda esperando.
sitio 1 0
a="$(como "$SUP" 0 "select public.site_cover_open(p_site => '$S', p_covered_by => '$PEDRO', p_until => now() + interval '4 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$GARITA')")"
q -c "begin; select 1 from public.site_posts where id = '$GARITA' for update; select pg_sleep(3); commit;" >/dev/null &
sleep 0.5
ini=$(date +%s%N); q -c "select private.cover_lock('$S', false)" > "$TMP/a"; q -c "select private.cover_arrival_tick()" > "$TMP/b"; ms=$(( ($(date +%s%N) - ini) / 1000000 ))
wait
libre="$(q -c "select private.cover_lock('$S', false)")"
ok=1; [ "$(cat "$TMP/a")" = "f" ] && [ "$ms" -lt 2000 ] && [ "$libre" = "t" ] && ! grep -q ERROR "$TMP/b" || ok=0
t "D8 el reloj no espera por la fila de un puesto tomada por otro (tardó $ms ms; candado=$(cat "$TMP/a"); después=$libre)" $ok

# ── D9: sitio SIN puestos. Sahir va a cubrir el turno del relevo; el relevo inicia turno justo cuando Sahir marca "Llegué".
# Lo que pasaba: los dos se esperaban uno a otro. A Sahir le salía "deadlock detected" o, si el error caía en el inicio de
# turno, el disparador se lo tragaba: el inicio se guardaba y la cobertura de Sahir no terminaba, sin aviso a nadie.
ok=1; det=""
antes="$(q -c "select count(*) from public.app_errors where message ilike '%deadlock%'")"
for i in $(seq 1 20); do
  sitio 1 1
  B="$(q -c "select guard_id from public.shifts where id = '$TURNO'")"
  a="$(como "$SUP" 0 "select public.shift_cover('$TURNO', null, null, 'Voy yo', now() + interval '10 minutes')")"
  q -c "set session_replication_role = replica" -c "update public.site_posts set active = false where site_id = '$S'" \
    -c "update public.shifts set post_id = null where site_id = '$S'" -c "delete from public.post_handovers where site_id = '$S'" -c "delete from public.post_stays where site_id = '$S'" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$B', '$S', '$CO') on conflict do nothing" >/dev/null
  como "$B" "0.1$((RANDOM % 5))" "select count(*) from public.record_verification(gen_random_uuid(), '$S', null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, null, null, now())" > "$TMP/a" &
  como "$SUP" "0.1$((RANDOM % 5))" "select public.shift_cover_arrive('$TURNO', 14.6, -90.5)" > "$TMP/b"
  wait
  inicia="$(cat "$TMP/a")"; llega="$(cat "$TMP/b")"
  fin="$(q -c "select count(*) from public.shift_events e where e.site_id = '$S' and e.event = 'cover_ended'")"
  mal=""
  [ "$inicia" = "ok" ] || mal="el inicio de turno no se guardó: $(echo "$inicia" | cut -c1-120)"
  [ "$llega" = "ok" ] || echo "$llega" | grep -q "42501: Usted no está cubriendo este turno" || mal="$mal; llegada: $(echo "$llega" | cut -c1-120)"
  [ "$fin" = "1" ] || mal="$mal; la cobertura no terminó (cover_ended=$fin)"
  if [ -n "$mal" ] || [ "$a" != "ok" ]; then [ $ok = 1 ] && det=" (vuelta $i: $mal; cubrir=$a)"; ok=0; fi
done
despues="$(q -c "select count(*) from public.app_errors where message ilike '%deadlock%'")"
[ "$antes" = "$despues" ] || { ok=0; det="$det (fallos 'deadlock' guardados: $((despues - antes)))"; }
t "D9 iniciar turno a la vez que llega quien cubre (sitio sin puestos): nadie se queda esperando y la cobertura termina, 20 veces$det" $ok

# ── D10: Sahir manda a Pedro (guarda) a la Garita; Pedro marca "Llegué" justo cuando el relevo recibe el puesto.
ok=1; det=""; cruces=0
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  sitio 1 1
  B="$(q -c "select guard_id from public.shifts where id = '$TURNO'")"
  q -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$B', '$S', '$CO') on conflict do nothing" >/dev/null
  a="$(como "$SUP" 0 "select public.site_cover_open(p_site => '$S', p_covered_by => '$PEDRO', p_until => now() + interval '4 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$GARITA')")"
  read -r T EV <<<"$(q -c "select o.shift_id || ' ' || o.event_id from private.post_on_way('$S', '$GARITA') o where o.user_id = '$PEDRO'")"
  como "$B" "0.1$((RANDOM % 5))" "select count(*) from public.record_handover(p_client_id => gen_random_uuid(), p_post_id => '$GARITA', p_kind => 'reception', p_items => '[]'::jsonb)" > "$TMP/a" &
  como "$PEDRO" "0.1$((RANDOM % 5))" "select public.shift_cover_arrive('$T', 14.6, -90.5)" > "$TMP/b"
  wait; relojes
  recibe="$(cat "$TMP/a")"; llega="$(cat "$TMP/b")"
  read -r sigue yanovaya marcada libre <<<"$(q -F' ' -c "select private.cover_open('$EV'),
      (select count(*) from public.push_outbox o where o.user_id = '$PEDRO' and o.title like '%Ya no vaya%' and o.data ->> 'site_id' = '$S'),
      (select count(*) from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = '$EV'),
      (select count(*) from public.push_outbox o where o.user_id = '$PEDRO' and o.title like '%Usted ya no cubre%' and o.data ->> 'site_id' = '$S')")"
  mal=""
  [ "$recibe" = "ok" ] || mal="la recepción no se guardó: $(echo "$recibe" | cut -c1-120)"
  if [ "$llega" = "ok" ]; then
    # Llegó antes: en un puesto de uno no quedan dos, así que el relevo que recibe lo deja libre con "Usted ya no cubre".
    [ "$sigue $yanovaya $marcada $libre" = "f 0 1 1" ] || mal="$mal; llegó antes, pero: su cobertura sigue=$sigue, Ya no vaya=$yanovaya, llegada marcada=$marcada, 'Usted ya no cubre'=$libre"
  else
    cruces=$((cruces + 1))
    echo "$llega" | grep -q "42501: Usted no está cubriendo este turno" || mal="$mal; rechazo sin palabras: $(echo "$llega" | cut -c1-120)"
    [ "$sigue $yanovaya $marcada $libre" = "f 1 0 0" ] || mal="$mal; el relevo recibió antes, pero: su cobertura sigue=$sigue, Ya no vaya=$yanovaya, llegada marcada=$marcada, 'Usted ya no cubre'=$libre"
  fi
  if [ -n "$mal" ] || [ "$a" != "ok" ] || grep -qi "deadlock" "$TMP/a" "$TMP/b"; then [ $ok = 1 ] && det=" (vuelta $i: $mal; mandar=$a)"; ok=0; fi
done
t "D10 el guarda enviado llega justo cuando el relevo recibe: queda como en orden y nunca los dos en el puesto, 12 veces ($cruces con el relevo antes)$det" $ok

# ── D11: Sahir manda a Pedro; Pedro RECIBE el puesto (sin tocar "Llegué") justo cuando Sahir lo cambia por Juan. Recibir marca
# su llegada sin pedir el candado del sitio (ya tiene la fila del puesto): nadie se queda esperando al otro y Pedro nunca
# queda "en camino" con el puesto en la mano.
ok=1; det=""
antes="$(q -c "select count(*) from public.app_errors where message ilike '%deadlock%'")"
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  sitio 1 0
  q -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$PEDRO', '$S', '$CO') on conflict do nothing" >/dev/null
  a="$(como "$SUP" 0 "select public.site_cover_open(p_site => '$S', p_covered_by => '$PEDRO', p_until => now() + interval '4 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$GARITA')")"
  como "$PEDRO" "0.1$((RANDOM % 5))" "select count(*) from public.record_handover(p_client_id => gen_random_uuid(), p_post_id => '$GARITA', p_kind => 'reception', p_items => '[]'::jsonb)" > "$TMP/a" &
  como "$SUP" "0.1$((RANDOM % 5))" "select public.site_cover_open(p_site => '$S', p_covered_by => '$JUAN', p_until => now() + interval '4 hours', p_note => 'Va Juan', p_eta => now() + interval '10 minutes', p_post => '$GARITA', p_replace => true)" > "$TMP/b"
  wait; relojes
  recibe="$(cat "$TMP/a")"; cambio="$(cat "$TMP/b")"
  read -r tiene encamino <<<"$(q -F' ' -c "select (select count(*) from private.post_guards('$GARITA') g where g.guard_id = '$PEDRO' and g.counts),
      (select count(*) from private.post_on_way('$S', '$GARITA') o where o.user_id = '$PEDRO')")"
  mal=""
  [ "$recibe" = "ok" ] || mal="la recepción no se guardó: $(echo "$recibe" | cut -c1-120)"
  [ "$cambio" = "ok" ] || echo "$cambio" | grep -qE "^ERROR:  (CV0[0-9]*|22023|42501|P0001): " || mal="$mal; cambio: $(echo "$cambio" | cut -c1-120)"
  [ "$tiene $encamino" = "1 0" ] || mal="$mal; Pedro tiene el puesto=$tiene y sale en camino=$encamino"
  if [ -n "$mal" ] || [ "$a" != "ok" ] || grep -qi "deadlock" "$TMP/a" "$TMP/b"; then [ $ok = 1 ] && det=" (vuelta $i: $mal; mandar=$a; cambio=$(echo "$cambio" | cut -c1-80))"; ok=0; fi
done
despues="$(q -c "select count(*) from public.app_errors where message ilike '%deadlock%'")"
[ "$antes" = "$despues" ] || { ok=0; det="$det (fallos 'deadlock' guardados: $((despues - antes)))"; }
t "D11 el enviado recibe el puesto justo cuando lo cambian por otro: nadie espera al otro y no queda \"en camino\" con el puesto, 12 veces$det" $ok

# ── D5: Sahir va a cubrir y el relevo RECIBE el puesto justo cuando corre el reloj. La recepción tarda en guardarse
# (1 s) y el reloj arranca en medio. El puesto tiene guarda: la alerta no puede quedar roja "ya no va nadie".
ok=1; det=""
for i in 1 2 3; do
  sitio 1 1
  B="$(q -c "select guard_id from public.shifts where id = '$TURNO'")"
  q -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$B', '$S', '$CO') on conflict do nothing" >/dev/null
  a="$(como "$SUP" 0 "select public.shift_cover('$TURNO', null, null, 'Voy yo', now() + interval '10 minutes')")"
  como "$B" 0 "select count(*) from public.record_handover(p_client_id => gen_random_uuid(), p_post_id => '$GARITA', p_kind => 'reception', p_items => '[]'::jsonb) \gset h_
select pg_sleep(1)" > "$TMP/a" &
  sleep 0.4
  q -c "select private.alert_ladder_tick() + private.cover_arrival_tick()" > "$TMP/b"
  wait; relojes
  m="$(reglas 1)"
  tiene="$(q -c "select count(*) from private.post_guards('$GARITA') g where g.counts and g.guard_id = '$B'")"
  if [ -n "$m" ] || [ "$tiene" != "1" ] || [ "$a" != "ok" ] || [ "$(cat "$TMP/a")" != "ok" ] || grep -q ERROR "$TMP/b"; then
    ok=0; det=" (vuelta $i: $m; cubre=$a; recibe=$(cut -c1-120 "$TMP/a"); reloj=$(cut -c1-120 "$TMP/b"); tiene el puesto=$tiene)"
  fi
done
t "D5 un guarda recibe el puesto justo cuando corre el reloj: la alerta no queda roja con el guarda ahí$det" $ok

# ── D6: 15 sitios con quien iba a cubrir ya fuera de su hora, y los dos repasos del reloj a la vez.
ok=1; det=""
for i in 1 2; do
  qs >/dev/null <<SQL
    do \$\$ declare x record; i int; v text; begin
      for i in 1..15 loop
        select * into x from pg_temp.vacio('$CO', '$SUP', '$SUP2');
        v := pg_temp.manda('$SUP', x.s, x.garita, x.pedro);
      end loop; end \$\$;
    set session_replication_role = replica;
    update public.shift_events set happened_at = now() - interval '2 hours', cover_from = now() - interval '2 hours'
     where event = 'covered' and company_id = '$CO' and needs_arrival and happened_at > now() - interval '5 minutes';
    update public.shift_cover_eta e set eta = now() - interval '1 hour' from public.shift_events x
     where x.id = e.event_id and x.company_id = '$CO';
    select 1;
SQL
  q -c "select private.alert_ladder_tick()" > "$TMP/a" &
  q -c "select private.cover_arrival_tick()" > "$TMP/b"
  wait
  if grep -q "ERROR" "$TMP/a" "$TMP/b"; then ok=0; det=" (vuelta $i: regla=$(cut -c1-100 "$TMP/a"); llegadas=$(cut -c1-100 "$TMP/b"))"; fi
  relojes
done
t "D6 el reloj de llegadas y el de la regla a la vez, con 15 coberturas vencidas: ninguno se queda esperando al otro$det" $ok

# ── D3: parejas de acciones al azar, a la vez.
accion() { # deja en ACC_QUIEN y ACC_SQL una acción al azar
  local g rep; g="$([ $((RANDOM % 2)) = 0 ] && echo "'$PEDRO'" || echo "'$JUAN'")"; rep="$([ $((RANDOM % 2)) = 0 ] && echo true || echo false)"
  local quien; case $((RANDOM % 3)) in 0) quien="$SUP";; 1) quien="$SUP2";; *) quien="$ADM";; esac
  case $((RANDOM % 8)) in
    6) # El relevo recibe el puesto (si hay relevo); si no, corre el reloj.
       if [ "$TURNO" != "-" ]; then ACC_QUIEN="$RELEVO"; ACC_SQL="select count(*) from public.record_handover(p_client_id => gen_random_uuid(), p_post_id => '$GARITA', p_kind => 'reception', p_items => '[]'::jsonb)"
       else ACC_QUIEN="-"; ACC_SQL="select private.cover_arrival_tick()"; fi;;
    7) ACC_QUIEN="-"; ACC_SQL="select private.cover_arrival_tick()";;
    0|1) ACC_QUIEN="$quien"; ACC_SQL="select public.site_cover_open(p_site => '$S', p_covered_by => $g, p_until => now() + interval '4 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$GARITA', p_replace => $rep)";;
    2) if [ "$TURNO" != "-" ]; then ACC_QUIEN="$quien"; ACC_SQL="select public.shift_cover('$TURNO', $g, null, 'Lo mando yo', now() + interval '10 minutes', $rep)"
       else ACC_QUIEN="$quien"; ACC_SQL="select public.relief_decide('$GARITA', 'supervisor', 'voy yo', $rep)"; fi;;
    3) ACC_QUIEN="$quien"; ACC_SQL="select public.relief_decide('$GARITA', 'supervisor', 'voy yo', $rep)";;
    *) # "No puedo llegar" o "Llegué" de alguien que va
       local fila; fila="$(q -c "select o.user_id || ' ' || o.shift_id from private.post_on_way('$S', '$GARITA') o order by random() limit 1")"
       if [ -z "$fila" ]; then ACC_QUIEN="$quien"; ACC_SQL="select public.site_cover_open(p_site => '$S', p_covered_by => $g, p_until => now() + interval '4 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$GARITA', p_replace => $rep)"
       elif [ $((RANDOM % 3)) = 0 ]; then ACC_QUIEN="${fila% *}"; ACC_SQL="select public.shift_cover_arrive('${fila#* }', 14.6, -90.5)"
       else ACC_QUIEN="${fila% *}"; ACC_SQL="select public.cover_cant_arrive('${fila#* }', 'averia')"; fi;;
  esac
}
for cupo in 1 2; do
  ok=1; det=""; n=0
  for ronda in 1 2 3 4 5; do
    sitio $cupo $((ronda % 2))
    RELEVO="-"
    if [ "$TURNO" != "-" ]; then
      RELEVO="$(q -c "select guard_id from public.shifts where id = '$TURNO'")"
      q -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$RELEVO', '$S', '$CO') on conflict do nothing" >/dev/null
    fi
    for par in 1 2 3 4; do
      accion; q1="$ACC_QUIEN"; s1="$ACC_SQL"; accion; q2="$ACC_QUIEN"; s2="$ACC_SQL"
      como "$q1" 0.1 "$s1" > "$TMP/a" &
      como "$q2" 0.1 "$s2" > "$TMP/b"
      wait; relojes; n=$((n + 1))
      m="$(reglas $cupo)"; e="$(malo "$(cat "$TMP/a" "$TMP/b")")"
      if [ -n "$m" ] || [ -n "$e" ]; then
        [ $ok = 1 ] && det=" (ronda $ronda pareja $par: $m $(echo "$e" | cut -c1-200) · 1: $(echo "$s1" | cut -c15-60) · 2: $(echo "$s2" | cut -c15-60))"
        ok=0
      fi
    done
  done
  t "D3 puesto de $cupo: $n parejas de acciones al azar a la vez, las reglas se cumplen después de cada una$det" $ok
done

# Lo que dejó esta prueba queda apagado (es una réplica de pruebas): sin esto, cada corrida deja turnos, alertas y
# coberturas vivas que los relojes de la corrida siguiente vuelven a recorrer, y la prueba se hace más lenta cada vez.
q >/dev/null <<SQL
  set session_replication_role = replica;
  update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where company_id = '$CO' and resolved_at is null;
  update public.shifts set cancelled = true where company_id = '$CO' and not cancelled;
  update public.sites set active = false where company_id = '$CO';
  update public.site_posts set active = false where company_id = '$CO';
SQL

echo "INFORME:$r"
