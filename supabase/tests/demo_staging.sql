-- La empresa Demo del staging (supabase/staging/demo.sql, cuentas con clave fácil):
--   D1 a D4: se crea una vez; después solo se repone el acceso de sus cinco cuentas y lo cambiado a mano queda como estaba.
--   D5 a D9: ninguna de sus cuentas ve ni cambia nada de otra empresa, mirando TODO lo que una cuenta puede consultar.
-- D5 exige que la otra empresa tenga una fila en cada tabla: una tabla vacía siempre daría "ok". Si D5 falla por una tabla nueva,
-- se le agrega su valor en "propios" (si una restricción lo pide) o, si no tiene company_id, su dueño en "sin_empresa".
-- Se deshace al final: pasa si todas las líneas terminan en "ok" y no hay "FALLA".
begin;
-- Lo que la nube trae en auth y la réplica no.
alter table auth.users add column if not exists confirmation_token text, add column if not exists recovery_token text,
  add column if not exists email_change_token_new text, add column if not exists email_change text;
create table if not exists auth.identities (id uuid primary key, user_id uuid, provider_id text, provider text,
  identity_data jsonb, last_sign_in_at timestamptz, created_at timestamptz, updated_at timestamptz);
\set pw clave-inventada-1
\ir ../staging/demo.sql

-- Cambios a mano antes de la siguiente publicación.
create temp view foto as
  select (select jsonb_agg(to_jsonb(x) order by x.guard_id, x.site_id) from public.guard_sites x where x.company_id = c.id) guardas,
         (select jsonb_agg(x.site_id order by x.site_id) from public.supervisor_sites x where x.company_id = c.id) supervisor,
         (select jsonb_agg(to_jsonb(x) order by x.id) from public.site_emergency_numbers x where x.company_id = c.id) numeros,
         (select jsonb_agg(to_jsonb(x) order by x.id) from public.patrol_points x where x.company_id = c.id) puntos,
         (select jsonb_agg(to_jsonb(x) order by x.id) from public.sites x where x.company_id = c.id) sitios,
         (select jsonb_agg(jsonb_build_array(o.site_id, o.active, (select jsonb_agg(jsonb_build_array(k.lat, k.lng) order by k.corner) from public.site_outline_corners k where k.site_id = o.site_id)))
            from public.site_outlines o where o.company_id = c.id) contornos
    from public.companies c where c.id = 'de300000-0000-4000-8000-000000000001';
-- C313 de docs/disenos/vista-contorno.md: el contorno nace con una forma que sirve; después lo editan y lo quitan.
create temp table nacio as select count(*) as cuantos, bool_and(active) as puesto from public.site_outlines where company_id = 'de300000-0000-4000-8000-000000000001';
select private.outline_check((select jsonb_agg(jsonb_build_array(lat, lng) order by corner) from public.site_outline_corners where site_id = 'de300000-0000-4000-8000-000000000011'));
update public.site_outline_corners set lat = lat + 0.0001 where site_id = 'de300000-0000-4000-8000-000000000011' and corner = 1;
update public.site_outlines set active = false where site_id = 'de300000-0000-4000-8000-000000000011';
update public.sites set name = 'Nombre que puso Isaac' where id = 'de300000-0000-4000-8000-000000000013';
update public.guard_sites set site_id = 'de300000-0000-4000-8000-000000000012', post_id = 'de300000-0000-4000-8000-000000000023'
 where guard_id = 'de300000-0000-4000-8000-000000000045';
delete from public.supervisor_sites where site_id = 'de300000-0000-4000-8000-000000000012' and supervisor_id = 'de300000-0000-4000-8000-000000000042';
delete from public.site_emergency_numbers where site_id = 'de300000-0000-4000-8000-000000000011' and kind = 'fire';
delete from public.patrol_points where id = 'de300000-0000-4000-8000-000000000033';
insert into public.sites (company_id, name, lat, lng) values ('de300000-0000-4000-8000-000000000001', 'Sitio nuevo de Isaac', 14.6, -90.5);
update public.profiles set active = false where id = 'de300000-0000-4000-8000-000000000042';
update auth.users set email = 'otro@prueba.invalid', banned_until = now() + interval '1 year' where id = 'de300000-0000-4000-8000-000000000041';
create temp table antes as select * from foto;
\set pw clave-inventada-2
\ir ../staging/demo.sql

