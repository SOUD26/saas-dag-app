-- "¿Cómo está este puesto?" se contesta en una sola función, para la alerta y para las pantallas. Diseño: docs/disenos/estado-del-puesto.md.
-- No escribe datos ni toma ninguna tabla. Las que ya existían se reemplazan con los mismos campos, por si alguien las está usando.
-- barrera: quita líneas de private.post_empty: su cuerpo entero pasó a private.post_need; aquí queda el recorte que usa la alerta.
-- barrera: quita líneas de private.post_off_hours: la pregunta la contesta private.post_need.
CREATE OR REPLACE FUNCTION private.post_need(p_post uuid, p_ask text DEFAULT 'alert')
 RETURNS TABLE(manned boolean, needs boolean, red boolean, empty_since timestamp with time zone, red_at timestamp with time zone, tells boolean, reason text, guard_id uuid, since timestamp with time zone, alert_at timestamp with time zone, key uuid, detail text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
declare
  p record;
  x record;
  v_who text;
  v_long boolean;
  v_open timestamptz;
  v_red timestamptz;
begin
  -- Qué se pregunta. 'hours': solo si pide guarda [needs]; lo demás no se mira. 'alert': lo que usa la alerta. 'screen': además desde cuándo
  -- pide guarda y no lo tiene [empty_since], a qué hora toca el rojo [red_at] y si ya tocó [red]; a los otros dos les salen vacíos.
  if p_ask is null or p_ask not in ('hours', 'alert', 'screen') then raise exception 'post_need: pregunta desconocida: %', p_ask using errcode = '22023'; end if;
  select sp.id, sp.site_id, sp.name, coalesce(sp.shift_hours, 12) as shift_hours, st.company_id into p
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
   where sp.id = p_post and sp.active;
  if not found then needs := private.post_needs_guard(p_post); manned := false; tells := false; return next; return; end if;
  needs := private.post_needs_guard(p_post);
  -- Quien solo pregunta por el horario [p_ask = 'hours'] ya tiene su respuesta: lo que sigue puede sumar motivos para pedir guarda, no quitarlos.
  if needs and p_ask = 'hours' then return next; return; end if;
  -- El que cuenta; si nadie cuenta, el que sigue anotado en el puesto pero ya no está: lo tenía sin entregar, o lo cubría.
  select g.counts, case when g.event_id is null then 'gone' else 'cover' end as why, g.guard_id as who,
         case when g.event_id is null then greatest(g.gone_since, g.since) else g.gone_since end as at, coalesce(g.reception_id, g.event_id) as ref,
         g.shift_id as shift, g.outside as outside, g.ends_at as ends, g.scheduled as sched
    into x from private.post_people(p_post) g where g.counts or g.event_id is null or g.gone_since is not null
   order by g.counts desc, 4 desc limit 1;
  manned := coalesce(x.counts, false);
  if manned then tells := false; return next; return; end if;

  select q.* into x from (
    select x.why, x.who, x.at, x.ref, x.shift, x.outside, x.ends, x.sched where x.why is not null
    union all
    -- El último que estuvo y por qué dejó de estar.
    select u.why, u.guard_id, u.at, u.ref, u.shift_id, false, null, false from private.post_last_out(p_post, true) u
  ) q order by q.at desc limit 1;
  if not found then
    -- Nunca ha entrado nadie (un puesto nuevo). Con un turno cargado que ya empezó, está vacío desde la hora de ese turno, igual que
    -- cualquier otro (R19): el primer día de un sitio no espera a los 30 min de "no inició turno". Sin turno cargado no hay a quién
    -- esperar: lo dice private.post_no_shift ("Puesto sin turno programado").
    select 'never'::text as why, sh.guard_id as who, sh.starts_at as at, sh.id as ref, sh.id as shift, false as outside, null::timestamptz as ends, true as sched
      into x
      from public.shifts sh
     where sh.site_id = p.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now() and private.shift_post(sh.id) = p_post
     order by sh.starts_at limit 1;
  end if;

  -- ¿Pide guarda? Desde hace 5 min: el que entra a las 6:00 no tiene la roja encima a las 6:00.
  -- El turno que se cubría pide guarda hasta que termina, salvo que la administración lo haya cancelado (el de "Cobertura:" lo
  -- cancela el sistema al irse quien cubre: eso no dice que el puesto ya no necesite a nadie).
  v_long := needs and private.post_needs_guard(p_post, now() - interval '5 minutes');
  tells := x.why is not null
           and (v_long or x.why = 'cover' and exists (select 1 from public.shifts sh where sh.id = x.shift and now() < sh.ends_at
                                                         and (not sh.cancelled or coalesce(sh.notes, '') like 'Cobertura:%')));
  needs := needs or tells;
  if not needs then return next; return; end if;
  reason := x.why;  -- vacío: nunca entró nadie y no tiene turno cargado
  -- A qué hora le toca el rojo: a los 5 min de quedar solo. Al que se fue sin entregar o ya no responde por el puesto no se le suman:
  -- private.post_people ya esperó para decirlo. De aquí salen la hora de la alerta y la de la pantalla.
  v_red := x.at + case when x.why in ('gone', 'ended') then interval '0' else interval '5 minutes' end;
  -- Desde cuándo pide guarda sin parar: solo para la pantalla, porque la alerta no lo usa. Un hueco de menos de 5 min entre dos
  -- turnos no lo corta, y lo anterior al último que estuvo no cambia nada. Se mira una semana de horario y de turnos (el horario se repite
  -- cada semana), más el turno en curso, dure lo que dure.
  if p_ask = 'screen' then
    select c.at into v_open from (
      select sh.starts_at as at from public.shifts sh
       where sh.site_id = p.site_id and not sh.cancelled and (sh.post_id is null or sh.post_id = p_post)
         and sh.starts_at <= now() and (sh.starts_at > now() - interval '8 days' or sh.ends_at > now())
      union all
      -- El que pide guarda las 24 horas solo puede empezar a medianoche, si el día anterior no estaba en su horario.
      select (d.d::date + case when sp.cover_from = sp.cover_to then time '00:00' else sp.cover_from end) at time zone private.photo_tz()
        from public.site_posts sp
       cross join lateral generate_series((now() at time zone private.photo_tz())::date - 7, (now() at time zone private.photo_tz())::date, interval '1 day') d(d)
       where sp.id = p_post) c
     where c.at <= now() and c.at > coalesce(x.at, '-infinity')
       and not private.post_needs_guard(p_post, c.at - interval '5 minutes') and private.post_needs_guard(p_post, c.at)
     order by c.at desc limit 1;
    empty_since := greatest(x.at, v_open);
    red_at := greatest(v_red, v_open + interval '5 minutes');
    red := coalesce(red_at <= now(), v_long);  -- sin hora: lleva solo más de lo que se mira
  end if;
  if not tells then return next; return; end if;

  guard_id := x.who; since := x.at; alert_at := v_red;
  select pr.full_name into v_who from public.profiles pr where pr.id = x.who;
  if x.why = 'cover' then
    key := md5(x.ref::text || '|left|' || extract(epoch from x.at)::text)::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'quien cubría') || ' lo cubría y ya no está desde las ' || private.hora(p.company_id, x.at)
              || '. No ha llegado el relevo.';
  elsif x.why = 'delivered' then
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': se entregó a las ' || private.hora(p.company_id, x.at) || ' y nadie lo ha recibido.';
  elsif x.why = 'never' then
    key := md5(x.ref::text || '|never')::uuid;
    detail := p.name || ': el turno empezó a las ' || private.hora(p.company_id, x.at) || ' y nadie ha recibido el puesto.';
  elsif x.why = 'moved' then
    key := md5(x.ref::text || '|moved')::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda') || ' recibió otro puesto a las ' || private.hora(p.company_id, x.at)
              || ' y no entregó este. Nadie tiene el puesto.';
  elsif x.why = 'gone' and x.ends <= now() then
    -- Solo la alerta le da al relevo 5 min desde la hora de salida; el puesto que ya estaba en rojo no baja a naranja por eso.
    alert_at := greatest(x.ends, x.at) + interval '5 minutes';
    key := md5(x.ref::text || '|left')::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda')
              || case when x.sched then ' terminó su turno (' else ' pasó las ' || p.shift_hours || ' horas del puesto (' end
              || private.hora(p.company_id, x.ends) || '), no entregó y ' || private.gone_text(p.company_id, x.outside, x.at) || '. Nadie tiene el puesto.';
  elsif x.why = 'gone' then
    -- A mitad de turno (post_guards ya esperó el tiempo rojo de "fuera del puesto") o con la recepción vencida.
    alert_at := now();
    key := md5(x.ref::text || '|out|' || extract(epoch from x.at)::bigint::text)::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda') || ' ' || private.gone_text(p.company_id, x.outside, x.at)
              || ' y no entregó el puesto. Nadie tiene el puesto.';
  elsif x.why = 'ended' then
    key := md5(x.ref::text || '|left')::uuid;
    detail := p.name || ': ' || coalesce((select rtrim(n.note, '.') from public.post_holder_ends n where n.reception_id = x.ref),
                                         coalesce(v_who, 'el guarda') || ' ya no tiene el puesto') || '. Nadie tiene el puesto.';
  else
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': nadie lo ha recibido desde las ' || private.hora(p.company_id, x.at) || '.';
  end if;
  return next;
