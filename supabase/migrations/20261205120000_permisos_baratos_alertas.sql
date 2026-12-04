-- Parte 0 de la optimización: permisos de lectura baratos en las tablas de alertas.
-- Antes: cada política llamaba por CADA fila a user_role(), is_admin_of() y sees_site() (cada una busca en profiles
-- y companies). Medido como supervisor con 102 alertas: 290 ms por consulta. Ahora la persona, su empresa y sus sitios
-- se calculan UNA vez por consulta (subselect sin referencia a la fila = "initplan"): 1,9 ms en la prueba equivalente.
-- Las reglas de quién ve qué NO cambian; solo cómo se calculan. No toca datos ni columnas.

-- Empresa de la que la persona es administradora (null si no es company_admin activo).
create or replace function private.my_admin_company()
returns uuid language sql stable security definer set search_path = ''
as $$
  select p.company_id from public.profiles p
    join public.companies c on c.id = p.company_id
   where p.id = (select auth.uid()) and p.active and c.active and p.role = 'company_admin'
$$;

-- Sitios que ve la persona como supervisor activo (arreglo vacío si no lo es).
create or replace function private.my_supervised_sites()
returns uuid[] language sql stable security definer set search_path = ''
as $$
  select coalesce(array_agg(ss.site_id), '{}'::uuid[])
    from public.profiles p
    left join public.companies c on c.id = p.company_id
    join public.supervisor_sites ss on ss.supervisor_id = p.id
    join public.sites s on s.id = ss.site_id
   where p.id = (select auth.uid()) and p.active and (p.company_id is null or c.active)
     and p.role = 'supervisor'
$$;

revoke all on function private.my_admin_company() from public, anon;
revoke all on function private.my_supervised_sites() from public, anon;
grant execute on function private.my_admin_company() to authenticated;
grant execute on function private.my_supervised_sites() to authenticated;

-- alerts: se fusionan las dos políticas de lectura en una.
drop policy if exists alerts_select on public.alerts;
drop policy if exists alerts_select_monitor on public.alerts;
create policy alerts_select on public.alerts for select to authenticated using (
  (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
);

drop policy if exists alert_case_events_select on public.alert_case_events;
create policy alert_case_events_select on public.alert_case_events for select to authenticated using (
  (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
);

-- alert_messages: se conserva igual la regla "el guarda de la alerta" (con la misma lectura de alerts).
drop policy if exists alert_messages_select on public.alert_messages;
create policy alert_messages_select on public.alert_messages for select to authenticated using (
  (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
  or exists (select 1 from public.alerts al
              where al.id = alert_messages.alert_id and al.guard_id = (select auth.uid()))
);

drop policy if exists case_consequences_select on public.case_consequences;
create policy case_consequences_select on public.case_consequences for select to authenticated using (
  guard_id = (select auth.uid())
  or (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
);

-- panic_events: el súper admin NO entra por aquí (igual que antes); el administrador, el supervisor y la central sí.
drop policy if exists panic_events_select on public.panic_events;
drop policy if exists panic_events_select_monitor on public.panic_events;
create policy panic_events_select on public.panic_events for select to authenticated using (
  sender_id = (select auth.uid())
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
);
