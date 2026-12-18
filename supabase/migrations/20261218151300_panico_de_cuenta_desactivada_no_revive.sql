-- Pánico presionado con la cuenta desactivada: no revive al reactivar la cuenta (Isaac, 2026-12-18).
--
-- Causa raíz: trigger_panic y trigger_panic_ticket miran si la cuenta está activa AL LLEGAR, no al PRESIONAR.
-- El pánico rechazado se queda en la cola del teléfono (los pánicos nunca se descartan solos). Si la empresa
-- reactiva la cuenta días después y el guarda entra en ese teléfono, la cola lo reenvía, la cuenta ya está
-- activa y suena como alarma real "HACE N MIN" (caso de las 12:25 del 2026-12-18).
--
-- Corrección: la regla vive en panic_create, por donde pasan los dos caminos. Si a la hora en que se presionó
-- (hora CRUDA del teléfono, sin el tope de 2 h de device_time: un pánico de hace un mes quedaría "hace 2 h" y
-- caería después del alta) la última alta/baja de la bitácora era una BAJA, se rechaza
-- para siempre con 22023 (dato inválido): el APK nuevo lo saca de la fila y se lo muestra al guarda como no
-- enviado; un APK viejo lo sigue reintentando, pero el servidor lo rechaza siempre, así que nunca suena.
-- La bitácora (audit_log 'user_deactivated' / 'user_activated') ya existe desde el módulo 1: no hace falta tabla nueva.

create index if not exists audit_log_alta_baja_idx on public.audit_log (target_user, at desc)
  where action in ('user_activated', 'user_deactivated');

create or replace function private.account_was_off_at(p_uid uuid, p_at timestamptz)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select a.action = 'user_deactivated'
                     from public.audit_log a
                    where a.target_user = p_uid and a.action in ('user_activated', 'user_deactivated') and a.at <= p_at
                    order by a.at desc limit 1), false)
$$;
revoke all on function private.account_was_off_at(uuid, timestamptz) from public, anon, authenticated;

create or replace function private.panic_create(
  p_uid uuid, p_role public.app_role, p_site public.sites, p_post_id uuid,
  p_id uuid, p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_prof public.profiles%rowtype;
  v_name text;
begin
  -- Presionado mientras la cuenta estaba desactivada: rechazado siempre, aunque hoy esté activa.
  if p_happened_at is not null and private.account_was_off_at(p_uid, least(p_happened_at, now())) then
    raise exception 'Este pánico se presionó cuando la cuenta estaba desactivada; no se envió.' using errcode = '22023';
  end if;
  if p_post_id is not null and not exists (
       select 1 from public.site_posts p where p.id = p_post_id and p.site_id = p_site.id) then
    p_post_id := null;
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;

  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline, late_reason)
  values (p_id, p_site.company_id, p_site.id, p_post_id, p_uid, p_role, v_name, v_prof.phone,
          p_lat, p_lng, private.device_time(p_happened_at), private.is_offline(p_happened_at),
          coalesce(p_late_reason, case when private.is_offline(p_happened_at) then 'atraso' end));

  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (p_site.company_id, p_site.id, p_post_id, case when p_role = 'guard' then p_uid end,
          'panic', p_id, 'red', 'PÁNICO',
          v_name || ' presionó el botón de pánico en ' || p_site.name
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end);

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (p_site.company_id, p_uid, 'panic_triggered', p_uid,
          p_id::text || case when p_late_reason = 'sesion_cerrada' then ' (llave de pánico, sin sesión)' else '' end);
  return p_id;
end $$;
revoke all on function private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision, double precision, timestamptz, text) from public, anon, authenticated;
