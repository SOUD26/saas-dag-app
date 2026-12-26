-- Una alerta dice desde cuándo, por qué subió y por qué no suena (docs/disenos/avisos-de-las-pruebas-6-y-7.md).
-- No cambia a quién le suena, a los cuántos minutos ni quién responde.
-- barrera: quita líneas de private.alert_hold: la condición de "a esta hora no pide guarda", que ahora contesta private.alert_off_hours.
-- barrera: quita líneas de private.alert_commit: la misma condición, que ahora contesta private.post_off_hours.
-- barrera: quita líneas de private.alert_climb: los tres textos fijos de por qué subió; queda un solo motivo para historial, nota y aviso.
-- barrera: quita líneas de private.alert_nobody: el texto que no nombraba la página abierta sin el sonido activado.
-- barrera: quita líneas de private.alert_ring: los minutos contados desde que nació; cuentan desde que la alerta dice lo que dice.
-- barrera: quita líneas de private.alert_card_who: el motivo repetido cuando no hay nota guardada.
-- barrera: quita líneas de private.alert_kind_card: solo cambia de renglón para agregar "since".
-- barrera: quita líneas de private.alert_fact: la condición de "empeoró" pasa a una variable, para usarla también al anotar la hora.
-- barrera: quita líneas de public.case_escalate: el dato del aviso, que ahora lleva el color si la alerta sigue sin atender.

