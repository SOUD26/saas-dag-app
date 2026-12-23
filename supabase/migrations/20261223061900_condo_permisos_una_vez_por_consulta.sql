-- Condominios: los permisos de lectura se preguntan UNA vez por consulta, no una vez por fila.
-- (Isaac, 2026-12-23. Misma causa y misma técnica que 20261223041300, que solo tocó Seguridad.)
--
-- CAUSA. Las 7 reglas de lectura de Condominios llamaban private.manages_residents(site_id),
-- private.is_unit_member(unit_id) o private.is_admin_of(company_id) por cada fila. Cada llamada vuelve a leer el
-- perfil, la empresa y el sitio. Medido en la réplica local con 2.000 casas, como administrador: listar las casas
-- 0,45 s y los pases 0,41 s; con esta migración, 0,004 s. El costo subía con el tamaño del condominio.
--
-- CORRECCIÓN. Dos funciones propias del módulo responden una vez por consulta con la lista completa, y la regla
-- solo compara la fila contra esa lista:
--   private.condo_my_managed_sites()  = los sitios donde private.manages_residents(sitio) es verdad
--   private.condo_my_units()          = las casas donde private.is_unit_member(casa) es verdad
-- Las dueñas de la regla siguen siendo manages_residents e is_unit_member (las usan las funciones que escriben).
-- La prueba supabase/tests/condo_permisos_una_vez_por_consulta.sql falla si una lista deja de coincidir con su
-- dueña, y compara cada regla nueva con su texto anterior, persona por persona y fila por fila.
--
-- NADIE VE NADA DISTINTO. Solo cambia USING de 7 políticas de lectura. No cambia ninguna función existente, ninguna
-- escritura y nada de Seguridad.
--
-- CANDADOS (misma regla que 20261223041300, ver docs/estabilidad.md): "alter policy" toma el candado exclusivo de
-- la tabla hasta que la migración termina. Primero van las tablas que ninguna pregunta de permiso lee
-- (visit_passes, works_permits, site_notices) y AL FINAL las que sí se leen al decidir un permiso: site_areas y
-- site_units (private.notice_targets_unit) y unit_members (private.is_unit_member y los avisos). Si una tabla está
-- ocupada más de 3 s, la migración falla entera sin cambiar nada y se relanza el job "Aplicar migraciones".
-- site_units también la leen guard_context (la app del guarda) y private.entry_insert (ingresos de garita): en el
-- peor caso esperan unos segundos mientras se aplica. Conviene fusionar en una hora de poco movimiento.

set local lock_timeout = '3s';

-- Los sitios cuyos residentes administra quien pregunta. Igual que private.manages_residents(sitio), de una vez:
--   súper admin: todos; admin de empresa: los de su empresa; cliente: los de su cliente Y de su empresa,
--   con el cliente activo. Persona o empresa desactivada: ninguno.
create or replace function private.condo_my_managed_sites()
returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  with yo as (
    select p.id, p.role, p.company_id, p.client_id
      from public.profiles p
      left join public.companies c on c.id = p.company_id
     where p.id = (select auth.uid()) and p.active and (p.company_id is null or c.active))
  select coalesce(array_agg(x.id), '{}'::uuid[]) from (
    select s.id from yo join public.sites s on true
     where yo.role = 'super_admin'
    union all
    select s.id from yo join public.sites s on s.company_id = yo.company_id
     where yo.role = 'company_admin'
    union all
    select s.id from yo join public.sites s on s.client_id = yo.client_id and s.company_id = yo.company_id
     where yo.role = 'client'
       and exists (select 1 from public.clients cl where cl.id = yo.client_id and cl.active)) x
$$;

-- Las casas de las que quien pregunta es miembro activo. Igual que private.is_unit_member(casa), de una vez.
create or replace function private.condo_my_units()
returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(m.unit_id), '{}'::uuid[])
    from public.unit_members m
    join public.profiles p on p.id = m.profile_id and p.active
   where m.profile_id = (select auth.uid()) and m.active
$$;

revoke all on function private.condo_my_managed_sites() from public, anon;
revoke all on function private.condo_my_units() from public, anon;
grant execute on function private.condo_my_managed_sites() to authenticated;
grant execute on function private.condo_my_units() to authenticated;

-- Tablas que ninguna pregunta de permiso lee.
alter policy visit_passes_read on public.visit_passes using (
  site_id = any ((select private.condo_my_managed_sites())::uuid[])
  or unit_id = any ((select private.condo_my_units())::uuid[]));

alter policy works_permits_read on public.works_permits using (
  site_id = any ((select private.condo_my_managed_sites())::uuid[])
  or unit_id = any ((select private.condo_my_units())::uuid[]));

-- El aviso dirigido sigue mirando la fila (a qué casas va): esa parte solo corre para las casas de quien pregunta.
alter policy site_notices_read on public.site_notices using (
  site_id = any ((select private.condo_my_managed_sites())::uuid[])
  or exists (
    select 1 from public.unit_members m
      join public.profiles p on p.id = m.profile_id and p.active
     where m.site_id = site_notices.site_id and m.profile_id = (select auth.uid()) and m.active
       and private.notice_targets_unit(site_notices.*, m.unit_id)));

-- AL FINAL y en este orden: las tablas que se leen al decidir un permiso.
alter policy site_areas_read on public.site_areas using (
  site_id = any ((select private.condo_my_managed_sites())::uuid[])
  or exists (select 1 from public.supervisor_sites ss
              where ss.site_id = site_areas.site_id and ss.supervisor_id = (select auth.uid()))
  or exists (select 1 from public.guard_sites gs
              where gs.site_id = site_areas.site_id and gs.guard_id = (select auth.uid()) and gs.active));

-- site_units_read es la regla del personal de Seguridad sobre las casas (admin, supervisor y guarda del sitio).
alter policy site_units_read on public.site_units using (
  (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or exists (select 1 from public.supervisor_sites ss
              where ss.site_id = site_units.site_id and ss.supervisor_id = (select auth.uid()))
  or exists (select 1 from public.guard_sites gs
              where gs.site_id = site_units.site_id and gs.guard_id = (select auth.uid()) and gs.active));

alter policy site_units_read_residents on public.site_units using (
  site_id = any ((select private.condo_my_managed_sites())::uuid[])
  or id = any ((select private.condo_my_units())::uuid[]));

alter policy unit_members_read on public.unit_members using (
  site_id = any ((select private.condo_my_managed_sites())::uuid[])
  or unit_id = any ((select private.condo_my_units())::uuid[]));
