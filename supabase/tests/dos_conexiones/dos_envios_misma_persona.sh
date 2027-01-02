#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ: turnos de la misma empresa que se guardan en el mismo instante.
# Contrato de turnos: "una persona no tiene dos turnos a la vez" (restricción shifts_no_overlap), y nunca un error técnico.
# Antes: dos escrituras para la misma persona guardaban su fila y después cada una esperaba a la otra para comprobar la
# restricción; Postgres cortaba a una con "deadlock detected" (error técnico, tras 1 segundo). Ahora toda alta, cambio de
# horario o de persona y toda reactivación toma primero un candado por empresa (disparador trg_shifts_write_lock): la
# segunda espera a la primera y recibe el rechazo normal de la regla, o entra si no se enciman.
#   M. Dos supervisores mandan al mismo guarda a cubrir dos sitios distintos (public.site_cover_open).
#   C. Dos supervisores CAMBIAN a quien va, en dos sitios, y ponen a la misma persona (p_replace).
#   D. Dos altas directas de turno para el mismo guarda, como administrador de la empresa.
#   H. Dos cambios de horario que encimarían dos turnos del mismo guarda, como administrador.
#   R. Dos reactivaciones de turnos cancelados que se enciman.
#   T. Dos turnos de otras personas que pasan a la misma persona.
#   G. Lo que hace el panel: un guarda, 14 días de una vez, dos administradores.
#   V. Una orden con turnos de varias personas, dos a la vez en orden contrario: a las mismas horas (entra una) y en días
#      distintos (entran LAS DOS: un candado por persona las cruzaba entre sí; 1.ª revisión del PR 228).
#   K. Quien llegó sin señal recupera su cobertura (private.cover_keep) a la vez que el panel le guarda un turno: la
#      cobertura se recupera siempre, sin el error crudo de la restricción; el panel entra o lee el rechazo normal.
# Muchos cruces, no 8: el choque dependía del instante exacto.
# Uso: dos_envios_misma_persona.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
CRUCES="${CRUCES:-40}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
espera() { echo "0.0$((RANDOM % 4))"; }

