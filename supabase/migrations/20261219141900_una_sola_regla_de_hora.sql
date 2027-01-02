-- Una sola regla para escribir la hora en los avisos del servidor (auditoría 2026-12-19, falla 5; PR 2 del plan).
--
-- Causa raíz: cada función del servidor armaba la hora a mano con `to_char(... 'HH24:MI')`. Ninguna leía el formato que
-- eligió la empresa (`companies.time_format`) ni ponía la fecha: en una empresa de 12 h el aviso decía "05:14" y un aviso
-- de hace seis días mostraba solo la hora, como si fuera de hoy.
-- Corrección estructural: `private.hora(empresa, momento)` (nació en 20261219133300) es la ÚNICA regla. Este archivo pasa
-- las 35 funciones que quedaban. Cada función es su última definición, tal cual, con un solo cambio: la hora.
--   * `private.hora_formato(empresa)`: el formato, en un solo lugar. Lo usan las dos formas de `private.hora`.
--   * `private.hora(empresa, hora del día)`: para columnas sin fecha (hora de salida de un pase, cierre de trabajadores).
--   * `presence_check`: leía la hora DENTRO del texto de la alerta con un patrón de 24 h; el patrón acepta ahora el formato
--     de la empresa y la fecha.
--   * `alert_arrive` y `panic_arrive`: la hora se calcula después de leer la alerta (antes no se sabía la empresa).
-- La prueba `una_sola_regla_de_hora.sql` falla si alguna función vuelve a escribir 'HH24:MI' por su cuenta.
-- No cambia reglas, permisos ni firmas. Los avisos ya escritos no se tocan (el historial no se reescribe).

create or replace function private.hora_formato(p_company uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when coalesce((select c.time_format from public.companies c where c.id = p_company), '24h') = '12h'
              then 'FMHH12:MI AM' else 'HH24:MI' end
$$;
revoke all on function private.hora_formato(uuid) from public, anon, authenticated;

create or replace function private.hora(p_company uuid, p_at timestamptz)
returns text language sql stable security definer set search_path = '' as $$
  with l as (
    select (p_at at time zone private.photo_tz()) t, (now() at time zone private.photo_tz())::date hoy
  )
  select case when l.t::date <> l.hoy then to_char(l.t, 'DD/MM ') else '' end
         || to_char(l.t, private.hora_formato(p_company))
    from l
$$;
revoke all on function private.hora(uuid, timestamptz) from public, anon, authenticated;

create or replace function private.hora(p_company uuid, p_time time)
returns text language sql stable security definer set search_path = '' as $$
  select to_char(date '2000-01-01' + p_time, private.hora_formato(p_company))
$$;
revoke all on function private.hora(uuid, time) from public, anon, authenticated;

-- ───────────────────────── Las 35 funciones, con la hora por la regla única ─────────────────────────
-- private.attend_tick: 1 hora(s)
CREATE OR REPLACE FUNCTION private.attend_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    v_hm := private.hora(r.company_id, r.attend_eta);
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
end $function$;

-- private.close_duty_on_deactivation: 1 hora(s)
CREATE OR REPLACE FUNCTION private.close_duty_on_deactivation(p_guard uuid, p_actor uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g public.profiles%rowtype;
  v_actor_name text;
  v_reason text;
  o record;
  v_shift uuid;
  n integer := 0;
begin
  select * into g from public.profiles where id = p_guard;
  if not found or g.role <> 'guard' or g.active then return 0; end if;
  select full_name into v_actor_name from public.profiles where id = p_actor;
  v_reason := 'Cuenta desactivada por ' || coalesce(v_actor_name, 'el sistema') || ' a las '
              || private.hora(g.company_id, p_at);

  for o in
    select l.id as reception_id, l.company_id, l.site_id, l.post_id, sp.name as post_name
      from (select distinct on (h.site_id) h.id, h.company_id, h.site_id, h.post_id, h.kind
              from public.post_handovers h
             where h.actor_id = p_guard and h.created_at > now() - interval '15 days' and h.kind in ('reception', 'delivery')
             order by h.site_id, h.created_at desc, h.id desc) l
      join public.site_posts sp on sp.id = l.post_id
     where l.kind = 'reception'
       and not exists (select 1 from public.post_holder_ends e where e.reception_id = l.id)
  loop
    insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, by_guard_id, ended_at, note)
    values (o.company_id, o.site_id, o.post_id, o.reception_id, p_guard, 'deactivated', p_actor, p_at, v_reason)
    on conflict (reception_id) do nothing;
    n := n + 1;

    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), o.company_id, o.site_id, o.post_id, null, 'Sistema', null, 'relevo',
            coalesce(g.full_name, 'El guarda') || ' dejó ' || o.post_name || ': ' || v_reason || '.', p_at);

    -- El turno queda terminado, con el motivo (no es una entrega del guarda: va como 'manual').
    v_shift := private.shift_for(p_guard, o.site_id, p_at, interval '4 hours');
    perform private.shift_apply(v_shift, 'delivered', 'manual', p_at, p_actor, v_reason, null,
                                md5(o.reception_id::text || '|deactivated')::uuid, p_guard, o.site_id);

    -- Si nadie más tiene el puesto: roja "Puesto sin guarda" YA. Misma llave que el fin de turno estricto ('|left'):
    -- si después corre esa regla no crea otra; si había "No entregó el puesto" abierta, alert_one_case la sube a roja.
    -- Llegar el relevo la cierra (shift_end_close), como siempre.
    if not exists (select 1 from private.post_occupants(o.post_id)) then
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (o.company_id, o.site_id, o.post_id, p_guard, 'relief', md5(o.reception_id::text || '|left')::uuid, 'red',
              'Puesto sin guarda',
              o.post_name || ': ' || v_reason || ' cuando tenía el puesto. Nadie tiene el puesto. Confirme quién cubre.')
      on conflict (source, source_id) do nothing;
    end if;
  end loop;
  return n;
end $function$;

-- private.cover_arrival_tick: 1 hora(s)
CREATE OR REPLACE FUNCTION private.cover_arrival_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
     limit 50
  loop
    v_hm := private.hora(r.company_id, r.happened_at);
    v_body := coalesce(r.covered_by_name, 'La persona') || ' dijo a las ' || v_hm || ' que cubría ' || r.site_name ||
              case when r.shift_guard is distinct from r.covered_by then ' (turno de ' || coalesce(r.gname, '?') || ')' else '' end ||
              ' y no ha marcado "Llegué al sitio" en ' || r.mins || ' minutos. El puesto puede estar sin guarda.';
    -- Si la cobertura nació de una alerta, esa misma alerta vuelve a rojo y sube al administrador: un hecho, un caso.
    if exists (select 1 from public.alerts x where x.cover_event = r.ev) then
      for l in
        update public.alerts a
           set severity = 'red', cover_state = 'tarde', case_state = 'escalated',
               escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
               escalated_auto = coalesce(a.escalated_auto, true)
         where a.cover_event = r.ev and a.cover_state = 'en_camino' and a.resolved_at is null and a.case_state <> 'closed'
        returning a.id, a.company_id, a.site_id, a.guard_id
      loop
        v_n := v_n + 1;
        insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
        values (l.company_id, l.id, l.site_id, l.guard_id, 'auto_escalated', 'Sistema', 'system',
                'Pasó solo al administrador y a monitoreo: ' || coalesce(r.covered_by_name, 'quien cubría') || ' no marcó "Llegué al sitio" a tiempo.');
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
                'Vuelve a rojo: ' || coalesce(r.covered_by_name, 'quien cubría') || ' dijo a las ' || v_hm
                || ' que iba a cubrir y no marcó "Llegué al sitio" a tiempo. El puesto puede estar sin guarda.');
        perform private.cover_notify(r.ev, r.company_id, 'late',
          '🔴 No ha llegado a cubrir: ' || r.site_name, v_body, r.site_id, r.shift_id);
      end loop;
      continue;
    end if;
    v_id := null;
    insert into public.alerts (company_id, site_id, guard_id, related_guard_id, source, source_id, severity, title, detail,
                               shift_id, case_state, escalated_at, escalated_name, escalated_auto)
    values (r.company_id, r.site_id, r.covered_by, case when r.shift_guard is distinct from r.covered_by then r.shift_guard end,
            'other', md5('coverlate|' || r.ev::text)::uuid, 'red',
            'Dijo que cubría y no ha llegado', v_body, r.shift_id, 'escalated', now(), 'Sistema', true)
    on conflict (source, source_id) do nothing
    returning id into v_id;
    if v_id is not null then
      v_n := v_n + 1;
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (r.company_id, v_id, r.site_id, r.covered_by, 'auto_escalated', 'Sistema', 'system',
              'Pasó solo al administrador y a monitoreo: ' || r.mins || ' minutos sin marcar llegada.');
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (r.company_id, v_id, r.site_id, 'Sistema', 'system', 'escalated',
              'Pasó solo al administrador y a monitoreo: ' || r.mins || ' minutos sin marcar llegada.');
      perform private.cover_notify(r.ev, r.company_id, 'late',
        '🔴 Dijo que cubría y no ha llegado: ' || r.site_name, v_body, r.site_id, r.shift_id);
    end if;
  end loop;
  return v_n;
end $function$;

