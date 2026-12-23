-- Tres fallas vistas en pantalla el 22 dic (PR 199 a 206). Diagnóstico: fallas-pantalla-pr199-206.
--
-- 1) Quien pide auxilio no es su propia ayuda (toca vida).
--    Causa: attend_panic y panic_arrive solo miraban el rol. El supervisor que aprieta SOS en un sitio suyo es, para esas
--    funciones, "un supervisor del sitio": podía tocar VOY EN CAMINO sobre su propio pánico, quedaba atendido por él mismo y
--    la alarma dejaba de repetirse a los demás hasta vencer la hora de llegada.
--    Corrección: la regla vive en la tabla. Ninguna fila de panic_events puede tener como quien atiende o como quien llegó
--    a la misma persona que lo envió. Las dos funciones preguntan lo mismo antes, para decirlo con palabras.
--
-- 2) "Me voy" y "Puesto sin guarda" sonaban entre 5 y 10 min.
--    Causa: la regla dice 5 min y está bien; quien la revisa, relief-tick, corría una vez cada 5 min.
--    Corrección: relief-tick corre cada 54 s (los relojes de 55 a 59 s ya están tomados). No cambia lo que hace.
--    Misma causa en start-tick ("El guarda no ha iniciado su turno" al vencer la tolerancia, y la roja de los 30 min):
--    corría cada 5 min y el aviso salía hasta 5 min tarde. Pasa a cada 53 s. Tampoco cambia lo que hace.

-- ───────────────────────── 1. Pánico propio ─────────────────────────
-- "¿Esta persona es quien envió el pánico?" La DUEÑA de la regla es la restricción de la tabla (abajo): nadie figura como
-- la ayuda de su propio pánico, lo escriba quien lo escriba. Esta función es la misma pregunta para las dos funciones que
-- ponen a alguien como ayuda, que así contestan con palabras antes de tocar nada. A quién le SUENA ya lo decide
-- private.panic_audience, que tampoco cuenta a quien lo envió.
create or replace function private.panic_is_own(p_sender uuid, p_user uuid) returns boolean
language sql immutable set search_path to '' as $$
  select p_sender is not null and p_user is not null and p_sender = p_user
$$;
revoke all on function private.panic_is_own(uuid, uuid) from public, anon, authenticated;

-- Datos de antes: un pánico que su propio autor "atendió" vuelve a quedar sin atender (si sigue abierto, vuelve a sonar
-- a quien toca) y queda anotado. En la base real no hay ninguno (revisado el 23 dic, solo lectura).
with fixed as (
  update public.panic_events e
     set attended_by = null, attended_name = null, attended_at = null, help_eta = null,
         help_arrived_at = case when private.panic_is_own(e.sender_id, e.help_arrived_by) then null else e.help_arrived_at end,
         help_arrived_by = case when private.panic_is_own(e.sender_id, e.help_arrived_by) then null else e.help_arrived_by end,
         help_arrived_name = case when private.panic_is_own(e.sender_id, e.help_arrived_by) then null else e.help_arrived_name end
   where private.panic_is_own(e.sender_id, e.attended_by)
  returning e.id, e.company_id, e.sender_id, e.closed_at),
logged as (
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  select f.company_id, null, 'panic_self_attend_undone', f.sender_id, f.id::text from fixed f),
reopened as (
  -- Si sigue abierto, su alerta vuelve a "nadie lo atiende" (roja): la repetición del pánico lo hace sonar otra vez.
  update public.alerts a
     set severity = 'red', attend_state = 'tarde', attend_by = null, attend_name = null, attend_eta = null
    from fixed f
   where f.closed_at is null and a.source = 'panic' and a.source_id = f.id and a.resolved_at is null and a.case_state <> 'closed'
  returning a.company_id, a.id, a.site_id)
insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
select r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
       'El pánico vuelve a sonar: lo había marcado como atendido la misma persona que lo envió.'
  from reopened r;

with fixed as (
  update public.panic_events e
     set help_arrived_at = null, help_arrived_by = null, help_arrived_name = null
   where private.panic_is_own(e.sender_id, e.help_arrived_by)
  returning e.id, e.company_id, e.sender_id)
insert into public.audit_log (company_id, actor, action, target_user, detail)
select f.company_id, null, 'panic_self_arrive_undone', f.sender_id, f.id::text from fixed f;

alter table public.panic_events drop constraint if exists panic_events_help_is_someone_else;
-- La restricción se escribe con las columnas, sin llamar a la función: así vale para cualquier rol que escriba la tabla
-- (los relojes, el rol de servicio) sin depender de permisos sobre el esquema private. Si algún día no coincidieran,
-- manda la tabla.
alter table public.panic_events add constraint panic_events_help_is_someone_else
  check (attended_by is distinct from sender_id and help_arrived_by is distinct from sender_id);

