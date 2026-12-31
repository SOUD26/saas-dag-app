-- El puesto lo cambia quien manda (reglas base 1, 3, 22 y 28). Diseño: docs/disenos/el-puesto-lo-cambia-quien-manda.md.
-- El guarda ya no escoge: lo cambian el supervisor del sitio, la administración, y monitoreo si le dieron el permiso.
-- barrera: quita líneas de private.relief_check: hasta cuándo le toca a quien tiene el puesto lo dice private.post_people; aquí se volvía a contar.
-- barrera: quita líneas de private.start_tick: la hora de entrada es la del turno entero y sale de private.shift_facts, no de cada parte.

-- La columna shifts.part_of nace al final, con la tabla de turnos tomada poco rato: lo que la lee se escribe antes, sin que la base la busque todavía.
set local check_function_bodies = off;

-- Quién puede cambiar a un guarda de puesto en este sitio.
CREATE OR REPLACE FUNCTION private.can_assign_post(p_site uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case private.site_role(p_site) when 'manager' then true
           when 'monitor' then exists (select 1 from public.user_permissions up join public.sites s on s.id = p_site and s.company_id = up.company_id where up.user_id = (select auth.uid()) and up.permission = 'puestos.asignar') else false end
$function$;

insert into public.permissions (key, label, module, description, grantable_to) values ('puestos.asignar', 'Asignar y cambiar puestos', 'Turnos', 'Cambiar a un guarda de puesto, o intercambiar a dos, dentro de un sitio.', '{monitoreo}');

CREATE OR REPLACE FUNCTION private.shift_fits()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cover boolean := new.is_cover;
  v_new boolean := tg_op = 'INSERT';
  v_site text; v_n int;
begin
  if not v_new and old.part_of is not null and old.ends_at <= now()
     and (new.guard_id, new.site_id, new.post_id, new.starts_at, new.ends_at, new.cancelled) is distinct from (old.guard_id, old.site_id, old.post_id, old.starts_at, old.ends_at, old.cancelled) then
    raise exception 'Esa parte del turno ya se trabajó y no se cambia. Cambie o cancele lo que falta.' using errcode = '22023';
  end if;
  -- Lo cancelado y lo que no toca guarda, puesto, sitio ni horas pasa sin mirar: un turno viejo siempre se puede cancelar.
  if new.cancelled then return new; end if;
  if not v_new and not old.cancelled and new.site_id = old.site_id and new.guard_id = old.guard_id and new.post_id is not distinct from old.post_id
     and new.starts_at = old.starts_at and new.ends_at = old.ends_at then return new; end if;
  if not v_new and old.part_of is not null and (new.guard_id, new.site_id, new.starts_at) is distinct from (old.guard_id, old.site_id, old.starts_at) then
    raise exception 'Este turno ya cambió de puesto a media jornada: aquí solo se cambia la hora de salida, o se cancela lo que falta.' using errcode = '22023';
  end if;
  -- Cambió de sitio y nadie dijo el puesto nuevo: el de antes ya no vale.
  if not v_new and new.site_id <> old.site_id and new.post_id is not distinct from old.post_id then new.post_id := null; end if;
  if new.post_id is null then
    new.post_id := private.guard_site_post(case when not v_cover then new.guard_id end, new.site_id);
    if new.post_id is null and not v_cover then
      select s.name, (select count(*) from public.site_posts sp where sp.site_id = s.id and sp.active) into v_site, v_n from public.sites s where s.id = new.site_id;
      if v_n = 0 then
        raise exception '% todavía no tiene puestos. Cree el puesto en la ficha del sitio y vuelva a guardar el turno.', v_site using errcode = '22023';
      end if;
      raise exception 'Escoja el puesto: % tiene % y el turno tiene que decir cuál.', v_site, v_n using errcode = '22023';
    end if;
  elsif v_new or new.post_id is distinct from old.post_id then
    if not exists (select 1 from public.site_posts sp where sp.id = new.post_id and sp.site_id = new.site_id) then
      raise exception 'Ese puesto no es de ese sitio. Escoja uno de la lista.' using errcode = '22023';
    end if;
    if not v_cover and not exists (select 1 from public.site_posts sp where sp.id = new.post_id and sp.active) then
      raise exception 'Ese puesto está apagado. Enciéndalo en la ficha del sitio o escoja otro.' using errcode = '22023';
    end if;
  end if;
  if new.ends_at <= new.starts_at then
    raise exception 'La salida tiene que ser después de la entrada. Revise el día y la hora de salida.' using errcode = '22023';
  end if;
  if not v_cover and (v_new or new.starts_at <> old.starts_at or new.ends_at <> old.ends_at)
     -- Un turno partido por un cambio de puesto ya se midió entero cuando se cargó.
     and new.part_of is null
     and new.ends_at - new.starts_at not between interval '1 hour' and interval '31 days' then
    raise exception 'Un turno dura de 1 hora a 31 días. Este dura %. Revise el día y la hora de salida.',
      case when new.ends_at - new.starts_at < interval '1 hour' then floor(extract(epoch from new.ends_at - new.starts_at) / 60)::int || ' minutos'
           else floor(extract(epoch from new.ends_at - new.starts_at) / 86400)::int || ' días' end using errcode = '22023';
  end if;
  if not v_cover and (v_new or old.cancelled or new.post_id is distinct from old.post_id or new.starts_at <> old.starts_at or new.ends_at <> old.ends_at)
     and not private.post_hours(new.post_id, new.starts_at, new.ends_at) @> tstzrange(new.starts_at, new.ends_at) then
    if exists (select 1 from public.site_posts sp where sp.id = new.post_id and sp.guards_required = 0) then
      raise exception 'Ese puesto dice que necesita 0 guardas. Suba el número en la ficha del sitio y vuelva a guardar el turno.' using errcode = '22023';
    end if;
    select sp.name || ' trabaja ' || case when sp.cover_from = sp.cover_to then 'las 24 horas'
             else 'de ' || private.hora(new.company_id, sp.cover_from) || ' a ' || private.hora(new.company_id, sp.cover_to) end
           || case when cardinality(sp.days) = 7 then '' else ', solo ' || private.day_list(sp.days) end into v_site from public.site_posts sp where sp.id = new.post_id;
    raise exception '%. Este turno se sale de ese horario. Cargue un turno por día, o amplíe el horario en la ficha del sitio.', v_site using errcode = '22023';
  end if;
  return new;
end $function$;

-- Cada turno pasa al puesto que le toca desde p_at. Lo que choca se revisa al final de cada orden, así que dos se pueden intercambiar.
create function private.shifts_to_post(p_shifts uuid[], p_posts uuid[], p_at timestamptz) returns uuid[] language plpgsql security definer set search_path to '' as $f$
declare v_old public.shifts[]; v_out uuid[];
begin
  select array_agg(x order by q.n), array_agg(case when x.starts_at < p_at then gen_random_uuid() else x.id end order by q.n) into v_old, v_out
    from unnest(p_shifts) with ordinality q(id, n) join public.shifts x on x.id = q.id;
  update public.shifts x set ends_at = p_at, part_of = coalesce(x.part_of, x.id) where x.id = any (p_shifts) and x.starts_at < p_at;
  update public.shifts x set post_id = p_posts[q.n], is_cover = false from unnest(p_shifts) with ordinality q(id, n) where x.id = q.id and x.starts_at >= p_at;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, part_of)
  select v_out[n], (v_old[n]).company_id, (v_old[n]).site_id, p_posts[n], (v_old[n]).guard_id, p_at, (v_old[n]).ends_at, (v_old[n]).grace_minutes, (v_old[n]).notes,
         coalesce((v_old[n]).part_of, (v_old[n]).id)
    from generate_subscripts(v_old, 1) n where (v_old[n]).starts_at < p_at;
  return v_out;
end $f$;

-- Las partes de un turno: una sola, o las que dejó cada cambio de puesto. Llegar, entregar o faltar en una es del turno entero.
create function private.shift_parts(p_shift uuid) returns uuid[] language sql stable set search_path to '' as $f$
  select coalesce((select array_agg(k.id order by k.starts_at) from public.shifts s join public.shifts k on k.part_of = s.part_of where s.id = p_shift), array[p_shift])
$f$;


CREATE OR REPLACE FUNCTION private.shift_double(p_shift uuid, p_arrived timestamp with time zone)
 RETURNS TABLE(prev_shift uuid, stayed boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 2
 SET search_path TO ''
AS $function$
  select v.id, coalesce(h.since < v.ends_at and (sh.post_id is null or h.post_id = sh.post_id), false)
    from public.shifts sh
    join lateral (select x.id, x.ends_at from public.shifts x
                   where x.guard_id = sh.guard_id and x.site_id = sh.site_id and x.id <> sh.id and not x.cancelled
                     and x.ends_at between sh.starts_at - interval '2 hours' and sh.starts_at
                     and coalesce(private.shift_post(x.id) = private.shift_post(sh.id), true)
                     and exists (select 1 from public.shift_events a where a.event = 'arrival' and a.shift_id = any (private.shift_parts(x.id)))
                   order by x.ends_at desc limit 1) v on true
    left join lateral (select o.post_id, o.since from public.post_stays o
                        where o.guard_id = sh.guard_id and o.site_id = sh.site_id and o.reception_id is not null
                          and o.since <= p_arrived and (o.ended_at is null or o.ended_at > p_arrived)
                        order by o.since desc limit 1) h on true
   where sh.id = p_shift
$function$;

CREATE OR REPLACE FUNCTION private.shift_facts(p_shift uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', w.starts_at, 'ends_at', w.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', att.t, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'phone_at', arr.phone_at, 'server_at', arr.created_at,
    'clock_flag', clk.id is not null, 'clock_reviewed', rv.id is not null, 'clock_decision', rv.decision,
    'clock_note', clk.reason,
    'double_of', dbl.prev_shift, 'stayed', coalesce(dbl.stayed, false),
    'late_min', case when coalesce(dbl.stayed, false) then 0 when att.t is not null
                     then greatest(0, floor(extract(epoch from (att.t - w.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at, 'cut_at', w.cut_at,
    'covered_by', cov.covered_by, 'covered_by_name', cov.covered_by_name, 'covered_from', cov.cover_from,
    'cover_kind', cov.cover_kind, 'cover_note', cov.reason, 'cover_marked_by', cov.actor_name,
    'cover_event', cov.id, 'cover_at', cov.happened_at, 'cover_arrived_at', cva.happened_at,
    'cover_arrival_note', cva.reason, 'cover_no_gps', coalesce(cva.via in ('manual', 'qr'), false), 'cover_needs_arrival', coalesce(cov.needs_arrival, false))
  from public.shifts sh
  -- El turno entero. Llegar, entregar o faltar es de la persona y de su turno, no de cada parte en la que lo dejó un cambio de puesto.
  cross join lateral (select coalesce(min(k.starts_at), sh.starts_at) as starts_at, coalesce(max(k.ends_at), sh.ends_at) as ends_at,
                             case when sh.part_of is null then array[sh.id] else private.shift_parts(sh.id) end as ids,
                             -- Lo que falta se canceló desde esta hora: sin esto, quien nunca llegó saldría con una falta de unos minutos.
                             (select min(c.starts_at) from public.shifts c where c.part_of = sh.part_of and c.cancelled and not sh.cancelled) as cut_at
                        from public.shifts k where k.part_of = sh.part_of and not k.cancelled and not sh.cancelled) w
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = any (w.ids) or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(w.starts_at) and w.ends_at))
     order by case e.via when 'app' then 1 when 'handover' then 2 else 3 end, e.happened_at
     limit 1) arr on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'clock_flag' and e.ref_id = arr.id
     order by e.happened_at limit 1) clk on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'clock_review' and e.ref_id = arr.id
     order by e.happened_at desc limit 1) rv on true
  -- La hora que vale: la del teléfono, salvo que quien revisó haya elegido la del servidor.
  left join lateral (
    select case when rv.decision = 'adjust' then arr.created_at else arr.happened_at end as t) att on true
  left join lateral private.shift_double(coalesce(sh.part_of, sh.id), att.t) dbl on att.t is not null
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = any (w.ids)
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = any (w.ids)
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.event in ('covered', 'cover_ended') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = 'covered') cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = any (w.ids) or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(w.starts_at) and w.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$function$;

