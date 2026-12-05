-- Fallas vistas en la prueba real (Isaac, 2026-12-03). Aditivo e idempotente.
-- 1) PEDIR FOTO: lo que responde el guarda (foto, "no puedo" con su razón, o silencio) le llega a quien
--    la pidió como aviso con push y banner que no se quita hasta que lo abre. La solicitud abre una
--    conversación (la misma de las alertas) para que el admin pregunte y el guarda conteste.
-- 2) UN HECHO, UN CASO: un guarda que no llega generaba 4-5 alertas (no ha iniciado, 30 min, relevo no
--    llegó, 1 hora, puesto sin guarda). Ahora la primera abre el caso y lo demás se agrega a su línea de
--    tiempo; se resuelve una sola vez.
-- 3) VIGILAR AL SUPERVISOR: aviso sin atender sube marcado "supervisor sin responder", el supervisor
--    muestra su última actividad (y se avisa si está inactivo con guardas de turno), y ningún sitio dice
--    "todo en orden" si tiene avisos sin respuesta.
-- Nada se borra: todo se agrega a alert_messages / alert_case_events.

-- ============================================================ columnas y ajustes
alter table public.alerts add column if not exists asked_by uuid references public.profiles(id) on delete set null;

alter table public.companies
  add column if not exists supervisor_idle_minutes int not null default 30
    check (supervisor_idle_minutes between 5 and 480);

-- ============================================================ 1) PEDIR FOTO = CONVERSACIÓN
-- Asegura que la solicitud tenga su caso (alerta) y lo devuelve. Amarilla mientras todo va bien.
create or replace function private.photo_request_alert(p_task uuid)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  t public.photo_tasks%rowtype;
  v_id uuid;
  v_point text;
  v_asker text;
  v_mins int;
begin
  select * into t from public.photo_tasks where id = p_task;
  if not found or t.kind <> 'request' then return null; end if;
  select id into v_id from public.alerts where source = 'photo' and source_id = p_task;
  if v_id is not null then return v_id; end if;
  select name into v_point from public.photo_points where id = t.point_id;
  v_asker := coalesce(private.photo_asker_name(p_task), 'La central');
  v_mins := greatest(1, ceil(extract(epoch from t.expires_at - t.notify_at) / 60)::int);
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, asked_by)
  values (t.company_id, t.site_id, t.guard_id, 'photo', p_task, 'yellow',
          'Foto pedida: ' || coalesce(v_point, 'punto'),
          v_asker || ' pidió una foto' || coalesce(': “' || t.note || '”', '') || ' · plazo ' || v_mins || ' min',
          t.requested_by)
  on conflict (source, source_id) do nothing
  returning id into v_id;
  if v_id is null then
    select id into v_id from public.alerts where source = 'photo' and source_id = p_task;
    return v_id;
  end if;
  -- Una solicitud que sale bien no es una falta por revisar.
  update public.alerts set review_pending = false, suggested_fault = null where id = v_id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (t.company_id, v_id, t.site_id, 'Sistema', 'system', 'photo_asked',
          v_asker || ' pidió foto de ' || coalesce(v_point, 'un punto') || coalesce(': “' || t.note || '”', '') ||
          ' · el guarda tiene ' || v_mins || ' min');
  return v_id;
end $$;
revoke all on function private.photo_request_alert(uuid) from public, anon, authenticated;

create or replace function private.photo_request_open() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind = 'request' then
    begin
      perform private.photo_request_alert(new.id);
    exception when others then
      raise warning 'photo_request_open: %', sqlerrm;
    end;
  end if;
  return null;
end $$;
revoke all on function private.photo_request_open() from public, anon, authenticated;
drop trigger if exists trg_photo_request_open on public.photo_tasks;
create trigger trg_photo_request_open after insert on public.photo_tasks
  for each row execute function private.photo_request_open();

