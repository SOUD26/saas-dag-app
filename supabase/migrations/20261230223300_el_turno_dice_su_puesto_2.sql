-- El turno dice su puesto y dura lo que dure (reglas base 1, 3 y 6). Paso 2 de 2: decide con lo nuevo y borra lo viejo.
-- Diseño: docs/disenos/el-turno-dice-su-puesto.md.
-- barrera: quita líneas de private.post_needs_guard: si un puesto pide guarda lo dice su horario, no los turnos que tenga cargados (regla base 6).
-- barrera: quita líneas de private.post_hours_now: su cálculo del horario pasa a private.post_hours; queda en un renglón, sin nadie que la use.
-- barrera: quita líneas de private.shift_post: el puesto lo dice el turno; ya no se deduce con la ficha del guarda.
-- barrera: quita líneas de private.alert_who_goes: qué es una cobertura lo dice shifts.is_cover, no la nota.
-- barrera: quita líneas de private.cover_arrived_apply: qué es una cobertura lo dice shifts.is_cover, no la nota.
-- barrera: quita líneas de private.cover_not_yours: qué es una cobertura lo dice shifts.is_cover, no la nota.
-- barrera: quita líneas de private.cover_release: qué es una cobertura lo dice shifts.is_cover, no la nota.
-- barrera: quita líneas de public.site_cover_options: qué es una cobertura lo dice shifts.is_cover, no la nota.
-- barrera: quita líneas de private.shift_end_close: un turno en curso se busca por si sigue, no por cuándo empezó.
-- barrera: quita líneas de private.start_tick: un turno en curso se busca por si sigue, no por cuándo empezó.
-- ───────────────────────── 1. Que termine lo que venía de antes ─────────────────────────
-- Una función que ya empezó sigue con su texto viejo, que manda a cubrir sin marcarlo. Se espera a que terminen, sin ocupar ninguna tabla.
do $$
declare
  v_antes text[];
begin
  select array_agg(l.virtualtransaction) into v_antes
    from pg_locks l join pg_stat_activity s on s.pid = l.pid
   where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
     and l.pid <> pg_backend_pid() and s.datname = current_database() and s.backend_type <> 'autovacuum worker';
  for i in 1..600 loop
    if not exists (select 1 from pg_locks l where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
                                              and l.virtualtransaction = any (v_antes)) then return; end if;
    perform pg_sleep(0.1);
  end loop;
  raise exception 'Algo que empezó antes de publicar no terminó en un minuto: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- ───────────────────────── 2. Quién decide si un turno se guarda ─────────────────────────
create function private.shift_fits() returns trigger language plpgsql security definer set search_path to '' as $f$
declare
  v_cover boolean := new.is_cover;
  v_new boolean := tg_op = 'INSERT';
  v_site text; v_n int;
begin
  -- Lo cancelado y lo que no toca guarda, puesto, sitio ni horas pasa sin mirar: un turno viejo siempre se puede cancelar.
  if new.cancelled then return new; end if;
  if not v_new and not old.cancelled and new.site_id = old.site_id and new.guard_id = old.guard_id and new.post_id is not distinct from old.post_id
     and new.starts_at = old.starts_at and new.ends_at = old.ends_at then return new; end if;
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
end $f$;
-- Un puesto no se apaga ni cambia de horario dejando turnos por venir afuera.
create function private.post_keeps_shifts() returns trigger language plpgsql security definer set search_path to '' as $f$
declare x record;
begin
  select count(*) as n, (array_agg(g.full_name order by sh.starts_at))[1] as who, min(sh.starts_at) as at into x
    from public.shifts sh join public.profiles g on g.id = sh.guard_id
   where sh.post_id = new.id and not sh.cancelled and not sh.is_cover and sh.ends_at > now()
     and (not new.active or not private.post_hours(new.id, sh.starts_at, sh.ends_at) @> tstzrange(sh.starts_at, sh.ends_at));
  if x.n > 0 then
    raise exception 'El puesto «%» tiene % % %; el primero es de %, %. %', new.name, x.n, case when x.n = 1 then 'turno' else 'turnos' end,
      case when new.active and new.guards_required > 0 then 'fuera de ese horario' else 'por venir' end, x.who, private.hora(new.company_id, x.at),
      case when not new.active then 'Muévalos o cancélelos antes de apagarlo.'
           when new.guards_required = 0 then 'Muévalos o cancélelos antes de dejarlo en 0 guardas.'
           else 'Cámbielos o cancélelos antes de cambiar el horario.' end using errcode = '22023';
  end if;
  return null;
