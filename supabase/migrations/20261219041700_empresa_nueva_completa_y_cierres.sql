-- Arreglos que "no se veían" en Seguridad Guatemala (diagnóstico 2026-12-18, Isaac aprobó el plan con su toque).
--
-- Causa común: los arreglos se probaban en "PRUEBA Claude (borrar)" (todo encendido, datos limpios) y no en la empresa
-- donde Isaac prueba ni con los valores con que nace una empresa nueva. Esta migración corrige la raíz en el SISTEMA:
--
-- 1. Empresa nueva nace completa: con el motor nuevo de alertas y el fin de turno estricto encendidos (antes nacía con
--    todo apagado y por eso tenía los mismos fallos). El inicio de turno estricto (GPS dentro o selfie) sigue apagado al
--    nacer hasta que Isaac lo vea funcionar en Seguridad Guatemala; el súper admin lo enciende por empresa.
--    Las empresas que ya existen no cambian.
--    El súper admin ve y cambia esos interruptores en la ficha de la empresa (set_company_alert_engine es nuevo;
--    set_company_shift_rules ya existía).
-- 2. "Puesto sin guarda" no tiene interruptor (contrato v2: pánico, puesto sin guarda y sin señales nunca se apagan):
--    a) fin de turno sin entregar + salió o dejó de reportar: la roja sale en TODAS las empresas; el interruptor
--       strict_end solo decide el aviso amarillo "No entregó el puesto".
--    b) entregó el puesto y nadie lo recibió: antes solo contaba si había un TURNO PROGRAMADO en ese momento; un puesto
--       sin turnos (Casa) nunca avisaba. Ahora también cuenta si el puesto debe estar cubierto según sus horas
--       (private.post_hours_now). Una sola definición de "¿este puesto necesita guarda ahora?".
-- 3. Un caso cerrado siempre queda completo (resolved_at / reviewed_at llenos), venga por donde venga el cierre.
--    Dos cierres "de sistema" (encender el motor el 17/12 y apagar monitoreo 24/7) cerraban sin resolved_at, y la app del
--    guarda (que mira resolved_at) mostraba esos casos como nuevos (#280). Se completa en alert_case_sync (el disparador
--    por el que pasan todos los cambios de alerts) y se reparan las filas viejas (solo se llenan fechas vacías; no se
--    borra nada).
-- 4. Versión del guarda sobre una falta: máximo 3 por falta (antes no había tope). Quién la recibe no cambia
--    (decisión de Isaac 2026-12-18: administradores + quien registró la falta o decidió la consecuencia).
-- No toca: pánico, escalera, rondas, candado de teléfonos, sesión del guarda.

-- ───────────────────────── 1. Empresa nueva nace completa ─────────────────────────
create or replace function private.company_birth_rules() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.company_alert_engine (company_id, new_engine, note)
  values (new.id, true, 'Empresa nueva: nace con el motor nuevo de alertas')
  on conflict (company_id) do nothing;
  insert into public.company_shift_rules (company_id, strict_start, strict_end, note)
  values (new.id, false, true, 'Empresa nueva: fin de turno estricto encendido; inicio estricto lo enciende el súper admin')
  on conflict (company_id) do nothing;
  return null;
end $$;
revoke all on function private.company_birth_rules() from public, anon, authenticated;
drop trigger if exists trg_company_birth_rules on public.companies;
create trigger trg_company_birth_rules after insert on public.companies
  for each row execute function private.company_birth_rules();

-- Interruptor del motor nuevo: solo el súper admin, a bitácora (igual que set_company_shift_rules).
create or replace function public.set_company_alert_engine(p_company uuid, p_on boolean, p_note text default null)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if private.user_role() is distinct from 'super_admin' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_on is null then
    raise exception 'falta el valor' using errcode = '22023';
  end if;
  if not exists (select 1 from public.companies where id = p_company) then
    raise exception 'Esa empresa no existe.' using errcode = '22023';
  end if;
  insert into public.company_alert_engine (company_id, new_engine, changed_by, changed_at, note)
  values (p_company, p_on, (select auth.uid()), now(), left(p_note, 300))
  on conflict (company_id) do update
    set new_engine = excluded.new_engine, changed_by = excluded.changed_by, changed_at = now(), note = excluded.note;
  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, (select auth.uid()), 'alert_engine', jsonb_build_object('new_engine', p_on));
end $$;
revoke all on function public.set_company_alert_engine(uuid, boolean, text) from public, anon;
grant execute on function public.set_company_alert_engine(uuid, boolean, text) to authenticated;

