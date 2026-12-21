-- La alarma se repite hasta que alguien atienda (PR 2 del plan de arreglos) y la web escucha (PR 3), 2026-12-21.
--
-- Causa de raíz (auditoría H-01, H-02, H-03 y sesión con el móvil real M-02, M-04): avisar se trataba como
-- "mandé un mensaje", no como "alguien se enteró".
--   a) Una roja sonaba una vez al nacer y una vez al pasar al administrador; después ningún reloj la miraba.
--   b) El pánico salía por un camino propio (send-panic-push): una sola llamada, sin reintento, anotada como
--      enviada antes de enviar. El pánico reabierto solo llamaba a los administradores.
--   c) Quién recibe estaba escrito en dos lugares (SQL para alertas, la función de envío para el pánico) y
--      ninguno miraba si la persona tenía por dónde recibir.
--   d) La web no tenía cómo enterarse de un aviso: solo existían fichas de teléfono.
--
-- Reglas, cada una en un solo lugar:
--   1. "Tiene dónde recibir" = private.can_hear(persona): cuenta activa y (teléfono con sesión viva O página
--      web abierta que suena, vista hace menos de 90 s).
--   2. Todo aviso que suena es una fila de push_outbox (la cola con reintentos). El pánico entra a esa cola:
--      private.panic_ring decide a quién (private.panic_audience) y send-push solo envía. La fila guarda el
--      resultado por persona (enviado al teléfono, sonó en la página, sin dónde recibir).
--   3. Una roja sin atender (private.alert_status = nueva o tomada_vencida) y un pánico sin atender vuelven a
--      sonar cada private.alarm_repeat_minutes() (5) hasta que alguien atienda. Rojas: hasta 24 h; pánico: 12 h.
--   4. Si nadie del primer escalón tiene dónde recibir, el aviso sube de inmediato al administrador y a
--      monitoreo, y el caso lo dice (private.alert_escalate_unreachable).
--   5. La web pregunta cada 15 s qué le toca sonar (public.web_listen) y confirma lo que sonó (public.web_heard).
--   6. H-25: el reloj de números de emergencia ya no revive una alerta cerrada ni le cambia la fecha: abre una nueva.
-- Publicación: la función send-push se publica ANTES que esta migración (build.yml y staging.yml), y funciona igual
-- con la base de antes. Así nunca hay base nueva con función vieja (un pánico llegaría como aviso normal, sin sirena).

-- ───────────────────────── 1. Tablas ─────────────────────────
alter table public.push_outbox
  add column subject_id uuid,
  add column web_heard_at timestamptz;
comment on column public.push_outbox.subject_id is 'Alerta (alerts.id) o pánico (panic_events.id) del que habla el aviso.';
comment on column public.push_outbox.web_heard_at is 'Una página web abierta de esta persona lo hizo sonar o lo mostró.';

update public.push_outbox o
   set subject_id = s.id::uuid
  from (select id as row_id, coalesce(data ->> 'alert_id', data ->> 'event_id') as id from public.push_outbox) s
 where s.row_id = o.id and s.id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';

create index push_outbox_subject_idx on public.push_outbox (subject_id, created_at) where subject_id is not null;
create index push_outbox_user_idx on public.push_outbox (user_id, created_at desc);

-- Cuántas veces sonó cada alerta o pánico y cuándo fue la última. Aparte de alerts/panic_events para que cada
-- repetición no dispare sus disparadores ni recargue las pantallas.
create table private.alarm_rings (
  subject_id uuid primary key,
  ring_count int not null default 0,
  last_ring_at timestamptz not null default now()
);

