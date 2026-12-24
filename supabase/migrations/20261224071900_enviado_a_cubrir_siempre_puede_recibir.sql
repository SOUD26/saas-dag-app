-- Quien fue enviado a cubrir un puesto siempre puede ir y recibirlo (contrato de turnos R12 y R17; 24 dic 2026).
--
-- Causa 1. Un turno reconocía como suyo todo lo que su guarda hizo en ese sitio desde 2 h antes de empezar. Eso vale para
--    un turno CARGADO, que tiene hora desde antes: se puede llegar temprano. Una cobertura no tiene hora previa: nace cuando
--    mandan a alguien. Con la misma regla nacía con la llegada y la salida del turno anterior de esa persona, quedaba
--    "terminada" antes de empezar y private.shift_cover_refusal rechazaba el envío.
--    Ahora la pregunta tiene una dueña, private.shift_since(turno) con su corte private.shift_cut, y la usan las dos que reparten los hechos:
--    private.shift_for (al guardar) y private.shift_facts (al leer).
--    Los turnos cargados tenían la misma falla: quien estuvo en el sitio dentro de esas 2 h y se fue ya "había llegado", el turno
--    quedaba "terminado" antes de empezar y, si no volvía, no sonaba nada. Una estadía que terminó antes de la hora de entrada
--    no es la llegada de ese turno (private.shift_cut).
-- Causa 2. El permiso del enviado en el sitio (R12) dependía del interruptor "inicio estricto", que es de otra cosa (GPS y
--    teléfono al iniciar), y si fallaba el error se perdía. Ahora se da siempre y, si no se puede dar, no se manda a nadie.
--    Además vencía con la hora del PRIMER envío: ahora lo dice private.temp_assign_until, y uno vencido no se lleva al vigente.
-- Causa 3. Nadie contestaba "¿a este guarda le toca este puesto ahora?". El permiso es del SITIO y dura hasta 2 h después del
--    turno, y cada puerta deducía lo demás por su cuenta: quien ya no tenía que ir y quien fue mandado a otro puesto podían
--    recibir y sacar al que está. Ahora la contesta una sola dueña, private.post_right (con private.sending_end, que dice cuándo y
--    por qué dejó de valer un envío). Le preguntan recibir y cambiar de puesto (private.submit_handover_do) y la llegada
--    (private.cover_arrive_do); de su respuesta salen el permiso temporal (private.temp_assign_until) y el texto para el guarda
--    (private.post_right_text).
--    Queda abierto, para el PR del puesto asignado, que amplía esta misma función: el horario y a qué puesto le toca ir al
--    guarda fijo del sitio a quien nadie mandó. Para él, el resultado es el de antes de este cambio.
-- Capa: SQL. No cambia tablas, columnas ni permisos de lectura.

-- El corte de un turno: lo que su guarda hizo ANTES de esta hora es de otra estadía, aunque haya quedado anotado en él.
--   Turno cargado: justo después de su última salida del sitio antes de la hora de entrada. Si llegó, se fue y no volvió, no
--     ha llegado; si volvió, cuenta desde que volvió. Quien llegó antes y sigue ahí no tiene salida: null, no hay corte.
--     Cambiar de puesto dentro del sitio no es salir (no deja hecho 'delivered').
--   Cobertura: cuando mandaron a ESA persona. Si iba otro y lo cambiaron, desde el cambio.
-- (created_at es la hora en que empezó la petición que la mandó; happened_at, la de cuando le tocó pasar por el candado.)
create or replace function private.shift_cut(p_shift uuid) returns timestamptz
language sql stable set search_path = '' as $$
  select case when coalesce(sh.notes, '') like 'Cobertura:%'
              then coalesce((select min(least(e.happened_at, e.created_at)) from public.shift_events e
                              where e.shift_id = sh.id and e.event = 'covered' and e.covered_by = sh.guard_id), sh.starts_at)
              else (select max(e.happened_at) + interval '1 microsecond' from public.shift_events e
                     where e.guard_id = sh.guard_id and e.site_id = sh.site_id and e.event = 'delivered' and e.happened_at < sh.starts_at) end
    from public.shifts sh where sh.id = p_shift
$$;
revoke all on function private.shift_cut(uuid) from public, anon;
grant execute on function private.shift_cut(uuid) to authenticated;  -- como private.shift_facts, que la llama

-- ¿Desde cuándo puede ser de este turno algo que hace su guarda (llegar, salir)? Un turno cargado admite llegar hasta 2 h antes
-- (private.arrival_from), pero nunca antes de su corte. Una cobertura no tiene hora previa: desde su corte.
create or replace function private.shift_since(p_shift uuid) returns timestamptz
language sql stable set search_path = '' as $$
  select case when coalesce(sh.notes, '') like 'Cobertura:%' then private.shift_cut(sh.id)
              else greatest(private.arrival_from(sh.starts_at), private.shift_cut(sh.id)) end
    from public.shifts sh where sh.id = p_shift
$$;
revoke all on function private.shift_since(uuid) from public, anon;
grant execute on function private.shift_since(uuid) to authenticated;

create or replace function private.shift_facts(p_shift uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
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
  from public.shifts sh
  -- [t]: desde cuándo lo que hace su guarda puede ser de este turno. [cut]: lo de antes no cuenta ni aunque ya esté anotado en
  -- él (al llegar todavía no se sabía que se iba a ir). En una cobertura, además, si cambiaron a quien iba, lo del anterior no
  -- es de quien va ahora.
  cross join lateral (select private.shift_since(sh.id) as t, private.shift_cut(sh.id) as cut,
                             coalesce(sh.notes, '') like 'Cobertura:%' as cover offset 0) own
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = sh.id and (own.cut is null or e.happened_at >= own.cut) and (not own.cover or e.guard_id = sh.guard_id)
            or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between own.t and sh.ends_at))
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
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.event in ('covered', 'cover_ended') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = 'covered') cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = sh.id and (own.cut is null or e.happened_at >= own.cut) and (not own.cover or e.guard_id = sh.guard_id)
            or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between own.t and sh.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$function$;