-- private.cover_arrived_alerts: 1 hora(s)
CREATE OR REPLACE FUNCTION private.cover_arrived_alerts()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  sh public.shifts%rowtype;
  v_hm text := private.hora(new.company_id, coalesce(new.happened_at, now()));
  v_absent uuid;
  v_aname text;
  v_open uuid[];
  u uuid;
begin
  select * into sh from public.shifts where id = new.shift_id;
  -- Un turno de cobertura creado al vuelo no tiene guarda ausente que juzgar.
  v_absent := case when sh.id is not null and coalesce(sh.notes, '') not like 'Cobertura:%'
                        and sh.guard_id is distinct from new.actor_id then sh.guard_id end;
  select full_name into v_aname from public.profiles where id = v_absent;
  v_open := array(select a.id from public.alerts a
                   where a.cover_event = new.ref_id and a.cover_state in ('en_camino', 'tarde')
                     and a.resolved_at is null and a.case_state = 'open');
  for r in
    update public.alerts a
       set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
           escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
           escalated_auto = coalesce(a.escalated_auto, true),
           guard_id = coalesce(v_absent, a.guard_id),
           suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
           review_pending = case when v_absent is not null then true else a.review_pending end
     where a.cover_event = new.ref_id and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
       and a.case_state <> 'closed'
    returning a.id, a.company_id, a.site_id, a.post_id, a.title, a.cover_name, a.guard_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
            'Cubierto: ' || coalesce(r.cover_name, 'quien cubría') || ' llegó al sitio a las ' || v_hm
            || ' (GPS dentro del sitio). La emergencia está resuelta.');
    if r.id = any(v_open) then
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system',
              'Puesto cubierto: pasó al administrador para decidir.');
    end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated',
            'Puesto cubierto, por decidir' || case when v_aname is not null
              then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.'
              else '. El administrador cierra el caso con su resultado.' end);
    insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, 'Sistema', 'Sistema', 'respuesta',
            left(r.title || ' · Cubierto: ' || coalesce(r.cover_name, '?') || ' llegó a las ' || v_hm, 2000), now());
    -- Solo el administrador debe decidir: aviso a su teléfono. Monitoreo ve el cambio en pantalla.
    for u in select p.id from public.profiles p
              where p.company_id = r.company_id and p.active and p.role::text = 'company_admin' loop
      perform private.push_enqueue(u, r.company_id, 'alert', left('📋 Puesto cubierto, falta por decidir', 120),
        r.title || ' · ' || coalesce(v_aname, 'el guarda') || ': decida si fue falta o justificada.',
        'cover_decide:' || r.id::text || ':' || u::text,
        jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
    end loop;
  end loop;
  return null;
exception when others then
  raise warning 'cover_arrived_alerts: %', sqlerrm;
  return null;
end $function$;

-- private.cover_link: 1 hora(s)
CREATE OR REPLACE FUNCTION private.cover_link(p_ev uuid, p_shift uuid, p_eta timestamp with time zone, p_note text, p_same boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  ev public.shift_events%rowtype;
  sh public.shifts%rowtype;
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text := private.alert_actor_role();
  v_label text := private.alert_role_label(private.alert_actor_role());
  v_hm text;
  v_text text;
  r record;
begin
  select * into ev from public.shift_events where id = p_ev;
  select * into sh from public.shifts where id = p_shift;
  if ev.id is null or sh.id is null then return; end if;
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
     where a.site_id = sh.site_id and a.resolved_at is null and a.case_state <> 'closed'
       and ((a.source = 'relief' and a.title = 'Puesto sin guarda')
            or (a.source = 'late_start' and a.guard_id is not distinct from sh.guard_id))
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
end $function$;

-- private.cover_release: 2 hora(s)
CREATE OR REPLACE FUNCTION private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  l record;
  v_gname text;
  v_hm text := private.hora((select s.company_id from public.sites s where s.id = p_site), now());
  v_n int := 0;
  v_absent uuid;
  v_aname text;
  v_text text;
  v_ev uuid;
  u uuid;
begin
  select full_name into v_gname from public.profiles where id = p_guard and role::text = 'guard';
  if v_gname is null then return 0; end if;
  for r in
    select e.id as ev, e.company_id, e.shift_id, e.covered_by, e.covered_by_name, e.cover_from, e.cover_kind,
           e.needs_arrival, sh.guard_id as shift_guard, sh.notes, st.name as site_name,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false) and sh.ends_at > now()
      join public.sites st on st.id = e.site_id
     where e.event = 'covered' and e.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and coalesce(e.cover_from, e.happened_at) <= now()
       and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id
                        and e2.happened_at > e.happened_at)
  loop
    v_text := coalesce(r.covered_by_name, 'Quien cubría') || ' cubrió'
              || case when r.arrived_at is not null
                      then ' (llegó al sitio a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), r.arrived_at) || ')'
                      else ' (iba en camino, no había marcado llegada)' end
              || '. ' || v_gname || ' inició turno a las ' || v_hm || ' con GPS dentro del sitio: la cobertura terminó sola.';
    insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                     actor_role, reason, ref_id, source_id)
    values (r.company_id, p_site, r.shift_id, r.shift_guard, 'cover_ended', 'app', clock_timestamp(), p_guard, v_gname, 'guard',
            left(v_text, 500), r.ev, r.ev)
    on conflict do nothing
    returning id into v_ev;
    if v_ev is null then continue; end if;
    v_n := v_n + 1;

    -- El turno de cobertura creado al vuelo ya cumplió: sin esto saldría "sin llegada" del supervisor.
    update public.shifts set cancelled = true
     where id = r.shift_id and coalesce(notes, '') like 'Cobertura:%';

    v_absent := case when coalesce(r.notes, '') not like 'Cobertura:%' and r.shift_guard is distinct from r.covered_by
                     then r.shift_guard end;
    select full_name into v_aname from public.profiles where id = v_absent;

    -- Si el supervisor iba en camino y nunca llegó, la alerta pasa al administrador igual que al llegar.
    for l in
      update public.alerts a
         set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
             escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
             escalated_auto = coalesce(a.escalated_auto, true),
             guard_id = coalesce(v_absent, a.guard_id),
             suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
             review_pending = case when v_absent is not null then true else a.review_pending end
       where a.cover_event = r.ev and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
         and a.case_state <> 'closed'
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
              'Puesto cubierto por el guarda' || case when v_aname is not null
                then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.' else '.' end);
    end loop;

    -- En el caso queda todo: hora del guarda y cierre de la cobertura (la llegada del supervisor ya está en su línea de tiempo).
    for l in select a.id, a.company_id, a.site_id from public.alerts a
              where a.cover_event = r.ev and a.case_state <> 'closed'
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'timeline', v_text);
    end loop;

    -- "Dijo que cubría y no ha llegado": ya no aplica, el guarda está en el puesto.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
             resolved_note = v_gname || ' inició turno a las ' || v_hm
       where a.shift_id = r.shift_id and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
              'Caso resuelto · ' || v_gname || ' inició turno a las ' || v_hm);
    end loop;

    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_guard, 'shift_cover_ended', r.covered_by,
            r.site_name || ' · la cobertura de ' || coalesce(r.covered_by_name, '?') || ' terminó: ' || v_gname || ' inició turno a las ' || v_hm);

    perform private.cover_notify(v_ev, r.company_id, 'ended',
      '✅ ' || v_gname || ' ya está en ' || r.site_name,
      v_gname || ' inició turno a las ' || v_hm || '. ' || coalesce(r.covered_by_name, 'Quien cubría') || ' queda libre.',
      p_site, r.shift_id, p_guard, r.covered_by);
  end loop;
  return v_n;
end $function$;

-- private.duty_phone_check: 3 hora(s)
CREATE OR REPLACE FUNCTION private.duty_phone_check(p_guard uuid, p_phone_key uuid, p_inside boolean)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  d jsonb := private.guard_duty_now(p_guard);
  v_since timestamptz;
  v_site uuid;
  rec private.guard_duty_phone%rowtype;
  v_last timestamptz;
  v_win int;
  v_name text;
  v_sname text;
  v_co uuid;