end $function$

;
create or replace function private.post_empty(p_post uuid)
returns table(reason text, guard_id uuid, since timestamptz, alert_at timestamptz, key uuid, detail text)
language sql stable security definer rows 1 set search_path to '' as $f$
  -- Lo que la alerta "Puesto sin guarda" necesita: private.post_need. No decide nada.
  select n.reason, n.guard_id, n.since, n.alert_at, n.key, n.detail from private.post_need(p_post) n where n.tells
$f$;
create or replace function private.post_off_hours(p_post uuid) returns boolean
language sql stable security definer set search_path to '' as $f$
  -- ¿A esta hora ya no pide guarda? private.post_need. No decide nada.
  select coalesce((select not n.needs from private.post_need(p_post, 'hours') n where p_post is not null), false)
$f$;
create or replace function private.post_state(p_post uuid)
returns table(post_id uuid, post text, state text, level text, since timestamptz, red_at timestamptz, no_shift boolean, people jsonb, coming jsonb)
language sql stable security definer set search_path to '' as $f$
  -- Traduce a estado y color lo que contestan private.post_need, private.post_people y private.post_on_way.
  select sp.id, sp.name, x.state,
         case x.state when 'coming' then 'yellow' when 'empty' then case when n.red then 'red' else 'orange' end else 'ok' end,
         n.empty_since, case when not n.red then n.red_at end, n.needs and not n.manned and n.reason is null, g.people, w.coming
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
   cross join lateral private.post_need(sp.id, 'screen') n
    left join lateral (
      select jsonb_agg(jsonb_build_object('guard_id', q.guard_id, 'name', pr.full_name, 'since', coalesce(q.held_since, q.since), 'cover', q.event_id is not null,
                                          'away', case when q.gone_since is not null then private.gone_text(st.company_id, q.outside, q.gone_since) end) order by q.since) as people
        from private.post_people(sp.id) q left join public.profiles pr on pr.id = q.guard_id where q.counts) g on n.manned
    left join lateral (
      select jsonb_build_object('user_id', o.user_id, 'name', o.name, 'until', o.deadline, 'late', o.late) as coming, o.late
        from private.post_on_way(sp.site_id, sp.id) o order by o.late limit 1) w on true
   cross join lateral (select case when n.manned then 'occupied' when not n.needs then 'off' when not w.late then 'coming' else 'empty' end as state) x
   where sp.id = p_post and sp.active
