-- Corrige 20261128044043: site_log.id no tiene valor por defecto (gen_random_uuid()) y los
-- disparadores nunca pueden deshacer un pánico, una alerta ni el registro que la creó.

create or replace function private.panic_log()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.site_id is null then return new; end if;
  begin
  if tg_op = 'INSERT' then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
    values (gen_random_uuid(), new.company_id, new.site_id, new.post_id, new.sender_id, 'panico',
            'Botón de pánico activado por ' || coalesce(new.sender_name, 'sin nombre')
              || case when new.offline then ' (enviado sin señal)' else '' end,
            coalesce(new.happened_at, new.created_at), coalesce(new.offline, false));
  elsif new.attended_at is not null and old.attended_at is null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), new.company_id, new.site_id, new.post_id, new.attended_by, 'panico',
            'Pánico atendido por ' || coalesce(new.attended_name, 'sin nombre')
              || ' · ' || greatest(1, ceil(extract(epoch from (new.attended_at - coalesce(new.happened_at, new.created_at))) / 60))::int
              || ' min después',
            new.attended_at);
  end if;
  exception when others then
    -- La bitácora nunca puede impedir que salga un pánico.
    raise warning 'panic_log: %', sqlerrm;
  end;
  return new;
end $$;

create or replace function private.alert_notify()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source in ('panic', 'relief') then
    return new;
  end if;
  begin
  select s.name into v_site from public.sites s where s.id = new.site_id;
  for u in select * from private.alert_recipients(new.company_id, new.site_id) loop
    if u is distinct from new.guard_id then
      perform private.push_enqueue(
        u, new.company_id, 'alert',
        case new.severity when 'red' then '🔴 ' else '🟠 ' end || new.title,
        coalesce(v_site || ' · ', '') || coalesce(left(new.detail, 300), ''),
        'alert:' || new.id::text || ':' || u::text,
        jsonb_build_object('site_id', new.site_id, 'alert_id', new.id),
        interval '6 hours');
    end if;
  end loop;
  exception when others then
    -- Un aviso que falla nunca deshace la alerta ni el registro que la creó.
    raise warning 'alert_notify: %', sqlerrm;
  end;
  return new;
end $$;

create or replace function public.alert_respond(p_alert_id uuid, p_kind text, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_note text := left(private.norm_text(p_note), 300);
  v_label text;
begin
  if p_kind not in ('ack', 'on_way') then
    raise exception 'respuesta inválida' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.response_kind = p_kind then return; end if;  -- ya respondió lo mismo
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, 'respuesta',
            left(v_label || ' · ' || a.title || coalesce(' · ' || v_note, ''), 2000), now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      'Su supervisor: ' || v_label,
      coalesce(v_name || ' · ', '') || a.title || coalesce(' · ' || v_note, ''),
      'alert_resp:' || a.id::text || ':' || p_kind,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;
end $$;
