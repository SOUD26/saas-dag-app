-- Ningún reloj saca a nadie del puesto (regla base 27, falla 70). Paso 1 de 2: cambia la regla. Diseño: docs/disenos/ningun-reloj-saca-del-puesto.md.
-- No escribe datos ni toma ninguna tabla. Las que otras usan se reemplazan con los mismos campos, por si alguien las está usando.
-- barrera: quita líneas de private.post_release_tick: era quien sacaba del puesto; se borra en el paso 2.
-- barrera: quita líneas de private.post_stay_expire: sacaba a quien cubre a las 12 horas; se borra en el paso 2.
-- barrera: quita líneas de private.post_people: las 14 horas y los 3 días sacaban a quien seguía ahí; ausente es ahora 30 minutos sin aparecer después de su hora de salida.
-- barrera: quita líneas de private.guard_turn_site: de qué sitio es un reporte lo contesta la estancia que tenía a esa hora, no si la recepción estaba vencida.
-- barrera: quita líneas de private.guard_covering: a quien ya llegó no lo quita la hora del turno, sino que termine su cobertura.
-- barrera: quita líneas de private.beat_settle: solo cambia el comentario; el teléfono de quien cubre también sigue reportando.
-- barrera: quita líneas de private.relief_check: el relevo que no llega se sigue diciendo pasados los 3 días.
-- barrera: quita líneas de private.guard_duty: el turno se sigue mostrando pasadas 24 horas de su final, mientras tenga el puesto.
-- barrera: quita líneas de private.trg_site_post_deactivate: un puesto con un turno abierto no se apaga, aunque su guarda esté ausente.
-- barrera: quita líneas de private.post_stay_over: a quien cubre no lo sacan 12 horas de reloj, sino irse o que lo releven.
-- barrera: quita líneas de private.my_covers: las 12 horas quedan solo para quien no ha llegado.
-- barrera: quita líneas de private.cover_release: las 12 horas quedan solo para quien no ha llegado.
-- barrera: quita líneas de private.cover_end_without_site: las 12 horas quedan solo para quien no ha llegado.
-- barrera: quita líneas de private.cover_left_check: además del supervisor cierra al guarda enviado que se fue; por eso va uno por uno.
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
                      and (x.post_id is null or x.post_id = p_post) and x.starts_at <= now() and x.ends_at > now()) as in_shift,
           (select x.ends_at from public.shifts x
             where x.guard_id = o.guard_id and x.site_id = o.site_id and not x.cancelled
               and (x.post_id is null or x.post_id = p_post) and x.ends_at <= now() and x.ends_at > o.held_since
             order by x.ends_at desc limit 1) as shift_end,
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

create function private.post_absent_tick() returns integer language plpgsql security definer set search_path to '' as $function$
declare
  p record;
  o record;
  v_name text;
  v_note text;
  v_n int := 0;
begin
  -- Quien ya cumplió su horario y lleva 30 min sin aparecer: su puesto figura sin guarda y su turno sigue abierto (regla base 27). Aquí solo queda
  -- escrito, una vez por ausencia, y su "Guarda fuera del puesto" cierra su cuenta. Nadie sale del puesto por un reloj.
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active
  loop
    for o in select * from private.post_people(p.id) pg where pg.stale loop
      -- Con el puesto en la mano y volviendo a mirar (K1). Si alguien lo está tocando, en la siguiente pasada (K5).
      continue when not private.posts_lock(array[p.id], false);
      continue when not exists (select 1 from private.post_people(p.id) pg where pg.reception_id = o.reception_id and pg.stale);
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_note := coalesce(v_name, 'El guarda') || ' debía salir a las ' || private.hora(p.company_id, o.ends_at) || ', no entregó y '
                || private.gone_text(p.company_id, o.outside, o.gone_since) || '. El puesto queda sin guarda y su turno sigue abierto.';
      insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
      values (md5(o.reception_id::text || '|ausente|' || extract(epoch from o.gone_since)::text)::uuid,
              p.company_id, p.site_id, p.id, null, 'Sistema', null, 'relevo', p.name || ': ' || v_note, now())
      on conflict (id) do nothing;
      if not found then continue; end if;
      v_n := v_n + 1;
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_note
        from public.alerts a
       where a.source in ('relief', 'late_start') and a.site_id = p.site_id and a.post_id = p.id and private.relief_case_open(a)
         and (private.case_post_empty(a) or a.source = 'relief' and a.guard_id = o.guard_id);
      perform private.outside_to_case(o.guard_id, p.site_id, null, v_note);
    end loop;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.shift_rules_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_loc int; v_tmp int; v_end jsonb; v_short int; v_rel int; v_noshift int;
