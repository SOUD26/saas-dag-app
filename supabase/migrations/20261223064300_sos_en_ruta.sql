-- SOS en ruta: el pánico del supervisor y del administrador va por la persona, no por un sitio.
-- Contrato: docs/alertas-y-panico.md, "SOS en ruta" (reglas S1 a S8). Prueba: supabase/tests/sos_en_ruta.sql.
--
-- Causa: trigger_panic exigía un sitio. El supervisor elegía "¿En qué sitio?" aunque estuviera en la calle; el pánico
-- quedaba a nombre de ese sitio, "Llegué" se medía contra el radio del sitio y la cadena de avisos y de SMS salía de
-- ese sitio. El administrador no tenía botón.
-- Corrección: un pánico de supervisor o administrador nace SIN sitio (panic_events.site_id vacío = "en ruta"). De ese
-- solo dato salen a quién le suena, a quién va el SMS, quién lo ve, quién puede ayudar y contra qué se mide la llegada.
-- El pánico del guarda no cambia: sigue naciendo con su sitio y ninguna de sus reglas se toca.

-- ───────────────────────── 1. La tabla ─────────────────────────
alter table public.panic_events alter column site_id drop not null;
-- Solo el de supervisor y administrador puede no tener sitio.
alter table public.panic_events drop constraint if exists panic_events_route_ck;
alter table public.panic_events add constraint panic_events_route_ck
  check (site_id is not null or sender_role in ('supervisor', 'company_admin'));

-- Última posición de quien pidió auxilio (solo en ruta). lat/lng siguen siendo la del momento de apretar.
alter table public.panic_events add column if not exists pos_lat double precision;
alter table public.panic_events add column if not exists pos_lng double precision;
alter table public.panic_events add column if not exists pos_accuracy_m real;
alter table public.panic_events add column if not exists pos_at timestamptz;
alter table public.panic_events drop constraint if exists panic_events_pos_ck;
alter table public.panic_events add constraint panic_events_pos_ck
  check ((pos_lat is null) = (pos_lng is null) and (pos_lat is null) = (pos_at is null)
         and (pos_lat is null or pos_lat between -90 and 90) and (pos_lng is null or pos_lng between -180 and 180)
         and (pos_accuracy_m is null or pos_accuracy_m >= 0));

-- Llave de un solo pánico: con ella el teléfono sigue mandando la posición con la app cerrada y la sesión vencida.
-- En la base solo queda la huella. Deja de servir cuando la ayuda llega o el caso se cierra (panic_position_set).
create table if not exists private.panic_track_keys (
  event_id uuid primary key references public.panic_events(id) on delete cascade,
  key_hash text not null,
  created_at timestamptz not null default now()
);
revoke all on private.panic_track_keys from public, anon, authenticated;

-- ───────────────────────── 2. Preguntas con una sola dueña ─────────────────────────
-- ¿Este aviso es un SOS en ruta? (un pánico sin sitio)
create or replace function private.alert_en_ruta(a public.alerts) returns boolean
language sql immutable set search_path to '' as $$
  select a.source = 'panic' and a.site_id is null
$$;
revoke all on function private.alert_en_ruta(public.alerts) from public, anon, authenticated;

-- Cómo se nombra un pánico en un aviso: el del guarda como siempre; en ruta, "SOS del supervisor <nombre>".
create or replace function private.panic_title(e public.panic_events) returns text
language sql immutable set search_path to '' as $$
  select case
    when e.site_id is not null then 'PÁNICO: ' || coalesce(e.sender_name, 'Alguien')
    when e.sender_role = 'company_admin' then 'SOS del administrador ' || coalesce(e.sender_name, '')
    else 'SOS del supervisor ' || coalesce(e.sender_name, '') end
$$;
revoke all on function private.panic_title(public.panic_events) from public, anon, authenticated;

-- La empresa de quien pregunta, si es supervisor vigente (para los permisos de lectura: una vez por consulta).
create or replace function private.my_supervisor_company() returns uuid
language sql stable security definer set search_path to '' as $$
  select case when private.user_role() = 'supervisor' then private.user_company() end
$$;
revoke all on function private.my_supervisor_company() from public, anon;
grant execute on function private.my_supervisor_company() to authenticated;

-- ¿Un supervisor ve o atiende esta alerta? La de uno de sus sitios, o un SOS en ruta de su empresa.
create or replace function private.supervisor_sees_alert(a public.alerts) returns boolean
language sql stable security definer set search_path to '' as $$
  select coalesce(
    private.user_role() = 'supervisor'
    and ((a.site_id is not null and private.sees_site(a.site_id))
         or (private.alert_en_ruta(a) and a.company_id = private.user_company())), false)
$$;
revoke all on function private.supervisor_sees_alert(public.alerts) from public, anon, authenticated;

