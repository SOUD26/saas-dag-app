-- Una sola regla de "quién tiene el puesto y cuenta como presente" (auditoría 2026-12-19, Seguridad Guatemala).
--
-- Causa raíz: había tres reglas distintas. `post_occupants` (sin vencimiento, 15 días), `post_holders` (vence a las 14 h)
-- y la tarjeta de la app (esconde a los vencidos). Cada reloj usaba una diferente:
--   * `shift_end_tick` preguntaba "¿queda otro guarda?" con `post_occupants`: una recepción vieja sin entrega (un guarda que
--     se fue hace 5 días) contaba como "otro guarda" y TAPABA la roja "Puesto sin guarda". Pasó la noche del 18/12.
--   * `relief_tick` tenía el mismo hueco con `post_holders` (no descartaba a los vencidos).
--   * `alert_one_case` juntaba avisos de guardas DISTINTOS del mismo puesto en una sola alerta.
--   * `shift_end_close` solo cerraba avisos de recepciones de los últimos 3 días.
-- Corrección estructural:
--   1. `private.post_guards(puesto)` es la única regla: por cada guarda con el puesto dice hasta cuándo le tocaba, si está
--      vencido, desde cuándo no reporta y si CUENTA como presente. Los relojes de fin de turno, de relevo y el nuevo de
--      "falta un guarda" la usan.
--   2. Puesto abandonado: recepción vencida + teléfono mudo 30 min = el sistema lo saca del puesto (historial
--      `post_holder_ends`, motivo `abandoned`, y bitácora). Así no quedan fantasmas.
--   3. Un caso por guarda para "No entregó el puesto".
--   4. Alerta nueva "Falta un guarda en el puesto" (Isaac, 2026-12-19): puesto de 2 o más guardas con menos de los pedidos.
--   5. `private.hora(empresa, momento)`: hora en el formato de la empresa y con fecha si no es de hoy. La usan los textos de
--      este archivo; el resto de funciones se pasan en el siguiente PR.
-- Aditivo: nada se borra ni se renombra. Firmas de siempre.

-- ───────────────────────── Hora en el formato de la empresa ─────────────────────────
create or replace function private.hora(p_company uuid, p_at timestamptz)
returns text language sql stable security definer set search_path = '' as $$
  with l as (
    select (p_at at time zone private.photo_tz()) t, (now() at time zone private.photo_tz())::date hoy,
           coalesce((select c.time_format from public.companies c where c.id = p_company), '24h') f
  )
  select case when l.t::date <> l.hoy then to_char(l.t, 'DD/MM ') else '' end
         || case when l.f = '12h' then to_char(l.t, 'FMHH12:MI AM') else to_char(l.t, 'HH24:MI') end
    from l
$$;
revoke all on function private.hora(uuid, timestamptz) from public, anon, authenticated;

-- ───────────────────────── Recepción vencida: una sola definición ─────────────────────────
-- Vencida = pasaron las horas del puesto + 2 (mínimo 14 h) desde que recibió y no tiene un turno programado ahora.
create or replace function private.reception_stale(p_guard uuid, p_site uuid, p_since timestamptz, p_shift_hours int)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_since <= now() - make_interval(hours => greatest(14, coalesce(p_shift_hours, 12) + 2))
     and not exists (select 1 from public.shifts sh
                      where sh.guard_id = p_guard and sh.site_id = p_site and not coalesce(sh.cancelled, false)
                        and now() between sh.starts_at and sh.ends_at)
$$;
revoke all on function private.reception_stale(uuid, uuid, timestamptz, int) from public, anon, authenticated;

-- post_holders: idéntica a la vigente; "vencido" sale de la definición única.
create or replace function private.post_holders(p_site uuid)
returns table(post_id uuid, post_name text, guard_id uuid, since timestamptz, stale boolean)
language sql stable security definer set search_path to '' as $$
  select x.post_id, x.name, x.actor_id, x.created_at,
         private.reception_stale(x.actor_id, p_site, x.created_at, x.shift_hours)
    from (select l.id, l.post_id, l.actor_id, l.created_at, sp.name, sp.shift_hours,
                 greatest(1, sp.guards_required) as cupo,
                 row_number() over (partition by l.post_id order by l.created_at desc, l.id desc) as rn
            from (select distinct on (h.actor_id) h.id, h.post_id, h.kind, h.actor_id, h.created_at
                    from public.post_handovers h
                   where h.site_id = p_site and h.kind in ('reception', 'delivery') and h.actor_id is not null
                     and h.created_at > now() - interval '15 days'
                   order by h.actor_id, h.created_at desc, h.id desc) l
            join public.site_posts sp on sp.id = l.post_id and sp.active
           where l.kind = 'reception'
             and not exists (select 1 from public.post_holder_ends e where e.reception_id = l.id)) x
   where x.rn <= x.cupo
