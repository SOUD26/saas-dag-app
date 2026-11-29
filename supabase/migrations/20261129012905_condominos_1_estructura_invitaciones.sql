-- Condóminos, fase 1 (plan en `plan-condominos`, Isaac aprobó 2026-11-28):
-- estructura del lugar (fases/torres), casas por nivel, condóminos ligados a su casa
-- y alta SOLO por invitación (enlace de un solo uso, 72 h). Nadie se registra solo.

-- ───────────── Estructura ─────────────
create table public.site_areas (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  parent_id uuid references public.site_areas(id) on delete set null,
  kind text not null default 'Fase',
  name text not null,
  sort_order int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint site_areas_kind_len check (length(kind) between 1 and 30),
  constraint site_areas_name_len check (length(name) between 1 and 60)
);
create index site_areas_site_idx on public.site_areas(site_id);
alter table public.site_areas enable row level security;

alter table public.site_units
  add column area_id uuid references public.site_areas(id) on delete set null,
  add column occupancy text not null default 'unknown',
  add column max_accounts int not null default 6,
  add constraint site_units_occupancy_ck check (occupancy in ('unknown', 'owner', 'tenant', 'empty')),
  add constraint site_units_max_accounts_ck check (max_accounts between 1 and 20);

-- ───────────── Condóminos ─────────────
create table public.unit_members (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  unit_id uuid not null references public.site_units(id) on delete cascade,
  profile_id uuid references public.profiles(id) on delete set null,
  full_name text not null,
  phone text,
  relation text not null default 'family',
  is_holder boolean not null default false,
  active boolean not null default true,
  invited_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  activated_at timestamptz,
  deactivated_at timestamptz,
  constraint unit_members_relation_ck check (relation in ('owner', 'tenant', 'family')),
  constraint unit_members_phone_ck check (phone is null or phone ~ '^\+?[0-9]{8,15}$'),
  constraint unit_members_name_len check (length(full_name) between 2 and 80)
);
create index unit_members_unit_idx on public.unit_members(unit_id);
create index unit_members_profile_idx on public.unit_members(profile_id);
create unique index unit_members_profile_unit_uq on public.unit_members(unit_id, profile_id) where profile_id is not null;
alter table public.unit_members enable row level security;