CREATE OR REPLACE FUNCTION public.shift_clock_review(p_shift uuid, p_decision text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_st jsonb;
  v_arr uuid;
  v_name text;
  v_role text;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  if p_decision not in ('accept', 'adjust') then
    raise exception 'Decisión no válida.' using errcode = '22023';
  end if;
  select e.id into v_arr from public.shift_events e
   where e.event = 'arrival' and (e.shift_id = any (private.shift_parts(p_shift)) or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
         and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at))
   order by case e.via when 'app' then 1 when 'handover' then 2 else 3 end, e.happened_at limit 1;
  if v_arr is null then
    raise exception 'Este turno no tiene llegada que revisar.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  perform private.shift_apply(p_shift, 'clock_review', 'manual', now(), v_uid,
                              case p_decision when 'accept' then 'Se aceptó la hora del teléfono' else 'Se usó la hora del servidor' end,
                              null, null, null, null, v_name, v_role, p_decision, v_arr);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_clock_review', sh.guard_id,
          v_site.name || ' · ' || case p_decision when 'accept' then 'hora del teléfono aceptada' else 'hora del servidor' end);
end $function$;

CREATE OR REPLACE FUNCTION private.cover_relieved_by(p_event uuid, p_guard uuid, p_post uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((
    select (not coalesce(sh.cancelled, false) or ar.happened_at is not null)
           -- Ya está en el sitio: lo releva quien llega al puesto después que él, a la hora que sea.
           -- Va en camino: lo releva quien sirve de relevo para ese turno (private.is_relief_for), mientras no haya terminado.
       and (ar.happened_at is not null and (p_post is null or private.post_known_since(p_post, p_guard) >= ar.happened_at)
            or (ar.happened_at is not null or sh.ends_at > now())
               and case when p_post is null then private.arrival_from(coalesce(e.cover_from, e.happened_at)) <= now()
                        else private.is_relief_for(p_guard, p_post, coalesce(e.cover_from, e.happened_at), e.happened_at) end
            -- Turno doble: el dueño del turno ya tenía el puesto y lo confirma DESPUÉS del aviso. Si ya lo había confirmado
            -- antes, repetirlo no libera a nadie: cubren a alguien que ya estaba.
            or sh.guard_id = p_guard and sh.starts_at <= now() and not exists (select 1 from public.shift_events a
                 where a.event = 'arrival' and a.shift_id = any (private.shift_parts(e.shift_id)) and a.happened_at <= e.happened_at))
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.id = p_event and e.event = 'covered'), false)
$function$;

CREATE OR REPLACE FUNCTION private.shift_state_name(p_facts jsonb, p_cancelled boolean, p_starts timestamp with time zone, p_ends timestamp with time zone, p_grace integer, p_now timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when coalesce(p_cancelled, false) then 'cancelado'
    -- Se canceló lo que faltaba y nunca llegó: es un turno cancelado, no una falta de unos minutos.
    when p_facts ->> 'cut_at' is not null and p_facts ->> 'server_at' is null and p_facts ->> 'closed_at' is null then 'cancelado'
    when p_facts ->> 'cover_event' is not null then
      case when (p_facts ->> 'cover_needs_arrival')::boolean and p_facts ->> 'cover_arrived_at' is null
           then 'cubierto_camino' else 'cubierto' end
    when p_facts ->> 'server_at' is not null then
      case when (p_facts ->> 'clock_flag')::boolean and not (p_facts ->> 'clock_reviewed')::boolean then 'reloj_revisar'
           when not coalesce((p_facts ->> 'stayed')::boolean, false)
                and (p_facts ->> 'arrived_at')::timestamptz > (p_facts ->> 'scheduled')::timestamptz + make_interval(mins => p_grace) then
             case when p_facts ->> 'seen_at' is not null or p_facts ->> 'via' = 'manual' then 'tarde_visto' else 'tarde' end
           when p_facts ->> 'delivered_at' is not null or p_now > p_ends then 'terminado'
           else 'en_puesto' end
    when p_facts ->> 'closed_at' is not null then
      case p_facts ->> 'closed_outcome' when 'fault' then 'falta' else 'falta_justificada' end
    when p_now < p_starts then 'programado'
    when p_now <= (p_facts ->> 'scheduled')::timestamptz + make_interval(mins => p_grace) then 'esperando'
    when p_now <= (p_facts ->> 'ends_at')::timestamptz then 'sin_llegada'
    else 'ausente' end
$function$;

CREATE OR REPLACE FUNCTION private.late_key(p_shift uuid, p_step text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select md5(coalesce((select s.part_of from public.shifts s where s.id = p_shift), p_shift)::text || '|' || p_step)::uuid $function$;

CREATE OR REPLACE FUNCTION private.start_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh record;
  v_n int;
  v_alerts int := 0;
  v_late int;
  v_try int;
  v_here record;
  v_stay record;
begin
  -- Turno doble: el teléfono avisa al guarda en cuanto empieza el segundo, antes de que venza la tolerancia.
  perform private.push_enqueue(x.guard_id, x.company_id, 'stay_confirm', 'Empezó su siguiente turno',
            'Abra la app y toque "Sigo en el puesto".', 'stay:' || x.id::text, jsonb_build_object('site_id', x.site_id), interval '30 minutes')
     from public.shifts x
    where not x.cancelled and x.starts_at between now() - interval '15 minutes' and now() and x.ends_at > now()
      and exists (select 1 from private.shift_stay(x.id));
  for sh in
    select x.id, x.company_id, x.site_id, x.guard_id, (f.st ->> 'scheduled')::timestamptz as starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     cross join lateral (select private.shift_state(x.id) as st offset 0) f
     where not x.cancelled
       and x.starts_at <= now()
       and x.ends_at > now()
       and f.st ->> 'state' = 'sin_llegada'
     order by x.company_id, x.id
  loop
    -- Cada turno va en su propio bloque: si lo matan por bloqueo se reintenta y no se pierde el aviso ni los demás.
    for v_try in 1..3 loop
      begin
        v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
        -- Turno doble: el guarda de este turno ya tiene el puesto desde el turno anterior.
        select s.* into v_stay from private.shift_stay(sh.id) s;
        perform private.alert_open(
          p_kind => 'no_inicio_turno', p_company_id => sh.company_id, p_site_id => sh.site_id,
          p_post_id => coalesce(v_stay.post_id, private.shift_post(sh.id)), p_guard_id => sh.guard_id, p_source => 'late_start',
          p_source_id => private.late_key(sh.id, 'late'), p_severity => 'orange',
          p_title => 'El guarda no ha iniciado su turno',
          p_detail => sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                private.hora(sh.company_id, sh.starts_at) ||
                case when v_stay.post_id is not null
                     then '. Tenía el puesto desde su turno anterior y no ha tocado "Sigo en el puesto".'
                     else ' y no ha iniciado turno.' end);
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
        -- Está en su puesto y su teléfono reporta: falta su confirmación (la naranja), no un guarda. Sin roja.
        if v_stay.post_id is not null and (v_stay.gone_since is null or v_stay.gone_since > now() - interval '5 minutes') then exit; end if;
        select p.full_name, g.guard_id, g.since, private.is_relief_for(g.guard_id, private.shift_post(sh.id), sh.starts_at) as relief into v_here
          from private.post_guards(private.shift_post(sh.id)) g join public.profiles p on p.id = g.guard_id
         where g.counts order by 4 desc, g.since desc limit 1;
        if v_late >= 30 and not coalesce(v_here.relief, false) then
          perform private.alert_open(
            p_kind => case when v_here.since is null or v_here.guard_id = sh.guard_id then 'puesto_sigue_sin_guarda' else 'relevo_sigue_sin_llegar' end,
            p_company_id => sh.company_id, p_site_id => sh.site_id,
            p_post_id => coalesce(v_stay.post_id, private.shift_post(sh.id)), p_guard_id => sh.guard_id, p_source => 'late_start',
            p_source_id => private.late_key(sh.id, '30'), p_severity => 'red',
            p_title => case when v_here.since is null or v_here.guard_id = sh.guard_id then 'El puesto sigue sin guarda (30 min)'
                       else 'El relevo no llegó (30 min): ' || coalesce(v_here.full_name, 'el guarda anterior') || ' sigue en el puesto' end,
            p_detail => sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                  private.hora(sh.company_id, sh.starts_at) ||
                  -- Turno doble sin confirmar y sin señal: no hay otro a quien esperar, hay que saber si él sigue ahí.
                  case when v_stay.post_id is not null
                       then '. Venía de su turno anterior, no ha tocado "Sigo en el puesto" y su teléfono no reporta desde las '
                            || private.hora(sh.company_id, v_stay.gone_since) || '. Llámelo o mande a alguien.'
                       else '. Confirme si viene o mande a alguien.' end);
          get diagnostics v_n = row_count;
          v_alerts := v_alerts + v_n;
        end if;
        exit;
      exception when deadlock_detected or lock_not_available then
        if v_try = 3 then
          raise warning 'start_tick: el turno % no pudo crear su aviso tras 3 intentos', sh.id;
        else
          perform pg_sleep(0.3 * v_try);
        end if;
      end;
    end loop;
  end loop;
  return jsonb_build_object('late_start_alerts', v_alerts);
end $function$;

CREATE OR REPLACE FUNCTION public.close_shift_absence(p_shift uuid, p_outcome text, p_note text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_gname text;
  v_n int := 0;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  -- Si el aviso nunca se creó (turno muy viejo), se crea para que la falta quede en el expediente.
  perform private.alert_open(
    p_kind => 'no_inicio_turno', p_company_id => sh.company_id, p_site_id => sh.site_id, p_post_id => private.shift_post(sh.id),
    p_guard_id => sh.guard_id, p_source => 'late_start', p_source_id => private.late_key(sh.id, 'late'), p_severity => 'orange',
    p_title => 'El guarda no ha iniciado su turno',
    p_detail => v_site.name || ': ' || coalesce(v_gname, 'El guarda') || ' debía entrar a las ' ||
          private.hora(sh.company_id, (private.shift_facts(sh.id) ->> 'scheduled')::timestamptz) || ' y no inició turno.');
  for r in
    select a.id from public.alerts a
     where a.source = 'late_start' and a.source_id in (private.late_key(sh.id, 'late'), private.late_key(sh.id, '30'))
       and a.case_state <> 'closed'
  loop
    perform public.case_close(r.id, p_outcome, case when p_outcome = 'fault' then 'late' end, p_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.shift_event_snapshot()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  -- En orden fijo de id: dos hechos que tocan los mismos turnos piden los candados en el mismo orden (sin abrazo mortal).
  for v_id in
    select x.id
      from (select new.shift_id as id
            union
            select unnest(private.shift_parts(new.shift_id))
            union
            select s.id from public.shifts s
             where s.guard_id = new.guard_id and s.site_id = new.site_id
               and new.happened_at between private.arrival_from(s.starts_at) and s.ends_at + interval '4 hours'
            union
            select r.shift_id from public.shift_events r where r.id = new.ref_id
            union
            select s.id from public.shift_events r
              join public.shifts s on s.guard_id = r.guard_id and s.site_id = r.site_id
               and r.happened_at between private.arrival_from(s.starts_at) and s.ends_at + interval '4 hours'
             where r.id = new.ref_id) x
     where x.id is not null
     order by x.id
  loop
    perform private.shift_snapshot_refresh(v_id);
  end loop;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.shift_row_snapshot()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- En orden fijo, como private.shift_event_snapshot.
  perform private.shift_snapshot_refresh(p.id) from (select unnest(private.shift_parts(new.id)) as id order by 1) p;
  return null;
end $function$;



CREATE OR REPLACE FUNCTION private.site_punctuality(p_site uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'shift_id', sh.id,
    'name', p.full_name,
    'scheduled', x.st -> 'scheduled',
    'grace', sh.grace_minutes,
    'started_at', x.st -> 'arrived_at',
    'via', x.st -> 'via',
    'arrival_reason', x.st -> 'arrival_reason',
    'late_min', x.st -> 'late_min',
    'seen_by', coalesce(x.st ->> 'seen_by', case when x.st ->> 'via' = 'manual' then x.st ->> 'arrival_by' end),
    'seen_at', coalesce(x.st ->> 'seen_at', case when x.st ->> 'via' = 'manual' then x.st ->> 'arrived_at' end),
    'state', x.st ->> 'state',
    -- ¿Se ofrece "Cubrir turno"? Lo dice la dueña (el turno corre y a su puesto le falta gente).
    'can_cover', private.shift_cover_refusal(sh.id) is null,
    'covered_by', x.st ->> 'covered_by_name',
    'covered_from', x.st -> 'covered_from',
    'cover_note', x.st ->> 'cover_note',
    'cover_kind', x.st ->> 'cover_kind',
    'cover_arrived_at', x.st -> 'cover_arrived_at',
    'cover_at', x.st -> 'cover_at',
    'clock_note', x.st ->> 'clock_note',
    'phone_at', x.st -> 'phone_at',
    'server_at', x.st -> 'server_at',
    'closed_outcome', x.st -> 'closed_outcome',
    'status', case x.st ->> 'state'
      when 'esperando' then 'waiting'
      when 'programado' then 'waiting'
      when 'sin_llegada' then 'missing'
      when 'ausente' then 'missing'
      when 'tarde' then 'late'
      when 'tarde_visto' then 'late_seen'
      when 'falta' then 'closed'
      when 'falta_justificada' then 'closed'
      when 'cubierto' then 'covered'
      when 'cubierto_camino' then 'covered_way'
      when 'reloj_revisar' then 'clock'
      else 'on_time' end)
  from (select s0.id, s0.starts_at, s0.grace_minutes, s0.guard_id
          from public.shifts s0
         where s0.site_id = p_site and not coalesce(s0.cancelled, false)
           and s0.starts_at <= now() and (s0.ends_at > now() or s0.starts_at > now() - interval '24 hours')
         order by (s0.ends_at > now()) desc, s0.starts_at desc
         limit 1) sh
  left join public.profiles p on p.id = sh.guard_id
  -- "offset 0" evita que la base copie la llamada en cada columna que usa x.st (eran ~19 cálculos del estado por consulta).
  cross join lateral (select private.shift_state(sh.id) as st offset 0) x
$function$;

-- ¿Este turno viene de otro puesto? Solo si no es la primera parte.
create function private.shift_moved(p_shift uuid) returns boolean language sql stable security definer set search_path to '' as $f$
  select coalesce((select s.part_of <> s.id from public.shifts s where s.id = p_shift), false)
$f$;
-- ¿A este guarda le cambiaron el puesto y ya no le toca este? Entonces no lo dejó sin entregar: quien manda se lo cambió.
create function private.moved_from_post(p_guard uuid, p_post uuid) returns boolean language sql stable security definer set search_path to '' as $f$
  select exists (select 1 from public.shifts n join public.shifts o on o.part_of = n.part_of and o.starts_at < n.starts_at
                  where n.guard_id = p_guard and not n.cancelled and n.starts_at <= now() and n.ends_at > now() and o.post_id = p_post and n.post_id <> p_post)
$f$;


CREATE OR REPLACE FUNCTION private.post_need(p_post uuid, p_ask text DEFAULT 'alert'::text)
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
                                                         and (not sh.cancelled or sh.is_cover)));
  needs := needs or tells;
  if not needs then return next; return; end if;
  reason := x.why;  -- vacío: nunca entró nadie y no tiene turno cargado
  -- A qué hora le toca el rojo: a los 5 min de quedar solo. Al que se fue sin entregar o ya no responde por el puesto no se le suman:
  -- private.post_people ya esperó para decirlo. De aquí salen la hora de la alerta y la de la pantalla.
  -- Si eso se supo tarde (sin señal), los 5 min corren desde que se supo: el dato del relevo puede venir detrás.
  -- De quien cubría no: que se fue se supo por su teléfono, y private.post_people ya esperó.
  v_red := case when x.why in ('gone', 'ended') then x.at
                when x.why = 'cover' then x.at + interval '5 minutes'
                else greatest(x.at, (select max(s.known_end) from public.post_stays s where s.post_id = p_post and s.guard_id = x.who and s.ended_at = x.at)) + interval '5 minutes' end;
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
    detail := p.name || ': ' || case when private.moved_from_post(x.who, p_post) then coalesce(v_who, 'el guarda') || ' salió porque lo cambiaron de puesto: ' else '' end || 'se entregó a las ' || private.hora(p.company_id, x.at) || ' y nadie lo ha recibido.';
  elsif x.why = 'never' then
    key := md5(x.ref::text || '|never')::uuid;
    detail := p.name || ': ' || case when private.shift_moved(x.shift) then coalesce(v_who, 'el guarda') || ' tiene que pasarse a este puesto desde las ' || private.hora(p.company_id, x.at) || ' y todavía no lo recibe.'
                              else 'el turno empezó a las ' || private.hora(p.company_id, x.at) || ' y nadie ha recibido el puesto.' end;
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
end $function$;

CREATE OR REPLACE FUNCTION private.post_people(p_post uuid)
 RETURNS TABLE(reception_id uuid, guard_id uuid, since timestamp with time zone, ends_at timestamp with time zone, scheduled boolean, stale boolean, gone_since timestamp with time zone, counts boolean, outside boolean, held_since timestamp with time zone, event_id uuid, shift_id uuid, cover_until timestamp with time zone, gone_at timestamp with time zone, inside_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return query
  -- La ÚNICA respuesta a "¿quién está en este puesto?". Quién lo tiene o lo cubre sale de public.post_stays; aquí se le suma si sigue ahí.
  -- Se calculan una sola vez: sin esto cada columna que los nombra vuelve a armar y a correr sus subconsultas.
  with o as materialized (
    select s.reception_id, s.guard_id, s.since, s.site_id, coalesce(sp.shift_hours, 12) as shift_hours,
           -- Desde cuándo lo tiene sin soltarlo: volver a recibirlo no empieza de cero.
           (select min(r.since) from public.post_stays r
             where r.post_id = p_post and r.guard_id = s.guard_id and r.reception_id is not null and r.since <= s.since
               and not exists (select 1 from public.post_stays z where z.post_id = p_post and z.guard_id = s.guard_id and z.reception_id is not null
                                  and z.since >= r.since and z.since < s.since and z.reason is distinct from 'renewed')) as held_since
      from public.post_stays s join public.site_posts sp on sp.id = s.post_id
     where s.post_id = p_post and s.ended_at is null and s.reception_id is not null
  ), e as materialized (
    select o.*,
           exists (select 1 from public.shifts x
                    where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
                      and (x.post_id is null or x.post_id = p_post) and x.starts_at <= now() and x.ends_at > now())
           -- Le cambiaron el puesto y todavía no se pasa: su turno sigue y este lo tiene él hasta que reciba el otro.
           or private.moved_from_post(o.guard_id, p_post) as in_shift,
           (select w.ends_at from public.shifts x
             cross join lateral (select coalesce(max(k.ends_at), x.ends_at) as ends_at from public.shifts k where k.part_of = x.part_of and not k.cancelled) w
             where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
               and (x.post_id is null or x.post_id = p_post) and x.ends_at <= now() and w.ends_at <= now() and w.ends_at > o.held_since
             order by w.ends_at desc limit 1) as shift_end,
           -- Llegó antes de su hora: su turno todavía no empieza.
           exists (select 1 from public.shifts x
                    where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
                      and (x.post_id is null or x.post_id = p_post) and x.starts_at > now() and private.arrival_from(x.starts_at) <= o.since) as early,
           (select case when g.outside_since is not null then g.outside_since
                        when g.last_beat_at < now() - interval '5 minutes' then g.last_beat_at end
              from public.guard_presence g where g.guard_id = o.guard_id and g.site_id = o.site_id) as away_since,
           exists (select 1 from public.guard_presence g where g.guard_id = o.guard_id and g.site_id = o.site_id) as has_presence,
           exists (select 1 from public.guard_presence g where g.guard_id = o.guard_id and g.site_id = o.site_id and g.outside_since is not null) as outside,
           -- Salió sin entregar y sigue fuera (R19, H5): pasó el tiempo rojo de "fuera del puesto" de ese sitio, y su teléfono lo confirmó
           -- hasta un latido antes. Si calló antes no se sabe si volvió: lo sigue "Sin señales".
           exists (select 1 from public.guard_presence g cross join lateral private.presence_rule('outside', o.site_id) l
                    where g.guard_id = o.guard_id and g.site_id = o.site_id and g.outside_since is not null and l.enabled
                      and greatest(g.outside_since, o.since) + make_interval(secs => l.red_s) <= now()
                      and g.last_beat_at >= greatest(g.outside_since, o.since) + make_interval(secs => l.red_s - private.beat_seconds())) as walked_out
      from o
  ), f0 as (
    select e.reception_id, e.guard_id, e.since,
           case when e.in_shift then null
                when e.early and (e.shift_end is null or e.shift_end <= e.since) then null
                when e.shift_end is not null then e.shift_end
                else e.held_since + make_interval(hours => e.shift_hours) end as ends_at,
           (not e.in_shift and e.shift_end is not null and not (e.early and e.shift_end <= e.since)) as scheduled,
           e.has_presence, e.away_since as away, e.outside, e.walked_out, e.held_since
      from e
  ), f as (
    select g0.*, (g0.ends_at <= now() - interval '30 minutes' and g0.gone_since <= now() - interval '30 minutes') is true as stale
      from (select f0.*, case when f0.has_presence then f0.away when f0.ends_at <= now() then f0.since end as gone_since from f0) g0
  ), k as (
    -- Quien cubre y ya llegó. No depende de que después le cambien el puesto al turno: está donde llegó.
    select s.cover_event as event_id, e.shift_id, s.site_id, s.guard_id as user_id, a.happened_at as since, sh.ends_at, e.cover_kind = 'guard' as sent
      from public.post_stays s
      join public.shift_events e on e.id = s.cover_event
      join public.shifts sh on sh.id = e.shift_id
      join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where s.post_id = p_post and s.ended_at is null and s.cover_event is not null
  ), c as (
    select k.*, g.left_at,
           -- Desde cuándo está comprobado que se fue. El guarda enviado que tiene recibido un puesto de otro sitio reporta para ese: aquí no
           -- cuenta, como hoy, pero no hay con qué afirmar que se fue ni se le termina la cobertura.
           case when not (k.sent and exists (select 1 from public.post_stays r where r.guard_id = k.user_id and r.reception_id is not null
                                                and r.ended_at is null and r.site_id <> k.site_id)) then g.gone_at end as gone_at,
           coalesce(f.outside_since, f.last_fix_at) as inside_at  -- la última vez que se supo que estaba adentro
      from k
      join public.profiles p on p.id = k.user_id
    -- El guarda enviado reporta como guarda; el supervisor y el administrador, por su propio latido.
    left join lateral (
      select c.last_fix_at, c.outside_since, c.by_phone from private.cover_presence c
       where not k.sent and c.user_id = k.user_id and c.site_id = k.site_id and c.last_fix_at >= k.since
      union all
      select greatest(b.last_beat_at, k.since), case when b.last_beat_at >= k.since then b.outside_since end, true
        from (select 1) o left join public.guard_presence b on b.guard_id = k.user_id and b.site_id = k.site_id
       where k.sent) f on true
    cross join lateral private.presence_rule('silent', k.site_id) l
    left join lateral (
      select v.left_at, v.gone_at from (values
        (1, not p.active, coalesce(f.last_fix_at, k.since), coalesce(f.last_fix_at, k.since)),
        (2, f.outside_since is not null, f.outside_since, f.outside_since),
        (3, f.by_phone and f.last_fix_at <= now() - make_interval(secs => l.red_s), f.last_fix_at, f.last_fix_at + make_interval(secs => l.red_s)),
        (4, k.ends_at <= now() and coalesce(f.last_fix_at, k.since) <= now() - interval '5 minutes',
            greatest(k.ends_at + interval '5 minutes', f.last_fix_at), greatest(k.ends_at, f.last_fix_at) + interval '5 minutes')
      ) v(ord, applies, left_at, gone_at) where v.applies order by v.ord limit 1) g on true
  )
  select f.reception_id, f.guard_id, f.since, f.ends_at, f.scheduled, f.stale, f.gone_since,
         not ((f.ends_at is not null and f.ends_at <= now())
              and f.gone_since is not null and f.gone_since <= now() - interval '5 minutes')
         and not f.walked_out,
         f.outside, f.held_since, null::uuid, null::uuid, null::timestamptz, null::timestamptz, null::timestamptz
    from f
  union all
  select null, c.user_id, c.since, null, false, false, c.left_at,
         c.left_at is null or c.left_at > now() - interval '5 minutes', false, null, c.event_id, c.shift_id, c.ends_at, c.gone_at, c.inside_at
    from c
   order by 3 desc, 1 desc nulls last;
end $function$;

CREATE OR REPLACE FUNCTION private.relief_check(p_post uuid)
 RETURNS TABLE(guard_id uuid, received_at timestamp with time zone, shift_id uuid, ends_at timestamp with time zone, next_guard_id uuid, next_shift_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site uuid;
  l record;
  s record;
  n record;
begin
  select sp.site_id into v_site from public.site_posts sp where sp.id = p_post and sp.active;
  if v_site is null then return; end if;
  select g.guard_id as actor_id, g.since as created_at, g.ends_at into l from private.post_people(p_post) g where g.reception_id is not null order by g.since desc limit 1;
  if not found then return; end if;
  -- Sigue en su turno: no hay relevo pendiente. Hasta cuándo le toca lo dice private.post_people.
  if l.ends_at is null then return; end if;
  select x.id, x.ends_at into s from public.shifts x
   where x.guard_id = l.actor_id and x.site_id = v_site and not x.cancelled
     and (x.post_id is null or x.post_id = p_post)
     and x.ends_at <= now()
     and x.ends_at > l.created_at
   order by x.ends_at desc limit 1;
  if not found then return; end if;
  if private.shift_double_gap(l.actor_id, p_post, s.ends_at) then return; end if;
  select x.id, x.guard_id into n from public.shifts x
   where x.site_id = v_site and not x.cancelled and x.guard_id is distinct from l.actor_id
     and (x.post_id is null or x.post_id = p_post)
     and x.starts_at between s.ends_at - interval '3 hours' and s.ends_at + interval '3 hours'
   order by abs(extract(epoch from x.starts_at - s.ends_at)) limit 1;
  return query select l.actor_id, l.created_at, s.id, s.ends_at, n.guard_id, n.id;
end $function$;

CREATE OR REPLACE FUNCTION private.submit_handover_do(p_post_id uuid, p_kind text, p_items jsonb, p_note text, p_device_id uuid, p_shift_id uuid, p_orders_seen boolean, p_lat double precision, p_lng double precision, p_client_id uuid, p_at timestamp with time zone, p_offline boolean)
 RETURNS TABLE(r_id uuid, r_result text, r_severity text, r_detail text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_post public.site_posts%rowtype;
  v_site public.sites%rowtype;
  v_prev public.post_handovers%rowtype;
  v_last record;
  v_compare uuid;
  v_related uuid;
  v_no_delivery boolean := false;
  v_id uuid;
  v_expected int;
  v_given int;
  rec record;
  v_status text;
  v_counted int;
  v_note text;
  v_exp_status text;
  v_exp_count int;
  v_base int;
  v_worse boolean;
  v_diff boolean;
  v_item_sev text;
  v_sev text;
  v_mismatch boolean := false;
  v_issues boolean := false;
  v_weapon boolean := false;
  v_license boolean;
  v_lines text[] := '{}';
  v_desc text;
  v_title text;
  v_kind text;
  v_result text;
begin
  if p_kind is null or p_kind not in ('delivery', 'reception', 'inventory') then
    raise exception 'tipo de acta inválido' using errcode = '22023';
  end if;
  -- Un acta a la vez por puesto.
  perform private.post_move_lock(v_uid, array[p_post_id]);
  select * into v_post from public.site_posts where id = p_post_id and active;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception '%', private.site_not_yours(v_uid, v_site.id) using errcode = '42501';
    end if;
  elsif not coalesce(private.is_admin_of(v_site.company_id)
                     or (v_role = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = v_site.id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  if p_shift_id is not null and not exists (
       select 1 from public.shifts s where s.id = p_shift_id and s.site_id = v_site.id and s.guard_id = v_uid) then
    raise exception 'turno inválido' using errcode = '22023';
  end if;

  -- Cada implemento activo del puesto debe venir exactamente una vez.
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'lista de implementos inválida' using errcode = '22023';
  end if;
  select count(*) into v_expected from public.site_implements where post_id = p_post_id and active;
  select count(distinct si.id) into v_given
    from jsonb_array_elements(p_items) as x(item)
    join public.site_implements si
      on si.id = private.try_uuid(x.item ->> 'implement_id') and si.post_id = p_post_id and si.active;
  if v_given <> v_expected or jsonb_array_length(p_items) <> v_expected then
    raise exception 'la lista de implementos está incompleta o no corresponde al puesto' using errcode = '22023';
  end if;

  -- ¿Contra qué se compara una recepción?
  if p_kind = 'reception' and v_post.guards_on_duty > 1 then
    -- Cupo mayor a 1: si ya lo tiene, nada; si está lleno, reemplaza al que lleva más tiempo (sin entrega);
    -- si hay lugar libre, se compara con la última entrega del puesto.
    if exists (select 1 from private.post_people(p_post_id) oc where oc.reception_id is not null and oc.guard_id = v_uid) then
      null;
    elsif (select count(*) from private.post_people(p_post_id) oc where oc.reception_id is not null and oc.guard_id <> v_uid)
          >= v_post.guards_on_duty then
      v_no_delivery := true;
      select oc.guard_id into v_related from (select * from private.post_people(p_post_id) where reception_id is not null) oc
       where oc.guard_id <> v_uid order by oc.since asc limit 1;
    else
      select * into v_prev from public.post_handovers
       where post_id = p_post_id and kind in ('delivery', 'inventory') and created_at > now() - interval '15 days'
       order by created_at desc, id desc limit 1;
      if found then
        v_compare := v_prev.id;
        v_related := v_prev.actor_id;
      end if;
    end if;
  end if;
  if p_kind = 'reception' and v_post.guards_on_duty = 1 then
    -- A quién releva, y si le entregó, lo dice quién está y quién fue el último, no el último papel que entró: la entrega de quien ya no lo tenía no cuenta.
    select 'holds' as why, g.guard_id, g.since as at, null::uuid as ref, g.outside and not g.counts as gone into v_last from private.post_people(p_post_id) g where g.reception_id is not null;
    if not found then
      select l.why, l.guard_id, l.at, l.ref, false as gone into v_last from (select true as covers union all select false) c cross join lateral private.post_last_out(p_post_id, c.covers) l
       where l.why <> 'cover' order by c.covers desc limit 1;  -- quien cubrió y se fue sin firmar no debe una entrega: cuenta el de antes
    end if;
    -- Si otro ya lo recibió después, esta acta entró tarde y no releva a nadie.
    if not exists (select 1 from private.post_taken_after(p_post_id, v_uid, coalesce(p_at, clock_timestamp()))) then
      v_no_delivery := coalesce(v_last.why <> 'delivered' and v_last.guard_id <> v_uid and (v_last.gone or not private.moved_from_post(v_last.guard_id, p_post_id)), false);  -- a quien cambiaron de puesto no se le reclama, salvo que se haya ido del sitio
      -- Se compara con lo último que se dijo de los implementos desde entonces: su entrega, o un inventario.
      select h.id, h.actor_id into v_compare, v_related from public.post_handovers h
       where h.post_id = p_post_id and (h.id = v_last.ref and v_last.why = 'delivered'
              or h.kind = 'inventory' and (v_last.at is null or coalesce(h.happened_at, h.created_at) >= v_last.at))
       order by coalesce(h.happened_at, h.created_at) desc, h.id = v_last.ref, h.id desc limit 1;
      if v_no_delivery then v_related := v_last.guard_id; end if;
    end if;
  end if;

  perform set_config('app.in_handover', 'on', true);

  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, shift_id, device_id,
                                     compared_to, orders_seen_at, note, lat, lng, created_at,
                                     client_id, happened_at, offline)
  values (v_site.company_id, v_site.id, p_post_id, p_kind, v_uid, p_shift_id, p_device_id, v_compare,
          case when p_orders_seen then coalesce(v_post.orders_updated_at, now()) end,
          left(private.norm_text(p_note), 1000), p_lat, p_lng, clock_timestamp(),
          p_client_id, p_at, p_offline)
  returning id into v_id;

  for rec in
    select si.id, si.status as cur_status, si.quantity, si.last_counted, si.label, si.serial,
           t.name as type_name, t.severity as type_sev, t.tracking, t.needs_weapon_license,
           x.item
    from public.site_implements si
    join public.implement_types t on t.id = si.type_id
    join jsonb_array_elements(p_items) as x(item) on private.try_uuid(x.item ->> 'implement_id') = si.id
    where si.post_id = p_post_id and si.active
    order by t.sort_order, t.name, si.label
  loop
    v_status := rec.item ->> 'status';
    if v_status is null or v_status not in ('ok', 'damaged', 'missing') then
      raise exception 'marca el estado de %', rec.type_name using errcode = '22023';
    end if;
    v_counted := null;
    if rec.tracking = 'count' then
      begin
        v_counted := (rec.item ->> 'counted')::int;
      exception when others then
        v_counted := null;
      end;
      if v_counted is null or v_counted not between 0 and 10000 then
        raise exception 'escribe cuántas unidades de % hay', rec.type_name using errcode = '22023';
      end if;
      if v_counted < rec.quantity then
        v_status := 'missing';          -- faltan unidades
      end if;
    end if;
    v_note := left(private.norm_text(rec.item ->> 'note'), 300);

    v_exp_status := null;
    v_exp_count := null;
    if v_compare is not null then
      select hi.status, hi.counted into v_exp_status, v_exp_count
        from public.post_handover_items hi
       where hi.handover_id = v_compare and hi.implement_id = rec.id;
    end if;

    insert into public.post_handover_items (handover_id, implement_id, status, counted, note,
                                            expected_status, expected_count)
    values (v_id, rec.id, v_status, v_counted, v_note, v_exp_status, v_exp_count);

    -- ¿Empeoró respecto a lo último que se sabía?
    v_base := least(coalesce(rec.last_counted, rec.quantity), rec.quantity);
    v_worse := private.status_rank(v_status) > private.status_rank(rec.cur_status)
               or (rec.tracking = 'count' and v_counted < v_base);
    -- ¿No cuadra con la entrega?
    v_diff := v_exp_status is not null and (
                private.status_rank(v_status) > private.status_rank(v_exp_status)
                or (rec.tracking = 'count' and v_exp_count is not null and v_counted < v_exp_count));

    v_item_sev := null;
    if v_worse then
      v_item_sev := case when v_status = 'missing' then rec.type_sev else private.sev_down(rec.type_sev) end;
    end if;
    if v_diff then
      v_mismatch := true;
      v_item_sev := private.sev_max(v_item_sev, 'orange');
      if v_status = 'missing' then
        v_item_sev := private.sev_max(v_item_sev, rec.type_sev);
      end if;
    end if;
    if v_status <> 'ok' then
      v_issues := true;
    end if;
    -- Recibe arma o munición (aunque sea incompleta).
    if rec.needs_weapon_license and (v_status <> 'missing' or coalesce(v_counted, 0) > 0) then
      v_weapon := true;
    end if;

    if v_item_sev is not null then
      v_sev := private.sev_max(v_sev, v_item_sev);
      v_desc := rec.type_name || coalesce(' ' || rec.label, '') || coalesce(' (serie ' || rec.serial || ')', '');
      v_lines := v_lines || (
        v_desc || ': '
        || case v_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
        || case when rec.tracking = 'count' then ' (' || v_counted || ' de ' || rec.quantity || ')' else '' end
        || case when v_diff then ' · la entrega decía '
                  || case v_exp_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
                  || case when v_exp_count is not null then ' (' || v_exp_count || ')' else '' end
                else '' end
        || coalesce(' — ' || v_note, ''));
    end if;

    update public.site_implements
       set status = v_status, status_note = v_note, status_at = now(),
           last_counted = coalesce(v_counted, last_counted)
     where id = rec.id
       and not exists (select 1 from public.post_handovers h where h.post_id = p_post_id and h.id <> v_id and coalesce(h.happened_at, h.created_at) > p_at)  -- un acta que entra tarde no pisa lo que se dijo después
       and (status is distinct from v_status or status_note is distinct from v_note
            or (v_counted is not null and last_counted is distinct from v_counted));
  end loop;

  if v_no_delivery then
    v_sev := private.sev_max(v_sev, 'orange');
    v_lines := array_prepend('El turno anterior no entregó el puesto', v_lines);
  end if;
  if p_kind = 'reception' and v_weapon then
    select exists (
      select 1 from public.documents d
      join public.document_types t on t.id = d.type_id
      where d.profile_id = v_uid and t.key = 'weapon_license' and d.expires_on >= current_date)
    into v_license;
    if not v_license then
      v_sev := 'red';
      v_lines := array_prepend('Recibió un arma sin licencia de portación vigente', v_lines);
    end if;
  end if;

  v_result := case when v_mismatch then 'mismatch' when v_issues then 'issues' else 'ok' end;
  update public.post_handovers set result = v_result, severity = v_sev where id = v_id;

  if v_sev is not null then
    select t.kind, t.title into v_kind, v_title from (values
      (1, v_license is false, 'arma_sin_licencia', 'Arma sin licencia vigente'),
      (2, v_mismatch, 'relevo_no_cuadra', 'El relevo no cuadra'),
      (3, v_no_delivery, 'relevo_sin_entrega', 'Relevo sin entrega'),
      (4, p_kind = 'delivery', 'entrega_con_novedades', 'Entrega con novedades'),
      (5, p_kind = 'inventory', 'inventario_con_novedades', 'Inventario con novedades'),
      (6, true, 'recepcion_con_novedades', 'Recepción con novedades')) t(ord, applies, kind, title) where t.applies order by t.ord limit 1;
    perform private.alert_open(
      p_kind => v_kind, p_company_id => v_site.company_id, p_site_id => v_site.id, p_post_id => p_post_id,
      p_guard_id => case when v_role = 'guard' then v_uid end, p_related_guard_id => v_related, p_source => 'handover',
      p_source_id => v_id, p_severity => v_sev, p_title => v_title || ' · ' || v_post.name,
      p_detail => array_to_string(v_lines, E'\n'), p_repeat_fails => true);
  end if;

  perform set_config('app.in_handover', 'off', true);
  return query select v_id, v_result, v_sev, nullif(array_to_string(v_lines, E'\n'), '');
end $function$;

CREATE OR REPLACE FUNCTION private.cover_now(p_shift uuid, p_user uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- Quien cubre ese turno, ¿ya está en el puesto o va en camino? Lo dicen las dueñas de cada pregunta; si no es ninguna, ya terminó de cubrir.
  select case when exists (select 1 from private.post_people(q.post) g where g.guard_id = p_user and g.counts) then 'there'
              when exists (select 1 from public.shifts s cross join lateral private.post_on_way(s.site_id, q.post) w where s.id = p_shift and w.user_id = p_user) then 'coming' end
    from (select private.shift_post(p_shift) as post) q
$function$;

CREATE OR REPLACE FUNCTION private.shift_move_block(p_shift uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- ¿Por qué no se le puede cambiar ahora el puesto a la persona de este turno? Vacío: sí se puede.
-- Una sola respuesta para el que se mueve y para aquel con quien se intercambia.
declare sh public.shifts%rowtype; f jsonb; v_name text; v_post text; v_cov uuid; v_now text; v_otra uuid; v_left text;
begin
  select * into sh from public.shifts where id = p_shift;
  if sh.starts_at > now() then return null; end if;
  f := private.shift_facts(p_shift);
  select full_name into v_name from public.profiles where id = sh.guard_id;
  select name into v_post from public.site_posts where id = private.shift_post(p_shift);
  v_cov := (f ->> 'covered_by')::uuid;
  v_now := private.cover_now(p_shift, v_cov);
  v_otra := (private.guard_covering(sh.guard_id) ->> 'shift_id')::uuid;
  -- El puesto que todavía tiene a su nombre aunque está comprobado que se fue. Puede no ser el de su turno: quizá se lo cambiaron y no alcanzó a pasarse.
  select h.post_name into v_left from private.guard_post_held(sh.guard_id, sh.site_id) h cross join lateral private.post_people(h.post_id) g where g.guard_id = sh.guard_id and g.outside and not g.counts limit 1;
  return case
    when v_cov <> sh.guard_id and v_now = 'there' then format('A %s lo está cubriendo %s en %s. Se puede cambiar cuando %1$s reciba el puesto.', v_name, f ->> 'covered_by_name', v_post)
    when v_cov <> sh.guard_id and v_now = 'coming' then format('%2$s va en camino a cubrir a %1$s en %3$s. Se puede cambiar cuando %1$s reciba el puesto.', v_name, f ->> 'covered_by_name', v_post)
    when v_cov = sh.guard_id and v_now = 'coming' then format('%s todavía va en camino a %s. Se puede cambiar cuando llegue.', v_name, v_post)
    when v_otra <> p_shift and private.cover_now(v_otra, sh.guard_id) is not null then
      format('%s está cubriendo %s. Se puede cambiar cuando quede libre.', v_name, (select sp.name from public.site_posts sp where sp.id = private.shift_post(v_otra)))
    when f ->> 'closed_at' is not null and f ->> 'server_at' is null then format('Ya se anotó que %s no vino a este turno. Para lo que falta, mande a otro guarda a cubrir %s.', v_name, v_post)
    when v_left is not null then format('%s salió del sitio sin entregar %s. Llámelo o mande a otro guarda a cubrirlo. Se puede cambiar cuando vuelva.', v_name, v_left)
    when f ->> 'delivered_at' is not null and not exists (select 1 from private.guard_post_held(sh.guard_id, sh.site_id)) then
      format('%s ya entregó %s y salió. Para lo que falta, mande a otro guarda a cubrirlo.', v_name, v_post) end;
end $function$;

-- Cambia a un guarda de puesto, o intercambia a dos. Es la única que lo hace.
CREATE OR REPLACE FUNCTION public.post_move(p_shift uuid, p_post uuid, p_swap boolean DEFAULT false, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid()); sh public.shifts%rowtype; x public.shifts%rowtype; st public.sites%rowtype;
  v_name text; v_other text; v_from text; v_to text; v_actor text; v_here boolean; v_ids uuid[]; v_t0 timestamptz; v_text text; v_how text; v_no text; v_note text := nullif(left(btrim(coalesce(p_note, '')), 300), '');
begin
  select * into sh from public.shifts where id = p_shift;
  select * into st from public.sites where id = sh.site_id and active;
  if st.id is null or not private.can_assign_post(st.id) then
    raise exception 'Usted no puede cambiar puestos en este sitio. Pídaselo al supervisor del sitio o a la administración.' using errcode = '42501';
  end if;
  perform private.cover_lock(st.id);
  -- El turno para escribir turnos se pide aquí, antes de leer de quién es cada puesto: así lo que se lee ya no cambia.
  perform private.shift_write_lock(st.company_id);
  -- Si otra persona lo cambió mientras tanto, lo que se mueve es la última parte de su turno, no la que mostraba esta pantalla.
  select s.* into sh from public.shifts s where s.id = (select k.id from unnest(private.shift_parts(p_shift)) with ordinality k(id, n) order by k.n desc limit 1);
  select full_name into v_name from public.profiles where id = sh.guard_id;
  if sh.cancelled or sh.ends_at <= now() then raise exception 'El turno de % ya terminó. Cárguele uno nuevo.', v_name using errcode = '22023'; end if;
  select sp.name into v_to from public.site_posts sp where sp.id = p_post and sp.site_id = st.id and sp.active;
  if v_to is null then raise exception 'Ese puesto no es de este sitio o está apagado. Escoja uno de la lista.' using errcode = '22023'; end if;
  select sp.name into v_from from public.site_posts sp where sp.id = private.shift_post(sh.id);
  if private.shift_post(sh.id) = p_post then raise exception '% ya está asignado a %.', v_name, v_to using errcode = '22023'; end if;

  v_no := private.shift_move_block(sh.id);
  if v_no is not null then raise exception '%', v_no using errcode = '22023'; end if;

  -- ¿De quién es el puesto nuevo desde ese momento? Lo que ya terminó no cuenta. Si esperó a que otra persona terminara un cambio en este
  -- sitio, el suyo empieza donde quedó ese: su propia hora es la de cuando tocó, y es anterior.
  v_t0 := greatest(sh.starts_at, now(), (select max(k.starts_at) from public.shifts k where k.site_id = st.id and k.part_of <> k.id and k.starts_at <= clock_timestamp()));
  select * into x from public.shifts s where s.post_id = p_post and not s.cancelled and s.id <> sh.id and s.starts_at <= v_t0 and s.ends_at > v_t0 order by s.is_cover limit 1;
  if x.id is null then
    v_how := 'moved';
    v_ids := private.shifts_to_post(array[sh.id], array[p_post], v_t0);
  else
    select full_name into v_other from public.profiles where id = x.guard_id;
    v_no := private.shift_move_block(x.id);
    if v_no is not null then raise exception '% no se puede intercambiar ahora. %', v_to, v_no using errcode = '22023'; end if;
    v_here := x.starts_at > now() or exists (select 1 from private.post_people(p_post) g where g.guard_id = x.guard_id and g.counts);
    if not p_swap then
      raise exception '%', case when v_here then v_to || ' es de ' || v_other || ' a esa hora. ¿Los intercambia?'
        else v_to || ' es de ' || v_other || ', que todavía no llega. ¿Los intercambia? A ' || v_other || ' le tocaría ' || v_from || ', que queda sin guarda hasta que llegue.' end using errcode = 'PM001', hint = 'swap';
    end if;
    v_how := 'swapped';
    v_ids := private.shifts_to_post(array[sh.id, x.id], array[p_post, private.shift_post(sh.id)], v_t0);
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  v_text := coalesce(v_actor, 'La administración') || case v_how when 'swapped' then ' intercambió a ' || v_name || ' (' || v_from || ') y ' || v_other || ' (' || v_to || ')'
                                                                 else ' pasó a ' || v_name || ' de ' || v_from || ' a ' || v_to end || coalesce('. Motivo: ' || v_note, '');
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), st.company_id, st.id, p_post, v_uid, v_actor, private.alert_role_label(private.acting_role(st.id)), 'relevo', v_text, now());
  insert into public.audit_log (company_id, actor, action, target_user, detail) values (st.company_id, v_uid, 'post_moved', sh.guard_id, st.name || ' · ' || v_text);
  perform private.push_enqueue(q.g, st.company_id, 'alert', left('Su puesto ahora es ' || q.p, 120),
      coalesce(v_actor, 'La administración') || ' lo pasó de ' || q.f || ' a ' || q.p || case when v_t0 <= now() then '. Abra la app y toque «Cambiar a ' || q.p || '».' else ' desde las ' || private.hora(st.company_id, v_t0) || '.' end,
      'post_move:' || q.s || ':' || extract(epoch from clock_timestamp())::bigint, jsonb_build_object('site_id', st.id, 'shift_id', q.s), interval '12 hours')
      from (values (sh.guard_id, v_to, v_from, v_ids[1]), (case when v_how = 'swapped' then x.guard_id end, v_from, v_to, v_ids[2])) q(g, p, f, s) where q.g is not null;
  return jsonb_build_object('how', v_how, 'shift', v_ids[1], 'text', v_text, 'leaves_empty', case when v_how = 'swapped' then null else v_from end,
    -- A qué hora suena el puesto nuevo si no lo recibe. Nulo si ya hay quien lo tenga.
    'rings_at', (select e.alert_at from private.post_empty(p_post) e));
exception when exclusion_violation then
  raise exception 'No se puede: en ese rato uno de los dos puestos ya tiene el turno de otro guarda. Revise los turnos de % y %.', v_from, v_to using errcode = '22023';
end $function$;

CREATE OR REPLACE FUNCTION public.guard_context()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_me public.profiles%rowtype;
begin
  select * into v_me from public.profiles where id = v_uid and active and role = 'guard';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'server_time', now(), 'duty', (select d || jsonb_build_object('stale', d -> 'let_go') from private.guard_duty_now(v_uid) d), 'duty_lost', private.guard_duty_lost(v_uid), 'covering', private.guard_covering(v_uid),
    'guard', jsonb_build_object('id', v_me.id, 'name', v_me.full_name, 'phone', v_me.phone,
                                'avatar_path', v_me.avatar_path),
    'company', (select jsonb_build_object('id', c.id, 'name', c.name, 'code', c.code,
                                          'face_required', c.face_required)
                from public.companies c where c.id = v_me.company_id),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object(
        'site_id', s.id, 'name', s.name, 'address', s.address,
        'lat', s.lat, 'lng', s.lng, 'radius_m', s.radius_m,
        'visitor_control', s.visitor_control, 'rounds_required', s.rounds_required,
        'vehicle_doc_rule', s.vehicle_doc_rule, 'entry_mode', s.entry_mode,
        'site_mode', s.site_mode,
        'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'label', u.label) order by u.sort_order), '[]'::jsonb)
                  from public.site_units u where u.site_id = s.id and u.active),
        'emergency', (select coalesce(jsonb_agg(jsonb_build_object('kind', en.kind, 'label', en.label, 'phone', en.phone)
                       order by en.sort_order), '[]'::jsonb)
                      from public.site_emergency_numbers en where en.site_id = s.id and en.active),
        'sms_contacts', (select coalesce(jsonb_agg(jsonb_build_object('name', c.full_name, 'phone', c.phone, 'wave', c.wave)
                          order by c.wave, c.full_name), '[]'::jsonb)
                         from (select sp.full_name, sp.phone, 1 as wave
                                 from public.supervisor_sites ss2
                                 join public.profiles sp on sp.id = ss2.supervisor_id and sp.active and sp.role = 'supervisor'
                                where ss2.site_id = s.id and sp.phone is not null
                               union all select mo.full_name, mo.phone, 1
                                 from public.profiles mo
                                where mo.company_id = s.company_id and mo.active and mo.role = 'monitoreo'
                                  and mo.phone is not null
                                  and (mo.id in (select private.monitor_on_duty(s.company_id))
                                       or not exists (select 1 from private.monitor_on_duty(s.company_id)))
                               union all
                               select ad.full_name, ad.phone, 2
                                 from public.profiles ad
                                where ad.company_id = s.company_id and ad.active and ad.role = 'company_admin'
                                  and ad.phone is not null) c),
        'my_post_id', gs.post_id,
        'posts', (select coalesce(jsonb_agg(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'orders', p.orders, 'orders_updated_at', p.orders_updated_at,
                     'cover_from', p.cover_from, 'cover_to', p.cover_to, 'shift_hours', p.shift_hours,
                     'last', (select jsonb_build_object('kind', h.kind, 'actor_id', h.actor_id,
                                                        'actor_name', a.full_name, 'at', h.created_at)
                              from public.post_handovers h
                              left join public.profiles a on a.id = h.actor_id
                              where h.post_id = p.id
                              order by h.created_at desc, h.id desc limit 1))
                   order by p.sort_order), '[]'::jsonb)
                  from public.site_posts p where p.site_id = s.id and p.active),
        'supervisors', (select coalesce(jsonb_agg(jsonb_build_object(
                           'id', sp.id, 'name', sp.full_name, 'phone', sp.phone, 'avatar_path', sp.avatar_path)
                         order by (sp.phone is null), sp.full_name), '[]'::jsonb)
                        from public.supervisor_sites ss
                        join public.profiles sp on sp.id = ss.supervisor_id and sp.active and sp.role = 'supervisor'
                        where ss.site_id = s.id))
        order by s.name)
      from public.guard_sites gs
      join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = v_uid and gs.active), '[]'::jsonb),
    'shifts', coalesce((
      select jsonb_agg(jsonb_build_object('id', sh.id, 'site_id', sh.site_id, 'post_id', sh.post_id,
                                          'starts_at', sh.starts_at, 'ends_at', sh.ends_at)
                       order by sh.starts_at)
      from public.shifts sh
      where sh.guard_id = v_uid and not sh.cancelled
        and sh.ends_at > now() - interval '12 hours' and sh.starts_at < now() + interval '36 hours'), '[]'::jsonb),
    -- Tiene un puesto y su turno es de otro: el que tiene y el que le toca. El teléfono muestra ese y ninguno más. Quien cubre está donde lo mandaron.
    'move_to', (select jsonb_build_object('site_id', sh.site_id, 'shift_id', sh.id, 'from_id', h.post_id, 'from_name', h.post_name, 'to_id', b.id, 'to_name', b.name)
                  from private.guard_post_held(v_uid) h join public.shifts sh on sh.guard_id = v_uid and sh.site_id = h.site_id and not sh.cancelled
                       and private.arrival_from(sh.starts_at) <= now() and sh.ends_at > now()
                  join public.site_posts b on b.id = sh.post_id and b.id <> h.post_id
                 where not h.covering and private.guard_covering(v_uid) is null
                   and not exists (select 1 from public.shifts k where k.guard_id = v_uid and k.post_id = h.post_id and not k.cancelled and private.arrival_from(k.starts_at) <= now() and k.ends_at > now())
                 order by sh.starts_at limit 1),
    -- Turno doble: turnos míos sin confirmar cuyo puesto ya tengo desde antes. La app pide "Sigo en el puesto" a su hora.
    'stay', coalesce((
      select jsonb_agg(jsonb_build_object('shift_id', sh.id, 'site_id', sh.site_id, 'post_id', st.post_id,
                                          'starts_at', sh.starts_at, 'ends_at', sh.ends_at, 'since', st.since) order by sh.starts_at)
        from public.shifts sh cross join lateral private.shift_stay(sh.id) st
       where sh.guard_id = v_uid and not sh.cancelled and sh.ends_at > now() and sh.starts_at < now() + interval '16 hours'), '[]'::jsonb),
    'docs', coalesce((
      select jsonb_agg(jsonb_build_object('name', d.type_name, 'expires_on', d.expires_on,
                                          'status', d.status, 'days_left', d.days_left))
      from public.document_alerts(v_me.company_id, 30) d
      where d.owner_id = v_uid), '[]'::jsonb),
    'responses', coalesce((
      select jsonb_agg(jsonb_build_object('alert_id', al.id, 'title', al.title, 'kind', al.response_kind,
                                          'name', al.response_name, 'note', al.response_note, 'at', al.response_at)
                       order by al.response_at desc)
      from public.alerts al
      where al.guard_id = v_uid and al.response_at > now() - interval '12 hours'), '[]'::jsonb),
    -- Todos los pánicos que siguen sin informe, del más nuevo al más viejo. 'pending_report' (uno solo) es para los APK anteriores.
    'pending_reports', private.guard_pending_reports(v_uid),
    'pending_report', private.guard_pending_reports(v_uid) -> 0
  );
end $function$;

-- Las tres dicen a qué hora entraba alguien: es la de su turno entero, no la del cambio de puesto. La primera dice además si quien mira puede cambiarlo.
CREATE OR REPLACE FUNCTION private.guard_duty(p_site uuid, p_guard uuid, p_since timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  cur public.shifts%rowtype;
  v_started timestamptz;
  v_block_end timestamptz;
  v_block_days int;
  v_relief jsonb;
  v_state jsonb;
begin
  select * into cur from public.shifts sh
   where sh.site_id = p_site and sh.guard_id = p_guard and not coalesce(sh.cancelled, false)
     and private.arrival_from(sh.starts_at) <= now()
     and sh.ends_at > p_since - interval '2 hours'
   order by (now() between sh.starts_at and sh.ends_at) desc, sh.starts_at desc
   limit 1;

  if cur.id is not null then
    v_state := private.shift_state(cur.id);  -- una sola vez (antes se calculaba dos veces)
    v_started := (v_state ->> 'arrived_at')::timestamptz;
    -- La hora de entrada y la de salida son las del turno entero, aunque a media jornada lo hayan cambiado de puesto.
    cur.starts_at := (v_state ->> 'scheduled')::timestamptz; cur.ends_at := (v_state ->> 'ends_at')::timestamptz;

    with recursive b as (
      select cur.ends_at as e, 1 as n
      union all
      select sh.ends_at, b.n + 1
        from b
        join lateral (select s2.ends_at from public.shifts s2
                       where s2.site_id = p_site and s2.guard_id = p_guard and not coalesce(s2.cancelled, false)
                         and s2.starts_at > b.e - interval '1 hour' and s2.starts_at <= b.e + interval '18 hours'
                       order by s2.starts_at limit 1) sh on true
       where b.n < 21
    )
    select max(e), max(n) into v_block_end, v_block_days from b;

    select jsonb_build_object('name', p.full_name, 'phone', p.phone, 'starts_at', sh.starts_at)
      into v_relief
      from public.shifts sh
      left join public.profiles p on p.id = sh.guard_id
     where sh.site_id = p_site and sh.guard_id <> p_guard and not coalesce(sh.cancelled, false)
       and sh.starts_at >= v_block_end - interval '3 hours'
       and (cur.post_id is null or sh.post_id is null or sh.post_id = cur.post_id)
     order by sh.starts_at
     limit 1;
  end if;

  return jsonb_build_object(
    'on_post_since', p_since, 'covering', private.guard_covering(p_guard, p_site),
    'shift', case when cur.id is null then null else jsonb_build_object(
      'id', cur.id, 'post_id', cur.post_id, 'can_move', private.can_assign_post(p_site),
      'starts_at', cur.starts_at,
      'ends_at', cur.ends_at,
      'grace', cur.grace_minutes,
      'started_at', v_started,
      'state', v_state ->> 'state',
      'diff_min', case when v_started is null then null
                       else floor(extract(epoch from (v_started - cur.starts_at)) / 60)::int end,
      'block_end', v_block_end,
      'block_days', v_block_days) end,
    'relief', v_relief);
end $function$;

CREATE OR REPLACE FUNCTION public.alert_contacts(p_alert_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
begin
  select * into a from public.alerts where id = p_alert_id;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'cover', case when a.attend_how = 'cubre' and private.relief_case_open(a) or a.attend_state = 'cumplido' and a.source <> 'presence' then (
      select jsonb_build_object('id', a.attend_by, 'name', coalesce(a.attend_name, p.full_name), 'phone', p.phone,
                                'state', case a.attend_state when 'cumplido' then 'cubierto' when 'tarde' then 'tarde' else 'en_camino' end,
                                'eta', a.attend_eta, 'since', a.attend_since,
                                'arrived_at', (select ar.happened_at from public.shift_events ar
                                                where ar.event = 'cover_arrived' and ar.ref_id = a.cover_event limit 1))
        from (select 1) x left join public.profiles p on p.id = a.attend_by) end,
    'guard', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone)
                from public.profiles p where p.id = a.guard_id),
    'due', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'shift_id', sh.id, 'starts_at', st.f -> 'scheduled', 'state', st.state,
                                          -- ¿Se ofrece "Cubrir turno" junto a este guarda? Lo dice la dueña, no la pantalla.
                                          'can_cover', private.shift_cover_refusal(sh.id) is null)
                       order by sh.starts_at)
        from public.shifts sh
        join public.profiles p on p.id = sh.guard_id and p.active
        cross join lateral (select x.f, x.f ->> 'state' as state from (select private.shift_state(sh.id) as f) x) st
       where sh.site_id = a.site_id and not sh.cancelled
         and sh.starts_at <= now() + interval '30 minutes' and sh.ends_at > now()
         and st.state in ('esperando', 'sin_llegada', 'ausente')), '[]'::jsonb),
    'supervisors', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'last_activity_at', private.supervisor_last_activity(p.id))
                       order by p.full_name)
        from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = a.site_id), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION private.post_guard_back(p_post uuid, a alerts)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g record;
  v_now record;  -- lo que pasa ahora: hecho, título y color
  v_name text;
  v_post text;
  v_end timestamptz;  -- la hora a la que debía llegar el relevo
