-- Puntualidad del último turno y cumplimiento de reportes con foto (24 h) en el resumen del supervisor.

-- Último turno programado del sitio que ya debió empezar (24 h): a qué hora le tocaba, a qué hora
-- inició de verdad (primer "iniciar turno" del guarda en ese sitio) y cuántos minutos tarde.
-- status: on_time | late | missing (pasó la tolerancia y no ha iniciado) | waiting (aún en tolerancia).
create or replace function private.site_punctuality(p_site uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $f$
  select jsonb_build_object(
    'name', p.full_name,
    'scheduled', sh.starts_at,
    'grace', sh.grace_minutes,
    'started_at', v.started,
    'late_min', case when v.started is not null
                     then greatest(0, floor(extract(epoch from (v.started - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'status', case
      when v.started is null and now() > sh.starts_at + make_interval(mins => sh.grace_minutes) then 'missing'
      when v.started is null then 'waiting'
      when v.started > sh.starts_at + make_interval(mins => sh.grace_minutes) then 'late'
      else 'on_time' end)
  from public.shifts sh
  left join public.profiles p on p.id = sh.guard_id
  left join lateral (
    select min(coalesce(sv.happened_at, sv.created_at)) as started
      from public.shift_verifications sv
     where sv.guard_id = sh.guard_id and sv.site_id = sh.site_id and sv.kind = 'shift_start'
       and coalesce(sv.happened_at, sv.created_at) between sh.starts_at - interval '2 hours' and sh.ends_at
  ) v on true
  where sh.site_id = p_site and not coalesce(sh.cancelled, false)
    and sh.starts_at <= now() and sh.starts_at > now() - interval '24 hours'
  order by sh.starts_at desc
  limit 1
$f$;
revoke all on function private.site_punctuality(uuid) from public, anon, authenticated;

-- (Se agregan 'punctuality' y 'photo_24h'.)
-- Resumen por sitio para la pantalla del supervisor: quién está de turno en cada puesto,
-- próximo turno (24 h), alertas por atender, números de emergencia que faltan y visitas dentro.
-- Solo supervisor (sus sitios) y administradores (su empresa). El guarda y el cliente no.
create or replace function public.supervisor_overview()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_role text := private.user_role()::text;
  v_out jsonb;
begin
  if v_role is null or v_role not in ('supervisor', 'company_admin', 'super_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(x order by x ->> 'name'), '[]'::jsonb) into v_out
  from (
    select jsonb_build_object(
      'id', s.id,
      'name', s.name,
      'status', s.status,
      'active', s.active,
      'review_note', s.review_note,
      'address', s.address,
      'visitor_control', s.visitor_control,
      -- Último que recibió cada puesto activo y no lo ha entregado (15 días).
      'on_duty', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'post', sp.name, 'guard_id', l.actor_id, 'name', p.full_name, 'phone', p.phone, 'since', l.created_at)
               order by sp.name)
          from (select distinct on (h.post_id) h.post_id, h.kind, h.actor_id, h.created_at
                  from public.post_handovers h
                 where h.site_id = s.id and h.kind in ('reception', 'delivery')
                   and h.created_at > now() - interval '15 days'
                 order by h.post_id, h.created_at desc, h.id desc) l
          join public.site_posts sp on sp.id = l.post_id and sp.active
          left join public.profiles p on p.id = l.actor_id
         where l.kind = 'reception'), '[]'::jsonb),
      'posts', (select count(*) from public.site_posts sp where sp.site_id = s.id and sp.active),
      'next_shift', (
        select jsonb_build_object('name', p.full_name, 'starts_at', sh.starts_at, 'phone', p.phone)
          from public.shifts sh
          left join public.profiles p on p.id = sh.guard_id
         where sh.site_id = s.id and not coalesce(sh.cancelled, false)
           and sh.starts_at > now() and sh.starts_at < now() + interval '24 hours'
         order by sh.starts_at limit 1),
      'pending_alerts', (
        select count(*) from public.alerts a
         where a.site_id = s.id and a.severity in ('red', 'orange')
           and a.response_kind is null and a.reviewed_at is null
           and a.created_at > now() - interval '7 days'),
      'pending_red', (
        select count(*) from public.alerts a
         where a.site_id = s.id and a.severity = 'red'
           and a.response_kind is null and a.reviewed_at is null
           and a.created_at > now() - interval '7 days'),
      'missing_emergency', nullif(concat_ws(' y ',
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'police') then 'Policía' end,
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'fire') then 'Bomberos' end), ''),
      'punctuality', private.site_punctuality(s.id),
      'photo_24h', (
        select jsonb_build_object(
                 'done', count(*) filter (where t.status = 'done'),
                 'missed', count(*) filter (where t.status in ('expired', 'cannot_leave')))
          from public.photo_tasks t
         where t.site_id = s.id and t.notify_at > now() - interval '24 hours' and t.notify_at <= now()),
      'inside', case when s.visitor_control then (
        select count(*) from public.access_entries e
         where e.site_id = s.id and e.exited_at is null and e.entered_at > now() - interval '24 hours') end
    ) as x
    from public.sites s
    where coalesce(private.sees_site(s.id), false)
  ) t;
  return v_out;
end $$;
revoke all on function public.supervisor_overview() from public, anon;
grant execute on function public.supervisor_overview() to authenticated;
