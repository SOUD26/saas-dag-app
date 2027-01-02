-- Bitácora del guarda: detalle completo de una anotación y mensajes de alerta solo de personas.
--
-- 1) guard_log_detail: lo que el guarda ve al tocar una anotación (hora, tipo, quién, sitio, puesto,
--    notas, foto y estado del caso si la anotación abrió uno). Mismas reglas de lectura que site_log
--    para el guarda: su sitio y los últimos 3 días.
-- 2) El guarda ve la foto de SU propio incidente (antes solo la veían admin, supervisor y monitoreo).
-- 3) guard_alert_threads: el guarda ve solo conversaciones donde hay un mensaje escrito por una
--    persona, y dentro de ellas solo los mensajes de personas. Los avisos internos de escalera
--    (role 'system': "Supervisor sin responder…", "Pasó al administrador…") nunca llegan al guarda.

create or replace function public.guard_log_detail(p_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'id', l.id,
    'category', l.category,
    'body', l.body,
    'happened_at', l.happened_at,
    'offline', l.offline,
    'author_name', coalesce(l.author_name, (select p.full_name from public.profiles p where p.id = l.author_id)),
    'author_label', l.author_label,
    'mine', l.author_id = (select auth.uid()),
    'site', (select s.name from public.sites s where s.id = l.site_id),
    'post', (select sp.name from public.site_posts sp where sp.id = l.post_id),
    'photo_path', l.photo_path,
    'case_no', al.case_no,
    'case_state', al.case_state,
    'case_outcome', case when al.case_state = 'closed' then al.case_outcome end,
    'case_closed_at', case when al.case_state = 'closed' then al.closed_at end
  )
  from public.site_log l
  left join lateral (
    select a.case_no, a.case_state, a.case_outcome, a.closed_at
      from public.alerts a
     where a.source = 'other' and a.source_id = l.id
     order by a.created_at desc limit 1
  ) al on true
  where l.id = p_id
    and private.user_role() = 'guard'
    and private.sees_site(l.site_id)
    and l.happened_at > now() - interval '3 days'
$$;
revoke all on function public.guard_log_detail(uuid) from public, anon;
grant execute on function public.guard_log_detail(uuid) to authenticated;

-- El autor de un incidente (guarda) también ve su foto.
create or replace function private.can_view_incident_photo(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    private.is_admin_of(private.try_uuid((storage.foldername(p_name))[1]))
    or (private.user_role() = 'supervisor'
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]),
                            private.try_uuid((storage.foldername(p_name))[1]))
        and private.sees_site(private.try_uuid((storage.foldername(p_name))[2])))
    or (private.monitor_company() is not null
        and private.monitor_company() = private.try_uuid((storage.foldername(p_name))[1])
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]),
                            private.try_uuid((storage.foldername(p_name))[1])))
    or (private.user_role() = 'guard'
        and exists (select 1 from public.site_log l
                     where l.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))
                       and l.author_id = (select auth.uid())
                       and p_name = l.company_id::text || '/' || l.site_id::text || '/' || l.id::text || '.jpg')),
    false)
$$;

create or replace function public.guard_alert_threads()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by (t ->> 'unread')::boolean desc, t ->> 'last_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'title', al.title,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'resolved_at', case when al.case_state = 'closed' or al.review_pending is false then al.resolved_at end,
      'resolved_name', al.resolved_name,
      'resolved_note', al.resolved_note,
      'case_state', al.case_state,
      'case_outcome', case when al.case_state = 'closed' then al.case_outcome end,
      'fault_type', case when al.case_state = 'closed' then al.fault_type end,
      'last_at', (select max(m.created_at) from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system'),
      'unread', exists (select 1 from public.alert_messages m
                         where m.alert_id = al.id and m.author_role not in ('guard', 'system')
                           and m.created_at > coalesce(al.guard_read_at, '-infinity'::timestamptz)),
      'messages', (select jsonb_agg(jsonb_build_object('role', m.author_role, 'name', m.author_name,
                                                       'kind', m.kind, 'body', m.body, 'at', m.created_at)
                                    order by m.created_at)
                     from public.alert_messages m
                    where m.alert_id = al.id and m.author_role <> 'system')
    ) as t
    from public.alerts al
    where al.guard_id = (select auth.uid())
      and al.created_at > now() - interval '7 days'
      and (al.resolved_at is null or al.resolved_at > now() - interval '7 days')
      and exists (select 1 from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system')
    order by al.created_at desc
    limit 20
  ) x
$$;
revoke all on function public.guard_alert_threads() from public, anon;
grant execute on function public.guard_alert_threads() to authenticated;