end $f$;
revoke all on function private.shift_fits(), private.post_keeps_shifts() from public, anon, authenticated;

-- ───────────────────────── 3. Las que preguntan ─────────────────────────
create or replace function private.post_needs_guard(p_post uuid, p_at timestamptz default now()) returns boolean language plpgsql stable security definer set search_path to '' as $f$
begin
  -- ¿El puesto pide guarda a esta hora? Lo dice su horario, haya o no un turno cargado (regla base 6). Fuera de él, solo mientras dure
  -- una cobertura: a quien mandaron a propósito se le sigue esperando (regla base 16).
  return exists (select 1 from public.site_posts sp where sp.id = p_post and sp.active)
         and (private.post_hours(p_post, p_at, p_at) @> p_at
              or exists (select 1 from public.shifts sh where sh.post_id = p_post and sh.is_cover and not sh.cancelled and sh.starts_at <= p_at and sh.ends_at > p_at));
end $f$;
-- Ya nadie la llama. Se borra en la migración siguiente: borrarla aquí corta a quien la esté usando en ese segundo.
create or replace function private.post_hours_now(p_post uuid, p_at timestamptz default now()) returns boolean language sql stable security definer set search_path to '' as $f$
  select private.post_needs_guard(p_post, p_at) $f$;
create or replace function private.shift_post(p_shift uuid) returns uuid language sql stable security definer set search_path to '' as $f$
  select sh.post_id from public.shifts sh where sh.id = p_shift $f$;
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
             not s.is_cover and s.guard_id is distinct from l.actor_id as firme
        from public.shift_events l
        join public.shift_events e on e.id = l.ref_id and e.event = 'covered'
        join public.shifts s on s.id = e.shift_id
       where l.event = 'cover_arrived' and l.company_id = a.company_id and l.created_at > a.created_at
         and private.cover_at_post(e.id, a.site_id, a.post_id) and private.cover_ends(a, a.post_id, s.guard_id)
      union all
      -- Un guarda relevó a quien cubría o venía a cubrir (private.cover_release).
      select null, null, l.actor_id, l.actor_name, 'relevó a ' || coalesce(e.covered_by_name, 'quien cubría'), l.created_at,
             not s.is_cover and s.guard_id is distinct from e.covered_by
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
CREATE OR REPLACE FUNCTION private.case_missing_guard(a alerts, p_by uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.shifts sh
     where sh.site_id = a.site_id and not sh.cancelled and sh.guard_id is distinct from p_by
       and sh.starts_at <= now()
       and exists (select 1 from (select a.source, a.source_id
                                  union all select g.source, g.source_id from public.alert_merged g where g.case_alert = a.id) k
                    where k.source = 'late_start' and k.source_id in (private.late_key(sh.id, 'late'), private.late_key(sh.id, '30')))
       and (select f ->> 'server_at' is null and f ->> 'closed_at' is null from private.shift_facts(sh.id) f))
