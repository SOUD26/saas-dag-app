-- La falta la decide solo la administración (regla base 36). Paso 1 de 2: agrega; el 2 (20261230134300) pone el candado y borra lo viejo.
-- Diseño: docs/disenos/quien-decide-la-falta.md. Pruebas: supabase/tests/quien_decide_la_falta.sql y una_regla_un_dueno.sql.
--
-- Causa: public.case_close mezclaba terminar con la alerta (deja de sonar) y decidir si hubo falta: quien podía lo primero podía lo segundo.
-- "¿Quién decide la falta?" se contestaba en tres lugares (case_close, case_consequence_set y case_change). Ahora, en uno. Las dueñas:
--   private.fault_decides       quién puede decidir la falta
--   private.fault_undecided     si una alerta está por decidir (estaba escrito en cuatro funciones)
--   private.fault_left          cómo queda una alerta por decidir
--   private.alert_case_sync     que ninguna falta se termine sin decidirla, sea cual sea la pantalla
--   private.ended_by_person_at  desde cuándo una persona la dio por terminada
--   private.fault_hears         si el guarda puede dar su versión (antes, solo con la falta ya puesta)
--   private.fault_reports       qué se reportó
-- Primero las que leen y al final el cierre: nada queda por decidir antes de que todas sepan leerlo. No toma la tabla de alertas.
-- El candado (private.alert_case_sync) va en el 2: un cierre que ya empezó sigue con su texto viejo, y con el candado puesto quedaría a medias.
-- private.closed_by_person y private.fault_to_decide siguen aquí para lo que ya empezó.
-- barrera: quita líneas de private.alert_status: la condición de "por decidir" la contesta private.fault_undecided
-- barrera: quita líneas de private.alert_is_case: la condición de "por decidir" la contesta private.fault_undecided
-- barrera: quita líneas de private.alert_group: la que ya tiene guarda y falta decidir la contesta private.alert_status, que pregunta a private.fault_undecided
-- barrera: quita líneas de private.outside_to_case: la condición de "por decidir" la contesta private.fault_undecided
-- barrera: quita líneas de private.post_no_shift_tick: quién la terminó y a qué hora lo contesta private.ended_by_person_at
-- barrera: quita líneas de public.case_consequence_set: el supervisor ya no pone la primera consecuencia; quién decide lo contesta private.fault_decides
-- barrera: quita líneas de public.fault_reply: si puede dar su versión lo contesta private.fault_hears
-- barrera: quita líneas de public.guard_faults: cuáles se muestran lo contesta private.fault_hears
-- barrera: quita líneas de public.guard_alert_threads: si está por decidir lo contesta private.fault_undecided
-- ───────────────────────── 1. El registro acepta "reported" ─────────────────────────
-- Espera 2 segundos como mucho. Si está ocupada se suelta y se reintenta, para que nada se quede formado detrás de la publicación.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  for i in 1..10 loop
    begin
      perform set_config('lock_timeout', '2s', true);
      alter table public.alert_case_events drop constraint alert_case_events_kind_check;
      alter table public.alert_case_events add constraint alert_case_events_kind_check
        check (kind in ('closed', 'escalated', 'auto_escalated', 'reopened', 'changed', 'auto_closed', 'peer_coming', 'reported'));
      exit;
    exception when lock_not_available then
      if i = 10 then
        raise exception 'El registro de casos siguió ocupado después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
      end if;
      raise notice 'Tabla ocupada, intento % de 10', i;
    end;
    perform pg_sleep(3);
  end loop;
  perform set_config('lock_timeout', v_antes, true);
end $$;

-- ───────────────────────── 2. Las dueñas ─────────────────────────
create function private.fault_undecided(a public.alerts) returns boolean language sql immutable set search_path to '' as $function$
  -- ¿Está por decidir? Hay una posible falta, el problema ya terminó (o alguien ya tiene el puesto) y nadie la ha decidido.
  select a.review_pending and a.case_state <> 'closed' and a.reviewed_at is null and (a.resolved_at is not null or a.attend_state is not distinct from 'cumplido')
$function$;
-- alert_status la llama con los permisos de quien mira la pantalla: por eso authenticated la puede correr, como a ella.
revoke all on function private.fault_undecided(public.alerts) from public, anon, service_role;
grant execute on function private.fault_undecided(public.alerts) to authenticated;

create function private.ended_by_person_at(a public.alerts) returns timestamptz language sql immutable set search_path to '' as $function$
  -- Desde cuándo una persona la dio por terminada: la cerró, la reportó o la dio por vista. Si la terminó el sistema, nada, aunque después la decida alguien.
  select case when a.resolved_by is not null then a.resolved_at end
$function$;
revoke all on function private.ended_by_person_at(public.alerts) from public, anon, authenticated, service_role;

create function private.fault_decides(a public.alerts, p_outcome text) returns boolean language sql stable security definer set search_path to '' as $function$
  -- ¿Quien pregunta puede decidir este resultado? La falta la decide solo la administración (regla base 36). Los demás cierran lo que no tiene falta de por medio.
  select private.is_admin_of(a.company_id) or coalesce(p_outcome = 'justified', false) and a.suggested_fault is null
$function$;
revoke all on function private.fault_decides(public.alerts, text) from public, anon, authenticated, service_role;

create function private.fault_hears(a public.alerts) returns text language sql stable security definer set search_path to '' as $function$
  -- ¿Se le oye al guarda en esta alerta? 'pending': falta decidir. 'decided': ya tuvo una falta. 'cleared': una persona decidió que no la hubo; una versión
  -- que venía en camino no se pierde. Nada: no hay de qué dar versión.
  select case when a.guard_id is null then null
              when private.fault_undecided(a) then 'pending'
              when exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault') then 'decided'
              when a.case_state = 'closed' and a.closed_by is not null and a.suggested_fault is not null then 'cleared' end
$function$;
revoke all on function private.fault_hears(public.alerts) from public, anon, authenticated, service_role;

create function private.fault_reports(a public.alerts) returns table (id uuid, name text, role text, at timestamptz, fault text, note text) language sql stable security definer set search_path to '' as $function$
  -- Lo que reportó cada persona desde que se abrió la alerta, en orden.
  select e.id, e.actor_name, e.actor_role, e.created_at, e.fault_type, e.note
    from public.alert_case_events e
   where e.alert_id = a.id and e.kind = 'reported'
     and e.created_at > coalesce((select max(o.created_at) from public.alert_case_events o where o.alert_id = a.id and o.kind = 'reopened'), '-infinity')
   order by e.created_at, e.id
$function$;
revoke all on function private.fault_reports(public.alerts) from public, anon, authenticated, service_role;

create function private.alert_card_fault(a public.alerts) returns jsonb language sql stable security definer set search_path to '' as $function$
  -- Lo que la tarjeta dice de la falta: si quien mira la decide, si está por decidir, lo que reportó cada persona y lo que dice el guarda. Su versión, y si
  -- la dio, solo a quien ya la podía leer (private.is_fault_reply_recipient).
  select jsonb_build_object('fault', jsonb_build_object(
    'decides', private.fault_decides(a, 'fault'), 'clears', private.fault_decides(a, 'justified'), 'pending', private.fault_undecided(a), 'looks', a.suggested_fault,
    'reports', case when private.fault_undecided(a) then (
      select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'at', private.hora(a.company_id, p.at), 'fault', p.fault, 'note', p.note) order by p.at, p.id), '[]'::jsonb)
        from private.fault_reports(a) p) end)
    || case when private.fault_hears(a) = 'pending' and private.is_fault_reply_recipient(a.id) then jsonb_build_object(
      'guard', (select p.full_name from public.profiles p where p.id = a.guard_id),
      'said', (select coalesce(jsonb_agg(jsonb_build_object('at', private.hora(a.company_id, m.created_at), 'body', m.body) order by m.created_at, m.id), '[]'::jsonb)
                 from public.alert_messages m where m.alert_id = a.id and m.kind = 'fault_reply')) else '{}'::jsonb end)
$function$;
-- public.alert_card la llama con los permisos de quien mira la pantalla.
revoke all on function private.alert_card_fault(public.alerts) from public, anon, service_role;
grant execute on function private.alert_card_fault(public.alerts) to authenticated;

