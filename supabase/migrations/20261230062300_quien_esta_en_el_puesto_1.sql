-- "¿Quién está en el puesto?" se contesta en una sola función. Paso 1 de 2: solo agrega; el 2 (20261230064100) borra lo viejo.
-- Diseño: docs/disenos/quien-esta-en-el-puesto.md. Pruebas: supabase/tests/quien_esta_en_el_puesto.sql, quien_cubre_donde_llego.sql y
-- una_regla_un_dueno.sql. Vuelta atrás: supabase/vuelta-atras/quien_esta_en_el_puesto.sql.
--
-- Causa: quince funciones deducían quién tiene o cubre un puesto leyendo cada una las actas, los cierres o las llegadas; y otras quince
-- le preguntaban al turno (o al aviso de envío) dónde está quien ya llegó a cubrir. No contestaban lo mismo.
-- Corrección, una dueña por pregunta. Las tres salen de public.post_stays:
--   private.post_people    quién está en este puesto
--   private.cover_place    dónde está quien ya llegó a cubrir: sitio y puesto juntos
--   private.post_last_out  quién fue el último y por qué salió
-- No borra nada y ninguna función cambia sus parámetros ni sus columnas: lo que ya empezó termina con su texto viejo sin error.
-- barrera: quita líneas de private.post_guards: las actas, los cierres y la cobertura los lee private.post_people; queda solo el recorte de sus nueve columnas
-- barrera: quita líneas de private.post_holders: recorría private.post_occupants puesto por puesto; ahora le pregunta a private.post_people
-- barrera: quita líneas de private.photo_duty: la última acta del sitio, aunque ya lo hubieran relevado; ahora, de quienes tienen su puesto, el último que recibió
-- barrera: quita líneas de private.guard_post_held: los puestos salían de las actas y los turnos cubiertos; ahora, de las estancias abiertas
-- barrera: quita líneas de private.cover_excess: las llegadas y si sigue ahí las contesta private.post_people
-- barrera: quita líneas de private.post_manned_since: actas y llegadas después de una hora; ahora, las estancias que empezaron después
-- barrera: quita líneas de private.relief_check: la última acta del puesto; quién lo tiene lo dice private.post_people
-- barrera: quita líneas de private.close_duty_on_deactivation: la última acta de la persona en cada sitio; sus puestos los dice private.guard_post_held
-- barrera: quita líneas de private.duty_end: si hay un acta más nueva en el sitio; si todavía lo tiene lo dice private.post_people
-- barrera: quita líneas de private.shift_double: la última acta de la persona a una hora; ahora, la estancia de esa hora
-- barrera: quita líneas de private.patrol_people: la mitad de quien cubre: la llegada y el turno los lee private.post_people
-- barrera: quita líneas de public.shift_cover_leave: el sitio y el puesto del turno; dónde está cubriendo lo dice private.cover_place
-- barrera: quita líneas de private.cover_not_yours: el sitio y el puesto del turno, salvo para quien nunca mandaron; los demás, private.cover_place
-- barrera: quita líneas de public.guard_place: el sitio del turno que cubre; ahora, private.cover_place
-- barrera: quita líneas de private.post_empty: la última acta, el último cierre y la última cobertura pasan a private.post_last_out
create function private.cover_place(p_event uuid) returns table(site_id uuid, post_id uuid) language sql stable security definer rows 1 set search_path to '' as $function$
  -- El sitio y el puesto de una cobertura. Si ya llegó, donde llegó, aunque después le cambien el turno (sin puesto, si al llegar el turno
  -- no decía cuál). Si va en camino, los que dice el turno. No decide si está.
  select case when a.id is null then sh.site_id else coalesce(s.site_id, a.site_id) end,
         case when a.id is null then private.shift_post(sh.id) else s.post_id end
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id
    left join lateral (select x.id, x.site_id from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = e.id limit 1) a on true
    left join public.post_stays s on s.cover_event = e.id
   where e.id = p_event and e.event = 'covered'
$function$;
revoke all on function private.cover_place(uuid) from public, anon, authenticated, service_role;
create function private.post_last_out(p_post uuid, p_covers boolean) returns table(why text, guard_id uuid, at timestamptz, ref uuid, shift_id uuid) language sql stable security definer rows 1 set search_path to '' as $function$
  -- El último que estuvo en el puesto y ya no está, y por qué dejó de estar. Con [p_covers] cuenta también a quien cubría.
  select case when s.reason in ('delivered', 'moved') then s.reason when s.cover_event is not null then 'cover' else 'ended' end,
         s.guard_id, t.at, case when s.reason = 'delivered' then s.ended_ref else coalesce(s.reception_id, s.cover_event) end, e.shift_id
    from public.post_stays s
    left join public.shift_events e on e.id = s.cover_event
    left join public.shift_events f on f.id = s.ended_ref and f.event = 'cover_ended'
   -- A quien dejó de contar por las 12 horas nadie lo vio irse: lo único que consta es cuándo llegó.
   cross join lateral (select case when s.reason = 'abandoned' and s.cover_event is not null then s.since else coalesce(f.happened_at, s.ended_at) end as at) t
   -- De quien cubría cuenta que se fue o que entregó. Si lo relevaron o recibió otro puesto, manda lo que haya pasado antes o después.
   where s.post_id = p_post and s.ended_at is not null and (s.cover_event is null or p_covers and s.reason in ('cover_left', 'abandoned', 'delivered'))
   order by t.at desc, s.since desc limit 1
$function$;
revoke all on function private.post_last_out(uuid, boolean) from public, anon, authenticated, service_role;

create function private.cover_at_post(p_event uuid, p_site uuid, p_post uuid) returns boolean language sql stable security definer set search_path to '' as $function$
  -- ¿Esa cobertura es de este puesto? En un sitio de un solo puesto, o sin puestos, no hace falta que lo diga.
  select l.site_id = p_site and (l.post_id is not distinct from p_post
         or (l.post_id is null or p_post is null) and (select count(*) from public.site_posts x where x.site_id = p_site and x.active) <= 1)
    from private.cover_place(p_event) l
$function$;
revoke all on function private.cover_at_post(uuid, uuid, uuid) from public, anon, authenticated, service_role;


create function private.post_people(p_post uuid)
 returns table(reception_id uuid, guard_id uuid, since timestamptz, ends_at timestamptz, scheduled boolean, stale boolean, gone_since timestamptz, counts boolean,
               outside boolean, held_since timestamptz, event_id uuid, shift_id uuid, cover_until timestamptz, gone_at timestamptz, inside_at timestamptz)
 language plpgsql stable security definer set search_path to '' as $function$