begin
  if p_phone_key is null or d is null or coalesce((d ->> 'stale')::boolean, false) then
    return 'ok';
  end if;
  v_since := (d ->> 'since')::timestamptz;
  v_site := (d ->> 'site_id')::uuid;
  select * into rec from private.guard_duty_phone where guard_id = p_guard for update;
  if not found or rec.duty_since is distinct from v_since then
    insert into private.guard_duty_phone as x (guard_id, phone_key, duty_since, since)
    values (p_guard, p_phone_key, v_since, now())
    on conflict (guard_id) do update set phone_key = excluded.phone_key, duty_since = excluded.duty_since, since = now();
    return 'ok';
  end if;
  if rec.phone_key = p_phone_key then
    return 'ok';
  end if;

  select p.full_name, p.company_id into v_name, v_co from public.profiles p where p.id = p_guard;
  select s.name into v_sname from public.sites s where s.id = v_site;
  -- ¿El teléfono del puesto sigue vivo? Último latido suyo (o desde que tomó el puesto) dentro del tiempo de
  -- "Sin señales" del sitio, nunca menos de 6 min (2 latidos de 3 min).
  select greatest(coalesce(r.orange_s, 360), 360) into v_win from private.presence_rule('silent', v_site) r;
  v_last := greatest(rec.since, coalesce((select max(b.received_at) from public.guard_beats b
                                          where b.guard_id = p_guard and b.phone_key = rec.phone_key
                                            and b.received_at > now() - interval '1 day'), '-infinity'::timestamptz));
  if now() - v_last < make_interval(secs => coalesce(v_win, 360)) or p_inside is distinct from true then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (v_co, v_site, p_guard, 'other',
            md5('otro_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
            'yellow', 'Guarda en otro teléfono',
            coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
            || ' entró desde otro teléfono mientras está de turno. El turno sigue en el teléfono con el que lo trabaja'
            || ' (último reporte a las ' || private.hora(v_co, v_last)
            || '); el otro no puede trabajar el turno. Confirme con el guarda.')
    on conflict (source, source_id) do nothing;
    return 'other_phone';
  end if;

  -- El teléfono del puesto calló y este reporta dentro del sitio: sigue el turno aquí.
  update private.guard_duty_phone set phone_key = p_phone_key, since = now() where guard_id = p_guard;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (v_co, v_site, p_guard, 'other',
          md5('cambio_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
          'yellow', 'Guarda siguió el turno en otro teléfono',
          coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
          || ' siguió su turno en otro teléfono a las ' || private.hora(v_co, now())
          || ', dentro del sitio. El anterior dejó de reportar a las '
          || private.hora(v_co, v_last) || '.')
  on conflict (source, source_id) do nothing;
  return 'taken_over';
end $function$;

-- private.duty_phone_guard: 1 hora(s)
CREATE OR REPLACE FUNCTION private.duty_phone_guard(p_phone_key uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  rec private.guard_duty_phone%rowtype;
begin
  if private.user_role() <> 'guard' then return; end if;
  if private.duty_phone_check(v_uid, p_phone_key, null) = 'other_phone' then
    select * into rec from private.guard_duty_phone where guard_id = v_uid;
    raise exception 'Está de turno en otro teléfono desde las %. Entregue el puesto en ese teléfono o pida a su supervisor que lo pase.',
      private.hora((select p.company_id from public.profiles p where p.id = v_uid), rec.duty_since) using errcode = '22023';
  end if;
end $function$;

-- private.entry_apply_pass: 1 hora(s)
CREATE OR REPLACE FUNCTION private.entry_apply_pass(p_entry uuid, p_data jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e public.access_entries%rowtype;
  v public.visit_passes%rowtype;
  u public.site_units%rowtype;
  v_due timestamptz;
  v_ticket text := nullif(left(btrim(coalesce(p_data ->> 'ticket_no', '')), 20), '');
  v_ret boolean := coalesce((p_data ->> 'doc_retained')::boolean, false);
  m record;
begin
  select * into e from public.access_entries where id = p_entry;
  if not found then return; end if;
  if private.try_uuid(p_data ->> 'pass_id') is not null then
    select * into v from public.visit_passes where id = private.try_uuid(p_data ->> 'pass_id') and site_id = e.site_id;
  end if;
  if v.id is not null then
    select * into u from public.site_units where id = v.unit_id;
    if v.exit_by is not null then
      v_due := private.gt_at((e.entered_at at time zone 'America/Guatemala')::date, v.exit_by);
      if v_due < e.entered_at then v_due := e.entered_at + interval '1 hour'; end if;
    end if;
  end if;
  update public.access_entries set
    pass_id = v.id,
    unit_id = coalesce(v.unit_id, unit_id),
    destination = left(coalesce(u.label, destination) || coalesce(' · ficha ' || v_ticket, ''), 200),
    person_name = coalesce(person_name, v.person_name),
    visit_type = case v.kind when 'worker' then 'worker' when 'works' then 'works' when 'delivery' then 'delivery'
                             when 'visit' then 'visit' when 'frequent' then 'visit' else visit_type end,
    exit_due_at = v_due,
    ticket_no = v_ticket,
    doc_retained = v_ret
  where id = p_entry;
  -- "Su visita llegó" a la casa.
  if v.id is not null then
    begin
      for m in select mm.profile_id from public.unit_members mm join public.profiles p on p.id = mm.profile_id and p.active
                where mm.unit_id = v.unit_id and mm.active loop
        perform private.push_enqueue(m.profile_id, e.company_id, 'visit_arrived',
          case when v.kind in ('worker', 'works') then 'Llegó ' else 'Su visita llegó: ' end || coalesce(e.person_name, v.person_name),
          u.label || coalesce(' · sale a las ' || private.hora(e.company_id, v.exit_by), ''),
          'arrived:' || p_entry || ':' || m.profile_id, jsonb_build_object('entry_id', p_entry, 'unit_id', v.unit_id));
      end loop;
    exception when others then null;
    end;
  end if;
end $function$;

-- private.entry_exit_close_alerts: 1 hora(s)
CREATE OR REPLACE FUNCTION private.entry_exit_close_alerts()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  begin
    if new.status = 'exited' and old.status is distinct from 'exited' then
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Salió a las ' || private.hora(new.company_id, new.exited_at)
       where source in ('overstay', 'curfew') and source_id = new.id and reviewed_at is null;
    end if;
  exception when others then
    raise warning 'entry_exit_close_alerts: %', sqlerrm;  -- nunca deshacer la salida
  end;
  return null;
end $function$;

-- private.handover_displace: 1 hora(s)
CREATE OR REPLACE FUNCTION private.handover_displace()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cupo int;
  v_post text;
  v_by text;
  v_hm text;
  o record;
begin
  if new.kind <> 'reception' or new.actor_id is null then return null; end if;
  select greatest(1, sp.guards_required), sp.name into v_cupo, v_post from public.site_posts sp where sp.id = new.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = new.actor_id;
  v_hm := private.hora(new.company_id, new.created_at);
  for o in
    select oc.reception_id, oc.guard_id, oc.since
      from private.post_occupants(new.post_id) oc
     where oc.reception_id <> new.id and oc.guard_id <> new.actor_id
     order by oc.since desc, oc.reception_id desc
    offset greatest(v_cupo - 1, 0)
  loop
    insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason,
                                         by_handover_id, by_guard_id, ended_at)
    values (new.company_id, new.site_id, new.post_id, o.reception_id, o.guard_id, 'displaced',
            new.id, new.actor_id, new.created_at)
    on conflict (reception_id) do nothing;
    begin
      insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label,
                                   category, body, happened_at)
      values (gen_random_uuid(), new.company_id, new.site_id, new.post_id, null, 'Sistema', null, 'relevo',
              coalesce(v_by, 'Un guarda') || ' recibió ' || coalesce(v_post, 'el puesto') || ' a las ' || v_hm
              || ' (puesto lleno). ' || coalesce((select full_name from public.profiles where id = o.guard_id), 'El guarda anterior')
              || ' quedó sin puesto sin haberlo entregado.',
              coalesce(new.happened_at, new.created_at));
      perform private.push_enqueue(o.guard_id, new.company_id, 'post_lost', 'Ya no tiene el puesto',
        coalesce(v_by, 'Otro guarda') || ' recibió ' || coalesce(v_post, 'su puesto') || ' a las ' || v_hm
        || '. Abra la app para recibir otro puesto o llamar a su supervisor.',
        'post_lost:' || o.reception_id::text, jsonb_build_object('site_id', new.site_id), interval '2 hours');
    exception when others then
      raise warning 'handover_displace aviso: %', sqlerrm;
    end;
  end loop;
  return null;
end $function$;

-- private.late_start_close: 1 hora(s)
CREATE OR REPLACE FUNCTION private.late_start_close(p_guard uuid, p_site uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_n int := 0;
  v_note text := 'El guarda inició turno a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), p_at);
begin
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_note
     where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site
       and a.resolved_at is null and a.created_at > p_at - interval '24 hours' and a.created_at <= p_at
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

-- private.location_flag: 1 hora(s)
CREATE OR REPLACE FUNCTION private.location_flag(p_company uuid, p_site uuid, p_user uuid, p_role text, p_what text, p_accuracy real, p_mocked boolean, p_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_name text;
  v_hm text := private.hora(p_company, p_at);
begin
  if p_site is null then return; end if;
  select full_name into v_name from public.profiles where id = p_user;
  if coalesce(p_mocked, false) then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (p_company, p_site, case when p_role = 'guard' then p_user end, 'other',
            md5('mock|' || p_user::text || '|' || (p_at at time zone private.photo_tz())::date::text)::uuid,
            'red', 'Ubicación falsa detectada',
            coalesce(v_name, 'Un usuario') || ': el teléfono marcó la ubicación como simulada (' || p_what || ') · ' || v_hm ||
            '. No cuenta como prueba de presencia.')
    on conflict (source, source_id) do nothing;
  elsif p_accuracy is not null and p_accuracy > 100 then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (p_company, p_site, case when p_role = 'guard' then p_user end, 'other',
            md5('acc|' || p_user::text || '|' || date_trunc('hour', p_at)::text)::uuid,
            'yellow', 'Ubicación imprecisa',
            coalesce(v_name, 'Un usuario') || ': precisión de ' || round(p_accuracy)::int || ' m (' || p_what || ') · ' || v_hm ||
            '. No cuenta como prueba de presencia.')
    on conflict (source, source_id) do nothing;
  end if;
exception when others then
  null;   -- una marca que falla nunca deshace el registro
end $function$;

-- private.overstay_tick: 4 hora(s)
CREATE OR REPLACE FUNCTION private.overstay_tick()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  g uuid;
  m record;
begin
  -- 1) Pasó su hora de salida.
  for e in
    select a.*, s.name as site_name from public.access_entries a join public.sites s on s.id = a.site_id
     where a.status = 'inside' and a.exit_due_at is not null and a.exit_due_at < now() and a.overstay_alert_at is null
  loop
    begin
      update public.access_entries set overstay_alert_at = now() where id = e.id;
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
      values (e.company_id, e.site_id, 'overstay', e.id, 'orange', 'No ha salido a su hora',
              coalesce(e.person_name, 'Persona') || ' · ' || coalesce(e.destination, 'sin casa') || ' · debía salir a las '
              || private.hora(e.company_id, e.exit_due_at)
              || coalesce(' · ficha ' || e.ticket_no, ''))
      on conflict (source, source_id) do nothing;
      select guard_id into g from private.photo_duty(e.site_id);
      perform private.push_enqueue(g, e.company_id, 'notice', 'No ha salido: ' || coalesce(e.person_name, 'persona'),
        coalesce(e.destination, '') || ' · debía salir a las ' || private.hora(e.company_id, e.exit_due_at),
        'overstay-g:' || e.id, jsonb_build_object('entry_id', e.id));
      for m in select mm.profile_id from public.unit_members mm join public.profiles p on p.id = mm.profile_id and p.active
                where mm.unit_id = e.unit_id and mm.active loop
        perform private.push_enqueue(m.profile_id, e.company_id, 'overstay', '¿' || coalesce(e.person_name, 'Su visita') || ' sigue en su casa?',
          'Debía salir a las ' || private.hora(e.company_id, e.exit_due_at) || '. Toque para responder.',
          'overstay:' || e.id || ':' || m.profile_id, jsonb_build_object('entry_id', e.id), interval '6 hours');
      end loop;
    exception when others then null;
    end;
  end loop;

  -- 2) Barrido de cierre: trabajadores dentro después de la hora de cierre del sitio, sin permiso de quedarse.
  for e in
    select a.*, s.workers_curfew from public.access_entries a join public.sites s on s.id = a.site_id
     where a.status = 'inside' and a.visit_type in ('worker', 'works') and not a.stay_overnight
       and a.curfew_alert_at is null
       and now() >= private.gt_at((a.entered_at at time zone 'America/Guatemala')::date, s.workers_curfew)
       and (a.exit_due_at is null or a.exit_due_at < now())
  loop
    begin
      update public.access_entries set curfew_alert_at = now() where id = e.id;
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
      values (e.company_id, e.site_id, 'curfew', e.id, 'red', 'Trabajador dentro después del cierre',
              coalesce(e.person_name, 'Trabajador') || ' · ' || coalesce(e.destination, 'sin casa') || ' · cierre a las '
              || private.hora(e.company_id, e.workers_curfew) || '. Verifique en la casa y en el perímetro.'
              || coalesce(' · ficha ' || e.ticket_no, ''))
      on conflict (source, source_id) do nothing;
      select guard_id into g from private.photo_duty(e.site_id);
      perform private.push_enqueue(g, e.company_id, 'notice', '🔴 Trabajador dentro después del cierre',
        coalesce(e.person_name, '') || ' · ' || coalesce(e.destination, ''), 'curfew-g:' || e.id, jsonb_build_object('entry_id', e.id));
    exception when others then null;
    end;
  end loop;
end $function$;

-- private.panic_help_tick: 1 hora(s)
CREATE OR REPLACE FUNCTION private.panic_help_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
          'x-push-ticket', private.push_ticket('send-panic-push', e.id, 'escalate')),
        body := jsonb_build_object('event_id', e.id, 'kind', 'escalate'),
        timeout_milliseconds := 5000);
    exception when others then null;
    end;
    n := n + 1;
  end loop;
  return n;