$function$;
CREATE OR REPLACE FUNCTION private.cover_arrived_apply(p_arrival uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  n public.shift_events%rowtype;
  r record;
  sh public.shifts%rowtype;
  v_hm text;
  v_absent uuid;
  v_aname text;
  u uuid;
begin
  select * into n from public.shift_events e where e.id = p_arrival and e.event = 'cover_arrived';
  if n.id is null then return; end if;
  v_hm := private.hora(n.company_id, coalesce(n.happened_at, now()));
  select * into sh from public.shifts where id = n.shift_id;
  -- Un turno de cobertura creado al vuelo no tiene guarda ausente que juzgar.
  v_absent := case when sh.id is not null and not sh.is_cover
                        and sh.guard_id is distinct from n.actor_id then sh.guard_id end;
  select full_name into v_aname from public.profiles where id = v_absent;
  for r in
    update public.alerts a
       set guard_id = coalesce(v_absent, a.guard_id),
           suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
           review_pending = case when v_absent is not null then true else a.review_pending end
     where a.cover_event = n.ref_id and a.source in ('relief', 'late_start') and a.attend_state is distinct from 'cumplido' and a.resolved_at is null
       and a.case_state <> 'closed'
    returning a.id, a.company_id, a.site_id, a.post_id, a.title, a.cover_name, a.guard_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
            'Cubierto: ' || coalesce(r.cover_name, 'quien cubría') || ' llegó al sitio a las ' || v_hm
            || case when n.via = 'qr' then ' (escaneó el QR de la entrada)' when n.via = 'manual' then ' (lo marcó en la app, sin GPS)' else ' (GPS dentro del sitio)' end || '. La emergencia está resuelta.');
    perform private.alert_commit('cubierto', r.id, p_who => n.actor_id, p_note => r.cover_name);
    perform private.alert_climb(r.id, 'decidir', 'Puesto cubierto: pasó al administrador para decidir.');
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated',
            'Puesto cubierto, por decidir' || case when v_aname is not null
              then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.'
              else '. El administrador cierra el caso con su resultado.' end);
    insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, 'Sistema', 'Sistema', 'respuesta',
            left(r.title || ' · Cubierto: ' || coalesce(r.cover_name, '?') || ' llegó a las ' || v_hm, 2000), now());
    -- Solo el administrador debe decidir: aviso a su teléfono. Monitoreo ve el cambio en pantalla.
    for u in select p.id from public.profiles p
              where p.company_id = r.company_id and p.active and p.role::text = 'company_admin' loop
      perform private.push_enqueue(u, r.company_id, 'alert', left('📋 Puesto cubierto, falta por decidir', 120),
        r.title || ' · ' || coalesce(v_aname, 'el guarda') || ': decida si fue falta o justificada.',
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
end $function$;
CREATE OR REPLACE FUNCTION private.cover_keep(p_mine uuid, p_other uuid, p_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.shift_events%rowtype;
  o public.shift_events%rowtype;
  v_site text;
  v_text text;
  v_id uuid;
  u uuid;
begin
  select * into m from public.shift_events where id = p_mine;
  -- Esto también cambia quién va: mismo candado y mismo orden que mandar a alguien.
  perform private.cover_lock(m.site_id);
  select * into o from public.shift_events where id = p_other;
  select name into v_site from public.sites where id = m.site_id;
  -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: si al cambiarlo pasó al otro, vuelve a quien se queda.
  -- Si mientras tanto le dieron otro turno a esa hora, el de cobertura queda como está: quién cubre lo dicen los eventos.
  -- Mira si tiene otro turno DESPUÉS de esperar su vez para escribir turnos: así ve el que el panel le estaba guardando en
  -- ese instante, y no choca con él.
  perform private.shift_write_lock(m.company_id);
  update public.shifts t set guard_id = m.covered_by
   where t.id = m.shift_id and t.is_cover and t.guard_id is distinct from m.covered_by
     and not exists (select 1 from public.shifts z where z.guard_id = m.covered_by and not z.cancelled and z.id <> t.id
                      and tstzrange(z.starts_at, z.ends_at) && tstzrange(t.starts_at, t.ends_at));
  v_text := coalesce(m.covered_by_name, 'Quien cubría') || ' ya estaba en el puesto desde las ' || private.hora(m.company_id, p_at)
            || ' (su aviso entró tarde por falta de señal): ' || coalesce(o.covered_by_name, 'quien iba en camino') || ' ya no tiene que ir.';
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason, ref_id, source_id)
  values (o.company_id, o.site_id, o.shift_id, o.guard_id, 'cover_ended', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500), o.id, o.id);
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason,
                                   covered_by, covered_by_name, cover_from, cover_kind)
  values (m.company_id, m.site_id, m.shift_id, m.guard_id, 'covered', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500),
          m.covered_by, m.covered_by_name, m.cover_from, m.cover_kind)
  returning id into v_id;
  perform private.alert_commit('cubre', p_event => v_id, p_until => clock_timestamp(), p_note => left(v_text, 500), p_prev => o.id);
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select k.company_id, k.id, k.site_id, 'Sistema', 'system', 'timeline', v_text
    from public.alerts k where k.cover_event = v_id and k.case_state <> 'closed';
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (m.company_id, m.covered_by, 'shift_cover_ended', o.covered_by, v_site || ' · ' || v_text);
  perform private.cover_off_notify(o.id);
  -- A quien lo mandó, si fue otra persona.
  for u in select o.actor_id where o.actor_id is not null and o.actor_id not in (m.covered_by, o.covered_by) loop
    perform private.push_enqueue(u, o.company_id, 'alert', '✅ ' || coalesce(m.covered_by_name, 'Quien cubría') || ' ya está en ' || v_site, v_text,
      'cover_kept:' || o.id::text || ':' || u::text, jsonb_build_object('site_id', o.site_id, 'shift_id', o.shift_id), interval '12 hours');
  end loop;
  return v_id;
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
    update public.shifts set cancelled = true where id = r.shift_id and is_cover;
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
      when sh.cancelled and (fin.id is null or not sh.is_cover) then 'La administración canceló el turno de ' || v_place || ': ya no hay que cubrirlo.'
      when fin.actor_id = p_user then 'Usted dejó de cubrir ' || v_place || ' a las ' || private.hora(st.company_id, fin.happened_at) || '.'
      when fin.id is not null then 'Su cobertura de ' || v_place || ' terminó a las ' || private.hora(st.company_id, fin.happened_at) || ': ya no le toca ir.'
      else 'Ya no le toca cubrir ' || v_place || '.' end;
  end if;
  return 'Usted no está cubriendo este turno. ' || v_why || ' ' || private.cover_what_now(p_user, v_lost);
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
           e.needs_arrival, sh.guard_id as shift_guard, sh.is_cover, st.name as site_name,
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
     where id = r.shift_id and is_cover;

    v_absent := case when not r.is_cover and r.shift_guard is distinct from r.covered_by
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
  update public.shifts set cancelled = true where id = e.shift_id and is_cover;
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
  v_red := x.at + case when x.why in ('gone', 'ended') then interval '0' else interval '5 minutes' end;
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
    detail := p.name || ': se entregó a las ' || private.hora(p.company_id, x.at) || ' y nadie lo ha recibido.';
  elsif x.why = 'never' then
    key := md5(x.ref::text || '|never')::uuid;
    detail := p.name || ': el turno empezó a las ' || private.hora(p.company_id, x.at) || ' y nadie ha recibido el puesto.';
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
CREATE OR REPLACE FUNCTION private.post_no_shift_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  v_prev public.alerts%rowtype;
  v_n int := 0;
