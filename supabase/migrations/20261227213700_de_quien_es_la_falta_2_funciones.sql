-- Parte 2 de 3 (antes: 20261227213300; después: 20261227213900). De quién es la falta en un caso de puesto: las funciones.
-- Diseño: docs/disenos/de-quien-es-la-falta.md. Pruebas: supabase/tests/de_quien_es_la_falta.sql.
--
-- "¿Quién faltó y a qué?" se contestaba en ocho lugares y cada uno veía un solo caso. Ahora lo contesta private.case_faults, con dos preguntas
-- que no dependen una de otra: quién debía llegar y no llegó (sale del turno), y quién dejó el puesto sin poder (sale del tramo solo).
-- Nadie le dice quién llenó el puesto ni cuándo: lo saca de los registros, y por eso contesta lo mismo al cerrar, al reabrir, en la pantalla o en
-- el reloj. Lo que estas funciones dejan de usar se borra en la parte 3, cuando ya terminó todo lo que empezó con el texto de antes.
-- barrera: quita líneas de private.fault_to_decide: la falta "fuera del sitio" de fábrica; la dice private.case_faults
-- barrera: quita líneas de private.cover_arrived_apply: escribir suggested_fault y nombrar por su cuenta a quien faltó; lo dice private.case_faults
-- barrera: quita líneas de private.cover_release: escribir suggested_fault y nombrar por su cuenta a quien faltó; lo dice private.case_faults
-- barrera: quita líneas de private.duty_fault_case: decir que falta decidir la falta; lo dice private.fault_to_decide, después de preguntar
-- barrera: quita líneas de private.outside_to_case: decir que falta decidir la falta; lo dice private.fault_to_decide, después de preguntar
-- barrera: quita líneas de private.alert_card_who: decir siempre que falta decidir la falta; solo si queda una en ese caso
-- barrera: quita líneas de private.alert_case_sync: "llegada tarde" al nacer; el caso nace igual por revisar y el tipo lo dice private.case_faults
-- barrera: quita líneas de private.shift_events_from_alert: buscar el turno por la llave del aviso y por guard_id; el turno es fault_shift_id
-- barrera: quita líneas de private.post_case_filled: private.case_missing_guard, que reemplaza private.case_faults, y decir que falta decidir la falta, que lo dice private.fault_to_decide
-- barrera: quita líneas de private.shift_end_close: private.case_missing_guard, que reemplaza private.case_faults
-- barrera: quita líneas de private.alert_one_case: el nombre puesto_incompleto, que pasa a private.alert_kinds.own_case
-- barrera: quita líneas de public.case_close: la firma de cuatro datos; la nueva recibe además a la persona que se vio en pantalla
-- barrera: quita líneas de public.case_change: la firma de cinco datos; la nueva recibe además a la persona que se vio en pantalla
-- barrera: quita líneas de public.close_shift_absence: el tipo "llegada tarde" fijo y cerrar solo por la llave del aviso
-- barrera: quita líneas de public.mark_arrival: cerrar el aviso antes de anotar la llegada; se cierra igual, pero después de anotarla
-- barrera: quita líneas de public.case_reopen: escribir su mensaje a mano; lo escribe private.fault_message, que anota de quién habla
-- barrera: quita líneas de public.case_escalate: escribir su mensaje a mano; lo escribe private.fault_message, que anota de quién habla
-- barrera: quita líneas de public.case_consequence_set: escribir su mensaje a mano; lo escribe private.fault_message, que anota de quién habla; y el aviso, que lo manda private.fault_push
-- barrera: quita líneas de public.case_consequence_answer: escribir su mensaje a mano; lo escribe private.fault_message, que anota de quién habla y no lo repite si llega dos veces
-- barrera: quita líneas de public.fault_reply: escribir su mensaje a mano; lo escribe private.fault_message, que anota de quién habla; y pedir ser el guarda del aviso: contesta quien tiene la falta
-- barrera: quita líneas de public.guard_alert_threads: buscar los mensajes tres veces; se sacan una sola vez y sin los que hablan de la falta de otro

-- ───────────────────────── 1. Quién faltó ─────────────────────────

create function private.shift_guard_at(p_shift uuid, p_at timestamptz) returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(
    -- El primero que lo soltó después de esa hora es quien lo tenía.
    (select c.old_guard_id from public.shift_guard_changes c where c.shift_id = p_shift and c.changed_at > p_at order by c.changed_at, c.id limit 1),
    (select sh.guard_id from public.shifts sh where sh.id = p_shift))
$$;
comment on function private.shift_guard_at(uuid, timestamptz) is 'De quién era un turno a una hora.';
-- Si a quien tiene hoy el turno se lo dieron cuando ya había empezado: a qué hora, quién lo tenía y de quién sería la ausencia.
-- Contesta lo mismo a todos, y solo con identificadores: el nombre lo resuelve la vista con los permisos de quien mira.
create function private.shift_given(p_shift uuid) returns table (changed_at timestamptz, from_guard uuid, absence_guard uuid)
language sql stable security definer set search_path = '' as $$
  select ch.changed_at, ch.old_guard_id, private.shift_guard_at(sh.id, sh.starts_at + make_interval(mins => sh.grace_minutes))
    from public.shifts sh join public.shift_guard_changes ch on ch.shift_id = sh.id and ch.new_guard_id = sh.guard_id and ch.changed_at > sh.starts_at
   where sh.id = p_shift order by ch.changed_at desc, ch.id desc limit 1
$$;
comment on function private.shift_given(uuid) is 'Si le dieron el turno a su guarda cuando ya había empezado: a qué hora, quién lo tenía y de quién sería la ausencia. Vacío: no pasó.';

-- El puesto de un turno para la falta: el escrito, o el fijo de quien lo tenía al vencer su tolerancia.
create function private.shift_fault_post(p_shift uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(sh.post_id, private.guard_site_post(private.shift_guard_at(sh.id, sh.starts_at + make_interval(mins => sh.grace_minutes)), sh.site_id))
    from public.shifts sh where sh.id = p_shift
$$;
comment on function private.shift_fault_post(uuid) is 'A qué puesto iba un turno, según quien lo tenía al vencer su tolerancia. Vacío: no se sabe.';

-- Las horas comprobadas de una estancia: la del acta o la llegada, no la de cuando entró al sistema.
create function private.stay_since(s public.post_stays) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select coalesce((select coalesce(h.happened_at, h.created_at) from public.post_handovers h where h.id = s.reception_id),
                  (select e.happened_at from public.shift_events e where e.ref_id = s.cover_event and e.event = 'cover_arrived'), s.since)
$$;
create function private.stay_left(s public.post_stays) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select case when s.ended_at is null then null else coalesce(
    case s.reason when 'displaced' then (select coalesce(h.happened_at, h.created_at) from public.post_holder_ends n join public.post_handovers h on h.id = n.by_handover_id
                                          where n.reception_id = s.reception_id)
                  when 'cover_left' then (select e.happened_at from public.shift_events e where e.id = s.ended_ref)
                  when 'cover_relieved' then (select e.happened_at from public.shift_events e where e.id = s.ended_ref)
                  else (select coalesce(h.happened_at, h.created_at) from public.post_handovers h
                         where h.id = s.ended_ref and s.reason in ('delivered', 'moved', 'renewed', 'received')) end, s.ended_at) end
$$;

-- ¿Esta llave de "no ha iniciado su turno" es de ese turno?
create function private.shift_key_is(p_shift uuid, p_key uuid) returns boolean
language sql immutable set search_path = '' as $$
  select p_key in (md5(p_shift::text || '|late')::uuid, md5(p_shift::text || '|30')::uuid, md5(p_shift::text || '|aparte')::uuid)
$$;

-- Los tramos: uno por cada hecho de puesto del caso, el suyo y los que se le juntaron.
--   guard_id, since          quién lo tenía y desde cuándo (vacío: nadie lo ha tenido nunca)
--   held_shift               el turno con el que lo recibió
--   left_at, reason, by_ref  cuándo y cómo terminó, y con qué acta o hecho (vacío: sigue en el puesto)
--   due_at                   su hora de terminar (vacío: no se sabe)
--   filled_at, filled_by     quién lo recibió o lo cubrió después (vacío: sigue solo)
--   other_at                 cuándo lo tomó otra persona, haya quedado solo o no
--   alone                    cuánto estuvo solo dentro de su turno
--   ref                      la recepción o el envío con que lo tenía, que nombra la llave de su caso propio
--   was_empty                el hecho dice que el puesto estaba solo
--   known                    no: el caso es de antes de public.post_stays y no se sabe quién lo dejó
-- Las horas que devuelve son las comprobadas del acta o de la llegada; el orden de los hechos es el del servidor.
create function private.case_gaps(a public.alerts)
returns table (fact_key uuid, fact_at timestamptz, was_empty boolean, known boolean, guard_id uuid, since timestamptz, since_seen timestamptz,
               held_shift uuid, left_at timestamptz, left_seen timestamptz, reason text, by_ref uuid, due_at timestamptz,
               filled_at timestamptz, filled_by uuid, other_at timestamptz, alone interval, ref uuid)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  f record;
  s public.post_stays%rowtype;
  n public.post_stays%rowtype;
  v_type text;
  v_end timestamptz;
  v_until timestamptz;
begin
  if a.source not in ('relief', 'late_start') or a.post_id is null then return; end if;
  for f in
    select k.source_id, k.at, k.empty from (
      -- Un caso toma el título de la roja que se le junta: si el hecho de "vacío" es de una juntada, el suyo no lo era.
      select a.source, a.source_id, a.created_at as at,
             private.case_post_empty(a) and not exists (select 1 from public.alert_merged g where g.case_alert = a.id and g.source = 'relief' and g.title like '%sin guarda%') as empty
      union all
      select g.source, g.source_id, g.merged_at, coalesce(g.title like '%sin guarda%', false) from public.alert_merged g where g.case_alert = a.id) k
     -- Y "no ha iniciado su turno", cuando pasa a decir que el puesto está solo, habla también de quien lo tenía.
     where k.source = 'relief' or k.empty order by k.at, k.source_id
  loop
    s := null; v_type := null; ref := null; known := true;
    held_shift := null; left_at := null; left_seen := null; reason := null; by_ref := null; due_at := null; filled_at := null; filled_by := null;
    other_at := null; alone := null; guard_id := null; since := null; since_seen := null;
    fact_key := f.source_id; fact_at := f.at; was_empty := f.empty;
    -- La estancia del acta que nombra la llave del hecho; si no nombra ninguna, la última que había empezado.
    select t.id, k.type into s.id, v_type
      from public.post_stays t
      left join lateral (
        select x.type from (values (t.reception_id, 'left'), (t.reception_id, 'left2'), (t.reception_id, 'moved'), (t.reception_id, 'noentrego'),
                                   (t.cover_event, 'noentrego'), (t.reception_id, 'empty'), (t.ended_ref, 'empty')) x(id, type)
         where f.source_id = md5(x.id::text || '|' || x.type)::uuid limit 1) k on true
     where t.post_id = a.post_id and t.since > f.at - interval '15 days'
       and (k.type is not null or t.since <= f.at and (a.kind <> 'puesto_incompleto' or t.guard_id = a.guard_id))
     order by (k.type is not null) desc, t.since desc, t.id desc limit 1;
    if s.id is not null then
      select * into s from public.post_stays t where t.id = s.id;
    end if;
    -- Hubo una recepción que las estancias no conocen: el caso es de antes de esa tabla.
    if v_type is null then
      select not exists (select 1 from public.post_stays t where t.reception_id = h.id) into known
        from public.post_handovers h
       where h.post_id = a.post_id and h.kind = 'reception' and h.created_at <= f.at order by h.created_at desc, h.id desc limit 1;
      known := not coalesce(known, false);
      if not known then s := null; end if;
    end if;
    if s.id is null then
      -- Nadie lo ha tenido, o no se sabe quién: el que lo tomó después sale de las actas.
      select q.at, q.who into filled_at, filled_by from (
        select h.created_at as seen, coalesce(h.happened_at, h.created_at) as at, h.actor_id as who from public.post_handovers h
         where h.post_id = a.post_id and h.kind = 'reception' and h.created_at > f.at
        union all
        select t.since, private.stay_since(t), t.guard_id from public.post_stays t where t.post_id = a.post_id and t.cover_event is not null and t.since > f.at) q
       order by q.seen limit 1;
      other_at := filled_at;
      return next;
      continue;
    end if;
    guard_id := s.guard_id; since_seen := s.since; since := private.stay_since(s);
    -- Volver a firmar el mismo puesto no es dejarlo.
    while s.reason in ('renewed', 'received') loop
      select * into n from public.post_stays t where t.reception_id = s.ended_ref and t.post_id = s.post_id;
      exit when not found;
      s := n;
    end loop;
    ref := coalesce(s.reception_id, s.cover_event);
    left_seen := s.ended_at; reason := s.reason; by_ref := s.ended_ref;
    left_at := case when s.ended_at is not null then greatest(private.stay_left(s), since) end;
    -- "Cambiar de puesto" entrega y recibe de una vez: no es una entrega, es pasar a otro puesto.
    if s.reason = 'delivered' then
      select 'moved', r.id into reason, by_ref from public.post_handovers d
        left join lateral (select h.id from public.post_handovers h where h.actor_id = d.actor_id and h.kind = 'reception' and h.rotation and h.site_id = d.site_id
                              and h.created_at >= d.created_at order by h.created_at, h.id limit 1) r on true
       where d.id = s.ended_ref and d.rotation;
      if not found then reason := s.reason; by_ref := s.ended_ref; end if;
    end if;
    v_until := coalesce(a.closed_at, now());

    -- El turno con el que lo recibió: el suyo de esa hora; si no hay uno corriendo, el más cercano que ya admitía llegar.
    select sh.id into held_shift from public.shifts sh
     where sh.site_id = a.site_id and not sh.cancelled and private.shift_guard_at(sh.id, since) = s.guard_id
       and since >= private.arrival_from(sh.starts_at) and since < sh.ends_at
       and coalesce(private.shift_fault_post(sh.id), a.post_id) = a.post_id
     order by (sh.starts_at <= since) desc, abs(extract(epoch from since - sh.starts_at)) limit 1;

    -- Su hora de terminar. Quien cubre un turno, la de ese turno; los demás, la del último turno propio que empezó mientras lo tenía
    -- (la misma regla de private.duty_end), o la hora en que se lo dieron a otro.
    if s.cover_event is null then
      select coalesce((select min(c.changed_at) from public.shift_guard_changes c
                        where c.shift_id = sh.id and c.old_guard_id = s.guard_id and c.changed_at > greatest(sh.starts_at, since)), sh.ends_at) into due_at
        from public.shifts sh
       where sh.site_id = a.site_id and not sh.cancelled and sh.starts_at < coalesce(left_at, v_until) and sh.ends_at > since
         and private.shift_guard_at(sh.id, greatest(sh.starts_at, since)) = s.guard_id
         and coalesce(private.shift_fault_post(sh.id), a.post_id) = a.post_id
       order by sh.starts_at desc limit 1;
    end if;
    if due_at is null then
      select sh.ends_at into due_at from public.shift_events e join public.shifts sh on sh.id = e.shift_id
       where e.event = 'covered' and e.covered_by = s.guard_id and (e.id = s.cover_event or s.cover_event is null)
         and e.site_id = a.site_id and private.shift_post(sh.id) = a.post_id and e.happened_at <= coalesce(left_at, v_until) and sh.ends_at > since
       order by e.happened_at desc limit 1;
    end if;
    if due_at is null and held_shift is not null then select sh.ends_at into due_at from public.shifts sh where sh.id = held_shift; end if;
    -- Sin turno propio: la del turno que corría en ese puesto cuando lo recibió.
    if due_at is null then
      select sh.ends_at into due_at from public.shifts sh
       where sh.site_id = a.site_id and not sh.cancelled and sh.starts_at <= since and sh.ends_at > since and private.shift_fault_post(sh.id) = a.post_id
       order by sh.starts_at desc limit 1;
    end if;

    -- Su caso propio nace de otro que decía que el puesto estaba solo: lo dice ese.
    if v_type = 'noentrego' and not was_empty then
      was_empty := exists (select 1 from public.alerts x where x.post_id = a.post_id and x.source = 'relief' and x.id <> a.id and private.case_post_empty(x)
                              and x.created_at >= since_seen and x.created_at < s.ended_at);
      if was_empty then fact_at := since_seen; end if;
    end if;

    -- Quién lo tomó después. Un puesto lleva un solo guarda (private.site_post_one_guard): si otro ya lo tenía al soltarlo, no quedó solo.
    select private.stay_since(t) into other_at from public.post_stays t
     where t.post_id = a.post_id and t.guard_id <> s.guard_id and t.since >= since_seen
     order by t.since, t.id limit 1;
    if s.ended_at is not null then
      select left_at, t.guard_id into filled_at, filled_by from public.post_stays t
       where t.post_id = a.post_id and t.guard_id <> s.guard_id and t.since < s.ended_at and (t.ended_at is null or t.ended_at > s.ended_at)
       order by t.since desc limit 1;
      if not found then
        select private.stay_since(t), t.guard_id into filled_at, filled_by from public.post_stays t
         where t.post_id = a.post_id and t.id <> s.id and t.since >= s.ended_at order by t.since, t.id limit 1;
      end if;
      alone := greatest(least(coalesce(filled_at, v_until), due_at) - left_at, interval '0');
      if due_at is null then alone := interval '0'; end if;
    end if;
    return next;
  end loop;
end $$;
comment on function private.case_gaps(public.alerts) is 'Quién tenía el puesto en cada hecho de un caso, desde cuándo y hasta cuándo lo dejó solo. Solo lee.';

-- De qué turnos habla un caso. known = false: el turno no dice a qué puesto iba.
create function private.case_shifts(a public.alerts) returns table (shift_id uuid, known boolean)
language sql stable security definer set search_path = '' as $$
  with k as (
    select a.source, a.source_id, a.created_at as at
    union all select g.source, g.source_id, g.merged_at from public.alert_merged g where g.case_alert = a.id
  ), m as (
    -- "No ha iniciado su turno": el turno que nombra su propia llave. Ese y ningún otro.
    select sh.id, true as known
      from k join public.shifts sh on sh.site_id = a.site_id and sh.starts_at between k.at - interval '60 days' and k.at + interval '3 hours'
     where k.source = 'late_start' and private.shift_key_is(sh.id, k.source_id)
    union all
    -- Alerta de puesto: los turnos de ese puesto entre que le tocaba salir a quien lo tenía, o que se fue si se fue antes, y que lo tomó otro.
    select sh.id, sh.id is not distinct from a.fault_shift_id or p.post is not null
      from private.case_gaps(a) g
      cross join lateral (select coalesce(least(g.left_at, g.due_at), g.fact_at) as from_at, coalesce(g.other_at, a.closed_at, now()) as to_at) w
      join public.shifts sh on sh.site_id = a.site_id and sh.starts_at < w.to_at and sh.ends_at > greatest(w.from_at, g.fact_at)
      cross join lateral (select private.shift_fault_post(sh.id) as post) p
     where g.fact_key is distinct from md5(g.ref::text || '|noentrego')::uuid  -- "No entregó" solo habla de quien lo tenía
       and sh.id is distinct from g.held_shift
       and (p.post = a.post_id or p.post is null or sh.id = a.fault_shift_id)
  )
  select m.id, bool_or(m.known) from m join public.shifts sh on sh.id = m.id
   where not sh.cancelled and coalesce(sh.notes, '') not like 'Cobertura:%' group by m.id
$$;
comment on function private.case_shifts(public.alerts) is 'De qué turnos habla un caso de puesto, uno por uno con cada hecho del caso.';


-- Cuándo dejó de tener el puesto quien firmó esta recepción (hora comprobada; vacío: lo sigue teniendo).
create function private.reception_left(h public.post_handovers) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select case when t.id is not null then private.stay_left(t)
              else (select coalesce((select coalesce(z.happened_at, z.created_at) from public.post_handovers z where z.id = o.ref and o.reason in ('delivered', 'moved', 'renewed')), o.at)
                      from private.post_stay_over(h.post_id, h.id, null, now()) o) end
    from (select 1) u left join public.post_stays t on t.reception_id = h.id
$$;
-- ¿Tenía todavía ese puesto a esa hora, o lo recibió después?
create function private.held_past(h public.post_handovers, p_at timestamptz) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(h.happened_at, h.created_at) >= p_at or coalesce(private.reception_left(h), 'infinity') > p_at
$$;
-- ¿Ya venía con ese puesto cuando empezó este turno? Turno doble, haya tocado "Sigo en el puesto" o no (R16), o quien ya lo estaba cubriendo.
create function private.had_post(p_guard uuid, p_post uuid, p_start timestamptz) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.post_handovers h
                  where h.post_id = p_post and h.kind = 'reception' and h.actor_id = p_guard and h.created_at > p_start - interval '15 days'
                    and coalesce(h.happened_at, h.created_at) < private.arrival_from(p_start) and private.held_past(h, p_start))
      or exists (select 1 from public.post_stays t
                  where t.post_id = p_post and t.guard_id = p_guard and t.cover_event is not null and t.since < p_start and coalesce(private.stay_left(t), 'infinity') > p_start)
