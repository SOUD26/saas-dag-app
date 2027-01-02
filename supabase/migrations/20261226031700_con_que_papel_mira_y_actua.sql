-- Paso 1 de 2 (el 2 es 20261226031900_se_borra_el_papel_por_la_cuenta.sql). Con qué papel mira y actúa una persona en un sitio.
-- Diseño: docs/disenos/sitios-al-cubrir-monitoreo.md. Pruebas: supabase/tests/sitios_al_cubrir_monitoreo.sql y
-- supabase/tests/una_regla_un_dueno.sql.
--
-- Causa: varias funciones lo decidían por el rol de la cuenta, y quien cubre monitoreo conserva su rol de supervisor. Recibía
-- las alertas de toda la empresa y en Sitios solo veía los suyos; mandaba a alguien a un sitio ajeno y la supervisora de ahí
-- no se enteraba.
-- Corrección:
--   1. private.site_role es la única que dice con qué papel se MIRA un sitio: encargado, monitoreo o ninguno.
--   2. private.acting_role (por el sitio) y public.alert_view_role (por la alerta) son las únicas que dicen con qué papel se
--      ACTÚA, y salen de la anterior. La app lee la misma respuesta para poner los botones.
--   3. public.monitor_relief_state dice en qué va el relevo de monitoreo de quien pregunta.
-- No toca tablas ni datos. Las dos funciones viejas se quedan hasta el paso 2: lo que ya empezó todavía las llama.
-- barrera: quita líneas de private.cover_sender: su regla pasa entera a private.site_role
-- barrera: quita líneas de private.can_see_rounds: su copia de la regla pasa a private.site_role
-- barrera: quita líneas de private.novelty_can_see: las preguntas por el rol de la cuenta pasan a private.site_role
-- barrera: quita líneas de public.alert_case_open: su propia lista de quién puede pasa a private.case_can_act
-- barrera: quita líneas de public.supervisor_overview: qué sitios salen y con qué papel se cuentan lo contesta private.site_role

-- ───────────────────────── 1. Con qué papel se mira un sitio ─────────────────────────
create or replace function private.site_role(p_site uuid)
returns text
language sql
stable security definer
set search_path = ''
as $$
  -- 'manager': el sitio es de los suyos. 'monitor': no lo es, pero hace de monitoreo en esa empresa. Vacío: no lo ve.
  -- Primero lo propio: quien cubre monitoreo y además lleva el sitio no pierde nada en él.
  select case when private.photo_manages_site(p_site) then 'manager'
              when exists (select 1 from public.sites s
                            where s.id = p_site and s.company_id = private.monitor_company()
                              and private.module_on(s.company_id, 'monitoreo')) then 'monitor' end
$$;
revoke all on function private.site_role(uuid) from public, anon, authenticated, service_role;

create or replace function private.cover_sender(p_site uuid)
returns text
language sql
stable security definer
set search_path = ''
as $$ select private.site_role(p_site) $$;

create or replace function private.can_see_rounds(p_site uuid)
returns boolean
language sql
stable security definer
set search_path = ''
as $$ select private.site_role(p_site) is not null $$;

create or replace function private.novelty_can_see(p_site uuid)
returns boolean
language sql
stable security definer
set search_path = ''
as $$
  select private.site_role(p_site) is not null
         and exists (select 1 from public.sites s where s.id = p_site and s.active)
$$;

create or replace function public.supervisor_overview()
returns jsonb
language plpgsql
stable security definer
set search_path = ''
as $$
declare
  v_role text := private.user_role()::text;
  v_co uuid := coalesce(private.user_company(), private.monitor_company());
  v_out jsonb;
begin
  if v_role is null or v_role not in ('supervisor', 'company_admin', 'super_admin', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(x order by x ->> 'name'), '[]'::jsonb) into v_out
  from (
    select jsonb_build_object(
      'id', s.id,
      'name', s.name,
      'mine', q.quien = 'manager',
      'status', s.status,
      'active', s.active,
      'review_note', s.review_note,
      'address', s.address,
      'visitor_control', s.visitor_control,
      -- Último que recibió cada puesto activo y no lo ha entregado (15 días).
      'on_duty', private.site_on_duty(s.id),
      'posts', (select count(*) from public.site_posts sp where sp.site_id = s.id and sp.active),
      'next_shift', (
        select jsonb_build_object('name', p.full_name, 'starts_at', sh.starts_at, 'phone', p.phone)
          from public.shifts sh
          left join public.profiles p on p.id = sh.guard_id
         where sh.site_id = s.id and not coalesce(sh.cancelled, false)
           and sh.starts_at > now() and sh.starts_at < now() + interval '24 hours'
         order by sh.starts_at limit 1),
      -- Motor nuevo encendido en la empresa: el número sale de la función única (mismo número en todas las pantallas).
      'pending_alerts', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero), 0) from private.alert_counts(s.company_id, r.papel, (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and a.severity in ('red', 'orange')
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'pending_red', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero_rojo), 0) from private.alert_counts(s.company_id, r.papel, (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and a.severity = 'red'
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'missing_emergency', nullif(concat_ws(' y ',
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'police') then 'Policía' end,
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'fire') then 'Bomberos' end), ''),
      'punctuality', private.site_punctuality(s.id),
      'photo_24h', (
        select jsonb_build_object(
                 'done', count(*) filter (where t.status = 'done'),
                 'missed', count(*) filter (where t.status in ('expired', 'cannot_leave') and t.reviewed_at is null
                                  and coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false)),
                 'enabled', coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false))
          from public.photo_tasks t
         where t.site_id = s.id and t.notify_at > now() - interval '24 hours' and t.notify_at <= now()),
      'inside', case when s.visitor_control and q.quien = 'manager' then (
        select count(*) from public.access_entries e
         where e.site_id = s.id and e.exited_at is null and e.entered_at > now() - interval '24 hours') end
    ) as x
    from public.sites s
    -- Una sola pregunta por sitio (el "offset 0" evita que se repita en cada dato que la usa).
    cross join lateral (select private.site_role(s.id) as quien offset 0) q
    -- Con qué papel se cuentan sus alertas, en las palabras de private.alert_counts.
    cross join lateral (select case when q.quien = 'monitor' then 'monitoreo' when v_role = 'supervisor' then 'supervisor' else 'admin' end as papel) r
    where (v_role = 'super_admin' or s.company_id = v_co)
      and (q.quien = 'manager' or (q.quien = 'monitor' and s.active and s.status = 'approved'))
  ) t;
  return v_out;
end $$;

create or replace function public.my_alert_counts()
returns jsonb
language plpgsql
stable security definer
set search_path = ''
as $$
declare
  v_role text := private.user_role()::text;
  v_co uuid := coalesce(private.user_company(), private.monitor_company());
  v_r text;
  v_out jsonb;