-- ───────────────────────── 2. "¿Este puesto necesita guarda ahora?" ─────────────────────────
-- Horas del puesto (site_posts): cover_from = cover_to significa 24 horas; days 1 = lunes … 7 = domingo.
-- Un horario que cruza la medianoche pertenece al día en que empieza.
create or replace function private.post_hours_now(p_post uuid, p_at timestamptz default now())
returns boolean language sql stable security definer set search_path = '' as $$
  with p as (
    select sp.cover_from f, sp.cover_to t, sp.days, (p_at at time zone private.photo_tz()) l
      from public.site_posts sp where sp.id = p_post and sp.active and sp.guards_required > 0
  )
  select coalesce((
    select case
      when p.f = p.t then extract(isodow from p.l)::smallint = any (p.days)
      when p.f < p.t then p.l::time >= p.f and p.l::time < p.t and extract(isodow from p.l)::smallint = any (p.days)
      else (p.l::time >= p.f and extract(isodow from p.l)::smallint = any (p.days))
        or (p.l::time < p.t and extract(isodow from (p.l - interval '1 day'))::smallint = any (p.days))
    end from p), false)
$$;
revoke all on function private.post_hours_now(uuid, timestamptz) from public, anon, authenticated;

-- El puesto necesita guarda si hay un turno programado ahora O si sus horas dicen que debe estar cubierto.
create or replace function private.post_needs_guard(p_post uuid, p_at timestamptz default now())
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.site_posts sp join public.shifts x on x.site_id = sp.site_id
                  where sp.id = p_post and not x.cancelled and (x.post_id is null or x.post_id = sp.id)
                    and x.starts_at <= p_at and x.ends_at > p_at)
      or private.post_hours_now(p_post, p_at)
$$;
revoke all on function private.post_needs_guard(uuid, timestamptz) from public, anon, authenticated;

-- relief_tick: idéntica a la vigente salvo la condición de "Puesto sin guarda" al entregar (ahora post_needs_guard).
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
       and not exists (select 1 from private.post_holders(p.site_id) hh where hh.post_id = p.id) then
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (p.company_id, p.site_id, p.id, l.actor_id, 'relief', md5(l.id::text || '|empty')::uuid, 'red',
              'Puesto sin guarda',
              p.name || ': se entregó a las ' || to_char(l.created_at at time zone private.photo_tz(), 'DD/MM HH24:MI')
              || ' y nadie lo ha recibido.')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_alerts := v_alerts + v_n;
    end if;
  end loop;
  return jsonb_build_object('relief_alerts', v_alerts, 'coverages_opened', v_cov);
end $function$;
revoke all on function private.relief_tick() from public, anon, authenticated;

-- shift_end_tick: la roja "Puesto sin guarda" sale en todas las empresas; strict_end solo decide el aviso amarillo.
create or replace function private.shift_end_tick() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  p record;
  o record;
  v_end timestamptz;
  v_start timestamptz;
  g public.guard_presence%rowtype;
  v_name text;
  v_hm text;
  v_yellow int := 0;
  v_red int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, sp.shift_hours, st.company_id,
           private.shift_rule(st.company_id, 'strict_end') as strict_end
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active
  loop
    for o in select * from private.post_occupants(p.id) loop
      -- Fin del turno de este guarda: el turno programado que terminó después de recibir; si no hay turnos, las horas del puesto.
      if exists (select 1 from public.shifts x
                  where x.guard_id = o.guard_id and x.site_id = p.site_id and not x.cancelled
                    and (x.post_id is null or x.post_id = p.id) and x.starts_at <= now() and x.ends_at > now()) then
        continue;  -- tiene un turno vigente: no ha terminado
      end if;
      select x.ends_at into v_end from public.shifts x
       where x.guard_id = o.guard_id and x.site_id = p.site_id and not x.cancelled
         and (x.post_id is null or x.post_id = p.id) and x.ends_at <= now() and x.ends_at > o.since
         and x.ends_at > now() - interval '3 days'
       order by x.ends_at desc limit 1;
      if v_end is null then
        if exists (select 1 from public.shifts x where x.guard_id = o.guard_id and x.site_id = p.site_id and not x.cancelled
                    and x.starts_at <= o.since + interval '1 hour' and x.ends_at > o.since - interval '1 hour') then
          continue;  -- su turno existe pero no terminó después de recibir: no se mide con las horas del puesto
        end if;
        v_end := o.since + make_interval(hours => p.shift_hours);
      end if;
      if v_end > now() - interval '10 minutes' then continue; end if;

      select full_name into v_name from public.profiles where id = o.guard_id;
      v_hm := to_char(v_end at time zone private.photo_tz(), 'HH24:MI');
      -- El aviso amarillo "No entregó el puesto" sí depende del interruptor de la empresa (strict_end).
      if p.strict_end then
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|noentrego')::uuid, 'yellow',
                'No entregó el puesto',
                p.name || ': ' || coalesce(v_name, 'El guarda') || ' debía terminar a las ' || v_hm || ' y sigue sin entregar el puesto ni llegó el relevo.')
        on conflict (source, source_id) do nothing;
        if found then v_yellow := v_yellow + 1; end if;
      end if;

      -- Roja: salió del perímetro o perdió el latido 5 min, y no queda otro guarda en el puesto.
      if exists (select 1 from private.post_occupants(p.id) o2 where o2.guard_id <> o.guard_id) then continue; end if;
      select * into g from public.guard_presence where guard_id = o.guard_id and site_id = p.site_id;
      if not found then continue; end if;
      v_start := null;
      if g.outside_since is not null then
        v_start := greatest(v_end, g.outside_since);
      elsif g.last_beat_at < now() - interval '5 minutes' then
        v_start := greatest(v_end, g.last_beat_at);
      end if;
      if v_start is not null and now() - v_start >= interval '5 minutes' then
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|left')::uuid, 'red',
                'Puesto sin guarda',
                p.name || ': terminó el turno de ' || coalesce(v_name, 'el guarda') || ' (' || v_hm || '), no entregó y '
                || case when g.outside_since is not null then 'salió del perímetro' else 'dejó de reportar' end
                || '. Nadie tiene el puesto.')
        on conflict (source, source_id) do nothing;
        -- Si el aviso amarillo sigue abierto, la regla de "un caso por hecho" (alert_one_case) NO crea otra fila: sube ese mismo
        -- caso a roja con el título "Puesto sin guarda". Por eso no hay duplicado.
        if found then v_red := v_red + 1; end if;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('amarillas', v_yellow, 'rojas', v_red);
