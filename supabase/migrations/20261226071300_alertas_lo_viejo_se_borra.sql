-- Una sola escalera para todas las alertas, 3 de 4: se borra lo viejo.
-- Diseño: docs/disenos/una-alerta-no-se-calla-gratis.md ("Publicar con gente adentro").
-- Va aparte de la 2 porque una acción que se quedó esperando mientras la 2 se publicaba termina con su texto viejo, y todavía llama a esto.

-- ---------------------------------------------------------------- Que termine lo que venía de antes, sin ocupar ninguna tabla
do $$
declare
  v_antes text[];
begin
  select array_agg(l.virtualtransaction) into v_antes
    from pg_locks l join pg_stat_activity s on s.pid = l.pid
   where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
     and l.pid <> pg_backend_pid() and s.datname = current_database() and s.backend_type <> 'autovacuum worker';
  for i in 1..600 loop
    if not exists (select 1 from pg_locks l where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
                                              and l.virtualtransaction = any (v_antes)) then return; end if;
    perform pg_sleep(0.1);
  end loop;
  raise exception 'Algo que empezó antes de publicar no terminó en un minuto: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- ---------------------------------------------------------------- Las tablas, juntas y lo menos posible
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  -- Menos del segundo que la base tarda en ver un choque: si alguien tiene una y pide otra, quien cede es la publicación.
  perform set_config('lock_timeout', '800ms', true);
  for i in 1..10 loop
    begin
      lock table private.alert_kinds in access exclusive mode;
      lock table public.alerts in share row exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'Las tablas de alertas están ocupadas: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'Las tablas de alertas siguieron ocupadas después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- Lo último que haya escrito un texto viejo. Ya no queda ninguno, y desde aquí la tarea es solo la escalera.
-- private.alert_old_settle y private.alert_settled no se borran aquí: la acción que se quedó esperando esta migración las llama al seguir. Las borra la 20261226071700.
select private.alert_old_settle(p_wait => true);
select cron.schedule('alert-ladder', '* * * * *', 'select private.alert_ladder_tick()');
-- La misma, sin poner al día lo de un texto viejo: ya no queda ninguno.
-- barrera: quita líneas de private.alert_ring: el alert_old_settle que la 20261226070900 le puso solo mientras se publicaba.
create or replace function private.alert_ring(p_alert uuid, p_title text default null, p_body text default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_site text;
  v_text text;
  v_n int;
  v_min int;
  v_first boolean;
  v_who uuid[];
  u uuid;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null or a.step is null or private.alert_hold(a) is not null then return 0; end if;
  select array_agg(distinct x) into v_who
    from private.alert_alarm_plan(a.id) p cross join lateral unnest(p.who) x
   where p.step <= a.step and private.alert_hold(a, x) is null;
  if v_who is null then return 0; end if;
  select s.name into v_site from public.sites s where s.id = a.site_id;
  v_n := private.ring_mark(a.id);
  v_first := v_n = 1;
  v_min := greatest(1, round(extract(epoch from now() - a.created_at) / 60)::int);
  v_text := coalesce(p_body, case when v_first then left(a.detail, 300) else 'Nadie la está atendiendo. Ábrala y atiéndala.' end, '');
  -- El aviso ya empieza con el sitio: que el texto no lo repita.
  if left(v_text, length(v_site) + 2) = v_site || ': ' then v_text := substr(v_text, length(v_site) + 3); end if;
  foreach u in array v_who loop
    perform private.push_enqueue(u, a.company_id, 'alert',
      coalesce(p_title, case when v_first then case a.severity when 'red' then '🔴 ' else '🟠 ' end || a.title
                             else case a.severity when 'red' then '🔴' else '🟠' end || ' Sin atender hace ' || v_min || ' min: ' || left(a.title, 70) end),
      coalesce(v_site || ' · ', '') || v_text,
      case when v_first then 'alert:' else 'alert_ring:' end || a.id::text || case when v_first then '' else ':' || v_n end || ':' || u::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id, 'ring', v_n - 1, 'sev', a.severity, 'notice_key', 'alert:' || a.id::text),
      case when v_first then interval '6 hours' else make_interval(mins => private.alarm_repeat_minutes() * 2) end);
  end loop;
  return cardinality(v_who);
