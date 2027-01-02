-- Expediente por alerta (Isaac, 2026-12-02). Aditivo e idempotente.
-- 1) Cierre obligatorio con resultado: Justificada / Falta del guarda (con tipo) / Pasar al administrador.
--    Reemplaza "Marcar resuelta" (alert_resolve) y la clasificación suelta del admin (review_alert, reopen_alert).
-- 2) Una falta queda en el historial del guarda de turno (guard_faults); él la ve y da su versión (fault_reply).
-- 3) Un caso pasado al administrador queda pendiente en su bandeja (case_state = 'escalated').
-- 4) El admin reabre casos y cambia el resultado (case_reopen, case_change): queda quién, cuándo y por qué.
-- 5) Escalado automático a los N minutos sin atender (companies.alert_escalation_minutes, 15 por defecto).
-- 6) Nada se borra ni se edita: alert_case_events y alert_messages son solo de agregar.
-- 7) Datos del supervisor: primera respuesta (first_response_*) y casos reabiertos (eventos 'reopened').
-- 8) case_files(): todo el expediente con nombres, para los filtros de monitoreo, supervisor y admin.
-- 9) Las faltas que la app detecta sola entran como "por revisar" (review_pending + suggested_fault).

-- ---------- Columnas ----------
alter table public.companies
  add column if not exists alert_escalation_minutes int not null default 15
    check (alert_escalation_minutes between 1 and 240);

alter table public.alerts
  add column if not exists case_state text not null default 'open'
    check (case_state in ('open', 'escalated', 'closed')),
  add column if not exists case_outcome text check (case_outcome in ('justified', 'fault')),
  add column if not exists fault_type text
    check (fault_type in ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'other')),
  add column if not exists case_note text,
  add column if not exists closed_at timestamptz,
  add column if not exists closed_by uuid references public.profiles(id) on delete set null,
  add column if not exists closed_name text,
  add column if not exists closed_role text,
  add column if not exists escalated_at timestamptz,
  add column if not exists escalated_by uuid references public.profiles(id) on delete set null,
  add column if not exists escalated_name text,
  add column if not exists escalated_auto boolean not null default false,
  add column if not exists first_response_at timestamptz,
  add column if not exists first_response_by uuid references public.profiles(id) on delete set null,
  add column if not exists first_response_name text,
  add column if not exists first_response_role text,
  add column if not exists reopen_count int not null default 0,
  add column if not exists suggested_fault text
    check (suggested_fault in ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'other')),
  add column if not exists review_pending boolean not null default false,
  add column if not exists changed_at timestamptz,
  add column if not exists changed_name text,
  add column if not exists change_reason text;

create index if not exists alerts_case_state_idx on public.alerts (company_id, case_state, created_at desc);
create index if not exists alerts_guard_fault_idx on public.alerts (guard_id, created_at desc) where case_outcome = 'fault';

-- ---------- Registro de cambios (solo se agrega) ----------
create table if not exists public.alert_case_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  alert_id uuid not null references public.alerts(id) on delete cascade,
  site_id uuid references public.sites(id) on delete set null,
  guard_id uuid references public.profiles(id) on delete set null,
  kind text not null check (kind in ('closed', 'escalated', 'auto_escalated', 'reopened', 'changed', 'auto_closed')),
  actor_id uuid references public.profiles(id) on delete set null,
  actor_name text,
  actor_role text,
  outcome text,
  fault_type text,
  prev_outcome text,
  prev_fault_type text,
  affected_user uuid references public.profiles(id) on delete set null,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists alert_case_events_alert_idx on public.alert_case_events (alert_id, created_at);
create index if not exists alert_case_events_company_idx on public.alert_case_events (company_id, kind, created_at desc);
alter table public.alert_case_events enable row level security;
revoke all on public.alert_case_events from anon;
revoke insert, update, delete, truncate, references, trigger on public.alert_case_events from authenticated;
do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'alert_case_events'
                  and policyname = 'alert_case_events_select') then
    create policy alert_case_events_select on public.alert_case_events for select to authenticated
      using (
        private.is_admin_of(company_id)
        or (private.user_role() = 'supervisor' and site_id is not null and private.sees_site(site_id))
        or private.monitor_company() = company_id);
  end if;
