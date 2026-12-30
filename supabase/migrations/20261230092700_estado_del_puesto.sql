-- "¿Cómo está este puesto?" se contesta en una sola función, para la alerta y para las pantallas. Diseño: docs/disenos/estado-del-puesto.md.
-- EN CURSO: faltan public.post_states, public.supervisor_overview y private.site_on_duty.
-- barrera: quita líneas de private.post_empty: su cuerpo entero pasó a private.post_need; aquí queda el recorte que usa la alerta.
-- barrera: quita líneas de private.post_off_hours: la pregunta la contesta private.post_need.
CREATE OR REPLACE FUNCTION private.post_need(p_post uuid, p_open boolean DEFAULT false)
 RETURNS TABLE(manned boolean, needs boolean, red boolean, empty_since timestamp with time zone, tells boolean, reason text, guard_id uuid, since timestamp with time zone, alert_at timestamp with time zone, key uuid, detail text)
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
begin
  select sp.id, sp.site_id, sp.name, coalesce(sp.shift_hours, 12) as shift_hours, st.company_id into p
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
   where sp.id = p_post and sp.active;
  if not found then needs := private.post_needs_guard(p_post); manned := false; red := false; tells := false; return next; return; end if;
  needs := private.post_needs_guard(p_post);
  manned := exists (select 1 from private.post_people(p_post) g where g.counts);
  if manned then red := false; tells := false; return next; return; end if;

  select q.* into x from (
    -- Sigue anotado en el puesto, pero ya no está: lo tenía sin entregar, o lo cubría.
    select case when g.event_id is null then 'gone' else 'cover' end as why, g.guard_id as who,
           case when g.event_id is null then greatest(g.gone_since, g.since) else g.gone_since end as at, coalesce(g.reception_id, g.event_id) as ref,
           g.shift_id as shift, g.outside as outside, g.ends_at as ends, g.scheduled as sched
      from private.post_people(p_post) g where g.event_id is null or g.gone_since is not null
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
  if not needs then red := false; return next; return; end if;
  -- Desde cuándo pide guarda sin parar: solo si lo preguntan [p_open], porque la alerta no lo usa. Un hueco de menos de 5 min entre dos
  -- turnos no lo corta, y lo anterior al último que estuvo no cambia nada. Se mira una semana de horario y de turnos (el horario se repite
  -- cada semana), más el turno en curso, dure lo que dure.
  if p_open then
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
  end if;
  if not tells then red := v_long; return next; return; end if;

  reason := x.why; guard_id := x.who; since := x.at;
  select pr.full_name into v_who from public.profiles pr where pr.id = x.who;
  if x.why = 'cover' then
    alert_at := x.at + interval '5 minutes';
    key := md5(x.ref::text || '|left|' || extract(epoch from x.at)::text)::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'quien cubría') || ' lo cubría y ya no está desde las ' || private.hora(p.company_id, x.at)
              || '. No ha llegado el relevo.';
  elsif x.why = 'delivered' then
    alert_at := x.at + interval '5 minutes';
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': se entregó a las ' || private.hora(p.company_id, x.at) || ' y nadie lo ha recibido.';
  elsif x.why = 'never' then
    alert_at := x.at + interval '5 minutes';
    key := md5(x.ref::text || '|never')::uuid;
    detail := p.name || ': el turno empezó a las ' || private.hora(p.company_id, x.at) || ' y nadie ha recibido el puesto.';
  elsif x.why = 'moved' then
    alert_at := x.at + interval '5 minutes';
    key := md5(x.ref::text || '|moved')::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda') || ' recibió otro puesto a las ' || private.hora(p.company_id, x.at)
              || ' y no entregó este. Nadie tiene el puesto.';
  elsif x.why = 'gone' and x.ends <= now() then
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
    alert_at := x.at;
    key := md5(x.ref::text || '|left')::uuid;
    detail := p.name || ': ' || coalesce((select rtrim(n.note, '.') from public.post_holder_ends n where n.reception_id = x.ref),
                                         coalesce(v_who, 'el guarda') || ' ya no tiene el puesto') || '. Nadie tiene el puesto.';
  else
    alert_at := x.at;
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': nadie lo ha recibido desde las ' || private.hora(p.company_id, x.at) || '.';
  end if;
  red := alert_at <= now();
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
  select coalesce((select not n.needs from private.post_need(p_post) n where p_post is not null), false)
$f$;
create or replace function private.post_state(p_post uuid)
returns table(post_id uuid, post text, state text, level text, since timestamptz, people jsonb, coming jsonb)
language sql stable security definer set search_path to '' as $f$
  -- Traduce a estado y color lo que contestan private.post_need, private.post_people y private.post_on_way.
  select sp.id, sp.name, x.state,
         case x.state when 'coming' then 'yellow' when 'empty' then case when n.red then 'red' else 'orange' end else 'ok' end,
         case when n.needs and not n.manned then n.empty_since end, g.people, w.coming
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
   cross join lateral private.post_need(sp.id, true) n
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
revoke all on function private.post_need(uuid, boolean) from public, anon, authenticated;
revoke all on function private.post_state(uuid) from public, anon, authenticated;
