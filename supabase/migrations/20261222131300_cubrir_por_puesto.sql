-- "Voy a cubrir" va por PUESTO (contrato de turnos R15: un caso por incidente y por puesto).
--
-- Causa: cubrir era por SITIO en cada paso: el turno de cobertura nacía sin puesto, cover_link ponía "en camino" todos los
-- puestos solos del sitio (y al llegar, "Cubierto"), y cover_release terminaba la cobertura cuando entraba un guarda a cualquier
-- puesto. Ir al Portón apagaba la roja de la Garita, que seguía vacía.
-- Corrección: el turno de cobertura lleva su puesto y los tres pasos preguntan por él a una sola función (shift_post).
-- Va aquí la otra mitad de la misma regla: "El puesto sigue sin guarda (30 min)" es un hecho del puesto, no de quien faltó. Si
-- otro guarda ya lo tiene, no nace; y si estaba abierta, termina cuando alguien lo recibe.
-- Orden de publicación: la web y el APK anteriores siguen funcionando (no mandan el puesto; ver cover_link).

-- ───────────────────────── De qué puesto se habla: una sola regla ─────────────────────────
-- Puesto de un guarda en un sitio: el que tiene asignado; si no, el único del sitio. Null = no se sabe: no se adivina.
create or replace function private.guard_site_post(p_guard uuid, p_site uuid)
returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select sp.id from public.guard_sites gs join public.site_posts sp on sp.id = gs.post_id and sp.active and sp.site_id = p_site
      where gs.guard_id = p_guard and gs.site_id = p_site and gs.active),
    (select (array_agg(sp.id))[1] from public.site_posts sp where sp.site_id = p_site and sp.active having count(*) = 1))
$$;
revoke all on function private.guard_site_post(uuid, uuid) from public, anon, authenticated;

-- Puesto de un turno: el suyo; si no lo dice, el de su guarda. En una cobertura no: quien cubre va a un puesto que no es el suyo.
create or replace function private.shift_post(p_shift uuid)
returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(sh.post_id, private.guard_site_post(case when coalesce(sh.notes, '') not like 'Cobertura:%' then sh.guard_id end, sh.site_id))
    from public.shifts sh where sh.id = p_shift
$$;
revoke all on function private.shift_post(uuid) from public, anon, authenticated;

-- ¿Este caso dice que SU PUESTO está sin nadie? Además de "Puesto sin guarda", el de los 30 min.
create or replace function private.case_post_empty(a public.alerts)
returns boolean
language sql stable security definer set search_path = '' as $$
  select private.case_vacancy(a) or a.title like 'El puesto sigue sin guarda%'
$$;
revoke all on function private.case_post_empty(public.alerts) from public, anon, authenticated;

-- ───────────────────────── Turnos que se pueden cubrir, con su puesto ─────────────────────────
CREATE OR REPLACE FUNCTION public.site_cover_shifts(p_site uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('shift_id', sh.id, 'guard', p.full_name, 'starts_at', sh.starts_at,
                                        'ends_at', sh.ends_at, 'state', st.state,
                                        'post_id', private.shift_post(sh.id),
                                        'post', (select sp.name from public.site_posts sp where sp.id = private.shift_post(sh.id)))
                     order by sh.starts_at)
      from public.shifts sh
      join public.profiles p on p.id = sh.guard_id
      cross join lateral (select private.shift_state(sh.id) ->> 'state' as state) st
     where sh.site_id = p_site and not sh.cancelled
       and sh.starts_at <= now() + interval '12 hours' and sh.ends_at > now() - interval '1 hour'
       and st.state in ('programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto',
                        'reloj_revisar', 'cubierto_camino')),
    '[]'::jsonb);
end $function$;

-- ───────────────────────── Cobertura sin turno cargado: dice qué puesto ─────────────────────────
drop function if exists public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz);
CREATE OR REPLACE FUNCTION public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamp with time zone, p_note text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_post uuid DEFAULT NULL::uuid)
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
  if v_site.id is null or not private.photo_manages_site(p_site) then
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
       and a.cover_state is distinct from 'cubierto' and private.case_post_empty(a)
    having count(distinct a.post_id) = 1;
  end if;
  begin
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, created_by)
    values (v_site.company_id, p_site, v_post, v_who, now(), v_until, 10,
            'Cobertura: el sitio estaba sin guarda y sin turno cargado.', v_uid)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
  end;
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true, p_eta);
  return v_id;
end $function$;
revoke all on function public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz, uuid) from public, anon;
grant execute on function public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz, uuid) to authenticated;