$$;

-- El caso donde vive la falta de una persona por un turno. Primero el que alguien ya decidió; después el suyo propio; después donde ya está escrita.
create function private.fault_home_shift(p_site uuid, p_shift uuid, p_guard uuid, p_start timestamptz) returns public.alerts
language sql stable security definer set search_path = '' as $$
  select x from public.alerts x
    cross join lateral (select x.source = 'late_start' and private.shift_key_is(p_shift, x.source_id)
                               or exists (select 1 from public.alert_merged g where g.case_alert = x.id and g.source = 'late_start' and private.shift_key_is(p_shift, g.source_id)) as named) k
   where x.site_id = p_site and x.source in ('relief', 'late_start') and x.created_at >= p_start - interval '1 day'
     and not (x.case_state = 'closed' and coalesce(x.closed_role, '') = 'system')
     and (x.fault_shift_id = p_shift and x.fault_guard_id = p_guard or k.named and coalesce(x.fault_guard_id, p_guard) = p_guard)
   order by (x.case_state = 'closed') desc, (x.source_id = md5(p_shift::text || '|aparte')::uuid) desc, (x.fault_shift_id is not distinct from p_shift) desc,
            (x.source = 'late_start') desc, x.created_at, x.id limit 1
$$;
-- El caso donde vive la falta de una persona por dejar un puesto. "Guarda fuera del puesto" que seguía viva cuando nació el hecho es esa misma salida.
create function private.fault_home_post(a public.alerts, p_guard uuid, p_ref uuid, p_since timestamptz, p_fact timestamptz) returns public.alerts
language sql stable security definer set search_path = '' as $$
  select x from public.alerts x
   where x.site_id = a.site_id and x.created_at >= p_since
     and x.created_at < coalesce((select min(t.since) from public.post_stays t
                                   where t.guard_id = p_guard and t.post_id = a.post_id and t.since > p_since
                                     and t.since > (select coalesce(s.ended_at, 'infinity') from public.post_stays s where p_ref in (s.reception_id, s.cover_event) order by s.since limit 1)), 'infinity')
     and not (x.case_state = 'closed' and coalesce(x.closed_role, '') = 'system')
     and (x.source = 'relief' and x.source_id = md5(p_ref::text || '|noentrego')::uuid
          or x.source in ('relief', 'late_start') and x.post_id = a.post_id and x.fault_guard_id = p_guard and coalesce(x.fault_type, x.suggested_fault) = 'off_site'
          or x.source = 'presence' and x.kind = 'fuera_del_puesto' and x.guard_id = p_guard and (x.case_state = 'closed' or x.review_pending)
             and x.created_at <= p_fact and coalesce(x.resolved_at, 'infinity') >= p_fact - interval '1 minute')
   order by (x.case_state = 'closed') desc, (x.source_id = md5(p_ref::text || '|noentrego')::uuid) desc, (x.source = 'presence') desc, (x.id = a.id) desc, x.created_at, x.id limit 1
$$;
create function private.fault_elsewhere(p_fault text, p_who text, p_case int, p_decided boolean) returns text
language sql stable security definer set search_path = '' as $$
  select case p_fault when 'absent' then 'La ausencia de ' || p_who when 'late' then 'La llegada tarde de ' || p_who
                      when 'not_received' then 'La falta de ' || p_who || ' por no recibir el puesto' else 'La salida de ' || p_who end
         || case when p_decided then ' ya se decidió' || coalesce(' en su caso' || nullif(private.case_ref(p_case), ''), ' y está en el historial')  -- la justificada puede no llevar número
                 else ' ya está en su caso' || coalesce(nullif(private.case_ref(p_case), ''), ', que todavía no tiene número') end || '.'
$$;