end $$;

-- Lo que se registra no se cambia ni se borra (ni desde la app ni por error de una función nueva).
create or replace function private.no_edit_log() returns trigger
language plpgsql set search_path = '' as $$
begin
  if current_user in ('authenticated', 'anon') then
    raise exception 'los registros del expediente no se editan ni se borran' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $$;
revoke all on function private.no_edit_log() from public, anon, authenticated;

drop trigger if exists trg_case_events_fixed on public.alert_case_events;
create trigger trg_case_events_fixed before update or delete on public.alert_case_events
  for each row execute function private.no_edit_log();
drop trigger if exists trg_alert_messages_fixed on public.alert_messages;
create trigger trg_alert_messages_fixed before update or delete on public.alert_messages
  for each row execute function private.no_edit_log();

-- Tiempo real para el registro (la pantalla se actualiza sola).
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime'
                  and schemaname = 'public' and tablename = 'alert_case_events') then
    alter publication supabase_realtime add table public.alert_case_events;
  end if;
end $$;

-- ---------- Ayudas ----------
create or replace function private.fault_label(p text) returns text
language sql immutable set search_path = '' as $$
  select case p when 'late' then 'Llegada tarde' when 'unauthorized_break' then 'Descanso no autorizado'
                when 'photo_missing' then 'Foto no tomada' when 'round_missed' then 'Ronda no hecha'
                when 'off_site' then 'Fuera del sitio' when 'other' then 'Otro' else coalesce(p, '') end
$$;

-- ¿Puede la persona que llama atender esta alerta? (admin, supervisor del sitio o monitoreo de la empresa)
create or replace function private.case_can_act(a public.alerts) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    private.is_admin_of(a.company_id)
    or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))
    or private.monitor_company() = a.company_id, false)
$$;
revoke all on function private.case_can_act(public.alerts) from public, anon;
grant execute on function private.case_can_act(public.alerts) to authenticated;

-- ---------- Faltas que la app detecta sola + cierres automáticos ----------
create or replace function private.alert_case_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_close boolean := false;
begin
  if tg_op = 'INSERT' then
    if new.guard_id is not null and new.suggested_fault is null then
      new.suggested_fault := case
        when new.source = 'late_start' then 'late'
        when new.source in ('photo', 'photo_gap') then 'photo_missing'
        when new.source = 'round' and new.title = 'Ronda escaneada fuera del sitio' then 'off_site'
        when new.source = 'round' and new.title = 'Escaneo de ronda sin ubicación' then null
        when new.source = 'round' then 'round_missed'
        else null end;
    end if;
    new.review_pending := new.suggested_fault is not null and new.reviewed_at is null and new.resolved_at is null;
    v_close := new.reviewed_at is not null and new.case_state <> 'closed';
  else
    if new.case_state <> 'closed' then
      -- Cierre por otro camino (la condición se corrigió, el relevo se decidió, etc.).
      if new.reviewed_at is not null and old.reviewed_at is null then
        v_close := true;
      elsif new.resolved_at is not null and old.resolved_at is null and new.resolved_by is null then
        -- "No ha iniciado su turno": el guarda llegó. La alerta ya no está activa, pero la llegada tarde
        -- queda "por revisar" hasta que el supervisor la confirme o la justifique.
        v_close := not (new.source = 'late_start' and new.review_pending);
      end if;
    end if;
  end if;
  if v_close then
    new.case_state := 'closed';
    new.case_outcome := 'justified';
    new.fault_type := null;
    new.case_note := left(coalesce(new.review_note, new.resolved_note, 'Cerrada automáticamente'), 300);
    new.closed_at := coalesce(new.reviewed_at, new.resolved_at, now());
    new.closed_by := new.reviewed_by;
    new.closed_name := case when new.reviewed_by is null then 'Sistema'
                            else (select p.full_name from public.profiles p where p.id = new.reviewed_by) end;
    new.closed_role := case when new.reviewed_by is null then 'system' else 'admin' end;
    new.review_pending := false;
    new.resolved_at := coalesce(new.resolved_at, new.closed_at);
    if new.resolved_name is null then new.resolved_name := coalesce(new.closed_name, 'Sistema'); end if;
    new.reviewed_at := coalesce(new.reviewed_at, new.closed_at);
    new.review_outcome := coalesce(new.review_outcome, 'justified');
  end if;
  return new;
