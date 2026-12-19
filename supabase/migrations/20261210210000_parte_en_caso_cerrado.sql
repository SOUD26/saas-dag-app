-- 1) El parte del guarda sobre un pánico ya cerrado se agrega a su expediente y no abre una alerta nueva
--    (salvo heridos o armas).
-- 2) La alerta de inicio de turno dice por qué: "Inicio de turno · fuera del perímetro (6500 m)".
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
  v_case_row public.alerts%rowtype;  -- el caso del pánico al que pertenece este parte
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
  if v_panic is not null then
    select * into v_case_row from public.alerts where source = 'panic' and source_id = v_panic;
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
  -- El parte queda en el expediente del pánico. Si ese caso ya se cerró, no vuelve a salir "por atender",
  -- salvo que traiga heridos o armas: eso es información nueva y grave.
  if v_case_row.id is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (v_case_row.company_id, v_case_row.id, p_site_id, v_uid,
            (select full_name from public.profiles where id = v_uid), 'guard', 'timeline', left(v_body, 600));
    if not v_red and (v_case_row.case_state = 'closed' or v_case_row.resolved_at is not null
                      or v_case_row.reviewed_at is not null) then
      return p_id;
    end if;
  end if;  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, p_site_id, v_post, v_uid, 'other', p_id,
          case when v_red then 'red' else 'orange' end,
          case when v_red then 'Parte del incidente: heridos o armas' else 'Parte del incidente' end,
          left(v_body, 500))
  on conflict (source, source_id) do nothing;
  return p_id;
end $$;

create or replace function private.verification_alert() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_radius int;
begin
  if not new.flagged then
    return null;
  end if;
  select s.radius_m into v_radius from public.sites s where s.id = new.site_id;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail,
                             created_at, reviewed_by, reviewed_at, review_outcome)
  values (new.company_id, new.site_id, new.guard_id, 'verification', new.id,
          private.verification_severity(new.method, new.flag_reason, new.distance_m, v_radius),
          case new.kind when 'shift_start' then 'Inicio de turno' else 'Re-verificación' end
            || coalesce(' · ' || left(new.flag_reason, 80), ''),
          new.flag_reason, new.created_at, new.reviewed_by, new.reviewed_at, new.review_outcome);
  return null;
end $$;