create function private.fault_left(a public.alerts, p_note text, p_by uuid) returns public.alerts language plpgsql stable security definer set search_path to '' as $function$
begin
  -- Cómo queda una alerta por decidir. [p_by] es la persona que lo vio; nadie = el sistema. No escribe nada: contesta la alerta como debe quedar.
  if private.fault_undecided(a) then return a; end if;  -- la hora y el nombre son los del primero
  a.review_pending := true;
  if a.resolved_at is not null then
    null;  -- quien lo trae ya dijo cuándo terminó
  elsif p_by is null and a.case_state = 'escalated' then
    null;  -- la tiene la administración y otro tiene el puesto: sigue abierta para lo que pase ahí. Que está cubierto lo anota private.alert_commit
  else
    a.resolved_at := now(); a.resolved_by := p_by; a.resolved_note := left(p_note, 300);
    a.resolved_name := case when p_by is null then 'Sistema' else (select p.full_name from public.profiles p where p.id = p_by) end;
  end if;
  return a;
end $function$;
revoke all on function private.fault_left(public.alerts, text, uuid) from public, anon, authenticated, service_role;

create function private.fault_report(p_alert uuid, p_note text, p_fault text default null, p_who text default null, p_by uuid default null)
 returns void language plpgsql security definer set search_path to '' as $function$
declare
  a public.alerts%rowtype;
  x public.alerts%rowtype;
  v_role text;
  v_name text;
begin
  -- Deja una alerta por decidir. [p_by]: la persona que la reporta; sin ella es el sistema, y [p_who] es quien ya tiene el puesto.
  -- [p_fault]: la falta que parece. Si la reporta una persona y no la dice, cree que no fue falta. No decide, no avisa a nadie y no suena.
  select * into a from public.alerts where id = p_alert for no key update;
  if a.id is null or a.case_state = 'closed' or a.reviewed_at is not null then return; end if;
  if p_by is null and (a.resolved_at is not null or private.fault_undecided(a)) then return; end if;
  a.suggested_fault := coalesce(a.suggested_fault, p_fault);
  x := private.fault_left(a, p_note, p_by);
  update public.alerts
     set suggested_fault = x.suggested_fault, review_pending = x.review_pending, resolved_at = x.resolved_at, resolved_by = x.resolved_by,
         resolved_name = x.resolved_name, resolved_note = x.resolved_note
   where id = a.id;
  if p_by is null then
    if a.case_state = 'escalated' then perform private.alert_commit('cubierto', a.id, p_note => p_who); end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when a.case_state = 'escalated' then 'timeline' else 'resolved' end,
            case when a.case_state = 'escalated' then p_note else 'Caso resuelto · ' || p_note end);
    return;
  end if;
  v_role := public.alert_view_role(a);
  select p.full_name into v_name from public.profiles p where p.id = p_by;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name, actor_role, fault_type, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'reported', p_by, v_name, v_role, p_fault, p_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, p_by, v_name, v_role, 'reported',
          left(case when p_fault is null then 'Reportó: cree que no fue falta' else 'Reportó una posible falta' end || ' · ' || p_note || ' · La administración decide.', 600));
end $function$;
revoke all on function private.fault_report(uuid, text, text, text, uuid) from public, anon, authenticated, service_role;

-- ───────────────────────── 3. Quien lee "por decidir" ─────────────────────────
CREATE OR REPLACE FUNCTION private.alert_status(a alerts)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when a.case_state = 'closed' then 'cerrada'
    when private.fault_undecided(a) then 'por_decidir'
    when a.reviewed_at is not null or a.resolved_at is not null then 'resuelta'
    when private.alert_cause_over(a) then 'volvio_sola'
    when a.attend_state in ('en_sitio', 'cumplido') then 'en_sitio'
    when a.attend_state = 'tarde' then 'tomada_vencida'
    -- En un pánico "Entendido" también se anota como tomada, y no es alguien que va.
    when a.attend_state in ('en_camino', 'a_distancia') or a.attend_state = 'tomada' and (a.source <> 'panic' or a.response_kind = 'on_way') then 'tomada'
    when a.source <> 'panic' and a.severity = 'yellow' then 'cuando_se_pueda'
    else 'nueva'
  end
$function$;

CREATE OR REPLACE FUNCTION private.alert_is_case(a alerts)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select a.case_state = 'escalated'
      or private.fault_undecided(a)
      or (a.case_state = 'closed' and a.fault_type is not null)
$function$;

CREATE OR REPLACE FUNCTION private.alert_group(a alerts)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case s.st
    when 'por_decidir' then 'por_decidir'
    when 'volvio_sola' then 'volvio_sola'
    when 'tomada' then 'en_curso'
    when 'en_sitio' then 'en_curso'
    when 'tomada_vencida' then 'actuar_ya'
    when 'nueva' then case when private.alert_owner(a) = 'admin' or a.severity <> 'orange' then 'actuar_ya' else 'hoy' end
    when 'cuando_se_pueda' then case when private.alert_owner(a) = 'admin' then 'actuar_ya' else 'cuando_se_pueda' end
  end
  from (select private.alert_status(a) as st) s
$function$;

