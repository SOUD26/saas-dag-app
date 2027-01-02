-- Teléfonos registrados (Isaac, 2026-12-13): el guarda pide registro desde su teléfono y el administrador aprueba.
-- Interruptor por empresa "Solo teléfonos de la empresa": si está encendido, SOLO el inicio de turno del guarda
-- exige un teléfono aprobado. Pánico, login y cerrar sesión nunca se bloquean.
-- Solo agrega (la tabla no se borra: dar de baja = status 'revoked').

alter table public.companies
  add column if not exists phones_required boolean not null default false;

create table if not exists public.company_phones (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  phone_key uuid not null,                       -- identificador que crea la app en cada instalación
  label text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'revoked')),
  requested_by uuid references public.profiles(id),
  requested_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id),
  decided_at timestamptz,
  last_seen_at timestamptz,
  unique (company_id, phone_key)
);
alter table public.company_phones enable row level security;
revoke all on public.company_phones from anon, authenticated;
-- Sin políticas: nadie lee ni escribe directo; todo pasa por las funciones de abajo (security definer).

-- ---------- Guarda: ¿mi teléfono está registrado? ----------
create or replace function public.phone_check(p_phone_key uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
  v_req boolean;
  v_status text;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select p.company_id into v_co from public.profiles p where p.id = v_uid and p.active;
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  select c.phones_required into v_req from public.companies c where c.id = v_co;
  update public.company_phones set last_seen_at = now()
   where company_id = v_co and phone_key = p_phone_key
   returning status into v_status;
  return jsonb_build_object('required', coalesce(v_req, false), 'status', v_status);
end $$;

-- ---------- Guarda: pedir registro ----------
create or replace function public.phone_request(p_phone_key uuid, p_label text default null)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
  v_name text;
  v_status text;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_phone_key is null then raise exception 'parámetros inválidos' using errcode = '22023'; end if;
  select p.company_id, p.full_name into v_co, v_name from public.profiles p where p.id = v_uid and p.active;
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  insert into public.company_phones (company_id, phone_key, label, requested_by, last_seen_at)
  values (v_co, p_phone_key, left(coalesce(nullif(trim(p_label), ''), 'Teléfono de ' || coalesce(v_name, 'guarda')), 80), v_uid, now())
  on conflict (company_id, phone_key) do update
    set last_seen_at = now(),
        -- un teléfono dado de baja que vuelve a pedir queda pendiente; uno aprobado no cambia
        status = case when public.company_phones.status = 'revoked' then 'pending' else public.company_phones.status end,
        requested_by = case when public.company_phones.status = 'revoked' then v_uid else public.company_phones.requested_by end,
        requested_at = case when public.company_phones.status = 'revoked' then now() else public.company_phones.requested_at end
  returning status into v_status;
  return v_status;
end $$;

-- ---------- Administrador: ver, aprobar, dar de baja, interruptor ----------
create or replace function public.phones_list(p_company uuid)
returns table (id uuid, label text, status text, requested_by_name text, requested_at timestamptz,
               decided_by_name text, decided_at timestamptz, last_seen_at timestamptz, required boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select f.id, f.label, f.status, rb.full_name, f.requested_at, db.full_name, f.decided_at, f.last_seen_at,
           (select c.phones_required from public.companies c where c.id = p_company)
      from public.company_phones f
      left join public.profiles rb on rb.id = f.requested_by
      left join public.profiles db on db.id = f.decided_by
     where f.company_id = p_company
     order by (f.status = 'pending') desc, f.requested_at desc
     limit 500;
end $$;

create or replace function public.phone_decide(p_id uuid, p_approve boolean, p_label text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v public.company_phones%rowtype;
begin
  select * into v from public.company_phones where id = p_id;
  if not found or not coalesce(private.is_admin_of(v.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.company_phones
     set status = case when p_approve then 'approved' else 'revoked' end,
         label = coalesce(left(nullif(trim(p_label), ''), 80), label),
         decided_by = (select auth.uid()), decided_at = now()
   where id = p_id;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v.company_id, (select auth.uid()), case when p_approve then 'phone_approved' else 'phone_revoked' end, p_id::text);
end $$;

create or replace function public.set_phones_required(p_company uuid, p_required boolean)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.companies set phones_required = p_required
   where id = p_company and phones_required is distinct from p_required;
  if found then
    insert into public.audit_log (company_id, actor, action, detail)
    values (p_company, (select auth.uid()), 'phones_required_set', p_required::text);
  end if;
end $$;

-- ---------- Inicio de turno: exige teléfono aprobado solo si la empresa lo pidió ----------
-- Misma función de siempre con un parámetro más al final (con valor por defecto): los APK viejos siguen llamándola igual.
-- Lo que llegó sin señal (más de 5 min de atraso) NO se rechaza: un fallo de conexión nunca debe dejar sin turno al guarda.
drop function if exists public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz);
create function public.record_verification(
  p_client_id uuid, p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real,
  p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text,
  p_photo_path text, p_happened_at timestamptz default null, p_phone_key uuid default null)
returns table (r_id uuid, r_within boolean, r_flagged boolean, r_reason text)
language plpgsql security definer set search_path = '' as $$
declare
  v public.shift_verifications%rowtype;
  rec record;
  v_co uuid;
begin
  if p_client_id is not null then
    select * into v from public.shift_verifications where client_id = p_client_id;
    if found then
      if v.guard_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select v.id, v.within_perimeter, v.flagged, v.flag_reason;
      return;
    end if;
  end if;
  if p_kind = 'shift_start' and not private.is_offline(p_happened_at) then
    select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
    if exists (select 1 from public.companies c where c.id = v_co and c.phones_required)
       and not exists (select 1 from public.company_phones f
                        where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved') then
      raise exception 'teléfono no registrado' using errcode = '22023';
    end if;
  end if;
  select * into rec from public.register_verification(p_site_id, p_device_id, p_kind, p_method, p_face_score,
                                                     p_matched_guard_id, p_lat, p_lng, p_fallback_reason, p_photo_path);
  update public.shift_verifications
     set client_id = p_client_id, happened_at = private.device_time(p_happened_at), offline = private.is_offline(p_happened_at)
   where id = rec.r_id;
  return query select rec.r_id, rec.r_within, rec.r_flagged, rec.r_reason;
end $$;

revoke all on function public.phone_check(uuid) from public, anon;
revoke all on function public.phone_request(uuid, text) from public, anon;
revoke all on function public.phones_list(uuid) from public, anon;
revoke all on function public.phone_decide(uuid, boolean, text) from public, anon;
revoke all on function public.set_phones_required(uuid, boolean) from public, anon;
revoke all on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid) from public, anon;
grant execute on function public.phone_check(uuid) to authenticated;
grant execute on function public.phone_request(uuid, text) to authenticated;
grant execute on function public.phones_list(uuid) to authenticated;
grant execute on function public.phone_decide(uuid, boolean, text) to authenticated;
grant execute on function public.set_phones_required(uuid, boolean) to authenticated;
grant execute on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid) to authenticated;
