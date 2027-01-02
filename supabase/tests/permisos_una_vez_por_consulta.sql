-- Prueba: los permisos de lectura que se preguntan una vez por consulta (migración 20261223041300) dejan ver
-- EXACTAMENTE lo mismo que la regla anterior, que preguntaba fila por fila.
--
--   1  Cada política nueva contra su texto anterior (el de las funciones dueñas: is_admin_of, sees_site,
--      supervises_guard, user_role...), persona por persona y fila por fila. Las filas son todas las combinaciones de
--      empresa, sitio y persona (también vacías, de otra empresa y de una empresa apagada) en una copia sin datos de
--      cada tabla. Los sitios 4 y "ninguno" y el resto de personas se comparan en la parte 2.
--   2  private.my_sites() contra su dueña private.sees_site, y private.my_supervised_guards() contra
--      private.supervises_guard. Si alguien cambia una y no la otra, falla.
--   3  Lo esperado escrito a mano (por si la regla vieja y la nueva estuvieran mal a la vez).
--   4  Que no vuelva: ninguna política de lectura de public llama una función de permiso por cada fila, salvo las de
--      la lista EXCEPCIONES (el aviso dirigido de Condominios y las fichas de personal). La lista solo se achica; una tabla nueva que la
--      necesite se escribe ahí, a la vista del revisor. Esta parte FALLA con la base de antes de la migración.
-- Personas: súper admin, admin A, admin B, admin de empresa apagada, supervisor del sitio 1, supervisor sin sitios,
-- guarda del sitio 1, guarda con asignación inactiva, cliente del sitio 1, cliente de un cliente apagado, monitoreo,
-- admin desactivado, supervisor desactivado, condómino, supervisor que cubre monitoreo, y nadie (sin sesión).
-- Se deshace sola (INFORME). Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); co3 uuid := gen_random_uuid();
  cl uuid := gen_random_uuid(); cl2 uuid := gen_random_uuid(); cl3 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid(); s4 uuid := gen_random_uuid();
  otro uuid := gen_random_uuid();
  ids uuid[] := array(select gen_random_uuid() from generate_series(1, 15));
  nom text[] := array['súper admin','admin A','admin B','admin de empresa apagada','supervisor del sitio 1','supervisor sin sitios',
                      'guarda del sitio 1','guarda con asignación inactiva','cliente del sitio 1','cliente de cliente apagado',
                      'monitoreo','admin desactivado','supervisor desactivado','condómino','supervisor que cubre monitoreo','sin sesión'];
  empresas uuid[]; sitios uuid[]; gente uuid[];
  r text := ''; bad text := ''; p record; c record; i int; x uuid; a boolean; b boolean;
  cols text; origen text; nuevo text; n bigint; ve bigint; dif bigint;
  filas bigint := 0; comparadas bigint := 0; vistas bigint := 0; politicas int := 0; real text;
  excepciones text[] := array[
    -- Condominios: el aviso dirigido mira la fila (a qué casas va, private.notice_targets_unit) y solo corre para las
    -- casas de quien pregunta. Las otras 6 de Condominios salieron de esta lista con la migración 20261223061900.
    'site_notices.site_notices_read',
    -- Fichas de personal: la regla lee la ficha de OTRA persona (private.can_view_hr); no crece con el historial
    'documents.documents_select', 'staff_records.staff_select', 'face_templates.face_select'];
  hallada text[];
