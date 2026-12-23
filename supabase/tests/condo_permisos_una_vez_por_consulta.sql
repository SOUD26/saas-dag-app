-- Prueba (Condominios): los permisos de lectura que se preguntan una vez por consulta
-- (migración 20261223051900_condo_permisos_una_vez_por_consulta) dejan ver EXACTAMENTE lo mismo que la regla
-- anterior, que preguntaba fila por fila.
--
--   1  Cada una de las 7 políticas contra su texto anterior, persona por persona y fila por fila, sobre las tablas
--      de verdad (casas, áreas, miembros, avisos, pases y permisos de obra de 7 sitios).
--   2  private.condo_my_managed_sites() contra su dueña private.manages_residents, y private.condo_my_units()
--      contra private.is_unit_member, con todos los sitios y casas. Si alguien cambia una y no la otra, falla.
--   3  Lo esperado escrito a mano (por si la regla vieja y la nueva estuvieran mal a la vez), leído con el
--      permiso real (rol authenticated, con todas las políticas de la tabla juntas).
--   4  Que no vuelva: esas políticas ya no llaman manages_residents, is_unit_member ni is_admin_of por fila.
-- Personas: 1 súper admin, 2 admin A, 3 admin B, 4 admin de empresa apagada, 5 supervisor del sitio 1,
-- 6 guarda del sitio 1, 7 guarda con asignación inactiva, 8 cliente del sitio 1, 9 cliente de un cliente apagado,
-- 10 cliente de la empresa B, 11 condómino de la casa 1, 12 condómino dado de baja en la casa 1 y activo en la 2,
-- 13 condómino desactivado (casa 1), 14 condómino de la empresa B, 15 admin desactivado, 16 monitoreo,
-- 17 condómino con dos casas activas (1 y 2), 18 condómino de la empresa apagada (casa 6), 19 sin sesión.
-- Casos límite (revisión del PR 211): el cliente 1 tiene dos sitios (1 y 6); el sitio 7 es de la empresa B pero
-- lleva el cliente de la A (la barrera entre empresas: el cliente 8 NO lo administra).
-- Se deshace sola (INFORME). Esperado: todo "ok". Las partes 2 y 4 FALLAN con la base de antes de la migración.
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); co3 uuid := gen_random_uuid();
  cl uuid := gen_random_uuid(); cl2 uuid := gen_random_uuid(); cl3 uuid := gen_random_uuid(); cl4 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid();
  s4 uuid := gen_random_uuid(); s5 uuid := gen_random_uuid(); s6 uuid := gen_random_uuid(); s7 uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a1b uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); a3 uuid := gen_random_uuid();
  u1 uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); u3 uuid := gen_random_uuid();
  u4 uuid := gen_random_uuid(); u5 uuid := gen_random_uuid(); u6 uuid := gen_random_uuid();
  u7 uuid := gen_random_uuid(); u8 uuid := gen_random_uuid(); todos uuid[];
  n_todos uuid := gen_random_uuid(); n_casa1 uuid := gen_random_uuid(); n_area1 uuid := gen_random_uuid();
  n_area2 uuid := gen_random_uuid(); n_b uuid := gen_random_uuid(); n_s2 uuid := gen_random_uuid();
  ids uuid[] := array(select gen_random_uuid() from generate_series(1, 18));
  r text := ''; bad text := ''; p record; i int; va uuid[]; vb uuid[]; real text; n int;
  comparadas int := 0; vistas int := 0; claims text; esperado text;
