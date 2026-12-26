-- Una base que no es la real no le llama a la real: ci/sin-direccion-ajena.sql (D, con TODAS las migraciones de este PR) y el
-- candado de la base local, supabase/local/prelude.sql (C). El cambio de dirección antes de migrar lo prueba
-- ci/barrera/base-local-prueba.sh. Se corre desde la raíz del repositorio. Los errores que salen son los que se esperan: el
-- vigilante y el candado avisan con un error. Pasa si todas las líneas del INFORME terminan en "ok".
\set ON_ERROR_STOP off
\set real tkjgavqmiyinhnvvckvo
\set stg aaaaaaaaaaaaaaaaaaaa
\echo INFORME
\set permitida :stg
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D1 en staging, una función con la dirección de la real: el vigilante frena: ok'
\else
  \echo 'D1 en staging, una función con la dirección de la real: el vigilante frena: FALLA'
\endif
\set permitida :real
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D2 la única dirección permitida no frena: FALLA'
\else
  \echo 'D2 la única dirección permitida no frena: ok'
\endif
\set permitida ''
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D3 en una base local no vale ninguna dirección de la nube: ok'
\else
  \echo 'D3 en una base local no vale ninguna dirección de la nube: FALLA'
\endif
\set permitida :real
select cron.schedule('reloj-malo', '30 seconds', 'select net.http_post(''https://aaaaaaaaaaaaaaaaaaaa.supabase.co/x'')') \gset
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D4 un reloj que lleva otra dirección en su comando también frena: ok'
\else
  \echo 'D4 un reloj que lleva otra dirección en su comando también frena: FALLA'
\endif
select cron.unschedule('reloj-malo') \gset
create function private.prueba_otra_forma() returns text language sql as $$ select 'https://aaaaaaaaaaaaaaaaaaaa.functions.supabase.co/x' $$;
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D5 la otra forma de la dirección (functions.supabase.co) también frena: ok'
\else
  \echo 'D5 la otra forma de la dirección (functions.supabase.co) también frena: FALLA'
\endif
drop function private.prueba_otra_forma();

-- El candado de la base local, cargado tal como lo carga ci/supabase-local.sh.
\ir ../local/prelude.sql
\if :ERROR
  \echo 'C0 el candado de la base local carga sin error: FALLA'
\else
  \echo 'C0 el candado de la base local carga sin error: ok'
\endif
create function private.prueba_limpia() returns text language sql as $$ select 'https://base-de-prueba.invalid/functions/v1/x' $$;
\if :ERROR
  \echo 'C1 con el candado entra una función limpia: FALLA'
\else
  \echo 'C1 con el candado entra una función limpia: ok'
\endif
create function private.prueba_mala() returns text language sql as $$ select 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co/x' $$;
select :'SQLSTATE' = 'P0001' as frena \gset
\if :frena
  \echo 'C2 el candado rechaza una función con una dirección de la nube: ok'
\else
  \echo 'C2 el candado rechaza una función con una dirección de la nube: FALLA'
\endif
create function private.prueba_mala_2() returns text language sql as $$ select 'https://aaaaaaaaaaaaaaaaaaaa.functions.supabase.co/x' $$;
select :'SQLSTATE' = 'P0001' as frena \gset
\if :frena
  \echo 'C3 el candado rechaza la otra forma de la dirección: ok'
\else
  \echo 'C3 el candado rechaza la otra forma de la dirección: FALLA'
\endif
create or replace function private.prueba_limpia() returns text language sql as $$ select 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co/x' $$;
select :'SQLSTATE' = 'P0001' as frena \gset
\if :frena
  \echo 'C4 el candado rechaza cambiar una función limpia por una mala: ok'
\else
  \echo 'C4 el candado rechaza cambiar una función limpia por una mala: FALLA'
\endif
create procedure private.prueba_mala_3() language plpgsql as $$ begin perform 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co/x'; end $$;
select :'SQLSTATE' = 'P0001' as frena \gset
\if :frena
  \echo 'C5 el candado rechaza un procedimiento con una dirección de la nube: ok'
\else
  \echo 'C5 el candado rechaza un procedimiento con una dirección de la nube: FALLA'
\endif
select case when count(*) = 1 then 'C6 de las cinco solo quedó la limpia: ok' else 'C6 de las cinco solo quedó la limpia: FALLA' end
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace
 where s.nspname = 'private' and p.proname like 'prueba\_%' and p.prosrc like '%base-de-prueba.invalid%'
   and not exists (select 1 from pg_proc q where q.proname like 'prueba\_mala%') \g (format=unaligned tuples_only)