-- Lo que pasó con la solicitud (foto enviada, "no puedo", sin respuesta) llega a quien la pidió.
create or replace function private.photo_request_outcome() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_alert uuid;
  a public.alerts%rowtype;
  v_point text;
  v_guard_id uuid := coalesce(new.done_by, new.guard_id);
  v_guard text;
  v_site text;
  v_kind text;
  v_role text := 'guard';
  v_body text;
  v_title text;
  v_ptitle text;
  v_mins int;
  u uuid;
begin
  if new.kind <> 'request' or new.status not in ('done', 'cannot_leave', 'expired', 'cancelled') then
    return null;
  end if;
  begin
    v_alert := private.photo_request_alert(new.id);
    if v_alert is null then return null; end if;
    select * into a from public.alerts where id = v_alert;
    select name into v_point from public.photo_points where id = new.point_id;
    select full_name into v_guard from public.profiles where id = v_guard_id;
    select name into v_site from public.sites where id = new.site_id;
    v_mins := greatest(1, ceil(extract(epoch from new.expires_at - new.notify_at) / 60)::int);

    if new.status = 'done' then
      v_kind := 'photo_done';
      v_body := 'Foto enviada' || case when new.done_at > new.expires_at then ' (llegó tarde)' else '' end ||
                coalesce(' · novedad: ' || nullif(new.response_note, ''), '');
      v_ptitle := '📷 Foto recibida: ' || coalesce(v_point, 'punto');
    elsif new.status = 'cannot_leave' then
      v_kind := 'cannot_leave';
      v_body := 'No puedo tomar la foto: ' || coalesce(nullif(new.response_note, ''), 'sin motivo escrito');
      v_ptitle := '⚠ ' || coalesce(v_guard, 'El guarda') || ' no pudo tomar la foto';
    elsif new.status = 'expired' then
      v_kind := 'no_response'; v_role := 'system';
      v_body := 'Sin respuesta: el guarda no contestó en ' || v_mins || ' min';
      v_ptitle := '⏱ Sin respuesta del guarda: foto de ' || coalesce(v_point, 'punto');
    else
      v_kind := 'cancelled'; v_role := 'system';
      v_body := 'Solicitud cancelada';
    end if;

    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (new.company_id, v_alert, new.site_id,
            case when v_role = 'guard' then v_guard_id end,
            case when v_role = 'guard' then v_guard else 'Sistema' end, v_role, v_kind, left(v_body, 600));

    if new.status = 'done' then
      update public.alerts set guard_reply_at = now() where id = v_alert;
    elsif new.status = 'cannot_leave' then
      update public.alerts
         set severity = 'orange', guard_reply_at = now(),
             title = 'El guarda no pudo tomar la foto: ' || coalesce(v_point, 'punto'),
             resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null
       where id = v_alert and case_state <> 'closed';
    elsif new.status = 'expired' then
      update public.alerts
         set severity = 'orange', title = 'Solicitud de foto sin respuesta: ' || coalesce(v_point, 'punto'),
             suggested_fault = 'photo_missing', review_pending = true
       where id = v_alert and case_state <> 'closed' and suggested_fault is null;
    elsif a.case_state <> 'closed' then
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Solicitud cancelada'
       where id = v_alert;
    end if;

    -- Aviso con push: a quien la pidió (y, si no, al supervisor del sitio / admin). Si no la pudo
    -- tomar o no respondió, también al supervisor del sitio.
    if v_ptitle is not null then
      for u in
        select x from (
          select a.asked_by as x
          union
          select r from private.alert_recipients(new.company_id, new.site_id) r
           where new.status <> 'done' or a.asked_by is null
        ) q where x is not null
      loop
        perform private.push_enqueue(u, new.company_id, 'alert', left(v_ptitle, 120),
          coalesce(v_site || ' · ', '') || left(v_body, 160),
          'photo_out:' || new.id::text || ':' || new.status || ':' || u::text,
          jsonb_build_object('site_id', new.site_id, 'alert_id', v_alert), interval '12 hours');
      end loop;
    end if;
  exception when others then
    raise warning 'photo_request_outcome: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.photo_request_outcome() from public, anon, authenticated;