begin
  v_loc := private.shift_location_tick();
  v_tmp := private.temp_assign_tick();
  v_end := private.shift_end_tick();
  v_short := private.post_short_tick();
  v_rel := private.post_absent_tick();
  v_noshift := private.post_no_shift_tick();
  return jsonb_build_object('ubicacion', v_loc, 'temporales', v_tmp, 'fin_de_turno', v_end,
                            'falta_guarda', v_short, 'ausentes', v_rel, 'sin_turno', v_noshift);
end $function$;
-- Las dos que sobran se borran en el paso 2. Hasta entonces, un reloj que venía a la mitad con su texto viejo todavía las llama, y ya no sacan a nadie.
CREATE OR REPLACE FUNCTION private.post_release_tick()
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select private.post_absent_tick() $function$;
CREATE OR REPLACE FUNCTION private.post_stay_expire(p_at timestamp with time zone)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ $function$;

CREATE OR REPLACE FUNCTION private.guard_turn_site(p_guard uuid, p_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    -- El puesto que tiene, o el que cubre desde que llegó, sin importar cuántas horas lleve ni si a esa hora figuraba ausente: con esos
    -- reportes se sabe si sigue ahí. Si a la vez tiene uno recibido y cubre otro, el recibido.
    (select s.site_id from public.post_stays s
      where s.guard_id = p_guard and p_at >= s.since and (s.ended_at is null or p_at < s.ended_at)
      order by (s.reception_id is not null) desc, s.since desc limit 1),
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
      limit 1))
$function$;

-- El teléfono de quien llegó a cubrir y no ha recibido sigue reportando: si calla porque se lo pedimos, parece que se fue.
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
                            'moved', private.cover_moved(e.id), 'next', private.cover_next(e.id), 'max_minutes', c.cover_arrival_minutes,
                            -- Llegó y sigue a cargo sin haber recibido: su teléfono reporta hasta que lo releven o se vaya, termine o no el turno.
                            'here', k.id is not null)
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id
    left join public.post_stays k on k.cover_event = e.id and k.ended_at is null
    cross join lateral private.cover_place(e.id) l
    join public.sites st on st.id = l.site_id
    join public.companies c on c.id = sh.company_id
    left join public.profiles p on p.id = sh.guard_id
   where e.event = 'covered' and e.covered_by = p_guard
     and (p_site is null or l.site_id = p_site)
     and (k.id is not null
          or not coalesce(sh.cancelled, false) and sh.ends_at > now() and (e.needs_arrival or now() >= e.cover_from)
             and not exists (select 1 from public.shift_events e2
                              where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id and e2.happened_at > e.happened_at))
   order by e.cover_from desc
   limit 1
$function$;

