-- Alertas como conversación (Isaac, 2026-12-02). Aditivo.
-- 1) Cada mensaje guarda el rol de quien atendió (supervisor, administración, monitoreo o guarda).
-- 2) El guarda marca como leído (guard_read_at) y ve sus conversaciones completas (guard_alert_threads).
-- 3) Administración y monitoreo ya podían atender (alert_respond / alert_resolve los aceptaban); ahora
--    queda registrado con su rol y los avisos al guarda dicen quién escribió.

alter table public.alert_messages drop constraint if exists alert_messages_author_role_check;
alter table public.alert_messages add constraint alert_messages_author_role_check
  check (author_role in ('staff', 'guard', 'supervisor', 'admin', 'monitor'));

alter table public.alerts add column if not exists guard_read_at timestamptz;

-- Rol con el que atiende quien llama (para la conversación y la bitácora).
create or replace function private.alert_actor_role() returns text
language sql stable security definer set search_path = ''
as $$
  select case private.user_role()::text
           when 'supervisor' then 'supervisor'
           when 'monitoreo' then 'monitor'
           when 'guard' then 'guard'
           else 'admin' end
$$;
revoke all on function private.alert_actor_role() from public, anon;
grant execute on function private.alert_actor_role() to authenticated;

create or replace function private.alert_role_label(p_role text) returns text
language sql immutable set search_path = ''
as $$
  select case p_role when 'supervisor' then 'Supervisor' when 'monitor' then 'Monitoreo'
                     when 'guard' then 'Guarda' else 'Administración' end
$$;

create or replace function public.alert_respond(p_alert_id uuid, p_kind text, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_note text := left(private.norm_text(p_note), 300);
  v_label text;
begin
  if p_kind not in ('ack', 'calling', 'help', 'on_way', 'text') then
    raise exception 'respuesta inválida' using errcode = '22023';
  end if;
  if p_kind = 'text' and v_note is null then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.response_kind = p_kind and a.response_note is not distinct from v_note then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, p_kind, coalesce(v_note, v_label));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, 'respuesta',
            left(a.title || ' · ' || v_who || coalesce(' ' || v_name, '') || ': ' || v_label
                 || coalesce(' · ' || v_note, ''), 2000), now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      v_who || ': ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || md5(coalesce(v_note, '')),
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;
end $$;

create or replace function public.alert_resolve(p_alert_id uuid, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_note text := left(private.norm_text(p_note), 300);
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.resolved_at is not null then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.alerts
     set resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'resolved', 'Caso resuelto' || coalesce(' · ' || v_note, ''));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, 'respuesta',
            left(a.title || ' · RESUELTA por ' || v_who || coalesce(' ' || v_name, '') || coalesce(': ' || v_note, ''), 2000),
            now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    begin
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        v_who || ' cerró el caso',
        coalesce(v_name || ' · ', '') || a.title || coalesce(' · ' || v_note, ''),
        'alert_resolved:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    exception when others then
      raise warning 'alert_resolve push: %', sqlerrm;
    end;
  end if;
end $$;

-- El guarda marca la conversación como leída.
create or replace function public.alert_mark_read(p_alert_id uuid)
returns void
language sql security definer set search_path = ''
as $$
  update public.alerts set guard_read_at = now()
   where id = p_alert_id and guard_id = (select auth.uid());
$$;
revoke all on function public.alert_mark_read(uuid) from public, anon;
grant execute on function public.alert_mark_read(uuid) to authenticated;

-- Conversaciones del guarda: abiertas y cerradas de los últimos 7 días. La pantalla de inicio solo
-- muestra las abiertas; las cerradas quedan en un historial aparte.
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
      'resolved_at', al.resolved_at,
      'resolved_name', al.resolved_name,
      'resolved_note', al.resolved_note,
      'last_at', (select max(m.created_at) from public.alert_messages m where m.alert_id = al.id),
      'unread', exists (select 1 from public.alert_messages m
                         where m.alert_id = al.id and m.author_role <> 'guard'
                           and m.created_at > coalesce(al.guard_read_at, '-infinity'::timestamptz)),
      'messages', (select jsonb_agg(jsonb_build_object('role', m.author_role, 'name', m.author_name,
                                                       'kind', m.kind, 'body', m.body, 'at', m.created_at)
                                    order by m.created_at)
                     from public.alert_messages m where m.alert_id = al.id)
    ) as t
    from public.alerts al
    where al.guard_id = (select auth.uid())
      and al.created_at > now() - interval '7 days'
      and (al.resolved_at is null or al.resolved_at > now() - interval '7 days')
      and exists (select 1 from public.alert_messages m where m.alert_id = al.id)
    order by al.created_at desc
    limit 20
  ) x
$$;
revoke all on function public.guard_alert_threads() from public, anon;
grant execute on function public.guard_alert_threads() to authenticated;