drop trigger if exists trg_photo_request_outcome on public.photo_tasks;
create trigger trg_photo_request_outcome after update of status on public.photo_tasks
  for each row when (old.status is distinct from new.status)
  execute function private.photo_request_outcome();

-- Cuando quien la pidió abre la conversación y ya llegó la foto, el aviso se cierra solo
-- ("no se cierra hasta que el admin lo ve").
create or replace function private.photo_request_seen() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    update public.alerts a
       set reviewed_by = new.user_id, reviewed_at = now(), review_outcome = 'justified',
           review_note = 'Foto recibida y vista'
     where a.id = new.alert_id and a.source = 'photo' and a.asked_by = new.user_id
       and a.case_state = 'open' and a.reviewed_at is null
       and exists (select 1 from public.photo_tasks t where t.id = a.source_id and t.kind = 'request' and t.status = 'done');
  exception when others then
    raise warning 'photo_request_seen: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.photo_request_seen() from public, anon, authenticated;
drop trigger if exists trg_photo_request_seen on public.alert_staff_reads;
create trigger trg_photo_request_seen after insert or update on public.alert_staff_reads
  for each row execute function private.photo_request_seen();

-- Lo que el guarda escribe en la conversación también le llega a quien pidió la foto.
create or replace function private.photo_request_guard_msg() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
begin
  if new.kind <> 'guard_reply' then return null; end if;
  begin
    select * into a from public.alerts where id = new.alert_id;
    if a.source = 'photo' and a.asked_by is not null
       and not exists (select 1 from private.alert_recipients(a.company_id, a.site_id) r where r = a.asked_by) then
      perform private.push_enqueue(a.asked_by, a.company_id, 'alert',
        '💬 ' || coalesce(new.author_name, 'El guarda') || ' (Guarda): ' || left(new.body, 80), a.title,
        'alert_reply:' || new.id::text || ':' || a.asked_by::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    end if;
  exception when others then
    raise warning 'photo_request_guard_msg: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.photo_request_guard_msg() from public, anon, authenticated;
drop trigger if exists trg_photo_request_guard_msg on public.alert_messages;
create trigger trg_photo_request_guard_msg after insert on public.alert_messages
  for each row execute function private.photo_request_guard_msg();

-- ============================================================ 2) UN HECHO, UN CASO
-- Por cada "puesto sin guarda" hay un solo caso abierto. Una alerta nueva del mismo hecho (no ha iniciado,
-- 30 min, relevo no llegó, 1 hora, puesto sin guarda) se agrega a la línea de tiempo del caso y, si es
-- más grave, lo sube a rojo. No se crea una alerta nueva.
create table if not exists public.alert_merged (
  source text not null,
  source_id uuid not null,
  case_alert uuid not null references public.alerts(id) on delete cascade,
  title text,
  merged_at timestamptz not null default now(),
  primary key (source, source_id)
);
alter table public.alert_merged enable row level security;
revoke all on public.alert_merged from anon, authenticated;

create or replace function private.alert_one_case() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  m public.alerts%rowtype;
  u uuid;
  v_site text;
begin
  if new.site_id is null or new.source not in ('late_start', 'relief') then
    return new;
  end if;
  if exists (select 1 from public.alert_merged x where x.source = new.source and x.source_id = new.source_id) then
    return null;                       -- ya agregada a su caso en una vuelta anterior
  end if;
  if exists (select 1 from public.alerts x where x.source = new.source and x.source_id = new.source_id) then
    return new;                        -- la misma alerta de siempre (el insert la ignora)
  end if;
  select * into m from public.alerts a
   where a.site_id = new.site_id and a.source in ('late_start', 'relief')
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '12 hours'
     and (a.post_id is null or new.post_id is null or a.post_id = new.post_id)
   order by a.created_at limit 1;
  if not found then
    return new;
  end if;
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            left(new.title || coalesce(' · ' || new.detail, ''), 600));
    if new.severity = 'red' and m.severity <> 'red' then
      update public.alerts set severity = 'red', title = new.title where id = m.id;
      select name into v_site from public.sites where id = m.site_id;
      for u in select * from private.alert_recipients(m.company_id, m.site_id) loop
        perform private.push_enqueue(u, m.company_id, 'alert', left('🔴 ' || new.title, 120),
          coalesce(v_site || ' · ', '') || coalesce(new.detail, ''),
          'case_up:' || m.id::text || ':' || u::text,
          jsonb_build_object('site_id', m.site_id, 'alert_id', m.id), interval '6 hours');
      end loop;
    end if;
  exception when others then
    raise warning 'alert_one_case: %', sqlerrm;
    return new;
  end;
  return null;
