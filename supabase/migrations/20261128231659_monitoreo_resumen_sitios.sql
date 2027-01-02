-- La central de monitoreo ve el mismo resumen por sitio que el supervisor (de turno, puntualidad,
-- relevo, alertas, números de emergencia, reportes con foto), de TODOS los sitios activos de su
-- empresa. Nunca datos de visitas: 'inside' va vacío para monitoreo.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.supervisor_overview()'::regprocedure);
  if position('v_role not in (''supervisor'', ''company_admin'', ''super_admin'')' in d) = 0
     or position('where coalesce(private.sees_site(s.id), false)' in d) = 0
     or position('''inside'', case when s.visitor_control then' in d) = 0 then
    raise exception 'supervisor_overview cambió: revisar a mano';
  end if;
  d := replace(d, 'v_role not in (''supervisor'', ''company_admin'', ''super_admin'')',
                  'v_role not in (''supervisor'', ''company_admin'', ''super_admin'', ''monitoreo'')');
  d := replace(d, 'where coalesce(private.sees_site(s.id), false)',
                  'where coalesce(private.sees_site(s.id), false)
       or (v_role = ''monitoreo'' and s.company_id = private.monitor_company() and s.active and s.status = ''approved'')');
  d := replace(d, '''inside'', case when s.visitor_control then',
                  '''inside'', case when s.visitor_control and v_role <> ''monitoreo'' then');
  execute d;
end $mig$;