CREATE OR REPLACE FUNCTION private.beat_settle(p_id uuid, p_live boolean, p_late boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  b public.guard_beats%rowtype;
  gp public.guard_presence%rowtype;
  v_phone text;
begin
  select * into b from public.guard_beats where id = p_id;
  if p_live then
    perform private.cover_arrive_lock(b.guard_id, null);
    -- De quién es el turno se decide aquí, con la fila tomada. Lo que se preguntó antes solo sirvió para no guardar un latido ajeno.
    perform 1 from private.guard_duty_phone where guard_id = b.guard_id for update;
    v_phone := private.duty_phone_says(b.guard_id, b.phone_key, b.inside_site);
    if v_phone <> 'mine' then
      v_phone := private.duty_phone_check(b.guard_id, b.phone_key, b.inside_site);
      if v_phone = 'other_phone' then
        return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                                  'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = b.guard_id));
      end if;
    end if;
    select * into gp from public.guard_presence where guard_id = b.guard_id and happened_at = b.happened_at;
    if found then  -- solo si sigue siendo el último: un latido atrasado no marca la llegada
      perform private.cover_auto_arrive(b.guard_id, b.happened_at, gp.lat, gp.lng, b.accuracy_m, b.is_mocked, false, p_late);
    end if;
  end if;
  update public.guard_beats set settled = true where id = b.id and not settled;
  if not found then return null; end if;
  if p_live then
    begin perform private.presence_check(b.guard_id);
    exception when others then perform private.server_error('presence_check', sqlerrm); end;
    if b.phone_key is not null and b.perms <> '{}'::jsonb then
      update public.company_phones f set ready = b.perms, ready_at = now(), last_seen_at = now()
       where f.company_id = b.company_id and f.phone_key = b.phone_key;
    end if;
  end if;
  perform private.location_flag(b.company_id, b.site_id, b.guard_id, 'guard', 'latido', b.accuracy_m, b.is_mocked, b.happened_at);
  if b.slept_s is not null then
    perform private.phone_sleep_check(b.guard_id, b.company_id, b.site_id, b.happened_at, b.slept_s, b.battery_pct, b.perms);
  end if;
  if not p_live then return null; end if;
  -- 'missing': qué le falta al teléfono, para que la pantalla del guarda lo diga con las mismas palabras del tablero.
  -- 'on_post': ¿este teléfono debe seguir reportando? Sí con un puesto recibido (la misma regla del tablero, private.guard_duty_now), en
  -- camino a cubrir, o cubriendo desde que llegó y hasta que termine su cobertura. Si el puesto ya es de otro (relevo en otro
  -- teléfono, turno cerrado desde la web) y la app está cerrada, con esto se apaga solo: fuera del turno el
  -- teléfono no sigue leyendo ni mandando la ubicación. (El horario ±30 min sigue contando para guardar el latido.)
  return jsonb_build_object('ok', true, 'stored', true, 'taken_over', v_phone = 'taken_over',
                            'missing', to_jsonb(private.guard_perms_missing(b.perms)),
                            'on_post', private.guard_duty_now(b.guard_id) is not null or exists (select 1 from private.cover_on_way(b.guard_id))
                                       or coalesce((private.guard_covering(b.guard_id) ->> 'here')::boolean, false));
end $function$;

CREATE OR REPLACE FUNCTION private.guard_duty_now(p_guard uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when h.post_id is null then null
    else jsonb_build_object('post_id', h.post_id, 'site_id', h.site_id, 'since', h.since,
                            -- El teléfono suelta el turno: ausente, y su propio teléfono lo reportó afuera. Callado no basta (regla base 27).
                            'stale', h.stale, 'let_go', h.stale and h.outside,
                            'shift_state', private.shift_state(private.shift_for(p_guard, h.site_id, now())) ->> 'state')
  end
  from (select 1) o
  left join lateral (
    select sp.id as post_id, gs.site_id, x.since, x.stale, x.outside
      from public.guard_sites gs
      join public.sites s on s.id = gs.site_id and s.active
      join public.site_posts sp on sp.site_id = s.id and sp.active
      cross join lateral private.post_people(sp.id) x
     where gs.guard_id = p_guard and gs.active and x.guard_id = p_guard and x.reception_id is not null
     order by x.since desc
     limit 1) h on true
$function$;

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

CREATE OR REPLACE FUNCTION private.shift_end_close()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
          and not private.case_missing_guard(a, new.actor_id) then
      -- Recibió a tiempo, pero su aviso entró tarde (estaba sin señal): el relevo fue a tiempo y no hay falta que decidir,
      -- aunque el caso ya lo tuviera el administrador. La hora ya viene comprobada (private.entry_at); si no se pudo comprobar, es la de llegada.
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Resuelta: ' || v_who || ' recibió el puesto a las ' || private.hora(a.company_id, coalesce(new.happened_at, new.created_at))
                           || ', pero su teléfono no tenía señal y el aviso entró tarde. El relevo fue a tiempo: no hay falta que decidir.'
       where id = a.id;
    elsif new.kind = 'reception' then
      perform private.post_case_filled(a, v_admin, case when new.actor_id = a.guard_id then v_who || ' volvió y recibió el puesto otra vez: ya tiene guarda.' else 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda.' end,
        case when new.actor_id = a.guard_id then 'Resuelta: ' || v_who || ' volvió a su puesto.' else 'Resuelta: llegó el relevo.' end, v_who, new.actor_id);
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

CREATE OR REPLACE FUNCTION private.trg_site_post_deactivate()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if old.active and not new.active then
    if exists (select 1 from private.post_holders(old.site_id) h where h.post_id = old.id) then
      raise exception 'El puesto «%» tiene un turno abierto: primero muévalo, relévelo o cierre su turno', old.name
        using errcode = '22023';
    end if;
    update public.patrol_points set post_id = null where post_id = old.id;
    update public.patrol_rounds set status = 'cancelled', closed_at = now()
     where post_id = old.id and status = 'pending';
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION private.photo_duty(p_site uuid)
 RETURNS TABLE(guard_id uuid, since timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- A quién se le pide la foto si nadie eligió: el último que recibió un puesto del sitio y lo sigue teniendo.
  select h.guard_id, h.since from private.post_holders(p_site) h where not h.stale order by h.since desc limit 1
$function$;

CREATE OR REPLACE FUNCTION private.post_stay_over(p_post uuid, p_reception uuid, p_cover uuid, p_at timestamp with time zone)
 RETURNS TABLE(at timestamp with time zone, reason text, ref uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
  select x.at, x.reason, x.ref from (
    -- Lo TIENE hasta que se lo cierran, entrega en ese sitio o recibe cualquier puesto.
    select 1 as o, n.ended_at as at, n.reason, n.reception_id as ref
      from public.post_holder_ends n where n.reception_id = p_reception
    union all
    select 2, z.created_at,
           case when z.kind = 'delivery' then 'delivered' when z.post_id = p_post then 'renewed' else 'moved' end, z.id
      from public.post_handovers r
      cross join lateral (
        select h.* from public.post_handovers h
         where h.actor_id = r.actor_id and (h.created_at, h.id) > (r.created_at, r.id)
           and (h.kind = 'reception' or h.kind = 'delivery' and h.site_id = r.site_id)
         order by h.created_at, h.id limit 1) z
     where r.id = p_reception
    union all
    -- Lo CUBRE hasta que se va o lo relevan, firma un acta después de haber tocado "Llegué" (recibe cualquier puesto o entrega ese).
    select 1, f.created_at, case when f.actor_id = c.covered_by then 'cover_left' else 'cover_relieved' end, f.id
      from public.shift_events f join public.shift_events c on c.id = f.ref_id
     where f.ref_id = p_cover and f.event = 'cover_ended'
    union all
    select 2, z.created_at, case when z.kind = 'delivery' then 'delivered' else 'received' end, z.id
      from public.shift_events a join public.shift_events c on c.id = a.ref_id
      cross join lateral (
        select h.* from public.post_handovers h
         where h.actor_id = c.covered_by and h.created_at >= a.happened_at
           and (h.kind = 'reception' or h.kind = 'delivery' and h.post_id = p_post)
         order by h.created_at, h.id limit 1) z
     where a.ref_id = p_cover and a.event = 'cover_arrived') x
   order by x.at, x.o limit 1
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
      join public.shifts sh on sh.id = e.shift_id
      left join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where e.event = 'covered' and e.covered_by = p_user and e.cover_kind in ('supervisor', 'admin')
       and (a.id is not null or not sh.cancelled and sh.ends_at > now() - interval '12 hours'))
  select k.event_id, k.shift_id, l.site_id, l.post_id, k.arrived_at, k.ends_at, k.notes
    from k cross join lateral private.cover_place(k.event_id) l where private.cover_open(k.event_id)
$function$;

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
      join public.shifts sh on sh.id = e.shift_id
      cross join lateral private.cover_place(e.id) pl
      join public.sites st on st.id = pl.site_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.event = 'covered' and pl.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and (pl.post_id is null or pl.post_id = v_post)
       and (ar.happened_at is not null or sh.ends_at > now() - interval '12 hours') and private.cover_open(e.id)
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
      join public.shifts sh on sh.id = e.shift_id
      cross join lateral private.cover_place(e.id) z
      left join public.profiles pr on pr.id = e.covered_by
     where e.event = 'covered' and z.site_id = p_site and (p_user is null or e.covered_by = p_user)
       and private.cover_open(e.id)
       and (sh.ends_at > now() - interval '12 hours' or exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id))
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

create or replace function private.cover_left_check(p_post uuid) returns integer language plpgsql security definer set search_path to '' as $function$
declare
  v_site uuid;
  v_co uuid;
  v_post text;
  c record;
  v_n int := 0;
begin
  if not exists (select 1 from private.post_people(p_post) x where x.gone_at <= now() - interval '30 minutes') then return 0; end if;
  -- Quien termina una cobertura tiene el candado (K2). Es un reloj: si alguien está tocando ese sitio, se mira en la siguiente pasada (K5).
  select sp.site_id, sp.name, st.company_id into v_site, v_post, v_co from public.site_posts sp join public.sites st on st.id = sp.site_id where sp.id = p_post;
  if not private.cover_lock(v_site, false) then return 0; end if;
  for c in select x.event_id, x.guard_id, x.gone_since, e.cover_kind, coalesce(e.covered_by_name, 'Quien cubría') as name
             from private.post_people(p_post) x join public.shift_events e on e.id = x.event_id where x.gone_at <= now() - interval '30 minutes' loop
    if c.cover_kind = 'guard' then
      v_n := v_n + private.cover_stand_down(c.event_id, c.name || ' dejó de cubrir ' || v_post || ' a las ' || private.hora(v_co, c.gone_since)
                                            || '. No volvió al sitio.', 'app', c.gone_since, c.guard_id, c.name, 'guard')::int;
    else
      v_n := v_n + private.cover_leave(c.guard_id, p_post, 'No volvió al sitio.');
    end if;
  end loop;
  return v_n;
end $function$;

revoke all on function private.post_absent_tick() from public, anon, authenticated, service_role;
