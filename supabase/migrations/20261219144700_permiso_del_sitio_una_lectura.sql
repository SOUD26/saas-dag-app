-- "¿Esta persona ve este sitio?" (private.sees_site) con UNA lectura en vez de cuatro.
--
-- Causa (medida 2026-12-19 en la base real): la lista de turnos con 685 turnos tarda 1,4 s y casi todo es
-- private.shift_log_counts llamando private.sees_site una vez por turno (~2 ms). sees_site preguntaba el rol hasta
-- cuatro veces por llamada (user_role dos veces dentro de is_admin_of, user_company, y otra vez por cada rama); cada
-- pregunta es otra función que vuelve a leer el perfil y la empresa. La misma función la usan unas 100 políticas y
-- funciones: todas pagaban lo mismo.
--
-- Qué cambia: sees_site lee el perfil de quien pregunta UNA vez, junto con el sitio, y decide ahí. NO cambia la regla:
--   · persona activa y, si pertenece a una empresa, empresa activa            (lo mismo que private.user_role)
--   · súper admin: todos los sitios; admin: los sitios de su empresa           (lo mismo que private.is_admin_of)
--   · supervisor: los sitios que supervisa; guarda: los sitios donde está asignado y activo
--   · cliente: los sitios de su cliente, con cliente y empresa activos        (lo mismo que private.user_client)
-- La prueba supabase/tests/permiso_del_sitio_una_lectura.sql compara esta función, rol por rol y sitio por sitio, con
-- la regla armada con private.user_role / is_admin_of / user_client: si alguien cambia una de esas y no esta (o al
-- revés), la prueba falla. No se toca ninguna política ni ninguna otra función.
create or replace function private.sees_site(p_site uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
      from public.sites s
      join public.profiles p on p.id = (select auth.uid())
      left join public.companies c on c.id = p.company_id
     where s.id = p_site
       and p.active and (p.company_id is null or c.active)
       and (p.role = 'super_admin'
            or (p.role = 'company_admin' and p.company_id = s.company_id)
            or (p.role = 'supervisor' and exists (
                  select 1 from public.supervisor_sites ss
                   where ss.site_id = s.id and ss.supervisor_id = p.id))
            or (p.role = 'guard' and exists (
                  select 1 from public.guard_sites gs
                   where gs.site_id = s.id and gs.guard_id = p.id and gs.active))
            or (p.role = 'client' and s.client_id is not null and s.client_id = p.client_id
                and p.company_id is not null
                and exists (select 1 from public.clients cl where cl.id = p.client_id and cl.active))))
$$;
