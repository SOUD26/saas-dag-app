-- Condóminos, fase 1b (Isaac, 2026-11-28): pases que da el condómino y trabajadores con hora de salida.
-- Regla: todo pase de trabajador tiene hora de salida; si no sale, el sistema lo persigue.
-- - visit (un día), delivery (hoy), frequent (días y horario), worker (doméstica/jardinero: hora de salida obligatoria),
--   works (albañiles: solo con permiso de obra APROBADO por la administración; hora de salida = fin del horario de obra).
-- - Hora límite: si sigue dentro → alerta naranja + aviso al guarda de turno y a la casa.
-- - Barrido de cierre (sites.workers_curfew, 20:00 por defecto): trabajador dentro sin permiso de quedarse → alerta roja.
-- - Ficha de documento retenido (Xelagardens: licencia en garita + ticket) → access_entries.ticket_no / doc_retained.

alter table public.sites add column workers_curfew time not null default '20:00';

alter table public.alerts drop constraint alerts_source_check;
alter table public.alerts add constraint alerts_source_check check (source = any (array[
  'verification', 'handover', 'round', 'panic', 'document', 'other', 'photo', 'photo_gap', 'relief',
  'overstay', 'curfew', 'works']));

alter table public.access_entries drop constraint access_entries_visit_type_check;
alter table public.access_entries add constraint access_entries_visit_type_check
  check (visit_type = any (array['visit', 'supplier', 'delivery', 'worker', 'works']));

create table public.works_permits (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  unit_id uuid not null references public.site_units(id) on delete cascade,
  requested_by uuid references public.profiles(id) on delete set null,
  description text not null,
  starts_on date not null,
  ends_on date not null,
  time_from time not null default '07:00',
  time_to time not null default '17:00',
  days smallint[] not null default '{1,2,3,4,5,6}',
  status text not null default 'pending',
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz not null default now(),
  constraint works_permits_status_ck check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  constraint works_permits_dates_ck check (ends_on >= starts_on and ends_on <= starts_on + 180),
  constraint works_permits_hours_ck check (time_to > time_from)
);
create index works_permits_site_idx on public.works_permits(site_id, status);
alter table public.works_permits enable row level security;

create table public.visit_passes (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  unit_id uuid not null references public.site_units(id) on delete cascade,
  created_by uuid references public.profiles(id) on delete set null,
  kind text not null,
  person_name text not null,
  plate text,
  doc_last4 text,
  notes text,
  valid_from date not null,
  valid_to date not null,
  days smallint[] not null default '{1,2,3,4,5,6,7}',
  time_from time,
  time_to time,
  exit_by time,
  permit_id uuid references public.works_permits(id) on delete cascade,
  active boolean not null default true,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  constraint visit_passes_kind_ck check (kind in ('visit', 'delivery', 'frequent', 'worker', 'works')),
  constraint visit_passes_dates_ck check (valid_to >= valid_from and valid_to <= valid_from + 366),
  constraint visit_passes_worker_exit_ck check (kind not in ('worker', 'works') or exit_by is not null),
  constraint visit_passes_works_permit_ck check ((kind = 'works') = (permit_id is not null)),
  constraint visit_passes_name_len check (length(person_name) between 2 and 120)
);
create index visit_passes_site_idx on public.visit_passes(site_id, active, valid_to);
create index visit_passes_unit_idx on public.visit_passes(unit_id);
alter table public.visit_passes enable row level security;

alter table public.access_entries
  add column pass_id uuid references public.visit_passes(id) on delete set null,
  add column exit_due_at timestamptz,
  add column ticket_no text,
  add column doc_retained boolean not null default false,
  add column overstay_alert_at timestamptz,
  add column curfew_alert_at timestamptz,
  add column stay_overnight boolean not null default false,
  add column stay_by uuid references public.profiles(id) on delete set null;
create index access_entries_due_idx on public.access_entries(exit_due_at) where status = 'inside';

