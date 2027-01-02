-- Cierre explícito de una alerta de un guarda (Isaac, 2026-12-01): las respuestas rápidas pasan a ser
-- mensajes de la conversación y la alerta queda "en atención"; solo "Marcar resuelta" la cierra, con
-- quién y cuándo. Si el guarda contesta después, se reabre. Aditivo.

alter table public.alerts
  add column if not exists resolved_at timestamptz,
  add column if not exists resolved_by uuid references public.profiles(id) on delete set null,
  add column if not exists resolved_name text,
  add column if not exists resolved_note text;

-- Lo ya atendido con una respuesta rápida (no escrita) se da por resuelto, como se veía antes.
update public.alerts
   set resolved_at = response_at, resolved_by = response_by, resolved_name = response_name
 where guard_id is not null and response_kind is not null and response_kind <> 'text' and response_at is not null
   and resolved_at is null;

create or replace function public.alert_resolve(p_alert_id uuid, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_note text := left(private.norm_text(p_note), 300);
  v_body text;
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
  v_body := 'Caso resuelto' || coalesce(' · ' || v_note, '');
  update public.alerts
     set resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'staff', 'resolved', v_body);
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, 'respuesta',
            left('Resuelta por ' || coalesce(v_name, 'supervisión') || ' · ' || a.title || coalesce(' · ' || v_note, ''), 2000),
            now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    begin
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Su supervisor cerró el caso',
        coalesce(v_name || ' · ', '') || a.title || coalesce(' · ' || v_note, ''),
        'alert_resolved:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    exception when others then
      raise warning 'alert_resolve push: %', sqlerrm;
    end;
  end if;
end $$;
revoke all on function public.alert_resolve(uuid, text) from public, anon;
grant execute on function public.alert_resolve(uuid, text) to authenticated;

-- El guarda contesta: si el caso estaba resuelto, se reabre (la conversación queda completa).
create or replace function public.alert_reply(p_alert_id uuid, p_body text, p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  u uuid;
  v_site text;
begin
  if v_body is null or v_body = '' then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'guard_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return; end if;
  update public.alerts
     set guard_reply_at = now(), resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null
   where id = a.id;
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, 'respuesta',
            left('Respuesta del guarda · ' || a.title || ' · ' || v_body, 2000), now());
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.alert_recipients(a.company_id, a.site_id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'El guarda respondió: ' || left(v_body, 80),
        coalesce(v_site || ' · ', '') || a.title,
        'alert_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    end loop;
  exception when others then
    raise warning 'alert_reply push: %', sqlerrm;
  end;
end $$;
