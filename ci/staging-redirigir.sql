-- SOLO STAGING. Las migraciones traen escrita la dirección y la llave pública (anon) de la base REAL
-- dentro de las funciones que avisan a las funciones de servidor (push, pánico, limpieza de fotos).
-- Sin esto, el staging llamaría a las funciones de la base real. Aquí se cambian por las del staging.
-- Es idempotente: se corre después de cada migración al staging. NUNCA se corre en la real.
-- Variables (psql -v): real_ref, stg_ref, stg_anon (psql no las traduce dentro de $$: se pasan por set_config)
select set_config('staging.real_ref', :'real_ref', false), set_config('staging.stg_ref', :'stg_ref', false), set_config('staging.stg_anon', :'stg_anon', false) \gset
do $$
declare
  f record;
  def text;
  nuevo text;
  n int := 0;
begin
  for f in
    select p.oid, p.proname
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname in ('public', 'private')
      and p.prokind in ('f', 'p') -- pg_get_functiondef falla con agregadas (array_agg, etc.)
      and pg_get_functiondef(p.oid) like '%' || current_setting('staging.real_ref') || '.supabase.co%'
  loop
    def := pg_get_functiondef(f.oid);
    nuevo := replace(def, current_setting('staging.real_ref') || '.supabase.co', current_setting('staging.stg_ref') || '.supabase.co');
    nuevo := regexp_replace(nuevo, 'Bearer eyJ[A-Za-z0-9_.-]+', 'Bearer ' || current_setting('staging.stg_anon'), 'g');
    if nuevo <> def then
      execute nuevo;
      n := n + 1;
    end if;
  end loop;
  raise notice 'Funciones redirigidas al staging: %', n;
end $$;