begin
  if v_role is null or v_co is null or v_role not in ('supervisor', 'company_admin', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not private.new_alert_engine(v_co) then return null; end if;
  v_r := case v_role when 'company_admin' then 'admin' when 'supervisor' then 'supervisor' else 'monitoreo' end;
  select jsonb_build_object(
           'numero', coalesce(sum(c.numero), 0), 'rojas', coalesce(sum(c.numero_rojo), 0),
           'por_atender', coalesce(sum(c.por_atender), 0), 'con_admin', coalesce(sum(c.con_admin), 0),
           'en_curso', coalesce(sum(c.en_curso), 0), 'cuando_se_pueda', coalesce(sum(c.cuando_se_pueda), 0),
           'por_decidir', coalesce(sum(c.por_decidir), 0))
    into v_out from (
      select a.* from private.alert_counts(v_co, v_r, (select auth.uid())) a
       where v_r <> 'monitoreo' or a.site_id is null or private.site_role(a.site_id) = 'monitor'
      union all
      select a.* from private.alert_counts(v_co, 'monitoreo', (select auth.uid())) a
       where v_r = 'supervisor' and private.site_role(a.site_id) = 'monitor') c;
  return v_out;
end $$;

-- ───────────────────────── 2. Con qué papel se actúa ─────────────────────────
create or replace function private.acting_role(p_site uuid)
returns text
language sql
stable security definer
set search_path = ''
as $$
  -- Un supervisor llega a un sitio que no es suyo solo por el relevo de monitoreo: ahí actúa como monitoreo. Sin sitio (el
  -- SOS en ruta) actúa como supervisor.
  select case private.user_role()::text
           when 'company_admin' then 'admin'
           when 'super_admin' then 'admin'
           when 'monitoreo' then 'monitor'
           when 'guard' then 'guard'
           when 'supervisor' then
             case when p_site is null or private.site_role(p_site) is not distinct from 'manager' then 'supervisor' else 'monitor' end
           else 'other' end
$$;
revoke all on function private.acting_role(uuid) from public, anon, authenticated, service_role;

create or replace function public.alert_view_role(a alerts)
returns text
language sql
stable security definer
set search_path = ''
as $$
  -- Un pánico contesta por la cuenta, sin mirar el sitio, igual que su alarma (public.attend_panic): las dos cambian juntas.
  select private.acting_role(case when a.source <> 'panic' then a.site_id end)
$$;
revoke all on function public.alert_view_role(public.alerts) from public, anon;
grant execute on function public.alert_view_role(public.alerts) to authenticated;

create or replace function public.alert_case_open(p_alert uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.alerts;
  v_role text := private.user_role();
  v_no int;
  v_by record;
begin
  if v_role not in ('company_admin', 'super_admin', 'supervisor', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into a from public.alerts where id = p_alert for no key update;
  if not found then raise exception 'Esta alerta ya no existe. Vuelva a la lista de alertas y actualícela.' using errcode = '22023'; end if;
  if not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_no is null then
    v_no := private.alert_number(p_alert);
    if v_no is null then
      -- Aquí el número es toda la acción, así que no se guarda sin él: se dice por qué, y con otra falla sale su motivo.
      if (select t.last_code from private.alert_number_todo t where t.alert_id = p_alert) = '55P03' then
        raise exception 'No se pudo abrir el caso porque el sistema está ocupado en este momento. No cambió nada: espere unos segundos y tóquelo otra vez.' using errcode = '22023';
      end if;
      raise exception 'No se pudo abrir el caso por una falla del sistema. No cambió nada. Avise a soporte con este motivo: %',
        (select t.last_error from private.alert_number_todo t where t.alert_id = p_alert) using errcode = '22023';
    end if;
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, auth.uid(), 'alert_open_case', 'Caso #' || v_no || ' · ' || coalesce(a.title, ''));
    return jsonb_build_object('case_no', v_no, 'already', false, 'message', 'Se abrió el caso #' || v_no || '.');
  end if;
  -- Quién lo abrió: con este botón (audit_log), al pasarlo al administrador o al cerrarlo con falta. Si no, nació con número.
  select x.who, x.at into v_by
    from (select p.full_name as who, l.at from public.audit_log l left join public.profiles p on p.id = l.actor
           where l.company_id = a.company_id and l.action = 'alert_open_case' and l.detail like 'Caso #' || a.case_no || ' · %'
          union all
          select a.escalated_name, a.escalated_at where a.escalated_at is not null and not coalesce(a.escalated_auto, false)
          union all
          select a.closed_name, a.closed_at where a.closed_at is not null) x
   order by x.at limit 1;
  return jsonb_build_object('case_no', a.case_no, 'already', true, 'message',
    'El caso #' || a.case_no || ' ya estaba abierto' ||
    case when v_by.who is null or v_by.who = 'Sistema' then ': lo abrió el sistema.'
         else ': lo abrió ' || v_by.who || ' a las ' || private.hora(a.company_id, v_by.at) || '.' end ||
    ' No se creó otro: siga en este mismo caso.');
end $$;

create or replace function public.alert_respond(p_alert_id uuid, p_kind text, p_note text DEFAULT NULL::text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_who text;
  v_note text := left(private.norm_text(p_note), 300);
  v_label text;
  v_cover int;
  v_esc int;
  v_mins int;
  v_state text;
  v_deadline timestamptz;
  v_hm text;
  v_text text;
  v_msg uuid;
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
       or private.supervisor_sees_alert(a)
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  -- Un botón rápido repetido no dice nada nuevo; un mensaje escrito sí, aunque diga lo mismo ("Ayuda", "Ayuda").
  if p_kind not in ('on_way', 'text') and a.response_kind = p_kind and a.response_note is not distinct from v_note then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, p_kind, coalesce(v_note, v_label))
  returning id into v_msg;
  -- quien responde ya leyó la conversación
  insert into public.alert_staff_reads (alert_id, user_id, read_at) values (a.id, v_uid, now())
  on conflict (alert_id, user_id) do update set read_at = now();
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · ' || coalesce(v_note, v_label), 2000), now());
  end if;
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and (p_kind = 'text' or private.guard_in_alert(a)) then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      v_who || ': ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || case when p_kind = 'text' then v_msg::text else md5(coalesce(v_note, '')) end,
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
      v_hm := private.hora(a.company_id, v_deadline);
      v_text := coalesce(v_name, 'Alguien') || ' va en camino · llega a las ' || v_hm
                || '. Si no marca "Llegué al sitio" a esa hora, la alerta vuelve a rojo y sube al administrador.';
    else
      v_state := 'tomada';
      v_mins := case when coalesce(a.attend_orig_sev, a.severity) = 'red' then greatest(5, ceil(v_esc / 2.0)::int) else v_esc end;
      v_deadline := now() + make_interval(mins => v_mins);
      v_hm := private.hora(a.company_id, v_deadline);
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

create or replace function public.alert_arrive(p_alert_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  s public.sites%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_who text;
  v_dist real;
  v_radius int;
  v_esc int;
  v_deadline timestamptz;
  v_hm text;
begin
  select * into a from public.alerts where id = p_alert_id for update;
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  v_hm := private.hora(a.company_id, now());
  -- SOS en ruta: la llegada tiene UNA dueña (private.panic_arrive_do): mide contra la persona, anota la llegada en
  -- el pánico (el teléfono deja de mandar la posición y el caso no se reabre) y decide quién puede. Quien llega por
  -- aquí sin haber tocado "Voy en camino" queda como quien atiende solo si la llegada se acepta.
  if found and private.alert_en_ruta(a) then
    return private.panic_arrive_do(a.source_id, p_lat, p_lng, true);
  end if;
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
          || 'Debe resolver la alerta antes de las ' || private.hora(a.company_id, v_deadline) || '.');
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
          left(a.title || ' · Llegó al sitio a las ' || v_hm, 2000), now());
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and private.guard_in_alert(a) then
    perform private.push_enqueue(a.guard_id, a.company_id, 'alert_response',
      v_who || ': ya llegó al sitio', coalesce(v_name || ' · ', '') || a.title,
      'alert_arrive:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $$;

create or replace function public.alert_contact_guard(p_alert_id uuid, p_guard uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_by text;
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) or a.case_state = 'closed' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.guard_id is not distinct from p_guard then return; end if;
  select full_name into v_name from public.profiles
   where id = p_guard and company_id = a.company_id and role::text = 'guard' and active;
  if v_name is null then
    raise exception 'guarda inválido' using errcode = '22023';
  end if;
  select full_name into v_by from public.profiles where id = v_uid;
  update public.alerts set related_guard_id = coalesce(guard_id, related_guard_id), guard_id = p_guard where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_by, public.alert_view_role(a), 'contact_guard',
          'Se abrió la conversación con ' || v_name || ' (debía llegar al relevo)');
end $$;

create or replace function public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_who text;
  v_note text := left(private.norm_text(p_note), 300);
  v_ft text := p_fault_type;
  v_text text;
  v_site text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'other')) then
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
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if private.case_admin_only(a) and not private.is_admin_of(a.company_id) then
    raise exception 'este caso solo lo cierra el administrador' using errcode = '42501';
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
  -- Al guarda solo le llega el cierre que lo afecta: una FALTA en su historial (Isaac 2026-12-18). Un cierre
  -- justificado no le pide nada; la consecuencia, si la hay, le llega aparte ("Tienes una consecuencia por firmar").
  if a.guard_id is not null and a.guard_id <> v_uid and p_outcome = 'fault' then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Se registró una falta en tu historial',
        a.title || coalesce(' · ' || v_site, '') || ' · cerrado por ' || v_who || ' · ' || v_text || ' · ' || v_note,
        'case_closed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_close push: %', sqlerrm;
    end;
  end if;
