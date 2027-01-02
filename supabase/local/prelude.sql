-- SOLO BASE LOCAL DE PRUEBA. Lo que el Supabase en la nube ya trae y el local no, y que las migraciones dan por existente.
-- El CI lo copia como primera migración SOLO dentro de su equipo (no va en supabase/migrations ni se aplica a staging/real).
create or replace function public.rls_auto_enable() returns void language sql as $$ select $$;

-- Candado: en una base de prueba no entra NINGUNA función con la dirección de una base de la nube, ni por un instante (los
-- relojes corren desde que la migración los crea). ci/supabase-local.sh la cambia en su copia antes de levantar la base; quien
-- levante una sin pasar por ahí se queda en la primera función que la traiga, en vez de llamarle miles de veces a la real.
create schema solo_local;
create function solo_local.sin_direccion_de_la_nube() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select objid, object_identity from pg_event_trigger_ddl_commands() where object_type in ('function', 'procedure') loop
    if (select prosrc from pg_catalog.pg_proc where oid = r.objid) ~ '[a-z0-9]{20}\.([a-z]+\.)?supabase\.(co|in)\M' then
      raise exception 'La función % lleva la dirección de una base de la nube y esta es una base de prueba: levántela con ci/supabase-local.sh.', r.object_identity;
    end if;
  end loop;
end $$;
create event trigger sin_direccion_de_la_nube on ddl_command_end when tag in ('CREATE FUNCTION', 'CREATE PROCEDURE')
  execute function solo_local.sin_direccion_de_la_nube();