begin
  return query
  -- La ÚNICA respuesta a "¿quién está en este puesto?". Quién lo tiene o lo cubre sale de public.post_stays; aquí se le suma si sigue ahí.
  with o as (
    select s.reception_id, s.guard_id, s.since, s.site_id, coalesce(sp.shift_hours, 12) as shift_hours,
           -- Desde cuándo lo tiene sin soltarlo: volver a recibirlo no empieza de cero.
           (select min(r.since) from public.post_stays r
             where r.post_id = p_post and r.guard_id = s.guard_id and r.reception_id is not null and r.since <= s.since
               and not exists (select 1 from public.post_stays z where z.post_id = p_post and z.guard_id = s.guard_id and z.reception_id is not null
                                  and z.since >= r.since and z.since < s.since and z.reason is distinct from 'renewed')) as held_since
      from public.post_stays s join public.site_posts sp on sp.id = s.post_id
     where s.post_id = p_post and s.ended_at is null and s.reception_id is not null
  ), e as (
    select o.*,
           exists (select 1 from public.shifts x
                    where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
                      and (x.post_id is null or x.post_id = p_post) and x.starts_at <= now() and x.ends_at > now()) as in_shift,
           (select x.ends_at from public.shifts x
             where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
               and (x.post_id is null or x.post_id = p_post) and x.ends_at <= now() and x.ends_at > o.since
               and x.ends_at > now() - interval '3 days'
             order by x.ends_at desc limit 1) as shift_end,
           exists (select 1 from public.shifts x
                    where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
                      and x.starts_at <= o.since + interval '1 hour' and x.ends_at > o.since - interval '1 hour') as shift_at_reception,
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
                when e.shift_end is not null then e.shift_end
                when e.shift_at_reception then null
                else e.since + make_interval(hours => e.shift_hours) end as ends_at,
           (not e.in_shift and e.shift_end is not null) as scheduled,
           -- Vencida: pasó su jornada más dos horas (mínimo 14) sin un turno que la sostenga.
           e.since <= now() - make_interval(hours => greatest(14, e.shift_hours + 2))
             and not exists (select 1 from public.shifts sh where sh.guard_id = e.guard_id and sh.site_id = e.site_id and not sh.cancelled
                                and now() between sh.starts_at and sh.ends_at) as stale,
           e.has_presence, e.away_since as away, e.outside, e.walked_out, e.held_since
      from e
  ), f as (
    select f0.*, case when f0.has_presence then f0.away when f0.stale then f0.since end as gone_since
      from f0
  ), k as (
    -- Quien cubre y ya llegó. No depende de que después le cambien el puesto al turno: está donde llegó.
    select s.cover_event as event_id, e.shift_id, s.site_id, s.guard_id as user_id, a.happened_at as since, sh.ends_at, e.cover_kind = 'guard' as sent
      from public.post_stays s
      join public.shift_events e on e.id = s.cover_event
      join public.shifts sh on sh.id = e.shift_id
      join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where s.post_id = p_post and s.ended_at is null and s.cover_event is not null
  ), c as (
    select k.*, g.left_at, g.gone_at, coalesce(f.outside_since, f.last_fix_at) as inside_at  -- la última vez que se supo que estaba adentro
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
         not ((f.stale or (f.ends_at is not null and f.ends_at <= now()))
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
revoke all on function private.post_people(uuid) from public, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.post_guards(p_post uuid)
 RETURNS TABLE(reception_id uuid, guard_id uuid, since timestamp with time zone, ends_at timestamp with time zone, scheduled boolean, stale boolean, gone_since timestamp with time zone, counts boolean, outside boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 3
 SET search_path TO ''
AS $function$
  -- Los que están en un puesto, con las columnas de siempre: private.post_people. No decide nada.
  select x.reception_id, x.guard_id, x.since, x.ends_at, x.scheduled, x.stale, x.gone_since, x.counts, x.outside
    from private.post_people(p_post) x order by x.since desc, x.reception_id desc nulls last
$function$;

create or replace function private.post_holders(p_site uuid)
 returns table(post_id uuid, post_name text, guard_id uuid, since timestamptz, stale boolean) language sql stable security definer set search_path to '' as $function$
  -- Los que tienen puesto en el sitio: private.post_guards, puesto por puesto. No decide nada.
  select sp.id, sp.name, g.guard_id, g.since, g.stale
    from public.site_posts sp cross join lateral private.post_people(sp.id) g
   where sp.site_id = p_site and sp.active and g.reception_id is not null
$function$;
create or replace function private.photo_duty(p_site uuid)
 returns table(guard_id uuid, since timestamptz) language sql stable security definer set search_path to '' as $function$
  -- A quién se le pide la foto si nadie eligió: el último que recibió un puesto del sitio y lo sigue teniendo.
  select h.guard_id, h.since from private.post_holders(p_site) h order by h.since desc limit 1
$function$;
create or replace function private.guard_post_held(p_guard uuid, p_site uuid default null)
 returns table(site_id uuid, post_id uuid, post_name text, since timestamptz, stale boolean, covering boolean) language sql stable security definer set search_path to '' as $function$
  -- El puesto de una persona: private.post_guards de los puestos donde tiene una estancia abierta. No decide nada.
  select sp.site_id, sp.id, sp.name, g.since, g.stale, g.reception_id is null
    from (select distinct s.post_id from public.post_stays s where s.guard_id = p_guard and s.ended_at is null and (p_site is null or s.site_id = p_site)) k
    join public.site_posts sp on sp.id = k.post_id and sp.active
    cross join lateral private.post_people(sp.id) g
   where g.guard_id = p_guard and (g.reception_id is not null or g.counts)
   order by g.stale, g.since desc
$function$;

CREATE OR REPLACE FUNCTION private.handover_displace()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cupo int;
  v_post text;
  v_by text;
  v_hm text;
  o record;
begin
  if new.kind <> 'reception' or new.actor_id is null then return null; end if;
  select sp.guards_on_duty, sp.name into v_cupo, v_post from public.site_posts sp where sp.id = new.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = new.actor_id;
  v_hm := private.hora(new.company_id, coalesce(new.happened_at, new.created_at));
  for o in
    select oc.reception_id, oc.guard_id, oc.since
      from private.post_people(new.post_id) oc
     where oc.reception_id is not null and oc.reception_id <> new.id and oc.guard_id <> new.actor_id
     order by oc.since desc, oc.reception_id desc
    offset greatest(v_cupo - 1, 0)
  loop
    insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason,
                                         by_handover_id, by_guard_id, ended_at)
    values (new.company_id, new.site_id, new.post_id, o.reception_id, o.guard_id, 'displaced',
            new.id, new.actor_id, new.created_at)
    on conflict (reception_id) do nothing;
    begin
      insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label,
                                   category, body, happened_at)
      values (gen_random_uuid(), new.company_id, new.site_id, new.post_id, null, 'Sistema', null, 'relevo',
              coalesce(v_by, 'Un guarda') || ' recibió ' || coalesce(v_post, 'el puesto') || ' a las ' || v_hm
              || ' (puesto lleno). ' || coalesce((select full_name from public.profiles where id = o.guard_id), 'El guarda anterior')
              || ' quedó sin puesto sin haberlo entregado.',
              coalesce(new.happened_at, new.created_at));
      perform private.push_enqueue(o.guard_id, new.company_id, 'post_lost', 'Ya no tiene el puesto',
        coalesce(v_by, 'Otro guarda') || ' recibió ' || coalesce(v_post, 'su puesto') || ' a las ' || v_hm
        || '. Abra la app para recibir otro puesto o llamar a su supervisor.',
        'post_lost:' || o.reception_id::text, jsonb_build_object('site_id', new.site_id), interval '2 hours');
    exception when others then
      raise warning 'handover_displace aviso: %', sqlerrm;
    end;
  end loop;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.rotate_post(p_client_id uuid, p_from_post uuid, p_from_items jsonb, p_to_post uuid, p_to_items jsonb, p_orders_seen boolean DEFAULT false, p_shift_id uuid DEFAULT NULL::uuid, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_to_client uuid;
  v_from_site uuid;
  v_to_site uuid;
  d record;
  v_delivery jsonb;  -- solo si entregó; `d` sin asignar no se puede leer, ni dentro de un `case` que no se cumple
  r record;
  v_delivered boolean := false;
begin
  if p_client_id is null or p_to_post is null then
    raise exception 'datos incompletos' using errcode = '22023';
  end if;
  if p_from_post is not distinct from p_to_post then
    raise exception 'elija un puesto distinto al suyo' using errcode = '22023';
  end if;
  v_to_client := md5(p_client_id::text || '|to')::uuid;
  perform private.post_move_lock(v_uid, array[p_from_post, p_to_post]);
  -- Ya se registró (reintento de la cola): devolver lo mismo.
  select h.id, h.result, h.severity into r from public.post_handovers h where h.client_id = v_to_client;
  if found then
    if (select actor_id from public.post_handovers where id = r.id) is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return jsonb_build_object('reception', jsonb_build_object('id', r.id, 'result', r.result, 'severity', r.severity),
                              'delivered', exists (select 1 from public.post_handovers where client_id = p_client_id));
  end if;
  select sp.site_id into v_to_site from public.site_posts sp where sp.id = p_to_post and sp.active;
  if v_to_site is null then raise exception 'puesto no encontrado' using errcode = '42501'; end if;
  if p_from_post is not null then
    select sp.site_id into v_from_site from public.site_posts sp where sp.id = p_from_post;
    if v_from_site is distinct from v_to_site then
      raise exception 'solo se cambia de puesto dentro del mismo sitio' using errcode = '22023';
    end if;
  end if;

  perform set_config('app.rotation', 'on', true);
  -- Entrega del puesto viejo, solo si todavía lo tiene.
  if p_from_post is not null and exists (select 1 from private.post_people(p_from_post) oc where oc.guard_id = v_uid and oc.reception_id is not null) then
    select * into d from public.record_handover(p_client_id, p_from_post, 'delivery', coalesce(p_from_items, '[]'::jsonb),
                                                null, null, p_shift_id, false, p_lat, p_lng, p_happened_at, null, p_clock);
    v_delivered := true;
    v_delivery := jsonb_build_object('id', d.r_id, 'result', d.r_result, 'severity', d.r_severity, 'detail', d.r_detail);
  end if;
  select * into r from public.record_handover(v_to_client, p_to_post, 'reception', coalesce(p_to_items, '[]'::jsonb),
                                              null, null, p_shift_id, p_orders_seen, p_lat, p_lng, p_happened_at, null, p_clock);
  perform set_config('app.rotation', 'off', true);

  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, p_to_post, v_uid, pr.full_name, 'Guarda', 'relevo',
         coalesce(pr.full_name, 'El guarda') || ' cambió de puesto: '
         || coalesce((select name from public.site_posts where id = p_from_post), 'sin puesto') || ' → ' || sp.name
         || case when p_from_post is not null and not v_delivered then ' (el puesto anterior ya lo tenía otro guarda)' else '' end,
         (select t.at from private.entry_at(p_happened_at, p_clock) t)
    from public.site_posts sp left join public.profiles pr on pr.id = v_uid
   where sp.id = p_to_post;

  return jsonb_build_object(
    'delivery', v_delivery,
    'reception', jsonb_build_object('id', r.r_id, 'result', r.r_result, 'severity', r.r_severity, 'detail', r.r_detail),
    'delivered', v_delivered);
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

CREATE OR REPLACE FUNCTION private.cover_allowed(p_site uuid, p_post uuid, p_guard uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from private.cover_alerts(p_site, p_post, p_guard))
      or exists (select 1 from public.alerts a where a.site_id = p_site and a.source = 'relief' and private.relief_case_open(a)
                    and (a.post_id = p_post and a.kind = 'puesto_incompleto' or p_post is null and private.case_needs_guard(a)))
      or exists (select 1 from public.shift_coverages c where c.post_id = p_post and c.ended_at is null)
      or exists (select 1 from private.post_people(p_post) g where g.event_id is not null)
      or private.post_needs_guard(p_post) and (private.post_closed_case(p_post)).id is not null
$function$;

CREATE OR REPLACE FUNCTION private.cover_end_without_site(p_site uuid, p_user uuid, p_why text, p_site_off boolean)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text;
  v_site text;
  v_company uuid;
  x record;
  l record;
  v_text text;
  v_place text;
  v_left timestamptz;
  v_n int := 0;
begin
  select name, company_id into v_site, v_company from public.sites where id = p_site;
  select full_name into v_actor from public.profiles where id = v_uid;
  v_actor := coalesce(v_actor, 'Sistema');
  v_role := case when v_uid is null then 'system' else private.acting_role(p_site) end;
  for x in
    select e.id as event_id, e.shift_id, e.covered_by as user_id,
           coalesce(e.covered_by_name, pr.full_name, 'Quien iba') as name,
           case pr.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end as role,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at,
           z.post_id, sh.ends_at, sh.cancelled
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      cross join lateral private.cover_place(e.id) z
      left join public.profiles pr on pr.id = e.covered_by
     where e.event = 'covered' and z.site_id = p_site and (p_user is null or e.covered_by = p_user)
       and private.cover_open(e.id)
     order by e.happened_at, e.id
  loop
    v_place := coalesce((select sp.name from public.site_posts sp where sp.id = x.post_id), v_site);
    if x.arrived_at is null then
      continue when x.cancelled or x.ends_at <= now();  -- ya no iba a ningún lado
      v_text := x.name || ' ya no va a cubrir ' || v_place || ': ' || p_why || ' antes de que llegara. Se le avisó que ya no vaya y queda libre.';
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', clock_timestamp(), v_uid, v_actor, v_role, case when p_site_off then 'sitio_apagado' else 'sin_sitio' end);
    else
      -- Solo la cobertura que todavía podía contar en el puesto (quien después recibió el puesto ya lo tuvo por su acta).
      select c.gone_since into v_left from private.post_people(x.post_id) c where c.event_id = x.event_id;
      continue when not found;
      v_left := greatest(coalesce(v_left, clock_timestamp()), x.arrived_at);
      v_text := x.name || ' dejó de cubrir ' || v_place || ' a las ' || private.hora(v_company, v_left) || ' sin haber recibido el puesto, y '
                || p_why || ': su cobertura terminó. Se le avisó que queda libre.';
      -- Quien dejó de cubrir es la persona, a la hora en que salió; quién le quitó el sitio queda aparte, en el registro.
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', v_left, x.user_id, x.name, x.role, case when p_site_off then 'sitio_apagado' else 'sin_sitio' end);
      insert into public.audit_log (company_id, actor, action, target_user, detail)
      values (v_company, v_uid, 'shift_cover_ended_without_site', x.user_id, v_site || ' · ' || v_text);
    end if;
    v_n := v_n + 1;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
      from public.alerts a where a.cover_event = x.event_id;
    -- Con el sitio apagado, "Dijo que cubría y no ha llegado" deja de aplicar: ya no hay puesto que cubrir. Encendido, el puesto sigue
    -- pidiendo a alguien y esa alerta sigue.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = left(v_text, 300)
       where p_site_off and a.shift_id = x.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved', left('Caso resuelto · ' || v_text, 600));
    end loop;
    continue when x.ends_at <= now();  -- el turno que cubría ya terminó: no hay a quién avisar ni puesto que pida guarda por esto
    perform private.cover_off_notify(x.event_id);
    -- El puesto vuelve a pedir guarda (si el sitio sigue encendido). No se decide aquí: lo hace la dueña de cada caso.
    if not p_site_off and x.arrived_at is null then
      perform private.alert_commit('sin_poder', p_event => x.event_id, p_note => p_why, p_by => v_uid);
    elsif not p_site_off then
      perform private.post_empty_check(x.post_id);
    end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_leave(p_user uuid, p_post uuid, p_reason text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_at timestamptz;
  v_id uuid;
  v_n int := 0;
  v_name text;
  v_role text;
  v_text text;
begin
  select full_name, role::text into v_name, v_role from public.profiles where id = p_user;
  for r in
    select k.*, st.company_id, st.name as site_name, sp.name as post_name,
           (select c.gone_since from private.post_people(k.post_id) c where c.event_id = k.event_id) as left_at
      from private.my_covers(p_user) k join public.sites st on st.id = k.site_id left join public.site_posts sp on sp.id = k.post_id
     where k.arrived_at is not null and k.post_id is not distinct from p_post
  loop
    v_at := greatest(coalesce(r.left_at, clock_timestamp()), r.arrived_at);
    v_text := coalesce(v_name, 'Quien cubría') || ' dejó de cubrir ' || coalesce(r.post_name, r.site_name) || ' a las '
              || private.hora(r.company_id, v_at) || '. ' || p_reason;
    v_id := private.shift_apply(r.shift_id, 'cover_ended', 'app', v_at, p_user, left(v_text, 500), null, r.event_id,
                                p_actor_name => v_name, p_actor_role => v_role, p_ref => r.event_id);
    if v_id is null then continue; end if;
    v_n := v_n + 1;
    update public.shifts set cancelled = true where id = r.shift_id and coalesce(notes, '') like 'Cobertura:%';
    update public.shift_coverages set ended_at = greatest(v_at, started_at)
     where post_id = p_post and covering_id = p_user and kind = 'supervisor' and ended_at is null;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_text
      from public.alerts a where a.cover_event = r.event_id and a.case_state <> 'closed';
    insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, 'Sistema', 'Sistema', 'relevo', left(v_text, 2000), v_at);
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_user, 'shift_cover_left', p_user, r.site_name || ' · ' || v_text);
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_left_check(p_post uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_site uuid;
begin
  if not exists (select 1 from private.post_people(p_post) x where x.gone_at <= now() - interval '30 minutes') then return 0; end if;
  -- Quien termina una cobertura tiene el candado (K2). Es un reloj: si alguien está tocando ese sitio, se mira en la siguiente pasada (K5).
  select sp.site_id into v_site from public.site_posts sp where sp.id = p_post;
  if not private.cover_lock(v_site, false) then return 0; end if;
  return coalesce((select sum(private.cover_leave(c.user_id, p_post, 'No volvió al sitio.'))::int
                     from (select distinct x.guard_id as user_id from private.post_people(p_post) x where x.gone_at <= now() - interval '30 minutes') c), 0);
end $function$;

CREATE OR REPLACE FUNCTION private.cover_excess(p_site uuid, p_post uuid)
 RETURNS TABLE(event_id uuid, shift_id uuid, user_id uuid, name text, arrived_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with g as materialized (
    select x.guard_id, x.reception_id, x.counts, x.ends_at, x.event_id, x.shift_id, x.since from private.post_people(p_post) x
  ), k as materialized (
    -- Los que llegaron a cubrir este puesto y no lo han recibido (una estancia que cubre), con su nombre y si siguen contando.
    select c.event_id, c.shift_id, c.guard_id as user_id, e.covered_by_name as name, c.since, c.counts as here
      from g c
      join public.shift_events e on e.id = c.event_id
  ), c as materialized (
    select o.event_id, o.shift_id, o.user_id, o.name, null::timestamptz as arrived_at, row_number() over () as n
      from private.post_on_way(p_site, p_post) o
    union all
    select k.event_id, k.shift_id, k.user_id, k.name, k.since, 100000 + row_number() over (order by k.since desc, k.event_id)
      from k where k.here
  ), w as materialized (
    select c.*, row_number() over (order by c.n) as k
      from c
     where not exists (select 1 from g where g.guard_id = c.user_id and g.reception_id is not null and g.counts)
  ), n as materialized (
    select (select count(distinct g.guard_id) from g where g.counts and (g.ends_at is null or g.ends_at > now())) as present,
           (select count(distinct g.guard_id) from g where g.counts and (g.ends_at is null or g.ends_at > now())
               and not exists (select 1 from w x where x.user_id = g.guard_id)) as others,
           greatest(coalesce((select sp.guards_on_duty from public.site_posts sp where sp.id = p_post), 1), 1) as seats
  )
  select r.event_id, r.shift_id, r.user_id, r.name, r.arrived_at
    from (
      -- 1) Ocupan lugar y no caben.
      select w.event_id, w.shift_id, w.user_id, w.name, w.arrived_at, w.k as ord
        from w, n where w.k <= (select count(*) from w) + n.others - n.seats
      union all
      -- 2) Llegaron, ya no están y el puesto quedó completo sin ellos.
      select k.event_id, k.shift_id, k.user_id, k.name, k.since, 1000000 + row_number() over (order by k.since desc, k.event_id)
        from k, n where not k.here and n.present >= n.seats
    ) r
   order by r.ord
$function$;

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
    select coalesce(max(sh.starts_at), v_end) into v_end from public.shifts sh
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

CREATE OR REPLACE FUNCTION public.my_cover_active()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('shift_id', c.shift_id, 'site_id', c.site_id, 'site_name', s.name, 'post_name', sp.name,
           'since', c.arrived_at, 'ends_at', c.ends_at, 'left_at', pc.left_at,
           -- Sitio con puestos y un turno que no dice cuál: no se adivina, así que no cuenta en ninguno y la franja lo dice.
           'post_missing', c.post_id is null and exists (select 1 from public.site_posts x where x.site_id = c.site_id and x.active),
           'alone', not exists (select 1 from private.post_people(c.post_id) g where g.counts and g.guard_id <> (select auth.uid())))
         order by c.arrived_at), '[]'::jsonb)
    from (select distinct on (k.site_id, k.post_id) k.* from private.my_covers((select auth.uid())) k
           where k.arrived_at is not null order by k.site_id, k.post_id, k.arrived_at desc) c
    join public.sites s on s.id = c.site_id
    left join public.site_posts sp on sp.id = c.post_id
    left join lateral (select x.gone_since as left_at from private.post_people(c.post_id) x where x.event_id = c.event_id) pc on true
