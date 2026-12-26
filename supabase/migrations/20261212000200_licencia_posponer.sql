-- Posponer el aviso de un documento de la EMPRESA (licencia DIGESSP y demás), siempre con nota obligatoria.
--  * Antes de vencer: 30, 60 o 90 días, pero nunca más allá de UNA SEMANA ANTES del vencimiento (si se pide más,
--    se ajusta sola a esa fecha). Si faltan 7 días o menos, no se pospone: hay que renovar.
--  * Ya vencida: el administrador puede posponer el aviso 30/60/90 días o decidir NO RENOVAR (el aviso se cierra).
--  * El estado de la licencia sigue diciendo "vencida": solo se esconde el aviso. El aplazo vale para ESE documento;
--    si se registra una renovación, el documento nuevo avisa de nuevo.
-- Queda el historial (quién, cuándo, hasta cuándo y por qué).

create table if not exists public.document_snoozes (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  type_id uuid not null references public.document_types(id),
  document_id uuid not null references public.documents(id) on delete cascade,
  kind text not null default 'snooze' check (kind in ('snooze', 'no_renew')),
  days smallint check (days in (30, 60, 90)),
  until date not null,
  note text not null check (length(btrim(note)) >= 5),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  constraint document_snoozes_kind_days check ((kind = 'snooze' and days is not null) or (kind = 'no_renew' and days is null))
);
create index if not exists document_snoozes_active_idx on public.document_snoozes (document_id, until desc);

alter table public.document_snoozes enable row level security;
drop policy if exists document_snoozes_select on public.document_snoozes;
create policy document_snoozes_select on public.document_snoozes for select to authenticated
  using (private.is_admin_of(company_id));
revoke all on public.document_snoozes from anon;
revoke insert, update, delete, truncate, references, trigger on public.document_snoozes from authenticated;

-- Devuelve la fecha hasta la que queda escondido el aviso ('infinity' si se decidió no renovar).
create or replace function public.snooze_document_alert(
  p_company uuid, p_type uuid, p_days integer, p_note text, p_kind text default 'snooze')
returns date
language plpgsql security definer set search_path = ''
as $$
declare
  v_note text := private.norm_text(p_note);
  v_doc public.documents%rowtype;
  v_until date;
begin
  if not private.is_admin_of(p_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_kind not in ('snooze', 'no_renew') then
    raise exception 'Opción no válida.' using errcode = '22023';
  end if;
  if v_note is null or length(v_note) < 5 then
    raise exception 'Escriba por qué (la nota es obligatoria).' using errcode = '22023';
  end if;
  if p_kind = 'snooze' and p_days not in (30, 60, 90) then
    raise exception 'El aplazo es de 30, 60 o 90 días.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.document_types t
                  where t.id = p_type and t.company_id = p_company and t.applies_to = 'company' and t.active) then
    raise exception 'Documento no válido.' using errcode = '22023';
  end if;
  select d.* into v_doc from public.documents d
   where d.company_id = p_company and d.type_id = p_type and d.profile_id is null and d.client_id is null
   order by coalesce(d.expires_on, 'infinity'::date) desc, d.created_at desc limit 1;
  if not found or v_doc.expires_on is null then
    raise exception 'Este documento no está registrado: regístrelo, no se pospone.' using errcode = '22023';
  end if;

  if p_kind = 'no_renew' then
    if v_doc.expires_on >= current_date then
      raise exception 'Solo se decide no renovar cuando ya venció.' using errcode = '22023';
    end if;
    v_until := 'infinity'::date;
  elsif v_doc.expires_on >= current_date then
    -- antes de vencer: nunca más allá de una semana antes del vencimiento
    if v_doc.expires_on - 7 <= current_date then
      raise exception 'Vence en una semana o menos: renuévela, ya no se pospone el aviso.' using errcode = '22023';
    end if;
    v_until := least(current_date + p_days, v_doc.expires_on - 7);
  else
    v_until := current_date + p_days;
  end if;

  insert into public.document_snoozes (company_id, type_id, document_id, kind, days, until, note)
  values (p_company, p_type, v_doc.id, p_kind, case when p_kind = 'snooze' then p_days::smallint end, v_until, v_note);
  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, (select auth.uid()), case p_kind when 'no_renew' then 'document_no_renew' else 'document_snooze' end,
          (select t.name from public.document_types t where t.id = p_type)
          || case when p_kind = 'snooze' then ' · hasta ' || v_until::text else '' end);
  return v_until;
