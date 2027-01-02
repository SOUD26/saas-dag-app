-- Prueba: tiempos de alertas de presencia por sitio (límites, permisos, historial). Se corre DESPUÉS de aplicar 20261212140000. Todo se deshace (INFORME).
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
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  u_admin uuid; u_admin2 uuid; u_sup uuid; u_guard uuid; u_super uuid;
  rr record; n int; r text := '';

begin
  insert into public.companies (id, name) values (co, 'Empresa Tiempos'), (co2, 'Empresa Ajena Tiempos');
  u_admin := pg_temp.mk('company_admin', co, 'Admin T');
  u_admin2 := pg_temp.mk('company_admin', co2, 'Admin Ajeno T');
  u_sup := pg_temp.mk('supervisor', co, 'Supervisor T');
  u_guard := pg_temp.mk('guard', co, 'Guarda T', 'guardat');
  u_super := pg_temp.mk('super_admin', null, 'Super T');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio T', 14.6, -90.5), (s2, co, 'Sitio T2', 14.6, -90.5);

  r := pg_temp.t(r, 'T1 sin valor propio usa el por defecto (gps 30/600)',
       (select orange_s = 30 and red_s = 600 from private.presence_rule('gps', s)));

  perform pg_temp.as_user(u_admin);
  perform public.set_site_alert_timing(s, 'gps', 60, 900);
  select * into rr from public.site_alert_timings(s) where kind = 'gps';
  r := pg_temp.t(r, 'T2 el administrador cambia y se ve como propio', rr.orange_s = 60 and rr.red_s = 900 and rr.custom);
  select count(*) into n from public.site_alert_timings(s);
  r := pg_temp.t(r, 'T3 lista los 3 tipos', n = 3);
  reset role;
  r := pg_temp.t(r, 'T4 presence_rule usa el valor del sitio', (select orange_s = 60 and red_s = 900 from private.presence_rule('gps', s)));
  r := pg_temp.t(r, 'T5 otro sitio sigue con el por defecto', (select orange_s = 30 and red_s = 600 from private.presence_rule('gps', s2)));
  r := pg_temp.t(r, 'T6 queda en el historial', (select count(*) = 1 and bool_and(old_orange_s = 30 and new_orange_s = 60 and actor = u_admin)
       from public.site_presence_timing_log where site_id = s));
  r := pg_temp.t(r, 'T7 queda en audit_log', exists (select 1 from public.audit_log where company_id = co and action = 'site_alert_timing' and actor = u_admin));

  perform pg_temp.as_user(u_admin);
  begin perform public.set_site_alert_timing(s, 'gps', 5, 900); r := pg_temp.t(r, 'T8 naranja demasiado corto se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T8 naranja demasiado corto se rechaza', true); end;
  begin perform public.set_site_alert_timing(s, 'gps', 60, 8000); r := pg_temp.t(r, 'T9 rojo demasiado largo se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T9 rojo demasiado largo se rechaza', true); end;
  begin perform public.set_site_alert_timing(s, 'silent', 1800, 1900); r := pg_temp.t(r, 'T10 rojo menos de 5 min tras naranja se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T10 rojo menos de 5 min tras naranja se rechaza', true); end;
  begin perform public.set_site_alert_timing(s, 'pánico', 60, 900); r := pg_temp.t(r, 'T11 tipo desconocido (pánico) se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T11 tipo desconocido (pánico) se rechaza', true); end;
  begin perform public.set_site_alert_timing(s, 'gps', 60, null); r := pg_temp.t(r, 'T12 un solo tiempo se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T12 un solo tiempo se rechaza', true); end;
  reset role;
  r := pg_temp.t(r, 'T13 un valor rechazado no cambió nada', (select orange_s = 60 and red_s = 900 from private.presence_rule('gps', s)));

  foreach n in array array[1, 2, 3] loop
    perform pg_temp.as_user(case n when 1 then u_admin2 when 2 then u_sup else u_guard end);
    begin
      perform public.set_site_alert_timing(s, 'gps', 120, 900);
      r := pg_temp.t(r, 'T14.' || n || ' ajeno/supervisor/guarda no pueden cambiar', false);
    exception when sqlstate '42501' then r := pg_temp.t(r, 'T14.' || n || ' ajeno/supervisor/guarda no pueden cambiar', true); end;
    begin
      perform * from public.site_alert_timings(s);
      r := pg_temp.t(r, 'T15.' || n || ' ajeno/supervisor/guarda no pueden ver', false);
    exception when sqlstate '42501' then r := pg_temp.t(r, 'T15.' || n || ' ajeno/supervisor/guarda no pueden ver', true); end;
    reset role;
  end loop;

  perform pg_temp.as_user(u_super);
  perform public.set_site_alert_timing(s, 'gps', null, null);
  select count(*) into n from public.site_alert_timing_history(s);
  reset role;
  r := pg_temp.t(r, 'T16 el súper admin vuelve al por defecto y el historial conserva ambos cambios', n = 2
       and (select orange_s = 30 from private.presence_rule('gps', s)));
  perform pg_temp.as_user(u_admin);
  perform public.set_site_alert_timing(s, 'gps', 3600, 7200);
  r := pg_temp.t(r, 'T16b tolerancia larga (60 min) permitida', (select orange_s = 3600 and red_s = 7200 from public.site_alert_timings(s) where kind = 'gps'));
  reset role;
  perform pg_temp.as_user(u_admin);
  begin perform public.set_site_alert_timing(s, 'silent', null, null, false, null); r := pg_temp.t(r, 'T17 apagar sin motivo se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T17 apagar sin motivo se rechaza', true); end;
  perform public.set_site_alert_timing(s, 'silent', null, null, false, 'Túnel sin señal');
  select * into rr from public.site_alert_timings(s) where kind = 'silent';
  r := pg_temp.t(r, 'T18 apagada con motivo y se ve apagada', rr.enabled = false and rr.note = 'Túnel sin señal');
  reset role;
  r := pg_temp.t(r, 'T19 solo ese sitio queda apagado',
       (select not enabled from private.presence_rule('silent', s)) and (select enabled from private.presence_rule('silent', s2)));
  r := pg_temp.t(r, 'T20 queda en el historial con motivo', exists (select 1 from public.site_presence_timing_log
       where site_id = s and kind = 'silent' and old_enabled and not new_enabled and note = 'Túnel sin señal'));
  perform pg_temp.as_user(u_admin2);
  begin perform public.set_site_alert_timing(s, 'silent', null, null, false, 'intento ajeno'); r := pg_temp.t(r, 'T21 un ajeno no puede apagar', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'T21 un ajeno no puede apagar', true); end;
  perform pg_temp.as_user(u_sup);
  begin perform public.set_site_alert_timing(s, 'silent', null, null, false, 'intento supervisor'); r := pg_temp.t(r, 'T21b un supervisor no puede apagar', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'T21b un supervisor no puede apagar', true); end;
  reset role;
  -- Apagada de verdad: una alerta abierta se cierra y no se abre otra; el pánico no se toca.
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s, co);
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s, u_guard, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'prueba apagada', 'sin_senales');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng)
  values (u_guard, co, s, now(), now() - interval '20 minutes', 14.6, -90.5);
  perform private.presence_check(u_guard);
  r := pg_temp.t(r, 'T23 alerta apagada: la abierta se cierra con nota y no se abre otra',
       (select count(*) = 1 and bool_and(reviewed_at is not null and review_note like '%apagada para este sitio%')
          from public.alerts where site_id = s and source = 'presence' and title = 'Sin señales del guarda'));
  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.site_alerts_off(s);
  r := pg_temp.t(r, 'T23b el administrador ve qué alertas están apagadas', n = 1);
  perform pg_temp.as_user(u_guard);
  begin perform * from public.site_alerts_off(s); r := pg_temp.t(r, 'T23c el guarda no lo pide', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'T23c el guarda no lo pide', true); end;
  perform pg_temp.as_user(u_admin);
  perform public.set_site_alert_timing(s, 'silent', null, null);
  reset role;
  r := pg_temp.t(r, 'T22 volver al normal la enciende', (select enabled and orange_s = 360 from private.presence_rule('silent', s)));
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