end $$;

create or replace function public.case_escalate(p_alert_id uuid, p_note text DEFAULT NULL::text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_note text := left(private.norm_text(p_note), 300);
  v_site text;
  u uuid;
begin
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  if v_role = 'admin' then
    raise exception 'tú eres el administrador: ciérralo con un resultado' using errcode = '22023';
  end if;
  if a.case_state <> 'open' then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.alerts
     set case_state = 'escalated', escalated_at = now(), escalated_by = v_uid, escalated_name = v_name,
         escalated_auto = false
   where id = a.id;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'escalated', v_uid, v_name, v_role, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'escalated',
          left('Pasó al administrador' || coalesce(' · ' || v_note, ''), 600));
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role = 'company_admin' loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'Caso pasado a ti: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || coalesce(v_note, 'sin nota'),
        'case_escalated:' || a.id::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    end loop;
  exception when others then
    raise warning 'case_escalate push: %', sqlerrm;
  end;
end $$;

create or replace function public.case_consequence_set(p_alert_id uuid, p_kind text, p_note text, p_damage_description text DEFAULT NULL::text, p_damage_amount numeric DEFAULT NULL::numeric, p_missing_minutes integer DEFAULT NULL::integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_note text := left(private.norm_text(p_note), 400);
  v_desc text := left(private.norm_text(p_damage_description), 300);
  v_state text;
  v_exists boolean;
  v_site text;
begin
  if p_kind is null or p_kind not in ('none', 'verbal', 'written', 'damage', 'other') then
    raise exception 'elige la consecuencia' using errcode = '22023';
  end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué esta consecuencia' using errcode = '22023';
  end if;
  if p_kind = 'damage' and (v_desc is null or length(v_desc) < 3 or p_damage_amount is null) then
    raise exception 'daño a equipo: describe el equipo y escribe el monto estimado' using errcode = '22023';
  end if;
  if p_damage_amount is not null and (p_damage_amount < 0 or p_damage_amount > 9999999) then
    raise exception 'el monto no es válido' using errcode = '22023';
  end if;
  if p_missing_minutes is not null and (p_missing_minutes < 0 or p_missing_minutes > 100000) then
    raise exception 'los minutos no son válidos' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  if not (private.is_admin_of(a.company_id)
          or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' or a.case_outcome is distinct from 'fault' then
    raise exception 'solo se registra consecuencia en un caso cerrado como falta del guarda' using errcode = '22023';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  v_exists := found;
  -- Una consecuencia vigente solo la cambia el administrador (el supervisor decide la primera).
  if v_exists and c.state <> 'void' and not private.is_admin_of(a.company_id) then
    raise exception 'esta consecuencia ya fue decidida: solo el administrador la cambia' using errcode = '42501';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_state := case when p_kind = 'none' then 'no_action' else 'notified' end;

  if v_exists then
    update public.case_consequences
       set kind = p_kind, note = v_note,
           damage_description = case when p_kind = 'damage' then v_desc end,
           damage_amount = case when p_kind = 'damage' then p_damage_amount end,
           missing_minutes = p_missing_minutes,
           state = v_state, guard_comment = null, answered_at = null,
           decided_by = v_uid, decided_name = v_name, decided_role = v_role, decided_at = now(),
           notified_at = case when p_kind = 'none' then null else now() end,
           guard_id = a.guard_id, site_id = a.site_id, version = version + 1
     where id = c.id;
  else
    insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, damage_description,
                                          damage_amount, missing_minutes, state, decided_by, decided_name,
                                          decided_role, notified_at)
    values (a.id, a.company_id, a.site_id, a.guard_id, p_kind, v_note,
            case when p_kind = 'damage' then v_desc end,
            case when p_kind = 'damage' then p_damage_amount end,
            p_missing_minutes, v_state, v_uid, v_name, v_role,
            case when p_kind = 'none' then null else now() end);
  end if;

  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, damage_description, damage_amount,
                                              missing_minutes, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when v_exists and c.state <> 'void' then 'changed' else 'decided' end,
          v_uid, v_name, v_role, p_kind,
          case when p_kind = 'damage' then v_desc end, case when p_kind = 'damage' then p_damage_amount end,
          p_missing_minutes, v_note);

  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'consequence',
          left('Consecuencia: ' || private.consequence_label(p_kind) || ' · ' || v_note, 600));

  if p_kind <> 'none' and a.guard_id <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Tienes una consecuencia por firmar',
        coalesce('Caso' || nullif(private.case_ref(a.case_no), ''), a.title) || ' · ' || private.consequence_label(p_kind) || ' · ' || v_note,
        'case_consequence:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    exception when others then
      raise warning 'case_consequence_set push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'case_consequence', a.guard_id, 'caso' || coalesce(nullif(private.case_ref(a.case_no), ''), ' sin número todavía') || ' · ' || p_kind);