end $$;
revoke all on function private.alert_one_case() from public, anon, authenticated;
drop trigger if exists trg_alert_one_case on public.alerts;
create trigger trg_alert_one_case before insert on public.alerts
  for each row execute function private.alert_one_case();

-- Quien decide "sigue el guarda" / "cubre el supervisor" queda en la línea de tiempo del caso
-- (y cuenta como primera respuesta: ya nadie dice que no lo atendieron).
create or replace function private.relief_decision_to_case() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_main uuid;
  v_name text;
  v_role text;
begin
  if new.decided_at is null or old.decided_at is not null then return null; end if;
  begin
    select a.id into v_main from public.alerts a
     where a.site_id = new.site_id and a.source in ('late_start', 'relief')
       and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
       and a.created_at > now() - interval '12 hours'
       and exists (select 1 from public.alert_merged x where x.case_alert = a.id)
     order by a.created_at limit 1;
    if v_main is null then return null; end if;
    select full_name, case role::text when 'supervisor' then 'supervisor' when 'monitoreo' then 'monitor' else 'admin' end
      into v_name, v_role from public.profiles where id = new.decided_by;
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (new.company_id, v_main, new.site_id, new.decided_by, v_name, coalesce(v_role, 'admin'), 'relief_decision',
            case new.kind when 'supervisor' then 'Decisión: el supervisor cubre el puesto'
                          else 'Decisión: sigue el mismo guarda hasta que llegue el relevo' end);
  exception when others then
    raise warning 'relief_decision_to_case: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.relief_decision_to_case() from public, anon, authenticated;
drop trigger if exists trg_relief_decision_to_case on public.shift_coverages;
create trigger trg_relief_decision_to_case after update of decided_at on public.shift_coverages
  for each row execute function private.relief_decision_to_case();

-- Los casos duplicados que ya estaban abiertos: se deja el más antiguo y los demás se cierran
-- con una nota que dice dónde quedaron (no se borra nada).
do $mig$
declare
  r record;
begin
  for r in
    select d.id as dup_id, d.company_id, d.site_id, d.title as dup_title, d.severity as dup_sev, d.created_at,
           (select a.id from public.alerts a
             where a.site_id = d.site_id and a.source in ('late_start', 'relief')
               and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
               and a.created_at < d.created_at and a.created_at > d.created_at - interval '12 hours'
               and (a.post_id is null or d.post_id is null or a.post_id = d.post_id)
             order by a.created_at limit 1) as main_id
      from public.alerts d
     where d.source in ('late_start', 'relief') and d.site_id is not null
       and d.resolved_at is null and d.reviewed_at is null and d.case_state <> 'closed'
       and d.created_at > now() - interval '24 hours'
  loop
    continue when r.main_id is null;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.main_id, r.site_id, 'Sistema', 'system', 'timeline',
            left('Unificado en este caso: ' || r.dup_title, 600));
    if r.dup_sev = 'red' then
      update public.alerts set severity = 'red' where id = r.main_id and severity <> 'red';
    end if;
    update public.alerts
       set reviewed_at = now(), review_outcome = 'justified',
           review_note = 'Unificado con un caso más antiguo del mismo hecho (sin guarda en el puesto).'
     where id = r.dup_id;
  end loop;
end $mig$;

-- ============================================================ 3) VIGILAR AL SUPERVISOR
-- Última vez que el supervisor tocó la app (la app avisa cada minuto mientras la usa).
create table if not exists public.supervisor_activity (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  last_seen_at timestamptz not null default now()
);
alter table public.supervisor_activity enable row level security;
revoke all on public.supervisor_activity from anon, authenticated;