$$;
revoke all on function private.post_holders(uuid) from public, anon, authenticated;

-- ───────────────────────── La regla única ─────────────────────────
-- Por cada guarda que tiene el puesto (recibió y no entregó, no fue reemplazado ni sacado):
--   ends_at    = cuándo le tocaba terminar: su turno programado que terminó después de recibir; sin turnos, recepción +
--                horas del puesto. NULL = todavía no termina (tiene turno vigente, o su turno existe y no ha terminado).
--   scheduled  = ends_at sale de un turno programado (si no, es una cuenta con las horas del puesto: no es un horario).
--   stale      = recepción vencida (misma definición que post_holders).
--   gone_since = desde cuándo no reporta: está fuera del perímetro o lleva más de 5 min sin latido. Si NUNCA reportó en
--                este sitio: mientras no venza no se sabe (NULL, como siempre); vencido, cuenta como mudo desde que recibió.
--                NULL = está reportando dentro (o todavía no se sabe).
--   counts     = cuenta como guarda presente. Dentro de sus horas siempre cuenta (si calla, eso es "Sin señales").
--                Pasado su fin o vencido, solo cuenta si sigue reportando dentro del sitio.
create or replace function private.post_guards(p_post uuid)
returns table (reception_id uuid, guard_id uuid, since timestamptz, ends_at timestamptz, scheduled boolean,
               stale boolean, gone_since timestamptz, counts boolean)
language sql stable security definer set search_path = '' as $$
  with o as (
    select oc.reception_id, oc.guard_id, oc.since, sp.site_id, coalesce(sp.shift_hours, 12) as shift_hours
      from private.post_occupants(p_post) oc
      join public.site_posts sp on sp.id = p_post
  ), e as (
    select o.*,
           exists (select 1 from public.shifts x
                    where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
                      and (x.post_id is null or x.post_id = p_post) and x.starts_at <= now() and x.ends_at > now()) as in_shift,
           (select x.ends_at from public.shifts x
             where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
               and (x.post_id is null or x.post_id = p_post) and x.ends_at <= now() and x.ends_at > o.since
               and x.ends_at > now() - interval '3 days'
             order by x.ends_at desc limit 1) as shift_end,
           exists (select 1 from public.shifts x
                    where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
                      and x.starts_at <= o.since + interval '1 hour' and x.ends_at > o.since - interval '1 hour') as shift_at_reception,
           (select case when g.outside_since is not null then g.outside_since
                        when g.last_beat_at < now() - interval '5 minutes' then g.last_beat_at end
              from public.guard_presence g where g.guard_id = o.guard_id and g.site_id = o.site_id) as away_since,
           exists (select 1 from public.guard_presence g where g.guard_id = o.guard_id and g.site_id = o.site_id) as has_presence
      from o
  ), f0 as (
    select e.reception_id, e.guard_id, e.since,
           case when e.in_shift then null
                when e.shift_end is not null then e.shift_end
                when e.shift_at_reception then null
                else e.since + make_interval(hours => e.shift_hours) end as ends_at,
           (not e.in_shift and e.shift_end is not null) as scheduled,
           private.reception_stale(e.guard_id, e.site_id, e.since, e.shift_hours) as stale,
           e.has_presence, e.away_since as away
      from e
  ), f as (
    select f0.*, case when f0.has_presence then f0.away when f0.stale then f0.since end as gone_since
      from f0
  )
  select f.reception_id, f.guard_id, f.since, f.ends_at, f.scheduled, f.stale, f.gone_since,
         not ((f.stale or (f.ends_at is not null and f.ends_at <= now()))
              and f.gone_since is not null and f.gone_since <= now() - interval '5 minutes')
    from f
   order by f.since desc, f.reception_id desc
$$;
revoke all on function private.post_guards(uuid) from public, anon, authenticated;