end $$;

create or replace function private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_replace boolean DEFAULT false)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_actor text;
  v_role text;
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_who_name text;
  v_kind text;
  v_from timestamptz;
  v_note text := left(btrim(coalesce(p_note, '')), 300);
  v_gname text;
  v_text text;
  v_ev uuid;
  v_mins int;
  v_prev uuid;
  v_no text;
  v_sender text;
  v_at timestamptz;
  o record;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  -- Todo lo que cambia quién va a un puesto de este sitio pasa de uno en uno (mandar, cambiar, "No puedo llegar", la
  -- tarjeta de relevo): si dos tocan casi a la vez, el segundo espera a que el primero termine y decide con lo que ve.
  -- La hora de la cobertura se toma DESPUÉS de esperar: now() es la hora en que empezó la petición y, si mientras esperaba
  -- entró un "No puedo llegar" o un cambio, la cobertura quedaría anotada antes que ellos y nacería anulada.
  perform private.cover_lock(v_site.id);
  v_at := clock_timestamp();
  -- Con el candado en la mano se vuelve a mirar el sitio: si lo apagaron mientras esta petición esperaba, ya no se manda a
  -- nadie (antes solo se miraba al entrar, y la persona quedaba en camino a un sitio apagado). Vale para todas las puertas.
  if not exists (select 1 from public.sites s where s.id = v_site.id and s.active) then
    raise exception 'Ese sitio está apagado: ya no se manda a nadie a cubrirlo. Si necesita guarda ahí, encienda el sitio primero.' using errcode = '22023';
  end if;
  if v_sender = 'monitor' and (p_covered_by is null or p_covered_by = v_uid) then
    raise exception 'Monitoreo no cubre en persona: elija a un guarda.' using errcode = '22023';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  -- ¿Se puede cubrir este turno? Lo dice su dueña, igual para una cobertura nueva que para quien cambia su hora.
  v_no := private.shift_cover_refusal(p_shift);
  if v_no is not null then
    raise exception '%', v_no using errcode = '22023';
  end if;
  v_from := coalesce(p_from, v_at);
  if v_from < sh.starts_at or v_from > sh.ends_at then
    raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
  end if;
  if v_from > now() + interval '15 minutes' then
    raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  if p_covered_by is null and not exists (select 1 from public.profiles x where x.id = v_uid and x.company_id is not null) then
    raise exception 'El súper administrador no cubre turnos en persona: elija a un guarda.' using errcode = '22023';
  end if;
  select full_name into v_who_name from public.profiles where id = v_who and active;
  if v_who_name is null then
    raise exception 'Esa persona no está activa.' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id and not p_self_ok then
      raise exception 'Ese es el guarda del turno. Elija a quien lo cubre.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.profiles p
                    where p.id = p_covered_by and p.active and p.role::text = 'guard' and p.company_id = v_site.company_id) then
      raise exception 'Solo un guarda de la empresa puede cubrir.' using errcode = '22023';
    end if;
    v_kind := 'guard';
  end if;

  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_mins)) then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if v_prev is not null then
    perform private.cover_link(v_prev, p_shift, p_eta, v_note, true);
    return;
  end if;

  -- ¿Ya va alguien en camino a ese puesto? Sin [p_replace] no se le pasa por encima; el código CV001 le dice a la
  -- pantalla que pregunte "¿Quiere reemplazarlo?" (hint = 'replace') o que solo informe quién va (hint = 'no').
  if exists (select 1 from private.post_on_way(v_site.id, private.shift_post(p_shift)) w where w.user_id = v_who) then
    raise exception '% ya va en camino a ese puesto.', coalesce(v_who_name, 'Esa persona') using errcode = '22023';
  end if;
  -- A quién le quita el lugar: a quien ya va por este mismo turno (un turno, una cobertura) o, con el cupo del puesto
  -- lleno, a quien diga la dueña. Mientras quede cupo (R6) y este turno esté libre, a nadie: van los dos.
  select * into o from private.cover_to_replace(v_site.id, private.shift_post(p_shift), p_shift);
  if o.event_id is not null then
    if not o.late and not private.cover_can_replace(v_site.id, o.sent_by, o.sent_role) then
      raise exception '% ya va en camino a cubrir este puesto%. Solo el supervisor del sitio o la administración pueden cambiarlo.',
        coalesce(o.name, 'Alguien'), coalesce(' (lo mandó ' || o.sent_name || ')', '')
        using errcode = 'CV001', hint = 'no';
    end if;
    if not o.late and not coalesce(p_replace, false) then
      raise exception '% ya va en camino a cubrir este puesto.', coalesce(o.name, 'Alguien')
        using errcode = 'CV001', hint = 'replace';
    end if;
    -- Reemplazo confirmado (o quien iba ya no llegó a su hora). Se hace SIEMPRE en el turno que cubría quien iba: ahí la
    -- cobertura nueva deja sin efecto a la anterior y quien llegó sin señal ANTES del cambio conserva el puesto
    -- (private.cover_was_first, R18).
    if o.shift_id <> p_shift then
      perform private.shift_cover_do(o.shift_id, p_covered_by, null, p_note, true, p_eta, true);
      return;
    end if;
    -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: pasa a quien va ahora.
    begin
      update public.shifts set guard_id = v_who
       where id = p_shift and coalesce(notes, '') like 'Cobertura:%' and guard_id is distinct from v_who;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
    end;
    v_text := coalesce(o.name, 'Quien iba') || ' ya no va a cubrir ' || v_site.name || ': ' || coalesce(v_actor, 'la administración')
              || ' mandó a ' || v_who_name || '. Motivo: ' || v_note;
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), v_site.company_id, v_site.id, private.shift_post(p_shift), v_uid, v_actor,
            private.alert_role_label(v_role), 'relevo', left(v_text, 2000), now());
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_site.company_id, v_uid, 'shift_cover_stood_down', o.user_id, v_site.name || ' · ' || v_text);
    -- Si había dicho "Voy a cubrir yo" en la tarjeta de relevo, ese tramo ya no es suyo.
    update public.shift_coverages set ended_at = greatest(now(), started_at)
     where site_id = v_site.id and covering_id = o.user_id and kind = 'supervisor' and ended_at is null
       and post_id is not distinct from private.shift_post(p_shift);
    perform private.push_enqueue(o.user_id, v_site.company_id, 'alert',
      '✋ Ya no vaya a ' || v_site.name,
      'Va ' || v_who_name || ' en su lugar. Lo cambió ' || coalesce(v_actor, 'la administración') || '.',
      'cover_off:' || o.event_id::text, jsonb_build_object('site_id', v_site.id, 'shift_id', o.shift_id), interval '12 hours');
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', v_at, v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, false);

  -- Una cobertura nueva reemplaza a la anterior: su alerta "no ha llegado" ya no aplica.
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
           resolved_note = 'Se asignó a otra persona para cubrir: ' || coalesce(v_who_name, '?')
     where a.shift_id = p_shift and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved',
            'Caso resuelto · Se asignó a otra persona para cubrir: ' || coalesce(v_who_name, '?'));
  end loop;

  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || private.hora(v_site.company_id, v_from);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  perform private.cover_notify(v_ev, v_site.company_id, 'mark',
    '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
    coalesce(v_who_name, 'La persona') || ' va en camino a ' || v_site.name ||
      case when sh.guard_id = v_who then '' else ' (turno de ' || coalesce(v_gname, '?') || ')' end ||
      case when p_eta is not null
           then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '. Su llegada se marca sola al entrar al sitio.'
           else '. Tiene ' || v_mins || ' min para llegar; su llegada se marca sola al entrar al sitio.' end,
    v_site.id, p_shift, v_uid,
    case when v_who is distinct from v_uid then v_who end);

  -- Cuando manda monitoreo o la administración, el supervisor del sitio se entera con una notificación normal, sin
  -- alarma: quién lo mandó, a quién, a qué puesto y a qué hora llega (Isaac, 23 dic 2026). Antes solo lo veía si abría
  -- la alerta. Los supervisores del sitio salen de private.alert_recipients (cada supervisor, sus sitios).
  if v_role is distinct from 'supervisor' then
    perform private.push_enqueue(u.id, v_site.company_id, 'alert',
      '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
      coalesce(v_actor, 'La administración') || ' (' || private.alert_role_label(v_role) || ') '
        || case when v_who = v_uid then 'va a cubrir ' else 'mandó a ' || coalesce(v_who_name, 'alguien') || ' a cubrir ' end
        || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || case when p_eta is not null then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '.'
                else '. Tiene ' || v_mins || ' min para llegar.' end,
      'cover_sent:' || v_ev::text || ':' || u.id::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours')
    from (select p.id from private.alert_recipients(v_site.company_id, v_site.id) q(id)
            join public.profiles p on p.id = q.id and p.role::text = 'supervisor'
           where p.id is distinct from v_uid and p.id is distinct from v_who) u;
  end if;
end $$;

create or replace function private.cover_link(p_ev uuid, p_shift uuid, p_eta timestamp with time zone, p_note text, p_same boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  ev public.shift_events%rowtype;
  sh public.shifts%rowtype;
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text;
  v_label text;
  v_hm text;
  v_text text;
  r record;
begin
  select * into ev from public.shift_events where id = p_ev;
  select * into sh from public.shifts where id = p_shift;
  if ev.id is null or sh.id is null then return; end if;
  v_role := private.acting_role(sh.site_id);
  v_label := private.alert_role_label(v_role);
  if p_eta is not null then
    insert into public.shift_cover_eta (event_id, eta) values (p_ev, p_eta)
    on conflict (event_id) do update set eta = excluded.eta, set_at = now();
  end if;
  select full_name into v_actor from public.profiles where id = v_uid;
  v_hm := private.hora(sh.company_id, p_eta);
  v_text := case when p_same then 'Cambió la hora estimada: ' || coalesce(ev.covered_by_name, 'quien cubre') || ' llega a las ' || coalesce(v_hm, '?') || '.'
                 else coalesce(ev.covered_by_name, 'Alguien') || ' va en camino a cubrir el puesto'
                      || case when v_hm is not null then ' · llega a las ' || v_hm else '' end || '.' end;
  for r in
    update public.alerts a
       set severity = 'yellow', cover_state = 'en_camino', cover_event = p_ev, cover_shift = p_shift,
           cover_by = ev.covered_by, cover_name = ev.covered_by_name, cover_eta = p_eta, cover_since = coalesce(ev.happened_at, now()),
           response_kind = 'on_way', response_by = v_uid, response_name = v_actor, response_note = null, response_at = now()
     where a.id in (select private.cover_alerts(sh.site_id, private.shift_post(p_shift), sh.guard_id))
    returning a.id, a.company_id, a.site_id, a.post_id, a.title
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, v_uid, v_actor, v_role, 'on_way',
            v_text || case when p_note is not null and not p_same then ' Motivo: ' || p_note else '' end);
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, v_uid, v_actor, v_label, 'respuesta',
            left(r.title || ' · ' || v_text, 2000), now());
  end loop;
