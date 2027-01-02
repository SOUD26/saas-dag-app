-- Qué urge y qué puesto es: una sola respuesta del servidor para administrador, supervisor y monitoreo.
--
-- Causa: el servidor ya sabía si una alerta todavía urge (private.alert_status y private.alert_status_color), pero a las
-- pantallas solo les daba el estado; el color y el grupo los volvía a decidir cada una mirando `severity`, que es el nivel con
-- que nació. Por eso un puesto ya cubierto, donde solo falta decidir la falta, seguía rojo y en "Urgente · actuar ya".
-- Y "Puesto sin guarda" trae su puesto (post_id) desde siempre, pero ninguna fila lo mostraba: dos puestos solos, dos filas iguales.
--
-- Dueña: private.alert_group (en qué grupo va). El color (private.alert_status_color), el número (private.alert_counts) y
-- "sin respuesta" de Sitios (public.sites_attention) salen del grupo. El puesto lo da private.alert_post_name. Las pantallas
-- los leen juntos en public.alert_card; no los vuelven a calcular.
-- private.alert_status no cambia: es el estado del que sale el grupo y lo leen los relojes.
-- Y la alarma y la pantalla se preguntan lo mismo: private.alarm_repeats dice si una roja sin atender sigue sonando.

-- Grupo en que se muestra una alerta. null = ya no está abierta.
--   actuar_ya        rojo      nació roja y nadie la tiene, venció un compromiso, o la pasaron al administrador
--   hoy              naranja   naranja sin tomar
--   por_decidir      naranja   lo urgente terminó y una persona decide si fue falta (también si ya estaba con el administrador)
--   en_curso         amarillo  alguien va en camino o ya está en el sitio
--   volvio_sola      gris      la señal volvió y se espera la respuesta del guarda
--   cuando_se_pueda  amarillo  amarilla
create or replace function private.alert_group(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case s.st
    when 'por_decidir' then 'por_decidir'
    when 'volvio_sola' then 'volvio_sola'
    when 'tomada' then 'en_curso'
    when 'en_sitio' then case when a.review_pending and a.cover_state = 'cubierto' then 'por_decidir' else 'en_curso' end
    when 'tomada_vencida' then 'actuar_ya'
    when 'nueva' then case when private.alert_owner(a) = 'admin' or private.alert_level(a) <> 'orange' then 'actuar_ya' else 'hoy' end
    when 'cuando_se_pueda' then case when private.alert_owner(a) = 'admin' then 'actuar_ya' else 'cuando_se_pueda' end
  end
  from (select private.alert_status(a) as st) s
$$;
revoke all on function private.alert_group(public.alerts) from public, anon;
grant execute on function private.alert_group(public.alerts) to authenticated;

-- Color de cada grupo. Sin grupo: cerrada = gris, resuelta = verde.
create or replace function private.alert_group_color(p_group text, p_closed boolean)
returns text language sql immutable set search_path = ''
as $$
  select case p_group
    when 'actuar_ya' then 'rojo'
    when 'hoy' then 'naranja'
    when 'por_decidir' then 'naranja'
    when 'en_curso' then 'amarillo'
    when 'cuando_se_pueda' then 'amarillo'
    when 'volvio_sola' then 'gris'
    else case when p_closed then 'gris' else 'verde' end
  end
$$;
revoke all on function private.alert_group_color(text, boolean) from public, anon;
grant execute on function private.alert_group_color(text, boolean) to authenticated;

create or replace function private.alert_status_color(a public.alerts)
returns text language sql immutable set search_path = ''
as $$ select private.alert_group_color(private.alert_group(a), a.case_state = 'closed') $$;
grant execute on function private.alert_status_color(public.alerts) to authenticated;

-- El número: administrador = por atender + pasadas a él + por decidir; supervisor y monitoreo = por atender (contrato v2 §9).
create or replace function private.alert_counts(p_company uuid, p_role text, p_user uuid default null, p_site uuid default null)
returns table (site_id uuid, por_atender int, con_admin int, en_curso int, cuando_se_pueda int, por_decidir int, numero int, numero_rojo int)
language sql stable security definer set search_path = ''
as $$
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
             when 'supervisor' then exists (select 1 from public.supervisor_sites ss
                                             where ss.site_id = a.site_id and ss.supervisor_id = p_user)
             when 'monitoreo' then exists (select 1 from public.sites s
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
$$;

-- "Sin respuesta" de las tarjetas de Sitios. Con el motor apagado, la regla de siempre, igual que estaba.
create or replace function public.sites_attention()
returns table (site_id uuid, unanswered integer, oldest_minutes integer, escalated integer, open_cases integer, held integer)
language sql stable set search_path = ''
as $$
  select x.site_id, sum(x.unanswered)::int, max(x.oldest_minutes)::int, sum(x.escalated)::int, sum(x.open_cases)::int, sum(x.held)::int
  from (
    -- Regla de hoy (interruptor apagado)
    select a.site_id,
           count(*) filter (where a.resolved_at is null and a.first_response_at is null
                              and a.severity in ('red', 'orange') and a.source <> 'panic'
                              and a.created_at > now() - interval '48 hours') as unanswered,
           coalesce(floor(extract(epoch from now() - min(a.created_at) filter (
             where a.resolved_at is null and a.first_response_at is null
               and a.severity in ('red', 'orange') and a.source <> 'panic'
               and a.created_at > now() - interval '48 hours')) / 60), 0) as oldest_minutes,
           count(*) filter (where a.escalated_auto and a.resolved_at is null and a.first_response_at is null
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
$$;

-- Puesto del que habla la alerta, solo si es sobre un puesto (relevo o inicio de turno) y su título no lo dice ya.
create or replace function private.alert_post_name(p_alert uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select sp.name from public.alerts a join public.site_posts sp on sp.id = a.post_id
   where a.id = p_alert and a.source in ('relief', 'late_start') and position(' · ' || sp.name in a.title) = 0
$$;
revoke all on function private.alert_post_name(uuid) from public, anon;
grant execute on function private.alert_post_name(uuid) to authenticated;

-- El aviso de mensajes nuevos también dice el puesto (lo demás, igual que estaba).
create or replace function public.alert_unread()
returns table (alert_id uuid, site_id uuid, site_name text, title text, unread int,
               last_at timestamptz, last_name text, last_body text, dispute boolean)
language sql stable security invoker set search_path = ''
as $$
  select m.alert_id, al.site_id, s.name,
         case when bool_and(m.kind = 'fault_reply')
              then 'Versión del guarda · caso #' || coalesce(al.case_no::text, '?')
              else al.title || coalesce(' · ' || private.alert_post_name(al.id), '') end,
         count(*)::int, max(m.created_at),
         (array_agg(m.author_name order by m.created_at desc))[1],
         (array_agg(m.body order by m.created_at desc))[1],
         bool_and(m.kind = 'fault_reply')
    from public.alert_messages m
    join public.alerts al on al.id = m.alert_id
    left join public.sites s on s.id = al.site_id
    left join public.alert_staff_reads r on r.alert_id = m.alert_id and r.user_id = (select auth.uid())
   where m.author_role = 'guard'
     and m.created_at > now() - interval '24 hours'
     and m.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
     and case when m.kind = 'fault_reply' then private.is_fault_reply_recipient(al.id)
              else al.resolved_at is null and al.case_state <> 'closed' end
   group by m.alert_id, al.id, al.site_id, s.name, al.title, al.case_no
   order by max(m.created_at) desc
$$;

-- ¿La alarma de esta alerta se sigue repitiendo? Única dueña: la lee el reloj que la hace sonar (alarm_repeat_tick) y la
-- pantalla del supervisor y monitoreo (alert_card), para que nadie oiga la alarma y vea la alerta en gris. Es la condición
-- que el reloj ya tenía, sin cambios. El pánico no entra: suena con su propio motor.
create or replace function private.alarm_repeats(a public.alerts)
returns boolean language sql stable set search_path = ''
as $$
  select a.severity = 'red' and a.source <> 'panic'
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '24 hours'
     and private.alert_status(a) in ('nueva', 'tomada_vencida')
$$;
revoke all on function private.alarm_repeats(public.alerts) from public, anon;
grant execute on function private.alarm_repeats(public.alerts) to authenticated;

-- Igual que estaba; la condición de "roja sin atender" ahora se la pregunta a su dueña.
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
     where a.case_state <> 'closed' and a.resolved_at is null -- solo para no recorrer el historial; la regla es la de abajo
       and private.alarm_repeats(a)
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

-- Lo que toda lista de alertas necesita para pintar su fila. Con el motor nuevo apagado no trae grupo ni color (regla de
-- siempre). El puesto se busca solo en las abiertas y por la alerta que esta persona PUEDE ver (RLS): una fila inventada no
-- entrega nada.
-- Velocidad: la bandeja trae casi todo cerrado. Una cerrada no tiene grupo ni puesto (private.alert_status la contesta
-- primero que nada), así que se responde sin calcularlos; en las abiertas el grupo se calcula una sola vez.
create or replace function public.alert_card(a public.alerts)
returns jsonb language plpgsql stable set search_path = ''
as $$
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
    'rings', coalesce(v_rings, false));
end $$;
revoke all on function public.alert_card(public.alerts) from public, anon;
grant execute on function public.alert_card(public.alerts) to authenticated;