end $$;
revoke all on function private.shift_end_tick() from public, anon, authenticated;

-- ───────────────────────── 3. Un caso cerrado queda completo ─────────────────────────
-- alert_case_sync: idéntica a la vigente + al final, si el caso queda cerrado, se llenan las fechas que falten.
create or replace function private.alert_case_sync()
 returns trigger
 language plpgsql
 security definer
 set search_path to ''
as $function$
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
  -- Regla única (2026-12-19): cerrado = cerrado en TODAS las columnas, también cuando alguien pone case_state = 'closed'
  -- directo (cierres de sistema). Antes quedaba resolved_at vacío y la app del guarda lo veía abierto.
  -- Solo al ENTRAR a cerrado (o nacer cerrado): los caminos que reabren limpiando fechas no se tocan aquí.
  if new.case_state = 'closed' and (tg_op = 'INSERT' or old.case_state is distinct from 'closed') then
    new.closed_at := coalesce(new.closed_at, now());
    new.resolved_at := coalesce(new.resolved_at, new.closed_at);
    if new.resolved_name is null then new.resolved_name := coalesce(new.closed_name, 'Sistema'); end if;
    if new.reviewed_at is null then
      new.reviewed_at := new.closed_at;
      new.review_outcome := coalesce(new.review_outcome, 'justified');
    end if;
    new.review_pending := false;
  end if;
  return new;
end $function$;
revoke all on function private.alert_case_sync() from public, anon, authenticated;

