-- "Sin señales del guarda" (Isaac, 2026-12-15): por defecto a los 6 minutos (antes 10) y se puede bajar hasta 1 minuto
-- por sitio (para pruebas del administrador / súper admin). El rojo sigue llegando al menos 5 min después del naranja
-- (mínimo 6 min). Sitios que ya tenían su propio tiempo lo conservan; los demás pasan a 6 min solos.
-- El despertar del teléfono ya no es fijo a los 8 min: va al 80 % del tiempo del sitio y nunca después de la alerta
-- (con menos de 4 min no hay despertar). La alerta sigue siendo UNA por episodio y se cierra sola con 3 latidos en 12 min.
-- "GPS" y "fuera del puesto" dejan de valer al mismo tiempo que empieza "sin señales" (no salen dos alertas por una causa).
-- No toca pánico ni la escalera de alarmas.
create or replace function private.presence_limits(p_kind text)
returns table (title text, def_orange int, def_red int, min_orange int, max_orange int, min_red int, max_red int)
language sql immutable set search_path = ''
as $$
  select v.t, v.d_o, v.d_r, v.mn_o, v.mx_o, v.mn_r, v.mx_r from (values
    ('gps',     'Guarda sin ubicación',      30,  600,   30, 3600,  600, 7200),
    ('outside', 'Guarda fuera del puesto',  600, 1200,   60, 3600,  360, 7200),
    ('silent',  'Sin señales del guarda',   360, 1800,   60, 3600,  360, 7200)
  ) v(k, t, d_o, d_r, mn_o, mx_o, mn_r, mx_r) where v.k = p_kind
$$;
revoke all on function private.presence_limits(text) from public, anon, authenticated;

create or replace function private.presence_check(p_guard uuid)
returns int
language plpgsql volatile security definer set search_path = ''
as $$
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
          v_steady := (select count(*) from public.guard_beats b
                        where b.guard_id = g.guard_id and b.received_at > now() - interval '12 minutes') >= 3;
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
end $$;
revoke all on function private.presence_check(uuid) from public, anon, authenticated;
