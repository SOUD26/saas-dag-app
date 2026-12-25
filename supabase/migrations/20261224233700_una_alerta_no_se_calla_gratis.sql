-- Una alerta sin resolver siempre sube, y la administración es la última (Isaac, 24 dic 2026).
-- Diagnóstico: fallas F2, F3 y decisiones D2 y D7 de "otros fallos lógicos en Seguridad" (24 dic).
--
-- CAUSA: cinco funciones decidían por su cuenta si una alerta seguía subiendo, cada una con otra pregunta:
--   · case_escalate_tick miraba "¿alguien escribió algo?" (first_response_at): un "ok" en el chat la frenaba para siempre,
--     y además solo miraba 12 horas y un mensaje del guarda reiniciaba la cuenta;
--   · alert_respond ponía amarilla la alerta con "Entendido", "Lo llamo" o "Envío apoyo": callada para todos, sin límite;
--   · alert_auto_escalate avisaba a la administración y a monitoreo a la vez; monitoreo no oía nada antes;
--   · set_alert_escalation aceptaba de 1 a 240 minutos y había un solo tiempo.
--
-- CORRECCIÓN (contrato de alertas v2, "Decisiones del 24 dic"):
--   N1 Qué frena la subida lo contesta UNA función: private.alert_hold. Frenan un compromiso vigente con nombre y hora,
--      alguien en el sitio, la causa que terminó sola y el cierre de una persona. Nada más.
--   N2 "Entendido" (y "Lo llamo", "Envío apoyo") es por persona: calla el teléfono de quien lo toca (private.alert_acks).
--   N3 Escalera de tres pasos: supervisores del sitio, monitoreo, administración (private.alert_step). Subir es de
--      private.alert_climb y de nadie más; un paso sin nadie que pueda oír se salta.
--   N4 Dos tiempos por empresa (private.alert_step_minutes; public.set_alert_steps): de 5 a 60 minutos cada uno.
--   N6 Sin ventana de 12 horas: lo abierto sube.
--   El pánico no se toca.
-- PENDIENTE de la respuesta de Isaac (pregunta 2): a quién le suena cuando vence un compromiso o alguien avisa "No puedo
-- llegar". Hasta entonces eso sigue como lo decidió el 23 dic (de una vez a supervisores, monitoreo y administración):
-- private.attend_tick, private.cover_alert_sync y private.cover_arrival_tick no cambian aquí.

-- ─────────────────────────── 1. Datos ───────────────────────────
alter table public.companies
  add column if not exists alert_step_sup_minutes int not null default 8,
  add column if not exists alert_step_mon_minutes int not null default 10;
comment on column public.companies.alert_step_sup_minutes is
  'Minutos que tienen los supervisores del sitio para comprometerse con una roja antes de que pase a monitoreo. Naranjas: el doble.';
comment on column public.companies.alert_step_mon_minutes is
  'Minutos que tiene monitoreo para comprometerse con una roja antes de que pase a la administración. Naranjas: el doble.';

-- El primer tiempo es el que cada empresa ya tenía para sus rojas (la mitad de su "escalado", mínimo 5), con el máximo
-- del contrato (60). Lo que se recorta queda en la bitácora de cambios.
insert into public.audit_log (company_id, action, detail)
select c.id, 'alert_steps_set',
       'El tiempo de escalado era ' || c.alert_escalation_minutes || ' min (rojas a los '
       || greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int) || '). El máximo es 60: quedó en 60.'
  from public.companies c
 where greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int) > 60;
update public.companies
   set alert_step_sup_minutes = least(60, greatest(5, ceil(alert_escalation_minutes / 2.0)::int));
alter table public.companies
  add constraint companies_alert_step_sup_range check (alert_step_sup_minutes between 1 and 60),
  add constraint companies_alert_step_mon_range check (alert_step_mon_minutes between 1 and 60);
grant select (alert_step_sup_minutes, alert_step_mon_minutes) on public.companies to authenticated;
-- El administrador de la empresa puede actualizar su fila de companies (política companies_update_admin), y con eso
-- escribía estos tiempos directo por la API, sin mínimo ni máximo. Ahora solo entran por public.set_alert_steps.
create or replace function private.companies_alert_times_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is not null
     and (new.alert_step_sup_minutes is distinct from old.alert_step_sup_minutes
          or new.alert_step_mon_minutes is distinct from old.alert_step_mon_minutes
          or new.alert_escalation_minutes is distinct from old.alert_escalation_minutes)
     and coalesce(current_setting('saasdag.alert_steps', true), '') <> 'on' then
    raise exception 'Los tiempos de alerta se cambian en el Panel, en "Tiempos de alerta".' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_companies_alert_times_guard on public.companies;
create trigger trg_companies_alert_times_guard before update on public.companies
  for each row execute function private.companies_alert_times_guard();


alter table public.alerts
  add column if not exists monitor_at timestamptz,
  add column if not exists step_at timestamptz,
  add column if not exists hold_fails int not null default 0,
  add column if not exists call_confirmed_at timestamptz,
  add column if not exists call_reason text;
alter table public.alerts drop constraint if exists alerts_call_reason_check;
alter table public.alerts add constraint alerts_call_reason_check check (call_reason is null or call_reason = 'sin_internet');
comment on column public.alerts.call_reason is 'Por qué el teléfono no reporta, según la llamada que confirmó al guarda en el puesto. sin_internet: el supervisor o monitoreo eligió cuánto esperar (hasta private.call_wait_max_minutes). Vacío: llamada sin ese motivo.';
comment on column public.alerts.hold_fails is 'Cuántas veces se cayó un compromiso en esta alerta (dijo "voy" y no llegó, "No puedo llegar", llamada que el teléfono no confirmó). A la segunda sube directo al administrador.';
comment on column public.alerts.call_confirmed_at is 'Cuándo alguien confirmó por llamada que el guarda está en el puesto. Vale una sola vez por alerta.';
alter table public.alerts drop constraint if exists alerts_response_kind_check;
alter table public.alerts add constraint alerts_response_kind_check
  check (response_kind = any (array['ack', 'calling', 'help', 'on_way', 'text', 'call_ok', 'call_no_data']));
comment on column public.alerts.monitor_at is 'Cuándo pasó a monitoreo (paso 2 de la escalera). Vacío: sigue con los supervisores del sitio.';
comment on column public.alerts.step_at is 'Desde cuándo corre el paso en que va. Vacío: desde que nació.';

-- Quién dijo "Entendido" en cada alerta: calla SU teléfono, no el de los demás. Sin acceso por la API.
create table if not exists private.alert_acks (
  alert_id uuid not null references public.alerts (id) on delete cascade,
  user_id uuid not null,
  at timestamptz not null default now(),
  primary key (alert_id, user_id)
);
revoke all on private.alert_acks from public, anon, authenticated;

-- ─────────────────────────── 2. Las dueñas ───────────────────────────
-- ¿Esta alerta sigue la escalera? (el pánico tiene su motor; los avisos de configuración van una vez a la administración)
create or replace function private.alert_climbs(a public.alerts) returns boolean
language sql immutable set search_path = '' as $$
  select a.source <> 'panic' and a.title not like 'Supervisor sin actividad%' and not private.alert_once(a)
     and private.alert_level(a) in ('red', 'orange')
$$;

-- ¿En qué paso va? supervisor · monitoreo · admin.
create or replace function private.alert_step(a public.alerts) returns text
language sql immutable set search_path = '' as $$
  select case when a.case_state = 'closed' then null
              when a.case_state = 'escalated' then 'admin'
              when a.monitor_at is not null then 'monitoreo'
              else 'supervisor' end
$$;

-- Estado único. Un solo cambio: 'tomada' ya no depende de cuál fue la ÚLTIMA respuesta escrita. Desde hoy ese estado
-- solo lo pone un compromiso con hora ("Voy en camino" o la llamada que confirma); antes, un "Entendido" de otra persona
-- después del "voy" lo borraba sin querer.
create or replace function private.alert_status(a public.alerts) returns text
language sql immutable set search_path to '' as $$
  select case
    when a.case_state = 'closed' then 'cerrada'
    when a.review_pending and a.resolved_at is not null and a.reviewed_at is null and a.case_state = 'open' then 'por_decidir'
    when a.reviewed_at is not null or a.resolved_at is not null then 'resuelta'
    when private.alert_cause_over(a) then 'volvio_sola'
    -- F12: ya la tenía el administrador y dejó de urgir (private.fault_to_decide la pone amarilla y con la falta pendiente):
    -- también es "por decidir". No lo es si está en rojo o naranja, ni el amarillo de quien la está atendiendo.
    when a.case_state = 'escalated' and a.review_pending and a.severity = 'yellow' and a.cover_state is null
         and not private.attend_alive(a) then 'por_decidir'
    when a.cover_state = 'cubierto' or a.attend_state = 'en_sitio' then 'en_sitio'
    when a.cover_state = 'tarde' or a.attend_state = 'tarde' then 'tomada_vencida'
    when a.cover_state = 'en_camino' or private.attend_alive(a) then 'tomada' -- qué atención sigue viva lo dice su única dueña (PR 216)
    when private.alert_level(a) = 'yellow' then 'cuando_se_pueda'
    else 'nueva'
  end
$$;

-- La lee cualquiera que pueda leer una alerta (alert_status ya estaba abierta así): solo mira la fila que le pasan.
grant execute on function private.attend_alive(public.alerts) to authenticated;

-- ¿Algo frena la subida? ÚNICA dueña (N1). Solo frena lo que el estado único llama tomada (compromiso vigente con
-- nombre y hora: alguien va en camino), en el sitio, volvió sola, por decidir, resuelta o cerrada. Un "Entendido", un
-- texto, un mensaje del guarda o la edad de la alerta no cambian ese estado, así que no frenan.
create or replace function private.alert_hold(a public.alerts) returns boolean
language sql immutable set search_path = '' as $$
  select private.alert_status(a) not in ('nueva', 'tomada_vencida')
$$;

-- ¿Cuánto espera cada paso? Rojas: el tiempo de la empresa. Naranjas: el doble, con el mismo máximo.
create or replace function private.alert_step_minutes(p_company uuid, p_step text, p_level text) returns int
language sql stable security definer set search_path = '' as $$
  select least(60, case when p_level = 'red' then 1 else 2 end
                   * case when p_step = 'supervisor' then c.alert_step_sup_minutes else c.alert_step_mon_minutes end)
    from public.companies c where c.id = p_company