create or replace function public.supervisor_beat()
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
begin
  select company_id into v_company from public.profiles where id = v_uid and role::text = 'supervisor' and active;
  if v_company is null then return; end if;
  insert into public.supervisor_activity (user_id, company_id, last_seen_at) values (v_uid, v_company, now())
  on conflict (user_id) do update set last_seen_at = now();
end $$;
revoke all on function public.supervisor_beat() from public, anon;
grant execute on function public.supervisor_beat() to authenticated;

-- Última actividad: tocar la app o escribir/atender en cualquier aviso.
create or replace function private.supervisor_last_activity(p_user uuid)
returns timestamptz
language sql stable security definer set search_path = '' as $$
  select greatest(
    (select sa.last_seen_at from public.supervisor_activity sa where sa.user_id = p_user),
    (select max(m.created_at) from public.alert_messages m where m.author_id = p_user))
$$;
revoke all on function private.supervisor_last_activity(uuid) from public, anon, authenticated;

-- Sitios del supervisor con guarda de turno ahora (para saber si "debería estar atento").
create or replace function private.supervisor_sites_on_duty(p_user uuid)
returns int
language sql stable security definer set search_path = '' as $$
  select count(distinct ss.site_id)::int
    from public.supervisor_sites ss
    join public.sites st on st.id = ss.site_id and st.active
    join public.shifts sh on sh.site_id = ss.site_id and not sh.cancelled
                         and sh.starts_at <= now() and sh.ends_at > now()
   where ss.supervisor_id = p_user
$$;
revoke all on function private.supervisor_sites_on_duty(uuid) from public, anon, authenticated;

-- Panel del administrador y de monitoreo: cada supervisor, su última actividad y sus avisos sin atender.
create or replace function public.supervisors_status()
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid := coalesce(private.monitor_company(), (select p.company_id from public.profiles p where p.id = v_uid));
  v_limit int;
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company) or private.monitor_company() = v_company, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select supervisor_idle_minutes into v_limit from public.companies where id = v_company;
  return jsonb_build_object('limit_minutes', v_limit, 'supervisors', coalesce((
    select jsonb_agg(x order by (x ->> 'idle')::boolean desc, (x ->> 'unanswered')::int desc, x ->> 'name')
    from (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name,
        'sites', coalesce((select jsonb_agg(st.name order by st.name) from public.supervisor_sites ss
                            join public.sites st on st.id = ss.site_id and st.active
                           where ss.supervisor_id = p.id), '[]'::jsonb),
        'on_duty_sites', private.supervisor_sites_on_duty(p.id),
        'last_activity_at', private.supervisor_last_activity(p.id),
        'idle_minutes', case when private.supervisor_last_activity(p.id) is null then null
                             else floor(extract(epoch from now() - private.supervisor_last_activity(p.id)) / 60)::int end,
        'idle', private.supervisor_sites_on_duty(p.id) > 0
                and coalesce(private.supervisor_last_activity(p.id), '-infinity'::timestamptz) < now() - make_interval(mins => v_limit),
        'unanswered', (select count(*) from public.alerts a
                        where a.company_id = v_company and a.case_state in ('open', 'escalated')
                          and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
                          and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
                          and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p.id and ss.site_id = a.site_id))::int
      ) as x
      from public.profiles p
     where p.company_id = v_company and p.role::text = 'supervisor' and p.active
    ) q), '[]'::jsonb));
end $$;
revoke all on function public.supervisors_status() from public, anon;
grant execute on function public.supervisors_status() to authenticated;

-- Por sitio: avisos sin respuesta (para que nunca diga "todo en orden" con avisos callados).
create or replace function public.sites_attention()
returns table (site_id uuid, unanswered int, oldest_minutes int, escalated int)
language sql stable security invoker set search_path = '' as $$
  select a.site_id,
         count(*)::int,
         floor(extract(epoch from now() - min(a.created_at)) / 60)::int,
         count(*) filter (where a.escalated_auto)::int
    from public.alerts a
   where a.site_id is not null and a.case_state in ('open', 'escalated')
     and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
     and a.severity in ('red', 'orange') and a.source <> 'panic'
     and a.created_at > now() - interval '48 hours'
   group by a.site_id
