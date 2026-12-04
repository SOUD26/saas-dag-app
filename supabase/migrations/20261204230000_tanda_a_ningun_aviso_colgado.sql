-- Tanda A (2026-12-04): "Ningún aviso queda colgado".
-- Generaliza lo que PR 36 hizo para "cubrir": cada respuesta a una alerta pone en marcha un SEGUNDO RELOJ y solo una
-- acción comprobada la mueve de paso.
--   rojo/naranja -> amarillo (alguien la tomó) -> "En sitio" (GPS dentro del radio) -> verde (se resuelve) -> caso al admin
--   Si el reloj vence sin avanzar, la MISMA alerta vuelve a rojo y sube al administrador y a monitoreo (no se abre otra).
--  * "Voy en camino" (con hora estimada) -> en_camino: debe marcar "Llegué al sitio" antes de la hora.
--  * "Entendido" / "Lo llamo" / "Envío apoyo" -> tomada: debe resolverse dentro del tiempo de escalada de la empresa.
--  * "Llegué al sitio" (alert_arrive): GPS dentro de sites.radius_m; fuera o sin GPS se rechaza y queda anotado.
--  * Pánico: "Atendiendo" ahora es "Ayuda en camino" con hora (10 min por defecto). Si nadie marca "Llegué al sitio" a
--    esa hora, el pánico vuelve a sonar a todos (supervisores, monitoreo y administradores). El guarda recibe aviso
--    de "Ayuda en camino" y "Ayuda llegó".
-- Las alertas ligadas a "cubrir" (alerts.cover_event) siguen con su propio reloj de PR 36: no se duplican.
-- El cierre de "No ha salido a su hora" al marcar la salida ya existía (entry_exit_close_alerts, 20261203020000).

alter table public.alerts
  add column if not exists attend_state text check (attend_state in ('en_camino', 'tomada', 'en_sitio', 'tarde')),
  add column if not exists attend_by uuid,
  add column if not exists attend_name text,
  add column if not exists attend_eta timestamptz,        -- fecha límite del reloj actual
  add column if not exists attend_since timestamptz,
  add column if not exists attend_arrived_at timestamptz,
  add column if not exists attend_orig_sev text;
create index if not exists alerts_attend_idx on public.alerts (attend_eta) where attend_state in ('en_camino', 'tomada', 'en_sitio');

alter table public.panic_events
  add column if not exists help_eta timestamptz,
  add column if not exists help_arrived_at timestamptz,
  add column if not exists help_arrived_by uuid,
  add column if not exists help_arrived_name text,
  add column if not exists reopen_count int not null default 0;

-- ¿A esta alerta le aplica el segundo reloj?
create or replace function private.attend_applies(a public.alerts) returns boolean
language sql immutable set search_path = ''
as $$
  select a.site_id is not null and a.source <> 'panic' and a.cover_event is null
     and a.resolved_at is null and a.case_state <> 'closed'
     and a.title not like 'Supervisor sin actividad%' and a.title not like 'Sin monitoreo%'
     and a.title not like 'Sitio sin números%' and a.title <> 'Dijo que cubría y no ha llegado'
$$;
revoke all on function private.attend_applies(public.alerts) from public, anon, authenticated;

-- ¿Se resuelve yendo al lugar? (las demás se resuelven con una acción: foto, documento, etc.)
create or replace function private.attend_needs_presence(a public.alerts) returns boolean
language sql immutable set search_path = ''
as $$
  select a.source in ('late_start', 'relief', 'other', 'round', 'verification', 'handover', 'overstay', 'curfew')
$$;
revoke all on function private.attend_needs_presence(public.alerts) from public, anon, authenticated;