create or replace function private.shift_for(p_guard uuid, p_site uuid, p_at timestamp with time zone, p_after interval DEFAULT '00:00:00'::interval)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select sh.id from public.shifts sh
   where sh.guard_id = p_guard and sh.site_id = p_site and not coalesce(sh.cancelled, false)
     and p_at between private.arrival_from(sh.starts_at) and sh.ends_at + p_after
     -- La línea de arriba solo descarta barato los turnos lejanos; quien decide es la dueña.
     and p_at >= private.shift_since(sh.id)
     -- [p_after] solo lo traen las salidas. Nadie sale de un turno cargado que no ha empezado: esa salida es de lo anterior.
     and (p_after = interval '0' or p_at >= sh.starts_at or coalesce(sh.notes, '') like 'Cobertura:%')
     and not (sh.starts_at > p_at and exists (
           select 1 from public.shifts x
            where x.guard_id = p_guard and x.site_id = p_site and not coalesce(x.cancelled, false)
              and p_at >= x.starts_at and p_at < x.ends_at
              and coalesce(private.shift_post(x.id) = private.shift_post(sh.id), true)))
   order by abs(extract(epoch from (p_at - sh.starts_at))) limit 1
$function$;

-- ¿Cuándo y por qué deja de valer este envío? Es la mitad de private.post_right que mira UN envío; fuera de ella solo la
-- llama el permiso temporal. Mira hechos, no los deduce. Siempre contesta: si no pasó nada antes, vale hasta que termine el turno.
--   'no_puede'  : él mismo tocó "No puedo llegar" (y no había marcado que llegó).
--   'cancelada' : cancelaron el turno que iba a cubrir. Cancelar no deja un hecho 'cover_ended': la hora está en
--                 private.shift_cancellations. Si el envío tiene su 'cover_ended', el turno se canceló por eso: manda ese. (El aviso
--                 "Su ida a cubrir … ya no cuenta" lo manda private.cover_alert_tick.)
--   'avisado'   : mandaron a otro en su lugar o el puesto quedó completo sin él ("Ya no vaya").
--   'cumplida'  : ya lo recibió y lo dejó: lo entregó, pasó a otro puesto, lo relevaron o le cerraron el turno.
--   'terminada' : terminó el turno que lo mandaron a cubrir.
-- [came] dice si ya había llegado: a quien ya estaba ahí, que le avisen o le cancelen no le quita el puesto. Haber llegado es
-- llegada marcada, inicio de turno en el sitio o entrada escaneada, después de que lo mandaron y antes de quitárselo.
create or replace function private.sending_end(p_event uuid) returns table (why text, at timestamptz)
language sql stable security definer rows 1 set search_path = '' as $$
  with e as (
    select e.*, sh.ends_at, coalesce(sh.cancelled, false) as cancelled, private.shift_post(sh.id) as post_id
      from public.shift_events e join public.shifts sh on sh.id = e.shift_id where e.id = p_event and e.event = 'covered'
  ), x as (  -- la marca de que dejó de ir, si la hay
    select x.happened_at, x.actor_id = e.covered_by as self
      from e join public.shift_events x on x.event = 'cover_ended' and x.ref_id = e.id order by x.happened_at limit 1
  ), off as (  -- lo primero que lo dejó sin ir
    select f.why, f.at from (
      select case when x.self then 'no_puede' else 'avisado' end as why, x.happened_at as at from x
      union all
      select 'avisado', min(n.happened_at) from e join public.shift_events n
          on n.event = 'covered' and n.shift_id = e.shift_id and n.happened_at > e.happened_at and n.covered_by is distinct from e.covered_by
       where not exists (select 1 from x where x.self)
      union all
      select 'cancelada', c.cancelled_at from e join private.shift_cancellations c on c.shift_id = e.shift_id
       where e.cancelled and not exists (select 1 from x)) f
     where f.at is not null order by f.at limit 1
  ), had as (  -- la última vez que recibió ese puesto por este envío
    select h.id, h.actor_id, h.site_id, h.created_at
      from e join public.post_handovers h on h.post_id = e.post_id and h.actor_id = e.covered_by and h.kind = 'reception'
                                          and coalesce(h.happened_at, h.created_at) >= e.happened_at
     order by h.created_at desc, h.id desc limit 1
  )
  select q.why, q.at from (
    select off.why, off.at from off, e
     where not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id and a.happened_at <= off.at)
       and (off.why = 'no_puede' or not (
            exists (select 1 from public.shift_verifications v
                     where v.guard_id = e.covered_by and v.site_id = e.site_id and v.kind = 'shift_start'
                       and (v.within_perimeter or v.location_state in ('pending', 'confirmed') or private.site_without_gps(e.site_id))
                       and coalesce(v.happened_at, v.created_at) between e.happened_at and off.at)
         or exists (select 1 from private.site_entry_scans s
                     where s.user_id = e.covered_by and s.site_id = e.site_id and not s.clock_bad and s.happened_at between e.happened_at and off.at)))
    union all
    select 'cumplida', least(
             (select min(coalesce(h.happened_at, h.created_at)) from public.post_handovers h
               where h.site_id = had.site_id and h.actor_id = had.actor_id and h.kind in ('reception', 'delivery')
                 and (h.created_at, h.id) > (had.created_at, had.id)),
             (select z.ended_at from public.post_holder_ends z where z.reception_id = had.id))
      from had, e where private.post_held_since(e.covered_by, e.post_id) is null
    union all
    select 'terminada', e.ends_at from e) q
   where q.at is not null order by q.at limit 1
$$;
revoke all on function private.sending_end(uuid) from public, anon, authenticated;

