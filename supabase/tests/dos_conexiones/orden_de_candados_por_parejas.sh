#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ del ORDEN ÚNICO DE CANDADOS (docs/modulos-y-turnos.md, "Un solo orden de candados").
# Cruza, de a dos y en el mismo instante, todas las puertas que escriben sitios, puestos, asignaciones y turnos: cada una
# contra cada otra y contra sí misma, sobre un mismo sitio. No mira quién gana (eso lo prueban las demás): mira que
# NUNCA se esperen entre sí. Un "deadlock detected" le sale a una persona como error técnico y su cambio se pierde.
# Cuenta dos cosas: lo que recibió cada persona y el contador de la propia base (pg_stat_database.deadlocks), que ve
# también los choques que un disparador atrapa y solo anota.
# Uso: orden_de_candados_por_parejas.sh <url de la base de pruebas>
#   CRUCES=40     cruces por pareja (por defecto 6; las parejas de la lista SENALADAS llevan siempre 40)
#   SOLO="a:b c:d"  solo esas parejas
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
CRUCES="${CRUCES:-6}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }

# Las puertas. Una puerta nueva que escriba sitios, puestos, asignaciones o turnos se agrega aquí y en cruces.hace.
PUERTAS="ficha apagar aprobar orden cliente guardas quitar supervisores guarda_sitios supervisor_sitios manda abre llega no_llega recibe entrega rota cierra_turno desactiva alta_turno cambia_turno relojes"
# Parejas que alguna revisión vio chocar: 40 cruces siempre.
SENALADAS="orden:orden cliente:orden ficha:apagar ficha:manda ficha:abre ficha:recibe ficha:alta_turno quitar:manda guardas:abre apagar:manda apagar:llega quitar:llega"

cat > "$TMP/base.sql" <<'SQL'
create schema cruces;
-- Sin limpieza automática, como todas las tablas de la réplica (replica/correr_todo.sh lo vigila).
create table cruces.caso (pareja text, i int, co uuid, adm uuid, sup uuid, sup2 uuid, s uuid, p1 uuid, p2 uuid,
  titular uuid, beto uuid, ana uuid, nuevo uuid, sh uuid, sh_ana uuid, primary key (pareja, i)) with (autovacuum_enabled = false);
create function cruces.persona(p_co uuid, p_rol text, p_nombre text) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', v || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (v, p_co, p_rol::public.app_role, p_nombre, case when p_rol = 'guard' then 'cr' || left(replace(v::text, '-', ''), 14) end,
          case when p_rol <> 'guard' then v || '@prueba.invalid' end);
  return v;
