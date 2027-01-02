-- Emergencias (Isaac, 2026-11-27, caso real: a un guarda le dispararon dentro del complejo de bodegas).
-- 1) Respuestas del supervisor: Entendido / Lo llamo ahora / Envío apoyo / Voy en camino / texto libre.
-- 2) Números de emergencia de cada sitio (PNC más cercana, bomberos, hospital, encargado del cliente):
--    los carga el admin o el supervisor; los ve el guarda del sitio y aparecen en las pantallas de pánico.
-- 3) Parte del incidente: cuando el guarda está a salvo, cuenta qué pasó. Queda en la bitácora y avisa.

alter table public.alerts drop constraint if exists alerts_response_kind_check;
alter table public.alerts add constraint alerts_response_kind_check
  check (response_kind in ('ack', 'calling', 'help', 'on_way', 'text'));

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
       or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id)), false) then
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

-- ---------------------------------------------------------------------------
create table if not exists public.site_emergency_numbers (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  kind text not null check (kind in ('police', 'fire', 'medical', 'client', 'other')),
  label text not null check (length(label) between 2 and 80),
  phone text not null check (phone ~ '^\+?[0-9]{3,15}$'),
  sort_order smallint not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid references public.profiles(id) on delete set null
);
create index if not exists site_emergency_site_idx on public.site_emergency_numbers(site_id) where active;
alter table public.site_emergency_numbers enable row level security;
create policy site_emergency_select on public.site_emergency_numbers for select to authenticated
  using (private.is_admin_of(company_id)
         or (private.user_role() in ('supervisor', 'guard') and private.sees_site(site_id)));

-- Reemplaza la lista del sitio (las anteriores quedan inactivas, no se borran)
create or replace function public.save_site_emergency(p_site_id uuid, p_items jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  it jsonb;
  i int := 0;
  v_phone text;
begin
  select * into v_site from public.sites where id = p_site_id;
  if not found or not coalesce(
       private.is_admin_of(v_site.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_items, '[]'::jsonb)) > 20 then
    raise exception 'lista inválida' using errcode = '22023';
  end if;
  update public.site_emergency_numbers set active = false where site_id = p_site_id and active;
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    v_phone := regexp_replace(coalesce(it ->> 'phone', ''), '[^0-9+]', '', 'g');
    if length(v_phone) < 3 then
      raise exception 'número inválido: %', coalesce(it ->> 'label', '') using errcode = '22023';
    end if;
    insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone, sort_order, created_by)
    values (v_site.company_id, p_site_id,
            case when it ->> 'kind' in ('police', 'fire', 'medical', 'client', 'other') then it ->> 'kind' else 'other' end,
            left(coalesce(private.norm_text(it ->> 'label'), 'Contacto'), 80), v_phone, i, (select auth.uid()));
    i := i + 1;
  end loop;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_site.company_id, (select auth.uid()), 'site_emergency_saved', v_site.name || ' · ' || i || ' números');
end $$;
revoke all on function public.save_site_emergency(uuid, jsonb) from public, anon;
grant execute on function public.save_site_emergency(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Parte del incidente (lo escribe el guarda cuando ya está a salvo; puede venir de un pánico)
create table if not exists public.incident_reports (
  id uuid primary key,
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  post_id uuid references public.site_posts(id) on delete set null,
  guard_id uuid references public.profiles(id) on delete set null,
  panic_event_id uuid references public.panic_events(id) on delete set null,
  what text not null check (length(what) between 3 and 2000),
  injured boolean,
  shots boolean,
  who text check (who is null or length(who) <= 300),
  police_came boolean,
  case_number text check (case_number is null or length(case_number) <= 60),
  happened_at timestamptz not null,
  offline boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists incident_reports_site_idx on public.incident_reports(site_id, happened_at desc);
create unique index if not exists incident_reports_panic_uq on public.incident_reports(panic_event_id) where panic_event_id is not null;
alter table public.incident_reports enable row level security;
create policy incident_reports_select on public.incident_reports for select to authenticated
  using (private.is_admin_of(company_id)
         or (private.user_role() = 'supervisor' and private.sees_site(site_id))
         or guard_id = (select auth.uid()));

create or replace function public.submit_incident_report(p_id uuid, p_site_id uuid, p_panic_id uuid, p_data jsonb,
                                                         p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_post uuid;
  v_what text := left(private.norm_text(p_data ->> 'what'), 2000);
  v_who text := left(private.norm_text(p_data ->> 'who'), 300);
  v_case text := left(private.norm_text(p_data ->> 'case_number'), 60);
  v_inj boolean := (p_data ->> 'injured')::boolean;
  v_shots boolean := (p_data ->> 'shots')::boolean;
  v_pol boolean := (p_data ->> 'police_came')::boolean;
  v_panic uuid := p_panic_id;
  v_body text;
  v_red boolean;
begin
  if p_id is null or jsonb_typeof(coalesce(p_data, 'null'::jsonb)) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  if exists (select 1 from public.incident_reports where id = p_id) then
    if not exists (select 1 from public.incident_reports where id = p_id and guard_id = v_uid) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.id = p_site_id and s.active and gs.guard_id = v_uid and gs.active;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  if v_what is null or length(v_what) < 3 then
    raise exception 'cuente qué pasó' using errcode = '22023';
  end if;
  if v_panic is not null and not exists (
       select 1 from public.panic_events pe where pe.id = v_panic and pe.sender_id = v_uid and pe.site_id = p_site_id) then
    v_panic := null;
  end if;
  if v_panic is not null and exists (select 1 from public.incident_reports where panic_event_id = v_panic) then
    v_panic := null;  -- ya tenía parte: este queda como otro parte suelto
  end if;
  select pe.post_id into v_post from public.panic_events pe where pe.id = v_panic;

  insert into public.incident_reports (id, company_id, site_id, post_id, guard_id, panic_event_id, what, injured, shots,
                                       who, police_came, case_number, happened_at, offline)
  values (p_id, v_site.company_id, p_site_id, v_post, v_uid, v_panic, v_what, v_inj, v_shots, v_who, v_pol, v_case,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_body := left('Parte del incidente' || case when v_panic is not null then ' (después del pánico)' else '' end
    || ': ' || v_what
    || case when v_inj then ' · HAY HERIDOS' when v_inj is false then ' · sin heridos' else '' end
    || case when v_shots then ' · hubo disparos o armas' else '' end
    || coalesce(' · Quién: ' || v_who, '')
    || case when v_pol then ' · llegó la PNC' when v_pol is false then ' · no llegó la PNC' else '' end
    || coalesce(' · Denuncia/caso: ' || v_case, ''), 2000);
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
  values (gen_random_uuid(), v_site.company_id, p_site_id, v_post, v_uid, 'incidente', v_body,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_red := coalesce(v_inj, false) or coalesce(v_shots, false);
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, p_site_id, v_post, v_uid, 'other', p_id,
          case when v_red then 'red' else 'orange' end,
          case when v_red then 'Parte del incidente: heridos o armas' else 'Parte del incidente' end,
          left(v_body, 500))
  on conflict (source, source_id) do nothing;
  return p_id;
end $$;
revoke all on function public.submit_incident_report(uuid, uuid, uuid, jsonb, timestamptz) from public, anon;
grant execute on function public.submit_incident_report(uuid, uuid, uuid, jsonb, timestamptz) to authenticated;