do $$
declare
  demo constant uuid := 'de300000-0000-4000-8000-000000000001';
  otra constant uuid := 'aaaaaaaa-0000-4000-8000-000000000001';
  -- Lo que identifica a la otra empresa, por nombre de columna.
  ids constant jsonb := jsonb_build_object('company_id', otra, 'client_id', 'aaaaaaaa-0000-4000-8000-000000000002',
    'site_id', 'aaaaaaaa-0000-4000-8000-000000000003', 'post_id', 'aaaaaaaa-0000-4000-8000-000000000004',
    'guard_id', 'aaaaaaaa-0000-4000-8000-000000000005', 'shift_id', 'aaaaaaaa-0000-4000-8000-000000000006',
    'alert_id', 'aaaaaaaa-0000-4000-8000-000000000007');
  persona constant uuid := 'aaaaaaaa-0000-4000-8000-000000000005';
  -- Valores que una restricción pide y no se deducen de la columna.
  propios constant jsonb := '{
    "document_snoozes": {"days": "30"},
    "documents": {"client_id": null},
    "face_templates": {"embedding": "{0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1}"},
    "patrol_rounds": {"expires_at": "infinity"},
    "photo_tasks": {"expires_at": "infinity"},
    "site_alert_timing": {"kind": "roja"},
    "site_emergency_numbers": {"phone": "110"}}';
  -- Tablas que se pueden consultar y no tienen company_id: qué columna dice de quién es la fila y de qué tabla sale ese id.
  -- Los catálogos son iguales para todos.
  sin_empresa constant jsonb := '{
    "companies": ["id", "companies"],
    "company_summary": ["id", "companies"],
    "post_handover_items": ["handover_id", "post_handovers"],
    "notice_reads": ["notice_id", "site_notices"],
    "site_alert_timing": ["site_id", "sites"],
    "alert_staff_reads": ["alert_id", "alerts"]}';
  catalogos constant text[] := array['countries', 'modules', 'permissions'];
  u record;
  t record;
  c record;
  n bigint;
  v text;
  cols text;
  vals text;
  vacias text := '';
  vistas text;
  cambios text;
  r text := '';
