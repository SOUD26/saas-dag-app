-- El caso dice a cuántos se les confirmó el SMS de respaldo del pánico (2026-12-22, prueba real en el Redmi).
-- Causa: los SMS salen del teléfono y el servidor no se enteraba; el teléfono contaba "a 1 persona" cuando salieron 3,
-- y quien atiende no tenía cómo saber a quién podía faltarle el aviso.
-- El teléfono manda su cuenta (confirmados / a cuántos se mandó) cuando el pánico ya está en el servidor y cada vez que
-- cambia. Los que faltan por confirmar pueden haberles llegado: la red no siempre avisa.
--   1. private.panic_sms_note: UNA regla para anotar la cuenta (solo quien presionó; los confirmados nunca bajan).
--   2. public.panic_lane_sms: la puerta del carril del teléfono (guarda, con la llave).
--   3. public.panic_sms_report: la puerta con sesión (supervisor, administración o guarda sin llave).
-- Orden de publicación: solo migración. Un APK anterior no manda la cuenta y el caso no dice nada de los SMS. Un APK nuevo
-- con la base anterior recibe "no existe" y lo reintenta sin frenar nada: ni el pánico ni el SMS dependen de esto.

alter table public.panic_events add column if not exists sms_total int;
alter table public.panic_events add column if not exists sms_confirmed int;
alter table public.panic_events add column if not exists sms_at timestamptz;
do $$ begin
  alter table public.panic_events add constraint panic_events_sms_check
    check (sms_total is null or (sms_total between 1 and 500 and sms_confirmed between 0 and sms_total));
exception when duplicate_object then null; end $$;
comment on column public.panic_events.sms_total is
  'A cuántos números mandó el teléfono el SMS de respaldo. null = no mandó SMS o no lo ha dicho (APK anterior).';
comment on column public.panic_events.sms_confirmed is
  'A cuántos de sms_total les confirmó la red que el SMS salió. El resto está sin confirmar: puede haberles llegado.';
comment on column public.panic_events.sms_at is 'Hora del teléfono del primer SMS confirmado.';

create or replace function private.panic_sms_note(p_id uuid, p_sender uuid, p_confirmed int, p_total int, p_at timestamptz)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_total is null or p_confirmed is null or p_total not between 1 and 500 or p_confirmed not between 0 and p_total then
    raise exception 'parámetros inválidos' using errcode = '22023';
  end if;
  if not exists (select 1 from public.panic_events e where e.id = p_id and e.sender_id = p_sender) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Dos respuestas pueden llegar cruzadas: la cuenta de confirmados nunca baja. Sin cambio no se escribe (no refresca
  -- las pantallas de todos por nada).
  update public.panic_events e
     set sms_total = greatest(e.sms_total, p_total),
         sms_confirmed = greatest(e.sms_confirmed, p_confirmed),
         sms_at = coalesce(e.sms_at, case when p_confirmed > 0 then private.device_time(p_at) end)
   where e.id = p_id
     and (e.sms_total is null or e.sms_total < p_total or e.sms_confirmed < p_confirmed);
end $$;
revoke all on function private.panic_sms_note(uuid, uuid, int, int, timestamptz) from public, anon, authenticated;

