-- Vigilante: una base que no es la real no puede llevar escrita la dirección de otra base de la nube (la real, o el staging).
-- Las migraciones traen escrita la de la real. Una base de prueba con esa dirección le llama sola a la real por cada aviso:
-- el 25 dic 2026 fueron unas 25 mil llamadas en un día desde las bases que levanta GitHub, contra unas 800 de verdad.
-- Mira las funciones y los relojes. Si encuentra una, sale con error y dice cuál. Solo lee. NUNCA se corre en la real.
-- Lo usan ci/supabase-local.sh (permitida vacía: ninguna dirección de la nube) y staging.yml (solo la del staging).
-- Variable (psql -v): permitida = referencia de la única base de la nube que puede salir, o vacía.
select set_config('sin_ajena.permitida', :'permitida', false) \gset
do $$
declare
  v_permitida text := current_setting('sin_ajena.permitida');
  v_malas text;
begin
  select string_agg(distinct x.donde, ', ') into v_malas
  from (
    select 'función ' || p.oid::regprocedure::text as donde, pg_get_functiondef(p.oid) as texto
      from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind in ('f', 'p') and s.nspname in ('public', 'private')
    union all
    select 'reloj ' || coalesce(jobname, jobid::text), command from cron.job
  ) x
  cross join lateral regexp_matches(x.texto, '([a-z0-9]{20})\.(?:[a-z]+\.)?supabase\.(?:co|in)\M', 'g') as m
  where m[1] <> v_permitida;
  if v_malas is not null then
    raise exception 'Esta base de prueba lleva escrita la dirección de otra base de la nube y le llamaría: %', v_malas;
  end if;
  raise notice 'Ninguna función ni reloj apunta a otra base de la nube.';
end $$;