$$;
revoke all on function public.sites_attention() from public, anon;
grant execute on function public.sites_attention() to authenticated;

-- Minutos configurables por empresa (administrador).
create or replace function public.set_supervisor_idle_minutes(p_minutes int)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
begin
  if p_minutes is null or p_minutes < 5 or p_minutes > 480 then
    raise exception 'entre 5 y 480 minutos' using errcode = '22023';
  end if;
  select p.company_id into v_company from public.profiles p where p.id = (select auth.uid());
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.companies set supervisor_idle_minutes = p_minutes where id = v_company;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'supervisor_idle_set', p_minutes::text || ' min');
end $$;
revoke all on function public.set_supervisor_idle_minutes(int) from public, anon;
grant execute on function public.set_supervisor_idle_minutes(int) to authenticated;

-- Escalado automático: ahora dice "supervisor sin responder", el rojo espera la mitad, y lo que escribe
-- el guarda reinicia la espera. Misma regla de siempre: sube al administrador y a monitoreo.
create or replace function private.case_escalate_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  u uuid;
  v_n int := 0;
  v_site text;
  v_body text;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id, a.title, a.severity,
           case when a.severity = 'red' then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                else c.alert_escalation_minutes end as mins,
           exists (select 1 from public.supervisor_sites ss
                    join public.profiles p on p.id = ss.supervisor_id and p.active
                   where ss.site_id = a.site_id) as has_sup
      from public.alerts a
      join public.companies c on c.id = a.company_id
     where a.case_state = 'open' and a.resolved_at is null and a.first_response_at is null
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.title not like 'Supervisor sin actividad%'
       and a.created_at > now() - interval '12 hours'
       and greatest(a.created_at, coalesce((select max(m.created_at) from public.alert_messages m
                                             where m.alert_id = a.id and m.author_role = 'guard'), a.created_at))
           <= now() - make_interval(mins => case when a.severity = 'red'
                                                 then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                                                 else c.alert_escalation_minutes end)
     order by a.created_at
     limit 100
     for update of a skip locked
  loop
    v_body := case when r.has_sup
                   then 'Supervisor sin responder: nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.'
                   else 'Sin supervisor asignado a este sitio y nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.' end;
    update public.alerts
       set case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true
     where id = r.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system', v_body);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated', v_body);
    begin
      select s.name into v_site from public.sites s where s.id = r.site_id;
      for u in select p.id from public.profiles p
                where p.company_id = r.company_id and p.active and p.role::text in ('company_admin', 'monitoreo') loop
        perform private.push_enqueue(u, r.company_id, 'alert',
          '⏱ Supervisor sin responder (' || r.mins || ' min): ' || left(r.title, 70),
          coalesce(v_site || ' · ', '') || case when r.has_sup then 'El supervisor no la atendió. Atiéndela tú.'
                                                  else 'Sitio sin supervisor. Atiéndela tú.' end,
          'case_auto:' || r.id::text || ':' || u::text,
          jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
      end loop;
    exception when others then
      raise warning 'case_escalate_tick push: %', sqlerrm;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.case_escalate_tick() from public, anon, authenticated;

-- Supervisor inactivo con guardas de turno: aviso al administrador y a monitoreo (una vez por episodio);
-- se cierra solo cuando vuelve a estar activo o ya no hay guardas de turno.
create or replace function private.supervisor_idle_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_id uuid;
  v_n int := 0;
  v_last timestamptz;
  u uuid;
begin
  for r in
    select p.id, p.full_name, p.company_id, c.supervisor_idle_minutes as lim
      from public.profiles p join public.companies c on c.id = p.company_id
     where p.role::text = 'supervisor' and p.active
  loop
    v_last := private.supervisor_last_activity(r.id);
    if private.supervisor_sites_on_duty(r.id) > 0
       and coalesce(v_last, '-infinity'::timestamptz) < now() - make_interval(mins => r.lim) then
      v_id := null;
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, related_guard_id)
      values (r.company_id, null, 'other',
              md5('supidle|' || r.id::text || '|' || coalesce(v_last::text, '-') || '|' ||
                  to_char(now() at time zone private.photo_tz(), 'YYYY-MM-DD'))::uuid,
              'orange', 'Supervisor sin actividad: ' || coalesce(r.full_name, 'supervisor'),
              coalesce(r.full_name, 'El supervisor') || ' no ha usado la app ' ||
              case when v_last is null then 'en todo el turno'
                   else 'desde las ' || to_char(v_last at time zone private.photo_tz(), 'HH24:MI') end ||
              ' y tiene guardas de turno (límite ' || r.lim || ' min).',
              r.id)
      on conflict (source, source_id) do nothing
      returning id into v_id;
      if v_id is not null then
        v_n := v_n + 1;
        begin
          for u in select m.id from public.profiles m
                    where m.company_id = r.company_id and m.active and m.role::text = 'monitoreo' loop
            perform private.push_enqueue(u, r.company_id, 'alert',
              '😴 Supervisor sin actividad: ' || coalesce(r.full_name, ''),
              'Sin usar la app con guardas de turno (límite ' || r.lim || ' min).',
              'sup_idle:' || v_id::text || ':' || u::text, jsonb_build_object('alert_id', v_id), interval '6 hours');
          end loop;
        exception when others then
          raise warning 'supervisor_idle_tick push: %', sqlerrm;
        end;
      end if;
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'El supervisor volvió a estar activo o ya no hay guardas de turno.'
       where company_id = r.company_id and source = 'other' and related_guard_id = r.id
         and title like 'Supervisor sin actividad%' and reviewed_at is null and case_state <> 'closed';
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.supervisor_idle_tick() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('supervisor-idle', '* * * * *', 'select private.supervisor_idle_tick()');
  end if;
