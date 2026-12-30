-- Prueba de COHERENCIA ENTRE ROLES (2026-12-19). Una sola foto de datos parecida a "Seguridad Guatemala" (no a una
-- empresa limpia): sin turnos programados, puesto de 24 h que pide 2 guardas, un guarda "fantasma" que recibió hace días
-- y nunca entregó, alertas viejas abiertas, otra cerrada, otra pasada al admin, notas del admin en el cuaderno del sitio,
-- empresa en formato 12 h. Con esos datos compara lo que ve cada rol (guarda, supervisor, admin, monitoreo, cliente,
-- condómino) con la VERDAD de la base, llamando a las mismas funciones y permisos que usan las pantallas.
--
-- Cómo leer el INFORME:
--   "ok"         = coincide.
--   "FALLA"      = algo dejó de ser coherente: el PR que lo rompió debe arreglarlo.
--   "PENDIENTE"  = falla REAL ya conocida, con su referencia. No rompe el chequeo. Cuando un PR la arregle, la línea pasa
--                  a "FALLA: ya funciona..." a propósito: ese PR debe cambiar pend(...) por t(...) para que quede vigilada.
-- Datos propios; se deshace sola (termina con el INFORME).
\ir dos_conexiones/comun/cupo_de_dos.sql
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_client uuid default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, client_id, role, full_name, email, username)
  values (u, p_co, p_client, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(replace(u::text, '-', ''), 10) end);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
-- Falla conocida: no rompe el chequeo mientras siga igual; avisa (FALLA) cuando ya funciona, para volverla prueba normal.
create function pg_temp.pend(r text, nombre text, cond boolean, ref text) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false)
    then 'FALLA: ya funciona; cambia pend(...) por t(...) en coherencia_roles.sql (' || ref || ')'
    else 'PENDIENTE (' || ref || ')' end $f$;
-- Filas que el usuario actual puede leer de una tabla; sin permiso de lectura = 0 (tampoco ve nada).
create function pg_temp.cuenta(p_tabla text) returns int language plpgsql as $f$
declare n int;
begin
  execute 'select count(*) from ' || p_tabla into n;
  return n;
exception when insufficient_privilege then return 0;
end $f$;
create function pg_temp.al(p_co uuid, p_site uuid, p_guard uuid, p_source text, p_sev text, p_title text, p_ago interval, p_kind text)
returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, created_at, kind)
  values (v, p_co, p_site, p_guard, p_source, gen_random_uuid(), p_sev, p_title, now() - p_ago, p_kind);
  return v;
end $f$;
create function pg_temp.log(p_co uuid, p_site uuid, p_author uuid, p_cat text, p_body text, p_client boolean default false)
returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at, client_visible)
  values (v, p_co, p_site, p_author, p_cat, p_body, now() - interval '1 hour', p_client);
  return v;
end $f$;

-- E · Cómo está el puesto (docs/disenos/estado-del-puesto.md, C1, C2, C24 y C25; falla 85). En una empresa aparte y con monitoreo encendido.
-- Lo que lee una persona de los puestos de un sitio, por el resumen y por el panel. Si las dos puertas no dicen lo mismo, lo dice.
create function pg_temp.puestos(p uuid, p_site uuid) returns text language plpgsql as $f$
declare v text; w text;
begin
  perform pg_temp.as_user(p);
  select string_agg(x::text, ' ' order by x ->> 'post') into v from jsonb_array_elements(public.supervisor_overview()) o, jsonb_array_elements(o -> 'post_states') x where o ->> 'id' = p_site::text;
  select string_agg((x - 'site_id' - 'site')::text, ' ' order by x ->> 'post') into w from jsonb_array_elements(public.post_states()) x where x ->> 'site_id' = p_site::text;
  execute 'reset role';
  return case when v is distinct from w then 'el resumen dice ' || coalesce(v, 'nada') || ' y el panel ' || coalesce(w, 'nada') else coalesce(v, 'nada') end;