$function$;

CREATE OR REPLACE FUNCTION private.post_manned_since(p_post uuid, p_guard uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.post_stays s where s.post_id = p_post and s.since > p_at)
      or exists (select 1 from public.site_posts sp join public.guard_presence g on g.site_id = sp.site_id
                  where sp.id = p_post and g.guard_id = p_guard and g.outside_since > p_at)
      -- Quien cubre también puede haber vuelto y salido otra vez.
      or exists (select 1 from private.post_people(p_post) c where c.inside_at > p_at)
      or (select count(*) >= 3 from public.guard_beats b join public.site_posts sp on sp.id = p_post and sp.site_id = b.site_id
           where b.guard_id = p_guard and b.received_at > p_at and b.inside_site)
$function$;

CREATE OR REPLACE FUNCTION private.is_relief_for(p_guard uuid, p_post uuid, p_start timestamp with time zone, p_cover_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select coalesce(g.held_since, g.since) from private.post_people(p_post) g where g.guard_id = p_guard order by g.reception_id is null, g.since limit 1)
                  >= greatest(private.arrival_from(p_start), p_cover_at), false)
$function$;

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
       and (ar.happened_at is not null and (p_post is null or (select g.held_since from private.post_people(p_post) g where g.guard_id = p_guard and g.reception_id is not null) >= ar.happened_at)
            or (ar.happened_at is not null or sh.ends_at > now())
               and case when p_post is null then private.arrival_from(coalesce(e.cover_from, e.happened_at)) <= now()
                        else private.is_relief_for(p_guard, p_post, coalesce(e.cover_from, e.happened_at), e.happened_at) end
            -- Turno doble: el dueño del turno ya tenía el puesto y lo confirma DESPUÉS del aviso. Si ya lo había confirmado
            -- antes, repetirlo no libera a nadie: cubren a alguien que ya estaba.
            or sh.guard_id = p_guard and sh.starts_at <= now() and not exists (select 1 from public.shift_events a
                 where a.event = 'arrival' and a.shift_id = e.shift_id and a.happened_at <= e.happened_at))
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.id = p_event and e.event = 'covered'), false)
$function$;

CREATE OR REPLACE FUNCTION private.handover_ends(a alerts, p_h post_handovers)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a.source in ('relief', 'late_start') and a.post_id = p_h.post_id and p_h.kind in ('reception', 'delivery')
     and case when p_h.kind = 'reception' and private.case_post_empty(a) then true
                -- El anterior sigue en el puesto: el relevo es otra persona, no él mismo recibiendo otra vez.
                when p_h.kind = 'reception' and private.case_needs_guard(a) then coalesce((select g.held_since from private.post_people(p_h.post_id) g where g.guard_id = p_h.actor_id and g.reception_id is not null) >= p_h.created_at, true)
                when a.source <> 'relief' or a.kind <> 'puesto_no_entregado' and not private.case_post_empty(a) then false
                else exists (
                  select 1 from public.post_handovers h
                    cross join lateral (values (md5(h.id::text || '|noentrego')::uuid), (md5(h.id::text || '|left')::uuid),
                                               (md5(h.id::text || '|left2')::uuid)) k(key)
                   where h.post_id = p_h.post_id and h.kind = 'reception' and h.created_at > now() - interval '15 days'
                     and (h.actor_id = p_h.actor_id) = (p_h.kind = 'delivery')
                     and (a.source_id = k.key
                          or exists (select 1 from public.alert_merged g
                                      where g.case_alert = a.id and g.source = 'relief' and g.source_id = k.key))) end
