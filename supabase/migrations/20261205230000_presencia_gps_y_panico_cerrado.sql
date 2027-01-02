-- Dos arreglos de la prueba real de Isaac (2026-12-05), un solo ciclo de alertas:
--  A) El teléfono del guarda ya avisaba GPS, permisos y posición cada 5 min, pero nada generaba alerta. Ahora el
--     servidor abre una alerta (misma alerta naranja -> roja, se cierra sola al volver la condición) cuando:
--       1. GPS apagado o permiso de ubicación quitado en turno: naranja a los 5 min, roja a los 10.
--       2. Fuera del perímetro del sitio (latidos seguidos afuera): naranja a los 10 min, roja a los 20.
--       3. Sin señales del teléfono (ni un latido): naranja a los 15 min, roja a los 30. Es lo único que delata un
--          teléfono apagado, sin batería o robado (no se distingue uno de otro: el teléfono simplemente calla).
--     Los tiempos son supuestos de diseño (se ajustan en `private.presence_rule`); la alarma sonora llega con la escalera (E4).
--  B) El pánico tiene su propio "cerrado": cuando su alerta/caso se cierra, el pánico se cierra en la misma operación
--     desde el servidor (disparador), sea cual sea el camino de cierre. Los relojes y avisos ignoran pánicos cerrados.

-- ---------- A) Presencia ----------
alter table public.guard_presence
  add column if not exists no_gps_since timestamptz,   -- desde cuándo no hay ubicación (GPS apagado o sin permiso)
  add column if not exists outside_since timestamptz;  -- desde cuándo los latidos caen fuera del perímetro

alter table public.alerts drop constraint alerts_source_check;
alter table public.alerts add constraint alerts_source_check check (source = any (array[
  'verification', 'handover', 'round', 'panic', 'document', 'other', 'photo', 'photo_gap', 'relief',
  'overstay', 'curfew', 'works', 'late_start', 'presence']));

-- El latido ahora también anota desde cuándo dura cada condición (lo decide el servidor, no el teléfono).
create or replace function public.guard_beat(
  p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
  v_site uuid;
  v_at timestamptz;
  v_s public.sites%rowtype;
  v_dist real;
  v_inside boolean;
  v_nogps boolean;
  v_perms jsonb := case when jsonb_typeof(coalesce(p_perms, '{}'::jsonb)) = 'object' then coalesce(p_perms, '{}'::jsonb) else '{}'::jsonb end;
begin
  select company_id into v_company from public.profiles where id = v_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if length(v_perms::text) > 600 then v_perms := '{}'::jsonb; end if;
  -- Un reloj del teléfono adelantado no puede inventar un "visto" del futuro.
  v_at := least(p_at, now());

  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(v_uid, v_at);
  if v_site is null then return jsonb_build_object('ok', true, 'stored', false, 'off_turn', true); end if;
  select * into v_s from public.sites where id = v_site;

  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180 then
    v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
    v_inside := v_dist <= coalesce(v_s.radius_m, 100);
  end if;
  -- Sin ubicación: el teléfono dice que el permiso falta o el GPS está apagado.
  v_nogps := coalesce(v_perms ->> 'location', 'ok') <> 'ok' or coalesce((v_perms ->> 'gps_on')::boolean, true) = false;

  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms)
  values (p_id, v_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms);

  insert into public.guard_presence as gp (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m,
                                           inside_site, distance_m, battery_pct, charging, perms, no_gps_since, outside_since)
  values (v_uid, v_company, v_site, v_at, p_lat, p_lng, p_accuracy_m, v_inside, v_dist, p_battery, p_charging, v_perms,
          case when v_nogps then v_at end, case when v_inside is false then v_at end)
  on conflict (guard_id) do update
     set company_id = excluded.company_id, site_id = excluded.site_id, happened_at = excluded.happened_at,
         last_beat_at = now(), lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
         charging = excluded.charging, perms = excluded.perms,
         no_gps_since = case when v_nogps then coalesce(case when gp.site_id = excluded.site_id then gp.no_gps_since end, excluded.happened_at) end,
         outside_since = case when v_inside is false then coalesce(case when gp.site_id = excluded.site_id then gp.outside_since end, excluded.happened_at)
                              when v_inside is true then null
                              else case when gp.site_id = excluded.site_id then gp.outside_since end end
   where gp.happened_at <= excluded.happened_at;   -- un latido viejo que llega tarde no pisa a uno más nuevo

  return jsonb_build_object('ok', true, 'stored', true);
