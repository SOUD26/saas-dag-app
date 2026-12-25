#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ del ORDEN ÚNICO DE CANDADOS (docs/modulos-y-turnos.md, "Un solo orden de candados").
# Cruza, de a dos y en el mismo instante, todas las puertas que escriben sitios, puestos, asignaciones y turnos: cada una
# contra cada otra y contra sí misma, sobre un mismo sitio. No mira quién gana (eso lo prueban las demás): mira que
# NUNCA se esperen entre sí. Un "deadlock detected" le sale a una persona como error técnico y su cambio se pierde.
# Cuenta dos cosas: lo que recibió cada persona y el contador de la propia base (pg_stat_database.deadlocks), que ve
# también los choques que un disparador atrapa y solo anota.
# Uso: orden_de_candados_por_parejas.sh <url de la base de pruebas>
#   CRUCES=40     cruces por pareja (por defecto 6; las parejas de la lista SENALADAS llevan siempre 40)
#   SOLO="a:b c:d"  solo esas parejas (a:b:40 = con 40 cruces; a:b:40:estricto = con inicio de turno estricto)
# ESTRICTAS se cruzan otra vez con el inicio de turno estricto encendido: ahí mandar a un guarda escribe además su permiso
# temporal en guard_sites, y el reloj lo encuentra vencido y lo quita.
# La matriz completa se reparte en 4 copias de la base, a la vez: el contador de choques es por base, así que cada una cuenta
# los suyos. De corrido, tantas parejas no caben en el tope de 20 minutos por prueba.
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
CRUCES="${CRUCES:-6}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }

# Las puertas. Una puerta nueva que tome el sitio o un puesto se agrega aquí, en cruces.hace y en CUBRE. Si falta, la prueba lo
# dice sola: saca de la propia base todas las que llegan a private.cover_lock o private.posts_lock y las compara con CUBRE.
# Las cinco últimas (del caso) no toman ni el sitio ni el puesto: solo escriben sobre él. Están para vigilar que siga así.
PUERTAS="ficha apagar aprobar orden cliente guardas quitar supervisores guarda_sitios supervisor_sitios manda abre llega no_llega recibe entrega rota cierra_turno desactiva alta_turno cambia_turno relojes se_va cambia_sitio inicia latido relevo panico panico_suelto devolver qr encuesta modo cierra_caso responde escribe_caso sube_caso reabre_caso visto latido_cubre reloj_fuera libera desactiva_dos recibe_otro"
# Qué función de la base (o qué tabla que la app escribe directo) prueba cada puerta. Dos nombres en una puerta = entran por la misma.
CUBRE="ficha=public.save_site apagar=tabla:sites desactiva=tabla:profiles guardas=public.set_site_guards supervisores=public.set_site_supervisors
guarda_sitios=public.set_guard_sites supervisor_sitios=public.set_supervisor_sites manda=public.shift_cover abre=public.site_cover_open
llega=public.shift_cover_arrive no_llega=public.cover_cant_arrive recibe=public.record_handover recibe=public.submit_handover rota=public.rotate_post
cierra_turno=public.duty_close_by_admin se_va=public.shift_cover_leave inicia=public.record_verification inicia=public.register_verification
latido=public.guard_beat latido=public.guard_beat_ticket relevo=public.relief_decide relojes=private.cover_arrival_tick relojes=private.relief_tick
relojes=private.shift_rules_tick visto=public.relief_ack desactiva=public.deactivate_unit_member desactiva=public.unit_move_out"
# Parejas que alguna revisión vio chocar: 40 cruces siempre.
SENALADAS="orden:orden cliente:orden ficha:apagar ficha:manda ficha:abre ficha:recibe ficha:alta_turno quitar:manda guardas:abre apagar:manda apagar:llega quitar:llega se_va:recibe se_va:rota cambia_sitio:recibe cambia_sitio:rota"

# Puertas que tocan el permiso temporal: contra todas, también en modo estricto.
ESTRICTAS="manda abre relevo relojes"