-- Lectura directa: la administración y la casa (los guardas leen por funciones).
create policy works_permits_read on public.works_permits for select to authenticated using (
  private.manages_residents(site_id) or private.is_unit_member(unit_id));
create policy visit_passes_read on public.visit_passes for select to authenticated using (
  private.manages_residents(site_id) or private.is_unit_member(unit_id));

-- Hora local fija del producto.
create or replace function private.gt_today() returns date language sql stable set search_path to '' as
$$ select (now() at time zone 'America/Guatemala')::date $$;
create or replace function private.gt_at(p_day date, p_time time) returns timestamptz language sql stable set search_path to '' as
$$ select (p_day + p_time) at time zone 'America/Guatemala' $$;

-- ───────────── Condómino: pases ─────────────
create or replace function public.save_visit_pass(p_id uuid, p_unit uuid, p_data jsonb)
returns uuid
language plpgsql
security definer
set search_path to ''
as $$
declare
  u public.site_units%rowtype;
  old public.visit_passes%rowtype;
  v_kind text := coalesce(p_data ->> 'kind', 'visit');
  v_name text := left(private.norm_text(p_data ->> 'person_name'), 120);
  v_plate text := nullif(upper(regexp_replace(coalesce(p_data ->> 'plate', ''), '[^A-Za-z0-9]', '', 'g')), '');
  v_from date;
  v_to date;
  v_tf time;
  v_tt time;
  v_exit time;
  v_days smallint[];
  v_id uuid;