$$;

-- A quién le suena. Los pasos se suman: al subir, a los de abajo les sigue sonando. Con p_only, solo la gente de ese paso.
-- Lo que no sigue la escalera suena como siempre (supervisores del sitio o, si no hay, la administración).
drop function if exists private.alert_ring_audience(uuid);
create or replace function private.alert_ring_audience(p_alert uuid, p_only text default null) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select distinct x.u
    from public.alerts a
    cross join lateral (
      select ss.supervisor_id as u, 'supervisor' as st
        from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active and p.role = 'supervisor'
       where private.alert_climbs(a) and ss.site_id = a.site_id
      union all
      select r, 'supervisor' from private.alert_recipients(a.company_id, a.site_id) r where not private.alert_climbs(a)
      union all
      select p.id, 'monitoreo' from public.profiles p
       where p.company_id = a.company_id and p.active and p.role::text = 'monitoreo'
      union all
      select p.id, 'admin' from public.profiles p
       where p.company_id = a.company_id and p.active and p.role = 'company_admin') x
   where a.id = p_alert and x.u is distinct from a.guard_id
     and case when p_only is not null then x.st = p_only
              when x.st = 'supervisor' then true
              when x.st = 'monitoreo' then private.alert_step(a) in ('monitoreo', 'admin')
              else private.alert_step(a) = 'admin' end
$$;
revoke all on function private.alert_ring_audience(uuid, text) from public, anon, authenticated;

-- Subir un paso. ÚNICA que sube por la escalera (N3). Devuelve el paso al que llegó, o nada si no subió.
-- p_to = 'admin' la lleva directo a la administración (lo que solo ella decide: una falta, un corte a mano).
create or replace function private.alert_climb(p_alert uuid, p_to text default null, p_note text default null,
                                               p_push_title text default null, p_push_body text default null,
                                               p_quiet boolean default false)
returns text language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_from text;
  v_to text;
  v_min int;
  v_skip boolean := false;
  v_has_sup boolean;
  v_note text;
  v_title text;
  v_body text;
  v_site text;
  v_n int;
  u uuid;
begin
  select * into a from public.alerts x where x.id = p_alert for update;
  if a.id is null or a.case_state <> 'open' or private.alert_cause_over(a) then return null; end if; -- la causa terminó: no sube
  v_from := private.alert_step(a);
  v_to := coalesce(p_to, case when v_from = 'supervisor' then 'monitoreo' else 'admin' end);
  if v_to = 'monitoreo' and v_from <> 'supervisor' then v_to := 'admin'; end if;
  -- Un paso sin nadie que pueda oír se salta.
  if v_to = 'monitoreo' and not exists (select 1 from private.alert_ring_audience(a.id, 'monitoreo') m where private.can_hear(m)) then
    v_to := 'admin'; v_skip := p_to is null;
  end if;
  v_min := private.alert_step_minutes(a.company_id, v_from, private.alert_level(a));
  v_has_sup := exists (select 1 from private.alert_ring_audience(a.id, 'supervisor'));
  if v_to = 'monitoreo' then
    v_note := case when v_has_sup then 'Supervisor sin responder: nadie se comprometió con hora en ' || v_min || ' minutos. Pasó a monitoreo.'
                   else 'Sin supervisor asignado a este sitio. Pasó a monitoreo.' end;
    v_title := '⏱ Supervisor sin responder (' || v_min || ' min): ';
    v_body := case when v_has_sup then 'El supervisor no se ha comprometido. Atiéndala usted.' else 'Sitio sin supervisor. Atiéndala usted.' end;
    -- Por reloj, el paso nuevo corre desde que tocaba subir y no desde que el reloj lo vio (pasa cada minuto): así los atrasos no
    -- se suman y la hora que promete la pantalla se cumple. A lo más un minuto: si el reloj estuvo parado, monitoreo tiene su tiempo.
    update public.alerts x
       set monitor_at = now(),
           step_at = case when p_quiet then now()
                          else least(now(), greatest(now() - interval '1 minute',
                                                     coalesce(a.step_at, a.created_at) + make_interval(mins => v_min))) end
     where x.id = a.id;
  else
    v_note := case when v_from = 'monitoreo' then 'Monitoreo sin responder: nadie se comprometió con hora en ' || v_min || ' minutos. Pasó al administrador.'
                   when v_skip and v_has_sup then 'Supervisor sin responder: nadie se comprometió con hora en ' || v_min
                        || ' minutos, y monitoreo no tiene dónde recibir el aviso. Pasó al administrador.'
                   when v_skip then 'Sin supervisor asignado a este sitio y monitoreo no tiene dónde recibir el aviso. Pasó al administrador.'
                   else 'Pasó al administrador.' end;
    v_title := case when v_from = 'monitoreo' then '⏱ Monitoreo sin responder (' || v_min || ' min): '
                    else '⏱ Supervisor sin responder (' || v_min || ' min): ' end;
    v_body := 'Nadie se ha comprometido. Atiéndala usted.';
    update public.alerts x
       set case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true,
           monitor_at = coalesce(x.monitor_at, now()), step_at = now()
     where x.id = a.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    values (a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system', left(coalesce(p_note, v_note), 600));
  end if;
  -- Con p_quiet la nota y el sonido los pone quien la llamó (private.alert_hold_failed), a nombre de quien avisó.
  if not p_quiet then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when v_to = 'admin' then 'escalated' else 'timeline' end,
            left(coalesce(p_note, v_note), 600));
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    v_n := private.ring_mark(a.id); -- subir cuenta como una vez más que sonó (y la repetición espera desde aquí)
    -- Suena a quienes se suman: la gente del paso nuevo y la de un paso saltado (una sola vez por persona).
    for u in select m from private.alert_ring_audience(a.id, 'monitoreo') m where not p_quiet
             union
             select m from private.alert_ring_audience(a.id, 'admin') m where v_to = 'admin' and not p_quiet loop
      perform private.push_enqueue(u, a.company_id, 'alert', coalesce(p_push_title, v_title) || left(a.title, 70),
        coalesce(v_site || ' · ', '') || coalesce(p_push_body, v_body),
        'case_auto:' || a.id::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id, 'ring', v_n, 'sev', a.severity,
                           'notice_key', 'alert:' || a.id::text),
        interval '12 hours');
    end loop;
  exception when others then
    perform private.server_error('alert_climb', sqlerrm);
  end;
  return v_to;
end $$;
revoke all on function private.alert_climb(uuid, text, text, text, text, boolean) from public, anon, authenticated;

-- Lo que decide solo la administración (una falta, un corte a mano) sigue yendo directo a ella, por la misma dueña.
create or replace function private.alert_auto_escalate(p_alert uuid, p_note text, p_push_title text, p_push_body text)
returns boolean language sql security definer set search_path = '' as $$
  select private.alert_climb(p_alert, 'admin', p_note, p_push_title, p_push_body) is not null
$$;

-- El paso en que va se quedó sin nadie que pueda oír (ni teléfono con la app ni la página abierta): sube ya.
create or replace function private.alert_escalate_unreachable(p_alert uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_step text;
  v_has boolean;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null or a.case_state <> 'open' or a.resolved_at is not null or a.reviewed_at is not null
     or not private.alert_climbs(a) or private.alert_hold(a) then
    return false;
  end if;
  v_step := private.alert_step(a);
  if exists (select 1 from private.alert_ring_audience(a.id) u where private.can_hear(u)) then return false; end if;
  v_has := exists (select 1 from private.alert_ring_audience(a.id, 'supervisor'));
  return private.alert_climb(a.id, null,
    case when v_step = 'monitoreo'
         then 'Ni los supervisores del sitio ni monitoreo tienen dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato al administrador.'
         when v_has
         then 'Ningún supervisor de este sitio tiene dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato al siguiente.'
         else 'Sitio sin supervisor asignado. Pasó de inmediato al siguiente.' end,
    '⏱ Sin nadie que reciba el aviso: ',
    'El paso anterior no tiene dónde recibirla. Atiéndala usted.') is not null;
end $$;

-- El reloj que sube (tarea 'case-escalate', cada minuto). Una sola pregunta: ¿sigue la escalera, nada la frena y ya
-- pasó el tiempo de su paso? Sin ventana de horas (N6), sin mirar quién escribió (F2).
create or replace function private.case_escalate_tick() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select a.id
      from public.alerts a
     where a.case_state = 'open' and a.resolved_at is null -- solo para no recorrer el historial; la regla es la de abajo
       and private.alert_climbs(a) and not private.alert_hold(a)
       and coalesce(a.step_at, a.created_at)
           <= now() - make_interval(mins => private.alert_step_minutes(a.company_id, private.alert_step(a), private.alert_level(a)))
     order by a.created_at
     limit 100
     for update of a skip locked
  loop
    begin
      if private.alert_climb(r.id) is not null then v_n := v_n + 1; end if;
    exception when others then
      perform private.server_error('case_escalate_tick', sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

-- ¿Se repite la alarma de esta roja? Misma pregunta de "qué la frena".
create or replace function private.alarm_repeats(a public.alerts)
returns boolean language sql stable set search_path = '' as $$
  select a.severity = 'red' and a.source <> 'panic'
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '24 hours'
     and not private.alert_hold(a)
$$;

-- Sonar. La repetición (sin título) no le suena a quien ya dijo "Entendido". Un hecho nuevo (con título: alguien que iba
-- ya no va, el caso subió a rojo) le suena a todos y borra los "Entendido": hay algo que no han visto.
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
  if p_title is not null then delete from private.alert_acks k where k.alert_id = a.id; end if;
  v_n := private.ring_mark(a.id);
  v_min := greatest(1, round(extract(epoch from now() - a.created_at) / 60)::int);
  for u in select x from private.alert_ring_audience(a.id) x
            where not exists (select 1 from private.alert_acks k where k.alert_id = a.id and k.user_id = x) loop
    perform private.push_enqueue(u, a.company_id, 'alert',
      coalesce(p_title, '🔴 Sin atender hace ' || v_min || ' min: ' || left(a.title, 70)),
      coalesce(v_site || ' · ', '') || coalesce(p_body, 'Nadie se ha comprometido a atenderla. Ábrala y atiéndala.'),
      'alert_ring:' || a.id::text || ':' || v_n || ':' || u::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id, 'ring', v_n, 'sev', 'red',
                         'notice_key', 'alert:' || a.id::text),
      make_interval(mins => private.alarm_repeat_minutes() * 2));
    v_sent := v_sent + 1;
  end loop;
  return v_sent;
end $$;

-- Al nacer: suena a los supervisores del sitio y, si ninguno puede oír, sube de una vez.
create or replace function private.alert_notify() returns trigger
language plpgsql security definer set search_path to '' as $$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.title not in ('Puesto sin guarda', 'Falta un guarda en el puesto'))
     -- Nace con la causa ya terminada (private.hand_cut_after_close): no está pasando nada en el sitio. Avisa quien la sube.
     or private.alert_cause_over(new) then
    return new;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = new.site_id;
    for u in select x from private.alert_ring_audience(new.id, 'supervisor') x where not private.alert_once(new)
             union
             select x from private.alert_recipients(new.company_id, null) x where private.alert_once(new) loop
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
    if not private.alert_once(new) then perform private.alert_escalate_unreachable(new.id); end if;
  exception when others then
    perform private.server_error('alert_notify', sqlerrm);
  end;
  return new;
