-- Atender un pánico cuenta como primera respuesta (docs/disenos/la-primera-respuesta-de-un-panico.md; regla base 24).
-- Causa: la primera respuesta se adivinaba por quién firma cada renglón del caso, y el de un pánico atendido lo firma el sistema.

-- ───────────────────────── 1. La dueña ─────────────────────────
-- Quién respondió primero. Vale la respuesta más temprana, sin importar en qué orden se sepan; nunca la de quien pidió ese auxilio.
create function private.alert_answered(p_alert uuid, p_who uuid, p_name text, p_role text, p_at timestamptz) returns void
language sql security definer set search_path = '' as $$
  update public.alerts a
     set first_response_at = p_at, first_response_by = p_who, first_response_name = p_name, first_response_role = p_role
   where a.id = p_alert and (a.first_response_at is null or a.first_response_at > p_at)
     and not private.panic_sent_by(p_alert, p_who)
$$;
revoke all on function private.alert_answered(uuid, uuid, text, text, timestamptz) from public, anon, authenticated;

-- ───────────────────────── 2. Quienes le avisan ─────────────────────────
-- barrera: quita líneas de private.alert_first_response: qué respuesta vale y quién no cuenta lo decide private.alert_answered.
create or replace function private.alert_first_response() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.author_role in ('supervisor', 'admin', 'monitor', 'staff') then
    perform private.alert_answered(new.alert_id, new.author_id, new.author_name, new.author_role, new.created_at);
  end if;
  return null;
end $$;

create or replace function public.attend_panic(p_id uuid)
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
  -- Atender es responder: quién, con qué papel y a qué hora. El renglón de abajo sigue a nombre del sistema, para no dejarle un mensaje sin leer al guarda.
  perform private.alert_answered(a.id, v_uid, v_name, public.alert_view_role(a), now())
     from public.alerts a where a.source = 'panic' and a.source_id = p_id;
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

-- ───────────────────────── 3. Los pánicos de antes ─────────────────────────
-- Quién atendió y cuándo consta en la bitácora; qué respuesta vale lo decide la dueña. El papel es el de la cuenta, que no cambia nunca,
-- también si esa persona ya no está activa. Todo pánico tiene su número desde que nace: completarlo no da ninguno.
select private.alert_answered(a.id, p.id, p.full_name,
         case p.role::text when 'supervisor' then 'supervisor' when 'monitoreo' then 'monitor' else 'admin' end, l.at)
  from public.audit_log l
  join public.alerts a on a.source = 'panic' and a.source_id::text = l.detail
  join public.profiles p on p.id = l.actor and p.role::text in ('supervisor', 'monitoreo', 'company_admin', 'super_admin')
 where l.action = 'panic_attended'
 order by l.at;
