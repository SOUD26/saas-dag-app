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
-- Causa 3. A quien se le dijo "Ya no vaya" le quedaba ese permiso y podía recibir y sacar al que está. Ahora lo dice
--    private.cover_called_off y lo aplica la única puerta para recibir un puesto (private.submit_handover_do).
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

-- ¿Hasta cuándo dura el permiso de quien fue enviado? Hasta 2 h después de que termine el turno que cubre, como esté ahora:
-- si lo alargaron, el permiso se alarga con él. [valid_until] es lo que se dijo al mandarlo y queda como historial.
create or replace function private.temp_assign_until(p_assignment uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select greatest(a.valid_until, sh.ends_at + interval '2 hours')
    from public.guard_temp_assignments a left join public.shifts sh on sh.id = a.shift_id
   where a.id = p_assignment
$$;
revoke all on function private.temp_assign_until(uuid) from public, anon, authenticated;

-- barrera: quita líneas de private.cover_temp_assign: la condición de strict_start (dejaba al enviado sin poder recibir), el
-- "exception when others" que se tragaba el error y el buscar-y-luego-guardar, que ahora es una sola orden (on conflict).
-- Mandan a un guarda a cubrir: queda asignado al sitio solo por esa cobertura. Sin interruptor: sin este permiso el servidor
-- le rechaza iniciar turno y recibir. Sin atrapar errores: si el permiso no se puede dar, el envío entero se deshace y a
-- quien manda se le dice, en vez de dejar "en camino" a alguien que no va a poder recibir.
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
end $$;

-- Cierra los permisos vencidos. No se le quita el sitio a quien tiene un puesto ahí ni a quien tiene otro envío vigente.
create or replace function private.temp_assign_tick() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  t record;
  v_n int := 0;
begin
  for t in select * from public.guard_temp_assignments a
            where a.ended_at is null and a.valid_until <= now() and private.temp_assign_until(a.id) <= now()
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

-- ¿A este guarda ya se le avisó "Ya no vaya" a este puesto? Devuelve la hora del aviso, o null si puede recibirlo.
-- (Isaac, 24 dic 2026.) Causa: el aviso terminaba su cobertura, pero al recibir el servidor solo miraba si está asignado al
-- sitio, y el permiso del enviado sigue vivo hasta 2 h después del turno: llegaba igual, recibía y sacaba al que estaba.
--   Manda su último envío a ESE puesto: si lo mandan otra vez, ese envío nuevo manda. De los demás puestos no dice nada.
--   Se le avisó cuando mandaron a otro en su lugar o cuando el puesto quedó completo sin él. Si él mismo dijo "No puedo
--   llegar", nadie le quitó el puesto: no aplica.
--   No aplica si ya había llegado cuando le avisaron (llegada marcada, inicio de turno o entrada escaneada en ese sitio, o la
--   recepción tocada antes, aunque entre después), si ya tiene el puesto, ni si tiene su propio turno cargado ahí a esa hora.
--   Al guarda fijo del sitio le dura lo que dure el turno que iba a cubrir; a quien vino de otro sitio, lo que dure su permiso.
create or replace function private.cover_called_off(p_guard uuid, p_post uuid, p_at timestamptz) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select t.told
    from public.site_posts sp
    left join public.guard_sites gs on gs.site_id = sp.site_id and gs.guard_id = p_guard and gs.active
    cross join lateral (
      select e.id, e.shift_id, e.happened_at
        from public.shift_events e
        join public.shifts sh on sh.id = e.shift_id
        cross join lateral (select private.shift_post(sh.id) as post) o
       where e.event = 'covered' and e.site_id = sp.site_id and e.covered_by = p_guard and e.cover_kind = 'guard'
         and coalesce(o.post = p_post, true) and (coalesce(gs.temp, false) or sh.ends_at > p_at)
       order by e.happened_at desc limit 1) e
    cross join lateral (
      select min(x.happened_at) as told from public.shift_events x
       where x.event = 'cover_ended' and x.ref_id = e.id and x.actor_id is distinct from p_guard
          or x.event = 'covered' and x.shift_id = e.shift_id and x.happened_at > e.happened_at and x.covered_by is distinct from p_guard) t
   where sp.id = p_post and t.told < p_at
     and not exists (select 1 from public.shift_events a
                      where a.event = 'cover_arrived' and a.ref_id = e.id and a.happened_at <= t.told)
     and not exists (select 1 from public.shift_verifications v
                      where v.guard_id = p_guard and v.site_id = sp.site_id and v.kind = 'shift_start'
                        and (v.within_perimeter or v.location_state in ('pending', 'confirmed') or private.site_without_gps(sp.site_id))
                        and coalesce(v.happened_at, v.created_at) between e.happened_at and t.told)
     and not exists (select 1 from private.site_entry_scans q
                      where q.user_id = p_guard and q.site_id = sp.site_id and not q.clock_bad
                        and q.happened_at between e.happened_at and t.told)
     and not exists (select 1 from private.post_guards(p_post) g where g.guard_id = p_guard and g.reception_id is not null and g.counts)
     and not exists (select 1 from public.shifts s
                      where s.guard_id = p_guard and s.site_id = sp.site_id and not coalesce(s.cancelled, false)
                        and coalesce(s.notes, '') not like 'Cobertura:%'
                        and p_at between private.arrival_from(s.starts_at) and s.ends_at
                        and coalesce(private.shift_post(s.id) = p_post, true))
$$;
revoke all on function private.cover_called_off(uuid, uuid, timestamptz) from public, anon, authenticated;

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
  v_off timestamptz;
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
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception 'guarda no asignado a este sitio' using errcode = '42501';
    end if;
    -- A quien se le avisó "Ya no vaya" y no había llegado, este puesto ya no le toca. Se pregunta con el puesto tomado (for
    -- update, arriba): si en ese instante lo recibe otro, uno de los dos espera y decide con lo que hizo el otro.
    if p_kind = 'reception' then
      v_off := private.cover_called_off(v_uid, p_post_id, coalesce(p_at, clock_timestamp()));
      if v_off is not null then
        raise exception 'No puede recibir %: a las % se le avisó que ya no fuera a cubrir ese puesto. Si lo necesitan ahí, su supervisor tiene que mandarlo otra vez y entonces podrá recibirlo.',
          v_post.name, private.hora(v_site.company_id, v_off) using errcode = '22023';
      end if;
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

-- La foto guardada (la lista de turnos la lee) se calcula otra vez con la regla nueva, solo donde puede cambiar: las coberturas y
-- los turnos cargados con una salida poco antes de su hora. Ningún hecho se borra ni se cambia.
select count(*) from (select private.shift_snapshot_refresh(sh.id) from public.shifts sh
  where sh.notes like 'Cobertura:%' or private.shift_cut(sh.id) >= private.arrival_from(sh.starts_at) order by sh.id) x;