-- Páginas web abiertas que suenan. Una fila por sesión de entrada; se borra sola al terminar la sesión.
create table public.web_listeners (
  session_id uuid primary key references auth.sessions(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid references public.companies(id) on delete cascade,
  sound boolean not null default false,
  notif boolean not null default false,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now()
);
create index web_listeners_user_idx on public.web_listeners (user_id);
alter table public.web_listeners enable row level security; -- sin políticas: solo por funciones
comment on table public.web_listeners is
  'Navegadores con la página abierta. sound = el navegador ya deja sonar; notif = permiso de notificaciones dado.';

-- ───────────────────────── 2. Utilidades ─────────────────────────
create or replace function private.alarm_repeat_minutes() returns int
language sql immutable set search_path to '' as $$ select 5 $$;

-- Un fallo del servidor que no debe tumbar lo principal se anota (una vez por hora y por motivo), nunca se calla.
create or replace function private.server_error(p_area text, p_message text) returns void
language plpgsql security definer set search_path to '' as $$
declare v_fp text := md5('srv:' || p_area || ':' || left(coalesce(p_message, ''), 120));
begin
  raise warning '%: %', p_area, p_message;
  if not exists (select 1 from public.app_errors where fp = v_fp and created_at > now() - interval '1 hour') then
    insert into public.app_errors (platform, area, build, fp, message)
    values ('servidor', p_area, 'servidor', v_fp, left(coalesce(p_message, 'sin detalle'), 400));
  end if;
end $$;

-- Una página abierta cuenta si puede sonar o notificar y preguntó hace poco. Única copia de esta condición.
create or replace function private.web_hears(w public.web_listeners) returns boolean
language sql stable set search_path to '' as $$
  select (w.sound or w.notif) and w.last_seen > now() - interval '90 seconds'
$$;

create or replace function private.can_hear(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.profiles p where p.id = p_user and p.active)
     and (exists (select 1 from public.device_tokens d
                   where d.user_id = p_user and d.session_id is not null and d.platform = 'android')
          or exists (select 1 from public.web_listeners w
                      where w.user_id = p_user and private.web_hears(w)))
$$;

-- La cola anota de qué alerta o pánico habla cada aviso (para el registro "a quién se avisó").
create or replace function private.push_enqueue(p_user uuid, p_company uuid, p_kind text, p_title text, p_body text,
  p_key text, p_data jsonb default '{}'::jsonb, p_ttl interval default '00:30:00'::interval)
returns void language sql security definer set search_path to '' as $$
  insert into public.push_outbox (user_id, company_id, kind, title, body, data, dedupe_key, expires_at, subject_id)
  select p_user, p_company, p_kind, left(p_title, 120), left(coalesce(p_body, ''), 400),
         coalesce(p_data, '{}'::jsonb), p_key, now() + p_ttl,
         case when s.id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then s.id::uuid end
    from (select coalesce(p_data ->> 'alert_id', p_data ->> 'event_id') as id) s
   where p_user is not null
  on conflict (dedupe_key) do nothing
$$;

create or replace function private.ring_mark(p_subject uuid) returns int
language sql security definer set search_path to '' as $$
  insert into private.alarm_rings as r (subject_id, ring_count, last_ring_at) values (p_subject, 1, now())
  on conflict (subject_id) do update set ring_count = r.ring_count + 1, last_ring_at = now()
  returning ring_count
$$;

-- ───────────────────────── 3. Alertas: subir y repetir ─────────────────────────
-- Único lugar que pasa una alerta al administrador y a monitoreo por decisión del sistema.
create or replace function private.alert_auto_escalate(p_alert uuid, p_note text, p_push_title text, p_push_body text)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  a public.alerts%rowtype;
  v_site text;
  v_n int;
  u uuid;
begin
  update public.alerts
     set case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true
   where id = p_alert and case_state = 'open'
  returning * into a;
  if a.id is null then return false; end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system', p_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'escalated', p_note);
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    v_n := private.ring_mark(a.id); -- subir cuenta como una vez más que sonó (y la repetición espera desde aquí)
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role::text in ('company_admin', 'monitoreo') loop
      perform private.push_enqueue(u, a.company_id, 'alert', p_push_title || left(a.title, 70),
        coalesce(v_site || ' · ', '') || p_push_body,
        'case_auto:' || a.id::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id, 'ring', v_n, 'sev', a.severity,
                           'notice_key', 'alert:' || a.id::text),
        interval '12 hours');
    end loop;
  exception when others then
    perform private.server_error('alert_auto_escalate', sqlerrm);
  end;
  return true;
end $$;

