-- Modo garita, parte 2: ingresos y salidas desde la garita.
-- La lógica del ingreso (placa, documento, regla del sitio, excepción, casa, repetido)
-- se mueve a private.entry_insert y la usan el guarda (register_entry) y la garita
-- (gate_register_entry): una sola regla para los dos.

create or replace function private.entry_insert(
  p_id uuid, p_site_id uuid, p_post_id uuid, p_data jsonb, p_happened_at timestamptz,
  p_device_id uuid, p_uid uuid, p_gatekeeper_id uuid, p_session_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  v_kind text;
  v_plate text;
  v_doc_kind text;
  v_doc text;
  v_name text;
  v_vc uuid;
  v_final_kind text;
  v_exc boolean := false;
  v_exc_by text;
  v_exc_reason text;
  v_need text;
  v_unit public.site_units%rowtype;
  v_vtype text;
  v_prev public.access_entries%rowtype;
  v_dest text;
  v_keeper text;
begin
  select * into v_site from public.sites where id = p_site_id;
  v_kind := coalesce(p_data ->> 'kind', 'vehicle');
  if v_kind not in ('vehicle', 'motorcycle', 'pedestrian') then
    raise exception 'tipo de ingreso inválido' using errcode = '22023';
  end if;
  v_plate := nullif(upper(regexp_replace(coalesce(p_data ->> 'plate', ''), '[^A-Za-z0-9]', '', 'g')), '');
  if v_kind <> 'pedestrian' and (v_plate is null or length(v_plate) < 4 or length(v_plate) > 10) then
    raise exception 'escribe la placa' using errcode = '22023';
  end if;
  v_doc_kind := nullif(p_data ->> 'doc_kind', '');
  if v_doc_kind is not null and v_doc_kind not in ('dpi', 'license', 'passport', 'other') then
    raise exception 'tipo de documento inválido' using errcode = '22023';
  end if;
  v_doc := nullif(upper(regexp_replace(coalesce(p_data ->> 'doc_number', ''), '[^A-Za-z0-9]', '', 'g')), '');
  v_name := left(private.norm_text(p_data ->> 'person_name'), 120);
  if v_kind = 'pedestrian' and v_name is null and v_doc is null then
    raise exception 'escribe el nombre o el documento de la persona' using errcode = '22023';
  end if;
  v_vc := private.try_uuid(p_data ->> 'visitor_company_id');
  if v_vc is not null and not exists (
       select 1 from public.visitor_companies vc where vc.id = v_vc and vc.company_id = v_site.company_id) then
    v_vc := null;
  end if;

  if private.try_uuid(p_data ->> 'repeat_of') is not null then
    select * into v_prev from public.access_entries
     where id = private.try_uuid(p_data ->> 'repeat_of') and site_id = p_site_id
       and plate is not distinct from v_plate and entered_at > now() - interval '365 days';
    if found then
      v_name := coalesce(v_name, v_prev.person_name);
      if v_doc is null then
        v_doc := v_prev.doc_number;
        v_doc_kind := v_prev.doc_kind;
      end if;
    end if;
  end if;

  if private.try_uuid(p_data ->> 'unit_id') is not null then
    select * into v_unit from public.site_units
     where id = private.try_uuid(p_data ->> 'unit_id') and site_id = p_site_id;
  end if;
  v_vtype := nullif(p_data ->> 'visit_type', '');
  if v_vtype is not null and v_vtype not in ('visit', 'supplier', 'delivery') then
    v_vtype := null;
  end if;
  v_dest := coalesce(v_unit.label, left(private.norm_text(p_data ->> 'destination'), 200));

  v_final_kind := case when v_doc is null then null else coalesce(v_doc_kind, 'other') end;
  if v_kind <> 'pedestrian' and v_site.vehicle_doc_rule <> 'any'
     and v_final_kind is distinct from v_site.vehicle_doc_rule then
    v_exc := true;
    v_need := case v_site.vehicle_doc_rule when 'license' then 'licencia' else 'DPI' end;
    v_exc_by := left(private.norm_text(p_data ->> 'exception_by'), 120);
    v_exc_reason := left(private.norm_text(p_data ->> 'exception_reason'), 300);
  end if;

  insert into public.access_entries (id, company_id, site_id, post_id, kind, plate, person_name, doc_kind,
                                     doc_number, visitor_company_id, visitor_company_text, destination, notes,
                                     entered_at, entered_by, entry_device_id, entry_offline,
                                     doc_exception_by, doc_exception_reason, unit_id, visit_type, repeat_of,
                                     entry_gatekeeper_id, entry_gate_session_id)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_kind, v_plate, v_name,
          v_final_kind, left(v_doc, 30),
          v_vc, case when v_vc is null then left(private.norm_text(p_data ->> 'visitor_company_text'), 80) end,
          v_dest, left(private.norm_text(p_data ->> 'notes'), 500),
          private.device_time(p_happened_at), p_uid, p_device_id, private.is_offline(p_happened_at),
          case when v_exc then coalesce(v_exc_by, 'Sin anotar') end,
          case when v_exc then coalesce(v_exc_reason, 'Sin anotar') end,
          v_unit.id, v_vtype, v_prev.id, p_gatekeeper_id, p_session_id);

  if v_exc then
    select k.full_name into v_keeper from public.gatekeepers k where k.id = p_gatekeeper_id;
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
    values (v_site.company_id, p_site_id, p_post_id, p_uid, 'other', p_id, 'orange',
            'Ingreso sin ' || v_need || ' (excepción)',
            left(case v_kind when 'motorcycle' then 'Moto ' else 'Vehículo ' end || coalesce(v_plate, '')
                 || coalesce(' · ' || v_name, '')
                 || ' · entró con ' || case v_final_kind when 'dpi' then 'DPI' when 'license' then 'licencia'
                                                         when 'passport' then 'pasaporte' when 'other' then 'otro documento'
                                                         else 'ningún documento' end
                 || '. Autorizó: ' || coalesce(v_exc_by, 'sin anotar')
                 || '. Motivo: ' || coalesce(v_exc_reason, 'sin anotar') || '.'
                 || coalesce(' Portero: ' || v_keeper || '.', ''), 500));
  end if;
  return p_id;
