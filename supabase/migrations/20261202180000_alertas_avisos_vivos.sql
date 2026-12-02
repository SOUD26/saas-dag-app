-- Avisos vivos y chat de alertas para todos los roles (Isaac, 2026-12-02). Aditivo.
-- 1) El supervisor no se enteraba cuando el guarda contestaba: la lista no se actualizaba sola y no había
--    marca de "mensaje nuevo". Ahora alerts y alert_messages salen por Realtime y cada persona de la
--    oficina tiene su propia marca de lectura por alerta (alert_staff_reads).
-- 2) La bitácora decía "Respuesta del supervisor" aunque escribiera el guarda: site_log guarda ahora
--    quién escribió (nombre y rol) y la pantalla lo muestra.

-- ---------- Realtime ----------
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'alerts') then
    alter publication supabase_realtime add table public.alerts;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'alert_messages') then
    alter publication supabase_realtime add table public.alert_messages;
  end if;
end $$;

-- ---------- Lectura por persona ----------
create table if not exists public.alert_staff_reads (
  alert_id uuid not null references public.alerts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (alert_id, user_id)
);
alter table public.alert_staff_reads enable row level security;
revoke all on public.alert_staff_reads from anon;
revoke all on public.alert_staff_reads from authenticated;
grant select, insert, update on public.alert_staff_reads to authenticated;
drop policy if exists alert_staff_reads_own on public.alert_staff_reads;
create policy alert_staff_reads_own on public.alert_staff_reads for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and exists (select 1 from public.alerts al where al.id = alert_id));

-- La persona abrió la conversación: lo que haya hasta ahora queda leído para ella.
create or replace function public.alert_mark_seen(p_alert_id uuid)
returns void
language sql security invoker set search_path = ''
as $$
  insert into public.alert_staff_reads (alert_id, user_id, read_at)
  select al.id, (select auth.uid()), now() from public.alerts al where al.id = p_alert_id
  on conflict (alert_id, user_id) do update set read_at = now();
$$;
revoke all on function public.alert_mark_seen(uuid) from public, anon;
grant execute on function public.alert_mark_seen(uuid) to authenticated;

-- Conversaciones abiertas con mensajes del guarda que esta persona aún no ha leído.
-- security invoker: solo ve lo que ya puede ver por sus permisos (alert_messages y alerts).
create or replace function public.alert_unread()
returns table (alert_id uuid, site_id uuid, site_name text, title text, unread int,
               last_at timestamptz, last_name text, last_body text)
language sql stable security invoker set search_path = ''
as $$
  select m.alert_id, al.site_id, s.name, al.title, count(*)::int, max(m.created_at),
         (array_agg(m.author_name order by m.created_at desc))[1],
         (array_agg(m.body order by m.created_at desc))[1]
    from public.alert_messages m
    join public.alerts al on al.id = m.alert_id
    left join public.sites s on s.id = al.site_id
    left join public.alert_staff_reads r on r.alert_id = m.alert_id and r.user_id = (select auth.uid())
   where m.author_role = 'guard'
     and al.resolved_at is null
     and m.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
   group by m.alert_id, al.site_id, s.name, al.title
   order by max(m.created_at) desc
$$;
revoke all on function public.alert_unread() from public, anon;
grant execute on function public.alert_unread() to authenticated;

-- ---------- Bitácora: quién escribió ----------
alter table public.site_log
  add column if not exists author_name text,
  add column if not exists author_label text;

-- Lo anterior: el rol y el nombre salen del perfil de quien escribió.
update public.site_log l
   set author_name = p.full_name,
       author_label = case p.role::text when 'guard' then 'Guarda' when 'supervisor' then 'Supervisor'
                                        when 'monitoreo' then 'Monitoreo' else 'Administración' end
  from public.profiles p
 where l.category = 'respuesta' and l.author_id = p.id and l.author_label is null;

-- Las tres funciones escriben quién fue en la anotación (y en el aviso al teléfono).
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
  -- quien responde ya leyó la conversación
  insert into public.alert_staff_reads (alert_id, user_id, read_at) values (a.id, v_uid, now())
  on conflict (alert_id, user_id) do update set read_at = now();
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · ' || coalesce(v_note, v_label), 2000), now());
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
    -- "RESUELTA" en mayúsculas: la ficha del sitio lo usa para pintar la anotación en verde.
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · RESUELTA' || coalesce(': ' || v_note, ''), 2000), now());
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
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, 'Guarda', 'respuesta',
            left(a.title || ' · ' || v_body, 2000), now());
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.alert_recipients(a.company_id, a.site_id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        '💬 ' || coalesce(v_name, 'El guarda') || ' (Guarda): ' || left(v_body, 80),
        coalesce(v_site || ' · ', '') || a.title,
        'alert_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    end loop;
  exception when others then
    raise warning 'alert_reply push: %', sqlerrm;
  end;
end $$;