-- Si nadie del primer escalón tiene dónde recibir, no se espera el plazo: sube ya y el caso lo dice.
create or replace function private.alert_escalate_unreachable(p_alert uuid) returns boolean
language plpgsql security definer set search_path to '' as $$
declare
  a public.alerts%rowtype;
  v_has_sup boolean;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null or a.case_state <> 'open' or a.resolved_at is not null or a.reviewed_at is not null
     or a.first_response_at is not null or a.severity not in ('red', 'orange') or a.source = 'panic'
     or a.title like 'Supervisor sin actividad%' then
    return false;
  end if;
  if exists (select 1 from private.alert_recipients(a.company_id, a.site_id) u
              where u is distinct from a.guard_id and private.can_hear(u)) then
    return false;
  end if;
  v_has_sup := exists (select 1 from public.supervisor_sites ss
                         join public.profiles p on p.id = ss.supervisor_id and p.active
                        where ss.site_id = a.site_id);
  return private.alert_auto_escalate(a.id,
    case when v_has_sup
         then 'Ningún supervisor de este sitio tiene dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato al administrador y a monitoreo.'
         else 'Sitio sin supervisor y la administración no tiene dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato también a monitoreo.' end,
    '⏱ Sin supervisor que reciba el aviso: ',
    case when v_has_sup then 'El supervisor no tiene dónde recibirla. Atiéndela tú.'
         else 'Sitio sin supervisor. Atiéndela tú.' end);
end $$;

create or replace function private.alert_notify() returns trigger
language plpgsql security definer set search_path to '' as $$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.title not in ('Puesto sin guarda', 'Falta un guarda en el puesto')) then
    return new;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = new.site_id;
    for u in select * from private.alert_recipients(new.company_id, new.site_id) loop
      if u is distinct from new.guard_id then
        perform private.push_enqueue(
          u, new.company_id, 'alert',
          case new.severity when 'red' then '🔴 ' else '🟠 ' end || new.title,
          coalesce(v_site || ' · ', '') || coalesce(left(case when v_site is not null and new.detail like v_site || ': %'
                                                       then substr(new.detail, length(v_site) + 3) else new.detail end, 300), ''),
          'alert:' || new.id::text || ':' || u::text,
          jsonb_build_object('site_id', new.site_id, 'alert_id', new.id, 'ring', 0, 'sev', new.severity,
                             'notice_key', 'alert:' || new.id::text),
          interval '6 hours');
      end if;
    end loop;
    perform private.ring_mark(new.id);
    perform private.alert_escalate_unreachable(new.id);
  exception when others then
    perform private.server_error('alert_notify', sqlerrm);
  end;
  return new;
end $$;

-- El reloj de plazos usa el mismo paso de subida (los textos no cambian).
create or replace function private.case_escalate_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select a.id,
           case when a.severity = 'red' then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                else c.alert_escalation_minutes end as mins,
           exists (select 1 from public.supervisor_sites ss
                    join public.profiles p on p.id = ss.supervisor_id and p.active
                   where ss.site_id = a.site_id) as has_sup
      from public.alerts a
      join public.companies c on c.id = a.company_id
     where a.case_state = 'open' and a.resolved_at is null and a.first_response_at is null
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.title not like 'Supervisor sin actividad%'
       and a.created_at > now() - interval '12 hours'
       and greatest(a.created_at, coalesce((select max(m.created_at) from public.alert_messages m
                                             where m.alert_id = a.id and m.author_role = 'guard'), a.created_at))
           <= now() - make_interval(mins => case when a.severity = 'red'
                                                 then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                                                 else c.alert_escalation_minutes end)
     order by a.created_at
     limit 100
     for update of a skip locked
  loop
    if private.alert_auto_escalate(r.id,
         case when r.has_sup
              then 'Supervisor sin responder: nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.'
              else 'Sin supervisor asignado a este sitio y nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.' end,
         '⏱ Supervisor sin responder (' || r.mins || ' min): ',
         case when r.has_sup then 'El supervisor no la atendió. Atiéndela tú.' else 'Sitio sin supervisor. Atiéndela tú.' end) then
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;