CO="$(q -c "select gen_random_uuid()")"
persona() {  # id, rol, nombre
  q -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
        values ('$1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$1@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
    -c "insert into public.profiles (id, company_id, role, full_name, username, email)
        values ('$1', '$CO', '$2', '$3', case when '$2' = 'guard' then 'de' || left(replace('$1', '-', ''), 12) end,
                case when '$2' <> 'guard' then '$1@prueba.invalid' end)" >/dev/null
}
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Dos Envios')" >/dev/null
SUP="$(q -c "select gen_random_uuid()")"; SUP2="$(q -c "select gen_random_uuid()")"
persona "$SUP" supervisor "Sahir"; persona "$SUP2" supervisor "Segundo"
ADM="$(q -c "select gen_random_uuid()")"; ADM2="$(q -c "select gen_random_uuid()")"
persona "$ADM" company_admin "Josselyn"; persona "$ADM2" company_admin "Otra"
# Dos sitios nuevos, cada uno con un puesto y su supervisor, y tres guardas que pueden ir a los dos. Deja S1, P1, S2, P2, G, G2 y G3.
dos_sitios() {
  S1="$(q -c "select gen_random_uuid()")"; P1="$(q -c "select gen_random_uuid()")"
  S2="$(q -c "select gen_random_uuid()")"; P2="$(q -c "select gen_random_uuid()")"
  G="$(q -c "select gen_random_uuid()")"; G2="$(q -c "select gen_random_uuid()")"; G3="$(q -c "select gen_random_uuid()")"
  persona "$G" guard "Pedro"; persona "$G2" guard "Juan"; persona "$G3" guard "Luis"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S1', '$CO', 'Portal ' || left('$S1', 4), 14.6, -90.5, 100), ('$S2', '$CO', 'Bodega ' || left('$S2', 4), 14.7, -90.6, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name, guards_required) values ('$P1', '$CO', '$S1', 'Garita', 1), ('$P2', '$CO', '$S2', 'Porton', 1)" \
    -c "insert into public.supervisor_sites (supervisor_id, site_id, company_id) values ('$SUP', '$S1', '$CO'), ('$SUP2', '$S2', '$CO')" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) select g, s, '$CO' from unnest(array['$G', '$G2', '$G3']::uuid[]) g, unnest(array['$S1', '$S2']::uuid[]) s" \
    -c "insert into public.alerts (company_id, site_id, post_id, source, source_id, severity, title, detail, kind) values ('$CO', '$S1', '$P1', 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda'), ('$CO', '$S2', '$P2', 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda')" >/dev/null
}
# Una orden como esa persona ("-" = sin sesión, como el servidor), en su propia conexión y transacción, tras una espera
# corta. Sale "ok" o el error.
como() {  # quién, espera, orden
  { if [ "$1" != "-" ]; then
      echo "select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, false) \gset z_"
      echo "set role authenticated;"
    fi
    echo "select pg_sleep($2) \gset z_"; echo "begin;"; echo "$3"; echo "commit;"; } | psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 | grep -E "ERROR" | head -1 | grep . || echo ok
}
manda() { echo "select public.site_cover_open(p_site => '$1', p_covered_by => '$3', p_until => now() + interval '3 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$2', p_replace => ${4:-false}) \gset z_"; }
# Turnos vivos de la empresa que se enciman con otro de la misma persona: siempre 0.
encimados() { q -c "select count(*) from public.shifts a join public.shifts b on b.guard_id = a.guard_id and b.id > a.id and not b.cancelled and tstzrange(a.starts_at, a.ends_at) && tstzrange(b.starts_at, b.ends_at) where a.company_id = '$CO' and not a.cancelled"; }
limpia() { q -c "update public.shifts set cancelled = true where company_id = '$CO' and not cancelled" >/dev/null; }
# Cuenta un cruce: entran los que deben, el que pierde lee el rechazo normal, nadie ve un error técnico y no quedan turnos encimados.
cero() { tecnicos=0; raros=""; dobles=0; }
cuenta() {  # cuántos deben entrar (1, 2, o "primero": el primero entra siempre y el segundo entra o lee el rechazo), y el rechazo normal
  local a b; a="$(cat "$TMP/a")"; b="$(cat "$TMP/b")"
  if echo "$a$b" | grep -q "deadlock"; then tecnicos=$((tecnicos + 1)); fi
  local n m; n="$(printf '%s\n%s\n' "$a" "$b" | grep -c '^ok$')"; m="$(printf '%s\n%s\n' "$a" "$b" | grep -c "$2")"
  local bien=1
  if [ "$1" = "primero" ]; then [ "$a" = "ok" ] || bien=0; elif [ "$n" != "$1" ]; then bien=0; fi
  if [ "$bien" = 0 ] || [ "$((n + m))" != "2" ]; then raros="$raros [$(echo "$a" | cut -c1-60) | $(echo "$b" | cut -c1-60)]"; fi
  [ "$(encimados)" = "0" ] || dobles=$((dobles + 1))
}
fin() { t "$1 [errores técnicos: $tecnicos | turnos encimados: $dobles]$(echo "$raros" | cut -c1-300)" "$([ "$tecnicos" = 0 ] && [ "$dobles" = 0 ] && [ -z "$raros" ] && echo 1)"; }
cruce() { como "$1" "$(espera)" "$2" > "$TMP/a" & como "$3" "$(espera)" "$4" > "$TMP/b"; wait; }
REGLA="ya tiene un turno a esa hora"; CHOCA="shifts_no_overlap"

cero
for i in $(seq "$CRUCES"); do
  dos_sitios
  cruce "$SUP" "$(manda "$S1" "$P1" "$G")" "$SUP2" "$(manda "$S2" "$P2" "$G")"; cuenta 1 "$REGLA"
done
fin "M $CRUCES veces dos supervisores mandan al mismo guarda a dos sitios a la vez: entra uno y el otro lee \"$REGLA\""

cero; listos=0
for i in $(seq "$CRUCES"); do
  dos_sitios
  [ "$(como "$SUP" 0 "$(manda "$S1" "$P1" "$G2")")$(como "$SUP2" 0 "$(manda "$S2" "$P2" "$G3")")" = "okok" ] && listos=$((listos + 1))
  cruce "$SUP" "$(manda "$S1" "$P1" "$G" true)" "$SUP2" "$(manda "$S2" "$P2" "$G" true)"; cuenta 1 "$REGLA"
done
fin "C $CRUCES veces dos supervisores cambian a quien va en dos sitios y ponen a la misma persona: entra uno y el otro lee \"$REGLA\" (preparados: $listos)"
t "C0 los $CRUCES cruces de C partieron de dos envíos ya aceptados" "$([ "$listos" = "$CRUCES" ] && echo 1)"

turno() { echo "('$CO', '$1', '$2', '$3', date_trunc('hour', now()) + interval '$4 hours', date_trunc('hour', now()) + interval '$5 hours')"; }
ALTA="insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values"
dos_sitios

cero
for i in $(seq "$((CRUCES * 2))"); do
  limpia
  cruce "$ADM" "$ALTA $(turno "$S1" "$P1" "$G" 10 18);" "$ADM2" "$ALTA $(turno "$S2" "$P2" "$G" 10 18);"; cuenta 1 "$CHOCA"
done
fin "D $((CRUCES * 2)) veces dos administradores dan de alta un turno al mismo guarda a la vez: entra uno y el otro choca con la regla"

# Dos turnos seguidos del mismo guarda (6:00 a 8:00 y 9:00 a 11:00); a la vez, uno se alarga 50 minutos y el otro se adelanta
# 50 minutos. Cada cambio por separado cabe; los dos juntos se enciman.
cero
for i in $(seq "$CRUCES"); do
  limpia
  A="$(q -c "$ALTA $(turno "$S1" "$P1" "$G" 6 8) returning id")"; B="$(q -c "$ALTA $(turno "$S2" "$P2" "$G" 9 11) returning id")"
  cruce "$ADM" "update public.shifts set ends_at = ends_at + interval '50 minutes' where id = '$A';" "$ADM2" "update public.shifts set starts_at = starts_at - interval '50 minutes' where id = '$B';"; cuenta 1 "$CHOCA"
done
fin "H $CRUCES veces dos cambios de horario a la vez que encimarían dos turnos del mismo guarda: entra uno y el otro choca con la regla"

cero
for i in $(seq "$CRUCES"); do
  limpia
  A="$(q -c "$ALTA $(turno "$S1" "$P1" "$G" 10 18) returning id")"; limpia; B="$(q -c "$ALTA $(turno "$S2" "$P2" "$G" 10 18) returning id")"; limpia
  cruce "$ADM" "update public.shifts set cancelled = false where id = '$A';" "$ADM2" "update public.shifts set cancelled = false where id = '$B';"; cuenta 1 "$CHOCA"
done
fin "R $CRUCES veces se reactivan a la vez dos turnos cancelados del mismo guarda que se enciman: entra uno y el otro choca con la regla"

cero
for i in $(seq "$CRUCES"); do
  limpia
  A="$(q -c "$ALTA $(turno "$S1" "$P1" "$G2" 10 18) returning id")"; B="$(q -c "$ALTA $(turno "$S2" "$P2" "$G3" 10 18) returning id")"
  cruce "$ADM" "update public.shifts set guard_id = '$G' where id = '$A';" "$ADM2" "update public.shifts set guard_id = '$G' where id = '$B';"; cuenta 1 "$CHOCA"
done
fin "T $CRUCES veces dos turnos de otras personas pasan a la vez a la misma persona: entra uno y el otro choca con la regla"

dias() { local k o=""; for k in $(seq 0 13); do o="$o$(turno "$1" "$2" "$G" $((10 + 24 * k)) $((18 + 24 * k))),"; done; echo "${o%,}"; }
cero
for i in $(seq "$CRUCES"); do
  limpia
  cruce "$ADM" "$ALTA $(dias "$S1" "$P1");" "$ADM2" "$ALTA $(dias "$S2" "$P2");"; cuenta 1 "$CHOCA"
done
fin "G $CRUCES veces dos administradores cargan a la vez 14 días al mismo guarda (lo que hace el panel): entra uno y el otro choca con la regla"

# Varias personas en una sola orden, en orden contrario, seguidas en el mismo puesto: cada una tiene siempre sus mismas dos horas.
# $6 = horas que se suman a la segunda orden.
varias() {
  local quien de o=""
  for quien in "$3" "$4" "$5"; do
    case "$quien" in "$G") de=10;; "$G2") de=12;; *) de=14;; esac
    o="$o$(turno "$1" "$2" "$quien" $((de + $6)) $((de + 2 + $6))),"
  done
  echo "$ALTA ${o%,};"
}
cero
for i in $(seq "$CRUCES"); do
  limpia
  cruce "$ADM" "$(varias "$S1" "$P1" "$G" "$G2" "$G3" 0)" "$ADM2" "$(varias "$S2" "$P2" "$G3" "$G2" "$G" 0)"; cuenta 1 "$CHOCA"