exception when others then
  -- Anotar en la alerta nunca debe deshacer el cubrir.
  raise warning 'cover_link: %', sqlerrm;
end $$;

create or replace function private.cover_end_without_site(p_site uuid, p_user uuid, p_why text, p_site_off boolean)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text;
  v_site text;
  v_company uuid;
  x record;
  l record;
  v_text text;
  v_place text;
  v_left timestamptz;
  v_n int := 0;
begin
  select name, company_id into v_site, v_company from public.sites where id = p_site;
  select full_name into v_actor from public.profiles where id = v_uid;
  v_actor := coalesce(v_actor, 'Sistema');
  v_role := case when v_uid is null then 'system' else private.acting_role(p_site) end;
  for x in
    select e.id as event_id, e.shift_id, e.covered_by as user_id,
           coalesce(e.covered_by_name, pr.full_name, 'Quien iba') as name,
           case pr.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end as role,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at,
           private.shift_post(sh.id) as post_id, sh.ends_at, sh.cancelled
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      left join public.profiles pr on pr.id = e.covered_by
     where e.event = 'covered' and e.site_id = p_site and (p_user is null or e.covered_by = p_user)
       and private.cover_open(e.id)
     order by e.happened_at, e.id
  loop
    v_place := coalesce((select sp.name from public.site_posts sp where sp.id = x.post_id), v_site);
    if x.arrived_at is null then
      continue when x.cancelled or x.ends_at <= now();  -- ya no iba a ningún lado
      v_text := x.name || ' ya no va a cubrir ' || v_place || ': ' || p_why || ' antes de que llegara. Se le avisó que ya no vaya y queda libre.';
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', clock_timestamp(), v_uid, v_actor, v_role, 'sin_sitio');
    else
      -- Solo la cobertura que todavía podía contar en el puesto (quien después recibió el puesto ya lo tuvo por su acta).
      select c.left_at into v_left from private.post_cover(x.post_id) c where c.event_id = x.event_id;
      continue when not found;
      v_left := greatest(coalesce(v_left, clock_timestamp()), x.arrived_at);
      v_text := x.name || ' dejó de cubrir ' || v_place || ' a las ' || private.hora(v_company, v_left) || ' sin haber recibido el puesto, y '
                || p_why || ': su cobertura terminó. Se le avisó que queda libre.';
      -- Quien dejó de cubrir es la persona, a la hora en que salió; quién le quitó el sitio queda aparte, en el registro.
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', v_left, x.user_id, x.name, x.role, 'sin_sitio');
      insert into public.audit_log (company_id, actor, action, target_user, detail)
      values (v_company, v_uid, 'shift_cover_ended_without_site', x.user_id, v_site || ' · ' || v_text);
    end if;
    v_n := v_n + 1;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
      from public.alerts a where a.cover_event = x.event_id;
    -- Si ya le había salido "no ha llegado", deja de aplicar: ya no tiene que ir.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = left(v_text, 300)
       where a.shift_id = x.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved', left('Caso resuelto · ' || v_text, 600));
    end loop;
    continue when x.ends_at <= now();  -- el turno que cubría ya terminó: no hay a quién avisar ni puesto que pida guarda por esto
    perform private.push_enqueue(x.user_id, v_company, 'alert',
      case when x.arrived_at is null then '✋ Ya no vaya a ' || v_site else '✋ Usted ya no cubre ' || v_site end,
      -- Por qué no va y qué hace ahora (Isaac, 24 dic: "mensaje claro a Beto para que sepa por qué no va y que llame a su
      -- supervisor").
      case when p_site_off then 'El sitio ' || v_site || ' fue desactivado.' else upper(left(p_why, 1)) || substr(p_why, 2) || '.' end
        || ' Usted ya no ' || case when x.arrived_at is null then 'va a cubrir' else 'cubre' end || ' ' || v_place || '. Llame a '
        || case when x.role = 'guard' then 'su supervisor' else 'la administración' end || ' para recibir nuevas instrucciones.',
      'cover_off:' || x.event_id::text, jsonb_build_object('site_id', p_site, 'shift_id', x.shift_id), interval '12 hours');
    -- El puesto vuelve a pedir guarda (si el sitio sigue encendido). No se decide aquí: lo hace la dueña de cada caso.
    -- A QUIÉN LE SUENA no se decide aquí: es la misma llamada de "No puedo llegar" (private.cover_alert_sync con nota),
    -- que hoy suena de una vez a supervisores, monitoreo y administración. Isaac ya cambió esa regla (24 dic: primero
    -- supervisores y monitoreo; al administrador solo si no lo resuelven en 10 minutos, o a la segunda vez en la misma
    -- alerta) y su dueña llega con el PR 226 (private.alert_hold_failed). PUNTO PARA EL PR 226: al cambiar "No puedo
    -- llegar", esta llamada cambia con ella; no se le pone aquí una regla propia.
    if not p_site_off and x.arrived_at is null then
      perform private.cover_alert_sync(p_site, x.post_id, left(v_text, 300), null, v_uid, v_actor, v_role);
    elsif not p_site_off then
      perform private.post_empty_check(x.post_id);
    end if;
  end loop;
  return v_n;
end $$;

create or replace function public.cover_cant_arrive(p_shift uuid, p_reason text, p_note text DEFAULT NULL::text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  e public.shift_events%rowtype;
  v_name text;
  v_role text;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 200);
  v_why text;
  v_site public.sites%rowtype;
  v_text text;
  v_at timestamptz;
  -- La hora del toque, con la única regla para la hora que manda un teléfono (private.entry_at: su reloj puede estar mal).
  -- Sin hora, es ahora mismo.
  v_tap timestamptz := case when p_happened_at is null then clock_timestamp()
                            else (select t.at from private.entry_at(p_happened_at, p_clock) t) end;
  v_rang boolean := false;
begin
  -- ¿De cuál de sus envíos a este turno habla el aviso? Del que estaba vigente cuando lo tocó: un aviso guardado sin señal
  -- puede entrar después de que lo cambiaron y lo volvieron a mandar, y no debe tumbar ese envío nuevo. Si ninguno es
  -- anterior al toque, vale el primero.
  select x.* into e from public.shift_events x
   where x.event = 'covered' and x.shift_id = p_shift and x.covered_by = v_uid
   order by (x.happened_at <= v_tap) desc,
            case when x.happened_at <= v_tap then x.happened_at end desc, x.happened_at asc
   limit 1;
  if e.id is null then
    raise exception 'Usted no va en camino a cubrir este turno.' using errcode = '42501';
  end if;
  v_role := private.acting_role(e.site_id);
  if exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then
    raise exception 'Usted ya marcó su llegada. Para dejar el puesto use "Me voy".' using errcode = '22023';
  end if;
  -- Ya no iba (lo dijo antes, o lo cambiaron por otra persona): no hay nada que avisar.
  if not private.cover_open(e.id) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  v_why := case p_reason when 'averia' then 'Accidente o avería' when 'emergencia' then 'Emergencia' when 'otro' then v_note end;
  if v_why is null or length(v_why) < 3 then
    raise exception 'Diga por qué no puede llegar (mínimo 3 letras).' using errcode = '22023';
  end if;
  if p_reason <> 'otro' and v_note is not null then v_why := v_why || ' · ' || v_note; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select * into v_site from public.sites where id = e.site_id;
  v_at := greatest(v_tap, e.happened_at);
  v_text := coalesce(v_name, 'Quien iba a cubrir') || ' avisó a las ' || private.hora(e.company_id, v_at)
            || ' que no puede llegar a cubrir ' || v_site.name || ': ' || v_why;
  -- Mismo candado que cubrir: si en ese instante lo están reemplazando, uno de los dos espera y ve lo que hizo el otro.
  perform private.cover_lock(e.site_id);
  if not private.cover_stand_down(e.id, v_text, 'app', v_at, v_uid, v_name, v_role) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  -- Si por no llegar a su hora ya tenía su propio caso ("Dijo que cubría y no ha llegado"), el motivo queda ahí también.
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline', left(v_text, 600)
    from public.alerts a
   where a.source = 'other' and a.source_id = md5('coverlate|' || e.id::text)::uuid and a.case_state <> 'closed';
  -- La alerta del puesto la pone al día su dueña con quienes siguen en camino: si ya no va nadie, vuelve a rojo; si va
  -- otra persona (puesto de varios guardas), sigue con ella. En los dos casos el motivo queda en el caso y suena a
  -- quienes les suena ese sitio. No importa a quién tenía anotado la alerta: eso es solo lo que se muestra.
  v_rang := private.cover_alert_sync(e.site_id, private.shift_post(e.shift_id), v_text,
              '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar: ' || v_why, v_uid, v_name, v_role) > 0;
  -- Si otra persona ya llegó y el caso está "Cubierto, por decidir", no suena nada, pero el aviso queda escrito en el caso:
  -- la administración ve ahí cómo se resolvió.
  if not v_rang then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline', left(v_text, 600)
      from public.alerts a
     where a.site_id = e.site_id and a.source in ('relief', 'late_start') and a.cover_state = 'cubierto'
       and a.resolved_at is null and a.case_state <> 'closed'
       and a.post_id is not distinct from private.shift_post(e.shift_id);
  end if;
  -- Quien lo mandó se entera siempre, aunque esa alerta no le suene (monitoreo, administración) o ya esté cerrada.
  if e.actor_id is distinct from v_uid
     and not (v_rang and exists (select 1 from private.cover_alert_rows(e.site_id, private.shift_post(e.shift_id)) a
                                  cross join lateral private.alert_ring_audience(a.id) u where u = e.actor_id)) then
    perform private.push_enqueue(e.actor_id, e.company_id, 'alert',
      '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar a ' || v_site.name,
      v_why || '. Si al puesto le sigue faltando guarda, mande a otra persona.',
      'cover_cant:' || e.id::text, jsonb_build_object('site_id', e.site_id, 'shift_id', e.shift_id), interval '12 hours');
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision, p_accuracy_m real DEFAULT NULL::real, p_is_mocked boolean DEFAULT NULL::boolean, p_ticket text DEFAULT NULL::text, p_entry jsonb DEFAULT NULL::jsonb, p_clock jsonb DEFAULT NULL::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  cov public.shift_events%rowtype;
  v_name text;
  v_role text;
  v_dist real;
  v_radius int;
  v_inside boolean;
  -- La llave la tiene el servicio del teléfono, el que después dice si sigue ahí: con ella su silencio cuenta, y sin ella no se
  -- puede marcar sin ubicación (R17). El APK anterior no la manda (null): le vale solo con GPS adentro.
  v_no_gps boolean;
  v_entry text;            -- cómo entró con el QR de la entrada (null = aquí no aplica)
  v_tap timestamptz := (p_entry ->> 'at')::timestamptz;
  v_at timestamptz;
  v_sure boolean;          -- ¿esa hora es de fiar? (private.entry_at)
  v_eid uuid := coalesce((p_entry ->> 'id')::uuid, gen_random_uuid());
  v_photo text;
  v_scanned boolean;       -- marcó en la entrada (con el QR o con "No puedo leer el QR"): ese hecho se guarda aunque ya no cuente
  v_late text;             -- por qué ya no cuenta
  v_first uuid;            -- su cobertura, si había llegado antes de que mandaran a otro
  v_ask boolean := coalesce((p_entry ->> 'ask')::boolean, false);  -- la app pregunta primero: ¿basta el GPS o hay que escanear?
  v_app boolean := exists (select 1 from private.panic_tickets k where k.guard_id = v_uid and k.issued_at > now() - interval '30 days'
                              and k.token_hash = encode(extensions.digest(coalesce(p_ticket, ''), 'sha256'), 'hex'));
  v_key_msg constant text := 'La llegada no se marcó: no se pudo comprobar este teléfono. Revise su conexión y toque otra vez.';
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  -- A quien nunca mandaron a este turno se le contesta sin hacer esperar a nadie.
  if not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
    raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
  end if;
  -- (PR 213) El candado del sitio ANTES de leer quién cubre: todo lo que se decide abajo (¿sigue yendo esta persona?, ¿la
  -- cambiaron?, ¿ya terminó?) se decide con él en la mano.
  perform private.cover_arrive_lock(v_uid, p_shift);
  select e.* into cov from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
  -- El mismo envío otra vez (se cortó la señal antes de la respuesta): ya está anotado, solo falta su foto.
  if exists (select 1 from private.site_entry_scans x where x.id = v_eid and x.user_id = v_uid) then
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', (select x.photo_path from private.site_entry_scans x where x.id = v_eid));
  end if;
  -- Mandó una llave que ya no vale (venció o es de otra vez): que pida otra, antes de decidir si su llegada cuenta. Sin llave nadie notaría que
  -- el teléfono calló, y por eso no puede ganarle a quien mandaron después (R18).
  if p_ticket is not null and not v_app and private.cover_arrival_due(v_uid, p_shift) then
    return jsonb_build_object('ok', false, 'need_key', true, 'message', v_key_msg);
  end if;
  select t.at, t.sure into v_at, v_sure
    from private.entry_at(v_tap, p_clock, (select max(e.happened_at) from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid)) t;
  v_scanned := p_entry is not null and not v_ask and not coalesce(p_is_mocked, false) and not coalesce((p_entry ->> 'mocked')::boolean, false)
               and private.entry_mode(v_site.id, p_entry, v_at) in ('qr', 'no_qr');
  v_photo := case when coalesce((p_entry ->> 'photo')::boolean, false) then v_site.company_id::text || '/' || v_site.id::text || '/' || v_eid::text || '.jpg' end;

  -- Sin la llave del teléfono nadie sabría si se va (R17), y con una hora que no se puede comprobar no se sabe quién llegó primero.
  if v_scanned and v_app and v_sure and cov.covered_by is distinct from v_uid then
    v_first := private.cover_was_first(v_uid, p_shift, v_at);
  end if;

  -- Escaneó sin internet y, antes de que entrara el aviso, mandaron a otro, la cobertura terminó o cancelaron el turno.
  if v_first is not null then
    null;  -- ya estaba ahí: sigue cubriendo
  elsif cov.covered_by is distinct from v_uid or exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id) then
    if not v_scanned or not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
    end if;
    v_late := case when sh.cancelled then 'el turno ya estaba cancelado'
                   when cov.covered_by <> v_uid and not exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id)
                     then 'ya cubría ' || coalesce(cov.covered_by_name, 'otra persona')
                   else 'la cobertura ya había terminado' end;
  elsif exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id) then
    -- El GPS lo marcó antes de que entrara el escaneo: la hora en que escaneó también se guarda.
    if v_scanned then
      perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure);
    end if;
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', case when v_scanned then v_photo end);
  elsif sh.cancelled then
    if not v_scanned then
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '22023';
    end if;
    -- No cuenta aunque haya escaneado antes de la cancelación (Isaac, 22 dic): queda anotada con su hora.
    v_late := 'el turno ya estaba cancelado';
  elsif v_scanned and p_ticket is not null and not v_app then
    v_late := 'el turno había terminado hace más de un día';
  end if;
  if v_late is not null then
    select full_name into v_name from public.profiles where id = v_uid;
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure, v_late);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
           coalesce(v_name, 'Quien cubría') || ' marcó su llegada en la entrada a las ' || private.hora(v_site.company_id, v_at)
           || '. Su aviso entró a las ' || private.hora(v_site.company_id, now()) || ', cuando ' || v_late || '.'
      from public.alerts a
     where a.case_state <> 'closed' and (a.shift_id = p_shift and a.kind = 'quien_cubria_no_llego'
           or a.cover_event in (select e.id from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift));
    return jsonb_build_object('ok', true, 'late', true, 'photo_path', v_photo,
      'message', 'Su llegada de las ' || private.hora(v_site.company_id, v_at) || ' quedó registrada para la administración, pero ' || v_late || ': usted no está cubriendo el puesto. ' || private.cover_what_now(v_uid, not v_site.active));
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(v_site.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, v_site.lat, v_site.lng);

  -- El turno terminó hace más de un día: ya no se le da otra llave (arriba), y sin ella no se marca.
  if p_ticket is not null and not v_app then
    return jsonb_build_object('ok', false, 'message', v_key_msg);
  end if;
  v_no_gps := private.site_without_gps(v_site.id);
  v_inside := private.site_fix_inside(v_site.id, v_dist, p_accuracy_m, p_is_mocked);
  if v_inside is null and private.site_uses_entry_qr(v_site.id) then
    if v_ask and v_app and not coalesce(p_is_mocked, false) then
      return jsonb_build_object('ok', false, 'need_qr', true,
        'h', (select md5(q.code) from private.site_entry_qr q where q.site_id = v_site.id and q.replaced_at is null));
    end if;
    v_entry := private.entry_mode(v_site.id, p_entry, v_at);
    if v_entry = 'bad' then
      perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid, 'Escaneó un QR que no es el de la entrada: no se aceptó.',
        null, null, null, null, v_name, v_role, null, cov.id);
      return jsonb_build_object('ok', false, 'bad_qr', true, 'message', 'Este QR no es el de la entrada de este sitio.');
    end if;
  end if;

  if v_no_gps and v_app and v_inside is null and not coalesce(p_is_mocked, false) and not coalesce((p_entry ->> 'mocked')::boolean, false) then
    v_dist := null;  -- marcó con el QR o con el botón: no hay una ubicación que lo pruebe
  elsif v_inside is null then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada ' || case when p_is_mocked or (p_entry ->> 'mocked')::boolean then 'con una ubicación falsa' when v_no_gps then 'fuera de la app del teléfono' else 'sin GPS' end || ': no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'message', case
      when p_is_mocked or (p_entry ->> 'mocked')::boolean then 'Su teléfono está dando una ubicación falsa. Quite la app que la cambia e intente de nuevo.'
      when v_no_gps then 'Este sitio trabaja sin GPS: marque la llegada desde la app del teléfono.'
      else 'La llegada no se marcó: su teléfono no logra ubicarlo y este sitio exige GPS. Encienda la ubicación, salga a cielo abierto y toque otra vez. Si ya está en el puesto y sigue fallando, llame a la administración.' end);
  elsif not v_inside then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'distance_m', round(v_dist), 'radius_m', v_radius,
      'message', 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.');
  end if;

  if v_first is not null then
    -- Desde aquí la llegada ya vale: lo que se comprueba arriba (llave, ubicación, QR) es igual para todos.
    v_first := private.cover_keep(v_first, cov.id, v_at);
    select * into cov from public.shift_events where id = v_first;
    cov.happened_at := v_at;  -- esa fila nace ahora; la llegada es la del escaneo
  end if;
  if not private.cover_arrive_do(v_uid, p_shift, cov.id, v_dist, false, v_app,
                                 case when p_entry ? 'at' then greatest(v_at, cov.happened_at) else now() end, v_entry) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  if v_entry is not null then
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', v_entry, greatest(v_at, cov.happened_at), v_photo, p_entry, v_tap, v_sure);
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now(),
    'photo_path', case when v_entry is not null then v_photo end);
