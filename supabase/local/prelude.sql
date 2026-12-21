-- SOLO BASE LOCAL DE PRUEBA. Lo que el Supabase en la nube ya trae y el local no, y que las migraciones dan por existente.
-- El CI lo copia como primera migración SOLO dentro de su equipo (no va en supabase/migrations ni se aplica a staging/real).
create or replace function public.rls_auto_enable() returns void language sql as $$ select $$;