end $$;
revoke all on function private.alert_case_sync() from public, anon, authenticated;
drop trigger if exists trg_alert_case_sync on public.alerts;
create trigger trg_alert_case_sync before insert or update on public.alerts
  for each row execute function private.alert_case_sync();

-- Se deja constancia del cierre automático.
create or replace function private.alert_case_auto_event() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.case_state = 'closed' and new.closed_role = 'system'
     and (tg_op = 'INSERT' or old.case_state <> 'closed') then
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role,
                                          outcome, note)
    values (new.company_id, new.id, new.site_id, new.guard_id, 'auto_closed', 'Sistema', 'system',
            'justified', new.case_note);
  end if;
  return null;
end $$;
revoke all on function private.alert_case_auto_event() from public, anon, authenticated;
drop trigger if exists trg_alert_case_auto_event on public.alerts;
create trigger trg_alert_case_auto_event after insert or update on public.alerts
  for each row execute function private.alert_case_auto_event();

-- Primera respuesta del personal (base para el tiempo de respuesta del supervisor).
create or replace function private.alert_first_response() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.author_role in ('supervisor', 'admin', 'monitor', 'staff') then
    update public.alerts
       set first_response_at = new.created_at, first_response_by = new.author_id,
           first_response_name = new.author_name, first_response_role = new.author_role
     where id = new.alert_id and first_response_at is null;
  end if;
  return null;
end $$;
revoke all on function private.alert_first_response() from public, anon, authenticated;
drop trigger if exists trg_alert_first_response on public.alert_messages;
create trigger trg_alert_first_response after insert on public.alert_messages
  for each row execute function private.alert_first_response();

-- ---------- Lo que ya existía ----------
-- Casos ya cerrados (con "Marcar resuelta" o con la clasificación del admin) pasan a "cerrado / justificada".
update public.alerts a
   set case_state = 'closed', case_outcome = 'justified',
       case_note = left(case when a.review_outcome = 'action_required' then 'Requería acción · ' else '' end
                        || coalesce(a.review_note, a.resolved_note, 'Caso anterior al expediente'), 300),
       closed_at = coalesce(a.reviewed_at, a.resolved_at),
       closed_by = coalesce(a.reviewed_by, a.resolved_by),
       closed_name = coalesce(a.resolved_name,
                              (select p.full_name from public.profiles p where p.id = a.reviewed_by), 'Sistema'),
       closed_role = case when a.reviewed_by is not null then 'admin'
                          when a.resolved_by is not null then 'staff' else 'system' end
 where a.case_state = 'open' and (a.reviewed_at is not null or a.resolved_at is not null);

update public.alerts
   set first_response_at = response_at, first_response_by = response_by, first_response_name = response_name
 where first_response_at is null and response_at is not null;

-- Para que lo cerrado con "Resuelta" también cuente como revisado en la bandeja del admin.
update public.alerts
   set reviewed_at = closed_at, review_outcome = 'justified'
 where case_state = 'closed' and reviewed_at is null and closed_at is not null;

-- ---------- Cerrar un caso con resultado ----------
create or replace function public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text default null,
                                              p_note text default null)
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
  v_ft text := p_fault_type;
  v_text text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué se cierra así' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if a.case_state = 'escalated' and not a.escalated_auto and not private.is_admin_of(a.company_id) then
    raise exception 'este caso lo cierra el administrador' using errcode = '42501';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda: no se le puede registrar una falta' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_text := case when p_outcome = 'fault' then 'Falta del guarda: ' || private.fault_label(v_ft) else 'Justificada' end;

  update public.alerts
     set case_state = 'closed', case_outcome = p_outcome, fault_type = v_ft, case_note = v_note,
         closed_at = now(), closed_by = v_uid, closed_name = v_name, closed_role = v_role,
         review_pending = false,
         resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note,
         reviewed_at = now(), reviewed_by = v_uid, review_note = v_note,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set reviewed_by = v_uid, reviewed_at = now(),
           review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'closed', v_uid, v_name, v_role, p_outcome, v_ft, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'resolved',
          left('Caso cerrado · ' || v_text || ' · ' || v_note, 600));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category,
                                 body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · RESUELTA: ' || v_text || ' · ' || v_note, 2000), now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    begin
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        case when p_outcome = 'fault' then 'Se registró una falta en tu historial' else v_who || ' cerró el caso' end,
        a.title || ' · ' || v_text || ' · ' || v_note,
        'case_closed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_close push: %', sqlerrm;
    end;
  end if;