end $$;

create or replace function public.mark_arrival(p_shift uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_gname text;
  v_reason text := left(btrim(coalesce(p_reason, '')), 300);
  v_role text;
  v_mark uuid;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null
     or not (private.photo_manages_site(v_site.id) or private.monitor_company() = v_site.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  if length(v_reason) < 3 then
    raise exception 'Escribe el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if exists (select 1 from public.arrival_marks where shift_id = p_shift) then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  perform private.late_start_close(sh.guard_id, sh.site_id, now());
  -- La puerta única valida que el estado lo permita (si no, rechaza en español) y anota el hecho.
  insert into public.arrival_marks (company_id, site_id, shift_id, guard_id, guard_name, reason, marked_by, marked_name, marked_role)
  values (v_site.company_id, v_site.id, p_shift, sh.guard_id, v_gname, v_reason, v_uid, v_name, v_role)
  on conflict (shift_id) do nothing
  returning id into v_mark;
  perform private.shift_apply(p_shift, 'arrival', 'manual', now(), v_uid, v_reason, null, v_mark, null, null, v_name, v_role);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'arrival_marked', sh.guard_id,
          v_site.name || ' · ' || coalesce(v_gname, '') || ' · ' || v_reason);
end $$;

create or replace function public.shift_clock_review(p_shift uuid, p_decision text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_st jsonb;
  v_arr uuid;
  v_name text;
  v_role text;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  if p_decision not in ('accept', 'adjust') then
    raise exception 'Decisión no válida.' using errcode = '22023';
  end if;
  select e.id into v_arr from public.shift_events e
   where e.event = 'arrival' and (e.shift_id = p_shift or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
         and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at))
   order by case e.via when 'app' then 1 when 'handover' then 2 else 3 end, e.happened_at limit 1;
  if v_arr is null then
    raise exception 'Este turno no tiene llegada que revisar.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  perform private.shift_apply(p_shift, 'clock_review', 'manual', now(), v_uid,
                              case p_decision when 'accept' then 'Se aceptó la hora del teléfono' else 'Se usó la hora del servidor' end,
                              null, null, null, null, v_name, v_role, p_decision, v_arr);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_clock_review', sh.guard_id,
          v_site.name || ' · ' || case p_decision when 'accept' then 'hora del teléfono aceptada' else 'hora del servidor' end);