end $function$;

-- private.patrol_record: 2 hora(s)
CREATE OR REPLACE FUNCTION private.patrol_record(p_id uuid, p_point uuid, p_method text, p_photo text, p_lat double precision, p_lng double precision, p_happened_at timestamp with time zone, p_device_id uuid, p_accuracy_m real, p_is_mocked boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_try uuid;
  v_at timestamptz := private.device_time(p_happened_at);
  v_stale boolean := private.device_time_stale(p_happened_at);
  v_dist real;
  v_pdist real;
  v_ref real;
  v_limit int;
  v_outside boolean := false;
  v_reject boolean := false;
  v_validate boolean;
  v_weak boolean := coalesce(p_accuracy_m, 0) > 100;
  v_mocked boolean := coalesce(p_is_mocked, false);
  v_n int;
  v_scanned int := 0;
  v_missing int := 0;
  v_done boolean := false;
  v_review boolean := false;
  v_hm text;
  v_other text;
  v_last_kind text;
  v_last_post uuid;
  v_list text;
  v_cnt int;
begin
  select * into pp from public.patrol_points where id = p_point;
  select * into v_site from public.sites where id = pp.site_id;
  select * into s from public.patrol_settings where site_id = pp.site_id;
  v_validate := coalesce(s.gps_mode, 'validate') = 'validate';
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_pdist := private.photo_distance(pp.lat, pp.lng, p_lat, p_lng);
  -- R9: con el lugar del punto marcado se mide al punto; si no, al centro del sitio (lo de siempre).
  v_ref := coalesce(v_pdist, v_dist);
  v_limit := case when v_pdist is not null then pp.radius_m else v_site.radius_m end;
  -- Se descuenta la precisión del GPS (hasta 50 m): solo cuenta como "fuera" lo que de verdad está fuera.
  v_outside := v_ref is not null and v_ref - least(coalesce(p_accuracy_m, 0), 50) > v_limit;
  v_reject := v_outside and v_validate;
  v_hm := private.hora(v_site.company_id, v_at);

  -- Hora vieja (más de 2 h) o ubicación falsa: se guarda, pero no cuenta para ninguna ronda.
  if not v_stale and not v_mocked then
    select * into r from public.patrol_rounds
     where site_id = pp.site_id and status in ('pending', 'missed')
       and due_at <= v_at and v_at <= expires_at + interval '5 minutes'
       and (not zoned or post_id is not distinct from pp.post_id)
     order by due_at desc limit 1 for update;
    -- Zona ajena: no cuenta. Vale si tiene el puesto ahora, lo cubre, o lo tenía cuando escaneó (cola sin señal).
    if r.id is not null and r.zoned and r.post_id is not null
       and not exists (select 1 from private.patrol_people(pp.site_id, r.post_id) x where x.person_id = v_uid) then
      select h.kind, h.post_id into v_last_kind, v_last_post from public.post_handovers h
       where h.site_id = pp.site_id and h.actor_id = v_uid and h.kind in ('reception', 'delivery')
         and h.created_at <= v_at + interval '5 minutes'
       order by h.created_at desc, h.id desc limit 1;
      if v_last_kind is distinct from 'reception' or v_last_post is distinct from r.post_id then
        select name into v_other from public.site_posts where id = r.post_id;
        r := null;
      end if;
    end if;
  end if;
  v_try := r.id;
  -- Con "Validar GPS", fuera del punto no cuenta (queda anotado contra la ronda que intentó).
  if v_reject then r := null; end if;

  insert into public.patrol_scans (id, company_id, site_id, round_id, attempt_round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, point_distance_m, outside, offline, device_id, accuracy_m,
                                   is_mocked, time_review, method, photo_path)
  values (p_id, pp.company_id, pp.site_id, r.id, v_try, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_pdist, v_outside,
          private.is_offline(p_happened_at), p_device_id, p_accuracy_m, p_is_mocked, v_stale, p_method, p_photo)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;

  if v_mocked then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'red', 'Ronda escaneada con ubicación falsa',
            pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · no cuenta para la ronda')
    on conflict (source, source_id) do nothing;
  elsif v_stale then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Escaneo de ronda con hora por revisar',
            pp.name || ' · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise')
    on conflict (source, source_id) do nothing;
  elsif v_outside and v_validate then
    -- H3: UNA alerta por ronda (o por escaneo si no hubo ronda), con todos los puntos fuera.
    select count(*), string_agg(p.name || ' (' || round(coalesce(x.point_distance_m, x.distance_m))::int || ' m)', ', '
                                order by x.scanned_at)
      into v_cnt, v_list
      from public.patrol_scans x join public.patrol_points p on p.id = x.point_id
     where x.outside and x.round_id is null and ((v_try is not null and x.attempt_round_id = v_try) or x.id = p_id);
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round',
            case when v_try is null then p_id else md5(v_try::text || '|outside')::uuid end, 'orange',
            'Ronda escaneada fuera del sitio',
            case when v_cnt = 1 then '1 punto' else v_cnt || ' puntos' end || ' fuera del lugar: ' || v_list ||
            ' · límite ' || v_limit || ' m' || case when v_pdist is not null then ' del punto' else ' del sitio' end ||
            ' · no cuentan para la ronda · último ' || v_hm)
    on conflict (source, source_id) do update
      set detail = excluded.detail
      where public.alerts.resolved_at is null and public.alerts.reviewed_at is null;
  elsif v_validate and v_ref is null then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda sin ubicación',
            pp.name || ' · el teléfono no dio ubicación · ' || v_hm || ' · cuenta, pero queda por revisar')
    on conflict (source, source_id) do nothing;
  elsif v_validate and v_weak then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda con ubicación imprecisa',
            pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm)
    on conflict (source, source_id) do nothing;
  end if;

  if r.id is not null then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_missing from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_missing = 0 then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now()),
               points_total = (select count(*) from private.patrol_round_point_ids(r.id))
         where id = r.id;
      else
        -- La ronda ya estaba vencida: NO se cierra sola con la hora del teléfono.
        -- La alerta sigue abierta y queda anotada para que un supervisor o administrador decida.
        v_review := true;
        update public.alerts
           set detail = case when detail like '%por revisar%' then detail
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || private.hora(alerts.company_id, now()) || ': por revisar' end
         where (id = r.alert_id or (source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid)))
           and resolved_at is null;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside, 'rejected', v_reject,
                            'distance_m', round(v_ref)::int, 'limit_m', v_limit,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing,
                            'done', v_done, 'review', v_review or v_stale, 'mocked', v_mocked,
                            'other_zone', v_other);
