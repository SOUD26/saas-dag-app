-- Consecuencias de cada caso (Isaac, 2026-12-03). Aditivo e idempotente.
-- 1) Número de caso correlativo por empresa (alerts.case_no): los casos viejos se numeran por fecha.
-- 2) Consecuencia de una falta cerrada: ninguna, llamada verbal, amonestación escrita, daño a equipo
--    registrado (descripción y monto estimado, SOLO como registro) u otra con nota.
--    La deciden el administrador o el supervisor del sitio; el guarda la ve y la firma/acepta, o deja
--    su desacuerdo con su versión. Todo queda en case_consequence_events (solo se agrega, nunca se borra).
-- 3) NO hay descuentos ni cobros al salario: eso es del futuro módulo de planilla. Los datos que la planilla
--    leerá después (missing_minutes, damage_amount, damage_description) quedan guardados aquí, estructurados.
-- 4) Si el caso se reabre o el resultado deja de ser "falta", la consecuencia queda anulada (state = 'void')
--    y su historial se conserva.

-- ---------- Número de caso ----------
create table if not exists public.company_case_counter (
  company_id uuid primary key references public.companies(id) on delete cascade,
  last_no int not null default 0
);
alter table public.company_case_counter enable row level security;
revoke all on public.company_case_counter from anon, authenticated;

alter table public.alerts add column if not exists case_no int;

-- Sin disparar los avisos ni la lógica de casos: solo se numera.
alter table public.alerts disable trigger user;
with n as (
  select id, row_number() over (partition by company_id order by created_at, id) as rn
    from public.alerts where case_no is null
)
update public.alerts a set case_no = n.rn from n where n.id = a.id;
alter table public.alerts enable trigger user;

insert into public.company_case_counter (company_id, last_no)
select company_id, max(case_no) from public.alerts where case_no is not null group by company_id
on conflict (company_id) do update set last_no = greatest(public.company_case_counter.last_no, excluded.last_no);

create unique index if not exists alerts_case_no_uidx on public.alerts (company_id, case_no);

create or replace function private.alert_assign_case_no() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v int;
begin
  if new.case_no is null then
    insert into public.company_case_counter (company_id, last_no) values (new.company_id, 1)
    on conflict (company_id) do update set last_no = public.company_case_counter.last_no + 1
    returning last_no into v;
    new.case_no := v;
  end if;
  return new;
end $$;
revoke all on function private.alert_assign_case_no() from public, anon, authenticated;

drop trigger if exists trg_alert_case_no on public.alerts;
create trigger trg_alert_case_no before insert on public.alerts
  for each row execute function private.alert_assign_case_no();

-- ---------- Consecuencias ----------
create table if not exists public.case_consequences (
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null unique references public.alerts(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid references public.sites(id) on delete set null,
  guard_id uuid references public.profiles(id) on delete set null,
  kind text not null check (kind in ('none', 'verbal', 'written', 'damage', 'other')),
  note text not null,
  damage_description text,
  damage_amount numeric(12, 2) check (damage_amount is null or damage_amount >= 0),
  missing_minutes int check (missing_minutes is null or missing_minutes between 0 and 100000),
  state text not null check (state in ('notified', 'signed', 'disagreed', 'no_action', 'void')),
  guard_comment text,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_name text,
  decided_role text,
  decided_at timestamptz not null default now(),
  notified_at timestamptz,
  answered_at timestamptz,
  version int not null default 1
);
create index if not exists case_consequences_company_idx on public.case_consequences (company_id, decided_at desc);
create index if not exists case_consequences_guard_idx on public.case_consequences (guard_id, decided_at desc);
alter table public.case_consequences enable row level security;
revoke all on public.case_consequences from anon;
revoke insert, update, delete, truncate, references, trigger on public.case_consequences from authenticated;

create table if not exists public.case_consequence_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  alert_id uuid not null references public.alerts(id) on delete cascade,
  site_id uuid references public.sites(id) on delete set null,
  guard_id uuid references public.profiles(id) on delete set null,
  kind text not null check (kind in ('decided', 'changed', 'signed', 'disagreed', 'voided')),
  actor_id uuid references public.profiles(id) on delete set null,
  actor_name text,
  actor_role text,
  consequence_kind text,
  damage_description text,
  damage_amount numeric(12, 2),
  missing_minutes int,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists case_consequence_events_alert_idx on public.case_consequence_events (alert_id, created_at);
alter table public.case_consequence_events enable row level security;
revoke all on public.case_consequence_events from anon;
revoke insert, update, delete, truncate, references, trigger on public.case_consequence_events from authenticated;

drop trigger if exists trg_cons_events_fixed on public.case_consequence_events;
create trigger trg_cons_events_fixed before update or delete on public.case_consequence_events
  for each row execute function private.no_edit_log();

do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'case_consequences'
                  and policyname = 'case_consequences_select') then
    create policy case_consequences_select on public.case_consequences for select to authenticated
      using (guard_id = (select auth.uid())
             or private.is_admin_of(company_id)
             or (private.user_role() = 'supervisor' and site_id is not null and private.sees_site(site_id)));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'case_consequence_events'
                  and policyname = 'case_consequence_events_select') then
    create policy case_consequence_events_select on public.case_consequence_events for select to authenticated
      using (guard_id = (select auth.uid())
             or private.is_admin_of(company_id)
             or (private.user_role() = 'supervisor' and site_id is not null and private.sees_site(site_id)));
  end if;