CREATE OR REPLACE FUNCTION public.supervisor_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
         where a.site_id = s.id and private.alert_color(a) in ('red', 'orange')
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not private.fault_undecided(a)
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'pending_red', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero_rojo), 0) from private.alert_counts(s.company_id, r.papel, (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and private.alert_color(a) = 'red'
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not private.fault_undecided(a)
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
end $function$;

CREATE OR REPLACE FUNCTION public.alert_card(a alerts)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_motor boolean := private.new_alert_engine(a.company_id);
  v_closed boolean := a.case_state = 'closed';
  v_group text;
  v_post text;
  v_rings boolean;
begin
  if not v_closed then
    v_group := private.alert_group(a);
    if v_group is not null and a.post_id is not null and a.source in ('relief', 'late_start') then
      select private.alert_post_name(x.id) into v_post from public.alerts x where x.id = a.id;
    end if;
    -- Solo importa cuando ya subió: al supervisor y a monitoreo les sigue sonando, así que la siguen viendo roja. Un pánico
    -- sin atender nunca se les pone gris (su alarma la lleva panic_events).
    if v_motor and a.case_state = 'escalated' then
      v_rings := case when a.source = 'panic' then v_group = 'actuar_ya'
                      else private.alert_unattended(a) end;
    end if;
  end if;
  return jsonb_build_object(
    'group', case when v_motor then v_group end,
    'color', case when v_motor then private.alert_group_color(v_group, v_closed)
                  else case private.alert_color(a) when 'red' then 'rojo' when 'orange' then 'naranja' when 'yellow' then 'amarillo' when 'gray' then 'gris' else 'verde' end end,
    'post', v_post,
    'rings', coalesce(v_rings, false))
    || private.alert_kind_card(a) || private.alert_card_fault(a)
    || case when v_closed or a.source = 'panic' then '{}'::jsonb else private.alert_card_who(a) end;
end $function$;

CREATE OR REPLACE FUNCTION public.guard_alert_threads()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(t order by (t ->> 'unread')::boolean desc, t ->> 'last_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'title', al.title,
      'case_no', al.case_no,
      'created_at', al.created_at,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'resolved_at', case when not u.pending then al.resolved_at end,
      -- Lo que le reportan lo ve en "Mis faltas" (public.guard_faults), sin el nombre de quien lo hizo; aquí, lo que se decidió.
      'resolved_name', case when not u.pending then case when al.closed_by is null then al.resolved_name else al.closed_name end end,
      'resolved_note', case when not u.pending then case when al.closed_by is null then al.resolved_note else al.case_note end end,
      'case_state', al.case_state,
      'case_outcome', case when al.case_state = 'closed' then al.case_outcome end,
      'fault_type', case when al.case_state = 'closed' then al.fault_type end,
      'last_at', (select max(m.created_at) from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system' and m.kind <> 'reported'),
      'unread', exists (select 1 from public.alert_messages m
                         where m.alert_id = al.id and m.author_role not in ('guard', 'system') and m.kind <> 'reported'
                           and m.created_at > coalesce(al.guard_read_at, '-infinity'::timestamptz)),
      'messages', (select jsonb_agg(jsonb_build_object('role', m.author_role, 'name', m.author_name,
                                                       'kind', m.kind, 'body', m.body, 'at', m.created_at)
                                    order by m.created_at)
                     from public.alert_messages m
                    where m.alert_id = al.id and m.author_role <> 'system' and m.kind <> 'reported')
    ) as t
    from public.alerts al
    cross join lateral (select private.fault_undecided(al) as pending) u
    where al.guard_id = (select auth.uid())
      and al.created_at > now() - interval '7 days'
      and (al.resolved_at is null or al.resolved_at > now() - interval '7 days')
      and exists (select 1 from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system' and m.kind <> 'reported')
    order by al.created_at desc
    limit 20
  ) x
$function$;


CREATE OR REPLACE FUNCTION public.case_files(p_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_to timestamp with time zone DEFAULT NULL::timestamp with time zone, p_limit integer DEFAULT 800)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(t order by t ->> 'created_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', al.id, 'case_no', al.case_no, 'title', al.title, 'severity', al.severity, 'source', al.source,
      'created_at', al.created_at,
      'site_id', al.site_id, 'site_name', s.name,
      'guard_id', al.guard_id, 'guard_name', g.full_name,
      'case_state', al.case_state, 'case_outcome', al.case_outcome, 'fault_type', al.fault_type,
      'suggested_fault', al.suggested_fault, 'review_pending', al.review_pending,
      'undecided', private.fault_undecided(al),
      'case_note', al.case_note,
      'closed_at', al.closed_at, 'closed_name', al.closed_name, 'closed_role', al.closed_role,
      'escalated_at', al.escalated_at, 'escalated_auto', al.escalated_auto, 'escalated_name', al.escalated_name,
      'first_response_at', al.first_response_at, 'first_response_name', al.first_response_name,
      'first_response_role', al.first_response_role,
      -- Para decir por qué subió: lo decide una persona, o nadie la atendió (AlertReturn.needsPerson).
      'alert_return_card', case when al.case_state = 'escalated' then private.alert_return_data(al.id) end,
      'reopen_count', al.reopen_count, 'resolved_at', al.resolved_at,
      'cons_kind', c.kind, 'cons_state', c.state
    ) as t
    from public.alerts al
    left join public.sites s on s.id = al.site_id
    left join public.profiles g on g.id = al.guard_id
    left join public.case_consequences c on c.alert_id = al.id and c.state <> 'void'
                                        and (private.is_admin_of(al.company_id)
                                             or private.supervisor_sees_alert(al))
    where al.created_at >= coalesce(p_from, now() - interval '30 days')
      and al.created_at <= coalesce(p_to, now())
      and (private.is_admin_of(al.company_id)
           or private.supervisor_sees_alert(al)
           or private.monitor_company() = al.company_id)
    order by al.created_at desc
    limit least(coalesce(p_limit, 800), 2000)
  ) x
$function$;

-- ───────────────────────── La versión del guarda, antes de decidir ─────────────────────────
CREATE OR REPLACE FUNCTION private.fault_replies_left(p_alert uuid, p_guard uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select greatest(0, 3 - (select count(*)::int from public.alert_messages m
                           where m.alert_id = p_alert and m.author_id = p_guard and m.kind = 'fault_reply'
                             -- Tres antes de decidir y tres después de cada decisión (cerrar o cambiar el resultado); reabrir no es decidir.
                             and m.created_at >= coalesce((select max(e.created_at) from public.alert_case_events e
                                                            where e.alert_id = p_alert and e.outcome is not null), '-infinity')))
$function$;

CREATE OR REPLACE FUNCTION public.guard_faults()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(t order by t ->> 'recorded_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'case_no', al.case_no,
      'title', al.title,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'alert_at', al.created_at,
      'status', case when al.case_state = 'closed' and al.case_outcome = 'fault' then 'active'
                     when al.case_state = 'closed' then 'annulled' else 'review' end,
      'pending', u.pending,
      'fault_type', case when u.pending then al.suggested_fault else coalesce(al.fault_type,
                    (select e.fault_type from public.alert_case_events e
                      where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at desc limit 1)) end,
      'note', case when al.case_state = 'closed' then al.case_note when u.pending then u.note end,
      'recorded_at', case when u.pending then u.at else (select min(e.created_at) from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault') end,
      -- De una por decidir no se le dice quién la reportó, solo su rol (regla base 36).
      'recorded_by', case when not u.pending then (select e.actor_name from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at limit 1) end,
      'recorded_role', case when u.pending then u.role else (select e.actor_role from public.alert_case_events e
                         where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at limit 1) end,
      'reports', case when u.pending then coalesce((select jsonb_agg(jsonb_build_object('role', p.role, 'at', p.at, 'fault', p.fault, 'note', p.note) order by p.at, p.id)
                                                      from private.fault_reports(al) p), '[]'::jsonb) end,
      'replies_left', private.fault_replies_left(al.id, al.guard_id),
      'changed_at', al.changed_at,
      'changed_by', al.changed_name,
      'change_reason', al.change_reason,
      'consequence', (select jsonb_build_object(
                        'kind', c.kind, 'note', c.note, 'state', c.state,
                        'damage_description', c.damage_description, 'damage_amount', c.damage_amount,
                        'decided_name', c.decided_name, 'decided_role', c.decided_role, 'decided_at', c.decided_at,
                        'answered_at', c.answered_at, 'guard_comment', c.guard_comment)
                        from public.case_consequences c where c.alert_id = al.id and c.state <> 'void'),
      'replies', coalesce((select jsonb_agg(jsonb_build_object('body', m.body, 'at', m.created_at) order by m.created_at)
                             from public.alert_messages m where m.alert_id = al.id and m.kind = 'fault_reply'), '[]'::jsonb)
    ) as t
    from public.alerts al
    -- El primer reporte de una por decidir; si no lo hay, lo que anotó quien la dio por vista en otra pantalla (la app dice "Supervisión"), o el sistema.
    cross join lateral (
      select private.fault_undecided(al) as pending, coalesce(p.role, case when private.ended_by_person_at(al) is null then 'system' else 'staff' end) as role, coalesce(p.at, al.resolved_at, al.attend_since) as at,
             case when p.id is null then coalesce(al.resolved_note, al.attend_note) else p.note end as note
        from (select 1) x left join lateral (select * from private.fault_reports(al) f order by f.at, f.id limit 1) p on true) u
    where al.guard_id = (select auth.uid())
      and private.fault_hears(al) in ('pending', 'decided')
    order by al.created_at desc
    limit 200
  ) x
$function$;

CREATE OR REPLACE FUNCTION public.fault_reply(p_alert_id uuid, p_body text, p_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  v_hears text;
  v_site text;
  u uuid;
begin
  if v_body is null or length(v_body) < 3 then
    raise exception 'escribe tu versión' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_hears := private.fault_hears(a);
  if v_hears is null then
    raise exception 'este caso no tiene una falta por decidir ni registrada' using errcode = '22023';
  end if;
  -- La cola del teléfono puede repetir el envío: el mismo mensaje no cuenta dos veces.
  if exists (select 1 from public.alert_messages m where m.id = v_msg) then return; end if;
  if private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception '%', case when v_hears = 'pending' then 'ya dio su versión 3 veces (es el máximo). La administración ya la tiene y podrá responder otra vez cuando decida'
                              else 'ya dio su versión 3 veces en esta falta (es el máximo)' end using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  -- Mientras falta decidir no le avisa al teléfono de nadie: la administración la lee en el caso (decidir no suena ni urge, regla base 36).
  if v_n = 0 or v_hears <> 'decided' then return; end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'El guarda dio su versión de una falta: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || left(v_body, 120),
        'fault_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'fault_reply push: %', sqlerrm;
  end;
end $function$;

CREATE OR REPLACE FUNCTION private.alert_case_auto_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_note text;
begin
  if new.case_state = 'closed' and new.closed_role = 'system'
     and (tg_op = 'INSERT' or old.case_state <> 'closed') then
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role,
                                          outcome, note)
    values (new.company_id, new.id, new.site_id, new.guard_id, 'auto_closed', 'Sistema', 'system',
            'justified', new.case_note);
  end if;
  -- Quedó por decidir: se le avisa al guarda para que dé su versión antes (regla base 36). Una vez por alerta y por reapertura, venga del camino que venga.
  if private.fault_undecided(new) and (tg_op = 'INSERT' or not private.fault_undecided(old))
     and exists (select 1 from public.profiles p where p.id = new.guard_id and p.active) then
    v_note := coalesce(new.resolved_note, new.attend_note);
    perform private.push_enqueue(new.guard_id, new.company_id, 'alert_response', 'Le reportaron algo por revisar',
      new.title || coalesce(' · ' || (select s.name from public.sites s where s.id = new.site_id), '')
        || coalesce('. «' || case when length(v_note) > 90 then rtrim(left(v_note, 89)) || '…' else v_note end || '»', '')
        || '. Todavía no es una falta: toque para dar su versión antes de que la administración decida.',
      'fault_pending:' || new.id::text || ':' || coalesce(new.reopen_count, 0)::text,
      jsonb_build_object('site_id', new.site_id, 'alert_id', new.id), interval '12 hours');
  end if;
  return null;
end $function$;

-- ───────────────────────── 4. Quien lee la hora en que una persona la terminó ─────────────────────────
CREATE OR REPLACE FUNCTION private.closed_alert_note(p_alert uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when a.source <> 'presence' then coalesce(a.resolved_name, 'Una persona') || case when k.reported then ' la reportó como posible falta a las ' else ' la cerró a las ' end || k.at || ' y el puesto sigue sin guarda. '
              when k.reported then 'Se reportó como posible falta a las ' || k.at || ' y la condición sigue. '
              when a.case_outcome = 'fault' then 'Se cerró como falta a las ' || k.at || ' y la condición sigue. '
              else 'La justificación de las ' || k.at || ' venció y la condición sigue. ' end
    from public.alerts a
   -- Quien la terminó no es quien la decidió, o nadie la ha decidido: esa persona la reportó.
   cross join lateral (select private.hora(a.company_id, private.ended_by_person_at(a)) as at, a.resolved_by is distinct from a.closed_by as reported) k
   where a.id = p_alert
$function$;

CREATE OR REPLACE FUNCTION private.post_return_text(c alerts)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when b.event_id is null then k.place || ' sigue sin guarda y nadie va en camino. ' || k.closer || k.did || k.at || '. Mande a alguien.'
    when b.broken_at <= private.ended_by_person_at(c) then
      k.place || ' sigue sin guarda. ' || case when b.asked_eta is not null and b.broken_why in ('pide', 'cambio')
        then b.name || ' pidió llegar a las ' || private.hora(c.company_id, b.asked_eta) || ' y nadie ha decidido. ' || k.closer || k.did || k.at
             || '. Decida: esperar a ' || b.name || ' o mandar a otra persona.'
        else k.closer || k.did || k.at || ' y nadie va en camino. Mande a alguien.' end
    when b.broken_why = 'hora' then b.name || ' iba a llegar a ' || k.place || ' a las ' || private.hora(c.company_id, b.till) || ' y no llegó. ' || k.had || ' Mande a alguien o llame.'
    when b.broken_why = 'no_puede' then b.name || ' avisó que no puede llegar a ' || k.place || '. Motivo: ' || coalesce(b.note, 'no lo dijo') || '. ' || k.had || ' Mande a alguien.'
    when b.broken_why = 'sin_poder' then b.name || ' ya no puede ir a ' || k.place || ': ' || coalesce(b.note, 'su cuenta está desactivada') || '. ' || k.had || ' Mande a alguien.'
    else private.commit_ask_text(b.event_id, null, coalesce(w.name, b.name), b.name, coalesce(w.till, b.till), b.asked_eta, b.note, b.by_name, k.place) || ' ' || k.had end
    from (select coalesce((select sp.name from public.site_posts sp where sp.id = c.post_id), 'El puesto') as place,
                 coalesce(c.resolved_name, 'Una persona') as closer, h.at,
                 case when h.reported then ' reportó esta alerta como posible falta a las ' else ' cerró esta alerta a las ' end as did,
                 coalesce(c.resolved_name, 'Una persona') || case when h.reported then ' había reportado esta alerta como posible falta a las '
                                                                  else ' había cerrado esta alerta a las ' end || h.at || '.' as had
            from (select private.hora(c.company_id, private.ended_by_person_at(c)) as at, c.resolved_by is distinct from c.closed_by as reported) h) k
    left join lateral (select x.*, e.actor_name as by_name, e.shift_id, e.happened_at from private.post_broken(c.site_id, c.post_id, c.created_at) x
                         join public.shift_events e on e.id = x.event_id) b on true
    -- Al que reemplazó, si fue un cambio: su nombre y la hora que había prometido.
    left join lateral (select p.name, p.till from public.shift_events e cross join lateral private.cover_promise(e.id) p
                        where b.broken_why = 'cambio' and e.event = 'covered' and e.shift_id = b.shift_id and e.happened_at < b.happened_at
                        order by e.happened_at desc limit 1) w on true
$function$;

CREATE OR REPLACE FUNCTION private.post_closed_case(p_post uuid, p_guard uuid DEFAULT NULL::uuid)
 RETURNS alerts
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select x from (select a.* from public.alerts a
                  where a.post_id = p_post and a.source in ('relief', 'late_start') and a.created_at > now() - interval '30 days'
                    and private.case_post_empty(a)
                  order by a.created_at desc, a.id desc limit 1) z
    join public.alerts x on x.id = z.id
   where private.ended_by_person_at(x) is not null and x.attend_state is distinct from 'cumplido'
     and not private.post_manned_since(p_post, coalesce(p_guard, x.guard_id), private.ended_by_person_at(x))
$function$;

CREATE OR REPLACE FUNCTION private.outside_justified(p_guard uuid, p_post uuid, p_since timestamp with time zone)
 RETURNS alerts
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a from public.alerts a join public.site_posts sp on sp.id = p_post and sp.site_id = a.site_id
   where a.source = 'presence' and a.guard_id = p_guard and private.alert_kind(a) = 'fuera_del_puesto' and a.created_at >= p_since
     and a.case_outcome = 'justified' and private.ended_by_person_at(a) is not null
   order by private.ended_by_person_at(a) desc limit 1
$function$;

CREATE OR REPLACE FUNCTION private.post_empty_check(p_post uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  c public.alerts%rowtype;
  v_closed public.alerts%rowtype;  -- la que terminó una persona con el problema vivo
  v_just public.alerts%rowtype;
  b record;
  p record;
  v_rel uuid;
  v_key uuid;
  v_kind text;
  v_detail text;
  v_new boolean;
begin
  select * into e from private.post_empty(p_post);
  c := private.post_empty_case(p_post);
  if e.reason is null then
    if c.id is not null then perform private.post_guard_back(p_post, c); end if;
    return false;
  end if;
  select sp.id, sp.site_id, st.company_id into p from public.site_posts sp join public.sites st on st.id = sp.site_id
   where sp.id = p_post;
  if not found then return false; end if;
  v_kind := case when private.site_unguarded(p.site_id) then 'sitio_sin_guarda' else 'puesto_sin_guarda' end;
  if c.id is not null then
    perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
       from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
    -- Ya tiene su alerta: si suena, a quién y si alguien la lleva lo deciden sus dueñas. Aquí solo si cambió cuántos quedan en el sitio.
    if c.kind <> v_kind and 'sitio_sin_guarda' in (c.kind, v_kind) then
      perform private.alert_fact(c.id, v_kind, 'Puesto sin guarda', e.detail || case when v_kind = 'sitio_sin_guarda' then ' No queda ningún guarda en el sitio.' else '' end);
    end if;
    return false;
  end if;
  if e.reason = 'gone' then v_just := private.outside_justified(e.guard_id, p_post, e.since); end if;
  if e.alert_at > now()
     -- El supervisor justificó esta misma salida ("hace una ronda por la calle"): vale el plazo del sitio, igual que si cerrara la roja.
     or e.reason = 'gone' and private.ended_by_person_at(v_just) + make_interval(mins => private.closed_alert_minutes(v_just.site_id)) > now() then
    return false;
  end if;

  -- El candado de submit_handover y duty_end. Si alguien está recibiendo ahora mismo, se mira en la próxima vuelta.
  if not private.posts_lock(array[p_post], false) then return false; end if;
  select * into e from private.post_empty(p_post);
  if e.reason is null then return false; end if;
  v_detail := e.detail || case when v_kind = 'sitio_sin_guarda' then ' No queda ningún guarda en el sitio.' else '' end;

  v_closed := private.post_closed_case(p_post, e.guard_id);
  if exists (select 1 from private.post_on_way(p.site_id, p_post) o where not o.late)
     -- Alguien va a tiempo y este puesto ya tuvo su alerta: la cerrada lo espera a él, y una abierta ya lo dice. Sin ninguna de las dos, el
     -- puesto quedó vacío antes de que llegara quien iba: ese hecho es nuevo y suena, porque quien va cuenta al llegar (R17).
     and (v_closed.id is not null
          or exists (select 1 from public.alerts a where a.post_id = p_post and a.source in ('relief', 'late_start') and private.relief_case_open(a)
                        and a.attend_how = 'cubre' and private.alert_hold(a) is not null)) then
    return false;
  end if;
  -- Quien iba no cumplió y todavía no está escrito: lo escribe private.alert_commit, sube el paso y vuelve a llamar aquí.
  if v_closed.id is not null and exists (select 1 from private.post_on_way(p.site_id, p_post) o left join public.shift_cover_eta t on t.event_id = o.event_id
                                          where o.late and t.broken_at is null) then
    return false;
  end if;
  if v_closed.id is not null then
    -- Cerrarla vale los minutos del sitio, salvo que después quien iba no haya cumplido: entonces vuelve ya.
    select * into b from private.post_broken(p.site_id, p_post, private.ended_by_person_at(v_closed));
    if b.event_id is null and now() < private.ended_by_person_at(v_closed) + make_interval(mins => private.closed_alert_minutes(p.site_id)) then return false; end if;
    v_detail := private.post_return_text(v_closed);
    v_rel := v_closed.id;
  end if;
  v_rel := coalesce(v_rel, v_just.id);
  -- La misma ausencia ya tuvo su alerta y esa terminó, o el guarda volvió y se fue otra vez con el caso abierto: la siguiente lleva otra
  -- llave, una por cada vez. Con el caso abierto, alert_one_case la suma a él.
  v_key := e.key;
  loop
    c := private.relief_case(v_key);
    exit when c.id is null;
    v_key := md5(v_key::text || '|' || c.id::text || '|' || coalesce(extract(epoch from coalesce(c.closed_at, c.reviewed_at, c.resolved_at))::bigint::text, ''))::uuid;
  end loop;

  perform private.alert_open(
    p_kind => v_kind, p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p_post,
    p_guard_id => case when e.reason <> 'cover' then e.guard_id end, p_source => 'relief', p_source_id => v_key,
    p_severity => 'red', p_title => 'Puesto sin guarda',
    p_detail => case when v_closed.id is null then coalesce(private.closed_alert_note(v_rel), '') else '' end || v_detail,
    p_related_alert_id => v_rel);
  v_new := found;
  c := private.relief_case(v_key);  -- la nueva, o el caso abierto del puesto al que se sumó (alert_one_case)
  if c.id is null then return false; end if;
  if not v_new and v_rel is not null then
    update public.alerts set related_alert_id = v_rel where id = c.id and id <> v_rel and related_alert_id is null;
  end if;
  perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
     from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
  return true;
end $function$;

CREATE OR REPLACE FUNCTION private.post_no_shift_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  v_prev public.alerts%rowtype;
  v_n int := 0;
begin
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = 'Resuelta sola: alguien recibió el puesto, empezó un turno cargado o el puesto dejó de pedir guardas.'
   where a.source = 'other' and a.kind = 'puesto_sin_turno' and private.relief_case_open(a)
     and not private.post_no_shift(a.post_id, now());
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id, st.name as site_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active and st.status = 'approved'
      join public.companies c on c.id = st.company_id and c.active
     where sp.active and private.post_hours_now(sp.id) and private.post_hours_now(sp.id, now() - interval '15 minutes')
       and private.post_no_shift(sp.id, now()) and private.post_no_shift(sp.id, now() - interval '15 minutes')
       -- Ya tiene otro caso que lo dice (el turno que nadie inició).
       and not exists (select 1 from public.alerts a where a.post_id = sp.id and a.source in ('relief', 'late_start') and private.relief_case_open(a))
  loop
    select a.* into v_prev from public.alerts a
     where a.site_id = p.site_id and a.post_id = p.id and a.source = 'other' and a.kind = 'puesto_sin_turno'
     order by a.created_at desc, a.id desc limit 1;
    continue when v_prev.id is not null and (private.relief_case_open(v_prev)
                                             or private.ended_by_person_at(v_prev) > now() - interval '24 hours');
    perform private.alert_open(
      p_kind => 'puesto_sin_turno', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p.id, p_source => 'other',
      p_source_id => md5(p.id::text || '|sinturno|' || coalesce(v_prev.id::text, ''))::uuid, p_severity => 'orange',
      p_title => 'Puesto sin turno programado',
      p_detail => p.site_name || ': ' || p.name || ' necesita guarda a esta hora, no tiene ningún turno cargado y nunca ha entrado nadie. Cargue un turno, o cambie el horario del puesto.',
      p_related_alert_id => v_prev.id);
    if found then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.presence_check(p_guard uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g record;
  k text;
  v_duty jsonb;
  v_since timestamptz;
  v_start timestamptz;
  v_rule record;
  v_kind text;  -- el hecho que cuida cada vuelta
  v_sil record;
  v_sec numeric;
  v_sev text;
  v_id uuid;
  v_sname text;
  v_detail text;
  v_hm text;
  v_n int := 0;
  v_on boolean;
  v_live boolean;
  v_prev record;
  v_sid uuid;
  v_skip boolean;
  v_open uuid;
  v_off boolean;
  v_rel uuid;
  v_al record;
  v_from timestamptz;
  v_back boolean;
  v_same boolean;
  v_ended boolean;
begin
  for g in
    select gp.*, pr.full_name
      from public.guard_presence gp
      join public.profiles pr on pr.id = gp.guard_id and pr.active
     where gp.guard_id = p_guard and gp.last_beat_at > now() - interval '12 hours'
  loop
    -- ¿Sigue de turno en ese sitio? (recibió el puesto y no lo entregó; una recepción vieja no cuenta)
    v_duty := private.guard_duty_now(g.guard_id);
    v_on := v_duty is not null and not coalesce((v_duty ->> 'stale')::boolean, false)
            and (v_duty ->> 'site_id')::uuid = g.site_id;
    v_since := case when v_on then (v_duty ->> 'since')::timestamptz end;
    -- Lo que se sabía antes de recibir el puesto no cuenta: se mide desde que entró de turno. GPS y perímetro
    -- solo valen mientras llegan latidos; cuando dejan de llegar lo dice "sin señales".
    select * into v_sil from private.presence_rule('silent', g.site_id);
    v_live := v_on and g.last_beat_at >= v_since
              and g.last_beat_at >= now() - make_interval(secs => least(600, v_sil.orange_s));

    select s.name into v_sname from public.sites s where s.id = g.site_id;

    -- Despertar: al 80 % del tiempo de "sin señales" del sitio (con 6 min, a los ~4,8; con 10 min, a los 8) el servidor manda
    -- un aviso de datos (alta prioridad, sin ruido) que obliga al teléfono a mandar un latido ya. Uno por silencio
    -- (la clave lleva la hora del último latido). Si responde, nunca hay alerta; si no, la alerta salta a su tiempo.
    -- Con menos de 4 minutos no hay despertar: no daría tiempo a que el teléfono responda antes de la alerta.
    if v_on and v_sil.enabled and v_sil.orange_s >= 240
       and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_sil.orange_s * 0.8) then
      begin
        perform private.push_enqueue(g.guard_id, g.company_id, 'wake', 'Despertar', '',
          'wake:' || g.guard_id::text || ':' || extract(epoch from greatest(g.last_beat_at, v_since))::bigint::text,
          jsonb_build_object('site_id', g.site_id), interval '5 minutes');
      exception when others then
        raise warning 'presence_check wake: %', sqlerrm;
      end;
    end if;
    foreach k in array array['gps', 'outside', 'silent'] loop
      select * into v_rule from private.presence_rule(k, g.site_id);
      v_kind := case k when 'gps' then 'sin_ubicacion' when 'outside' then 'fuera_del_puesto' else 'sin_senales' end;
      v_start := case k
        when 'gps' then case when v_live and g.no_gps_since is not null then greatest(g.no_gps_since, v_since) end
        when 'outside' then case when v_live and g.outside_since is not null then greatest(g.outside_since, v_since) end
        else case when v_on and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_rule.orange_s)
                  then greatest(g.last_beat_at, v_since) end end;

      v_off := not v_rule.enabled;
      if v_off then v_start := null; end if; -- apagada para este sitio: se cierra la abierta y no se abre otra
      if v_start is null then
        if v_off or not v_on or (k <> 'silent' and not v_live) then
          -- Apagada para el sitio, el guarda ya no está de turno, o dejaron de llegar latidos (GPS y perímetro solo
          -- valen con latidos; lo que sigue lo dice "sin señales"). No es "la causa terminó": se cierra con su nota.
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = case when v_off then 'Esta alerta fue apagada para este sitio por el administrador.'
                                    when v_on then 'Dejaron de llegar reportes del teléfono: lo sigue la alerta de sin señales.'
                                    else 'La condición terminó o el guarda ya no está de turno.' end
           where source = 'presence' and guard_id = g.guard_id and kind = v_kind
             and reviewed_at is null and resolved_at is null and case_state <> 'closed'
             -- Entregar el puesto no borra la pregunta sin contestar ni lo que quedó para que lo revise una persona.
             and (v_off or not private.alert_return_holds(id));
          continue;
        end if;
        -- La causa terminó con el guarda de turno (volvió la señal, reactivó la ubicación, regresó al perímetro).
        -- UNA dueña lo anota (private.alert_cause_end) y desde ahí la escalera queda congelada; qué sigue (preguntar
        -- al guarda, cerrar sola o pasar a caso) lo decide private.alert_return_settle.
        for v_al in
          select a.id, a.created_at from public.alerts a
           where a.source = 'presence' and a.guard_id = g.guard_id and a.kind = v_kind
             and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
        loop
          v_from := case when k = 'silent'
            then greatest(coalesce((select max(b.received_at) from public.guard_beats b
                                     where b.guard_id = g.guard_id and b.received_at < v_al.created_at
                                       and b.received_at > v_al.created_at - interval '12 hours'), v_since), v_since)
            else v_al.created_at - make_interval(secs => v_rule.orange_s) end;
          perform private.alert_cause_end(v_al.id, v_from, case when k = 'silent' then g.last_beat_at else now() end);
          perform private.alert_return_settle(v_al.id);
        end loop;
        continue;
      end if;

      v_sec := extract(epoch from (now() - v_start));
      if v_sec < v_rule.orange_s then continue; end if;
      -- Su puesto ya cuenta como vacío: lo dice la roja "Puesto sin guarda" (R19), que es del puesto. Un solo caso, no dos.
      if k = 'outside' and (exists (select 1 from private.post_empty((v_duty ->> 'post_id')::uuid))
                            or (private.post_empty_case((v_duty ->> 'post_id')::uuid)).id is not null) then continue; end if;
      v_sev := case when v_sec >= v_rule.red_s then 'red' else 'orange' end;
      v_hm := private.hora(g.company_id, v_start);
      v_detail := coalesce(v_sname, 'Sitio') || ': ' || coalesce(g.full_name, 'El guarda') || case k
        when 'gps' then ' tiene el GPS apagado o quitó el permiso de ubicación desde las ' || v_hm || '.'
        when 'outside' then ' está fuera del perímetro del sitio desde las ' || v_hm || ' (a ' || coalesce(round(g.distance_m)::text, '?') || ' m).'
        else ' · sin reporte desde las ' || v_hm
             || coalesce(' · última batería ' || g.battery_pct::text || '%', '')
             || case when g.lat is not null and g.lng is not null
                     then ' · última ubicación guardada (ver ubicación en la alerta)'
                     else ' · sin ubicación conocida' end
             || '. No se sabe la causa: llame al guarda.' end;

      v_id := null;
      v_sid := md5('presence|' || k || '|' || g.guard_id::text || '|' || extract(epoch from v_start)::bigint::text)::uuid;
      v_skip := false;
      v_open := null;
      -- Lo último que pasó con esta condición en este turno. Una alerta CERRADA nunca tapa la condición para siempre:
      --  * la terminó una PERSONA (la cerró o la reportó) mientras SEGUÍA pasando: vale private.closed_alert_minutes(sitio).
      --    Dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva, ligada, una vez por
      --    vencimiento. Los latidos sueltos no cuentan como volver; con una falta, reportar con regularidad sí.
      --  * la terminó una persona cuando la causa YA había terminado: fue sobre algo pasado. No tapa nada: lo que pase
      --    ahora es otra alerta y sale a su tiempo normal.
      --  * la cerró el sistema: no es una decisión de nadie; si la condición sigue o vuelve, sale otra.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.case_outcome, a.related_alert_id,
             coalesce(private.ended_by_person_at(a), a.closed_at, a.reviewed_at, a.resolved_at) as closed_when,
             private.ended_by_person_at(a) is not null as by_person into v_prev
        from public.alerts a
       where a.source = 'presence' and a.guard_id = g.guard_id and a.kind = v_kind and a.created_at >= v_since
       order by a.created_at desc, (a.case_state <> 'closed') desc, coalesce(a.closed_at, a.reviewed_at) desc nulls first limit 1;
      if found then
        if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed'
           and private.alert_cause_ended(v_prev.id, interval '30 minutes') then
          -- Sigue abierta porque falta que alguien la decida, pero el teléfono volvió hace rato: lo de ahora es otra cosa.
          null;
        elsif v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
          -- Sigue abierta: es esa (un episodio = una sola alerta, aunque lleguen latidos sueltos).
          v_sid := v_prev.source_id;
          v_open := v_prev.id;
          -- Un corte a mano que se supo después de cerrar también viene ligado, pero no nació por vencer un plazo.
          if not private.alert_cut_by_hand(v_open) then v_rel := v_prev.related_alert_id; end if;
        else
          -- Si al cerrarla la causa ya había terminado (el teléfono ya había vuelto), lo de ahora es otra cosa.
          v_ended := private.alert_cause_ended(v_prev.id, interval '0');
          v_same := not v_ended
                    and (v_start <= v_prev.closed_when
                         or (k = 'silent' and (select count(*) from public.guard_beats b
                                                where b.guard_id = g.guard_id and b.received_at > v_prev.closed_when) < 3));
          if v_prev.by_person and not v_ended and (v_same or v_prev.case_outcome = 'justified') then
            if now() < v_prev.closed_when + make_interval(mins => private.closed_alert_minutes(g.site_id)) then
              v_skip := true;
            else
              v_rel := v_prev.id;
            end if;
          end if;
          -- Mismo inicio que la cerrada: sin esto la nueva chocaría con la vieja y no nacería.
          if v_same or v_rel is not null then
            v_sid := md5(v_sid::text || '|j|' || extract(epoch from v_prev.closed_when)::bigint::text)::uuid;
          end if;
        end if;
      end if;
      if v_rel is not null then v_detail := coalesce(private.closed_alert_note(v_rel), '') || v_detail; end if;
      if v_skip then
        continue;
      end if;
      if v_open is not null then
        -- La causa volvió con la alerta todavía abierta (las tres: sin señales, fuera del puesto y sin ubicación):
        -- se reactiva, la tenga quien la tenga (cuándo suena lo decide alert_cause_resume).
        v_back := private.alert_cause_resume(v_open);
        -- Misma alerta abierta: solo se actualiza el texto (no es una alerta nueva, no avisa). Fuera del puesto y sin
        -- ubicación, solo al volver a pasar: los metros cambian con cada latido.
        if v_back or k = 'silent' then
          update public.alerts a set detail = v_detail
           where a.id = v_open and a.detail is distinct from v_detail;
        end if;
      else
        select x.id into v_id from private.alert_open(
          p_kind => v_kind, p_company_id => g.company_id, p_site_id => g.site_id, p_guard_id => g.guard_id,
          p_source => 'presence', p_source_id => v_sid, p_severity => v_sev, p_title => v_rule.title, p_detail => v_detail,
          p_related_alert_id => v_rel) x;
      end if;
      if v_id is not null then
        v_n := v_n + 1;
      elsif v_sev = 'red' then
        -- Misma alerta: sube de naranja a roja (una sola vez); private.alert_fact avisa.
        select a.id into v_id from public.alerts a
         where a.source = 'presence' and a.source_id = v_sid
           and a.severity = 'orange' and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed';
        if v_id is not null then perform private.alert_fact(v_id, v_kind, v_rule.title, v_detail, 'red'); end if;
      end if;
    end loop;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.presence_just_track()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_since timestamptz;
  v_duty jsonb;
  v_n int;
  v_gname text;
  v_sname text;
  u uuid;
  v_id uuid;
begin
  if new.source <> 'presence' then return new; end if;
  -- (1) se justifica por una persona
  if new.case_state = 'closed' and new.case_outcome = 'justified' and new.closed_by is not null
     and new.closed_role is distinct from 'system'
     and (tg_op = 'INSERT' or old.case_state is distinct from 'closed' or old.case_outcome is distinct from 'justified') then
    v_since := null;
    if new.guard_id is not null then
      begin
        v_duty := private.guard_duty_now(new.guard_id);
        v_since := (v_duty ->> 'since')::timestamptz;
      exception when others then v_since := null;
      end;
    end if;
    v_since := coalesce(v_since, new.created_at);
    insert into public.presence_justifications (alert_id, company_id, site_id, guard_id, kind, turn_since, justified_by,
           justified_name, justified_role, note, justified_at, expires_at)
    values (new.id, new.company_id, new.site_id, new.guard_id, new.title, v_since, new.closed_by, new.closed_name,
            new.closed_role, coalesce(new.case_note, new.review_note), coalesce(new.closed_at, now()),
            coalesce(private.ended_by_person_at(new), new.closed_at, now()) + make_interval(mins => private.closed_alert_minutes(new.site_id)))
    on conflict (alert_id) do nothing;
    select count(*) into v_n from public.presence_justifications j join public.alerts x on x.id = j.alert_id
     where j.guard_id is not distinct from new.guard_id and x.kind = new.kind and j.turn_since = v_since;
    if v_n > 3 then
      select full_name into v_gname from public.profiles where id = new.guard_id;
      select name into v_sname from public.sites where id = new.site_id;
      perform private.alert_open(
        p_kind => 'justificaciones_repetidas', p_company_id => new.company_id, p_source => 'other',
        p_source_id => md5('just3|' || coalesce(new.guard_id::text, '') || '|' || new.title || '|' || extract(epoch from v_since)::bigint::text)::uuid,
        p_severity => 'orange', p_title => 'Justificaciones repetidas',
        p_detail => coalesce(v_sname || ': ', '') || '«' || new.title || '» de ' || coalesce(v_gname, 'un guarda') || ' se ha justificado '
              || v_n || ' veces en este turno. Revísalas en Justificaciones: confírmalas o corrígelas.',
        p_related_guard_id => new.guard_id);
    end if;
  end if;
  -- (2) el administrador cambió el resultado: queda marcada como rectificada
  if tg_op = 'UPDATE' and old.case_outcome = 'justified' and new.case_outcome is distinct from 'justified' then
    update public.presence_justifications
       set rectified_at = coalesce(rectified_at, now()), rectified_by = coalesce(rectified_by, (select auth.uid()))
     where alert_id = new.id;
  end if;
  -- (3) la alerta nueva que salió al vencer se enlaza con la justificación anterior
  if tg_op = 'INSERT' and new.related_alert_id is not null then
    update public.presence_justifications set reappeared_alert_id = new.id
     where alert_id = new.related_alert_id and reappeared_alert_id is null;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION private.alert_problem()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_of text;
  v_shift uuid;
  v_hand uuid;      -- la que terminó una persona con el hecho vivo
  p public.alerts%rowtype;
  b record;
begin
  if new.source = 'panic' or new.severity not in ('red', 'orange') or new.cause_ended_at is not null then return new; end if;
  select k.problem_of into v_of from private.alert_kinds k where k.kind = new.kind;
  if v_of is null or v_of = 'alerta' then return new; end if;
  if new.guard_id is null and (v_of = 'guarda' or new.post_id is null) then
    -- No se sabe de quién es: empieza en su primer paso, y queda anotado.
    if v_of = 'guarda' then perform private.server_error('alert_problem', 'alerta del guarda sin guarda: ' || new.kind); end if;
    return new;
  end if;
  v_shift := private.alert_shift(new);
  if v_of = 'puesto' and new.post_id is null then new.shift_id := v_shift; end if;
  if v_of = 'puesto' and new.post_id is not null then v_hand := (private.post_closed_case(new.post_id, new.guard_id)).id;
  elsif v_of = 'guarda' then
    select x.id into v_hand from public.alerts x where x.id = new.related_alert_id and private.ended_by_person_at(x) is not null;
  end if;

  select x.* into p
    from public.alerts x
    join private.alert_kinds k on k.kind = x.kind and k.problem_of = v_of
    cross join lateral (select case when x.attend_state = 'cumplido' then x.attend_since
                                    when x.cause_ended_at is not null then x.cause_ended_at
                                    when x.case_state = 'closed' or x.reviewed_at is not null or x.resolved_at is not null
                                      then least(x.closed_at, x.reviewed_at, x.resolved_at) end as ended) q
   where x.company_id = new.company_id and x.site_id = new.site_id and x.id <> new.id and x.step is not null
     and x.created_at > now() - interval '30 days'
     and case when v_of = 'puesto' and x.post_id is not null and new.post_id is not null then x.post_id = new.post_id
              else x.guard_id = new.guard_id and private.alert_shift(x) is not distinct from v_shift end
     and (q.ended is null and x.severity in ('red', 'orange') or q.ended > now() - interval '30 minutes' or x.id = v_hand)
   -- Si una ya heredó de la otra, van iguales en paso y minutos: cuenta la última, que lleva lo que pasó después (la hora ya corrida, la llamada).
   order by x.step desc, x.step_since, x.created_at desc, x.id limit 1;

  if p.id is not null then
    new.step := p.step;
    new.step_since := coalesce(p.step_since, now());
    new.step_from := p.id;
    new.attend_moved := p.attend_moved;
    new.attend_called := p.attend_called;
    if p.step = 3 then
      new.case_state := 'escalated'; new.escalated_at := now(); new.escalated_name := 'Sistema'; new.escalated_auto := true;
    end if;
    if new.attend_state is null and p.id is distinct from v_hand and p.attend_how in ('va', 'llamada') and p.attend_eta > now()
       and p.attend_state in ('en_camino', 'tomada', 'en_sitio') and not private.case_needs_guard(new)
       and (v_of = 'guarda' or p.post_id is not distinct from new.post_id) then
      new.attend_state := p.attend_state; new.attend_how := p.attend_how; new.attend_by := p.attend_by; new.attend_name := p.attend_name;
      new.attend_eta := p.attend_eta; new.attend_since := p.attend_since; new.attend_note := p.attend_note; new.attend_arrived_at := p.attend_arrived_at;
    end if;
  end if;
  if v_of <> 'puesto' or new.post_id is null then return new; end if;

  new := private.alert_who_goes(new, p, coalesce(p.id = v_hand, false));
  -- Se rompió con la alerta ya terminada: nadie lo ha oído. Sube un paso al volver.
  if p.id = v_hand and new.attend_state = 'tarde' then
    select m.broken_at, m.broken_why into b from private.cover_promise(new.cover_event) m;
    if b.broken_at > private.ended_by_person_at(p) then
      new.step_since := '-infinity';
      new.cover_failed := b.broken_why in ('hora', 'no_puede', 'sin_poder');
    end if;
  end if;
  return new;
end $function$;


-- ───────────────────────── 5. Quien deja por decidir ─────────────────────────
CREATE OR REPLACE FUNCTION private.duty_fault_case(p_reception uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h record;
  v_key uuid := md5(p_reception::text || '|noentrego')::uuid;
  v_detail text;
  c public.alerts%rowtype;
begin
  select e.company_id, e.site_id, e.post_id, e.guard_id, e.note, sp.name as post, coalesce(p.full_name, 'El guarda') as guard into h
    from public.post_holder_ends e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles p on p.id = e.guard_id
   where e.reception_id = p_reception;
  if not found then return null; end if;
  v_detail := h.post || ': ' || h.guard || ' ya no tiene el puesto. ' || h.note || '. Decida si fue falta o justificada.';
  perform private.alert_open(
    p_kind => 'puesto_no_entregado', p_company_id => h.company_id, p_site_id => h.site_id, p_post_id => h.post_id,
    p_guard_id => h.guard_id, p_source => 'relief', p_source_id => v_key, p_severity => 'yellow',
    p_title => 'No entregó el puesto', p_detail => v_detail);
  c := private.relief_case(v_key);
  if c.id is null or not private.relief_case_open(c) then
    return case when c.case_state = 'closed' or c.reviewed_at is not null then 'closed' else 'open' end;
  end if;
  if c.detail is distinct from v_detail then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(h.guard || ': ' || h.note, 600)),
           (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || coalesce(c.detail, c.title), 600));
  end if;
  perform private.fault_report(c.id, 'Ya no tiene el puesto. Falta decidir si fue falta.', 'off_site');
  perform private.alert_fact(c.id, 'puesto_no_entregado', 'No entregó el puesto', v_detail);
  return 'open';
end $function$;

CREATE OR REPLACE FUNCTION private.outside_to_case(p_guard uuid, p_site uuid, p_case uuid, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.alerts%rowtype;
begin
  for a in select x.* from public.alerts x
            where x.source = 'presence' and x.guard_id = p_guard and x.site_id = p_site and private.alert_kind(x) = 'fuera_del_puesto' and private.relief_case_open(x)
              and not private.fault_undecided(x)
            for no key update of x
  loop
    if a.case_state = 'escalated' then
      perform private.fault_report(a.id, p_note || ' Falta decidir si fue falta.', 'off_site');
    else
      update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = left(p_note, 300) where id = a.id;
    end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(a.title || ' · ' || coalesce(a.detail, ''), 600)
      from public.alerts c where c.id = p_case;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION private.post_case_filled(a alerts, p_fault boolean, p_what text, p_note text, p_who text, p_by uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Ya la tenía el administrador, solo él la cierra (como cuando quien iba a cubrir no llegó) o falta alguien que no llegó: deja de sonar,
  -- pero lo decide él (R15, R19). Si no, se cierra sola.
  if a.source = 'late_start' or a.review_pending or p_fault or a.case_state = 'escalated' or private.case_admin_only(a) or private.case_missing_guard(a, p_by) then
    perform private.fault_report(a.id, p_what || ' Falta decidir si fue falta.', 'off_site', p_who);
    -- El puesto ya lo tiene otro: a quien iba no se le espera más, y queda escrito quién lo tiene de verdad.
    if a.attend_state is distinct from 'cumplido' and (a.attend_state is not null or a.case_state = 'escalated') then
      perform private.alert_commit('cubierto', a.id, p_who => p_by, p_note => p_who);
    end if;
  else
    update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = p_note where id = a.id;
  end if;
end $function$;


-- ───────────────────────── 6. Decidir ─────────────────────────
CREATE OR REPLACE FUNCTION public.case_consequence_set(p_alert_id uuid, p_kind text, p_note text, p_damage_description text DEFAULT NULL::text, p_damage_amount numeric DEFAULT NULL::numeric, p_missing_minutes integer DEFAULT NULL::integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is null or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  if not private.fault_decides(a, 'fault') then
    raise exception 'La consecuencia la decide la administración. Escriba lo que vio en el caso y ella la decide.' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' or a.case_outcome is distinct from 'fault' then
    raise exception 'solo se registra consecuencia en un caso cerrado como falta del guarda' using errcode = '22023';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  v_exists := found;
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
end $function$;

CREATE OR REPLACE FUNCTION public.case_change(p_alert_id uuid, p_outcome text, p_fault_type text, p_note text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_ft text := p_fault_type;
  v_note text := left(private.norm_text(p_note), 300);
  v_reason text := left(private.norm_text(p_reason), 300);
  v_from text;
  v_to text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué cambias el resultado' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Cambiar un resultado siempre es poner o quitar una falta.
  if not private.fault_decides(a, 'fault') then
    raise exception 'El resultado solo lo cambia la administración. Escriba en el caso por qué debe cambiar.' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda' using errcode = '22023';
  end if;
  if a.case_outcome = p_outcome and a.fault_type is not distinct from v_ft then
    raise exception 'el resultado es el mismo' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_from := case when a.case_outcome = 'fault' then 'Falta: ' || private.fault_label(a.fault_type) else 'Justificada' end;
  v_to := case when p_outcome = 'fault' then 'Falta: ' || private.fault_label(v_ft) else 'Justificada' end;
  update public.alerts
     set case_outcome = p_outcome, fault_type = v_ft, case_note = coalesce(v_note, a.case_note),
         changed_at = now(), changed_name = v_name, change_reason = v_reason,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end,
         review_note = coalesce(v_note, a.case_note)
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'changed', v_uid, v_name, 'admin',
          p_outcome, v_ft, a.case_outcome, a.fault_type, a.closed_by, v_reason);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'admin', 'changed',
          left('Resultado corregido por Administración: ' || v_from || ' → ' || v_to || ' · ' || v_reason, 600));
  if a.guard_id is not null and (p_outcome = 'fault' or a.case_outcome = 'fault') then
    begin
      perform private.push_enqueue(a.guard_id, a.company_id, 'alert_response',
        case when p_outcome = 'fault' then 'Se registró una falta en tu historial' else 'Se anuló una falta de tu historial' end,
        a.title || ' · ' || v_to || ' · ' || v_reason,
        'case_changed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_change push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_outcome_changed', a.guard_id, v_from || ' → ' || v_to || ' · ' || a.id::text);
end $function$;

CREATE OR REPLACE FUNCTION public.case_reopen(p_alert_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_reason text := left(private.norm_text(p_reason), 300);
  v_site text;
  n public.alerts%rowtype;
begin
  -- El sitio antes que la alerta, como todo lo que mira quién va.
  perform private.cover_lock((select x.site_id from public.alerts x where x.id = p_alert_id and private.is_admin_of(x.company_id)));
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.is_admin_of(a.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué lo reabres' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.alerts
     set case_state = 'open', reopen_count = reopen_count + 1,
         case_outcome = null, fault_type = null, case_note = null,
         closed_at = null, closed_by = null, closed_name = null, closed_role = null,
         changed_at = null, changed_name = null, change_reason = null,
         resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null,
         reviewed_at = null, reviewed_by = null, review_outcome = null, review_note = null,
         -- Una falta que alguien ya vio no se pierde al reabrir: private.fault_decides la mira aquí.
         suggested_fault = coalesce(suggested_fault, fault_type),
         -- El compromiso de antes se borra y el color es el suyo. Quién va a cubrir se mira abajo, en el envío.
         attend_state = null, attend_how = null, attend_by = null, attend_name = null, attend_eta = null, attend_note = null,
         cover_state = null, cover_event = null, cover_shift = null, cover_by = null, cover_name = null, cover_eta = null, cover_since = null,
         severity = private.alert_true_color(a), attend_orig_sev = null
   where id = a.id returning * into n;
  n := private.alert_who_goes(n, a, true);
  update public.alerts
     set attend_state = n.attend_state, attend_how = n.attend_how, attend_by = n.attend_by, attend_name = n.attend_name, attend_eta = n.attend_eta,
         attend_since = n.attend_since, attend_moved = n.attend_moved, cover_state = n.cover_state, cover_event = n.cover_event, cover_shift = n.cover_shift,
         cover_by = n.cover_by, cover_name = n.cover_name, cover_eta = n.cover_eta, cover_since = n.cover_since
   where id = n.id;
  perform private.alert_climb(a.id, 'reabre', p_by => v_uid);
  if n.attend_state = 'cumplido' then
    perform private.fault_report(n.id, coalesce(n.attend_name, 'Un guarda') || ' ' || n.attend_note || '. Falta decidir si fue falta.',
                                 case when n.source in ('relief', 'late_start') then 'off_site' end, n.attend_name);
  end if;
  -- Si su guarda salió y volvió sin recibir otra vez, lo ve el mismo reloj que mira el puesto cada minuto. Se le pregunta ya, para que no suene
  -- en falso ese minuto.
  if private.case_post_empty(n) then perform private.post_empty_check(n.post_id); end if;
  if a.source = 'verification' then
    update public.shift_verifications set reviewed_by = null, reviewed_at = null, review_outcome = null
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'reopened', v_uid, v_name, 'admin',
          a.case_outcome, a.fault_type, a.closed_by, v_reason);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'admin', 'reopened',
          left('Caso reabierto por Administración · ' || v_reason, 600));
  if a.closed_by is not null and a.closed_by <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(a.closed_by, a.company_id, 'alert',
        'El administrador reabrió un caso que cerraste',
        coalesce(v_site || ' · ', '') || a.title || ' · ' || v_reason,
        'case_reopened:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_reopen push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_reopened', a.guard_id, a.source || ' · ' || a.id::text);
end $function$;

CREATE OR REPLACE FUNCTION public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_left boolean;  -- ya estaba por decidir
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
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if private.case_admin_only(a) and not private.is_admin_of(a.company_id) then
    raise exception '%', private.case_admin_only_text(a) using errcode = '42501';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda: no se le puede registrar una falta' using errcode = '22023';
  end if;
  -- Quien no decide la falta la reporta: deja de sonar y queda por decidir (regla base 36).
  if not private.fault_decides(a, p_outcome) then
    perform private.fault_report(a.id, v_note, v_ft, p_by => v_uid);
    return;
  end if;
  v_left := private.fault_undecided(a);
  select full_name into v_name from public.profiles where id = v_uid;
  v_text := case when p_outcome = 'fault' then 'Falta del guarda: ' || private.fault_label(v_ft) else 'Justificada' end;

  update public.alerts
     set case_state = 'closed', case_outcome = p_outcome, fault_type = v_ft, case_note = v_note,
         closed_at = now(), closed_by = v_uid, closed_name = v_name, closed_role = v_role,
         review_pending = false,
         -- Si estaba por decidir, el problema ya había terminado: decidir no cambia cuándo ni quién. Al que solo le cubrieron el puesto, esa hora.
         resolved_at = case when v_left then coalesce(a.resolved_at, a.attend_since, now()) else now() end,
         resolved_by = case when v_left then a.resolved_by else v_uid end,
         resolved_name = case when v_left then coalesce(a.resolved_name, 'Sistema') else v_name end,
         resolved_note = case when v_left then coalesce(a.resolved_note, v_note) else v_note end,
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
end $function$;
