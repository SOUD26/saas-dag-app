-- Lo que no pertenece a un esquema y pg_dump -n no saca. Cada consulta escribe las órdenes que lo vuelven a crear.
\o :sal/aparte.sql
select format('do $x$ begin if not exists (select from pg_publication where pubname = %L) then create publication %I; end if; end $x$;', p.pubname, p.pubname)
  from pg_catalog.pg_publication p where exists (select from pg_catalog.pg_publication_tables t where t.pubname = p.pubname and t.schemaname in ('public','private')) order by 1;
select format('alter publication %I add table %I.%I;', pubname, schemaname, tablename)
  from pg_catalog.pg_publication_tables where schemaname in ('public','private') order by 1;
select format('create event trigger %I on %s%s execute function %s();', e.evtname, e.evtevent,
              coalesce(' when tag in ('||(select string_agg(quote_literal(t), ', ') from unnest(e.evttags) t)||')', ''), e.evtfoid::regproc)
  from pg_catalog.pg_event_trigger e join pg_catalog.pg_proc p on p.oid = e.evtfoid join pg_catalog.pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public','private') order by 1;
-- Los relojes entran apagados; encender.sql prende los que estaban activos.
\o :sal/relojes.sql
select format('select cron.alter_job(cron.schedule(%L, %L, %L), active => false);', jobname, schedule, command) from cron.job order by jobname;
\o :sal/encender.sql
select format('select cron.alter_job(jobid, active => true) from cron.job where jobname = %L;', jobname) from cron.job where active order by jobname;
\o :sal/roles.sql
select format('CREATE ROLE %I;', rolname) from pg_catalog.pg_roles where rolname !~ '^pg_' order by rolname;
select format('GRANT %I TO %I;', r.rolname, m.rolname) from pg_catalog.pg_auth_members a join pg_catalog.pg_roles r on r.oid = a.roleid join pg_catalog.pg_roles m on m.oid = a.member order by 1;
-- De consulta: los pone Supabase o su panel. No se vuelven a aplicar solos.
\o :sal/ajustes.csv
copy (select coalesce(d.datname, '-') as base, case when s.setrole = 0 then '-' else s.setrole::regrole::text end as rol, s.setconfig
        from pg_catalog.pg_db_role_setting s left join pg_catalog.pg_database d on d.oid = s.setdatabase order by 1, 2) to stdout csv header;
\o :sal/extensiones.csv
copy (select e.extname, n.nspname, e.extversion from pg_catalog.pg_extension e join pg_catalog.pg_namespace n on n.oid = e.extnamespace order by 1) to stdout csv header;