end $$;

-- ─────────────────────────── 3. Responder a una alerta ───────────────────────────
-- Cuánto frena la llamada que confirma (Isaac, 24 dic: 15 minutos, una sola vez).
create or replace function private.call_confirm_minutes() returns int
language sql immutable set search_path = '' as $$ select 15 $$;
-- Y si el guarda contestó que se quedó sin internet, hasta cuánto puede esperar quien llamó (Isaac, 24 dic: una hora).
create or replace function private.call_wait_max_minutes() returns int
language sql immutable set search_path = '' as $$ select 60 $$;

-- "Entendido", "Lo llamo ahora", "Envío apoyo" y un mensaje: quedan escritos y callan el teléfono de quien los tocó.
-- No cambian el color ni frenan nada. Solo "Voy en camino" (nombre y hora) compromete.
create or replace function public.alert_respond(p_alert_id uuid, p_kind text, p_note text default null::text, p_eta timestamp with time zone default null::timestamp with time zone)
returns void language plpgsql security definer set search_path to '' as $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_note text := left(private.norm_text(p_note), 300);
  v_label text;
  v_cover int;
  v_max int;
  v_state text;
  v_deadline timestamptz;
  v_hm text;
  v_text text;
  v_guard text;
  v_msg uuid;
  v_call boolean := p_kind in ('call_ok', 'call_no_data'); -- la llamada que confirma, con o sin el motivo "sin internet"
begin
  if p_kind not in ('ack', 'calling', 'help', 'on_way', 'text', 'call_ok', 'call_no_data') then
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
  -- "Hablé con él: está en el puesto". Solo donde el teléfono del guarda puede comprobarlo después, una vez por alerta.
  if v_call then
    if a.source <> 'presence' or a.guard_id is null or a.resolved_at is not null or a.case_state = 'closed'
       or private.alert_level(a) not in ('red', 'orange') then
      raise exception 'Esta alerta no se confirma por llamada.' using errcode = '22023';
    end if;
    if a.call_confirmed_at is not null then
      raise exception 'Ya se confirmó por llamada una vez y el teléfono no reportó. Mande a alguien al puesto.' using errcode = '22023';
    end if;
    if private.alert_hold(a) then
      raise exception 'Ya hay alguien atendiendo esta alerta.' using errcode = '22023';
    end if;
  end if;
  -- "Se quedó sin internet": solo explica un teléfono que no reporta, y quien llamó dice cuánto espera y qué acordaron.
  if p_kind = 'call_no_data' then
    if private.alert_kind(a) <> 'sin_senales' then
      raise exception 'El motivo "sin internet" solo vale en "Sin señales del guarda".' using errcode = '22023';
    end if;
    if v_note is null then
      raise exception 'Escriba qué le dijo el guarda y qué acordaron.' using errcode = '22023';
    end if;
    if p_eta is null or p_eta <= now() or p_eta > now() + make_interval(mins => private.call_wait_max_minutes() + 1) then
      raise exception 'Elija cuánto esperar: hasta % minutos.', private.call_wait_max_minutes() using errcode = '22023';
    end if;
  end if;
  -- La misma persona repite un botón: nada nuevo. Otra persona que también la vio sí queda anotada, y un mensaje escrito
  -- se guarda siempre, aunque diga lo mismo ("Ayuda", "Ayuda"; S10).
  if a.response_kind = p_kind and a.response_by is not distinct from v_uid
     and a.response_note is not distinct from v_note and p_kind not in ('on_way', 'text') then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje'
                         when 'call_ok' then 'Hablé con él: está en el puesto'
                         when 'call_no_data' then 'Sin internet, confirmado por llamada' else 'Entendido' end;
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

  -- Monitoreo no va en persona: su "voy" vale como "la vi". Su compromiso es mandar a alguien (cubrir).
  if p_kind in ('ack', 'calling', 'help') or (p_kind = 'on_way' and v_role = 'monitor') then
    -- N2: calla SU teléfono. La alerta sigue igual para todos y sigue subiendo.
    insert into private.alert_acks (alert_id, user_id) values (a.id, v_uid)
    on conflict (alert_id, user_id) do update set at = now();
    return;
  end if;

  -- ---- La llamada que confirma: frena con nombre y hora, una vez, hasta que el teléfono lo compruebe ----
  if v_call then
    select p.full_name into v_guard from public.profiles p where p.id = a.guard_id;
    v_deadline := case when p_kind = 'call_no_data' then least(p_eta, now() + make_interval(mins => private.call_wait_max_minutes()))
                       else now() + make_interval(mins => private.call_confirm_minutes()) end;
    update public.alerts
       set attend_orig_sev = coalesce(attend_orig_sev, a.severity), severity = 'yellow', attend_state = 'tomada',
           attend_by = v_uid, attend_name = v_name, attend_eta = v_deadline, attend_since = now(), attend_arrived_at = null,
           call_confirmed_at = now(), call_reason = case when p_kind = 'call_no_data' then 'sin_internet' end
     where id = a.id;
    -- El detalle deja de decir "No se sabe la causa" en el momento, sin esperar a que pase el reloj.
    update public.alerts set detail = replace(detail, private.silent_cause_text(null), private.silent_cause_text(a.id)) where id = a.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
            coalesce(v_name, 'Alguien') || ' habló con ' || coalesce(v_guard, 'el guarda') || ': dice que está en el puesto'
            || case when p_kind = 'call_no_data' then ', pero se quedó sin internet. Se espera a su teléfono hasta las '
                    else '. Falta que su teléfono lo confirme antes de las ' end
            || private.hora(a.company_id, v_deadline) || '. Si no reporta, vuelve a sonar y sube.');
    return;
  end if;

  -- ---- Compromiso con nombre y hora: lo único que la frena para todos ----
  if p_kind = 'on_way' and private.attend_applies(a)
     and (a.severity in ('red', 'orange') or a.attend_state is not null) then
    select c.cover_arrival_minutes into v_cover from public.companies c where c.id = a.company_id;
    if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_cover)) then
      raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_cover using errcode = '22023';
    end if;
    if private.attend_needs_presence(a) then
      v_state := 'en_camino';
      v_deadline := coalesce(p_eta, now() + make_interval(mins => v_cover));
      v_hm := private.hora(a.company_id, v_deadline);
      v_text := coalesce(v_name, 'Alguien') || ' va en camino · llega a las ' || v_hm
                || '. Si no marca "Llegué al sitio" a esa hora, la alerta vuelve a rojo y suena otra vez.';
    else
      v_state := 'tomada';
      -- Una app anterior no manda la hora: se le pone la del paso en que va, nunca más que la llegada a cubrir.
      v_max := least(v_cover, private.alert_step_minutes(a.company_id, coalesce(private.alert_step(a), 'supervisor'), private.alert_level(a)));
      v_deadline := coalesce(p_eta, now() + make_interval(mins => v_max));
      v_hm := private.hora(a.company_id, v_deadline);
      v_text := coalesce(v_name, 'Alguien') || ' se comprometió a resolverla antes de las ' || v_hm
                || '. Si no, vuelve a rojo y suena otra vez.';
    end if;
    update public.alerts
       set attend_orig_sev = coalesce(attend_orig_sev, a.severity), severity = 'yellow', attend_state = v_state, attend_by = v_uid, attend_name = v_name,
           attend_eta = v_deadline, attend_since = now(), attend_arrived_at = null
     where id = a.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_text);
  end if;
end $function$;

-- ─────────────────────────── 4. Los dos tiempos ───────────────────────────
-- Los cambia el administrador de la empresa: de 5 a 60 minutos cada uno. El súper admin puede bajar hasta 1 (pruebas).
create or replace function public.set_alert_steps(p_sup int, p_mon int, p_company uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_company uuid := coalesce(p_company, private.user_company());
  v_floor int := case when private.user_role() = 'super_admin' then 1 else 5 end;
begin
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_sup is null or p_mon is null or p_sup < v_floor or p_mon < v_floor or p_sup > 60 or p_mon > 60 then
    raise exception 'Cada tiempo va de % a 60 minutos.', v_floor using errcode = '22023';
  end if;
  perform set_config('saasdag.alert_steps', 'on', true); -- única puerta (private.companies_alert_times_guard)
  update public.companies
     set alert_step_sup_minutes = p_sup, alert_step_mon_minutes = p_mon,
         alert_escalation_minutes = p_sup * 2 -- valor anterior, solo para una app que todavía lo muestra
   where id = v_company;
  perform set_config('saasdag.alert_steps', 'off', true);
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'alert_steps_set',
          'supervisor a monitoreo ' || p_sup || ' min · monitoreo a administración ' || p_mon || ' min');
  return jsonb_build_object('sup', p_sup, 'mon', p_mon, 'admin_at', p_sup + p_mon);
end $$;
revoke all on function public.set_alert_steps(int, int, uuid) from public, anon;
grant execute on function public.set_alert_steps(int, int, uuid) to authenticated;