-- ¿A ESTE GUARDA LE TOCA ESTE PUESTO A ESTA HORA? Dueña única (diagnóstico del puesto asignado, 24 dic 2026). Por ahora solo la
-- parte de quien mandan a cubrir: ese puesto, ese envío y mientras valga.
--   ok = true  : 'lo_tiene' (ya lo recibió), 'su_turno' (tiene ahí su propio turno cargado: un envío caído no se lo quita)
--                o 'enviado' (su último envío a ese puesto sigue valiendo).
--   ok = false : ese envío dejó de valer (el motivo y la hora de private.sending_end), aunque el puesto esté vacío, hasta que lo
--                manden otra vez; o 'otro_puesto': vino de otro sitio y a ese puesto no lo mandaron.
--   ok = null  : 'nadie_lo_mando'. Es guarda del sitio (o no es de ese sitio) y nadie lo mandó: aquí no se decide todavía.
-- Vale lo mismo para el guarda del sitio que para el de otro sitio. [event_id] es el envío del que habla la respuesta.
-- Sin puesto (el sitio no tiene, o el turno no lo dice) vale cualquiera, como en private.post_on_way.
create or replace function private.post_right(p_guard uuid, p_site uuid, p_post uuid, p_at timestamptz)
returns table (ok boolean, why text, at timestamptz, event_id uuid)
language plpgsql stable security definer rows 1 set search_path = '' as $$
begin
  if private.post_held_since(p_guard, p_post) is not null then
    return query select true, 'lo_tiene', null::timestamptz, null::uuid;
    return;
  end if;
  if exists (select 1 from public.shifts s
              where s.guard_id = p_guard and s.site_id = p_site and not coalesce(s.cancelled, false)
                and coalesce(s.notes, '') not like 'Cobertura:%'
                and p_at between private.arrival_from(s.starts_at) and s.ends_at
                and coalesce(private.shift_post(s.id) = p_post, true)) then
    return query select true, 'su_turno', null::timestamptz, null::uuid;
    return;
  end if;
  return query
    select f.at > p_at, case when f.at > p_at then 'enviado' else f.why end, f.at, l.id
      from (select e.id from public.shift_events e join public.shifts sh on sh.id = e.shift_id
             where e.event = 'covered' and e.site_id = p_site and e.covered_by = p_guard and e.cover_kind = 'guard'
               and coalesce(private.shift_post(sh.id) = p_post, true) and sh.ends_at > p_at
             order by e.happened_at desc limit 1) l
     cross join lateral private.sending_end(l.id) f;
  if found then return; end if;
  if exists (select 1 from public.guard_sites g where g.guard_id = p_guard and g.site_id = p_site and g.active and g.temp) then
    return query select false, 'otro_puesto', null::timestamptz, null::uuid;
  else
    return query select null::boolean, 'nadie_lo_mando', null::timestamptz, null::uuid;
  end if;
end $$;
revoke all on function private.post_right(uuid, uuid, uuid, timestamptz) from public, anon, authenticated;

-- Lo que lee el guarda cuando private.post_right dice que no (null si no hay nada que decirle). Solo palabras: no decide nada.
create or replace function private.post_right_text(p_guard uuid, p_post uuid, p_at timestamptz) returns text
language sql stable security definer set search_path = '' as $$
  select 'No puede recibir ' || sp.name || ': ' || case
      when r.why = 'otro_puesto' then coalesce('en este sitio lo mandaron a cubrir solo ' || (
             select string_agg(distinct o.name, ' y ')
               from public.site_posts o cross join lateral private.post_right(p_guard, sp.site_id, o.id, p_at) q
              where o.site_id = sp.site_id and o.id <> sp.id and (q.why = 'enviado' or q.why = 'lo_tiene')), 'no lo mandaron a cubrir ese puesto')
           || '. Para tomar este puesto, su supervisor tiene que mandarlo ahí y entonces podrá recibirlo.'
      else 'a las ' || private.hora(sp.company_id, r.at) || case r.why
             when 'no_puede' then ' usted avisó que no podía llegar'
             when 'cancelada' then ' se canceló su ida a cubrir ese puesto'
             when 'cumplida' then ' usted dejó ese puesto y su cobertura terminó'
             else ' se le avisó que ya no fuera a cubrir ese puesto' end
           || '. Si lo necesitan ahí, su supervisor tiene que mandarlo otra vez y entonces podrá recibirlo.' end
    from public.site_posts sp cross join lateral private.post_right(p_guard, sp.site_id, sp.id, p_at) r
   where sp.id = p_post and r.ok is false
$$;
revoke all on function private.post_right_text(uuid, uuid, timestamptz) from public, anon, authenticated;