cat > "$TMP/base.sql" <<'SQL'
create schema cruces;
-- Sin limpieza automática, como todas las tablas de la réplica (replica/correr_todo.sh lo vigila).
create table cruces.caso (pareja text, i int, co uuid, adm uuid, sup uuid, sup2 uuid, s uuid, p1 uuid, p2 uuid,
  titular uuid, beto uuid, ana uuid, nuevo uuid, sh uuid, sh_ana uuid, s2 uuid, sh2 uuid, primary key (pareja, i)) with (autovacuum_enabled = false);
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
declare c cruces.caso; v_co uuid := gen_random_uuid(); v_adm uuid; v_q uuid; v_sh uuid;
begin
  insert into public.companies (id, name) values (v_co, 'Cruces ' || p_pareja);
  insert into public.clients (company_id, name) values (v_co, 'Cliente');
  if p_pareja ~ '^estricto:' then insert into public.company_shift_rules (company_id, strict_start, strict_end) values (v_co, true, true)
    on conflict (company_id) do update set strict_start = true, strict_end = true; end if;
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
    if p_pareja ~ '^estricto:' then  -- con inicio estricto, para recibir hay que haber iniciado turno: Ana y Nuevo ya lo hicieron
      perform set_config('session_replication_role', 'replica', true);
      insert into public.shift_verifications (id, company_id, site_id, guard_id, kind, method, within_perimeter, location_state, created_at)
      select gen_random_uuid(), v_co, c.s, g, 'shift_start', 'password_fallback', true, 'confirmed', now() from unnest(array[c.ana, c.nuevo]) g;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    perform cruces.soy(c.sup);
    -- "Me voy" y pasar a otro sitio son de quien ya cubre Garita: ahí llegó Sahir, y no va Beto.
    perform public.shift_cover(c.sh, case when p_pareja ~ '(se_va|cambia_sitio|cruza|latido_cubre|reloj_fuera)' then c.sup else c.beto end, null, 'voy', now() + interval '10 minutes');
    if p_pareja ~ '(se_va|cambia_sitio|cruza|latido_cubre|reloj_fuera)' then perform public.shift_cover_arrive(c.sh, 14.6, -90.5); end if;
    -- cambia_sitio: Sahir cubre Garita y va para Norte. cruza: Sonia cubre Norte y va para Garita de este sitio.
    if p_pareja ~ '(cambia_sitio|cruza)' then
      c.s2 := gen_random_uuid(); c.sh2 := gen_random_uuid(); v_q := gen_random_uuid();
      insert into public.sites (id, company_id, name, lat, lng, radius_m) values (c.s2, v_co, 'Norte ' || k, 14.7, -90.6, 100);
      insert into public.site_posts (id, company_id, site_id, name, guards_required) values (v_q, v_co, c.s2, 'Caseta', 2);
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (c.sup, c.s2, v_co), (c.sup2, c.s2, v_co);
      insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
      values (c.sh2, v_co, c.s2, v_q, cruces.persona(v_co, 'guard', 'Luis'), now() - interval '1 hour', now() + interval '7 hours');
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (v_co, c.s2, v_q, null, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba'),
             (v_co, c.s, c.p2, null, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba');
      if p_pareja ~ 'cruza' then
        v_sh := gen_random_uuid();
        insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (v_sh, v_co, c.s2, v_q, cruces.persona(v_co, 'guard', 'Eva'), now() - interval '1 hour', now() + interval '7 hours');
        perform cruces.soy(c.sup2);
        perform public.shift_cover(v_sh, c.sup2, null, 'voy', now() + interval '10 minutes');
        perform public.shift_cover_arrive(v_sh, 14.7, -90.6);
        perform public.shift_cover(c.sh_ana, c.sup2, null, 'voy', now() + interval '10 minutes');
      end if;
      perform cruces.soy(c.sup);
      perform public.shift_cover(c.sh2, c.sup, null, 'voy', now() + interval '10 minutes');
    end if;
    if p_pareja ~ 'relevo' then  -- Ana se quedó en Garita porque el titular no llegó: la tarjeta de relevo le pregunta al supervisor
      insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind, missing_guard_id, missing_shift_id, started_at)
      values (v_co, c.s, c.p1, c.sh_ana, c.ana, 'stayed', c.titular, c.sh, now());
    end if;
    -- Con Ana en Fase 1 no se puede apagar el sitio: para "apagar" el puesto queda solo, salvo que el otro lado sea ella.
    if p_pareja !~ '(apagar|cruza)' or p_pareja ~ '(desactiva_dos|recibe_otro|visto|libera|entrega|rota|cierra_turno|desactiva)' then
      perform cruces.soy(c.ana);
      perform public.record_handover(gen_random_uuid(), c.p2, 'reception', '[]'::jsonb);
    end if;
    if p_pareja ~ '(^|:)qr(:|$)' then  -- el QR de la entrada solo existe en sitios sin GPS
      insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values (v_co, c.s, 'gps', 60, 600, false);
    end if;
    if p_pareja ~ '(aprobar|devolver)' then  -- un sitio por aprobar (se arma sin disparadores: con gente adentro no se deja apagar)
      perform set_config('session_replication_role', 'replica', true);
      update public.sites set status = 'pending', active = false where id = c.s;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ 'reabre_caso' then
      perform set_config('session_replication_role', 'replica', true);
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, case_state, case_outcome, case_note, closed_at, resolved_at)
      values (v_co, c.s, c.p2, c.ana, 'relief', gen_random_uuid(), 'orange', 'Caso cerrado', 'prueba', 'closed', 'justified', 'prueba', now(), now());
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ '^estricto:.*relojes' then  -- el permiso de Beto ya venció: el reloj se lo quita en el cruce
      perform set_config('session_replication_role', 'replica', true);
      update public.guard_temp_assignments set valid_until = now() - interval '1 minute' where site_id = c.s and ended_at is null;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ 'reloj_fuera' then  -- quien cubre Garita salió hace 40 minutos y no volvió
      update private.cover_presence set inside_site = false, outside_since = now() - interval '40 minutes', last_fix_at = now(), happened_at = now() - interval '1 hour' where user_id = c.sup;
    end if;
    if p_pareja ~ '(desactiva_dos|recibe_otro)' then  -- Ana tiene además un puesto en otro sitio, con los puestos en orden contrario al de los sitios
      c.s2 := gen_random_uuid(); v_q := (case when c.s2 < c.s then 'ffffffff' else '00000000' end || substr(gen_random_uuid()::text, 9))::uuid;
      insert into public.sites (id, company_id, name, lat, lng, radius_m) values (c.s2, v_co, 'Norte ' || k, 14.6, -90.5, 100);
      insert into public.site_posts (id, company_id, site_id, name, guards_required) values (v_q, v_co, c.s2, 'Caseta', 1);
      insert into public.guard_sites (guard_id, site_id, company_id) values (c.ana, c.s2, v_co), (c.nuevo, c.s2, v_co);
      perform cruces.soy(c.ana);
      perform public.record_handover(gen_random_uuid(), v_q, 'reception', '[]'::jsonb);
    end if;
    if p_pareja ~ '(visto|libera)' then
      perform set_config('session_replication_role', 'replica', true);
      if p_pareja ~ 'libera' then  -- Ana se fue hace horas sin entregar: el reloj le libera el puesto
        update public.shifts set starts_at = now() - interval '40 hours', ends_at = now() - interval '30 hours' where id = c.sh_ana;
        update public.post_handovers set created_at = now() - interval '40 hours', happened_at = now() - interval '40 hours' where actor_id = c.ana;
        insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m, outside_since)
        values (c.ana, v_co, c.s, now() - interval '3 hours', now() - interval '3 hours', 14.6, -90.5, false, 400, now() - interval '5 hours')
        on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = excluded.last_beat_at, outside_since = excluded.outside_since, inside_site = false;
      else  -- el turno de Ana terminó hace 20 minutos y su relevo no llega
        update public.shifts set starts_at = now() - interval '8 hours', ends_at = now() - interval '20 minutes' where id = c.sh_ana;
        update public.post_handovers set created_at = now() - interval '7 hours', happened_at = now() - interval '7 hours' where actor_id = c.ana;
        insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (v_co, c.s, c.p2, c.nuevo, now() - interval '20 minutes', now() + interval '8 hours');
      end if;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    insert into cruces.caso select c.*;
  end loop;