end $f$;
-- Los tres leen lo mismo, y es lo esperado: estado, color, desde cuándo y quién está.
create function pg_temp.iguales(r text, nombre text, p uuid[], p_site uuid, p_espera text) returns text language plpgsql as $f$
declare v text; w text; u uuid; j jsonb;
begin
  foreach u in array p loop
    w := pg_temp.puestos(u, p_site);
    if v is not null and w <> v then return r || E'\n' || nombre || ': FALLA  [uno lee ' || v || ' y ' || (select full_name from public.profiles where id = u) || ' lee ' || w || ']'; end if;
    v := w;
  end loop;
  if v !~ '^\{' then return r || E'\n' || nombre || ': FALLA  [' || v || ']'; end if;
  j := v::jsonb;
  w := concat_ws(' ', j ->> 'state', j ->> 'level', round(extract(epoch from now() - (j ->> 'since')::timestamptz) / 60)::text, j -> 'people' -> 0 ->> 'name');
  return r || E'\n' || nombre || ': ' || case when w = p_espera then 'ok' else 'FALLA  [' || w || ']' end;
end $f$;
create function pg_temp.estado_del_puesto() returns text language plpgsql as $f$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); p uuid; a uuid; ac uuid := gen_random_uuid(); tres uuid[]; r text := ''; v text;
  adm uuid; sup uuid; otro uuid; mon uuid; dos uuid; isa uuid;