end $$;

create or replace function private.consequence_label(p text) returns text
language sql immutable set search_path = ''
as $$
  select case p when 'none' then 'Ninguna' when 'verbal' then 'Llamada de atención verbal'
                when 'written' then 'Amonestación escrita' when 'damage' then 'Daño a equipo registrado'
                when 'other' then 'Otra' else coalesce(p, '') end
$$;

-- ---------- Decidir la consecuencia (admin o supervisor del sitio) ----------
create or replace function public.case_consequence_set(
  p_alert_id uuid, p_kind text, p_note text,
  p_damage_description text default null, p_damage_amount numeric default null,
  p_missing_minutes int default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_note text := left(private.norm_text(p_note), 400);
  v_desc text := left(private.norm_text(p_damage_description), 300);
  v_state text;
  v_exists boolean;
  v_site text;
begin
  if p_kind is null or p_kind not in ('none', 'verbal', 'written', 'damage', 'other') then
    raise exception 'elige la consecuencia' using errcode = '22023';
  end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué esta consecuencia' using errcode = '22023';
  end if;
  if p_kind = 'damage' and (v_desc is null or length(v_desc) < 3 or p_damage_amount is null) then
    raise exception 'daño a equipo: describe el equipo y escribe el monto estimado' using errcode = '22023';
  end if;
  if p_damage_amount is not null and (p_damage_amount < 0 or p_damage_amount > 9999999) then
    raise exception 'el monto no es válido' using errcode = '22023';
  end if;
  if p_missing_minutes is not null and (p_missing_minutes < 0 or p_missing_minutes > 100000) then
    raise exception 'los minutos no son válidos' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not (private.is_admin_of(a.company_id)
          or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' or a.case_outcome is distinct from 'fault' then
    raise exception 'solo se registra consecuencia en un caso cerrado como falta del guarda' using errcode = '22023';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  v_exists := found;
  -- Una consecuencia vigente solo la cambia el administrador (el supervisor decide la primera).
  if v_exists and c.state <> 'void' and not private.is_admin_of(a.company_id) then
    raise exception 'esta consecuencia ya fue decidida: solo el administrador la cambia' using errcode = '42501';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_state := case when p_kind = 'none' then 'no_action' else 'notified' end;

  if v_exists then
    update public.case_consequences
       set kind = p_kind, note = v_note,
           damage_description = case when p_kind = 'damage' then v_desc end,
           damage_amount = case when p_kind = 'damage' then p_damage_amount end,
           missing_minutes = p_missing_minutes,
           state = v_state, guard_comment = null, answered_at = null,
           decided_by = v_uid, decided_name = v_name, decided_role = v_role, decided_at = now(),
           notified_at = case when p_kind = 'none' then null else now() end,
           guard_id = a.guard_id, site_id = a.site_id, version = version + 1
     where id = c.id;
  else
    insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, damage_description,
                                          damage_amount, missing_minutes, state, decided_by, decided_name,
                                          decided_role, notified_at)
    values (a.id, a.company_id, a.site_id, a.guard_id, p_kind, v_note,
            case when p_kind = 'damage' then v_desc end,
            case when p_kind = 'damage' then p_damage_amount end,
            p_missing_minutes, v_state, v_uid, v_name, v_role,
            case when p_kind = 'none' then null else now() end);
  end if;

  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, damage_description, damage_amount,
                                              missing_minutes, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when v_exists and c.state <> 'void' then 'changed' else 'decided' end,
          v_uid, v_name, v_role, p_kind,
          case when p_kind = 'damage' then v_desc end, case when p_kind = 'damage' then p_damage_amount end,
          p_missing_minutes, v_note);

  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'consequence',
          left('Consecuencia: ' || private.consequence_label(p_kind) || ' · ' || v_note, 600));

  if p_kind <> 'none' and a.guard_id <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Tienes una consecuencia por firmar',
        'Caso #' || coalesce(a.case_no::text, '') || ' · ' || private.consequence_label(p_kind) || ' · ' || v_note,
        'case_consequence:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    exception when others then
      raise warning 'case_consequence_set push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'case_consequence', a.guard_id, 'caso ' || coalesce(a.case_no::text, '?') || ' · ' || p_kind);
end $$;
revoke all on function public.case_consequence_set(uuid, text, text, text, numeric, int) from public, anon;
grant execute on function public.case_consequence_set(uuid, text, text, text, numeric, int) to authenticated;

