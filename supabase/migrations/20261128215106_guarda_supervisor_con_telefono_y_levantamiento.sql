-- 1) guard_context: los supervisores del sitio salen primero los que tienen teléfono
--    (la app del guarda muestra el primero; antes salía "Supervisor Demo" sin teléfono).
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.guard_context'::regproc);
  if position('order by sp.full_name), ''[]''::jsonb)
                        from public.supervisor_sites ss' in d) = 0 then
    raise exception 'guard_context cambió: revisar a mano';
  end if;
  d := replace(d, 'order by sp.full_name), ''[]''::jsonb)
                        from public.supervisor_sites ss',
                  'order by (sp.phone is null), sp.full_name), ''[]''::jsonb)
                        from public.supervisor_sites ss');
  execute d;
end $mig$;

-- 2) Levantamiento de seguridad: lo guardan el admin o el supervisor del sitio, también en un
--    sitio ya aprobado (antes solo se editaba dentro de "Editar sitio", que el supervisor no
--    puede abrir en un sitio aprobado). Solo claves conocidas, valores texto o lista de texto.
create or replace function public.save_site_survey(p_site uuid, p_survey jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  v_clean jsonb := '{}'::jsonb;
  k text; v jsonb;
  v_keys text[] := array['tipo','accesos_peatonales','accesos_vehiculares','perimetro','proteccion','iluminacion',
    'camaras','garita','energia','senal','riesgo','incidentes','proveedores','pnc','emergencias','horario','observaciones'];
begin
  select * into v_site from public.sites where id = p_site;
  if not found or not coalesce(
       private.is_admin_of(v_site.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'No tiene permiso para el levantamiento de este sitio.' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_survey, '{}'::jsonb)) <> 'object' then
    raise exception 'Levantamiento inválido.' using errcode = '22023';
  end if;
  for k, v in select * from jsonb_each(coalesce(p_survey, '{}'::jsonb)) loop
    continue when not (k = any(v_keys));
    if jsonb_typeof(v) = 'string' then
      v_clean := v_clean || jsonb_build_object(k, left(v #>> '{}', 1000));
    elsif jsonb_typeof(v) = 'array' then
      v_clean := v_clean || jsonb_build_object(k,
        (select coalesce(jsonb_agg(left(x, 100)), '[]'::jsonb)
           from (select jsonb_array_elements_text(v) x limit 20) t));
    end if;
  end loop;
  update public.sites set survey = v_clean where id = p_site;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_site.company_id, (select auth.uid()), 'site_survey_saved', v_site.name);
end $$;
revoke all on function public.save_site_survey(uuid, jsonb) from public, anon;
grant execute on function public.save_site_survey(uuid, jsonb) to authenticated;