done
fin "V1 $CRUCES veces dos órdenes con las mismas tres personas en orden contrario y a las mismas horas: entra una y la otra choca con la regla"
cero
for i in $(seq "$CRUCES"); do
  limpia
  cruce "$ADM" "$(varias "$S1" "$P1" "$G" "$G2" "$G3" 0)" "$ADM2" "$(varias "$S2" "$P2" "$G3" "$G2" "$G" 24)"; cuenta 2 "$CHOCA"
done
fin "V2 $CRUCES veces dos órdenes con las mismas tres personas en orden contrario y en días distintos: entran LAS DOS"

# Quien llegó sin señal se queda: Pedro iba a cubrir, lo cambiaron por Juan y su llegada atrasada recupera la cobertura
# (private.cover_keep le devuelve el turno de cobertura) justo cuando el panel le guarda a Pedro otro turno a esa hora.
keep_listo() {
  dos_sitios
  [ "$(como "$SUP" 0 "$(manda "$S1" "$P1" "$G")")$(como "$SUP" 0 "$(manda "$S1" "$P1" "$G2" true)")" = "okok" ] || return 1
  MIO="$(q -c "select id from public.shift_events where event = 'covered' and site_id = '$S1' and covered_by = '$G'")"
  OTRO="$(q -c "select id from public.shift_events where event = 'covered' and site_id = '$S1' and covered_by = '$G2'")"
  KEEP="select private.cover_keep('$MIO', '$OTRO', now() - interval '5 minutes') \gset z_"
}
cero; listos=0
for i in $(seq "$CRUCES"); do
  keep_listo && listos=$((listos + 1))
  cruce - "$KEEP" "$ADM" "$ALTA $(turno "$S2" "$P2" "$G" 0 3);"; cuenta primero "$CHOCA"