-- La app anterior manda un solo número (el "escalado": las rojas subían a la mitad). Vale como el primer tiempo.
create or replace function public.set_alert_escalation(p_minutes int)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_minutes is null or p_minutes < 10 or p_minutes > 120 then
    raise exception 'entre 10 y 120 minutos' using errcode = '22023';
  end if;
  perform public.set_alert_steps(ceil(p_minutes / 2.0)::int,
            (select c.alert_step_mon_minutes from public.companies c where c.id = private.user_company()));
end $$;

-- ─────────────────────────── 5. Lo que ya estaba abierto ───────────────────────────
-- Alertas que alguien calló con "Entendido", "Lo llamo" o "Envío apoyo": vuelven a su color y siguen la escalera.
insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
       '"' || case a.response_kind when 'calling' then 'Lo llamo ahora' when 'help' then 'Envío apoyo' else 'Entendido' end
       || '" ya no frena la alerta: solo la frena un compromiso con hora. Vuelve a su color y sigue subiendo.'
  from public.alerts a
 where a.case_state <> 'closed' and a.resolved_at is null
   and a.attend_state = 'tomada' and a.response_kind is distinct from 'on_way';
insert into private.alert_acks (alert_id, user_id, at)
select a.id, a.attend_by, coalesce(a.attend_since, now())
  from public.alerts a
 where a.case_state <> 'closed' and a.resolved_at is null and a.attend_by is not null
   and a.attend_state = 'tomada' and a.response_kind is distinct from 'on_way'
on conflict do nothing;
update public.alerts a
   set severity = coalesce(a.attend_orig_sev, a.severity), attend_orig_sev = null, attend_state = null, attend_eta = null
 where a.case_state <> 'closed' and a.resolved_at is null
   and a.attend_state = 'tomada' and a.response_kind is distinct from 'on_way';

-- ─────────────────────────── 6. Compromiso caído ───────────────────────────
-- ÚNICA dueña de "alguien se comprometió y no cumplió" (Isaac, 24 dic): dijo "voy" y no llegó a su hora, avisó
-- "No puedo llegar", o confirmó por llamada y el teléfono no reportó. La primera vez en la alerta suena a los
-- supervisores del sitio y a monitoreo, y al administrador solo si nadie se compromete en el tiempo de monitoreo.
-- La segunda vez en la misma alerta sube al administrador de una vez (sin ese tope, alguien diría "voy" toda la noche).
create or replace function private.alert_hold_failed(p_alert uuid, p_note text, p_title text, p_body text,
                                                     p_actor uuid default null, p_actor_name text default null,
                                                     p_actor_role text default null, p_held boolean default false)
returns text language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_to text;
  v_note text;
begin
  select * into a from public.alerts x where x.id = p_alert for update;
  if a.id is null or a.case_state = 'closed' or a.resolved_at is not null then return null; end if;
  update public.alerts x set hold_fails = x.hold_fails + 1 where x.id = a.id;
  -- Uno avisó que no llega y otro sigue yendo a tiempo: ese compromiso la sostiene, no sube. Pero la caída ya cuenta: si
  -- el otro también falla, es la segunda en la misma alerta (Isaac, 24 dic).
  if p_held then return private.alert_step(a); end if;
  v_note := p_note;
  if a.case_state = 'open' and private.alert_climbs(a) and not private.alert_cause_over(a) then
    if a.hold_fails >= 1 then
      v_note := p_note || ' Es la segunda vez que un compromiso se cae en esta alerta: pasó al administrador.';
      v_to := private.alert_climb(a.id, 'admin', v_note, null, null, true);
    else
      if private.alert_step(a) = 'supervisor' then
        v_to := private.alert_climb(a.id, 'monitoreo', p_note, null, null, true);
      else
        update public.alerts x set step_at = now() where x.id = a.id; -- el tiempo de monitoreo corre desde la caída
      end if;
      v_note := p_note || case when v_to = 'admin' then ' Monitoreo no tiene dónde recibir el aviso: pasó al administrador.'
        else ' Suena otra vez a los supervisores del sitio y a monitoreo. Si nadie se compromete en '
             || private.alert_step_minutes(a.company_id, 'monitoreo', private.alert_level(a)) || ' minutos, pasa al administrador.' end;
    end if;
  end if;
  -- A nombre de quien avisó: si fue el guarda, a los demás les sale como mensaje nuevo (public.alert_unread) con su motivo.
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, p_actor, coalesce(p_actor_name, 'Sistema'), coalesce(p_actor_role, 'system'),
          'timeline', left(v_note, 600));
  begin
    perform private.alert_ring(a.id, p_title, p_body); -- hecho nuevo: suena a todos los del paso y borra los "Entendido"
  exception when others then
    perform private.server_error('alert_hold_failed', sqlerrm);
  end;
  return coalesce(v_to, private.alert_step(a));
end $$;
revoke all on function private.alert_hold_failed(uuid, text, text, text, uuid, text, text, boolean) from public, anon, authenticated;

-- El reloj de los compromisos (tarea 'attend-tick'): a su hora vencida, la alerta vuelve a rojo y pasa por la dueña.
-- Sin ventana de horas (N6).
create or replace function private.attend_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  r record;
  v_n int := 0;
  v_body text;
  v_hm text;
  v_guard text;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id, a.title, a.attend_state, a.attend_name, a.attend_eta,
           a.attend_since, a.call_confirmed_at, a.call_reason
      from public.alerts a
     where a.attend_state in ('en_camino', 'tomada', 'en_sitio') and a.attend_eta <= now()
       and a.resolved_at is null and a.case_state <> 'closed'
       and a.cover_state is distinct from 'cubierto' -- el puesto ya tiene quien lo cubra: solo falta decidir
       and not private.alert_cause_over(a) -- la causa terminó: el plazo de quien la tomó no la sube
     order by a.attend_eta
     limit 100
     for update of a skip locked
  loop
    begin
      v_hm := private.hora(r.company_id, r.attend_eta);
      if r.attend_state = 'tomada' and r.call_confirmed_at is not distinct from r.attend_since then
        select p.full_name into v_guard from public.profiles p where p.id = r.guard_id;
        v_body := 'Vuelve a rojo: ' || coalesce(r.attend_name, 'alguien') || ' confirmó por llamada a las '
                  || private.hora(r.company_id, r.attend_since)
                  || case when r.call_reason = 'sin_internet'
                       then ' que ' || coalesce(v_guard, 'el guarda') || ' está en el puesto sin internet, y a las ' || v_hm
                            || ' su teléfono sigue sin reportar. Vaya usted o mande a alguien al puesto.'
                       else ' y el teléfono de ' || coalesce(v_guard, 'el guarda') || ' no ha reportado. Mande a alguien al puesto.' end;
      else
        v_body := case r.attend_state
          when 'en_camino' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien iba') || ' dijo que llegaba a las ' || v_hm
                                || ' y no marcó "Llegué al sitio".'
          when 'en_sitio' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien llegó') || ' llegó al sitio y la alerta sigue sin resolverse a las '
                               || v_hm || '.'
          else 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien la tomó') || ' se comprometió a resolverla antes de las '
               || v_hm || ' y sigue abierta.' end;
      end if;
      update public.alerts set severity = 'red', attend_state = 'tarde', attend_orig_sev = null where id = r.id;
      if r.site_id is not null then
        insert into public.site_log (id, company_id, site_id, author_name, author_label, category, body, happened_at)
        values (gen_random_uuid(), r.company_id, r.site_id, 'Sistema', 'Sistema', 'respuesta',
                left(r.title || ' · ' || v_body, 2000), now());
      end if;
      perform private.alert_hold_failed(r.id, v_body, '🔴 Vuelve a rojo: ' || left(r.title, 70), v_body);
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('attend_tick', sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

-- Cubrir un puesto: las dos funciones que subían solas al administrador cuando quien iba dejaba de ir ahora pasan por
-- la dueña. Es el mismo texto de la migración 20261223073700 con ese único cambio.
create or replace function private.cover_alert_sync(p_site uuid, p_post uuid, p_note text default null, p_title text default null,
                                                    p_actor uuid default null, p_actor_name text default null,
                                                    p_actor_role text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  w record;
  v_n int := 0;
  v_red boolean;
  v_fail boolean;
  v_text text;
  v_arr uuid;
  v_id uuid;
  v_post uuid;
begin
  perform private.cover_lock(p_site);
  for v_id in select x.id from private.cover_alert_rows(p_site, p_post) x order by x.created_at, x.id loop
    -- Tomarla y volver a leerla, en ese orden: lo que vale es cómo está AHORA.
    perform 1 from public.alerts z where z.id = v_id for update;
    select x.* into a from private.cover_alert_rows(p_site, p_post) x where x.id = v_id;
    continue when not found;
    v_post := coalesce(a.post_id, p_post, (select min(x.id::text)::uuid from public.site_posts x where x.site_id = p_site and x.active
                                            having count(*) = 1));
    -- Quien está anotado ya llegó y sigue cubriendo: esa alerta ya no es de "en camino". Normalmente la pasa a
    -- "Cubierto" su llegada; si la llegada y otro cambio se cruzaron, se le aplica aquí la misma regla de la llegada.
    select ar.id into v_arr from public.shift_events ar
     where ar.event = 'cover_arrived' and ar.ref_id = a.cover_event and private.cover_open(a.cover_event) limit 1;
    if v_arr is not null then
      perform private.cover_arrived_apply(v_arr);
      continue;
    end if;
    -- Quién va: primero quien va a tiempo; entre iguales, el último que mandaron.
    select q.* into w
      from (select o.*, row_number() over () as n from private.post_on_way(p_site, coalesce(a.post_id, p_post)) o) q
     order by q.late, q.n limit 1;
    if w.event_id is not null and not w.late then
      continue when p_note is null and a.cover_state = 'en_camino' and a.cover_event is not distinct from w.event_id;
      v_red := false;
      v_text := coalesce(p_note || '. ', '') || 'Sigue en camino ' || coalesce(w.name, 'otra persona') || '.';
    elsif w.event_id is not null then
      -- La anotada es justo quien no llegó a su hora: la sube el reloj de llegadas, con su aviso al administrador.
      continue when p_note is null and a.cover_event is not distinct from w.event_id;
      v_red := true;
      v_text := 'Vuelve a rojo: ' || coalesce(p_note, 'ya nadie va en camino a tiempo a cubrir este puesto') || '. '
                || coalesce(w.name, 'Quien iba') || ' tampoco ha llegado a su hora. Hay que mandar a otra persona.';
    elsif v_post is not null and not private.post_needs_guard(v_post) then
      -- R19: a esta hora el puesto ya no pide guarda. No hay a quién mandar: no vuelve a rojo ni suena.
      continue when a.cover_state = 'tarde' and p_note is null;
      update public.alerts z set cover_state = case when a.cover_state = 'en_camino' then null else z.cover_state end
       where z.id = a.id;
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, p_actor, coalesce(p_actor_name, 'Sistema'), coalesce(p_actor_role, 'system'), 'timeline',
              left(coalesce(p_note, 'La cobertura de ' || coalesce(a.cover_name, 'quien iba') || ' terminó sin que llegara')
                   || '. Ya nadie va en camino. A esta hora el puesto ya no pide guarda: no se manda a nadie más. Queda para que la administración la revise y la cierre.', 600));
      continue;
    else
      continue when p_note is null and a.cover_state = 'tarde';
      v_red := true;
      v_text := 'Vuelve a rojo: ' || coalesce(p_note, 'ya nadie va en camino a cubrir este puesto (la cobertura de '
                || coalesce(a.cover_name, 'quien iba') || ' terminó sin que llegara)')
                || '. ' || private.cover_gap_text(v_post);
    end if;
    -- A QUIÉN LE SUENA (Isaac, 24 dic; reemplaza la del 23): quien iba deja de ir sin llegar —avisó "No puedo llegar",
    -- terminó o cancelaron el turno que cubría—. Es un compromiso caído y lo decide su única dueña
    -- (private.alert_hold_failed): la primera vez suena a los supervisores del sitio y a monitoreo, y al administrador
    -- solo si nadie se compromete en su tiempo; la segunda vez en la misma alerta, al administrador de una vez.
    -- Si ya estaba "tarde" (ya se contó cuando no llegó a su hora), el aviso de ahora no cuenta otra caída.
    v_fail := v_red and a.cover_state is distinct from 'tarde';
    update public.alerts z
       set severity = case when v_red then 'red' else 'yellow' end,
           cover_state = case when v_red then 'tarde' else 'en_camino' end,
           cover_event = coalesce(w.event_id, z.cover_event), cover_shift = coalesce(w.shift_id, z.cover_shift),
           cover_by = coalesce(w.user_id, z.cover_by), cover_name = coalesce(w.name, z.cover_name),
           cover_eta = case when w.event_id is not null then w.eta else z.cover_eta end
     where z.id = a.id;
    if v_fail then
      perform private.alert_hold_failed(a.id, left(v_text, 400), coalesce(p_title, '🔴 Ya nadie va en camino a cubrir'),
                                        private.cover_gap_text(v_post), p_actor, p_actor_name, p_actor_role);
      v_n := v_n + 1;
      continue;
    end if;
    -- p_note solo llega con un "No puedo llegar": si otro sigue yendo a tiempo, cuenta la caída y no sube.
    if not v_red and p_note is not null then
      perform private.alert_hold_failed(a.id, null, null, null, p_held => true);
    end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, p_actor, coalesce(p_actor_name, 'Sistema'), coalesce(p_actor_role, 'system'),
            'timeline', left(v_text, 600));
    -- Solo se puso al día a quién se muestra (sigue yendo alguien y nadie avisó nada): no suena.
    continue when not v_red and p_note is null;
    perform private.alert_ring(a.id,
      coalesce(p_title, '🔴 Ya nadie va en camino a cubrir'),
      case when v_red then private.cover_gap_text(v_post)
           else 'Sigue en camino ' || coalesce(w.name, 'otra persona') || '. Si al puesto le falta otro guarda, mande a alguien más.' end);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function private.cover_arrival_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_id uuid;
  v_n int := 0;
  u uuid;
  v_body text;
  v_hm text;
  l record;
  v_linked int;
