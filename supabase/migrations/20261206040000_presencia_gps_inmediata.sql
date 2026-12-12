-- GPS apagado: la alerta salta de inmediato (Isaac, 2026-12-06).
-- Antes: naranja a los 5 min y roja a los 10, y solo cuando llegaba el siguiente latido (cada 5 min).
-- Ahora: (1) el teléfono manda un latido en cuanto el GPS o el permiso cambian y otro de confirmación ~35 s después si
-- sigue apagado; (2) el servidor revisa al guarda en cada latido (no espera el reloj de 57 s); (3) la regla de GPS pasa a
-- segundos: naranja a los 30 s (tolerancia técnica contra un GPS que parpadea), roja a los 10 min.
-- "Fuera del puesto" y "sin señales" conservan sus tiempos (10/20 y 15/30 min). La alerta la ven todos a la vez;
-- la alarma sonora y su escalera por tiempo son la entrega E4 (no existe aún).

drop function if exists private.presence_rule(text);
create function private.presence_rule(p_kind text)
returns table (title text, orange_s int, red_s int)
language sql immutable set search_path = ''
as $$
  select v.title, v.o, v.r from (values
    ('gps',     'Guarda sin ubicación',       30,  600),
    ('outside', 'Guarda fuera del puesto',   600, 1200),
    ('silent',  'Sin señales del guarda',    900, 1800)
  ) v(k, title, o, r) where k = p_kind
$$;
revoke all on function private.presence_rule(text) from public, anon, authenticated;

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
    v_live := v_on and g.last_beat_at >= v_since and g.last_beat_at >= now() - interval '15 minutes';

    select s.name into v_sname from public.sites s where s.id = g.site_id;
    foreach k in array array['gps', 'outside', 'silent'] loop
      select * into v_rule from private.presence_rule(k);
      v_start := case k
        when 'gps' then case when v_live and g.no_gps_since is not null then greatest(g.no_gps_since, v_since) end
        when 'outside' then case when v_live and g.outside_since is not null then greatest(g.outside_since, v_since) end
        else case when v_on and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_rule.orange_s)
                  then greatest(g.last_beat_at, v_since) end end;

      if v_start is null then
        -- La condición terminó (o ya no está de turno): se cierra sola con nota.
        update public.alerts
           set reviewed_at = now(), review_outcome = 'justified',
               review_note = case when k = 'gps'
                 then 'Resuelta sola: el guarda reactivó la ubicación a las '
                      || to_char(now() at time zone private.photo_tz(), 'HH24:MI')
                      || coalesce(' (la tenía apagada desde las ' || substring(detail from 'desde las ([0-9]{2}:[0-9]{2})') || ').', '.')
                 else 'La condición terminó o el guarda ya no está de turno.' end
         where source = 'presence' and guard_id = g.guard_id and title = v_rule.title
           and reviewed_at is null and resolved_at is null and case_state <> 'closed';
        continue;
      end if;

      v_sec := extract(epoch from (now() - v_start));
      if v_sec < v_rule.orange_s then continue; end if;
      v_sev := case when v_sec >= v_rule.red_s then 'red' else 'orange' end;
      v_hm := to_char(v_start at time zone private.photo_tz(), 'HH24:MI');
      v_detail := coalesce(v_sname, 'Sitio') || ': ' || coalesce(g.full_name, 'El guarda') || case k
        when 'gps' then ' tiene el GPS apagado o quitó el permiso de ubicación desde las ' || v_hm || '.'
        when 'outside' then ' está fuera del perímetro del sitio desde las ' || v_hm || ' (a ' || coalesce(round(g.distance_m)::text, '?') || ' m).'
        else ' no manda señales desde las ' || v_hm || ' (teléfono apagado, sin batería o sin señal).' end;

      v_id := null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (g.company_id, g.site_id, g.guard_id, 'presence',
              md5('presence|' || k || '|' || g.guard_id::text || '|' || extract(epoch from v_start)::bigint::text)::uuid,
              v_sev, v_rule.title, v_detail)
      on conflict (source, source_id) do nothing
      returning id into v_id;
      if v_id is not null then
        v_n := v_n + 1;
      elsif v_sev = 'red' then
        -- Misma alerta: sube de naranja a roja (una sola vez) y avisa de nuevo a quien la ve.
        update public.alerts a set severity = 'red', detail = v_detail
         where a.source = 'presence'
           and a.source_id = md5('presence|' || k || '|' || g.guard_id::text || '|' || extract(epoch from v_start)::bigint::text)::uuid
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

-- El reloj de cada minuto solo recorre a todos (cubre "sin señales", que no trae latido que lo dispare).
create or replace function private.presence_tick()
returns int
language plpgsql volatile security definer set search_path = ''
as $$
declare
  g uuid;
  v_n int := 0;
begin
  for g in select gp.guard_id from public.guard_presence gp where gp.last_beat_at > now() - interval '12 hours' loop
    begin
      v_n := v_n + private.presence_check(g);
    exception when others then
      raise warning 'presence_check %: %', g, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;
revoke all on function private.presence_tick() from public, anon, authenticated;

-- Cada latido guardado dispara la revisión de ese guarda al instante.
create or replace function private.presence_on_beat()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  begin
    perform private.presence_check(new.guard_id);
  exception when others then
    raise warning 'presence_on_beat: %', sqlerrm;   -- nunca deshace el latido
  end;
  return new;
end $$;
revoke all on function private.presence_on_beat() from public, anon, authenticated;
drop trigger if exists trg_presence_on_beat on public.guard_presence;
create trigger trg_presence_on_beat
  after insert or update on public.guard_presence
  for each row execute function private.presence_on_beat();