end $$;
revoke all on function public.case_close(uuid, text, text, text) from public, anon;
grant execute on function public.case_close(uuid, text, text, text) to authenticated;

-- ---------- Pasar al administrador ----------
create or replace function public.case_escalate(p_alert_id uuid, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_note text := left(private.norm_text(p_note), 300);
  v_site text;
  u uuid;
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_role = 'admin' then
    raise exception 'tú eres el administrador: ciérralo con un resultado' using errcode = '22023';
  end if;
  if a.case_state <> 'open' then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.alerts
     set case_state = 'escalated', escalated_at = now(), escalated_by = v_uid, escalated_name = v_name,
         escalated_auto = false
   where id = a.id;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'escalated', v_uid, v_name, v_role, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'escalated',
          left('Pasó al administrador' || coalesce(' · ' || v_note, ''), 600));
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role = 'company_admin' loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'Caso pasado a ti: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || coalesce(v_note, 'sin nota'),
        'case_escalated:' || a.id::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    end loop;
  exception when others then
    raise warning 'case_escalate push: %', sqlerrm;
  end;
end $$;
revoke all on function public.case_escalate(uuid, text) from public, anon;
grant execute on function public.case_escalate(uuid, text) to authenticated;

-- ---------- Escalado automático ----------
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
    select a.id, a.company_id, a.site_id, a.guard_id, a.title, c.alert_escalation_minutes as mins
      from public.alerts a
      join public.companies c on c.id = a.company_id
     where a.case_state = 'open' and a.resolved_at is null and a.first_response_at is null
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.created_at > now() - interval '12 hours'
       and a.created_at <= now() - make_interval(mins => c.alert_escalation_minutes)
     order by a.created_at
     limit 100
     for update of a skip locked
  loop
    v_body := 'Nadie atendió en ' || r.mins || ' minutos: pasó al administrador y a monitoreo';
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
          '⏱ Sin atender ' || r.mins || ' min: ' || r.title,
          coalesce(v_site || ' · ', '') || 'El supervisor no la atendió. Atiéndela tú.',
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

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('case-escalate', '* * * * *', 'select private.case_escalate_tick()');
  end if;
end $$;

-- Minutos de espera antes de escalar (solo el administrador).
create or replace function public.set_alert_escalation(p_minutes int)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_company uuid;
begin
  if p_minutes is null or p_minutes < 1 or p_minutes > 240 then
    raise exception 'entre 1 y 240 minutos' using errcode = '22023';
  end if;
  select p.company_id into v_company from public.profiles p where p.id = (select auth.uid());
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.companies set alert_escalation_minutes = p_minutes where id = v_company;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'alert_escalation_set', p_minutes::text || ' min');
end $$;
revoke all on function public.set_alert_escalation(int) from public, anon;
grant execute on function public.set_alert_escalation(int) to authenticated;

-- ---------- Revisión del administrador: reabrir y cambiar el resultado ----------
create or replace function public.case_reopen(p_alert_id uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_reason text := left(private.norm_text(p_reason), 300);
  v_site text;
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.is_admin_of(a.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué lo reabres' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.alerts
     set case_state = 'escalated', escalated_at = now(), escalated_by = v_uid, escalated_name = v_name,
         escalated_auto = false, reopen_count = reopen_count + 1,
         case_outcome = null, fault_type = null, case_note = null,
         closed_at = null, closed_by = null, closed_name = null, closed_role = null,
         changed_at = null, changed_name = null, change_reason = null,
         resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null,
         reviewed_at = null, reviewed_by = null, review_outcome = null, review_note = null
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications set reviewed_by = null, reviewed_at = null, review_outcome = null
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'reopened', v_uid, v_name, 'admin',
          a.case_outcome, a.fault_type, a.closed_by, v_reason);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'admin', 'reopened',
          left('Caso reabierto por Administración · ' || v_reason, 600));
  if a.closed_by is not null and a.closed_by <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(a.closed_by, a.company_id, 'alert',
        'El administrador reabrió un caso que cerraste',
        coalesce(v_site || ' · ', '') || a.title || ' · ' || v_reason,
        'case_reopened:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_reopen push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_reopened', a.guard_id, a.source || ' · ' || a.id::text);
