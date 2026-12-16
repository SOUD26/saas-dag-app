-- PR A de las fallas de las pruebas reales (2026-12-15). Solo cambia reglas; no borra datos.
-- 1) Candado de teléfonos también al RECIBIR el puesto (falla 3/34/11: guarda "en turno" con el inicio rechazado).
-- 2) Respuesta del guarda a un caso ya cerrado: se guarda en el expediente y se avisa; ya no se rechaza (37/41).
-- 3) Un caso cerrado nunca cuenta como "mensaje nuevo" (24).
-- 4) Pánico atendido sigue ROJO hasta "Llegué al sitio"; con la llegada pasa a naranja (12/14).
-- 5) Avisos por sitio: también cuenta los casos abiertos, aunque estén en manos del administrador (29).

-- ───────────────────────── 1) Candado al recibir el puesto ─────────────────────────
-- record_handover gana p_phone_key (por defecto nulo). La app nueva siempre lo manda: si el sitio exige teléfonos
-- registrados y este no está aprobado, la RECEPCIÓN se rechaza igual que el inicio de turno (mismo error que la
-- cola descarta). Sin señal (llega atrasado) no se rechaza, como el inicio. La entrega nunca se bloquea.
-- rotate_post llama a record_handover sin clave: cambiar de puesto estando de turno no se revisa (ya entró).
drop function if exists public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz);
create or replace function public.record_handover(
  p_client_id uuid, p_post_id uuid, p_kind text, p_items jsonb, p_note text default null,
  p_device_id uuid default null, p_shift_id uuid default null, p_orders_seen boolean default false,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null,
  p_phone_key uuid default null)
returns table (r_id uuid, r_result text, r_severity text, r_detail text)
language plpgsql security definer set search_path = '' as $$
declare
  h public.post_handovers%rowtype;
  rec record;
  v_co uuid;
  v_site uuid;
begin
  if p_client_id is not null then
    select * into h from public.post_handovers where client_id = p_client_id;
    if found then
      if h.actor_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select h.id, h.result, h.severity,
        (select a.detail from public.alerts a where a.source = 'handover' and a.source_id = h.id);
      return;
    end if;
  end if;
  if p_kind = 'reception' and p_phone_key is not null and not private.is_offline(p_happened_at) then
    select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
    select sp.site_id into v_site from public.site_posts sp where sp.id = p_post_id;
    if v_site is not null and private.phones_required_for(v_co, v_site)
       and not exists (select 1 from public.company_phones f
                        where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved') then
      raise exception 'teléfono no registrado' using errcode = '22023';
    end if;
  end if;
  select * into rec from public.submit_handover(p_post_id, p_kind, p_items, p_note, p_device_id, p_shift_id,
                                               p_orders_seen, p_lat, p_lng);
  update public.post_handovers
     set client_id = p_client_id, happened_at = private.device_time(p_happened_at), offline = private.is_offline(p_happened_at)
   where id = rec.r_id;
  return query select rec.r_id, rec.r_result, rec.r_severity, rec.r_detail;
end $$;
revoke all on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid) from public, anon;
grant execute on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid) to authenticated;

-- ───────────────────────── 2) Respuesta a un caso ya cerrado ─────────────────────────
-- Antes: error "el caso está cerrado"; el teléfono decía "enviado", el servidor lo tiraba y salía una alerta naranja
-- técnica. Ahora la respuesta queda en el expediente (marcada "después del cierre"), en la bitácora y con aviso al
-- supervisor (o a quien pidió la foto), sin reabrir el caso. Devuelve {closed: true} para que el guarda lo sepa.
drop function if exists public.alert_reply(uuid, text, uuid);
create or replace function public.alert_reply(p_alert_id uuid, p_body text, p_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  u uuid;
  v_site text;
  v_closed boolean;
begin
  if v_body is null or v_body = '' then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_closed := a.case_state = 'closed';
  if v_closed then
    v_body := left('Después del cierre: ' || v_body, 600);
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'guard_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', true, 'closed', v_closed);
  end if;
  if not v_closed then
    update public.alerts set guard_reply_at = now() where id = a.id;
  end if;
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, 'Guarda', 'respuesta',
            left(a.title || ' · ' || v_body, 2000), now());
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.alert_recipients(a.company_id, a.site_id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        '💬 ' || coalesce(v_name, 'El guarda') || ' (Guarda): ' || left(v_body, 80),
        coalesce(v_site || ' · ', '') || a.title || case when v_closed then ' (caso cerrado)' else '' end,
        'alert_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    end loop;
  exception when others then
    raise warning 'alert_reply push: %', sqlerrm;
  end;
  return jsonb_build_object('ok', true, 'closed', v_closed);
end $$;
revoke all on function public.alert_reply(uuid, text, uuid) from public, anon;
grant execute on function public.alert_reply(uuid, text, uuid) to authenticated;

-- ───────────────────────── 3) Caso cerrado = sin "mensaje nuevo" ─────────────────────────
-- Un pánico cerrado seguía con "1 mensaje nuevo del guarda" (el cierre no pone resolved_at). Solo la respuesta del
-- guarda a una falta (fault_reply) cuenta después del cierre: es justamente lo que el administrador debe leer.
create or replace function public.alert_unread()
returns table (alert_id uuid, site_id uuid, site_name text, title text, unread int,
               last_at timestamptz, last_name text, last_body text)