-- De quién es la falta y cuál es. Un renglón por persona; el primero se queda con el caso y cada uno de los otros va al suyo (R15).
--   ord 1 a 5   falta posible, en el orden del diseño
--   ord 8       nadie lo sabe por los registros, o no es falta: hay que contarlo a quien decide
--   ord 9       por qué esta persona no tiene falta
-- detail: lo mismo que why sin nombre de quien decide, para el caso propio.
create function private.case_faults(a public.alerts)
returns table (ord int, guard_id uuid, fault text, shift_id uuid, why text, ref uuid, detail text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_until timestamptz := coalesce(a.closed_at, now());
  v_rows jsonb := '[]';
  v_posts boolean;
  g record;
  s record;
  k record;
  x record;
  c public.alerts%rowtype;
  v_who text;        -- el nombre de quien se mira
  v_place text;      -- el nombre del puesto o del sitio
  v_fault text;
  v_ord int;
  v_txt text;
  v_arr timestamptz;
  v_rec timestamptz;
  v_free timestamptz;
  v_grace interval;
  v_min int;
  v_shift uuid;
begin
  if a.source not in ('relief', 'late_start') then
    -- No es de un puesto: la persona del caso y lo que el caso ya propone.
    v_fault := coalesce(a.suggested_fault, case when a.kind = 'fuera_del_puesto' and a.review_pending then 'off_site' end);
    if a.guard_id is not null and v_fault is not null then
      select 'Posible falta de ' || p.full_name || ': ' || lower(private.fault_label(v_fault)) || '. Usted decide.' into v_txt from public.profiles p where p.id = a.guard_id;
      return query select 1, a.guard_id, v_fault, null::uuid, v_txt, null::uuid, null::text;
    end if;
    return;
  end if;
  select sp.name into v_place from public.site_posts sp where sp.id = a.post_id;
  v_place := coalesce(v_place, (select st.name from public.sites st where st.id = a.site_id), 'el sitio');
  v_posts := exists (select 1 from public.site_posts sp where sp.site_id = a.site_id and sp.active);

  -- ── Pregunta 1: ¿quién debía llegar, y llegó? ──
  for s in
    select sh.id, sh.starts_at, sh.ends_at, sh.guard_id as now_guard, make_interval(mins => sh.grace_minutes) as grace, q.known, w.guard_id as who, pr.full_name as name,
           case when sh.id = a.fault_shift_id then coalesce(a.post_id, private.shift_fault_post(sh.id)) else private.shift_fault_post(sh.id) end as post
      from private.case_shifts(a) q
      join public.shifts sh on sh.id = q.shift_id
      cross join lateral (select private.shift_guard_at(sh.id, sh.starts_at + make_interval(mins => sh.grace_minutes)) as guard_id) w
      join public.profiles pr on pr.id = w.guard_id
     where sh.starts_at + make_interval(mins => sh.grace_minutes) < v_until
     order by sh.starts_at, sh.id
  loop
    v_grace := s.grace; v_fault := null; v_txt := null; v_ord := 9;
    v_who := s.name;
    v_place := coalesce((select sp.name from public.site_posts sp where sp.id = s.post), (select st.name from public.sites st where st.id = a.site_id));
    -- Se lo dieron cuando ya había empezado: la base no sabe a qué hora le dijeron que llegara.
    select ch.changed_at, p.full_name as name into x from public.shift_guard_changes ch join public.profiles p on p.id = ch.old_guard_id
     where ch.shift_id = s.id and ch.new_guard_id = s.who and ch.changed_at > s.starts_at and ch.changed_at <= s.starts_at + v_grace order by ch.changed_at desc limit 1;
    if found then
      v_rows := v_rows || jsonb_build_object('ord', 8, 'guard_id', s.who, 'why', 'A las ' || private.hora(a.company_id, x.changed_at) || ' le dieron este turno a ' || v_who
        || ', cuando ya había empezado. Antes era de ' || x.name || '. No se le propone falta a ninguno de los dos.');
      continue;
    end if;
    -- Cuándo llegó: el inicio de turno comprobado, o la recepción de un puesto, lo primero. Lo que pasó en su turno anterior no es llegar a este.
    select min(q.at) into v_arr from (
      select case when exists (select 1 from public.shift_events r where r.event = 'clock_review' and r.ref_id = e.id and r.decision = 'adjust') then e.created_at else e.happened_at end as at
        from public.shift_events e
       where e.event = 'arrival' and e.guard_id = s.who and e.site_id = a.site_id
         and (e.shift_id = s.id or e.shift_id is null and e.happened_at between private.arrival_from(s.starts_at) and s.ends_at)
      union all
      select coalesce(h.happened_at, h.created_at) from public.post_handovers h
       where h.kind = 'reception' and h.actor_id = s.who and h.site_id = a.site_id
         and coalesce(h.happened_at, h.created_at) >= private.arrival_from(s.starts_at) and coalesce(h.happened_at, h.created_at) < s.ends_at
         and private.held_past(h, s.starts_at)) q;

    if not s.known or s.post is null and v_posts then
      if v_arr is null then
        v_rows := v_rows || jsonb_build_object('ord', 8, 'guard_id', s.who, 'why', v_who || ' tenía turno a las ' || private.hora(a.company_id, s.starts_at)
          || ' y no llegó, pero su turno no dice a qué puesto iba. Asígnele un puesto para saberlo la próxima vez.');
      end if;
      continue;
    end if;
    v_min := floor(extract(epoch from v_arr - s.starts_at) / 60);

    if s.post is null then
      -- Un sitio sin puestos: no hay qué recibir, solo llegar.
      if v_arr is null then
        v_ord := 1; v_fault := 'absent'; v_txt := 'Debía iniciar turno en ' || v_place || ' a las ' || private.hora(a.company_id, s.starts_at) || ' y no llegó.';
      elsif v_arr > s.starts_at + v_grace then
        v_ord := 3; v_fault := 'late'; v_txt := 'Inició turno a las ' || private.hora(a.company_id, v_arr) || ', ' || v_min || ' min después de su hora.';
      else
        v_txt := v_who || ' inició turno a las ' || private.hora(a.company_id, v_arr) || ', a tiempo.';
      end if;
    elsif private.had_post(s.who, s.post, s.starts_at) then
      v_txt := v_who || ' ya tenía ' || v_place || ' cuando empezó su turno.';
    else
      select min(coalesce(h.happened_at, h.created_at)) into v_rec from public.post_handovers h
       where h.kind = 'reception' and h.actor_id = s.who and h.post_id = s.post
         and coalesce(h.happened_at, h.created_at) >= private.arrival_from(s.starts_at) and coalesce(h.happened_at, h.created_at) < s.ends_at
         and private.held_past(h, s.starts_at);
      -- Quien llega enviado a cubrir ese mismo puesto lo tiene sin acta de recibido: lo dice su estancia.
      select least(v_rec, min(private.stay_since(t))) into v_rec from public.post_stays t
       where t.post_id = s.post and t.guard_id = s.who and private.stay_since(t) >= private.arrival_from(s.starts_at) and private.stay_since(t) < s.ends_at
         and (t.ended_at is null or private.stay_left(t) > s.starts_at);
      if v_rec is not null then
        -- Tarde por llegar tarde, o por recibir tarde un puesto que ya estaba libre. Mientras otro lo tenía, no podía recibirlo.
        select max(private.stay_left(t)) into v_free from public.post_stays t
         where t.post_id = s.post and t.guard_id <> s.who and t.since <= s.starts_at and (t.ended_at is null or t.ended_at > s.starts_at);
        v_min := floor(extract(epoch from v_rec - s.starts_at) / 60);
        if v_arr > s.starts_at + v_grace or v_rec > greatest(s.starts_at, v_free) + v_grace then
          v_ord := 3; v_fault := 'late'; v_txt := 'Recibió ' || v_place || ' a las ' || private.hora(a.company_id, v_rec) || ', ' || v_min || ' min después de su hora.';
        else
          v_txt := v_who || ' recibió ' || v_place || ' a las ' || private.hora(a.company_id, v_rec)
                   || case when v_rec > s.starts_at + v_grace then ', cuando se lo entregaron: había llegado a las ' || private.hora(a.company_id, v_arr) else ', a tiempo' end || '.';
        end if;
      else
        -- Otro puesto en vez de este, porque lo cambiaron o lo mandaron: la base no guarda quién lo ordenó.
        select q.* into x from (
          select coalesce(h.happened_at, h.created_at) as at, sp.name as place, null::text as sent_by
            from public.post_handovers h join public.site_posts sp on sp.id = h.post_id
           where h.kind = 'reception' and h.actor_id = s.who and h.post_id <> s.post
             and coalesce(h.happened_at, h.created_at) < s.ends_at and h.created_at > s.starts_at - interval '2 days' and private.held_past(h, s.starts_at)
          union all
          select e.happened_at, coalesce(sp.name || ' · ', '') || st.name, coalesce(e.actor_name, 'su supervisor')
            from public.shift_events e join public.sites st on st.id = e.site_id left join public.site_posts sp on sp.id = private.shift_post(e.shift_id)
           where e.event = 'covered' and e.covered_by = s.who and e.shift_id <> s.id and e.cover_kind = 'guard'
             and (e.site_id <> a.site_id or private.shift_post(e.shift_id) is distinct from s.post)
             and e.happened_at between private.arrival_from(s.starts_at) and s.starts_at + v_grace) q
         order by (q.sent_by is null) desc, q.at desc limit 1;
        if found then
          v_ord := 8;
          v_txt := case when x.sent_by is null then v_who || ' recibió ' || x.place || ' a las ' || private.hora(a.company_id, x.at) || ' en vez de ' || v_place
                          || '. El sistema no guarda quién lo ordenó: si nadie lo autorizó, puede registrar la falta.'
                        else v_who || ' no fue a ' || v_place || ' porque ' || x.sent_by || ' lo mandó a cubrir ' || x.place || ' a las ' || private.hora(a.company_id, x.at) || '.' end;
        elsif v_arr is null then
          v_ord := 1; v_fault := 'absent'; v_txt := 'Debía recibir ' || v_place || ' a las ' || private.hora(a.company_id, s.starts_at) || ' y no llegó.';
          select p.full_name as name, private.stay_since(t) as at into x from public.post_stays t join public.profiles p on p.id = t.guard_id
           where t.post_id = s.post and t.guard_id <> s.who and t.since > s.starts_at - interval '1 day'
             and private.stay_since(t) between private.arrival_from(s.starts_at) and s.starts_at + interval '5 minutes'
             and (t.ended_at is null or t.ended_at > s.starts_at)
             and exists (select 1 from public.post_stays b where b.post_id = s.post and b.id <> t.id and b.since < t.since
                          and private.stay_left(b) >= private.stay_since(t) - interval '5 minutes')
           order by t.since limit 1;
          if found then v_txt := v_txt || ' ' || x.name || ' recibió a las ' || private.hora(a.company_id, x.at) || ' y el puesto no quedó solo.'; end if;
        else
          -- ¿Lo encontró ocupado por otro que entró a ese mismo turno? Quien sale no cuenta: a él se lo podía recibir.
          select min(q.name) as name, count(*) as n into x from (
            select distinct on (t.guard_id) p.full_name as name from public.post_stays t join public.profiles p on p.id = t.guard_id and p.role = 'guard'
             where t.post_id = s.post and t.guard_id <> s.who and private.stay_since(t) between private.arrival_from(s.starts_at) and v_arr
               and (t.ended_at is null or private.stay_left(t) > greatest(v_arr, s.starts_at))
               and not exists (select 1 from public.shifts o where o.site_id = a.site_id and not o.cancelled and o.guard_id = t.guard_id and o.id <> s.id
                                  and o.starts_at < s.starts_at and o.ends_at > private.stay_since(t) and o.ends_at <= s.starts_at + v_grace)) q;
          if x.n > 0 then
            if v_arr > s.starts_at + v_grace then
              v_ord := 3; v_fault := 'late'; v_txt := 'Inició turno a las ' || private.hora(a.company_id, v_arr) || ', ' || v_min || ' min después de su hora. ' || v_place || ' ya la tenía ' || x.name || '.';
            else
              v_ord := 8; v_txt := v_who || ' inició turno a las ' || private.hora(a.company_id, v_arr) || ', pero ' || v_place || ' ya la tenía ' || x.name || '. No se le propone falta.';
            end if;
          else
            v_ord := 2; v_fault := 'not_received';
            v_txt := 'Inició turno a las ' || private.hora(a.company_id, v_arr) || case when v_arr > s.starts_at + v_grace then ', ' || v_min || ' min tarde,' else '' end
                     || ' y nunca recibió ' || v_place || '.';
          end if;
        end if;
      end if;
    end if;

    -- Una sola vez: el caso donde ya está esa falta es ese.
    if v_fault is not null then
      c := private.fault_home_shift(a.site_id, s.id, s.who, s.starts_at);
      if c.id is not null and c.id <> a.id then
        v_rows := v_rows || jsonb_build_object('ord', 8, 'guard_id', s.who, 'home', c.id, 'why', private.fault_elsewhere(v_fault, v_who, c.case_no, c.case_state = 'closed'));
        continue;
      end if;
    end if;
    v_rows := v_rows || jsonb_build_object('ord', v_ord, 'guard_id', s.who, 'fault', v_fault, 'shift_id', case when v_fault is not null then s.id end, 'ref', s.id,
      'why', case when v_fault is null then v_txt else 'Posible falta de ' || v_who || ': ' || lower(private.fault_label(v_fault)) || '. ' || v_txt || ' Usted decide.' end,
      'detail', v_place || ': ' || v_who || '. ' || v_txt || ' Decida si fue falta o justificada.');
    -- El turno ya es de otro: se dice de quién es la falta y que al nuevo no se le propone.
    if v_fault is not null and s.now_guard <> s.who then
      select ch.changed_at, p.full_name as name into x from public.shift_guard_changes ch join public.profiles p on p.id = ch.new_guard_id
       where ch.shift_id = s.id and ch.old_guard_id = s.who and ch.changed_at > s.starts_at + v_grace order by ch.changed_at limit 1;
      if found then
        v_rows := v_rows || jsonb_build_object('ord', 8, 'why', 'A las ' || private.hora(a.company_id, x.changed_at) || ' le dieron este turno a ' || x.name || '. '
          || case v_fault when 'absent' then 'La ausencia es de ' else 'La falta es de ' end || v_who || ', que lo tenía a las ' || private.hora(a.company_id, s.starts_at)
          || '. A ' || x.name || ' no se le propone falta.');
      end if;
    end if;
  end loop;

  -- ── Pregunta 2: ¿quién dejó el puesto, y podía? ──
  select sp.name into v_place from public.site_posts sp where sp.id = a.post_id;
  for g in select q.*, p.full_name as name, p.role::text as role from private.case_gaps(a) q left join public.profiles p on p.id = q.guard_id order by q.fact_at
  loop
    v_who := g.name; v_fault := null; v_ord := 9; v_txt := null; v_shift := null;
    if not g.known then
      v_rows := v_rows || jsonb_build_object('ord', 8, 'why',
        'Este caso es de antes del 26 de diciembre: el sistema no guardaba quién dejó el puesto. Revise la conversación antes de decidir.');
      continue;
    end if;
    continue when g.guard_id is null;
    if g.left_at is null then
      v_txt := v_who || ' sigue en ' || v_place || '.';
    elsif g.role <> 'guard' then
      -- Regla base 28, sin construir: no se propone, pero no se calla.
      if coalesce(g.filled_at, 'infinity') > g.left_at + interval '5 minutes' then
        v_ord := 8; v_txt := v_who || ' cubría ' || v_place || ' y se fue a las ' || private.hora(a.company_id, g.left_at) || ' sin que nadie recibiera. Lo revisa la administración.';
      else
        v_txt := v_who || ' cubrió ' || v_place || ' hasta las ' || private.hora(a.company_id, g.left_at) || '.';
      end if;
    else
      -- Lo mandaron a cubrir otro puesto: se sabe quién.
      select e.actor_name as by_name, coalesce(sp.name || ' · ', '') || st.name as place into x
        from public.shift_events e join public.sites st on st.id = e.site_id left join public.site_posts sp on sp.id = private.shift_post(e.shift_id)
       where e.event = 'covered' and e.covered_by = g.guard_id and e.actor_id is distinct from g.guard_id and e.happened_at between g.since and g.left_at
         and private.shift_post(e.shift_id) is distinct from a.post_id
         and not exists (select 1 from public.shift_events n where n.event = 'cover_ended' and n.ref_id = e.id and n.happened_at < g.left_at)
       order by e.happened_at desc limit 1;
      if found then
        v_ord := 8; v_txt := v_who || ' dejó ' || v_place || ' a las ' || private.hora(a.company_id, g.left_at) || ' porque ' || coalesce(x.by_name, 'su supervisor') || ' lo mandó a cubrir ' || x.place || '.';
      elsif g.reason in ('moved', 'received') then
        select sp.name as place into x from public.post_handovers h join public.site_posts sp on sp.id = h.post_id where h.id = g.by_ref;
        v_ord := 8; v_txt := v_who || ' pasó de ' || v_place || ' a ' || coalesce(x.place, 'otro puesto') || ' a las ' || private.hora(a.company_id, g.left_at)
                             || '. El sistema no guarda quién lo ordenó: si nadie lo autorizó, puede registrar la falta.';
      elsif g.reason = 'deactivated' then
        v_ord := 8; v_txt := 'A ' || v_who || ' le desactivaron la cuenta a las ' || private.hora(a.company_id, g.left_at) || ' y dejó de tener ' || v_place || '. No se le propone falta.';
      elsif g.reason = 'admin_closed' then
        v_ord := 5; v_fault := 'off_site'; v_txt := 'No entregó ' || v_place || ': la administración le cerró el turno a las ' || private.hora(a.company_id, g.left_at) || '.';
      elsif g.reason = 'abandoned'
         -- Otro recibió un puesto que ya estaba solo. Si había vuelto, ya no lo estaba.
         or g.reason in ('displaced', 'cover_relieved') and g.was_empty and g.fact_at < g.left_seen and not (a.attend_state is not distinct from 'cumplido' and a.attend_by is not distinct from g.guard_id) then
        v_ord := 5; v_fault := 'off_site'; v_txt := 'Se fue de ' || v_place || ' sin entregar.';
      elsif g.alone > interval '5 minutes' then
        v_ord := 4; v_fault := 'off_site';
        v_txt := 'Dejó ' || v_place || ' sola a las ' || private.hora(a.company_id, g.left_at) || ', ' || floor(extract(epoch from g.due_at - g.left_at) / 60)::int || ' min antes de terminar.';
      else
        v_txt := v_who || case when g.reason in ('delivered', 'cover_left') then ' entregó a las ' || private.hora(a.company_id, g.left_at) else ' tuvo ' || v_place || ' hasta las ' || private.hora(a.company_id, g.left_at) end
                 || case when g.due_at is null then '' when g.left_at >= g.due_at then ', a su hora' else ', y el puesto no quedó solo más de 5 min' end;
        v_txt := v_txt || case when jsonb_array_length(v_rows) = 0 then ', y no había relevo programado.' else '.' end;
      end if;
    end if;
    if v_fault is not null then
      c := private.fault_home_post(a, g.guard_id, g.ref, g.since_seen, g.fact_at);
      if c.id is not null and c.id <> a.id then
        v_rows := v_rows || jsonb_build_object('ord', 8, 'guard_id', g.guard_id, 'home', c.id, 'why', private.fault_elsewhere(v_fault, v_who, c.case_no, c.case_state = 'closed'));
        continue;
      end if;
    end if;
    v_rows := v_rows || jsonb_build_object('ord', v_ord, 'guard_id', g.guard_id, 'fault', v_fault, 'ref', g.ref,
      'why', case when v_fault is null then v_txt else 'Posible falta de ' || v_who || ': ' || case when v_txt like 'Se fue%' or v_txt like 'Dejó%' then lower(left(v_txt, 1)) || substr(v_txt, 2) else lower(private.fault_label(v_fault)) || '. ' || v_txt end || ' Usted decide.' end,
      'detail', v_place || ': ' || v_who || case when g.reason in ('delivered', 'cover_left') then ' se fue a las ' || private.hora(a.company_id, g.left_at) || ', '
                  || floor(extract(epoch from g.due_at - g.left_at) / 60)::int || ' min antes de terminar, y nadie recibió.' else '. ' || v_txt end || ' Decida si fue falta o justificada.');
  end loop;

  return query
    select q.ord, q.guard_id, q.fault, q.shift_id, q.why, q.ref, q.detail from (
      select distinct on (coalesce(t.guard_id::text, t.why), t.ord >= 8, case when t.ord >= 8 then t.why end)
             t.ord, t.guard_id, t.fault, t.shift_id, t.why, t.ref, t.detail
        from jsonb_to_recordset(v_rows) as t(ord int, guard_id uuid, fault text, shift_id uuid, why text, ref uuid, detail text)
       order by coalesce(t.guard_id::text, t.why), t.ord >= 8, case when t.ord >= 8 then t.why end, t.ord) q
     order by q.ord, (select sh.starts_at from public.shifts sh where sh.id = q.shift_id), q.guard_id, q.why;
end $$;
comment on function private.case_faults(public.alerts) is 'Dueña única de quién faltó y a qué en un caso. Solo lee.';

-- ───────────────────────── 2. Escribirla ─────────────────────────

-- La única que escribe en la conversación un mensaje que habla de la falta de alguien: ese mensaje lo lee solo esa persona, además de quienes deciden.
create function private.fault_message(p_alert uuid, p_guard uuid, p_kind text, p_body text, p_role text, p_author uuid default null, p_name text default null,
                                      p_id uuid default null) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body, fault_guard_id)
  select coalesce(p_id, gen_random_uuid()), a.company_id, a.id, a.site_id, p_author, p_name, p_role, p_kind, left(p_body, 600), p_guard
    from public.alerts a where a.id = p_alert
  on conflict (id) do nothing;
  return found;
end $$;

-- Escribe en el caso a la persona que dice la dueña, y contesta la falta que quedó por decidir en él, para que quien avise la diga con esas
-- palabras; vacío, ninguna. p_open: además abre el caso propio de cada uno de los demás, callado y amarillo; solo cuando
-- la emergencia ya no sigue.
create function private.case_faults_write(p_alert uuid, p_open boolean default false) returns text
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  f record;
  o record;
  v_id uuid;
  v_kind text;
  v_title text;
  v_was text;
  v_first uuid;
  v_left text;  -- por qué ya no se propone
  v_ask text;