$function$;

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
  select g.guard_id as actor_id, g.since as created_at into l from private.post_people(p_post) g where g.reception_id is not null order by g.since desc limit 1;
  if not found then return; end if;
  -- Si tiene otro turno programado ahora mismo, no hay relevo pendiente.
  if exists (select 1 from public.shifts x
             where x.guard_id = l.actor_id and x.site_id = v_site and not x.cancelled
               and (x.post_id is null or x.post_id = p_post)
               and x.starts_at <= now() and x.ends_at > now()) then
    return;
  end if;
  select x.id, x.ends_at into s from public.shifts x
   where x.guard_id = l.actor_id and x.site_id = v_site and not x.cancelled
     and (x.post_id is null or x.post_id = p_post)
     and x.ends_at <= now() and x.ends_at > now() - interval '3 days'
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

CREATE OR REPLACE FUNCTION private.close_duty_on_deactivation(p_guard uuid, p_actor uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g public.profiles%rowtype;
  v_reason text;
  o record;
  n integer := 0;
begin
  select * into g from public.profiles where id = p_guard;
  if not found or g.role <> 'guard' or g.active then return 0; end if;
  v_reason := 'Cuenta desactivada por ' || coalesce((select full_name from public.profiles where id = p_actor), 'el sistema')
              || ' a las ' || private.hora(g.company_id, p_at);
  -- Todos sus puestos de una vez y antes de escribir (private.posts_lock, K1): pedir el segundo después de haber cerrado el primero
  -- se interbloqueaba con quien lo estaba recibiendo, porque la alerta del primero ya tenía tomada la numeración de casos.
  perform private.posts_lock(array(select h.post_id from private.guard_post_held(p_guard) h where not h.covering));
  for o in
    select t.reception_id as id from private.guard_post_held(p_guard) h cross join lateral private.post_people(h.post_id) t
     where t.guard_id = p_guard and t.reception_id is not null order by h.site_id
  loop
    if private.duty_end(o.id, 'deactivated', p_actor, p_at, v_reason, v_reason) is not null then n := n + 1; end if;
  end loop;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION private.duty_end(p_reception uuid, p_reason text, p_actor uuid, p_at timestamp with time zone, p_note text, p_log text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h public.post_handovers%rowtype;
  v_post text;
  v_name text;
  v_shift uuid;
  v_empty boolean;
  v_title text;
  v_kind text := 'puesto_sin_guarda';
  v_key uuid;
  v_detail text;
  v_new boolean := false;
  c public.alerts%rowtype;
begin
  select * into h from public.post_handovers where id = p_reception and kind = 'reception';
  if not found then return null; end if;
  -- El mismo candado que toma submit_handover: una entrega o un relevo al mismo tiempo pasa antes o después, no a la vez.
  perform private.posts_lock(array[h.post_id]);
  select name into v_post from public.site_posts where id = h.post_id;
  -- Si ya lo entregó, lo relevaron, recibió otro o volvió a recibir, no hay nada que cerrar.
  if not exists (select 1 from private.post_people(h.post_id) g where g.reception_id = h.id) then
    return null;
  end if;
  insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, by_guard_id, ended_at, note)
  values (h.company_id, h.site_id, h.post_id, h.id, h.actor_id, p_reason, p_actor, p_at, p_note)
  on conflict (reception_id) do nothing;
  if not found then return null; end if;

  select coalesce(full_name, 'El guarda') into v_name from public.profiles where id = h.actor_id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), h.company_id, h.site_id, h.post_id, null, 'Sistema', null, 'relevo',
          v_name || ' dejó ' || v_post || ': ' || p_log || '.', p_at);

  -- El turno que se cierra es el último que empezó mientras tenía el puesto (aunque ya haya pasado su hora de fin);
  -- si no hay ninguno, el que toca por la hora. No es una entrega del guarda: va como 'manual', con quién y por qué.
  select sh.id into v_shift from public.shifts sh
   where sh.guard_id = h.actor_id and sh.site_id = h.site_id and not coalesce(sh.cancelled, false)
     and sh.starts_at <= p_at and sh.ends_at > h.created_at
   order by sh.starts_at desc limit 1;
  v_shift := coalesce(v_shift, private.shift_for(h.actor_id, h.site_id, p_at, interval '4 hours'));
  perform private.shift_apply(v_shift, 'delivered', 'manual', p_at, p_actor, p_note, null,
                              md5(h.id::text || '|' || p_reason)::uuid, h.actor_id, h.site_id);

  -- Si se había quedado porque no llegó el relevo, ese tramo termina aquí (igual que al entregar).
  update public.shift_coverages set ended_at = greatest(p_at, started_at)
   where post_id = h.post_id and ended_at is null and covering_id = h.actor_id and kind = 'stayed';

  -- Siempre queda UN caso donde el administrador decide si fue falta:
  --   puesto sin nadie     → roja "Puesto sin guarda" YA, con la llave del fin de turno ('|left'): no se duplica. Al llegar el
  --                          relevo deja de sonar y, si lo cerró el administrador, queda "por decidir" (shift_end_close);
  --   queda otro guarda    → solo la falta, "por decidir" (duty_fault_case), y solo si lo cerró el administrador.
  v_empty := not exists (select 1 from private.post_people(h.post_id) g where g.counts);
  if not v_empty then
    if p_reason <> 'admin_closed' then return jsonb_build_object('empty', false); end if;
    return jsonb_build_object('empty', false, 'alert', private.duty_fault_case(h.id));
  end if;
  v_title := 'Puesto sin guarda';
  if private.site_unguarded(h.site_id) then v_kind := 'sitio_sin_guarda'; end if;
  v_detail := v_post || ': ' || v_name || ' ya no tiene el puesto. ' || p_note || '. Nadie tiene el puesto. '
              || case when v_kind = 'sitio_sin_guarda' then 'No queda ningún guarda en el sitio. ' else '' end || 'Confirme quién cubre.';

  v_key := md5(h.id::text || '|left')::uuid;
  -- El puesto ya puede tener su roja (se fue antes de que lo cerraran): es ese caso. Lo toma antes de juntarle nada, y lo vuelve a leer:
  -- si alguien lo cerró mientras esperaba, abajo nace otra.
  c := private.post_empty_case(h.post_id);
  if c.id is null then c := private.relief_case(v_key); end if;
  if c.id is not null then
    select * into c from public.alerts x where x.id = c.id for no key update;
    insert into public.alert_merged (source, source_id, case_alert, title)
    select 'relief', v_key, c.id, v_title where not (c.source = 'relief' and c.source_id = v_key) on conflict do nothing;
  end if;
  if c.id is not null and not private.relief_case_open(c) then
    -- Una persona ya cerró ese caso. La falta ya se decidió, pero un puesto solo no se queda sin alerta: nace otra.
    v_key := md5(h.id::text || '|left2')::uuid;
    c := null;
  end if;
  if c.id is null then
    v_new := true;
    perform private.alert_open(
      p_kind => v_kind, p_company_id => h.company_id, p_site_id => h.site_id, p_post_id => h.post_id,
      p_guard_id => h.actor_id, p_source => 'relief', p_source_id => v_key, p_severity => 'red', p_title => v_title,
      p_detail => v_detail);
    c := private.relief_case(v_key);
  end if;

  if c.source = 'relief' and c.source_id = v_key and v_new then
    null;  -- nació aquí, con su título, su texto y su primer aviso
  else
    -- Es un caso que ya estaba abierto (el mismo, o uno al que alert_one_case lo juntó: "El relevo no llegó", "El guarda no
    -- ha iniciado su turno"…). Lo que decía ya no es verdad: toma el título y el texto de ahora y lo anterior queda en su historial.
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(v_name || ': ' || p_note, 600));
    if c.detail is distinct from v_detail then  -- si alert_one_case ya lo cambió, ya quedó escrito allá
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || c.title || coalesce(' · ' || c.detail, ''), 600));
    end if;
    if c.post_id is null then update public.alerts set post_id = h.post_id where id = c.id; end if;
    -- Está solo otra vez: es rojo. Si empeoró, suena; si alguien ya va en camino, lo sigue esperando (private.alert_fact).
    perform private.alert_fact(c.id, v_kind, v_title, v_detail, 'red');
    -- El caso era de OTRO guarda (el que no llegó): la falta de este se decide en el suyo, no a nombre del otro.
    if p_reason = 'admin_closed' and c.guard_id is distinct from h.actor_id then perform private.duty_fault_case(h.id); end if;
  end if;
  select * into c from public.alerts where id = c.id;
  return jsonb_build_object('empty', true, 'alert', case when private.alert_unattended(c) then 'red' else 'open' end);
end $function$;