-- Reparar las filas cerradas sin fecha de resuelto (6 en la base real al 2026-12-19: #137, #273, #276, #279, #280, #281).
-- El disparador de arriba completa las columnas; no se borra ni se reescribe nada más.
update public.alerts
   set resolved_at = closed_at,
       resolved_name = coalesce(resolved_name, closed_name, 'Sistema'),
       review_pending = false
 where case_state = 'closed' and resolved_at is null;

-- ───────────────────────── 4. Versión del guarda: máximo 3 por falta ─────────────────────────
create or replace function private.fault_replies_left(p_alert uuid, p_guard uuid)
returns int language sql stable security definer set search_path = '' as $$
  select greatest(0, 3 - (select count(*)::int from public.alert_messages m
                           where m.alert_id = p_alert and m.author_id = p_guard and m.kind = 'fault_reply'))
$$;
revoke all on function private.fault_replies_left(uuid, uuid) from public, anon, authenticated;

create or replace function public.fault_reply(p_alert_id uuid, p_body text, p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  v_site text;
  u uuid;
begin
  if v_body is null or length(v_body) < 3 then
    raise exception 'escribe tu versión' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault') then
    raise exception 'este caso no tiene una falta registrada' using errcode = '22023';
  end if;
  -- La cola del teléfono puede repetir el envío: el mismo mensaje no cuenta dos veces.
  if exists (select 1 from public.alert_messages m where m.id = v_msg) then return; end if;
  if private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception 'ya dio su versión 3 veces en esta falta (es el máximo)' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return; end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'El guarda dio su versión de una falta: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || left(v_body, 120),
        'fault_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'fault_reply push: %', sqlerrm;
  end;
end $$;
revoke all on function public.fault_reply(uuid, text, uuid) from public, anon;
grant execute on function public.fault_reply(uuid, text, uuid) to authenticated;

-- "No estoy de acuerdo con la consecuencia" también es versión del guarda: mismo tope de 3.
create or replace function public.case_consequence_answer(p_alert_id uuid, p_action text, p_comment text default null,
                                                          p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_comment text := left(private.norm_text(p_comment), 600);
  v_site text;
  u uuid;
begin
  if p_action is null or p_action not in ('sign', 'disagree') then
    raise exception 'acción no válida' using errcode = '22023';
  end if;
  if p_action = 'disagree' and (v_comment is null or length(v_comment) < 3) then
    raise exception 'escribe tu versión: por qué no estás de acuerdo' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  if not found or c.state in ('void', 'no_action') then
    raise exception 'esta consecuencia ya no está vigente' using errcode = '22023';
  end if;
  -- Idempotente (la cola del teléfono puede repetir el envío).
  if (p_action = 'sign' and c.state = 'signed')
     or (p_action = 'disagree' and c.state = 'disagreed' and c.guard_comment is not distinct from v_comment) then
    return;
  end if;
  if c.state = 'signed' then
    raise exception 'ya firmaste esta consecuencia' using errcode = '22023';
  end if;
  if p_action = 'disagree' and private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception 'ya dio su versión 3 veces en esta falta (es el máximo)' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;

  update public.case_consequences
     set state = case when p_action = 'sign' then 'signed' else 'disagreed' end,
         guard_comment = case when p_action = 'disagree' then v_comment end,
         answered_at = now()
   where id = c.id;
  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when p_action = 'sign' then 'signed' else 'disagreed' end,
          v_uid, v_name, 'guard', c.kind, v_comment);
  if p_action = 'disagree' then
    insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (coalesce(p_id, gen_random_uuid()), a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply',
            left('No estoy de acuerdo con la consecuencia: ' || v_comment, 600))
    on conflict (id) do nothing;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        case when p_action = 'sign' then 'El guarda firmó una consecuencia' else 'El guarda no está de acuerdo con una consecuencia' end,
        coalesce(v_site || ' · ', '') || 'Caso #' || coalesce(a.case_no::text, '') || ' · ' || coalesce(v_name, ''),
        'case_consequence_answer:' || c.id::text || ':' || p_action || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'case_consequence_answer push: %', sqlerrm;
  end;
end $$;
revoke all on function public.case_consequence_answer(uuid, text, text, uuid) from public, anon;
grant execute on function public.case_consequence_answer(uuid, text, text, uuid) to authenticated;

-- ───────────────────────── 5. "Fallos de la app": herramienta técnica solo del súper admin ─────────────────────────
-- El administrador de una empresa no puede hacer nada con esos errores y lo confunden (Isaac, 2026-12-19): la tarjeta sale
-- de su panel y la función queda solo para el súper admin. (Limpiar los errores de la lista es otro trabajo aparte.)
create or replace function public.app_errors_overview(p_days int default 30)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_role text := private.user_role()::text;
  v_days int := least(greatest(p_days, 1), 30);
begin
  if v_role is distinct from 'super_admin' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(g order by (g ->> 'last_at') desc)
      from (select jsonb_build_object(
                     'fp', e.fp, 'message', max(e.message), 'area', max(e.area), 'n', count(*),
                     'first_at', min(e.created_at), 'last_at', max(e.created_at),
                     'builds', (select jsonb_agg(distinct x.build) from public.app_errors x
                                 where x.fp = e.fp and x.created_at > now() - make_interval(days => v_days)),
                     'users', count(distinct e.user_id),
                     'stack', (array_agg(e.stack order by e.created_at desc))[1]) as g
              from public.app_errors e
             where e.created_at > now() - make_interval(days => v_days)
             group by e.fp
             order by max(e.created_at) desc
             limit 100) t), '[]'::jsonb);
end $$;
revoke all on function public.app_errors_overview(int) from public, anon;
grant execute on function public.app_errors_overview(int) to authenticated;