begin
  select * into a from public.alerts x where x.id = p_alert for no key update;
  if not found then return null; end if;
  if a.case_state <> 'closed' then
    select q.guard_id, q.fault, q.shift_id, q.why into f from private.case_faults(a) q where q.fault is not null order by q.ord limit 1;
    v_first := f.guard_id;
    select 'Posible falta de ' || p.full_name || ': ' || lower(private.fault_label(f.fault)) || '.' into v_ask from public.profiles p where p.id = f.guard_id;
    if (a.fault_guard_id, a.suggested_fault, a.fault_shift_id) is distinct from (f.guard_id, f.fault, f.shift_id) then
      select p.full_name into v_was from public.profiles p where p.id = a.fault_guard_id;
      update public.alerts set fault_guard_id = f.guard_id, suggested_fault = f.fault, fault_shift_id = f.shift_id where id = a.id;
      if a.source in ('relief', 'late_start') then
        -- Por qué ya no, con lo que dicen los registros de esa persona: llegó, o su falta ya se decidió en otro caso.
        if f.guard_id is null then
          select string_agg(q.why, ' ' order by q.ord) into v_left from private.case_faults(a) q where q.guard_id = a.fault_guard_id and q.fault is null;
        end if;
        perform private.fault_message(a.id, coalesce(f.guard_id, a.fault_guard_id), 'timeline',
          coalesce(f.why, 'En este caso ya no se propone falta' || coalesce(' de ' || v_was, '') || coalesce('. ' || v_left, ': los registros cambiaron.')), 'system', p_name => 'Sistema');
      end if;
    end if;
  end if;
  if not p_open or a.source not in ('relief', 'late_start')
     or a.case_state <> 'closed' and a.resolved_at is null and a.attend_state is distinct from 'cumplido' then return v_ask; end if;
  for o in
    select q.*, h.kind as h_kind from private.case_faults(a) q
      left join lateral (select case when st.reason in ('delivered', 'cover_left', 'cover_relieved') then 'entrego_sin_relevo' end as kind
                           from public.post_stays st where q.ref in (st.reception_id, st.cover_event) order by st.since desc limit 1) h on q.shift_id is null
     where q.fault is not null
       and q.guard_id is distinct from (case when a.case_state = 'closed' then a.fault_guard_id else v_first end)
     order by q.ord
  loop
    -- De qué trata el caso va escrito en cada alta (no en un dato) para que se vea que ninguna es un pánico, que recibe su número a mitad de la acción.
    if o.shift_id is not null then
      v_kind := case o.fault when 'not_received' then 'no_recibio_puesto' else 'ausencia_por_decidir' end;
      v_title := case o.fault when 'not_received' then 'Inició turno y no recibió el puesto' when 'late' then 'Llegó tarde a su turno' else 'No llegó a su turno' end;
      select w.id into v_id from private.alert_open(
        p_kind => v_kind, p_company_id => a.company_id, p_site_id => a.site_id, p_post_id => a.post_id, p_guard_id => o.guard_id,
        p_source => 'late_start', p_source_id => md5(o.shift_id::text || '|aparte')::uuid, p_severity => 'yellow', p_title => v_title, p_detail => o.detail) w;
    else
      v_kind := coalesce(o.h_kind, 'salida_por_decidir');
      v_title := case v_kind when 'entrego_sin_relevo' then 'Entregó antes de hora y sin relevo' else 'No entregó el puesto' end;
      select w.id into v_id from private.alert_open(
        p_kind => v_kind, p_company_id => a.company_id, p_site_id => a.site_id, p_post_id => a.post_id, p_guard_id => o.guard_id,
        p_source => 'relief', p_source_id => md5(o.ref::text || '|noentrego')::uuid, p_severity => 'yellow', p_title => v_title, p_detail => o.detail) w;
    end if;
    continue when v_id is null;  -- ya lo tiene
    update public.alerts set review_pending = true, resolved_at = now(), resolved_name = 'Sistema', resolved_note = 'Falta decidir si fue falta.',
           fault_guard_id = o.guard_id, suggested_fault = o.fault, fault_shift_id = o.shift_id where id = v_id;
    perform private.fault_message(v_id, o.guard_id, 'timeline', o.why, 'system', p_name => 'Sistema');
  end loop;
  return v_ask;
end $$;
comment on function private.case_faults_write(uuid, boolean) is 'Escribe en el caso a la persona que dice private.case_faults, y abre el caso propio de los demás.';

-- Cada minuto: "pasó su tolerancia y no llegó" ocurre sin que nadie toque nada. Solo pone al día el renglón; no abre casos, no suena y no avisa.
create function private.case_faults_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_id uuid;
  v_n int := 0;
begin
  for r in
    select x.id from public.alerts x
     where x.source in ('relief', 'late_start') and x.case_state <> 'closed' and x.reviewed_at is null and (x.resolved_at is null or x.review_pending)
     order by x.created_at, x.id limit 1000
  loop
    begin
      select x.id into v_id from public.alerts x where x.id = r.id for no key update skip locked;
      continue when v_id is null;
      perform private.case_faults_write(r.id);
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('case_faults_tick', 'alerta ' || r.id::text || ': ' || sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

-- Para el cuadro de cierre: quién faltó según los registros, ahora, y por qué.
create function public.case_fault_person(p_alert uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  f record;
  v_notes jsonb;
  v_tell boolean;
  v_talk text;
begin
  select * into a from public.alerts x where x.id = p_alert;
  if not found or not private.case_can_act(a) then raise exception 'no autorizado' using errcode = '42501'; end if;
  select full_name into v_talk from public.profiles where id = a.guard_id;
  select q.guard_id, q.fault, q.shift_id, q.why, p.full_name into f from private.case_faults(a) q join public.profiles p on p.id = q.guard_id
   where q.fault is not null order by q.ord limit 1;
  select coalesce(jsonb_agg(q.why order by q.n), '[]'), coalesce(bool_or(q.ord = 8), false) into v_notes, v_tell
    from (select row_number() over () as n, z.* from private.case_faults(a) z) q
   where q.ord = 8 or q.ord = 9 and f.guard_id is null;
  return jsonb_build_object(
    'guard_id', f.guard_id, 'name', f.full_name, 'fault', f.fault, 'fault_label', private.fault_label(f.fault), 'shift_id', f.shift_id,
    'why', case when a.source not in ('relief', 'late_start') then null
                when f.guard_id is not null then f.why
                when v_tell then null
                else 'Según los registros nadie faltó' || case when jsonb_array_length(v_notes) = 0 then '.' else ': ' || (select string_agg(n, ' ') from jsonb_array_elements_text(v_notes) n) end end,
    'notes', case when f.guard_id is not null or v_tell then v_notes else '[]'::jsonb end,
    -- La persona de quien habla el caso: a ella se le puede registrar si la administración no está de acuerdo con los registros.
    'talk_guard_id', a.guard_id, 'talk_name', v_talk,
    'recorded_guard_id', a.fault_guard_id, 'recorded_name', (select full_name from public.profiles where id = a.fault_guard_id),
    'changed', case when a.case_state = 'closed' and a.case_outcome = 'fault' and a.source in ('relief', 'late_start')
                         and (f.guard_id is distinct from a.fault_guard_id)
                    then 'Los registros cambiaron: ' || coalesce((select string_agg(q.why, ' ') from private.case_faults(a) q where q.guard_id = a.fault_guard_id and q.fault is null), f.why, (select string_agg(n, ' ') from jsonb_array_elements_text(v_notes) n), 'ya no dicen esa falta.')
                         || ' Si la falta no va, use "Cambiar el resultado".' end);
end $$;

-- ───────────────────────── 3. Las que decidían la falta por su cuenta ─────────────────────────

create or replace function private.fault_to_decide(p_alert uuid, p_note text, p_by text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_note text;
begin
  update public.alerts x
     set review_pending = true,
         resolved_at = case when x.case_state = 'escalated' then null else now() end,
         resolved_name = case when x.case_state = 'escalated' then null else 'Sistema' end,
         resolved_note = case when x.case_state = 'escalated' then null else p_note end
   where x.id = p_alert and private.relief_case_open(x)
     and not (x.review_pending and x.attend_state is not distinct from 'cumplido')
  returning * into a;
  if a.id is null then return; end if;
  if a.case_state = 'escalated' then perform private.alert_commit('cubierto', a.id, p_note => p_by); end if;
  -- Si queda una falta por decidir lo contesta la dueña: puede estar decidida ya en otro caso, o no haber ninguna.
  v_note := p_note || case when private.case_faults_write(a.id, true) is not null then ' Falta decidir si fue falta.' else ' Aquí no queda falta por decidir: la administración cierra el caso.' end;
  if a.case_state <> 'escalated' then update public.alerts set resolved_note = v_note where id = a.id; end if;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when a.case_state = 'escalated' then 'timeline' else 'resolved' end,
          case when a.case_state = 'escalated' then v_note else 'Caso resuelto · ' || v_note end);
end $$;

CREATE OR REPLACE FUNCTION private.duty_fault_case(p_reception uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h record;
  v_key uuid := md5(p_reception::text || '|noentrego')::uuid;
  v_detail text;
  c public.alerts%rowtype;
begin
  select e.company_id, e.site_id, e.post_id, e.guard_id, e.note, sp.name as post, coalesce(p.full_name, 'El guarda') as guard into h
    from public.post_holder_ends e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles p on p.id = e.guard_id
   where e.reception_id = p_reception;
  if not found then return null; end if;
  v_detail := h.post || ': ' || h.guard || ' ya no tiene el puesto. ' || h.note || '. Decida si fue falta o justificada.';
  perform private.alert_open(
    p_kind => 'puesto_no_entregado', p_company_id => h.company_id, p_site_id => h.site_id, p_post_id => h.post_id,
    p_guard_id => h.guard_id, p_source => 'relief', p_source_id => v_key, p_severity => 'yellow',
    p_title => 'No entregó el puesto', p_detail => v_detail);
  c := private.relief_case(v_key);
  if c.id is null or not private.relief_case_open(c) then
    return case when c.case_state = 'closed' or c.reviewed_at is not null then 'closed' else 'open' end;
  end if;
  if c.detail is distinct from v_detail then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(h.guard || ': ' || h.note, 600)),
           (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || coalesce(c.detail, c.title), 600));
  end if;
  perform private.fault_to_decide(c.id, 'Ya no tiene el puesto.', null);
  perform private.alert_fact(c.id, 'puesto_no_entregado', 'No entregó el puesto', v_detail);
  return 'open';
end $function$;

CREATE OR REPLACE FUNCTION private.outside_to_case(p_guard uuid, p_site uuid, p_case uuid, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.alerts%rowtype;
begin
  for a in select x.* from public.alerts x
            where x.source = 'presence' and x.guard_id = p_guard and x.site_id = p_site and private.alert_kind(x) = 'fuera_del_puesto' and private.relief_case_open(x)
              and not (x.review_pending and x.attend_state is not distinct from 'cumplido')
            for no key update of x
  loop
    if a.case_state = 'escalated' then
      perform private.fault_to_decide(a.id, p_note, null);
    else
      update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = left(p_note, 300) where id = a.id;
    end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(a.title || ' · ' || coalesce(a.detail, ''), 600)
      from public.alerts c where c.id = p_case;
  end loop;
end $function$;

-- "Falta decidir si fue falta" en la tarjeta, solo si en ese caso queda una propuesta.
CREATE OR REPLACE FUNCTION private.alert_card_who(a alerts)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('unattended', private.alert_unattended(a), 'off_hours', private.alert_off_hours(a), 'step', a.step, 'next', private.alert_next(a.id),
      'admin_only', case when private.case_admin_only(a) then private.case_admin_only_text(a) end,
      'close_warning', private.alert_close_warning(a),
      'call_max', (select r.call_max_min from public.alert_rules r
                    where r.kind = private.alert_kind(a) and a.guard_id is not null and a.severity in ('red', 'orange') and a.resolved_at is null and a.case_state <> 'closed'))
    || case when a.case_state = 'escalated' and a.escalated_auto then jsonb_build_object('passed', case
        when a.attend_state = 'cumplido' then case when a.source in ('relief', 'late_start') then 'Puesto cubierto' else 'Lo urgente ya terminó' end
          || case when a.source in ('relief', 'late_start') and a.suggested_fault is null then ': aquí no queda falta por decidir. La administración cierra el caso.' else ': falta decidir si fue falta.' end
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
$function$;

CREATE OR REPLACE FUNCTION public.phone_grant_decide(p_alert uuid, p_mode text, p_uses integer DEFAULT 1, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_who text;
  v_ph uuid;
  v_msg text;
  v_note text := left(private.norm_text(p_note), 120);
begin
  -- El sitio antes que la alerta: el caso se cierra con public.case_close, que puede tomarlo.
  perform private.cover_lock((select x.site_id from public.alerts x where x.id = p_alert and private.case_can_act(x)));
  select * into a from public.alerts where id = p_alert for no key update;
  if not found or not coalesce(private.is_admin_of(a.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.guard_id is null or not (private.alert_kind_card(a) ->> 'phone_grant')::boolean
     or coalesce(a.detail, '') not like '%teléfono no registrado%' then
    raise exception 'esta alerta no es de un teléfono no registrado' using errcode = '22023';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if p_mode not in ('uses', 'permanent', 'reject') then
    raise exception 'opción inválida' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = a.guard_id;
  select full_name into v_who from public.profiles where id = v_uid;
  v_name := coalesce(v_name, 'el guarda');

  if p_mode = 'uses' then
    if p_uses is null or p_uses < 1 or p_uses > 5 then
      raise exception 'elige de 1 a 5 veces' using errcode = '22023';
    end if;
    insert into public.phone_grants (company_id, guard_id, uses_total, uses_left, granted_by, alert_id)
    values (a.company_id, a.guard_id, p_uses, p_uses, v_uid, a.id);
    v_msg := 'Teléfono aprobado para ' || v_name || ': ' || p_uses || (case when p_uses = 1 then ' sola vez' else ' veces' end)
             || ' (vence en 48 h)';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_uses', a.guard_id::text || ':' || p_uses::text || ':alert ' || a.id::text);
  elsif p_mode = 'permanent' then
    select f.id into v_ph from public.company_phones f
     where f.company_id = a.company_id and f.requested_by = a.guard_id and f.status = 'pending'
     order by f.requested_at desc limit 1;
    if v_ph is null then
      raise exception 'este guarda aún no pidió registrar su teléfono: pídale que toque "Pedir registro" o use una cantidad de veces'
        using errcode = '22023';
    end if;
    update public.company_phones set status = 'approved', decided_by = v_uid, decided_at = now() where id = v_ph;
    v_msg := 'Teléfono de ' || v_name || ' aprobado para siempre';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_approved', v_ph::text || ':alert ' || a.id::text);
  else
    update public.company_phones set status = 'revoked', decided_by = v_uid, decided_at = now()
     where company_id = a.company_id and requested_by = a.guard_id and status = 'pending';
    v_msg := 'Teléfono de ' || v_name || ' rechazado';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_rejected', a.guard_id::text || ':alert ' || a.id::text);
  end if;

  v_msg := v_msg || ' por ' || coalesce(v_who, 'administración') || coalesce(' · ' || v_note, '');
  perform public.case_close(a.id, 'justified', null, v_msg);
  return jsonb_build_object('ok', true, 'message', v_msg);
end $function$;

create or replace function private.cover_arrived_apply(p_arrival uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  n public.shift_events%rowtype;
  r record;
  sh public.shifts%rowtype;
  v_hm text;
  v_absent uuid;
  v_ask text;
  u uuid;
begin
  select * into n from public.shift_events e where e.id = p_arrival and e.event = 'cover_arrived';
  if n.id is null then return; end if;
  v_hm := private.hora(n.company_id, coalesce(n.happened_at, now()));
  select * into sh from public.shifts where id = n.shift_id;
  -- Un turno de cobertura creado al vuelo no tiene guarda ausente que juzgar.
  v_absent := case when sh.id is not null and coalesce(sh.notes, '') not like 'Cobertura:%'
                        and sh.guard_id is distinct from n.actor_id then sh.guard_id end;
  for r in
    update public.alerts a
       set guard_id = coalesce(v_absent, a.guard_id)
     where a.cover_event = n.ref_id and a.source in ('relief', 'late_start') and a.attend_state is distinct from 'cumplido' and a.resolved_at is null
       and a.case_state <> 'closed'
    returning a.id, a.company_id, a.site_id, a.post_id, a.title, a.cover_name, a.guard_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
            'Cubierto: ' || coalesce(r.cover_name, 'quien cubría') || ' llegó al sitio a las ' || v_hm
            || case when n.via = 'qr' then ' (escaneó el QR de la entrada)' when n.via = 'manual' then ' (lo marcó en la app, sin GPS)' else ' (GPS dentro del sitio)' end || '. La emergencia está resuelta.');
    perform private.alert_commit('cubierto', r.id, p_who => n.actor_id, p_note => r.cover_name);
    -- Con el puesto ya cubierto, quién faltó y a qué lo dice su dueña. Si aquí no queda falta por decidir, no se pide decidirla.
    v_ask := private.case_faults_write(r.id, true);
    update public.alerts set review_pending = v_ask is not null where id = r.id;
    perform private.alert_climb(r.id, 'decidir', 'Puesto cubierto: pasó al administrador para decidir.');
    perform private.fault_message(r.id, (select z.fault_guard_id from public.alerts z where z.id = r.id), 'escalated',
            coalesce('Puesto cubierto, por decidir. ' || v_ask || ' La administración decide si fue falta o justificada.',
                     'Puesto cubierto. Aquí no queda falta por decidir: la administración cierra el caso.'), 'system', p_name => 'Sistema');
    insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, 'Sistema', 'Sistema', 'respuesta',
            left(r.title || ' · Cubierto: ' || coalesce(r.cover_name, '?') || ' llegó a las ' || v_hm, 2000), now());
    -- Solo el administrador debe decidir: aviso a su teléfono. Monitoreo ve el cambio en pantalla.
    for u in select p.id from public.profiles p
              where p.company_id = r.company_id and p.active and p.role::text = 'company_admin' loop
      perform private.push_enqueue(u, r.company_id, 'alert', case when v_ask is not null then '📋 Puesto cubierto, falta por decidir' else '📋 Puesto cubierto, caso por cerrar' end,
        r.title || ' · ' || coalesce(v_ask || ' Decida si fue falta o justificada.', 'Aquí no queda falta por decidir. Revise el caso y ciérrelo.'),
        'cover_decide:' || r.id::text || ':' || u::text,
        jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
    end loop;
  end loop;
  -- Lo que ese puesto tenía abierto sin estar ligado a esta cobertura (la roja nació después del aviso) también termina.
  perform private.cover_fills_post(n.ref_id);
  return;
exception when others then
  perform private.server_error('cover_arrived_apply', sqlerrm);
  return;
end $$;

create or replace function private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  r record;
  l record;
  x record;
  v_site_name text;
  v_post_name text;
  v_gname text;
  -- La hora que se dice es la del hecho (la del toque), no la de cuando entró el aviso: una recepción sin señal entra tarde.
  v_at timestamptz := coalesce((select coalesce(h.happened_at, h.created_at) from public.post_handovers h where h.id = p_ref),
                               (select coalesce(v.happened_at, v.created_at) from public.shift_verifications v where v.id = p_ref),
                               now());
  v_hm text := private.hora((select s.company_id from public.sites s where s.id = p_site), v_at);
  v_n int := 0;
  v_absent uuid;
  v_ask text;
  v_text text;
  v_ev uuid;
  -- El puesto que tiene: el que acaba de recibir (p_ref es la recepción) o el que ya tenía (p_ref es el inicio de turno).
  v_post uuid := coalesce((select h.post_id from public.post_handovers h where h.id = p_ref),
                          (select sp.id from public.site_posts sp cross join lateral private.post_guards(sp.id) g
                            where sp.site_id = p_site and sp.active and g.guard_id = p_guard and g.counts limit 1));
  v_inside boolean := exists (select 1 from public.shift_verifications v where v.id = p_ref and v.within_perimeter);
  v_did text := coalesce(' recibió ' || (select sp.name from public.site_posts sp where sp.id = v_post), ' inició turno') || ' a las ';
begin
  select full_name into v_gname from public.profiles where id = p_guard and role::text = 'guard';
  if v_gname is null then return 0; end if;
  -- Sin puestos no hay qué recibir: lo único que prueba que llegó es iniciar turno dentro del sitio. Con puesto, el hecho es que lo
  -- tiene; que falte la ubicación tiene su propio aviso y no deja de contar a nadie.
  if v_post is null and (not v_inside or exists (select 1 from public.site_posts sp where sp.site_id = p_site and sp.active)) then return 0; end if;
  for r in
    select e.id as ev, e.company_id, e.shift_id, e.covered_by, e.covered_by_name, e.cover_from, e.cover_kind,
           e.needs_arrival, sh.guard_id as shift_guard, sh.notes, st.name as site_name,
           ar.happened_at as arrived_at
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      join public.sites st on st.id = e.site_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.event = 'covered' and e.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and (private.shift_post(e.shift_id) is null or private.shift_post(e.shift_id) = v_post)
       and private.cover_open(e.id)
       and private.cover_relieved_by(e.id, p_guard, v_post)
       -- Un puesto de dos pide dos: mientras falte alguien, quien cubre o viene a cubrir sigue haciendo falta (Isaac, 23 dic).
       -- En un sitio sin puestos no hay cupo que contar.
       and (v_post is null or exists (select 1 from private.cover_excess(p_site, v_post) o where o.event_id = e.id))
  loop
    v_text := coalesce(r.covered_by_name, 'Quien cubría') || ' cubrió'
              || case when r.arrived_at is not null
                      then ' (llegó al sitio a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), r.arrived_at) || ')'
                      else ' (iba en camino, no había marcado llegada)' end
              || '. ' || v_gname || v_did || v_hm || case when v_inside then ' con GPS dentro del sitio' else '' end || ': la cobertura terminó sola.';
    insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                     actor_role, reason, ref_id, source_id)
    values (r.company_id, p_site, r.shift_id, r.shift_guard, 'cover_ended', 'app', clock_timestamp(), p_guard, v_gname, 'guard',
            left(v_text, 500), r.ev, r.ev)
    on conflict do nothing
    returning id into v_ev;
    if v_ev is null then continue; end if;
    v_n := v_n + 1;

    -- El turno de cobertura creado al vuelo ya cumplió: sin esto saldría "sin llegada" del supervisor.
    update public.shifts set cancelled = true
     where id = r.shift_id and coalesce(notes, '') like 'Cobertura:%';

    v_absent := case when coalesce(r.notes, '') not like 'Cobertura:%' and r.shift_guard is distinct from r.covered_by
                     then r.shift_guard end;

    -- Si el supervisor iba en camino y nunca llegó, la alerta pasa al administrador igual que al llegar.
    for l in
      update public.alerts a
         set guard_id = coalesce(v_absent, a.guard_id)
       where a.cover_event = r.ev and a.source in ('relief', 'late_start') and a.attend_state is distinct from 'cumplido' and a.resolved_at is null
         and a.case_state <> 'closed'
      returning a.id, a.company_id, a.site_id
    loop
      perform private.alert_commit('cubierto', l.id, p_who => p_guard, p_note => v_gname);
      v_ask := private.case_faults_write(l.id, true);
      update public.alerts set review_pending = v_ask is not null where id = l.id;
      perform private.alert_climb(l.id, 'decidir', 'Puesto cubierto por el guarda: pasó al administrador para decidir.');
      perform private.fault_message(l.id, (select z.fault_guard_id from public.alerts z where z.id = l.id), 'escalated',
              coalesce('Puesto cubierto por el guarda, por decidir. ' || v_ask || ' La administración decide si fue falta o justificada.',
                       'Puesto cubierto por el guarda. Aquí no queda falta por decidir: la administración cierra el caso.'), 'system', p_name => 'Sistema');
    end loop;

    -- En el caso queda todo: hora del guarda y cierre de la cobertura (la llegada del supervisor ya está en su línea de tiempo).
    for l in select a.id, a.company_id, a.site_id from public.alerts a
              where a.cover_event = r.ev and a.case_state <> 'closed'
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'timeline', v_text);
    end loop;

    -- "Dijo que cubría y no ha llegado": ya no aplica, el guarda está en el puesto.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
             resolved_note = v_gname || v_did || v_hm
       where a.shift_id = r.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
              'Caso resuelto · ' || v_gname || v_did || v_hm);
    end loop;

    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_guard, 'shift_cover_ended', r.covered_by,
            r.site_name || ' · la cobertura de ' || coalesce(r.covered_by_name, '?') || ' terminó: ' || v_gname || v_did || v_hm);

    perform private.cover_off_notify(r.ev);
  end loop;

  -- Guardas que mandaron a cubrir este puesto: si esta recepción los releva (la misma pregunta que arriba) y ya no caben
  -- (private.cover_excess), quedan libres y se les avisa. Al que va en camino, "Ya no vaya"; al que ya llegó y no había
  -- recibido, "el puesto ya tiene guarda". Antes solo se liberaba a supervisores y administradores (Isaac, 23 dic 2026).
  if v_post is not null then
    select st.name, sp.name into v_site_name, v_post_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id where sp.id = v_post;
    for x in
      select o.event_id, o.shift_id, o.user_id, o.name, o.arrived_at, e.company_id
        from private.cover_excess(p_site, v_post) o
        join public.shift_events e on e.id = o.event_id
       where e.cover_kind = 'guard' and o.user_id is distinct from p_guard
         and private.cover_relieved_by(o.event_id, p_guard, v_post)
    loop
      v_text := case when x.arrived_at is null
                  then coalesce(x.name, 'Quien iba') || ' ya no va a cubrir ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || ', antes de que llegara. Se le avisó que ya no vaya y queda libre.'
                  else coalesce(x.name, 'Quien cubría') || ' ya no cubre ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || '. ' || coalesce(x.name, 'Quien cubría')
                       || ' había llegado a las ' || private.hora(x.company_id, x.arrived_at)
                       || ' y no había recibido el puesto. Se le avisó que queda libre.' end;
      continue when not private.cover_stand_down(x.event_id, v_text, 'app', clock_timestamp(), p_guard, v_gname, 'guard');
      v_n := v_n + 1;
      -- Quien lo mandó lo ve en el caso, esté abierto o ya cerrado.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
        from public.alerts a where a.cover_event = x.event_id;
      -- Si ya le había salido "no ha llegado", deja de aplicar: ya no tiene que ir.
      for l in
        update public.alerts a
           set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
               resolved_note = v_gname || ' recibió el puesto a las ' || v_hm
         where a.shift_id = x.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
        returning a.id, a.company_id, a.site_id
      loop
        insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
        values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
                'Caso resuelto · ' || v_gname || ' recibió el puesto a las ' || v_hm);
      end loop;
      perform private.cover_off_notify(x.event_id);
    end loop;
  end if;
  return v_n;