begin
  -- Alguien va en camino: no suena, y él sigue decidiendo.
  if a.attend_how = 'cubre' and exists (select 1 from private.post_on_way(a.site_id, p_post) o where not o.late) then return; end if;
  -- Volvió quien cubría.
  perform private.cover_fills_post(k.event_id) from private.post_people(p_post) k where k.event_id is not null and k.gone_since is null;
  if found then return; end if;
  -- Dentro del sitio y reportando después de la alerta. Si había callado, con regularidad: un latido suelto no es volver.
  select x.guard_id, x.ends_at into g
    from private.post_people(p_post) x
    join public.guard_presence gp on gp.guard_id = x.guard_id and gp.site_id = a.site_id
   where x.reception_id is not null and x.counts and x.gone_since is null and gp.inside_site and gp.last_beat_at >= a.created_at
     and (a.detail like '%está fuera del sitio desde%'
          or private.beats_steady(x.guard_id, (select l.orange_s from private.presence_rule('silent', a.site_id) l)))
   order by x.since desc limit 1;
  if g.guard_id is null then return; end if;
  select coalesce(full_name, 'El guarda') into v_name from public.profiles where id = g.guard_id;
  select c.ends_at into v_end from private.relief_check(p_post) c;
  if a.source = 'late_start' and a.guard_id is distinct from g.guard_id then
    select coalesce(max((private.shift_facts(sh.id) ->> 'scheduled')::timestamptz), v_end) into v_end from public.shifts sh
     where sh.guard_id = a.guard_id and sh.site_id = a.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now();
  end if;
  if v_end <= now() then
    -- Volvió el de antes, pero el relevo sigue sin llegar: el caso sigue abierto y dice eso. Se escribe una sola vez, porque desde aquí
    -- ya no dice que el puesto está solo; si se va otra vez, private.post_empty_check lo vuelve a poner en rojo.
    select sp.name into v_post from public.site_posts sp where sp.id = p_post;
    select t.kind, t.title, t.sev into v_now from (values
        (1, a.source = 'late_start' and v_end <= now() - interval '30 minutes',
            'relevo_sigue_sin_llegar', left('El relevo no llegó (30 min): ' || v_name || ' sigue en el puesto', 200), 'red'),
        (2, a.source = 'relief' and v_end <= now() - interval '60 minutes'
            and exists (select 1 from public.shift_coverages k where k.post_id = p_post and k.ended_at is null and k.decided_by is null),
            'relevo_sin_decision', 'El relevo no llegó (1 hora sin decisión)', 'red'),
        (3, true, 'relevo_no_llego', 'El relevo no llegó', 'orange')) t(ord, applies, kind, title, sev) where t.applies order by t.ord limit 1;
    perform private.alert_fact(a.id, v_now.kind, v_now.title,
      v_post || ': el relevo debía llegar a las ' || private.hora(a.company_id, v_end) || '. ' || v_name || ' volvió y sigue en el puesto.', v_now.sev);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_name || ' volvió al sitio. El relevo sigue sin llegar.');
  else
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      v_name || ' volvió al sitio: el puesto ya tiene guarda.', 'Resuelta: ' || v_name || ' volvió al sitio.', v_name, g.guard_id);
  end if;
