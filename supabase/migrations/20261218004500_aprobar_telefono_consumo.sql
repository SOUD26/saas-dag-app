-- Permiso temporal de teléfono: TAMBIÉN recibir el puesto gasta un uso (antes solo el inicio de turno,
-- y "una sola vez" permitía recibir puestos sin límite hasta vencer a las 48 h).
-- Llegada = inicio de turno + recibir puesto: la segunda operación dentro de 15 min del último uso es gratis.
create or replace function private.phone_grant_ok(p_company uuid, p_guard uuid, p_consume boolean) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if exists (select 1 from public.phone_grants g
              where g.company_id = p_company and g.guard_id = p_guard
                and g.last_used_at > now() - interval '15 minutes') then
    return true;
  end if;
  if not p_consume then
    return exists (select 1 from public.phone_grants g
                    where g.company_id = p_company and g.guard_id = p_guard
                      and g.uses_left > 0 and g.expires_at > now());
  end if;
  select g.id into v_id from public.phone_grants g
   where g.company_id = p_company and g.guard_id = p_guard and g.uses_left > 0 and g.expires_at > now()
   order by g.granted_at limit 1 for update;
  if v_id is null then return false; end if;
  update public.phone_grants set uses_left = uses_left - 1, last_used_at = now() where id = v_id;
  return true;
end $$;
revoke all on function private.phone_grant_ok(uuid, uuid, boolean) from public, anon, authenticated;

-- Recibir el puesto: igual que antes, más el permiso temporal (gasta un uso, salvo dentro de 15 min del último).
create or replace function public.record_handover(
  p_client_id uuid, p_post_id uuid, p_kind text, p_items jsonb, p_note text default null,
  p_device_id uuid default null, p_shift_id uuid default null, p_orders_seen boolean default false,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null,
  p_phone_key uuid default null)
returns table (r_id uuid, r_result text, r_severity text, r_detail text)
language plpgsql security definer set search_path = '' as $$
declare
  h public.post_handovers%rowtype;
  rec record;
  v_co uuid;
  v_site uuid;
begin
  if p_client_id is not null then
    select * into h from public.post_handovers where client_id = p_client_id;
    if found then
      if h.actor_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select h.id, h.result, h.severity,
        (select a.detail from public.alerts a where a.source = 'handover' and a.source_id = h.id);
      return;
    end if;
  end if;
  if p_kind = 'reception' and p_phone_key is not null and not private.is_offline(p_happened_at) then
    select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
    select sp.site_id into v_site from public.site_posts sp where sp.id = p_post_id;
    if v_site is not null and private.phones_required_for(v_co, v_site)
       and not exists (select 1 from public.company_phones f
                        where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved')
       and not private.phone_grant_ok(v_co, (select auth.uid()), true) then
      raise exception 'teléfono no registrado' using errcode = '22023';
    end if;
  end if;
  select * into rec from public.submit_handover(p_post_id, p_kind, p_items, p_note, p_device_id, p_shift_id,
                                               p_orders_seen, p_lat, p_lng);
  update public.post_handovers
     set client_id = p_client_id, happened_at = private.device_time(p_happened_at), offline = private.is_offline(p_happened_at)
   where id = rec.r_id;
  return query select rec.r_id, rec.r_result, rec.r_severity, rec.r_detail;
end $$;
revoke all on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid) from public, anon;
grant execute on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid) to authenticated;

-- phone_check: con permiso temporal vigente el teléfono "no exige" registro (la app deja pasar; APK viejos también).
create or replace function public.phone_check(p_phone_key uuid, p_site uuid default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
  v_status text;
  v_req boolean;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select p.company_id into v_co from public.profiles p where p.id = v_uid and p.active;
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  update public.company_phones set last_seen_at = now()
   where company_id = v_co and phone_key = p_phone_key
   returning status into v_status;
  v_req := private.phones_required_for(v_co, p_site);
  if v_req and v_status is distinct from 'approved'
     and exists (select 1 from public.phone_grants g
                  where g.company_id = v_co and g.guard_id = v_uid
                    and ((g.uses_left > 0 and g.expires_at > now()) or g.last_used_at > now() - interval '15 minutes')) then
    v_req := false;
  end if;
  return jsonb_build_object('required', v_req, 'status', v_status);
end $$;
revoke all on function public.phone_check(uuid, uuid) from public, anon;
grant execute on function public.phone_check(uuid, uuid) to authenticated;
