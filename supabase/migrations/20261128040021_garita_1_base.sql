-- Modo garita, parte 1: tipo de empresa, dispositivos de garita vinculados con QR,
-- porteros con PIN y jornadas. Plan en el documento `plan-garita` del Project.
-- La garita es un usuario de auth SIN perfil: no entra por ninguna regla RLS;
-- todo lo hace por funciones gate_* que validan private.gate_device().

alter table public.companies
  add column if not exists kind text not null default 'security';
do $$ begin
  alter table public.companies add constraint companies_kind_check check (kind in ('security', 'condominium'));
exception when duplicate_object then null; end $$;

alter table public.devices
  add column if not exists kind text not null default 'phone',
  add column if not exists auth_user_id uuid references auth.users(id) on delete set null,
  add column if not exists linked_by uuid references public.profiles(id) on delete set null,
  add column if not exists last_seen_at timestamptz,
  add column if not exists revoked_at timestamptz,
  add column if not exists revoked_by uuid references public.profiles(id) on delete set null;
do $$ begin
  alter table public.devices add constraint devices_kind_check check (kind in ('phone', 'gate'));
exception when duplicate_object then null; end $$;
create unique index if not exists devices_auth_user_uq on public.devices(auth_user_id) where auth_user_id is not null;

-- Porteros (no tienen cuenta): nombre + PIN de 4 dígitos. Sin políticas: solo por funciones.
create table if not exists public.gatekeepers (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  full_name text not null check (length(full_name) between 2 and 80),
  pin_hash text not null,
  active boolean not null default true,
  failed_attempts smallint not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
create index if not exists gatekeepers_site_idx on public.gatekeepers(site_id);
alter table public.gatekeepers enable row level security;

-- Jornada del portero en un dispositivo de garita
create table if not exists public.gate_sessions (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  device_id uuid not null references public.devices(id) on delete cascade,
  gatekeeper_id uuid not null references public.gatekeepers(id) on delete cascade,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  end_reason text check (end_reason in ('end', 'replaced', 'revoked'))
);
create unique index if not exists gate_sessions_open_uq on public.gate_sessions(device_id) where ended_at is null;
create index if not exists gate_sessions_site_idx on public.gate_sessions(site_id, started_at desc);
alter table public.gate_sessions enable row level security;
create policy gate_sessions_select on public.gate_sessions for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));

-- Códigos de vinculación (QR): se guarda solo el hash. Sin políticas.
create table if not exists public.gate_link_codes (
  code_hash text primary key,
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  label text not null,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_at timestamptz,
  device_id uuid references public.devices(id) on delete set null
);
alter table public.gate_link_codes enable row level security;

alter table public.access_entries
  add column if not exists entry_gatekeeper_id uuid references public.gatekeepers(id) on delete set null,
  add column if not exists exit_gatekeeper_id uuid references public.gatekeepers(id) on delete set null,
  add column if not exists entry_gate_session_id uuid references public.gate_sessions(id) on delete set null;

-- ---------------------------------------------------------------------------
-- El dispositivo de garita del usuario actual (o nada)
create or replace function private.gate_device()
returns public.devices
language sql stable security definer set search_path = ''
as $$
  select d.* from public.devices d
  join public.sites s on s.id = d.site_id and s.active
  join public.companies c on c.id = d.company_id and c.active
  where d.auth_user_id = (select auth.uid()) and d.kind = 'gate' and d.active
$$;

create or replace function private.gate_hash(p_code text)
returns text language sql immutable set search_path = ''
as $$ select encode(extensions.digest(upper(btrim(coalesce(p_code, ''))), 'sha256'), 'hex') $$;