-- ---------- El guarda firma / acepta o deja su desacuerdo ----------
create or replace function public.case_consequence_answer(p_alert_id uuid, p_action text, p_comment text default null,
                                                          p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_comment text := left(private.norm_text(p_comment), 600);
  v_site text;
  u uuid;
begin
  if p_action is null or p_action not in ('sign', 'disagree') then
    raise exception 'acción no válida' using errcode = '22023';
  end if;
  if p_action = 'disagree' and (v_comment is null or length(v_comment) < 3) then
    raise exception 'escribe tu versión: por qué no estás de acuerdo' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  if not found or c.state in ('void', 'no_action') then
    raise exception 'esta consecuencia ya no está vigente' using errcode = '22023';
  end if;
  -- Idempotente (la cola del teléfono puede repetir el envío).
  if (p_action = 'sign' and c.state = 'signed')
     or (p_action = 'disagree' and c.state = 'disagreed' and c.guard_comment is not distinct from v_comment) then
    return;
  end if;
  if c.state = 'signed' then
    raise exception 'ya firmaste esta consecuencia' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;

  update public.case_consequences
     set state = case when p_action = 'sign' then 'signed' else 'disagreed' end,
         guard_comment = case when p_action = 'disagree' then v_comment end,
         answered_at = now()
   where id = c.id;
  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when p_action = 'sign' then 'signed' else 'disagreed' end,
          v_uid, v_name, 'guard', c.kind, v_comment);
  if p_action = 'disagree' then
    insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (coalesce(p_id, gen_random_uuid()), a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply',
            left('No estoy de acuerdo con la consecuencia: ' || v_comment, 600))
    on conflict (id) do nothing;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role = 'company_admin'
              union select * from private.alert_recipients(a.company_id, a.site_id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        case when p_action = 'sign' then 'El guarda firmó una consecuencia' else 'El guarda no está de acuerdo con una consecuencia' end,
        coalesce(v_site || ' · ', '') || 'Caso #' || coalesce(a.case_no::text, '') || ' · ' || coalesce(v_name, ''),
        'case_consequence_answer:' || c.id::text || ':' || p_action || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'case_consequence_answer push: %', sqlerrm;
  end;
end $$;
revoke all on function public.case_consequence_answer(uuid, text, text, uuid) from public, anon;
grant execute on function public.case_consequence_answer(uuid, text, text, uuid) to authenticated;

-- ---------- Si el caso se reabre o deja de ser falta, la consecuencia se anula (el historial queda) ----------
create or replace function private.consequence_void_on_change() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  c public.case_consequences%rowtype;
begin
  if old.case_state = 'closed' and old.case_outcome = 'fault'
     and (new.case_state <> 'closed' or new.case_outcome is distinct from 'fault') then
    select * into c from public.case_consequences where alert_id = new.id and state <> 'void' for update;
    if found then
      update public.case_consequences set state = 'void' where id = c.id;
      insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_name,
                                                  actor_role, consequence_kind, note)
      values (c.company_id, c.alert_id, c.site_id, c.guard_id, 'voided', 'Sistema', 'system', c.kind,
              case when new.case_state <> 'closed' then 'El caso se reabrió' else 'El resultado dejó de ser falta del guarda' end);
    end if;
  end if;
  return new;
end $$;
revoke all on function private.consequence_void_on_change() from public, anon, authenticated;

drop trigger if exists trg_consequence_void on public.alerts;
create trigger trg_consequence_void after update of case_state, case_outcome on public.alerts
  for each row execute function private.consequence_void_on_change();

-- ---------- Lo que ve el guarda (historial de faltas): ahora con número y consecuencia ----------
create or replace function public.guard_faults()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by t ->> 'recorded_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'case_no', al.case_no,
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
      'consequence', (select jsonb_build_object(
                        'kind', c.kind, 'note', c.note, 'state', c.state,
                        'damage_description', c.damage_description, 'damage_amount', c.damage_amount,
                        'decided_name', c.decided_name, 'decided_role', c.decided_role, 'decided_at', c.decided_at,
                        'answered_at', c.answered_at, 'guard_comment', c.guard_comment)
                        from public.case_consequences c where c.alert_id = al.id and c.state <> 'void'),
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

-- ---------- Expediente completo: con número y estado de la consecuencia ----------
create or replace function public.case_files(p_from timestamptz default null, p_to timestamptz default null,
                                              p_limit int default 800)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by t ->> 'created_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', al.id, 'case_no', al.case_no, 'title', al.title, 'severity', al.severity, 'source', al.source,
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
      'reopen_count', al.reopen_count, 'resolved_at', al.resolved_at,
      'cons_kind', c.kind, 'cons_state', c.state
    ) as t
    from public.alerts al
    left join public.sites s on s.id = al.site_id
    left join public.profiles g on g.id = al.guard_id
    left join public.case_consequences c on c.alert_id = al.id and c.state <> 'void'
                                        and (private.is_admin_of(al.company_id)
                                             or (private.user_role() = 'supervisor' and al.site_id is not null
                                                 and private.sees_site(al.site_id)))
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

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime'
                  and schemaname = 'public' and tablename = 'case_consequences') then
    alter publication supabase_realtime add table public.case_consequences;
  end if;
end $$;