end $$;
-- Quién toca cada puerta (nulo = un reloj del servidor).
create function cruces.quien(c cruces.caso, p text) returns uuid language sql as $$
  select case when p in ('manda', 'abre', 'relevo', 'cruza', 'responde', 'sube_caso') then c.sup2 when p in ('llega', 'no_llega', 'latido', 'panico_suelto') then c.beto
              when p in ('se_va', 'cambia_sitio') then c.sup when p in ('visto', 'latido_cubre') then c.sup when p in ('inicia', 'panico', 'escribe_caso') then c.titular when p in ('recibe', 'recibe_otro') then c.nuevo
              when p in ('entrega', 'rota') then c.ana when p in ('relojes', 'reloj_fuera', 'libera') then null else c.adm end $$;
-- El caso de Garita sobre el que se escribe; para "reabrir", el que se cerró en Fase 1.
create function cruces.caso_abierto(c cruces.caso, p_cerrado boolean default false) returns uuid language sql security definer as $$
  select a.id from public.alerts a where a.site_id = c.s and a.post_id = case when p_cerrado then c.p2 else c.p1 end
     and a.title = case when p_cerrado then 'Caso cerrado' else 'Puesto sin guarda' end order by a.created_at limit 1 $$;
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
        values (c.co, c.s, c.p1, case when pg_backend_pid() % 2 = 0 then c.nuevo else c.ana end, now() + interval '1 day', now() + interval '32 hours');
    when 'cambia_turno' then update public.shifts set guard_id = c.nuevo, ends_at = ends_at + interval '1 hour' where id = c.sh;
    when 'se_va' then perform public.shift_cover_leave(c.sh);
    when 'cambia_sitio' then perform public.shift_cover_arrive(c.sh2, 14.7, -90.6);
    when 'cruza' then perform public.shift_cover_arrive(c.sh_ana, 14.6, -90.5);
    when 'inicia' then perform public.record_verification(gen_random_uuid(), c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now());
    when 'visto' then perform public.relief_ack(c.p2);
    when 'latido_cubre' then perform public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 5, 80, false, '{}'::jsonb, false, null);
    when 'reloj_fuera' then perform private.cover_left_check(sp.id) from public.site_posts sp where sp.site_id = c.s;
    when 'libera' then perform private.post_release_tick();
    when 'desactiva_dos' then update public.profiles set active = false where id = c.ana;
    when 'recibe_otro' then perform public.record_handover(gen_random_uuid(), (select sp.id from public.site_posts sp where sp.site_id = c.s2), 'reception', '[]'::jsonb);
    when 'latido' then perform public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 5, 80, false, '{}'::jsonb, false, null);
    when 'relevo' then perform public.relief_decide(c.p1, 'supervisor', 'El relevo no llegó', true);
    when 'panico' then perform public.trigger_panic(gen_random_uuid(), c.s, null, 14.6, -90.5);
    when 'panico_suelto' then perform public.trigger_panic(gen_random_uuid(), null, null, 14.6, -90.5);
    when 'devolver' then perform public.return_site(c.s, 'corrija');
    when 'qr' then perform public.site_entry_qr_new(c.s);
    when 'encuesta' then perform public.save_site_survey(c.s, '{}'::jsonb);
    when 'modo' then perform public.set_site_entry_mode(c.s, 'vehicles');
    when 'cierra_caso' then perform public.case_close(cruces.caso_abierto(c), 'justified', null, 'prueba de cruces');
    when 'responde' then perform public.alert_respond(cruces.caso_abierto(c), 'ack', null);
    when 'escribe_caso' then perform public.alert_reply(cruces.caso_abierto(c), 'prueba de cruces');
    when 'sube_caso' then perform public.case_escalate(cruces.caso_abierto(c), 'prueba de cruces');
    when 'reabre_caso' then perform public.case_reopen(cruces.caso_abierto(c, true), 'prueba de cruces');
    when 'relojes' then
      perform private.temp_assign_tick(); perform private.cover_alert_tick(); perform private.cover_arrival_tick();
      perform private.relief_tick(); perform private.shift_end_tick();
  end case;
