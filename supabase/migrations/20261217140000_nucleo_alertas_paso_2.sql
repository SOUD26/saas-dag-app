-- Núcleo nuevo de alertas, paso 2 (contrato v2): las pantallas leen el motor nuevo DETRÁS DEL INTERRUPTOR.
-- Empresa con el interruptor apagado (todas, salvo "PRUEBA Claude (borrar)") = todo exactamente como hoy.
-- Con el interruptor encendido, los 4 lugares que cuentan "por atender" leen private.alert_counts:
--   burbuja del supervisor y tablero de monitoreo (supervisor_overview), "sin respuesta" de Sitios (sites_attention),
--   bandeja y Sitios del admin y tarjeta de alertas del sitio (columna calculada alert_motor_estado + alert_engine_on()).
-- Panel "Alertas y tiempos": SOLO LECTURA en este paso (alert_catalog). Ningún reloj lee todavía estos tiempos
-- (eso es el paso 4); un tiempo editable que no cambia nada sería un control falso (regla del proyecto).
-- No toca: pánico, relojes, avisos, login, rondas, teléfonos, APK.

-- ── Tiempo para ACTUAR en cada paso de la cadena (decisión de Isaac 2026-12-17: rojas 5 min por defecto, modificable) ──
-- Hoy una roja pasa al admin a los 8 min (case_escalate_tick); el valor de fábrica del motor nuevo es 5.
-- Piso: el admin no baja de 5 (rojas) / 10 (naranjas); solo el súper admin baja hasta 1. Máximo 60, no lo cambia nadie.
-- Ningún reloj lee todavía estos minutos: entran en vigor con el reloj único (paso 4). Pánico no se toca.
alter table public.alert_alarm_steps
  add column if not exists floor_min numeric,
  add column if not exists super_floor_min numeric,
  add column if not exists max_min numeric;
update public.alert_alarm_steps s
   set minutes = case when s.minutes is not null and r.level = 'red' and s.kind not in ('puesto_sin_guarda') then 5 else s.minutes end,
       floor_min = case when r.level = 'red' then 5 else 10 end, super_floor_min = 1, max_min = 60
  from public.alert_rules r
 where r.kind = s.kind and s.minutes is not null and s.kind <> 'panic';
update public.alert_alarm_steps set floor_min = 0, super_floor_min = 0, max_min = 5 where kind = 'panic' and minutes is not null;

-- ── Conteo único: ahora por sitio (más barato) y con cuántas del número son rojas ──
drop function if exists private.alert_counts(uuid, text, uuid);
create or replace function private.alert_counts(p_company uuid, p_role text, p_user uuid default null, p_site uuid default null)
returns table (site_id uuid, por_atender int, con_admin int, en_curso int, cuando_se_pueda int, por_decidir int, numero int, numero_rojo int)
language sql stable security definer set search_path = ''
as $$
  with vis as (
    select a.site_id, private.alert_status(a) as st, private.alert_owner(a) as ow, private.alert_status_color(a) as col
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
           (v.st in ('nueva', 'tomada_vencida') and (v.ow = 'cadena' or p_role = 'admin'))
           or (v.st = 'por_decidir' and p_role = 'admin') as cuenta
      from vis v
  )
  select m.site_id,
         count(*) filter (where m.st in ('nueva', 'tomada_vencida') and m.ow = 'cadena')::int,
         count(*) filter (where m.st in ('nueva', 'tomada_vencida') and m.ow = 'admin')::int,
         count(*) filter (where m.st in ('tomada', 'en_sitio'))::int,
         count(*) filter (where m.st = 'cuando_se_pueda')::int,
         count(*) filter (where m.st = 'por_decidir' and p_role = 'admin')::int,
         count(*) filter (where m.cuenta)::int,
         count(*) filter (where m.cuenta and m.col = 'rojo')::int
    from m group by m.site_id
$$;
revoke all on function private.alert_counts(uuid, text, uuid, uuid) from public, anon, authenticated;

-- Qué conteo le toca a quien mira un sitio: admin, supervisor de ese sitio, o monitoreo (incluye supervisor que cubre monitoreo).
create or replace function private.counts_role(p_role text, p_site uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select case
    when p_role in ('company_admin', 'super_admin') then 'admin'
    when p_role = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                            where ss.site_id = p_site and ss.supervisor_id = (select auth.uid())) then 'supervisor'
    else 'monitoreo'
  end
$$;
revoke all on function private.counts_role(text, uuid) from public, anon, authenticated;

-- sites_attention corre con los permisos de quien mira: necesita leer el interruptor y el estado.
grant execute on function private.new_alert_engine(uuid) to authenticated;
grant execute on function private.alert_status(public.alerts) to authenticated;
grant execute on function private.alert_level(public.alerts) to authenticated;
grant execute on function private.alert_owner(public.alerts) to authenticated;