end $function$;

-- private.patrol_tick: 4 hora(s)
CREATE OR REPLACE FUNCTION private.patrol_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_site record;
  v_scanned int;
  v_total int;
  v_missing text;
  v_prev text;
  v_title text;
  v_when text;
  v_zone text;
  v_by text;
  v_relay text;
  v_silent uuid;
  v_created int := 0;
  v_missed int := 0;
  v_cancelled int := 0;
  v_held int := 0;
  v_n int;
begin
  -- Rondas abiertas de sitios apagados o sin guarda de turno: se cancelan sin alerta.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from private.photo_duty(pr.site_id)));
  get diagnostics v_cancelled = row_count;
  -- Rondas de zona: sitio apagado, zonas apagadas, puesto quitado, o puesto sin nadie hace 15 min (sin alerta de
  -- ronda: ya existe la de "Puesto sin guarda"). Los 15 min evitan cancelar en el hueco entre entrega y recibo.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is not null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and ps.by_zone
                        and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from public.site_posts sp where sp.id = pr.post_id and sp.active)
          or (not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
              and not exists (select 1 from public.post_handovers h
                               where h.post_id = pr.post_id and h.created_at > now() - interval '15 minutes')));
  get diagnostics v_n = row_count;
  v_cancelled := v_cancelled + v_n;
  -- Quien cubre o recibió el puesto queda a cargo (la alerta va a quien lo tiene al vencer).
  update public.patrol_rounds pr
     set guard_id = (select x.person_id from private.patrol_people(pr.site_id, pr.post_id) x order by x.since desc limit 1)
   where pr.status = 'pending' and pr.post_id is not null
     and exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
     and not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id) x where x.person_id = pr.guard_id);

  -- Recordatorio a la mitad del plazo (una vez por ronda).
  for r in
    select id from public.patrol_rounds
     where status = 'pending' and reminded_at is null and due_at <= now()
       and now() >= due_at + (expires_at - due_at) / 2 and now() < expires_at
  loop
    perform private.patrol_notify(r.id, true);
  end loop;

  -- Vencidas (5 min de margen para escaneos que llegan tarde por falta de señal).
  for r in
    select * from public.patrol_rounds
     where status = 'pending' and expires_at + interval '5 minutes' < now()
     order by expires_at for update skip locked
  loop
    -- R10: el teléfono del guarda a cargo está "Sin señales": la ronda espera (no se suma otra alerta). Al volver,
    -- sus escaneos guardados llegan con su hora y la ronda se evalúa. Tope de 12 h para no dejarla abierta para siempre.
    select a.id into v_silent from public.alerts a
     where a.source = 'presence' and a.guard_id = r.guard_id and a.title like 'Sin señales%'
       and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
     order by a.created_at desc limit 1;
    if v_silent is not null and r.expires_at > now() - interval '12 hours' then
      if r.held_at is null then
        update public.patrol_rounds set held_at = now() where id = r.id;
        update public.alerts
           set detail = coalesce(detail || ' · ', '') || 'Ronda de ' ||
                        private.hora(r.company_id, r.due_at) ||
                        ' en espera: se revisa cuando el teléfono vuelva a reportar'
         where id = v_silent and coalesce(detail, '') not like '%Ronda de % en espera%';
      end if;
      v_held := v_held + 1;
      continue;
    end if;
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_total from private.patrol_round_point_ids(r.id);
    select string_agg(p.name, ', ' order by p.sort_order) into v_missing
      from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_total > 0 and v_scanned >= v_total then
      -- Todo llegó (p. ej. escaneos sin señal que subieron mientras esperaba): hecha, sin alerta.
      update public.patrol_rounds
         set status = 'done', closed_at = now(), points_total = v_total,
             done_at = (select max(scanned_at) from public.patrol_scans where round_id = r.id)
       where id = r.id;
      continue;
    end if;
    update public.patrol_rounds set status = 'missed', closed_at = now(), points_total = v_total where id = r.id;
    v_when := private.hora(r.company_id, r.due_at) || ' a ' ||
              private.hora(r.company_id, r.expires_at);
    v_title := case when v_scanned = 0 then 'Ronda no hecha' else 'Ronda incompleta' end;
    v_zone := null; v_by := null; v_relay := null;
    if r.post_id is not null then
      select name into v_zone from public.site_posts where id = r.post_id;
      -- Quién escaneó qué, y si hubo relevo durante la ronda (nadie carga la culpa de otro).
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' ' || k.n, ', ' order by k.n desc) into v_by
        from (select guard_id, count(distinct point_id) n from public.patrol_scans where round_id = r.id group by guard_id) k
        left join public.profiles pr on pr.id = k.guard_id;
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' recibió ' ||
                        private.hora(r.company_id, h.created_at), ', ' order by h.created_at) into v_relay
        from public.post_handovers h left join public.profiles pr on pr.id = h.actor_id
       where h.post_id = r.post_id and h.kind = 'reception' and h.created_at between r.due_at and r.expires_at;
    end if;
    -- Dos rondas seguidas sin hacer en la misma zona: el MISMO caso sube a rojo (no se abre otro).
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and post_id is not distinct from r.post_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    -- Un solo caso abierto por guarda y sitio (y zona): cada ronda que falta se suma a él.
    perform private.patrol_missed_alert(r.id, v_scanned = 0, v_zone,
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, '') ||
            coalesce(' · escanearon: ' || v_by, '') ||
            coalesce(' · relevo: ' || v_relay, '') ||
            case when r.extended_min > 0 then ' · plazo alargado ' || r.extended_min || ' min por relevo' else '' end ||
            case when r.held_at is not null then ' · esperó a que el teléfono volviera a reportar' else '' end,
            v_prev = 'missed');
    v_missed := v_missed + 1;
    -- Al guarda a cargo: alarma "Ronda no hecha" que suena hasta que abra la app (su supervisor ya tiene la alerta).
    perform private.patrol_alarm_missed(r.id, v_when, v_scanned, v_total);
  end loop;

  -- Nuevas rondas.
  for v_site in
    select ps.site_id from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
     where ps.enabled and private.module_on(st.company_id, 'rondas')
  loop
    if private.patrol_schedule(v_site.site_id) is not null then v_created := v_created + 1; end if;
  end loop;
  return jsonb_build_object('created', v_created, 'missed', v_missed, 'cancelled', v_cancelled, 'held', v_held);
end $function$;

-- private.photo_tick: 3 hora(s)
CREATE OR REPLACE FUNCTION private.photo_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  t record;
  r record;
  v_mins int;
  v_last timestamptz;
  v_base timestamptz;
  v_limit int;
  v_expired int := 0;
  v_paused int := 0;
  v_cancelled int := 0;
  v_scheduled int := 0;
  v_gap int := 0;
  v_n int;
  ps_row public.photo_settings%rowtype;