-- ¿Hasta cuándo dura el permiso de quien fue enviado? Hasta 2 h después de que termine el turno que cubre, como esté ahora:
-- si lo alargaron, el permiso se alarga con él. [valid_until] es lo que se dijo al mandarlo y queda como historial.
-- Si el envío dejó de valer antes de que llegara, hasta ese momento. A quien estuvo en el puesto se le dejan esas 2 h aunque ya lo
-- haya entregado: sin señal, sus rondas y novedades entran tarde. Que pueda recibir otra vez no sale de aquí (private.post_right).
create or replace function private.temp_assign_until(p_assignment uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select least(greatest(a.valid_until, sh.ends_at + interval '2 hours'),
               (select f.at from private.sending_end(a.cover_event_id) f where f.why in ('no_puede', 'avisado', 'cancelada')))
    from public.guard_temp_assignments a left join public.shifts sh on sh.id = a.shift_id
   where a.id = p_assignment
$$;
revoke all on function private.temp_assign_until(uuid) from public, anon, authenticated;

-- No se le pudo dar el permiso: lo que lee quien manda (qué pasó, cómo quedó y qué hacer). El error técnico va en el detalle.
create or replace function private.cover_permit_failed(p_site uuid, p_guard uuid, p_error text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'No se mandó a %: el sistema no le pudo dar permiso para recibir puestos en %. Nada cambió: todo sigue como estaba antes de tocar. Intente de nuevo; si vuelve a salir este mensaje, mande a otro guarda.',
    coalesce((select p.full_name from public.profiles p where p.id = p_guard), 'ese guarda'),
    coalesce((select st.name from public.sites st where st.id = p_site), 'ese sitio')
    using errcode = '22023', detail = p_error;
end $$;
revoke all on function private.cover_permit_failed(uuid, uuid, text) from public, anon, authenticated;

-- La fila del permiso se toma ANTES de escribir ningún turno (orden único de candados: sitio, asignaciones, turnos). El
-- disparador de abajo la escribe cuando el turno ya está tomado; si la pidiera ahí por primera vez, iría al revés que quien
-- guarda la lista de guardas del sitio. Si no hay fila, se crea apagada: sin envío no da permiso de nada.
create or replace function private.cover_permit_lock(p_site uuid, p_guard uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.guard_sites (guard_id, site_id, company_id, active)
  select p.id, s.id, s.company_id, false from public.profiles p join public.sites s on s.company_id = p.company_id
   where p.id = p_guard and s.id = p_site and p.active and p.role::text = 'guard'
  on conflict (guard_id, site_id) do nothing;
  perform 1 from public.guard_sites g where g.guard_id = p_guard and g.site_id = p_site for update;
exception when others then
  perform private.cover_permit_failed(p_site, p_guard, sqlstate || ' ' || sqlerrm);
end $$;
revoke all on function private.cover_permit_lock(uuid, uuid) from public, anon, authenticated;

-- barrera: quita líneas de private.cover_temp_assign: la condición de strict_start (dejaba al enviado sin poder recibir), el
-- "exception when others" que se tragaba el error y el buscar-y-luego-guardar, que ahora es una sola orden (on conflict).
-- Mandan a un guarda a cubrir: queda asignado al sitio solo por esa cobertura. Sin interruptor: sin este permiso el servidor
-- le rechaza iniciar turno y recibir. Si el permiso no se puede dar, el envío entero se deshace y a quien manda se le dice con
-- palabras (el error técnico va en el detalle), en vez de dejar "en camino" a alguien que no va a poder recibir.
create or replace function private.cover_temp_assign() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  sh public.shifts%rowtype;
  v_was boolean;
begin
  if new.event <> 'covered' or new.cover_kind is distinct from 'guard' or new.covered_by is null or new.shift_id is null then
    return null;
  end if;
  select * into sh from public.shifts where id = new.shift_id;
  if sh.id is null then return null; end if;
  select gs.active into v_was from public.guard_sites gs where gs.guard_id = new.covered_by and gs.site_id = sh.site_id;
  perform set_config('app.temp_assign', 'on', true);
  -- Una sola orden: si el administrador o el reloj tocan esa misma fila a la vez, espera y decide con lo que quedó.
  insert into public.guard_sites as g (guard_id, site_id, company_id, active, post_id, temp)
  values (new.covered_by, sh.site_id, new.company_id, true, sh.post_id, true)
  on conflict (guard_id, site_id) do update
     set active = true, temp = true, post_id = coalesce(excluded.post_id, g.post_id)
   where not g.active or g.temp;   -- ya está asignado de verdad: no se toca
  if not found then
    perform set_config('app.temp_assign', 'off', true);
    return null;
  end if;
  perform set_config('app.temp_assign', 'off', true);
  insert into public.guard_temp_assignments (company_id, site_id, guard_id, shift_id, cover_event_id, assigned_by, assigned_by_name,
                                             assigned_by_role, assigned_at, valid_until, was_active)
  values (new.company_id, sh.site_id, new.covered_by, sh.id, new.id, new.actor_id,
          coalesce((select p.full_name from public.profiles p where p.id = new.actor_id), new.actor_name), new.actor_role,
          now(), sh.ends_at + interval '2 hours', coalesce(v_was, false))
  on conflict do nothing;
  return null;
exception when others then
  perform private.cover_permit_failed(new.site_id, new.covered_by, sqlstate || ' ' || sqlerrm);
  return null;
end $$;

-- Cierra los permisos vencidos. No se le quita el sitio a quien tiene un puesto ahí ni a quien tiene otro envío vigente.
create or replace function private.temp_assign_tick() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  t record;
  v_n int := 0;
begin
  for t in select * from public.guard_temp_assignments a
            where a.ended_at is null and private.temp_assign_until(a.id) <= now()
            order by a.guard_id, a.site_id, a.id
  loop
    -- Primero la fila y después mirar si hay otro envío: si lo están mandando otra vez justo ahora, esa fila está tomada y se
    -- deja para el minuto siguiente (el reloj no espera por nadie).
    perform 1 from public.guard_sites g where g.guard_id = t.guard_id and g.site_id = t.site_id for update skip locked;
    if not found and exists (select 1 from public.guard_sites g where g.guard_id = t.guard_id and g.site_id = t.site_id) then
      continue;
    end if;
    if exists (select 1 from public.site_posts sp, lateral private.post_occupants(sp.id) o
                where sp.site_id = t.site_id and o.guard_id = t.guard_id) then
      continue;  -- sigue en el puesto: no se le quita la asignación a media guardia
    end if;
    if not exists (select 1 from public.guard_temp_assignments o
                    where o.guard_id = t.guard_id and o.site_id = t.site_id and o.id <> t.id and o.ended_at is null
                      and private.temp_assign_until(o.id) > now()) then
      perform set_config('app.temp_assign', 'on', true);
      update public.guard_sites set active = false
       where guard_id = t.guard_id and site_id = t.site_id and temp;
      perform set_config('app.temp_assign', 'off', true);
    end if;
    update public.guard_temp_assignments set ended_at = now() where id = t.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- barrera: quita líneas de private.shift_rules_tick: ninguna regla; temp_assign_tick sigue corriendo, pero de último (orden de candados).
create or replace function private.shift_rules_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_loc int; v_tmp int; v_end jsonb; v_short int; v_rel int; v_noshift int;
begin
  v_loc := private.shift_location_tick();
  v_end := private.shift_end_tick();
  v_short := private.post_short_tick();
  v_rel := private.post_release_tick();
  v_noshift := private.post_no_shift_tick();
  -- De último: cierra permisos (filas de guard_sites) y no pide ningún otro candado después. Si fuera antes, quien está
  -- mandando a alguien esperaría esa fila mientras este reloj espera el puesto que él tiene tomado.
  v_tmp := private.temp_assign_tick();
  return jsonb_build_object('ubicacion', v_loc, 'temporales', v_tmp, 'fin_de_turno', v_end,
                            'falta_guarda', v_short, 'liberados', v_rel, 'sin_turno', v_noshift);
end $function$;

-- Las dos puertas que mandan a alguien: igual que antes, más la fila del permiso tomada en su lugar del orden de candados.
CREATE OR REPLACE FUNCTION private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_replace boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_actor text;
  v_role text := private.alert_actor_role();
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_who_name text;
  v_kind text;
  v_from timestamptz;
  v_note text := left(btrim(coalesce(p_note, '')), 300);
  v_gname text;
  v_text text;
  v_ev uuid;
  v_mins int;
  v_prev uuid;
  v_no text;
  v_sender text;
  v_at timestamptz;
  o record;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Todo lo que cambia quién va a un puesto de este sitio pasa de uno en uno (mandar, cambiar, "No puedo llegar", la
  -- tarjeta de relevo): si dos tocan casi a la vez, el segundo espera a que el primero termine y decide con lo que ve.
  -- La hora de la cobertura se toma DESPUÉS de esperar: now() es la hora en que empezó la petición y, si mientras esperaba
  -- entró un "No puedo llegar" o un cambio, la cobertura quedaría anotada antes que ellos y nacería anulada.
  perform private.cover_lock(v_site.id);
  if p_covered_by is not null then perform private.cover_permit_lock(v_site.id, p_covered_by); end if;  -- (PR 224) antes de escribir turnos
  v_at := clock_timestamp();
  if v_sender = 'monitor' and (p_covered_by is null or p_covered_by = v_uid) then
    raise exception 'Monitoreo no cubre en persona: elija a un guarda.' using errcode = '22023';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  -- ¿Se puede cubrir este turno? Lo dice su dueña, igual para una cobertura nueva que para quien cambia su hora.
  v_no := private.shift_cover_refusal(p_shift);
  if v_no is not null then
    raise exception '%', v_no using errcode = '22023';
  end if;
  v_from := coalesce(p_from, v_at);
  if v_from < sh.starts_at or v_from > sh.ends_at then
    raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
  end if;
  if v_from > now() + interval '15 minutes' then
    raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  if p_covered_by is null and not exists (select 1 from public.profiles x where x.id = v_uid and x.company_id is not null) then
    raise exception 'El súper administrador no cubre turnos en persona: elija a un guarda.' using errcode = '22023';
  end if;
  select full_name into v_who_name from public.profiles where id = v_who and active;
  if v_who_name is null then
    raise exception 'Esa persona no está activa.' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id and not p_self_ok then
      raise exception 'Ese es el guarda del turno. Elija a quien lo cubre.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.profiles p
                    where p.id = p_covered_by and p.active and p.role::text = 'guard' and p.company_id = v_site.company_id) then
      raise exception 'Solo un guarda de la empresa puede cubrir.' using errcode = '22023';
    end if;
    v_kind := 'guard';
  end if;

  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_mins)) then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if v_prev is not null then
    perform private.cover_link(v_prev, p_shift, p_eta, v_note, true);
    return;
  end if;

  -- ¿Ya va alguien en camino a ese puesto? Sin [p_replace] no se le pasa por encima; el código CV001 le dice a la
  -- pantalla que pregunte "¿Quiere reemplazarlo?" (hint = 'replace') o que solo informe quién va (hint = 'no').
  if exists (select 1 from private.post_on_way(v_site.id, private.shift_post(p_shift)) w where w.user_id = v_who) then
    raise exception '% ya va en camino a ese puesto.', coalesce(v_who_name, 'Esa persona') using errcode = '22023';
  end if;
  -- A quién le quita el lugar: a quien ya va por este mismo turno (un turno, una cobertura) o, con el cupo del puesto
  -- lleno, a quien diga la dueña. Mientras quede cupo (R6) y este turno esté libre, a nadie: van los dos.
  select * into o from private.cover_to_replace(v_site.id, private.shift_post(p_shift), p_shift);
  if o.event_id is not null then
    if not o.late and not private.cover_can_replace(v_site.id, o.sent_by, o.sent_role) then
      raise exception '% ya va en camino a cubrir este puesto%. Solo el supervisor del sitio o la administración pueden cambiarlo.',
        coalesce(o.name, 'Alguien'), coalesce(' (lo mandó ' || o.sent_name || ')', '')
        using errcode = 'CV001', hint = 'no';
    end if;
    if not o.late and not coalesce(p_replace, false) then
      raise exception '% ya va en camino a cubrir este puesto.', coalesce(o.name, 'Alguien')
        using errcode = 'CV001', hint = 'replace';
    end if;
    -- Reemplazo confirmado (o quien iba ya no llegó a su hora). Se hace SIEMPRE en el turno que cubría quien iba: ahí la
    -- cobertura nueva deja sin efecto a la anterior y quien llegó sin señal ANTES del cambio conserva el puesto
    -- (private.cover_was_first, R18).
    if o.shift_id <> p_shift then
      perform private.shift_cover_do(o.shift_id, p_covered_by, null, p_note, true, p_eta, true);
      return;
    end if;
    -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: pasa a quien va ahora.
    begin
      update public.shifts set guard_id = v_who
       where id = p_shift and coalesce(notes, '') like 'Cobertura:%' and guard_id is distinct from v_who;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
    end;
    v_text := coalesce(o.name, 'Quien iba') || ' ya no va a cubrir ' || v_site.name || ': ' || coalesce(v_actor, 'la administración')
              || ' mandó a ' || v_who_name || '. Motivo: ' || v_note;
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), v_site.company_id, v_site.id, private.shift_post(p_shift), v_uid, v_actor,
            private.alert_role_label(v_role), 'relevo', left(v_text, 2000), now());
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_site.company_id, v_uid, 'shift_cover_stood_down', o.user_id, v_site.name || ' · ' || v_text);
    -- Si había dicho "Voy a cubrir yo" en la tarjeta de relevo, ese tramo ya no es suyo.
    update public.shift_coverages set ended_at = greatest(now(), started_at)
     where site_id = v_site.id and covering_id = o.user_id and kind = 'supervisor' and ended_at is null
       and post_id is not distinct from private.shift_post(p_shift);
    perform private.push_enqueue(o.user_id, v_site.company_id, 'alert',
      '✋ Ya no vaya a ' || v_site.name,
      'Va ' || v_who_name || ' en su lugar. Lo cambió ' || coalesce(v_actor, 'la administración') || '.',
      'cover_off:' || o.event_id::text, jsonb_build_object('site_id', v_site.id, 'shift_id', o.shift_id), interval '12 hours');
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', v_at, v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, false);

  -- Una cobertura nueva reemplaza a la anterior: su alerta "no ha llegado" ya no aplica.
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
           resolved_note = 'Se asignó a otra persona para cubrir: ' || coalesce(v_who_name, '?')
     where a.shift_id = p_shift and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved',
            'Caso resuelto · Se asignó a otra persona para cubrir: ' || coalesce(v_who_name, '?'));
  end loop;

  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || private.hora(v_site.company_id, v_from);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  perform private.cover_notify(v_ev, v_site.company_id, 'mark',
    '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
    coalesce(v_who_name, 'La persona') || ' va en camino a ' || v_site.name ||
      case when sh.guard_id = v_who then '' else ' (turno de ' || coalesce(v_gname, '?') || ')' end ||
      case when p_eta is not null
           then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '. Su llegada se marca sola al entrar al sitio.'
           else '. Tiene ' || v_mins || ' min para llegar; su llegada se marca sola al entrar al sitio.' end,
    v_site.id, p_shift, v_uid,
    case when v_who is distinct from v_uid then v_who end);

  -- Cuando manda monitoreo o la administración, el supervisor del sitio se entera con una notificación normal, sin
  -- alarma: quién lo mandó, a quién, a qué puesto y a qué hora llega (Isaac, 23 dic 2026). Antes solo lo veía si abría
  -- la alerta. Los supervisores del sitio salen de private.alert_recipients (cada supervisor, sus sitios).
  if v_role is distinct from 'supervisor' then
    perform private.push_enqueue(u.id, v_site.company_id, 'alert',
      '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
      coalesce(v_actor, 'La administración') || ' (' || private.alert_role_label(v_role) || ') '
        || case when v_who = v_uid then 'va a cubrir ' else 'mandó a ' || coalesce(v_who_name, 'alguien') || ' a cubrir ' end
        || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || case when p_eta is not null then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '.'
                else '. Tiene ' || v_mins || ' min para llegar.' end,
      'cover_sent:' || v_ev::text || ':' || u.id::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours')
    from (select p.id from private.alert_recipients(v_site.company_id, v_site.id) q(id)
            join public.profiles p on p.id = q.id and p.role::text = 'supervisor'
           where p.id is distinct from v_uid and p.id is distinct from v_who) u;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamp with time zone, p_note text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_post uuid DEFAULT NULL::uuid, p_replace boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_site public.sites%rowtype;
  v_until timestamptz := coalesce(p_until, now() + interval '8 hours');
  v_id uuid;
  v_post uuid := p_post;
begin
  select * into v_site from public.sites where id = p_site and active;
  if v_site.id is null or private.cover_sender(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_until <= now() + interval '15 minutes' or v_until > now() + interval '24 hours' then
    raise exception 'La hora hasta la que cubre debe ser entre 15 minutos y 24 horas desde ahora.' using errcode = '22023';
  end if;
  -- Una web o un APK anterior no dice el puesto: vale el único del sitio, o el único que está pidiendo guarda.
  if v_post is null then
    select (array_agg(sp.id))[1] into v_post from public.site_posts sp where sp.site_id = p_site and sp.active having count(*) = 1;
  end if;
  if v_post is null then
    select (array_agg(distinct a.post_id))[1] into v_post from public.alerts a
     where a.site_id = p_site and a.source in ('relief', 'late_start') and private.relief_case_open(a)
       and a.cover_state is distinct from 'cubierto' and private.case_needs_guard(a)
    having count(distinct a.post_id) = 1;
  end if;
  -- Si mandar a esta persona le quita el lugar a quien ya iba, la cobertura va en el turno de quien iba (no se abre otro):
  -- private.shift_cover_do pide ahí la confirmación y hace el cambio.
  perform private.cover_lock(p_site);
  if p_covered_by is not null then perform private.cover_permit_lock(p_site, p_covered_by); end if;  -- (PR 224) antes de escribir turnos
  select o.shift_id into v_id from private.cover_to_replace(p_site, v_post) o where o.user_id is distinct from v_who;
  if v_id is not null then
    perform private.shift_cover_do(v_id, p_covered_by, null, p_note, true, p_eta, p_replace);
    -- La hora "hasta" que se pidió vale también en un cambio: el turno de cobertura de quien iba se alarga hasta ahí.
    -- (Si quien iba cubría el turno de un guarda, la cobertura es de ese turno y termina con él: la lista lo dice antes
    -- de guardar, [covers_until], y si se acaba sin que nadie llegue la alerta vuelve a rojo, private.cover_alert_sync.)
    begin
      update public.shifts t set ends_at = v_until
       where t.id = v_id and coalesce(t.notes, '') like 'Cobertura:%' and t.ends_at < v_until;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno antes de esa hora. Elija una hora más temprana u otra persona.' using errcode = '22023';
    end;
    return v_id;
  end if;
  begin
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, created_by)
    values (v_site.company_id, p_site, v_post, v_who, now(), v_until, 10,
            'Cobertura: el sitio estaba sin guarda y sin turno cargado.', v_uid)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
  end;
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true, p_eta, p_replace);
  return v_id;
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
  v_result text;
  v_no text;