end $$;
grant usage on schema cruces to authenticated;
grant select on cruces.caso to authenticated;
grant execute on all functions in schema cruces to authenticated;
SQL
[ -n "${YA_PREPARADA:-}" ] || q -f "$TMP/base.sql" || { echo "INFORME: FALLA no se pudo preparar"; exit 1; }

# Un lado de la pareja: a cada tantos milisegundos, en el mismo instante que el otro lado, toca su puerta en el caso i.
lado() {  # pareja, puerta, cruces, inicio
  { echo "set deadlock_timeout = '100ms';"
    for ((i = 1; i <= $3; i++)); do
      echo "begin;"
      if [[ "$2" != reloj* && "$2" != libera ]]; then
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
# ── ¿Falta alguna puerta en la lista? Se le pregunta a la base ──
# Sigue las llamadas entre funciones y los disparadores que despierta cada escritura, y dice qué puertas llegan a
# private.cover_lock o private.posts_lock: lo que la app puede llamar, los relojes (funciones que nadie más llama) y las tablas
# que la app escribe directo. Un disparador de "quitar" solo cuenta para quien quita: escribir active = true no lo despierta.
cat > "$TMP/puertas.sql" <<'SQL'
create temp table fn as
  select n.nspname || '.' || p.proname f, n.nspname ns, p.proname nm, p.prorettype = 'trigger'::regtype trg,
         has_function_privilege('authenticated', p.oid, 'execute') app, lower(regexp_replace(p.prosrc, '--[^\n]*', '', 'g')) s
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.prokind = 'f';
create temp table escribe as
  select f, m[2] tab, case left(m[1], 3) when 'ins' then 4 when 'del' then 8 else 16 end op, m[3] txt
    from fn, lateral regexp_matches(s, '(insert into|update|delete from)\s+(?:only\s+)?((?:public|private)\.\w+)([^;]*)', 'g') m
  union all  -- "insert … on conflict do update" también es un cambio
  select f, m[1], 16, m[2] from fn, lateral regexp_matches(s, 'insert into\s+((?:public|private)\.\w+)[^;]*?on conflict[^;]*?do update([^;]*)', 'g') m;
create temp table disp as
  select t.tgrelid::regclass::oid rel, cn.nspname || '.' || c.relname tab, pn.nspname || '.' || p.proname f, t.tgtype::int tipo,
         array(select a.attname::text from unnest(t.tgattr::int2[]) k join pg_attribute a on a.attrelid = t.tgrelid and a.attnum = k) cols
    from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace cn on cn.oid = c.relnamespace
    join pg_proc p on p.oid = t.tgfoid join pg_namespace pn on pn.oid = p.pronamespace
   where not t.tgisinternal and t.tgenabled <> 'D' and cn.nspname in ('public', 'private');
-- Los que solo actúan cuando algo se apaga o se quita: su código empieza saliendo si no es eso.
create temp table apaga as select f from fn where trg and s ~ 'not \(old\.active and (not new\.active|\(not new\.active)' or f = 'private.trg_supervisor_site_keep_post';
create temp table arista as
  select distinct a.f, b.f g from fn a join (select distinct f, ns, nm from fn where not trg) b on a.f <> b.f and a.s ~ ('\m' || b.ns || '\.' || b.nm || '\s*\(')
  union
  select e.f, d.f from escribe e join disp d on d.tab = e.tab and d.tipo & e.op > 0
   where not (e.op = 16 and cardinality(d.cols) > 0 and not exists (select 1 from unnest(d.cols) c where e.txt ~ ('\m' || c || '\s*=')))
     and not (d.f in (select f from apaga) and (e.op = 4 or e.op = 16 and (e.txt !~ '\mactive\s*=' or e.txt ~ '\mactive\s*=\s*true')));
create temp table llega as
  with recursive r(f, g) as (select distinct f, f from fn union select r.f, x.g from r join arista x on x.f = r.g)
  select distinct f from r where g in ('private.cover_lock', 'private.posts_lock');
select f from (
  select distinct f from fn where f in (select f from llega) and not trg and f not in ('private.cover_lock', 'private.posts_lock')
     and (ns = 'public' and app or not exists (select 1 from arista x where x.g = fn.f))
  union select 'tabla:' || replace(d.tab, 'public.', '') from disp d where d.f in (select f from llega)
     and (d.tipo & 4 > 0 and has_any_column_privilege('authenticated', d.rel, 'insert')
          or d.tipo & 16 > 0 and has_any_column_privilege('authenticated', d.rel, 'update')
          or d.tipo & 8 > 0 and has_table_privilege('authenticated', d.rel, 'delete'))) x order by 1;
SQL
puertas_que_faltan() {  # lo que la base dice que toma el candado y CUBRE no nombra
  q -f "$TMP/puertas.sql" > "$TMP/llegan" || { echo "no se pudo leer la base: $(head -c 200 "$TMP/llegan")"; return; }
  [ "$(wc -l < "$TMP/llegan")" -ge 20 ] || { echo "la lista salió corta: $(tr '\n' ' ' < "$TMP/llegan")"; return; }
  tr ' ' '\n' <<<"$CUBRE" | sed 's/^[^=]*=//' | sort -u > "$TMP/cubre"
  sort -u "$TMP/llegan" | comm -23 - "$TMP/cubre" | while read -r x; do
    # Una tabla que el permiso deja escribir directo, pero que ni la app ni las funciones de servidor escriben (guardan con su
    # función), no es una puerta. Se mira en el código, no se da por sabido: el día que alguien la escriba, sale aquí.
    if [[ "$x" == tabla:* ]] && ! la_app_escribe "${x#tabla:}"; then continue; fi
    printf '%s ' "$x"
  done
}
RAIZ="$(cd "$(dirname "$0")/../../.." && pwd)"
la_app_escribe() { [ -d "$RAIZ/lib" ] || return 0
  find "$RAIZ/lib" "$RAIZ/supabase/functions" \( -name '*.dart' -o -name '*.ts' \) -print0 | xargs -0 perl -0ne "\$n++ while /from\(\s*['\"]$1['\"]\s*\)\s*\.(insert|update|upsert|delete)\b/g; END { exit(\$n ? 0 : 1) }"
}
if [ -z "${YA_PREPARADA:-}" ]; then
  for x in $CUBRE; do case " $PUERTAS " in *" ${x%%=*} "*) ;; *) r="$r"$'\n'"CUBRE nombra ${x%%=*}, que no está en PUERTAS: FALLA"; malas=$((malas+1));; esac; done
  f="$(puertas_que_faltan)"
  if [ -z "$f" ]; then r="$r"$'\n'"todas las puertas que toman el sitio o un puesto están en la lista ($(sort -u "$TMP/llegan" | wc -l)): ok"
  else r="$r"$'\n'"toman el sitio o un puesto y nadie las cruza (agréguelas a PUERTAS y CUBRE): $f: FALLA"; malas=$((malas+1)); fi
  if la_app_escribe sites && la_app_escribe profiles; then r="$r"$'\n'"la búsqueda en el código de la app ve las tablas que sí escribe directo: ok"
  else r="$r"$'\n'"la búsqueda en el código de la app ve las tablas que sí escribe directo: FALLA"; malas=$((malas+1)); fi
  # Y la búsqueda de verdad encuentra: una puerta nueva, directa o por un disparador, sale en la lista.
  q -c "create function public.zz_directa(p uuid) returns void language plpgsql as \$\$ begin perform private.cover_lock(p); end \$\$" \
    -c "create function public.zz_por_disparador(p uuid) returns void language plpgsql as \$\$ begin update public.guard_sites set active = false where guard_id = p; end \$\$" >/dev/null
  f="$(puertas_que_faltan)"
  q -c "drop function public.zz_directa(uuid)" -c "drop function public.zz_por_disparador(uuid)" >/dev/null
  if [[ "$f" == *public.zz_directa* && "$f" == *public.zz_por_disparador* ]]; then r="$r"$'\n'"una puerta nueva que falte en la lista se descubre sola: ok"
  else r="$r"$'\n'"una puerta nueva que falte en la lista se descubre sola [$f]: FALLA"; malas=$((malas+1)); fi
  [ -n "${SOLO_LISTA:-}" ] && { echo "INFORME:$r"; cat "$TMP/llegan"; exit "$malas"; }