begin
  if p_id is not null then
    select * into old from public.visit_passes where id = p_id;
    if not found then raise exception 'no autorizado' using errcode = '42501'; end if;
    p_unit := old.unit_id;
  end if;
  select * into u from public.site_units where id = p_unit and active;
  if not found or not (private.is_unit_member(p_unit) or private.manages_residents(u.site_id)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_kind not in ('visit', 'delivery', 'frequent', 'worker') then
    raise exception 'Los albañiles se agregan con un permiso de obra.' using errcode = '22023';
  end if;
  if v_name is null or length(v_name) < 2 then
    raise exception 'Escriba el nombre de quien viene.' using errcode = '22023';
  end if;
  if v_plate is not null and (length(v_plate) < 4 or length(v_plate) > 10) then
    raise exception 'Revise la placa.' using errcode = '22023';
  end if;
  begin
    v_from := coalesce(nullif(p_data ->> 'valid_from', '')::date, private.gt_today());
    v_to := coalesce(nullif(p_data ->> 'valid_to', '')::date, v_from);
    v_tf := nullif(p_data ->> 'time_from', '')::time;
    v_tt := nullif(p_data ->> 'time_to', '')::time;
    v_exit := nullif(p_data ->> 'exit_by', '')::time;
    v_days := case when jsonb_typeof(p_data -> 'days') = 'array'
                   then array(select (d)::smallint from jsonb_array_elements_text(p_data -> 'days') e(d))
                   else '{1,2,3,4,5,6,7}' end;
  exception when others then
    raise exception 'Revise las fechas y horas.' using errcode = '22023';
  end;
  if v_kind in ('visit', 'delivery') then
    v_to := v_from;  -- un solo día
  end if;
  if v_from < private.gt_today() then
    raise exception 'La fecha no puede ser pasada.' using errcode = '22023';
  end if;
  if v_to < v_from or v_to > v_from + 366 then
    raise exception 'Revise las fechas (máximo un año).' using errcode = '22023';
  end if;
  if v_tf is not null and v_tt is not null and v_tt <= v_tf then
    raise exception 'La hora de salida debe ser después de la de entrada.' using errcode = '22023';
  end if;
  if v_kind = 'worker' then
    v_exit := coalesce(v_exit, v_tt);
    if v_exit is null then
      raise exception 'Indique a qué hora debe salir el trabajador.' using errcode = '22023';
    end if;
  end if;
  if cardinality(v_days) = 0 or not (v_days <@ '{1,2,3,4,5,6,7}'::smallint[]) then
    raise exception 'Elija los días.' using errcode = '22023';
  end if;

  if p_id is null then
    insert into public.visit_passes (company_id, site_id, unit_id, created_by, kind, person_name, plate, doc_last4, notes,
                                     valid_from, valid_to, days, time_from, time_to, exit_by)
    values (u.company_id, u.site_id, p_unit, (select auth.uid()), v_kind, v_name, v_plate,
            nullif(right(regexp_replace(coalesce(p_data ->> 'doc_last4', ''), '[^0-9A-Za-z]', '', 'g'), 4), ''),
            left(private.norm_text(p_data ->> 'notes'), 300), v_from, v_to, v_days, v_tf, v_tt, v_exit)
    returning id into v_id;
  else
    if old.kind = 'works' then
      raise exception 'Los albañiles se cambian en el permiso de obra.' using errcode = '22023';
    end if;
    v_id := p_id;
    update public.visit_passes set kind = v_kind, person_name = v_name, plate = v_plate,
           notes = left(private.norm_text(p_data ->> 'notes'), 300), valid_from = v_from, valid_to = v_to,
           days = v_days, time_from = v_tf, time_to = v_tt, exit_by = v_exit, active = true, cancelled_at = null
     where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function public.cancel_visit_pass(p_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v public.visit_passes%rowtype;
begin
  select * into v from public.visit_passes where id = p_id;
  if not found or not (private.is_unit_member(v.unit_id) or private.manages_residents(v.site_id)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.visit_passes set active = false, cancelled_at = now() where id = p_id;
end $$;

-- ───────────── Permisos de obra ─────────────
-- p_data: {description, starts_on, ends_on, time_from, time_to, days[], workers: [{person_name, doc_last4}]}
create or replace function public.request_works_permit(p_unit uuid, p_data jsonb)
returns uuid
language plpgsql
security definer
set search_path to ''
as $$
declare
  u public.site_units%rowtype;
  v_id uuid;
  v_desc text := left(private.norm_text(p_data ->> 'description'), 300);
  v_s date;
  v_e date;
  v_tf time;
  v_tt time;
  v_days smallint[];
  w jsonb;
  v_n int := 0;
  v_mgr boolean;
begin
  select * into u from public.site_units where id = p_unit and active;
  if not found then raise exception 'no autorizado' using errcode = '42501'; end if;
  v_mgr := private.manages_residents(u.site_id);
  if not (private.is_unit_holder(p_unit) or v_mgr) then
    raise exception 'El permiso de obra lo pide el titular de la casa.' using errcode = '42501';
  end if;
  if v_desc is null then raise exception 'Describa el trabajo (por ejemplo: remodelación de cocina).' using errcode = '22023'; end if;
  begin
    v_s := (p_data ->> 'starts_on')::date;
    v_e := coalesce(nullif(p_data ->> 'ends_on', '')::date, v_s);
    v_tf := coalesce(nullif(p_data ->> 'time_from', '')::time, '07:00');
    v_tt := coalesce(nullif(p_data ->> 'time_to', '')::time, '17:00');
    v_days := case when jsonb_typeof(p_data -> 'days') = 'array'
                   then array(select (d)::smallint from jsonb_array_elements_text(p_data -> 'days') e(d))
                   else '{1,2,3,4,5,6}' end;
  exception when others then
    raise exception 'Revise las fechas y horas.' using errcode = '22023';
  end;
  if v_s is null or v_s < private.gt_today() then raise exception 'La fecha de inicio no puede ser pasada.' using errcode = '22023'; end if;
  if v_e < v_s or v_e > v_s + 180 then raise exception 'La obra puede durar hasta 180 días por permiso.' using errcode = '22023'; end if;
  if v_tt <= v_tf then raise exception 'La hora de salida debe ser después de la de entrada.' using errcode = '22023'; end if;
  if jsonb_typeof(p_data -> 'workers') <> 'array' or jsonb_array_length(p_data -> 'workers') = 0 then
    raise exception 'Agregue al menos un trabajador.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_data -> 'workers') > 40 then
    raise exception 'Máximo 40 trabajadores por permiso.' using errcode = '22023';
  end if;
  insert into public.works_permits (company_id, site_id, unit_id, requested_by, description, starts_on, ends_on,
                                    time_from, time_to, days, status, reviewed_by, reviewed_at)
  values (u.company_id, u.site_id, p_unit, (select auth.uid()), v_desc, v_s, v_e, v_tf, v_tt, v_days,
          case when v_mgr then 'approved' else 'pending' end,
          case when v_mgr then (select auth.uid()) end, case when v_mgr then now() end)
  returning id into v_id;
  for w in select x from jsonb_array_elements(p_data -> 'workers') t(x) loop
    if private.norm_text(w ->> 'person_name') is null then
      raise exception 'Cada trabajador necesita su nombre.' using errcode = '22023';
    end if;
    insert into public.visit_passes (company_id, site_id, unit_id, created_by, kind, person_name, doc_last4,
                                     valid_from, valid_to, days, time_from, time_to, exit_by, permit_id, active)
    values (u.company_id, u.site_id, p_unit, (select auth.uid()), 'works', left(private.norm_text(w ->> 'person_name'), 120),
            nullif(right(regexp_replace(coalesce(w ->> 'doc_last4', ''), '[^0-9A-Za-z]', '', 'g'), 4), ''),
            v_s, v_e, v_days, v_tf, v_tt, v_tt, v_id, true);
    v_n := v_n + 1;
  end loop;
  if not v_mgr then
    -- Queda en la bandeja de la administración (alerta amarilla "por revisar").
    insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
    values (u.company_id, u.site_id, 'works', v_id, 'yellow', 'Permiso de obra por aprobar',
            u.label || ': ' || v_desc || ' · ' || v_n || ' trabajadores · ' || to_char(v_s, 'DD/MM') || ' al ' || to_char(v_e, 'DD/MM'));
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (u.company_id, (select auth.uid()), 'works_permit_requested', u.label || ': ' || v_n || ' trabajadores');
  return v_id;
end $$;

create or replace function public.review_works_permit(p_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  w public.works_permits%rowtype;
begin
  select * into w from public.works_permits where id = p_id for update;
  if not found or not private.manages_residents(w.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if w.status not in ('pending', 'approved') then
    raise exception 'Este permiso ya no se puede cambiar.' using errcode = '22023';
  end if;
  update public.works_permits set status = case when p_approve then 'approved' else 'rejected' end,
         reviewed_by = (select auth.uid()), reviewed_at = now(), review_note = left(private.norm_text(p_note), 300)
   where id = p_id;
  if not p_approve then
    update public.visit_passes set active = false, cancelled_at = now() where permit_id = p_id;
  end if;
  update public.alerts set reviewed_at = now(), reviewed_by = (select auth.uid()), review_outcome = 'justified',
         review_note = case when p_approve then 'Aprobado' else 'Rechazado' end
   where source = 'works' and source_id = p_id and reviewed_at is null;
  insert into public.audit_log (company_id, actor, action, detail)
  values (w.company_id, (select auth.uid()), case when p_approve then 'works_permit_approved' else 'works_permit_rejected' end,
          w.description);
end $$;

create or replace function public.cancel_works_permit(p_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  w public.works_permits%rowtype;
begin
  select * into w from public.works_permits where id = p_id;
  if not found or not (private.is_unit_holder(w.unit_id) or private.manages_residents(w.site_id)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.works_permits set status = 'cancelled' where id = p_id and status in ('pending', 'approved');
  update public.visit_passes set active = false, cancelled_at = now() where permit_id = p_id;
end $$;

-- ───────────── Guarda y garita: pases vigentes ─────────────
-- ¿El pase vale ahora? (fecha, día de la semana y, para obra, permiso aprobado). La hora no bloquea:
-- llegar temprano o tarde lo decide el guarda; la hora de salida sí se persigue.
create or replace function private.pass_valid_now(v public.visit_passes)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select v.active
     and private.gt_today() between v.valid_from and v.valid_to
     and extract(isodow from private.gt_today())::smallint = any (v.days)
     and (v.kind <> 'works' or exists (select 1 from public.works_permits w where w.id = v.permit_id and w.status = 'approved'))
     and exists (select 1 from public.unit_members m join public.profiles p on p.id = m.profile_id and p.active
                  where m.unit_id = v.unit_id and m.active)
$$;

create or replace function private.site_passes(p_site uuid)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', v.id, 'kind', v.kind, 'person_name', v.person_name, 'plate', v.plate, 'doc_last4', v.doc_last4,
    'unit_id', v.unit_id, 'unit', u.label, 'time_from', v.time_from, 'time_to', v.time_to, 'exit_by', v.exit_by,
    'notes', v.notes,
    'inside', exists (select 1 from public.access_entries e where e.pass_id = v.id and e.status = 'inside'))
    order by v.kind, v.person_name), '[]'::jsonb)
  from public.visit_passes v
  join public.site_units u on u.id = v.unit_id
  where v.site_id = p_site and private.pass_valid_now(v)
$$;

create or replace function public.site_passes_now(p_site uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
begin
  if not (private.sees_site(p_site) and coalesce(private.user_role()::text, '') in ('super_admin', 'company_admin', 'supervisor', 'guard')) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.site_passes(p_site);
end $$;

create or replace function public.gate_passes_now()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  v_site uuid;
begin
  select (private.gate_device()).site_id into v_site;
  if v_site is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  return private.site_passes(v_site);
end $$;

-- Lo llama private.entry_insert después de insertar: liga el pase, la casa, la hora límite y la ficha.
create or replace function private.entry_apply_pass(p_entry uuid, p_data jsonb)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  e public.access_entries%rowtype;
  v public.visit_passes%rowtype;
  u public.site_units%rowtype;
  v_due timestamptz;
  v_ticket text := nullif(left(btrim(coalesce(p_data ->> 'ticket_no', '')), 20), '');
  v_ret boolean := coalesce((p_data ->> 'doc_retained')::boolean, false);
  m record;
begin
  select * into e from public.access_entries where id = p_entry;
  if not found then return; end if;
  if private.try_uuid(p_data ->> 'pass_id') is not null then
    select * into v from public.visit_passes where id = private.try_uuid(p_data ->> 'pass_id') and site_id = e.site_id;
  end if;
  if v.id is not null then
    select * into u from public.site_units where id = v.unit_id;
    if v.exit_by is not null then
      v_due := private.gt_at((e.entered_at at time zone 'America/Guatemala')::date, v.exit_by);
      if v_due < e.entered_at then v_due := e.entered_at + interval '1 hour'; end if;
    end if;
  end if;
  update public.access_entries set
    pass_id = v.id,
    unit_id = coalesce(v.unit_id, unit_id),
    destination = coalesce(u.label, destination),
    person_name = coalesce(person_name, v.person_name),
    visit_type = case v.kind when 'worker' then 'worker' when 'works' then 'works' when 'delivery' then 'delivery'
                             when 'visit' then 'visit' when 'frequent' then 'visit' else visit_type end,
    exit_due_at = v_due,
    ticket_no = v_ticket,
    doc_retained = v_ret
  where id = p_entry;
  -- "Su visita llegó" a la casa.
  if v.id is not null then
    begin
      for m in select mm.profile_id from public.unit_members mm join public.profiles p on p.id = mm.profile_id and p.active
                where mm.unit_id = v.unit_id and mm.active loop
        perform private.push_enqueue(m.profile_id, e.company_id, 'visit_arrived',
          case when v.kind in ('worker', 'works') then 'Llegó ' else 'Su visita llegó: ' end || coalesce(e.person_name, v.person_name),
          u.label || coalesce(' · sale a las ' || to_char(v.exit_by, 'HH24:MI'), ''),
          'arrived:' || p_entry || ':' || m.profile_id, jsonb_build_object('entry_id', p_entry, 'unit_id', v.unit_id));
      end loop;
    exception when others then null;
    end;
  end if;
end $$;

-- Engancha entry_apply_pass al final de private.entry_insert (sin reescribir su lógica).
do $$
declare d text;
begin
  d := pg_get_functiondef('private.entry_insert(uuid,uuid,uuid,jsonb,timestamptz,uuid,uuid,uuid,uuid)'::regprocedure);
  if position('entry_apply_pass' in d) = 0 then
    d := replace(d, E'  return p_id;\nend', E'  perform private.entry_apply_pass(p_id, p_data);\n  return p_id;\nend');
    if position('entry_apply_pass' in d) = 0 then
      raise exception 'no se pudo enganchar entry_apply_pass';
    end if;
    execute d;
  end if;
end $$;

-- ───────────── Respuesta de la casa ─────────────
-- 'stays': se queda hasta p_until (o la noche con p_overnight); 'left': ya salió (avisa al guarda para marcar la salida).
create or replace function public.entry_resident_reply(p_entry uuid, p_reply text, p_until timestamptz default null, p_overnight boolean default false)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  e public.access_entries%rowtype;
  g uuid;
begin
  select * into e from public.access_entries where id = p_entry;
  if not found or e.unit_id is null or not private.is_unit_member(e.unit_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if e.status <> 'inside' then return; end if;
  if p_reply = 'stays' then
    if not coalesce(p_overnight, false) and (p_until is null or p_until <= now() or p_until > now() + interval '24 hours') then
      raise exception 'Indique hasta qué hora se queda (máximo 24 horas).' using errcode = '22023';
    end if;
    update public.access_entries set
      exit_due_at = case when p_overnight then null else p_until end,
      stay_overnight = coalesce(p_overnight, false), stay_by = (select auth.uid()),
      overstay_alert_at = null
    where id = p_entry;
    update public.alerts set reviewed_at = now(), review_outcome = 'justified',
           review_note = case when p_overnight then 'La casa autorizó que se quede la noche' else 'La casa autorizó más tiempo' end
     where source in ('overstay', 'curfew') and source_id = p_entry and reviewed_at is null;
    insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), e.company_id, e.site_id, (select auth.uid()), 'novedad',
            coalesce(e.person_name, 'Trabajador') || ' (' || coalesce(e.destination, '') || '): '
            || case when p_overnight then 'la casa autorizó que se quede la noche'
                    else 'la casa autorizó que se quede hasta las ' || to_char(p_until at time zone 'America/Guatemala', 'HH24:MI') end,
            now());
  elsif p_reply = 'left' then
    select guard_id into g from private.photo_duty(e.site_id);
    perform private.push_enqueue(g, e.company_id, 'notice', 'Marque la salida: ' || coalesce(e.person_name, 'visita'),
      coalesce(e.destination, '') || ' dice que ya salió.', 'left:' || p_entry, jsonb_build_object('entry_id', p_entry));
  else
    raise exception 'Respuesta inválida.' using errcode = '22023';
  end if;
end $$;

-- ───────────── Persecución: hora límite y barrido de cierre ─────────────
create or replace function private.overstay_tick()
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  e record;
  g uuid;
  m record;
begin
  -- 1) Pasó su hora de salida.
  for e in
    select a.*, s.name as site_name from public.access_entries a join public.sites s on s.id = a.site_id
     where a.status = 'inside' and a.exit_due_at is not null and a.exit_due_at < now() and a.overstay_alert_at is null
  loop
    begin
      update public.access_entries set overstay_alert_at = now() where id = e.id;
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
      values (e.company_id, e.site_id, 'overstay', e.id, 'orange', 'No ha salido a su hora',
              coalesce(e.person_name, 'Persona') || ' · ' || coalesce(e.destination, 'sin casa') || ' · debía salir a las '
              || to_char(e.exit_due_at at time zone 'America/Guatemala', 'HH24:MI')
              || coalesce(' · ficha ' || e.ticket_no, ''))
      on conflict (source, source_id) do nothing;
      select guard_id into g from private.photo_duty(e.site_id);
      perform private.push_enqueue(g, e.company_id, 'notice', 'No ha salido: ' || coalesce(e.person_name, 'persona'),
        coalesce(e.destination, '') || ' · debía salir a las ' || to_char(e.exit_due_at at time zone 'America/Guatemala', 'HH24:MI'),
        'overstay-g:' || e.id, jsonb_build_object('entry_id', e.id));
      for m in select mm.profile_id from public.unit_members mm join public.profiles p on p.id = mm.profile_id and p.active
                where mm.unit_id = e.unit_id and mm.active loop
        perform private.push_enqueue(m.profile_id, e.company_id, 'overstay', '¿' || coalesce(e.person_name, 'Su visita') || ' sigue en su casa?',
          'Debía salir a las ' || to_char(e.exit_due_at at time zone 'America/Guatemala', 'HH24:MI') || '. Toque para responder.',
          'overstay:' || e.id || ':' || m.profile_id, jsonb_build_object('entry_id', e.id), interval '6 hours');
      end loop;
    exception when others then null;
    end;
  end loop;

  -- 2) Barrido de cierre: trabajadores dentro después de la hora de cierre del sitio, sin permiso de quedarse.
  for e in
    select a.*, s.workers_curfew from public.access_entries a join public.sites s on s.id = a.site_id
     where a.status = 'inside' and a.visit_type in ('worker', 'works') and not a.stay_overnight
       and a.curfew_alert_at is null
       and now() >= private.gt_at((a.entered_at at time zone 'America/Guatemala')::date, s.workers_curfew)
       and (a.exit_due_at is null or a.exit_due_at < now())
  loop
    begin
      update public.access_entries set curfew_alert_at = now() where id = e.id;
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
      values (e.company_id, e.site_id, 'curfew', e.id, 'red', 'Trabajador dentro después del cierre',
              coalesce(e.person_name, 'Trabajador') || ' · ' || coalesce(e.destination, 'sin casa') || ' · cierre a las '
              || to_char(e.workers_curfew, 'HH24:MI') || '. Verifique en la casa y en el perímetro.'
              || coalesce(' · ficha ' || e.ticket_no, ''))
      on conflict (source, source_id) do nothing;
      select guard_id into g from private.photo_duty(e.site_id);
      perform private.push_enqueue(g, e.company_id, 'notice', '🔴 Trabajador dentro después del cierre',
        coalesce(e.person_name, '') || ' · ' || coalesce(e.destination, ''), 'curfew-g:' || e.id, jsonb_build_object('entry_id', e.id));
    exception when others then null;
    end;
  end loop;
end $$;

select cron.schedule('overstay-tick', '*/5 * * * *', 'select private.overstay_tick()');

-- Lo que ve el condómino: sus pases, permisos y quién está dentro en su casa ahora.
create or replace function public.my_unit_activity(p_unit uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
begin
  if not private.is_unit_member(p_unit) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'passes', coalesce((select jsonb_agg(to_jsonb(v) - 'company_id' order by v.created_at desc)
                          from public.visit_passes v where v.unit_id = p_unit and v.active and v.valid_to >= private.gt_today()
                            and v.kind <> 'works'), '[]'::jsonb),
    'permits', coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'description', w.description, 'starts_on', w.starts_on,
                            'ends_on', w.ends_on, 'time_from', w.time_from, 'time_to', w.time_to, 'status', w.status,
                            'review_note', w.review_note,
                            'workers', (select jsonb_agg(jsonb_build_object('id', v.id, 'person_name', v.person_name, 'doc_last4', v.doc_last4))
                                          from public.visit_passes v where v.permit_id = w.id))
                            order by w.created_at desc)
                          from public.works_permits w where w.unit_id = p_unit and w.ends_on >= private.gt_today()
                            and w.status in ('pending', 'approved')), '[]'::jsonb),
    'inside', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'person_name', e.person_name, 'kind', e.kind,
                            'plate', e.plate, 'visit_type', e.visit_type, 'entered_at', e.entered_at, 'exit_due_at', e.exit_due_at,
                            'stay_overnight', e.stay_overnight) order by e.entered_at desc)
                          from public.access_entries e where e.unit_id = p_unit and e.status = 'inside'), '[]'::jsonb),
    'history', coalesce((select jsonb_agg(x order by x.entered_at desc) from (
                            select e.person_name, e.kind, e.visit_type, e.entered_at, e.exited_at
                              from public.access_entries e where e.unit_id = p_unit and e.entered_at > now() - interval '30 days'
                             order by e.entered_at desc limit 50) x), '[]'::jsonb)
  );