-- ───────────────────────── Quién va en camino: solo a los casos de ESE puesto ─────────────────────────
-- Los que dicen que ese puesto está solo, y el de quien no inició ese mismo turno. Si no se sabe a qué puesto va, solo este
-- último: una roja de más es mejor que apagar la de un puesto al que nadie va. En un sitio sin puestos, o con uno, el sitio es el puesto.
CREATE OR REPLACE FUNCTION private.cover_link(p_ev uuid, p_shift uuid, p_eta timestamp with time zone, p_note text, p_same boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  ev public.shift_events%rowtype;
  sh public.shifts%rowtype;
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text := private.alert_actor_role();
  v_label text := private.alert_role_label(private.alert_actor_role());
  v_hm text;
  v_text text;
  r record;
begin
  select * into ev from public.shift_events where id = p_ev;
  select * into sh from public.shifts where id = p_shift;
  if ev.id is null or sh.id is null then return; end if;
  if p_eta is not null then
    insert into public.shift_cover_eta (event_id, eta) values (p_ev, p_eta)
    on conflict (event_id) do update set eta = excluded.eta, set_at = now();
  end if;
  select full_name into v_actor from public.profiles where id = v_uid;
  v_hm := private.hora(sh.company_id, p_eta);
  v_text := case when p_same then 'Cambió la hora estimada: ' || coalesce(ev.covered_by_name, 'quien cubre') || ' llega a las ' || coalesce(v_hm, '?') || '.'
                 else coalesce(ev.covered_by_name, 'Alguien') || ' va en camino a cubrir el puesto'
                      || case when v_hm is not null then ' · llega a las ' || v_hm else '' end || '.' end;
  for r in
    update public.alerts a
       set severity = 'yellow', cover_state = 'en_camino', cover_event = p_ev, cover_shift = p_shift,
           cover_by = ev.covered_by, cover_name = ev.covered_by_name, cover_eta = p_eta, cover_since = coalesce(ev.happened_at, now()),
           response_kind = 'on_way', response_by = v_uid, response_name = v_actor, response_note = null, response_at = now()
     where a.site_id = sh.site_id and a.resolved_at is null and a.case_state <> 'closed'
       and a.cover_state is distinct from 'cubierto'
       and ((a.source in ('relief', 'late_start') and private.case_post_empty(a)
             and (a.post_id = private.shift_post(p_shift)
                  or (a.post_id is null and (select count(*) from public.site_posts sp where sp.site_id = sh.site_id and sp.active) <= 1)))
            or (a.source = 'late_start' and a.guard_id = sh.guard_id
                and (a.post_id is null or a.post_id is not distinct from private.shift_post(p_shift))))
    returning a.id, a.company_id, a.site_id, a.post_id, a.title
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, v_uid, v_actor, v_role, 'on_way',
            v_text || case when p_note is not null and not p_same then ' Motivo: ' || p_note else '' end);
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, v_uid, v_actor, v_label, 'respuesta',
            left(r.title || ' · ' || v_text, 2000), now());
  end loop;
exception when others then
  -- Anotar en la alerta nunca debe deshacer el cubrir.
  raise warning 'cover_link: %', sqlerrm;
end $function$;

-- ───────────────────────── La cobertura termina cuando llega el guarda de ESE puesto ─────────────────────────
-- Idéntica a la vigente salvo esa condición. p_ref es la recepción (dice el puesto) o la verificación de inicio (el de su turno).
CREATE OR REPLACE FUNCTION private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  l record;
  v_gname text;
  v_hm text := private.hora((select s.company_id from public.sites s where s.id = p_site), now());
  v_n int := 0;
  v_absent uuid;
  v_aname text;
  v_text text;
  v_ev uuid;
  u uuid;
  v_post uuid := coalesce((select h.post_id from public.post_handovers h where h.id = p_ref),
                          private.shift_post(private.shift_for(p_guard, p_site, now())), private.guard_site_post(p_guard, p_site));
