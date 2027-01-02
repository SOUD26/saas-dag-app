-- Una alerta de presencia cerrada no puede tapar la condición para siempre (hallazgo del revisor del PR 193, 2026-12-22).
--
-- Falla: tras cerrar "Sin señales" como FALTA, si el teléfono mandaba menos de 3 latidos y se volvía a apagar (o seguía
-- apagado), presence_check no abría otra en todo el turno: guarda mudo y nadie se enteraba.
-- Causa común: qué pasa después de cerrar estaba resuelto solo para "justificada" (vence a los 30 min). Lo cerrado como
-- falta no tenía plazo; y lo que cerraba el sistema con el mismo inicio chocaba con source_id y tampoco nacía.
-- Además, esa nota ("La justificación de las ... venció") se borraba al minuto, al ponerse al día el texto de la abierta.
-- Corrección: una sola regla para toda alerta cerrada, en presence_check, y un solo dueño del plazo.

create or replace function private.closed_alert_minutes() returns int language sql immutable set search_path to '' as $$ select 30 $$;
revoke all on function private.closed_alert_minutes() from public, anon, authenticated;

-- ¿La causa ya había terminado en esta alerta? Vale también después de cerrada (alert_cause_over es solo para la escalera).
create or replace function private.alert_cause_ended(p_alert uuid) returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.alerts a where a.id = p_alert and a.cause_ended_at is not null)
$$;
revoke all on function private.alert_cause_ended(uuid) from public, anon, authenticated;

-- Por qué volvió a salir una alerta que una persona ya había cerrado. Única dueña del texto.
create or replace function private.closed_alert_note(p_alert uuid) returns text language sql stable security definer set search_path to '' as $$
  select case when a.case_outcome = 'fault' then 'Se cerró como falta a las ' || private.hora(a.company_id, a.closed_at) || ' y la condición sigue. '
              else 'La justificación de las ' || private.hora(a.company_id, a.closed_at) || ' venció y la condición sigue. ' end
    from public.alerts a where a.id = p_alert
$$;
revoke all on function private.closed_alert_note(uuid) from public, anon, authenticated;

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
            coalesce(new.closed_at, now()) + make_interval(mins => private.closed_alert_minutes()))
    on conflict (alert_id) do nothing;
    select count(*) into v_n from public.presence_justifications
     where guard_id is not distinct from new.guard_id and kind = new.title and turn_since = v_since;
    if v_n > 3 then
      select full_name into v_gname from public.profiles where id = new.guard_id;
      select name into v_sname from public.sites where id = new.site_id;
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, related_guard_id)
      values (new.company_id, null, 'other',
              md5('just3|' || coalesce(new.guard_id::text, '') || '|' || new.title || '|' || extract(epoch from v_since)::bigint::text)::uuid,
              'orange', 'Justificaciones repetidas',
              coalesce(v_sname || ': ', '') || '«' || new.title || '» de ' || coalesce(v_gname, 'un guarda') || ' se ha justificado '
              || v_n || ' veces en este turno. Revísalas en Justificaciones: confírmalas o corrígelas.',
              new.guard_id)
      on conflict (source, source_id) do nothing;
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
      --  * la cerró una PERSONA (justificada o falta) mientras SEGUÍA pasando: vale private.closed_alert_minutes().
      --    Dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva, ligada, una vez por
      --    vencimiento. Los latidos sueltos no cuentan como volver; con una falta, reportar con regularidad sí.
      --  * la cerró una persona cuando la causa YA había terminado: fue sobre algo pasado. No tapa nada: lo que pase
      --    ahora es otra alerta y sale a su tiempo normal.
      --  * la cerró el sistema: no es una decisión de nadie; si la condición sigue o vuelve, sale otra.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.case_outcome, a.related_alert_id,
             coalesce(a.closed_at, a.reviewed_at, a.resolved_at) as closed_when,
             (a.case_state = 'closed' and a.closed_by is not null and a.closed_role is distinct from 'system') as by_person into v_prev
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
            if now() < v_prev.closed_when + make_interval(mins => private.closed_alert_minutes()) then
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
