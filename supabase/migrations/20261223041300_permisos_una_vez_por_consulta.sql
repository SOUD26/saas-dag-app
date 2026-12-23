-- Permisos de lectura: se preguntan UNA vez por consulta, no una vez por fila (PR 8 del plan de arreglos, H-17).
--
-- Causa (medida 2026-12-23 en la base real, solo lectura): en 53 políticas de lectura la regla llama una función de
-- permiso por cada fila (private.is_admin_of, private.sees_site, private.user_role...). Cada llamada vuelve a leer
-- el perfil y la empresa: cerca de 1 ms por fila. Contar la bitácora de cambios (3.410 filas) tarda 3,9 s; la
-- bitácora del sitio (2.100 filas) 2,2 s; las verificaciones (454) 0,4 s. Las tablas corregidas el 4 y el 19 de
-- diciembre (alertas, turnos) tardan 4 ms con las mismas filas. Pedir "las últimas 100" cuesta lo mismo que
-- pedirlas todas, porque el permiso se revisa antes de ordenar. Crece con el historial, no con los usuarios.
--
-- Qué cambia: SOLO la forma de preguntar. Cada política pregunta quién es la persona una vez ("(select ...)") y
-- compara cada fila con esa respuesta. NO cambia ninguna regla ni lo que ve ningún rol:
--   · private.is_admin_of(company_id)  =  súper admin, o company_id = private.my_admin_company()
--   · private.sees_site(site_id)       =  site_id está en private.my_sites()            (función nueva)
--   · private.supervises_guard(id)     =  id está en private.my_supervised_guards()     (función nueva)
--   · private.user_role(), user_company(), user_client(), monitor_company(): las mismas, dentro de "(select ...)"
-- Las reglas siguen teniendo un solo dueño (sees_site, supervises_guard, is_admin_of). Las dos funciones nuevas
-- son la misma regla dicha "para todos los sitios a la vez"; supabase/tests/permisos_una_vez_por_consulta.sql
-- las compara con su dueña persona por persona, y compara cada política nueva con su texto anterior.
--
-- Qué NO se toca: las reglas de escritura (WITH CHECK), las funciones dueñas, Condominios (site_units, site_areas,
-- site_notices, unit_members, visit_passes, works_permits) y las fichas de personal (documents, staff_records,
-- face_templates: su regla lee la ficha de OTRA persona y no crece con el historial).

-- Cambiar una política toma el candado exclusivo de su tabla y lo guarda hasta que termina la migración. Por eso:
--   · El orden importa. clients, guard_sites, supervisor_sites, sites, profiles y companies son las tablas que lee
--     CADA pregunta de permiso (user_role, sees_site, my_admin_company...), también las del pánico y sus relojes.
--     Van AL FINAL y en ese orden: su candado dura milisegundos y nadie queda esperando una de ellas mientras la
--     migración espera otra tabla (no hay bloqueo cruzado). El índice va primero. Una política nueva de otra tabla
--     se agrega ANTES del bloque final.
--   · Si una consulta larga tiene ocupada una tabla, la migración no espera con otras tomadas: a los 3 s falla
--     entera, no cambia nada y se relanza el job "Aplicar migraciones".
set local lock_timeout = '3s';

-- Índice que falta (medido en la base real): public.alert_unread, que cada pantalla del personal pregunta cada pocos
-- segundos (53.000 llamadas, 100 ms de media), busca los mensajes de guardas de las últimas 24 h y hoy recorre el
-- índice entero de mensajes (alert_id, created_at): 900 páginas para no encontrar ninguno. Crece con cada mensaje.
create index if not exists alert_messages_guard_recent_idx
  on public.alert_messages (created_at) where author_role = 'guard';

-- Los sitios que ve quien pregunta: la misma regla que private.sees_site, para todos los sitios de una vez.
create or replace function private.my_sites() returns uuid[]
language sql stable security definer set search_path = '' as $$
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
    select s.id from yo join public.supervisor_sites ss on ss.supervisor_id = yo.id
                    join public.sites s on s.id = ss.site_id
     where yo.role = 'supervisor'
    union all
    select s.id from yo join public.guard_sites gs on gs.guard_id = yo.id and gs.active
                    join public.sites s on s.id = gs.site_id
     where yo.role = 'guard'
    union all
    select s.id from yo join public.sites s on s.client_id = yo.client_id
     where yo.role = 'client' and yo.company_id is not null
       and exists (select 1 from public.clients cl where cl.id = yo.client_id and cl.active)) x
$$;
revoke all on function private.my_sites() from public, anon;
grant execute on function private.my_sites() to authenticated;

-- Los guardas que supervisa quien pregunta: la misma regla que private.supervises_guard, de una vez.
create or replace function private.my_supervised_guards() returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct gs.guard_id), '{}'::uuid[])
    from public.guard_sites gs
    join public.supervisor_sites ss on ss.site_id = gs.site_id
   where gs.active
     and ss.supervisor_id = (select auth.uid())
     and (select private.user_role()) = 'supervisor'
$$;
revoke all on function private.my_supervised_guards() from public, anon;
grant execute on function private.my_supervised_guards() to authenticated;

-- Nota: devices_select, site_contacts_select, site_implements_select, site_posts_select y sites_select comparan
-- con my_sites() también para el súper admin (para él, todos los sitios). No llevan el atajo "es súper admin": con
-- el atajo vería además las filas sin sitio o de un sitio que ya no existe, que hoy no ve (la prueba lo frena).
-- Las tablas que NO lee ninguna pregunta de permiso.
alter policy access_entries_select on public.access_entries using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy arrival_marks_select on public.arrival_marks using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[]))
   or (select private.monitor_company()) = company_id);