begin
  -- (PR 213) Primera mitad: quién no llegó a su hora.
  begin
    for r in
      select e.id as ev, e.company_id, e.site_id, e.shift_id, e.covered_by, e.covered_by_name, e.happened_at,
             e.cover_from, c.cover_arrival_minutes as mins, st.name as site_name, g.full_name as gname,
             sh.guard_id as shift_guard
        from public.shift_events e
        join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
        join public.sites st on st.id = e.site_id
        join public.companies c on c.id = e.company_id
        left join public.profiles g on g.id = sh.guard_id
       where e.event = 'covered' and e.needs_arrival
         and private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes) <= now()
         and e.happened_at > now() - interval '24 hours'
         and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id
                          and e2.happened_at > e.happened_at)
         and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
       order by e.site_id, e.id  -- (PR 213)
       limit 50
    loop
      begin  -- (PR 213) esta cobertura, sola
        -- (PR 213) El candado del sitio y, ya con él, volver a mirar: entre la lectura y el candado pudo llegar o lo pudieron cambiar.
        continue when not private.cover_lock(r.site_id, false);
        continue when not private.cover_open(r.ev)
                   or exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = r.ev);
        v_hm := private.hora(r.company_id, r.happened_at);
        v_body := coalesce(r.covered_by_name, 'La persona') || ' dijo a las ' || v_hm || ' que cubría ' || r.site_name ||
                  case when r.shift_guard is distinct from r.covered_by then ' (turno de ' || coalesce(r.gname, '?') || ')' else '' end ||
                  ' y no ha marcado "Llegué al sitio" en ' || r.mins || ' minutos. El puesto puede estar sin guarda.';
        -- Si la cobertura nació de una alerta, esa misma alerta vuelve a rojo y sube al administrador: un hecho, un caso.
        if exists (select 1 from public.alerts x where x.cover_event = r.ev) then
          for l in
            update public.alerts a
               set severity = 'red', cover_state = 'tarde'
             where a.cover_event = r.ev and a.cover_state = 'en_camino' and a.resolved_at is null and a.case_state <> 'closed'
               and not private.alert_cause_over(a)
            returning a.id, a.company_id, a.site_id, a.guard_id
          loop
            v_n := v_n + 1;
            -- Compromiso caído: lo decide su única dueña (primera vez, supervisores y monitoreo; segunda, administrador).
            perform private.alert_hold_failed(l.id,
              'Vuelve a rojo: ' || coalesce(r.covered_by_name, 'quien cubría') || ' dijo a las ' || v_hm
              || ' que iba a cubrir y no marcó "Llegué al sitio" a tiempo. El puesto puede estar sin guarda.',
              '🔴 No ha llegado a cubrir: ' || r.site_name, v_body);
          end loop;
          continue;
        end if;
        v_id := null;
        -- Nace abierta, con los supervisores del sitio, y de una vez pasa por la dueña de "compromiso caído".
        insert into public.alerts (company_id, site_id, guard_id, related_guard_id, source, source_id, severity, title, detail, shift_id)
        values (r.company_id, r.site_id, r.covered_by, case when r.shift_guard is distinct from r.covered_by then r.shift_guard end,
                'other', md5('coverlate|' || r.ev::text)::uuid, 'red',
                'Dijo que cubría y no ha llegado', v_body, r.shift_id)
        on conflict (source, source_id) do nothing
        returning id into v_id;
        if v_id is not null then
          v_n := v_n + 1;
          perform private.alert_hold_failed(v_id, r.mins || ' minutos sin marcar llegada.',
            '🔴 Dijo que cubría y no ha llegado: ' || r.site_name, v_body);
        end if;
      exception when others then
        perform private.server_error('cover_arrival_tick', 'sitio ' || r.site_id::text || ': ' || sqlerrm);
      end;
    end loop;
  exception when others then
    perform private.server_error('cover_arrival_tick', sqlerrm);
  end;
  -- (PR 213) Lo que nadie toca: el turno que alguien iba a cubrir terminó o lo cancelaron.
  begin
    v_n := v_n + private.cover_alert_tick();
  exception when others then
    perform private.server_error('cover_arrival_tick', 'poner al día: ' || sqlerrm);
  end;
  return v_n;
end $$;

-- ─────────────────────────── 7. El puesto vacío (PR 216) ───────────────────────────
-- Igual que en 20261223234500, salvo su único punto de subida (F7): pasa por la dueña de "compromiso caído".
create or replace function private.post_empty_check(p_post uuid) returns boolean
language plpgsql security definer set search_path to '' as $$
declare
  e record;
  c public.alerts%rowtype;
  v_prev public.alerts%rowtype;
  v_just public.alerts%rowtype;
  v_when timestamptz;
  v_rel uuid;
  v_key uuid;
  v_new boolean;
  v_quiet boolean := false;
  v_coming boolean;
  p record;
