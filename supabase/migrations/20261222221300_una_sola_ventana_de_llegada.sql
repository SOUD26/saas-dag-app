-- Una sola regla para "¿desde cuándo vale una llegada a un turno?" (contrato de Turnos, tabla de dueñas de R17: private.arrival_from).
-- Causa: la ventana de 2 h nació copiada en cada función y el PR 200 le puso dueña, pero solo conectó a las que tocaba. Quedaban
-- seis copias en la base y una en la pantalla: si la ventana cambiara, cada una seguiría con la suya y dirían cosas distintas.
-- Aquí todas le preguntan a la dueña. El valor (2 h) y lo que se ve NO cambian. Vigilan supabase/tests/una_regla_un_dueno.sql (R7)
-- y supabase/tests/ventana_de_llegada_una_regla.sql.
-- NO son esta regla y se quedan como están: la pausa de hasta 2 h entre los dos turnos de un turno doble (R16: shift_double,
-- shift_double_gap), las 2 h de la asignación de emergencia después del turno (R12) y el turno que terminó antes de recibir (guard_duty).
-- Tampoco se toca aquí el margen de 1 h de private.post_guards (shift_at_reception): mueve "Puesto sin guarda" y va en su propio PR.

-- Pánico: compañeros con el turno iniciado.
create or replace function private.panic_peers(p_site uuid, p_sender uuid)
 RETURNS TABLE(user_id uuid, post_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct on (x.user_id) x.user_id, x.post_name
    from (
      -- 1) quien tiene un puesto recibido y vigente
      select h.guard_id as user_id, h.post_name, 1 as orden
        from private.post_holders(p_site) h
       where not coalesce(h.stale, false)
      union all
      -- 2) quien tiene el turno iniciado en este sitio, aunque no tenga puesto
      select sh.guard_id, 'turno'::text, 2
        from public.shifts sh
       where sh.site_id = p_site and not coalesce(sh.cancelled, false)
         and now() between private.arrival_from(sh.starts_at) and sh.ends_at
         and sh.id = private.shift_for(sh.guard_id, p_site, now())
         and private.shift_state(sh.id) ->> 'state' in ('en_puesto', 'tarde', 'tarde_visto')
    ) x
    join public.profiles pr on pr.id = x.user_id and pr.active and pr.role = 'guard'
   where x.user_id <> p_sender
   order by x.user_id, x.orden
$function$;

-- Pánico: de qué sitio es, si el teléfono no lo dice.
create or replace function private.panic_site_for(p_guard uuid, p_site uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    -- el que eligió, si es uno de sus sitios activos
    (select gs.site_id from public.guard_sites gs join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = p_guard and gs.site_id = p_site and gs.active),
    -- el del puesto que tiene recibido ahora
    (select (private.guard_duty_now(p_guard) ->> 'site_id')::uuid),
    -- el de su turno de ahora (o el más reciente que ya empezó)
    (select sh.site_id from public.shifts sh
       join public.guard_sites gs on gs.guard_id = sh.guard_id and gs.site_id = sh.site_id and gs.active
       join public.sites s on s.id = sh.site_id and s.active
      where sh.guard_id = p_guard and not coalesce(sh.cancelled, false) and private.arrival_from(sh.starts_at) <= now()
      order by sh.starts_at desc limit 1),
    -- cualquiera de sus sitios (el primero por nombre, para que siempre sea el mismo)
    (select gs.site_id from public.guard_sites gs join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = p_guard and gs.active order by s.name, s.id limit 1));
$function$;

-- Revisar la hora de una llegada con el reloj del teléfono dañado.
create or replace function public.shift_clock_review(p_shift uuid, p_decision text)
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
  v_role text := private.alert_actor_role();
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_decision not in ('accept', 'adjust') then
    raise exception 'Decisión no válida.' using errcode = '22023';
  end if;
  select e.id into v_arr from public.shift_events e
   where e.event = 'arrival' and (e.shift_id = p_shift or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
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

-- Tablero: el turno del guarda que tiene el puesto.
create or replace function private.guard_duty(p_site uuid, p_guard uuid, p_since timestamp with time zone)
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
     and private.arrival_from(sh.starts_at) <= now() and sh.ends_at > now() - interval '24 hours'
     and sh.ends_at > p_since - interval '2 hours'
   order by (now() between sh.starts_at and sh.ends_at) desc, sh.starts_at desc
   limit 1;

  if cur.id is not null then
    v_state := private.shift_state(cur.id);  -- una sola vez (antes se calculaba dos veces)
    v_started := (v_state ->> 'arrived_at')::timestamptz;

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

-- Lista de turnos: verificaciones desde que valía su llegada (p_from = inicio del turno).
create or replace function private.shift_log_counts(p_guard uuid, p_site uuid, p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS TABLE(checks bigint, flags bigint, alerts bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select v.checks, v.flags,
         (select count(*) from public.alerts x
           where x.guard_id = p_guard and x.site_id = p_site and x.created_at >= p_from and x.created_at <= p_to)
    from (select count(*) as checks, count(*) filter (where sv.flagged) as flags
            from public.shift_verifications sv
           where sv.guard_id = p_guard and sv.site_id = p_site
             and sv.happened_at >= private.arrival_from(p_from) and sv.happened_at <= p_to) v
   where p_guard = (select auth.uid()) or private.sees_site(p_site)
$function$;

-- Lo guardado de un turno se refresca con todo hecho que pueda ser suyo.
create or replace function private.shift_event_snapshot()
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

-- "Cerrar turno" en el detalle de un turno: ¿el puesto que tiene ahora lo recibió para ESTE turno? Lo calculaba la pantalla con su propia
-- copia de las 2 h; ahora lo dice el servidor (of_shift; null si no se pregunta por un turno) con la dueña de "¿a qué turno pertenece un
-- toque?", private.shift_for. Única suma: en un turno doble (shift_double) lo tiene desde el turno anterior.
-- La web anterior sigue llamando con dos datos y recibe lo mismo de siempre.
drop function public.duty_close_preview(uuid, uuid);
create or replace function public.duty_close_preview(p_site uuid, p_guard uuid, p_shift uuid default null)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_company uuid;
begin
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
             'reception_id', g.reception_id, 'post', sp.name, 'since', g.since,
             'last_beat_at', gp.last_beat_at, 'inside', gp.inside_site,
             'of_shift', (select not sh.cancelled
                                 and (sh.id is not distinct from private.shift_for(p_guard, p_site, g.since)
                                      or (g.since < sh.ends_at and private.shift_facts(sh.id) ->> 'double_of' is not null))
                            from public.shifts sh where sh.id = p_shift and sh.site_id = p_site and sh.guard_id = p_guard),
             'alone', not exists (select 1 from private.post_guards(sp.id) o where o.counts and o.guard_id <> g.guard_id))
      from public.site_posts sp
      cross join lateral private.post_guards(sp.id) g
      left join public.guard_presence gp on gp.guard_id = g.guard_id and gp.site_id = p_site and gp.last_beat_at >= g.since
     where sp.site_id = p_site and sp.active and g.guard_id = p_guard
     order by g.since desc limit 1);
end $function$;
revoke all on function public.duty_close_preview(uuid, uuid, uuid) from public, anon;
grant execute on function public.duty_close_preview(uuid, uuid, uuid) to authenticated;