-- A quién le suena una roja que sigue sin atender: el primer escalón siempre y, si ya subió, administración y monitoreo.
create or replace function private.alert_ring_audience(p_alert uuid) returns setof uuid
language sql stable security definer set search_path to '' as $$
  select distinct x.u
    from public.alerts a
    cross join lateral (
      select r as u from private.alert_recipients(a.company_id, a.site_id) r
      union
      select p.id from public.profiles p
       where a.case_state = 'escalated' and p.company_id = a.company_id and p.active
         and p.role::text in ('company_admin', 'monitoreo')) x
   where a.id = p_alert and x.u is distinct from a.guard_id
$$;

create or replace function private.alert_ring(p_alert uuid, p_title text default null, p_body text default null)
returns int language plpgsql security definer set search_path to '' as $$
declare
  a public.alerts%rowtype;
  v_site text;
  v_n int;
  v_min int;
  v_sent int := 0;
  u uuid;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null then return 0; end if;
  select s.name into v_site from public.sites s where s.id = a.site_id;
  v_n := private.ring_mark(a.id);
  v_min := greatest(1, round(extract(epoch from now() - a.created_at) / 60)::int);
  for u in select * from private.alert_ring_audience(a.id) loop
    perform private.push_enqueue(u, a.company_id, 'alert',
      coalesce(p_title, '🔴 Sin atender hace ' || v_min || ' min: ' || left(a.title, 70)),
      coalesce(v_site || ' · ', '') || coalesce(p_body, 'Nadie la está atendiendo. Ábrala y atiéndala.'),
      'alert_ring:' || a.id::text || ':' || v_n || ':' || u::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id, 'ring', v_n, 'sev', 'red',
                         'notice_key', 'alert:' || a.id::text),
      make_interval(mins => private.alarm_repeat_minutes() * 2));
    v_sent := v_sent + 1;
  end loop;
  return v_sent;
end $$;

-- Un caso amarillo o naranja que SUBE a rojo (el mismo hecho se agravó: "un hecho, un caso") suena como roja
-- en ese momento, por el mismo camino que cualquier otra vez que suena. Antes mandaba un aviso propio, sin
-- sonido en la web y sin mirar si alguien podía recibirlo.
create or replace function private.alert_one_case() returns trigger
language plpgsql security definer set search_path to '' as $$
declare
  m public.alerts%rowtype;
begin
  if new.site_id is null or new.source not in ('late_start', 'relief')
     or new.title = 'Falta un guarda en el puesto' then
    return new;
  end if;
  if exists (select 1 from public.alert_merged x where x.source = new.source and x.source_id = new.source_id) then
    return null;                       -- ya agregada a su caso en una vuelta anterior
  end if;
  if exists (select 1 from public.alerts x where x.source = new.source and x.source_id = new.source_id) then
    return new;                        -- la misma alerta de siempre (el insert la ignora)
  end if;
  select * into m from public.alerts a
   where a.site_id = new.site_id and a.source in ('late_start', 'relief')
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '12 hours'
     and (a.post_id is null or new.post_id is null or a.post_id = new.post_id)
     and a.title <> 'Falta un guarda en el puesto'
     and ((new.title <> 'No entregó el puesto' and a.title <> 'No entregó el puesto')
          or a.guard_id is not distinct from new.guard_id)
   order by (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1;
  if not found then
    return new;
  end if;
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            left(new.title || coalesce(' · ' || new.detail, ''), 600));
    if new.severity = 'red' and m.severity <> 'red' then
      update public.alerts set severity = 'red', title = new.title where id = m.id;
      perform private.alert_ring(m.id, left('🔴 ' || new.title, 120), coalesce(new.detail, ''));
      perform private.alert_escalate_unreachable(m.id);
    end if;
  exception when others then
    perform private.server_error('alert_one_case', sqlerrm);
    return new;
  end;
  return null;
end $$;
revoke all on function private.alert_one_case() from public, anon, authenticated;