end $function$;


revoke all on function private.can_assign_post(uuid), private.shifts_to_post(uuid[], uuid[], timestamptz),
  private.moved_from_post(uuid, uuid), private.cover_now(uuid, uuid), private.shift_move_block(uuid) from public, anon, authenticated, service_role;
revoke all on function public.post_move(uuid, uuid, boolean, text) from public, anon;
revoke all on function private.shift_moved(uuid) from public, anon;
revoke all on function private.shift_parts(uuid) from public, anon;
grant execute on function private.shift_parts(uuid) to authenticated, service_role;  -- la llama private.shift_facts con los permisos de quien mira la lista: ve solo sus turnos
grant execute on function private.shift_moved(uuid) to authenticated, service_role;  -- la lee la lista de turnos, public.shift_log
grant execute on function public.post_move(uuid, uuid, boolean, text) to authenticated;

-- ───────────────────────── La tabla de turnos, al final ─────────────────────────
-- Todo lo de arriba no la necesitaba. Aquí se toma poco rato y sin formarse: 2 segundos, y si no se puede, se suelta y se vuelve a intentar.
do $$
begin
  for i in 1..30 loop
    begin
      set local lock_timeout = '2s';
      lock table public.shifts in access exclusive mode;
      set local lock_timeout = 0;
      return;
    exception when lock_not_available then perform pg_sleep(0.5); end;
  end loop;
  raise exception 'La tabla de turnos estuvo ocupada todo el tiempo: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- Para intercambiar a dos guardas en una sola orden: se revisa al final de la orden, no fila por fila. Dos encimados siguen sin entrar.
