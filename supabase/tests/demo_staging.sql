-- La empresa Demo del staging (supabase/staging/demo.sql, cuentas con clave fácil): se crea con las migraciones de hoy, no se
-- repite ni pisa lo que ya había, y ninguna de sus cuentas ve ni cambia nada de otra empresa.
-- Se deshace al final: pasa si todas las líneas terminan en "ok" y no hay "FALLA".
begin;
-- Lo que la nube trae en auth y la réplica no.
alter table auth.users add column if not exists confirmation_token text, add column if not exists recovery_token text,
  add column if not exists email_change_token_new text, add column if not exists email_change text;
create table if not exists auth.identities (id uuid primary key, user_id uuid, provider_id text, provider text,
  identity_data jsonb, last_sign_in_at timestamptz, created_at timestamptz, updated_at timestamptz);
\set pw clave-inventada-1
\ir ../staging/demo.sql
update public.sites set name = 'Nombre que puso Isaac' where id = 'de300000-0000-4000-8000-000000000012';
\set pw clave-inventada-2
\ir ../staging/demo.sql

do $$
declare
  demo constant uuid := 'de300000-0000-4000-8000-000000000001';
  otra uuid := gen_random_uuid();
  s_otra uuid := gen_random_uuid();
  p_otra uuid := gen_random_uuid();
  g_otra uuid := gen_random_uuid();
  c_otra uuid := gen_random_uuid();
  u record;
  t record;
  n bigint;
  con_datos int := 0;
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
  select count(*) into n from auth.users
   where id in (select id from public.profiles where company_id = demo)
     and encrypted_password = extensions.crypt('clave-inventada-2', encrypted_password);
  r := r || E'\nD3 la clave queda como diga el secreto: ' || case when n = 5 then 'ok' else 'FALLA ' || n end;
  select count(*) into n from public.sites where company_id = demo and name = 'Nombre que puso Isaac';
  r := r || E'\nD4 lo que Isaac cambió no se pisa: ' || case when n = 1 then 'ok' else 'FALLA' end;

  -- Otra empresa, con datos de los que una cuenta podría llevarse
  insert into public.companies (id, name) values (otra, 'Empresa Ajena');
  insert into public.clients (id, company_id, name) values (c_otra, otra, 'Cliente Ajeno');
  insert into public.sites (id, company_id, client_id, name, lat, lng) values (s_otra, otra, c_otra, 'Sitio Ajeno', 14.6, -90.5);
  insert into public.site_posts (id, company_id, site_id, name) values (p_otra, otra, s_otra, 'Puesto Ajeno');
  insert into auth.users (id, email) values (g_otra, 'ajeno@prueba.invalid');
  insert into public.profiles (id, company_id, role, full_name, username) values (g_otra, otra, 'guard', 'Guarda Ajeno', 'ajeno');
  insert into public.guard_sites (guard_id, site_id, company_id, post_id) values (g_otra, s_otra, otra, p_otra);
  insert into public.shifts (company_id, site_id, guard_id, post_id, starts_at, ends_at)
  values (otra, s_otra, g_otra, p_otra, now() + interval '1 day', now() + interval '1 day 8 hours');
  insert into public.patrol_points (company_id, site_id, name, code, lat, lng) values (otra, s_otra, 'Punto Ajeno', private.patrol_new_code(), 14.6, -90.5);
  insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone) values (otra, s_otra, 'police', 'Ajeno', '110');
  insert into public.alerts (company_id, site_id, title, severity, source) values (otra, s_otra, 'Alerta ajena', 'orange', 'other');

  -- Cuántas tablas de la otra empresa tienen de verdad algo que ver (si fueran cero, la prueba no probaría nada)
  for t in select c.relname from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped
            where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm', 'p') loop
    execute format('select count(*) from public.%I where company_id = $1', t.relname) into n using otra;
    if n > 0 then con_datos := con_datos + 1; end if;
  end loop;
  r := r || E'\nD5 la otra empresa tiene datos en 10 tablas o más: ' || case when con_datos >= 10 then 'ok' else 'FALLA ' || con_datos end;

  for u in select id, role::text rol from public.profiles where company_id = demo order by role loop
    perform set_config('request.jwt.claims', json_build_object('sub', u.id, 'role', 'authenticated')::text, true);
    vistas := ''; cambios := '';
    for t in select c.relname, c.relkind from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped
              where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm', 'p') order by 1 loop
      execute 'set local role authenticated';
      begin
        execute format('select count(*) from public.%I where company_id = $1', t.relname) into n using otra;
        if n > 0 then vistas := vistas || ' ' || t.relname; end if;
      exception when insufficient_privilege then null; -- sin permiso de lectura: no ve nada
      end;
      if t.relkind = 'r' then
        begin
          execute format('update public.%I set company_id = company_id where company_id = $1', t.relname) using otra;
          get diagnostics n = row_count;
          if n > 0 then cambios := cambios || ' ' || t.relname; end if;
        exception when insufficient_privilege then null;
        end;
        begin
          execute format('delete from public.%I where company_id = $1', t.relname) using otra;
          get diagnostics n = row_count;
          if n > 0 then cambios := cambios || ' ' || t.relname; end if;
        exception when insufficient_privilege then null;
        end;
      end if;
      execute 'reset role';
    end loop;
    r := r || format(E'\nD6 %s no ve nada de otra empresa: ', u.rol) || case when vistas = '' then 'ok' else 'FALLA' || vistas end;
    r := r || format(E'\nD7 %s no cambia ni borra nada de otra empresa: ', u.rol) || case when cambios = '' then 'ok' else 'FALLA' || cambios end;

    execute 'set local role authenticated';
    begin
      update public.sites set name = 'Tomado' where id = s_otra;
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

    -- Lo que mira la vista de prueba: solo los tres sitios de la Demo; el guarda y el cliente no la pueden pedir.
    execute 'set local role authenticated';
    begin
      select count(*) filter (where s.company_id = demo) - 100 * count(*) filter (where s.id is null or s.company_id <> demo) into n
        from jsonb_array_elements(public.supervisor_overview()) x left join public.sites s on s.id = (x ->> 'id')::uuid;
    exception when insufficient_privilege then n := -1;
    end;
    execute 'reset role';
    r := r || format(E'\nD9 %s, lista de la vista: ', u.rol)
           || case when n = case when u.rol in ('guard', 'client') then -1 else 3 end then 'ok' else 'FALLA ' || n end;
  end loop;
  raise exception 'INFORME%', r;
end $$;
rollback;