language sql stable security invoker set search_path = ''
as $$
  select m.alert_id, al.site_id, s.name, al.title, count(*)::int, max(m.created_at),
         (array_agg(m.author_name order by m.created_at desc))[1],
         (array_agg(m.body order by m.created_at desc))[1]
    from public.alert_messages m
    join public.alerts al on al.id = m.alert_id
    left join public.sites s on s.id = al.site_id
    left join public.alert_staff_reads r on r.alert_id = m.alert_id and r.user_id = (select auth.uid())
   where m.author_role = 'guard'
     and (m.kind = 'fault_reply' or (al.resolved_at is null and al.case_state <> 'closed'))
     and m.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
   group by m.alert_id, al.site_id, s.name, al.title
   order by max(m.created_at) desc
$$;

-- ───────────────────────── 4) Pánico: rojo hasta que la ayuda llega ─────────────────────────
-- "Voy en camino" ya no baja el pánico a amarillo ("sin prisa"): el guarda sigue sin ayuda. Sigue rojo, con
-- "en camino" a la vista; al marcar "Llegué al sitio" pasa a naranja (revisar hoy) hasta que se cierre el caso.
create or replace function public.attend_panic(p_id uuid, p_eta timestamptz default null)
returns boolean
language plpgsql security definer set search_path = ''
as $$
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
  v_hm := to_char(v_eta at time zone private.photo_tz(), 'HH24:MI');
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

create or replace function public.panic_arrive(p_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql security definer set search_path = ''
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
end $$;

-- Pánicos ya atendidos que quedaron en amarillo antes de este cambio: vuelven a rojo si la ayuda no ha llegado.
update public.alerts a
   set severity = 'red'
  from public.panic_events e
 where a.source = 'panic' and a.source_id = e.id
   and a.case_state <> 'closed' and a.resolved_at is null and a.severity = 'yellow'
   and e.closed_at is null and e.help_arrived_at is null;

-- ───────────────────────── 5) Casos abiertos por sitio ─────────────────────────
-- La ficha del sitio decía "Todo en orden" con 2 casos abiertos en manos del administrador. Ahora la tarjeta sabe
-- cuántos casos siguen abiertos (open_cases) y cuántos los tiene el administrador (held).
drop function if exists public.sites_attention();
create or replace function public.sites_attention()
returns table (site_id uuid, unanswered int, oldest_minutes int, escalated int, open_cases int, held int)
language sql stable security invoker set search_path = '' as $$
  select a.site_id,
         count(*) filter (where a.resolved_at is null and a.first_response_at is null
                            and a.severity in ('red', 'orange') and a.source <> 'panic'
                            and a.created_at > now() - interval '48 hours')::int,
         coalesce(floor(extract(epoch from now() - min(a.created_at) filter (
           where a.resolved_at is null and a.first_response_at is null
             and a.severity in ('red', 'orange') and a.source <> 'panic'
             and a.created_at > now() - interval '48 hours')) / 60)::int, 0),
         count(*) filter (where a.escalated_auto and a.resolved_at is null and a.first_response_at is null
                            and a.severity in ('red', 'orange') and a.source <> 'panic'
                            and a.created_at > now() - interval '48 hours')::int,
         count(*)::int,
         count(*) filter (where a.case_state = 'escalated')::int
    from public.alerts a
   where a.site_id is not null and a.case_state in ('open', 'escalated')
     and a.reviewed_at is null
     and a.created_at > now() - interval '7 days'
   group by a.site_id
$$;
revoke all on function public.sites_attention() from public, anon;
grant execute on function public.sites_attention() to authenticated;