begin
  insert into public.companies (id, name, active) values (co, 'Condo A', true), (co2, 'Condo B', true), (co3, 'Condo apagada', true);
  insert into public.clients (id, company_id, name, active) values (cl, co, 'Residencial 1', true), (cl2, co, 'Residencial apagado', true), (cl3, co2, 'Residencial B', true), (cl4, co3, 'Residencial de la apagada', true);
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
    from unnest(ids) u;
  insert into public.profiles (id, company_id, client_id, role, full_name, email, username) values
    (ids[1],  null, null, 'super_admin',   'C1',  ids[1]  || '@prueba.invalid', null),
    (ids[2],  co,   null, 'company_admin', 'C2',  ids[2]  || '@prueba.invalid', null),
    (ids[3],  co2,  null, 'company_admin', 'C3',  ids[3]  || '@prueba.invalid', null),
    (ids[4],  co3,  null, 'company_admin', 'C4',  ids[4]  || '@prueba.invalid', null),
    (ids[5],  co,   null, 'supervisor',    'C5',  ids[5]  || '@prueba.invalid', null),
    (ids[6],  co,   null, 'guard',         'C6',  null, 'cpu6' || substr(ids[6]::text, 1, 8)),
    (ids[7],  co,   null, 'guard',         'C7',  null, 'cpu7' || substr(ids[7]::text, 1, 8)),
    (ids[8],  co,   cl,   'client',        'C8',  ids[8]  || '@prueba.invalid', null),
    (ids[9],  co,   cl2,  'client',        'C9',  ids[9]  || '@prueba.invalid', null),
    (ids[10], co2,  cl3,  'client',        'C10', ids[10] || '@prueba.invalid', null),
    (ids[11], co,   cl,   'resident',      'C11', ids[11] || '@prueba.invalid', null),
    (ids[12], co,   cl,   'resident',      'C12', ids[12] || '@prueba.invalid', null),
    (ids[13], co,   cl,   'resident',      'C13', ids[13] || '@prueba.invalid', null),
    (ids[14], co2,  cl3,  'resident',      'C14', ids[14] || '@prueba.invalid', null),
    (ids[15], co,   null, 'company_admin', 'C15', ids[15] || '@prueba.invalid', null),
    (ids[16], co,   null, 'monitoreo',     'C16', ids[16] || '@prueba.invalid', null),
    (ids[17], co,   cl,   'resident',      'C17', ids[17] || '@prueba.invalid', null),
    (ids[18], co3,  cl4,  'resident',      'C18', ids[18] || '@prueba.invalid', null);
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s1, co,  cl,   'Condo sitio 1', 14.6, -90.5, 100),
    (s2, co,  cl2,  'Condo sitio 2 (cliente apagado)', 14.6, -90.5, 100),
    (s3, co2, cl3,  'Condo sitio 3 (empresa B)', 14.6, -90.5, 100),
    (s4, co,  null, 'Condo sitio 4 (sin cliente)', 14.6, -90.5, 100),
    (s5, co3, cl4,  'Condo sitio 5 (empresa apagada)', 14.6, -90.5, 100),
    (s6, co,  cl,   'Condo sitio 6 (segundo del cliente 1)', 14.6, -90.5, 100),
    (s7, co2, cl,   'Condo sitio 7 (empresa B, cliente de la A)', 14.6, -90.5, 100);
  todos := array[s1, s2, s3, s4, s5, s6, s7];
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (ids[5], s1, co);
  insert into public.guard_sites (guard_id, site_id, company_id, active) values (ids[6], s1, co, true), (ids[7], s1, co, false);
  insert into public.site_areas (id, company_id, site_id, parent_id, name) values
    (a1, co, s1, null, 'Fase 1'), (a1b, co, s1, a1, 'Manzana A'), (a2, co, s1, null, 'Fase 2'), (a3, co2, s3, null, 'Fase B');
  insert into public.site_units (id, company_id, site_id, area_id, label) values
    (u1, co, s1, a1b, 'Casa 1'), (u2, co, s1, a2, 'Casa 2'), (u3, co, s2, null, 'Casa 3'),
    (u4, co2, s3, a3, 'Casa 4'), (u5, co, s4, null, 'Casa 5'), (u6, co3, s5, null, 'Casa 6'),
    (u7, co, s6, null, 'Casa 7'), (u8, co2, s7, null, 'Casa 8');
  insert into public.unit_members (company_id, site_id, unit_id, profile_id, full_name, active) values
    (co, s1, u1, ids[11], 'Miembro 11', true), (co, s1, u1, ids[12], 'Miembro 12', true), (co, s1, u2, ids[12], 'Miembro 12', true),
    (co, s1, u1, ids[13], 'Miembro 13', true), (co2, s3, u4, ids[14], 'Miembro 14', true),
    (co, s1, u2, null, 'Sin cuenta', true),
    (co, s1, u1, ids[17], 'Miembro 17', true), (co, s1, u2, ids[17], 'Miembro 17', true),
    (co3, s5, u6, ids[18], 'Miembro 18', true);
  insert into public.site_notices (id, company_id, site_id, title, audience, area_ids, unit_ids) values
    (n_todos, co, s1, 'Para todos', 'all', '{}', '{}'),
    (n_casa1, co, s1, 'Solo casa 1', 'units', '{}', array[u1]),
    (n_area1, co, s1, 'Fase 1 (y sus manzanas)', 'areas', array[a1], '{}'),
    (n_area2, co, s1, 'Fase 2', 'areas', array[a2], '{}'),
    (n_b, co2, s3, 'Empresa B', 'all', '{}', '{}'),
    (n_s2, co, s2, 'Sitio 2', 'all', '{}', '{}');
  insert into public.visit_passes (company_id, site_id, unit_id, kind, person_name, valid_from, valid_to)
  select u.company_id, u.site_id, u.id, 'visit', 'Visita de ' || u.label, current_date, current_date
    from public.site_units u where u.id in (u1, u2, u3, u4, u5, u6, u7, u8);
  insert into public.works_permits (company_id, site_id, unit_id, description, starts_on, ends_on)
  select u.company_id, u.site_id, u.id, 'Obra de ' || u.label, current_date, current_date
    from public.site_units u where u.id in (u1, u2, u3, u4, u5, u6, u7, u8);
  -- los casos raros se apagan al final (los disparadores de alta piden todo activo)
  update public.unit_members set active = false, deactivated_at = now() where unit_id = u1 and profile_id = ids[12];
  update public.clients set active = false where id = cl2;
  update public.companies set active = false where id = co3;
  update public.profiles set active = false where id in (ids[13], ids[15]);

  -- 1 cada política contra su texto anterior
  create temp table antes (tabla text, politica text, regla text) on commit drop;
  insert into antes values
    ('site_areas', 'site_areas_read', $r$(private.manages_residents(site_id) OR (EXISTS ( SELECT 1 FROM public.supervisor_sites ss WHERE ((ss.site_id = site_areas.site_id) AND (ss.supervisor_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1 FROM public.guard_sites gs WHERE ((gs.site_id = site_areas.site_id) AND (gs.guard_id = ( SELECT auth.uid() AS uid)) AND gs.active))))$r$),
    ('site_notices', 'site_notices_read', $r$(private.manages_residents(site_id) OR (EXISTS ( SELECT 1 FROM (public.unit_members m JOIN public.profiles p ON (((p.id = m.profile_id) AND p.active))) WHERE ((m.site_id = site_notices.site_id) AND (m.profile_id = ( SELECT auth.uid() AS uid)) AND m.active AND private.notice_targets_unit(site_notices.*, m.unit_id)))))$r$),
    ('site_units', 'site_units_read', $r$(COALESCE(private.is_admin_of(company_id), false) OR (EXISTS ( SELECT 1 FROM public.supervisor_sites ss WHERE ((ss.site_id = site_units.site_id) AND (ss.supervisor_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1 FROM public.guard_sites gs WHERE ((gs.site_id = site_units.site_id) AND (gs.guard_id = ( SELECT auth.uid() AS uid)) AND gs.active))))$r$),
    ('site_units', 'site_units_read_residents', $r$(private.manages_residents(site_id) OR private.is_unit_member(id))$r$),
    ('unit_members', 'unit_members_read', $r$(private.manages_residents(site_id) OR private.is_unit_member(unit_id))$r$),
    ('visit_passes', 'visit_passes_read', $r$(private.manages_residents(site_id) OR private.is_unit_member(unit_id))$r$),
    ('works_permits', 'works_permits_read', $r$(private.manages_residents(site_id) OR private.is_unit_member(unit_id))$r$);

  for p in select a.tabla, a.politica, a.regla, pg_get_expr(pol.polqual, pol.polrelid) as nueva
             from antes a left join pg_policy pol on pol.polrelid = ('public.' || a.tabla)::regclass and pol.polname = a.politica
            order by 1, 2 loop
    if p.nueva is null then bad := bad || format(' [%s: la política ya no existe]', p.politica); continue; end if;
    for i in 1..19 loop
      claims := case when i = 19 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end;
      perform set_config('request.jwt.claims', claims, true);
      execute format('select coalesce(array_agg(id order by id), ''{}'') from public.%I where site_id = any ($1) and (%s)', p.tabla, p.regla)
        into va using todos;
      execute format('select coalesce(array_agg(id order by id), ''{}'') from public.%I where site_id = any ($1) and (%s)', p.tabla, p.nueva)
        into vb using todos;
      comparadas := comparadas + 1; vistas := vistas + cardinality(va);
      if va is distinct from vb then
        bad := bad || format(' [%s, persona %s: antes veía %s filas y ahora %s]', p.politica, i, cardinality(va), cardinality(vb));
      end if;
    end loop;
  end loop;
  r := r || format('1 las 7 políticas dejan ver lo mismo que su regla anterior (%s comparaciones de persona y política, %s filas vistas): ', comparadas, vistas)
         || case when bad = '' and comparadas = 133 and vistas > 100 then 'ok' else 'FALLA' || bad end;

  -- 2 las listas de una vez contra sus dueñas
  bad := '';
  if to_regprocedure('private.condo_my_managed_sites()') is null or to_regprocedure('private.condo_my_units()') is null then
    bad := ' no existen private.condo_my_managed_sites() o private.condo_my_units()';
  else
    for i in 1..19 loop
      claims := case when i = 19 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end;
      perform set_config('request.jwt.claims', claims, true);
      execute 'select coalesce(array_agg(x order by x), ''{}'') from unnest(private.condo_my_managed_sites()) x' into va;
      select coalesce(array_agg(s.id order by s.id), '{}') into vb from public.sites s where private.manages_residents(s.id);
      if va is distinct from vb then bad := bad || format(' [sitios, persona %s: lista %s, dueña %s]', i, cardinality(va), cardinality(vb)); end if;
      execute 'select coalesce(array_agg(x order by x), ''{}'') from (select distinct unnest(private.condo_my_units()) x) d' into va;
      select coalesce(array_agg(u.id order by u.id), '{}') into vb from public.site_units u where private.is_unit_member(u.id);
      if va is distinct from vb then bad := bad || format(' [casas, persona %s: lista %s, dueña %s]', i, cardinality(va), cardinality(vb)); end if;
    end loop;
  end if;
  r := r || ' | 2 condo_my_managed_sites = manages_residents y condo_my_units = is_unit_member, para las 19 personas: '
         || case when bad = '' then 'ok' else 'FALLA' || bad end;

  -- 3 lo esperado, escrito a mano y leído con el permiso real (rol authenticated)
  --   entre llaves van las personas que deben ver al menos una fila; cada cifra del informe es una persona, en orden
  for p in select * from (values
      ('3a quién ve la casa 1',                 'site_units',   format('id = %L', u1),      '{1,2,5,6,8,11,17}'),
      ('3b quién ve los miembros de la casa 1', 'unit_members', format('unit_id = %L', u1), '{1,2,8,11,17}'),
      ('3c quién ve el pase de la casa 2',      'visit_passes', format('unit_id = %L', u2), '{1,2,8,12,17}'),
      ('3d quién ve el permiso de obra de la casa 4 (empresa B)', 'works_permits', format('unit_id = %L', u4), '{1,3,10,14}'),
      ('3e quién ve el aviso "solo casa 1"',    'site_notices', format('id = %L', n_casa1), '{1,2,8,11,17}'),
      ('3f quién ve el aviso de la Fase 1',     'site_notices', format('id = %L', n_area1), '{1,2,8,11,17}'),
      ('3g quién ve el aviso de la Fase 2',     'site_notices', format('id = %L', n_area2), '{1,2,8,12,17}'),
      ('3h quién ve el aviso para todos',       'site_notices', format('id = %L', n_todos), '{1,2,8,11,12,17}'),
      ('3i quién ve las áreas del sitio 1',     'site_areas',   format('site_id = %L', s1), '{1,2,5,6,8}'),
      ('3j quién ve la casa 3 (cliente apagado)', 'site_units', format('id = %L', u3),      '{1,2}'),
      ('3k quién ve la casa 6 (empresa apagada: su condómino la sigue viendo, como antes)', 'site_units', format('id = %L', u6), '{1,18}'),
      ('3l quién ve la casa 7 (segundo sitio del cliente 1)', 'site_units', format('id = %L', u7), '{1,2,8}'),
      ('3m quién ve el pase de la casa 7',      'visit_passes', format('unit_id = %L', u7), '{1,2,8}'),
      ('3n quién ve la casa 8 (empresa B con cliente de la A: el cliente 8 no)', 'site_units', format('id = %L', u8), '{1,3}'),
      ('3o quién ve los miembros de la casa 2 (el 17 tiene dos casas)', 'unit_members', format('unit_id = %L', u2), '{1,2,8,12,17}')
    ) as t(titulo, tabla, filtro, quienes) loop
    real := ''; esperado := '';
    for i in 1..19 loop
      claims := case when i = 19 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end;
      perform set_config('request.jwt.claims', claims, true);
      set local role authenticated;
      execute format('select count(*) from public.%I where %s', p.tabla, p.filtro) into n;
      reset role;
      real := real || case when n > 0 then '1' else '0' end;
      esperado := esperado || case when i = any (p.quienes::int[]) then '1' else '0' end;
    end loop;
    r := r || format(' | %s (%s): ', p.titulo, real) || case when real = esperado then 'ok' else 'FALLA esperado ' || esperado end;
  end loop;

  -- 4 que no vuelva
  select count(*) into n from pg_policy pol join antes a on pol.polrelid = ('public.' || a.tabla)::regclass and pol.polname = a.politica
   where pg_get_expr(pol.polqual, pol.polrelid) ~ 'private\.(manages_residents|is_unit_member|is_admin_of)\(';
  r := r || ' | 4 ninguna de las 7 políticas pregunta manages_residents, is_unit_member o is_admin_of fila por fila: '
         || case when n = 0 then 'ok' else 'FALLA ' || n || ' políticas' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
