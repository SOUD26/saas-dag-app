-- Clientes con ficha completa, sitios del cliente, guardas ↔ sitio y cierre inmediato de la alerta
-- "Sitio sin números de emergencia" (Isaac, 2026-11-28, revisión desde cero).

-- 1) Sitio aprobado con "Cliente nuevo…": el cliente se crea (o se usa el que ya tiene ese nombre).
--    Antes solo quedaba el nombre en proposed_client_name esperando una aprobación que nunca llega
--    cuando el sitio lo crea el administrador (nace aprobado).
create or replace function private.sites_link_client()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_name text;
  v_client uuid;
begin
  if new.status = 'approved' and new.client_id is null then
    v_name := private.norm_text(new.proposed_client_name);
    if v_name is not null then
      select c.id into v_client from public.clients c
       where c.company_id = new.company_id and lower(c.name) = lower(v_name)
       order by c.active desc, c.created_at limit 1;
      if v_client is null then
        insert into public.clients (company_id, name) values (new.company_id, v_name)
        returning id into v_client;
      end if;
      new.client_id := v_client;
    end if;
  end if;
  if new.client_id is not null then
    new.proposed_client_name := null;
  end if;
  return new;
end $$;

create trigger trg_sites_link_client
  before insert or update of client_id, proposed_client_name, status on public.sites
  for each row execute function private.sites_link_client();

-- 2) Ficha del cliente: crear y editar con todos los datos.
create or replace function public.save_client(p_id uuid, p_data jsonb)
returns uuid
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_company uuid;
  v_id uuid;
  v_name text := private.norm_text(p_data ->> 'name');
  v_type text := nullif(btrim(coalesce(p_data ->> 'client_type', '')), '');
  v_nit text := private.norm_nit(p_data ->> 'nit');
  v_phone text := private.norm_phone(p_data ->> 'contact_phone');
  v_email text := private.norm_email(p_data ->> 'contact_email');
  v_start date;
  v_end date;
begin
  if p_id is null then
    v_company := coalesce(private.try_uuid(p_data ->> 'company_id'), private.user_company());
  else
    select company_id into v_company from public.clients where id = p_id;
  end if;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_name is null then
    raise exception 'Escriba el nombre del cliente.' using errcode = '22023';
  end if;
  if v_type is not null and v_type not in ('condominium','residential','office_warehouse','office','retail','industrial','other') then
    raise exception 'Tipo de cliente inválido.' using errcode = '22023';
  end if;
  if v_nit is not null and v_nit !~ '^[0-9]{1,12}[0-9K]$' then
    raise exception 'NIT: escriba solo números (y K al final si la lleva).' using errcode = '22023';
  end if;
  if v_phone is not null and v_phone !~ '^\+?[0-9]{8,15}$' then
    raise exception 'Teléfono del contacto: un solo número de 8 a 15 dígitos.' using errcode = '22023';
  end if;
  if v_email is not null and v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'Correo del contacto: revise que esté bien escrito.' using errcode = '22023';
  end if;
  begin
    v_start := nullif(p_data ->> 'contract_start', '')::date;
    v_end := nullif(p_data ->> 'contract_end', '')::date;
  exception when others then
    raise exception 'Revise las fechas del contrato.' using errcode = '22023';
  end;
  if v_start is not null and v_end is not null and v_end < v_start then
    raise exception 'El fin del contrato no puede ser antes del inicio.' using errcode = '22023';
  end if;
  if exists (select 1 from public.clients c where c.company_id = v_company and lower(c.name) = lower(v_name)
              and c.id is distinct from p_id) then
    raise exception 'Ya existe un cliente con ese nombre.' using errcode = '22023';
  end if;

  if p_id is null then
    insert into public.clients (company_id, name, legal_name, nit, client_type, address, department, municipality,
                                contact_name, contact_role, contact_phone, contact_email, contract_start, contract_end)
    values (v_company, v_name, private.norm_text(p_data ->> 'legal_name'), v_nit, v_type,
            private.norm_text(p_data ->> 'address'), private.norm_text(p_data ->> 'department'),
            private.norm_text(p_data ->> 'municipality'), private.norm_text(p_data ->> 'contact_name'),
            private.norm_text(p_data ->> 'contact_role'), v_phone, v_email, v_start, v_end)
    returning id into v_id;
  else
    v_id := p_id;
    update public.clients set
      name = v_name, legal_name = private.norm_text(p_data ->> 'legal_name'), nit = v_nit, client_type = v_type,
      address = private.norm_text(p_data ->> 'address'), department = private.norm_text(p_data ->> 'department'),
      municipality = private.norm_text(p_data ->> 'municipality'),
      contact_name = private.norm_text(p_data ->> 'contact_name'),
      contact_role = private.norm_text(p_data ->> 'contact_role'),
      contact_phone = v_phone, contact_email = v_email, contract_start = v_start, contract_end = v_end,
      active = coalesce((p_data ->> 'active')::boolean, active), updated_at = now()
    where id = v_id;
  end if;

  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), case when p_id is null then 'client_created' else 'client_updated' end, v_name);
  return v_id;
end $$;

-- 3) Sitios del cliente (reemplaza la lista).
create or replace function public.set_client_sites(p_client uuid, p_sites uuid[])
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_company uuid;
  v_name text;
