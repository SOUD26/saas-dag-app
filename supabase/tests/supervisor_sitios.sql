-- Prueba: asignar sitios a un supervisor y mensajes de números de emergencia. Datos propios; todo se deshace (INFORME). Esperado: todo "ok".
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

create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.mods(p_co uuid) returns void language sql as $f$
  insert into public.company_modules (company_id, module, enabled)
  select p_co, key, true from public.modules where not always_on on conflict (company_id, module) do update set enabled = true $f$;
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid; sup uuid; sup2 uuid; s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); other_site uuid := gen_random_uuid();
  n int; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Supervisor Sitios'), (co2, 'Empresa Ajena Sitios');
  perform pg_temp.mods(co);
  adm := pg_temp.mk('company_admin', co, 'Admin Sitios');
  sup := pg_temp.mk('supervisor', co, 'Supervisor Uno');
  sup2 := pg_temp.mk('supervisor', co, 'Supervisor Dos');
  insert into public.sites (id, company_id, name, lat, lng) values (s1, co, 'A sitio uno', 14.6, -90.5), (s2, co, 'B sitio dos', 14.7, -90.6), (other_site, co2, 'Sitio ajeno', 14.8, -90.7);

  perform pg_temp.as_user(adm);
  n := public.set_supervisor_sites(sup2, array[s1, s2]);
  r := pg_temp.t(r, 'admin asigna 2', n = 2);
  n := public.set_supervisor_sites(sup2, array[s1]);
  r := pg_temp.t(r, 'admin quita 1', n = 1);
  n := public.set_site_supervisors(s2, array[sup, sup2]);
  r := pg_temp.t(r, 'desde el sitio asigna 2', n = 2);
  r := pg_temp.t(r, 'lista del sitio (2)', (select count(*) from public.site_supervisors(s2)) = 2);
  begin
    perform public.set_supervisor_sites(sup2, array[other_site]);
    r := pg_temp.t(r, 'sitio de otra empresa rechazado', false);
  exception when others then r := pg_temp.t(r, 'sitio de otra empresa rechazado', true);
  end;
  begin
    perform public.save_site_emergency(s1, '[{"kind":"police","label":"PNC","phone":"7761-1234 / 7761-5678"}]'::jsonb);
    r := pg_temp.t(r, 'dos números en una fila rechazado', false);
  exception when others then r := pg_temp.t(r, 'dos números en una fila rechazado (' || sqlerrm || ')', sqlerrm like '%un solo número%');
  end;
  perform public.save_site_emergency(s1, '[{"kind":"police","label":"P","phone":"+502 7761-1234"},{"kind":"fire","label":"Bomberos","phone":"122"}]'::jsonb);
  r := pg_temp.t(r, 'número con +502 y nombre corto normalizados', exists (select 1 from public.site_emergency_numbers where site_id = s1 and active and label = 'Policía' and phone = '+50277611234'));
  reset role;
  perform pg_temp.as_user(sup);
  begin
    perform public.set_supervisor_sites(sup, array[s1, s2]);
    r := pg_temp.t(r, 'el supervisor no se asigna sitios', false);
  exception when others then r := pg_temp.t(r, 'el supervisor no se asigna sitios', true);
  end;
  reset role;
  raise exception E'\nINFORME:\n%', r;
end $$;