end $$;
revoke all on function public.snooze_document_alert(uuid, uuid, integer, text, text) from public, anon;
grant execute on function public.snooze_document_alert(uuid, uuid, integer, text, text) to authenticated;

-- document_alerts: igual que antes, y los documentos de la empresa con aplazo vigente no salen.
create or replace function public.document_alerts(p_company uuid default null, p_days integer default 30)
returns table (
  company_id uuid, owner_kind text, owner_id uuid, owner_name text, owner_role public.app_role,
  type_id uuid, type_key text, type_name text,
  document_id uuid, expires_on date, days_left integer, status text)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_role public.app_role := private.user_role();
  v_uid uuid := (select auth.uid());
  v_admin boolean;
  v_limit date := current_date + least(greatest(coalesce(p_days, 30), 0), 365);
begin
  if v_role is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;

  -- Vista de plataforma (súper admin): documentos de empresa por vencer en todas las empresas.
  if p_company is null then
    if v_role is distinct from 'super_admin' then
      raise exception 'indique la empresa' using errcode = '22023';
    end if;
    return query
    with cur as (
      select distinct on (d.company_id, d.type_id) d.*
      from public.documents d
      where d.profile_id is null and d.client_id is null
      order by d.company_id, d.type_id, coalesce(d.expires_on, 'infinity'::date) desc, d.created_at desc)
    select c.id, 'company'::text, c.id, c.name, null::public.app_role, t.id, t.key, t.name,
           cur.id, cur.expires_on, (cur.expires_on - current_date)::integer,
           case when cur.id is null then 'missing' when cur.expires_on < current_date then 'expired' else 'expiring' end
    from public.companies c
    join public.document_types t on t.company_id = c.id and t.applies_to = 'company' and t.active
    left join cur on cur.company_id = c.id and cur.type_id = t.id
    where c.active
      and not exists (select 1 from public.document_snoozes z where z.document_id = cur.id and z.until > current_date)
      and ((cur.id is null and t.required) or (cur.expires_on is not null and cur.expires_on <= v_limit))
    order by 11 nulls first, 4, 8;
    return;
  end if;

  v_admin := private.is_admin_of(p_company);
  if not (v_admin or private.user_company() = p_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_role in ('client', 'resident') then
    return;
  end if;

  return query
  with people as (
    select p.id, p.full_name, p.role, p.avatar_path,
           coalesce(sr.carries_weapon, false) as weapon,
           coalesce(sr.drives_motorcycle, false) as moto,
           coalesce(sr.drives_vehicle, false) as vehicle
    from public.profiles p
    left join public.staff_records sr on sr.profile_id = p.id
    where p.company_id = p_company and p.active
      and p.role in ('company_admin', 'supervisor', 'guard')
      and (v_admin or p.id = v_uid or private.supervises_guard(p.id))
  ),
  staff_cur as (
    select distinct on (d.profile_id, d.type_id) d.*
    from public.documents d
    join people pe on pe.id = d.profile_id
    order by d.profile_id, d.type_id, coalesce(d.expires_on, 'infinity'::date) desc, d.created_at desc
  ),
  staff_rows as (
    -- documentos existentes que vencen dentro del plazo (o ya vencieron)
    select pe.id as o_id, pe.full_name as o_name, pe.role as o_role, t.id as t_id, t.key as t_key, t.name as t_name,
           sc.id as d_id, sc.expires_on as d_exp
    from staff_cur sc
    join people pe on pe.id = sc.profile_id
    join public.document_types t on t.id = sc.type_id and t.active
    where sc.expires_on is not null and sc.expires_on <= v_limit
    union all
    -- obligatorios que faltan: los del rol y los que exige lo que hace (arma, moto, vehículo)
    select pe.id, pe.full_name, pe.role, t.id, t.key, t.name, null::uuid, null::date
    from people pe
    join public.document_types t on t.company_id = p_company and t.applies_to = 'staff' and t.active
         and ((t.required and pe.role = any (t.roles))
              or (t.key = 'weapon_license' and pe.weapon)
              or (t.key = 'motorcycle_license' and pe.moto)
              or (t.key = 'driver_license' and pe.vehicle))
    where not exists (select 1 from staff_cur sc where sc.profile_id = pe.id and sc.type_id = t.id)
    union all
    -- foto de perfil: obligatoria para guardas y supervisores (para reconocerse en el sitio)
    select pe.id, pe.full_name, pe.role, null::uuid, 'avatar'::text, 'Foto de perfil'::text, null::uuid, null::date
    from people pe
    where pe.role in ('guard', 'supervisor') and pe.avatar_path is null
  ),
  company_cur as (
    select distinct on (d.type_id) d.*
    from public.documents d
    where v_admin and d.company_id = p_company and d.profile_id is null and d.client_id is null
    order by d.type_id, coalesce(d.expires_on, 'infinity'::date) desc, d.created_at desc
  ),
  company_rows as (
    select co.id as o_id, co.name as o_name, t.id as t_id, t.key as t_key, t.name as t_name, cc.id as d_id, cc.expires_on as d_exp
    from public.companies co
    join public.document_types t on t.company_id = co.id and t.applies_to = 'company' and t.active
    left join company_cur cc on cc.type_id = t.id
    where v_admin and co.id = p_company
      and not exists (select 1 from public.document_snoozes z where z.document_id = cc.id and z.until > current_date)
      and ((cc.id is null and t.required) or (cc.expires_on is not null and cc.expires_on <= v_limit))
  ),
  client_cur as (
    select distinct on (d.client_id, d.type_id) d.*
    from public.documents d
    where v_admin and d.company_id = p_company and d.client_id is not null
    order by d.client_id, d.type_id, coalesce(d.expires_on, 'infinity'::date) desc, d.created_at desc
  ),
  client_rows as (
    select cl.id as o_id, cl.name as o_name, t.id as t_id, t.key as t_key, t.name as t_name, cc.id as d_id, cc.expires_on as d_exp
    from client_cur cc
    join public.clients cl on cl.id = cc.client_id and cl.active
    join public.document_types t on t.id = cc.type_id and t.active
    where cc.expires_on is not null and cc.expires_on <= v_limit
    union all
    select cl.id, cl.name, null::uuid, 'contract_end'::text, 'Fin de contrato'::text, null::uuid, cl.contract_end
    from public.clients cl
    where v_admin and cl.company_id = p_company and cl.active
      and cl.contract_end is not null and cl.contract_end <= v_limit
  ),
  all_rows as (
    select 'staff'::text as kind, r.o_id, r.o_name, r.o_role, r.t_id, r.t_key, r.t_name, r.d_id, r.d_exp from staff_rows r
    union all
    select 'company', r.o_id, r.o_name, null::public.app_role, r.t_id, r.t_key, r.t_name, r.d_id, r.d_exp from company_rows r
    union all
    select 'client', r.o_id, r.o_name, null::public.app_role, r.t_id, r.t_key, r.t_name, r.d_id, r.d_exp from client_rows r
  )
  select p_company, a.kind, a.o_id, a.o_name, a.o_role, a.t_id, a.t_key, a.t_name, a.d_id, a.d_exp,
         (a.d_exp - current_date)::integer,
         case when a.d_exp is null then 'missing' when a.d_exp < current_date then 'expired' else 'expiring' end
  from all_rows a
  order by (a.d_exp - current_date) nulls first, a.o_name, a.t_name;
end $$;

revoke execute on function public.document_alerts(uuid, integer) from public, anon;
grant execute on function public.document_alerts(uuid, integer) to authenticated;