create or replace function private.alarm_repeat_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select a.id
      from public.alerts a
      left join private.alarm_rings g on g.subject_id = a.id
     where a.severity = 'red' and a.source <> 'panic'
       and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
       and a.created_at > now() - interval '24 hours'
       and private.alert_status(a) in ('nueva', 'tomada_vencida')
       and coalesce(g.last_ring_at, a.created_at) <= now() - make_interval(mins => private.alarm_repeat_minutes())
     order by a.created_at
     limit 200
     for update of a skip locked
  loop
    begin
      -- Si el escalón se quedó sin nadie que reciba, sube: subir ya avisa, no se suena dos veces en la misma vuelta.
      if not private.alert_escalate_unreachable(r.id) then
        perform private.alert_ring(r.id);
      end if;
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('alarm_repeat_tick', sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

create index alerts_red_open_idx on public.alerts (created_at)
  where severity = 'red' and resolved_at is null and reviewed_at is null and case_state <> 'closed';

-- ───────────────────────── 4. Pánico en la cola ─────────────────────────
-- Único lugar que decide a quién le suena un pánico. Motivos:
--   first    = al nacer: supervisores del sitio, monitoreo (los de turno; si nadie, todos) y compañeros del sitio;
--              la administración también si ya está marcado como subido (ver panic_ring).
--   escalate = 2 min sin atender: administración.
--   repeat   = cada 5 min sin atender: los de "first" (administración incluida si ya subió).
--   reopen   = quien atendió no marcó llegada: todos.
--   attended = callar la sirena de los demás: todos los que pudieron recibirlo, menos quien atendió.
--   closed   = el pánico se cerró: todos, también cuentas ya inactivas (una sirena sonando se apaga igual).
-- Nunca a quien lo activó. peer = es compañero del sitio (recibe la versión con "Voy").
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

-- Pone en la cola el aviso de pánico para cada persona que le toca. Devuelve a cuántas.
create or replace function private.panic_ring(p_event uuid, p_reason text) returns int
language plpgsql security definer set search_path to '' as $$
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
  if p_reason in ('first', 'repeat', 'reopen') then
    v_n := private.ring_mark(e.id);
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 PÁNICO: ' || coalesce(e.sender_name, 'Alguien') || ' · ' || coalesce(v_site, 'Sitio');
    v_body := case p_reason when 'first' then 'Presionó el botón de pánico. Abra la app.'
                            when 'reopen' then 'La ayuda no marcó llegada. Vuelve a sonar.'
                            else 'Sigue sin atender. Abra la app.' end;
  elsif p_reason = 'escalate' then
    v_n := coalesce((select g.ring_count from private.alarm_rings g where g.subject_id = e.id), 0);
    v_key := 'panic_esc:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 PÁNICO sin atender: ' || coalesce(e.sender_name, 'Alguien') || ' · ' || coalesce(v_site, 'Sitio');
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
end $$;

comment on column public.panic_events.push_sent_at is 'Cuándo se puso en la cola el primer aviso (el resultado por persona está en push_outbox).';

-- El pánico queda guardado aunque el aviso falle; el fallo se anota y el reloj de 30 s vuelve a intentarlo.
create or replace function private.panic_push() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  begin
    perform private.panic_ring(new.id, 'first');
  exception when others then
    perform private.server_error('panic_push', sqlerrm);
  end;
  return null;
end $$;

create or replace function private.panic_attended_push() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  begin
    perform private.panic_ring(new.id, 'attended');
  exception when others then
    perform private.server_error('panic_attended_push', sqlerrm);
  end;
  return null;
end $$;

create or replace function private.panic_closed_push() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  begin
    perform private.panic_ring(new.id, 'closed');
  exception when others then
    perform private.server_error('panic_closed_push', sqlerrm);
  end;
  return null;
end $$;

-- Reloj de 30 s del pánico: (1) el primer aviso que no se pudo encolar, (2) sube a la administración a los 2 min,
-- (3) repite cada 5 min mientras nadie atienda, (4) empuja la cola si quedó un aviso de pánico sin salir.
create or replace function private.panic_admin_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  e record;
  n int := 0;
begin
  for e in
    select pe.id,
           pe.push_sent_at is null as never_rang,
           pe.escalated_at is null and coalesce(pe.happened_at, pe.created_at) < now() - interval '2 minutes'
             and pe.created_at > now() - interval '2 hours' as to_admin,
           coalesce(g.last_ring_at, pe.created_at) <= now() - make_interval(mins => private.alarm_repeat_minutes()) as again
      from public.panic_events pe
      left join private.alarm_rings g on g.subject_id = pe.id
     where pe.closed_at is null and pe.attended_at is null
       and pe.created_at > now() - interval '12 hours'
     order by pe.created_at
     for update of pe skip locked
  loop
    begin
      if e.never_rang then
        perform private.panic_ring(e.id, 'first');
        n := n + 1;
      end if;
      if e.to_admin then
        update public.panic_events set escalated_at = now() where id = e.id and escalated_at is null;
        if found then
          perform private.panic_ring(e.id, 'escalate');
          n := n + 1;
        end if;
      end if;
      if e.again and not e.never_rang then
        perform private.panic_ring(e.id, 'repeat');
        n := n + 1;
      end if;
    exception when others then
      perform private.server_error('panic_admin_tick', sqlerrm);
    end;
  end loop;
  if exists (select 1 from public.push_outbox
              where kind in ('panic', 'panic_attended', 'panic_closed')
                and sent_at is null and tries < 3 and expires_at > now()
                and created_at < now() - interval '10 seconds'
                and (claimed_at is null or claimed_at < now() - interval '50 seconds')) then
    perform private.push_call(null);
  end if;
  return n;
end $$;

-- Pánico reabierto (quien atendió no marcó llegada): vuelve a sonar a TODOS, no solo a la administración.
create or replace function private.panic_help_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  e record;
  n int := 0;
  v_hm text;
begin
  for e in
    select pe.id, pe.company_id, pe.site_id, pe.post_id, pe.attended_name, pe.help_eta
      from public.panic_events pe
     where pe.closed_at is null and pe.attended_at is not null and pe.help_arrived_at is null and pe.help_eta <= now()
       and pe.created_at > now() - interval '12 hours'
     for update skip locked
  loop
    v_hm := private.hora(e.company_id, e.help_eta);
    update public.panic_events
       set attended_by = null, attended_name = null, attended_at = null, help_eta = null,
           escalated_at = now(), reopen_count = reopen_count + 1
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
      perform private.panic_ring(e.id, 'reopen');
    exception when others then
      perform private.server_error('panic_help_tick', sqlerrm);
    end;
    n := n + 1;
  end loop;
  return n;
end $$;

-- A qué fichas va cada aviso de la cola. Callar un pánico cerrado va a TODA ficha de la persona, aunque su sesión
-- haya terminado o la cuenta esté inactiva: una sirena que ya suena en ese teléfono tiene que apagarse.
create or replace function public.push_outbox_tokens(p_ids uuid[])
returns table (outbox_id uuid, token_id uuid, token text, farewell boolean)
language sql stable security definer set search_path to '' as $$
  select o.id, d.id, d.token, o.kind = 'session_revoked'
    from public.push_outbox o
    join public.device_tokens d on d.user_id = o.user_id and d.platform = 'android'
   where o.id = any (p_ids)
     and case when o.kind = 'session_revoked' then d.session_id is null
              when o.kind = 'panic_closed' then true
              -- La sirena solo sale si el pánico sigue abierto y sin atender en este instante (también en un reintento).
              when o.kind = 'panic' then d.session_id is not null
                   and exists (select 1 from public.profiles p where p.id = o.user_id and p.active)
                   and exists (select 1 from public.panic_events e
                                where e.id = o.subject_id and e.attended_at is null and e.closed_at is null)
              else d.session_id is not null
                   and exists (select 1 from public.profiles p where p.id = o.user_id and p.active)
         end;
$$;
revoke all on function public.push_outbox_tokens(uuid[]) from public, anon, authenticated;
grant execute on function public.push_outbox_tokens(uuid[]) to service_role;

-- ───────────────────────── 5. A quién se avisó (para el caso) ─────────────────────────
create or replace function private.alert_rings_data(p_alert uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'at', o.created_at, 'ring', coalesce((o.data ->> 'ring')::int, 0),
           'name', p.full_name, 'role', p.role,
           'phone', o.sent_at is not null,
           'web', o.web_heard_at is not null,
           'state', case when o.sent_at is not null or o.web_heard_at is not null then 'ok'
                         when o.last_error like 'ya no hizo falta%' then 'moot'
                         when o.last_error = 'sin teléfono registrado' then 'nowhere'
                         when o.tries >= 3 or o.expires_at < now() then 'failed'
                         else 'pending' end)
           order by o.created_at, p.full_name), '[]'::jsonb)
    from public.alerts a
    join public.push_outbox o
      on o.subject_id in (a.id, case when a.source = 'panic' then a.source_id end)
     and (o.kind = 'panic' or (o.kind = 'alert' and o.data ? 'ring'))
    join public.profiles p on p.id = o.user_id
   where a.id = p_alert
     and (a.company_id = private.user_company() or private.user_role()::text = 'super_admin')
