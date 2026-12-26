#!/usr/bin/env bash
# Prueba: dos tareas que crean avisos de las mismas empresas en orden contrario NO se bloquean entre sí.
# Usa una base Postgres vacía (variable PGURL, p. ej. postgresql://postgres@localhost/test). No toca Supabase.
# Primero corre el control (la función VIEJA): debe haber bloqueo cruzado. Luego la nueva: ninguno.
set -u
PGURL="${PGURL:?falta PGURL}"
MIG="$(dirname "$0")/../migrations/20261205100000_numeracion_casos_sin_bloqueo.sql"
q() { psql "$PGURL" -v ON_ERROR_STOP=1 -qAt "$@"; }

q <<'SQL'
drop schema if exists private cascade; drop table if exists public.alerts, public.company_case_counter cascade;
create schema private;
create table public.company_case_counter (company_id uuid primary key, last_no int not null);
create table public.alerts (id uuid primary key default gen_random_uuid(), company_id uuid not null, source text not null,
  source_id uuid, case_no int, unique (source, source_id));
create function private.alert_assign_case_no() returns trigger language plpgsql as $$
declare v int; begin
  if new.case_no is null then
    insert into public.company_case_counter (company_id, last_no) values (new.company_id, 1)
    on conflict (company_id) do update set last_no = public.company_case_counter.last_no + 1 returning last_no into v;
    new.case_no := v; end if; return new; end $$;
create trigger trg_case_no before insert on public.alerts for each row execute function private.alert_assign_case_no();
SQL

A='11111111-1111-1111-1111-111111111111'; B='22222222-2222-2222-2222-222222222222'
# Una "tarea": en una transacción crea un aviso de la empresa $1, espera, y luego otro de la empresa $2.
tarea() { psql "$PGURL" -qAt -v ON_ERROR_STOP=1 2>&1 <<SQL
begin;
insert into public.alerts (company_id, source, source_id) values ('$1', 'late_start', gen_random_uuid());
select pg_sleep(1);
insert into public.alerts (company_id, source, source_id) values ('$2', 'late_start', gen_random_uuid());
commit;
SQL
}
corrida() { q -c "truncate public.alerts, public.company_case_counter"
  tarea $A $B > /tmp/t1.$$ & p1=$!; tarea $B $A > /tmp/t2.$$ & p2=$!; wait $p1; wait $p2
  muertos=$(cat /tmp/t1.$$ /tmp/t2.$$ | grep -c "deadlock detected"); creados=$(q -c "select count(*) from public.alerts")
  rm -f /tmp/t1.$$ /tmp/t2.$$; }

corrida
[ "$muertos" -ge 1 ] || { echo "FALLÓ el control: con la función vieja debía haber bloqueo cruzado y no hubo"; exit 1; }
echo "ok control: con la función vieja una de las dos tareas muere por deadlock ($creados de 4 avisos creados)"

# Se instala la función NUEVA, tomada de la migración.
sed -n '/-- BEGIN numeracion/,/-- END numeracion/p' "$MIG" | sed 's/security definer set search_path = .. //' | q -f -
for i in 1 2 3; do
  corrida
  [ "$muertos" -eq 0 ] || { echo "FALLÓ: con la función nueva hubo deadlock (corrida $i)"; exit 1; }
  [ "$creados" -eq 4 ] || { echo "FALLÓ: se esperaban 4 avisos y hay $creados (corrida $i)"; exit 1; }
  rep=$(q -c "select count(*) from (select company_id, case_no from public.alerts group by 1,2 having count(*) > 1) x")
  [ "$rep" -eq 0 ] || { echo "FALLÓ: número de caso repetido en una empresa (corrida $i)"; exit 1; }
done
echo "ok: 3 corridas con la función nueva, 0 deadlocks, 4 avisos cada vez y números de caso sin repetir"