end $$;

create or replace function private.late_start_close(p_guard uuid, p_site uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  r record;
  v_n int := 0;
  v_note text := 'El guarda inició turno a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), p_at);
begin
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_note || '. Su puesto sigue sin nadie que lo haya recibido.'
    from public.alerts a
   where a.guard_id = p_guard and a.site_id = p_site and a.resolved_at is null and a.case_state <> 'closed'
     and private.start_ends(a, p_guard, p_site, p_at) is false
     and not exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.body like 'El guarda inició turno a las %');
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_note
     where a.guard_id = p_guard and a.site_id = p_site and a.resolved_at is null and private.start_ends(a, p_guard, p_site, p_at)
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_note);
    perform private.case_faults_write(r.id, true);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function private.alert_case_sync()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  v_close boolean := false;
begin
  if tg_op = 'INSERT' then
    if new.guard_id is not null and new.suggested_fault is null then
      new.suggested_fault := case
        when new.source in ('photo', 'photo_gap') then 'photo_missing'
        when new.source = 'round' and new.kind = 'ronda_fuera_del_sitio' then 'off_site'
        when new.source = 'round' and new.kind = 'ronda_sin_ubicacion' then null
        when new.source = 'round' then 'round_missed'
        else null end;
    end if;
    -- "No ha iniciado su turno" nace por revisar; si fue ausencia o llegada tarde lo dice private.case_faults cuando ya se sabe.
    new.review_pending := (new.suggested_fault is not null or new.source = 'late_start' and new.severity = 'orange' and new.guard_id is not null) and new.reviewed_at is null and new.resolved_at is null;
    v_close := new.reviewed_at is not null and new.case_state <> 'closed';
  else
    if new.case_state <> 'closed' then
      -- Cierre por otro camino (la condición se corrigió, el relevo se decidió, etc.).
      if new.reviewed_at is not null and old.reviewed_at is null then
        v_close := true;
      elsif new.resolved_at is not null and old.resolved_at is null and new.resolved_by is null then
        -- "No ha iniciado su turno": el guarda llegó. La alerta ya no está activa, pero la llegada tarde
        -- queda "por revisar" hasta que el supervisor la confirme o la justifique.
        -- Igual la de quien se fue sin entregar y el administrador le cerró el turno: la decide una persona.
        v_close := not (new.source in ('late_start', 'relief') and new.review_pending);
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
end $$;

create or replace function private.post_case_filled(a alerts, p_fault boolean, p_what text, p_note text, p_who text, p_by uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
begin
  -- Ya estaba cubierto y contado a la administración: quien recibe después no lo cuenta otra vez. La falta la pone al día el reloj.
  if a.case_state = 'escalated' and a.attend_state is not distinct from 'cumplido' then return; end if;
  -- Ya la tenía el administrador, solo él la cierra (como cuando quien iba a cubrir no llegó) o falta alguien que no llegó: deja de sonar,
  -- pero lo decide él (R15, R19). Si no, se cierra sola.
  if a.source = 'late_start' or a.review_pending or p_fault or a.case_state = 'escalated' or private.case_admin_only(a) 
     or exists (select 1 from private.case_faults(a) f where f.fault in ('absent', 'not_received')) then
    perform private.fault_to_decide(a.id, p_what, p_who);
    -- El puesto ya lo tiene otro: a quien iba no se le espera más, y queda escrito quién lo tiene de verdad.
    if a.attend_state is distinct from 'cumplido' and (a.attend_state is not null or a.case_state = 'escalated') then
      perform private.alert_commit('cubierto', a.id, p_who => p_by, p_note => p_who);
    end if;
  else
    update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = p_note where id = a.id;
  end if;
end $$;

create or replace function private.shift_end_close()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_who text;
  v_admin boolean;
begin
  if new.kind not in ('reception', 'delivery') then return null; end if;
  select coalesce(full_name, 'otro guarda') into v_who from public.profiles where id = new.actor_id;
  for a in
    select x.* from public.alerts x
     where x.post_id = new.post_id and private.relief_case_open(x)
       and private.handover_ends(x, new)
     order by x.created_at, x.id
     for no key update of x
  loop
    v_admin := private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null;
    if new.kind = 'delivery' and v_admin then
      -- Su entrega llegó tarde (estaba sin señal): el puesto sigue sin nadie y la falta la decide el administrador.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
              v_who || ' registró la entrega del puesto después de que la administración cerró su turno. El puesto sigue sin guarda.');
    elsif new.kind = 'reception' and a.source = 'relief' and not a.review_pending and not v_admin and private.case_post_empty(a) and exists (
            select 1 from (select l.kind, l.created_at, l.happened_at from public.post_handovers l
                            where l.post_id = new.post_id and l.kind in ('reception', 'delivery') and l.id <> new.id and l.created_at <= new.created_at
                            order by l.created_at desc, l.id desc limit 1) d
             where d.kind = 'delivery' and a.created_at >= d.created_at
               and coalesce(new.happened_at, new.created_at) <= coalesce(d.happened_at, d.created_at) + interval '5 minutes')
          and not exists (select 1 from private.case_faults(a) f where f.fault in ('absent', 'not_received')) then
      -- Recibió a tiempo, pero su aviso entró tarde (estaba sin señal): el relevo fue a tiempo y no hay falta que decidir,
      -- aunque el caso ya lo tuviera el administrador. La hora ya viene comprobada (private.entry_at); si no se pudo comprobar, es la de llegada.
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Resuelta: ' || v_who || ' recibió el puesto a las ' || private.hora(a.company_id, coalesce(new.happened_at, new.created_at))
                           || ', pero su teléfono no tenía señal y el aviso entró tarde. El relevo fue a tiempo: no hay falta que decidir.'
       where id = a.id;
    elsif new.kind = 'reception' then
      perform private.post_case_filled(a, v_admin, 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda.', 'Resuelta: llegó el relevo.', v_who, new.actor_id);
    elsif private.case_post_empty(a) and exists (select 1 from private.post_empty(new.post_id)) then
      -- Entregó un puesto que ya estaba solo: sigue solo. La roja no se apaga ni nace otra (R19, un solo caso).
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_who || ' registró la entrega del puesto. Sigue sin guarda.');
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Resuelta: el guarda entregó el puesto.'
       where id = a.id;
    end if;
    -- El aviso de los 30 min de un turno que ya está en este caso ("El puesto sigue sin guarda") no abre otro.
    if new.kind = 'reception' then
      insert into public.alert_merged (source, source_id, case_alert, title)
      select 'late_start', md5(sh.id::text || '|30')::uuid, a.id, 'El puesto sigue sin guarda (30 min)'
        from public.shifts sh
       where sh.site_id = new.site_id and sh.starts_at > now() - interval '24 hours' and sh.starts_at <= now()
         and ((a.source = 'late_start' and a.source_id = md5(sh.id::text || '|late')::uuid)
              or exists (select 1 from public.alert_merged g
                          where g.case_alert = a.id and g.source = 'late_start' and g.source_id = md5(sh.id::text || '|late')::uuid))
      on conflict do nothing;
    end if;
  end loop;
  return null;