end $$;

create or replace function public.novelty_to_incident(p_id uuid, p_note text DEFAULT NULL::text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.site_log%rowtype;
  v_uid uuid := (select auth.uid());
  v_alert uuid;
  v_name text;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 300);
begin
  select * into v from public.site_log where id = p_id and category = 'novedad';
  if not found or not private.novelty_can_see(v.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
  if v_alert is not null then
    return v_alert;  -- ya era incidente: el mismo caso
  end if;
  select p.full_name into v_name from public.profiles p where p.id = v_uid;
  select x.id into v_alert from private.alert_open(
    p_kind => 'novedad_a_incidente', p_company_id => v.company_id, p_site_id => v.site_id, p_post_id => v.post_id,
    p_guard_id => (select p.id from public.profiles p where p.id = v.author_id and p.role = 'guard'), p_source => 'other',
    p_source_id => p_id, p_severity => 'orange', p_title => 'Novedad convertida en incidente',
    p_detail => left(v.body || coalesce(' · Nota: ' || v_note, ''), 500)) x;
  if v_alert is null then
    select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
    return v_alert;
  end if;
  update public.site_log set converted_at = now(), converted_by = v_uid where id = p_id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v.company_id, v_alert, v.site_id, v_uid, v_name, private.acting_role(v.site_id), 'timeline',
          left('Convertida en incidente por ' || coalesce(v_name, 'el personal') || coalesce(' · ' || v_note, ''), 600));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v.company_id, v_uid, 'novelty_to_incident', p_id::text);
  return v_alert;
end $$;

-- ───────────────────────── 3. En qué va el relevo de monitoreo ─────────────────────────
create or replace function public.monitor_relief_state()
returns jsonb
language sql
stable security definer
set search_path = ''
as $$
  -- Manda el último relevo. Pasadas 12 horas de su término ya no hay nada que decirle a nadie.
  select coalesce((
    select jsonb_build_object(
             'state', case when c.ended_at is not null then 'terminado'
                           when c.expires_at <= now() then 'vencio'
                           when not private.module_on(c.company_id, 'monitoreo') then 'modulo_apagado'
                           when private.user_role()::text is distinct from 'supervisor' then 'ninguno'
                           else 'vigente' end,
             'until', c.expires_at)
      from public.monitor_covers c
     where c.user_id = (select auth.uid())
       and least(c.expires_at, coalesce(c.ended_at, c.expires_at)) > now() - interval '12 hours'
     order by c.created_at desc, c.id
     limit 1), jsonb_build_object('state', 'ninguno'))
$$;
revoke all on function public.monitor_relief_state() from public, anon;
grant execute on function public.monitor_relief_state() to authenticated;