-- Las dos funciones que ponen a alguien como ayuda: igual que antes, más la pregunta por el pánico propio.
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
  -- La alerta del pánico pasa a "en camino" (o "a distancia", sin hora de llegada, si la atiende monitoreo) y SIGUE
  -- ROJA (abierta hasta que alguien la cierre).
  update public.alerts a
     set severity = 'red', attend_state = case when v_goes then 'en_camino' else 'a_distancia' end, attend_by = v_uid, attend_name = v_name,
         attend_eta = case when v_goes then v_eta end, attend_since = now(), attend_arrived_at = null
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

CREATE OR REPLACE FUNCTION public.panic_arrive(p_id uuid, p_lat double precision, p_lng double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  e public.panic_events%rowtype;
  s public.sites%rowtype;
  v_name text;
  v_dist real;
  v_radius int;
  v_hm text;
  v_rows int;
begin
  select * into e from public.panic_events where id = p_id for update;
  v_hm := private.hora(e.company_id, now());
  -- Marca llegada quien va físicamente (supervisor del sitio o administrador); monitoreo atiende a distancia.
  if not found or not coalesce(
       (private.user_role() = 'company_admin' and private.user_company() = e.company_id)
       or (private.user_role() = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                                          where ss.site_id = e.site_id and ss.supervisor_id = v_uid)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Quien pidió auxilio no es su propia ayuda (la regla vive en la tabla; aquí se dice con palabras).
  if private.panic_is_own(e.sender_id, v_uid) then
    raise exception 'Este pánico lo envió usted: la llegada la marca quien va a ayudarle.' using errcode = '42501';
  end if;
  if e.closed_at is not null then
    return jsonb_build_object('ok', false, 'closed', true, 'message', 'Este pánico ya se cerró.');
  end if;
  if e.attended_at is null and e.help_arrived_at is null then
    raise exception 'Primero toque "Atendiendo" para decir que va en camino.' using errcode = '22023';
  end if;
  if e.help_arrived_at is not null then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  select * into s from public.sites where id = e.site_id;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(s.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, s.lat, s.lng);
  if v_dist is null or v_dist > v_radius then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
           case when v_dist is null then coalesce(v_name, 'Quien atiende') || ' intentó marcar llegada sin GPS: no se aceptó.'
                else coalesce(v_name, 'Quien atiende') || ' intentó marcar llegada a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.' end
      from public.alerts a where a.source = 'panic' and a.source_id = p_id;
    return jsonb_build_object('ok', false,
      'message', case when v_dist is null
        then 'No se pudo leer su ubicación. Active el GPS e intente de nuevo.'
        else 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.' end);
  end if;
  update public.panic_events
     set help_arrived_at = now(), help_arrived_by = v_uid, help_arrived_name = v_name
   where id = p_id;
  -- La ayuda ya está con el guarda: deja de ser "actuar ya" y queda "revisar hoy" hasta cerrar con el resultado.
  update public.alerts a
     set severity = 'orange', attend_state = 'en_sitio', attend_arrived_at = now(), attend_eta = null
   where a.source = 'panic' and a.source_id = p_id and a.resolved_at is null and a.case_state <> 'closed';
  get diagnostics v_rows = row_count;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
         'La ayuda llegó: ' || coalesce(v_name, 'quien atendía') || ' marcó llegada a las ' || v_hm
         || ' (GPS a ' || round(v_dist) || ' m del punto). El caso queda abierto hasta que se cierre con su resultado.'
    from public.alerts a where a.source = 'panic' and a.source_id = p_id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), e.company_id, e.site_id, e.post_id, v_uid, v_name, null, 'panico',
          'La ayuda llegó al sitio: ' || coalesce(v_name, '?') || ' a las ' || v_hm, now());
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_help_arrived', e.sender_id, p_id::text);
  begin
    perform private.push_enqueue(e.sender_id, e.company_id, 'alert_response',
      '✅ La ayuda llegó', coalesce(v_name, 'Alguien') || ' ya está en el sitio.',
      'panic_arrive:' || p_id::text, jsonb_build_object('site_id', e.site_id), interval '2 hours');
  exception when others then
    raise warning 'panic_arrive push: %', sqlerrm;
  end;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $function$;

-- ───────────────────────── 1b. Quien envió el pánico no cierra su caso (Isaac, 2026-12-22) ─────────────────────────
-- Un pánico lo da por terminado OTRA persona: quien pidió auxilio puede estar obligado a decir "ya pasó". Comprobado antes
-- de este cambio: el supervisor que apretó SOS podía cerrar su propio caso con "Cerrar el caso con resultado".
-- "¿Este aviso es el pánico que envió quien pregunta?": una sola función. La usan el disparador que cuida el caso (abajo)
-- y la pantalla del caso (public.alert_own_panic), que así esconde el botón con la misma regla con que la base lo rechaza.
create or replace function private.panic_own_alert(a public.alerts) returns boolean
language sql stable security definer set search_path to '' as $$
  select a.source = 'panic' and exists (
    select 1 from public.panic_events e where e.id = a.source_id and private.panic_is_own(e.sender_id, (select auth.uid())))
$$;
revoke all on function private.panic_own_alert(public.alerts) from public, anon, authenticated;

create or replace function public.alert_own_panic(a public.alerts) returns boolean
language sql stable security definer set search_path to '' as $$
  select private.panic_own_alert(a)
$$;
revoke all on function public.alert_own_panic(public.alerts) from public, anon;
grant execute on function public.alert_own_panic(public.alerts) to authenticated;

-- Quien la hace cumplir: un disparador en el aviso, antes de guardar. Vale por cualquier camino (case_close, case_reopen,
-- case_change o una escritura directa), sin repetir la pregunta en cada función. Quien envió el pánico no cierra su caso,
-- no lo resuelve, no lo reabre y no le cambia el resultado. Sí puede pasarlo al administrador y escribir en él.
-- Los relojes y el sistema (sin usuario) pasan: private.panic_own_alert pregunta por quien está haciendo el cambio.
create or replace function private.panic_own_case_guard() returns trigger
language plpgsql security definer set search_path to '' as $function$
begin
  if not private.panic_own_alert(new) then return new; end if;
  if (new.case_state = 'closed' and old.case_state <> 'closed')
     or (new.resolved_at is not null and old.resolved_at is null)
     or (new.reviewed_at is not null and old.reviewed_at is null) then
    raise exception 'Este pánico lo envió usted: el caso lo cierra otra persona.' using errcode = '42501';
  end if;
  if (old.case_state = 'closed' and new.case_state <> 'closed')
     or new.case_outcome is distinct from old.case_outcome then
    raise exception 'Este pánico lo envió usted: el caso lo decide otra persona.' using errcode = '42501';
  end if;
  return new;
end $function$;
revoke all on function private.panic_own_case_guard() from public, anon, authenticated;

drop trigger if exists trg_panic_own_case on public.alerts;
create trigger trg_panic_own_case
  before update of case_state, case_outcome, resolved_at, reviewed_at on public.alerts
  for each row when (new.source = 'panic')
  execute function private.panic_own_case_guard();

-- ───────────────────────── 2. Relojes que vigilan un plazo en minutos: revisar cada minuto ─────────────────────────
-- Solo cambia cada cuánto corren cuatro relojes; ninguno cambia lo que hace. Un reloj de cada 5 min hace que un plazo de
-- N minutos se cumpla entre N y N+5:
--   relief-tick (antes '4-59/5 * * * *'): "Puesto sin guarda" a los 5 min (contrato de turnos R15 y R17).
--   start-tick  (antes '*/5 * * * *'):    "El guarda no ha iniciado su turno" al vencer la tolerancia (alertas v2 §2).
--   photo-tick  (antes '3-58/5 * * * *'): "Solicitud de foto no atendida" al vencer el plazo; el contrato de alertas v2 lo
--                                         pide con estas palabras: "El reloj de fotos pasa a revisar cada minuto (hoy cada 5)".
--   patrol-tick (antes '2-57/5 * * * *'): "Ronda no hecha" al vencer el plazo + 5 min de margen (contrato de rondas).
-- Medido en la base real el 23 dic, 576 corridas de cada uno en 2 días (promedio / la más larga): relief-tick 0,09 s / 1,73 s;
-- start-tick 0,03 s / 0,49 s; photo-tick 0,05 s / 0,89 s; patrol-tick 0,06 s / 0,93 s.
-- 51 a 54 s: no coinciden entre sí ni con los relojes de 30, 55, 56, 57, 58 y 59 s. Las cuatro funciones son seguras de
-- repetir: sus avisos se insertan con "on conflict do nothing", y programar la siguiente ronda o foto no hace nada si ya
-- hay una pendiente. overstay-tick (visitantes) sigue cada 5 min: ningún contrato le fija plazo.
do $mig$
declare
  r record;
begin
  for r in select * from (values ('relief-tick', '54 seconds', 'select private.relief_tick()'),
                                 ('start-tick',  '53 seconds', 'select private.start_tick()'),
                                 ('photo-tick',  '52 seconds', 'select private.photo_tick()'),
                                 ('patrol-tick', '51 seconds', 'select private.patrol_tick()')) v(name, every, cmd)
  loop
    if exists (select 1 from cron.job where jobname = r.name) then
      perform cron.unschedule(r.name);
    end if;
    perform cron.schedule(r.name, r.every, r.cmd);
  end loop;
end $mig$;