-- ---------- Responder (con hora estimada y segundo reloj) ----------
drop function if exists public.alert_respond(uuid, text, text);
create or replace function public.alert_respond(p_alert_id uuid, p_kind text, p_note text default null, p_eta timestamptz default null)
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
  v_label text;
  v_cover int;
  v_esc int;
  v_mins int;
  v_state text;
  v_deadline timestamptz;
  v_hm text;
  v_text text;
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
       or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.response_kind = p_kind and a.response_note is not distinct from v_note and p_kind <> 'on_way' then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, p_kind, coalesce(v_note, v_label));
  -- quien responde ya leyó la conversación
  insert into public.alert_staff_reads (alert_id, user_id, read_at) values (a.id, v_uid, now())
  on conflict (alert_id, user_id) do update set read_at = now();
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · ' || coalesce(v_note, v_label), 2000), now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      v_who || ': ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || md5(coalesce(v_note, '')),
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;

  -- ---- Segundo reloj: la respuesta NO apaga el seguimiento ----
  if p_kind <> 'text' and private.attend_applies(a)
     and (a.severity in ('red', 'orange') or a.attend_state is not null) then
    select c.cover_arrival_minutes, c.alert_escalation_minutes into v_cover, v_esc
      from public.companies c where c.id = a.company_id;
    v_hm := null;
    if p_kind = 'on_way' and p_eta is not null
       and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_cover)) then
      raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_cover using errcode = '22023';
    end if;
    if a.attend_state = 'en_sitio' and p_kind <> 'on_way' then
      -- Ya está en el sitio: un "Entendido" más no cambia nada, el reloj de resolución sigue.
      return;
    end if;
    if p_kind = 'on_way' and v_role <> 'monitor' and private.attend_needs_presence(a) then
      v_state := 'en_camino';
      v_deadline := coalesce(p_eta, now() + make_interval(mins => v_cover));
      v_hm := to_char(v_deadline at time zone private.photo_tz(), 'HH24:MI');
      v_text := coalesce(v_name, 'Alguien') || ' va en camino · llega a las ' || v_hm
                || '. Si no marca "Llegué al sitio" a esa hora, la alerta vuelve a rojo y sube al administrador.';
    else
      v_state := 'tomada';
      v_mins := case when coalesce(a.attend_orig_sev, a.severity) = 'red' then greatest(5, ceil(v_esc / 2.0)::int) else v_esc end;
      v_deadline := now() + make_interval(mins => v_mins);
      v_hm := to_char(v_deadline at time zone private.photo_tz(), 'HH24:MI');
      v_text := coalesce(v_name, 'Alguien') || ' la tomó (' || v_label || '). Debe resolverse antes de las ' || v_hm
                || ' o vuelve a rojo y sube al administrador.';
    end if;
    update public.alerts
       set attend_orig_sev = coalesce(attend_orig_sev, a.severity), severity = 'yellow', attend_state = v_state, attend_by = v_uid, attend_name = v_name,
           attend_eta = v_deadline, attend_since = now(), attend_arrived_at = null
     where id = a.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_text);
  end if;
end $$;
revoke all on function public.alert_respond(uuid, text, text, timestamptz) from public, anon;
grant execute on function public.alert_respond(uuid, text, text, timestamptz) to authenticated;

