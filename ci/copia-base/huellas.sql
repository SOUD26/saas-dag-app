-- Una línea por tabla, secuencia y objeto de los esquemas copiados: qué es, nombre, cuántas filas y su huella.
-- Dos bases con las mismas líneas tienen lo mismo. No imprime ninguna fila ni ningún dato.
\set QUIET on
\pset format unaligned
\pset tuples_only on
\pset fieldsep '|'
set search_path = ''; set timezone = 'UTC'; set datestyle = 'ISO, YMD'; set intervalstyle = 'postgres';
set extra_float_digits = 1; set bytea_output = 'hex';
with _n as (select oid, nspname from pg_catalog.pg_namespace where nspname in ('public','private','supabase_migrations','auth','storage'))
select format('select %L, %L, count(*), md5(coalesce(string_agg(h, '''' order by h collate "C"), '''')) from (select md5(t::text) h from %I.%I t) x',
              'tabla', n.nspname||'.'||c.relname, n.nspname, c.relname)
  from pg_catalog.pg_class c join _n n on n.oid = c.relnamespace where c.relkind in ('r','p') order by n.nspname, c.relname
\gexec
with _n as (select oid, nspname from pg_catalog.pg_namespace where nspname in ('public','private','supabase_migrations','auth','storage'))
select format('select %L, %L, last_value, is_called::text from %I.%I', 'secuencia', n.nspname||'.'||c.relname, n.nspname, c.relname)
  from pg_catalog.pg_class c join _n n on n.oid = c.relnamespace where c.relkind = 'S' order by n.nspname, c.relname
\gexec
-- Permisos: "sin escribir" y "los de fábrica" son lo mismo. Restricciones: al recuperar, Postgres mueve paréntesis y ::tipo; se quitan.
with _n as (select oid, nspname from pg_catalog.pg_namespace where nspname in ('public','private','supabase_migrations','auth','storage')), o(que, nombre, texto) as (
  select 'funcion', p.oid::regprocedure::text, pg_get_functiondef(p.oid)||coalesce((select string_agg(a::text, ',' order by a::text) from unnest(coalesce(p.proacl, acldefault('f', p.proowner))) a), '-')
    from pg_catalog.pg_proc p join _n n on n.oid = p.pronamespace where p.prokind <> 'a'
      and not exists (select from pg_catalog.pg_depend d where d.objid = p.oid and d.deptype = 'e')
  union all select 'tabla-forma', c.oid::regclass::text, c.relrowsecurity::text||c.relforcerowsecurity::text||c.relkind::text
      ||coalesce((select string_agg(a::text, ',' order by a::text) from unnest(coalesce(c.relacl, acldefault('r', c.relowner))) a), '-')
      ||(select string_agg(a.attname||' '||format_type(a.atttypid, a.atttypmod)||a.attnotnull::text||a.attgenerated::text||a.attidentity::text
           ||coalesce(pg_get_expr(d.adbin, d.adrelid), '-')
           ||coalesce((select string_agg(x::text, ',' order by x::text) from unnest(a.attacl) x), '-'), ';' order by a.attname)
         from pg_catalog.pg_attribute a left join pg_catalog.pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
         where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped)
    from pg_catalog.pg_class c join _n n on n.oid = c.relnamespace where c.relkind in ('r','p','v','m')
  union all select 'vista', c.oid::regclass::text, pg_get_viewdef(c.oid)||coalesce(c.reloptions::text, '-')
    from pg_catalog.pg_class c join _n n on n.oid = c.relnamespace where c.relkind in ('v','m')
  union all select 'indice', i.indexrelid::regclass::text, pg_get_indexdef(i.indexrelid)||i.indisvalid::text
    from pg_catalog.pg_index i join pg_catalog.pg_class c on c.oid = i.indrelid join _n n on n.oid = c.relnamespace
  union all select 'restriccion', c.conrelid::regclass::text||' '||c.conname, regexp_replace(pg_get_constraintdef(c.oid), '::[a-z ]+(\[\])?|[()\s]', '', 'g')||c.convalidated::text
    from pg_catalog.pg_constraint c join _n n on n.oid = c.connamespace where c.conrelid <> 0
  union all select 'disparador', t.tgrelid::regclass::text||' '||t.tgname, pg_get_triggerdef(t.oid)||t.tgenabled::text
    from pg_catalog.pg_trigger t join pg_catalog.pg_class c on c.oid = t.tgrelid join _n n on n.oid = c.relnamespace where not t.tgisinternal
  union all select 'politica', p.polrelid::regclass::text||' '||p.polname, p.polcmd::text||p.polpermissive::text
      ||(select string_agg(case when r = 0 then 'public' else pg_get_userbyid(r) end, ',' order by 1) from unnest(p.polroles) r)
      ||coalesce(pg_get_expr(p.polqual, p.polrelid), '-')||coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '-')
    from pg_catalog.pg_policy p join pg_catalog.pg_class c on c.oid = p.polrelid join _n n on n.oid = c.relnamespace
  union all select 'en-vivo', pubname||' '||schemaname||'.'||tablename, '' from pg_catalog.pg_publication_tables where schemaname in ('public','private')
  union all select 'disparador-evento', e.evtname, e.evtevent||e.evtenabled::text||coalesce(e.evttags::text, '-')||e.evtfoid::regproc::text
    from pg_catalog.pg_event_trigger e join pg_catalog.pg_proc p on p.oid = e.evtfoid join _n n on n.oid = p.pronamespace)
select que, nombre, 1, md5(texto) from o order by que, nombre collate "C", 4;
-- La tercera columna de un reloj es si estaba encendido.
select 'reloj', jobname, active::int, md5(schedule||command) from cron.job order by jobname;
