-- Los textos de antes del PR 306 (docs/disenos/estado-del-puesto.md, C13 y C19), tal cual, en el esquema de las pruebas y con el reloj de la
-- prueba. Sirven para comparar lo de antes con lo de ahora, y son los que devuelve una migración si hubiera que volver atrás.
CREATE OR REPLACE FUNCTION est.antes_vacio(p_post uuid)
 RETURNS TABLE(reason text, guard_id uuid, since timestamp with time zone, alert_at timestamp with time zone, key uuid, detail text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
declare
  p record;
  x record;
  v_who text;
begin
  select sp.id, sp.site_id, sp.name, coalesce(sp.shift_hours, 12) as shift_hours, st.company_id into p
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
   where sp.id = p_post and sp.active;
  if not found or exists (select 1 from private.post_people(p_post) g where g.counts) then return; end if;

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
     where sh.site_id = p.site_id and not sh.cancelled and sh.starts_at <= reloj.now() and sh.ends_at > reloj.now() and private.shift_post(sh.id) = p_post
     order by sh.starts_at limit 1;
    if not found then return; end if;
  end if;

  -- ¿Pide guarda? Desde hace 5 min: el que entra a las 6:00 no tiene la roja encima a las 6:00.
  -- El turno que se cubría pide guarda hasta que termina, salvo que la administración lo haya cancelado (el de "Cobertura:" lo
  -- cancela el sistema al irse quien cubre: eso no dice que el puesto ya no necesite a nadie).
  if not (private.post_needs_guard(p_post) and private.post_needs_guard(p_post, reloj.now() - interval '5 minutes')
          or x.why = 'cover' and exists (select 1 from public.shifts sh where sh.id = x.shift and reloj.now() < sh.ends_at
                                            and (not sh.cancelled or coalesce(sh.notes, '') like 'Cobertura:%'))) then
    return;
  end if;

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
  elsif x.why = 'gone' and x.ends <= reloj.now() then
    alert_at := greatest(x.ends, x.at) + interval '5 minutes';
    key := md5(x.ref::text || '|left')::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda')
              || case when x.sched then ' terminó su turno (' else ' pasó las ' || p.shift_hours || ' horas del puesto (' end
              || private.hora(p.company_id, x.ends) || '), no entregó y ' || private.gone_text(p.company_id, x.outside, x.at) || '. Nadie tiene el puesto.';
  elsif x.why = 'gone' then
    -- A mitad de turno (post_guards ya esperó el tiempo rojo de "fuera del puesto") o con la recepción vencida.
    alert_at := reloj.now();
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
  return next;
end $function$
;
CREATE OR REPLACE FUNCTION est.antes_fuera_de_horario(p_post uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when p_post is null or private.post_needs_guard(p_post) then false
              else not exists (select 1 from est.antes_vacio(p_post)) end
$function$
;
CREATE OR REPLACE FUNCTION est.antes_de_turno(p_site uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'post', h.post_name, 'post_id', h.post_id, 'guard_id', h.guard_id, 'name', p.full_name, 'phone', p.phone,
           'since', h.since, 'duty', private.guard_duty(p_site, h.guard_id, h.since),
           'shift_state', private.shift_state(private.shift_for(h.guard_id, p_site, reloj.now())) ->> 'state')
         order by h.post_name, h.since), '[]'::jsonb)
    from private.post_holders(p_site) h
    left join public.profiles p on p.id = h.guard_id
   where not h.stale
$function$
;