-- Admin del sitio crea un código de 10 min, un solo uso
create or replace function public.gate_link_create(p_site_id uuid, p_label text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  v_code text := '';
  v_alpha text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_label text := left(private.norm_text(p_label), 60);
  v_exp timestamptz := now() + interval '10 minutes';
  i int;
begin
  select * into v_site from public.sites where id = p_site_id and active;
  if not found or not coalesce(private.is_admin_of(v_site.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not v_site.visitor_control then
    raise exception 'activa primero el control de visitas en este sitio' using errcode = '22023';
  end if;
  for i in 1..8 loop
    v_code := v_code || substr(v_alpha, 1 + (get_byte(extensions.gen_random_bytes(1), 0) % 32), 1);
  end loop;
  -- un código vivo por sitio: los anteriores sin usar vencen
  update public.gate_link_codes set expires_at = now()
   where site_id = p_site_id and used_at is null and expires_at > now();
  insert into public.gate_link_codes (code_hash, company_id, site_id, label, created_by, expires_at)
  values (private.gate_hash(v_code), v_site.company_id, p_site_id, coalesce(v_label, 'Garita'),
          (select auth.uid()), v_exp);
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_site.company_id, (select auth.uid()), 'gate_link_code', 'Sitio ' || v_site.name);
  return jsonb_build_object('code', v_code, 'expires_at', v_exp);
end $$;

-- Solo para la Edge Function gate-link (service_role)
create or replace function public.gate_link_check(p_code text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('site_id', s.id, 'site_name', s.name, 'label', g.label)
  from public.gate_link_codes g
  join public.sites s on s.id = g.site_id and s.active and s.visitor_control
  join public.companies c on c.id = g.company_id and c.active
  where g.code_hash = private.gate_hash(p_code) and g.used_at is null and g.expires_at > now()
$$;

create or replace function public.gate_link_claim(p_code text, p_user uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g public.gate_link_codes%rowtype;
  v_dev uuid;
  v_name text;
begin
  select * into g from public.gate_link_codes
   where code_hash = private.gate_hash(p_code) for update;
  if not found or g.used_at is not null or g.expires_at <= now() then
    raise exception 'código inválido o vencido' using errcode = '22023';
  end if;
  select s.name into v_name from public.sites s
   where s.id = g.site_id and s.active and s.visitor_control;
  if not found then
    raise exception 'código inválido o vencido' using errcode = '22023';
  end if;
  insert into public.devices (company_id, site_id, label, active, kind, auth_user_id, linked_by, last_seen_at)
  values (g.company_id, g.site_id, g.label, true, 'gate', p_user, g.created_by, now())
  returning id into v_dev;
  update public.gate_link_codes set used_at = now(), device_id = v_dev where code_hash = g.code_hash;
  insert into public.audit_log (company_id, actor, action, detail)
  values (g.company_id, g.created_by, 'gate_linked', 'Garita "' || g.label || '" en ' || v_name);
  return jsonb_build_object('device_id', v_dev, 'site_id', g.site_id, 'site_name', v_name);
end $$;

revoke all on function public.gate_link_check(text) from public, anon, authenticated;
revoke all on function public.gate_link_claim(text, uuid) from public, anon, authenticated;
grant execute on function public.gate_link_check(text) to service_role;
grant execute on function public.gate_link_claim(text, uuid) to service_role;

-- Todo lo que la garita necesita. null si el usuario no es una garita.
create or replace function public.gate_context()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  d public.devices%rowtype;
  s public.sites%rowtype;
begin
  d := private.gate_device();
  if d.id is null then return null; end if;
  select * into s from public.sites where id = d.site_id;
  update public.devices set last_seen_at = now()
   where id = d.id and (last_seen_at is null or last_seen_at < now() - interval '1 minute');
  return jsonb_build_object(
    'server_time', now(),
    'device', jsonb_build_object('id', d.id, 'label', d.label),
    'company', (select jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind)
                from public.companies c where c.id = d.company_id),
    'site', jsonb_build_object('id', s.id, 'name', s.name, 'address', s.address,
                               'visitor_control', s.visitor_control, 'site_mode', s.site_mode,
                               'vehicle_doc_rule', s.vehicle_doc_rule),
    'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'label', u.label) order by u.sort_order), '[]'::jsonb)
              from public.site_units u where u.site_id = s.id and u.active),
    'visitor_companies', (select coalesce(jsonb_agg(jsonb_build_object('id', vc.id, 'name', vc.name) order by vc.name), '[]'::jsonb)
                          from public.visitor_companies vc where vc.company_id = d.company_id and vc.active),
    'gatekeepers', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'name', k.full_name) order by k.full_name), '[]'::jsonb)
                    from public.gatekeepers k where k.site_id = s.id and k.active),
    'session', (select jsonb_build_object('id', gs.id, 'gatekeeper_id', gs.gatekeeper_id,
                                          'gatekeeper_name', k.full_name, 'started_at', gs.started_at)
                from public.gate_sessions gs join public.gatekeepers k on k.id = gs.gatekeeper_id
                where gs.device_id = d.id and gs.ended_at is null and k.active)
  );
