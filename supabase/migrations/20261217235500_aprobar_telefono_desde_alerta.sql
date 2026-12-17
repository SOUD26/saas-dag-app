-- Aprobar el teléfono de un guarda DESDE la alerta "No se guardó: ..." (antes "Registro no aceptado") (Isaac, 2026-12-17).
-- Caso: se contrata un guarda y se manda a cubrir un sitio sin teléfono registrado disponible; en vez de reconfigurar
-- el sitio, el administrador (o el súper admin) le da permiso temporal: N veces (1 a 5) o aprueba el teléfono para siempre.
-- Solo agrega. Pánico, login y cierre de sesión siguen sin bloquearse nunca. No cambia colores ni escalera de alertas.

-- Permiso temporal por GUARDA (sirve con cualquier teléfono). Se gasta 1 uso al iniciar turno; vence a las 48 h.
create table if not exists public.phone_grants (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  guard_id uuid not null references public.profiles(id),
  uses_total int not null check (uses_total between 1 and 5),
  uses_left int not null check (uses_left between 0 and 5),
  granted_by uuid references public.profiles(id),
  granted_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '48 hours',
  last_used_at timestamptz,
  alert_id uuid references public.alerts(id) on delete set null
);
create index if not exists phone_grants_guard_idx on public.phone_grants (guard_id, granted_at desc);
alter table public.phone_grants enable row level security;
revoke all on public.phone_grants from anon, authenticated;
-- Sin políticas: solo por funciones.

-- ¿Tiene el guarda permiso temporal? Con p_consume gasta un uso (inicio de turno); sin él solo mira
-- (recibir el puesto: vale si queda un uso o si se usó en las últimas 12 h, para que recibir + iniciar no se coman 2 usos).
create or replace function private.phone_grant_ok(p_company uuid, p_guard uuid, p_consume boolean) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if p_consume then
    select g.id into v_id from public.phone_grants g
     where g.company_id = p_company and g.guard_id = p_guard and g.uses_left > 0 and g.expires_at > now()
     order by g.granted_at limit 1 for update;
    if v_id is null then return false; end if;
    update public.phone_grants set uses_left = uses_left - 1, last_used_at = now() where id = v_id;
    return true;
  end if;
  return exists (
    select 1 from public.phone_grants g
     where g.company_id = p_company and g.guard_id = p_guard
       and ((g.uses_left > 0 and g.expires_at > now()) or g.last_used_at > now() - interval '12 hours'));
end $$;
revoke all on function private.phone_grant_ok(uuid, uuid, boolean) from public, anon, authenticated;

-- Inicio de turno: igual que antes, más el permiso temporal.
create or replace function public.record_verification(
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
    if private.phones_required_for(v_co, p_site_id)
       and not exists (select 1 from public.company_phones f
                        where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved')
       and not private.phone_grant_ok(v_co, (select auth.uid()), true) then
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
revoke all on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid) from public, anon;
grant execute on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid) to authenticated;

-- Recibir el puesto: igual que antes, más el permiso temporal (sin gastar uso).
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
       and not private.phone_grant_ok(v_co, (select auth.uid()), false) then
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
                  where g.company_id = v_co and g.guard_id = v_uid and g.uses_left > 0 and g.expires_at > now()) then
    v_req := false;
  end if;
  return jsonb_build_object('required', v_req, 'status', v_status);
end $$;
revoke all on function public.phone_check(uuid, uuid) from public, anon;
grant execute on function public.phone_check(uuid, uuid) to authenticated;