end $$;
-- La misma, sin poner al día lo de un texto viejo: ya no queda ninguno.
-- barrera: quita líneas de private.alert_commit: el alert_old_settle que la 20261226070900 le puso solo mientras se publicaba.
create or replace function private.alert_commit(p_act text, p_alert uuid default null, p_event uuid default null, p_who uuid default null,
                                     p_until timestamptz default null, p_note text default null, p_by uuid default null, p_prev uuid default null)
returns text language plpgsql security definer set search_path = '' as $$
declare
  e public.shift_events%rowtype;
  a public.alerts%rowtype;
  c public.alerts%rowtype;
  q record;
  w record;
  v_ids uuid[];
  v_id uuid;
  v_who uuid;
  v_name text;
  v_first text;  -- quien iba antes
  v_by text;
  v_site uuid;
  v_post uuid;
  v_place text;
  v_co uuid;
  v_step int;
  v_moved boolean;
  v_ringing boolean;
  v_same boolean;
  v_later boolean;
  v_decides boolean;
  v_ans text;
  v_till timestamptz := p_until;
  v_old timestamptz;
  v_note text;
  v_hm text;
  v_text text;
  v_title text;
  v_why text;
  v_gap text;
  v_ask text;
  v_counted boolean := false;  -- esa misma promesa ya había fallado