begin
  select * into e from private.post_empty(p_post);
  c := private.post_empty_case(p_post);
  if e.reason is null then
    if c.id is not null then perform private.post_guard_back(p_post, c); end if;
    return false;
  end if;
  if c.id is not null then
    perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
       from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
    -- Ya está en rojo: suena. O dice "en camino": si quien iba ya no va, o no llegó a su hora, vuelve a rojo, suena y sube por su
    -- dueña (private.cover_alert_sync, R17), en el reloj de las llegadas. Aquí no se toca.
    -- Amarillo porque alguien lo atiende: tiene su plazo y su reloj (private.attend_tick). Tampoco se toca.
    if not private.case_left_alone(c) then return false; end if;
    -- Abierto y sin dueño: quien iba dejó de ir cuando el puesto ya no pedía guarda, y ahora el puesto pide guarda otra vez y
    -- sigue vacío. Un caso abierto que nadie lleva no tapa la roja (R19): se decide abajo, como si no sonara.
    v_quiet := true;
  end if;
  if e.reason = 'gone' then v_just := private.outside_justified(e.guard_id, p_post, e.since); end if;
  if e.alert_at > now()
     -- El supervisor justificó esta misma salida ("hace una ronda por la calle"): vale el plazo del sitio, igual que si cerrara la roja.
     or e.reason = 'gone' and v_just.closed_at + make_interval(mins => private.closed_alert_minutes(v_just.site_id)) > now() then
    return false;
  end if;

  -- El candado de submit_handover y duty_end. Si alguien está recibiendo ahora mismo, se mira en la próxima vuelta.
  select sp.id, sp.site_id, st.company_id into p from public.site_posts sp join public.sites st on st.id = sp.site_id
   where sp.id = p_post for update of sp skip locked;
  if not found then return false; end if;
  select * into e from private.post_empty(p_post);
  if e.reason is null then return false; end if;

  -- ¿Alguien va en camino a este puesto, y a tiempo (R17)? Quién va lo dice solo private.post_on_way, no lo que diga una alerta.
  -- Si no llega a su hora, deja de contar aquí.
  v_coming := exists (select 1 from private.post_on_way(p.site_id, p_post) o where not o.late);

  -- Va a tiempo y otro aviso abierto de este puesto ya lo dice ("en camino"): no suena otra. Si no llega, ese aviso vuelve a rojo
  -- por su dueña (private.cover_alert_sync) y aquí deja de contar.
  if v_coming and exists (select 1 from public.alerts a where a.post_id = p_post and a.source in ('relief', 'late_start')
                             and a.case_state <> 'closed' and a.reviewed_at is null and a.resolved_at is null and a.cover_state = 'en_camino') then
    return false;
  end if;

  if v_quiet then
    select a.* into c from public.alerts a where a.id = c.id for update;
    if v_coming or not private.relief_case_open(c) or not private.case_left_alone(c) then return false; end if;
    update public.alerts set severity = 'red', detail = e.detail where id = c.id;
    -- Compromiso caído: lo decide su única dueña (primera vez, supervisores y monitoreo; segunda, administrador). Ella
    -- deja la nota y suena.
    perform private.alert_hold_failed(c.id,
      left('Vuelve a rojo: el puesto sigue sin guarda y ya nadie va en camino. Antes decía: ' || coalesce(c.detail, c.title) || '.', 400),
      '🔴 Puesto sin guarda', e.detail);
    return true;
  end if;

  select a.* into v_prev from public.alerts a
   where a.site_id = p.site_id and a.post_id = p_post and a.source in ('relief', 'late_start') and a.created_at > now() - interval '30 days'
     and private.case_post_empty(a)
   order by a.created_at desc, a.id desc limit 1;
  v_when := coalesce(v_prev.closed_at, v_prev.reviewed_at, v_prev.resolved_at);
  -- Una persona la cerró con el puesto vacío y nadie ha estado desde entonces: su cierre vale el plazo del sitio, no para siempre.
  if v_prev.id is not null and private.closed_by_person(v_prev) and v_prev.cover_state is distinct from 'cubierto'
     and not private.post_manned_since(p_post, e.guard_id, v_when) then
    if now() < v_when + make_interval(mins => private.closed_alert_minutes(p.site_id)) then return false; end if;
    -- Este mismo puesto vacío ya tuvo su roja, una persona la cerró y alguien va en camino a tiempo: no suena otra (R19). Distinto es
    -- el puesto que queda vacío sin haber tenido alerta (el guarda se fue antes de que llegara quien iba a cubrirlo): ese hecho es
    -- nuevo y suena, porque quien va cuenta al llegar, no al decir que va (R17).
    if v_coming then return false; end if;
    if v_when > now() - interval '12 hours' then v_rel := v_prev.id; end if;
  end if;
  v_rel := coalesce(v_rel, v_just.id);
  -- La misma ausencia ya tuvo su alerta y esa terminó, o el guarda volvió y se fue otra vez con el caso abierto: la siguiente lleva otra
  -- llave, una por cada vez. Con el caso abierto, alert_one_case la suma a él, lo pone en rojo y suena.
  v_key := e.key;
  loop
    c := private.relief_case(v_key);
    exit when c.id is null;
    v_key := md5(v_key::text || '|' || c.id::text || '|' || coalesce(extract(epoch from coalesce(c.closed_at, c.reviewed_at, c.resolved_at))::bigint::text, ''))::uuid;
  end loop;

  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, related_alert_id)
  values (p.company_id, p.site_id, p_post, case when e.reason <> 'cover' then e.guard_id end, 'relief', v_key, 'red', 'Puesto sin guarda',
          coalesce(private.closed_alert_note(v_rel), '') || e.detail, v_rel)
  on conflict (source, source_id) do nothing;
  v_new := found;
  c := private.relief_case(v_key);  -- la nueva, o el caso abierto del puesto al que se sumó (alert_one_case)
  if c.id is null then return false; end if;
  if not v_new and v_rel is not null then
    update public.alerts set related_alert_id = v_rel where id = c.id and id <> v_rel and related_alert_id is null;
  end if;
  perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
     from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
  return true;
end $$;

-- ───────────────────────── Lo que se quitó a propósito al reescribir (barrera de fusión) ─────────────────────────
-- barrera: quita líneas de private.alert_status: ya no exige response_kind = 'on_way' para "tomada"; un "Entendido" posterior no deshace el compromiso de otro (N1).
-- barrera: quita líneas de private.alert_ring_audience: monitoreo y administración ya no entran juntos al escalar; entra cada uno en su paso (private.alert_step, N3).
-- barrera: quita líneas de private.alert_auto_escalate: ya no sube ni avisa por su cuenta; queda como envoltura de private.alert_climb, única que sube (N3).
-- barrera: quita líneas de private.alert_escalate_unreachable: deja de decidir con first_response_at y con su propia lista de excluidas y de supervisores; pregunta a private.alert_hold, private.alert_climbs y private.alert_ring_audience, y sube por private.alert_climb.
-- barrera: quita líneas de private.case_escalate_tick: se van first_response_at, la ventana de 12 horas, el reinicio por mensaje del guarda y el cálculo propio de minutos (N1, N4, N6); el tiempo lo da private.alert_step_minutes y sube private.alert_climb.
-- barrera: quita líneas de private.alarm_repeats: la lista de estados que repiten pasa a private.alert_hold (lo que frena la subida frena la repetición, N1).
-- barrera: quita líneas de private.alert_notify: el "sin sitio" de las alertas de una sola vez sigue, escrito aparte (alert_recipients(empresa, null) cuando alert_once); el resto usa private.alert_ring_audience.
-- barrera: quita líneas de public.alert_respond: "Entendido", "Lo llamo" y "Envío apoyo" solo se anotan por persona y salen antes (también con alguien en el sitio), y "voy" ya no depende del rol para pedir hora (N2).
-- barrera: quita líneas de public.set_alert_escalation: ya no escribe la columna ni la bitácora por su cuenta; valida y delega en public.set_alert_steps, que comprueba el permiso y anota en audit_log (N4).
-- barrera: quita líneas de private.attend_tick: se va la ventana de 48 horas (N6) y la subida directa con aviso al administrador y a monitoreo; el compromiso caído pasa por private.alert_hold_failed (N5).
-- barrera: quita líneas de private.cover_alert_sync: ya no pasa al administrador por su cuenta; el compromiso caído pasa por private.alert_hold_failed (N5).
-- barrera: quita líneas de private.cover_arrival_tick: ya no escala ni avisa al administrador y a monitoreo (cover_notify 'late') por su cuenta; la primera caída suena a supervisores y monitoreo por private.alert_hold_failed (N5).
-- barrera: quita líneas de private.post_empty_check: su nota, su sonido y su subida directa al administrador (F7) pasan a private.alert_hold_failed (N5).

-- ─────────────────────────── "Sin señales" dice lo que ya se sabe ───────────────────────────
-- El texto de la alerta seguía diciendo "No se sabe la causa: llame al guarda" después de que alguien ya lo llamó.
create or replace function private.silent_cause_text(p_alert uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select case when a.call_reason = 'sin_internet' then 'Contestó la llamada: se quedó sin internet.'
                               else 'Contestó la llamada y dijo que está en el puesto.' end
                     from public.alerts a where a.id = p_alert and a.call_confirmed_at is not null),
                  'No se sabe la causa: llame al guarda.')
$$;
revoke all on function private.silent_cause_text(uuid) from public, anon, authenticated;

-- barrera: quita líneas de private.presence_check: la frase "No se sabe la causa" ahora la da private.silent_cause_text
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
  v_sil record;
  v_sec numeric;
  v_sev text;
  v_id uuid;
  v_sname text;
  v_detail text;
  v_hm text;
  v_n int := 0;
  u uuid;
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
           where source = 'presence' and guard_id = g.guard_id and title = v_rule.title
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
           where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title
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
             || '. ' end;

      v_id := null;
      v_sid := md5('presence|' || k || '|' || g.guard_id::text || '|' || extract(epoch from v_start)::bigint::text)::uuid;
      v_skip := false;
      v_open := null;
      -- Lo último que pasó con esta condición en este turno. Una alerta CERRADA nunca tapa la condición para siempre:
      --  * la cerró una PERSONA (justificada o falta) mientras SEGUÍA pasando: vale private.closed_alert_minutes(sitio).
      --    Dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva, ligada, una vez por
      --    vencimiento. Los latidos sueltos no cuentan como volver; con una falta, reportar con regularidad sí.
      --  * la cerró una persona cuando la causa YA había terminado: fue sobre algo pasado. No tapa nada: lo que pase
      --    ahora es otra alerta y sale a su tiempo normal.
      --  * la cerró el sistema: no es una decisión de nadie; si la condición sigue o vuelve, sale otra.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.case_outcome, a.related_alert_id,
             coalesce(a.closed_at, a.reviewed_at, a.resolved_at) as closed_when,
             private.closed_by_person(a) as by_person into v_prev
        from public.alerts a
       where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title and a.created_at >= v_since
       order by a.created_at desc, (a.case_state <> 'closed') desc, coalesce(a.closed_at, a.reviewed_at) desc nulls first limit 1;
      if found then
        if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
          -- Sigue abierta: es esa (un episodio = una sola alerta, aunque lleguen latidos sueltos).
          v_sid := v_prev.source_id;
          v_open := v_prev.id;
          -- Un corte a mano que se supo después de cerrar también viene ligado, pero no nació por vencer un plazo.
          if not private.alert_cut_by_hand(v_open) then v_rel := v_prev.related_alert_id; end if;
        else
          -- Si al cerrarla la causa ya había terminado (el teléfono ya había vuelto), lo de ahora es otra cosa.
          v_ended := private.alert_cause_ended(v_prev.id);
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
      if k = 'silent' then v_detail := v_detail || private.silent_cause_text(v_open); end if;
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
        insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, related_alert_id)
        values (g.company_id, g.site_id, g.guard_id, 'presence', v_sid, v_sev, v_rule.title, v_detail, v_rel)
        on conflict (source, source_id) do nothing
        returning id into v_id;
      end if;
      if v_id is not null then
        v_n := v_n + 1;
      elsif v_sev = 'red' then
        -- Misma alerta: sube de naranja a roja (una sola vez) y avisa de nuevo a quien la ve.
        update public.alerts a set severity = 'red', detail = v_detail
         where a.source = 'presence'
           and a.source_id = v_sid
           and a.severity = 'orange' and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
        returning a.id into v_id;
        if v_id is not null then
          begin
            for u in select * from private.alert_recipients(g.company_id, g.site_id) loop
              if u is distinct from g.guard_id then
                perform private.push_enqueue(u, g.company_id, 'alert', '🔴 ' || v_rule.title, left(v_detail, 300),
                  'presence_red:' || v_id::text || ':' || u::text,
                  jsonb_build_object('site_id', g.site_id, 'alert_id', v_id), interval '6 hours');
              end if;
            end loop;
          exception when others then
            raise warning 'presence_tick push: %', sqlerrm;
          end;
        end if;
      end if;
    end loop;
  end loop;
  return v_n;