-- ¿Qué se puede hacer con esta alerta? (para la pantalla). Solo administrador de la empresa o súper admin.
create or replace function public.phone_grant_info(p_alert uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_name text;
  v_pending uuid;
begin
  select * into a from public.alerts where id = p_alert;
  if not found or not coalesce(private.is_admin_of(a.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select p.full_name into v_name from public.profiles p where p.id = a.guard_id;
  select f.id into v_pending from public.company_phones f
   where f.company_id = a.company_id and f.requested_by = a.guard_id and f.status = 'pending'
   order by f.requested_at desc limit 1;
  return jsonb_build_object(
    'applies', a.guard_id is not null and a.source = 'other' and (a.title like 'No se guardó:%' or a.title like 'Registro no aceptado%')
               and coalesce(a.detail, '') like '%teléfono no registrado%',
    'guard_name', v_name,
    'has_pending_phone', v_pending is not null,
    'uses_left', coalesce((select sum(g.uses_left) from public.phone_grants g
                            where g.company_id = a.company_id and g.guard_id = a.guard_id and g.expires_at > now()), 0));
end $$;
revoke all on function public.phone_grant_info(uuid) from public, anon;
grant execute on function public.phone_grant_info(uuid) to authenticated;

-- Decidir desde la alerta: 'uses' (p_uses 1 a 5), 'permanent' (aprueba el teléfono que el guarda pidió) o 'reject'.
-- Cierra la alerta como justificada con nota (no es falta del guarda) y deja todo en la bitácora.
create or replace function public.phone_grant_decide(p_alert uuid, p_mode text, p_uses int default 1, p_note text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_who text;
  v_ph uuid;
  v_msg text;
  v_note text := left(private.norm_text(p_note), 120);
begin
  select * into a from public.alerts where id = p_alert for update;
  if not found or not coalesce(private.is_admin_of(a.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.guard_id is null or a.source <> 'other' or (a.title not like 'No se guardó:%' and a.title not like 'Registro no aceptado%')
     or coalesce(a.detail, '') not like '%teléfono no registrado%' then
    raise exception 'esta alerta no es de un teléfono no registrado' using errcode = '22023';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if p_mode not in ('uses', 'permanent', 'reject') then
    raise exception 'opción inválida' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = a.guard_id;
  select full_name into v_who from public.profiles where id = v_uid;
  v_name := coalesce(v_name, 'el guarda');

  if p_mode = 'uses' then
    if p_uses is null or p_uses < 1 or p_uses > 5 then
      raise exception 'elige de 1 a 5 veces' using errcode = '22023';
    end if;
    insert into public.phone_grants (company_id, guard_id, uses_total, uses_left, granted_by, alert_id)
    values (a.company_id, a.guard_id, p_uses, p_uses, v_uid, a.id);
    v_msg := 'Teléfono aprobado para ' || v_name || ': ' || p_uses || (case when p_uses = 1 then ' sola vez' else ' veces' end)
             || ' (vence en 48 h)';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_uses', a.guard_id::text || ':' || p_uses::text || ':alert ' || a.id::text);
  elsif p_mode = 'permanent' then
    select f.id into v_ph from public.company_phones f
     where f.company_id = a.company_id and f.requested_by = a.guard_id and f.status = 'pending'
     order by f.requested_at desc limit 1;
    if v_ph is null then
      raise exception 'este guarda aún no pidió registrar su teléfono: pídale que toque "Pedir registro" o use una cantidad de veces'
        using errcode = '22023';
    end if;
    update public.company_phones set status = 'approved', decided_by = v_uid, decided_at = now() where id = v_ph;
    v_msg := 'Teléfono de ' || v_name || ' aprobado para siempre';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_approved', v_ph::text || ':alert ' || a.id::text);
  else
    update public.company_phones set status = 'revoked', decided_by = v_uid, decided_at = now()
     where company_id = a.company_id and requested_by = a.guard_id and status = 'pending';
    v_msg := 'Teléfono de ' || v_name || ' rechazado';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_rejected', a.guard_id::text || ':alert ' || a.id::text);
  end if;

  v_msg := v_msg || ' por ' || coalesce(v_who, 'administración') || coalesce(' · ' || v_note, '');
  perform public.case_close(a.id, 'justified', null, v_msg);
  return jsonb_build_object('ok', true, 'message', v_msg);
end $$;
revoke all on function public.phone_grant_decide(uuid, text, int, text) from public, anon;
grant execute on function public.phone_grant_decide(uuid, text, int, text) to authenticated;
