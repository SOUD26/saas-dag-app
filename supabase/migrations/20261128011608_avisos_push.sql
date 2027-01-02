-- Avisos al teléfono con la pantalla bloqueada (Firebase), 2026-11-27. Aditivo.
-- Una sola cola (push_outbox) para todo lo que no es pánico: cada fila es un aviso a UNA persona.
-- Al insertar, un disparador llama a la Edge Function `send-push` (pg_net), que lo manda como mensaje
-- de datos (type "notice") a los teléfonos de esa persona; el servicio nativo de la app lo muestra con sonido.
-- dedupe_key único: la misma situación nunca avisa dos veces. Si falla, se reintenta cada minuto (3 veces).
-- Quién recibe:
--   * Foto de punto (programada o solicitud del cliente): el guarda de turno, cuando el aviso se vuelve visible.
--   * Relevo no llegó: el guarda (al pasar la hora), los supervisores del sitio (a los 15 min; si no hay
--     supervisor, los administradores) y otra vez el guarda cuando el supervisor decide.
-- El guarda trabaja con el teléfono de la empresa (APK); el aviso llega al usuario que tiene la sesión abierta
-- en ese teléfono (device_tokens pasa el token al nuevo usuario al iniciar sesión).

create table public.push_outbox (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid references public.companies(id) on delete cascade,
  kind text not null,
  title text not null,
  body text not null default '',
  data jsonb not null default '{}'::jsonb,
  dedupe_key text not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '30 minutes',
  claimed_at timestamptz,
  sent_at timestamptz,
  tries smallint not null default 0,
  last_error text
);
create index push_outbox_pending_idx on public.push_outbox (created_at) where sent_at is null;
alter table public.push_outbox enable row level security;
revoke all on public.push_outbox from anon, authenticated;

alter table public.photo_tasks add column if not exists notified_at timestamptz;

create or replace function private.push_enqueue(p_user uuid, p_company uuid, p_kind text, p_title text,
                                                p_body text, p_key text, p_data jsonb default '{}'::jsonb,
                                                p_ttl interval default interval '30 minutes')
returns void
language sql volatile security definer set search_path = '' as $$
  insert into public.push_outbox (user_id, company_id, kind, title, body, data, dedupe_key, expires_at)
  select p_user, p_company, p_kind, left(p_title, 120), left(coalesce(p_body, ''), 400),
         coalesce(p_data, '{}'::jsonb), p_key, now() + p_ttl
  where p_user is not null
  on conflict (dedupe_key) do nothing
$$;

create or replace function private.push_call(p_id uuid)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform net.http_post(
    url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
    body := case when p_id is null then '{}'::jsonb else jsonb_build_object('id', p_id) end,
    timeout_milliseconds := 8000);
exception when others then
  null;  -- el aviso queda en la cola y se reintenta
end $$;

create or replace function private.push_after_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.push_call(new.id);
  return null;
end $$;

create trigger trg_push_after_insert after insert on public.push_outbox
  for each row execute function private.push_after_insert();

-- ---------- Foto de punto ----------
create or replace function private.photo_notify_one(p_task uuid)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_guard uuid;
  v_mins int;