alter table public.shifts drop constraint shifts_post_no_overlap;
alter table public.shifts add constraint shifts_post_no_overlap EXCLUDE USING gist (post_id WITH =, tstzrange(starts_at, ends_at) WITH &&) WHERE (((NOT cancelled) AND (NOT is_cover) AND (post_id IS NOT NULL))) deferrable initially immediate;

-- Un turno que cambia de puesto a la mitad queda en partes: lo que ya pasó sigue en su puesto, y de ahí en adelante es del nuevo.
-- Todas las partes, también la primera, dicen cuál es la primera. Vacío: el turno está entero.
alter table public.shifts add column part_of uuid references public.shifts (id);
create index shifts_part_of on public.shifts (part_of, starts_at) where part_of is not null;

comment on column public.shifts.part_of is 'La primera parte de un turno que cambió de puesto a media jornada. Vacío: el turno está entero. Solo la llena private.shifts_to_post.';

drop trigger trg_shift_row_snapshot_upd on public.shifts;
create trigger trg_shift_row_snapshot_upd after update of site_id, guard_id, starts_at, ends_at, grace_minutes, cancelled on public.shifts for each row execute function private.shift_row_snapshot();

-- Un turno, un renglón, aunque haya cambiado de puesto: el de su última parte, con la hora a la que empezó.
create or replace view public.shift_log with (security_invoker = on) as
 SELECT s.id AS shift_id,
    s.company_id,
    s.site_id,
    s.guard_id,
    (q.st ->> 'scheduled'::text)::timestamp with time zone AS starts_at,
    s.ends_at,
    s.grace_minutes,
    s.cancelled,
    s.notes,
    (q.st ->> 'arrived_at'::text)::timestamp with time zone AS arrived_at,
        CASE
            WHEN (q.st ->> 'arrived_at'::text) IS NULL THEN NULL::integer
            WHEN COALESCE((q.st ->> 'stayed'::text)::boolean, false) THEN 0
            ELSE GREATEST(0::numeric, ceil(EXTRACT(epoch FROM ((q.st ->> 'arrived_at'::text)::timestamp with time zone) - ((q.st ->> 'scheduled'::text)::timestamp with time zone)) / 60::numeric))::integer
        END AS late_minutes,
    COALESCE(c.checks, 0::bigint) AS checks,
    GREATEST(COALESCE(c.flags, 0::bigint), COALESCE(c.alerts, 0::bigint)) AS flags,
        CASE private.shift_state_name(q.st, s.cancelled, s.starts_at, s.ends_at, s.grace_minutes, now())
            WHEN 'cancelado'::text THEN 'cancelado'::text
            WHEN 'programado'::text THEN 'programado'::text
            WHEN 'esperando'::text THEN 'por_iniciar'::text
            WHEN 'sin_llegada'::text THEN 'sin_llegada'::text
            WHEN 'ausente'::text THEN 'ausente'::text
            WHEN 'falta'::text THEN 'falta'::text
            WHEN 'falta_justificada'::text THEN 'falta_justificada'::text
            WHEN 'cubierto'::text THEN 'cubierto'::text
            WHEN 'cubierto_camino'::text THEN 'cubierto_camino'::text
            WHEN 'reloj_revisar'::text THEN 'reloj_revisar'::text
            WHEN 'tarde'::text THEN 'tarde'::text
            WHEN 'tarde_visto'::text THEN 'tarde'::text
            ELSE 'a_tiempo'::text
        END AS status,
    q.st ->> 'covered_by_name'::text AS covered_by_name,
    (q.st ->> 'covered_from'::text)::timestamp with time zone AS covered_from,
    q.st ->> 'cover_note'::text AS cover_note,
    (q.st ->> 'cover_arrived_at'::text)::timestamp with time zone AS cover_arrived_at,
    (q.st ->> 'double_of'::text) IS NOT NULL AS double_shift,
    COALESCE((q.st ->> 'cover_no_gps'::text)::boolean, false) AS cover_no_gps,
    s.post_id,
    sp.name AS post_name,
    s.is_cover,
    private.shift_moved(s.id) AS moved
   FROM public.shifts s
     LEFT JOIN public.site_posts sp ON sp.id = s.post_id
     LEFT JOIN private.shift_snapshots n ON n.shift_id = s.id
     CROSS JOIN LATERAL ( SELECT COALESCE(n.facts, private.shift_facts(s.id)) AS st
         OFFSET 0) q
     LEFT JOIN LATERAL private.shift_log_counts(s.guard_id, s.site_id, (q.st ->> 'scheduled'::text)::timestamp with time zone, s.ends_at) c(checks, flags, alerts) ON true
  WHERE NOT (EXISTS ( SELECT 1
           FROM public.shifts k
          WHERE k.part_of = s.part_of AND k.id <> s.id AND NOT k.cancelled AND (s.cancelled OR k.starts_at > s.starts_at)));
set local check_function_bodies = on;
