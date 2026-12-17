-- SOLO STAGING. Los proyectos nuevos de Supabase ya no dan por defecto permiso a anon/authenticated/service_role
-- sobre lo que crea el usuario postgres en public; la base real (más antigua) sí. Para que el staging sea igual
-- que la real, se igualan esos permisos por defecto ANTES de aplicar las migraciones. Idempotente. Nunca en la real.
alter default privileges for role postgres in schema public grant all on functions to anon, authenticated, service_role;
alter default privileges for role postgres in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges for role postgres in schema public grant all on tables to authenticated, service_role;
