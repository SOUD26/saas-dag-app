-- Despertar al guarda antes de alertar (Isaac, 2026-12-12).
-- Con la app deslizada de recientes (Redmi) el latido de 5 min deja de llegar y un latido suelto, justo después de que
-- salta la alerta, la cerraba sola y abría otra 10 min después: una notificación nueva cada ~11 min toda la noche.
--   1. A los 8 min sin latido de un guarda de turno, el servidor encola un aviso de datos kind='wake' (mismo carril
--      de push_outbox + send-push + boleto de un solo uso). El teléfono lo recibe sin mostrar nada y manda un latido ya.
--   2. Si no responde, a los 10 min sigue saltando UNA alerta naranja "Sin señales del guarda" por episodio. Un latido
--      suelto YA NO la cierra (cerrarla creaba un caso cerrado y abría otro 10 min después): la alerta sigue abierta, con el
--      texto "volvió a reportar", y se cierra sola solo cuando el teléfono reporta con regularidad (3 latidos en 12 min).
--      Si vuelve a callar antes, es el mismo episodio: ni alerta nueva ni notificación (la roja a los 30 min sí avisa).
--      Si un humano cerró el caso, los latidos sueltos tampoco abren otro: hace falta reporte regular.
--   3. El texto ya no lleva el enlace de Maps crudo: la pantalla de la alerta tiene el botón "Ver ubicación".
-- ORDEN: esta migración primero y DESPUÉS se publica send-push (entiende kind 'wake'). Al revés no pasa nada grave.

-- Revisa a UN guarda: abre, sube a roja o cierra sus alertas de presencia.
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
  v_bhm text;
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
    v_live := v_on and g.last_beat_at >= v_since and g.last_beat_at >= now() - interval '10 minutes';

    select s.name into v_sname from public.sites s where s.id = g.site_id;

    -- Despertar: a los 8 min sin latido el servidor manda un aviso de datos (alta prioridad, sin ruido) que obliga al
    -- teléfono a mandar un latido ya. Uno por silencio (la clave lleva la hora del último latido). Si responde, nunca
    -- hay alerta; si no, la alerta naranja salta a los 10 min como siempre.
    if v_on and now() - greatest(g.last_beat_at, v_since) >= interval '8 minutes' then
      begin
        perform private.push_enqueue(g.guard_id, g.company_id, 'wake', 'Despertar', '',
          'wake:' || g.guard_id::text || ':' || extract(epoch from greatest(g.last_beat_at, v_since))::bigint::text,
          jsonb_build_object('site_id', g.site_id), interval '5 minutes');
      exception when others then
        raise warning 'presence_check wake: %', sqlerrm;
      end;
    end if;
    foreach k in array array['gps', 'outside', 'silent'] loop
      select * into v_rule from private.presence_rule(k);
      v_start := case k
        when 'gps' then case when v_live and g.no_gps_since is not null then greatest(g.no_gps_since, v_since) end
        when 'outside' then case when v_live and g.outside_since is not null then greatest(g.outside_since, v_since) end
        else case when v_on and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_rule.orange_s)
                  then greatest(g.last_beat_at, v_since) end end;

      if v_start is null then
        v_steady := true;
        if k = 'silent' and v_on then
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
                 review_note = case when k = 'gps'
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
      if k = 'silent' then
        -- Un episodio = una sola alerta de este turno. Si sigue abierta, es esa (aunque lleguen latidos sueltos).
        select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.review_note,
               coalesce(a.closed_at, a.reviewed_at) as closed_when into v_prev
          from public.alerts a
         where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title and a.created_at >= v_since
         order by a.created_at desc limit 1;
        if found then
          if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
            v_sid := v_prev.source_id;
            v_open := v_prev.id;
          elsif coalesce(v_prev.review_note, '') not like 'Resuelta sola:%'
                and (select count(*) from public.guard_beats b
                      where b.guard_id = g.guard_id and b.received_at > v_prev.closed_when) < 3 then
            v_skip := true;  -- un humano ya cerró este caso: latidos sueltos no abren otro
          end if;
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
        insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
        values (g.company_id, g.site_id, g.guard_id, 'presence', v_sid, v_sev, v_rule.title, v_detail)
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