end $$;

create or replace function private.alert_ladder_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  r record;
  a public.alerts%rowtype;
  v_n int := 0;
begin
  -- Quien iba a un puesto y no llegó a su hora, o ya no puede ir. Haya o no una alerta.
  for r in
    select e.id, e.site_id, m.broken_why
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
      left join public.shift_cover_eta t on t.event_id = e.id
      cross join lateral private.cover_promise(e.id) m
     where e.event = 'covered' and e.needs_arrival and e.happened_at > now() - interval '24 hours'
       and not m.valid and (t.broken_at is null or t.broken_why in ('pide', 'cambio') and m.till <= now())
       and private.cover_open(e.id)
       and not exists (select 1 from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = e.id)
     order by e.site_id, e.happened_at, e.id limit 100
  loop
    begin
      continue when not private.cover_lock(r.site_id, false);
      perform private.alert_commit(case when r.broken_why = 'sin_poder' then 'sin_poder' else 'vence' end, p_event => r.id);
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('alert_ladder_tick', 'envío ' || r.id::text || ': ' || sqlerrm);
    end;
  end loop;

  for r in
    select x.id, x.site_id
      from public.alerts x
     where x.case_state <> 'closed' and x.resolved_at is null and x.reviewed_at is null and x.source <> 'panic'
       and x.severity in ('red', 'orange')
     order by x.site_id, x.created_at, x.id limit 1000
  loop
    begin
      select * into a from public.alerts x where x.id = r.id for no key update skip locked;
      continue when a.id is null or a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null;
      -- Con la causa terminada nadie llega tarde: si el guarda no contesta y vuelve a contar, ahí vence.
      if a.attend_state in ('en_camino', 'tomada', 'en_sitio') and not private.alert_cause_over(a) then
        if a.attend_how = 'cubre' then
          -- El turno que iba a cubrir terminó o lo cancelaron.
          if a.attend_state = 'en_camino' and not exists (select 1 from private.post_on_way(a.site_id, a.post_id) o where o.event_id = a.cover_event)
             and not exists (select 1 from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = a.cover_event) then
            continue when not private.cover_lock(a.site_id, false);
            perform private.alert_commit('sin_poder', p_event => a.cover_event, p_note => 'el turno que iba a cubrir terminó o lo cancelaron');
          end if;
        elsif a.attend_eta <= now() then
          perform private.alert_commit('vence', a.id);
          v_n := v_n + 1;
        elsif not exists (select 1 from public.profiles pr where pr.id = a.attend_by and pr.active) then
          perform private.alert_commit('sin_poder', a.id);
          v_n := v_n + 1;
        end if;
      end if;
      if private.alert_climb(a.id, 'tiempo') then v_n := v_n + 1; continue; end if;
      if private.alert_repeats(a.id) then perform private.alert_ring(a.id); v_n := v_n + 1; end if;
    exception when others then
      perform private.server_error('alert_ladder_tick', 'alerta ' || r.id::text || ': ' || sqlerrm);
    end;
  end loop;
  perform private.case_faults_tick();
  return v_n;
end $$;

-- Un hecho que lleva su propio caso (la ausencia de uno, la salida de otro) no se junta a la roja del puesto ni la recibe.
create or replace function private.alert_one_case()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  m public.alerts%rowtype;
  v_takes boolean;
begin
  if new.site_id is null or new.source not in ('late_start', 'relief')
     or exists (select 1 from private.alert_kinds k where k.kind = new.kind and k.own_case) then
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
     and (a.post_id = new.post_id
          or ((a.post_id is null or new.post_id is null) and a.source = new.source and a.guard_id = new.guard_id))
     and a.attend_state is distinct from 'cumplido'
     and not exists (select 1 from private.alert_kinds k where k.kind = a.kind and k.own_case)
     and ((new.kind <> 'puesto_no_entregado' and a.kind <> 'puesto_no_entregado')
          or a.guard_id is not distinct from new.guard_id)
   -- Lo que dice que el puesto está solo va al caso que ya lo dice: una sola roja por puesto. Lo demás, al caso de ese guarda.
   -- Toma el caso: si alguien lo está cerrando, espera y aquí ya no aparece, y el aviso nace solo. Juntado a un caso cerrado se perdería.
   order by (private.case_post_empty(new) and private.case_post_empty(a)) desc, (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1
     for no key update;
  if not found then
    return new;
  end if;
  -- "Puesto sin guarda" manda sobre cualquier otra cosa que diga el caso: el título siempre dice lo que pasa ahora.
  v_takes := new.severity = 'red' and (m.severity <> 'red' or private.case_post_empty(new) and not private.case_post_empty(m));
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            -- Si el caso toma el aviso nuevo, en su historial queda lo que decía antes; si no, queda el aviso nuevo.
            left(case when v_takes then 'Antes decía: ' || m.title || coalesce(' · ' || m.detail, '')
                      else new.title || coalesce(' · ' || new.detail, '') end, 600));
    if v_takes then
      perform private.alert_fact(m.id, new.kind, new.title, new.detail, 'red');
    end if;
  exception when others then
    perform private.server_error('alert_one_case', sqlerrm);
    return new;
  end;
  return null;
end $$;

-- La llegada se anota antes de cerrar su aviso, igual que al iniciar turno en el teléfono.
create or replace function public.mark_arrival(p_shift uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_gname text;
  v_reason text := left(btrim(coalesce(p_reason, '')), 300);
  v_role text;
  v_mark uuid;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null
     or not (private.photo_manages_site(v_site.id) or private.monitor_company() = v_site.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  if length(v_reason) < 3 then
    raise exception 'Escribe el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if exists (select 1 from public.arrival_marks where shift_id = p_shift) then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  -- La puerta única valida que el estado lo permita (si no, rechaza en español) y anota el hecho.
  insert into public.arrival_marks (company_id, site_id, shift_id, guard_id, guard_name, reason, marked_by, marked_name, marked_role)
  values (v_site.company_id, v_site.id, p_shift, sh.guard_id, v_gname, v_reason, v_uid, v_name, v_role)
  on conflict (shift_id) do nothing
  returning id into v_mark;
  perform private.shift_apply(p_shift, 'arrival', 'manual', now(), v_uid, v_reason, null, v_mark, null, null, v_name, v_role);
  perform private.late_start_close(sh.guard_id, sh.site_id, now());
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'arrival_marked', sh.guard_id,
          v_site.name || ' · ' || coalesce(v_gname, '') || ' · ' || v_reason);
end $$;


-- ───────────────────────── 4. Cerrar, cambiar y reabrir ─────────────────────────

-- La persona de la falta al cerrar o cambiar un caso como falta. p_seen: la que se vio en pantalla; vacía, la de una app o página de antes, que
-- solo vale si el caso todavía dice esa persona. Si no se puede registrar, dice por qué.
create function private.fault_person_check(a public.alerts, p_seen uuid, p_recorded uuid, p_seen_fault text) returns table (guard_id uuid, shift_id uuid)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  f record;
  v_now text;
  v_seen text;
begin
  if a.source not in ('relief', 'late_start') then
    if a.guard_id is null then
      raise exception 'esta alerta no es de un guarda: no se le puede registrar una falta' using errcode = '22023';
    end if;
    return query select a.guard_id, null::uuid;
    return;
  end if;
  select q.guard_id, q.shift_id, q.fault into f from private.case_faults(a) q where q.fault is not null order by q.ord limit 1;
  select p.full_name into v_now from public.profiles p where p.id = f.guard_id;
  select p.full_name into v_seen from public.profiles p where p.id = p_seen;
  if p_seen is null then
    -- Una app de antes no dice qué vio: lo escrito en el caso es lo único que mostraba.
    if f.guard_id is null or p_recorded is null and a.case_state = 'closed' then
      raise exception '%', case when f.guard_id is null then 'Según los registros nadie faltó. Ciérrelo como justificada, o registre la falta desde la web.'
                                else 'Para registrar esta falta, use la web: ahí se ve de quién es.' end using errcode = '22023';
    elsif p_recorded is distinct from f.guard_id then
      raise exception 'No se guardó: la posible falta acaba de cambiar a %. Vuelva a intentarlo en un minuto.', v_now using errcode = '22023';
    end if;
  elsif p_seen_fault = 'none' then
    -- Vio "nadie faltó" y aun así la registra: puede no estar de acuerdo, si los registros siguen diciendo lo mismo.
    if f.guard_id is not null then
      raise exception 'No se guardó: ahora los registros sí muestran una posible falta de %: %. Revise el caso y vuelva a cerrarlo.', v_now, lower(private.fault_label(f.fault)) using errcode = '22023';
    elsif p_seen is distinct from a.guard_id and p_seen is distinct from p_recorded then
      raise exception 'No se guardó: este caso no es de %. Revíselo y vuelva a cerrarlo.', coalesce(v_seen, 'esa persona') using errcode = '22023';
    end if;
  elsif f.guard_id is null then
    raise exception 'No se guardó: según los registros ya no es falta de %. Revise el caso y vuelva a cerrarlo.', coalesce(v_seen, 'esa persona') using errcode = '22023';
  elsif f.guard_id <> p_seen then
    raise exception 'No se guardó: ahora la posible falta es de %, no de %. Revise el caso y vuelva a cerrarlo.', v_now, v_seen using errcode = '22023';
  elsif p_seen_fault <> f.fault then
    raise exception 'No se guardó: la posible falta de % ahora es %, no %. Revise el caso y vuelva a cerrarlo.', v_now, lower(private.fault_label(f.fault)), lower(private.fault_label(p_seen_fault)) using errcode = '22023';
  end if;
  return query select coalesce(f.guard_id, p_seen), f.shift_id;
end $$;

-- El aviso de una falta lleva su propio tipo: al tocarlo se abre "Mis faltas" en esa falta, no una conversación que puede ser de otro.
create function private.fault_push(a public.alerts, p_guard uuid, p_title text, p_body text, p_key text, p_ttl interval) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.push_enqueue(p_guard, a.company_id, 'falta', p_title, p_body, p_key || ':' || a.id::text || ':' || extract(epoch from clock_timestamp())::bigint::text || ':' || p_guard::text,
                               jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), p_ttl);
exception when others then
  perform private.server_error('fault_push', sqlerrm);
end $$;
create function private.case_place(a public.alerts) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select sp.name from public.site_posts sp where sp.id = a.post_id), (select st.name from public.sites st where st.id = a.site_id), a.title)
$$;

drop function public.case_close(uuid, text, text, text);

create or replace function public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text DEFAULT NULL::text, p_note text DEFAULT NULL::text, p_guard_id uuid DEFAULT NULL::uuid, p_seen_fault text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_who text;
  v_note text := left(private.norm_text(p_note), 300);
  v_ft text := p_fault_type;
  v_text text;
  f record;  -- la persona de la falta
  v_fname text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'not_received', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué se cierra así' using errcode = '22023';
  end if;
  -- El sitio antes que la alerta, como quien manda a cubrir: al cerrarla se anota también en el turno de quien faltó. Un pánico no espera.
  perform private.cover_lock((select x.site_id from public.alerts x where x.id = p_alert_id and x.source in ('relief', 'late_start') and private.case_can_act(x)));
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if private.case_admin_only(a) and not private.is_admin_of(a.company_id) then
    raise exception '%', private.case_admin_only_text(a) using errcode = '42501';
  end if;
  if p_outcome = 'fault' then
    select * into f from private.fault_person_check(a, p_guard_id, a.fault_guard_id, p_seen_fault);
  elsif a.source in ('relief', 'late_start') then
    -- Justificada: queda escrito de quién era la posible falta que se decidió. Nunca se rechaza.
    select q.guard_id, q.shift_id into f from private.case_faults(a) q where q.fault is not null order by q.ord limit 1;
  else
    select a.guard_id, null::uuid as shift_id into f;
  end if;
  select full_name into v_fname from public.profiles where id = f.guard_id;
  select full_name into v_name from public.profiles where id = v_uid;
  v_text := case when p_outcome = 'fault' then 'Falta de ' || v_fname || ': ' || private.fault_label(v_ft) else 'Justificada' end;

  update public.alerts
     set fault_guard_id = f.guard_id, fault_shift_id = f.shift_id,
         case_state = 'closed', case_outcome = p_outcome, fault_type = v_ft, case_note = v_note,
         closed_at = now(), closed_by = v_uid, closed_name = v_name, closed_role = v_role,
         review_pending = false,
         resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note,
         reviewed_at = now(), reviewed_by = v_uid, review_note = v_note,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set reviewed_by = v_uid, reviewed_at = now(),
           review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, note)
  values (a.company_id, a.id, a.site_id, coalesce(f.guard_id, a.guard_id), 'closed', v_uid, v_name, v_role, p_outcome, v_ft, v_note);
  perform private.fault_message(a.id, f.guard_id, 'resolved', 'Caso cerrado · ' || v_text || ' · ' || v_note, v_role, v_uid, v_name);
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category,
                                 body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · RESUELTA: ' || v_text || ' · ' || v_note, 2000), now());
  end if;
  -- Al guarda solo le llega el cierre que lo afecta: una FALTA en su historial (Isaac 2026-12-18). Un cierre
  -- justificado no le pide nada; la consecuencia, si la hay, le llega aparte ("Tienes una consecuencia por firmar").
  if p_outcome = 'fault' and f.guard_id <> v_uid then
    perform private.fault_push(a, f.guard_id, 'Se registró una falta en su historial',
      private.fault_label(v_ft) || ' · ' || private.case_place(a) || '. Abra Mis faltas, en Inicio, para verla y dar su versión.', 'case_closed', interval '12 hours');
  end if;
  -- La falta de cada uno de los demás va en su propio caso (R15).
  perform private.case_faults_write(a.id, true);
end $$;

drop function public.case_change(uuid, text, text, text, text);