alter policy audit_select on public.audit_log using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy case_consequence_events_select on public.case_consequence_events using (
      guard_id = (select auth.uid())
   or (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and (site_id is not null) and site_id = any((select private.my_sites())::uuid[])));
alter policy company_alert_engine_select on public.company_alert_engine using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy modules_select on public.company_modules using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.user_company()));
alter policy modules_write on public.company_modules using (
      (select private.user_role()) = 'super_admin');
alter policy subscriptions_super_admin on public.company_subscriptions using (
      (select private.user_role()) = 'super_admin');
alter policy devices_select on public.devices using (
      (((select private.user_role()) <> 'client') and site_id = any((select private.my_sites())::uuid[])));
alter policy devices_write on public.devices using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy document_snoozes_select on public.document_snoozes using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy document_types_select on public.document_types using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.user_company()));
alter policy gate_sessions_select on public.gate_sessions using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy gatekeepers_select on public.gatekeepers using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy guard_repeat_reviews_select on public.guard_repeat_reviews using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy guard_temp_assignments_select on public.guard_temp_assignments using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[]))
   or (select private.monitor_company()) = company_id);
alter policy implement_types_select on public.implement_types using (
      (select private.user_role()) = 'super_admin'
   or ((company_id = (select private.user_company())) and ((select private.user_role()) in ('company_admin', 'supervisor', 'guard'))));
alter policy incident_reports_select on public.incident_reports using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[]))
   or guard_id = (select auth.uid()));
alter policy late_arrival_seen_select on public.late_arrival_seen using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[]))
   or (select private.monitor_company()) = company_id);
alter policy monitor_events_select on public.monitor_events using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy monitor_gaps_select on public.monitor_gaps using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or company_id = (select private.monitor_company()));
alter policy monitor_shifts_select on public.monitor_shifts using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or user_id = (select auth.uid()));
alter policy patrol_points_select on public.patrol_points using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy patrol_post_settings_select on public.patrol_post_settings using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy patrol_rounds_select on public.patrol_rounds using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy patrol_scans_select on public.patrol_scans using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy patrol_settings_select on public.patrol_settings using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy permissions_select on public.permissions using (
      (select private.user_role()) is not null);
alter policy photo_points_select on public.photo_points using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) in ('supervisor', 'guard')) and site_id = any((select private.my_sites())::uuid[])));
alter policy photo_settings_select on public.photo_settings using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy photo_tasks_select on public.photo_tasks using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy post_handovers_select on public.post_handovers using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[]))
   or ((actor_id = (select auth.uid())) and ((select private.user_role()) is not null)));
alter policy shift_coverages_select on public.shift_coverages using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy verif_select on public.shift_verifications using (
      (((select private.user_role()) is not null) and (((select private.user_role()) = 'super_admin' or company_id = (select private.my_admin_company())) or (guard_id = (select auth.uid())) or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])))));
alter policy site_contacts_select on public.site_contacts using (
      (((select private.user_role()) in ('super_admin', 'company_admin', 'supervisor')) and site_id = any((select private.my_sites())::uuid[])));
alter policy site_emergency_select on public.site_emergency_numbers using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) in ('supervisor', 'guard')) and site_id = any((select private.my_sites())::uuid[])));
alter policy site_implements_select on public.site_implements using (
      (((select private.user_role()) in ('super_admin', 'company_admin', 'supervisor')) and site_id = any((select private.my_sites())::uuid[])));
alter policy site_log_select on public.site_log using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[]))
   or (((select private.user_role()) = 'guard') and site_id = any((select private.my_sites())::uuid[]) and (happened_at > (now() - '3 days'::interval)) and private.guard_sees_log(category)));
alter policy site_posts_select on public.site_posts using (
      (((select private.user_role()) in ('super_admin', 'company_admin', 'supervisor', 'guard')) and site_id = any((select private.my_sites())::uuid[])));
alter policy terms_acceptances_select on public.terms_acceptances using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy uperm_select on public.user_permissions using (
      user_id = (select auth.uid())
   or (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy visitor_companies_select on public.visitor_companies using (
      (select private.user_role()) = 'super_admin'
   or ((company_id = (select private.user_company())) and ((select private.user_role()) in ('company_admin', 'supervisor', 'guard'))));

-- AL FINAL y en este orden: las seis tablas que lee cada pregunta de permiso (ver arriba).
alter policy clients_select on public.clients using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or (((select private.user_role()) = 'client') and (id = (select private.user_client()))));
alter policy clients_write on public.clients using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy guard_sites_select on public.guard_sites using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or guard_id = (select auth.uid())
   or (((select private.user_role()) = 'supervisor') and site_id = any((select private.my_sites())::uuid[])));
alter policy guard_sites_write on public.guard_sites using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy supervisor_sites_select on public.supervisor_sites using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or supervisor_id = (select auth.uid()));
alter policy supervisor_sites_write on public.supervisor_sites using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy sites_select on public.sites using (
      id = any((select private.my_sites())::uuid[]));
alter policy sites_write on public.sites using (
      (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company()));
alter policy profiles_select on public.profiles using (
      id = (select auth.uid())
   or (select private.user_role()) = 'super_admin'
   or company_id = (select private.my_admin_company())
   or id = any((select private.my_supervised_guards())::uuid[]));
alter policy companies_select on public.companies using (
      (select private.user_role()) = 'super_admin'
   or id = (select private.user_company()));
alter policy companies_write on public.companies using (
      (select private.user_role()) = 'super_admin');
