-- Avisos de cierre claros y marcas amarillas que se cierran solas.
-- 1) case_close: el aviso al guarda dice "Se cerró el caso #N", el sitio y quién lo cerró; y no se manda por
--    marcas amarillas (ubicación imprecisa) salvo que sea una falta. Solo cambia el bloque del aviso.
-- 2) "Ubicación imprecisa" es una marca de un solo registro: no se arregla sola, así que a las 24 h se cierra sola
--    (justificada, con nota). No es una falta ni toca el historial del guarda.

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
  v_site text;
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
  -- Solo se avisa al guarda de lo que le importa: faltas y casos rojos o naranjas. Una marca amarilla
  -- (ubicación imprecisa) se cierra sin ruido. El aviso dice qué caso fue, en qué sitio y quién lo cerró.
  if a.guard_id is not null and a.guard_id <> v_uid and (p_outcome = 'fault' or a.severity in ('red', 'orange')) then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        case when p_outcome = 'fault' then 'Se registró una falta en tu historial'
             else 'Se cerró el caso #' || coalesce(a.case_no::text, '') end,
        a.title || coalesce(' · ' || v_site, '') || ' · cerrado por ' || v_who || ' · ' || v_text || ' · ' || v_note,
        'case_closed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_close push: %', sqlerrm;
    end;
  end if;
end $$;
revoke all on function public.case_close(uuid, text, text, text) from public, anon;
grant execute on function public.case_close(uuid, text, text, text) to authenticated;

create or replace function private.location_marks_tick()
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  r record;
  n integer := 0;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id
      from public.alerts a
     where a.source = 'other' and a.title = 'Ubicación imprecisa' and a.severity = 'yellow'
       and a.case_state = 'open' and a.resolved_at is null and a.reviewed_at is null
       and a.created_at < now() - interval '24 hours'
     order by a.created_at
     limit 200
  loop
    update public.alerts
       set case_state = 'closed', case_outcome = 'justified', case_note = 'Cerrada sola: pasaron 24 horas',
           closed_at = now(), closed_name = 'Sistema', closed_role = 'system', review_pending = false,
           resolved_at = now(), resolved_name = 'Sistema', resolved_note = 'Cerrada sola: pasaron 24 horas',
           reviewed_at = now(), review_note = 'Cerrada sola: pasaron 24 horas', review_outcome = 'justified'
     where id = r.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, outcome, note)
    values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_closed', 'Sistema', 'system', 'justified',
            'Cerrada sola: pasaron 24 horas');
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'resolved',
            'Caso cerrado · Cerrada sola: pasaron 24 horas');
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.location_marks_tick() from public, anon, authenticated;

do $mig$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('location-marks') where exists (select 1 from cron.job where jobname = 'location-marks');
    perform cron.schedule('location-marks', '17 * * * *', 'select private.location_marks_tick()');
  end if;
end $mig$;