end $$;

-- La administración: permisos de obra del sitio.
create or replace function public.site_works_permits(p_site uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
begin
  if not private.manages_residents(p_site) then raise exception 'no autorizado' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'unit', u.label, 'description', w.description,
            'starts_on', w.starts_on, 'ends_on', w.ends_on, 'time_from', w.time_from, 'time_to', w.time_to, 'days', w.days,
            'status', w.status, 'review_note', w.review_note,
            'requested_by', (select p.full_name from public.profiles p where p.id = w.requested_by),
            'workers', (select jsonb_agg(jsonb_build_object('person_name', v.person_name, 'doc_last4', v.doc_last4))
                          from public.visit_passes v where v.permit_id = w.id))
            order by (w.status = 'pending') desc, w.starts_on)
          from public.works_permits w join public.site_units u on u.id = w.unit_id
         where w.site_id = p_site and w.ends_on >= private.gt_today() - 7 and w.status <> 'cancelled'), '[]'::jsonb);
end $$;

create or replace function public.set_workers_curfew(p_site uuid, p_time time)
returns void
language plpgsql
security definer
set search_path to ''
as $$
begin
  if not private.manages_residents(p_site) then raise exception 'no autorizado' using errcode = '42501'; end if;
  update public.sites set workers_curfew = p_time where id = p_site;
