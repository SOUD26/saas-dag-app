-- Tiempos de las alertas de presencia POR SITIO (Isaac, 2026-12-12): antes estaban fijos en private.presence_rule.
-- Cada sitio puede tener sus propios segundos de naranja y de roja para: GPS apagado ('gps'), fuera del perímetro
-- ('outside') y sin señales ('silent'). Sin valor propio se usa el por defecto (los mismos de siempre).
-- También se puede APAGAR una alerta en un sitio (túnel, estacionamiento sin señal) con un motivo obligatorio que queda
-- en el historial; lo recomendado es la «tolerancia larga» (60 min). El latido y el pánico NUNCA se apagan.
-- Límites para que la alerta no se vuelva inútil. Solo administrador de la empresa y súper admin; cada cambio queda
-- en site_presence_timing_log (nunca se borra). No toca: pánico, escalera de alarmas ni tiempos de escalada.

-- Valores por defecto y límites (segundos) por tipo.
create or replace function private.presence_limits(p_kind text)
returns table (title text, def_orange int, def_red int, min_orange int, max_orange int, min_red int, max_red int)
language sql immutable set search_path = ''
as $$
  select v.t, v.d_o, v.d_r, v.mn_o, v.mx_o, v.mn_r, v.mx_r from (values
    ('gps',     'Guarda sin ubicación',      30,  600,   30, 3600,  600, 7200),
    ('outside', 'Guarda fuera del puesto',  600, 1200,  300, 3600,  600, 7200),
    ('silent',  'Sin señales del guarda',   600, 1800,  600, 3600,  900, 7200)
  ) v(k, t, d_o, d_r, mn_o, mx_o, mn_r, mx_r) where v.k = p_kind
$$;
revoke all on function private.presence_limits(text) from public, anon, authenticated;

create table public.site_presence_timing (
  site_id uuid not null references public.sites(id) on delete cascade,
  kind text not null check (kind in ('gps', 'outside', 'silent')),
  company_id uuid not null references public.companies(id) on delete cascade,
  orange_s int not null,
  red_s int not null,
  enabled boolean not null default true,
  note text,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  primary key (site_id, kind),
  check (red_s >= orange_s + 300)
);
alter table public.site_presence_timing enable row level security;
-- Se lee y se cambia solo por las funciones de abajo.
revoke all on public.site_presence_timing from public, anon, authenticated;

create table public.site_presence_timing_log (
  id bigint generated always as identity primary key,
  site_id uuid not null,
  company_id uuid not null,
  kind text not null,
  old_orange_s int, old_red_s int,
  new_orange_s int, new_red_s int,
  old_enabled boolean not null default true, new_enabled boolean not null default true, note text,
  actor uuid,
  at timestamptz not null default now()
);
alter table public.site_presence_timing_log enable row level security;
revoke all on public.site_presence_timing_log from public, anon, authenticated;

drop function if exists private.presence_rule(text);
create function private.presence_rule(p_kind text, p_site uuid default null)
returns table (title text, orange_s int, red_s int, enabled boolean)
language sql stable security definer set search_path = ''
as $$
  select l.title, coalesce(t.orange_s, l.def_orange), coalesce(t.red_s, l.def_red), coalesce(t.enabled, true)
    from private.presence_limits(p_kind) l
    left join public.site_presence_timing t on t.site_id = p_site and t.kind = p_kind
$$;
revoke all on function private.presence_rule(text, uuid) from public, anon, authenticated;

-- Revisa a UN guarda (versión de despertar_guarda, con los tiempos del sitio).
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

-- Quién puede ver/cambiar los tiempos de un sitio.
create or replace function private.timing_site_company(p_site uuid)
returns uuid
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_role public.app_role := private.user_role();
  v_co uuid;
begin
  select company_id into v_co from public.sites where id = p_site;
  if v_co is null or v_role is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_role = 'super_admin' or (v_role = 'company_admin' and private.user_company() = v_co) then
    return v_co;
  end if;
  raise exception 'no autorizado' using errcode = '42501';
end $$;
revoke all on function private.timing_site_company(uuid) from public, anon, authenticated;