-- ── Lo que la app pregunta ──
-- ¿Mi empresa usa el motor nuevo? (admin, supervisor, monitoreo; también el supervisor que cubre monitoreo).
-- El súper admin pregunta por la empresa que está mirando (p_company); a los demás se les ignora p_company.
create or replace function public.alert_engine_on(p_company uuid default null)
returns boolean language sql stable security definer set search_path = ''
as $$
  select private.new_alert_engine(case when private.user_role()::text = 'super_admin' and p_company is not null then p_company
                                       else coalesce(private.user_company(), private.monitor_company()) end)
$$;
revoke all on function public.alert_engine_on(uuid) from public, anon;
grant execute on function public.alert_engine_on(uuid) to authenticated;

-- Columna calculada de la tabla alerts (select=...,alert_motor_estado): el estado único si la empresa tiene el
-- motor nuevo; vacío si no (la app sigue con su regla de hoy). Solo devuelve algo de filas que el usuario ya puede leer.
create or replace function public.alert_motor_estado(a public.alerts)
returns text language sql stable security definer set search_path = ''
as $$ select case when private.new_alert_engine(a.company_id) then private.alert_status(a) end $$;
revoke all on function public.alert_motor_estado(public.alerts) from public, anon;
grant execute on function public.alert_motor_estado(public.alerts) to authenticated;

-- Mi número (para la burbuja y para comprobar que todas las pantallas dicen lo mismo).
create or replace function public.my_alert_counts()
returns jsonb language plpgsql stable security definer set search_path = ''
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
    into v_out from private.alert_counts(v_co, v_r, (select auth.uid())) c;
  return v_out;
end $$;
revoke all on function public.my_alert_counts() from public, anon;
grant execute on function public.my_alert_counts() to authenticated;

-- Panel "Alertas y tiempos" (solo lectura en el paso 2): tipos, nivel, si se puede apagar, tiempo de hoy, piso y máximo,
-- y a quién pasa la alarma. Admin de la empresa y súper admin.
create or replace function public.alert_catalog()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_role text := private.user_role()::text;
begin
  if v_role is null or v_role not in ('company_admin', 'super_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'kind', r.kind, 'label', r.label, 'level', r.level, 'enabled', r.enabled, 'can_disable', r.can_disable,
             'alarm', r.alarm, 'timer_label', r.timer_label, 'today_min', r.today_min,
             'floor_min', r.floor_min, 'super_floor_min', r.super_floor_min, 'max_min', r.max_min,
             'steps', (select coalesce(jsonb_agg(jsonb_build_object('step', s.step, 'audience', s.audience, 'minutes', s.minutes,
                                                                    'parallel', s.parallel, 'floor_min', s.floor_min, 'super_floor_min', s.super_floor_min, 'max_min', s.max_min)
                                                 order by s.step), '[]'::jsonb)
                         from public.alert_alarm_steps s where s.kind = r.kind))
           order by r.sort, r.kind), '[]'::jsonb)
      from public.alert_rules r where r.kind <> 'otro');
end $$;
revoke all on function public.alert_catalog() from public, anon;
grant execute on function public.alert_catalog() to authenticated;

-- ── Burbuja del supervisor, tablero de monitoreo y Sitios: mismo número que el motor nuevo si la empresa lo tiene encendido ──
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
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'pending_red', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero_rojo), 0) from private.alert_counts(s.company_id, private.counts_role(v_role, s.id), (select auth.uid()), s.id) c)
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

-- ── "Sin respuesta" de las tarjetas de Sitios ──
-- Motor nuevo: sin respuesta = por atender (sin ventana de 48 h ni de 7 días; pánico incluido: también es "nadie la tomó").
-- Empresas con el interruptor apagado: exactamente la regla de hoy.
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
           count(*) filter (where st in ('nueva', 'tomada_vencida') and a.case_state <> 'escalated'),
           coalesce(floor(extract(epoch from now() - min(a.created_at) filter (
             where st in ('nueva', 'tomada_vencida') and a.case_state <> 'escalated')) / 60), 0),
           count(*) filter (where st in ('nueva', 'tomada_vencida') and a.case_state = 'escalated'),
           count(*) filter (where st not in ('cerrada', 'resuelta')),
           count(*) filter (where a.case_state = 'escalated' and st not in ('cerrada', 'resuelta'))
      from public.alerts a
     cross join lateral (select private.alert_status(a) as st) s
     where a.site_id is not null and a.case_state <> 'closed'
       and private.new_alert_engine(a.company_id)
     group by a.site_id
  ) x
  group by x.site_id
$$;

-- ── Interruptor: encendido SOLO en la empresa de pruebas de las máquinas ("PRUEBA Claude (borrar)") ──
-- Seguridad Guatemala se enciende cuando Isaac lo vea en pantalla (lo cambia solo el súper admin / una migración).
insert into public.company_alert_engine (company_id, new_engine, note)
select c.id, true, 'Paso 2: simulacro automático'
  from public.companies c where c.name = 'PRUEBA Claude (borrar)'
on conflict (company_id) do update set new_engine = true, changed_at = now(), note = excluded.note;