CREATE OR REPLACE FUNCTION public.guard_duty_for_admin(p_user uuid)
 RETURNS TABLE(site_name text, post_name text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.authorize_user_management(auth.uid(), p_user);
  return query select s.name, d.post_name from private.guard_post_held(p_user) d join public.sites s on s.id = d.site_id where not d.covering;
end $function$;

CREATE OR REPLACE FUNCTION public.password_reset_effects(p_caller uuid, p_target uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  t public.profiles%rowtype;
  d record;
  r record;
  v_id uuid := gen_random_uuid();
begin
  perform public.authorize_user_management(p_caller, p_target);
  select * into t from public.profiles where id = p_target;

  perform private.push_enqueue(p_target, t.company_id, 'session_revoked', 'Su clave cambió',
    'Vuelva a entrar con la clave nueva. Su turno y lo pendiente se conservan.',
    'session_revoked:' || v_id, '{}'::jsonb, interval '1 day');

  for d in select s.company_id, s.name as site_name, h.site_id, h.post_id, h.post_name from private.guard_post_held(p_target) h join public.sites s on s.id = h.site_id where not h.covering loop
    for r in
      select ss.supervisor_id as uid from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = d.site_id
      union
      select p.id from public.profiles p
       where p.company_id = d.company_id and p.role = 'company_admin' and p.active
         and not exists (select 1 from public.supervisor_sites ss2
                           join public.profiles p2 on p2.id = ss2.supervisor_id and p2.active
                          where ss2.site_id = d.site_id)
    loop
      perform private.push_enqueue(r.uid, d.company_id, 'relief_password',
        'Clave cambiada en turno: ' || d.site_name,
        'Se cambió la clave de ' || coalesce(t.full_name, 'un guarda') || ' durante su turno en ' || d.post_name ||
        '. Confirme quién cubre.',
        'pwd_duty:' || v_id || ':' || r.uid, jsonb_build_object('site_id', d.site_id, 'post_id', d.post_id),
        interval '2 hours');
    end loop;
  end loop;
end $function$;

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
                     and exists (select 1 from public.shift_events a where a.event = 'arrival' and a.shift_id = x.id)
                   order by x.ends_at desc limit 1) v on true
    left join lateral (select o.post_id, o.since from public.post_stays o
                        where o.guard_id = sh.guard_id and o.site_id = sh.site_id and o.reception_id is not null
                          and o.since <= p_arrived and (o.ended_at is null or o.ended_at > p_arrived)
                        order by o.since desc limit 1) h on true
   where sh.id = p_shift
$function$;

CREATE OR REPLACE FUNCTION private.patrol_people(p_site uuid, p_post uuid)
 RETURNS TABLE(person_id uuid, since timestamp with time zone, via text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select h.guard_id, h.since, 'post'
    from private.post_holders(p_site) h
   where h.post_id = p_post and not h.stale
  union all
  -- Quien cubre, mientras dura el turno que cubre, desde la hora en que le tocaba.
  select g.guard_id, e.cover_from, 'cover'
    from private.post_people(p_post) g join public.shift_events e on e.id = g.event_id
   where g.cover_until > now() and now() >= coalesce(e.cover_from, e.happened_at)
$function$;

CREATE OR REPLACE FUNCTION private.my_covers(p_user uuid)
 RETURNS TABLE(event_id uuid, shift_id uuid, site_id uuid, post_id uuid, arrived_at timestamp with time zone, ends_at timestamp with time zone, notes text)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 2
 SET search_path TO ''
AS $function$
  -- materialized: primero las filas de esta persona, después las funciones. Si no, el planificador puede llamarlas por toda la tabla.
  with k as materialized (
    select e.id as event_id, sh.id as shift_id, a.happened_at as arrived_at, sh.ends_at, sh.notes
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      left join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where e.event = 'covered' and e.covered_by = p_user and e.cover_kind in ('supervisor', 'admin')
       and (not sh.cancelled or a.id is not null))
  select k.event_id, k.shift_id, l.site_id, l.post_id, k.arrived_at, k.ends_at, k.notes
    from k cross join lateral private.cover_place(k.event_id) l where private.cover_open(k.event_id)
$function$;

CREATE OR REPLACE FUNCTION private.cover_fills_post(p_event uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c record;
begin
  select e.covered_by_name as who, e.covered_by as by_id, (select l.post_id from private.cover_place(e.id) l) as post into c
    from public.shift_events e where e.id = p_event;
  if c.post is null then return; end if;
  for a in
    select x.* from public.alerts x
     where x.post_id = c.post and x.source in ('relief', 'late_start') and private.relief_case_open(x)
       and x.attend_state is distinct from 'cumplido' and private.case_needs_guard(x)
     order by x.created_at, x.id for no key update of x
  loop
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      'Lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.',
      'Resuelta: lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.', c.who, c.by_id);
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_aname text;
  v_text text;
  v_ev uuid;
  -- El puesto que tiene: el que acaba de recibir (p_ref es la recepción) o el que ya tenía (p_ref es el inicio de turno).
  v_post uuid := coalesce((select h.post_id from public.post_handovers h where h.id = p_ref),
                          (select sp.id from public.site_posts sp cross join lateral private.post_people(sp.id) g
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
      cross join lateral private.cover_place(e.id) pl
      join public.sites st on st.id = pl.site_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.event = 'covered' and pl.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and (pl.post_id is null or pl.post_id = v_post)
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
    select full_name into v_aname from public.profiles where id = v_absent;

    -- Si el supervisor iba en camino y nunca llegó, la alerta pasa al administrador igual que al llegar.
    for l in
      update public.alerts a
         set guard_id = coalesce(v_absent, a.guard_id),
             suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
             review_pending = case when v_absent is not null then true else a.review_pending end
       where a.cover_event = r.ev and a.source in ('relief', 'late_start') and a.attend_state is distinct from 'cumplido' and a.resolved_at is null
         and a.case_state <> 'closed'
      returning a.id, a.company_id, a.site_id
    loop
      perform private.alert_commit('cubierto', l.id, p_who => p_guard, p_note => v_gname);
      perform private.alert_climb(l.id, 'decidir', 'Puesto cubierto por el guarda: pasó al administrador para decidir.');
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
              'Puesto cubierto por el guarda' || case when v_aname is not null
                then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.' else '.' end);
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
end $function$;

CREATE OR REPLACE FUNCTION private.cover_stand_down(p_event uuid, p_text text, p_via text, p_at timestamp with time zone, p_actor uuid, p_actor_name text, p_actor_role text, p_cause text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e public.shift_events%rowtype;
  v_site text;
  l record;
  v_id uuid;
begin
  select * into e from public.shift_events where id = p_event and event = 'covered';
  if e.id is null then return false; end if;
  select * into l from private.cover_place(e.id);
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                   actor_role, reason, end_cause, ref_id, source_id)
  values (e.company_id, l.site_id, e.shift_id, e.guard_id, 'cover_ended', p_via, greatest(p_at, e.happened_at), p_actor,
          p_actor_name, p_actor_role, left(p_text, 500), p_cause, e.id, e.id)
  on conflict do nothing
  returning id into v_id;
  if v_id is null then return false; end if;
  update public.shifts set cancelled = true where id = e.shift_id and coalesce(notes, '') like 'Cobertura:%';
  update public.shift_coverages set ended_at = greatest(now(), started_at)
   where site_id = l.site_id and covering_id = e.covered_by and kind = 'supervisor' and ended_at is null
     and post_id is not distinct from l.post_id;
  select name into v_site from public.sites where id = l.site_id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), e.company_id, l.site_id, l.post_id, p_actor, p_actor_name,
          private.alert_role_label(p_actor_role), 'relevo', left(p_text, 2000), now());
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, p_actor, 'shift_cover_stood_down', e.covered_by, coalesce(v_site, '?') || ' · ' || p_text);
  return true;
end $function$;

CREATE OR REPLACE FUNCTION public.shift_cover_leave(p_shift uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_post uuid;
begin
  if not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid
                    and e.cover_kind in ('supervisor', 'admin')) then
    raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
  end if;
  select l.site_id, l.post_id into v_site, v_post
    from public.shift_events e cross join lateral private.cover_place(e.id) l
   where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid and e.cover_kind in ('supervisor', 'admin')
   order by e.happened_at desc, e.id desc limit 1;
  perform private.cover_lock(v_site);
  perform private.cover_leave(v_uid, v_post, 'Tocó "Me voy".');
  return jsonb_build_object('ok', true, 'alone', not exists (select 1 from private.post_people(v_post) g where g.counts));
end $function$;

CREATE OR REPLACE FUNCTION private.cover_off_text(p_event uuid)
 RETURNS TABLE(title text, body text, call text, off_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
  select case when k.arrived then '✋ Usted ya no cubre ' else '✋ Ya no vaya a ' end || k.place,
         case k.why
           when 'otro' then 'Ya no vaya a ' || k.place || ': va otra persona.' || case when w.who is null then coalesce(' Lo cambió ' || k.by_name || '.', '') else '' end
           -- Quien cubría ya estaba ahí cuando mandaron a otro (su llegada entró tarde): no recibió ni inició turno.
           when 'cubria' then 'Ya no vaya a ' || k.place || ': ya llegó ' || coalesce(k.by_name, 'otra persona') || '. Usted queda libre.'
           when 'llego' then case when k.arrived then coalesce(k.by_name, 'Otro guarda') || case when k.took then ' recibió ' else ' inició turno en ' end || k.place
                                  else 'Ya no vaya a ' || k.place || ': ' || coalesce(k.by_name, 'otro guarda') || case when k.took then ' recibió el puesto' else ' inició turno' end end
                             || ' a las ' || private.hora(k.company_id, coalesce(k.took_at, k.off_at)) || '. Usted queda libre.'
           when 'sitio' then case when k.arrived then 'Usted ya no cubre ' else 'Ya no vaya a ' end || k.place || ': usted ya no tiene asignado el sitio ' || k.site || '.'
           when 'apagado' then case when k.arrived then 'Usted ya no cubre ' else 'Ya no vaya a ' end || k.place || ': el sitio ' || k.site || ' fue desactivado.'
           else 'Ya no vaya a ' || k.place || ': el turno que iba a cubrir terminó o fue cancelado.' end
         || coalesce(' Llame a ' || w.who || ' para nuevas instrucciones.', ''),
         w.who, k.off_at
    from (
      select e.covered_by, e.company_id, st.name as site, coalesce(sp.name, st.name) as place,
             exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) as arrived,
             coalesce(f.happened_at, n.happened_at, least(now(), sh.ends_at)) as off_at,
             coalesce(f.actor_name, n.actor_name) as by_name,
             -- La hora que se dice es la del toque de quien recibió, aunque su teléfono la haya enviado después.
             h.id is not null as took, coalesce(h.happened_at, h.created_at, v.happened_at, v.created_at) as took_at,
             case when f.id is not null and f.end_cause = 'sin_sitio' then 'sitio'
                  when f.id is not null and f.end_cause = 'sitio_apagado' then 'apagado'
                  when f.id is not null and f.actor_id is not distinct from e.covered_by then null
                  when f.id is not null and h.id is null and exists (select 1 from public.shift_events a where a.event = 'covered'
                                                                        and a.shift_id = e.shift_id and a.covered_by = f.actor_id) then 'cubria'
                  when f.id is not null then 'llego'
                  -- Ya había llegado y nadie terminó su cobertura: sigue cubriendo.
                  when exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then null
                  when n.id is not null then 'otro'
                  when sh.cancelled or sh.ends_at <= now() then 'turno' end as why
        from public.shift_events e
        join public.shifts sh on sh.id = e.shift_id
        cross join lateral private.cover_place(e.id) l
        join public.sites st on st.id = l.site_id
        left join public.site_posts sp on sp.id = l.post_id
        left join lateral (select x.* from public.shift_events x where x.event = 'cover_ended' and x.ref_id = e.id limit 1) f on true
        left join lateral (select x.* from public.post_handovers x where x.post_id = l.post_id and x.actor_id = f.actor_id
                              and x.kind = 'reception' and x.created_at <= f.happened_at order by x.created_at desc limit 1) h on true
        left join lateral (select x.* from public.shift_verifications x where x.site_id = l.site_id and x.guard_id = f.actor_id
                              and x.created_at <= f.happened_at order by x.created_at desc limit 1) v on h.id is null
        left join lateral (select x.* from public.shift_events x where x.event = 'covered' and x.shift_id = e.shift_id and x.happened_at > e.happened_at
                            order by x.happened_at limit 1) n on true
       where e.id = p_event and e.event = 'covered') k
    cross join lateral (select private.cover_off_who(k.covered_by) as who) w
   where k.why is not null
$function$;

CREATE OR REPLACE FUNCTION private.cover_not_yours(p_user uuid, p_shift uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh public.shifts%rowtype;
  st public.sites%rowtype;
  mine public.shift_events%rowtype;
  last public.shift_events%rowtype;
  fin public.shift_events%rowtype;
  v_role text := (select p.role::text from public.profiles p where p.id = p_user);
  v_place text;
  l record;
  v_why text;
  v_lost boolean;  -- el sitio ya no es suyo o está apagado: volver a tocar "Voy a cubrir" no le va a servir
begin
  select * into sh from public.shifts where id = p_shift;
  select e.* into mine from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = p_user
   order by e.happened_at desc limit 1;
  -- El lugar es el suyo: donde llegó o adonde iba. Si nunca lo mandaron, el que dice el turno.
  select * into l from private.cover_place(mine.id);
  select * into st from public.sites where id = coalesce(l.site_id, sh.site_id);
  v_place := coalesce((select sp.name from public.site_posts sp where sp.id = case when mine.id is null then private.shift_post(p_shift) else l.post_id end), 'ese puesto') || ', ' || st.name;
  if mine.id is null then
    v_why := 'Nadie lo mandó a cubrirlo.';
  else
    select e.* into last from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
    select e.* into fin from public.shift_events e where e.event = 'cover_ended' and e.ref_id = mine.id limit 1;
    -- "Se lo quitaron" lo dice el hecho, no la falta de asignación: a quien mandaron desde otro sitio nunca se la dieron.
    v_lost := not st.active or coalesce(fin.end_cause = 'sin_sitio', false) and not case v_role
      when 'guard' then exists (select 1 from public.guard_sites g where g.guard_id = p_user and g.site_id = st.id and g.active)
      when 'supervisor' then exists (select 1 from public.supervisor_sites g where g.supervisor_id = p_user and g.site_id = st.id)
      else true end;
    v_why := case
      when not st.active then 'El sitio ' || st.name || ' fue desactivado: ya no hay que cubrir ' || v_place || '.'
      when v_lost then 'Usted ya no tiene asignado el sitio ' || st.name || ': ya no le toca cubrir ' || v_place || '.'
      when last.id <> mine.id and private.cover_open(last.id)
        then 'Ahora ' || (select coalesce(sp.name, 'ese puesto') || ', ' || z.name from private.cover_place(last.id) y join public.sites z on z.id = y.site_id
                                 left join public.site_posts sp on sp.id = y.post_id) || ' le toca a ' || coalesce(last.covered_by_name, 'otra persona') || ': usted ya no tiene que ir.'
      when sh.cancelled and (fin.id is null or coalesce(sh.notes, '') not like 'Cobertura:%') then 'La administración canceló el turno de ' || v_place || ': ya no hay que cubrirlo.'
      when fin.actor_id = p_user then 'Usted dejó de cubrir ' || v_place || ' a las ' || private.hora(st.company_id, fin.happened_at) || '.'
      when fin.id is not null then 'Su cobertura de ' || v_place || ' terminó a las ' || private.hora(st.company_id, fin.happened_at) || ': ya no le toca ir.'
      else 'Ya no le toca cubrir ' || v_place || '.' end;
  end if;
  return 'Usted no está cubriendo este turno. ' || v_why || ' ' || private.cover_what_now(p_user, v_lost);
end $function$;

CREATE OR REPLACE FUNCTION private.alert_who_goes(a alerts, p_from alerts, p_same boolean)
 RETURNS alerts
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c record;  -- lo que ya la terminó
  w record;  -- quien va
  b record;  -- quien no cumplió
  v_waits boolean;
begin
  -- Lo que pasó desde que nació y la termina, aunque haya pasado con ella cerrada. Cada hecho lo juzga la misma función que cierra la abierta.
  -- Si pasó más de uno, la resolvió el mismo que en la abierta: el primero que la terminó. Quien solo llegó a cubrir, sin que faltara un guarda
  -- en ese turno, no deja falta por decidir: si después alguien recibe el puesto, fue ese ("firme").
  if p_same and a.attend_state is null then
    select q.* into c from (
      select e.id as event_id, e.shift_id, e.covered_by as user_id, e.covered_by_name as name, 'llegó a cubrir' as did, l.created_at as at,
             coalesce(s.notes, '') not like 'Cobertura:%' and s.guard_id is distinct from l.actor_id as firme
        from public.shift_events l
        join public.shift_events e on e.id = l.ref_id and e.event = 'covered'
        join public.shifts s on s.id = e.shift_id
       where l.event = 'cover_arrived' and l.company_id = a.company_id and l.created_at > a.created_at
         and private.cover_at_post(e.id, a.site_id, a.post_id) and private.cover_ends(a, a.post_id, s.guard_id)
      union all
      -- Un guarda relevó a quien cubría o venía a cubrir (private.cover_release).
      select null, null, l.actor_id, l.actor_name, 'relevó a ' || coalesce(e.covered_by_name, 'quien cubría'), l.created_at,
             coalesce(s.notes, '') not like 'Cobertura:%' and s.guard_id is distinct from e.covered_by
        from public.shift_events l
        join public.shift_events e on e.id = l.ref_id and e.event = 'covered' and e.cover_kind in ('supervisor', 'admin')
        join public.shifts s on s.id = e.shift_id
       where l.event = 'cover_ended' and l.actor_role = 'guard' and l.actor_id <> e.covered_by and l.company_id = a.company_id and l.created_at > a.created_at
         and private.cover_at_post(e.id, a.site_id, a.post_id) and private.cover_ends(a, a.post_id, s.guard_id)
      union all
      select null, null, h.actor_id, pr.full_name, case h.kind when 'delivery' then 'entregó el puesto' else 'recibió el puesto' end, h.created_at, true
        from public.post_handovers h join public.profiles pr on pr.id = h.actor_id
       where h.post_id = a.post_id and h.created_at > a.created_at and private.handover_ends(a, h)
      union all
      select null, null, pr.id, pr.full_name, 'inició turno', i.at, true
        from public.profiles pr
        cross join lateral (select v.created_at as at, coalesce(v.happened_at, v.created_at) as happened from public.shift_verifications v
                             where v.guard_id = pr.id and v.site_id = a.site_id and v.kind = 'shift_start' and v.created_at > a.created_at
                            union all
                            select h.created_at, coalesce(h.happened_at, h.created_at) from public.post_handovers h
                             where h.actor_id = pr.id and h.site_id = a.site_id and h.kind = 'reception' and h.created_at > a.created_at
                            union all
                            select m.arrived_at, m.arrived_at from public.arrival_marks m
                             where m.guard_id = pr.id and m.site_id = a.site_id and m.arrived_at > a.created_at) i
       where pr.id = a.guard_id and private.start_ends(a, pr.id, a.site_id, i.happened)
      union all
      -- "Falta un guarda": la cuenta de los que faltan la lleva private.post_short_tick; sin renglón, ya están todos.
      select null, null, g.guard_id, pr.full_name, 'completó el puesto', g.since, true
        from private.post_people(a.post_id) g join public.profiles pr on pr.id = g.guard_id
       where a.kind = 'puesto_incompleto' and g.counts and not exists (select 1 from private.post_short x where x.post_id = a.post_id)
    ) q
    -- Dice que el puesto está vacío, vacío sigue y ninguna otra alerta abierta lo dice: lo de antes no la terminó. Suena.
     where not (private.case_post_empty(a) and exists (select 1 from private.post_empty(a.post_id) v where v.reason is not null)
                and not exists (select 1 from private.post_empty_cases(a.post_id) o where o.id <> a.id))
     order by q.firme desc, q.at, q.event_id nulls last limit 1;
    if c.user_id is not null then
      a.attend_state := 'cumplido'; a.attend_how := case when c.event_id is not null then 'cubre' end; a.attend_by := c.user_id; a.attend_name := c.name;
      a.attend_since := now(); a.attend_note := c.did;
      a.cover_state := 'cubierto'; a.cover_event := c.event_id; a.cover_shift := c.shift_id; a.cover_by := c.user_id; a.cover_name := c.name;
      return a;
    end if;
  end if;
  select o.*, s.guard_id into w from private.post_on_way(a.site_id, a.post_id) o join public.shifts s on s.id = o.shift_id order by o.late, o.deadline limit 1;
  -- Sin dato (un tipo sin su renglón) no es "sí": la alerta suena.
  v_waits := p_from.attend_how is not distinct from 'cubre'
          or coalesce(p_same and (private.case_needs_guard(p_from) or w.user_id is not null and private.cover_ends(p_from, p_from.post_id, w.guard_id)), false);
  -- La vez de correr la hora también queda en el envío: se pudo gastar cuando no había alerta, o con la anterior cerrada.
  if w.event_id is not null and (v_waits or private.cover_ends(a, a.post_id, w.guard_id)) then
    a.attend_moved := a.attend_moved or exists (select 1 from public.shift_cover_eta t where t.event_id = w.event_id and t.moved_at is not null);
  end if;
  if not v_waits or a.attend_state is not null then return a; end if;
  if w.event_id is not null and not w.late then
    a.attend_state := 'en_camino'; a.attend_how := 'cubre'; a.attend_by := w.user_id; a.attend_name := w.name; a.attend_eta := w.deadline;
    a.attend_since := now(); a.cover_state := 'en_camino'; a.cover_event := w.event_id; a.cover_shift := w.shift_id;
    a.cover_by := w.user_id; a.cover_name := w.name; a.cover_eta := w.deadline; a.cover_since := now();
  elsif p_same then
    select x.* into b from private.post_broken(a.site_id, a.post_id, p_from.created_at) x;
    if b.event_id is not null then
      a.attend_state := 'tarde'; a.attend_how := 'cubre'; a.attend_by := b.user_id; a.attend_name := b.name; a.attend_eta := b.till;
      a.cover_state := 'tarde'; a.cover_event := b.event_id; a.cover_by := b.user_id; a.cover_name := b.name;
      a.cover_shift := (select e.shift_id from public.shift_events e where e.id = b.event_id);
    end if;
  end if;
  return a;
end $function$;

CREATE OR REPLACE FUNCTION private.post_no_shift(p_post uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
                  where sp.id = p_post and sp.active and sp.guards_required > 0 and sp.created_at <= p_at
                    and not exists (select 1 from public.shifts sh where sh.site_id = sp.site_id and not sh.cancelled
                                       and (sh.post_id is null or sh.post_id = sp.id) and sh.starts_at <= p_at and sh.ends_at > p_at)
                    and not exists (select 1 from public.post_handovers h where h.post_id = sp.id and h.kind in ('reception', 'delivery'))
                    and not exists (select 1 from public.shift_events e where e.site_id = sp.site_id and e.event = 'cover_arrived'
                                       and (select l.post_id from private.cover_place(e.ref_id) l) = sp.id))
$function$;

CREATE OR REPLACE FUNCTION private.guard_covering(p_guard uuid, p_site uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('shift_id', sh.id, 'site_id', l.site_id, 'site_name', st.name,
                            'for_name', case when sh.guard_id = e.covered_by then null else p.full_name end,
                            'since', e.cover_from, 'ends_at', sh.ends_at,
                            'needs_arrival', e.needs_arrival,
                            'arrived_at', (select a.happened_at from public.shift_events a
                                            where a.event = 'cover_arrived' and a.ref_id = e.id limit 1),
                            'deadline', private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes),
                            'moved', private.cover_moved(e.id), 'next', private.cover_next(e.id), 'max_minutes', c.cover_arrival_minutes)
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false)
    cross join lateral private.cover_place(e.id) l
    join public.sites st on st.id = l.site_id
    join public.companies c on c.id = sh.company_id
    left join public.profiles p on p.id = sh.guard_id
   where e.event = 'covered' and e.covered_by = p_guard
     and (p_site is null or l.site_id = p_site)
     and sh.ends_at > now() and (e.needs_arrival or now() >= e.cover_from)
     and not exists (select 1 from public.shift_events e2
                      where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id and e2.happened_at > e.happened_at)
   order by e.cover_from desc
   limit 1
$function$;

CREATE OR REPLACE FUNCTION private.guard_turn_site(p_guard uuid, p_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    -- El turno que se hizo a su nombre para cubrir: si ya llegó, el sitio donde está cubriendo.
    (select coalesce((select l.site_id from public.shift_events e cross join lateral private.cover_place(e.id) l
                       where e.event = 'covered' and e.shift_id = sh.id and e.covered_by = p_guard and private.cover_open(e.id)
                       order by e.happened_at desc limit 1), sh.site_id)
       from public.shifts sh
      where sh.guard_id = p_guard and not coalesce(sh.cancelled, false)
        and p_at between sh.starts_at - interval '30 minutes' and sh.ends_at + interval '30 minutes'
      order by (p_at between sh.starts_at and sh.ends_at) desc, sh.starts_at
      limit 1),
    (select (select l.site_id from private.cover_place(e.id) l) from public.shift_events e
       join public.shifts sh on sh.id = e.shift_id
      where e.event = 'covered' and e.covered_by = p_guard
        and p_at between coalesce(e.cover_from, sh.starts_at) and sh.ends_at + interval '30 minutes'
      order by e.happened_at desc
      limit 1),
    (select (d ->> 'site_id')::uuid
       from (select private.guard_duty_now(p_guard) as d) x
      where d is not null and coalesce((d ->> 'stale')::boolean, false) = false
        and p_at > now() - interval '15 minutes'))
$function$;

CREATE OR REPLACE FUNCTION public.guard_place(p_guard uuid, p_site uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  l record;
  t record;
  s record;
  u private.guard_track%rowtype;   -- la última
  b private.guard_track%rowtype;   -- la última con ubicación y que no es falsa
  h record;
  z record;
  n record;
  v_company uuid;
  v_beat timestamptz;
  v_over timestamptz;
  v_silent boolean;
  v_last text;
  v_before text;
begin
  if not private.can_see_rounds(p_site) then raise exception 'no autorizado' using errcode = '42501'; end if;
  select x.company_id, x.lat, x.lng, x.radius_m into s from public.sites x where x.id = p_site;
  if not private.module_on(s.company_id, 'ubicacion') then return jsonb_build_object('estado', 'apagado'); end if;
  select * into l from private.track_limits();
  select * into t from private.track_turn(p_guard, now());
  -- Aquí no recibió: tiene el puesto de otro sitio, o ninguno. Puede estar cubriendo este sin haberlo recibido.
  if t.site_id is distinct from p_site then
    return jsonb_build_object('estado', case when exists (
      select 1 from public.shift_events e join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
       where e.event = 'covered' and e.covered_by = p_guard and private.cover_open(e.id)
         and (select pl.site_id from private.cover_place(e.id) pl) = p_site) then 'cubre' else 'fuera_de_turno' end);
  end if;

  select * into u from private.guard_track g where g.reception_id = t.reception_id and (t.until is null or g.happened_at < t.until)
   order by g.happened_at desc, g.received_at desc limit 1;
  select * into b from private.guard_track g
   where g.reception_id = t.reception_id and (t.until is null or g.happened_at < t.until) and g.lat is not null and not g.is_mocked
   order by g.happened_at desc, g.received_at desc limit 1;
  select p.last_beat_at into v_beat from public.guard_presence p where p.guard_id = p_guard and p.site_id = p_site and p.last_beat_at >= t.since;
  if t.shift_end <= now() and v_beat > coalesce(u.happened_at, '-infinity') + make_interval(secs => l.lag_s) then v_over := t.shift_end; end if;

  if u.id is null then
    select x.accepted_at into n from private.guard_track_notice x where x.guard_id = p_guard and x.version = l.notice_version;
    return jsonb_strip_nulls(jsonb_build_object(
      'estado', case when not found then 'sin_version' when n.accepted_at is null then 'sin_aviso' else 'sin_lecturas' end,
      'frase', case when v_over is not null then private.place_advice(s.company_id, v_over, false, null, false, null, null, null, null, null) end));
  end if;

  v_silent := now() - greatest(v_beat, u.received_at, t.since) >= (select make_interval(secs => r.orange_s) from private.presence_rule('silent', p_site) r);
  v_before := case when b.id is not null then private.track_side(private.photo_distance(b.lat, b.lng, s.lat, s.lng), s.radius_m, b.accuracy_m, false) end;
  v_last := case when u.is_mocked then 'falsa' when u.lat is null then 'sin' else v_before end;
  select * into h from private.track_heading(t.reception_id);
  select * into z from private.zone_quality(p_site, b.lat, b.lng, coalesce(u.carrier, b.carrier));

  return jsonb_build_object(
    'estado', 'ok',
    'ultima', jsonb_build_object('a', u.happened_at, 'llego', u.received_at,
      'tarde', u.received_at - u.happened_at > make_interval(secs => l.late_s), 'falsa', u.is_mocked, 'ubico', u.lat is not null),
    'lugar', case when b.id is not null then jsonb_build_object('a', b.happened_at, 'lat', b.lat, 'lng', b.lng, 'margen', round(b.accuracy_m),
      'lado', v_before, 'floja', b.accuracy_m > l.weak_m) end,
    'antes', coalesce((
      select jsonb_agg(jsonb_build_object('a', g.happened_at, 'lat', g.lat, 'lng', g.lng, 'margen', round(g.accuracy_m)) order by g.happened_at)
        from private.guard_track g
       where g.reception_id = t.reception_id and g.lat is not null and not g.is_mocked and g.accuracy_m <= l.weak_m
         and g.happened_at < b.happened_at and g.happened_at >= b.happened_at - make_interval(secs => l.before_s)), '[]'::jsonb),
    'rumbo', round(h.degrees), 'hacia', h.toward,
    'internet', jsonb_build_object('estado', u.net, 'barras', u.net_bars, 'compania', u.carrier),
    'apagados', coalesce((
      -- Cada rato seguido con el internet apagado a mano, con sus horas. El último sigue abierto si no hay lectura después.
      select jsonb_agg(jsonb_build_object('de', y.de, 'a', y.a) order by y.de)
        from (select min(x.happened_at) as de, max(x.sigue) as a
                from (select g.happened_at, g.net, lead(g.happened_at) over w as sigue,
                             count(*) filter (where g.net <> 'apagado') over w as tramo
                        from private.guard_track g where g.reception_id = t.reception_id and (t.until is null or g.happened_at < t.until)
                      window w as (order by g.happened_at, g.id)) x
               where x.net = 'apagado' group by x.tramo) y
       where y.a is not null), '[]'::jsonb),
    'zona', jsonb_build_object('gps', z.gps, 'internet', z.net),
    'frase', private.place_advice(s.company_id, v_over, v_silent, v_last, u.accuracy_m > l.weak_m, v_before, b.happened_at, z.gps, z.net, u.net));
end $function$;

CREATE OR REPLACE FUNCTION private.patrol_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_site record;
  v_scanned int;
  v_total int;
  v_missing text;
  v_complete boolean;
  v_prev text;
  v_when text;
  v_zone text;
  v_by text;
  v_relay text;
  v_silent uuid;
  v_created int := 0;
  v_missed int := 0;
  v_cancelled int := 0;
  v_held int := 0;
  v_n int;
begin
  -- Rondas abiertas de sitios apagados o sin guarda de turno: se cancelan sin alerta.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and private.module_on(st.company_id, 'rondas'))
          or (not exists (select 1 from private.photo_duty(pr.site_id))
              -- Nadie tiene puesto. Si el último de cada uno lo entregó, se cancela (como siempre). Si lo sacaron o se fue, la ronda sigue y avisa.
              and not exists (select 1 from public.site_posts sp cross join lateral private.post_last_out(sp.id, false) u
                               where sp.site_id = pr.site_id and sp.active and u.why <> 'delivered')));
  get diagnostics v_cancelled = row_count;
  -- Rondas de zona: sitio apagado, zonas apagadas, puesto quitado, o puesto sin nadie hace 15 min (sin alerta de
  -- ronda: ya existe la de "Puesto sin guarda"). Los 15 min evitan cancelar en el hueco entre entrega y recibo.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is not null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and ps.by_zone
                        and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from public.site_posts sp where sp.id = pr.post_id and sp.active)
          or (not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
              and not exists (select 1 from public.post_handovers h
                               where h.post_id = pr.post_id and h.created_at > now() - interval '15 minutes')));
  get diagnostics v_n = row_count;
  v_cancelled := v_cancelled + v_n;
  -- Quien cubre o recibió el puesto queda a cargo (la alerta va a quien lo tiene al vencer).
  update public.patrol_rounds pr
     set guard_id = (select x.person_id from private.patrol_people(pr.site_id, pr.post_id) x order by x.since desc limit 1)
   where pr.status = 'pending' and pr.post_id is not null
     and exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
     and not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id) x where x.person_id = pr.guard_id);

  -- Recordatorio a la mitad del plazo (una vez por ronda).
  for r in
    select id from public.patrol_rounds
     where status = 'pending' and reminded_at is null and due_at <= now()
       and now() >= due_at + (expires_at - due_at) / 2 and now() < expires_at
  loop
    perform private.patrol_notify(r.id, true);
  end loop;

  -- Vencidas (5 min de margen para escaneos que llegan tarde por falta de señal).
  for r in
    select * from public.patrol_rounds
     where status = 'pending' and expires_at + interval '5 minutes' < now()
     order by expires_at for update skip locked
  loop
    -- R10: el teléfono del guarda a cargo está "Sin señales": la ronda espera (no se suma otra alerta). Al volver,
    -- sus escaneos guardados llegan con su hora y la ronda se evalúa. Tope de 12 h para no dejarla abierta para siempre.
    select a.id into v_silent from public.alerts a
     where a.source = 'presence' and a.guard_id = r.guard_id and a.kind = 'sin_senales'
       and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
     order by a.created_at desc limit 1;
    if v_silent is not null and r.expires_at > now() - interval '12 hours' then
      if r.held_at is null then
        update public.patrol_rounds set held_at = now() where id = r.id;
        update public.alerts
           set detail = coalesce(detail || ' · ', '') || 'Ronda de ' ||
                        private.hora(r.company_id, r.due_at) ||
                        ' en espera: se revisa cuando el teléfono vuelva a reportar'
         where id = v_silent and coalesce(detail, '') not like '%Ronda de % en espera%';
      end if;
      v_held := v_held + 1;
      continue;
    end if;
    select q.total, q.total - q.faltan, q.nombres, q.completa into v_total, v_scanned, v_missing, v_complete
      from private.patrol_round_left(r.id) q;
    if v_complete then
      -- Todo llegó (p. ej. escaneos sin señal que subieron mientras esperaba): hecha, sin alerta.
      update public.patrol_rounds
         set status = 'done', closed_at = now(),
             done_at = (select max(scanned_at) from public.patrol_scans where round_id = r.id)
       where id = r.id;
      continue;
    end if;
    update public.patrol_rounds set status = 'missed', closed_at = now() where id = r.id;
    v_when := private.hora(r.company_id, r.due_at) || ' a ' ||
              private.hora(r.company_id, r.expires_at);
    v_zone := null; v_by := null; v_relay := null;
    if r.post_id is not null then
      select name into v_zone from public.site_posts where id = r.post_id;
      -- Quién escaneó qué, y si hubo relevo durante la ronda (nadie carga la culpa de otro).
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' ' || k.n, ', ' order by k.n desc) into v_by
        from (select guard_id, count(distinct point_id) n from public.patrol_scans where round_id = r.id group by guard_id) k
        left join public.profiles pr on pr.id = k.guard_id;
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' recibió ' ||
                        private.hora(r.company_id, h.created_at), ', ' order by h.created_at) into v_relay
        from public.post_handovers h left join public.profiles pr on pr.id = h.actor_id
       where h.post_id = r.post_id and h.kind = 'reception' and h.created_at between r.due_at and r.expires_at;
    end if;
    -- Dos rondas seguidas sin hacer en la misma zona: el MISMO caso sube a rojo (no se abre otro).
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and post_id is not distinct from r.post_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    -- Un solo caso abierto por guarda y sitio (y zona): cada ronda que falta se suma a él.
    perform private.patrol_missed_alert(r.id, v_scanned = 0, v_zone,
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, '') ||
            coalesce(' · escanearon: ' || v_by, '') ||
            coalesce(' · relevo: ' || v_relay, '') ||
            case when r.extended_min > 0 then ' · plazo alargado ' || r.extended_min || ' min por relevo' else '' end ||
            case when r.held_at is not null then ' · esperó a que el teléfono volviera a reportar' else '' end,
            v_prev = 'missed');
    v_missed := v_missed + 1;
    -- Al guarda a cargo: alarma "Ronda no hecha" que suena hasta que abra la app (su supervisor ya tiene la alerta).
    perform private.patrol_alarm_missed(r.id, v_when, v_scanned, v_total);
  end loop;

  -- Nuevas rondas.
  for v_site in
    select ps.site_id from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
     where ps.enabled and private.module_on(st.company_id, 'rondas')
  loop
    if private.patrol_schedule(v_site.site_id) is not null then v_created := v_created + 1; end if;
  end loop;
  return jsonb_build_object('created', v_created, 'missed', v_missed, 'cancelled', v_cancelled, 'held', v_held);
