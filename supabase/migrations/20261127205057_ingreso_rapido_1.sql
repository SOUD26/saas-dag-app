-- Ingreso rápido (1/2): tipo de sitio y lista de casas/apartamentos/locales.
-- Tipo de sitio: 'commercial' (bodega/oficina: se pregunta de dónde viene) o 'residential'
-- (condominio, residencial o edificio: se pregunta a qué unidad va y el tipo de visita).
alter table public.sites
  add column if not exists site_mode text not null default 'commercial'
  check (site_mode in ('commercial', 'residential'));

create table if not exists public.site_units (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  site_id uuid not null references public.sites(id),
  label text not null check (length(btrim(label)) between 1 and 40),
  sort_order integer not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index if not exists site_units_label_uk on public.site_units (site_id, lower(label));
create index if not exists site_units_site_idx on public.site_units (site_id, sort_order) where active;
alter table public.site_units enable row level security;
revoke all on public.site_units from anon;
revoke insert, update, delete on public.site_units from authenticated;
grant select on public.site_units to authenticated;

drop policy if exists site_units_read on public.site_units;
create policy site_units_read on public.site_units for select to authenticated using (
  coalesce(private.is_admin_of(company_id), false)
  or exists (select 1 from public.supervisor_sites ss where ss.site_id = site_units.site_id
               and ss.supervisor_id = (select auth.uid()))
  or exists (select 1 from public.guard_sites gs where gs.site_id = site_units.site_id
               and gs.guard_id = (select auth.uid()) and gs.active)
);

-- Tipo de sitio (solo admin de la empresa o súper admin).
create or replace function public.set_site_mode(p_site_id uuid, p_mode text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_company uuid;
begin
  if p_mode is null or p_mode not in ('commercial', 'residential') then
    raise exception 'tipo inválido' using errcode = '22023';
  end if;
  select company_id into v_company from public.sites where id = p_site_id;
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.sites set site_mode = p_mode where id = p_site_id and site_mode <> p_mode;
  if found then
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_company, (select auth.uid()), 'site_mode', p_site_id::text || ' → ' || p_mode);
  end if;
end $$;
revoke all on function public.set_site_mode(uuid, text) from public, anon;
grant execute on function public.set_site_mode(uuid, text) to authenticated;

-- Guarda la lista completa de unidades en el orden dado. Las que ya no vienen se desactivan (nunca se borran:
-- los ingresos viejos las siguen nombrando).
create or replace function public.save_site_units(p_site_id uuid, p_labels text[])
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_company uuid;
  v_label text;
  v_i integer := 0;
  v_id uuid;
  v_seen uuid[] := '{}';
begin
  select company_id into v_company from public.sites where id = p_site_id;
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if coalesce(array_length(p_labels, 1), 0) > 2000 then
    raise exception 'demasiadas unidades (máximo 2000)' using errcode = '22023';
  end if;
  foreach v_label in array coalesce(p_labels, '{}') loop
    v_label := left(btrim(regexp_replace(coalesce(v_label, ''), '\s+', ' ', 'g')), 40);
    continue when v_label = '';
    select id into v_id from public.site_units where site_id = p_site_id and lower(label) = lower(v_label);
    continue when v_id = any(v_seen);     -- repetida en la lista
    v_i := v_i + 1;
    if v_id is null then
      insert into public.site_units (company_id, site_id, label, sort_order)
      values (v_company, p_site_id, v_label, v_i) returning id into v_id;
    else
      update public.site_units set label = v_label, sort_order = v_i, active = true where id = v_id;
    end if;
    v_seen := v_seen || v_id;
  end loop;
  update public.site_units set active = false where site_id = p_site_id and active and not (id = any(v_seen));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'site_units', p_site_id::text || ' · ' || v_i || ' unidades');
  return v_i;
end $$;
revoke all on function public.save_site_units(uuid, text[]) from public, anon;
grant execute on function public.save_site_units(uuid, text[]) to authenticated;

-- Datos del ingreso rápido
alter table public.access_entries
  add column if not exists unit_id uuid references public.site_units(id),
  add column if not exists visit_type text check (visit_type in ('visit', 'supplier', 'delivery')),
  add column if not exists repeat_of uuid;
create index if not exists access_entries_site_plate_idx on public.access_entries (site_id, plate, entered_at desc);