-- Los tres tiempos del sitio: el vigente, el por defecto y los límites.
create or replace function public.site_alert_timings(p_site uuid)
returns table (kind text, title text, orange_s int, red_s int, def_orange int, def_red int,
               min_orange int, max_orange int, min_red int, max_red int, custom boolean,
               updated_at timestamptz, updated_by_name text, enabled boolean, note text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.timing_site_company(p_site);
  return query
    select k.kind, l.title, coalesce(t.orange_s, l.def_orange), coalesce(t.red_s, l.def_red),
           l.def_orange, l.def_red, l.min_orange, l.max_orange, l.min_red, l.max_red,
           t.site_id is not null, t.updated_at, p.full_name, coalesce(t.enabled, true), t.note
      from (values ('gps', 1), ('outside', 2), ('silent', 3)) k(kind, ord)
      cross join lateral private.presence_limits(k.kind) l
      left join public.site_presence_timing t on t.site_id = p_site and t.kind = k.kind
      left join public.profiles p on p.id = t.updated_by
     order by k.ord;
end $$;
revoke all on function public.site_alert_timings(uuid) from public, anon;
grant execute on function public.site_alert_timings(uuid) to authenticated;

drop function if exists public.set_site_alert_timing(uuid, text, int, int);
-- Cambia un tiempo o apaga/enciende la alerta en este sitio.
-- p_orange_s y p_red_s en null y p_enabled true = volver al valor por defecto.
-- p_enabled false exige un motivo (p_note); los tiempos quedan guardados para cuando se vuelva a encender.
create or replace function public.set_site_alert_timing(p_site uuid, p_kind text, p_orange_s int, p_red_s int,
                                                       p_enabled boolean default true, p_note text default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_co uuid := private.timing_site_company(p_site);
  l record;
  t public.site_presence_timing%rowtype;
  o_old int; r_old int; e_old boolean;
  o_new int; r_new int; e_new boolean := coalesce(p_enabled, true);
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  select * into l from private.presence_limits(p_kind);
  if not found then
    raise exception 'tipo de alerta desconocido' using errcode = '22023';
  end if;
  select * into t from public.site_presence_timing where site_id = p_site and kind = p_kind;
  o_old := coalesce(t.orange_s, l.def_orange); r_old := coalesce(t.red_s, l.def_red); e_old := coalesce(t.enabled, true);

  if not e_new then
    if v_note is null or length(v_note) < 5 then
      raise exception 'escriba el motivo para apagar esta alerta (por ejemplo: túnel sin señal)' using errcode = '22023';
    end if;
    o_new := o_old; r_new := r_old;
    insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s, enabled, note, updated_by, updated_at)
    values (p_site, p_kind, v_co, o_new, r_new, false, v_note, (select auth.uid()), now())
    on conflict (site_id, kind) do update
      set enabled = false, note = excluded.note, updated_by = excluded.updated_by, updated_at = now();
  elsif p_orange_s is null and p_red_s is null then
    delete from public.site_presence_timing where site_id = p_site and kind = p_kind;
    o_new := l.def_orange; r_new := l.def_red;
  else
    if p_orange_s is null or p_red_s is null then
      raise exception 'indique los dos tiempos' using errcode = '22023';
    end if;
    if p_orange_s < l.min_orange or p_orange_s > l.max_orange then
      raise exception 'el aviso naranja debe estar entre % y % minutos',
        round(l.min_orange / 60.0, 1), round(l.max_orange / 60.0, 1) using errcode = '22023';
    end if;
    if p_red_s < l.min_red or p_red_s > l.max_red then
      raise exception 'el aviso rojo debe estar entre % y % minutos',
        round(l.min_red / 60.0, 1), round(l.max_red / 60.0, 1) using errcode = '22023';
    end if;
    if p_red_s < p_orange_s + 300 then
      raise exception 'el rojo debe llegar al menos 5 minutos después del naranja' using errcode = '22023';
    end if;
    insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s, enabled, note, updated_by, updated_at)
    values (p_site, p_kind, v_co, p_orange_s, p_red_s, true, null, (select auth.uid()), now())
    on conflict (site_id, kind) do update
      set orange_s = excluded.orange_s, red_s = excluded.red_s, enabled = true, note = null,
          updated_by = excluded.updated_by, updated_at = now();
    o_new := p_orange_s; r_new := p_red_s;
  end if;

  insert into public.site_presence_timing_log (site_id, company_id, kind, old_orange_s, old_red_s, new_orange_s, new_red_s,
                                               old_enabled, new_enabled, note, actor)
  values (p_site, v_co, p_kind, o_old, r_old, o_new, r_new, e_old, e_new, v_note, (select auth.uid()));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_co, (select auth.uid()), 'site_alert_timing',
          p_kind || ' sitio ' || p_site::text || ': ' || case when e_old then '' else 'APAGADA ' end || o_old::text || '/' || r_old::text
          || ' -> ' || case when e_new then '' else 'APAGADA (' || v_note || ') ' end || o_new::text || '/' || r_new::text || ' s');
end $$;
revoke all on function public.set_site_alert_timing(uuid, text, int, int, boolean, text) from public, anon;
grant execute on function public.set_site_alert_timing(uuid, text, int, int, boolean, text) to authenticated;

-- Historial de cambios del sitio (quién, qué y cuándo).
create or replace function public.site_alert_timing_history(p_site uuid)
returns table (at timestamptz, kind text, title text, old_orange_s int, old_red_s int, new_orange_s int, new_red_s int, actor_name text,
               old_enabled boolean, new_enabled boolean, note text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.timing_site_company(p_site);
  return query
    select g.at, g.kind, l.title, g.old_orange_s, g.old_red_s, g.new_orange_s, g.new_red_s, p.full_name, g.old_enabled, g.new_enabled, g.note
      from public.site_presence_timing_log g
      cross join lateral private.presence_limits(g.kind) l
      left join public.profiles p on p.id = g.actor
     where g.site_id = p_site
     order by g.at desc limit 50;
end $$;
revoke all on function public.site_alert_timing_history(uuid) from public, anon;
grant execute on function public.site_alert_timing_history(uuid) to authenticated;

-- Alertas apagadas en un sitio: para la marca visible en la ficha (administrador, súper admin y supervisor del sitio).
create or replace function public.site_alerts_off(p_site uuid)
returns table (kind text, title text, note text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if private.user_role() not in ('super_admin', 'company_admin', 'supervisor')
     or not (private.user_role() = 'super_admin' or private.sees_site(p_site)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select t.kind, l.title, t.note
      from public.site_presence_timing t
      cross join lateral private.presence_limits(t.kind) l
     where t.site_id = p_site and not t.enabled
     order by t.kind;
end $$;
revoke all on function public.site_alerts_off(uuid) from public, anon;
grant execute on function public.site_alerts_off(uuid) to authenticated;