begin
  if p_act not in ('va', 'llamada', 'llego', 'cubre', 'vence', 'no_puede', 'sin_poder', 'cubierto', 'suelta') then
    raise exception 'alert_commit: acto desconocido: %', p_act using errcode = '22023';
  end if;
  if p_event is not null then
    select * into e from public.shift_events where id = p_event and event = 'covered';
    if e.id is null then return 'nada'; end if;
    v_site := e.site_id; v_co := e.company_id; v_who := e.covered_by; v_name := coalesce(e.covered_by_name, 'Quien iba');
    v_post := private.shift_post(e.shift_id);
    -- Los candados, siempre en este orden: el sitio y después sus alertas.
    perform private.cover_lock(v_site);
    -- El reloj lo vio vencido antes de tener el candado: si entretanto llegó, terminó su ida o le dieron más tiempo, no venció nada.
    if p_act = 'vence' and (not private.cover_open(p_event) or exists (select 1 from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = p_event)
                            or exists (select 1 from private.cover_promise(p_event) m where m.valid)) then
      return 'nada';
    end if;
    v_ids := array(select x.id from public.alerts x
                    where x.id in (select private.cover_alerts(v_site, v_post, (select s.guard_id from public.shifts s where s.id = e.shift_id)))
                       or x.cover_event = e.id and x.source in ('relief', 'late_start', 'other') and x.resolved_at is null and x.case_state <> 'closed'
                          and x.attend_state is distinct from 'cumplido'
                    order by x.created_at, x.id for no key update);
    if cardinality(v_ids) = 0 and v_post is not null then c := private.post_closed_case(v_post); end if;
    if c.id is not null then perform 1 from public.alerts where id = c.id for no key update; end if;
    select coalesce(max(x.step), 0) into v_step from public.alerts x where x.id = any(v_ids) or x.id = c.id;
    v_moved := private.cover_moved(p_event) or p_prev is not null and private.cover_moved(p_prev);
  else
    select * into a from public.alerts where id = p_alert for no key update;
    if a.id is null or a.source = 'panic' then return 'nada'; end if;
    v_site := a.site_id; v_co := a.company_id; v_post := a.post_id; v_ids := array[a.id]; v_step := coalesce(a.step, 0); v_moved := a.attend_moved;
    v_who := coalesce(p_who, a.attend_by);
    select full_name into v_name from public.profiles where id = v_who;
    v_name := coalesce(v_name, a.attend_name, 'Quien iba');
  end if;
  v_place := coalesce((select sp.name from public.site_posts sp where sp.id = v_post), (select s.name from public.sites s where s.id = v_site), 'el puesto');
  select full_name into v_by from public.profiles where id = p_by;

  -- ---------------------------------------------------------------- Terminó: ya hay quien lo cubra
  if p_act = 'cubierto' then
    update public.alerts x
       set attend_state = 'cumplido', attend_since = now(), attend_name = coalesce(p_note, x.attend_name), attend_by = coalesce(p_who, x.attend_by),
           -- "Cubierto" es del puesto. A un guarda que se salió nadie lo cubrió: su alerta solo deja de sonar.
           cover_state = case when x.source = 'presence' then x.cover_state else 'cubierto' end, cover_name = coalesce(p_note, x.cover_name)
     where x.id = any(v_ids) and (p_event is null or x.cover_event = p_event);
    return case when found then 'callada' else 'nada' end;
  elsif p_act = 'suelta' then
    update public.alerts x set attend_state = null, attend_how = null, attend_eta = null, attend_by = null, attend_name = null, attend_note = null
     where x.id = any(v_ids) and x.attend_how is distinct from 'cubre' and x.attend_state is not null;
    return case when found then 'suena' else 'nada' end;
  end if;

  -- ---------------------------------------------------------------- No cumplió
  if p_act in ('vence', 'no_puede', 'sin_poder') then
    v_why := case p_act when 'vence' then 'hora' else p_act end;
    if p_act = 'sin_poder' then p_note := coalesce(p_note, 'su cuenta está desactivada'); end if;
    if p_event is not null then
      select * into q from private.cover_promise(p_event);
      v_old := q.till; v_note := q.note;
      v_counted := exists (select 1 from public.shift_cover_eta t where t.event_id = p_event and t.broken_why in ('hora', 'no_puede', 'sin_poder'));
      insert into public.shift_cover_eta (event_id, eta, broken_at, broken_why, asked_note) values (p_event, q.till, now(), v_why, p_note)
      on conflict (event_id) do update set broken_at = coalesce(public.shift_cover_eta.broken_at, now()), broken_why = excluded.broken_why,
                                           asked_note = coalesce(excluded.asked_note, public.shift_cover_eta.asked_note)
      where public.shift_cover_eta.broken_why is distinct from excluded.broken_why;
    else
      v_old := a.attend_eta; v_note := a.attend_note;
    end if;
    v_hm := private.hora(v_co, v_old);
    v_text := case
      when p_act = 'no_puede' then v_name || ' avisó que no puede llegar a ' || v_place || '. Motivo: ' || coalesce(p_note, 'no lo dijo') || '.'
      when p_act = 'sin_poder' then v_name || ' ya no puede ir a ' || v_place || ': ' || p_note || '.'
      when p_event is not null then v_name || ' iba a llegar a ' || v_place || ' a las ' || v_hm || ' y no llegó.'
      when a.attend_state = 'en_sitio' then v_name || ' llegó al sitio y a las ' || v_hm || ' la alerta sigue sin resolver.'
      when a.attend_how = 'llamada' then v_name || ' confirmó por llamada hasta las ' || v_hm || ' y la alerta sigue.'
      when a.attend_state = 'tomada' then v_name || ' se hizo cargo hasta las ' || v_hm || ' y la alerta sigue.'
      else v_name || ' dijo que llegaba a las ' || v_hm || ' y no llegó.' end;
    v_title := case p_act when 'no_puede' then '🔴 ' || v_name || ' no puede llegar a ' || v_place when 'sin_poder' then '🔴 ' || v_name || ' ya no puede ir a ' || v_place
               else case when a.attend_state = 'en_sitio' then case a.severity when 'red' then '🔴' else '🟠' end || ' Sigue sin resolver: ' || left(a.title, 70) else '🔴 No llegó: ' || v_name end end;
    foreach v_id in array v_ids loop
      select * into a from public.alerts where id = v_id;
      -- Había pedido otra hora y la alerta ya suena por eso: queda anotado que no llegó, sin subir otra vez.
      if a.attend_state = 'tarde' and a.cover_event is not distinct from p_event and p_event is not null then
        continue when v_counted and p_act = 'vence';
        update public.alerts set cover_failed = true where id = v_id;
        if p_act = 'vence' then
          insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
          values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600));
          continue;
        end if;
      end if;
      -- A esta hora el puesto ya no pide guarda (R19): no hay a quién mandar. Deja de decir que alguien va, y queda escrito.
      if p_event is not null and a.post_id is not null and not private.post_needs_guard(a.post_id)
         and not exists (select 1 from private.post_empty(a.post_id)) then
        update public.alerts x
           set attend_state = null, attend_how = null, attend_eta = null, attend_by = null, attend_name = null, attend_note = null, cover_state = null
         where x.id = v_id and x.cover_event = p_event;
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
                left(v_text || ' A esta hora el puesto ya no pide guarda: no hace falta mandar a nadie más. Queda para revisarla y cerrarla.', 600));
        continue;
      end if;
      -- Qué se dice del puesto: si va otra persona a tiempo, quién (un puesto de dos); si no, quién está ahí o que sigue solo.
      select o.* into w from private.post_on_way(v_site, v_post) o where p_event is not null and not o.late and o.event_id <> p_event order by o.deadline limit 1;
      v_gap := ' Mande a alguien o llame.';
      if p_event is not null then
        v_gap := case when w.event_id is not null then ' Sigue en camino ' || coalesce(w.name, 'otra persona') || '. Si al puesto le falta otro guarda, mande a alguien más.'
                      else ' ' || private.cover_gap_text(v_post) end;
      end if;
      update public.alerts x
         set attend_state = 'tarde', cover_failed = x.cover_failed or p_event is not null,
             attend_how = case when p_event is not null then 'cubre' else x.attend_how end,
             attend_by = v_who, attend_name = v_name, attend_eta = v_old, attend_note = coalesce(p_note, v_note),
             cover_event = coalesce(p_event, x.cover_event), cover_shift = coalesce(e.shift_id, x.cover_shift),
             cover_state = case when p_event is not null then 'tarde' else x.cover_state end,
             cover_by = case when p_event is not null then v_who else x.cover_by end, cover_name = case when p_event is not null then v_name else x.cover_name end
       where x.id = v_id;
      if v_counted then
        -- La misma promesa falla una sola vez: ya subió cuando pasó su hora. El motivo, que se sabe ahora, queda en el caso y suena.
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text || v_gap, 600));
        perform private.alert_ring(v_id, left(v_title, 120), v_text || v_gap);
      else
        perform private.alert_climb(v_id, 'falla', v_text, left(v_title, 120), v_text || v_gap, p_now => case when p_event is not null then v_gap end);
      end if;
      -- Si a ese puesto va otra persona y va a tiempo, desde aquí vale su hora: ya sonó, y ahora la espera a ella.
      if w.event_id is not null then perform private.alert_commit_write(v_id, 'cubre', w.user_id, w.name, w.deadline, null, w.event_id, w.shift_id); end if;
    end loop;
    -- Dijo que cubría, no llegó, y ese puesto no tiene ninguna alerta, ni abierta ni cerrada con el problema vivo: nace la suya.
    if p_event is not null and cardinality(v_ids) = 0 and c.id is null then
      perform private.cover_failed_open(p_event, v_text);
    elsif c.id is not null then
      perform private.post_empty_check(v_post); -- vuelve ya, y dice por qué
    end if;
    return 'suena';
  end if;

  -- ---------------------------------------------------------------- Llegó: 15 minutos para resolver, una vez por paso
  if p_act = 'llego' then
    update public.alerts x
       set attend_state = 'en_sitio', attend_how = coalesce(x.attend_how, 'va'), attend_by = v_who, attend_name = v_name, attend_since = now(),
           attend_eta = case when x.attend_arrived_at >= x.step_since then x.attend_eta else now() + interval '15 minutes' end,
           attend_arrived_at = now()
     where x.id = p_alert;
    return 'callada';
  end if;

  -- ---------------------------------------------------------------- Una persona, con hora
  if p_event is not null then
    if p_prev is not null then
      select * into q from private.cover_promise(p_prev);
      v_old := q.till; v_first := q.name;
      v_ringing := not coalesce(q.valid, false);
      v_same := q.user_id = v_who;
    else
      v_ringing := true;
      -- Falló, avisó que no puede o pidió otra hora, y la vuelven a mandar: también es esperar otra vez a la misma.
      v_same := exists (select 1 from public.alerts x where (x.id = any(v_ids) or x.id = c.id) and x.attend_state = 'tarde' and x.attend_by = v_who);
    end if;
    if v_till is null then
      select greatest(e.happened_at, e.cover_from) + make_interval(mins => case when v_step = 3 then least(k.cover_arrival_minutes, 60) else k.cover_arrival_minutes end)
        into v_till from public.companies k where k.id = v_co;
    end if;
  else
    v_old := a.attend_eta;
    v_ringing := private.alert_hold(a) is null;
    v_same := a.attend_by = v_who and a.attend_state is not null;
    if v_ringing and a.attend_state is distinct from 'tarde' then v_same := false; end if;
  end if;
  v_moved := coalesce(v_moved, false);
  v_later := not v_ringing and v_till > v_old;
  v_decides := private.commit_can_wait(v_site, v_step, v_who);

  if p_act = 'llamada' then
    v_ans := 'callada';
  elsif v_ringing then
    v_ans := case when v_same and not v_decides then 'pedida' else 'callada' end;
  elsif v_later and v_moved then
    v_ans := 'suena';
  else
    v_ans := 'callada';
    v_moved := v_moved or v_later;
  end if;
  if v_ans = 'callada' and v_step = 3 and v_till > now() + interval '60 minutes' then
    raise exception 'La alerta ya está con la administración: lo más que puede esperar es una hora.' using errcode = '22023';
  end if;
  v_hm := private.hora(v_co, v_till);

  if p_event is not null then
    insert into public.shift_cover_eta as t (event_id, eta, moved_at, broken_at, broken_why, asked_eta, asked_note)
    values (p_event, case when v_ans <> 'callada' and p_prev = p_event then v_old else v_till end, case when v_moved then now() end,
            case when v_ans <> 'callada' then now() end,
            case when v_ans <> 'callada' then case when p_prev is null or p_prev = p_event or v_same then 'pide' else 'cambio' end end,
            case when v_ans <> 'callada' then v_till end, p_note)
    on conflict (event_id) do update
      set eta = case when v_ans = 'callada' then excluded.eta else t.eta end, set_at = now(), moved_at = coalesce(t.moved_at, excluded.moved_at),
          broken_at = case when v_ans = 'callada' then null else coalesce(t.broken_at, excluded.broken_at) end,
          broken_why = case when v_ans = 'callada' then null else coalesce(t.broken_why, excluded.broken_why) end,
          asked_eta = excluded.asked_eta, asked_note = coalesce(excluded.asked_note, t.asked_note);
  end if;

  -- Cerrada por una persona: callada hasta esa hora, o vuelve ya.
  if c.id is not null then
    update public.alerts set attend_moved = v_moved where id = c.id and attend_moved is distinct from v_moved;
    if v_ans = 'suena' then perform private.post_empty_check(v_post); end if;
    return v_ans;
  end if;

  foreach v_id in array v_ids loop
    if v_ans = 'callada' then
      select * into a from public.alerts where id = v_id;
      -- Ya va otra persona a tiempo y esta es una más (un puesto de dos): se sigue esperando a la primera.
      if p_event is not null and p_prev is null and a.attend_how = 'cubre' and a.cover_event is distinct from p_event and private.alert_hold(a) is not null then continue; end if;
      if p_act = 'llamada' and a.attend_called then
        -- Repetir la llamada que confirma sube un paso, y calla hasta la hora nueva.
        perform private.alert_climb(v_id, 'falla', v_name || ' volvió a confirmar por llamada, hasta las ' || v_hm || '.',
                                    '📞 Otra vez confirmada por llamada: ' || left(a.title, 60));
      end if;
      perform private.alert_commit_write(v_id, case p_act when 'llamada' then 'llamada' when 'cubre' then 'cubre' else 'va' end,
                                         v_who, v_name, v_till, p_note, p_event, e.shift_id);
      update public.alerts set attend_moved = v_moved, attend_called = attend_called or p_act = 'llamada' where id = v_id;
    elsif v_ans = 'pedida' then
      select * into a from public.alerts where id = v_id;
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, null, 'Sistema', 'system', 'timeline',
              left(v_name || ' pide que lo esperen hasta las ' || v_hm || coalesce('. Motivo: ' || p_note, '') || '. La alerta ya está sonando: decide '
                   || case v_step when 3 then 'la administración' when 2 then 'monitoreo' else 'el supervisor' end || '.', 600));
    else
      update public.alerts x
         set attend_state = 'tarde', attend_by = v_who, attend_name = v_name, attend_note = p_note, attend_moved = true,
             attend_eta = case when p_event is not null and p_prev <> p_event then v_till else v_old end,
             attend_how = case when p_event is not null then 'cubre' else 'va' end, cover_event = coalesce(p_event, x.cover_event),
             cover_shift = coalesce(e.shift_id, x.cover_shift), cover_state = case when p_event is not null then 'tarde' else x.cover_state end,
             cover_by = case when p_event is not null then v_who else x.cover_by end, cover_name = case when p_event is not null then v_name else x.cover_name end
       where x.id = v_id;
      v_text := private.commit_ask_text(p_event, v_id, coalesce(v_first, v_name), v_name, v_old, v_till, p_note, v_by, v_place, false);
      v_ask := private.commit_ask_text(p_event, v_id, coalesce(v_first, v_name), v_name, v_old, v_till, p_note, v_by, v_place);
      perform private.alert_climb(v_id, 'falla', v_text, '🔴 ' || v_name || ' llega más tarde: decida', v_ask, p_now => substr(v_ask, length(v_text) + 1));
    end if;
  end loop;
  if v_ans = 'suena' and p_event is not null and cardinality(v_ids) = 0 then
    perform private.cover_failed_open(p_event, private.commit_ask_text(p_event, null, coalesce(v_first, v_name), v_name, v_old, v_till, p_note, v_by, v_place));
  end if;
  return v_ans;