begin
  -- 0. Avisos programados que aún no salen en sitios apagados o sin guarda de turno: se cancelan.
  update public.photo_tasks pt set status = 'cancelled', closed_at = now()
   where pt.kind = 'scheduled' and pt.status = 'pending' and pt.notify_at > now()
     and (not exists (select 1 from public.photo_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pt.site_id and ps.enabled and private.module_on(st.company_id, 'fotos'))
          or not exists (select 1 from private.photo_duty(pt.site_id)));
  get diagnostics v_cancelled = row_count;

  -- 1. Vencidos.
  for t in
    select pt.*, coalesce(ps.response_minutes, 10) as resp, coalesce(ps.request_minutes, 15) as req,
           pp.name as point_name
    from public.photo_tasks pt
    join public.photo_points pp on pp.id = pt.point_id
    left join public.photo_settings ps on ps.site_id = pt.site_id
    where pt.status = 'pending' and pt.expires_at < now()
    order by pt.expires_at
    for update of pt skip locked
  loop
    v_mins := case when t.kind = 'request' then t.req else t.resp end;
    -- Ingreso o salida registrados mientras corría el plazo: se alarga una vez, sin alerta.
    if not t.entry_paused then
      select max(x) into v_last from (
        select e.entered_at as x from public.access_entries e
         where e.site_id = t.site_id and e.entered_at > t.notify_at
        union all
        select e.exited_at from public.access_entries e
         where e.site_id = t.site_id and e.exited_at > t.notify_at) q;
      if v_last is not null and v_last > t.expires_at - make_interval(mins => v_mins) then
        update public.photo_tasks
           set expires_at = greatest(v_last, now()) + make_interval(mins => v_mins), entry_paused = true
         where id = t.id;
        v_paused := v_paused + 1;
        continue;
      end if;
    end if;
    update public.photo_tasks set status = 'expired', closed_at = now() where id = t.id;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (t.company_id, t.site_id, t.guard_id, 'photo', t.id, 'orange',
            case when t.kind = 'request' then 'Solicitud de foto no atendida' else 'Reporte con foto no enviado' end,
            t.point_name || ' · venció ' ||
              private.hora(t.company_id, t.expires_at) ||
              case when t.postponed_count > 0 then ' · pospuesto ' || t.postponed_count || ' vez/veces' else '' end ||
              coalesce(' · ' || t.note, ''))
    on conflict (source, source_id) do nothing;
    v_expired := v_expired + 1;
  end loop;

  -- 2 y 3. Por sitio activo y de turno.
  for r in
    select ps as s, d.guard_id as duty_guard, d.since as duty_since
    from public.photo_settings ps
    join public.sites st on st.id = ps.site_id and st.active
    cross join lateral private.photo_duty(ps.site_id) d
    where ps.enabled and private.module_on(st.company_id, 'fotos')
      and exists (select 1 from public.photo_points pp where pp.site_id = ps.site_id and pp.active)
  loop
    ps_row := r.s;
    if private.photo_schedule(ps_row.site_id) is not null then
      v_scheduled := v_scheduled + 1;
    end if;

    select max(pt.done_at) into v_last from public.photo_tasks pt
     where pt.site_id = ps_row.site_id and pt.status = 'done';
    v_base := greatest(v_last, ps_row.enabled_at, r.duty_since);
    v_limit := case when private.photo_in_rest(ps_row, now()) then ps_row.rest_gap_minutes
                    else ps_row.max_gap_minutes end;
    -- Margen: plazo de respuesta + una vuelta del cron.
    if v_base is not null and now() - v_base > make_interval(mins => v_limit + ps_row.response_minutes + 5) then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (ps_row.company_id, ps_row.site_id, r.duty_guard, 'photo_gap',
              md5(ps_row.site_id::text || '|' || v_base::text || '|orange')::uuid, 'orange',
              'Sitio sin reporte con foto',
              'Último reporte: ' || coalesce(private.hora(ps_row.company_id, v_last), 'ninguno')
              || ' · máximo ' || v_limit || ' min')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_gap := v_gap + v_n;
    end if;
    if v_base is not null and now() - v_base > make_interval(mins => 2 * v_limit + ps_row.response_minutes + 5) then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (ps_row.company_id, ps_row.site_id, r.duty_guard, 'photo_gap',
              md5(ps_row.site_id::text || '|' || v_base::text || '|red')::uuid, 'red',
              'Sitio sin reporte con foto (el doble del máximo)',
              'Último reporte: ' || coalesce(private.hora(ps_row.company_id, v_last), 'ninguno')
              || ' · máximo ' || v_limit || ' min')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_gap := v_gap + v_n;
    end if;
  end loop;

  return jsonb_build_object('expired', v_expired, 'paused', v_paused, 'cancelled', v_cancelled,
                            'scheduled', v_scheduled, 'gap_alerts', v_gap);
end $function$;

-- private.presence_check: 5 hora(s)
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
  v_steady boolean;
  v_off boolean;
  v_bhm text;
  v_rel uuid;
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
        v_steady := true;
        if k = 'silent' and v_on and not v_off then
          -- Sigue de turno: un latido suelto no cierra el episodio; hace falta reporte regular (3 latidos en 12 min).
          -- Solo cuentan los latidos seguidos desde que terminó el último hueco (#28/M16): los de antes del corte
          -- no prueban que el teléfono volvió a reportar con regularidad. Hueco = más que el tiempo del sitio y nunca
          -- menos de 6 min (el latido normal es cada 5 min; con el ajuste de prueba de 1 min todo sería "hueco").
          v_steady := (with b as (
                         select b.received_at, lag(b.received_at) over (order by b.received_at) as prev
                           from public.guard_beats b
                          where b.guard_id = g.guard_id and b.received_at > now() - interval '2 hours')
                       select count(*) from b
                        where b.received_at > now() - interval '12 minutes'
                          and b.received_at >= coalesce((select max(x.received_at) from b x
                                                          where x.prev is null
                                                             or x.received_at - x.prev >= make_interval(secs => greatest(v_rule.orange_s, 360))),
                                                        '-infinity'::timestamptz)) >= 3;
          if not v_steady then
            v_bhm := private.hora(g.company_id, g.last_beat_at);
            update public.alerts a
               set detail = coalesce(v_sname, 'Sitio') || ': ' || coalesce(g.full_name, 'El guarda')
                            || ' · el teléfono volvió a reportar a las ' || v_bhm
                            || '; se cierra sola si sigue reportando con regularidad.'
             where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title
               and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
               and a.detail is distinct from coalesce(v_sname, 'Sitio') || ': ' || coalesce(g.full_name, 'El guarda')
                            || ' · el teléfono volvió a reportar a las ' || v_bhm
                            || '; se cierra sola si sigue reportando con regularidad.';
          end if;
        end if;
        if v_steady then
          -- La condición terminó (o ya no está de turno): se cierra sola con nota.
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = case when v_off
                   then 'Esta alerta fue apagada para este sitio por el administrador.'
                   when k = 'gps'
                   then 'Resuelta sola: el guarda reactivó la ubicación a las '
                        || private.hora(g.company_id, now())
                        || coalesce(' (la tenía apagada desde las ' || substring(detail from 'desde las ((?:[0-9]{2}/[0-9]{2} )?[0-9]{1,2}:[0-9]{2}(?: [AP]M)?)') || ').', '.')
                   when k = 'silent' and v_on
                   then 'Resuelta sola: el teléfono volvió a reportar con regularidad a las '
                        || private.hora(g.company_id, now()) || '.'
                   else 'La condición terminó o el guarda ya no está de turno.' end
           where source = 'presence' and guard_id = g.guard_id and title = v_rule.title
             and reviewed_at is null and resolved_at is null and case_state <> 'closed';
        end if;
        continue;
      end if;

      v_sec := extract(epoch from (now() - v_start));
      if v_sec < v_rule.orange_s then continue; end if;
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
      -- Lo último que pasó con esta condición en este turno. Una alerta justificada por una PERSONA vale 30 minutos:
      -- dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva (un episodio nuevo,
      -- una sola vez por vencimiento). Cerrada sola por el sistema no cuenta como justificación.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.review_note,
             coalesce(a.closed_at, a.reviewed_at) as closed_when,
             (a.case_state = 'closed' and a.case_outcome = 'justified' and a.closed_by is not null
              and a.closed_role is distinct from 'system') as human_just into v_prev
        from public.alerts a
       where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title and a.created_at >= v_since
       order by a.created_at desc, (a.case_state <> 'closed') desc, coalesce(a.closed_at, a.reviewed_at) desc nulls first limit 1;
      if found then
        if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
          -- Sigue abierta: es esa (un episodio = una sola alerta, aunque lleguen latidos sueltos).
          v_sid := v_prev.source_id;
          if k = 'silent' then v_open := v_prev.id; end if;
        elsif v_prev.human_just then
          if now() < v_prev.closed_when + interval '30 minutes' then
            v_skip := true;
          else
            v_sid := md5(v_sid::text || '|j|' || extract(epoch from v_prev.closed_when)::bigint::text)::uuid;
            v_rel := v_prev.id;
            v_detail := 'La justificación de las ' || private.hora(g.company_id, v_prev.closed_when)
                        || ' venció y la condición sigue. ' || v_detail;
          end if;
        elsif k = 'silent' and coalesce(v_prev.review_note, '') not like 'Resuelta sola:%'
              and (select count(*) from public.guard_beats b
                    where b.guard_id = g.guard_id and b.received_at > v_prev.closed_when) < 3 then
          v_skip := true;  -- un humano ya cerró este caso como falta: latidos sueltos no abren otro
        end if;
      end if;
      if v_skip then
        continue;
      end if;
      if v_open is not null then
        -- Misma alerta abierta: solo se actualiza el texto (no es una alerta nueva, no avisa).
        update public.alerts a set detail = v_detail
         where a.id = v_open and a.detail is distinct from v_detail;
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

-- private.relief_notify_due: 1 hora(s)
CREATE OR REPLACE FUNCTION private.relief_notify_due()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  c record;
  v_name text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, st.company_id
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
    where sp.active
  loop
    select * into c from private.relief_check(p.id);
    if c.guard_id is null then continue; end if;
    select full_name into v_name from public.profiles where id = c.next_guard_id;
    perform private.push_enqueue(c.guard_id, p.company_id, 'relief_late', 'Su relevo no ha llegado',
      'No deje el puesto. ' || coalesce(v_name, 'El relevo') || ' debía llegar a las ' ||
      private.hora(p.company_id, c.ends_at) || '. Su supervisor ya fue avisado.',
      'relief:' || c.shift_id || ':late', jsonb_build_object('site_id', p.site_id, 'post_id', p.id),
      interval '2 hours');
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

-- private.relief_tick: 1 hora(s)
CREATE OR REPLACE FUNCTION private.relief_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  c record;
  l record;
  v_open public.shift_coverages%rowtype;
  v_late interval;
  v_name text;
  v_gname text;
  v_n int;
  v_alerts int := 0;
  v_cov int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
    where sp.active
  loop
    select * into c from private.relief_check(p.id);
    if c.guard_id is not null then
      v_late := now() - c.ends_at;
      select full_name into v_name from public.profiles where id = c.next_guard_id;
      select full_name into v_gname from public.profiles where id = c.guard_id;
      if v_late > interval '15 minutes' then
        insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                            missing_guard_id, missing_shift_id, started_at)
        values (p.company_id, p.site_id, p.id, c.shift_id, c.guard_id, 'stayed',
                c.next_guard_id, c.next_shift_id, c.ends_at)
        on conflict (post_id) where ended_at is null do nothing;
        get diagnostics v_n = row_count;
        v_cov := v_cov + v_n;
        insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                                   severity, title, detail)
        values (p.company_id, p.site_id, p.id, c.guard_id, c.next_guard_id, 'relief',
                md5(c.shift_id::text || '|15')::uuid, 'orange', 'El relevo no llegó',
                p.name || ': ' || coalesce(v_name, 'nadie programado') || ' debía llegar a las ' ||
                private.hora(p.company_id, c.ends_at) || '. ' ||
                coalesce(v_gname, 'El guarda') || ' sigue en el puesto.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
      select * into v_open from public.shift_coverages where post_id = p.id and ended_at is null;
      if v_late > interval '60 minutes' and v_open.decided_by is null then
        insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                                   severity, title, detail)
        values (p.company_id, p.site_id, p.id, c.guard_id, c.next_guard_id, 'relief',
                md5(c.shift_id::text || '|60')::uuid, 'red', 'El relevo no llegó (1 hora sin decisión)',
                p.name || ': decida si sigue el mismo guarda o si el supervisor cubre.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
      continue;
    end if;

    select h.id, h.kind, h.actor_id, h.created_at into l
      from public.post_handovers h
     where h.post_id = p.id and h.kind in ('reception', 'delivery') and h.created_at > now() - interval '15 days'
     order by h.created_at desc, h.id desc limit 1;
    if found and l.kind = 'delivery' and l.created_at < now() - interval '5 minutes'
       and private.post_needs_guard(p.id)
       and not exists (select 1 from public.shift_coverages sc
                       where sc.post_id = p.id and sc.ended_at is null and sc.kind = 'supervisor')
       and not exists (select 1 from private.post_guards(p.id) pg where pg.counts) then
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (p.company_id, p.site_id, p.id, l.actor_id, 'relief', md5(l.id::text || '|empty')::uuid, 'red',
              'Puesto sin guarda',
              p.name || ': se entregó a las ' || private.hora(p.company_id, l.created_at)
              || ' y nadie lo ha recibido.')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_alerts := v_alerts + v_n;
    end if;
  end loop;
  return jsonb_build_object('relief_alerts', v_alerts, 'coverages_opened', v_cov);
end $function$;

-- private.shift_cover_do: 2 hora(s)
CREATE OR REPLACE FUNCTION private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_actor text;
  v_role text := private.alert_actor_role();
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
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if sh.ends_at <= now() then
    raise exception 'Este turno ya terminó.' using errcode = '22023';
  end if;
  if sh.starts_at > now() then
    v_from := sh.starts_at;
  else
    v_from := coalesce(p_from, now());
    if v_from < sh.starts_at or v_from > sh.ends_at then
      raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
    end if;
    if v_from > now() + interval '15 minutes' then
      raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
    end if;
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
  if sh.starts_at > now() then p_eta := null; end if;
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

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', now(), v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, false);

  -- Una cobertura nueva reemplaza a la anterior: su alerta "no ha llegado" ya no aplica.
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
           resolved_note = 'Se asignó a otra persona para cubrir: ' || coalesce(v_who_name, '?')
     where a.shift_id = p_shift and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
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
           then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || ' y debe marcar "Llegué al sitio".'
           else '. Debe marcar "Llegué al sitio" dentro de ' || v_mins || ' min.' end,
    v_site.id, p_shift, v_uid,
    case when v_who is distinct from v_uid then v_who end);
