-- Prueba: private.sees_site (una sola lectura) responde EXACTAMENTE lo mismo que la regla armada con las funciones
-- base (private.user_role, private.is_admin_of, private.user_client), para cada rol y cada sitio, incluidos los
-- casos raros: persona desactivada, empresa desactivada, cliente desactivado, guarda con asignación inactiva.
-- Si alguien cambia una de las funciones base sin cambiar sees_site (o al revés), esta prueba falla.
-- Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); co3 uuid := gen_random_uuid();
  cl uuid := gen_random_uuid(); cl2 uuid := gen_random_uuid(); cl3 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid(); s4 uuid := gen_random_uuid();
  ids uuid[] := array(select gen_random_uuid() from generate_series(1, 14));
  nom text[] := array['súper admin','admin A','admin B','admin de empresa apagada','supervisor del sitio 1','supervisor sin sitios',
                      'guarda asignado al sitio 1','guarda con asignación inactiva','cliente del sitio 1','cliente de cliente apagado',
                      'monitoreo','admin desactivado','supervisor desactivado','condómino'];
  r text := ''; bad text := ''; i int; st uuid; a boolean; b boolean; n int := 0; visto int := 0; esperado text; real text := '';
begin
  insert into public.companies (id, name, active) values (co, 'Permiso A', true), (co2, 'Permiso B', true), (co3, 'Permiso apagada', true);
  insert into public.clients (id, company_id, name, active) values (cl, co, 'Cliente 1', true), (cl2, co, 'Cliente apagado', true), (cl3, co3, 'Cliente 3', true);
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select x, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', x || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
    from unnest(ids) x;
  insert into public.profiles (id, company_id, client_id, role, full_name, email, username) values
    (ids[1],  null, null, 'super_admin',   'P1',  ids[1]  || '@prueba.invalid', null),
    (ids[2],  co,   null, 'company_admin', 'P2',  ids[2]  || '@prueba.invalid', null),
    (ids[3],  co2,  null, 'company_admin', 'P3',  ids[3]  || '@prueba.invalid', null),
    (ids[4],  co3,  null, 'company_admin', 'P4',  ids[4]  || '@prueba.invalid', null),
    (ids[5],  co,   null, 'supervisor',    'P5',  ids[5]  || '@prueba.invalid', null),
    (ids[6],  co,   null, 'supervisor',    'P6',  ids[6]  || '@prueba.invalid', null),
    (ids[7],  co,   null, 'guard',         'P7',  null, 'perm7' || substr(ids[7]::text, 1, 8)),
    (ids[8],  co,   null, 'guard',         'P8',  null, 'perm8' || substr(ids[8]::text, 1, 8)),
    (ids[9],  co,   cl,   'client',        'P9',  ids[9]  || '@prueba.invalid', null),
    (ids[10], co,   cl2,  'client',        'P10', ids[10] || '@prueba.invalid', null),
    (ids[11], co,   null, 'monitoreo',     'P11', ids[11] || '@prueba.invalid', null),
    (ids[12], co,   null, 'company_admin', 'P12', ids[12] || '@prueba.invalid', null),
    (ids[13], co,   null, 'supervisor',    'P13', ids[13] || '@prueba.invalid', null),
    (ids[14], co,   cl,   'resident',      'P14', ids[14] || '@prueba.invalid', null);
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s1, co,  cl,   'Sitio 1 (cliente 1)', 14.6, -90.5, 100),
    (s2, co,  cl2,  'Sitio 2 (cliente apagado)', 14.6, -90.5, 100),
    (s3, co2, null, 'Sitio 3 (empresa B)', 14.6, -90.5, 100),
    (s4, co3, cl3,  'Sitio 4 (empresa apagada)', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (ids[5], s1, co), (ids[13], s1, co);
  insert into public.guard_sites (guard_id, site_id, company_id, active) values (ids[7], s1, co, true), (ids[8], s1, co, false);
  -- los casos raros se apagan al final (los disparadores de alta piden todo activo)
  update public.clients set active = false where id = cl2;
  update public.companies set active = false where id = co3;
  update public.profiles set active = false where id in (ids[12], ids[13]);

  for i in 1..14 loop
    perform set_config('request.jwt.claims', json_build_object('sub', ids[i], 'role', 'authenticated')::text, true);
    foreach st in array array[s1, s2, s3, s4, gen_random_uuid()] loop
      a := private.sees_site(st);
      -- la regla, armada con las funciones base (así estaba escrita sees_site antes)
      b := exists (
        select 1 from public.sites s where s.id = st and (
          private.is_admin_of(s.company_id)
          or (private.user_role() = 'supervisor' and exists (
                select 1 from public.supervisor_sites ss where ss.site_id = s.id and ss.supervisor_id = ids[i]))
          or (private.user_role() = 'guard' and exists (
                select 1 from public.guard_sites gs where gs.site_id = s.id and gs.guard_id = ids[i] and gs.active))
          or (private.user_role() = 'client' and s.client_id is not null and s.client_id = private.user_client())));
      n := n + 1;
      if a then visto := visto + 1; end if;
      if a is distinct from b then bad := bad || ' ' || nom[i] || ' en ' || (select name from public.sites where id = st) || ' (nueva ' || a || ', base ' || b || ');'; end if;
      if st = s1 then real := real || case when a then '1' else '0' end; end if;
    end loop;
  end loop;
  r := r || ' | 1 la función responde igual que la regla base en ' || n || ' combinaciones de persona y sitio: ' ||
       case when bad = '' and n = 70 then 'ok' else 'FALLA' || bad end;

  -- 2 y además lo esperado, escrito a mano, para el sitio 1 (por si las dos estuvieran mal a la vez):
  --   súper sí, admin A sí, admin B no, admin de empresa apagada no, supervisor del sitio sí, supervisor sin sitios no,
  --   guarda asignado sí, guarda con asignación inactiva no, cliente del sitio sí, cliente de otro cliente no,
  --   monitoreo no, admin desactivado no, supervisor desactivado no, condómino no
  esperado := '11001010100000';
  r := r || ' | 2 quién ve el sitio 1, persona por persona (' || real || '): ' || case when real = esperado then 'ok' else 'FALLA esperado ' || esperado end;

  -- 3 el súper admin ve también el sitio de la empresa B y el de la empresa apagada; el admin A solo los suyos
  perform set_config('request.jwt.claims', json_build_object('sub', ids[1], 'role', 'authenticated')::text, true);
  a := private.sees_site(s3) and private.sees_site(s4);
  perform set_config('request.jwt.claims', json_build_object('sub', ids[2], 'role', 'authenticated')::text, true);
  b := private.sees_site(s2) and not private.sees_site(s3) and not private.sees_site(s4);
  r := r || ' | 3 súper admin ve todos los sitios y el admin solo los de su empresa: ' || case when a and b then 'ok' else 'FALLA' end;

  -- 4 sin sesión nadie ve nada
  perform set_config('request.jwt.claims', '{}', true);
  r := r || ' | 4 sin sesión no se ve ningún sitio: ' || case when not private.sees_site(s1) then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