create or replace function public.case_change(p_alert_id uuid, p_outcome text, p_fault_type text, p_note text, p_reason text, p_guard_id uuid DEFAULT NULL::uuid, p_seen_fault text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_ft text := p_fault_type;
  v_note text := left(private.norm_text(p_note), 300);
  v_reason text := left(private.norm_text(p_reason), 300);
  v_from text;
  f record;  -- la persona de la falta desde ahora
  v_fname text;
  v_old uuid;  -- a quien se le quita
  v_oname text;
  v_to text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'not_received', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué cambias el resultado' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.is_admin_of(a.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' then
    select * into f from private.fault_person_check(a, p_guard_id, a.fault_guard_id, p_seen_fault);
  else
    select a.fault_guard_id as guard_id, a.fault_shift_id as shift_id into f;
  end if;
  if a.case_outcome = p_outcome and a.fault_type is not distinct from v_ft and a.fault_guard_id is not distinct from f.guard_id then
    raise exception 'el resultado es el mismo' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  if a.case_outcome = 'fault' and (p_outcome <> 'fault' or a.fault_guard_id is distinct from f.guard_id) then v_old := a.fault_guard_id; end if;
  select full_name into v_fname from public.profiles where id = f.guard_id;
  select full_name into v_oname from public.profiles where id = a.fault_guard_id;
  v_from := case when a.case_outcome = 'fault' then 'Falta' || coalesce(' de ' || v_oname, '') || ': ' || private.fault_label(a.fault_type) else 'Justificada' end;
  v_to := case when p_outcome = 'fault' then 'Falta' || coalesce(' de ' || v_fname, '') || ': ' || private.fault_label(v_ft) else 'Justificada' end;
  update public.alerts
     set fault_guard_id = f.guard_id, fault_shift_id = f.shift_id, case_outcome = p_outcome, fault_type = v_ft, case_note = coalesce(v_note, a.case_note),
         changed_at = now(), changed_name = v_name, change_reason = v_reason,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end,
         review_note = coalesce(v_note, a.case_note)
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  -- La falta pasa de una persona a otra: cada una tiene su renglón y su mensaje, y ninguna lee el de la otra.
  if v_old is not null and v_old is distinct from f.guard_id then
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                          actor_role, outcome, prev_outcome, prev_fault_type, affected_user, note)
    values (a.company_id, a.id, a.site_id, v_old, 'changed', v_uid, v_name, 'admin',
            'justified', a.case_outcome, a.fault_type, a.closed_by, 'La administración revisó el caso: la falta no era suya.');
    perform private.fault_message(a.id, v_old, 'changed', 'Resultado corregido por Administración: se anuló la falta de ' || v_oname, 'admin', v_uid, v_name);
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, coalesce(f.guard_id, a.guard_id), 'changed', v_uid, v_name, 'admin',
          p_outcome, v_ft, a.case_outcome, a.fault_type, a.closed_by, v_reason);
  perform private.fault_message(a.id, f.guard_id, 'changed',
          'Resultado corregido por Administración: ' || case when v_old is distinct from f.guard_id and v_old is not null then '' else v_from || ' → ' end || v_to || ' · ' || v_reason, 'admin', v_uid, v_name);
  if v_old is not null then
    perform private.fault_push(a, v_old, 'Se anuló una falta de su historial', private.case_place(a) || '. Está en Mis faltas, en Inicio.', 'case_annulled', interval '12 hours');
  end if;
  if p_outcome = 'fault' and f.guard_id is not null then
    perform private.fault_push(a, f.guard_id, 'Se registró una falta en su historial',
      private.fault_label(v_ft) || ' · ' || private.case_place(a) || '. Abra Mis faltas, en Inicio, para verla y dar su versión.', 'case_changed', interval '12 hours');
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_outcome_changed', coalesce(f.guard_id, a.guard_id), v_from || ' → ' || v_to || ' · ' || a.id::text);
end $$;

create or replace function public.case_reopen(p_alert_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_reason text := left(private.norm_text(p_reason), 300);
  v_site text;
  n public.alerts%rowtype;
begin
  -- El sitio antes que la alerta, como todo lo que mira quién va.
  perform private.cover_lock((select x.site_id from public.alerts x where x.id = p_alert_id and private.is_admin_of(x.company_id)));
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.is_admin_of(a.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué lo reabres' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.alerts
     set case_state = 'open', reopen_count = reopen_count + 1,
         case_outcome = null, fault_type = null, case_note = null,
         closed_at = null, closed_by = null, closed_name = null, closed_role = null,
         changed_at = null, changed_name = null, change_reason = null,
         resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null,
         reviewed_at = null, reviewed_by = null, review_outcome = null, review_note = null,
         -- El compromiso de antes se borra y el color es el suyo. Quién va a cubrir se mira abajo, en el envío.
         attend_state = null, attend_how = null, attend_by = null, attend_name = null, attend_eta = null, attend_note = null,
         cover_state = null, cover_event = null, cover_shift = null, cover_by = null, cover_name = null, cover_eta = null, cover_since = null,
         severity = private.alert_true_color(a), attend_orig_sev = null
   where id = a.id returning * into n;
  n := private.alert_who_goes(n, a, true);
  update public.alerts
     set attend_state = n.attend_state, attend_how = n.attend_how, attend_by = n.attend_by, attend_name = n.attend_name, attend_eta = n.attend_eta,
         attend_since = n.attend_since, attend_moved = n.attend_moved, cover_state = n.cover_state, cover_event = n.cover_event, cover_shift = n.cover_shift,
         cover_by = n.cover_by, cover_name = n.cover_name, cover_eta = n.cover_eta, cover_since = n.cover_since
   where id = n.id;
  perform private.alert_climb(a.id, 'reabre', p_by => v_uid);
  if n.attend_state = 'cumplido' then
    perform private.fault_to_decide(n.id, coalesce(n.attend_name, 'Un guarda') || ' ' || n.attend_note || '.', n.attend_name);
  end if;
  -- Si su guarda salió y volvió sin recibir otra vez, lo ve el mismo reloj que mira el puesto cada minuto. Se le pregunta ya, para que no suene
  -- en falso ese minuto.
  if private.case_post_empty(n) then perform private.post_empty_check(n.post_id); end if;
  if a.source = 'verification' then
    update public.shift_verifications set reviewed_by = null, reviewed_at = null, review_outcome = null
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, coalesce(a.fault_guard_id, a.guard_id), 'reopened', v_uid, v_name, 'admin',
          a.case_outcome, a.fault_type, a.closed_by, v_reason);
  perform private.fault_message(a.id, a.fault_guard_id, 'reopened', 'Caso reabierto por Administración · ' || v_reason, 'admin', v_uid, v_name);
  -- La posible falta se vuelve a preguntar: pudo cambiar desde que se cerró.
  perform private.case_faults_write(a.id, true);
  if a.closed_by is not null and a.closed_by <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(a.closed_by, a.company_id, 'alert',
        'El administrador reabrió un caso que cerraste',
        coalesce(v_site || ' · ', '') || a.title || ' · ' || v_reason,
        'case_reopened:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_reopen push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_reopened', coalesce(a.fault_guard_id, a.guard_id), a.source || ' · ' || a.id::text);
end $$;

create or replace function public.case_escalate(p_alert_id uuid, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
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
  -- La nota puede nombrar a quien faltó.
  perform private.fault_message(a.id, a.fault_guard_id, 'escalated', 'Pasó al administrador' || coalesce(' · ' || v_note, ''), v_role, v_uid, v_name);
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
end $$;


-- ───────────────────────── 5. La consecuencia y la versión de quien faltó ─────────────────────────


create or replace function public.case_consequence_set(p_alert_id uuid, p_kind text, p_note text, p_damage_description text DEFAULT NULL::text, p_damage_amount numeric DEFAULT NULL::numeric, p_missing_minutes integer DEFAULT NULL::integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_note text := left(private.norm_text(p_note), 400);
  v_desc text := left(private.norm_text(p_damage_description), 300);
  v_state text;
  v_exists boolean;
begin
  if p_kind is null or p_kind not in ('none', 'verbal', 'written', 'damage', 'other') then
    raise exception 'elige la consecuencia' using errcode = '22023';
  end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué esta consecuencia' using errcode = '22023';
  end if;
  if p_kind = 'damage' and (v_desc is null or length(v_desc) < 3 or p_damage_amount is null) then
    raise exception 'daño a equipo: describe el equipo y escribe el monto estimado' using errcode = '22023';
  end if;
  if p_damage_amount is not null and (p_damage_amount < 0 or p_damage_amount > 9999999) then
    raise exception 'el monto no es válido' using errcode = '22023';
  end if;
  if p_missing_minutes is not null and (p_missing_minutes < 0 or p_missing_minutes > 100000) then
    raise exception 'los minutos no son válidos' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.fault_guard_id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  if not (private.is_admin_of(a.company_id)
          or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' or a.case_outcome is distinct from 'fault' then
    raise exception 'solo se registra consecuencia en un caso cerrado como falta del guarda' using errcode = '22023';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  v_exists := found;
  -- Una consecuencia vigente solo la cambia el administrador (el supervisor decide la primera).
  if v_exists and c.state <> 'void' and not private.is_admin_of(a.company_id) then
    raise exception 'esta consecuencia ya fue decidida: solo el administrador la cambia' using errcode = '42501';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_state := case when p_kind = 'none' then 'no_action' else 'notified' end;

  if v_exists then
    update public.case_consequences
       set kind = p_kind, note = v_note,
           damage_description = case when p_kind = 'damage' then v_desc end,
           damage_amount = case when p_kind = 'damage' then p_damage_amount end,
           missing_minutes = p_missing_minutes,
           state = v_state, guard_comment = null, answered_at = null,
           decided_by = v_uid, decided_name = v_name, decided_role = v_role, decided_at = now(),
           notified_at = case when p_kind = 'none' then null else now() end,
           guard_id = a.fault_guard_id, site_id = a.site_id, version = version + 1
     where id = c.id;
  else
    insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, damage_description,
                                          damage_amount, missing_minutes, state, decided_by, decided_name,
                                          decided_role, notified_at)
    values (a.id, a.company_id, a.site_id, a.fault_guard_id, p_kind, v_note,
            case when p_kind = 'damage' then v_desc end,
            case when p_kind = 'damage' then p_damage_amount end,
            p_missing_minutes, v_state, v_uid, v_name, v_role,
            case when p_kind = 'none' then null else now() end);
  end if;

  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, damage_description, damage_amount,
                                              missing_minutes, note)
  values (a.company_id, a.id, a.site_id, a.fault_guard_id, case when v_exists and c.state <> 'void' then 'changed' else 'decided' end,
          v_uid, v_name, v_role, p_kind,
          case when p_kind = 'damage' then v_desc end, case when p_kind = 'damage' then p_damage_amount end,
          p_missing_minutes, v_note);

  perform private.fault_message(a.id, a.fault_guard_id, 'consequence', 'Consecuencia: ' || private.consequence_label(p_kind) || ' · ' || v_note, v_role, v_uid, v_name);

  if p_kind <> 'none' and a.fault_guard_id <> v_uid then
    perform private.fault_push(a, a.fault_guard_id, 'Tiene una consecuencia por firmar',
      'Abra Mis faltas, en Inicio, para firmarla o decir que no está de acuerdo.', 'case_consequence', interval '24 hours');
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'case_consequence', a.fault_guard_id, 'caso' || coalesce(nullif(private.case_ref(a.case_no), ''), ' sin número todavía') || ' · ' || p_kind);
end $$;

create or replace function public.case_consequence_answer(p_alert_id uuid, p_action text, p_comment text DEFAULT NULL::text, p_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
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
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.fault_guard_id is distinct from v_uid then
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
  values (a.company_id, a.id, a.site_id, a.fault_guard_id, case when p_action = 'sign' then 'signed' else 'disagreed' end,
          v_uid, v_name, 'guard', c.kind, v_comment);
  if p_action = 'disagree' then
    perform private.fault_message(a.id, v_uid, 'fault_reply', 'No estoy de acuerdo con la consecuencia: ' || v_comment, 'guard', v_uid, v_name, p_id);
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        case when p_action = 'sign' then 'El guarda firmó una consecuencia' else 'El guarda no está de acuerdo con una consecuencia' end,
        coalesce(v_site || ' · ', '') || coalesce('Caso' || nullif(private.case_ref(a.case_no), ''), a.title) || ' · ' || coalesce(v_name, ''),
        'case_consequence_answer:' || c.id::text || ':' || p_action || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'case_consequence_answer push: %', sqlerrm;
  end;
end $$;

create or replace function public.fault_reply(p_alert_id uuid, p_body text, p_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_site text;
  u uuid;
begin
  if v_body is null or length(v_body) < 3 then
    raise exception 'escribe tu versión' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault' and e.guard_id = v_uid) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- La cola del teléfono puede repetir el envío: el mismo mensaje no cuenta dos veces.
  if exists (select 1 from public.alert_messages m where m.id = v_msg) then return; end if;
  if private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception 'ya dio su versión 3 veces en esta falta (es el máximo)' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  if not private.fault_message(a.id, v_uid, 'fault_reply', v_body, 'guard', v_uid, v_name, v_msg) then return; end if;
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

create or replace function private.consequence_void_on_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
declare
  c public.case_consequences%rowtype;
begin
  if old.case_state = 'closed' and old.case_outcome = 'fault'
     and (new.case_state <> 'closed' or new.case_outcome is distinct from 'fault' or new.fault_guard_id is distinct from old.fault_guard_id) then
    select * into c from public.case_consequences where alert_id = new.id and state <> 'void' for update;
    if found then
      update public.case_consequences set state = 'void' where id = c.id;
      insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_name,
                                                  actor_role, consequence_kind, note)
      values (c.company_id, c.alert_id, c.site_id, c.guard_id, 'voided', 'Sistema', 'system', c.kind,
              case when new.case_state <> 'closed' then 'El caso se reabrió' when new.case_outcome = 'fault' then 'La falta no era suya'
                   else 'El resultado dejó de ser falta del guarda' end);
    end if;
  end if;
  return new;
end $$;

create or replace function private.alert_case_auto_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
begin
  if new.case_state = 'closed' and new.closed_role = 'system'
     and (tg_op = 'INSERT' or old.case_state <> 'closed') then
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role,
                                          outcome, note)
    values (new.company_id, new.id, new.site_id, coalesce(new.fault_guard_id, new.guard_id), 'auto_closed', 'Sistema', 'system',
            'justified', new.case_note);
  end if;
  return null;
end $$;

create or replace function public.guard_faults()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by t ->> 'recorded_at' desc), '[]'::jsonb)
  from (
    -- Por persona, no por caso: si la falta de uno se anula y pasa a otro, cada uno ve la suya.
    select jsonb_build_object(
      'alert_id', al.id,
      'case_no', al.case_no,
      'title', al.title,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'alert_at', al.created_at,
      'status', case when al.case_state = 'closed' and al.case_outcome = 'fault' and me.mine then 'active'
                     when al.case_state = 'closed' then 'annulled' else 'review' end,
      'fault_type', coalesce(case when me.mine then al.fault_type end,
                    (select e.fault_type from public.alert_case_events e
                      where e.alert_id = al.id and e.outcome = 'fault' and e.guard_id = me.uid order by e.created_at desc limit 1)),
      'note', case when al.case_state = 'closed' then case when me.mine then al.case_note else lc.note end end,
      'recorded_at', (select min(e.created_at) from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault' and e.guard_id = me.uid),
      'recorded_by', (select e.actor_name from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault' and e.guard_id = me.uid order by e.created_at limit 1),
      'recorded_role', (select e.actor_role from public.alert_case_events e
                         where e.alert_id = al.id and e.outcome = 'fault' and e.guard_id = me.uid order by e.created_at limit 1),
      'changed_at', case when me.mine then al.changed_at else lc.created_at end,
      'changed_by', case when me.mine then al.changed_name else lc.actor_name end,
      'change_reason', case when me.mine then al.change_reason end,
      'consequence', (select jsonb_build_object(
                        'kind', c.kind, 'note', c.note, 'state', c.state,
                        'damage_description', c.damage_description, 'damage_amount', c.damage_amount,
                        'decided_name', c.decided_name, 'decided_role', c.decided_role, 'decided_at', c.decided_at,
                        'answered_at', c.answered_at, 'guard_comment', c.guard_comment)
                        from public.case_consequences c where c.alert_id = al.id and c.state <> 'void' and c.guard_id = me.uid),
      'replies', coalesce((select jsonb_agg(jsonb_build_object('body', m.body, 'at', m.created_at) order by m.created_at)
                             from public.alert_messages m where m.alert_id = al.id and m.kind = 'fault_reply' and m.author_id = me.uid), '[]'::jsonb)
    ) as t
    from (select distinct e.alert_id from public.alert_case_events e where e.guard_id = (select auth.uid()) and e.outcome = 'fault') f
    join public.alerts al on al.id = f.alert_id
    cross join lateral (select (select auth.uid()) as uid, al.fault_guard_id is not distinct from (select auth.uid()) as mine) me
    left join lateral (select e.note, e.created_at, e.actor_name from public.alert_case_events e
                        where e.alert_id = al.id and e.guard_id = me.uid and e.kind = 'changed' order by e.created_at desc, (e.outcome = 'justified') desc limit 1) lc on true
    order by al.created_at desc
    limit 200
  ) x
$$;

create or replace function public.case_files(p_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_to timestamp with time zone DEFAULT NULL::timestamp with time zone, p_limit integer DEFAULT 800)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by t ->> 'created_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', al.id, 'case_no', al.case_no, 'title', al.title, 'severity', al.severity, 'source', al.source,
      'created_at', al.created_at,
      'site_id', al.site_id, 'site_name', s.name,
      'guard_id', al.guard_id, 'guard_name', g.full_name,
      'fault_guard_id', al.fault_guard_id, 'fault_guard_name', fg.full_name,
      'case_state', al.case_state, 'case_outcome', al.case_outcome, 'fault_type', al.fault_type,
      'suggested_fault', al.suggested_fault, 'review_pending', al.review_pending,
      'case_note', al.case_note,
      'closed_at', al.closed_at, 'closed_name', al.closed_name, 'closed_role', al.closed_role,
      'escalated_at', al.escalated_at, 'escalated_auto', al.escalated_auto, 'escalated_name', al.escalated_name,
      'first_response_at', al.first_response_at, 'first_response_name', al.first_response_name,
      'first_response_role', al.first_response_role,
      -- Para decir por qué subió: lo decide una persona, o nadie la atendió (AlertReturn.needsPerson).
      'alert_return_card', case when al.case_state = 'escalated' then private.alert_return_data(al.id) end,
      'reopen_count', al.reopen_count, 'resolved_at', al.resolved_at,
      'cons_kind', c.kind, 'cons_state', c.state
    ) as t
    from public.alerts al
    left join public.sites s on s.id = al.site_id
    left join public.profiles g on g.id = al.guard_id
    left join public.profiles fg on fg.id = al.fault_guard_id
    left join public.case_consequences c on c.alert_id = al.id and c.state <> 'void'
                                        and (private.is_admin_of(al.company_id)
                                             or private.supervisor_sees_alert(al))
    where al.created_at >= coalesce(p_from, now() - interval '30 days')
      and al.created_at <= coalesce(p_to, now())
      and (private.is_admin_of(al.company_id)
           or private.supervisor_sees_alert(al)
           or private.monitor_company() = al.company_id)
    order by al.created_at desc
    limit least(coalesce(p_limit, 800), 2000)
  ) x