create or replace function public.panic_lane_sms(p_ticket text, p_id uuid, p_confirmed int, p_total int, p_at timestamptz default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_guard uuid;
begin
  -- La misma llave que deja preguntar cómo va el pánico (panic_lane_state): vigente, y solo para el suyo.
  select t.guard_id into v_guard from private.panic_tickets t
   where t.token_hash = encode(extensions.digest(coalesce(p_ticket, ''), 'sha256'), 'hex') and t.issued_at > now() - interval '30 days';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform private.panic_sms_note(p_id, v_guard, p_confirmed, p_total, p_at);
end $$;
revoke all on function public.panic_lane_sms(text, uuid, int, int, timestamptz) from public;
grant execute on function public.panic_lane_sms(text, uuid, int, int, timestamptz) to anon, authenticated;

create or replace function public.panic_sms_report(p_id uuid, p_confirmed int, p_total int, p_at timestamptz default null)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if private.user_role() is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform private.panic_sms_note(p_id, (select auth.uid()), p_confirmed, p_total, p_at);
end $$;
revoke all on function public.panic_sms_report(uuid, int, int, timestamptz) from public, anon;
grant execute on function public.panic_sms_report(uuid, int, int, timestamptz) to authenticated;

-- ---------- Quien atiende desde monitoreo NO va hacia el guarda (M8 de la revisión del PR 188) ----------
-- Causa: attend_panic le escribía a todos "X va hacia usted · llega a las HH:MM", también cuando quien atiende es
-- monitoreo, que toca "ATENDIENDO" y no se mueve de su puesto. La pantalla ya lo distinguía (panic_events.attended_role);
-- el aviso al teléfono y la nota del caso, no. Solo cambian esos dos textos: el reloj de la llegada sigue igual (si nadie
-- marca "Llegué al sitio", el pánico vuelve a sonar, lo atienda quien lo atienda).
CREATE OR REPLACE FUNCTION public.attend_panic(p_id uuid, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  e public.panic_events%rowtype;
  v_name text;
  v_eta timestamptz;
  v_hm text;
  v_goes boolean;
begin
  select * into e from public.panic_events where id = p_id for update;
  if not found or not coalesce(
       (v_role = 'company_admin' and private.user_company() = e.company_id)
       or (v_role = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                             where ss.site_id = e.site_id and ss.supervisor_id = v_uid))
       or private.monitor_company() = e.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Ya cerrado: no se atiende, no se avisa a nadie (ni al guarda) y no se toca el caso.
  if e.closed_at is not null then
    return false;
  end if;
  if e.attended_at is not null then
    return e.attended_by = v_uid;
  end if;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + interval '30 minutes') then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos 30 minutos.' using errcode = '22023';
  end if;
  v_eta := coalesce(p_eta, now() + interval '10 minutes');
  -- Va al sitio quien toca "VOY EN CAMINO" (supervisor y administración); monitoreo toca "ATENDIENDO". Es el mismo
  -- criterio de la pantalla (PanicHelpStatus.onTheWay).
  v_goes := v_role in ('supervisor', 'company_admin');
  v_hm := private.hora(e.company_id, v_eta);
  select full_name into v_name from public.profiles where id = v_uid;
  update public.panic_events
     set attended_by = v_uid, attended_name = v_name, attended_at = now(), help_eta = v_eta,
         help_arrived_at = null, help_arrived_by = null, help_arrived_name = null
   where id = p_id;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_attended', e.sender_id, p_id::text);
  -- La alerta del pánico pasa a "en camino" y SIGUE ROJA (abierta hasta que alguien la cierre).
  update public.alerts a
     set severity = 'red', attend_state = 'en_camino', attend_by = v_uid, attend_name = v_name,
         attend_eta = v_eta, attend_since = now(), attend_arrived_at = null
   where a.source = 'panic' and a.source_id = p_id and a.resolved_at is null and a.case_state <> 'closed';
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
         case when v_goes then 'Ayuda en camino: ' || coalesce(v_name, 'alguien') || ' llega a las ' || v_hm || '. Si nadie marca "Llegué al sitio" a esa hora'
              else 'Monitoreo lo atiende a distancia: ' || coalesce(v_name, 'alguien') || '. Si nadie marca "Llegué al sitio" antes de las ' || v_hm end
         || ', el pánico vuelve a sonar.'
    from public.alerts a where a.source = 'panic' and a.source_id = p_id;
  begin
    perform private.push_enqueue(e.sender_id, e.company_id, 'alert_response',
      case when v_goes then '🚨 Ayuda en camino' else '🚨 Ya lo atienden' end,
      coalesce(v_name, 'Alguien')
        || case when v_goes then ' va hacia usted · llega a las ' || v_hm || '. Mantenga la calma y su ubicación.'
                else ' atiende su pánico a distancia, desde monitoreo. Póngase a salvo y llame si puede.' end,
      'panic_help:' || p_id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', e.site_id), interval '2 hours');
  exception when others then
    raise warning 'attend_panic push: %', sqlerrm;
  end;
  return true;
end $function$;