begin
  select company_id, name into v_company, v_name from public.clients where id = p_client;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if exists (select 1 from unnest(coalesce(p_sites, '{}')) s(id)
              where not exists (select 1 from public.sites st where st.id = s.id and st.company_id = v_company)) then
    raise exception 'Hay un sitio que no es de esta empresa.' using errcode = '22023';
  end if;
  update public.sites set client_id = null
   where client_id = p_client and not (id = any (coalesce(p_sites, '{}')));
  update public.sites set client_id = p_client, proposed_client_name = null
   where id = any (coalesce(p_sites, '{}')) and client_id is distinct from p_client;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'client_sites_set', v_name || ': ' || coalesce(cardinality(p_sites), 0) || ' sitios');
end $$;

-- 4) Guardas ↔ sitio. Un guarda puede estar en varios sitios (descansero), con un puesto por sitio.
create or replace function private.guard_site_put(p_company uuid, p_guard uuid, p_site uuid, p_post uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
begin
  if not exists (select 1 from public.sites where id = p_site and company_id = p_company) then
    raise exception 'Hay un sitio que no es de esta empresa.' using errcode = '22023';
  end if;
  if p_post is not null and not exists (
       select 1 from public.site_posts where id = p_post and site_id = p_site and active) then
    raise exception 'El puesto elegido no es de ese sitio.' using errcode = '22023';
  end if;
  update public.guard_sites set active = true, post_id = p_post where guard_id = p_guard and site_id = p_site;
  if not found then
    insert into public.guard_sites (guard_id, site_id, company_id, active, post_id)
    values (p_guard, p_site, p_company, true, p_post);
  end if;
end $$;

-- p_items: [{"site_id": "...", "post_id": "..." | null}]
create or replace function public.set_guard_sites(p_guard uuid, p_items jsonb)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_company uuid;
  v_name text;
  v_sites uuid[] := '{}';
  it jsonb;
  v_site uuid;
begin
  select company_id, full_name into v_company, v_name from public.profiles where id = p_guard and role = 'guard';
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  for it in select x from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) t(x) loop
    v_site := private.try_uuid(it ->> 'site_id');
    if v_site is null or v_site = any (v_sites) then
      raise exception 'Revise los sitios: cada sitio una sola vez.' using errcode = '22023';
    end if;
    perform private.guard_site_put(v_company, p_guard, v_site, private.try_uuid(it ->> 'post_id'));
    v_sites := v_sites || v_site;
  end loop;
  update public.guard_sites set active = false
   where guard_id = p_guard and active and not (site_id = any (v_sites));
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, (select auth.uid()), 'guard_sites_set', p_guard, cardinality(v_sites) || ' sitios');
end $$;

-- p_items: [{"guard_id": "...", "post_id": "..." | null}]
create or replace function public.set_site_guards(p_site uuid, p_items jsonb)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_company uuid;
  v_name text;
  v_guards uuid[] := '{}';
  it jsonb;
  v_guard uuid;
begin
  select company_id, name into v_company, v_name from public.sites where id = p_site;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  for it in select x from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) t(x) loop
    v_guard := private.try_uuid(it ->> 'guard_id');
    if v_guard is null or v_guard = any (v_guards) or not exists (
         select 1 from public.profiles where id = v_guard and company_id = v_company and role = 'guard') then
      raise exception 'Revise los guardas elegidos.' using errcode = '22023';
    end if;
    perform private.guard_site_put(v_company, v_guard, p_site, private.try_uuid(it ->> 'post_id'));
    v_guards := v_guards || v_guard;
  end loop;
  update public.guard_sites set active = false
   where site_id = p_site and active and not (guard_id = any (v_guards));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'site_guards_set', v_name || ': ' || cardinality(v_guards) || ' guardas');
end $$;

revoke all on function public.save_client(uuid, jsonb) from public, anon;
revoke all on function public.set_client_sites(uuid, uuid[]) from public, anon;
revoke all on function public.set_guard_sites(uuid, jsonb) from public, anon;
revoke all on function public.set_site_guards(uuid, jsonb) from public, anon;
grant execute on function public.save_client(uuid, jsonb) to authenticated;
grant execute on function public.set_client_sites(uuid, uuid[]) to authenticated;
grant execute on function public.set_guard_sites(uuid, jsonb) to authenticated;
grant execute on function public.set_site_guards(uuid, jsonb) to authenticated;
revoke all on function private.guard_site_put(uuid, uuid, uuid, uuid) from public, anon, authenticated;

-- 5) Al cargar Policía y Bomberos, la alerta se cierra al instante (antes esperaba hasta 10 min).
create or replace function private.emergency_numbers_changed()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_site uuid := coalesce(new.site_id, old.site_id);
begin
  begin
    if exists (select 1 from public.site_emergency_numbers n where n.site_id = v_site and n.active and n.kind = 'police')
       and exists (select 1 from public.site_emergency_numbers n where n.site_id = v_site and n.active and n.kind = 'fire') then
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Se cargaron los números de emergencia.'
       where source = 'other' and source_id = v_site and reviewed_at is null
         and title = 'Sitio sin números de emergencia';
    end if;
  exception when others then
    null;
  end;
  return null;
end $$;

create trigger trg_emergency_numbers_changed
  after insert or update or delete on public.site_emergency_numbers
  for each row execute function private.emergency_numbers_changed();
