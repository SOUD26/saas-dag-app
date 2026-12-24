#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ: a la misma persona le dan dos turnos que chocan, en el mismo instante.
# Contrato de turnos: "una persona no tiene dos turnos a la vez" (restricción shifts_no_overlap).
# Antes: las dos altas guardaban su fila y después cada una esperaba a la otra para comprobar la restricción; Postgres
# cortaba a una con "deadlock detected" (error técnico, tras 1 segundo) en vez de "Esa persona ya tiene un turno a esa
# hora". Ahora toda alta o cambio de horario de un turno toma primero un candado por persona (disparador
# trg_shifts_person_lock): la segunda espera a la primera y recibe el mensaje normal.
#   M. Dos supervisores mandan al mismo guarda a cubrir dos sitios distintos a la vez (public.site_cover_open).
#   D. Dos altas directas de turno para el mismo guarda a la vez (como las hace el panel del administrador).
#   H. Dos cambios de horario a la vez que dejarían a la misma persona con dos turnos encimados.
# Muchos cruces, no 8: el choque dependía del instante exacto.
# Uso: dos_envios_misma_persona.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
CRUCES="${CRUCES:-60}"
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
# Dos sitios nuevos, cada uno con un puesto y su supervisor, y un guarda que puede ir a los dos. Deja S1, P1, S2, P2 y G.
dos_sitios() {
  S1="$(q -c "select gen_random_uuid()")"; P1="$(q -c "select gen_random_uuid()")"
  S2="$(q -c "select gen_random_uuid()")"; P2="$(q -c "select gen_random_uuid()")"; G="$(q -c "select gen_random_uuid()")"
  persona "$G" guard "Pedro"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S1', '$CO', 'Portal ' || left('$S1', 4), 14.6, -90.5, 100), ('$S2', '$CO', 'Bodega ' || left('$S2', 4), 14.7, -90.6, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name, guards_required) values ('$P1', '$CO', '$S1', 'Garita', 1), ('$P2', '$CO', '$S2', 'Porton', 1)" \
    -c "insert into public.supervisor_sites (supervisor_id, site_id, company_id) values ('$SUP', '$S1', '$CO'), ('$SUP2', '$S2', '$CO')" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$G', '$S1', '$CO'), ('$G', '$S2', '$CO')" \
    -c "insert into public.alerts (company_id, site_id, post_id, source, source_id, severity, title, detail) values ('$CO', '$S1', '$P1', 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba'), ('$CO', '$S2', '$P2', 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba')" >/dev/null
}
# Una orden como esa persona ("-" = sin sesión, como el servidor), en su propia conexión, tras una espera corta. Sale "ok" o el error.
como() {  # quién, espera, orden
  { if [ "$1" != "-" ]; then
      echo "select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, false) \gset z_"
      echo "set role authenticated;"
    fi
    echo "select pg_sleep($2) \gset z_"; echo "$3"; } | psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 | grep -E "ERROR" | head -1 | grep . || echo ok
}
manda() { echo "select public.site_cover_open(p_site => '$1', p_covered_by => '$G', p_until => now() + interval '3 hours', p_note => 'Lo mando yo', p_eta => now() + interval '10 minutes', p_post => '$2') \gset z_"; }
# Turnos vivos de la persona que se enciman con otro suyo: siempre 0.
encimados() { q -c "select count(*) from public.shifts a join public.shifts b on b.guard_id = a.guard_id and b.id > a.id and not b.cancelled and tstzrange(a.starts_at, a.ends_at) && tstzrange(b.starts_at, b.ends_at) where a.guard_id = '$G' and not a.cancelled"; }
# Cuenta un cruce: uno entra, el otro lee el mensaje normal, nadie ve un error técnico y no quedan dos turnos encimados.
tecnicos=0; raros=""; dobles=0
cuenta() {  # mensaje esperado para el que pierde
  local a b; a="$(cat "$TMP/a")"; b="$(cat "$TMP/b")"
  if echo "$a$b" | grep -q "deadlock"; then tecnicos=$((tecnicos + 1)); fi
  local n m; n="$(printf '%s\n%s\n' "$a" "$b" | grep -c '^ok$')"; m="$(printf '%s\n%s\n' "$a" "$b" | grep -c "$1")"
  if [ "$n" != "1" ] || [ "$m" != "1" ]; then raros="$raros [$(echo "$a" | cut -c1-60) | $(echo "$b" | cut -c1-60)]"; fi
  [ "$(encimados)" = "0" ] || dobles=$((dobles + 1))
}

