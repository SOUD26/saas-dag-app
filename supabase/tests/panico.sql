-- Pruebas del botón de pánico (como cada rol real), con datos propios creados aquí dentro.
-- Se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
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

do $$
declare
  co uuid := gen_random_uuid(); c_other uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_guard uuid; u_mon uuid; u_super uuid; u_admin_other uuid;
  s_mine uuid := gen_random_uuid(); s_other uuid := gen_random_uuid();
  r text := ''; n bigint; st text; ok boolean;
  e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (co, 'Empresa Panico'), (c_other, 'Empresa Panico Ajena');
  u_admin := pg_temp.mk('company_admin', co, 'Admin P');
  u_sup := pg_temp.mk('supervisor', co, 'Sup P');
  u_mon := pg_temp.mk('monitoreo', co, 'Moni P');
  u_guard := pg_temp.mk('guard', co, 'Guarda P', 'guardap');
  u_admin_other := pg_temp.mk('company_admin', c_other, 'Admin Ajeno');
  u_super := pg_temp.mk('super_admin', null, 'Super P');
  insert into public.sites (id, company_id, name, lat, lng) values (s_mine, co, 'Sitio panico', 14.6, -90.5), (s_other, c_other, 'Sitio ajeno panico', 14.6, -90.5);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s_mine, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s_mine, co);

  perform pg_temp.as_user(u_guard);
  perform public.trigger_panic(e1, s_mine, null, 14.6, -90.5, now());
  perform public.trigger_panic(e1, s_mine, null, 14.6, -90.5, now());
  select count(*) into n from public.panic_events where id = e1;
  r := r || 'P1 guarda dispara y el reenvío no duplica: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  -- PR 4 del plan (2026-12-21): el pánico del guarda ya no se rechaza por el sitio; nunca cae en el ajeno, va al suyo.
  perform public.trigger_panic(gen_random_uuid(), s_other, null, null, null, now());
  r := r || E'\nP2 sitio ajeno: el pánico no cae ahí, va al sitio del guarda: '
    || case when not exists (select 1 from public.panic_events where site_id = s_other)
             and (select count(*) from public.panic_events where site_id = s_mine and sender_id = u_guard) = 2 then 'ok' else 'FALLA' end;
  begin perform public.attend_panic(e1); r := r || E'\nP3 guarda no atiende: FALLA permitió';
  exception when others then r := r || E'\nP3 guarda no atiende: ok'; end;
  reset role;

  perform pg_temp.as_user(u_sup);
  select count(*) into n from public.panic_events where id = e1;
  r := r || E'\nP4 supervisor del sitio lo ve: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  reset role;
  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.panic_events where id = e1;
  r := r || E'\nP5 admin de la empresa lo ve: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  reset role;
  perform pg_temp.as_user(u_admin_other);
  select count(*) into n from public.panic_events where id = e1;
  r := r || E'\nP5b admin de otra empresa no lo ve: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  begin perform public.attend_panic(e1); r := r || E'\nP5c admin ajeno no atiende: FALLA permitió';
  exception when others then r := r || E'\nP5c admin ajeno no atiende: ok'; end;
  reset role;
  perform pg_temp.as_user(u_super);
  select count(*) into n from public.panic_events where id = e1;
  r := r || E'\nP6 super admin no lo ve: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  begin perform public.attend_panic(e1); r := r || E'\nP7 super admin no atiende: FALLA permitió';
  exception when others then r := r || E'\nP7 super admin no atiende: ok'; end;
  reset role;

  perform pg_temp.as_user(u_sup);
  ok := public.attend_panic(e1); r := r || E'\nP8 supervisor atiende primero: ' || case when ok then 'ok' else 'FALLA' end;
  reset role;
  perform pg_temp.as_user(u_admin);
  ok := public.attend_panic(e1); r := r || E'\nP9 admin segundo no gana: ' || case when not ok then 'ok' else 'FALLA' end;
  perform public.trigger_panic(e2, s_mine, null, null, null, now());
  select count(*) into n from public.panic_events where id in (e1, e2);
  r := r || E'\nP10 los dos pánicos quedan registrados (2): ' || case when n = 2 then 'ok' else 'FALLA ' || n end;
  -- Cada pánico crea su alerta; la del pánico ya atendido baja a amarilla y la nueva nace roja.
  select count(*) into n from public.alerts where company_id = co and source = 'panic' and source_id in (e1, e2);
  r := r || E'\nP11 cada pánico crea su propia alerta (2): ' || case when n = 2 then 'ok' else 'FALLA ' || n end;
  select severity into st from public.alerts where source = 'panic' and source_id = e1;
  r := r || E'\nP11b el pánico atendido sigue roja hasta la llegada: ' || case when st = 'red' then 'ok' else 'FALLA ' || coalesce(st, 'null') end;
  select severity into st from public.alerts where source = 'panic' and source_id = e2;
  r := r || E'\nP11c el pánico nuevo nace roja: ' || case when st = 'red' then 'ok' else 'FALLA ' || coalesce(st, 'null') end;
  reset role;
  perform pg_temp.as_user(u_mon);
  select count(*) into n from public.panic_events where id = e1;
  r := r || E'\nP12 monitoreo de la empresa lo ve: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