-- Con qué papel puede ayudar quien pregunta en este pánico: 'admin' y 'supervisor' van; 'monitor' atiende a distancia.
-- Vacío = no puede. La usan attend_panic y panic_arrive (antes cada una repetía la condición).
create or replace function private.panic_helper_role(e public.panic_events) returns text
language sql stable security definer set search_path to '' as $$
  select case
    when private.user_role() = 'company_admin' and private.user_company() = e.company_id then 'admin'
    when private.user_role() = 'supervisor'
         and ((e.site_id is not null and exists (select 1 from public.supervisor_sites ss
                                                  where ss.site_id = e.site_id and ss.supervisor_id = (select auth.uid())))
              or (e.site_id is null and private.user_company() = e.company_id)) then 'supervisor'
    when private.monitor_company() = e.company_id then 'monitor'
  end
$$;
revoke all on function private.panic_helper_role(public.panic_events) from public, anon, authenticated;

-- Contra qué se mide "Llegué" y con qué margen. Con sitio: el sitio y su radio (como siempre). En ruta: la última
-- posición de la persona; 100 m, o hasta la precisión de esa posición con tope de 500 m.
create or replace function private.panic_target(e public.panic_events)
returns table (lat double precision, lng double precision, radius_m int, pos_at timestamptz)
language sql stable security definer set search_path to '' as $$
  select s.lat, s.lng, coalesce(s.radius_m, 100), null::timestamptz
    from public.sites s where e.site_id is not null and s.id = e.site_id
  union all
  select e.pos_lat, e.pos_lng, greatest(100, least(500, ceil(coalesce(e.pos_accuracy_m, 0))))::int, e.pos_at
   where e.site_id is null
$$;
revoke all on function private.panic_target(public.panic_events) from public, anon, authenticated;

-- ───────────────────────── 3. Permisos de lectura ─────────────────────────
-- Igual que antes, más: el supervisor ve el SOS en ruta de su empresa (y solo eso entre los avisos sin sitio).
drop policy if exists panic_events_select on public.panic_events;
create policy panic_events_select on public.panic_events for select to authenticated using (
  sender_id = (select auth.uid())
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
  or (site_id is null and company_id = (select private.my_supervisor_company()))
);

drop policy if exists alerts_select on public.alerts;
create policy alerts_select on public.alerts for select to authenticated using (
  (select private.user_role()) = 'super_admin'::public.app_role
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
  or (site_id is null and source = 'panic' and company_id = (select private.my_supervisor_company()))
);

drop policy if exists alert_messages_select on public.alert_messages;
create policy alert_messages_select on public.alert_messages for select to authenticated using (
  (select private.user_role()) = 'super_admin'::public.app_role
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
  or exists (select 1 from public.alerts al
              where al.id = alert_messages.alert_id and al.guard_id = (select auth.uid()))
  or (site_id is null and company_id = (select private.my_supervisor_company())
      and exists (select 1 from public.alerts al
                   where al.id = alert_messages.alert_id and al.source = 'panic' and al.site_id is null))
);

drop policy if exists alert_case_events_select on public.alert_case_events;
create policy alert_case_events_select on public.alert_case_events for select to authenticated using (
  (select private.user_role()) = 'super_admin'::public.app_role
  or company_id = (select private.my_admin_company())
  or site_id = any (((select private.my_supervised_sites()))::uuid[])
  or company_id = (select private.monitor_company())
  or (site_id is null and company_id = (select private.my_supervisor_company())
      and exists (select 1 from public.alerts al
                   where al.id = alert_case_events.alert_id and al.source = 'panic' and al.site_id is null))
);

-- ───────────────────────── 4. Quién actúa sobre el caso ─────────────────────────
create or replace function private.case_can_act(a public.alerts) returns boolean
language sql stable security definer set search_path to '' as $$
  select coalesce(
    private.is_admin_of(a.company_id)
    or private.supervisor_sees_alert(a)
    or private.monitor_company() = a.company_id, false)
$$;

