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