begin
  if p_kind is null or p_kind not in ('delivery', 'reception', 'inventory') then
    raise exception 'tipo de acta inválido' using errcode = '22023';
  end if;
  -- Un acta a la vez por puesto.
  select * into v_post from public.site_posts where id = p_post_id and active for update;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    -- (PR 224) ¿Este puesto le toca? Se pregunta con el puesto tomado (for update, arriba): si en ese instante lo recibe otro, uno
    -- de los dos espera y decide con lo que hizo el otro. Va antes que "no asignado": a quien le cancelaron la ida ya se le
    -- cerró el permiso, y tiene que leer por qué.
    if p_kind = 'reception' and v_role = 'guard' and v_site.active then
      v_no := private.post_right_text(v_uid, p_post_id, coalesce(p_at, clock_timestamp()));
      if v_no is not null then
        raise exception '%', v_no using errcode = '22023';
      end if;
    end if;
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception 'guarda no asignado a este sitio' using errcode = '42501';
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
    if exists (select 1 from private.post_occupants(p_post_id) oc where oc.guard_id = v_uid) then
      null;
    elsif (select count(*) from private.post_occupants(p_post_id) oc where oc.guard_id <> v_uid)
          >= v_post.guards_on_duty then
      v_no_delivery := true;
      select oc.guard_id into v_related from private.post_occupants(p_post_id) oc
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
  select * into v_prev from public.post_handovers
   where post_id = p_post_id order by created_at desc, id desc limit 1;
  if found and p_kind = 'reception' and v_post.guards_on_duty = 1 then
    if v_prev.kind = 'reception' and v_prev.actor_id = v_uid then
      null;                               -- vuelve a recibir el mismo guarda: solo cuenta lo que empeoró
    elsif v_prev.kind = 'reception' then
      v_no_delivery := true;              -- el turno anterior recibió y nunca entregó
      v_related := v_prev.actor_id;
    else
      v_compare := v_prev.id;             -- entrega (o inventario) más reciente
      v_related := v_prev.actor_id;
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
    v_title := case
      when v_license is false then 'Arma sin licencia vigente'
      when v_mismatch then 'El relevo no cuadra'
      when v_no_delivery then 'Relevo sin entrega'
      when p_kind = 'delivery' then 'Entrega con novedades'
      when p_kind = 'inventory' then 'Inventario con novedades'
      else 'Recepción con novedades' end;
    insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                               severity, title, detail)
    values (v_site.company_id, v_site.id, p_post_id, case when v_role = 'guard' then v_uid end, v_related,
            'handover', v_id, v_sev, v_title || ' · ' || v_post.name, array_to_string(v_lines, E'\n'));
  end if;

  perform set_config('app.in_handover', 'off', true);
  return query select v_id, v_result, v_sev, nullif(array_to_string(v_lines, E'\n'), '');
