-- Quién ve la foto de perfil de una persona (dueña: private.can_view_person). Casos C1 a C9 y C15 de
-- docs/disenos/foto-del-guarda-para-monitoreo.md. Cada uno se mira como lo hace el teléfono: el archivo, por la política de los
-- archivos, y su ruta, por person_photos. Datos propios; termina en error con el INFORME y todo se deshace. Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_client uuid default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username, client_id, avatar_path)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(u::text, 8) end, p_client, u || '/foto.jpg');
  insert into storage.objects (bucket_id, name) values ('avatars', u || '/foto.jpg');
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

-- Qué ve [quien] de [persona]: "archivo+ruta", "archivo", "ruta" o "nada".
create function pg_temp.ve(quien uuid, persona uuid) returns text language plpgsql as $f$
declare a boolean; b boolean;
begin
  perform pg_temp.as_user(quien);
  select exists (select 1 from storage.objects o where o.bucket_id = 'avatars' and o.name = persona || '/foto.jpg') into a;
  select exists (select 1 from public.person_photos(array[persona]) f where f.id = persona and f.avatar_path = persona || '/foto.jpg') into b;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return case when a and b then 'archivo+ruta' when a then 'archivo' when b then 'ruta' else 'nada' end;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  adm uuid; sup uuid; sup2 uuid; g uuid; g2 uuid; gx uuid; mon uuid; mon2 uuid; cli uuid; res uuid; sa uuid;
  b_mon uuid; b_g uuid; cob uuid;
  r text := ''; v text; n int; ok boolean;