end $$;
revoke all on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb) from public, anon;
grant execute on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb) to authenticated;

-- Las reglas (supuestos de diseño): minutos para naranja y para roja de cada condición.
create or replace function private.presence_rule(p_kind text)
returns table (title text, orange_min int, red_min int)
language sql immutable set search_path = ''
as $$
  select v.title, v.o, v.r from (values
    ('gps',     'Guarda sin ubicación',      5, 10),
    ('outside', 'Guarda fuera del puesto',  10, 20),
    ('silent',  'Sin señales del guarda',   15, 30)
  ) v(k, title, o, r) where k = p_kind
$$;
revoke all on function private.presence_rule(text) from public, anon, authenticated;

-- Cada minuto: abre, sube a roja o cierra las alertas de presencia de los guardas de turno.
create or replace function private.presence_tick()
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
  v_min numeric;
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
     where gp.last_beat_at > now() - interval '12 hours'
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
        else case when v_on and now() - greatest(g.last_beat_at, v_since) >= make_interval(mins => v_rule.orange_min)
                  then greatest(g.last_beat_at, v_since) end end;

      if v_start is null then
        -- La condición terminó (o ya no está de turno): se cierra sola con nota.
        update public.alerts
           set reviewed_at = now(), review_outcome = 'justified',
               review_note = 'La condición terminó o el guarda ya no está de turno.'
         where source = 'presence' and guard_id = g.guard_id and title = v_rule.title
           and reviewed_at is null and resolved_at is null and case_state <> 'closed';
        continue;
      end if;

      v_min := extract(epoch from (now() - v_start)) / 60;
      if v_min < v_rule.orange_min then continue; end if;
      v_sev := case when v_min >= v_rule.red_min then 'red' else 'orange' end;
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
revoke all on function private.presence_tick() from public, anon, authenticated;

do $mig$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('presence-tick') where exists (select 1 from cron.job where jobname = 'presence-tick');
    perform cron.schedule('presence-tick', '57 seconds', 'select private.presence_tick()');
  end if;
end $mig$;

-- ---------- B) Pánico con su propio "cerrado" ----------
alter table public.panic_events add column if not exists closed_at timestamptz;
create index if not exists panic_events_open_idx on public.panic_events (created_at desc) where closed_at is null;

-- Cuando la alerta del pánico se cierra (caso cerrado, resuelta o revisada), el pánico se cierra en la misma operación.
create or replace function private.panic_close_with_alert()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.panic_events set closed_at = now() where id = new.source_id and closed_at is null;
  return new;
end $$;
revoke all on function private.panic_close_with_alert() from public, anon, authenticated;
drop trigger if exists trg_panic_close_with_alert on public.alerts;
create trigger trg_panic_close_with_alert
  after update of resolved_at, reviewed_at, case_state on public.alerts
  for each row
  when (new.source = 'panic' and (new.case_state = 'closed' or new.resolved_at is not null or new.reviewed_at is not null))
  execute function private.panic_close_with_alert();

-- Los relojes ignoran pánicos cerrados.
CREATE OR REPLACE FUNCTION private.panic_admin_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  n int := 0;
begin
  for e in
    select id from public.panic_events
     where closed_at is null and attended_at is null and escalated_at is null
       and coalesce(happened_at, created_at) < now() - interval '2 minutes'
       and created_at > now() - interval '2 hours'
  loop
    begin
      perform net.http_post(
        url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
          'x-push-ticket', private.push_ticket('send-panic-push', e.id, 'escalate')),
        body := jsonb_build_object('event_id', e.id, 'kind', 'escalate'),
        timeout_milliseconds := 5000);
      n := n + 1;
    exception when others then null;
    end;
  end loop;
  return n;
end $function$;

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
    v_hm := to_char(e.help_eta at time zone private.photo_tz(), 'HH24:MI');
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