end $function$;
revoke all on function private.presence_check(uuid) from public, anon, authenticated;

-- ─────────────────────────── Los tableros preguntan lo mismo (N1) ───────────────────────────
-- Para estos cinco, cualquier respuesta escrita valía como "alerta atendida". Ahora le preguntan a private.alert_hold: sin
-- atender es lo que nada frena. Solo cambia lo que se cuenta y lo que se lee; a quién le suena sigue igual.
-- first_response_at queda solo como dato del historial: quién respondió primero y en cuánto tiempo.

-- barrera: quita líneas de private.supervisor_idle_tick: "atendida" deja de ser la primera respuesta escrita; el motivo que se lee dice "Nadie se ha comprometido con la alerta" y ya no "#?" si la alerta no tiene número (N1).
CREATE OR REPLACE FUNCTION private.supervisor_idle_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_id uuid;
  v_open public.alerts%rowtype;
  v_n int := 0;
  v_last timestamptz;
  v_hm text;
  u uuid;
  ua record;
  v_site uuid;
  v_sites text;
  v_detail text;
  v_rc int;
begin
  for r in
    select p.id, p.full_name, p.company_id, c.supervisor_idle_minutes as lim
      from public.profiles p join public.companies c on c.id = p.company_id
     where p.role::text = 'supervisor' and p.active
  loop
    v_last := private.supervisor_last_activity(r.id);
    if private.supervisor_sites_on_duty(r.id) > 0
       and coalesce(v_last, '-infinity'::timestamptz) < now() - make_interval(mins => r.lim) then
      v_hm := case when v_last is null then null else private.hora(r.company_id, v_last) end;
      -- El motivo: el aviso más viejo de sus sitios que nada frena (nadie se ha comprometido; un "ok" escrito no cuenta).
      select a.id, a.case_no, a.title, a.site_id, s.name as site_name into ua
        from public.alerts a
        left join public.sites s on s.id = a.site_id
       where a.company_id = r.company_id and a.case_state in ('open', 'escalated')
         and a.resolved_at is null and a.reviewed_at is null and not private.alert_hold(a)
         and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
         and a.title not like 'Supervisor sin actividad%' and a.title <> 'Dijo que cubría y no ha llegado'
         and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = r.id and ss.site_id = a.site_id)
       order by a.created_at limit 1;
      select ss.site_id, string_agg(distinct st.name, ', ') into v_site, v_sites
        from public.supervisor_sites ss
        join public.sites st on st.id = ss.site_id and st.active
        join public.shifts sh on sh.site_id = ss.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now()
       where ss.supervisor_id = r.id
       group by ss.site_id order by min(sh.starts_at) limit 1;
      -- Texto en cristiano. El aviso al teléfono ya antepone el nombre del sitio, así que el sitio solo se repite
      -- cuando son varios.
      v_detail := coalesce(r.full_name, 'El supervisor') ||
                  case when v_last is null then ' no ha abierto la app en todo el turno'
                       else ' lleva ' || greatest(1, floor(extract(epoch from (now() - v_last)) / 60))::int ||
                            ' min sin abrir la app (última vez a las ' || v_hm || ')' end ||
                  ' mientras hay guardas en turno' ||
                  case when v_sites like '%,%' then ' en ' || v_sites else '' end ||
                  '. Límite de la empresa: ' || r.lim || ' min.' ||
                  case when ua.id is not null
                       then ' Nadie se ha comprometido con la alerta ' || coalesce('#' || ua.case_no || ' ', '') || ua.title ||
                            case when ua.site_name is not null then ' en ' || ua.site_name else '' end || '.'
                       else '' end;

      select * into v_open from public.alerts a
       where a.company_id = r.company_id and a.source = 'other' and a.related_guard_id = r.id
         and a.title like 'Supervisor sin actividad%' and a.reviewed_at is null and a.case_state <> 'closed'
       order by a.created_at limit 1;

      if v_open.id is not null then
        -- Mismo hecho: se suma a su línea de tiempo, no se abre otro número.
        -- Solo se escribe si el sitio o el enlace al aviso sin atender cambian de verdad.
        update public.alerts
           set site_id = coalesce(site_id, ua.site_id, v_site),
               related_alert_id = coalesce(related_alert_id, ua.id),
               detail = case when related_alert_id is null and ua.id is not null then v_detail else detail end
         where id = v_open.id
           and ((site_id is null and coalesce(ua.site_id, v_site) is not null)
                or (related_alert_id is null and ua.id is not null));
        update public.alerts
           set repeat_count = repeat_count + 1, last_repeat_at = now()
         where id = v_open.id and coalesce(last_repeat_at, created_at) <= now() - make_interval(mins => r.lim)
        returning repeat_count into v_rc;
        if v_rc is not null then
          insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
          values (r.company_id, v_open.id, coalesce(v_open.site_id, ua.site_id, v_site), 'Sistema', 'system', 'timeline',
                  'Se repitió (' || v_rc || ' ' || case when v_rc = 1 then 'vez' else 'veces' end || '): sigue sin actividad' ||
                  case when v_hm is null then '.' else ' desde las ' || v_hm || '.' end);
        end if;
      else
        v_id := null;
        insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, related_guard_id, related_alert_id)
        values (r.company_id, coalesce(ua.site_id, v_site), 'other',
                md5('supidle|' || r.id::text || '|' ||
                    coalesce(v_last::text, to_char(now() at time zone private.photo_tz(), 'YYYY-MM-DD')))::uuid,
                'orange', 'Supervisor sin actividad: ' || coalesce(r.full_name, 'supervisor'), v_detail, r.id, ua.id)
        on conflict (source, source_id) do nothing
        returning id into v_id;
        if v_id is not null then
          v_n := v_n + 1;
          begin
            for u in select m.id from public.profiles m
                      where m.company_id = r.company_id and m.active and m.role::text in ('monitoreo', 'company_admin') loop
              perform private.push_enqueue(u, r.company_id, 'alert',
                '😴 Supervisor sin actividad: ' || coalesce(r.full_name, ''), left(v_detail, 300),
                'sup_idle:' || v_id::text || ':' || u::text,
                jsonb_build_object('alert_id', v_id, 'site_id', coalesce(ua.site_id, v_site)), interval '6 hours');
            end loop;
          exception when others then
            raise warning 'supervisor_idle_tick push: %', sqlerrm;
          end;
        end if;
      end if;
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'El supervisor volvió a estar activo o ya no hay guardas de turno.'
       where company_id = r.company_id and source = 'other' and related_guard_id = r.id
         and title like 'Supervisor sin actividad%' and reviewed_at is null and case_state <> 'closed';
    end if;
  end loop;
  return v_n;
end $function$;

-- barrera: quita líneas de public.supervisors_status: "sin atender" deja de mirar la primera respuesta escrita; lo dice private.alert_hold (N1).
CREATE OR REPLACE FUNCTION public.supervisors_status(p_company uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  -- Operador de monitoreo y administrador de empresa: su empresa. Solo el súper admin (sin empresa) usa la elegida.
  v_company uuid := coalesce(private.monitor_company(), (select p.company_id from public.profiles p where p.id = v_uid), p_company);
  v_limit int;
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company) or private.monitor_company() = v_company, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select supervisor_idle_minutes into v_limit from public.companies where id = v_company;
  return jsonb_build_object('limit_minutes', v_limit, 'supervisors', coalesce((
    select jsonb_agg(x order by (x ->> 'idle')::boolean desc, (x ->> 'unanswered')::int desc, x ->> 'name')
    from (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name,
        'sites', coalesce((select jsonb_agg(st.name order by st.name) from public.supervisor_sites ss
                            join public.sites st on st.id = ss.site_id and st.active
                           where ss.supervisor_id = p.id), '[]'::jsonb),
        'on_duty_sites', private.supervisor_sites_on_duty(p.id),
        'last_activity_at', private.supervisor_last_activity(p.id),
        'idle_minutes', case when private.supervisor_last_activity(p.id) is null then null
                             else floor(extract(epoch from now() - private.supervisor_last_activity(p.id)) / 60)::int end,
        'idle', private.supervisor_sites_on_duty(p.id) > 0
                and coalesce(private.supervisor_last_activity(p.id), '-infinity'::timestamptz) < now() - make_interval(mins => v_limit),
        'unanswered', (select count(*) from public.alerts a
                        where a.company_id = v_company and a.case_state in ('open', 'escalated')
                          and a.resolved_at is null and a.reviewed_at is null and not private.alert_hold(a)
                          and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
                          and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p.id and ss.site_id = a.site_id))::int
      ) as x
      from public.profiles p
     where p.company_id = v_company and p.role::text = 'supervisor' and p.active
    ) q), '[]'::jsonb));
end $function$;