$$;

create or replace function public.guard_alert_threads()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 set search_path = ''
as $$
  select coalesce(jsonb_agg(t order by (t ->> 'unread')::boolean desc, t ->> 'last_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'title', al.title,
      'case_no', al.case_no,
      'created_at', al.created_at,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'resolved_at', case when al.case_state = 'closed' or al.review_pending is false then al.resolved_at end,
      'resolved_name', case when me.reads then al.resolved_name end,
      'resolved_note', case when me.reads then al.resolved_note end,
      'case_state', al.case_state,
      'case_outcome', case when al.case_state = 'closed' and me.reads then al.case_outcome end,
      'fault_type', case when al.case_state = 'closed' and me.reads then al.fault_type end,
      'last_at', mm.last_at, 'unread', mm.unread, 'messages', mm.messages
    ) as t
    from public.alerts al
    -- Si la falta es de otro, a él solo se le dice que el caso se cerró.
    cross join lateral (select coalesce(al.fault_guard_id, al.guard_id) = al.guard_id as reads) me
    -- Los mensajes que esta persona puede leer, sacados una sola vez: ni los del sistema ni los que hablan de la falta de otro.
    cross join lateral (
      select max(m.created_at) as last_at,
             coalesce(bool_or(m.author_role <> 'guard' and m.created_at > coalesce(al.guard_read_at, '-infinity'::timestamptz)), false) as unread,
             jsonb_agg(jsonb_build_object('role', m.author_role, 'name', m.author_name, 'kind', m.kind, 'body', m.body, 'at', m.created_at) order by m.created_at) as messages
        from public.alert_messages m
       where m.alert_id = al.id and m.author_role <> 'system' and coalesce(m.fault_guard_id, al.guard_id) = al.guard_id) mm
    where al.guard_id = (select auth.uid())
      and al.created_at > now() - interval '7 days'
      and (al.resolved_at is null or al.resolved_at > now() - interval '7 days')
      and mm.messages is not null
    order by al.created_at desc
    limit 20
  ) x
$$;


-- ───────────────────────── 6. Turnos ─────────────────────────


create or replace function private.shift_events_from_alert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 set search_path = ''
as $$
begin
  begin
    -- La ausencia de un turno se decidió: donde sea que haya nacido el caso. Por dejar el puesto no: no es una ausencia. Y si el turno ya es de
    -- otra persona, a ella no se le marca nada.
    if new.case_state = 'closed' and old.case_state is distinct from 'closed' and coalesce(new.closed_role, '') <> 'system'
       and new.fault_shift_id is not null and new.fault_guard_id is not null
       and (new.case_outcome = 'justified' or new.case_outcome = 'fault' and new.fault_type <> 'off_site')
       and exists (select 1 from public.shifts sh where sh.id = new.fault_shift_id and sh.guard_id = new.fault_guard_id) then
      perform private.shift_apply(new.fault_shift_id, 'absence_closed', null, coalesce(new.closed_at, now()), new.closed_by,
                                  new.case_note, new.case_outcome, new.id, null, null, new.closed_name, new.closed_role);
    end if;
  exception when others then
    raise warning 'shift_events_from_alert: %', sqlerrm;
  end;
  return null;
end $$;

create or replace function private.shift_facts(p_shift uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 set search_path = ''
as $$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', sh.starts_at, 'ends_at', sh.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', att.t, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'phone_at', arr.phone_at, 'server_at', arr.created_at,
    'clock_flag', clk.id is not null, 'clock_reviewed', rv.id is not null, 'clock_decision', rv.decision,
    'clock_note', clk.reason,
    'double_of', dbl.prev_shift, 'stayed', coalesce(dbl.stayed, false),
    'late_min', case when coalesce(dbl.stayed, false) then 0 when att.t is not null
                     then greatest(0, floor(extract(epoch from (att.t - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at,
    'covered_by', cov.covered_by, 'covered_by_name', cov.covered_by_name, 'covered_from', cov.cover_from,
    'cover_kind', cov.cover_kind, 'cover_note', cov.reason, 'cover_marked_by', cov.actor_name,
    'cover_event', cov.id, 'cover_at', cov.happened_at, 'cover_arrived_at', cva.happened_at,
    'cover_arrival_note', cva.reason, 'cover_no_gps', coalesce(cva.via in ('manual', 'qr'), false), 'cover_needs_arrival', coalesce(cov.needs_arrival, false))
    || case when giv.changed_at is null then '{}'::jsonb
            else jsonb_build_object('assigned_at', giv.changed_at, 'assigned_from', giv.from_guard, 'absence_of', giv.absence_guard, 'late_min', 0) end
  from public.shifts sh
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at))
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
  left join lateral private.shift_double(sh.id, att.t) dbl on att.t is not null
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = sh.id
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = sh.id
       and e.guard_id is not distinct from sh.guard_id  -- la que se le decidió a esta persona, no a quien lo tenía antes
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.event in ('covered', 'cover_ended') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = 'covered') cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  -- Le dieron el turno cuando ya había empezado: no se sabe a qué hora le dijeron que llegara.
  left join lateral private.shift_given(sh.id) giv on true
  where sh.id = p_shift
$$;

create or replace function private.shift_state_name(p_facts jsonb, p_cancelled boolean, p_starts timestamp with time zone, p_ends timestamp with time zone, p_grace integer, p_now timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 set search_path = ''
as $$
  select case
    when coalesce(p_cancelled, false) then 'cancelado'
    when p_facts ->> 'cover_event' is not null then
      case when (p_facts ->> 'cover_needs_arrival')::boolean and p_facts ->> 'cover_arrived_at' is null
           then 'cubierto_camino' else 'cubierto' end
    when p_facts ->> 'server_at' is not null then
      case when (p_facts ->> 'clock_flag')::boolean and not (p_facts ->> 'clock_reviewed')::boolean then 'reloj_revisar'
           when p_facts ->> 'assigned_at' is null and not coalesce((p_facts ->> 'stayed')::boolean, false)
                and (p_facts ->> 'arrived_at')::timestamptz > p_starts + make_interval(mins => p_grace) then
             case when p_facts ->> 'seen_at' is not null or p_facts ->> 'via' = 'manual' then 'tarde_visto' else 'tarde' end
           when p_facts ->> 'delivered_at' is not null or p_now > p_ends then 'terminado'
           else 'en_puesto' end
    when p_facts ->> 'closed_at' is not null then
      case p_facts ->> 'closed_outcome' when 'fault' then 'falta' else 'falta_justificada' end
    when p_now < p_starts then 'programado'
    when p_now <= p_starts + make_interval(mins => p_grace) then 'esperando'
    when p_now <= p_ends then 'sin_llegada'
    else 'ausente' end
$$;

drop function public.close_shift_absence(uuid, text, text);
-- Contesta en qué caso quedó y si la alerta del puesto sigue abierta. Una página de antes no mira la respuesta.
create function public.close_shift_absence(p_shift uuid, p_outcome text, p_note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  sh public.shifts%rowtype;
  a public.alerts%rowtype;
  v_fault text;
  v_fault_shift uuid;
  v_guard uuid;
  v_name text;
  v_post uuid;
  v_open boolean;
begin
  select * into sh from public.shifts where id = p_shift;
  if sh.id is null or not private.photo_manages_site(sh.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  perform private.cover_lock(sh.site_id);  -- el sitio antes que la alerta, como public.case_close
  v_guard := private.shift_guard_at(sh.id, sh.starts_at + make_interval(mins => sh.grace_minutes));
  v_post := private.shift_fault_post(sh.id);
  select full_name into v_name from public.profiles where id = v_guard;
  select * into a from private.fault_home_shift(sh.site_id, sh.id, v_guard, sh.starts_at);
  if a.id is not null then
    select * into a from public.alerts x where x.id = a.id for no key update;
    if a.case_state = 'closed' then
      -- Es error y no respuesta: la página de antes dice "Falta cerrada" a todo lo que no sea error.
      raise exception '%', 'No se cerró nada: esta ausencia ya se decidió en el caso' || private.case_ref(a.case_no) || ': '
        || case when a.case_outcome = 'fault' then 'falta de ' || v_name else 'justificada' end || '.' using errcode = '22023';
    end if;
    select q.fault, q.shift_id into v_fault, v_fault_shift from private.case_faults(a) q where q.fault is not null order by q.ord limit 1;
  end if;
  -- La emergencia del puesto no se cierra desde aquí: mientras siga, o si su caso es de otra persona, esta ausencia va en el suyo propio.
  if a.id is null or v_fault_shift is distinct from sh.id
     or a.resolved_at is null and a.attend_state is distinct from 'cumplido' and (a.source = 'relief' or a.severity = 'red' or private.case_post_empty(a)) then
    select w.* into a from private.alert_open(
      p_kind => 'ausencia_por_decidir', p_company_id => sh.company_id, p_site_id => sh.site_id, p_post_id => v_post, p_guard_id => v_guard,
      p_source => 'late_start', p_source_id => md5(sh.id::text || '|aparte')::uuid, p_severity => 'yellow', p_title => 'No llegó a su turno',
      p_detail => coalesce((select sp.name from public.site_posts sp where sp.id = v_post), (select st.name from public.sites st where st.id = sh.site_id)) || ': ' || v_name
                  || ' debía entrar a las ' || private.hora(sh.company_id, sh.starts_at) || ' y no llegó.') w;
    if a.id is null then select * into a from public.alerts x where x.source = 'late_start' and x.source_id = md5(sh.id::text || '|aparte')::uuid; end if;
    select q.fault, q.shift_id into v_fault, v_fault_shift from private.case_faults(a) q where q.fault is not null order by q.ord limit 1;
  end if;
  -- Aquí solo se decide una ausencia. Si llegó o inició tarde mientras miraban el cuadro, no se le registra otra falta en su lugar.
  if v_fault_shift is distinct from sh.id or v_fault is distinct from 'absent' then
    raise exception '%', coalesce((select 'No se cerró nada. ' || string_agg(q.why, ' ' order by q.ord) from private.case_faults(a) q),
                                  'No se cerró nada: todavía no vence la tolerancia de este turno.') using errcode = '22023';
  end if;
  perform public.case_close(a.id, p_outcome, case when p_outcome = 'fault' then v_fault end, p_note, v_guard, v_fault);
  v_open := exists (select 1 from public.alerts x where x.post_id = v_post and private.relief_case_open(x) and private.case_post_empty(x) and x.attend_state is distinct from 'cumplido');
  return jsonb_build_object('alert_id', a.id, 'case_no', (select x.case_no from public.alerts x where x.id = a.id), 'name', v_name, 'post_open', v_open,
    'message', 'Ausencia cerrada. Quedó en su caso.' || case when v_open then ' La alerta del puesto sigue abierta.' else '' end);
end $$;

create or replace function private.fault_label(p text) returns text
language sql immutable set search_path = '' as $$
  select case p when 'late' then 'Llegada tarde' when 'unauthorized_break' then 'Descanso no autorizado'
                when 'photo_missing' then 'Foto no tomada' when 'round_missed' then 'Ronda no hecha'
                when 'off_site' then 'Fuera del sitio' when 'absent' then 'Ausencia' when 'not_received' then 'No recibió el puesto'
                when 'other' then 'Otro' else coalesce(p, '') end
$$;

-- Quién puede llamar a cada una: solo la base a las internas; las de la app, quien ya podía.
do $$
declare r record;
begin
  for r in select p.oid::regprocedure as f, n.nspname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('shift_guard_at', 'shift_given', 'shift_fault_post', 'stay_since', 'stay_left', 'shift_key_is', 'case_gaps', 'case_shifts', 'case_faults',
              'reception_left', 'held_past', 'had_post', 'fault_home_shift', 'fault_home_post', 'fault_elsewhere', 'fault_message', 'case_faults_write', 'case_faults_tick',
              'fault_person_check', 'fault_push', 'case_place')
               or n.nspname = 'public' and p.proname in ('case_close', 'case_change', 'close_shift_absence', 'case_fault_person') loop
    execute 'revoke all on function ' || r.f || ' from public, anon, authenticated';
    if r.nspname = 'public' then execute 'grant execute on function ' || r.f || ' to authenticated, service_role'; end if;
  end loop;
  -- La lista de turnos corre con los permisos de quien la mira, y solo le muestra sus turnos.
  grant execute on function private.shift_given(uuid) to authenticated;
end $$;

-- La lista de turnos: las mismas columnas de siempre y tres al final.
create or replace view public.shift_log with (security_invoker = true) as
 SELECT s.id AS shift_id,
    s.company_id,
    s.site_id,
    s.guard_id,
    s.starts_at,
    s.ends_at,
    s.grace_minutes,
    s.cancelled,
    s.notes,
    (q.st ->> 'arrived_at'::text)::timestamp with time zone AS arrived_at,
        CASE
            WHEN (q.st ->> 'arrived_at'::text) IS NULL THEN NULL::integer
            WHEN COALESCE((q.st ->> 'stayed'::text)::boolean, false) THEN 0
            ELSE GREATEST(0::numeric, ceil(EXTRACT(epoch FROM ((q.st ->> 'arrived_at'::text)::timestamp with time zone) - s.starts_at) / 60::numeric))::integer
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
    -- Le dieron el turno a esta persona cuando ya había empezado: a qué hora, quién lo tenía y de quién sería la ausencia
    -- (private.shift_given). El nombre sale solo si quien mira puede ver a esa persona.
    (q.st ->> 'assigned_at'::text)::timestamp with time zone AS assigned_at,
    (SELECT p.full_name FROM profiles p WHERE p.id = (q.st ->> 'assigned_from'::text)::uuid) AS assigned_from,
    (SELECT p.full_name FROM profiles p WHERE p.id = (q.st ->> 'absence_of'::text)::uuid) AS absence_of
   FROM shifts s
     LEFT JOIN private.shift_snapshots n ON n.shift_id = s.id
     CROSS JOIN LATERAL ( SELECT COALESCE(n.facts, private.shift_facts(s.id)) AS st
         OFFSET 0) q
     LEFT JOIN LATERAL private.shift_log_counts(s.guard_id, s.site_id, s.starts_at, s.ends_at) c(checks, flags, alerts) ON true;


-- El nombre de quien tiene la falta, un dato más de la alerta para las listas. El caso abierto usa public.case_fault_person.
create or replace function public.alert_fault_name(a public.alerts)
returns text
language sql
stable security definer
set search_path = ''
as $$
  select p.full_name from public.profiles p where p.id = a.fault_guard_id and private.case_can_act(a)
$$;
revoke all on function public.alert_fault_name(public.alerts) from public, anon;
grant execute on function public.alert_fault_name(public.alerts) to authenticated, service_role;
