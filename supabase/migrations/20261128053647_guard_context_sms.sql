-- guard_context: + teléfonos para el SMS de respaldo del pánico (supervisores del sitio, luego administradores).
create or replace function public.guard_context()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_me public.profiles%rowtype;
begin
  select * into v_me from public.profiles where id = v_uid and active and role = 'guard';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'server_time', now(),
    'guard', jsonb_build_object('id', v_me.id, 'name', v_me.full_name, 'phone', v_me.phone,
                                'avatar_path', v_me.avatar_path),
    'company', (select jsonb_build_object('id', c.id, 'name', c.name, 'code', c.code,
                                          'face_required', c.face_required)
                from public.companies c where c.id = v_me.company_id),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object(
        'site_id', s.id, 'name', s.name, 'address', s.address,
        'lat', s.lat, 'lng', s.lng, 'radius_m', s.radius_m,
        'visitor_control', s.visitor_control, 'rounds_required', s.rounds_required,
        'vehicle_doc_rule', s.vehicle_doc_rule,
        'site_mode', s.site_mode,
        'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'label', u.label) order by u.sort_order), '[]'::jsonb)
                  from public.site_units u where u.site_id = s.id and u.active),
        'emergency', (select coalesce(jsonb_agg(jsonb_build_object('kind', en.kind, 'label', en.label, 'phone', en.phone)
                       order by en.sort_order), '[]'::jsonb)
                      from public.site_emergency_numbers en where en.site_id = s.id and en.active),
        'sms_contacts', (select coalesce(jsonb_agg(jsonb_build_object('name', c.full_name, 'phone', c.phone, 'wave', c.wave)
                          order by c.wave, c.full_name), '[]'::jsonb)
                         from (select sp.full_name, sp.phone, 1 as wave
                                 from public.supervisor_sites ss2
                                 join public.profiles sp on sp.id = ss2.supervisor_id and sp.active and sp.role = 'supervisor'
                                where ss2.site_id = s.id and sp.phone is not null
                               union all
                               select ad.full_name, ad.phone, 2
                                 from public.profiles ad
                                where ad.company_id = s.company_id and ad.active and ad.role = 'company_admin'
                                  and ad.phone is not null) c),
        'my_post_id', gs.post_id,
        'posts', (select coalesce(jsonb_agg(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'orders', p.orders, 'orders_updated_at', p.orders_updated_at,
                     'cover_from', p.cover_from, 'cover_to', p.cover_to, 'shift_hours', p.shift_hours,
                     'last', (select jsonb_build_object('kind', h.kind, 'actor_id', h.actor_id,
                                                        'actor_name', a.full_name, 'at', h.created_at)
                              from public.post_handovers h
                              left join public.profiles a on a.id = h.actor_id
                              where h.post_id = p.id
                              order by h.created_at desc, h.id desc limit 1))
                   order by p.sort_order), '[]'::jsonb)
                  from public.site_posts p where p.site_id = s.id and p.active),
        'supervisors', (select coalesce(jsonb_agg(jsonb_build_object(
                           'id', sp.id, 'name', sp.full_name, 'phone', sp.phone, 'avatar_path', sp.avatar_path)
                         order by sp.full_name), '[]'::jsonb)
                        from public.supervisor_sites ss
                        join public.profiles sp on sp.id = ss.supervisor_id and sp.active and sp.role = 'supervisor'
                        where ss.site_id = s.id))
        order by s.name)
      from public.guard_sites gs
      join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = v_uid and gs.active), '[]'::jsonb),
    'shifts', coalesce((
      select jsonb_agg(jsonb_build_object('id', sh.id, 'site_id', sh.site_id, 'post_id', sh.post_id,
                                          'starts_at', sh.starts_at, 'ends_at', sh.ends_at)
                       order by sh.starts_at)
      from public.shifts sh
      where sh.guard_id = v_uid and not sh.cancelled
        and sh.ends_at > now() - interval '12 hours' and sh.starts_at < now() + interval '36 hours'), '[]'::jsonb),
    'docs', coalesce((
      select jsonb_agg(jsonb_build_object('name', d.type_name, 'expires_on', d.expires_on,
                                          'status', d.status, 'days_left', d.days_left))
      from public.document_alerts(v_me.company_id, 30) d
      where d.owner_id = v_uid), '[]'::jsonb),
    'responses', coalesce((
      select jsonb_agg(jsonb_build_object('alert_id', al.id, 'title', al.title, 'kind', al.response_kind,
                                          'name', al.response_name, 'note', al.response_note, 'at', al.response_at)
                       order by al.response_at desc)
      from public.alerts al
      where al.guard_id = v_uid and al.response_at > now() - interval '12 hours'), '[]'::jsonb),
    'pending_report', (
      select jsonb_build_object('panic_id', pe.id, 'site_id', pe.site_id, 'at', pe.happened_at)
      from public.panic_events pe
      where pe.sender_id = v_uid and pe.site_id is not null and pe.created_at > now() - interval '24 hours'
        and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)
      order by pe.created_at desc limit 1)
  );
end $function$;