$$;

-- Quien puede ver la alerta (la política de `alerts` decide) ve a quién se avisó y si tenía dónde recibir.
create or replace function public.alert_rings(p_alert uuid) returns jsonb
language plpgsql stable set search_path to '' as $$
begin
  if not exists (select 1 from public.alerts a where a.id = p_alert) then
    return '[]'::jsonb;
  end if;
  return private.alert_rings_data(p_alert);
end $$;
revoke all on function public.alert_rings(uuid) from public, anon;
grant execute on function public.alert_rings(uuid) to authenticated;
revoke all on function private.alert_rings_data(uuid) from public, anon;
grant execute on function private.alert_rings_data(uuid) to authenticated;

-- ───────────────────────── 6. La web escucha ─────────────────────────
-- La página abierta de administración, supervisor o monitoreo llama cada 15 s: deja dicho que está viva y si
-- puede sonar, y recibe lo que le toca sonar (avisos de alarma y pánico puestos en la cola para esta persona).
create or replace function public.web_listen(p_sound boolean, p_notif boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_sid uuid := nullif((select auth.jwt()) ->> 'session_id', '')::uuid;
  v_role text := private.user_role()::text;
begin
  if v_uid is null or v_role is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_role not in ('company_admin', 'supervisor', 'monitoreo') then
    return jsonb_build_object('now', now(), 'rings', '[]'::jsonb);
  end if;
  if v_sid is not null and exists (select 1 from auth.sessions s where s.id = v_sid) then
    insert into public.web_listeners as w (session_id, user_id, company_id, sound, notif)
    values (v_sid, v_uid, private.user_company(), coalesce(p_sound, false), coalesce(p_notif, false))
    on conflict (session_id) do update
      set sound = excluded.sound, notif = excluded.notif, last_seen = now()
      where w.sound <> excluded.sound or w.notif <> excluded.notif or w.last_seen < now() - interval '30 seconds';
  end if;
  return jsonb_build_object(
    'now', now(),
    'rings', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'kind', o.kind, 'title', o.title, 'body', o.body,
                                          'data', o.data, 'at', o.created_at) order by o.created_at)
        from public.push_outbox o
       where o.user_id = v_uid and o.web_heard_at is null and o.expires_at > now()
         and o.created_at > now() - interval '2 minutes'
         and (o.kind in ('panic', 'panic_attended', 'panic_closed') or (o.kind = 'alert' and o.data ? 'ring'))),
      '[]'::jsonb));