-- ───────────────────────── Tipo nuevo: falta un guarda en el puesto ─────────────────────────
insert into public.alert_rules
  (kind, label, seen_by, born_after_min, alarm, enabled, level, can_disable, timer_label, today_min, floor_min, super_floor_min, max_min, sort)
values
  ('puesto_incompleto', 'Falta un guarda en el puesto', array['supervisor','monitoreo','admin'], 10, false, true, 'orange', true,
   'Minutos con menos guardas de los que pide el puesto', 10, 5, 1, 60, 22)
on conflict (kind) do nothing;

create or replace function private.alert_kind(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case
    when a.source = 'panic' then 'panic'
    when a.source = 'relief' and a.title = 'Puesto sin guarda' then 'puesto_sin_guarda'
    when a.source = 'relief' and a.title = 'No entregó el puesto' then 'puesto_no_entregado'
    when a.source = 'relief' and a.title = 'Falta un guarda en el puesto' then 'puesto_incompleto'
    when a.source = 'relief' then 'relevo_no_llego'
    when a.source = 'late_start' and a.title like 'El puesto sigue sin guarda%' then 'puesto_sigue_sin_guarda'
    when a.source = 'late_start' then 'no_inicio_turno'
    when a.source = 'presence' and a.title = 'Sin señales del guarda' then 'sin_senales'
    when a.source = 'presence' and a.title = 'Guarda fuera del puesto' then 'fuera_del_puesto'
    when a.source = 'presence' then 'sin_ubicacion'
    when a.source = 'handover' then 'relevo_sin_entrega'
    when a.source = 'photo' and a.title like 'Foto pedida%' then 'foto_pedida'
    when a.source = 'photo' then 'foto_no_tomada'
    when a.source = 'verification' then 'verificacion_inicio'
    when a.source = 'works' then 'permiso_obra'
    when a.title like 'Registro no aceptado%' or a.title like 'Teléfono no registrado:%' then 'registro_no_aceptado'
    when a.title like 'Incidente reportado%' or a.title like 'Parte del incidente%' then 'incidente'
    when a.title like 'Supervisor sin actividad%' then 'supervisor_sin_actividad'
    when a.title = 'Sin monitoreo' then 'sin_monitoreo'
    when a.title = 'Sitio sin números de emergencia' then 'sitio_sin_emergencia'
    when a.title = 'Ubicación imprecisa' then 'ubicacion_imprecisa'
    when a.title like 'Teléfono sin permiso%' then 'telefono_no_molestar'
    else 'otro'
  end
$$;
revoke all on function private.alert_kind(public.alerts) from public, anon, authenticated;

-- ───────────────────────── Un caso por hecho, sin mezclar guardas ─────────────────────────
-- Igual que la vigente salvo:
--   * "No entregó el puesto" es de UN guarda: solo se junta con un caso de ese mismo guarda, y un caso con ese título
--     solo recibe avisos de ese guarda. Lo demás del puesto (relevo, puesto sin guarda, falta un guarda) se sigue juntando.
--   * Entre varios casos abiertos se prefiere el del mismo guarda.
--   * "Falta un guarda en el puesto" no se junta con nada ni recibe nada: es el estado del puesto, tiene su propia
--     llave y la cierra su propio reloj. Si se juntara, cambiaría de título y nadie la cerraría.
--   * Subir de nivel sigue igual que siempre: solo a roja.
create or replace function private.alert_one_case()
returns trigger
language plpgsql security definer set search_path to '' as $function$
declare
  m public.alerts%rowtype;
  u uuid;
  v_site text;
begin
  if new.site_id is null or new.source not in ('late_start', 'relief')
     or new.title = 'Falta un guarda en el puesto' then
    return new;
  end if;
  if exists (select 1 from public.alert_merged x where x.source = new.source and x.source_id = new.source_id) then
    return null;                       -- ya agregada a su caso en una vuelta anterior
  end if;
  if exists (select 1 from public.alerts x where x.source = new.source and x.source_id = new.source_id) then
    return new;                        -- la misma alerta de siempre (el insert la ignora)
  end if;
  select * into m from public.alerts a
   where a.site_id = new.site_id and a.source in ('late_start', 'relief')
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '12 hours'
     and (a.post_id is null or new.post_id is null or a.post_id = new.post_id)
     and a.title <> 'Falta un guarda en el puesto'
     and ((new.title <> 'No entregó el puesto' and a.title <> 'No entregó el puesto')
          or a.guard_id is not distinct from new.guard_id)
   order by (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1;
  if not found then
    return new;
  end if;
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            left(new.title || coalesce(' · ' || new.detail, ''), 600));
    if new.severity = 'red' and m.severity <> 'red' then
      update public.alerts set severity = 'red', title = new.title where id = m.id;
      select name into v_site from public.sites where id = m.site_id;
      for u in select * from private.alert_recipients(m.company_id, m.site_id) loop
        perform private.push_enqueue(u, m.company_id, 'alert', left('🔴 ' || new.title, 120),
          coalesce(v_site || ' · ', '') || coalesce(new.detail, ''),
          'case_up:' || m.id::text || ':' || u::text,
          jsonb_build_object('site_id', m.site_id, 'alert_id', m.id), interval '6 hours');
      end loop;
    end if;
  exception when others then
    raise warning 'alert_one_case: %', sqlerrm;
    return new;
  end;
  return null;
end $function$;
revoke all on function private.alert_one_case() from public, anon, authenticated;

-- ───────────────────────── Relevo: "Puesto sin guarda" al entregar sin relevo ─────────────────────────
-- Idéntica a la vigente salvo la última condición: antes bastaba que alguien "tuviera" el puesto (también un vencido);
-- ahora tiene que haber un guarda que CUENTE (post_guards).
create or replace function private.relief_tick()
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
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
                to_char(c.ends_at at time zone private.photo_tz(), 'DD/MM HH24:MI') || '. ' ||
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
revoke all on function private.relief_tick() from public, anon, authenticated;

-- ───────────────────────── Fin de turno: usa la regla única ─────────────────────────
-- Mismas alertas y mismas llaves de siempre. Cambia: quién cuenta como "otro guarda" (post_guards.counts), la roja sale
-- una sola por puesto, y el texto dice la verdad cuando no hay turno programado.
create or replace function private.shift_end_tick() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  p record;
  o record;
  v_name text;
  v_hm text;
  v_start timestamptz;
  v_yellow int := 0;
  v_red int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, coalesce(sp.shift_hours, 12) as shift_hours, st.company_id,
           private.shift_rule(st.company_id, 'strict_end') as strict_end
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active
  loop
    for o in select * from private.post_guards(p.id) pg
              where pg.ends_at is not null and pg.ends_at <= now() - interval '10 minutes' loop
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_hm := private.hora(p.company_id, o.ends_at);
      -- El aviso amarillo "No entregó el puesto" sí depende del interruptor de la empresa (strict_end).
      if p.strict_end then
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|noentrego')::uuid, 'yellow',
                'No entregó el puesto',
                p.name || ': ' || coalesce(v_name, 'El guarda')
                || case when o.scheduled
                     then ' debía terminar a las ' || v_hm
                     else ' recibió el puesto a las ' || private.hora(p.company_id, o.since) || ' y ya pasó las '
                          || p.shift_hours || ' horas del puesto (' || v_hm || ')' end
                || '. Sigue sin entregar el puesto y no llegó el relevo.')
        on conflict (source, source_id) do nothing;
        if found then v_yellow := v_yellow + 1; end if;
      end if;

    end loop;

    -- Roja "Puesto sin guarda": es un hecho del PUESTO, así que sale una sola, a nombre del último guarda que lo recibió.
    -- Condición: ya pasó su fin (10 min), no reporta (fuera del perímetro o sin latido 5 min) y no queda
    -- ningún guarda que cuente.
    if exists (select 1 from private.post_guards(p.id) o2 where o2.counts) then continue; end if;
    select * into o from private.post_guards(p.id) pg
     where pg.ends_at is not null and pg.ends_at <= now() - interval '10 minutes' and pg.gone_since is not null
     order by pg.since desc, pg.reception_id desc limit 1;
    if not found then continue; end if;
    v_start := greatest(o.ends_at, o.gone_since);
    if now() - v_start >= interval '5 minutes' then
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_hm := private.hora(p.company_id, o.ends_at);
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|left')::uuid, 'red',
              'Puesto sin guarda',
              p.name || ': ' || coalesce(v_name, 'el guarda')
              || case when o.scheduled then ' terminó su turno (' || v_hm || ')'
                      else ' pasó las ' || p.shift_hours || ' horas del puesto (' || v_hm || ')' end
              || ', no entregó y no reporta desde las ' || private.hora(p.company_id, o.gone_since)
              || '. Nadie tiene el puesto.')
      on conflict (source, source_id) do nothing;
      -- Si el aviso amarillo de ESTE guarda sigue abierto, alert_one_case no crea otra fila: sube ese caso a roja.
      if found then v_red := v_red + 1; end if;
    end if;
  end loop;
  return jsonb_build_object('amarillas', v_yellow, 'rojas', v_red);