begin
  insert into public.companies (id, name) values (co, 'Coherencia 85');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
  adm := pg_temp.mk('company_admin', co, 'Josselyn'); sup := pg_temp.mk('supervisor', co, 'Sahir'); otro := pg_temp.mk('supervisor', co, 'Otro'); mon := pg_temp.mk('monitoreo', co, 'Operador');
  dos := pg_temp.mk('guard', co, 'Prueba Dos'); isa := pg_temp.mk('guard', co, 'Isaac Guarda'); tres := array[sup, mon, adm];
  update public.company_alert_engine set new_engine = true where company_id = co;
  with ses as (insert into auth.sessions (id, user_id) select gen_random_uuid(), u from unnest(tres) u returning id, user_id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select user_id, co, 'ficha-' || user_id, id from ses;
  insert into public.sites (id, company_id, name, lat, lng, radius_m, status) values (s, co, 'Casa', 14.6, -90.5, 100, 'approved');
  delete from public.site_posts where site_id = s;
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita') returning id into p;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (dos, s, co), (isa, s, co);
  -- El turno de Prueba Dos terminó hace 83 min; el de Isaac empezó entonces y no lo ha iniciado.
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at)
  values (co, s, dos, now() - interval '203 minutes', now() - interval '83 minutes'), (co, s, isa, now() - interval '83 minutes', now() + interval '37 minutes');
  perform private.post_empty_check(p);
  select x.id into a from public.alerts x where x.post_id = p and x.kind in ('puesto_sin_guarda', 'sitio_sin_guarda') and x.case_state <> 'closed';
  r := pg_temp.iguales(r, 'E1 C2 (regla base 17) Garita sola y con su roja: supervisor, monitoreo y administración leen lo mismo', tres, s, 'empty red 83');

  -- C24 (regla base 15): el supervisor la toma con una hora, sin mandar a nadie. Ningún botón de hoy lo ofrece en un puesto sin guarda ("La
  -- atiendo" está sin construir): el compromiso se anota con su dueña, private.alert_commit, que es a donde llegará ese botón.
  v := private.alert_commit('va', a, p_who => sup, p_until => now() + interval '20 minutes', p_note => 'Lo estoy resolviendo', p_by => sup);
  r := pg_temp.t(r, 'E2 C24 (regla base 15) la tomó con su nombre y una hora: ya no suena (' || v || ')', (select private.alert_hold(x) > now() from public.alerts x where x.id = a));
  r := pg_temp.iguales(r, 'E2 C24 (regla base 15) y los tres siguen leyendo sin guarda, rojo', tres, s, 'empty red 83');

  -- C2: la administración cierra la roja y el puesto sigue solo.
  perform pg_temp.as_user(adm); perform public.case_close(a, 'justified', null, 'Ya lo vi'); execute 'reset role';
  perform private.post_empty_check(p);
  r := pg_temp.t(r, 'E3 C2 la roja quedó cerrada y no hay otra', not exists (select 1 from public.alerts x where x.post_id = p and x.kind in ('puesto_sin_guarda', 'sitio_sin_guarda') and x.case_state <> 'closed'));
  r := pg_temp.iguales(r, 'E3 C2 (regla base 17) cerrada la roja, los tres leen sin guarda, rojo, desde la misma hora', tres, s, 'empty red 83');

  -- C1, la falla 85: recibe un guarda sin turno y el del turno no inició.
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at) values (ac, co, s, p, 'reception', dos, now() - interval '2 minutes');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m) values (dos, co, s, now(), now(), 14.6, -90.5, true, 5);
  r := pg_temp.t(r, 'E4 C1 el guarda del turno sigue sin iniciar', private.site_punctuality(s) ->> 'status' in ('missing', 'closed'));
  r := pg_temp.iguales(r, 'E4 C1 (regla base 1) falla 85: recibió otro y la roja está cerrada, los tres leen con guarda y su nombre', tres, s, 'occupied ok Prueba Dos');

  -- C25 (regla base 23): quien cubre monitoreo lee lo mismo que monitoreo, también de un sitio que no es suyo.
  r := pg_temp.t(r, 'E5 C25 (regla base 23) un supervisor de otro sitio, sin cubrir monitoreo, no lee nada', pg_temp.puestos(otro, s) = 'nada');
  insert into public.monitor_covers (company_id, user_id, granted_by, expires_at) values (co, otro, adm, now() + interval '8 hours');
  r := pg_temp.iguales(r, 'E5 C25 (regla base 23) mientras cubre monitoreo lee lo mismo que los tres', tres || otro, s, 'occupied ok Prueba Dos');
  update public.monitor_covers set ended_at = now() where user_id = otro;
  r := pg_temp.t(r, 'E5 C25 (regla base 23) al dejar de cubrir no lee nada', pg_temp.puestos(otro, s) = 'nada');
  return r;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  casa uuid := gen_random_uuid(); bodega uuid := gen_random_uuid();
  garita uuid; porton uuid;
  adm uuid; sup uuid; mon uuid; cli uuid; res uuid;
  g_real uuid; g_fant uuid; g_bod uuid;
  rec_real uuid; rec_fant uuid;
  a_vieja uuid; a_cerrada uuid; a_admin uuid; a_bodega uuid; a_amarilla uuid; a_panico uuid;
  l_nota uuid; l_sistema uuid; l_nov_vis uuid; l_nov_oculta uuid; l_trabajo uuid;
  tarjeta uuid[]; tablero uuid[]; alarma uuid[]; en_turno uuid[];
  verdad_casa uuid[]; verdad_todas uuid[]; ve_adm uuid[]; ve_sup uuid[]; ve_mon uuid[];
  n int; n2 int; n3 int; j jsonb; txt text;
  r text := '';
