#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ del candado "con un puesto en la mano no se le quita el sitio ni se apaga el sitio"
# (docs/alertas-y-panico.md, N1 y N2; turnos R20; falla 2 de la revisión independiente del PR 225).
# El guarda toca "Recibir" en el mismo instante en que el administrador lo quita del sitio o apaga el sitio. Antes se
# aceptaban los dos toques y quedaba el guarda en un puesto de un sitio al que ya no estaba asignado (o apagado).
# Ahora los dos toman el mismo candado (las filas de los puestos del sitio) antes de mirar: el segundo espera al primero
# y ve lo que dejó. Se acepta UNO de los dos, en cualquier orden, y nunca queda el guarda fantasma.
# Uso: recibir_y_quitar_del_sitio.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }

CO="$(q -c "select gen_random_uuid()")"
ADM="$(q -c "select gen_random_uuid()")"
persona() {  # id, rol, nombre
  q -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
        values ('$1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$1@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
    -c "insert into public.profiles (id, company_id, role, full_name, username, email)
        values ('$1', '$CO', '$2', '$3', case when '$2' = 'guard' then 'ry' || left(replace('$1', '-', ''), 12) end,
                case when '$2' <> 'guard' then '$1@prueba.invalid' end)" >/dev/null
}
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Recibir Y Quitar')" >/dev/null
persona "$ADM" company_admin "Admin Vez"

# Un sitio nuevo con Garita y un guarda asignado que todavía no recibe. Deja S, GARITA y G.
sitio() {
  S="$(q -c "select gen_random_uuid()")"; GARITA="$(q -c "select gen_random_uuid()")"; G="$(q -c "select gen_random_uuid()")"
  persona "$G" guard "Beto"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Portal ' || left('$S', 4), 14.6, -90.5, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name, guards_required) values ('$GARITA', '$CO', '$S', 'Garita', 1)" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$G', '$S', '$CO')" >/dev/null
}
# Una acción como una persona, en su propia conexión: la hace, espera $3 segundos sin confirmar y confirma.
# Imprime "ok" o el mensaje del rechazo.
como() {  # quién, orden, espera
  psql "$DB" -qAt 2>&1 <<SQL | grep -E "^ok$|ERROR" | head -1
    begin;
    select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, true);
    set local role authenticated;
    set local lock_timeout = '15s';
    $2
    select pg_sleep($3);
    commit;
    select 'ok';
SQL
}
recibir() { echo "select public.record_handover(gen_random_uuid(), '$GARITA', 'reception', '[]'::jsonb) is not null;"; }
quitar() { echo "select public.set_site_guards('$S', '[]'::jsonb) is not null;"; }
apagar() { echo "update public.sites set active = false where id = '$S';"; }
# ¿Quedó el guarda contando en Garita sin la asignación activa o con el sitio apagado?
fantasma() {
  q -c "select count(*) from private.post_guards('$GARITA') g
         where g.guard_id = '$G'
           and not coalesce((select gs.active and s.active from public.guard_sites gs join public.sites s on s.id = gs.site_id
                              where gs.guard_id = '$G' and gs.site_id = '$S'), false)"
}

# $1 = quién toca primero (recibir | admin), $2 = qué hace el administrador (quitar | apagar)
carrera() {
  sitio
  local primero segundo qp qs
  if [ "$1" = "recibir" ]; then primero="$(recibir)"; qp="$G"; segundo="$($2)"; qs="$ADM"
  else primero="$($2)"; qp="$ADM"; segundo="$(recibir)"; qs="$G"; fi
  como "$qp" "$primero" 2 > "$TMP/a" &
  sleep 0.7
  como "$qs" "$segundo" 0 > "$TMP/b"
  wait
  local a b f
  a="$(cat "$TMP/a")"; b="$(cat "$TMP/b")"; f="$(fantasma)"
  # El primero entra; el segundo esperó, vio lo que dejó el primero y se rechazó con un mensaje que se entiende.
  local bien=0
  if [ "$a" = "ok" ] && [ "$f" = "0" ]; then
    if [ "$1" = "recibir" ]; then echo "$b" | grep -q "Beto está en Garita" && bien=1
    else echo "$b" | grep -q "guarda no asignado a este sitio" && bien=1; fi
  fi
  t "$3 [primero: $a | segundo: $(echo "$b" | cut -c1-110) | fantasmas: $f]" "$bien"
}

carrera recibir quitar "V1 recibe el puesto y, a la vez, lo quitan del sitio: entra la recepción y el quitar se rechaza"
carrera recibir apagar "V2 recibe el puesto y, a la vez, apagan el sitio: entra la recepción y el apagado se rechaza"
carrera admin quitar "V3 lo quitan del sitio y, a la vez, recibe el puesto: entra el quitar y la recepción se rechaza"
carrera admin apagar "V4 apagan el sitio y, a la vez, recibe el puesto: entra el apagado y la recepción se rechaza"

echo "INFORME:$r"