$f$;
create or replace function public.post_states() returns jsonb
language sql stable security definer set search_path to '' as $f$
  -- Cómo está cada puesto de los sitios que ve esta persona, para el panel. Lo contesta private.post_state; quién ve el sitio, private.site_role:
  -- a quien no ve ninguno le llega una lista vacía. El súper admin no tiene empresa y los ve todos.
  select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('site_id', s.id, 'site', s.name) order by s.name, x.post, x.post_id), '[]'::jsonb)
    from (select private.user_company() as id offset 0) c
    join public.sites s on s.active and (c.id is null or s.company_id = c.id)
   cross join lateral (select private.site_role(s.id) as quien offset 0) q
    join public.site_posts sp on sp.site_id = s.id
   cross join lateral private.post_state(sp.id) x
   where q.quien = 'manager' or q.quien = 'monitor' and s.status = 'approved'
$f$;
CREATE OR REPLACE FUNCTION public.supervisor_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_role text := private.user_role()::text;
  v_co uuid := coalesce(private.user_company(), private.monitor_company());
  v_out jsonb;
begin
  if v_role is null or v_role not in ('supervisor', 'company_admin', 'super_admin', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(x order by x ->> 'name'), '[]'::jsonb) into v_out
  from (
    select jsonb_build_object(
      'id', s.id,
      'name', s.name,
      'mine', q.quien = 'manager',
      'status', s.status,
      'active', s.active,
      'review_note', s.review_note,
      'address', s.address,
      'visitor_control', s.visitor_control,
      -- Último que recibió cada puesto activo y no lo ha entregado (15 días).
      'on_duty', private.site_on_duty(s.id),
      'posts', (select count(*) from public.site_posts sp where sp.site_id = s.id and sp.active),
      -- Cómo está cada puesto: private.post_state, la misma respuesta para todos los que ven el sitio.
      'post_states', (select coalesce(jsonb_agg(to_jsonb(x) order by x.post, x.post_id), '[]'::jsonb)
                        from public.site_posts sp cross join lateral private.post_state(sp.id) x where sp.site_id = s.id),
      'next_shift', (
        select jsonb_build_object('name', p.full_name, 'starts_at', sh.starts_at, 'phone', p.phone)
          from public.shifts sh
          left join public.profiles p on p.id = sh.guard_id
         where sh.site_id = s.id and not coalesce(sh.cancelled, false)
           and sh.starts_at > now() and sh.starts_at < now() + interval '24 hours'
         order by sh.starts_at limit 1),
      -- Motor nuevo encendido en la empresa: el número sale de la función única (mismo número en todas las pantallas).
      'pending_alerts', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero), 0) from private.alert_counts(s.company_id, r.papel, (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and private.alert_color(a) in ('red', 'orange')
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'pending_red', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero_rojo), 0) from private.alert_counts(s.company_id, r.papel, (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and private.alert_color(a) = 'red'
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'missing_emergency', nullif(concat_ws(' y ',
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'police') then 'Policía' end,
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'fire') then 'Bomberos' end), ''),
      'punctuality', private.site_punctuality(s.id),
      'photo_24h', (
        select jsonb_build_object(
                 'done', count(*) filter (where t.status = 'done'),
                 'missed', count(*) filter (where t.status in ('expired', 'cannot_leave') and t.reviewed_at is null
                                  and coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false)),
                 'enabled', coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false))
          from public.photo_tasks t
         where t.site_id = s.id and t.notify_at > now() - interval '24 hours' and t.notify_at <= now()),
      'inside', case when s.visitor_control and q.quien = 'manager' then (
        select count(*) from public.access_entries e
         where e.site_id = s.id and e.exited_at is null and e.entered_at > now() - interval '24 hours') end
    ) as x
    from public.sites s
    -- Una sola pregunta por sitio (el "offset 0" evita que se repita en cada dato que la usa).
    cross join lateral (select private.site_role(s.id) as quien offset 0) q
    -- Con qué papel se cuentan sus alertas, en las palabras de private.alert_counts.
    cross join lateral (select case when q.quien = 'monitor' then 'monitoreo' when v_role = 'supervisor' then 'supervisor' else 'admin' end as papel) r
    where (v_role = 'super_admin' or s.company_id = v_co)
      and (q.quien = 'manager' or (q.quien = 'monitor' and s.active and s.status = 'approved'))
  ) t;
  return v_out;
end $function$
;
-- barrera: quita líneas de private.site_on_duty: lee private.post_people directo, para sumar `counts` sin preguntar dos veces.
CREATE OR REPLACE FUNCTION private.site_on_duty(p_site uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'post', sp.name, 'post_id', sp.id, 'guard_id', h.guard_id, 'name', p.full_name, 'phone', p.phone,
           'since', h.since, 'duty', private.guard_duty(p_site, h.guard_id, h.since),
           'shift_state', private.shift_state(private.shift_for(h.guard_id, p_site, now())) ->> 'state',
           -- Falso: salió sin entregar y ya no cuenta. Sigue en la lista para poder llamarlo.
           'counts', h.counts)
         order by sp.name, h.since), '[]'::jsonb)
    from public.site_posts sp
   cross join lateral private.post_people(sp.id) h
    left join public.profiles p on p.id = h.guard_id
   where sp.site_id = p_site and sp.active and h.reception_id is not null and not h.stale
$function$
;
revoke all on function private.post_need(uuid, text) from public, anon, authenticated;
revoke all on function private.post_state(uuid) from public, anon, authenticated;
revoke all on function public.post_states() from public, anon;
grant execute on function public.post_states() to authenticated;