end $$;
revoke all on function private.shift_end_tick() from public, anon, authenticated;

-- Entregar o llegar el relevo cierra los avisos de fin de turno.
--   * Antes solo miraba recepciones de 3 días: un guarda que entregaba tarde (o un relevo que llegaba al cuarto día)
--     dejaba la alerta abierta para siempre. Ahora 15 días, que es todo lo que una recepción puede seguir contando.
--   * El cierre ya no depende de que la llave sea la de la fila: cuando la roja "Puesto sin guarda" se juntó con otro
--     caso del puesto (p. ej. "El relevo no llegó"), su llave quedó en alert_merged y el caso tomó su título; ese caso
--     también se cierra. Un "No entregó el puesto" solo se cierra por su propia llave (es de UN guarda).
--   * Las llaves son de las recepciones del que entrega (entrega) o de los demás (llega el relevo).
create or replace function private.shift_end_close() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  with k as (
    select md5(h.id::text || '|' || x.suf)::uuid as key
      from public.post_handovers h cross join (values ('noentrego'), ('left')) x(suf)
     where h.post_id = new.post_id and h.kind = 'reception' and h.created_at > now() - interval '15 days'
       and ((new.kind = 'delivery' and h.actor_id = new.actor_id)
            or (new.kind = 'reception' and h.actor_id is distinct from new.actor_id))
  )
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = case when new.kind = 'delivery' then 'Resuelta: el guarda entregó el puesto.' else 'Resuelta: llegó el relevo.' end
   where a.source = 'relief' and a.reviewed_at is null and a.post_id = new.post_id
     and a.title in ('No entregó el puesto', 'Puesto sin guarda')
     and (a.source_id in (select k.key from k)
          or (a.title = 'Puesto sin guarda'
              and exists (select 1 from public.alert_merged g
                           where g.case_alert = a.id and g.source = 'relief' and g.source_id in (select k.key from k))));
  return null;
