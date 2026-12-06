-- El detalle de una alerta con alguien "en camino" muestra quién va, desde qué hora, a qué hora llega
-- y su teléfono (alert_contacts devuelve además la clave 'cover').
create or replace function public.alert_contacts(p_alert_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
begin
  select * into a from public.alerts where id = p_alert_id;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'cover', case when a.cover_state is not null then (
      select jsonb_build_object('id', a.cover_by, 'name', coalesce(a.cover_name, p.full_name), 'phone', p.phone,
                                'state', a.cover_state, 'eta', a.cover_eta, 'since', a.cover_since,
                                'arrived_at', (select ar.happened_at from public.shift_events ar
                                                where ar.event = 'cover_arrived' and ar.ref_id = a.cover_event limit 1))
        from (select 1) x left join public.profiles p on p.id = a.cover_by) end,
    'guard', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone)
                from public.profiles p where p.id = a.guard_id),
    'due', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'shift_id', sh.id, 'starts_at', sh.starts_at, 'state', st.state)
                       order by sh.starts_at)
        from public.shifts sh
        join public.profiles p on p.id = sh.guard_id and p.active
        cross join lateral (select private.shift_state(sh.id) ->> 'state' as state) st
       where sh.site_id = a.site_id and not sh.cancelled
         and sh.starts_at <= now() + interval '30 minutes' and sh.ends_at > now()
         and st.state in ('esperando', 'sin_llegada', 'ausente')), '[]'::jsonb),
    'supervisors', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'last_activity_at', private.supervisor_last_activity(p.id))
                       order by p.full_name)
        from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = a.site_id), '[]'::jsonb));
end $$;
revoke all on function public.alert_contacts(uuid) from public, anon;
grant execute on function public.alert_contacts(uuid) to authenticated;