end $$;

-- ============================================================ 4) "PUESTO SIN GUARDA": A QUIÉN SE CONTACTA
-- Después de una entrega el guarda saliente ya se fue: la acción principal es el relevo que debía
-- llegar y el supervisor del sitio (llamada y conversación) o cubrir el turno.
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

-- Abre la conversación con el guarda que debía llegar: pasa a ser "el guarda" del caso (el saliente
-- queda como relacionado) y desde ahí se le escribe y le llegan los avisos.
create or replace function public.alert_contact_guard(p_alert_id uuid, p_guard uuid)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_by text;
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) or a.case_state = 'closed' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.guard_id is not distinct from p_guard then return; end if;
  select full_name into v_name from public.profiles
   where id = p_guard and company_id = a.company_id and role::text = 'guard' and active;
  if v_name is null then
    raise exception 'guarda inválido' using errcode = '22023';
  end if;
  select full_name into v_by from public.profiles where id = v_uid;
  update public.alerts set related_guard_id = coalesce(guard_id, related_guard_id), guard_id = p_guard where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_by, private.alert_actor_role(), 'contact_guard',
          'Se abrió la conversación con ' || v_name || ' (debía llegar al relevo)');
end $$;
revoke all on function public.alert_contact_guard(uuid, uuid) from public, anon;
grant execute on function public.alert_contact_guard(uuid, uuid) to authenticated;

