-- Pruebas de la migración 20261219041700 (diagnóstico "arreglos que no se veían", 2026-12-19):
--   E: empresa nueva nace completa y el súper admin ve/cambia el motor de alertas.
--   P: "Puesto sin guarda" sin interruptor y también en un puesto sin turnos (horas del puesto).
--   C: un caso cerrado por cualquier camino queda completo (el guarda no lo ve como nuevo).
--   V: versión del guarda con tope de 3 por falta.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  u_admin uuid; u_super uuid; u_sup uuid; g1 uuid; g2 uuid;
  p24 uuid; pday uuid; post_s2 uuid; rec uuid; a uuid; n int; r text := '';
  tz text := private.photo_tz();
  loc timestamp;
begin
  -- ── E: empresa nueva ──
  insert into public.companies (id, name) values (co, 'Empresa Nace Completa');
  r := pg_temp.t(r, 'E1 nace con el motor nuevo de alertas', private.new_alert_engine(co));
  r := pg_temp.t(r, 'E2 nace con fin de turno estricto encendido e inicio estricto apagado',
    private.shift_rule(co, 'strict_end') and not private.shift_rule(co, 'strict_start'));
  u_admin := pg_temp.mk('company_admin', co, 'Admin Nace');
  u_super := pg_temp.mk('super_admin', null, 'Super Nace');
  u_sup := pg_temp.mk('supervisor', co, 'Sup Nace');
  g1 := pg_temp.mk('guard', co, 'Guarda Uno', 'gnace1');
  g2 := pg_temp.mk('guard', co, 'Guarda Dos', 'gnace2');
  perform pg_temp.as_user(u_admin);
  r := pg_temp.t(r, 'E3 el administrador no cambia el motor de alertas',
    pg_temp.fails(format('select public.set_company_alert_engine(%L, false)', co), '42501'));
  reset role;
  perform pg_temp.as_user(u_super);
  perform public.set_company_alert_engine(co, false, 'prueba');
  reset role;
  r := pg_temp.t(r, 'E4 el súper admin lo apaga y queda en bitácora',
    not private.new_alert_engine(co)
    and exists (select 1 from public.audit_log where company_id = co and action = 'alert_engine'));
  perform pg_temp.as_user(u_super);
  perform public.set_company_alert_engine(co, true);
  reset role;
  r := pg_temp.t(r, 'E5 y lo vuelve a encender', private.new_alert_engine(co));

  -- ── P: horas del puesto ──
  insert into public.sites (id, company_id, name, lat, lng, radius_m, status) values
    (s1, co, 'Casa 24 h', 14.6, -90.5, 100, 'approved'), (s2, co, 'Oficina de día', 14.6, -90.5, 100, 'approved');
  insert into public.guard_sites (guard_id, site_id, company_id) values (g1, s1, co), (g2, s2, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s1, co);
  delete from public.site_posts where site_id in (s1, s2);
  insert into public.site_posts (company_id, site_id, name, cover_from, cover_to, shift_hours)
  values (co, s1, 'Garita', '07:00', '07:00', 8) returning id into p24;
  insert into public.site_posts (company_id, site_id, name, cover_from, cover_to, shift_hours)
  values (co, s2, 'Recepción', '07:00', '16:00', 8) returning id into pday;
  r := pg_temp.t(r, 'P1 puesto 24 h: necesita guarda a las 7:16 PM',
    private.post_needs_guard(p24, ('2026-12-18 19:16'::timestamp at time zone tz)));
  r := pg_temp.t(r, 'P2 puesto de 7 AM a 4 PM: a las 7:16 PM no necesita guarda',
    not private.post_needs_guard(pday, ('2026-12-18 19:16'::timestamp at time zone tz)));
  r := pg_temp.t(r, 'P3 puesto de 7 AM a 4 PM: a las 10 AM sí',
    private.post_needs_guard(pday, ('2026-12-18 10:00'::timestamp at time zone tz)));
  update public.site_posts set cover_from = '18:00', cover_to = '06:00', days = '{5}' where id = pday;  -- solo viernes de noche
  r := pg_temp.t(r, 'P4 turno de noche que cruza la medianoche: el viernes 18/12 a las 11 PM sí',
    private.post_needs_guard(pday, ('2026-12-18 23:00'::timestamp at time zone tz)));
  r := pg_temp.t(r, 'P5 y el sábado a las 3 AM también (pertenece al viernes)',
    private.post_needs_guard(pday, ('2026-12-19 03:00'::timestamp at time zone tz)));
  r := pg_temp.t(r, 'P6 el sábado a las 11 PM no (sábado no está en sus días)',
    not private.post_needs_guard(pday, ('2026-12-19 23:00'::timestamp at time zone tz)));

  -- Entrega sin relevo en el puesto de 24 h SIN turnos programados (lo que pasó en Casa el 18/12 a las 7:16 PM).
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), co, s1, p24, 'reception', g1, now() - interval '3 hours'),
         (gen_random_uuid(), co, s1, p24, 'delivery', g1, now() - interval '10 minutes');
  perform private.relief_tick();
  r := pg_temp.t(r, 'P7 entregó y nadie recibió en un puesto de 24 h sin turnos: roja "Puesto sin guarda"',
    exists (select 1 from public.alerts where company_id = co and post_id = p24 and title = 'Puesto sin guarda' and severity = 'red'));
  -- Puesto fuera de su horario: entregar no es un puesto vacío.
  loc := (now() at time zone tz);
  update public.site_posts set days = '{1,2,3,4,5,6,7}',
         cover_from = (loc + interval '2 hours')::time, cover_to = (loc + interval '3 hours')::time where id = pday;
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), co, s2, pday, 'reception', g2, now() - interval '3 hours'),
         (gen_random_uuid(), co, s2, pday, 'delivery', g2, now() - interval '10 minutes');
  perform private.relief_tick();
  r := pg_temp.t(r, 'P8 entregó fuera del horario del puesto: no hay alerta',
    not exists (select 1 from public.alerts where company_id = co and post_id = pday and title = 'Puesto sin guarda'));

  -- "Puesto sin guarda" al terminar el turno no depende del interruptor strict_end.
  delete from public.post_handovers where site_id = s1;
  delete from public.alerts where company_id = co and source = 'relief';
  perform pg_temp.as_user(u_super);
  perform public.set_company_shift_rules(co, false, false, 'prueba: fin estricto apagado');
  reset role;
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at)
  values (gen_random_uuid(), co, s1, p24, 'reception', g1, now() - interval '9 hours') returning id into rec;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, outside_since, distance_m)
  values (g1, co, s1, now(), now(), 14.7, -90.5, false, now() - interval '20 minutes', 900)
  on conflict (guard_id) do update set outside_since = excluded.outside_since, last_beat_at = excluded.last_beat_at, inside_site = false;
  perform private.shift_end_tick();
  r := pg_temp.t(r, 'P9 con fin estricto APAGADO igual nace la roja "Puesto sin guarda" (salió sin entregar)',
    exists (select 1 from public.alerts where source = 'relief' and source_id = md5(rec::text || '|left')::uuid and severity = 'red'));
  r := pg_temp.t(r, 'P10 con fin estricto apagado no nace el aviso amarillo "No entregó el puesto"',
    not exists (select 1 from public.alerts where source = 'relief' and source_id = md5(rec::text || '|noentrego')::uuid));

  -- ── C: un caso cerrado queda completo ──
  insert into public.alerts (company_id, site_id, guard_id, source, severity, title, kind)
  values (co, s1, g1, 'photo', 'orange', 'El guarda no pudo tomar la foto: prueba', 'foto_no_tomada') returning id into a;
  -- Cierre "de sistema" que solo pone case_state (como el encendido del motor el 17/12).
  update public.alerts set case_state = 'closed', case_outcome = 'justified', closed_at = now() - interval '1 hour',
         closed_name = 'Sistema', closed_role = 'system' where id = a;
  r := pg_temp.t(r, 'C1 cerrar solo con case_state llena resuelto y revisado',
    (select resolved_at is not null and reviewed_at is not null and not review_pending and resolved_name = 'Sistema'
       from public.alerts where id = a));
  insert into public.alert_messages (company_id, site_id, alert_id, author_id, author_name, author_role, kind, body, created_at)
  values (co, s1, a, u_sup, 'Sup Nace', 'supervisor', 'text', 'Mándame la foto', now() - interval '2 hours');
  perform pg_temp.as_user(g1);
  r := pg_temp.t(r, 'C2 el guarda la recibe como cerrada (con fecha de resuelto), no como nueva',
    (select bool_and(t ->> 'resolved_at' is not null) from jsonb_array_elements(public.guard_alert_threads()) t
      where t ->> 'alert_id' = a::text));
  reset role;

  -- ── V: versión del guarda, máximo 3 ──
  insert into public.alerts (company_id, site_id, guard_id, source, severity, title, kind)
  values (co, s1, g1, 'other', 'orange', 'Falta de prueba', 'otro') returning id into a;
  perform pg_temp.as_user(u_admin);
  perform public.case_close(a, 'fault', 'other', 'Falta de prueba');
  reset role;
  perform pg_temp.as_user(g1);
  perform public.fault_reply(a, 'Versión uno', 'a1a1a1a1-0000-0000-0000-000000000001');
  perform public.fault_reply(a, 'Versión uno', 'a1a1a1a1-0000-0000-0000-000000000001');  -- la cola repite: no cuenta
  perform public.fault_reply(a, 'Versión dos');
  perform public.fault_reply(a, 'Versión tres');
  r := pg_temp.t(r, 'V1 la cuarta versión se rechaza (máximo 3)',
    pg_temp.fails(format('select public.fault_reply(%L, %L)', a, 'Versión cuatro'), '22023'));
  r := pg_temp.t(r, 'V2 repetir un envío ya guardado no falla ni cuenta',
    not pg_temp.fails(format('select public.fault_reply(%L, %L, %L)', a, 'Versión uno', 'a1a1a1a1-0000-0000-0000-000000000001'), '22023'));
  reset role;
  select count(*) into n from public.alert_messages where alert_id = a and kind = 'fault_reply';
  r := pg_temp.t(r, 'V3 quedaron exactamente 3 versiones', n = 3);

  raise exception E'\nINFORME:%', r;
end $$;
