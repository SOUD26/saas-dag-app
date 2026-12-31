#!/usr/bin/env bash
# Prueba con dos conexiones: Ana y Beto tocan "Cambiar de puesto" en el mismo instante, cada uno hacia el puesto del otro.
# Ninguno puede ser rechazado por choque (40P01) y cada uno queda en el puesto nuevo. Lo corre correr_todo.sh al final.
# Entra quien tiene turno (docs/disenos/entra-quien-tiene-turno.md): antes de cada cruce, el turno de cada uno pasa al puesto del otro, como cuando administración los intercambia.
# DB: una base con todas las migraciones. Los datos son propios y se quedan (la base de la réplica se borra en cada corrida).
set -u
DB="${DB:?falta DB}"
q() { psql "$DB" -v ON_ERROR_STOP=1 -qAt "$@"; }
VUELTAS=8; fallas=0; choques=0
id() { cat /proc/sys/kernel/random/uuid; }
CO=$(id); S=$(id); GARITA=$(id); PORTON=$(id); ANA=$(id); BETO=$(id)
q <<SQL || { echo "FALLA preparar los datos"; exit 1; }
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
  from unnest(array['$ANA', '$BETO']::uuid[]) u;
insert into public.companies (id, name) values ('$CO', 'Empresa a la vez');
insert into public.profiles (id, company_id, role, full_name, username) values
  ('$ANA', '$CO', 'guard', 'Ana', 'a' || left('$ANA', 8)), ('$BETO', '$CO', 'guard', 'Beto', 'b' || left('$BETO', 8));
insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Casa', 14.6, -90.5, 100);
insert into public.guard_sites (guard_id, site_id, company_id) values ('$ANA', '$S', '$CO'), ('$BETO', '$S', '$CO');
insert into public.site_posts (id, company_id, site_id, name) values ('$GARITA', '$CO', '$S', 'Garita'), ('$PORTON', '$CO', '$S', 'Portón');
SQL
como() { echo "select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, true) \\g /dev/null"; }
recibe() { q <<SQL
begin; $(como "$1")
select 1 from public.record_handover(gen_random_uuid(), '$2', 'reception', '[]'::jsonb) \g /dev/null
commit;
SQL
}
# Las dos conexiones ya abiertas esperan la misma hora del reloj antes de tocar.
cambia() { psql "$DB" -qAt 2>&1 <<SQL
begin; $(como "$1")
select pg_sleep(greatest(0, extract(epoch from '$4'::timestamptz - clock_timestamp()))) \g /dev/null
select public.rotate_post(gen_random_uuid(), '$2', '[]'::jsonb, '$3', '[]'::jsonb) \g /dev/null
commit;
SQL
}
turnos() {  # el puesto de Ana, el de Beto: les toca desde ahora
  q <<SQL
update public.shifts set cancelled = true where company_id = '$CO' and not cancelled;
insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
  ('$CO', '$S', '$1', '$ANA', now(), now() + interval '8 hours'), ('$CO', '$S', '$2', '$BETO', now(), now() + interval '8 hours');
SQL
}
turnos "$GARITA" "$PORTON"; recibe "$ANA" "$GARITA"; recibe "$BETO" "$PORTON"
A=$GARITA; B=$PORTON; T=$(mktemp -d)
for i in $(seq $VUELTAS); do
  turnos "$B" "$A"
  H=$(q -c "select clock_timestamp() + interval '400 milliseconds'")
  cambia "$ANA" "$A" "$B" "$H" >"$T/a" & cambia "$BETO" "$B" "$A" "$H" >"$T/b" & wait
  grep -hq "deadlock detected" "$T/a" "$T/b" && choques=$((choques+1))
  tiene=$(q -c "select private.guard_duty_now('$ANA') ->> 'post_id' = '$B' and private.guard_duty_now('$BETO') ->> 'post_id' = '$A'")
  if [ -s "$T/a" ] || [ -s "$T/b" ] || [ "$tiene" != t ]; then fallas=$((fallas+1)); cat "$T/a" "$T/b" | grep -m2 ERROR; fi
  X=$A; A=$B; B=$X
done
rm -rf "$T"
[ "$fallas" -eq 0 ] || { echo "FALLA   cruce_a_la_vez.sh: $fallas de $VUELTAS cruces mal, $choques por choque entre los dos"; exit 1; }
echo "PASA    cruce_a_la_vez.sh ($VUELTAS cruces a la vez, ninguno rechazado, cada uno en su puesto)"