begin
  -- ===== Datos "como Seguridad Guatemala" =====
  insert into public.companies (id, name, time_format) values (co, 'Coherencia SG', '12h');
  -- Interruptores como en SG: motor nuevo encendido, fin estricto encendido, inicio estricto apagado.
  update public.company_alert_engine set new_engine = true where company_id = co;
  update public.company_shift_rules set strict_end = true, strict_start = false where company_id = co;
  insert into public.clients (id, company_id, name) values (cl, co, 'Residencial Coherencia');
  adm := pg_temp.mk('company_admin', co, 'Admin SG');
  sup := pg_temp.mk('supervisor', co, 'Supervisor Casa');
  mon := pg_temp.mk('monitoreo', co, 'Monitoreo SG');
  cli := pg_temp.mk('client', co, 'Cliente SG', cl);
  res := pg_temp.mk('resident', co, 'Condomino SG', cl);
  g_real := pg_temp.mk('guard', co, 'Guarda Real');
  g_fant := pg_temp.mk('guard', co, 'Guarda Fantasma');
  g_bod := pg_temp.mk('guard', co, 'Guarda Bodega');
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m, status)
  values (casa, co, cl, 'Casa', 14.6, -90.5, 100, 'approved'), (bodega, co, null, 'Bodega', 14.7, -90.6, 100, 'approved');
  -- Garita principal: 24 h (desde = hasta), turno de 8 h, pide 2 guardas. Sin turnos programados en toda la empresa.
  delete from public.site_posts where site_id in (casa, bodega);
  insert into public.site_posts (company_id, site_id, name, cover_from, cover_to, shift_hours, guards_required)
  values (co, casa, 'Garita principal', '06:00', '06:00', 8, 2) returning id into garita;
  -- En estas pruebas el número es el cupo: guardas a la vez.
  update public.site_posts set guards_on_duty = greatest(1, guards_required) where site_id = casa;
  insert into public.site_posts (company_id, site_id, name, cover_from, cover_to, shift_hours, guards_required)
  values (co, bodega, 'Portón', '06:00', '06:00', 12, 1) returning id into porton;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, casa, co);  -- Bodega NO es suya
  -- Con teléfono y sesión viva (como Sahir): sin dónde recibir, un aviso que sube a rojo pasaría de inmediato al administrador.
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup, co, 'ficha-' || sup, id from ses;
  insert into public.guard_sites (guard_id, site_id, company_id) values (g_real, casa, co), (g_fant, casa, co), (g_bod, bodega, co);

  -- Fantasma: recibió hace 6 días y nunca entregó; su teléfono no reporta desde entonces.
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), co, casa, garita, 'reception', g_fant, now() - interval '6 days') returning id into rec_fant;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m)
  values (g_fant, co, casa, now() - interval '6 days', now() - interval '6 days', 14.6, -90.5, true, 5);
  -- Guarda real: recibió hace 9 h (puesto de 8 h, sin turno programado) y su teléfono dejó de reportar hace 40 min.
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), co, casa, garita, 'reception', g_real, now() - interval '9 hours') returning id into rec_real;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m)
  values (g_real, co, casa, now() - interval '40 minutes', now() - interval '40 minutes', 14.6, -90.5, true, 5);
  -- Bodega: un guarda normal, recibió hace 2 h.
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), co, bodega, porton, 'reception', g_bod, now() - interval '2 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m)
  values (g_bod, co, bodega, now(), now(), 14.7, -90.6, true, 5);

  -- Alertas viejas y de todo tipo (las ventanas de 48 h / 7 días ya no deben esconder nada).
  a_vieja := pg_temp.al(co, casa, g_real, 'presence', 'red', 'Guarda sin ubicación', interval '10 days', p_kind => 'sin_ubicacion');
  a_cerrada := pg_temp.al(co, casa, g_real, 'other', 'red', 'Incidente reportado', interval '3 days', p_kind => 'incidente');
  update public.alerts set case_state = 'closed', closed_at = now() - interval '2 days',
         reviewed_at = now() - interval '2 days', review_outcome = 'justified' where id = a_cerrada;
  a_admin := pg_temp.al(co, casa, null, 'other', 'orange', 'Supervisor sin actividad: x', interval '1 day', p_kind => 'supervisor_sin_actividad');
  update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_auto = true where id = a_admin;
  a_amarilla := pg_temp.al(co, casa, null, 'works', 'yellow', 'Permiso de obra por aprobar', interval '5 days', p_kind => 'permiso_obra');
  a_bodega := pg_temp.al(co, bodega, g_bod, 'presence', 'red', 'Sin señales del guarda', interval '20 minutes', p_kind => 'sin_senales');
  a_panico := pg_temp.al(co, casa, g_real, 'panic', 'red', 'PÁNICO', interval '2 hours', p_kind => 'panic');
  update public.alerts set attend_state = 'en_camino', attend_eta = now() + interval '15 minutes', attend_since = now() where id = a_panico;

  -- Cuaderno del sitio: trabajo del guarda, nota del admin, línea del pánico (sistema), novedades visibles / no visibles al cliente.
  l_trabajo := pg_temp.log(co, casa, g_real, 'sin_novedad', 'Ronda sin novedad');
  l_nota := pg_temp.log(co, casa, adm, 'respuesta', 'Administración · Caso cerrado · Prueba (interno)');
  l_sistema := pg_temp.log(co, casa, null, 'panico', 'Sistema: pánico activado');
  l_nov_vis := pg_temp.log(co, casa, g_real, 'novedad', 'Portón con falla, ya se reportó', true);
  l_nov_oculta := pg_temp.log(co, casa, g_real, 'novedad', 'Vecino molesto con el guarda (interno)', false);

  -- Los relojes corren como en la real.
  perform private.shift_end_tick();

  -- C27 de docs/disenos/quien-esta-en-el-puesto.md (regla base 1): P1 a P4, todos leen lo mismo de la Garita. P5 sigue pendiente: la tarjeta esconde la recepción vencida, como antes (paso 3).
  -- ===== P · Quién tiene el puesto (tarjeta = tablero = teléfono del guarda = reloj de alarmas) =====
  perform pg_temp.as_user(sup);
  select array_agg((g ->> 'guard_id')::uuid order by g ->> 'guard_id') into tarjeta
    from public.post_occupancy(casa) o, jsonb_array_elements(o.guards) g where o.post_id = garita;
  select array_agg((d ->> 'guard_id')::uuid order by d ->> 'guard_id') into tablero
    from jsonb_array_elements(public.supervisor_overview()) s, jsonb_array_elements(s -> 'on_duty') d
   where (s ->> 'id')::uuid = casa and (d ->> 'post_id')::uuid = garita;
  select o.cupo, jsonb_array_length(o.guards) into n, n2 from public.post_occupancy(casa) o where o.post_id = garita;
  reset role;
  select array_agg(x.guard_id order by x.guard_id::text) into alarma from private.post_guards(garita) x where x.reception_id is not null;
  select array_agg(g order by g::text) into en_turno from unnest(array[g_real, g_fant]) g
   where private.guard_duty_now(g) is not null and not coalesce((private.guard_duty_now(g) ->> 'stale')::boolean, false);

  r := pg_temp.t(r, 'P1 tarjeta de la Garita = solo el guarda real (el fantasma de hace 6 días no cuenta)', tarjeta = array[g_real]);
  r := pg_temp.t(r, 'P2 "1 de 2" es verdad: cupo 2, 1 guarda', n = 2 and n2 = 1);
  r := pg_temp.t(r, 'P3 tablero del supervisor (on_duty) = tarjeta', tablero is not distinct from tarjeta);
  r := pg_temp.t(r, 'P4 teléfono de cada guarda ("En turno") = tarjeta', en_turno is not distinct from tarjeta);
  r := pg_temp.pend(r, 'P5 el reloj de fin de turno (post_guards) ve los mismos guardas que la tarjeta',
    alarma is not distinct from tarjeta, 'PR 162 unificó los relojes en post_guards; falta la tarjeta: site_on_duty esconde al vencido y aún lee post_holders (revisión del PR 162, F5 y F6)');
  r := pg_temp.t(r, 'P6 guarda real sin señales tras pasarse de horas y SIN otro guarda real: sale la roja "Puesto sin guarda"',
    exists (select 1 from public.alerts a where a.guard_id = g_real and a.title = 'Puesto sin guarda' and a.severity = 'red'));
  r := pg_temp.t(r, 'P7 sí sale el amarillo "No entregó el puesto" del guarda real (strict_end encendido)',
    exists (select 1 from public.alerts a where a.guard_id = g_real and a.source = 'relief' and a.case_state <> 'closed'));
  r := pg_temp.t(r, 'P8 cada aviso de relevo nombra a UN solo guarda (no se mezclan casos de guardas distintos)',
    not exists (select 1 from public.alerts a where a.site_id = casa and a.source = 'relief'
                  and exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.author_role = 'system'
                                 and m.body ilike '%' || (select full_name from public.profiles p
                                                           where p.id in (g_real, g_fant) and p.id <> a.guard_id) || '%')));

  r := pg_temp.t(r, 'P9 sin turnos programados el aviso no inventa una hora de fin ("debía terminar a las...")',
    not exists (select 1 from public.alerts a where a.company_id = co and a.source = 'relief' and a.detail ilike '%debía terminar a las%'));

  -- ===== A · Alertas abiertas: cada rol ve las que le tocan, y el número de cada pantalla sale de ellas =====
  select array_agg(a.id order by a.id) into verdad_casa from public.alerts a
   where a.company_id = co and a.site_id = casa and a.case_state <> 'closed';
  select array_agg(a.id order by a.id) into verdad_todas from public.alerts a
   where a.company_id = co and a.case_state <> 'closed';
  perform pg_temp.as_user(adm);
  select array_agg(a.id order by a.id) into ve_adm from public.alerts a where a.case_state <> 'closed';
  reset role;
  perform pg_temp.as_user(sup);
  select array_agg(a.id order by a.id) into ve_sup from public.alerts a where a.case_state <> 'closed';
  reset role;
  perform pg_temp.as_user(mon);
  select array_agg(a.id order by a.id) into ve_mon from public.alerts a where a.case_state <> 'closed';
  reset role;
  r := pg_temp.t(r, 'A1 admin ve TODAS las abiertas de su empresa (también la de hace 10 días)', ve_adm = verdad_todas and a_vieja = any (ve_adm));
  r := pg_temp.t(r, 'A2 supervisor ve todas las abiertas de SU sitio y ninguna de Bodega', ve_sup = verdad_casa and not a_bodega = any (ve_sup));
  r := pg_temp.t(r, 'A3 monitoreo ve las mismas abiertas que el admin', ve_mon = verdad_todas);
  r := pg_temp.t(r, 'A4 ninguno ve la cerrada como abierta', not a_cerrada = any (ve_adm || ve_sup || ve_mon));

  -- Número de cada pantalla = el de la función única, por rol (burbuja, tablero por sitio, Sitios del admin).
  perform pg_temp.as_user(sup);
  j := public.my_alert_counts();
  select coalesce(sum((x ->> 'pending_alerts')::int), 0), coalesce(sum((x ->> 'pending_red')::int), 0) into n, n2
    from jsonb_array_elements(public.supervisor_overview()) x;
  reset role;
  r := pg_temp.t(r, 'A5 supervisor: burbuja = suma del tablero por sitio (número y rojas) [' || (j ->> 'numero') || '/' || n || ']',
    (j ->> 'numero')::int = n and (j ->> 'rojas')::int = n2);
  select coalesce(sum(c.numero), 0) into n3 from private.alert_counts(co, 'supervisor', sup, bodega) c;
  r := pg_temp.t(r, 'A6 al supervisor no le cuenta nada de Bodega', n3 = 0);
  r := pg_temp.t(r, 'A7 al supervisor le cuenta la roja de hace 10 días (sin ventanas de tiempo)',
    (select private.alert_status(a) from public.alerts a where a.id = a_vieja) = 'nueva' and n >= 1);
  perform pg_temp.as_user(mon);
  j := public.my_alert_counts();
  select coalesce(sum((x ->> 'pending_alerts')::int), 0) into n from jsonb_array_elements(public.supervisor_overview()) x;
  reset role;
  r := pg_temp.t(r, 'A8 monitoreo: burbuja = suma del tablero [' || (j ->> 'numero') || '/' || n || ']', (j ->> 'numero')::int = n);
  perform pg_temp.as_user(adm);
  j := public.my_alert_counts();
  select coalesce(sum((x ->> 'pending_alerts')::int), 0) into n from jsonb_array_elements(public.supervisor_overview()) x;
  reset role;
  select coalesce(sum(c.numero), 0) into n2 from private.alert_counts(co, 'admin', adm) c;
  r := pg_temp.t(r, 'A9 admin: burbuja = suma de Sitios = función única [' || (j ->> 'numero') || '/' || n || '/' || n2 || ']',
    (j ->> 'numero')::int = n and n = n2);
  select c.numero, c.con_admin, c.por_decidir into n, n2, n3 from private.alert_counts(co, 'admin', adm, casa) c;
  r := pg_temp.t(r, 'A10 la pasada al admin le suma al admin y no al supervisor (admin = supervisor + con_admin + por_decidir)',
    n2 >= 1 and n = (select c.numero from private.alert_counts(co, 'supervisor', sup, casa) c) + n2 + n3);

  -- ===== G · El guarda solo ve su trabajo y sus casos =====
  perform pg_temp.as_user(g_real);
  select count(*) into n from public.alerts;
  r := pg_temp.t(r, 'G1 el guarda no lee la tabla de alertas', n = 0);
  r := pg_temp.t(r, 'G2 su cuaderno: solo anotaciones de trabajo (ni nota del admin ni línea del sistema)',
    exists (select 1 from public.site_log where id = l_trabajo)
    and not exists (select 1 from public.site_log where id in (l_nota, l_sistema)));
  r := pg_temp.t(r, 'G3 el detalle de una nota del admin no se le abre',
    not exists (select 1 from jsonb_strip_nulls(to_jsonb(public.guard_log_detail(l_nota))) x where x <> '{}'::jsonb and x <> 'null'::jsonb));
  j := public.guard_alert_threads();
  r := pg_temp.t(r, 'G4 en sus conversaciones no hay mensajes del sistema',
    not exists (select 1 from jsonb_array_elements(j) t, jsonb_array_elements(coalesce(t -> 'messages', '[]')) m where m ->> 'role' = 'system'));
  r := pg_temp.t(r, 'G5 sus conversaciones son solo de SUS alertas',
    not exists (select 1 from jsonb_array_elements(j) t, public.alerts a
                 where a.id = (t ->> 'alert_id')::uuid and a.guard_id is distinct from g_real));
  select count(*) into n from public.alert_messages m where m.author_role = 'system';
  reset role;
  r := pg_temp.t(r, 'G6 tampoco lee mensajes del sistema pidiendo la tabla directo (hay uno en su alerta)',
    n = 0 and exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
                       where a.guard_id = g_real and m.author_role = 'system'));

  -- ===== C · Cliente y condómino no ven nada interno =====
  foreach txt in array array['cliente', 'condomino'] loop
    perform pg_temp.as_user(case txt when 'cliente' then cli else res end);
    select sum(pg_temp.cuenta(x)) into n
      from unnest(array['public.alerts', 'public.alert_messages', 'public.site_log', 'public.post_handovers',
                        'public.guard_presence', 'public.shift_events', 'public.panic_events']) x;
    reset role;
    r := pg_temp.t(r, 'C1 ' || txt || ': 0 filas de alertas, mensajes, cuaderno, relevos, presencia, turnos y pánicos', n = 0);
  end loop;
  perform pg_temp.as_user(cli);
  select array_agg(x.id) into tarjeta from public.client_novelties(casa) x;
  reset role;
  r := pg_temp.t(r, 'C2 cliente: solo la novedad marcada visible (no la interna)', tarjeta = array[l_nov_vis]);

  -- ===== H · Horas en el formato de la empresa (12 h) =====
  select string_agg(coalesce(a.title, '') || ' ' || coalesce(a.detail, ''), ' | ') into txt
    from public.alerts a where a.company_id = co and a.source = 'relief';
  -- Vigila los avisos de relevo y fin de turno (private.hora, PR 162). Las demás funciones con HH24:MI fijo van en el PR de horas.
  r := pg_temp.t(r, 'H1 los avisos de relevo y fin de turno usan 12 h (empresa en 12 h) [' || coalesce(txt, '') || ']',
    txt is not null and txt !~ '\m([01]?[0-9]|2[0-3]):[0-5][0-9]\M(?!\s?[AaPp]\.?\s?[Mm])');

  r := r || pg_temp.estado_del_puesto();
  raise exception E'\nINFORME:%', r;
end $$;