done
fin "K1 $CRUCES veces quien llegó sin señal recupera su cobertura a la vez que el panel le guarda un turno: la cobertura se recupera siempre; el panel entra, o choca con la regla si la cobertura ya era de esa persona (preparados: $listos)"
cero; n=0
for i in $(seq 5); do
  keep_listo && listos=$((listos + 1))
  como "$ADM" 0 "$ALTA $(turno "$S2" "$P2" "$G" 0 3); select pg_sleep(1) \gset z_" > "$TMP/b" & como - 0.3 "$KEEP" > "$TMP/a"; wait; cuenta 2 "$CHOCA"
  # El turno de cobertura no pasó a Pedro (ya tenía el del panel): queda como estaba, y quién cubre lo dicen los eventos.
  [ "$(q -c "select count(*) from public.shifts where guard_id = '$G' and not cancelled")" = "1" ] && n=$((n + 1))
done
fin "K2 5 veces el panel guardó primero y aún no confirmaba: la cobertura se recupera sin error (antes, error crudo de la restricción)"
t "K3 en esos 5, a Pedro le queda un solo turno (el del panel) y el de cobertura sigue como estaba [$n de 5]" "$([ "$n" = 5 ] && echo 1)"
t "K0 los cruces de K partieron de un envío y un cambio ya aceptados [$listos de $((CRUCES + 5))]" "$([ "$listos" = "$((CRUCES + 5))" ] && echo 1)"

echo "INFORME:$r"
