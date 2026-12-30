-- En un pánico nadie promete una hora de llegada (falla 82). Diseño: docs/disenos/la-pantalla-del-panico-en-un-solo-lugar.md
-- Causa: public.attend_panic necesita un plazo para que el pánico vuelva a sonar, y ese plazo interno de 10 minutos se guardaba
-- y se decía como si fuera la hora de llegada. El plazo sigue igual, en panic_events.help_eta; lo que se dice es desde qué hora
-- va esa persona. No cambia a quién le suena, cuándo, quién atiende ni quién cierra.

-- ───────────────────────── 1. "Voy en camino" ─────────────────────────
-- Sin p_eta: ninguna app la mandaba y dejaba a quien llama correr el plazo. Se borra y se crea en esta misma migración, que es una sola transacción: quien
-- toca "voy" encuentra la vieja o la nueva, nunca ninguna. Las apps instaladas llaman solo con p_id.
drop function public.attend_panic(uuid, timestamptz);
-- barrera: quita líneas de public.attend_panic: la hora prometida (p_eta) y su límite de 30 minutos, que nadie usaba, y la hora de llegada de sus textos
create function public.attend_panic(p_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  e public.panic_events%rowtype;
  v_name text;
  v_until timestamptz := now() + interval '10 minutes'; -- plazo interno: si nadie marca la llegada, vuelve a sonar. Nadie lo prometió
  v_since text;
  v_goes boolean;
  v_btn text;
begin
  select * into e from public.panic_events where id = p_id for update;
  if not found or private.panic_helper_role(e) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Quien pidió auxilio no es su propia ayuda (la regla vive en la tabla; aquí se dice con palabras).
  if private.panic_is_own(e.sender_id, v_uid) then
    raise exception 'Este pánico lo envió usted: no puede atenderlo. La ayuda ya está avisada; póngase a salvo.' using errcode = '42501';
  end if;
  -- Ya cerrado: no se atiende, no se avisa a nadie (ni al guarda) y no se toca el caso.
  if e.closed_at is not null then
    return false;
  end if;
  if e.attended_at is not null then
    return e.attended_by = v_uid;
  end if;
  -- Va quien toca "VOY EN CAMINO" (supervisor y administración); monitoreo toca "ATENDIENDO". Es el mismo
  -- criterio de la pantalla (PanicHelpStatus.how).
  v_goes := v_role in ('supervisor', 'company_admin');
  v_btn := case when e.site_id is null then '"Llegué"' else '"Llegué al sitio"' end;
  v_since := private.hora(e.company_id, now());
  select full_name into v_name from public.profiles where id = v_uid;
  update public.panic_events
     set attended_by = v_uid, attended_name = v_name, attended_at = now(), help_eta = v_until,
         help_arrived_at = null, help_arrived_by = null, help_arrived_name = null
   where id = p_id;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_attended', e.sender_id, p_id::text);
  -- La alerta del pánico pasa a "en camino" (o "a distancia" si la atiende monitoreo), sin hora de llegada, y SIGUE
  -- ROJA (abierta hasta que alguien la cierre).
  update public.alerts a
     set severity = 'red', attend_state = case when v_goes then 'en_camino' else 'a_distancia' end, attend_by = v_uid, attend_name = v_name,
         attend_eta = null, attend_since = now(), attend_arrived_at = null
   where a.source = 'panic' and a.source_id = p_id and a.resolved_at is null and a.case_state <> 'closed';
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
         case when v_goes then 'Ayuda en camino: ' || coalesce(v_name, 'alguien') || ', desde las ' || v_since || '. Si nadie marca '
              else 'Monitoreo lo atiende a distancia: ' || coalesce(v_name, 'alguien') || '. Si nadie marca ' end
         || v_btn || ' antes de las ' || private.hora(e.company_id, v_until) || ', el pánico vuelve a sonar.'
    from public.alerts a where a.source = 'panic' and a.source_id = p_id;
  -- Las mismas palabras de su pantalla (lib/panic/panic_screens.dart), letra por letra: lo vigila test/pantallas_del_panico_test.dart.
  begin
    perform private.push_enqueue(e.sender_id, e.company_id, 'alert_response',
      case when v_goes then '🚨 Ayuda en camino' else '🚨 Ya lo atienden' end,
      coalesce(v_name, 'Alguien')
        || case when v_goes then ' va hacia usted desde las ' || v_since || '. Mantenga la calma.'
                else ' atiende su pánico a distancia, desde monitoreo. Póngase a salvo y llame si puede.' end,
      'panic_help:' || p_id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', e.site_id), interval '2 hours');
  exception when others then
    raise warning 'attend_panic push: %', sqlerrm;
  end;
  return true;
end $$;
revoke all on function public.attend_panic(uuid) from public, anon;
grant execute on function public.attend_panic(uuid) to authenticated;

-- ───────────────────────── 2. Nadie marcó la llegada ─────────────────────────
-- La de 20261224193700; cambia solo la frase de quien iba en camino.
-- barrera: quita líneas de private.panic_help_tick: "dijo que llegaba a las…", porque nadie lo dijo
CREATE OR REPLACE FUNCTION private.panic_help_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  n int := 0;
  v_hm text;
  v_btn text;
begin
  for e in
    select pe.id, pe.company_id, pe.site_id, pe.post_id, pe.attended_name, pe.attended_role::text as attended_role, pe.help_eta, pe.attended_at,
           private.panic_off_duty(pe) as off_duty
      from public.panic_events pe
     where pe.closed_at is null and pe.attended_at is not null and pe.help_arrived_at is null and pe.help_eta <= now()
       and pe.created_at > now() - interval '12 hours'
     for update skip locked
  loop
    v_hm := private.hora(e.company_id, e.help_eta);
    v_btn := case when e.site_id is null then '"Llegué"' else '"Llegué al sitio"' end;
    update public.panic_events
       set attended_by = null, attended_name = null, attended_at = null, help_eta = null,
           escalated_at = case when e.off_duty then null else now() end, reopened_at = now(), reopen_count = reopen_count + 1
     where id = e.id;
    update public.alerts a
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null
     where a.source = 'panic' and a.source_id = e.id and a.resolved_at is null and a.case_state <> 'closed';
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'escalated',
           'El pánico vuelve a sonar: ' || coalesce(e.attended_name, 'quien atendía')
           || case when e.attended_role = 'monitoreo' then ' lo atendía a distancia y a las ' || v_hm || ' nadie había marcado ' || v_btn || '.'
                   else ' iba en camino desde las ' || private.hora(e.company_id, e.attended_at) || ' y a las ' || v_hm || ' nadie había marcado ' || v_btn || '.' end
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    if not e.off_duty then
      perform private.panic_case_to_admin(e.id, 'El pánico volvió a sonar: nadie marcó llegada antes de las ' || v_hm || '.');
    end if;
    if e.site_id is not null then
      insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), e.company_id, e.site_id, e.post_id, 'Sistema', 'Sistema', 'panico',
              'El pánico vuelve a sonar: nadie marcó llegada antes de las ' || v_hm, now());
    end if;
    begin
      perform private.panic_ring(e.id, 'reopen');
    exception when others then
      perform private.server_error('panic_help_tick', sqlerrm);
    end;
    n := n + 1;
  end loop;
  return n;
end $function$;
revoke all on function private.panic_help_tick() from public, anon, authenticated;