begin
  insert into public.companies (id, name) values (co, 'Fotos A'), (co2, 'Fotos B');
  insert into public.company_modules (company_id, module, enabled)
    select c, m.key, true from unnest(array[co, co2]) c, public.modules m where not m.always_on
    on conflict (company_id, module) do update set enabled = true;
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente Fotos');
  insert into public.sites (id, company_id, name, lat, lng) values (s1, co, 'Sitio uno', 14.6, -90.5), (s2, co, 'Sitio dos', 14.7, -90.6);
  sa := pg_temp.mk('super_admin', null, 'Super'); adm := pg_temp.mk('company_admin', co, 'Admin');
  sup := pg_temp.mk('supervisor', co, 'Supervisor uno'); sup2 := pg_temp.mk('supervisor', co, 'Supervisor dos');
  g := pg_temp.mk('guard', co, 'Guarda uno'); g2 := pg_temp.mk('guard', co, 'Guarda dos'); gx := pg_temp.mk('guard', co, 'Guarda inactivo');
  mon := pg_temp.mk('monitoreo', co, 'Operador uno'); mon2 := pg_temp.mk('monitoreo', co, 'Operador dos');
  cli := pg_temp.mk('client', co, 'Cliente', cl); res := pg_temp.mk('resident', co, 'Condomino', cl);
  b_mon := pg_temp.mk('monitoreo', co2, 'Operador B'); b_g := pg_temp.mk('guard', co2, 'Guarda B');
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s1, co), (g2, s1, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s1, co), (sup2, s2, co);
  update public.profiles set active = false where id = gx;

  r := pg_temp.t(r, 'C1 el operador ve la foto de un guarda de su empresa', pg_temp.ve(mon, g) = 'archivo+ruta');
  r := pg_temp.t(r, 'C2 el operador de otra empresa no la ve', pg_temp.ve(b_mon, g) = 'nada');
  r := pg_temp.t(r, 'C2 y al revés tampoco', pg_temp.ve(mon, b_g) = 'nada');
  r := pg_temp.t(r, 'C2 cada operador sí ve a los suyos', pg_temp.ve(b_mon, b_g) = 'archivo+ruta');
  r := pg_temp.t(r, 'C3 no ve la de un supervisor, un administrador ni otro operador',
    (pg_temp.ve(mon, sup), pg_temp.ve(mon, adm), pg_temp.ve(mon, mon2)) = ('nada', 'nada', 'nada'));
  r := pg_temp.t(r, 'C3 la suya sí', pg_temp.ve(mon, mon) = 'archivo+ruta');
  r := pg_temp.t(r, 'C4 no ve la de un guarda desactivado', pg_temp.ve(mon, gx) = 'nada');

  update public.profiles set active = false where id = mon2;
  r := pg_temp.t(r, 'C5 un operador desactivado no ve ninguna', pg_temp.ve(mon2, g) = 'nada');
  perform pg_temp.as_user(sa); -- solo el súper admin cambia el estado de una empresa
  update public.companies set active = false where id = co2;
  reset role;
  r := pg_temp.t(r, 'C5 con la empresa desactivada tampoco', pg_temp.ve(b_mon, b_g) = 'nada');
  perform pg_temp.as_user(sa);
  update public.companies set active = true where id = co2;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);

  r := pg_temp.t(r, 'C6 supervisor de otro sitio, antes de cubrir: no', pg_temp.ve(sup2, g) = 'nada');
  insert into public.monitor_covers (company_id, user_id, granted_by, expires_at) values (co, sup2, mon, now() + interval '1 hour') returning id into cob;
  r := pg_temp.t(r, 'C6 mientras cubre monitoreo: sí', pg_temp.ve(sup2, g) = 'archivo+ruta');
  r := pg_temp.t(r, 'C6 mientras cubre no ve a los de otra empresa ni a los desactivados',
    (pg_temp.ve(sup2, b_g), pg_temp.ve(sup2, gx)) = ('nada', 'nada'));

  update public.company_modules set enabled = false where company_id = co and module = 'monitoreo';
  r := pg_temp.t(r, 'C15 con el módulo apagado el operador no la ve', pg_temp.ve(mon, g) = 'nada');
  r := pg_temp.t(r, 'C15 ni el supervisor con su cobertura todavía abierta', pg_temp.ve(sup2, g) = 'nada');
  r := pg_temp.t(r, 'C15 al supervisor del sitio y al administrador no les cambia nada',
    (pg_temp.ve(sup, g), pg_temp.ve(adm, g)) = ('archivo+ruta', 'archivo+ruta'));
  update public.company_modules set enabled = true where company_id = co and module = 'monitoreo';
  r := pg_temp.t(r, 'C15 al encenderlo vuelven a verla', (pg_temp.ve(mon, g), pg_temp.ve(sup2, g)) = ('archivo+ruta', 'archivo+ruta'));

  update public.monitor_covers set expires_at = now() - interval '1 second' where id = cob;
  r := pg_temp.t(r, 'C6 al vencer la cobertura: no', pg_temp.ve(sup2, g) = 'nada');
  update public.monitor_covers set expires_at = now() + interval '1 hour', ended_at = now() where id = cob;
  r := pg_temp.t(r, 'C6 al terminarla: no', pg_temp.ve(sup2, g) = 'nada');

  r := pg_temp.t(r, 'C7 siguen igual los que ya podían: administrador, súper admin, su supervisor y su compañero',
    (pg_temp.ve(adm, g), pg_temp.ve(sa, g), pg_temp.ve(sup, g), pg_temp.ve(g2, g)) = ('archivo+ruta', 'archivo+ruta', 'archivo+ruta', 'archivo+ruta'));
  r := pg_temp.t(r, 'C7 el administrador ve también al desactivado, y el guarda a su supervisor',
    (pg_temp.ve(adm, gx), pg_temp.ve(g, sup)) = ('archivo+ruta', 'archivo+ruta'));
  r := pg_temp.t(r, 'C7 cliente y condómino no', (pg_temp.ve(cli, g), pg_temp.ve(res, g)) = ('nada', 'nada'));

  perform pg_temp.as_user(mon);
  begin
    insert into storage.objects (bucket_id, name) values ('avatars', g || '/otra.jpg');
    ok := false;
  exception when insufficient_privilege then ok := true; end;
  r := pg_temp.t(r, 'C8 el operador no sube fotos', ok);
  update storage.objects set name = g || '/cambiada.jpg' where bucket_id = 'avatars' and name = g || '/foto.jpg';
  get diagnostics n = row_count;
  r := pg_temp.t(r, 'C8 ni las cambia', n = 0);
  begin
    delete from storage.objects where bucket_id = 'avatars' and name = g || '/foto.jpg';
    get diagnostics n = row_count;
  exception when others then n := 0; end; -- Supabase también prohíbe borrar archivos por SQL: igual no se borró
  reset role;
  r := pg_temp.t(r, 'C8 ni las borra', n = 0 and exists (select 1 from storage.objects where bucket_id = 'avatars' and name = g || '/foto.jpg'));
  perform pg_temp.as_user(mon);
  select count(*) into n from public.profiles where id = g;
  r := pg_temp.t(r, 'C8 ni lee su ficha', n = 0);
  reset role;

  r := pg_temp.t(r, 'C9 sin sesión no se puede llamar', not has_function_privilege('anon', 'public.person_photos(uuid[])', 'execute'));
  update public.profiles set avatar_path = null where id = g2;
  perform pg_temp.as_user(mon);
  select string_agg(case f.id when g then 'g:' || coalesce(f.avatar_path, 'vacía') when g2 then 'g2:' || coalesce(f.avatar_path, 'vacía') else 'otro' end, ' ' order by f.id = g2)
    into v from public.person_photos(array[g, g2, gx, sup, b_g, gen_random_uuid()]) f;
  r := pg_temp.t(r, 'C9 quien no tiene foto sale vacío, y de quien no se puede ver no sale nada', v = 'g:' || g || '/foto.jpg g2:vacía');
  begin
    perform public.person_photos(array(select gen_random_uuid() from generate_series(1, 201)));
    ok := false;
  exception when invalid_parameter_value then ok := sqlerrm like 'Son demasiadas personas%'; end;
  r := pg_temp.t(r, 'C9 con más de 200 se niega y lo dice', ok);
  select count(*) into n from public.person_photos(array(select g from generate_series(1, 200)));
  r := pg_temp.t(r, 'C9 con 200 contesta', n = 1);
  select count(*) into n from public.person_photos(null);
  r := pg_temp.t(r, 'C9 sin nadie, nada', n = 0);
  reset role;

  raise exception E'\nINFORME:%', r;
end $$;