end $$;
create function cruces.soy(p uuid) returns void language sql as
$$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true) $$;
-- Un sitio con dos puestos: en Garita el titular no llegó y Beto va en camino a cubrirla; en Fase 1 está Ana, que recibió.
create function cruces.montar(p_pareja text, p_n int) returns void language plpgsql as $$
declare c cruces.caso; v_co uuid := gen_random_uuid(); v_adm uuid;
begin
  insert into public.companies (id, name) values (v_co, 'Cruces ' || p_pareja);
  insert into public.clients (company_id, name) values (v_co, 'Cliente');
  v_adm := cruces.persona(v_co, 'company_admin', 'Admin');
  for k in 1 .. p_n loop
    c := null; c.pareja := p_pareja; c.i := k; c.co := v_co; c.adm := v_adm;
    c.sup := cruces.persona(v_co, 'supervisor', 'Sahir'); c.sup2 := cruces.persona(v_co, 'supervisor', 'Sonia');
    c.titular := cruces.persona(v_co, 'guard', 'Titular'); c.beto := cruces.persona(v_co, 'guard', 'Beto');
    c.ana := cruces.persona(v_co, 'guard', 'Ana'); c.nuevo := cruces.persona(v_co, 'guard', 'Nuevo');
    c.s := gen_random_uuid(); c.p1 := gen_random_uuid(); c.p2 := gen_random_uuid(); c.sh := gen_random_uuid(); c.sh_ana := gen_random_uuid();
    insert into public.sites (id, company_id, name, lat, lng, radius_m) values (c.s, v_co, 'Portal ' || k, 14.6, -90.5, 100);
    insert into public.site_posts (id, company_id, site_id, name, guards_required) values (c.p1, v_co, c.s, 'Garita', 1), (c.p2, v_co, c.s, 'Fase 1', 1);
    insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (c.sup, c.s, v_co), (c.sup2, c.s, v_co);
    insert into public.guard_sites (guard_id, site_id, company_id) values (c.titular, c.s, v_co), (c.ana, c.s, v_co), (c.nuevo, c.s, v_co);
    insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values
      (c.sh, v_co, c.s, c.p1, c.titular, now() - interval '1 hour', now() + interval '7 hours'),
      (c.sh_ana, v_co, c.s, c.p2, c.ana, now() - interval '1 hour', now() + interval '7 hours');
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
    values (v_co, c.s, c.p1, c.titular, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba');
    perform cruces.soy(c.sup);
    perform public.shift_cover(c.sh, c.beto, null, 'voy', now() + interval '10 minutes');
    -- Con Ana en Fase 1 no se puede apagar el sitio: para "apagar" el puesto queda solo, salvo que el otro lado sea ella.
    if p_pareja !~ 'apagar' or p_pareja ~ '(entrega|rota|cierra_turno|desactiva)' then
      perform cruces.soy(c.ana);
      perform public.record_handover(gen_random_uuid(), c.p2, 'reception', '[]'::jsonb);
    end if;
    if p_pareja ~ 'aprobar' then  -- un sitio por aprobar (se arma sin disparadores: con gente adentro no se deja apagar)
      perform set_config('session_replication_role', 'replica', true);
      update public.sites set status = 'pending', active = false where id = c.s;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    insert into cruces.caso select c.*;
  end loop;
end $$;
-- Quién toca cada puerta (nulo = un reloj del servidor).
create function cruces.quien(c cruces.caso, p text) returns uuid language sql as $$
  select case when p in ('manda', 'abre') then c.sup2 when p in ('llega', 'no_llega') then c.beto when p = 'recibe' then c.nuevo
              when p in ('entrega', 'rota') then c.ana when p = 'relojes' then null else c.adm end $$;
create function cruces.hace(c cruces.caso, p text) returns void language plpgsql as $$
begin
  case p
    when 'ficha' then perform public.save_site(c.s, jsonb_build_object('name', 'Portal ' || c.i, 'lat', 14.6, 'lng', -90.5, 'radius_m', 100, 'assign_guards', true,
        'posts', jsonb_build_array(
          jsonb_build_object('id', c.p1, 'name', 'Garita', 'cover_from', '00:00', 'cover_to', '00:00', 'shift_hours', 12, 'guards_required', 1, 'guards', jsonb_build_array(c.titular, c.nuevo)),
          jsonb_build_object('id', c.p2, 'name', 'Fase 1', 'cover_from', '00:00', 'cover_to', '00:00', 'shift_hours', 12, 'guards_required', 1, 'guards', jsonb_build_array(c.ana)))), false);
    when 'apagar' then update public.sites set active = false where id = c.s;  -- así apaga la app (site_data.dart, setSiteActive)
    when 'aprobar' then perform public.approve_site(c.s);
    when 'orden' then perform public.set_sites_order(c.co, (select array_agg(x.s order by random()) from cruces.caso x where x.co = c.co));
    when 'cliente' then perform public.set_client_sites((select id from public.clients where company_id = c.co), (select array_agg(x.s order by random()) from cruces.caso x where x.co = c.co and x.i % 2 = c.i % 2));
    when 'guardas' then perform public.set_site_guards(c.s, (select jsonb_agg(jsonb_build_object('guard_id', g, 'post_id', null)) from unnest(array[c.titular, c.beto, c.ana, c.nuevo]) g));
    when 'quitar' then perform public.set_site_guards(c.s, (select jsonb_agg(jsonb_build_object('guard_id', g, 'post_id', null)) from unnest(array[c.titular, c.ana]) g));
    when 'supervisores' then perform public.set_site_supervisors(c.s, array[c.sup2]);
    when 'guarda_sitios' then perform public.set_guard_sites(c.beto, '[]'::jsonb);
    when 'supervisor_sitios' then perform public.set_supervisor_sites(c.sup, '{}'::uuid[]);
    when 'manda' then perform public.shift_cover(c.sh, c.nuevo, null, 'va él', now() + interval '10 minutes', true);
    when 'abre' then perform public.site_cover_open(p_site => c.s, p_covered_by => c.nuevo, p_until => now() + interval '3 hours', p_note => 'va él',
        p_eta => now() + interval '10 minutes', p_post => c.p1, p_replace => true);
    when 'llega' then perform public.shift_cover_arrive(c.sh, 14.6, -90.5);
    when 'no_llega' then perform public.cover_cant_arrive(c.sh, 'averia');
    when 'recibe' then perform public.record_handover(gen_random_uuid(), c.p1, 'reception', '[]'::jsonb);
    when 'entrega' then perform public.record_handover(gen_random_uuid(), c.p2, 'delivery', '[]'::jsonb);
    when 'rota' then perform public.rotate_post(gen_random_uuid(), c.p2, '[]'::jsonb, c.p1, '[]'::jsonb);
    when 'cierra_turno' then perform public.duty_close_by_admin((select h.id from public.post_handovers h where h.post_id = c.p2 and h.actor_id = c.ana and h.kind = 'reception' limit 1), 'prueba de cruces');
    when 'desactiva' then update public.profiles set active = false where id = c.ana;
    when 'alta_turno' then insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (c.co, c.s, c.p1, c.nuevo, now() + interval '1 day', now() + interval '32 hours');
    when 'cambia_turno' then update public.shifts set guard_id = c.nuevo, ends_at = ends_at + interval '1 hour' where id = c.sh;
    when 'relojes' then
      perform private.temp_assign_tick(); perform private.cover_alert_tick(); perform private.cover_arrival_tick();
      perform private.relief_tick(); perform private.shift_end_tick();
  end case;
end $$;
grant usage on schema cruces to authenticated;
grant select on cruces.caso to authenticated;
grant execute on all functions in schema cruces to authenticated;
SQL
q -f "$TMP/base.sql" || { echo "INFORME: FALLA no se pudo preparar"; exit 1; }

# Un lado de la pareja: a cada tantos milisegundos, en el mismo instante que el otro lado, toca su puerta en el caso i.
lado() {  # pareja, puerta, cruces, inicio
  { echo "set deadlock_timeout = '100ms';"
    for ((i = 1; i <= $3; i++)); do
      echo "begin;"
      if [ "$2" != relojes ]; then
        echo "select cruces.soy(cruces.quien(c, '$2')) from cruces.caso c where pareja = '$1' and i = $i;"
        echo "set local role authenticated;"
      fi
      echo "set local lock_timeout = '15s';"
      echo "select pg_sleep(greatest(0, $4 + $i * 0.15 + random() * 0.012 - extract(epoch from clock_timestamp())));"
      echo "select cruces.hace(c, '$2') from cruces.caso c where pareja = '$1' and i = $i;"
      echo "commit;"
    done; } | psql "$DB" -qAt 2>&1 | grep -E "ERROR" | sed -E 's/^.*ERROR: +//' | cut -c1-90
}
choques() { q -c "select pg_stat_force_next_flush()" -c "select deadlocks from pg_stat_database where datname = current_database()" | tail -1; }

r=""; malas=0; hechas=0; cruces_total=0
pareja() {  # a, b, cruces
  local p="$1:$2" n="$3" antes desp ini d s
  q -c "select cruces.montar('$p', $n)" >/dev/null || { r="$r"$'\n'"$p: FALLA no se pudo montar"; malas=$((malas+1)); return; }
  antes="$(choques)"; ini="$(q -c "select extract(epoch from clock_timestamp()) + 0.35")"
  lado "$p" "$1" "$n" "$ini" > "$TMP/a" & lado "$p" "$2" "$n" "$ini" > "$TMP/b"; wait
  sleep 0.1; desp="$(choques)"; d=$((desp - antes)); s="$(cat "$TMP/a" "$TMP/b" | grep -cE "deadlock|lock timeout|permission denied|could not serialize")"
  hechas=$((hechas+1)); cruces_total=$((cruces_total+n))
  [ -n "${DETALLE:-}" ] && { echo "-- $p: choques $d"; sort "$TMP/a" | uniq -c | sed "s/^/   $1: /"; sort "$TMP/b" | uniq -c | sed "s/^/   $2: /"; }
  if [ "$d" != 0 ] || [ "$s" != 0 ]; then malas=$((malas+1)); r="$r"$'\n'"$p: FALLA $d choques en $n cruces ($s los recibió una persona)"; fi
  # Los casos usados se apagan, para que los relojes de la pareja siguiente no los recorran.
  q -c "set session_replication_role = replica" -c "update public.sites set active = false where company_id in (select co from cruces.caso where pareja = '$p')" \
    -c "update public.shifts set cancelled = true where company_id in (select co from cruces.caso where pareja = '$p')" \
    -c "update public.guard_sites set active = false where company_id in (select co from cruces.caso where pareja = '$p')" \
    -c "update public.alerts set case_state = 'closed', resolved_at = coalesce(resolved_at, now()) where case_state <> 'closed' and company_id in (select co from cruces.caso where pareja = '$p')" >/dev/null
}
if [ -n "${SOLO:-}" ]; then
  for x in $SOLO; do pareja "${x%:*}" "${x#*:}" "$CRUCES"; done
else
  L=($PUERTAS)
  for ((a = 0; a < ${#L[@]}; a++)); do for ((b = a; b < ${#L[@]}; b++)); do
    n="$CRUCES"
    case " $SENALADAS " in *" ${L[a]}:${L[b]} "*|*" ${L[b]}:${L[a]} "*) [ "$n" -lt 40 ] && n=40;; esac
    pareja "${L[a]}" "${L[b]}" "$n"
  done; done
fi
# Orden fijo, sin azar: otra conexión tiene el candado del sitio; una puerta llega primero y se queda esperando, y 0,3 s
# después llega la otra. Así falla siempre (no una de cada tantas) si las dos piden los candados en orden contrario.
puerta() { { echo "set deadlock_timeout = '100ms'; begin; select cruces.soy(cruces.quien(c, '$2')) from cruces.caso c where pareja = '$1' and i = $3;"
  echo "set local role authenticated; select cruces.hace(c, '$2') from cruces.caso c where pareja = '$1' and i = $3; commit;"; } | psql "$DB" -qAt 2>&1 | grep -E "ERROR"; }
fijo() {  # primera, segunda
  local p="fijo:$1:$2" antes desp d i
  # La matriz ya usó esa pareja: sus casos se apartan con otro nombre antes de montar los de aquí.
  q -c "update cruces.caso set pareja = 'ya:' || pareja where pareja = '$1:$2'" -c "select cruces.montar('$1:$2', 3)" -c "update cruces.caso set pareja = '$p' where pareja = '$1:$2'" >/dev/null || { r="$r"$'\n'"$p: FALLA no se pudo montar"; malas=$((malas+1)); return; }
  antes="$(choques)"
  for i in 1 2 3; do
    { psql "$DB" -qAt -c "begin; select private.cover_lock(s) from cruces.caso where pareja = '$p' and i = $i; select pg_sleep(1.2); commit;" >/dev/null &
      sleep 0.3; puerta "$p" "$1" "$i" & sleep 0.3; puerta "$p" "$2" "$i" & wait; } > "$TMP/f$i" 2>&1 &
  done; wait
  sleep 0.1; desp="$(choques)"; d=$((desp - antes))
  if [ "$d" = 0 ] && ! grep -qE "deadlock|permission denied" "$TMP"/f[123]; then r="$r"$'\n'"orden fijo, primero $1 y después $2 (3 cruces): ok"
  else malas=$((malas+1)); r="$r"$'\n'"orden fijo, primero $1 y después $2: FALLA $d choques en 3 cruces"; fi
}
if [ -z "${SOLO:-}" ] || [ -n "${FIJO:-}" ]; then fijo ficha apagar; fijo apagar ficha; fi
echo "INFORME:$r"
[ "$malas" = 0 ] && echo "$hechas parejas de puertas a la vez, $cruces_total cruces, ningún choque de candados: ok" || echo "$malas de $hechas parejas chocan: FALLA"
