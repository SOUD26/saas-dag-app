-- Conversación de una alerta (observaciones de Isaac, 2026-11-28).
-- Antes: una sola respuesta que se sobrescribía, el guarda no podía contestar y el administrador no veía nada.
-- Ahora: cada mensaje queda guardado (supervisor/admin/monitoreo y guarda), el guarda puede contestar
-- (alert_reply) y la contestación del guarda reabre la alerta para el supervisor. Un mensaje escrito
-- ("Escribir respuesta") ya no cuenta como atendida: se cierra con Entendido / Voy en camino / etc.
-- La app decide "por atender" con response_kind y guard_reply_at.

create table public.alert_messages (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  alert_id uuid not null references public.alerts(id) on delete cascade,
  site_id uuid references public.sites(id) on delete set null,
  author_id uuid references public.profiles(id) on delete set null,
  author_name text,
  author_role text not null check (author_role in ('staff', 'guard')),
  kind text not null,
  body text not null check (length(body) between 1 and 600),
  created_at timestamptz not null default now()
);
create index alert_messages_alert_idx on public.alert_messages (alert_id, created_at);
alter table public.alert_messages enable row level security;
revoke all on public.alert_messages from anon;
revoke insert, update, delete, truncate, references, trigger on public.alert_messages from authenticated;
create policy alert_messages_select on public.alert_messages for select to authenticated
  using (
    private.is_admin_of(company_id)
    or (private.user_role() = 'supervisor' and site_id is not null and private.sees_site(site_id))
    or private.monitor_company() = company_id
    or exists (select 1 from public.alerts al where al.id = alert_id and al.guard_id = (select auth.uid())));

alter table public.alerts add column if not exists guard_reply_at timestamptz;

-- Lo que ya se había respondido pasa a la conversación.
insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body, created_at)
select al.company_id, al.id, al.site_id, al.response_by, al.response_name, 'staff', al.response_kind,
       coalesce(al.response_note, case al.response_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                 when 'help' then 'Envío apoyo' when 'text' then 'Mensaje' else 'Entendido' end),
       al.response_at
  from public.alerts al where al.response_kind is not null and al.response_at is not null;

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
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'staff', p_kind, coalesce(v_note, v_label));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, 'respuesta',
            left(v_label || ' · ' || a.title || coalesce(' · ' || v_note, ''), 2000), now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      'Su supervisor: ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || md5(coalesce(v_note, '')),
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;
end $$;

-- El guarda contesta. Reabre la alerta para quien la atiende y le avisa.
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
  if v_n = 0 then return; end if;  -- ya llegó (reintento sin señal)
  update public.alerts set guard_reply_at = now() where id = a.id;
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
revoke all on function public.alert_reply(uuid, text, uuid) from public, anon;
grant execute on function public.alert_reply(uuid, text, uuid) to authenticated;