end $$;
revoke all on function public.web_listen(boolean, boolean) from public, anon;
grant execute on function public.web_listen(boolean, boolean) to authenticated;

-- La página confirma lo que de verdad sonó o mostró.
create or replace function public.web_heard(p_ids uuid[]) returns void
language sql security definer set search_path to '' as $$
  update public.push_outbox o set web_heard_at = now()
   where o.id = any (p_ids) and o.user_id = (select auth.uid()) and o.web_heard_at is null
$$;
revoke all on function public.web_heard(uuid[]) from public, anon;
grant execute on function public.web_heard(uuid[]) to authenticated;

-- La franja de cada rol y la tarjeta "Quién recibe avisos" cuentan también la página abierta que suena.
create or replace function public.my_push_status() returns jsonb
language sql stable security definer set search_path to '' as $$
  select case when (select auth.uid()) is null then null else jsonb_build_object(
    'here', exists (select 1 from public.device_tokens d
                     where d.user_id = (select auth.uid())
                       and d.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid),
    'web_here', exists (select 1 from public.web_listeners w
                         where w.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid
                           and private.web_hears(w)),
    'phones', coalesce((
      select jsonb_agg(jsonb_build_object('label', d.device_label, 'since', d.updated_at,
                                          'here', d.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid)
                       order by d.updated_at desc)
        from public.device_tokens d
       where d.user_id = (select auth.uid()) and d.session_id is not null), '[]'::jsonb)) end