end $$;
revoke all on function public.case_reopen(uuid, text) from public, anon;
grant execute on function public.case_reopen(uuid, text) to authenticated;

create or replace function public.case_change(p_alert_id uuid, p_outcome text, p_fault_type text,
                                               p_note text, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_ft text := p_fault_type;
  v_note text := left(private.norm_text(p_note), 300);
  v_reason text := left(private.norm_text(p_reason), 300);
  v_from text;
  v_to text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué cambias el resultado' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.is_admin_of(a.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda' using errcode = '22023';
  end if;
  if a.case_outcome = p_outcome and a.fault_type is not distinct from v_ft then
    raise exception 'el resultado es el mismo' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_from := case when a.case_outcome = 'fault' then 'Falta: ' || private.fault_label(a.fault_type) else 'Justificada' end;
  v_to := case when p_outcome = 'fault' then 'Falta: ' || private.fault_label(v_ft) else 'Justificada' end;
  update public.alerts
     set case_outcome = p_outcome, fault_type = v_ft, case_note = coalesce(v_note, a.case_note),
         changed_at = now(), changed_name = v_name, change_reason = v_reason,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end,
         review_note = coalesce(v_note, a.case_note)
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'changed', v_uid, v_name, 'admin',
          p_outcome, v_ft, a.case_outcome, a.fault_type, a.closed_by, v_reason);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'admin', 'changed',
          left('Resultado corregido por Administración: ' || v_from || ' → ' || v_to || ' · ' || v_reason, 600));
  if a.guard_id is not null and (p_outcome = 'fault' or a.case_outcome = 'fault') then
    begin
      perform private.push_enqueue(a.guard_id, a.company_id, 'alert_response',
        case when p_outcome = 'fault' then 'Se registró una falta en tu historial' else 'Se anuló una falta de tu historial' end,
        a.title || ' · ' || v_to || ' · ' || v_reason,
        'case_changed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_change push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_outcome_changed', a.guard_id, v_from || ' → ' || v_to || ' · ' || a.id::text);
end $$;
revoke all on function public.case_change(uuid, text, text, text, text) from public, anon;
grant execute on function public.case_change(uuid, text, text, text, text) to authenticated;

