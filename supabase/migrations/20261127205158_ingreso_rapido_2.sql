-- Ingreso rápido (2/2)
-- ¿Esta placa ya vino a este sitio? Devuelve lo mínimo para que el guarda confirme "es el mismo":
-- nombre, unidad, tipo de visita, tipo de documento y sus últimos 4 dígitos, y cuántas veces vino.
create or replace function public.recognize_plate(p_site_id uuid, p_plate text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_plate text := nullif(upper(regexp_replace(coalesce(p_plate, ''), '[^A-Za-z0-9]', '', 'g')), '');
  v_e public.access_entries%rowtype;
  v_n integer;
begin
  if private.user_role() is distinct from 'guard' or not exists (
       select 1 from public.guard_sites gs where gs.site_id = p_site_id and gs.guard_id = v_uid and gs.active) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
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
revoke all on function public.recognize_plate(uuid, text) from public, anon;
grant execute on function public.recognize_plate(uuid, text) to authenticated;

CREATE OR REPLACE FUNCTION public.register_entry(p_id uuid, p_site_id uuid, p_post_id uuid, p_data jsonb, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_device_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_old public.access_entries%rowtype;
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
begin
  if p_id is null or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  select * into v_old from public.access_entries where id = p_id;
  if found then
    if v_old.entered_by is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;                          -- ya había llegado: no se duplica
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

  -- Visita repetida: el guarda confirmó "es el mismo de la última vez". Se copian nombre y documento
  -- del ingreso anterior en el servidor (el guarda nunca ve el número completo).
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

  -- Unidad (casa/apto/local) y tipo de visita en sitios residenciales
  if private.try_uuid(p_data ->> 'unit_id') is not null then
    select * into v_unit from public.site_units
     where id = private.try_uuid(p_data ->> 'unit_id') and site_id = p_site_id;
  end if;
  v_vtype := nullif(p_data ->> 'visit_type', '');
  if v_vtype is not null and v_vtype not in ('visit', 'supplier', 'delivery') then
    v_vtype := null;
  end if;
  v_dest := coalesce(v_unit.label, left(private.norm_text(p_data ->> 'destination'), 200));

  -- ¿Cumple el documento que exige el sitio para carro o moto?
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
                                     doc_exception_by, doc_exception_reason, unit_id, visit_type, repeat_of)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_kind, v_plate, v_name,
          v_final_kind, left(v_doc, 30),
          v_vc, case when v_vc is null then left(private.norm_text(p_data ->> 'visitor_company_text'), 80) end,
          v_dest, left(private.norm_text(p_data ->> 'notes'), 500),
          private.device_time(p_happened_at), v_uid, p_device_id, private.is_offline(p_happened_at),
          case when v_exc then coalesce(v_exc_by, 'Sin anotar') end,
          case when v_exc then coalesce(v_exc_reason, 'Sin anotar') end,
          v_unit.id, v_vtype, v_prev.id);

  if v_exc then
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
    values (v_site.company_id, p_site_id, p_post_id, v_uid, 'other', p_id, 'orange',
            'Ingreso sin ' || v_need || ' (excepción)',
            left(case v_kind when 'motorcycle' then 'Moto ' else 'Vehículo ' end || coalesce(v_plate, '')
                 || coalesce(' · ' || v_name, '')
                 || ' · entró con ' || case v_final_kind when 'dpi' then 'DPI' when 'license' then 'licencia'
                                                         when 'passport' then 'pasaporte' when 'other' then 'otro documento'
                                                         else 'ningún documento' end
                 || '. Autorizó: ' || coalesce(v_exc_by, 'sin anotar')
                 || '. Motivo: ' || coalesce(v_exc_reason, 'sin anotar') || '.', 500));
  end if;
  return p_id;
end $function$;


CREATE OR REPLACE FUNCTION public.guard_context()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_me public.profiles%rowtype;
begin
  select * into v_me from public.profiles where id = v_uid and active and role = 'guard';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'server_time', now(),
    'guard', jsonb_build_object('id', v_me.id, 'name', v_me.full_name, 'phone', v_me.phone,
                                'avatar_path', v_me.avatar_path),
    'company', (select jsonb_build_object('id', c.id, 'name', c.name, 'code', c.code,
                                          'face_required', c.face_required)
                from public.companies c where c.id = v_me.company_id),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object(
        'site_id', s.id, 'name', s.name, 'address', s.address,
        'lat', s.lat, 'lng', s.lng, 'radius_m', s.radius_m,
        'visitor_control', s.visitor_control, 'rounds_required', s.rounds_required,
        'vehicle_doc_rule', s.vehicle_doc_rule,
        'site_mode', s.site_mode,
        'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'label', u.label) order by u.sort_order), '[]'::jsonb)
                  from public.site_units u where u.site_id = s.id and u.active),
        'my_post_id', gs.post_id,
        'posts', (select coalesce(jsonb_agg(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'orders', p.orders, 'orders_updated_at', p.orders_updated_at,
                     'cover_from', p.cover_from, 'cover_to', p.cover_to, 'shift_hours', p.shift_hours,
                     'last', (select jsonb_build_object('kind', h.kind, 'actor_id', h.actor_id,
                                                        'actor_name', a.full_name, 'at', h.created_at)
                              from public.post_handovers h
                              left join public.profiles a on a.id = h.actor_id
                              where h.post_id = p.id
                              order by h.created_at desc, h.id desc limit 1))
                   order by p.sort_order), '[]'::jsonb)
                  from public.site_posts p where p.site_id = s.id and p.active),
        'supervisors', (select coalesce(jsonb_agg(jsonb_build_object(
                           'id', sp.id, 'name', sp.full_name, 'phone', sp.phone, 'avatar_path', sp.avatar_path)
                         order by sp.full_name), '[]'::jsonb)
                        from public.supervisor_sites ss
                        join public.profiles sp on sp.id = ss.supervisor_id and sp.active and sp.role = 'supervisor'
                        where ss.site_id = s.id))
        order by s.name)
      from public.guard_sites gs
      join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = v_uid and gs.active), '[]'::jsonb),
    'shifts', coalesce((
      select jsonb_agg(jsonb_build_object('id', sh.id, 'site_id', sh.site_id, 'post_id', sh.post_id,
                                          'starts_at', sh.starts_at, 'ends_at', sh.ends_at)
                       order by sh.starts_at)
      from public.shifts sh
      where sh.guard_id = v_uid and not sh.cancelled
        and sh.ends_at > now() - interval '12 hours' and sh.starts_at < now() + interval '36 hours'), '[]'::jsonb),
    'docs', coalesce((
      select jsonb_agg(jsonb_build_object('name', d.type_name, 'expires_on', d.expires_on,
                                          'status', d.status, 'days_left', d.days_left))
      from public.document_alerts(v_me.company_id, 30) d
      where d.owner_id = v_uid), '[]'::jsonb)
  );
end $function$;