end $$;
-- La misma, sin poner al día lo de un texto viejo: ya no queda ninguno.
-- barrera: quita líneas de private.cover_fills_post: el alert_old_settle que la 20261226070900 le puso solo mientras se publicaba.
CREATE OR REPLACE FUNCTION private.cover_fills_post(p_event uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c record;
begin
  select e.covered_by_name as who, e.covered_by as by_id, private.shift_post(e.shift_id) as post into c
    from public.shift_events e where e.id = p_event;
  if c.post is null then return; end if;
  for a in
    select x.* from public.alerts x
     where x.post_id = c.post and x.source in ('relief', 'late_start') and private.relief_case_open(x)
       and x.attend_state is distinct from 'cumplido' and private.case_needs_guard(x)
     order by x.created_at, x.id for no key update of x
  loop
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      'Lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.',
      'Resuelta: lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.', c.who, c.by_id);
  end loop;
end $function$;
-- "Avisa una sola vez" ya lo dicen sus pasos: una fila de un solo paso.
alter table private.alert_kinds drop column once;

drop function private.case_escalate_tick();
drop function private.attend_tick();
drop function private.alarm_repeat_tick();
drop function private.cover_alert_tick();
drop function private.cover_alert_sync(uuid, uuid, text, text, uuid, text, text);
drop function private.cover_alert_rows(uuid, uuid);
drop function private.cover_notify(uuid, uuid, text, text, text, uuid, uuid, uuid, uuid);
drop function private.alert_escalate_unreachable(uuid);
drop function private.alert_auto_escalate(uuid, text, text, text);
drop function private.alert_ring_audience(uuid);
drop function private.alert_recipients(uuid, uuid);
drop function private.alarm_repeats(public.alerts);
drop function private.case_left_alone(public.alerts);
drop function private.attend_applies(public.alerts);
drop function private.attend_alive(public.alerts);
drop function private.cover_coming(public.alerts);
drop function private.alert_level(public.alerts);
drop function private.alert_once(public.alerts);
drop function private.cover_link(uuid, uuid, timestamptz, text, boolean);
drop function private.alert_cause_ended(uuid);

-- La de siempre, sin lo que cuidaba al texto viejo de la foto.
-- barrera: quita líneas de private.push_enqueue: la condición de la foto que agregó 20261226070900 solo mientras se publicaba.
create or replace function private.push_enqueue(p_user uuid, p_company uuid, p_kind text, p_title text, p_body text, p_key text,
                                                p_data jsonb default '{}'::jsonb, p_ttl interval default interval '30 minutes')
returns void language sql security definer set search_path = '' as $$
  insert into public.push_outbox (user_id, company_id, kind, title, body, data, dedupe_key, expires_at, subject_id)
  select p_user, p_company, p_kind, left(p_title, 120), left(coalesce(p_body, ''), 400),
         coalesce(p_data, '{}'::jsonb), p_key, now() + p_ttl,
         case when s.id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then s.id::uuid end
    from (select coalesce(p_data ->> 'alert_id', p_data ->> 'event_id') as id) s
   where p_user is not null
  on conflict (dedupe_key) do nothing
$$;
