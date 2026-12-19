-- Lista de Sitios (Isaac, 2026-12-12): ordenar por provincia/departamento y por "Mi orden".
-- region: departamento (GT), provincia (CR) o estado. La app la saca sola de la ubicación del sitio al guardarla
--   (OpenStreetMap) y el administrador la corrige en el formulario. null = aún no se buscó; '' = no se encontró.
-- list_order: orden que el administrador pone a mano (flechas). null = al final, por nombre.
-- Columnas nuevas, sin valor obligatorio: nada de lo existente cambia. La app ya no escribe "sites": van por funciones.
alter table public.sites
  add column if not exists region text check (region is null or char_length(region) <= 80),
  add column if not exists list_order integer;

-- Quién puede poner la provincia: el administrador de la empresa (o el súper admin) siempre; el supervisor solo
-- en el sitio que él propuso mientras no esté aprobado (lo llena el mismo formulario).
create or replace function public.set_site_region(p_site uuid, p_region text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_company uuid; v_status text; v_by uuid;
  v_region text := nullif(btrim(coalesce(p_region, '')), '');
begin
  select company_id, status, proposed_by into v_company, v_status, v_by from public.sites where id = p_site;
  if v_company is null then
    raise exception 'sitio no encontrado' using errcode = 'P0002';
  end if;
  if not (private.is_admin_of(v_company)
          or (private.user_role() = 'supervisor' and v_by = (select auth.uid()) and v_status <> 'approved')) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if char_length(coalesce(v_region, '')) > 80 then
    raise exception 'nombre de provincia demasiado largo' using errcode = '22023';
  end if;
  -- '' (no se encontró) se guarda como '' para no volver a preguntar a OpenStreetMap; null no se escribe nunca aquí.
  update public.sites set region = coalesce(v_region, '') where id = p_site;
end $$;
revoke all on function public.set_site_region(uuid, text) from public, anon;
grant execute on function public.set_site_region(uuid, text) to authenticated;

-- "Mi orden": el administrador manda la lista completa en el orden que quiere; los sitios que no estén en la
-- lista quedan sin orden (al final, por nombre). Solo sitios de SU empresa.
create or replace function public.set_sites_order(p_company uuid, p_sites uuid[])
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if p_company is null or not private.is_admin_of(p_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if exists (select 1 from unnest(coalesce(p_sites, '{}')) x(id)
              where not exists (select 1 from public.sites s where s.id = x.id and s.company_id = p_company)) then
    raise exception 'hay sitios de otra empresa' using errcode = '42501';
  end if;
  update public.sites s set list_order = o.pos
    from unnest(p_sites) with ordinality o(id, pos)
   where s.id = o.id and s.company_id = p_company;
  update public.sites s set list_order = null
   where s.company_id = p_company and s.list_order is not null and not (s.id = any (coalesce(p_sites, '{}')));
end $$;
revoke all on function public.set_sites_order(uuid, uuid[]) from public, anon;
grant execute on function public.set_sites_order(uuid, uuid[]) to authenticated;