-- ============================================================ 5) FICHA DEL SUPERVISOR
-- Responsabilidad a la vista del administrador: avisos de sus sitios, quién los atendió y cuánto tardó,
-- cuáles subieron por falta de respuesta y su última actividad.
create or replace function public.supervisor_file(p_supervisor uuid, p_days int default 30)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid := coalesce(private.monitor_company(), (select p.company_id from public.profiles p where p.id = v_uid));
  s public.profiles%rowtype;
  v_from timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_days, 30), 180)));
  v_limit int;
  r jsonb;
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company) or private.monitor_company() = v_company, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.profiles where id = p_supervisor and company_id = v_company and role::text = 'supervisor';
  if not found then
    raise exception 'supervisor no encontrado' using errcode = '22023';
  end if;
  select supervisor_idle_minutes into v_limit from public.companies where id = v_company;
  with mine as (
    select a.* from public.alerts a
     where a.company_id = v_company and a.site_id is not null and a.created_at >= v_from
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.title not like 'Supervisor sin actividad%'
       and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = s.id and ss.site_id = a.site_id)
  )
  select jsonb_build_object(
    'id', s.id, 'name', s.full_name, 'phone', s.phone, 'days', greatest(1, least(coalesce(p_days, 30), 180)),
    'sites', coalesce((select jsonb_agg(st.name order by st.name) from public.supervisor_sites ss
                        join public.sites st on st.id = ss.site_id and st.active where ss.supervisor_id = s.id), '[]'::jsonb),
    'last_activity_at', private.supervisor_last_activity(s.id),
    'on_duty_sites', private.supervisor_sites_on_duty(s.id),
    'idle_limit', v_limit,
    'total', (select count(*) from mine),
    'answered_by_him', (select count(*) from mine where first_response_by = s.id),
    'answered_by_others', (select count(*) from mine where first_response_at is not null and first_response_by is distinct from s.id),
    'unanswered_now', (select count(*) from mine where first_response_at is null and resolved_at is null and reviewed_at is null),
    'escalated', (select count(*) from mine where escalated_auto),
    'closed_by_him', (select count(*) from mine where closed_by = s.id),
    'avg_response_min', (select round(avg(extract(epoch from first_response_at - created_at) / 60.0)::numeric, 1)
                           from mine where first_response_by = s.id),
    'max_response_min', (select round(max(extract(epoch from first_response_at - created_at) / 60.0)::numeric, 1)
                           from mine where first_response_by = s.id),
    'pending', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', m.id, 'title', m.title, 'severity', m.severity, 'created_at', m.created_at,
                  'site', (select name from public.sites where id = m.site_id),
                  'minutes', floor(extract(epoch from now() - m.created_at) / 60)::int,
                  'escalated', m.escalated_auto) order by m.created_at)
                  from (select * from mine where first_response_at is null and resolved_at is null and reviewed_at is null
                         order by created_at limit 20) m), '[]'::jsonb),
    'escalated_list', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', m.id, 'title', m.title, 'created_at', m.created_at, 'escalated_at', m.escalated_at,
                  'site', (select name from public.sites where id = m.site_id),
                  'waited_min', floor(extract(epoch from m.escalated_at - m.created_at) / 60)::int) order by m.created_at desc)
                  from (select * from mine where escalated_auto order by created_at desc limit 10) m), '[]'::jsonb))
    into r;
  return r;
end $$;
revoke all on function public.supervisor_file(uuid, int) from public, anon;
grant execute on function public.supervisor_file(uuid, int) to authenticated;

-- ============================================================ 6) CUBRIR TURNO DESDE EL SITIO
-- El supervisor no tiene pantalla de turnos: desde la tarjeta o la ficha del sitio ve los turnos que se
-- pueden cubrir ahora (en el puesto, sin llegada, o por empezar) y elige cuál.
create or replace function public.site_cover_shifts(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('shift_id', sh.id, 'guard', p.full_name, 'starts_at', sh.starts_at,
                                        'ends_at', sh.ends_at, 'state', st.state)
                     order by sh.starts_at)
      from public.shifts sh
      join public.profiles p on p.id = sh.guard_id
      cross join lateral (select private.shift_state(sh.id) ->> 'state' as state) st
     where sh.site_id = p_site and not sh.cancelled
       and sh.starts_at <= now() + interval '12 hours' and sh.ends_at > now() - interval '1 hour'
       and st.state in ('programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto', 'reloj_revisar')),
    '[]'::jsonb);
end $$;
revoke all on function public.site_cover_shifts(uuid) from public, anon;
grant execute on function public.site_cover_shifts(uuid) to authenticated;