-- ¿A esta hora el puesto ya no pide guarda (R19)? No hay a quién mandar.
create function private.post_off_hours(p_post uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when p_post is null or private.post_needs_guard(p_post) then false
              else not exists (select 1 from private.post_empty(p_post)) end
$$;

-- ¿Por eso esta alerta no suena? Si lo vuelve a pedir y sigue vacío, suena otra vez.
create function private.alert_off_hours(a public.alerts)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when a.resolved_at is null and a.attend_state is distinct from 'cumplido' and private.case_post_empty(a)
              then private.post_off_hours(a.post_id) else false end
$$;

revoke all on function private.post_off_hours(uuid), private.alert_off_hours(public.alerts) from public, anon, authenticated, service_role;

create or replace function private.alert_hold(a public.alerts, p_user uuid default null)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select case
    when a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null or private.alert_cause_over(a)
         or a.attend_state = 'cumplido' or a.cause_ended_at is not null and a.cause_hold then 'infinity'::timestamptz
    when a.attend_state in ('en_camino', 'tomada', 'en_sitio') and a.attend_eta > now() then a.attend_eta
    when private.alert_off_hours(a) then 'infinity'::timestamptz
    -- "Entendido", "Lo llamo", "Envío apoyo", el "voy" de monitoreo y un texto: solo su teléfono, hasta que la alerta suba o
    -- alguien no cumpla. En administración no hay a dónde subir: menos de una hora.
    when p_user is not null then (
      select max(q.till) from (
        select case when a.step = 3 then m.created_at + interval '59 minutes' else 'infinity'::timestamptz end as till
          from public.alert_messages m
         where m.alert_id = a.id and m.author_id = p_user and m.kind in ('ack', 'calling', 'help', 'on_way', 'text')
           and m.created_at > a.step_since) q
       where q.till > now())
  end
$$;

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
      if p_event is not null and private.post_off_hours(a.post_id) then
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

create or replace function private.alert_fact(p_alert uuid, p_kind text, p_title text, p_detail text default null, p_severity text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  o public.alerts%rowtype;
  n public.alerts%rowtype;
  v_worse boolean;
begin
  if not exists (select 1 from private.alert_kinds k where k.kind = p_kind and not k.saved_only) then
    raise exception 'Una alerta tiene que decir qué hecho es, uno de private.alert_kinds. Dice: %', coalesce(p_kind, 'ninguno')
      using errcode = '23514';
  end if;
  select * into o from public.alerts where id = p_alert for no key update;
  update public.alerts
     set kind = p_kind, title = p_title, detail = coalesce(p_detail, detail), severity = coalesce(p_severity, severity)
   where id = p_alert returning * into n;
  -- Ese "voy" o esa llamada no eran para cubrir el puesto.
  if private.case_needs_guard(n) and not private.case_needs_guard(o) then perform private.alert_commit('suelta', p_alert); end if;
  v_worse := array_position(array['yellow', 'orange', 'red'], n.severity) > array_position(array['yellow', 'orange', 'red'], o.severity)
             or private.case_post_empty(n) and not private.case_post_empty(o);
  if v_worse then
    update public.alerts set fact_at = now() where id = p_alert;
    perform private.alert_climb(p_alert, 'cambia', null, left(case n.severity when 'red' then '🔴 ' else '🟠 ' end || n.title, 120), left(n.detail, 300));
  end if;
end $$;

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
  v_min := greatest(1, round(extract(epoch from now() - coalesce(a.fact_at, a.created_at)) / 60)::int);
  v_text := coalesce(p_body, case when v_first then left(a.detail, 300) else 'Nadie la está atendiendo. Ábrala y atiéndala.' end, '');
  -- El aviso ya empieza con el sitio: que el texto no lo repita.
  if left(v_text, length(v_site) + 2) = v_site || ': ' then v_text := substr(v_text, length(v_site) + 3); end if;
  v_text := coalesce(replace(v_text, '. ' || v_site || ': ', '. '), v_text);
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

create or replace function private.alert_card_who(a public.alerts)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('unattended', private.alert_unattended(a), 'off_hours', private.alert_off_hours(a), 'step', a.step, 'next', private.alert_next(a.id),
      'admin_only', case when private.case_admin_only(a) then private.case_admin_only_text(a) end,
      'close_warning', private.alert_close_warning(a),
      'call_max', (select r.call_max_min from public.alert_rules r
                    where r.kind = private.alert_kind(a) and a.guard_id is not null and a.severity in ('red', 'orange') and a.resolved_at is null and a.case_state <> 'closed'))
    || case when a.case_state = 'escalated' and a.escalated_auto then jsonb_build_object('passed', case
        when a.attend_state = 'cumplido' then case when a.source in ('relief', 'late_start') then 'Puesto cubierto' else 'Lo urgente ya terminó' end || ': falta decidir si fue falta.'
        else coalesce((select nullif(e.note, '') from public.alert_case_events e where e.alert_id = a.id and e.kind = 'auto_escalated' order by e.created_at desc limit 1),
        case when a.step_from is not null then 'Viene de otra alerta del mismo problema, que ya tenía la administración.'
             else 'Pasó sola a administración.' end) end) else '{}'::jsonb end
    || case when a.attend_by is null or a.attend_state is null or a.attend_state = 'cumplido' or not private.relief_case_open(a) then '{}'::jsonb else jsonb_build_object(
      'who', jsonb_build_object('id', a.attend_by, 'name', a.attend_name, 'how', a.attend_how, 'until', a.attend_eta, 'note', a.attend_note,
                                'moved', a.attend_moved, 'valid', a.attend_state <> 'tarde' and not private.alert_overdue(a),
                                'asked', t.asked_eta, 'asked_note', t.asked_note, 'mine', a.attend_by = (select auth.uid())),
      'wait', private.commit_can_wait(a.site_id, a.step, a.attend_by),
      'decides', private.commit_decides_text(a.id, (select auth.uid()))) end
    from (select 1) x left join public.shift_cover_eta t on t.event_id = a.cover_event and a.attend_how = 'cubre' and t.broken_at is not null
$$;

create or replace function private.alert_nobody(a public.alerts)
returns void language sql security definer set search_path = '' as $$
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note', t.body
    from (select case when a.step is null then 'Nadie tiene dónde recibir esta alerta (ni teléfono con la app ni una página abierta con el sonido activado). Suena en cuanto alguien se conecte o active el sonido.'
                      else 'Le tocaba subir y nadie más arriba tiene dónde recibirla (ni teléfono con la app ni una página abierta con el sonido activado). Sigue sonando a los mismos y sube en cuanto alguien se conecte o active el sonido.' end as body) t
   where not exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.kind = 'note' and m.body = t.body)
$$;

create or replace function private.alert_climb(p_alert uuid, p_why text, p_note text default null, p_title text default null,
                                    p_body text default null, p_by uuid default null, p_now text default null)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_to int;
  v_mins int;
  v_groups int;
  v_aud text;
  v_due timestamptz;
  v_note text := p_note;
  v_name text;
  v_was int;
  v_steps boolean;
  v_heard boolean;
  v_reason text;  -- por qué sube: de aquí salen el historial, la nota del expediente y el aviso
  v_say text;
begin
  if p_why not in ('nace', 'cambia', 'tiempo', 'falla', 'directo', 'persona', 'reabre', 'decidir') then
    raise exception 'alert_climb: motivo desconocido: %', p_why using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert for no key update;
  -- El pánico tiene su propio motor: aquí solo se pasa a administración o se reabre, y sin pasos.
  if a.id is null or a.source = 'panic' and p_why not in ('persona', 'reabre') or a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null then return false; end if;
  v_was := a.step;
  select count(distinct p.grp), max(p.minutes) filter (where p.step = a.step), bool_or(p.hears) filter (where p.step <= a.step)
    into v_groups, v_mins, v_heard from private.alert_alarm_plan(a.id) p;
  v_steps := v_groups > 1;

  -- Mientras no haya a qué ir, no sube. Si la causa terminó o ya está cubierto, sus minutos siguen: si vuelve antes de 30 es el mismo
  -- problema y un teléfono que reporta un momento de vez en cuando no los devuelve a cero (después de 30 nace otra). Si a esta hora el
  -- puesto no pide guarda, el reloj del paso se para: cuando lo pida otra vez, suena en el paso en que iba y sus minutos empiezan ahí.
  if p_why = 'tiempo' and a.step is not null then
    if private.alert_hold(a) = 'infinity' then
      update public.alerts set step_since = null where id = a.id and step_since is not null
         and not private.alert_cause_over(a) and a.attend_state is distinct from 'cumplido';
      return false;
    elsif a.step_since is null then
      update public.alerts set step_since = now() where id = a.id;
      if private.alert_hold(a) is not null then return false; end if;
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', 'El problema sigue y nadie lo está atendiendo: vuelve a sonar.');
      return private.alert_ring(a.id) > 0;
    end if;
  end if;

  if p_why in ('directo', 'persona', 'reabre', 'decidir') then
    v_to := 3;
  elsif private.alert_cause_over(a) or v_groups = 0 then
    return false;
  elsif a.step is null then
    select min(p.grp) into v_to from private.alert_alarm_plan(a.id) p where p.hears;
  else
    -- Un paso que se quedó sin nadie que oiga no espera sus minutos.
    v_due := case when v_mins is null then null when not v_heard then least(now(), a.step_since + make_interval(mins => v_mins))
                  else a.step_since + make_interval(mins => v_mins) end;
    if p_why = 'falla' or (private.alert_hold(a) is null and v_due <= now()) then
      select min(p.grp) into v_to from private.alert_alarm_plan(a.id) p where p.hears and p.step > a.step;
      if v_to is null and p_why <> 'falla' then
        -- Arriba no hay quien oiga: sigue en su paso, se dice una vez y se vuelve a mirar cada minuto.
        update public.alerts set step_since = now() - make_interval(mins => v_mins) where id = a.id;
        perform private.alert_nobody(a);
        return false;
      end if;
    end if;
  end if;

  if v_to is null and a.step is null then
    perform private.alert_nobody(a);
    return false;
  elsif v_to is null and p_why = 'tiempo' then
    return false;
  end if;

  -- Lo que sube por una persona o por algo que pasó trae su propia nota, y la que sigue a otra dice de dónde viene.
  if p_why = 'nace' and a.step_from is not null then
    v_note := 'Es el mismo problema de una alerta anterior: sigue donde iba.';
  elsif v_to is not null and p_why in ('nace', 'cambia', 'tiempo') then
    v_reason := case
      when v_was is not null and v_heard is false then 'quien debía atenderla no tiene dónde recibirla'
      when v_was is not null then 'nadie la atendió a tiempo'
      when exists (select 1 from private.alert_alarm_plan(a.id) p where p.grp < v_to) then 'nadie de los pasos anteriores tiene dónde recibirla' end;
    v_say := upper(left(v_reason, 1)) || substr(v_reason, 2) || '. ';
  end if;

  if v_to is not null then
    update public.alerts x
       set step = case when x.source <> 'panic' then greatest(coalesce(x.step, 0), v_to) end,
           -- El reloj pudo pasar tarde: los minutos del paso siguiente cuentan desde que le tocaba.
           step_since = case when x.source = 'panic' then null when p_why = 'tiempo' and v_due is not null then v_due else now() end
     where x.id = a.id;
    if v_to = 3 and (v_steps or p_why in ('directo', 'persona', 'reabre', 'decidir')) and (a.case_state <> 'escalated' or p_why = 'reabre') then
      select full_name into v_name from public.profiles where id = p_by;
      update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_by = p_by, escalated_name = coalesce(v_name, 'Sistema'), escalated_auto = p_by is null
       where id = a.id;
      if p_why not in ('persona', 'reabre') then
        insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
        values (a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system',
                left(coalesce(v_note, 'Pasó sola a administración' || coalesce(': ' || v_reason, '') || '.'), 600));
      end if;
    end if;
  elsif p_why = 'falla' then
    -- Ya está en el último paso: le vuelve a sonar al mismo, y lo que tocaron antes ya no calla a nadie.
    update public.alerts set step_since = now() where id = a.id;
  end if;
  if p_why in ('persona', 'reabre', 'decidir') then return true; end if;

  select p.audience into v_aud from private.alert_alarm_plan(a.id) p where p.grp = v_to order by p.step desc limit 1;
  v_aud := case v_aud when 'supervisor' then 'Le toca al supervisor.' when 'monitoreo' then 'Le toca a monitoreo.' when 'admin' then 'Le toca a la administración.' end;
  if v_was is not null and v_to is not null or v_note is not null or v_reason is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when v_to = 3 then 'escalated' else 'timeline' end,
            left(coalesce(v_note, case when v_was is not null and v_heard then 'Nadie la atendió en ' || v_mins || ' minutos.' end, rtrim(v_say), 'Pasó sola.') || coalesce(p_now, '')
                 || case when v_to > coalesce(v_was, 0) and v_steps then ' ' || v_aud else '' end, 600));
  end if;
  return private.alert_ring(a.id,
    case when v_reason is not null and v_was is not null
         then case when v_heard is false then '⏱ Nadie podía recibirla: ' else '⏱ Nadie la atendió: ' end || left(a.title, 70) else p_title end,
    case when v_reason is null then coalesce(p_body, p_note)
         when p_why = 'tiempo' and v_was is not null then v_say || v_aud
         else v_say || coalesce(p_body, left(a.detail, 300), v_aud) end) > 0;
