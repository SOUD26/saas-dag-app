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

-- La foto guardada (la lista de turnos la lee) se calcula otra vez con la regla nueva, solo donde puede cambiar: las coberturas y
-- los turnos cargados con una salida poco antes de su hora. Ningún hecho se borra ni se cambia.
select count(*) from (select private.shift_snapshot_refresh(sh.id) from public.shifts sh
  where sh.notes like 'Cobertura:%' or private.shift_cut(sh.id) >= private.arrival_from(sh.starts_at) order by sh.id) x;