-- ---------- "Llegué al sitio" en cualquier alerta con sitio ----------
create or replace function public.alert_arrive(p_alert_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  s public.sites%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_dist real;
  v_radius int;
  v_esc int;
  v_deadline timestamptz;
  v_hm text := to_char(now() at time zone private.photo_tz(), 'HH24:MI');
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.site_id is null or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(a.site_id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.resolved_at is not null or a.case_state = 'closed' then
    return jsonb_build_object('ok', false, 'message', 'Esta alerta ya está resuelta.');
  end if;
  if a.cover_event is not null then
    return jsonb_build_object('ok', false, 'message', 'Esta alerta se atiende con "Voy a cubrir": marque llegada desde ahí.');
  end if;
  if a.attend_state = 'en_sitio' and a.attend_by = v_uid then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  select * into s from public.sites where id = a.site_id;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(s.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, s.lat, s.lng);
  if v_dist is null or v_dist > v_radius then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline',
            case when v_dist is null then 'Intentó marcar "Llegué al sitio" sin GPS: no se aceptó.'
                 else 'Intentó marcar "Llegué al sitio" a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.' end);
    return jsonb_build_object('ok', false,
      'message', case when v_dist is null
        then 'No se pudo leer su ubicación. Active el GPS, salga a un lugar abierto e intente de nuevo.'
        else 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.' end);
  end if;
  select alert_escalation_minutes into v_esc from public.companies where id = a.company_id;
  v_deadline := now() + make_interval(mins => greatest(15, v_esc));
  update public.alerts
     set attend_orig_sev = coalesce(attend_orig_sev, a.severity), severity = 'yellow', attend_state = 'en_sitio',
         attend_by = v_uid, attend_name = v_name, attend_since = now(), attend_arrived_at = now(), attend_eta = v_deadline,
         response_kind = coalesce(response_kind, 'on_way'), response_by = coalesce(response_by, v_uid),
         response_name = coalesce(response_name, v_name), response_at = coalesce(response_at, now())
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline',
          coalesce(v_name, 'Alguien') || ' llegó al sitio a las ' || v_hm || ' (GPS a ' || round(v_dist) || ' m del punto). '
          || 'Debe resolver la alerta antes de las ' || to_char(v_deadline at time zone private.photo_tz(), 'HH24:MI') || '.');
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
          left(a.title || ' · Llegó al sitio a las ' || v_hm, 2000), now());
  if a.guard_id is not null and a.guard_id <> v_uid then
    perform private.push_enqueue(a.guard_id, a.company_id, 'alert_response',
      v_who || ': ya llegó al sitio', coalesce(v_name || ' · ', '') || a.title,
      'alert_arrive:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $$;
revoke all on function public.alert_arrive(uuid, double precision, double precision) from public, anon;
grant execute on function public.alert_arrive(uuid, double precision, double precision) to authenticated;

-- ---------- El reloj vence: la MISMA alerta vuelve a rojo y sube al administrador ----------
create or replace function private.attend_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  u uuid;
  v_n int := 0;
  v_site text;
  v_body text;
  v_hm text;
  v_title text;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id, a.title, a.attend_state, a.attend_name, a.attend_eta,
           a.attend_since, a.attend_arrived_at, a.case_state
      from public.alerts a
     where a.attend_state in ('en_camino', 'tomada', 'en_sitio') and a.attend_eta <= now()
       and a.resolved_at is null and a.case_state <> 'closed'
       and a.created_at > now() - interval '48 hours'
     order by a.attend_eta
     limit 100
     for update of a skip locked
  loop
    v_hm := to_char(r.attend_eta at time zone private.photo_tz(), 'HH24:MI');
    v_body := case r.attend_state
      when 'en_camino' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien iba') || ' dijo que llegaba a las ' || v_hm
                            || ' y no marcó "Llegué al sitio". Pasó al administrador y a monitoreo.'
      when 'en_sitio' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien llegó') || ' llegó al sitio y la alerta sigue sin resolverse a las '
                           || v_hm || '. Pasó al administrador y a monitoreo.'
      else 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien la tomó') || ' la tomó y nadie la resolvió antes de las '
           || v_hm || '. Pasó al administrador y a monitoreo.' end;
    update public.alerts
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null,
           case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true
     where id = r.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system', v_body);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated', v_body);
    if r.site_id is not null then
      insert into public.site_log (id, company_id, site_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), r.company_id, r.site_id, 'Sistema', 'Sistema', 'respuesta',
              left(r.title || ' · ' || v_body, 2000), now());
    end if;
    begin
      select s.name into v_site from public.sites s where s.id = r.site_id;
      v_title := '🔴 Vuelve a rojo: ' || left(r.title, 70);
      for u in select p.id from public.profiles p
                where p.company_id = r.company_id and p.active and p.role::text in ('company_admin', 'monitoreo') loop
        perform private.push_enqueue(u, r.company_id, 'alert', v_title,
          coalesce(v_site || ' · ', '') || v_body,
          'attend_late:' || r.id::text || ':' || u::text || ':' || extract(epoch from r.attend_since)::bigint::text,
          jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
      end loop;
    exception when others then
      raise warning 'attend_tick push: %', sqlerrm;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.attend_tick() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('attend-tick') where exists (select 1 from cron.job where jobname = 'attend-tick');
    perform cron.schedule('attend-tick', '* * * * *', 'select private.attend_tick()');
  end if;
end $$;

-- ---------- Pánico: "Ayuda en camino" -> "Llegué al sitio"; si no llega, vuelve a sonar ----------
drop function if exists public.attend_panic(uuid);
create or replace function public.attend_panic(p_id uuid, p_eta timestamptz default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  e public.panic_events%rowtype;
  v_name text;
  v_eta timestamptz;
  v_hm text;
begin
  select * into e from public.panic_events where id = p_id for update;
  if not found or not coalesce(
       (v_role = 'company_admin' and private.user_company() = e.company_id)
       or (v_role = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                             where ss.site_id = e.site_id and ss.supervisor_id = v_uid))
       or private.monitor_company() = e.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if e.attended_at is not null then
    return e.attended_by = v_uid;
  end if;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + interval '30 minutes') then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos 30 minutos.' using errcode = '22023';
  end if;
  v_eta := coalesce(p_eta, now() + interval '10 minutes');
  v_hm := to_char(v_eta at time zone private.photo_tz(), 'HH24:MI');
  select full_name into v_name from public.profiles where id = v_uid;
  update public.panic_events
     set attended_by = v_uid, attended_name = v_name, attended_at = now(), help_eta = v_eta,
         help_arrived_at = null, help_arrived_by = null, help_arrived_name = null
   where id = p_id;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_attended', e.sender_id, p_id::text);
  -- La alerta del pánico pasa a "en camino" (sigue abierta hasta que alguien la cierre).
  update public.alerts a
     set severity = 'yellow', attend_state = 'en_camino', attend_by = v_uid, attend_name = v_name,
         attend_eta = v_eta, attend_since = now(), attend_arrived_at = null
   where a.source = 'panic' and a.source_id = p_id and a.resolved_at is null and a.case_state <> 'closed';
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
         'Ayuda en camino: ' || coalesce(v_name, 'alguien') || ' llega a las ' || v_hm
         || '. Si nadie marca "Llegué al sitio" a esa hora, el pánico vuelve a sonar.'
    from public.alerts a where a.source = 'panic' and a.source_id = p_id;
  begin
    perform private.push_enqueue(e.sender_id, e.company_id, 'alert_response',
      '🚨 Ayuda en camino',
      coalesce(v_name, 'Alguien') || ' va hacia usted · llega a las ' || v_hm || '. Mantenga la calma y su ubicación.',
      'panic_help:' || p_id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', e.site_id), interval '2 hours');
  exception when others then
    raise warning 'attend_panic push: %', sqlerrm;
  end;
  return true;
end $$;
revoke all on function public.attend_panic(uuid, timestamptz) from public, anon;
grant execute on function public.attend_panic(uuid, timestamptz) to authenticated;

create or replace function public.panic_arrive(p_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  e public.panic_events%rowtype;
  s public.sites%rowtype;
  v_name text;
  v_dist real;
  v_radius int;
  v_hm text := to_char(now() at time zone private.photo_tz(), 'HH24:MI');
  v_rows int;
begin
  select * into e from public.panic_events where id = p_id for update;
  -- Marca llegada quien va físicamente (supervisor del sitio o administrador); monitoreo atiende a distancia.
  if not found or not coalesce(
       (private.user_role() = 'company_admin' and private.user_company() = e.company_id)
       or (private.user_role() = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                                          where ss.site_id = e.site_id and ss.supervisor_id = v_uid)), false) then
    raise exception 'no autorizado' using errcode = '42501';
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
  update public.alerts a
     set severity = 'yellow', attend_state = 'en_sitio', attend_arrived_at = now(), attend_eta = null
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
end $$;
revoke all on function public.panic_arrive(uuid, double precision, double precision) from public, anon;
grant execute on function public.panic_arrive(uuid, double precision, double precision) to authenticated;

-- Cada 30 s: pánicos con "ayuda en camino" cuya hora pasó sin llegada vuelven a sonar a todos.
create or replace function private.panic_help_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  e record;
  n int := 0;
  v_hm text;
begin
  for e in
    select pe.id, pe.company_id, pe.site_id, pe.post_id, pe.attended_name, pe.help_eta
      from public.panic_events pe
     where pe.attended_at is not null and pe.help_arrived_at is null and pe.help_eta <= now()
       and pe.created_at > now() - interval '12 hours'
     for update skip locked
  loop
    v_hm := to_char(e.help_eta at time zone private.photo_tz(), 'HH24:MI');
    update public.panic_events
       set attended_by = null, attended_name = null, attended_at = null, help_eta = null,
           escalated_at = null, reopen_count = reopen_count + 1
     where id = e.id;
    update public.alerts a
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null,
           case_state = 'escalated', escalated_at = coalesce(a.escalated_at, now()),
           escalated_name = coalesce(a.escalated_name, 'Sistema'), escalated_auto = coalesce(a.escalated_auto, true)
     where a.source = 'panic' and a.source_id = e.id and a.resolved_at is null and a.case_state <> 'closed';
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'escalated',
           'El pánico vuelve a sonar: ' || coalesce(e.attended_name, 'quien atendía') || ' dijo que llegaba a las '
           || v_hm || ' y nadie marcó "Llegué al sitio".'
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    select a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system',
           'El pánico volvió a sonar: la ayuda no marcó llegada a las ' || v_hm || '.'
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    if e.site_id is not null then
      insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), e.company_id, e.site_id, e.post_id, 'Sistema', 'Sistema', 'panico',
              'El pánico vuelve a sonar: la ayuda no marcó llegada a las ' || v_hm, now());
    end if;
    begin
      perform net.http_post(
        url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
        body := jsonb_build_object('event_id', e.id, 'kind', 'escalate'),
        timeout_milliseconds := 5000);
    exception when others then null;
    end;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.panic_help_tick() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('panic-help') where exists (select 1 from cron.job where jobname = 'panic-help');
    perform cron.schedule('panic-help', '30 seconds', 'select private.panic_help_tick()');
  end if;
end $$;