end $$;
revoke all on function private.entry_insert(uuid, uuid, uuid, jsonb, timestamptz, uuid, uuid, uuid, uuid) from public, anon, authenticated;

-- El guarda: mismas validaciones de siempre, el resto en entry_insert
create or replace function public.register_entry(p_id uuid, p_site_id uuid, p_post_id uuid, p_data jsonb,
                                                 p_happened_at timestamptz default null, p_device_id uuid default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_old public.access_entries%rowtype;
begin
  if p_id is null or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  select * into v_old from public.access_entries where id = p_id;
  if found then
    if v_old.entered_by is distinct from v_uid then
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
  if not v_site.visitor_control then
    raise exception 'el control de visitas no está activo en este sitio' using errcode = '22023';
  end if;
  if p_post_id is not null and not exists (
       select 1 from public.site_posts p where p.id = p_post_id and p.site_id = p_site_id) then
    raise exception 'puesto inválido' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = p_site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  return private.entry_insert(p_id, p_site_id, p_post_id, p_data, p_happened_at, p_device_id, v_uid, null, null);
end $$;

-- La garita: el portero de la jornada firma. Idempotente por id (cola sin señal).
create or replace function public.gate_register_entry(p_id uuid, p_data jsonb, p_session_id uuid,
                                                      p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  d public.devices%rowtype;
  v_old public.access_entries%rowtype;
  v_ses public.gate_sessions%rowtype;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  if p_id is null or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  select * into v_old from public.access_entries where id = p_id;
  if found then
    if v_old.entry_device_id is distinct from d.id then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  select * into v_ses from public.gate_sessions where id = p_session_id and device_id = d.id;
  if not found then
    raise exception 'elige el portero antes de registrar' using errcode = '22023';
  end if;
  if not exists (select 1 from public.sites s where s.id = d.site_id and s.visitor_control) then
    raise exception 'el control de visitas no está activo en este sitio' using errcode = '22023';
  end if;
  return private.entry_insert(p_id, d.site_id, null, p_data, p_happened_at, d.id, null,
                              v_ses.gatekeeper_id, v_ses.id);
end $$;

create or replace function public.gate_register_exit(p_id uuid, p_session_id uuid,
                                                     p_happened_at timestamptz default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  d public.devices%rowtype;
  v public.access_entries%rowtype;
  v_keeper uuid;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  select * into v from public.access_entries where id = p_id for update;
  if not found or v.site_id <> d.site_id then
    raise exception 'ingreso no encontrado' using errcode = '22023';
  end if;
  if v.status = 'exited' then return; end if;
  select gs.gatekeeper_id into v_keeper from public.gate_sessions gs
   where gs.id = p_session_id and gs.device_id = d.id;
  if v_keeper is null then
    raise exception 'elige el portero antes de registrar' using errcode = '22023';
  end if;
  update public.access_entries
     set status = 'exited',
         exited_at = greatest(private.device_time(p_happened_at), v.entered_at),
         exited_by = null, exit_device_id = d.id, exit_offline = private.is_offline(p_happened_at),
         exit_gatekeeper_id = v_keeper, updated_at = now()
   where id = p_id;
end $$;

-- Quién está dentro: el portero ve lo mismo que el guarda (últimos 4 del documento)
create or replace function public.gate_inside()
returns table (id uuid, kind text, plate text, person_name text, doc_kind text, doc_last4 text,
               company_name text, destination text, entered_at timestamptz, entered_by_name text,
               entry_offline boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare d public.devices%rowtype;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  return query
    select e.id, e.kind, e.plate, e.person_name, e.doc_kind, right(e.doc_number, 4),
           coalesce(vc.name, e.visitor_company_text), e.destination, e.entered_at,
           coalesce(p.full_name, k.full_name), e.entry_offline
    from public.access_entries e
    left join public.visitor_companies vc on vc.id = e.visitor_company_id
    left join public.profiles p on p.id = e.entered_by
    left join public.gatekeepers k on k.id = e.entry_gatekeeper_id
    where e.site_id = d.site_id and e.status = 'inside'
    order by e.entered_at desc;
end $$;

-- El guarda y el admin también ven al portero que registró
create or replace function public.site_inside(p_site_id uuid)
returns table (id uuid, kind text, plate text, person_name text, doc_kind text, doc_last4 text,
               company_name text, destination text, entered_at timestamptz, entered_by_name text,
               entry_offline boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.sees_site(p_site_id)
     or coalesce(private.user_role()::text, '') not in ('super_admin', 'company_admin', 'supervisor', 'guard') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select e.id, e.kind, e.plate, e.person_name, e.doc_kind, right(e.doc_number, 4),
           coalesce(vc.name, e.visitor_company_text), e.destination, e.entered_at,
           coalesce(p.full_name, k.full_name), e.entry_offline
    from public.access_entries e
    left join public.visitor_companies vc on vc.id = e.visitor_company_id
    left join public.profiles p on p.id = e.entered_by
    left join public.gatekeepers k on k.id = e.entry_gatekeeper_id
    where e.site_id = p_site_id and e.status = 'inside'
    order by e.entered_at desc;
end $$;

-- Placa conocida: una sola lógica para guarda y garita
create or replace function private.plate_info(p_site_id uuid, p_plate text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_plate text := nullif(upper(regexp_replace(coalesce(p_plate, ''), '[^A-Za-z0-9]', '', 'g')), '');
  v_e public.access_entries%rowtype;
  v_n integer;
begin
  if v_plate is null or length(v_plate) < 4 then return null; end if;
  select * into v_e from public.access_entries
   where site_id = p_site_id and plate = v_plate and entered_at > now() - interval '365 days'
   order by entered_at desc limit 1;
  if not found then return null; end if;
  select count(*) into v_n from public.access_entries
   where site_id = p_site_id and plate = v_plate and entered_at > now() - interval '365 days';
  return jsonb_build_object(
    'entry_id', v_e.id,
    'person_name', v_e.person_name,
    'doc_kind', v_e.doc_kind,
    'doc_last4', case when v_e.doc_number is not null then right(v_e.doc_number, 4) end,
    'unit_id', (select u.id from public.site_units u where u.id = v_e.unit_id and u.active),
    'destination', v_e.destination,
    'visit_type', v_e.visit_type,
    'visits', v_n);
end $$;
revoke all on function private.plate_info(uuid, text) from public, anon, authenticated;

create or replace function public.recognize_plate(p_site_id uuid, p_plate text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if private.user_role() is distinct from 'guard' or not exists (
       select 1 from public.guard_sites gs where gs.site_id = p_site_id and gs.guard_id = (select auth.uid()) and gs.active) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.plate_info(p_site_id, p_plate);
end $$;

create or replace function public.gate_recognize_plate(p_plate text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare d public.devices%rowtype;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  return private.plate_info(d.site_id, p_plate);
end $$;

-- Foto del documento desde la garita (la sube, no la vuelve a ver)
create or replace function public.gate_set_entry_photo(p_entry_id uuid, p_path text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  d public.devices%rowtype;
  v public.access_entries%rowtype;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  select * into v from public.access_entries where id = p_entry_id for update;
  if not found or v.entry_device_id is distinct from d.id then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_path is distinct from (v.company_id::text || '/' || v.site_id::text || '/' || v.id::text || '.jpg') then
    raise exception 'ruta de foto inválida' using errcode = '22023';
  end if;
  update public.access_entries set doc_photo_path = p_path, doc_photo_at = now() where id = p_entry_id;
end $$;

create or replace function private.can_upload_visitor_doc(p_name text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select s.visitor_control and s.active
       and s.company_id = private.try_uuid((storage.foldername(p_name))[1])
       and (
         (private.user_role() = 'guard' and exists (
            select 1 from public.guard_sites gs
            where gs.site_id = s.id and gs.guard_id = (select auth.uid()) and gs.active))
         or (select d.site_id from private.gate_device() d) = s.id)
    from public.sites s
    where s.id = private.try_uuid((storage.foldername(p_name))[2])), false)
$$;

revoke all on function public.gate_register_entry(uuid, jsonb, uuid, timestamptz) from public, anon;
revoke all on function public.gate_register_exit(uuid, uuid, timestamptz) from public, anon;
revoke all on function public.gate_inside() from public, anon;
revoke all on function public.gate_recognize_plate(text) from public, anon;
revoke all on function public.gate_set_entry_photo(uuid, text) from public, anon;
grant execute on function public.gate_register_entry(uuid, jsonb, uuid, timestamptz),
  public.gate_register_exit(uuid, uuid, timestamptz), public.gate_inside(),
  public.gate_recognize_plate(text), public.gate_set_entry_photo(uuid, text) to authenticated;