fi
pareja() {  # a, b, cruces, estricto (vacío = apagado)
  local p="${4:+estricto:}$1:$2" n="$3" antes desp ini d s
  q -c "select cruces.montar('$p', $n)" >/dev/null || { r="$r"$'\n'"$p: FALLA no se pudo montar"; malas=$((malas+1)); return; }
  antes="$(choques)"; ini="$(q -c "select extract(epoch from clock_timestamp()) + 0.35")"
  lado "$p" "$1" "$n" "$ini" > "$TMP/a" & lado "$p" "$2" "$n" "$ini" > "$TMP/b"; wait
  sleep 0.1; desp="$(choques)"; d=$((desp - antes)); s="$(cat "$TMP/a" "$TMP/b" | grep -cE "deadlock|lock timeout|permission denied|could not serialize|duplicate key|violates")"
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
  for x in $SOLO; do IFS=: read -r a b n e <<<"$x"; pareja "$a" "$b" "${n:-$CRUCES}" "${e:-}"; done
else
  L=($PUERTAS); k=0; lista=("" "" "" "")
  for ((a = 0; a < ${#L[@]}; a++)); do for ((b = a; b < ${#L[@]}; b++)); do
    n="$CRUCES"
    case " $SENALADAS " in *" ${L[a]}:${L[b]} "*|*" ${L[b]}:${L[a]} "*) [ "$n" -lt 40 ] && n=40;; esac
    lista[k % 4]+=" ${L[a]}:${L[b]}:$n"; k=$((k+1))
  done; done
  for a in $ESTRICTAS; do for b in "${L[@]}"; do lista[k % 4]+=" $a:$b:$CRUCES:estricto"; k=$((k+1)); done; done
  # Dos supervisores que se cambian de sitio en el mismo instante: cada llegada termina la cobertura del otro sitio.
  lista[k % 4]+=" cambia_sitio:cruza:40"; k=$((k+1))
  ADM="${DB%/*}/postgres"; pids=()
  for j in 0 1 2 3; do
    psql "$ADM" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists cruces_$j with (force)" -c "create database cruces_$j template \"${DB##*/}\"" >/dev/null 2>&1 || { echo "INFORME: FALLA no se pudo copiar la base"; exit 1; }
  done
  for j in 0 1 2 3; do YA_PREPARADA=1 SOLO="${lista[j]}" bash "$0" "${DB%/*}/cruces_$j" > "$TMP/parte$j" 2>&1 & pids+=($!); done
  wait "${pids[@]}"
  for j in 0 1 2 3; do
    psql "$ADM" -qAt -c "drop database if exists cruces_$j with (force)" >/dev/null 2>&1
    r="$r$(grep -E ": FALLA|^-- |^   " "$TMP/parte$j" | sed '1s/^/\n/')"
    read -r h c m <<<"$(sed -n 's/^HECHAS //p' "$TMP/parte$j")"
    # Una parte que no llegó a su final cuenta como falla: nunca un verde por parejas que no se cruzaron.
    [ -n "${m:-}" ] || { r="$r"$'\n'"parte $j: FALLA no terminó"; h=0; c=0; m=1; }
    hechas=$((hechas+h)); cruces_total=$((cruces_total+c)); malas=$((malas+m))
  done
  [ "$hechas" = "$k" ] || { r="$r"$'\n'"FALLA se cruzaron $hechas parejas de $k"; malas=$((malas+1)); }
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
[ -n "${YA_PREPARADA:-}" ] && echo "HECHAS $hechas $cruces_total $malas"
[ "$malas" = 0 ] && echo "$hechas parejas de puertas a la vez, $cruces_total cruces, ningún choque de candados: ok" || echo "$malas de $hechas parejas chocan: FALLA"