end $$;
revoke all on function private.shift_end_close() from public, anon, authenticated;

-- ───────────────────────── Puesto abandonado: el sistema lo libera ─────────────────────────
alter table public.post_holder_ends drop constraint if exists post_holder_ends_reason_check;
alter table public.post_holder_ends add constraint post_holder_ends_reason_check
  check (reason in ('displaced', 'deactivated', 'abandoned'));

-- Recepción vencida, teléfono mudo 30 min y su hora de salida pasada hace 30 min o más (así el amarillo y la roja del fin
-- de turno ya tuvieron su vuelta: un turno programado largo queda "vencido" en el mismo minuto en que termina):
-- ese guarda ya no tiene el puesto. Queda escrito en el historial del puesto,
-- en la bitácora del sitio y, si tiene un aviso abierto, en su expediente (el aviso NO se cierra: alguien debe revisarlo).
-- Un guarda vencido que sigue reportando dentro del sitio no se toca.
create or replace function private.post_release_tick() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  p record;
  o record;
  v_name text;
  v_note text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active
  loop
    for o in select * from private.post_guards(p.id) pg
              where pg.stale and pg.gone_since is not null and pg.gone_since <= now() - interval '30 minutes'
                and coalesce(pg.ends_at, pg.since) <= now() - interval '30 minutes' loop
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_note := 'El sistema liberó el puesto: ' || coalesce(v_name, 'el guarda') || ' lo recibió a las '
                || private.hora(p.company_id, o.since) || ', nunca lo entregó y no reporta desde las '
                || private.hora(p.company_id, o.gone_since) || '.';
      insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at, note)
      values (p.company_id, p.site_id, p.id, o.reception_id, o.guard_id, 'abandoned', now(), v_note)
      on conflict (reception_id) do nothing;
      if not found then continue; end if;
      v_n := v_n + 1;
      insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), p.company_id, p.site_id, p.id, null, 'Sistema', null, 'relevo', p.name || ': ' || v_note, now());
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_note
        from public.alerts a
       where a.source = 'relief' and a.post_id = p.id and a.guard_id = o.guard_id
         and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
         and a.source_id in (md5(o.reception_id::text || '|noentrego')::uuid, md5(o.reception_id::text || '|left')::uuid);
    end loop;
  end loop;
  return v_n;
