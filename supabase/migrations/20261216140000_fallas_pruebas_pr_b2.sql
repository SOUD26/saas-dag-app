-- PR B2: fallas restantes de las pruebas del 2026-12-15 (registro: planes/estado-fallas-2026-12-16.md).
-- Solo reemplaza funciones (mismas firmas); no cambia tablas ni datos.

-- 1) #20/M24: "atendido · 1 min después" cuando fueron 7 segundos: menos de un minuto se dice en segundos.
create or replace function private.elapsed_text(p interval) returns text
language sql immutable set search_path = '' as $$
  select case
    when extract(epoch from p) < 60 then greatest(0, round(extract(epoch from p)))::int || ' s'
    when extract(epoch from p) < 3600 then round(extract(epoch from p) / 60)::int || ' min'
    else floor(extract(epoch from p) / 3600)::int || ' h ' || (round(extract(epoch from p) / 60)::int % 60) || ' min' end
$$;
revoke all on function private.elapsed_text(interval) from public, anon, authenticated;
CREATE OR REPLACE FUNCTION private.panic_log()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.site_id is null then return new; end if;
  begin
  if tg_op = 'INSERT' then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
    values (gen_random_uuid(), new.company_id, new.site_id, new.post_id, new.sender_id, 'panico',
            'Botón de pánico activado por ' || coalesce(new.sender_name, 'sin nombre')
              || case when new.offline then ' (enviado sin señal)' else '' end,
            coalesce(new.happened_at, new.created_at), coalesce(new.offline, false));
  elsif new.attended_at is not null and old.attended_at is null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), new.company_id, new.site_id, new.post_id, new.attended_by, 'panico',
            'Pánico atendido por ' || coalesce(new.attended_name, 'sin nombre')
              || ' · ' || private.elapsed_text(new.attended_at - coalesce(new.happened_at, new.created_at)) || ' después',
            new.attended_at);
  end if;
  exception when others then
    -- La bitácora nunca puede impedir que salga un pánico.
    raise warning 'panic_log: %', sqlerrm;
  end;
  return new;
end $function$;

-- 2) #38: quien cierra un caso al revisarlo (p. ej. supervisor que ve la foto pedida) sale con SU rol, no "Administración".
CREATE OR REPLACE FUNCTION private.alert_case_sync()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_close boolean := false;
begin
  if tg_op = 'INSERT' then
    if new.guard_id is not null and new.suggested_fault is null then
      new.suggested_fault := case
        when new.source = 'late_start' and new.severity = 'orange' then 'late'
        when new.source in ('photo', 'photo_gap') then 'photo_missing'
        when new.source = 'round' and new.title = 'Ronda escaneada fuera del sitio' then 'off_site'
        when new.source = 'round' and new.title = 'Escaneo de ronda sin ubicación' then null
        when new.source = 'round' then 'round_missed'
        else null end;
    end if;
    new.review_pending := new.suggested_fault is not null and new.reviewed_at is null and new.resolved_at is null;
    v_close := new.reviewed_at is not null and new.case_state <> 'closed';
  else
    if new.case_state <> 'closed' then
      -- Cierre por otro camino (la condición se corrigió, el relevo se decidió, etc.).
      if new.reviewed_at is not null and old.reviewed_at is null then
        v_close := true;
      elsif new.resolved_at is not null and old.resolved_at is null and new.resolved_by is null then
        -- "No ha iniciado su turno": el guarda llegó. La alerta ya no está activa, pero la llegada tarde
        -- queda "por revisar" hasta que el supervisor la confirme o la justifique.
        v_close := not (new.source = 'late_start' and new.review_pending);
      end if;
    end if;
  end if;
  if v_close then
    new.case_state := 'closed';
    new.case_outcome := 'justified';
    new.fault_type := null;
    new.case_note := left(coalesce(new.review_note, new.resolved_note, 'Cerrada automáticamente'), 300);
    new.closed_at := coalesce(new.reviewed_at, new.resolved_at, now());
    new.closed_by := new.reviewed_by;
    new.closed_name := case when new.reviewed_by is null then 'Sistema'
                            else (select p.full_name from public.profiles p where p.id = new.reviewed_by) end;
    new.closed_role := case when new.reviewed_by is null then 'system'
                            else coalesce((select case p.role::text when 'supervisor' then 'supervisor'
                                                                   when 'monitoreo' then 'monitor'
                                                                   when 'guard' then 'guard' else 'admin' end
                                             from public.profiles p where p.id = new.reviewed_by), 'admin') end;
    new.review_pending := false;
    new.resolved_at := coalesce(new.resolved_at, new.closed_at);
    if new.resolved_name is null then new.resolved_name := coalesce(new.closed_name, 'Sistema'); end if;
    new.reviewed_at := coalesce(new.reviewed_at, new.closed_at);
    new.review_outcome := coalesce(new.review_outcome, 'justified');
  end if;
  return new;
