-- Excepción al documento exigido por el sitio (p. ej. "solo licencia" y la visita trae cédula):
-- el guarda la deja pasar anotando quién autorizó y por qué, y se crea una alerta naranja.
-- Nunca se rechaza el ingreso (puede venir de la cola sin señal).
alter table public.access_entries
  add column if not exists doc_exception_by text,
  add column if not exists doc_exception_reason text;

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
                                     doc_exception_by, doc_exception_reason)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_kind, v_plate, v_name,
          v_final_kind, left(v_doc, 30),
          v_vc, case when v_vc is null then left(private.norm_text(p_data ->> 'visitor_company_text'), 80) end,
          left(private.norm_text(p_data ->> 'destination'), 200), left(private.norm_text(p_data ->> 'notes'), 500),
          private.device_time(p_happened_at), v_uid, p_device_id, private.is_offline(p_happened_at),
          case when v_exc then coalesce(v_exc_by, 'Sin anotar') end,
          case when v_exc then coalesce(v_exc_reason, 'Sin anotar') end);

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
