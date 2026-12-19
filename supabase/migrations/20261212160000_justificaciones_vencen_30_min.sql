-- Las justificaciones de alertas de presencia VENCEN a los 30 minutos (Isaac, 2026-12-12).
-- Problema real: al justificar "fuera del perímetro" o "GPS apagado", la alerta quedaba cerrada y el sistema, al ver que
-- "esa alerta ya existe", no creaba otra mientras el guarda siguiera fuera: un silenciador de todo el turno.
-- Ahora: una justificación hecha por una PERSONA (supervisor, monitoreo o admin) vale 30 min. Al vencer, si la condición
-- sigue, sale una alerta NUEVA enlazada a la anterior (una por vencimiento, sin repetir avisos). Si la condición termina,
-- nada cambia. Lo que el administrador configura (tolerancia larga, apagar por sitio) NO es una justificación.
-- Registro permanente: private-style tabla presence_justifications (nadie la borra ni la edita a mano) con quién, motivo,
-- hora, vencimiento y qué pasó después; el administrador las confirma o las rectifica una a una con calma.
-- Más de 3 justificaciones de lo mismo al mismo guarda en un turno: alerta al administrador (una por turno y tipo).

create table public.presence_justifications (
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null unique references public.alerts(id),
  company_id uuid not null references public.companies(id),
  site_id uuid,
  guard_id uuid,
  kind text not null,                 -- título de la alerta: "Guarda fuera del puesto", etc.
  turn_since timestamptz,             -- desde cuándo está de turno el guarda (agrupa "en un turno")
  justified_by uuid,
  justified_name text,
  justified_role text,
  note text,
  justified_at timestamptz not null,
  expires_at timestamptz not null,
  reappeared_alert_id uuid,           -- la alerta nueva que salió al vencer, si la condición seguía
  reviewed_by uuid,                   -- el administrador la vio y la confirmó
  reviewed_name text,
  reviewed_at timestamptz,
  review_note text,
  rectified_at timestamptz,           -- el administrador cambió el resultado (falta, reabierto…)
  rectified_by uuid,
  created_at timestamptz not null default now()
);
create index presence_justifications_company_idx on public.presence_justifications (company_id, justified_at desc);
create index presence_justifications_guard_idx on public.presence_justifications (guard_id, kind, turn_since);
alter table public.presence_justifications enable row level security;
revoke all on public.presence_justifications from public, anon, authenticated;
-- Sin borrar ni editar a mano: solo los disparadores y las funciones de abajo escriben.
create or replace function private.presence_just_fixed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'el historial de justificaciones no se borra' using errcode = '42501'; end if;
  if new.alert_id is distinct from old.alert_id or new.justified_at is distinct from old.justified_at
     or new.justified_by is distinct from old.justified_by or new.note is distinct from old.note
     or new.company_id is distinct from old.company_id or new.guard_id is distinct from old.guard_id then
    raise exception 'una justificación registrada no se edita' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function private.presence_just_fixed() from public, anon, authenticated;
create trigger trg_presence_just_fixed before update or delete on public.presence_justifications
  for each row execute function private.presence_just_fixed();

-- Registra cada justificación humana de una alerta de presencia y avisa al admin al pasar de 3 en un turno.
create or replace function private.presence_just_track() returns trigger
language plpgsql security definer set search_path = '' as $$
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
            coalesce(new.closed_at, now()) + interval '30 minutes')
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
end $$;
revoke all on function private.presence_just_track() from public, anon, authenticated;
create trigger trg_presence_just_track after insert or update on public.alerts
  for each row execute function private.presence_just_track();

-- Lista para el administrador: una fila por justificación, con estado.
--   estado: 'vigente' (aún no vence) | 'vencida' | 'reaparecio' (volvió a salir) | 'confirmada' | 'rectificada'
create or replace function public.presence_justifications_list(
  p_from timestamptz default null, p_to timestamptz default null, p_limit int default 500)
returns table (id uuid, alert_id uuid, case_no int, site_id uuid, site_name text, guard_id uuid, guard_name text,
               kind text, justified_by uuid, justified_name text, justified_role text, note text,
               justified_at timestamptz, expires_at timestamptz, duration_min int, state text,
               reappeared_alert_id uuid, reviewed_name text, reviewed_at timestamptz, review_note text,
               rectified_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_co uuid := private.user_company();
begin
  if private.user_role() not in ('company_admin', 'super_admin') then
    raise exception 'solo el administrador' using errcode = '42501';
  end if;
  return query
    select j.id, j.alert_id, al.case_no, j.site_id, s.name, j.guard_id, gp.full_name, j.kind, j.justified_by,
           j.justified_name, j.justified_role, j.note, j.justified_at, j.expires_at,
           greatest(0, round(extract(epoch from (least(now(), coalesce(ra.created_at, j.expires_at)) - j.justified_at)) / 60))::int,
           case when j.rectified_at is not null then 'rectificada'
                when j.reviewed_at is not null then 'confirmada'
                when j.reappeared_alert_id is not null then 'reaparecio'
                when now() >= j.expires_at then 'vencida'
                else 'vigente' end,
           j.reappeared_alert_id, j.reviewed_name, j.reviewed_at, j.review_note, j.rectified_at
      from public.presence_justifications j
      join public.alerts al on al.id = j.alert_id
      left join public.alerts ra on ra.id = j.reappeared_alert_id
      left join public.sites s on s.id = j.site_id
      left join public.profiles gp on gp.id = j.guard_id
     where (private.user_role() = 'super_admin' or j.company_id = v_co)
       and (p_from is null or j.justified_at >= p_from) and (p_to is null or j.justified_at <= p_to)
     order by j.justified_at desc
     limit greatest(1, least(coalesce(p_limit, 500), 1500));
end $$;
revoke all on function public.presence_justifications_list(timestamptz, timestamptz, int) from public, anon;
grant execute on function public.presence_justifications_list(timestamptz, timestamptz, int) to authenticated;

-- El administrador confirma una justificación (la vio y está de acuerdo). Queda con su nombre y la hora.
-- Para rectificarla usa el cambio de resultado del caso (case_change): queda marcada "rectificada" sola.
create or replace function public.presence_justification_confirm(p_id uuid, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  j public.presence_justifications%rowtype;
  v_name text;
begin
  select * into j from public.presence_justifications where id = p_id for update;
  if not found or private.user_role() not in ('company_admin', 'super_admin')
     or (private.user_role() = 'company_admin' and j.company_id is distinct from private.user_company()) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if j.rectified_at is not null then
    raise exception 'ya fue rectificada' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = (select auth.uid());
  update public.presence_justifications
     set reviewed_by = (select auth.uid()), reviewed_name = v_name, reviewed_at = coalesce(reviewed_at, now()),
         review_note = left(private.norm_text(p_note), 300)
   where id = p_id;
end $$;
revoke all on function public.presence_justification_confirm(uuid, text) from public, anon;
grant execute on function public.presence_justification_confirm(uuid, text) to authenticated;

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