create table public.member_invites (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  member_id uuid not null references public.unit_members(id) on delete cascade,
  token_hash text not null unique,
  expires_at timestamptz not null,
  used_at timestamptz,
  revoked_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index member_invites_member_idx on public.member_invites(member_id);
alter table public.member_invites enable row level security;
-- Sin políticas: nadie la lee directo; todo por funciones.

-- ───────────── Permisos ─────────────
-- ¿Administra los condóminos de este sitio? Admin de la empresa, súper admin
-- o la cuenta de la administración del condominio (rol client del cliente del sitio).
create or replace function private.manages_residents(p_site uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce((
    select private.is_admin_of(s.company_id)
        or (private.user_role() = 'client' and s.client_id is not null
            and s.client_id = private.user_client() and s.company_id = private.user_company())
      from public.sites s where s.id = p_site), false)
$$;

-- ¿Es titular activo de esa casa?
create or replace function private.is_unit_holder(p_unit uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select exists (
    select 1 from public.unit_members m
    join public.profiles p on p.id = m.profile_id and p.active
    where m.unit_id = p_unit and m.profile_id = (select auth.uid()) and m.active and m.is_holder)
$$;

-- ¿Vive (cuenta activa) en esa casa?
create or replace function private.is_unit_member(p_unit uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select exists (
    select 1 from public.unit_members m
    join public.profiles p on p.id = m.profile_id and p.active
    where m.unit_id = p_unit and m.profile_id = (select auth.uid()) and m.active)
$$;

-- Lectura: la administración ve todo su sitio; el personal del sitio ve la estructura;
-- el condómino ve su casa y a quienes viven con él.
create policy site_areas_read on public.site_areas for select to authenticated using (
  private.manages_residents(site_id)
  or exists (select 1 from public.supervisor_sites ss where ss.site_id = site_areas.site_id and ss.supervisor_id = (select auth.uid()))
  or exists (select 1 from public.guard_sites gs where gs.site_id = site_areas.site_id and gs.guard_id = (select auth.uid()) and gs.active)
);

create policy site_units_read_residents on public.site_units for select to authenticated using (
  private.manages_residents(site_id) or private.is_unit_member(id)
);

create policy unit_members_read on public.unit_members for select to authenticated using (
  private.manages_residents(site_id) or private.is_unit_member(unit_id)
);

-- ───────────── Estructura: funciones ─────────────
create or replace function public.save_site_area(p_id uuid, p_site uuid, p_parent uuid, p_kind text, p_name text, p_sort int default 0)
returns uuid
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_company uuid;
  v_id uuid;
  v_kind text := left(private.norm_text(p_kind), 30);
  v_name text := left(private.norm_text(p_name), 60);
  v_depth int := 0;
  v_p uuid := p_parent;
begin
  if p_id is not null then
    select site_id into p_site from public.site_areas where id = p_id;
  end if;
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not private.manages_residents(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_kind is null or v_name is null then
    raise exception 'Escriba el tipo (Fase, Torre…) y el nombre.' using errcode = '22023';
  end if;
  if p_parent is not null and not exists (select 1 from public.site_areas where id = p_parent and site_id = p_site) then
    raise exception 'El nivel de arriba no es de este sitio.' using errcode = '22023';
  end if;
  while v_p is not null loop
    v_depth := v_depth + 1;
    if v_depth > 2 or v_p = p_id then
      raise exception 'Máximo 3 niveles (por ejemplo Fase → Torre → Piso).' using errcode = '22023';
    end if;
    select parent_id into v_p from public.site_areas where id = v_p;
  end loop;
  if p_id is null then
    insert into public.site_areas (company_id, site_id, parent_id, kind, name, sort_order)
    values (v_company, p_site, p_parent, v_kind, v_name, coalesce(p_sort, 0)) returning id into v_id;
  else
    v_id := p_id;
    update public.site_areas set parent_id = p_parent, kind = v_kind, name = v_name,
           sort_order = coalesce(p_sort, sort_order), active = true where id = v_id;
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'site_area_saved', v_kind || ' ' || v_name);
  return v_id;
end $$;

-- Quitar un nivel: sus casas quedan sin nivel (no se borran) y sus subniveles suben.
create or replace function public.remove_site_area(p_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  a public.site_areas%rowtype;
begin
  select * into a from public.site_areas where id = p_id;
  if not found or not private.manages_residents(a.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.site_areas set parent_id = a.parent_id where parent_id = p_id;
  update public.site_units set area_id = null where area_id = p_id;
  update public.site_areas set active = false, parent_id = null where id = p_id;
  insert into public.audit_log (company_id, actor, action, detail)
  values (a.company_id, (select auth.uid()), 'site_area_removed', a.kind || ' ' || a.name);
end $$;

-- Casas de un nivel (reemplaza la lista de ESE nivel). La etiqueta es única en todo el sitio.
create or replace function public.save_area_units(p_area uuid, p_labels text[])
returns int
language plpgsql
security definer
set search_path to ''
as $$
declare
  a public.site_areas%rowtype;
  v_label text;
  v_id uuid;
  v_other uuid;
  v_i int := 0;
  v_seen uuid[] := '{}';
begin
  select * into a from public.site_areas where id = p_area and active;
  if not found or not private.manages_residents(a.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if coalesce(array_length(p_labels, 1), 0) > 2000 then
    raise exception 'Demasiadas casas (máximo 2000 por nivel).' using errcode = '22023';
  end if;
  foreach v_label in array coalesce(p_labels, '{}') loop
    v_label := left(btrim(regexp_replace(coalesce(v_label, ''), '\s+', ' ', 'g')), 40);
    continue when v_label = '';
    select id, area_id into v_id, v_other from public.site_units where site_id = a.site_id and lower(label) = lower(v_label);
    continue when v_id = any (v_seen);
    if v_id is not null and v_other is not null and v_other <> p_area
       and exists (select 1 from public.site_areas where id = v_other and active)
       and exists (select 1 from public.site_units where id = v_id and active) then
      raise exception '"%" ya existe en otro nivel. Use otra etiqueta (por ejemplo con la letra de la fase).', v_label using errcode = '22023';
    end if;
    v_i := v_i + 1;
    if v_id is null then
      insert into public.site_units (company_id, site_id, label, sort_order, area_id)
      values (a.company_id, a.site_id, v_label, v_i, p_area) returning id into v_id;
    else
      update public.site_units set label = v_label, sort_order = v_i, active = true, area_id = p_area where id = v_id;
    end if;
    v_seen := v_seen || v_id;
  end loop;
  -- Casas que ya no están en la lista: se desactivan solo si nadie vive en ellas.
  update public.site_units u set active = false
   where u.area_id = p_area and u.active and not (u.id = any (v_seen))
     and not exists (select 1 from public.unit_members m where m.unit_id = u.id and m.active);
  if exists (select 1 from public.site_units u where u.area_id = p_area and u.active and not (u.id = any (v_seen))) then
    raise exception 'Hay casas que quitó de la lista pero tienen condóminos activos. Dé de baja a sus condóminos primero.' using errcode = '22023';
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (a.company_id, (select auth.uid()), 'area_units_saved', a.kind || ' ' || a.name || ': ' || v_i || ' casas');
  return v_i;
end $$;

-- Ocupación y límite de cuentas de una casa.
create or replace function public.set_unit_settings(p_unit uuid, p_occupancy text, p_max_accounts int)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  u public.site_units%rowtype;
begin
  select * into u from public.site_units where id = p_unit;
  if not found or not private.manages_residents(u.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_occupancy not in ('unknown', 'owner', 'tenant', 'empty') then
    raise exception 'Ocupación inválida.' using errcode = '22023';
  end if;
  if p_max_accounts not between 1 and 20 then
    raise exception 'El límite de cuentas por casa va de 1 a 20.' using errcode = '22023';
  end if;
  update public.site_units set occupancy = p_occupancy, max_accounts = p_max_accounts where id = p_unit;
end $$;

-- Vista de la administración: niveles, casas y condóminos con su estado.
create or replace function public.residents_overview(p_site uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
begin
  if not private.manages_residents(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'site', (select jsonb_build_object('id', s.id, 'name', s.name, 'client_id', s.client_id,
                                       'client_name', (select c.name from public.clients c where c.id = s.client_id))
               from public.sites s where s.id = p_site),
    'areas', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'parent_id', a.parent_id, 'kind', a.kind,
                                                            'name', a.name, 'sort', a.sort_order) order by a.sort_order, a.name)
                         from public.site_areas a where a.site_id = p_site and a.active), '[]'::jsonb),
    'units', coalesce((select jsonb_agg(jsonb_build_object(
                          'id', u.id, 'label', u.label, 'area_id', u.area_id, 'occupancy', u.occupancy,
                          'max_accounts', u.max_accounts,
                          'members', coalesce((select jsonb_agg(jsonb_build_object(
                              'id', m.id, 'full_name', m.full_name, 'phone', m.phone, 'relation', m.relation,
                              'is_holder', m.is_holder, 'active', m.active, 'profile_id', m.profile_id,
                              'activated_at', m.activated_at,
                              'invite_expires', (select max(i.expires_at) from public.member_invites i
                                                  where i.member_id = m.id and i.used_at is null and i.revoked_at is null))
                              order by m.is_holder desc, m.created_at)
                            from public.unit_members m where m.unit_id = u.id and m.active), '[]'::jsonb))
                          order by u.sort_order, u.label)
                        from public.site_units u where u.site_id = p_site and u.active), '[]'::jsonb)
  );
end $$;

-- ───────────── Condóminos: funciones ─────────────
-- Alta o edición de un condómino. La administración da de alta al titular (y a quien quiera);
-- el titular solo agrega familiares de SU casa, dentro del límite de cuentas.
create or replace function public.save_unit_member(p_id uuid, p_unit uuid, p_data jsonb)
returns uuid
language plpgsql
security definer
set search_path to ''
as $$
declare
  u public.site_units%rowtype;
  m public.unit_members%rowtype;
  v_manager boolean;
  v_name text := left(private.norm_text(p_data ->> 'full_name'), 80);
  v_phone text := private.norm_phone(p_data ->> 'phone');
  v_rel text := coalesce(nullif(p_data ->> 'relation', ''), 'family');
  v_holder boolean := coalesce((p_data ->> 'is_holder')::boolean, false);
  v_id uuid;
begin
  if p_id is not null then
    select * into m from public.unit_members where id = p_id;
    if not found then raise exception 'no autorizado' using errcode = '42501'; end if;
    p_unit := m.unit_id;
  end if;
  select * into u from public.site_units where id = p_unit and active;
  if not found then raise exception 'Casa no encontrada.' using errcode = '22023'; end if;
  v_manager := private.manages_residents(u.site_id);
  if not v_manager then
    if not private.is_unit_holder(p_unit) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    -- El titular no crea titulares ni edita al titular.
    v_holder := false;
    if p_id is not null and m.is_holder then
      raise exception 'Los datos del titular los cambia la administración.' using errcode = '42501';
    end if;
  end if;
  if v_name is null or length(v_name) < 2 then
    raise exception 'Escriba el nombre completo.' using errcode = '22023';
  end if;
  if v_phone is not null and v_phone !~ '^\+?[0-9]{8,15}$' then
    raise exception 'Teléfono: un solo número de 8 a 15 dígitos.' using errcode = '22023';
  end if;
  if v_rel not in ('owner', 'tenant', 'family') then
    raise exception 'Relación inválida.' using errcode = '22023';
  end if;
  if not v_manager and v_rel <> 'family' then
    v_rel := 'family';
  end if;
  if p_id is null and (select count(*) from public.unit_members x where x.unit_id = p_unit and x.active) >= u.max_accounts then
    raise exception 'Esta casa ya tiene % cuentas (el máximo). Pida a la administración que suba el límite.', u.max_accounts using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.unit_members (company_id, site_id, unit_id, full_name, phone, relation, is_holder, invited_by)
    values (u.company_id, u.site_id, p_unit, v_name, v_phone, v_rel, v_holder, (select auth.uid()))
    returning id into v_id;
  else
    v_id := p_id;
    update public.unit_members set full_name = v_name, phone = v_phone, relation = v_rel,
           is_holder = case when v_manager then v_holder else is_holder end
     where id = v_id;
  end if;
  if v_holder and v_manager then
    -- Una sola persona titular por casa.
    update public.unit_members set is_holder = false where unit_id = p_unit and id <> v_id and is_holder;
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (u.company_id, (select auth.uid()), case when p_id is null then 'unit_member_added' else 'unit_member_updated' end,
          u.label || case when v_holder then ' (titular)' else '' end);
  return v_id;
end $$;

-- Dar de baja a un condómino (nunca se borra). Si ya no vive en ninguna casa, su cuenta se desactiva.
create or replace function public.deactivate_unit_member(p_member uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  m public.unit_members%rowtype;
  v_label text;
begin
  select * into m from public.unit_members where id = p_member;
  if not found then raise exception 'no autorizado' using errcode = '42501'; end if;
  if not (private.manages_residents(m.site_id) or (private.is_unit_holder(m.unit_id) and not m.is_holder)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.unit_members set active = false, deactivated_at = now() where id = p_member;
  update public.member_invites set revoked_at = now() where member_id = p_member and used_at is null and revoked_at is null;
  if m.profile_id is not null and not exists (
       select 1 from public.unit_members x where x.profile_id = m.profile_id and x.active) then
    update public.profiles set active = false where id = m.profile_id and role = 'resident';
  end if;
  select label into v_label from public.site_units where id = m.unit_id;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (m.company_id, (select auth.uid()), 'unit_member_removed', m.profile_id, v_label);
end $$;

-- Mudanza: se van todos los de la casa.
create or replace function public.unit_move_out(p_unit uuid)
returns int
language plpgsql
security definer
set search_path to ''
as $$
declare
  u public.site_units%rowtype;
  x record;
  n int := 0;
begin
  select * into u from public.site_units where id = p_unit;
  if not found or not private.manages_residents(u.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  for x in select id from public.unit_members where unit_id = p_unit and active loop
    perform public.deactivate_unit_member(x.id);
    n := n + 1;
  end loop;
  update public.site_units set occupancy = 'empty' where id = p_unit;
  return n;
end $$;

-- ───────────── Invitaciones ─────────────
-- Crea el enlace (vence en 72 h, un solo uso). Devuelve el código en claro UNA vez; se guarda solo su huella.
create or replace function public.create_member_invite(p_member uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  m public.unit_members%rowtype;
  v_token text;
  v_exp timestamptz := now() + interval '72 hours';
begin
  select * into m from public.unit_members where id = p_member and active;
  if not found then raise exception 'no autorizado' using errcode = '42501'; end if;
  if not (private.manages_residents(m.site_id) or (private.is_unit_holder(m.unit_id) and not m.is_holder)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if m.profile_id is not null then
    raise exception 'Esta persona ya activó su cuenta.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.sites s where s.id = m.site_id and s.client_id is not null) then
    raise exception 'El sitio no tiene cliente asignado. Asígnelo en Clientes antes de invitar.' using errcode = '22023';
  end if;
  update public.member_invites set revoked_at = now() where member_id = p_member and used_at is null and revoked_at is null;
  v_token := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/=', '-_');
  insert into public.member_invites (company_id, member_id, token_hash, expires_at, created_by)
  values (m.company_id, p_member, encode(extensions.digest(v_token, 'sha256'), 'hex'), v_exp, (select auth.uid()));
  insert into public.audit_log (company_id, actor, action, detail)
  values (m.company_id, (select auth.uid()), 'member_invite_created', m.full_name);
  return jsonb_build_object('token', v_token, 'expires_at', v_exp, 'phone', m.phone, 'full_name', m.full_name);
end $$;

-- Lo que ve quien abre el enlace (sin sesión). Solo datos mínimos.
create or replace function public.member_invite_info(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  i public.member_invites%rowtype;
  m public.unit_members%rowtype;
begin
  select * into i from public.member_invites
   where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if not found then return jsonb_build_object('status', 'invalid'); end if;
  if i.used_at is not null then return jsonb_build_object('status', 'used'); end if;
  if i.revoked_at is not null then return jsonb_build_object('status', 'revoked'); end if;
  if i.expires_at < now() then return jsonb_build_object('status', 'expired'); end if;
  select * into m from public.unit_members where id = i.member_id;
  if not m.active then return jsonb_build_object('status', 'revoked'); end if;
  return jsonb_build_object(
    'status', 'ok',
    'full_name', m.full_name,
    'unit', (select label from public.site_units where id = m.unit_id),
    'site', (select coalesce(c.name, s.name) from public.sites s left join public.clients c on c.id = s.client_id where s.id = m.site_id),
    'expires_at', i.expires_at);
end $$;

-- Canje (solo la Edge Function con la llave de servicio): crea o reutiliza el perfil de condómino
-- y lo liga a la casa. p_user = usuario de Auth ya creado (correo+contraseña) o el de Google.
create or replace function public.redeem_member_invite(p_token text, p_user uuid, p_email text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  i public.member_invites%rowtype;
  m public.unit_members%rowtype;
  s public.sites%rowtype;
  p public.profiles%rowtype;
begin
  select * into i from public.member_invites
   where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') for update;
  if not found or i.used_at is not null or i.revoked_at is not null or i.expires_at < now() then
    raise exception 'El enlace ya no es válido. Pida uno nuevo a la administración.' using errcode = '22023';
  end if;
  select * into m from public.unit_members where id = i.member_id for update;
  if not m.active or m.profile_id is not null then
    raise exception 'El enlace ya no es válido. Pida uno nuevo a la administración.' using errcode = '22023';
  end if;
  select * into s from public.sites where id = m.site_id;
  if s.client_id is null then
    raise exception 'El sitio no tiene cliente asignado.' using errcode = '22023';
  end if;

  select * into p from public.profiles where id = p_user;
  if found then
    if p.role <> 'resident' or p.company_id <> s.company_id or p.client_id <> s.client_id then
      raise exception 'Esta cuenta ya se usa para otra cosa en la app. Use otro correo.' using errcode = '22023';
    end if;
    update public.profiles set active = true where id = p_user;
  else
    insert into public.profiles (id, company_id, client_id, role, full_name, email, phone)
    values (p_user, s.company_id, s.client_id, 'resident', m.full_name, lower(p_email), m.phone);
  end if;

  update public.unit_members set profile_id = p_user, activated_at = now() where id = m.id;
  update public.member_invites set used_at = now() where id = i.id;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (m.company_id, p_user, 'member_invite_redeemed', p_user,
          (select label from public.site_units where id = m.unit_id));
  return jsonb_build_object('ok', true, 'unit', (select label from public.site_units where id = m.unit_id));
end $$;

-- Lo que ve el condómino al entrar: sus casas y, si es titular, quiénes viven con él.
create or replace function public.my_homes()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'member_id', m.id, 'unit_id', u.id, 'unit', u.label, 'site_id', s.id, 'site', s.name,
    'condo', (select c.name from public.clients c where c.id = s.client_id),
    'area', (select a.kind || ' ' || a.name from public.site_areas a where a.id = u.area_id),
    'is_holder', m.is_holder, 'relation', m.relation, 'max_accounts', u.max_accounts,
    'household', case when m.is_holder then coalesce((select jsonb_agg(jsonb_build_object(
        'id', x.id, 'full_name', x.full_name, 'phone', x.phone, 'relation', x.relation, 'is_holder', x.is_holder,
        'activated', x.profile_id is not null,
        'invite_expires', (select max(i.expires_at) from public.member_invites i
                            where i.member_id = x.id and i.used_at is null and i.revoked_at is null))
        order by x.is_holder desc, x.created_at)
      from public.unit_members x where x.unit_id = u.id and x.active), '[]'::jsonb) end)
    order by u.label), '[]'::jsonb)
  from public.unit_members m
  join public.site_units u on u.id = m.unit_id and u.active
  join public.sites s on s.id = u.site_id and s.active
  join public.profiles p on p.id = m.profile_id and p.active
  where m.profile_id = (select auth.uid()) and m.active
$$;

revoke all on function public.save_site_area(uuid, uuid, uuid, text, text, int) from public, anon;
revoke all on function public.remove_site_area(uuid) from public, anon;
revoke all on function public.save_area_units(uuid, text[]) from public, anon;
revoke all on function public.set_unit_settings(uuid, text, int) from public, anon;
revoke all on function public.residents_overview(uuid) from public, anon;
revoke all on function public.save_unit_member(uuid, uuid, jsonb) from public, anon;
revoke all on function public.deactivate_unit_member(uuid) from public, anon;
revoke all on function public.unit_move_out(uuid) from public, anon;
revoke all on function public.create_member_invite(uuid) from public, anon;
revoke all on function public.my_homes() from public, anon;
grant execute on function public.save_site_area(uuid, uuid, uuid, text, text, int) to authenticated;
grant execute on function public.remove_site_area(uuid) to authenticated;
grant execute on function public.save_area_units(uuid, text[]) to authenticated;
grant execute on function public.set_unit_settings(uuid, text, int) to authenticated;
grant execute on function public.residents_overview(uuid) to authenticated;
grant execute on function public.save_unit_member(uuid, uuid, jsonb) to authenticated;
grant execute on function public.deactivate_unit_member(uuid) to authenticated;
grant execute on function public.unit_move_out(uuid) to authenticated;
grant execute on function public.create_member_invite(uuid) to authenticated;
grant execute on function public.my_homes() to authenticated;
-- El enlace se abre sin sesión.
revoke all on function public.member_invite_info(text) from public;
grant execute on function public.member_invite_info(text) to anon, authenticated;
revoke all on function public.redeem_member_invite(text, uuid, text) from public, anon, authenticated;
grant execute on function public.redeem_member_invite(text, uuid, text) to service_role;
