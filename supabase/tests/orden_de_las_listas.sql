-- El orden de las listas que la app le pide a la base (docs/disenos/orden-de-las-listas.md, C16).
-- La base rechaza la consulta ENTERA si la columna de orden no existe o si quien entra no puede leerla: la persona se
-- queda sin la lista. Una base de mentira no lo ve, por eso se comprueba aquí, contra lo que arman las migraciones.
--
-- Esta es la ÚNICA lista de esas consultas. test/orden_de_listas_test.dart la lee y la compara con el código de lib/:
-- al agregar, quitar o cambiar una consulta con orden (lib/util/orden.dart) se cambia también aquí, un renglón por consulta.
-- Columnas: archivo, tabla o vista, forma, columna de orden, desempate ('' = no lleva).
begin;
create temp table orden_pedido (archivo text, tabla text, forma text, columna text, desempate text) on commit drop;
insert into orden_pedido values
  ('lib/legal/terms_status_panel.dart', 'terms_acceptances', 'primeroLoMasNuevo', 'accepted_at', ''),
  ('lib/panic/panic.dart', 'panic_events', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/panic/panic.dart', 'panic_events', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/panic/panic.dart', 'panic_events', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/panic/panic.dart', 'panic_responders', 'primeroLoMasViejo', 'responded_at', 'user_name'),
  ('lib/panic/panic.dart', 'site_emergency_numbers', 'ordenDeLaEmpresa', 'sort_order', 'id'),
  ('lib/panic/panic_track.dart', 'panic_events', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/admin/admin_data.dart', 'alerts', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/admin/admin_data.dart', 'clients', 'alfabetico', 'name', ''),
  ('lib/screens/admin/admin_data.dart', 'companies', 'alfabetico', 'name', ''),
  ('lib/screens/admin/admin_data.dart', 'guard_repeat_reviews', 'primeroLoMasNuevo', 'reviewed_at', ''),
  ('lib/screens/admin/admin_data.dart', 'permissions', 'alfabetico', 'key', ''),
  ('lib/screens/admin/admin_data.dart', 'profiles', 'alfabetico', 'full_name', ''),
  ('lib/screens/admin/admin_data.dart', 'profiles', 'alfabetico', 'full_name', ''),
  ('lib/screens/admin/admin_data.dart', 'shift_log', 'primeroLoMasNuevo', 'starts_at', ''),
  ('lib/screens/admin/admin_data.dart', 'shift_log', 'primeroLoMasViejo', 'starts_at', 'shift_id'),
  ('lib/screens/admin/admin_data.dart', 'shift_verifications', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/admin/admin_data.dart', 'sites', 'alfabetico', 'name', ''),
  ('lib/screens/admin/client_form.dart', 'sites', 'alfabetico', 'name', ''),
  ('lib/screens/admin/company_license.dart', 'document_snoozes', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/admin/company_license.dart', 'documents', 'primeroLoMasNuevo', 'expires_on', ''),
  ('lib/screens/admin/coverage_page.dart', 'shift_coverages', 'primeroLoMasNuevo', 'started_at', ''),
  ('lib/screens/admin/shift_face_photo.dart', 'shift_events', 'primeroLoMasViejo', 'happened_at', 'id'),
  ('lib/screens/guard/guard_log.dart', 'site_log', 'primeroLoMasNuevo', 'happened_at', ''),
  ('lib/screens/guard/guard_session.dart', 'visitor_companies', 'ordenDeLaEmpresa', 'sort_order', 'name'),
  ('lib/screens/sites/alert_chat.dart', 'alert_messages', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/sites/alert_chat.dart', 'alert_messages', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/sites/case_panel.dart', 'alert_case_events', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/sites/case_panel.dart', 'case_consequence_events', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/sites/close_duty.dart', 'shift_events', 'primeroLoMasNuevo', 'happened_at', ''),
  ('lib/screens/sites/emergency_card.dart', 'site_emergency_numbers', 'ordenDeLaEmpresa', 'sort_order', 'id'),
  ('lib/screens/sites/guard_assign.dart', 'profiles', 'alfabetico', 'full_name', ''),
  ('lib/screens/sites/guard_assign.dart', 'site_posts', 'ordenDeLaEmpresa', 'sort_order', 'name'),
  ('lib/screens/sites/guard_assign.dart', 'site_posts', 'ordenDeLaEmpresa', 'sort_order', 'name'),
  ('lib/screens/sites/patrol.dart', 'patrol_points', 'ordenDeLaEmpresa', 'sort_order', 'created_at'),
  ('lib/screens/sites/patrol.dart', 'patrol_rounds', 'primeroLoMasNuevo', 'due_at', ''),
  ('lib/screens/sites/patrol.dart', 'patrol_scans', 'primeroLoMasViejo', 'scanned_at', 'id'),
  ('lib/screens/sites/patrol.dart', 'site_posts', 'ordenDeLaEmpresa', 'sort_order', 'name'),
  ('lib/screens/sites/photo_reports.dart', 'photo_points', 'ordenDeLaEmpresa', 'sort_order', 'created_at'),
  ('lib/screens/sites/photo_reports.dart', 'photo_tasks', 'primeroLoMasNuevo', 'notify_at', ''),
  ('lib/screens/sites/site_alerts_card.dart', 'alerts', 'primeroLoMasNuevo', 'created_at', ''),
  ('lib/screens/sites/site_data.dart', 'implement_types', 'ordenDeLaEmpresa', 'sort_order', 'name'),
  ('lib/screens/sites/site_data.dart', 'site_contacts', 'primeroLoMasViejo', 'created_at', 'full_name'),
  ('lib/screens/sites/site_data.dart', 'site_implements', 'primeroLoMasViejo', 'created_at', 'id'),
  ('lib/screens/sites/site_data.dart', 'site_posts', 'ordenDeLaEmpresa', 'sort_order', 'name'),
  ('lib/screens/sites/site_data.dart', 'site_units', 'ordenDeLaEmpresa', 'sort_order', 'label'),
  ('lib/screens/sites/site_detail.dart', 'access_entries', 'primeroLoMasNuevo', 'entered_at', ''),
  ('lib/screens/sites/site_detail.dart', 'site_log', 'primeroLoMasNuevo', 'happened_at', ''),
  ('lib/screens/sites/site_supervisors_card.dart', 'profiles', 'alfabetico', 'full_name', ''),
  ('lib/screens/sites/visitor_companies.dart', 'visitor_companies', 'ordenDeLaEmpresa', 'sort_order', 'name'),
  ('lib/screens/sites/visitor_photos.dart', 'access_entries', 'primeroLoMasNuevo', 'entered_at', ''),
  ('lib/screens/super/super_data.dart', 'company_summary', 'alfabetico', 'name', ''),
  ('lib/screens/super/super_data.dart', 'countries', 'alfabetico', 'name', ''),
  ('lib/screens/super/super_data.dart', 'documents', 'primeroLoMasNuevo', 'expires_on', ''),
  ('lib/vista/vista_datos.dart', 'companies', 'alfabetico', 'name', ''),
  ('lib/vista/vista_datos.dart', 'patrol_points', 'ordenDeLaEmpresa', 'sort_order', 'created_at'),
  ('lib/vista/vista_datos.dart', 'patrol_scans', 'primeroLoMasNuevo', 'scanned_at', ''),
  ('lib/vista/vista_datos.dart', 'site_log', 'primeroLoMasNuevo', 'happened_at', ''),
  ('lib/vista/vista_datos.dart', 'sites', 'alfabetico', 'id', '');

do $$
declare r record; v_malas int := 0;
begin
  raise notice '== INFORME: columnas de orden de las listas (C16) ==';
  for r in
    select distinct o.tabla, c.col, to_regclass('public.' || o.tabla) as rel
      from orden_pedido o cross join lateral (values (o.columna), (o.desempate)) c(col)
     where c.col <> '' order by 1, 2
  loop
    if r.rel is null then
      raise notice 'FALLA C16 la tabla o vista % no existe', r.tabla;
      v_malas := v_malas + 1;
    elsif not exists (select 1 from pg_attribute a where a.attrelid = r.rel and a.attname = r.col and a.attnum > 0 and not a.attisdropped) then
      raise notice 'FALLA C16 %.% no existe: la base rechazaría la lista entera', r.tabla, r.col;
      v_malas := v_malas + 1;
    elsif not has_column_privilege('authenticated', r.rel, r.col, 'select') then
      raise notice 'FALLA C16 %.% existe, pero quien entra a la app no puede leerla', r.tabla, r.col;
      v_malas := v_malas + 1;
    else
      raise notice 'C16 %.%: ok', r.tabla, r.col;
    end if;
  end loop;
  if v_malas > 0 then raise exception 'FALLA: % columnas de orden no sirven', v_malas; end if;
end $$;
rollback;