-- ---------- Un solo camino: lo viejo ya no cierra casos ----------
create or replace function public.alert_resolve(p_alert_id uuid, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'Actualiza la app: ahora el cierre pide un resultado (justificada, falta del guarda o pasar al administrador)'
    using errcode = '22023';
end $$;

create or replace function public.review_alert(p_id uuid, p_outcome text, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'Actualiza la app: ahora el cierre pide un resultado (justificada, falta del guarda o pasar al administrador)'
    using errcode = '22023';
end $$;

create or replace function public.reopen_alert(p_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'Actualiza la app: reabrir pide escribir el motivo' using errcode = '22023';
end $$;

-- ---------- El guarda: conversación y derecho a respuesta ----------
-- Un caso cerrado no se reabre porque el guarda escriba: si hay una falta, responde con fault_reply.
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
  if a.case_state = 'closed' then
    raise exception 'el caso está cerrado' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'guard_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return; end if;
  update public.alerts set guard_reply_at = now() where id = a.id;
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

-- Derecho a respuesta: el guarda da su versión de una falta registrada. Queda fija, no reabre el caso.
create or replace function public.fault_reply(p_alert_id uuid, p_body text, p_id uuid default null)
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
  v_site text;
  u uuid;
begin
  if v_body is null or length(v_body) < 3 then
    raise exception 'escribe tu versión' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault') then
    raise exception 'este caso no tiene una falta registrada' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return; end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role = 'company_admin'
              union select * from private.alert_recipients(a.company_id, a.site_id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'El guarda dio su versión de una falta: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || left(v_body, 120),
        'fault_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'fault_reply push: %', sqlerrm;
  end;
end $$;
revoke all on function public.fault_reply(uuid, text, uuid) from public, anon;
grant execute on function public.fault_reply(uuid, text, uuid) to authenticated;

-- Historial de faltas del guarda (solo lectura): vigentes, anuladas y en revisión.
create or replace function public.guard_faults()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by t ->> 'recorded_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'title', al.title,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'alert_at', al.created_at,
      'status', case when al.case_state = 'closed' and al.case_outcome = 'fault' then 'active'
                     when al.case_state = 'closed' then 'annulled' else 'review' end,
      'fault_type', coalesce(al.fault_type,
                    (select e.fault_type from public.alert_case_events e
                      where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at desc limit 1)),
      'note', case when al.case_state = 'closed' then al.case_note end,
      'recorded_at', (select min(e.created_at) from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault'),
      'recorded_by', (select e.actor_name from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at limit 1),
      'recorded_role', (select e.actor_role from public.alert_case_events e
                         where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at limit 1),
      'changed_at', al.changed_at,
      'changed_by', al.changed_name,
      'change_reason', al.change_reason,
      'replies', coalesce((select jsonb_agg(jsonb_build_object('body', m.body, 'at', m.created_at) order by m.created_at)
                             from public.alert_messages m where m.alert_id = al.id and m.kind = 'fault_reply'), '[]'::jsonb)
    ) as t
    from public.alerts al
    where al.guard_id = (select auth.uid())
      and exists (select 1 from public.alert_case_events e where e.alert_id = al.id and e.outcome = 'fault')
    order by al.created_at desc
    limit 200
  ) x
$$;
revoke all on function public.guard_faults() from public, anon;
grant execute on function public.guard_faults() to authenticated;

-- Conversaciones del guarda: ahora con el estado del caso (para mostrar la falta y dejarle responder).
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

-- Avisos de "mensaje nuevo" del personal: también la versión que da el guarda de una falta ya cerrada.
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
     and (al.resolved_at is null or m.kind = 'fault_reply')
     and m.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
   group by m.alert_id, al.site_id, s.name, al.title
   order by max(m.created_at) desc
$$;
revoke all on function public.alert_unread() from public, anon;
grant execute on function public.alert_unread() to authenticated;

-- ---------- Expediente completo con filtros (admin, supervisor del sitio, monitoreo) ----------
create or replace function public.case_files(p_from timestamptz default null, p_to timestamptz default null,
                                              p_limit int default 800)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by t ->> 'created_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', al.id, 'title', al.title, 'severity', al.severity, 'source', al.source,
      'created_at', al.created_at,
      'site_id', al.site_id, 'site_name', s.name,
      'guard_id', al.guard_id, 'guard_name', g.full_name,
      'case_state', al.case_state, 'case_outcome', al.case_outcome, 'fault_type', al.fault_type,
      'suggested_fault', al.suggested_fault, 'review_pending', al.review_pending,
      'case_note', al.case_note,
      'closed_at', al.closed_at, 'closed_name', al.closed_name, 'closed_role', al.closed_role,
      'escalated_at', al.escalated_at, 'escalated_auto', al.escalated_auto, 'escalated_name', al.escalated_name,
      'first_response_at', al.first_response_at, 'first_response_name', al.first_response_name,
      'first_response_role', al.first_response_role,
      'reopen_count', al.reopen_count, 'resolved_at', al.resolved_at
    ) as t
    from public.alerts al
    left join public.sites s on s.id = al.site_id
    left join public.profiles g on g.id = al.guard_id
    where al.created_at >= coalesce(p_from, now() - interval '30 days')
      and al.created_at <= coalesce(p_to, now())
      and (private.is_admin_of(al.company_id)
           or (private.user_role() = 'supervisor' and al.site_id is not null and private.sees_site(al.site_id))
           or private.monitor_company() = al.company_id)
    order by al.created_at desc
    limit least(coalesce(p_limit, 800), 2000)
  ) x
$$;
revoke all on function public.case_files(timestamptz, timestamptz, int) from public, anon;
grant execute on function public.case_files(timestamptz, timestamptz, int) to authenticated;