end $$;

revoke all on function public.save_visit_pass(uuid, uuid, jsonb) from public, anon;
revoke all on function public.cancel_visit_pass(uuid) from public, anon;
revoke all on function public.request_works_permit(uuid, jsonb) from public, anon;
revoke all on function public.review_works_permit(uuid, boolean, text) from public, anon;
revoke all on function public.cancel_works_permit(uuid) from public, anon;
revoke all on function public.site_passes_now(uuid) from public, anon;
revoke all on function public.gate_passes_now() from public, anon;
revoke all on function public.entry_resident_reply(uuid, text, timestamptz, boolean) from public, anon;
revoke all on function public.my_unit_activity(uuid) from public, anon;
revoke all on function public.site_works_permits(uuid) from public, anon;
revoke all on function public.set_workers_curfew(uuid, time) from public, anon;
grant execute on function public.save_visit_pass(uuid, uuid, jsonb) to authenticated;
grant execute on function public.cancel_visit_pass(uuid) to authenticated;
grant execute on function public.request_works_permit(uuid, jsonb) to authenticated;
grant execute on function public.review_works_permit(uuid, boolean, text) to authenticated;
grant execute on function public.cancel_works_permit(uuid) to authenticated;
grant execute on function public.site_passes_now(uuid) to authenticated;
grant execute on function public.gate_passes_now() to authenticated;
grant execute on function public.entry_resident_reply(uuid, text, timestamptz, boolean) to authenticated;
grant execute on function public.my_unit_activity(uuid) to authenticated;
grant execute on function public.site_works_permits(uuid) to authenticated;
grant execute on function public.set_workers_curfew(uuid, time) to authenticated;