tecnicos=0; raros=""; dobles=0
for i in $(seq "$CRUCES"); do
  dos_sitios
  como "$SUP" "$(espera)" "$(manda "$S1" "$P1")" > "$TMP/a" & como "$SUP2" "$(espera)" "$(manda "$S2" "$P2")" > "$TMP/b"; wait
  cuenta "ya tiene un turno a esa hora"
done
t "M $CRUCES veces dos supervisores mandan al mismo guarda a dos sitios a la vez: entra uno, el otro lee \"ya tiene un turno a esa hora\" y nadie ve un error técnico [errores técnicos: $tecnicos | turnos encimados: $dobles]$(echo "$raros" | cut -c1-300)" "$([ "$tecnicos" = 0 ] && [ "$dobles" = 0 ] && [ -z "$raros" ] && echo 1)"

alta() { echo "insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes) values ('$CO', '$1', '$2', '$G', now(), now() + interval '3 hours', 10);"; }
tecnicos=0; raros=""; dobles=0
dos_sitios
for i in $(seq "$((CRUCES * 2))"); do
  q -c "delete from public.shifts where guard_id = '$G'" >/dev/null
  como - "$(espera)" "$(alta "$S1" "$P1")" > "$TMP/a" & como - "$(espera)" "$(alta "$S2" "$P2")" > "$TMP/b"; wait
  cuenta "shifts_no_overlap"
done
t "D $((CRUCES * 2)) veces dos altas directas de turno para el mismo guarda a la vez: entra una, la otra choca con la regla y nadie ve un interbloqueo [errores técnicos: $tecnicos | turnos encimados: $dobles]$(echo "$raros" | cut -c1-300)" "$([ "$tecnicos" = 0 ] && [ "$dobles" = 0 ] && [ -z "$raros" ] && echo 1)"

# Dos turnos seguidos del mismo guarda (6:00 a 8:00 y 9:00 a 11:00); a la vez, uno se alarga 50 minutos y el otro se adelanta
# 50 minutos. Cada cambio por separado cabe; los dos juntos se enciman.
tecnicos=0; raros=""; dobles=0
dos_sitios
for i in $(seq "$CRUCES"); do
  q -c "delete from public.shifts where guard_id = '$G'" >/dev/null
  read -r A B <<<"$(q -c "with a as (insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values ('$CO', '$S1', '$P1', '$G', now() + interval '6 hours', now() + interval '8 hours') returning id),
                               b as (insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values ('$CO', '$S2', '$P2', '$G', now() + interval '9 hours', now() + interval '11 hours') returning id)
                          select a.id || ' ' || b.id from a, b")"
  como - "$(espera)" "update public.shifts set ends_at = ends_at + interval '50 minutes' where id = '$A';" > "$TMP/a" &
  como - "$(espera)" "update public.shifts set starts_at = starts_at - interval '50 minutes' where id = '$B';" > "$TMP/b"; wait
  cuenta "shifts_no_overlap"
done
t "H $CRUCES veces dos cambios de horario a la vez que encimarían dos turnos del mismo guarda: entra uno, el otro choca con la regla y nadie ve un interbloqueo [errores técnicos: $tecnicos | turnos encimados: $dobles]$(echo "$raros" | cut -c1-300)" "$([ "$tecnicos" = 0 ] && [ "$dobles" = 0 ] && [ -z "$raros" ] && echo 1)"

echo "INFORME:$r"