end $function$;

-- La lista de guardas del sitio: la fila puede nacer mientras se guarda (private.cover_permit_lock la crea al mandar a cubrir).
-- Buscar primero y guardar después chocaba con ella ("duplicate key"); ahora es una sola orden.
-- barrera: quita líneas de private.guard_site_put: ninguna regla; el "update y, si no hay, insert" pasa a una sola orden (on conflict)
CREATE OR REPLACE FUNCTION private.guard_site_put(p_company uuid, p_guard uuid, p_site uuid, p_post uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not exists (select 1 from public.sites where id = p_site and company_id = p_company) then
    raise exception 'Hay un sitio que no es de esta empresa.' using errcode = '22023';
  end if;
  if p_post is not null and not exists (
       select 1 from public.site_posts where id = p_post and site_id = p_site and active) then
    raise exception 'El puesto elegido no es de ese sitio.' using errcode = '22023';
  end if;
  insert into public.guard_sites as g (guard_id, site_id, company_id, active, post_id)
  values (p_guard, p_site, p_company, true, p_post)
  on conflict (guard_id, site_id) do update set active = true, post_id = excluded.post_id;
end $function$;

-- Marcar la llegada de quien cubre: la de siempre (20261223235500). Al guarda enviado, además, tiene que tocarle el puesto a esa
-- hora según su dueña: la llegada no decide con una regla propia.
CREATE OR REPLACE FUNCTION private.cover_arrive_do(p_user uuid, p_shift uuid, p_event uuid, p_dist real, p_auto boolean, p_by_phone boolean, p_at timestamp with time zone DEFAULT now(), p_entry text DEFAULT NULL::text, p_holds_post boolean DEFAULT false)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_role text;
  v_id uuid;
  v_hm text;
  u uuid;
  -- Cómo se marcó, cuando no hay una ubicación que lo pruebe.
  v_how text := case p_entry when 'qr' then 'con el QR de la entrada' when 'no_qr' then 'sin leer el QR de la entrada' when 'post' then 'al recibir el puesto' else 'con el botón, sin GPS' end;
  r record;
begin
  -- (PR 213) El candado del sitio, antes que nada, y ya con él volver a mirar que esa cobertura siga en pie: mientras
  -- esperaba, a esta persona la pudieron cambiar por otra o pudo avisar "No puedo llegar". Sin esto quedaba contada en
  -- el puesto junto a la nueva en camino, y el caso se cerraba solo.
  -- (PR 221) Quien recibe el puesto ya tiene tomada la fila de ese puesto: ese es su lugar en el mismo orden (todo el que
  -- toma el candado del sitio pide después esa fila), así que no vuelve a pedir el candado; pedirlo ahí se interbloquea.
  if not p_holds_post then perform private.cover_lock((select s.site_id from public.shifts s where s.id = p_shift)); end if;
  if not private.cover_open(p_event) then
    return false;
  end if;
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  -- El teléfono reporta sin sesión: el rol sale de la persona (las mismas palabras de private.alert_actor_role).
  select x.full_name, case x.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end
    into v_name, v_role from public.profiles x where x.id = p_user;
  if v_role = 'guard' and not exists (select 1 from private.post_right(p_user, sh.site_id, private.shift_post(p_shift), p_at) q where q.ok) then
    return false;
  end if;
  if v_role <> 'guard' then
    -- Una persona, un puesto: si seguía cubriendo otro, ese queda sin ella desde ahora.
    perform private.cover_leave(p_user, c.post_id, 'Pasó a cubrir otro puesto.')
      from (select distinct k.post_id from private.my_covers(p_user) k where k.post_id is distinct from private.shift_post(p_shift)) c;
    -- Empieza otra cobertura: lo que se sabía de la anterior (y si la reportaba el teléfono) ya no vale.
    delete from private.cover_presence where user_id = p_user;
    perform private.cover_presence_set(p_user, sh.site_id, now(), true, p_dist, p_by_phone);
  end if;

  v_id := private.shift_apply(p_shift, 'cover_arrived', case when p_dist is not null then 'app' when p_entry = 'qr' then 'qr' else 'manual' end, p_at, p_user,
    case when p_dist is null then 'Llegó al sitio (' || v_how || ').' else 'Llegó al sitio, a ' || round(p_dist) || ' m del punto' || case when p_auto then ' (lo marcó su teléfono al entrar)' else '' end || '.' end, null, p_event, null, null, v_name, v_role, null, p_event);
  if v_id is null then
    return false;
  end if;
  v_hm := private.hora(v_site.company_id, p_at);

  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
           resolved_note = coalesce(v_name, 'Quien cubría') || ' llegó al sitio a las ' || v_hm
     where a.shift_id = p_shift and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved',
            'Caso resuelto · ' || coalesce(v_name, 'Quien cubría') || ' llegó al sitio a las ' || v_hm);
  end loop;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, p_user, 'shift_cover_arrived', p_user,
          v_site.name || ' · llegó a cubrir a las ' || v_hm || coalesce(' a ' || round(p_dist) || ' m', ' (' || v_how || ')'));
  -- "Ya está en…" le llega a monitoreo y a quien lo mandó, que son quienes esperan la noticia. A la administración ya no
  -- (Isaac, 24 dic 2026: "de tantos avisos terminará silenciando el teléfono"); lo ve en su panel y en el caso.
  for u in
    select p.id from public.profiles p
     where p.company_id = v_site.company_id and p.active and p.id is distinct from p_user
       and (p.role::text = 'monitoreo' or p.id = (select e.actor_id from public.shift_events e where e.id = p_event))
  loop
    perform private.push_enqueue(u, v_site.company_id, 'alert',
      left('✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name, 120),
      'Llegó al sitio a las ' || v_hm || coalesce(' (a ' || round(p_dist) || ' m del punto)', ' (' || v_how || ')') || '. El puesto está cubierto.',
      'cover_arrive:' || v_id::text || ':' || u::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
  end loop;
  return true;
end $function$;

-- La foto guardada (la lista de turnos la lee) se calcula otra vez con la regla nueva, solo donde puede cambiar: las coberturas y
-- los turnos cargados con una salida poco antes de su hora. Ningún hecho se borra ni se cambia.
select count(*) from (select private.shift_snapshot_refresh(sh.id) from public.shifts sh
  where sh.notes like 'Cobertura:%' or private.shift_cut(sh.id) >= private.arrival_from(sh.starts_at) order by sh.id) x;

-- barrera: quita líneas de public.report_rejected_op: el motivo se limpia arriba (v_why) para que no salga con doble punto; y quien ya no tiene el permiso temporal también puede avisar que intentó recibir
CREATE OR REPLACE FUNCTION public.report_rejected_op(p_id uuid, p_site_id uuid, p_kind text, p_label text, p_error text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_retrying boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_retry boolean := coalesce(p_retrying, false);
  v_site public.sites%rowtype;
  v_alert uuid;
  v_title text;
  v_detail text;
  v_why text := coalesce(nullif(regexp_replace(btrim(coalesce(p_error, '')), '[.[:space:]]+$', ''), ''), 'sin motivo');
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a
   where a.source = 'other' and (a.source_id = p_id or v_retry and a.source_id = private.op_retry_key(p_id));
  if v_alert is not null then
    return v_alert;
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.active and gs.guard_id = v_uid and (p_site_id is null or s.id = p_site_id)
     -- (PR 224) o lo mandaron ahí y su permiso ya se cerró: que lo haya intentado también tiene que quedar anotado.
     and (gs.active or exists (select 1 from public.guard_temp_assignments a
                                where a.guard_id = v_uid and a.site_id = s.id and a.valid_until > now() - interval '24 hours'))
   order by (s.id = p_site_id) desc nulls last, gs.active desc
   limit 1;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  v_title := left(case when v_retry then 'Todavía no se guarda: ' when coalesce(p_error, '') like '%teléfono no registrado%' then 'Teléfono no registrado: '
                       else 'No se guardó: ' end
                  || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro'))
                  || ' de ' || coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'un guarda'), 120);
  v_detail := left(case when v_retry then 'El sistema falla al guardarlo desde hace más de 10 minutos. El teléfono lo sigue intentando; si entra, este aviso se cierra solo'
                        else 'El teléfono del guarda lo envió pero no quedó guardado. Motivo: ' || v_why end
                   || coalesce('. Hora del teléfono: ' || private.hora(v_site.company_id, p_happened_at), '')
                   || '. Llame al guarda para confirmar qué pasó.', 500);
  -- (PR 224) Insiste en recibir un puesto que no le toca (private.post_right). El motivo dice el puesto y la hora del aviso:
  -- mientras sea el mismo, es el mismo hecho. Un solo aviso; los demás intentos se anotan en él, sin sonar otra vez.
  if not v_retry and v_why like 'No puede recibir %' then
    perform pg_advisory_xact_lock(hashtextextended('rejected-op:' || v_uid::text, 0));
    select a.id into v_alert from public.alerts a
     where a.guard_id = v_uid and a.site_id = v_site.id and a.source = 'other' and a.title like 'No se guardó: %'
       and position('Motivo: ' || v_why || '.' in a.detail) > 0 and a.created_at > now() - interval '24 hours'
     order by a.created_at desc limit 1;
    if v_alert is not null then
      insert into public.alert_messages (id, company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (md5(p_id::text || '|again')::uuid, v_site.company_id, v_alert, v_site.id, 'Sistema', 'system', 'timeline',
              coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'El guarda') || ' volvió a tocar "Recibir" a las '
              || private.hora(v_site.company_id, coalesce(p_happened_at, now())) || ' y tampoco se aceptó, por el mismo motivo.')
      on conflict (id) do nothing;
      return v_alert;
    end if;
  end if;
  if not v_retry then
    -- Se había avisado que se seguía intentando y nadie lo ha cerrado: el mismo aviso pasa a ser el rechazo.
    update public.alerts a set source_id = p_id, title = v_title, detail = v_detail
     where a.source = 'other' and a.source_id = private.op_retry_key(p_id) and a.guard_id = v_uid and private.relief_case_open(a)
    returning a.id into v_alert;
    if v_alert is not null then
      return v_alert;
    end if;
  end if;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, v_site.id, v_uid, 'other', case when v_retry then private.op_retry_key(p_id) else p_id end, 'orange', v_title, v_detail)
  on conflict (source, source_id) do nothing
  returning id into v_alert;
  return v_alert;
end $function$;