end $$;
revoke all on function private.post_release_tick() from public, anon, authenticated;

-- ───────────────────────── Falta un guarda en el puesto ─────────────────────────
-- Desde cuándo un puesto de 2 o más guardas tiene menos de los que pide (una fila por episodio).
create table if not exists private.post_short (
  post_id uuid primary key references public.site_posts(id) on delete cascade,
  since timestamptz not null default now(),
  have int not null,
  need int not null
);
revoke all on private.post_short from public, anon, authenticated;

-- Solo puestos que piden 2 o más y que deben estar cubiertos ahora. Con 0 guardas no es este aviso: es "Puesto sin guarda"
-- o "No inició turno". A los 10 min sale la naranja; se cierra sola cuando el puesto vuelve a estar completo.
create or replace function private.post_short_tick() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  p record;
  s private.post_short%rowtype;
  v_have int;
  v_gone text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, sp.guards_required as need, st.company_id
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active and sp.guards_required >= 2
  loop
    select count(*) into v_have from private.post_guards(p.id) pg where pg.counts;
    if v_have >= 1 and v_have < p.need and private.post_needs_guard(p.id) then
      insert into private.post_short (post_id, since, have, need) values (p.id, now(), v_have, p.need)
      on conflict (post_id) do update set have = excluded.have, need = excluded.need;
      select * into s from private.post_short where post_id = p.id;
      if s.since <= now() - interval '10 minutes' then
        select string_agg(pr.full_name, ', ') into v_gone
          from private.post_guards(p.id) pg join public.profiles pr on pr.id = pg.guard_id
         where not pg.counts;
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id,
                (select pg.guard_id from private.post_guards(p.id) pg where not pg.counts order by pg.since desc limit 1),
                'relief', md5(p.id::text || '|falta|' || s.since::text)::uuid, 'orange',
                'Falta un guarda en el puesto',
                p.name || ': hay ' || v_have || ' de ' || p.need || ' guardas desde las ' || private.hora(p.company_id, s.since) || '.'
                || coalesce(' No entregó y no reporta: ' || v_gone || '.', ' Nadie más ha recibido el puesto.'))
        on conflict (source, source_id) do nothing;
        if found then v_n := v_n + 1; end if;
      end if;
    elsif exists (select 1 from private.post_short x where x.post_id = p.id) then
      delete from private.post_short where post_id = p.id;
      update public.alerts a
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = case when v_have >= p.need then 'Resuelta sola: el puesto volvió a tener sus ' || p.need || ' guardas.'
                                when v_have = 0 then 'El puesto quedó sin ningún guarda: sigue en "Puesto sin guarda".'
                                else 'El puesto ya no debe estar cubierto a esta hora.' end
       where a.source = 'relief' and a.post_id = p.id and a.title = 'Falta un guarda en el puesto' and a.reviewed_at is null;
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.post_short_tick() from public, anon, authenticated;

-- "Falta un guarda en el puesto" avisa al teléfono como cualquier naranja. La regla de avisos saltaba todo lo de relevo
-- salvo "Puesto sin guarda"; se agrega este título. Lo demás, idéntico.
create or replace function private.alert_notify()
returns trigger
language plpgsql security definer set search_path to '' as $function$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.title not in ('Puesto sin guarda', 'Falta un guarda en el puesto')) then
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
revoke all on function private.alert_notify() from public, anon, authenticated;

-- ───────────────────────── La misma tarea de cada minuto ─────────────────────────
-- Orden: primero las alarmas de fin de turno (ven al guarda antes de sacarlo), luego falta un guarda, al final liberar.
create or replace function private.shift_rules_tick() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_loc int; v_tmp int; v_end jsonb; v_short int; v_rel int;
begin
  v_loc := private.shift_location_tick();
  v_tmp := private.temp_assign_tick();
  v_end := private.shift_end_tick();
  v_short := private.post_short_tick();
  v_rel := private.post_release_tick();
  return jsonb_build_object('ubicacion', v_loc, 'temporales', v_tmp, 'fin_de_turno', v_end,
                            'falta_guarda', v_short, 'liberados', v_rel);
end $$;
revoke all on function private.shift_rules_tick() from public, anon, authenticated;