$$;

create or replace function public.company_push_status(p_company uuid default null) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid := coalesce((select p.company_id from public.profiles p where p.id = v_uid), p_company);
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(x order by (x ->> 'phones')::int > 0 or (x ->> 'web')::boolean, x ->> 'rank', x ->> 'name')
    from (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name, 'role', p.role,
        'rank', case p.role when 'company_admin' then 1 when 'monitoreo' then 2 when 'supervisor' then 3 else 4 end,
        'phones', (select count(*) from public.device_tokens d where d.user_id = p.id and d.session_id is not null),
        'web', exists (select 1 from public.web_listeners w
                        where w.user_id = p.id and private.web_hears(w)),
        'labels', coalesce((select jsonb_agg(coalesce(d.device_label, 'Teléfono') order by d.updated_at desc)
                              from public.device_tokens d where d.user_id = p.id and d.session_id is not null), '[]'::jsonb),
        'since', (select max(d.updated_at) from public.device_tokens d where d.user_id = p.id and d.session_id is not null),
        'app_version', (select d.app_version from public.device_tokens d
                         where d.user_id = p.id and d.session_id is not null order by d.updated_at desc limit 1)) as x
      from public.profiles p
      where p.company_id = v_company and p.active
        and p.role in ('company_admin', 'monitoreo', 'supervisor', 'guard')) q), '[]'::jsonb);
end $$;

-- ───────────────────────── 7. H-25: números de emergencia, aviso nuevo por cada vez ─────────────────────────
-- Antes revivía la alerta ya revisada y le cambiaba la fecha (el historial no se toca). Ahora: si no hay una
-- abierta para el sitio, abre una NUEVA; la revisada queda como estaba.
create or replace function private.emergency_gap_tick() returns void
language plpgsql security definer set search_path to '' as $$
declare
  s record;
  v_missing text;
  v_detail text;
begin
  for s in
    select st.id, st.company_id, st.name,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'police') as has_police,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'fire') as has_fire
      from public.sites st
      join public.companies c on c.id = st.company_id
     where st.active and st.status = 'approved' and c.active
  loop
    v_missing := concat_ws(' y ', case when not s.has_police then 'Policía' end, case when not s.has_fire then 'Bomberos' end);
    begin
      if v_missing <> '' then
        v_detail := s.name || ': falta ' || v_missing || '. Si hay una emergencia el guarda no tendrá a quién llamar.';
        update public.alerts set detail = v_detail
         where site_id = s.id and source = 'other' and title = 'Sitio sin números de emergencia'
           and reviewed_at is null and detail is distinct from v_detail;
        if not exists (select 1 from public.alerts a
                        where a.site_id = s.id and a.source = 'other' and a.title = 'Sitio sin números de emergencia'
                          and a.reviewed_at is null) then
          insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
          values (s.company_id, s.id, 'other', gen_random_uuid(), 'red', 'Sitio sin números de emergencia', v_detail);
        end if;
      else
        update public.alerts
           set reviewed_at = now(), review_outcome = 'justified', review_note = 'Se cargaron los números de emergencia.'
         where site_id = s.id and source = 'other' and reviewed_at is null
           and title = 'Sitio sin números de emergencia';
      end if;
    exception when others then
      perform private.server_error('emergency_gap_tick', sqlerrm);
    end;
  end loop;
end $$;

-- ───────────────────────── 8. Relojes ─────────────────────────
do $mig$
begin
  perform cron.unschedule('alarm-repeat') where exists (select 1 from cron.job where jobname = 'alarm-repeat');
  -- 58 s: no coincide con los relojes de 55, 56, 57 y 59 s ni con el minuto en punto.
  perform cron.schedule('alarm-repeat', '58 seconds', 'select private.alarm_repeat_tick()');
end $mig$;