exception when others then
  -- Si lo que se guarda es otro hecho (nace, cambia, reciben el puesto), que no se pueda avisar no lo deshace. Si lo que se
  -- hace es justamente subirla, no se guarda a medias: el reloj la vuelve a intentar al minuto y a la persona se le dice.
  if p_why not in ('nace', 'cambia', 'directo', 'decidir') or sqlstate in ('22023', '40001', '40P01', '55P03') then raise; end if;
  perform private.server_error('alert_climb', p_why || ': ' || sqlerrm);
  return false;
end $$;

create or replace function public.case_escalate(p_alert_id uuid, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_note text := left(private.norm_text(p_note), 300);
  v_site text;
  v_sev jsonb := '{}';
  u uuid;
begin
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  if v_role = 'admin' then
    raise exception 'tú eres el administrador: ciérralo con un resultado' using errcode = '22023';
  end if;
  if a.case_state <> 'open' then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  perform private.alert_climb(a.id, 'persona', p_by => v_uid);
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'escalated', v_uid, v_name, v_role, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'escalated',
          left('Pasó al administrador' || coalesce(' · ' || v_note, ''), 600));
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    -- Suena con el color de la alerta si nadie la está atendiendo. En espera, o si es un pánico, es un aviso corto.
    if private.alert_unattended(a) then v_sev := jsonb_build_object('sev', a.severity); end if;
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role = 'company_admin' loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'Caso pasado a ti: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || coalesce(v_note, 'sin nota'),
        'case_escalated:' || a.id::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id) || v_sev, interval '12 hours');
    end loop;
  exception when others then
    raise warning 'case_escalate push: %', sqlerrm;
  end;
end $function$;

-- ---------------------------------------------------------------- La columna, al final y lo menos posible
-- Agregarla necesita la tabla de alertas sola. Sin tope, quien la pide se queda formado y detrás se forma el pánico. Cada intento espera
-- menos de un segundo, suelta y vuelve. Lo de arriba no la toma: hasta guardar, todos siguen con el texto de antes.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '800ms', true);
  for i in 1..10 loop
    begin
      lock table public.alerts in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de alertas está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de alertas siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- Desde cuándo la alerta dice lo que dice. Vacía: desde que nació. La escribe solo private.alert_fact.
alter table public.alerts add column fact_at timestamptz;

-- La única que nombra la columna al crearse: por eso va después.
create or replace function private.alert_kind_card(a public.alerts)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('kind', case a.kind when 'sitio_sin_guarda' then 'puesto_sin_guarda' else a.kind end,
    'needs_cover', a.site_id is not null and (a.source = 'late_start' or a.source = 'relief' and k.needs_guard),
    'phone_grant', k.phone_grant, 'since', coalesce(a.fact_at, a.created_at))
    from private.alert_kinds k where k.kind = a.kind
$$;