-- barrera: quita líneas de public.supervisor_file: "sin atender ahora" deja de mirar la primera respuesta escrita; lo dice private.alert_hold (N1).
CREATE OR REPLACE FUNCTION public.supervisor_file(p_supervisor uuid, p_days integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid := coalesce(private.monitor_company(), (select p.company_id from public.profiles p where p.id = v_uid));
  s public.profiles%rowtype;
  v_from timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_days, 30), 180)));
  v_limit int;
  r jsonb;
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company) or private.monitor_company() = v_company, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.profiles where id = p_supervisor and company_id = v_company and role::text = 'supervisor';
  if not found then
    raise exception 'supervisor no encontrado' using errcode = '22023';
  end if;
  select supervisor_idle_minutes into v_limit from public.companies where id = v_company;
  with mine as (
    select a.*, private.alert_hold(a) as held from public.alerts a
     where a.company_id = v_company and a.site_id is not null and a.created_at >= v_from
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.title not like 'Supervisor sin actividad%'
       and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = s.id and ss.site_id = a.site_id)
  )
  select jsonb_build_object(
    'id', s.id, 'name', s.full_name, 'phone', s.phone, 'days', greatest(1, least(coalesce(p_days, 30), 180)),
    'sites', coalesce((select jsonb_agg(st.name order by st.name) from public.supervisor_sites ss
                        join public.sites st on st.id = ss.site_id and st.active where ss.supervisor_id = s.id), '[]'::jsonb),
    'last_activity_at', private.supervisor_last_activity(s.id),
    'on_duty_sites', private.supervisor_sites_on_duty(s.id),
    'idle_limit', v_limit,
    'total', (select count(*) from mine),
    'answered_by_him', (select count(*) from mine where first_response_by = s.id),
    'answered_by_others', (select count(*) from mine where first_response_at is not null and first_response_by is distinct from s.id),
    'unanswered_now', (select count(*) from mine where not held),
    'escalated', (select count(*) from mine where escalated_auto),
    'closed_by_him', (select count(*) from mine where closed_by = s.id),
    'avg_response_min', (select round(avg(extract(epoch from first_response_at - created_at) / 60.0)::numeric, 1)
                           from mine where first_response_by = s.id),
    'max_response_min', (select round(max(extract(epoch from first_response_at - created_at) / 60.0)::numeric, 1)
                           from mine where first_response_by = s.id),
    'pending', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', m.id, 'title', m.title, 'severity', m.severity, 'created_at', m.created_at,
                  'site', (select name from public.sites where id = m.site_id),
                  'minutes', floor(extract(epoch from now() - m.created_at) / 60)::int,
                  'escalated', m.escalated_auto) order by m.created_at)
                  from (select * from mine where not held
                         order by created_at limit 20) m), '[]'::jsonb),
    'escalated_list', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', m.id, 'title', m.title, 'created_at', m.created_at, 'escalated_at', m.escalated_at,
                  'site', (select name from public.sites where id = m.site_id),
                  'waited_min', floor(extract(epoch from m.escalated_at - m.created_at) / 60)::int) order by m.created_at desc)
                  from (select * from mine where escalated_auto order by created_at desc limit 10) m), '[]'::jsonb))
    into r;
  return r;
end $function$;

-- barrera: quita líneas de public.sites_attention: con el interruptor apagado, "sin atender" deja de mirar la primera respuesta escrita; lo dice private.alert_hold (N1).
CREATE OR REPLACE FUNCTION public.sites_attention()
 RETURNS TABLE(site_id uuid, unanswered integer, oldest_minutes integer, escalated integer, open_cases integer, held integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select x.site_id, sum(x.unanswered)::int, max(x.oldest_minutes)::int, sum(x.escalated)::int, sum(x.open_cases)::int, sum(x.held)::int
  from (
    -- Regla de hoy (interruptor apagado)
    select a.site_id,
           count(*) filter (where a.resolved_at is null and not private.alert_hold(a)
                              and a.severity in ('red', 'orange') and a.source <> 'panic'
                              and a.created_at > now() - interval '48 hours') as unanswered,
           coalesce(floor(extract(epoch from now() - min(a.created_at) filter (
             where a.resolved_at is null and not private.alert_hold(a)
               and a.severity in ('red', 'orange') and a.source <> 'panic'
               and a.created_at > now() - interval '48 hours')) / 60), 0) as oldest_minutes,
           count(*) filter (where a.escalated_auto and a.resolved_at is null and not private.alert_hold(a)
                              and a.severity in ('red', 'orange') and a.source <> 'panic'
                              and a.created_at > now() - interval '48 hours') as escalated,
           count(*) as open_cases,
           count(*) filter (where a.case_state = 'escalated') as held
      from public.alerts a
     where a.site_id is not null and a.case_state in ('open', 'escalated')
       and a.reviewed_at is null
       and a.created_at > now() - interval '7 days'
       and not private.new_alert_engine(a.company_id)
     group by a.site_id
    union all
    -- Motor nuevo (interruptor encendido): el mismo estado único que usan las demás pantallas
    select a.site_id,
           count(*) filter (where g in ('actuar_ya', 'hoy') and a.case_state <> 'escalated'),
           coalesce(floor(extract(epoch from now() - min(a.created_at) filter (
             where g in ('actuar_ya', 'hoy') and a.case_state <> 'escalated')) / 60), 0),
           count(*) filter (where g in ('actuar_ya', 'hoy') and a.case_state = 'escalated'),
           count(*) filter (where g is not null),
           count(*) filter (where a.case_state = 'escalated' and g is not null)
      from public.alerts a
     cross join lateral (select private.alert_group(a) as g) s
     where a.site_id is not null and a.case_state <> 'closed'
       and private.new_alert_engine(a.company_id)
     group by a.site_id
  ) x
  group by x.site_id
$function$;

-- barrera: quita líneas de public.supervisor_overview: con el interruptor apagado, "por atender" de una alerta sin guarda deja de mirar qué botón se tocó y si el guarda escribió después; lo dice private.alert_hold (N1).
CREATE OR REPLACE FUNCTION public.supervisor_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_role text := private.user_role()::text;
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
        select coalesce(sum(c.numero), 0) from private.alert_counts(s.company_id, private.counts_role(v_role, s.id), (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and a.severity in ('red', 'orange')
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else a.resolved_at is null and not private.alert_hold(a) end)
           and a.created_at > now() - interval '7 days') end,
      'pending_red', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero_rojo), 0) from private.alert_counts(s.company_id, private.counts_role(v_role, s.id), (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and a.severity = 'red'
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else a.resolved_at is null and not private.alert_hold(a) end)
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
      'inside', case when s.visitor_control and v_role <> 'monitoreo' then (
        select count(*) from public.access_entries e
         where e.site_id = s.id and e.exited_at is null and e.entered_at > now() - interval '24 hours') end
    ) as x
    from public.sites s
    where coalesce(private.sees_site(s.id), false)
       or (v_role = 'monitoreo' and s.company_id = private.monitor_company() and s.active and s.status = 'approved')
  ) t;
  return v_out;
end $function$;

-- La fila de la alerta lleva la respuesta de la dueña, para que la app no la calcule por su lado.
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
      v_rings := private.alarm_repeats(a) or (a.source = 'panic' and v_group = 'actuar_ya');
    end if;
  end if;
  return jsonb_build_object(
    'group', case when v_motor then v_group end,
    'color', case when v_motor then private.alert_group_color(v_group, v_closed) end,
    'post', v_post,
    'rings', coalesce(v_rings, false),
    'held', private.alert_hold(a)); -- ¿algo la frena? Vale también con el interruptor apagado: la pantalla no lo calcula
end $function$;

-- ── Un aviso que repite lo mismo no rompe el compromiso de otro (N1) ──
-- Alguien iba en camino a un puesto solo; a los 30 min el reloj de quien no inició turno metía su roja en ese caso, y como el
-- caso estaba amarillo (alguien lo lleva) lo devolvía a rojo, le cambiaba el título y les sonaba otra vez a los supervisores.
-- barrera: quita líneas de private.alert_one_case: la gravedad del caso ya no se lee del color, que es amarillo cuando alguien lo lleva; la dice private.alert_level, y si alguien va en camino a tiempo lo dice private.post_on_way (N1, R17).
CREATE OR REPLACE FUNCTION private.alert_one_case()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.alerts%rowtype;
  v_takes boolean;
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
     and (a.post_id = new.post_id
          or ((a.post_id is null or new.post_id is null) and a.source = new.source and a.guard_id = new.guard_id))
     and a.cover_state is distinct from 'cubierto'
     and a.title <> 'Falta un guarda en el puesto'
     and ((new.title <> 'No entregó el puesto' and a.title <> 'No entregó el puesto')
          or a.guard_id is not distinct from new.guard_id)
   -- Lo que dice que el puesto está solo va al caso que ya lo dice: una sola roja por puesto. Lo demás, al caso de ese guarda.
   order by (private.case_post_empty(new) and private.case_post_empty(a)) desc, (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1;
  if not found then
    return new;
  end if;
  -- "Puesto sin guarda" manda sobre cualquier otra cosa que diga el caso: el título siempre dice lo que pasa ahora.
  -- El amarillo de un caso que alguien lleva no es su gravedad (esa la dice private.alert_level). Y si alguien va en camino a ese
  -- puesto y a tiempo, otro reloj que repite que falta gente no lo devuelve a rojo ni le suena a nadie: queda en el historial (N1).
  -- Quién va lo dice solo private.post_on_way (R17), no el letrero de la alerta: si le cancelaron el turno, ya no va nadie y suena.
  v_takes := new.severity = 'red' and not (coalesce(m.cover_state, '') = 'en_camino'
                  and exists (select 1 from private.post_on_way(m.site_id, m.post_id) o where not o.late))
             and (private.alert_level(m) <> 'red' or new.title = 'Puesto sin guarda' and not private.case_post_empty(m));
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            -- Si el caso toma el aviso nuevo, en su historial queda lo que decía antes; si no, queda el aviso nuevo.
            left(case when v_takes then 'Antes decía: ' || m.title || coalesce(' · ' || m.detail, '')
                      else new.title || coalesce(' · ' || new.detail, '') end, 600));
    if v_takes then
      update public.alerts set severity = 'red', title = new.title, detail = coalesce(new.detail, detail) where id = m.id;
      perform private.alert_ring(m.id, left('🔴 ' || new.title, 120), coalesce(new.detail, ''));
      perform private.alert_escalate_unreachable(m.id);
    end if;
  exception when others then
    perform private.server_error('alert_one_case', sqlerrm);
    return new;
  end;
  return null;
end $function$;