begin
  -- pocas filas a propósito: la regla anterior cuesta ~2 ms por fila y persona (por eso se cambió)
  empresas := array[co, co2, co3, null]; sitios := array[s1, s2, s3, null]; gente := array[ids[5], ids[7], null];

  insert into public.companies (id, name, active) values (co, 'Permiso A', true), (co2, 'Permiso B', true), (co3, 'Permiso apagada', true);
  insert into public.clients (id, company_id, name, active) values (cl, co, 'Cliente 1', true), (cl2, co, 'Cliente apagado', true), (cl3, co3, 'Cliente 3', true);
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
    from unnest(ids) u;
  insert into public.profiles (id, company_id, client_id, role, full_name, email, username) values
    (ids[1],  null, null, 'super_admin',   'P1',  ids[1]  || '@prueba.invalid', null),
    (ids[2],  co,   null, 'company_admin', 'P2',  ids[2]  || '@prueba.invalid', null),
    (ids[3],  co2,  null, 'company_admin', 'P3',  ids[3]  || '@prueba.invalid', null),
    (ids[4],  co3,  null, 'company_admin', 'P4',  ids[4]  || '@prueba.invalid', null),
    (ids[5],  co,   null, 'supervisor',    'P5',  ids[5]  || '@prueba.invalid', null),
    (ids[6],  co,   null, 'supervisor',    'P6',  ids[6]  || '@prueba.invalid', null),
    (ids[7],  co,   null, 'guard',         'P7',  null, 'puc7' || substr(ids[7]::text, 1, 8)),
    (ids[8],  co,   null, 'guard',         'P8',  null, 'puc8' || substr(ids[8]::text, 1, 8)),
    (ids[9],  co,   cl,   'client',        'P9',  ids[9]  || '@prueba.invalid', null),
    (ids[10], co,   cl2,  'client',        'P10', ids[10] || '@prueba.invalid', null),
    (ids[11], co,   null, 'monitoreo',     'P11', ids[11] || '@prueba.invalid', null),
    (ids[12], co,   null, 'company_admin', 'P12', ids[12] || '@prueba.invalid', null),
    (ids[13], co,   null, 'supervisor',    'P13', ids[13] || '@prueba.invalid', null),
    (ids[14], co,   cl,   'resident',      'P14', ids[14] || '@prueba.invalid', null),
    (ids[15], co,   null, 'supervisor',    'P15', ids[15] || '@prueba.invalid', null);
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s1, co,  cl,   'Sitio 1 (cliente 1)', 14.6, -90.5, 100),
    (s2, co,  cl2,  'Sitio 2 (cliente apagado)', 14.6, -90.5, 100),
    (s3, co2, null, 'Sitio 3 (empresa B)', 14.6, -90.5, 100),
    (s4, co3, cl3,  'Sitio 4 (empresa apagada)', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (ids[5], s1, co), (ids[13], s1, co), (ids[15], s2, co);
  insert into public.guard_sites (guard_id, site_id, company_id, active) values (ids[7], s1, co, true), (ids[8], s1, co, false), (ids[8], s2, co, true);
  insert into public.monitor_covers (company_id, user_id, expires_at) values (co, ids[15], now() + interval '1 hour');
  -- los casos raros se apagan al final (los disparadores de alta piden todo activo)
  update public.clients set active = false where id = cl2;
  update public.companies set active = false where id = co3;
  update public.profiles set active = false where id in (ids[12], ids[13]);

  -- 1 cada política nueva contra su texto anterior
  create temp table antes (tabla text, politica text, regla text) on commit drop;
  insert into antes values
    ('access_entries', 'access_entries_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('arrival_marks', 'arrival_marks_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)) OR (private.monitor_company() = company_id))$r$),
    ('audit_log', 'audit_select', $r$private.is_admin_of(company_id)$r$),
    ('case_consequence_events', 'case_consequence_events_select', $r$((guard_id = ( SELECT auth.uid() AS uid)) OR private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND (site_id IS NOT NULL) AND private.sees_site(site_id)))$r$),
    ('clients', 'clients_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'client'::app_role) AND (id = private.user_client())))$r$),
    ('clients', 'clients_write', $r$private.is_admin_of(company_id)$r$),
    ('companies', 'companies_select', $r$((private.user_role() = 'super_admin'::app_role) OR (id = private.user_company()))$r$),
    ('companies', 'companies_write', $r$(private.user_role() = 'super_admin'::app_role)$r$),
    ('company_alert_engine', 'company_alert_engine_select', $r$((( SELECT private.user_role() AS user_role) = 'super_admin'::app_role) OR private.is_admin_of(company_id))$r$),
    ('company_modules', 'modules_select', $r$((private.user_role() = 'super_admin'::app_role) OR (company_id = private.user_company()))$r$),
    ('company_modules', 'modules_write', $r$(private.user_role() = 'super_admin'::app_role)$r$),
    ('company_subscriptions', 'subscriptions_super_admin', $r$(private.user_role() = 'super_admin'::app_role)$r$),
    ('devices', 'devices_select', $r$((private.user_role() <> 'client'::app_role) AND private.sees_site(site_id))$r$),
    ('devices', 'devices_write', $r$private.is_admin_of(company_id)$r$),
    ('document_snoozes', 'document_snoozes_select', $r$private.is_admin_of(company_id)$r$),
    ('document_types', 'document_types_select', $r$((private.user_role() = 'super_admin'::app_role) OR (company_id = private.user_company()))$r$),
    ('gate_sessions', 'gate_sessions_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('gatekeepers', 'gatekeepers_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('guard_repeat_reviews', 'guard_repeat_reviews_select', $r$private.is_admin_of(company_id)$r$),
    ('guard_sites', 'guard_sites_select', $r$(private.is_admin_of(company_id) OR (guard_id = ( SELECT auth.uid() AS uid)) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('guard_sites', 'guard_sites_write', $r$private.is_admin_of(company_id)$r$),
    ('guard_temp_assignments', 'guard_temp_assignments_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)) OR (private.monitor_company() = company_id))$r$),
    ('implement_types', 'implement_types_select', $r$((private.user_role() = 'super_admin'::app_role) OR ((company_id = private.user_company()) AND (private.user_role() = ANY (ARRAY['company_admin'::app_role, 'supervisor'::app_role, 'guard'::app_role]))))$r$),
    ('incident_reports', 'incident_reports_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)) OR (guard_id = ( SELECT auth.uid() AS uid)))$r$),
    ('late_arrival_seen', 'late_arrival_seen_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)) OR (private.monitor_company() = company_id))$r$),
    ('monitor_events', 'monitor_events_select', $r$private.is_admin_of(company_id)$r$),
    ('monitor_gaps', 'monitor_gaps_select', $r$(private.is_admin_of(company_id) OR (company_id = ( SELECT private.monitor_company() AS monitor_company)))$r$),
    ('monitor_shifts', 'monitor_shifts_select', $r$(private.is_admin_of(company_id) OR (user_id = ( SELECT auth.uid() AS uid)))$r$),
    ('patrol_points', 'patrol_points_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('patrol_post_settings', 'patrol_post_settings_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('patrol_rounds', 'patrol_rounds_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('patrol_scans', 'patrol_scans_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('patrol_settings', 'patrol_settings_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('permissions', 'permissions_select', $r$(private.user_role() IS NOT NULL)$r$),
    ('photo_points', 'photo_points_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = ANY (ARRAY['supervisor'::app_role, 'guard'::app_role])) AND private.sees_site(site_id)))$r$),
    ('photo_settings', 'photo_settings_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('photo_tasks', 'photo_tasks_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('post_handovers', 'post_handovers_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)) OR ((actor_id = ( SELECT auth.uid() AS uid)) AND (private.user_role() IS NOT NULL)))$r$),
    ('profiles', 'profiles_select', $r$((id = ( SELECT auth.uid() AS uid)) OR private.is_admin_of(company_id) OR private.supervises_guard(id))$r$),
    ('shift_coverages', 'shift_coverages_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)))$r$),
    ('shift_verifications', 'verif_select', $r$((private.user_role() IS NOT NULL) AND (private.is_admin_of(company_id) OR (guard_id = ( SELECT auth.uid() AS uid)) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id))))$r$),
    ('site_contacts', 'site_contacts_select', $r$((private.user_role() = ANY (ARRAY['super_admin'::app_role, 'company_admin'::app_role, 'supervisor'::app_role])) AND private.sees_site(site_id))$r$),
    ('site_emergency_numbers', 'site_emergency_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = ANY (ARRAY['supervisor'::app_role, 'guard'::app_role])) AND private.sees_site(site_id)))$r$),
    ('site_implements', 'site_implements_select', $r$((private.user_role() = ANY (ARRAY['super_admin'::app_role, 'company_admin'::app_role, 'supervisor'::app_role])) AND private.sees_site(site_id))$r$),
    ('site_log', 'site_log_select', $r$(private.is_admin_of(company_id) OR ((private.user_role() = 'supervisor'::app_role) AND private.sees_site(site_id)) OR ((private.user_role() = 'guard'::app_role) AND private.sees_site(site_id) AND (happened_at > (now() - '3 days'::interval)) AND private.guard_sees_log(category)))$r$),
    ('site_posts', 'site_posts_select', $r$((private.user_role() = ANY (ARRAY['super_admin'::app_role, 'company_admin'::app_role, 'supervisor'::app_role, 'guard'::app_role])) AND private.sees_site(site_id))$r$),
    ('sites', 'sites_select', $r$private.sees_site(id)$r$),
    ('sites', 'sites_write', $r$private.is_admin_of(company_id)$r$),
    ('supervisor_sites', 'supervisor_sites_select', $r$(private.is_admin_of(company_id) OR (supervisor_id = ( SELECT auth.uid() AS uid)))$r$),
    ('supervisor_sites', 'supervisor_sites_write', $r$private.is_admin_of(company_id)$r$),
    ('terms_acceptances', 'terms_acceptances_select', $r$private.is_admin_of(company_id)$r$),
    ('user_permissions', 'uperm_select', $r$((user_id = ( SELECT auth.uid() AS uid)) OR private.is_admin_of(company_id))$r$),
    ('visitor_companies', 'visitor_companies_select', $r$((private.user_role() = 'super_admin'::app_role) OR ((company_id = private.user_company()) AND (private.user_role() = ANY (ARRAY['company_admin'::app_role, 'supervisor'::app_role, 'guard'::app_role]))))$r$);
  for p in select t.tabla, t.politica, t.regla, pg_get_expr(pol.polqual, pol.polrelid) as nueva
             from antes t
             left join pg_class k on k.relname = t.tabla and k.relnamespace = 'public'::regnamespace
             left join pg_policy pol on pol.polrelid = k.oid and pol.polname = t.politica
            order by t.tabla, t.politica loop
    if p.nueva is null then bad := bad || ' no existe ' || p.tabla || '.' || p.politica || ';'; continue; end if;
    politicas := politicas + 1;
    -- copia sin datos de la tabla, con sus mismas columnas y sin obligatorias
    if to_regclass('pg_temp.c_' || p.tabla) is not null then execute format('drop table pg_temp.%I', 'c_' || p.tabla); end if;
    execute format('create temp table %I (like public.%I) on commit drop', 'c_' || p.tabla, p.tabla);
    for c in select attname from pg_attribute where attrelid = ('pg_temp.c_' || p.tabla)::regclass and attnum > 0 and attnotnull loop
      execute format('alter table pg_temp.%I alter column %I drop not null', 'c_' || p.tabla, c.attname);
    end loop;
    -- todas las combinaciones de las columnas que una regla de permiso puede mirar
    cols := ''; origen := '(select 1) uno';
    for c in select attname::text as col from pg_attribute
              where attrelid = ('pg_temp.c_' || p.tabla)::regclass and attnum > 0 and not attisdropped
                and (attname in ('company_id', 'site_id', 'guard_id', 'actor_id', 'user_id', 'supervisor_id', 'category', 'happened_at')
                     or (attname = 'id' and p.tabla in ('sites', 'companies', 'clients', 'profiles')))
              order by attnum loop
      cols := cols || ', ' || quote_ident(c.col);
      origen := origen || ' cross join ' || case
        when c.col = 'company_id' then format('unnest(%L::uuid[])', empresas)
        when c.col = 'site_id' then format('unnest(%L::uuid[])', sitios)
        when c.col = 'id' and p.tabla = 'sites' then format('unnest(%L::uuid[])', sitios)
        when c.col = 'id' and p.tabla = 'companies' then format('unnest(%L::uuid[])', empresas)
        when c.col = 'id' and p.tabla = 'clients' then format('unnest(%L::uuid[])', array[cl, cl2, cl3])
        when c.col = 'id' and p.tabla = 'profiles' then format('unnest(%L::uuid[])', ids || otro)
        when c.col = 'category' then $q$unnest(array['novedad', 'nota_admin'])$q$
        when c.col = 'happened_at' then $q$unnest(array[now() - interval '1 day', now() - interval '5 days'])$q$
        else format('unnest(%L::uuid[])', gente) end || ' as ' || quote_ident('v_' || c.col) || '(' || quote_ident(c.col) || ')';
    end loop;
    if cols = '' then execute format('insert into pg_temp.%I default values', 'c_' || p.tabla);   -- la regla no mira la fila
    else execute format('insert into pg_temp.%I (%s) select %s from %s', 'c_' || p.tabla, substr(cols, 3), substr(cols, 3), origen); end if;
    get diagnostics n = row_count; filas := filas + n;
    for i in 1..16 loop
      perform set_config('request.jwt.claims', case when i = 16 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end, true);
      execute format('select count(*) filter (where coalesce((%s), false)), count(*) filter (where coalesce((%s), false) is distinct from coalesce((%s), false)) from pg_temp.%I',
                     p.nueva, p.nueva, p.regla, 'c_' || p.tabla) into ve, dif;
      comparadas := comparadas + n; vistas := vistas + ve;
      if dif > 0 then bad := bad || ' ' || p.tabla || '.' || p.politica || ': ' || nom[i] || ' ve distinto en ' || dif || ' filas;'; end if;
    end loop;
  end loop;
  r := r || ' | 1 las ' || politicas || ' políticas dejan ver lo mismo que su regla anterior (' || comparadas || ' comparaciones de persona y fila, '
         || vistas || ' con permiso): ' || case when bad = '' and politicas = 53 and vistas > 1000 and comparadas > vistas * 2 then 'ok' else 'FALLA' || bad end;

  -- 2 las dos funciones nuevas contra su dueña
  bad := ''; n := 0; ve := 0;
  for i in 1..16 loop
    perform set_config('request.jwt.claims', case when i = 16 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end, true);
    foreach x in array array[s1, s2, s3, s4, otro] loop
      a := private.sees_site(x); b := x = any(private.my_sites()); n := n + 1; if b then ve := ve + 1; end if;
      if a is distinct from b then bad := bad || ' ' || nom[i] || ': sitio (dueña ' || a || ', nueva ' || b || ');'; end if;
    end loop;
    if cardinality(private.my_sites()) <> (select count(*) from public.sites s where private.sees_site(s.id)) then
      bad := bad || ' ' || nom[i] || ': my_sites trae sitios de más o repetidos;'; end if;
    foreach x in array ids || otro loop
      a := coalesce(private.supervises_guard(x), false); b := x = any(private.my_supervised_guards()); n := n + 1; if b then ve := ve + 1; end if;
      if a is distinct from b then bad := bad || ' ' || nom[i] || ': guarda supervisado (dueña ' || a || ', nueva ' || b || ');'; end if;
    end loop;
  end loop;
  r := r || ' | 2 my_sites y my_supervised_guards responden igual que sees_site y supervises_guard en ' || n || ' combinaciones (' || ve || ' con permiso): '
         || case when bad = '' and n = 16 * 21 and ve > 10 then 'ok' else 'FALLA' || bad end;

  -- 3 lo esperado, a mano. Orden de las 16 personas: el de la lista de arriba.
  --   bitácora de cambios de la empresa A: súper admin y admin A
  real := '';
  for i in 1..16 loop
    perform set_config('request.jwt.claims', case when i = 16 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end, true);
    execute format('select exists (select 1 from pg_temp.c_audit_log where company_id = %L and (%s))', co,
                   (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = 'public.audit_log'::regclass and polname = 'audit_select')) into a;
    real := real || case when a then '1' else '0' end;
  end loop;
  r := r || ' | 3a quién lee la bitácora de cambios de la empresa A (' || real || '): ' || case when real = '1100000000000000' then 'ok' else 'FALLA esperado 1100000000000000' end;
  --   novedad de ayer en el sitio 1: súper admin, admin A, supervisor del sitio 1 y guarda del sitio 1 (monitoreo la lee por su otra política)
  real := '';
  for i in 1..16 loop
    perform set_config('request.jwt.claims', case when i = 16 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end, true);
    execute format($q$select exists (select 1 from pg_temp.c_site_log where company_id = %L and site_id = %L and category = 'novedad' and happened_at > now() - interval '2 days' and (%s))$q$, co, s1,
                   (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = 'public.site_log'::regclass and polname = 'site_log_select')) into a;
    real := real || case when a then '1' else '0' end;
  end loop;
  r := r || ' | 3b quién lee una novedad de ayer del sitio 1 (' || real || '): ' || case when real = '1100101000000000' then 'ok' else 'FALLA esperado 1100101000000000' end;
  --   la misma novedad con 5 días: el guarda ya no
  perform set_config('request.jwt.claims', json_build_object('sub', ids[7], 'role', 'authenticated')::text, true);
  execute format($q$select exists (select 1 from pg_temp.c_site_log where company_id = %L and site_id = %L and category = 'novedad' and happened_at < now() - interval '4 days' and (%s))$q$, co, s1,
                 (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = 'public.site_log'::regclass and polname = 'site_log_select')) into a;
  execute format($q$select exists (select 1 from pg_temp.c_site_log where company_id = %L and site_id = %L and category = 'nota_admin' and happened_at > now() - interval '2 days' and (%s))$q$, co, s1,
                 (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = 'public.site_log'::regclass and polname = 'site_log_select')) into b;
  r := r || ' | 3c el guarda no lee novedades de hace 5 días ni notas de la administración: ' || case when not a and not b then 'ok' else 'FALLA' end;
  --   la ficha del guarda del sitio 1 (profiles): él, súper admin, admin A y el supervisor del sitio 1
  real := '';
  for i in 1..16 loop
    perform set_config('request.jwt.claims', case when i = 16 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end, true);
    execute format('select exists (select 1 from pg_temp.c_profiles where id = %L and company_id = %L and (%s))', ids[7], co,
                   (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = 'public.profiles'::regclass and polname = 'profiles_select')) into a;
    real := real || case when a then '1' else '0' end;
  end loop;
  r := r || ' | 3d quién lee el perfil del guarda del sitio 1 (' || real || '): ' || case when real = '1100101000000000' then 'ok' else 'FALLA esperado 1100101000000000' end;
  --   el sitio 1 (sites): súper admin, admin A, supervisor del sitio 1, guarda del sitio 1 y cliente del sitio 1
  real := '';
  for i in 1..16 loop
    perform set_config('request.jwt.claims', case when i = 16 then '{}' else json_build_object('sub', ids[i], 'role', 'authenticated')::text end, true);
    execute format('select exists (select 1 from pg_temp.c_sites where id = %L and (%s))', s1,
                   (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = 'public.sites'::regclass and polname = 'sites_select')) into a;
    real := real || case when a then '1' else '0' end;
  end loop;
  r := r || ' | 3e quién ve el sitio 1 (' || real || '): ' || case when real = '1100101010000000' then 'ok' else 'FALLA esperado 1100101010000000' end;

  -- 4 que no vuelva: ninguna política de lectura llama una función de permiso por cada fila
  --   (se quitan las que van dentro de "(select ...)", que se preguntan una vez; guard_sees_log no lee nada: compara un texto; is_fault_reply_recipient se
  --   pregunta solo por las filas que llevan la versión del guarda, y eso lo cuenta version_guarda_solo_a_quien_decide.sql)
  select coalesce(array_agg(k.relname || '.' || pol.polname order by k.relname, pol.polname), '{}') into hallada
    from pg_policy pol join pg_class k on k.oid = pol.polrelid
   where k.relnamespace = 'public'::regnamespace and pol.polcmd in ('r', '*')
     and regexp_replace(regexp_replace(coalesce(pg_get_expr(pol.polqual, pol.polrelid), ''),
           '\(\s*SELECT (private|auth)\.[a-z_]+\(\) AS [a-z_]+\)', '', 'g'), 'private\.guard_sees_log\(|THEN \(\((author|actor)_id = \) OR private\.is_fault_reply_recipient\(alert_id\)\)', '', 'g')
         ~ '(private|auth)\.[a-z_0-9]+\(';
  r := r || ' | 4a ninguna política de lectura pregunta el permiso fila por fila fuera de la lista: '
         || case when not exists (select 1 from unnest(hallada) h where h <> all (excepciones)) then 'ok'
                 else 'FALLA ' || (select string_agg(h, ', ') from unnest(hallada) h where h <> all (excepciones)) end;
  r := r || ' | 4b la lista de excepciones no tiene sobrantes (solo se achica): '
         || case when not exists (select 1 from unnest(excepciones) e where e <> all (hallada)) then 'ok'
                 else 'FALLA ya no hace falta: ' || (select string_agg(e, ', ') from unnest(excepciones) e where e <> all (hallada)) end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