end $function$;

-- 3) #26/M18: el aviso ya no repite el sitio ("Casa · Casa: ...").
CREATE OR REPLACE FUNCTION private.alert_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.title <> 'Puesto sin guarda') then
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
        jsonb_build_object('site_id', new.site_id, 'alert_id', new.id),
        interval '6 hours');
    end if;
  end loop;
  exception when others then
    raise warning 'alert_notify: %', sqlerrm;
  end;
  return new;
end $function$;

-- 4) #28/M16: "Sin señales" solo se cierra sola con 3 latidos seguidos después del último hueco.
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
            v_bhm := to_char(g.last_beat_at at time zone private.photo_tz(), 'HH24:MI');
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
                        || to_char(now() at time zone private.photo_tz(), 'HH24:MI')
                        || coalesce(' (la tenía apagada desde las ' || substring(detail from 'desde las ([0-9]{2}:[0-9]{2})') || ').', '.')
                   when k = 'silent' and v_on
                   then 'Resuelta sola: el teléfono volvió a reportar con regularidad a las '
                        || to_char(now() at time zone private.photo_tz(), 'HH24:MI') || '.'
                   else 'La condición terminó o el guarda ya no está de turno.' end
           where source = 'presence' and guard_id = g.guard_id and title = v_rule.title
             and reviewed_at is null and resolved_at is null and case_state <> 'closed';
        end if;
        continue;
      end if;

      v_sec := extract(epoch from (now() - v_start));
      if v_sec < v_rule.orange_s then continue; end if;
      v_sev := case when v_sec >= v_rule.red_s then 'red' else 'orange' end;
      v_hm := to_char(v_start at time zone private.photo_tz(), 'HH24:MI');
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
            v_detail := 'La justificación de las ' || to_char(v_prev.closed_when at time zone private.photo_tz(), 'HH24:MI')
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

-- 5) #10/M23: "Casos anteriores" del guarda con número de caso y fecha.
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
      'resolved_at', case when al.case_state = 'closed' or al.review_pending is false then al.resolved_at end,
      'resolved_name', al.resolved_name,
      'resolved_note', al.resolved_note,
      'case_state', al.case_state,
      'case_outcome', case when al.case_state = 'closed' then al.case_outcome end,
      'fault_type', case when al.case_state = 'closed' then al.fault_type end,
      'last_at', (select max(m.created_at) from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system'),
      'unread', exists (select 1 from public.alert_messages m
                         where m.alert_id = al.id and m.author_role not in ('guard', 'system')
                           and m.created_at > coalesce(al.guard_read_at, '-infinity'::timestamptz)),
      'messages', (select jsonb_agg(jsonb_build_object('role', m.author_role, 'name', m.author_name,
                                                       'kind', m.kind, 'body', m.body, 'at', m.created_at)
                                    order by m.created_at)
                     from public.alert_messages m
                    where m.alert_id = al.id and m.author_role <> 'system')
    ) as t
    from public.alerts al
    where al.guard_id = (select auth.uid())
      and al.created_at > now() - interval '7 days'
      and (al.resolved_at is null or al.resolved_at > now() - interval '7 days')
      and exists (select 1 from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system')
    order by al.created_at desc
    limit 20
  ) x
$function$;

-- 6) #15 bis: el aviso de registro rechazado dice en palabras de persona qué pasó y qué hacer.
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
          left('No se guardó: ' || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro'))
               || ' de ' || coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'un guarda'), 120),
          left('El teléfono del guarda lo envió pero no quedó guardado. Motivo: ' || coalesce(nullif(btrim(p_error), ''), 'sin motivo')
               || coalesce('. Hora del teléfono: ' || to_char(p_happened_at at time zone 'America/Guatemala', 'HH24:MI'), '')
               || '. Llame al guarda para confirmar qué pasó.', 500))
  on conflict (source, source_id) do nothing
  returning id into v_alert;
  return v_alert;
end $function$;
