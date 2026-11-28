-- Avisos al supervisor y bitácora completa (2026-11-27, Isaac: "el incidente no le avisó a nadie"
-- y "el pánico no deja registro en la bitácora").
-- 1) Toda alerta roja o naranja (salvo pánico y relevo, que ya avisan por su lado) suena en el
--    celular de los supervisores del sitio; si el sitio no tiene supervisor, en el de los administradores.
-- 2) El supervisor (o el admin) responde "Entendido" o "Voy en camino": queda en la bitácora y le
--    llega al guarda.
-- 3) El pánico queda en la bitácora: quién lo activó y quién lo atendió.

alter table public.site_log drop constraint site_log_category_check;
alter table public.site_log add constraint site_log_category_check check (category = any (array[
  'sin_novedad', 'novedad', 'incidente', 'mantenimiento', 'visita_supervisor', 'relevo', 'panico', 'respuesta']));

alter table public.alerts
  add column if not exists response_kind text check (response_kind in ('ack', 'on_way')),
  add column if not exists response_by uuid references public.profiles(id) on delete set null,
  add column if not exists response_name text,
  add column if not exists response_note text,
  add column if not exists response_at timestamptz;

-- Quién recibe el aviso de una alerta del sitio
create or replace function private.alert_recipients(p_company uuid, p_site uuid)
returns setof uuid
language plpgsql stable security definer set search_path = ''
as $$
begin
  return query
    select ss.supervisor_id from public.supervisor_sites ss
    join public.profiles p on p.id = ss.supervisor_id and p.active and p.role = 'supervisor'
    where p_site is not null and ss.site_id = p_site;
  if not found then
    return query
      select p.id from public.profiles p
      where p.company_id = p_company and p.active and p.role = 'company_admin';
  end if;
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
  return new;
end $$;

create trigger trg_alert_notify after insert on public.alerts
  for each row execute function private.alert_notify();

-- Respuesta del supervisor o del admin a una alerta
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
revoke all on function public.alert_respond(uuid, text, text) from public, anon;
grant execute on function public.alert_respond(uuid, text, text) to authenticated;

-- Pánico en la bitácora
create or replace function private.panic_log()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.site_id is null then return new; end if;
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
  return new;
end $$;

create trigger trg_panic_log_insert after insert on public.panic_events
  for each row execute function private.panic_log();
create trigger trg_panic_log_attended after update of attended_at on public.panic_events
  for each row execute function private.panic_log();