begin
  select full_name into v_gname from public.profiles where id = p_guard and role::text = 'guard';
  if v_gname is null then return 0; end if;
  for r in
    select e.id as ev, e.company_id, e.shift_id, e.covered_by, e.covered_by_name, e.cover_from, e.cover_kind,
           e.needs_arrival, sh.guard_id as shift_guard, sh.notes, st.name as site_name,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false) and sh.ends_at > now()
      join public.sites st on st.id = e.site_id
     where e.event = 'covered' and e.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and (private.shift_post(e.shift_id) is null or private.shift_post(e.shift_id) = v_post)
       and coalesce(e.cover_from, e.happened_at) <= now()
       and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id
                        and e2.happened_at > e.happened_at)
  loop
    v_text := coalesce(r.covered_by_name, 'Quien cubría') || ' cubrió'
              || case when r.arrived_at is not null
                      then ' (llegó al sitio a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), r.arrived_at) || ')'
                      else ' (iba en camino, no había marcado llegada)' end
              || '. ' || v_gname || ' inició turno a las ' || v_hm || ' con GPS dentro del sitio: la cobertura terminó sola.';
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
         set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
             escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
             escalated_auto = coalesce(a.escalated_auto, true),
             guard_id = coalesce(v_absent, a.guard_id),
             suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
             review_pending = case when v_absent is not null then true else a.review_pending end
       where a.cover_event = r.ev and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
         and a.case_state <> 'closed'
      returning a.id, a.company_id, a.site_id
    loop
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
             resolved_note = v_gname || ' inició turno a las ' || v_hm
       where a.shift_id = r.shift_id and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
              'Caso resuelto · ' || v_gname || ' inició turno a las ' || v_hm);
    end loop;

    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_guard, 'shift_cover_ended', r.covered_by,
            r.site_name || ' · la cobertura de ' || coalesce(r.covered_by_name, '?') || ' terminó: ' || v_gname || ' inició turno a las ' || v_hm);

    perform private.cover_notify(v_ev, r.company_id, 'ended',
      '✅ ' || v_gname || ' ya está en ' || r.site_name,
      v_gname || ' inició turno a las ' || v_hm || '. ' || coalesce(r.covered_by_name, 'Quien cubría') || ' queda libre.',
      p_site, r.shift_id, p_guard, r.covered_by);
  end loop;
  return v_n;
end $function$;

-- ───────────────────────── "El puesto sigue sin guarda" solo si el puesto está sin guarda ─────────────────────────
-- Idéntica a la vigente salvo esa condición: alguien lo recibió para este turno (la misma ventana de shift_for). Quien ya estaba
-- desde el turno anterior no cuenta: su relevo no llegó y eso sigue sonando como hoy. La falta de quien no llegó sigue en su
-- aviso ("no ha iniciado su turno").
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
begin
  for sh in
    select x.id, x.company_id, x.site_id, x.guard_id, x.starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     where not x.cancelled
       and x.starts_at + make_interval(mins => x.grace_minutes) <= now()
       and x.ends_at > now()
       and x.starts_at > now() - interval '24 hours'
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
     order by x.company_id, x.id
  loop
    -- Cada turno va en su propio bloque: si lo matan por bloqueo se reintenta y no se pierde el aviso ni los demás.
    for v_try in 1..3 loop
      begin
        v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (sh.company_id, sh.site_id, private.shift_post(sh.id), sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
                'El guarda no ha iniciado su turno',
                sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                private.hora(sh.company_id, sh.starts_at) || ' y no ha iniciado turno.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
        if v_late >= 30
           and not exists (select 1 from private.post_guards(private.shift_post(sh.id)) g
                            where g.counts and g.since >= sh.starts_at - interval '2 hours') then
          insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
          values (sh.company_id, sh.site_id, private.shift_post(sh.id), sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
                  'El puesto sigue sin guarda (30 min)',
                  sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                  private.hora(sh.company_id, sh.starts_at) ||
                  '. Confirme si viene o mande a alguien.')
          on conflict (source, source_id) do nothing;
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

-- Y termina cuando alguien recibe ese puesto. Idéntica a la vigente salvo a qué casos mira.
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
     where x.post_id = new.post_id and x.source in ('relief', 'late_start') and private.relief_case_open(x)
       and case when new.kind = 'reception' and private.case_post_empty(x) then true
                when x.source <> 'relief' or x.title not in ('No entregó el puesto', 'Puesto sin guarda') then false
                else exists (
                  select 1 from public.post_handovers h
                    cross join lateral (values (md5(h.id::text || '|noentrego')::uuid), (md5(h.id::text || '|left')::uuid),
                                               (md5(h.id::text || '|left2')::uuid)) k(key)
                   where h.post_id = new.post_id and h.kind = 'reception' and h.created_at > now() - interval '15 days'
                     and (h.actor_id = new.actor_id) = (new.kind = 'delivery')
                     and (x.source_id = k.key
                          or exists (select 1 from public.alert_merged g
                                      where g.case_alert = x.id and g.source = 'relief' and g.source_id = k.key))) end
     order by x.created_at, x.id
     for update of x
  loop
    v_admin := private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null;
    if new.kind = 'delivery' and v_admin then
      -- Su entrega llegó tarde (estaba sin señal): el puesto sigue sin nadie y la falta la decide el administrador.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
              v_who || ' registró la entrega del puesto después de que la administración cerró su turno. El puesto sigue sin guarda.');
    elsif new.kind = 'reception' and (a.source = 'late_start' or a.review_pending or v_admin) then
      perform private.fault_to_decide(a.id, 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda. Falta decidir si fue falta.', v_who);
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = case when new.kind = 'delivery' then 'Resuelta: el guarda entregó el puesto.' else 'Resuelta: llegó el relevo.' end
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
