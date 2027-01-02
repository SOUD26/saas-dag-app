-- Asignar sitios a un supervisor (antes solo quedaba asignado a los sitios que él mismo proponía)
-- y mensajes claros al guardar números de emergencia.

-- Lista completa de sitios de un supervisor: reemplaza la asignación (solo admin de la empresa o súper admin).
create or replace function public.set_supervisor_sites(p_supervisor uuid, p_site_ids uuid[])
returns int
language plpgsql security definer set search_path = ''
as $$
declare
  v_company uuid;
  v_name text;
  v_ids uuid[] := coalesce(p_site_ids, '{}');
  v_bad int;
  v_added text;
  v_removed text;
begin
  select company_id, full_name into v_company, v_name
    from public.profiles where id = p_supervisor and role = 'supervisor';
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select count(*) into v_bad from unnest(v_ids) x
   where not exists (select 1 from public.sites s where s.id = x and s.company_id = v_company);
  if v_bad > 0 then
    raise exception 'Hay sitios que no son de esta empresa.' using errcode = '22023';
  end if;

  select string_agg(s.name, ', ' order by s.name) into v_removed
    from public.supervisor_sites ss join public.sites s on s.id = ss.site_id
   where ss.supervisor_id = p_supervisor and not (ss.site_id = any(v_ids));
  select string_agg(s.name, ', ' order by s.name) into v_added
    from public.sites s
   where s.id = any(v_ids)
     and not exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p_supervisor and ss.site_id = s.id);

  delete from public.supervisor_sites where supervisor_id = p_supervisor and not (site_id = any(v_ids));
  insert into public.supervisor_sites (supervisor_id, site_id, company_id)
  select p_supervisor, x, v_company from unnest(v_ids) x
   where not exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p_supervisor and ss.site_id = x);

  if v_added is not null or v_removed is not null then
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_company, (select auth.uid()), 'supervisor_sites_set', p_supervisor,
            coalesce(v_name, 'Supervisor') || coalesce(' · agregó: ' || v_added, '') || coalesce(' · quitó: ' || v_removed, ''));
  end if;
  return (select count(*) from public.supervisor_sites where supervisor_id = p_supervisor)::int;
end $$;
revoke all on function public.set_supervisor_sites(uuid, uuid[]) from public, anon;
grant execute on function public.set_supervisor_sites(uuid, uuid[]) to authenticated;

-- Lo mismo desde la ficha del sitio: qué supervisores lo ven.
create or replace function public.set_site_supervisors(p_site uuid, p_supervisor_ids uuid[])
returns int
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  v_ids uuid[] := coalesce(p_supervisor_ids, '{}');
  v_bad int;
  v_added text;
  v_removed text;
begin
  select * into v_site from public.sites where id = p_site;
  if not found or not coalesce(private.is_admin_of(v_site.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select count(*) into v_bad from unnest(v_ids) x
   where not private.profile_in(x, v_site.company_id, 'supervisor');
  if v_bad > 0 then
    raise exception 'Hay personas que no son supervisores de esta empresa.' using errcode = '22023';
  end if;

  select string_agg(p.full_name, ', ' order by p.full_name) into v_removed
    from public.supervisor_sites ss join public.profiles p on p.id = ss.supervisor_id
   where ss.site_id = p_site and not (ss.supervisor_id = any(v_ids));
  select string_agg(p.full_name, ', ' order by p.full_name) into v_added
    from public.profiles p
   where p.id = any(v_ids)
     and not exists (select 1 from public.supervisor_sites ss where ss.site_id = p_site and ss.supervisor_id = p.id);

  delete from public.supervisor_sites where site_id = p_site and not (supervisor_id = any(v_ids));
  insert into public.supervisor_sites (supervisor_id, site_id, company_id)
  select x, p_site, v_site.company_id from unnest(v_ids) x
   where not exists (select 1 from public.supervisor_sites ss where ss.site_id = p_site and ss.supervisor_id = x);

  if v_added is not null or v_removed is not null then
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_site.company_id, (select auth.uid()), 'site_supervisors_set',
            v_site.name || coalesce(' · agregó: ' || v_added, '') || coalesce(' · quitó: ' || v_removed, ''));
  end if;
  return (select count(*) from public.supervisor_sites where site_id = p_site)::int;
end $$;
revoke all on function public.set_site_supervisors(uuid, uuid[]) from public, anon;
grant execute on function public.set_site_supervisors(uuid, uuid[]) to authenticated;

-- Supervisores de un sitio (para la ficha del sitio; admin del sitio o el mismo supervisor).
create or replace function public.site_supervisors(p_site uuid)
returns table (id uuid, full_name text, phone text, active boolean)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.full_name, p.phone, p.active
    from public.supervisor_sites ss
    join public.profiles p on p.id = ss.supervisor_id
    join public.sites s on s.id = ss.site_id
   where ss.site_id = p_site
     and coalesce(private.is_admin_of(s.company_id) or private.sees_site(s.id), false)
   order by p.full_name
$$;
revoke all on function public.site_supervisors(uuid) from public, anon;
grant execute on function public.site_supervisors(uuid) to authenticated;

-- Números de emergencia: mismo contrato, pero valida antes de guardar y explica qué está mal.
create or replace function public.save_site_emergency(p_site_id uuid, p_items jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  it jsonb;
  i int := 0;
  v_phone text;
  v_label text;
  v_kind text;
begin
  select * into v_site from public.sites where id = p_site_id;
  if not found or not coalesce(
       private.is_admin_of(v_site.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'No tiene permiso para cambiar los números de este sitio.' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_items, '[]'::jsonb)) > 20 then
    raise exception 'Máximo 20 números por sitio.' using errcode = '22023';
  end if;
  update public.site_emergency_numbers set active = false where site_id = p_site_id and active;
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    v_kind := case when it ->> 'kind' in ('police', 'fire', 'medical', 'client', 'other') then it ->> 'kind' else 'other' end;
    v_label := left(coalesce(private.norm_text(it ->> 'label'), ''), 80);
    if length(v_label) < 2 then
      v_label := case v_kind when 'police' then 'Policía' when 'fire' then 'Bomberos' when 'medical' then 'Hospital'
                             when 'client' then 'Encargado del cliente' else 'Contacto' end;
    end if;
    v_phone := regexp_replace(coalesce(it ->> 'phone', ''), '[^0-9+]', '', 'g');
    v_phone := left(v_phone, 1) || replace(substr(v_phone, 2), '+', '');
    if v_phone !~ '^\+?[0-9]{3,15}$' then
      raise exception '"%": escriba un solo número, de 3 a 15 dígitos (si son dos números, agregue otra fila).', v_label
        using errcode = '22023';
    end if;
    insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone, sort_order, created_by)
    values (v_site.company_id, p_site_id, v_kind, v_label, v_phone, i, (select auth.uid()));
    i := i + 1;
  end loop;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_site.company_id, (select auth.uid()), 'site_emergency_saved', v_site.name || ' · ' || i || ' números');
end $$;
revoke all on function public.save_site_emergency(uuid, jsonb) from public, anon;
grant execute on function public.save_site_emergency(uuid, jsonb) to authenticated;
