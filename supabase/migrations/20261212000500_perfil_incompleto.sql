-- Usuarios por prioridad (Isaac, 2026-12-12): el administrador crea al guarda/supervisor al contratarlo con lo que
-- ya sabe de la entrevista; el formulario solo exige lo mínimo. Lo que falta deja el perfil "incompleto" y le sale
-- un aviso al administrador con plazo (por defecto 7 días desde que se creó). Pasado el plazo el aviso sube de
-- urgencia, pero NUNCA bloquea al guarda ni al pánico. Solo lectura + un ajuste: no cambia permisos de nadie.

alter table public.companies
  add column if not exists profile_grace_days integer not null default 7
    constraint companies_profile_grace_days check (profile_grace_days between 1 and 60);

-- Qué le falta a cada guarda/supervisor activo de la empresa. Solo el administrador de la empresa o el súper admin.
create or replace function public.profile_gaps(p_company uuid)
returns table (
  profile_id uuid, full_name text, role public.app_role, created_at timestamptz,
  missing text[], days_left integer, overdue boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_grace integer;
begin
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select c.profile_grace_days into v_grace from public.companies c where c.id = p_company;

  return query
  with base as (
    select p.id, p.full_name, p.role, p.created_at,
      array_remove(array[
        case when nullif(btrim(coalesce(p.phone, '')), '') is null then 'teléfono' end,
        case when p.avatar_path is null then 'foto' end,
        case when nullif(sr.dpi, '') is null then 'DPI' end,
        case when sr.birth_date is null then 'fecha de nacimiento' end,
        case when nullif(btrim(coalesce(sr.address, '')), '') is null then 'dirección' end,
        case when nullif(btrim(coalesce(sr.emergency_contact_name, '')), '') is null
               or nullif(btrim(coalesce(sr.emergency_contact_phone, '')), '') is null then 'contacto de emergencia' end
      ], null) as missing
    from public.profiles p
    left join public.staff_records sr on sr.profile_id = p.id
    where p.company_id = p_company and p.active and p.role in ('guard', 'supervisor')
  )
  select b.id, b.full_name, b.role, b.created_at, b.missing,
         (v_grace - floor(extract(epoch from (now() - b.created_at)) / 86400))::integer as days_left,
         (b.created_at + make_interval(days => v_grace)) < now() as overdue
    from base b
   where cardinality(b.missing) > 0
   order by overdue desc, b.created_at;
end $$;

revoke execute on function public.profile_gaps(uuid) from public, anon;
grant execute on function public.profile_gaps(uuid) to authenticated;

-- El administrador cambia el plazo de su empresa (1 a 60 días). Queda en la bitácora.
create or replace function public.set_profile_grace(p_company uuid, p_days integer)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_days is null or p_days not between 1 and 60 then
    raise exception 'El plazo debe estar entre 1 y 60 días.' using errcode = '22023';
  end if;
  update public.companies set profile_grace_days = p_days where id = p_company;
  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, (select auth.uid()), 'profile_grace_set', p_days::text);
end $$;

revoke execute on function public.set_profile_grace(uuid, integer) from public, anon;
grant execute on function public.set_profile_grace(uuid, integer) to authenticated;

-- Cuántos partes del incidente le faltan al guarda (pánicos de las últimas 24 h sin parte). Solo sirve para decir
-- "Tiene N partes pendientes" en su pantalla; el que se pide primero sigue siendo el más reciente (guard_context).
create or replace function public.guard_pending_report_count()
returns integer
language sql stable security definer set search_path = '' as $$
  select count(*)::integer
    from public.panic_events pe
   where pe.sender_id = (select auth.uid()) and pe.site_id is not null
     and pe.created_at > now() - interval '24 hours'
     and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)
$$;

revoke execute on function public.guard_pending_report_count() from public, anon;
grant execute on function public.guard_pending_report_count() to authenticated;