end $function$;

CREATE OR REPLACE FUNCTION private.post_empty(p_post uuid)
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
     where sh.site_id = p.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now() and private.shift_post(sh.id) = p_post
     order by sh.starts_at limit 1;
    if not found then return; end if;
  end if;

  -- ¿Pide guarda? Desde hace 5 min: el que entra a las 6:00 no tiene la roja encima a las 6:00.
  -- El turno que se cubría pide guarda hasta que termina, salvo que la administración lo haya cancelado (el de "Cobertura:" lo
  -- cancela el sistema al irse quien cubre: eso no dice que el puesto ya no necesite a nadie).
  if not (private.post_needs_guard(p_post) and private.post_needs_guard(p_post, now() - interval '5 minutes')
          or x.why = 'cover' and exists (select 1 from public.shifts sh where sh.id = x.shift and now() < sh.ends_at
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
  return next;
end $function$;
CREATE OR REPLACE FUNCTION private.cover_off_notify(p_event uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select private.push_enqueue(e.covered_by, e.company_id, 'alert', left(t.title, 120), t.body, 'cover_off:' || e.id::text,
                              jsonb_build_object('site_id', l.site_id, 'shift_id', e.shift_id), interval '12 hours')
    from public.shift_events e cross join lateral private.cover_place(e.id) l cross join lateral private.cover_off_text(e.id) t where e.id = p_event
$function$;

CREATE OR REPLACE FUNCTION public.my_cover_off_close(p_event uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not exists (select 1 from public.shift_events e where e.id = p_event and e.event = 'covered' and e.covered_by = (select auth.uid())) then
    raise exception 'Ese aviso no es suyo.' using errcode = '42501';
  end if;
  perform private.cover_lock((select l.site_id from private.cover_place(p_event) l));
  insert into public.shift_cover_eta as c (event_id, off_closed_at) values (p_event, now())
  on conflict (event_id) do update set off_closed_at = coalesce(c.off_closed_at, excluded.off_closed_at);
end $function$;

create function private.post_stay_place() returns integer language plpgsql security definer set search_path to '' as $function$
declare c record;
begin
  -- Llegó a cubrir sin que se supiera a qué puesto, y ahora private.shift_post ya lo dice: su estancia se abre desde que llegó, y cuenta ahí
  -- como hoy (regla base 3: antes de eso no se inventa ninguno). La corre el reloj de cada minuto y no quien asigna: ahí ya hay filas
  -- tomadas, y el candado de la persona va primero. Por lo mismo, anota a una persona por pasada. La que no se puede anotar suelta su
  -- candado, queda escrita en las fallas del servidor y no frena a la siguiente.
  for c in
    select e.id, e.covered_by
      from public.shift_events a
      join public.shift_events e on e.id = a.ref_id and e.event = 'covered' and e.covered_by is not null
      join public.shifts sh on sh.id = e.shift_id and sh.site_id = a.site_id and sh.ends_at > now() - interval '12 hours' and sh.starts_at < now() + interval '12 hours'
     where a.event = 'cover_arrived'
       and not exists (select 1 from public.post_stays s where s.cover_event = e.id) and private.shift_post(sh.id) is not null
     order by a.created_at, e.id
  loop
    begin
      perform private.post_person_lock(c.covered_by);
      perform private.post_stay_open(null, c.id);
      if not exists (select 1 from public.post_stays s where s.cover_event = c.id) then raise exception 'no quedó anotada'; end if;
      return 1;
    exception when others then
      perform private.server_error('cover_arrival_tick', 'puesto de la cobertura ' || c.id::text || ': ' || sqlerrm);
    end;
  end loop;
  return 0;
end $function$;
revoke all on function private.post_stay_place() from public, anon, authenticated, service_role;
CREATE OR REPLACE FUNCTION private.cover_arrival_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_n int := private.post_stay_place();
begin
  for r in
    select e.id, e.site_id
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and (sh.cancelled or sh.ends_at <= now())
     where e.event = 'covered' and e.needs_arrival and e.happened_at > now() - interval '24 hours'
       and not exists (select 1 from public.shift_events ar where ar.event = 'cover_arrived' and ar.ref_id = e.id)
       -- Se le avisa una sola vez: el que ya tiene su aviso no se vuelve a mirar cada minuto.
       and not exists (select 1 from public.push_outbox o where o.dedupe_key = 'cover_off:' || e.id::text)
       and private.cover_open(e.id)
  loop
    begin
      perform private.cover_off_notify(r.id);
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('cover_arrival_tick', 'aviso de sitio ' || r.site_id::text || ': ' || sqlerrm);
    end;
  end loop;
  return v_n;
end $function$;

-- Lo anterior al 26 dic (cuando se empezó a guardar): se carga con la misma función que lo escribe, para que nadie falte por ser viejo.
select private.post_stay_open(h.id, null) from public.post_handovers h
 where h.kind = 'reception' and h.actor_id is not null and h.post_id is not null and not exists (select 1 from public.post_stays s where s.reception_id = h.id) order by h.created_at, h.id;
select private.post_stay_open(null, a.ref_id) from public.shift_events a
 where a.event = 'cover_arrived' and a.ref_id is not null and not exists (select 1 from public.post_stays s where s.cover_event = a.ref_id) order by a.created_at, a.id;
revoke all on function private.photo_duty(uuid) from public, anon, authenticated, service_role;