end $function$;

-- private.shift_location_tick: 2 hora(s)
CREATE OR REPLACE FUNCTION private.shift_location_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v record;
  b record;
  v_n int := 0;
  v_at timestamptz;
  v_name text;
  v_sname text;
  v_hm text;
begin
  for v in select * from public.shift_verifications where location_state = 'pending' and created_at > now() - interval '2 days' loop
    v_at := coalesce(v.happened_at, v.created_at);
    select g.full_name, s.name into v_name, v_sname
      from public.profiles g, public.sites s where g.id = v.guard_id and s.id = v.site_id;
    select * into b from public.guard_beats x
     where x.guard_id = v.guard_id and x.site_id = v.site_id and x.happened_at >= v_at and x.inside_site is not null
     order by x.happened_at limit 1;
    if found and b.inside_site then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'confirmed', within_perimeter = true where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Confirmado solo: la primera ubicación del guarda (' || v_hm || ') está dentro del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      v_n := v_n + 1;
    elsif found then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'outside' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: su primera ubicación (' || v_hm || ') está fuera del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
      values (v.company_id, v.site_id, v.guard_id, 'verification', md5(v.id::text || '|fuera')::uuid, 'red',
              'Inicio de turno fuera del perímetro',
              coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS; su primera ubicación (' || v_hm
              || ') quedó a ' || coalesce(round(b.distance_m)::text, '?') || ' m, fuera del perímetro.', v.photo_path)
      on conflict (source, source_id) do nothing;
      v_n := v_n + 1;
    elsif now() - v_at >= interval '10 minutes' then
      update public.shift_verifications set location_state = 'timeout' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: pasaron 10 minutos sin ninguna ubicación del guarda.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
      values (v.company_id, v.site_id, v.guard_id, 'verification', md5(v.id::text || '|sinubicacion')::uuid, 'red',
              'Inicio de turno sin ubicación (10 min)',
              coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS, y en 10 minutos '
              || 'no mandó ninguna ubicación. No se sabe si está en el puesto.', v.photo_path)
      on conflict (source, source_id) do nothing;
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $function$;

-- private.start_tick: 2 hora(s)
CREATE OR REPLACE FUNCTION private.start_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh record;
  v_n int;
  v_alerts int := 0;
  v_late int;
  v_try int;
begin
  for sh in
    select x.id, x.company_id, x.site_id, x.guard_id, x.starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     where not x.cancelled
       and x.starts_at + make_interval(mins => x.grace_minutes) <= now()
       and x.ends_at > now()
       and x.starts_at > now() - interval '24 hours'
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
     order by x.company_id, x.id
  loop
    -- Cada turno va en su propio bloque: si lo matan por bloqueo se reintenta y no se pierde el aviso ni los demás.
    for v_try in 1..3 loop
      begin
        v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
        insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
        values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
                'El guarda no ha iniciado su turno',
                sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                private.hora(sh.company_id, sh.starts_at) || ' y no ha iniciado turno.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
        if v_late >= 30 then
          insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
          values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
                  'El puesto sigue sin guarda (30 min)',
                  sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                  private.hora(sh.company_id, sh.starts_at) ||
                  '. Confirme si viene o mande a alguien.')
          on conflict (source, source_id) do nothing;
          get diagnostics v_n = row_count;
          v_alerts := v_alerts + v_n;
        end if;
        exit;
      exception when deadlock_detected or lock_not_available then
        if v_try = 3 then
          raise warning 'start_tick: el turno % no pudo crear su aviso tras 3 intentos', sh.id;
        else
          perform pg_sleep(0.3 * v_try);
        end if;
      end;
    end loop;
  end loop;
  return jsonb_build_object('late_start_alerts', v_alerts);
end $function$;

-- private.supervisor_idle_tick: 1 hora(s)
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
      -- El motivo: el aviso más viejo de sus sitios que nadie atendió.
      select a.id, a.case_no, a.title, a.site_id, s.name as site_name into ua
        from public.alerts a
        left join public.sites s on s.id = a.site_id
       where a.company_id = r.company_id and a.case_state in ('open', 'escalated')
         and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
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
                       then ' No atendió la alerta #' || coalesce(ua.case_no::text, '?') || ' ' || ua.title ||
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