begin
  -- D1 a D4: lo que queda sembrado
  select count(*) into n from public.profiles where company_id = demo;
  r := r || E'\nD1 cinco cuentas, sin repetir al correr dos veces: ' || case when n = 5 then 'ok' else 'FALLA ' || n end;
  select count(*) into n from public.profiles p join auth.users a on a.id = p.id
   where p.role = 'super_admin' and (p.company_id = demo or a.email like '%@demo.%');
  r := r || E'\nD2 ninguna es súper admin: ' || case when n = 0 then 'ok' else 'FALLA' end;
  select count(*) into n from public.profiles p join auth.users a on a.id = p.id
   where p.company_id = demo and p.active and a.banned_until is null and a.email like any (array['%@demo.test', 'guarda@demo.guardas.invalid'])
     and a.encrypted_password = extensions.crypt('clave-inventada-2', a.encrypted_password);
  r := r || E'\nD3 las cinco cuentas quedan activas, con su correo y la clave del secreto: ' || case when n = 5 then 'ok' else 'FALLA ' || n end;
  select cuantos into n from nacio;
  r := r || E'\nC313 el contorno de muestra nace una vez, puesto: ' || case when n = 1 and (select puesto from nacio) then 'ok' else 'FALLA ' || n end;
  for c in select a.key, a.value is not distinct from f.value as igual
             from antes, foto, jsonb_each(to_jsonb(antes)) a join lateral jsonb_each(to_jsonb(foto)) f on f.key = a.key loop
    r := r || format(E'\nD4 lo cambiado a mano queda igual (%s%s): ', c.key, case c.key when 'contornos' then ', C313: lo editado no se deshace y lo quitado no revive' end) || case when c.igual then 'ok' else 'FALLA' end;
  end loop;

  -- Otra empresa, con una fila en cada tabla. Sin disparadores ni llaves: solo importa de quién es la fila.
  perform set_config('session_replication_role', 'replica', true);
  insert into public.companies (id, name, code) values (otra, 'Empresa Ajena', 'AJENA');
  insert into public.clients (id, company_id, name) values ((ids ->> 'client_id')::uuid, otra, 'Cliente Ajeno');
  insert into public.sites (id, company_id, client_id, name, lat, lng) values ((ids ->> 'site_id')::uuid, otra, (ids ->> 'client_id')::uuid, 'Sitio Ajeno', 14.6, -90.5);
  insert into public.site_posts (id, company_id, site_id, name) values ((ids ->> 'post_id')::uuid, otra, (ids ->> 'site_id')::uuid, 'Puesto Ajeno');
  insert into auth.users (id, email) values (persona, 'ajeno@prueba.invalid');
  insert into public.profiles (id, company_id, role, full_name, username) values (persona, otra, 'guard', 'Guarda Ajeno', 'ajeno');
  insert into public.shifts (id, company_id, site_id, guard_id, post_id, starts_at, ends_at)
  values ((ids ->> 'shift_id')::uuid, otra, (ids ->> 'site_id')::uuid, persona, (ids ->> 'post_id')::uuid, now() + interval '1 day', now() + interval '1 day 8 hours');
  insert into public.alerts (id, company_id, site_id, title, severity, source, kind)
  values ((ids ->> 'alert_id')::uuid, otra, (ids ->> 'site_id')::uuid, 'Alerta ajena', 'orange', 'other', 'otro');

  create temp table mirar on commit drop as
  select k.oid, k.relname::text as tabla, k.relkind,
         case when e.attname is not null then 'company_id = $1' end as de_otra,
         has_any_column_privilege('authenticated', k.oid, 'select') as se_lee
    from pg_class k left join pg_attribute e on e.attrelid = k.oid and e.attname = 'company_id' and not e.attisdropped
   where k.relnamespace = 'public'::regnamespace and k.relkind in ('r', 'v', 'm', 'p') and k.relname <> all (catalogos);

  for t in select * from mirar order by de_otra is null, relkind = 'r' desc, tabla loop
    if sin_empresa ? t.tabla then
      -- Los id se fijan aquí, sin las reglas de lectura: buscados por la cuenta saldrían vacíos y taparían la fuga.
      execute format('select string_agg(quote_literal(id), '','') from public.%I where %I = $1', sin_empresa -> t.tabla ->> 1,
                     case when sin_empresa -> t.tabla ->> 1 = 'companies' then 'id' else 'company_id' end) into v using otra;
      t.de_otra := format('%I in (%s)', sin_empresa -> t.tabla ->> 0, coalesce(v, 'null'));
      update mirar set de_otra = t.de_otra where oid = t.oid;
    end if;
    if t.de_otra is null then
      if t.se_lee then vacias := vacias || format(E'\n   %s: no tiene company_id; falta decir en "sin_empresa" de qué tabla sale su dueño', t.tabla); end if;
      continue;
    end if;
    execute format('select count(*) from public.%I where %s', t.tabla, t.de_otra) into n using otra;
    if n = 0 and t.relkind in ('r', 'p') then
      cols := ''; vals := '';
      for c in select a.attname::text as nombre, format_type(a.atttypid, a.atttypmod) as tipo, y.typtype, y.typcategory,
                      a.attnotnull and not a.atthasdef and a.attidentity = '' and a.attgenerated = '' as falta,
                      (select e.enumlabel from pg_enum e where e.enumtypid = y.oid order by e.enumsortorder limit 1) as primero,
                      (select string_agg(pg_get_constraintdef(k.oid), ' ') from pg_constraint k where k.conrelid = t.oid and k.contype = 'c' and a.attnum = any (k.conkey)) as regla,
                      (select f.relname::text from pg_constraint k join pg_class f on f.oid = k.confrelid
                        where k.conrelid = t.oid and k.contype = 'f' and k.conkey = array[a.attnum] and f.relnamespace = 'public'::regnamespace
                          and exists (select 1 from pg_attribute i where i.attrelid = f.oid and i.attname = 'id')
                          and exists (select 1 from pg_attribute i where i.attrelid = f.oid and i.attname = 'company_id') limit 1) as padre
                 from pg_attribute a join pg_type y on y.oid = a.atttypid
                where a.attrelid = t.oid and a.attnum > 0 and not a.attisdropped order by a.attnum loop
        if (propios -> t.tabla) ? c.nombre then
          v := propios -> t.tabla ->> c.nombre;
        elsif c.tipo = 'uuid' and ids ? c.nombre then
          v := ids ->> c.nombre;
        elsif not c.falta then
          continue;
        elsif c.tipo = 'uuid' then
          v := null;
          if c.padre is not null then execute format('select id from public.%I where company_id = $1 limit 1', c.padre) into v using otra; end if;
          v := coalesce(v, persona::text);
        elsif c.typtype = 'e' then v := c.primero;
        elsif c.tipo = 'boolean' then v := 'false';
        elsif c.tipo in ('json', 'jsonb') or c.typcategory = 'A' then v := '{}';
        elsif c.tipo like 'time without%' then v := '07:00';
        elsif c.typcategory = 'D' then v := now()::text;
        elsif c.typcategory = 'N' then v := '1';
        else v := coalesce(substring(c.regla from $re$ARRAY\['([^']*)'$re$), substring(c.regla from $re$= '([^']*)'$re$), 'dato-ajeno-inventado');
        end if;
        cols := cols || ', ' || quote_ident(c.nombre);
        vals := vals || ', ' || quote_nullable(v) || '::' || c.tipo;
      end loop;
      begin
        execute format('insert into public.%I (%s) values (%s)', t.tabla, substr(cols, 3), substr(vals, 3));
      exception when others then
        if t.se_lee then vacias := vacias || format(E'\n   %s: %s; falta su valor en "propios"', t.tabla, sqlerrm); end if;
        continue;
      end;
      execute format('select count(*) from public.%I where %s', t.tabla, t.de_otra) into n using otra;
    end if;
    if n = 0 and t.se_lee then vacias := vacias || format(E'\n   %s: sin filas de la otra empresa', t.tabla); end if;
  end loop;
  perform set_config('session_replication_role', 'origin', true);
  select count(*) into n from mirar where se_lee;
  r := r || format(E'\nD5 la otra empresa tiene datos en las %s tablas y vistas que una cuenta puede consultar: ', n) || case when vacias = '' then 'ok' else 'FALLA' || vacias end;

  for u in select id, role::text rol from public.profiles where company_id = demo order by role loop
    perform set_config('request.jwt.claims', json_build_object('sub', u.id, 'role', 'authenticated')::text, true);
    vistas := ''; cambios := '';
    for t in select m.*, (select a.attname from pg_attribute a where a.attrelid = m.oid and a.attnum > 0 and not a.attisdropped and a.attgenerated = ''
                              and has_column_privilege('authenticated', m.oid, a.attnum, 'update') order by a.attnum limit 1) as columna
               from mirar m where m.de_otra is not null order by m.tabla loop
      if t.se_lee then
        execute 'set local role authenticated';
        begin
          execute format('select count(*) from public.%I where %s', t.tabla, t.de_otra) into n using otra;
          if n > 0 then vistas := vistas || ' ' || t.tabla; end if;
        exception when insufficient_privilege then
          -- Se puede consultar, pero no por la columna que dice de quién es: aquí no se sabría si ve algo ajeno.
          vistas := vistas || ' ' || t.tabla || ' (no se pudo mirar)';
        end;
        execute 'reset role';
      end if;
      if t.relkind in ('r', 'p') then
        execute 'set local role authenticated';
        begin
          if t.columna is not null then
            execute format('update public.%I set %I = %I where %s', t.tabla, t.columna, t.columna, t.de_otra) using otra;
            get diagnostics n = row_count;
            if n > 0 then cambios := cambios || ' ' || t.tabla; end if;
          end if;
        exception
          when insufficient_privilege then null; -- no puede cambiarla
          when others then cambios := cambios || ' ' || t.tabla || ' (' || sqlerrm || ')'; -- llegó a una fila ajena y lo frenó otra cosa
        end;
        begin
          execute format('delete from public.%I where %s', t.tabla, t.de_otra) using otra;
          get diagnostics n = row_count;
          if n > 0 then cambios := cambios || ' ' || t.tabla || ' (borra)'; end if;
        exception
          when insufficient_privilege then null;
          when others then cambios := cambios || ' ' || t.tabla || ' (' || sqlerrm || ')';
        end;
        execute 'reset role';
      end if;
    end loop;
    r := r || format(E'\nD6 %s no ve nada de otra empresa: ', u.rol) || case when vistas = '' then 'ok' else 'FALLA' || vistas end;
    r := r || format(E'\nD7 %s no cambia ni borra nada de otra empresa: ', u.rol) || case when cambios = '' then 'ok' else 'FALLA' || cambios end;

    execute 'set local role authenticated';
    begin
      update public.sites set name = 'Tomado' where id = (ids ->> 'site_id')::uuid;
      get diagnostics n = row_count;
    exception when insufficient_privilege then n := 0;
    end;
    begin
      insert into public.sites (company_id, name, lat, lng) values (otra, 'Intruso', 14.6, -90.5);
      n := n + 1;
    exception when insufficient_privilege then null;
    end;
    execute 'reset role';
    r := r || format(E'\nD8 %s no renombra ni crea sitios en otra empresa: ', u.rol) || case when n = 0 then 'ok' else 'FALLA' end;

    -- Lo que mira la vista de prueba: los tres sitios de la Demo más el creado a mano, y el
    -- supervisor sin el que se le quitó; el guarda y el cliente no la pueden pedir.
    execute 'set local role authenticated';
    begin
      select count(*) filter (where s.company_id = demo) - 100 * count(*) filter (where s.id is null or s.company_id <> demo) into n
        from jsonb_array_elements(public.supervisor_overview()) x left join public.sites s on s.id = (x ->> 'id')::uuid;
    exception when insufficient_privilege then n := -1;
    end;
    execute 'reset role';
    r := r || format(E'\nD9 %s, lista de la vista: ', u.rol)
           || case when n = case u.rol when 'company_admin' then 4 when 'monitoreo' then 4 when 'supervisor' then 2 else -1 end then 'ok' else 'FALLA ' || n end;
  end loop;
  raise exception 'INFORME%', r;
end $$;
rollback;