begin
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = 'Resuelta sola: alguien recibió el puesto, empezó un turno cargado o el puesto dejó de pedir guardas.'
   where a.source = 'other' and a.kind = 'puesto_sin_turno' and private.relief_case_open(a)
     and not private.post_no_shift(a.post_id, now());
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id, st.name as site_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active and st.status = 'approved'
      join public.companies c on c.id = st.company_id and c.active
     where sp.active and private.post_needs_guard(sp.id) and private.post_needs_guard(sp.id, now() - interval '15 minutes')
       and private.post_no_shift(sp.id, now()) and private.post_no_shift(sp.id, now() - interval '15 minutes')
       -- Ya tiene otro caso que lo dice (el turno que nadie inició).
       and not exists (select 1 from public.alerts a where a.post_id = sp.id and a.source in ('relief', 'late_start') and private.relief_case_open(a))
  loop
    select a.* into v_prev from public.alerts a
     where a.site_id = p.site_id and a.post_id = p.id and a.source = 'other' and a.kind = 'puesto_sin_turno'
     order by a.created_at desc, a.id desc limit 1;
    continue when v_prev.id is not null and (private.relief_case_open(v_prev)
                                             or private.ended_by_person_at(v_prev) > now() - interval '24 hours');
    perform private.alert_open(
      p_kind => 'puesto_sin_turno', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p.id, p_source => 'other',
      p_source_id => md5(p.id::text || '|sinturno|' || coalesce(v_prev.id::text, ''))::uuid, p_severity => 'orange',
      p_title => 'Puesto sin turno programado',
      p_detail => p.site_name || ': ' || p.name || ' necesita guarda a esta hora, no tiene ningún turno cargado y nunca ha entrado nadie. Cargue un turno, o cambie el horario del puesto.',
      p_related_alert_id => v_prev.id);
    if found then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $function$;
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
  v_role text;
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
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  -- Todo lo que cambia quién va a un puesto de este sitio pasa de uno en uno (mandar, cambiar, "No puedo llegar", la
  -- tarjeta de relevo): si dos tocan casi a la vez, el segundo espera a que el primero termine y decide con lo que ve.
  -- La hora de la cobertura se toma DESPUÉS de esperar: now() es la hora en que empezó la petición y, si mientras esperaba
  -- entró un "No puedo llegar" o un cambio, la cobertura quedaría anotada antes que ellos y nacería anulada.
  perform private.cover_lock(v_site.id);
  v_at := clock_timestamp();
  -- Con el candado en la mano se vuelve a mirar el sitio: si lo apagaron mientras esta petición esperaba, ya no se manda a
  -- nadie (antes solo se miraba al entrar, y la persona quedaba en camino a un sitio apagado). Vale para todas las puertas.
  if not exists (select 1 from public.sites s where s.id = v_site.id and s.active) then
    raise exception 'Ese sitio está apagado: ya no se manda a nadie a cubrirlo. Si necesita guarda ahí, encienda el sitio primero.' using errcode = '22023';
  end if;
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
  -- ¿Es la misma persona que ya va por este turno? Entonces solo cambia su hora: vale también en un turno de cobertura, que va a su nombre.
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id and not p_self_ok and v_prev is null then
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
  if v_prev is not null then
    if private.cover_link(v_prev, p_shift, p_eta, v_note, v_prev) = 'callada' and v_who is distinct from v_uid then
      perform private.push_enqueue(v_who, v_site.company_id, 'alert', left('🚗 Lo esperan en ' || v_site.name, 120),
        'Lo esperan hasta las ' || private.hora(v_site.company_id, (select m.till from private.cover_promise(v_prev) m)) || '.',
        'cover_wait:' || v_prev::text || ':' || (select extract(epoch from m.till)::bigint from private.cover_promise(v_prev) m)::text,
        jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
    end if;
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
       where id = p_shift and is_cover and guard_id is distinct from v_who;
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
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', v_at, v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, o.event_id);
  if o.event_id is not null then perform private.cover_off_notify(o.event_id); end if;

  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || private.hora(v_site.company_id, v_from);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  -- A quien mandan se le dice a dónde y hasta qué hora lo esperan. Los demás lo ven en la alerta.
  if v_who is distinct from v_uid then
    perform private.push_enqueue(v_who, v_site.company_id, 'alert', left('🚗 Usted va a cubrir ' || v_site.name, 120),
      coalesce(v_actor, 'La administración') || ' lo mandó a cubrir ' || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || '. Lo esperan a las ' || private.hora(v_site.company_id, (select m.till from private.cover_promise(v_ev) m)) || '. Su llegada se marca sola al entrar al sitio.',
      'cover_mark:' || v_ev::text || ':' || v_who::text, jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
  end if;

  -- Cuando manda monitoreo o la administración, el supervisor del sitio se entera con una notificación normal, sin
  -- alarma: quién lo mandó, a quién, a qué puesto y a qué hora llega (Isaac, 23 dic 2026). Antes solo lo veía si abría
  -- la alerta. Los supervisores del sitio salen de private.step_people.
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
    from unnest(private.step_people(v_site.company_id, v_site.id, 1, v_who)) u(id) where u.id is distinct from v_uid;
  end if;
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
      select 'late_start', private.late_key(sh.id, '30'), a.id, 'El puesto sigue sin guarda (30 min)'
        from public.shifts sh
       where sh.site_id = new.site_id and sh.starts_at <= now()
         and ((a.source = 'late_start' and a.source_id = private.late_key(sh.id, 'late'))
              or exists (select 1 from public.alert_merged g
                          where g.case_alert = a.id and g.source = 'late_start' and g.source_id = private.late_key(sh.id, 'late')))
      on conflict do nothing;
    end if;
  end loop;
  return null;
end $function$;
CREATE OR REPLACE FUNCTION private.shift_events_from_alert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_shift uuid;
begin
  begin
    if new.source = 'late_start' and new.case_state = 'closed' and old.case_state is distinct from 'closed'
       and coalesce(new.closed_role, '') <> 'system' and new.case_outcome in ('justified', 'fault') then
      select sh.id into v_shift from public.shifts sh
       where sh.site_id = new.site_id and sh.guard_id is not distinct from new.guard_id
         and new.source_id in (private.late_key(sh.id, 'late'), private.late_key(sh.id, '30'))
       limit 1;
      if v_shift is not null then
        perform private.shift_apply(v_shift, 'absence_closed', null, coalesce(new.closed_at, now()), new.closed_by,
                                    new.case_note, new.case_outcome, new.id, null, null, new.closed_name, new.closed_role);
      end if;
    end if;
  exception when others then
    raise warning 'shift_events_from_alert: %', sqlerrm;
  end;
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
    'scheduled', sh.starts_at,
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
CREATE OR REPLACE FUNCTION private.start_ends(a alerts, p_guard uuid, p_site uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a.post_id is null or not private.case_post_empty(a) or exists (select 1 from private.post_guards(a.post_id) g where g.counts)
   where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site
     -- Un inicio sin señal entra tarde: vale si la alerta es la que private.start_tick abrió por ese turno.
     and (a.created_at > p_at - interval '24 hours' and a.created_at <= p_at
          or a.source_id in (select private.late_key(private.shift_for(p_guard, p_site, p_at), k) from unnest(array['late', '30']) k))
$function$;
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
    select x.id, x.company_id, x.site_id, x.guard_id, x.starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     where not x.cancelled
       and x.starts_at + make_interval(mins => x.grace_minutes) <= now()
       and x.ends_at > now()
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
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
          private.hora(sh.company_id, sh.starts_at) || ' y no inició turno.');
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

CREATE OR REPLACE FUNCTION public.site_cover_options(p_site uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if private.cover_sender(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'sender', private.cover_sender(p_site),
    'shifts', public.site_cover_shifts(p_site),
    'posts', coalesce((
      select jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'on_way', private.post_on_way_json(p_site, q.id),
                                          -- Si mandar a alguien cae en el turno de un guarda que otra persona ya iba a
                                          -- cubrir, la cobertura dura lo que ese turno: la ventana lo dice y no ofrece
                                          -- elegir otra hora.
                                          'covers_until', (select t.ends_at from private.cover_to_replace(p_site, q.id) o
                                                             join public.shifts t on t.id = o.shift_id
                                                            where not t.is_cover))
                       order by q.sort_order, q.name)
        from (select sp.id, sp.name, sp.sort_order from public.site_posts sp where sp.site_id = p_site and sp.active
              union all
              -- Un sitio sin puestos: el sitio es el puesto.
              select null, null, 0 where not exists (select 1 from public.site_posts sp where sp.site_id = p_site and sp.active)) q
       where private.cover_allowed(p_site, q.id, null)), '[]'::jsonb));
end $function$;

-- ───────────────────────── 4. La tabla de turnos, al final ─────────────────────────
-- Todo lo de arriba no la necesitaba. Aquí se toma poco rato y sin formarse: 2 segundos, y si no se puede, se suelta y se vuelve a intentar.
do $$
begin
  for i in 1..30 loop
    begin
      set local lock_timeout = '2s';
      lock table public.site_posts in share row exclusive mode;
      lock table public.shifts in access exclusive mode;
      set local lock_timeout = 0;
      return;
    exception when lock_not_available then perform pg_sleep(0.5); end;
  end loop;
  raise exception 'La tabla de turnos estuvo ocupada todo el tiempo: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
-- Las coberturas que ya existen, por la única seña que tenían.
update public.shifts set is_cover = true where notes like 'Cobertura:%' and not is_cover;
drop trigger trg_shifts_post on public.shifts;
create trigger trg_shifts_fits before insert or update on public.shifts for each row execute function private.shift_fits();
alter table public.shifts drop constraint shifts_check1;
alter table public.shifts drop constraint shifts_post_id_fkey;
alter table public.shifts add constraint shifts_post_id_fkey foreign key (post_id) references public.site_posts(id);
update public.shifts sh set post_id = private.guard_site_post(case when not sh.is_cover then sh.guard_id end, sh.site_id)
 where sh.post_id is null and not sh.cancelled and sh.ends_at > now()
   and private.guard_site_post(case when not sh.is_cover then sh.guard_id end, sh.site_id) is not null;
alter table public.shifts add constraint shifts_post_no_overlap exclude using gist (post_id with =, tstzrange(starts_at, ends_at) with &&)
  where (not cancelled and not is_cover and post_id is not null);
-- Las coberturas en curso de un puesto: las pregunta private.post_needs_guard en cada pasada de la alerta.
create index shifts_covers_idx on public.shifts (post_id, ends_at) where is_cover and not cancelled;
create trigger trg_site_post_shifts after update of active, cover_from, cover_to, days, guards_required on public.site_posts for each row
  when (old.active and not new.active or new.active and (old.cover_from, old.cover_to, old.days, old.guards_required > 0) is distinct from (new.cover_from, new.cover_to, new.days, new.guards_required > 0))
  execute function private.post_keeps_shifts();