end $$;

-- El portero empieza su jornada con PIN. Nunca lanza error por PIN malo (así se guarda el intento).
create or replace function public.gate_start(p_gatekeeper_id uuid, p_pin text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  d public.devices%rowtype;
  k public.gatekeepers%rowtype;
  v_id uuid;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  select * into k from public.gatekeepers
   where id = p_gatekeeper_id and site_id = d.site_id and active for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Portero no encontrado');
  end if;
  if k.locked_until is not null and k.locked_until > now() then
    return jsonb_build_object('ok', false, 'error',
      'Demasiados intentos. Espere ' || ceil(extract(epoch from (k.locked_until - now())) / 60)::int || ' min o pida al administrador un PIN nuevo.');
  end if;
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' or extensions.crypt(p_pin, k.pin_hash) <> k.pin_hash then
    update public.gatekeepers
       set failed_attempts = failed_attempts + 1,
           locked_until = case when failed_attempts + 1 >= 5 then now() + interval '15 minutes' end
     where id = k.id;
    return jsonb_build_object('ok', false, 'error',
      case when k.failed_attempts + 1 >= 5 then 'PIN incorrecto. Bloqueado 15 min.'
           else 'PIN incorrecto' end);
  end if;
  update public.gatekeepers set failed_attempts = 0, locked_until = null where id = k.id;
  update public.gate_sessions set ended_at = now(), end_reason = 'replaced'
   where device_id = d.id and ended_at is null;
  insert into public.gate_sessions (company_id, site_id, device_id, gatekeeper_id)
  values (d.company_id, d.site_id, d.id, k.id) returning id into v_id;
  return jsonb_build_object('ok', true, 'session',
    jsonb_build_object('id', v_id, 'gatekeeper_id', k.id, 'gatekeeper_name', k.full_name, 'started_at', now()));
end $$;

create or replace function public.gate_end()
returns void
language plpgsql security definer set search_path = ''
as $$
declare d public.devices%rowtype;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  update public.gate_sessions set ended_at = now(), end_reason = 'end'
   where device_id = d.id and ended_at is null;
end $$;

-- ---------------------------------------------------------------------------
-- Administración (admin de la empresa o del condominio; supervisor del sitio solo ve)
create or replace function public.gatekeepers_list(p_site_id uuid)
returns table (id uuid, full_name text, active boolean, locked boolean, last_started_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.sites s where s.id = p_site_id
                 and (private.is_admin_of(s.company_id)
                      or (private.user_role() = 'supervisor' and private.sees_site(s.id)))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select k.id, k.full_name, k.active, coalesce(k.locked_until > now(), false),
           (select max(gs.started_at) from public.gate_sessions gs where gs.gatekeeper_id = k.id)
    from public.gatekeepers k where k.site_id = p_site_id
    order by k.active desc, k.full_name;
end $$;

create or replace function public.gatekeeper_save(p_site_id uuid, p_id uuid, p_full_name text,
                                                  p_pin text default null, p_active boolean default true)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  v_name text := left(private.norm_text(p_full_name), 80);
  v_id uuid := p_id;
begin
  select * into v_site from public.sites where id = p_site_id;
  if not found or not coalesce(private.is_admin_of(v_site.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_name is null or length(v_name) < 2 then
    raise exception 'escribe el nombre del portero' using errcode = '22023';
  end if;
  if p_pin is not null and p_pin !~ '^[0-9]{4}$' then
    raise exception 'el PIN debe tener 4 números' using errcode = '22023';
  end if;
  if p_pin in ('0000', '1111', '1234', '4321', '2222', '9999') then
    raise exception 'ese PIN es muy fácil de adivinar' using errcode = '22023';
  end if;
  if v_id is null then
    if p_pin is null then
      raise exception 'pon un PIN de 4 números' using errcode = '22023';
    end if;
    insert into public.gatekeepers (company_id, site_id, full_name, pin_hash, active, created_by)
    values (v_site.company_id, p_site_id, v_name, extensions.crypt(p_pin, extensions.gen_salt('bf')),
            coalesce(p_active, true), (select auth.uid()))
    returning id into v_id;
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_site.company_id, (select auth.uid()), 'gatekeeper_created', v_name || ' · ' || v_site.name);
  else
    update public.gatekeepers
       set full_name = v_name,
           active = coalesce(p_active, active),
           pin_hash = case when p_pin is null then pin_hash else extensions.crypt(p_pin, extensions.gen_salt('bf')) end,
           failed_attempts = case when p_pin is null then failed_attempts else 0 end,
           locked_until = case when p_pin is null then locked_until end,
           updated_at = now()
     where id = v_id and site_id = p_site_id;
    if not found then
      raise exception 'portero no encontrado' using errcode = '22023';
    end if;
    if p_active is false then
      update public.gate_sessions set ended_at = now(), end_reason = 'revoked'
       where gatekeeper_id = v_id and ended_at is null;
    end if;
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_site.company_id, (select auth.uid()), 'gatekeeper_updated',
            v_name || case when p_pin is not null then ' · PIN cambiado' else '' end
                   || case when p_active is false then ' · desactivado' else '' end);
  end if;
  return v_id;
end $$;

create or replace function public.gate_devices_list(p_site_id uuid)
returns table (id uuid, label text, active boolean, created_at timestamptz, last_seen_at timestamptz,
               gatekeeper_name text, session_started_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.sites s where s.id = p_site_id
                 and (private.is_admin_of(s.company_id)
                      or (private.user_role() = 'supervisor' and private.sees_site(s.id)))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select d.id, d.label, d.active, d.created_at, d.last_seen_at, k.full_name, gs.started_at
    from public.devices d
    left join public.gate_sessions gs on gs.device_id = d.id and gs.ended_at is null
    left join public.gatekeepers k on k.id = gs.gatekeeper_id
    where d.site_id = p_site_id and d.kind = 'gate'
    order by d.active desc, d.created_at desc;
end $$;

create or replace function public.gate_device_revoke(p_device_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare d public.devices%rowtype;
begin
  select * into d from public.devices where id = p_device_id and kind = 'gate' for update;
  if not found or not coalesce(private.is_admin_of(d.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not d.active then return; end if;
  update public.devices set active = false, revoked_at = now(), revoked_by = (select auth.uid())
   where id = d.id;
  update public.gate_sessions set ended_at = now(), end_reason = 'revoked'
   where device_id = d.id and ended_at is null;
  insert into public.audit_log (company_id, actor, action, detail)
  values (d.company_id, (select auth.uid()), 'gate_revoked', 'Garita "' || d.label || '"');
end $$;

revoke all on function public.gate_link_create(uuid, text) from public, anon;
revoke all on function public.gate_context() from public, anon;
revoke all on function public.gate_start(uuid, text) from public, anon;
revoke all on function public.gate_end() from public, anon;
revoke all on function public.gatekeepers_list(uuid) from public, anon;
revoke all on function public.gatekeeper_save(uuid, uuid, text, text, boolean) from public, anon;
revoke all on function public.gate_devices_list(uuid) from public, anon;
revoke all on function public.gate_device_revoke(uuid) from public, anon;
grant execute on function public.gate_link_create(uuid, text), public.gate_context(), public.gate_start(uuid, text),
  public.gate_end(), public.gatekeepers_list(uuid), public.gatekeeper_save(uuid, uuid, text, text, boolean),
  public.gate_devices_list(uuid), public.gate_device_revoke(uuid) to authenticated;