begin
  select pt.*, pp.name as point_name, pp.instructions, sc.full_name as contact_name
    into t
    from public.photo_tasks pt
    join public.photo_points pp on pp.id = pt.point_id
    left join public.site_contacts sc on sc.id = pt.requested_for
   where pt.id = p_task and pt.status = 'pending' and pt.notify_at <= now() and pt.notified_at is null
   for update of pt;
  if not found then return; end if;
  select d.guard_id into v_guard from private.photo_duty(t.site_id) d;
  v_guard := coalesce(v_guard, t.guard_id);
  v_mins := greatest(1, ceil(extract(epoch from t.expires_at - now()) / 60)::int);
  if t.kind = 'request' then
    perform private.push_enqueue(v_guard, t.company_id, 'photo_request', 'Piden foto: ' || t.point_name,
      coalesce(t.contact_name, 'El cliente') || coalesce(': "' || t.note || '"', '') || ' · tiene ' || v_mins || ' min',
      'photo:' || t.id, jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
  else
    perform private.push_enqueue(v_guard, t.company_id, 'photo', 'Foto: ' || t.point_name,
      'Tiene ' || v_mins || ' min.' || coalesce(' ' || t.instructions, ''),
      'photo:' || t.id, jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
  end if;
  update public.photo_tasks set notified_at = now() where id = p_task;
end $$;

-- Solicitud del cliente que ya se puede atender: aviso al instante.
create or replace function private.photo_task_after_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'pending' and new.notify_at <= now() then
    perform private.photo_notify_one(new.id);
  end if;
  return null;
end $$;

create trigger trg_photo_task_notify after insert on public.photo_tasks
  for each row execute function private.photo_task_after_insert();

-- ---------- Relevo ----------
create or replace function private.relief_notify_due()
returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  p record;
  c record;
  v_name text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, st.company_id
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
    where sp.active
  loop
    select * into c from private.relief_check(p.id);
    if c.guard_id is null then continue; end if;
    select full_name into v_name from public.profiles where id = c.next_guard_id;
    perform private.push_enqueue(c.guard_id, p.company_id, 'relief_late', 'Su relevo no ha llegado',
      'No deje el puesto. ' || coalesce(v_name, 'El relevo') || ' debía llegar a las ' ||
      to_char(c.ends_at at time zone private.photo_tz(), 'HH24:MI') || '. Su supervisor ya fue avisado.',
      'relief:' || c.shift_id || ':late', jsonb_build_object('site_id', p.site_id, 'post_id', p.id),
      interval '2 hours');
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function private.relief_coverage_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_site text;
  v_post text;
  v_guard uuid;
  v_gname text;
  v_key text := 'relief:' || coalesce(new.shift_id, new.id)::text;
  r record;
begin
  select s.name, sp.name into v_site, v_post
    from public.site_posts sp join public.sites s on s.id = sp.site_id where sp.id = new.post_id;
  if tg_op = 'INSERT' and new.kind = 'stayed' then
    select full_name into v_gname from public.profiles where id = new.covering_id;
    for r in
      select ss.supervisor_id as uid from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = new.site_id
      union
      select p.id from public.profiles p
       where p.company_id = new.company_id and p.role = 'company_admin' and p.active
         and not exists (select 1 from public.supervisor_sites ss2
                           join public.profiles p2 on p2.id = ss2.supervisor_id and p2.active
                          where ss2.site_id = new.site_id)
    loop
      perform private.push_enqueue(r.uid, new.company_id, 'relief_supervisor', 'El relevo no llegó: ' || v_site,
        v_post || ' · ' || coalesce(v_gname, 'El guarda') || ' sigue en el puesto. Decida en la ficha del sitio.',
        v_key || ':sup:' || r.uid, jsonb_build_object('site_id', new.site_id, 'post_id', new.post_id),
        interval '2 hours');
    end loop;
  elsif tg_op = 'INSERT' and new.kind = 'supervisor' then
    select c.guard_id into v_guard from private.relief_check(new.post_id) c;
    perform private.push_enqueue(v_guard, new.company_id, 'relief_decision', 'Su supervisor viene a cubrir',
      'Espere a que llegue y entréguele el puesto.', v_key || ':supervisor',
      jsonb_build_object('site_id', new.site_id, 'post_id', new.post_id), interval '2 hours');
  elsif tg_op = 'UPDATE' and new.kind = 'stayed' and old.decided_by is null and new.decided_by is not null
        and new.ended_at is null then
    perform private.push_enqueue(new.covering_id, new.company_id, 'relief_decision', 'Siga en el puesto',
      'Su supervisor le pide quedarse hasta que llegue el relevo.', v_key || ':stay',
      jsonb_build_object('site_id', new.site_id, 'post_id', new.post_id), interval '2 hours');
  end if;
  return null;
end $$;

create trigger trg_relief_coverage_notify after insert or update on public.shift_coverages
  for each row execute function private.relief_coverage_notify();

-- ---------- Cada minuto ----------
create or replace function private.push_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_photos int := 0;
  v_relief int;
begin
  for t in
    select id from public.photo_tasks
     where status = 'pending' and notified_at is null and notify_at <= now()
       and notify_at > now() - interval '6 hours'
  loop
    perform private.photo_notify_one(t.id);
    v_photos := v_photos + 1;
  end loop;
  v_relief := private.relief_notify_due();
  -- Reintento de lo que no salió (sin señal de Firebase, función caída, etc.).
  if exists (select 1 from public.push_outbox
              where sent_at is null and tries < 3 and expires_at > now()
                and created_at < now() - interval '50 seconds'
                and (claimed_at is null or claimed_at < now() - interval '50 seconds')) then
    perform private.push_call(null);
  end if;
  return jsonb_build_object('photos', v_photos, 'relief_checked', v_relief);
end $$;

revoke execute on function private.push_enqueue(uuid, uuid, text, text, text, text, jsonb, interval),
  private.push_call(uuid), private.photo_notify_one(uuid), private.relief_notify_due(), private.push_tick()
  from public, anon, authenticated;

select cron.unschedule('push-tick') where exists (select 1 from cron.job where jobname = 'push-tick');
select cron.schedule('push-tick', '* * * * *', 'select private.push_tick()');