-- Las tres que repetían "supervisor de ese sitio": ahora preguntan a private.supervisor_sees_alert. Nada más cambia.
CREATE OR REPLACE FUNCTION public.alert_respond(p_alert_id uuid, p_kind text, p_note text DEFAULT NULL::text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
       or private.supervisor_sees_alert(a)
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
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and (p_kind = 'text' or private.guard_in_alert(a)) then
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
end $function$;

CREATE OR REPLACE FUNCTION public.alert_guard_name(p_alert uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p.full_name
    from public.alerts a
    join public.profiles p on p.id = a.guard_id
   where a.id = p_alert
     and (private.is_admin_of(a.company_id)
          or private.supervisor_sees_alert(a)
          or (private.monitor_company() is not null and private.monitor_company() = a.company_id))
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

-- El número de cada rol: el SOS en ruta cuenta para supervisores y monitoreo aunque no tenga sitio.
CREATE OR REPLACE FUNCTION private.alert_counts(p_company uuid, p_role text, p_user uuid DEFAULT NULL::uuid, p_site uuid DEFAULT NULL::uuid)
 RETURNS TABLE(site_id uuid, por_atender integer, con_admin integer, en_curso integer, cuando_se_pueda integer, por_decidir integer, numero integer, numero_rojo integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with vis as (
    select a.site_id, private.alert_group(a) as g, private.alert_owner(a) as ow, private.alert_status_color(a) as col
      from public.alerts a
      left join public.alert_rules r on r.kind = private.alert_kind(a)
     where a.company_id = p_company
       and (p_site is null or a.site_id = p_site)
       and a.case_state <> 'closed'
       and p_role = any (coalesce(r.seen_by, array['supervisor', 'monitoreo', 'admin']))
       and case p_role
             when 'admin' then true
             when 'supervisor' then private.alert_en_ruta(a)
                                    or exists (select 1 from public.supervisor_sites ss
                                                where ss.site_id = a.site_id and ss.supervisor_id = p_user)
             when 'monitoreo' then private.alert_en_ruta(a)
                                   or exists (select 1 from public.sites s
                                               where s.id = a.site_id and s.active and s.status = 'approved')
             else false
           end
  ), m as (
    select v.*,
           (v.g in ('actuar_ya', 'hoy') and (v.ow = 'cadena' or p_role = 'admin'))
           or (v.g = 'por_decidir' and p_role = 'admin') as cuenta
      from vis v
  )
  select m.site_id,
         count(*) filter (where m.g in ('actuar_ya', 'hoy') and m.ow = 'cadena')::int,
         count(*) filter (where m.g in ('actuar_ya', 'hoy') and m.ow = 'admin')::int,
         count(*) filter (where m.g = 'en_curso')::int,
         count(*) filter (where m.g = 'cuando_se_pueda')::int,
         count(*) filter (where m.g = 'por_decidir' and p_role = 'admin')::int,
         count(*) filter (where m.cuenta)::int,
         count(*) filter (where m.cuenta and m.col = 'rojo')::int
    from m group by m.site_id
$function$;

-- ───────────────────────── 5. A quién le suena y a quién va el SMS ─────────────────────────
-- Con sitio: sin cambios. En ruta: todos los supervisores de la empresa en vez de "los del sitio"; monitoreo ya iba por
-- empresa; la administración entra porque el pánico en ruta nace ya subido (escalated_at, ver panic_create).
create or replace function private.panic_audience(p_event uuid, p_reason text)
returns table (user_id uuid, peer boolean)
language sql stable security definer set search_path to '' as $$
  with e as (select * from public.panic_events where id = p_event),
  picked as (
    select ss.supervisor_id as id, false as peer
      from e join public.supervisor_sites ss on ss.site_id = e.site_id
      join public.profiles p on p.id = ss.supervisor_id and (p.active or p_reason = 'closed')
     where p_reason <> 'escalate'
    union all
    select p.id, false
      from e join public.profiles p on p.company_id = e.company_id and p.role = 'supervisor'
                                   and (p.active or p_reason = 'closed')
     where e.site_id is null and p_reason <> 'escalate'
    union all
    select m.user_id, false from e cross join lateral public.panic_monitor_ids(e.company_id) m
     where p_reason in ('first', 'repeat', 'reopen')
    union all
    select p.id, false from e join public.profiles p on p.company_id = e.company_id and p.role::text = 'monitoreo'
     where p_reason in ('attended', 'closed') and (p.active or p_reason = 'closed')
    union all
    select p.id, false from e join public.profiles p on p.company_id = e.company_id and p.role = 'company_admin'
     where (p.active or p_reason = 'closed')
       and (p_reason in ('escalate', 'reopen', 'closed') or e.escalated_at is not null)
    union all
    select pp.user_id, true from e cross join lateral public.panic_peer_ids(e.id) pp
     where p_reason <> 'escalate'
    union all
    select r.user_id, true from e join public.panic_responders r on r.event_id = e.id
     where p_reason in ('attended', 'closed') and e.sender_role = 'guard'
  )
  select k.id, bool_and(k.peer)
    from picked k, e
   where k.id <> e.sender_id and (p_reason <> 'attended' or k.id is distinct from e.attended_by)
   group by k.id
$$;

-- El aviso: "SOS del supervisor <nombre> · En ruta" (private.panic_title). Nada más cambia.
CREATE OR REPLACE FUNCTION private.panic_ring(p_event uuid, p_reason text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e public.panic_events%rowtype;
  v_site text;
  v_post text := '';
  v_lat double precision;
  v_lng double precision;
  v_at timestamptz;
  v_n int;
  v_key text;
  v_kind text;
  v_title text;
  v_body text;
  v_base jsonb;
  v_peer jsonb := '{}'::jsonb;
  v_ttl interval;
  v_sent int := 0;
  r record;
begin
  if p_reason not in ('first', 'escalate', 'repeat', 'reopen', 'attended', 'closed') then
    raise exception 'motivo desconocido: %', p_reason;
  end if;
  select * into e from public.panic_events where id = p_event;
  if e.id is null then return 0; end if;
  if p_reason in ('first', 'escalate', 'repeat', 'reopen') and (e.closed_at is not null or e.attended_at is not null) then return 0; end if;
  if p_reason = 'attended' and e.attended_by is null then return 0; end if;
  if p_reason = 'closed' and e.closed_at is null then return 0; end if;

  -- Primera ola: si ningún supervisor ni monitoreo tiene dónde recibir, o la empresa exige monitoreo y nadie
  -- está de turno, la administración entra desde el primer segundo.
  if p_reason in ('first', 'repeat') and e.escalated_at is null
     and (not exists (select 1 from private.panic_audience(e.id, 'first') a where not a.peer and private.can_hear(a.user_id))
          or (coalesce((select c.monitoring_required from public.companies c where c.id = e.company_id), false)
              and not exists (select 1 from public.panic_monitor_ids(e.company_id) m where m.on_duty))) then
    update public.panic_events set escalated_at = now() where id = e.id and escalated_at is null
    returning escalated_at into e.escalated_at;
  end if;

  select s.name into v_site from public.sites s where s.id = e.site_id;
  if e.site_id is null then v_site := 'En ruta'; end if;
  if p_reason in ('first', 'repeat', 'reopen') then
    v_n := private.ring_mark(e.id);
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || ' · ' || coalesce(v_site, 'Sitio');
    v_body := case p_reason when 'first' then 'Presionó el botón de pánico. Abra la app.'
                            when 'reopen' then 'La ayuda no marcó llegada. Vuelve a sonar.'
                            else 'Sigue sin atender. Abra la app.' end;
  elsif p_reason = 'escalate' then
    v_n := coalesce((select g.ring_count from private.alarm_rings g where g.subject_id = e.id), 0);
    v_key := 'panic_esc:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || ', sin atender · ' || coalesce(v_site, 'Sitio');
    v_body := 'Nadie lo atendió en 2 minutos. Abra la app.';
  elsif p_reason = 'attended' then
    v_key := 'panic_att:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic_attended';
    v_ttl := interval '1 hour';
    v_title := 'Pánico atendido';
    v_body := coalesce(e.attended_name, 'Otra persona') || ' lo está atendiendo.';
  else
    v_key := 'panic_closed:' || e.id::text;
    v_kind := 'panic_closed';
    v_ttl := interval '1 hour';
    v_title := 'Pánico cerrado';
    v_body := '';
  end if;

  v_base := case v_kind
    when 'panic' then jsonb_build_object('event_id', e.id, 'site_id', e.site_id, 'ring', v_n,
                        'sender_name', coalesce(e.sender_name, 'Alguien'), 'site_name', coalesce(v_site, 'Sitio'),
                        'sender_phone', coalesce(e.sender_phone, ''))
    when 'panic_attended' then jsonb_build_object('event_id', e.id, 'attended_name', coalesce(e.attended_name, 'Otra persona'))
    else jsonb_build_object('event_id', e.id) end;

  -- Compañeros: puesto de quien lo activó y su última ubicación (la del pánico o, sin GPS, la del último latido).
  if v_kind = 'panic' and e.sender_role = 'guard' then
    select coalesce(po.name, '') into v_post from public.site_posts po where po.id = e.post_id;
    v_lat := e.lat; v_lng := e.lng; v_at := e.happened_at;
    if v_lat is null or v_lng is null then
      select gp.lat, gp.lng, gp.happened_at into v_lat, v_lng, v_at
        from public.guard_presence gp where gp.guard_id = e.sender_id and gp.lat is not null and gp.lng is not null;
    end if;
    v_peer := jsonb_build_object('peer', '1', 'post_name', coalesce(v_post, ''),
                                 'lat', coalesce(v_lat::text, ''), 'lng', coalesce(v_lng::text, ''),
                                 'pos_at', coalesce(to_jsonb(v_at) #>> '{}', ''));
  end if;

  -- Atendido o cerrado: la sirena que todavía no se entregó ya no debe salir (un reintento la encendería en un
  -- teléfono después del "atendido" y nada la apagaría). Se da por vencida y queda dicho por qué.
  if p_reason in ('attended', 'closed') then
    update public.push_outbox o
       set expires_at = now(), last_error = 'ya no hizo falta: se atendió antes de entregarlo'
     where o.subject_id = e.id and o.kind = 'panic' and o.sent_at is null and o.web_heard_at is null
       and o.expires_at > now();
  end if;

  for r in select * from private.panic_audience(e.id, p_reason) loop
    perform private.push_enqueue(r.user_id, e.company_id, v_kind, v_title, v_body, v_key || ':' || r.user_id::text,
      case when r.peer then v_base || v_peer else v_base end, v_ttl);
    v_sent := v_sent + 1;
  end loop;
  if p_reason = 'first' then
    update public.panic_events set push_sent_at = now() where id = e.id and push_sent_at is null;
  end if;
  return v_sent;
end $function$;

-- SMS de respaldo. Lo manda un guarda: la cadena de su sitio, como siempre. Lo manda un supervisor o un administrador:
-- los supervisores, monitoreo y los administradores de su empresa, todos en la primera ola (el sitio no cuenta).
create or replace function private.panic_sms_chain(p_site uuid, p_sender uuid)
returns table(user_id uuid, name text, phone text, wave int)
language sql stable security definer set search_path = ''
as $$
  with me as (select role, company_id, role in ('supervisor', 'company_admin') as route
                from public.profiles where id = p_sender),
  s as (select id, company_id from public.sites where id = p_site and not coalesce((select route from me), false)),
  picked as (
    select ss.supervisor_id as id, 1 as wave
      from s join public.supervisor_sites ss on ss.site_id = s.id
    union all
    select m.user_id, 1 from s cross join lateral public.panic_monitor_ids(s.company_id) m
    union all
    -- compañeros del sitio: igual que panic_audience, solo cuando lo manda un guarda
    select pp.user_id, 1 from s cross join lateral private.panic_peers(s.id, p_sender) pp
     where (select role from me) = 'guard'
    union all
    select p.id, 2 from s join public.profiles p on p.company_id = s.company_id and p.role = 'company_admin'
    union all
    -- en ruta
    select p.id, 1 from me join public.profiles p on p.company_id = me.company_id and p.role in ('supervisor', 'company_admin')
     where me.route
    union all
    select m.user_id, 1 from me cross join lateral public.panic_monitor_ids(me.company_id) m
     where me.route
  )
  select distinct on (btrim(p.phone)) p.id, p.full_name, btrim(p.phone), min(k.wave) over (partition by p.id)
    from picked k join public.profiles p on p.id = k.id and p.active
   where k.id <> p_sender and nullif(btrim(coalesce(p.phone, '')), '') is not null
   order by btrim(p.phone), k.wave, p.full_name;
$$;

-- Ya no hace falta decir el sitio (una app anterior lo sigue mandando y no estorba).
create or replace function public.panic_sms_contacts(p_site uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if coalesce(private.user_role()::text, '') not in ('supervisor', 'company_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('name', c.name, 'phone', c.phone, 'wave', c.wave) order by c.wave, c.name)
                     from private.panic_sms_chain(null, v_uid) c), '[]'::jsonb);
end $$;
revoke all on function public.panic_sms_contacts(uuid) from public, anon;
grant execute on function public.panic_sms_contacts(uuid) to authenticated;

-- ───────────────────────── 6. Crear el pánico ─────────────────────────
-- Sigue siendo la única que inserta en panic_events. Lo nuevo: el de supervisor y administrador nace sin sitio, con su
-- posición (hora y precisión) y ya subido a la administración, porque en ruta todos se enteran al instante.
drop function if exists private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision,
                                             double precision, timestamptz, text, text);
create or replace function private.panic_create(p_uid uuid, p_role public.app_role, p_site public.sites, p_post_id uuid,
  p_id uuid, p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text,
  p_via text default 'sesion', p_accuracy_m real default null, p_pos_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_prof public.profiles%rowtype;
  v_name text;
  v_new uuid;
  v_route boolean := p_role in ('supervisor', 'company_admin');
  v_company uuid;
  v_site uuid;
  v_site_name text;
  v_has_pos boolean;
  e public.panic_events%rowtype;
begin
  -- Presionado mientras la cuenta estaba desactivada: rechazado siempre, aunque hoy esté activa.
  if p_happened_at is not null and private.account_was_off_at(p_uid, least(p_happened_at, now())) then
    raise exception 'Este pánico se presionó cuando la cuenta estaba desactivada; no se envió.' using errcode = '22023';
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;
  if v_route then
    -- En ruta: va por la persona. Si una app anterior mandó un sitio, no cuenta.
    v_company := v_prof.company_id;
    p_post_id := null;
  else
    v_company := p_site.company_id;
    v_site := p_site.id;
    v_site_name := p_site.name;
    if p_post_id is not null and not exists (
         select 1 from public.site_posts p where p.id = p_post_id and p.site_id = v_site) then
      p_post_id := null;
    end if;
  end if;
  if v_company is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_has_pos := v_route and p_lat between -90 and 90 and p_lng between -180 and 180;

  -- El mismo pánico puede llegar dos veces a la vez (carril del teléfono y cola de la app, o un reintento que
  -- se cruzó con la respuesta): el segundo no es un error, es "ya estaba".
  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline, late_reason, via,
                                   escalated_at, pos_lat, pos_lng, pos_accuracy_m, pos_at)
  values (p_id, v_company, v_site, p_post_id, p_uid, p_role, v_name, v_prof.phone,
          p_lat, p_lng, private.device_time(p_happened_at), private.is_offline(p_happened_at),
          coalesce(p_late_reason, case when private.is_offline(p_happened_at) then 'atraso' end), coalesce(p_via, 'sesion'),
          case when v_route then now() end,
          case when v_has_pos then p_lat end, case when v_has_pos then p_lng end,
          case when v_has_pos and p_accuracy_m >= 0 then p_accuracy_m end,
          case when v_has_pos then least(coalesce(p_pos_at, private.device_time(p_happened_at)), now()) end)
  on conflict (id) do nothing
  returning id into v_new;
  if v_new is null then
    if exists (select 1 from public.panic_events where id = p_id and sender_id = p_uid) then
      return p_id;
    end if;
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into e from public.panic_events where id = p_id;

  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v_company, v_site, p_post_id, case when p_role = 'guard' then p_uid end,
          'panic', p_id, 'red', 'PÁNICO',
          case when v_route
               then private.panic_title(e) || ', en ruta (no está en un sitio).'
                    || case when v_has_pos then '' else ' Sin ubicación al apretar.' end
               else v_name || ' presionó el botón de pánico en ' || v_site_name end
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end);

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, p_uid, 'panic_triggered', p_uid,
          p_id::text || case when p_late_reason = 'sesion_cerrada' then ' (llave de pánico, sin sesión)'
                             when p_via = 'llave' then ' (carril propio del teléfono)'
                             when v_route then ' (en ruta)' else '' end);
  return p_id;
end $$;
revoke all on function private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision,
  double precision, timestamptz, text, text, real, timestamptz) from public, anon, authenticated;

-- Con sesión. El guarda: igual que antes. Supervisor y administrador: en ruta; el sitio que mande una app anterior se
-- ignora (misma firma: las apps instaladas siguen funcionando).
create or replace function public.trigger_panic(p_id uuid, p_site_id uuid, p_post_id uuid default null,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found then
    if v_old.sender_id is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  if v_role = 'guard' then
    -- El pánico no se rechaza por el sitio: si el elegido no es suyo (o no eligió), va al que dice la regla.
    select * into v_site from public.sites where id = private.panic_site_for(v_uid, p_site_id);
    if not found then
      raise exception 'Usted no tiene ningún sitio asignado: llame a su supervisor.' using errcode = '22023';
    end if;
  elsif v_role in ('supervisor', 'company_admin') then
    v_site := null;
    p_post_id := null;
  else
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.panic_create(v_uid, v_role, v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, null, 'sesion');
end $$;

-- El SOS de la app nueva del supervisor y del administrador: sin sitio, con la precisión y la hora de la posición, y
-- con la llave para seguir mandándola con la app cerrada. Idempotente por id, igual que trigger_panic.
create or replace function public.panic_route(p_id uuid, p_lat double precision default null,
  p_lng double precision default null, p_accuracy_m real default null, p_pos_at timestamptz default null,
  p_happened_at timestamptz default null, p_track_key text default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_old public.panic_events%rowtype;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if v_role is null or v_role not in ('supervisor', 'company_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found and v_old.sender_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not found then
    perform private.panic_create(v_uid, v_role, null::public.sites, null, p_id, p_lat, p_lng, p_happened_at, null,
                                 'sesion', p_accuracy_m, p_pos_at);
  end if;
  if length(coalesce(p_track_key, '')) >= 16 then
    insert into private.panic_track_keys (event_id, key_hash)
    values (p_id, encode(extensions.digest(p_track_key, 'sha256'), 'hex'))
    on conflict (event_id) do nothing;
  end if;
  return p_id;
end $$;
revoke all on function public.panic_route(uuid, double precision, double precision, real, timestamptz, timestamptz, text) from public, anon;
grant execute on function public.panic_route(uuid, double precision, double precision, real, timestamptz, timestamptz, text) to authenticated;

-- ───────────────────────── 7. La posición de quien pidió auxilio ─────────────────────────
-- Única que escribe panic_events.pos_*. Se queda con la más reciente; una vieja que llega tarde no pisa a la nueva.
-- 'open' = false le dice al teléfono que ya no mande más: la ayuda llegó o el caso se cerró.
create or replace function private.panic_position_set(p_id uuid, p_lat double precision, p_lng double precision,
  p_accuracy_m real, p_at timestamptz)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_sender uuid;
  v_at timestamptz := least(coalesce(p_at, now()), now());
  v_open boolean;
  v_n int;
begin
  -- La posición es de la PERSONA, no de un SOS: vale para todos sus SOS en ruta que sigan abiertos (si apretó dos
  -- veces, quien atiende el primero no se queda con una posición vieja). Se bloquean en orden para que dos
  -- posiciones a la vez no se estorben.
  select e.sender_id into v_sender from public.panic_events e where e.id = p_id and e.site_id is null;
  perform 1 from public.panic_events e
    where e.sender_id = v_sender and e.site_id is null and e.closed_at is null and e.help_arrived_at is null
    order by e.id for update;
  -- "Sigue abierto" (y por eso el teléfono sigue mandando): alguno de sus SOS en ruta sin cerrar, sin ayuda al lado
  -- y con menos de 12 horas. El tope de 12 h vive aquí; el del teléfono es solo para no gastar batería.
  select count(*) into v_n from public.panic_events e
    where e.sender_id = v_sender and e.site_id is null and e.closed_at is null and e.help_arrived_at is null
      and e.created_at > now() - interval '12 hours';
  v_open := v_sender is not null and v_n > 0;
  if not v_open then
    return jsonb_build_object('open', false, 'stored', false);
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    return jsonb_build_object('open', true, 'stored', false);
  end if;
  update public.panic_events e
     set pos_lat = p_lat, pos_lng = p_lng, pos_at = v_at,
         pos_accuracy_m = case when p_accuracy_m >= 0 then least(p_accuracy_m, 100000::real) end
   where e.sender_id = v_sender and e.site_id is null and e.closed_at is null and e.help_arrived_at is null
     and e.created_at > now() - interval '12 hours'
     and (e.pos_at is null or v_at > e.pos_at);
  get diagnostics v_n = row_count;
  return jsonb_build_object('open', true, 'stored', v_n > 0);
end $$;
revoke all on function private.panic_position_set(uuid, double precision, double precision, real, timestamptz) from public, anon, authenticated;

-- Con sesión (la página web o la app abierta): solo quien lo envió.
create or replace function public.panic_position(p_id uuid, p_lat double precision, p_lng double precision,
  p_accuracy_m real default null, p_at timestamptz default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.panic_events e where e.id = p_id and e.sender_id = (select auth.uid())) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.panic_position_set(p_id, p_lat, p_lng, p_accuracy_m, p_at);
end $$;
revoke all on function public.panic_position(uuid, double precision, double precision, real, timestamptz) from public, anon;
grant execute on function public.panic_position(uuid, double precision, double precision, real, timestamptz) to authenticated;

-- Sin sesión (el servicio del teléfono, con la app cerrada): la llave de ESE pánico es el permiso.
create or replace function public.panic_position_key(p_key text, p_id uuid, p_lat double precision, p_lng double precision,
  p_accuracy_m real default null, p_at timestamptz default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from private.panic_track_keys k
                  where k.event_id = p_id and k.key_hash = encode(extensions.digest(coalesce(p_key, ''), 'sha256'), 'hex')) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.panic_position_set(p_id, p_lat, p_lng, p_accuracy_m, p_at);
end $$;
revoke all on function public.panic_position_key(text, uuid, double precision, double precision, real, timestamptz) from public;
grant execute on function public.panic_position_key(text, uuid, double precision, double precision, real, timestamptz) to anon, authenticated;

-- ───────────────────────── 8. Atender y llegar ─────────────────────────
-- Igual que en el PR 210, con dos cambios: quién puede ayudar lo dice private.panic_helper_role (en ruta: cualquier
-- supervisor de la empresa) y la llegada se mide contra private.panic_target (en ruta: la persona).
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
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + interval '30 minutes') then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos 30 minutos.' using errcode = '22023';
  end if;
  v_eta := coalesce(p_eta, now() + interval '10 minutes');
  -- Va quien toca "VOY EN CAMINO" (supervisor y administración); monitoreo toca "ATENDIENDO". Es el mismo
  -- criterio de la pantalla (PanicHelpStatus.onTheWay).
  v_goes := v_role in ('supervisor', 'company_admin');
  v_btn := case when e.site_id is null then '"Llegué"' else '"Llegué al sitio"' end;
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
         case when v_goes then 'Ayuda en camino: ' || coalesce(v_name, 'alguien') || ' llega a las ' || v_hm || '. Si nadie marca ' || v_btn || ' a esa hora'
              else 'Monitoreo lo atiende a distancia: ' || coalesce(v_name, 'alguien') || '. Si nadie marca ' || v_btn || ' antes de las ' || v_hm end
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
end $$;

-- La llegada tiene UNA dueña. [p_attend] = quien llega no había tocado "Voy en camino" (llega por "Llegué al sitio"
-- del aviso): queda como quien atiende SOLO si la llegada se acepta; una llegada rechazada no calla la sirena.
create or replace function private.panic_arrive_do(p_id uuid, p_lat double precision, p_lng double precision, p_attend boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  e public.panic_events%rowtype;
  t record;
  v_route boolean;
  v_name text;
  v_dist real;
  v_hm text;
  v_where text;   -- contra qué se midió, para decirlo
  v_blind boolean; -- en ruta y la persona nunca tuvo ubicación: no hay contra qué medir
begin
  select * into e from public.panic_events where id = p_id for update;
  v_hm := private.hora(e.company_id, now());
  -- Marca llegada quien va físicamente (supervisor o administrador); monitoreo atiende a distancia.
  if not found or coalesce(private.panic_helper_role(e), '') not in ('admin', 'supervisor') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Quien pidió auxilio no es su propia ayuda (la regla vive en la tabla; aquí se dice con palabras).
  if private.panic_is_own(e.sender_id, v_uid) then
    raise exception 'Este pánico lo envió usted: la llegada la marca quien va a ayudarle.' using errcode = '42501';
  end if;
  if e.closed_at is not null then
    return jsonb_build_object('ok', false, 'closed', true, 'message', 'Este pánico ya se cerró.');
  end if;
  if e.attended_at is null and e.help_arrived_at is null and not p_attend then
    raise exception 'Primero toque "Atendiendo" para decir que va en camino.' using errcode = '22023';
  end if;
  if e.help_arrived_at is not null then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  v_route := e.site_id is null;
  select * into t from private.panic_target(e);
  select full_name into v_name from public.profiles where id = v_uid;
  v_blind := v_route and t.lat is null;
  v_where := case when v_route then 'de ' || coalesce(e.sender_name, 'quien pidió auxilio') else 'del sitio' end;
  -- Sin contra qué medir se exige igual el GPS de quien llega: queda dónde estaba.
  v_dist := case when v_blind then case when p_lat is null or p_lng is null then null else 0 end
                 else private.photo_distance(p_lat, p_lng, t.lat, t.lng) end;
  if v_dist is null or v_dist > t.radius_m then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
           case when v_dist is null then coalesce(v_name, 'Quien atiende') || ' intentó marcar llegada sin GPS: no se aceptó.'
                else coalesce(v_name, 'Quien atiende') || ' intentó marcar llegada a ' || round(v_dist) || ' m ' || v_where
                     || ' (margen ' || t.radius_m || ' m): no se aceptó.' end
      from public.alerts a where a.source = 'panic' and a.source_id = p_id;
    return jsonb_build_object('ok', false,
      'message', case when v_dist is null
        then 'No se pudo leer su ubicación. Active el GPS e intente de nuevo.'
        else 'Está a ' || round(v_dist) || ' m ' || v_where || '. Debe estar a menos de ' || t.radius_m || ' m para marcar llegada.' end);
  end if;
  if e.attended_at is null then
    perform public.attend_panic(p_id); -- llegada aceptada sin "Voy en camino" previo: ahora sí queda como quien atiende
  end if;
  update public.panic_events
     set help_arrived_at = now(), help_arrived_by = v_uid, help_arrived_name = v_name
   where id = p_id;
  -- La ayuda ya está con la persona: deja de ser "actuar ya" y queda "revisar hoy" hasta cerrar con el resultado.
  update public.alerts a
     set severity = 'orange', attend_state = 'en_sitio', attend_arrived_at = now(), attend_eta = null
   where a.source = 'panic' and a.source_id = p_id and a.resolved_at is null and a.case_state <> 'closed';
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
         'La ayuda llegó: ' || coalesce(v_name, 'quien atendía') || ' marcó llegada a las ' || v_hm
         || case when v_blind then ' (' || coalesce(e.sender_name, 'quien pidió auxilio') || ' nunca tuvo ubicación: no se pudo comparar).'
                 when v_route then ' (GPS a ' || round(v_dist) || ' m de la última ubicación de ' || coalesce(e.sender_name, 'quien pidió auxilio')
                                   || ', de las ' || private.hora(e.company_id, t.pos_at) || ').'
                 else ' (GPS a ' || round(v_dist) || ' m del punto).' end
         || ' El caso queda abierto hasta que se cierre con su resultado.'
    from public.alerts a where a.source = 'panic' and a.source_id = p_id;
  if e.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), e.company_id, e.site_id, e.post_id, v_uid, v_name, null, 'panico',
            'La ayuda llegó al sitio: ' || coalesce(v_name, '?') || ' a las ' || v_hm, now());
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_help_arrived', e.sender_id, p_id::text);
  begin
    perform private.push_enqueue(e.sender_id, e.company_id, 'alert_response',
      '✅ La ayuda llegó', coalesce(v_name, 'Alguien') || case when v_route then ' ya está con usted.' else ' ya está en el sitio.' end,
      'panic_arrive:' || p_id::text, jsonb_build_object('site_id', e.site_id), interval '2 hours');
  exception when others then
    raise warning 'panic_arrive push: %', sqlerrm;
  end;
  return jsonb_build_object('ok', true, 'distance_m', case when v_blind then null else round(v_dist) end, 'at', now());
end $$;
revoke all on function private.panic_arrive_do(uuid, double precision, double precision, boolean) from public, anon, authenticated;

create or replace function public.panic_arrive(p_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language sql security definer set search_path = ''
as $$ select private.panic_arrive_do(p_id, p_lat, p_lng, false) $$;

-- ───────────────────────── 9. "Llegué al sitio" desde el aviso, en un SOS en ruta ─────────────────────────
-- alert_arrive solo sabía medir contra un sitio y en un SOS en ruta contestaba "no autorizado". Ahora, si el aviso
-- es un SOS en ruta, entrega la llegada a su dueña (panic_arrive). Lo demás queda igual que estaba.
create or replace function public.alert_arrive(p_alert_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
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
  v_hm text;
begin
  select * into a from public.alerts where id = p_alert_id for update;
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
end $function$;

-- Quién cierra el pánico de un administrador (el único administrador cierra el suyo y queda escrito) NO se define aquí:
-- es la regla del PR 210 (private.panic_own_alert, con private.panic_sole_admin dentro, y private.panic_own_case_guard).