-- public.alert_arrive: 2 hora(s)
CREATE OR REPLACE FUNCTION public.alert_arrive(p_alert_id uuid, p_lat double precision, p_lng double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

-- public.alert_respond: 2 hora(s)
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

-- public.attend_panic: 1 hora(s)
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
  v_hm := private.hora(e.company_id, v_eta);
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
end $function$;

-- public.close_shift_absence: 1 hora(s)
CREATE OR REPLACE FUNCTION public.close_shift_absence(p_shift uuid, p_outcome text, p_note text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_gname text;
  v_n int := 0;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  -- Si el aviso nunca se creó (turno muy viejo), se crea para que la falta quede en el expediente.
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
          'El guarda no ha iniciado su turno',
          v_site.name || ': ' || coalesce(v_gname, 'El guarda') || ' debía entrar a las ' ||
          private.hora(sh.company_id, sh.starts_at) || ' y no inició turno.')
  on conflict (source, source_id) do nothing;
  for r in
    select a.id from public.alerts a
     where a.source = 'late_start' and a.source_id in (md5(sh.id::text || '|late')::uuid, md5(sh.id::text || '|30')::uuid)
       and a.case_state <> 'closed'
  loop
    perform public.case_close(r.id, p_outcome, case when p_outcome = 'fault' then 'late' end, p_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

-- public.entry_resident_reply: 1 hora(s)
CREATE OR REPLACE FUNCTION public.entry_resident_reply(p_entry uuid, p_reply text, p_until timestamp with time zone DEFAULT NULL::timestamp with time zone, p_overnight boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e public.access_entries%rowtype;
  g uuid;
begin
  perform private.module_require('condominos');
  select * into e from public.access_entries where id = p_entry;
  if not found or e.unit_id is null or not private.is_unit_member(e.unit_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if e.status <> 'inside' then return; end if;
  if p_reply = 'stays' then
    if not coalesce(p_overnight, false) and (p_until is null or p_until <= now() or p_until > now() + interval '24 hours') then
      raise exception 'Indique hasta qué hora se queda (máximo 24 horas).' using errcode = '22023';
    end if;
    update public.access_entries set
      exit_due_at = case when p_overnight then null else p_until end,
      stay_overnight = coalesce(p_overnight, false), stay_by = (select auth.uid()),
      overstay_alert_at = null
    where id = p_entry;
    update public.alerts set reviewed_at = now(), review_outcome = 'justified',
           review_note = case when p_overnight then 'La casa autorizó que se quede la noche' else 'La casa autorizó más tiempo' end
     where source in ('overstay', 'curfew') and source_id = p_entry and reviewed_at is null;
    insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), e.company_id, e.site_id, (select auth.uid()), 'novedad',
            coalesce(e.person_name, 'Trabajador') || ' (' || coalesce(e.destination, '') || '): '
            || case when p_overnight then 'la casa autorizó que se quede la noche'
                    else 'la casa autorizó que se quede hasta las ' || private.hora(e.company_id, p_until) end,
            now());
  elsif p_reply = 'left' then
    select guard_id into g from private.photo_duty(e.site_id);
    perform private.push_enqueue(g, e.company_id, 'notice', 'Marque la salida: ' || coalesce(e.person_name, 'visita'),
      coalesce(e.destination, '') || ' dice que ya salió.', 'left:' || p_entry, jsonb_build_object('entry_id', p_entry));
  else
    raise exception 'Respuesta inválida.' using errcode = '22023';
  end if;
end $function$;

-- public.guard_phone_claim: 2 hora(s)
CREATE OR REPLACE FUNCTION public.guard_phone_claim(p_phone_key uuid, p_fresh boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_sid uuid := nullif((select auth.jwt()) ->> 'session_id', '')::uuid;
  d jsonb;
  v_state text;
  v_site uuid;
  v_name text;
  v_sname text;
  v_co uuid;
  rec private.guard_duty_phone%rowtype;
  v_was boolean;
begin
  if v_uid is null or private.user_role() is distinct from 'guard' or p_phone_key is null then
    return jsonb_build_object('state', 'ok');
  end if;
  d := private.guard_duty_now(v_uid);
  if d is null or coalesce((d ->> 'stale')::boolean, false) then
    delete from private.guard_duty_phone where guard_id = v_uid;
    if v_sid is not null then
      delete from auth.sessions where user_id = v_uid and id <> v_sid;  -- borra también sus refresh_tokens (cascada)
    end if;
    return jsonb_build_object('state', 'ok');
  end if;
  -- ¿Este teléfono ya era el del turno? Solo entonces "volver sin datos" es una pérdida posible (no la primera vez).
  v_was := exists (select 1 from private.guard_duty_phone x where x.guard_id = v_uid and x.phone_key = p_phone_key
                                                              and x.duty_since = (d ->> 'since')::timestamptz);
  v_state := private.duty_phone_check(v_uid, p_phone_key, null);
  select * into rec from private.guard_duty_phone where guard_id = v_uid;
  if v_state = 'ok' and v_was and coalesce(p_fresh, false) then
    v_site := (d ->> 'site_id')::uuid;
    select p.full_name, p.company_id into v_name, v_co from public.profiles p where p.id = v_uid;
    select s.name into v_sname from public.sites s where s.id = v_site;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (v_co, v_site, v_uid, 'other',
            md5('telefono_reinicio|' || v_uid::text || '|' || extract(epoch from rec.duty_since)::bigint::text || '|'
                || to_char(now(), 'YYYYMMDDHH24MI'))::uuid,
            'yellow', 'Teléfono del guarda se reinició',
            coalesce(v_sname, 'Sitio') || ': el teléfono de ' || coalesce(v_name, 'el guarda')
            || ' volvió sin sus datos (borrados o app reinstalada) a las '
            || private.hora(v_co, now())
            || '. El turno sigue desde las ' || private.hora(v_co, rec.duty_since)
            || ', pero pudo perder registros que no se habían enviado. Confirme con el guarda.')
    on conflict (source, source_id) do nothing;
  end if;
  return jsonb_build_object('state', v_state, 'since', rec.duty_since);
end $function$;

-- public.panic_arrive: 1 hora(s)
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

-- public.patrol_missed_seen: 1 hora(s)
CREATE OR REPLACE FUNCTION public.patrol_missed_seen(p_round uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_n int;
begin
  update public.patrol_rounds set alarm_seen_at = now()
   where id = p_round and status = 'missed' and guard_id = (select auth.uid()) and alarm_seen_at is null;
  get diagnostics v_n = row_count;
  if v_n = 0 then return false; end if;
  update public.alerts
     set detail = coalesce(detail || ' · ', '') || 'el guarda vio el aviso ' ||
                  private.hora(alerts.company_id, now())
   where id = coalesce((select alert_id from public.patrol_rounds where id = p_round),
                       (select a0.id from public.alerts a0 where a0.source = 'round' and a0.source_id = p_round))
     and case_state <> 'closed' and resolved_at is null;
  return true;
end $function$;

-- public.report_rejected_op: 1 hora(s)
CREATE OR REPLACE FUNCTION public.report_rejected_op(p_id uuid, p_site_id uuid, p_kind text, p_label text, p_error text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_alert uuid;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
  if v_alert is not null then
    return v_alert;
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.active and gs.guard_id = v_uid and gs.active and (p_site_id is null or s.id = p_site_id)
   order by (s.id = p_site_id) desc nulls last
   limit 1;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, v_site.id, v_uid, 'other', p_id, 'orange',
          left(case when coalesce(p_error, '') like '%teléfono no registrado%' then 'Teléfono no registrado: ' else 'No se guardó: ' end
               || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro'))
               || ' de ' || coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'un guarda'), 120),
          left('El teléfono del guarda lo envió pero no quedó guardado. Motivo: ' || coalesce(nullif(btrim(p_error), ''), 'sin motivo')
               || coalesce('. Hora del teléfono: ' || private.hora(v_site.company_id, p_happened_at), '')
               || '. Llame al guarda para confirmar qué pasó.', 500))
  on conflict (source, source_id) do nothing
  returning id into v_alert;
  return v_alert;
end $function$;

-- public.shift_cover_arrive: 1 hora(s)
CREATE OR REPLACE FUNCTION public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  cov public.shift_events%rowtype;
  v_name text;
  v_role text := private.alert_actor_role();
  v_dist real;
  v_radius int;
  v_id uuid;
  v_hm text;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select e.* into cov from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
  if cov.id is null or cov.covered_by is distinct from v_uid or exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id) then
    raise exception 'Usted no está cubriendo este turno.' using errcode = '42501';
  end if;
  if exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(v_site.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, v_site.lat, v_site.lng);

  if v_dist is null then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada sin GPS: no se aceptó.', null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false,
      'message', 'No se pudo leer su ubicación. Active el GPS, salga a un lugar abierto e intente de nuevo.');
  end if;
  if v_dist > v_radius then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'distance_m', round(v_dist), 'radius_m', v_radius,
      'message', 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.');
  end if;

  v_id := private.shift_apply(p_shift, 'cover_arrived', 'app', now(), v_uid,
    'Llegó al sitio, a ' || round(v_dist) || ' m del punto.', null, cov.id, null, null, v_name, v_role, null, cov.id);
  if v_id is null then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  v_hm := private.hora(v_site.company_id, now());

  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
           resolved_note = coalesce(v_name, 'Quien cubría') || ' llegó al sitio a las ' || v_hm
     where a.shift_id = p_shift and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved',
            'Caso resuelto · ' || coalesce(v_name, 'Quien cubría') || ' llegó al sitio a las ' || v_hm);
  end loop;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_cover_arrived', v_uid,
          v_site.name || ' · llegó a cubrir a las ' || v_hm || ' a ' || round(v_dist) || ' m');
  perform private.cover_notify(v_id, v_site.company_id, 'arrive',
    '✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name,
    'Llegó al sitio a las ' || v_hm || ' (a ' || round(v_dist) || ' m del punto). El puesto está cubierto.',
    v_site.id, p_shift, v_uid);
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $function$;
