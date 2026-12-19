-- Cubrir turno de verdad + un hecho = un caso (2026-12-04).
--
-- 1) CUBRIR: quien toca "Cubrir turno" deja el turno "Cubierto, en camino". Recién cuando el que cubre marca
--    "Llegué al sitio" con el GPS dentro del radio del sitio pasa a "Cubierto, en el sitio". El administrador y
--    monitoreo reciben aviso al teléfono cuando se marca y cuando llega. Si no llega en N minutos
--    (companies.cover_arrival_minutes, 45 por defecto) se abre una alerta roja que sube al administrador.
--    Marcar llegada fuera del radio no se acepta y queda anotado. Todo queda en shift_events (historial).
--    Si el sitio no tiene turno que cubrir, se crea un turno de cobertura (site_cover_open).
--    Los cubiertos de antes de esta migración quedan como estaban (cubierto): no se inventa una llegada.
-- 2) SUPERVISOR SIN ACTIVIDAD: un solo caso mientras siga abierto (las repeticiones se suman con contador),
--    dice el motivo (qué alerta no atendió), con el sitio y la persona reales y enlace al caso.

alter table public.companies
  add column if not exists cover_arrival_minutes int not null default 45
    check (cover_arrival_minutes between 5 and 480);

alter table public.alerts
  add column if not exists related_alert_id uuid references public.alerts(id) on delete set null,
  add column if not exists shift_id uuid,
  add column if not exists repeat_count int not null default 0,
  add column if not exists last_repeat_at timestamptz;

alter table public.shift_events add column if not exists needs_arrival boolean not null default false;
alter table public.shift_events drop constraint if exists shift_events_event_check;
alter table public.shift_events add constraint shift_events_event_check
  check (event in ('arrival', 'late_seen', 'absence_closed', 'delivered', 'covered', 'clock_flag', 'clock_review',
                   'cover_arrived', 'cover_arrival_failed'));
create unique index if not exists shift_events_cover_arrived_uq
  on public.shift_events (ref_id) where event = 'cover_arrived';

-- Todo "covered" nuevo exige llegada con GPS (los anteriores a esta migración conservan false).
create or replace function private.shift_event_needs_arrival() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.event = 'covered' then new.needs_arrival := true; end if;
  return new;
end $$;
drop trigger if exists trg_shift_event_needs_arrival on public.shift_events;
create trigger trg_shift_event_needs_arrival before insert on public.shift_events
  for each row execute function private.shift_event_needs_arrival();

-- ---------- Estado del turno v3: cubierto_camino / cubierto ----------
create or replace function private.shift_state(p_shift uuid)
returns jsonb
language sql stable security invoker set search_path = ''
as $f$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', sh.starts_at, 'ends_at', sh.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', att.t, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'phone_at', arr.phone_at, 'server_at', arr.created_at,
    'clock_flag', clk.id is not null, 'clock_reviewed', rv.id is not null, 'clock_decision', rv.decision,
    'clock_note', clk.reason,
    'late_min', case when att.t is not null
                     then greatest(0, floor(extract(epoch from (att.t - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at,
    'covered_by', cov.covered_by, 'covered_by_name', cov.covered_by_name, 'covered_from', cov.cover_from,
    'cover_kind', cov.cover_kind, 'cover_note', cov.reason, 'cover_marked_by', cov.actor_name,
    'cover_event', cov.id, 'cover_at', cov.happened_at, 'cover_arrived_at', cva.happened_at,
    'cover_arrival_note', cva.reason, 'cover_needs_arrival', coalesce(cov.needs_arrival, false),
    'state', case
      when coalesce(sh.cancelled, false) then 'cancelado'
      when cov.id is not null then case when cov.needs_arrival and cva.id is null then 'cubierto_camino' else 'cubierto' end
      when arr.id is not null then
        case when clk.id is not null and rv.id is null then 'reloj_revisar'
             when att.t > sh.starts_at + make_interval(mins => sh.grace_minutes) then
               case when seen.id is not null or cl.id is not null or arr.via = 'manual' then 'tarde_visto' else 'tarde' end
             when dl.id is not null or now() > sh.ends_at then 'terminado'
             else 'en_puesto' end
      when cl.id is not null then case cl.outcome when 'fault' then 'falta' else 'falta_justificada' end
      when now() < sh.starts_at then 'programado'
      when now() <= sh.starts_at + make_interval(mins => sh.grace_minutes) then 'esperando'
      when now() <= sh.ends_at then 'sin_llegada'
      else 'ausente' end)
  from public.shifts sh
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between sh.starts_at - interval '2 hours' and sh.ends_at))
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
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = sh.id
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = sh.id
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'covered' and e.shift_id = sh.id
     order by e.happened_at desc limit 1) cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between sh.starts_at - interval '2 hours' and sh.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$f$;
revoke all on function private.shift_state(uuid) from public, anon;
grant execute on function private.shift_state(uuid) to authenticated;

-- La puerta única acepta cubrir también un turno "Cubierto, en camino" (cambiar a quien cubre si no llega).
do $mig$
declare d text;
begin
  d := pg_get_functiondef('private.shift_apply(uuid,text,text,timestamptz,uuid,text,text,uuid,uuid,uuid,text,text,text,uuid,uuid,text,timestamptz,text)'::regprocedure);
  if position('cubierto_camino' in d) = 0 then
    if d !~ '''covered'' and v_state not in\s*\(' then raise exception 'shift_apply cambió: revisar a mano'; end if;
    d := regexp_replace(d, '(''covered'' and v_state not in\s*\([^)]*)\)', '\1, ''cubierto_camino'')');
    execute d;
  end if;
end $mig$;

-- ---------- Lecturas: puntualidad del sitio y lista de Turnos ----------
create or replace function private.site_punctuality(p_site uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $f$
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
  from public.shifts sh
  left join public.profiles p on p.id = sh.guard_id
  cross join lateral (select private.shift_state(sh.id) as st) x
  where sh.site_id = p_site and not coalesce(sh.cancelled, false)
    and sh.starts_at <= now() and sh.starts_at > now() - interval '24 hours'
  order by sh.starts_at desc
  limit 1
$f$;
revoke all on function private.site_punctuality(uuid) from public, anon, authenticated;

create or replace view public.shift_log with (security_invoker = true) as
 select s.id as shift_id,
    s.company_id,
    s.site_id,
    s.guard_id,
    s.starts_at,
    s.ends_at,
    s.grace_minutes,
    s.cancelled,
    s.notes,
    (q.st ->> 'arrived_at')::timestamptz as arrived_at,
        case
            when q.st ->> 'arrived_at' is null then null::integer
            else greatest(0::numeric, ceil(extract(epoch from (q.st ->> 'arrived_at')::timestamptz - s.starts_at) / 60::numeric))::integer
        end as late_minutes,
    coalesce(v.checks, 0::bigint) as checks,
    greatest(coalesce(v.flags, 0::bigint), coalesce(al.n, 0::bigint)) as flags,
        case q.st ->> 'state'
            when 'cancelado' then 'cancelado'
            when 'programado' then 'programado'
            when 'esperando' then 'por_iniciar'
            when 'sin_llegada' then 'sin_llegada'
            when 'ausente' then 'ausente'
            when 'falta' then 'falta'
            when 'falta_justificada' then 'falta_justificada'
            when 'cubierto' then 'cubierto'
            when 'cubierto_camino' then 'cubierto_camino'
            when 'reloj_revisar' then 'reloj_revisar'
            when 'tarde' then 'tarde'
            when 'tarde_visto' then 'tarde'
            else 'a_tiempo'
        end as status,
    q.st ->> 'covered_by_name' as covered_by_name,
    (q.st ->> 'covered_from')::timestamptz as covered_from,
    q.st ->> 'cover_note' as cover_note,
    (q.st ->> 'cover_arrived_at')::timestamptz as cover_arrived_at
   from public.shifts s
     cross join lateral (select private.shift_state(s.id) as st) q
     left join lateral ( select count(*) as checks,
            count(*) filter (where sv.flagged) as flags
           from public.shift_verifications sv
          where sv.guard_id = s.guard_id and sv.site_id = s.site_id
            and coalesce(sv.happened_at, sv.created_at) >= (s.starts_at - '02:00:00'::interval)
            and coalesce(sv.happened_at, sv.created_at) <= s.ends_at) v on true
     left join lateral ( select count(*) as n from public.alerts x
          where x.guard_id = s.guard_id and x.site_id = s.site_id
            and x.created_at >= s.starts_at and x.created_at <= s.ends_at) al on true;
-- ---------- Quién puede cubrir: guardas del sitio primero, luego los demás guardas de la empresa ----------
create or replace function private.cover_people(p_site uuid, p_exclude uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'assigned', gs.guard_id is not null)
                            order by (gs.guard_id is null), p.full_name), '[]'::jsonb)
    from public.sites st
    join public.profiles p on p.company_id = st.company_id and p.role::text = 'guard' and p.active
    left join public.guard_sites gs on gs.guard_id = p.id and gs.site_id = st.id and gs.active
   where st.id = p_site and p.id is distinct from p_exclude
$$;
revoke all on function private.cover_people(uuid, uuid) from public, anon, authenticated;

create or replace function public.shift_cover_candidates(p_shift uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  sh public.shifts%rowtype;
begin
  select * into sh from public.shifts where id = p_shift;
  if sh.id is null or not private.photo_manages_site(sh.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.cover_people(sh.site_id, sh.guard_id);
end $$;
revoke all on function public.shift_cover_candidates(uuid) from public, anon;
grant execute on function public.shift_cover_candidates(uuid) to authenticated;

create or replace function public.site_cover_candidates(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.cover_people(p_site, null);
end $$;
revoke all on function public.site_cover_candidates(uuid) from public, anon;
grant execute on function public.site_cover_candidates(uuid) to authenticated;

-- ---------- Avisos al teléfono del cobertor y de la oficina ----------
create or replace function private.cover_notify(p_event uuid, p_company uuid, p_kind text, p_title text, p_body text,
                                                p_site uuid, p_shift uuid, p_skip uuid default null, p_also uuid default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare u uuid;
begin
  for u in select p.id from public.profiles p
            where p.company_id = p_company and p.active and p.role::text in ('company_admin', 'monitoreo') loop
    if u is distinct from p_skip then
      perform private.push_enqueue(u, p_company, 'alert', left(p_title, 120), p_body,
        'cover_' || p_kind || ':' || p_event::text || ':' || u::text,
        jsonb_build_object('site_id', p_site, 'shift_id', p_shift), interval '12 hours');
    end if;
  end loop;
  if p_also is not null then
    perform private.push_enqueue(p_also, p_company, 'alert', left(p_title, 120), p_body,
      'cover_' || p_kind || ':' || p_event::text || ':' || p_also::text,
      jsonb_build_object('site_id', p_site, 'shift_id', p_shift), interval '12 hours');
  end if;
exception when others then
  raise warning 'cover_notify: %', sqlerrm;
end $$;
revoke all on function private.cover_notify(uuid, uuid, text, text, text, uuid, uuid, uuid, uuid) from public, anon, authenticated;

-- ---------- Cubrir un turno (v3): queda "en camino" hasta marcar llegada ----------
create or replace function private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamptz, p_note text, p_self_ok boolean)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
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
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if sh.ends_at <= now() then
    raise exception 'Este turno ya terminó.' using errcode = '22023';
  end if;
  if sh.starts_at > now() then
    v_from := sh.starts_at;
  else
    v_from := coalesce(p_from, now());
    if v_from < sh.starts_at or v_from > sh.ends_at then
      raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
    end if;
    if v_from > now() + interval '15 minutes' then
      raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
    end if;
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

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', now(), v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;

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

  -- Los avisos "no ha iniciado su turno" de ese guarda dejan de tener sentido: alguien cubre.
  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || to_char(v_from at time zone private.photo_tz(), 'HH24:MI');
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_text
     where a.source = 'late_start' and a.guard_id is not distinct from sh.guard_id and a.site_id = sh.site_id
       and a.resolved_at is null and a.created_at >= sh.starts_at - interval '1 hour' and a.created_at <= sh.ends_at
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_text);
  end loop;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  perform private.cover_notify(v_ev, v_site.company_id, 'mark',
    '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
    coalesce(v_who_name, 'La persona') || ' va en camino a ' || v_site.name ||
      case when sh.guard_id = v_who then '' else ' (turno de ' || coalesce(v_gname, '?') || ')' end ||
      '. Debe marcar "Llegué al sitio" dentro de ' || v_mins || ' min.',
    v_site.id, p_shift, v_uid,
    case when v_who is distinct from v_uid then v_who end);
end $$;
revoke all on function private.shift_cover_do(uuid, uuid, timestamptz, text, boolean) from public, anon, authenticated;

create or replace function public.shift_cover(p_shift uuid, p_covered_by uuid, p_from timestamptz, p_note text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform private.shift_cover_do(p_shift, p_covered_by, p_from, p_note, false);
end $$;
revoke all on function public.shift_cover(uuid, uuid, timestamptz, text) from public, anon;
grant execute on function public.shift_cover(uuid, uuid, timestamptz, text) to authenticated;

-- ---------- Sitio sin guarda y sin turno que cubrir: se crea un turno de cobertura ----------
create or replace function public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamptz, p_note text)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_site public.sites%rowtype;
  v_until timestamptz := coalesce(p_until, now() + interval '8 hours');
  v_id uuid;
begin
  select * into v_site from public.sites where id = p_site and active;
  if v_site.id is null or not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_until <= now() + interval '15 minutes' or v_until > now() + interval '24 hours' then
    raise exception 'La hora hasta la que cubre debe ser entre 15 minutos y 24 horas desde ahora.' using errcode = '22023';
  end if;
  begin
    insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at, grace_minutes, notes, created_by)
    values (v_site.company_id, p_site, v_who, now(), v_until, 10,
            'Cobertura: el sitio estaba sin guarda y sin turno cargado.', v_uid)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
  end;
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true);
  return v_id;
end $$;
revoke all on function public.site_cover_open(uuid, uuid, timestamptz, text) from public, anon;
grant execute on function public.site_cover_open(uuid, uuid, timestamptz, text) to authenticated;

-- Turnos que se pueden cubrir desde el sitio (ahora también el que ya tiene a alguien "en camino").
create or replace function public.site_cover_shifts(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('shift_id', sh.id, 'guard', p.full_name, 'starts_at', sh.starts_at,
                                        'ends_at', sh.ends_at, 'state', st.state)
                     order by sh.starts_at)
      from public.shifts sh
      join public.profiles p on p.id = sh.guard_id
      cross join lateral (select private.shift_state(sh.id) ->> 'state' as state) st
     where sh.site_id = p_site and not sh.cancelled
       and sh.starts_at <= now() + interval '12 hours' and sh.ends_at > now() - interval '1 hour'
       and st.state in ('programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto',
                        'reloj_revisar', 'cubierto_camino')),
    '[]'::jsonb);
end $$;
revoke all on function public.site_cover_shifts(uuid) from public, anon;
grant execute on function public.site_cover_shifts(uuid) to authenticated;

-- ---------- "Llegué al sitio" (con GPS dentro del radio) ----------
create or replace function public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  cov public.shift_events%rowtype;
  v_name text;
  v_role text := private.alert_actor_role();
  v_dist real;
  v_radius int;
  v_id uuid;
  v_hm text;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select e.* into cov from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
  if cov.id is null or cov.covered_by is distinct from v_uid then
    raise exception 'Usted no está cubriendo este turno.' using errcode = '42501';
  end if;
  if exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(v_site.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, v_site.lat, v_site.lng);

  if v_dist is null then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada sin GPS: no se aceptó.', null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false,
      'message', 'No se pudo leer su ubicación. Active el GPS, salga a un lugar abierto e intente de nuevo.');
  end if;
  if v_dist > v_radius then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'distance_m', round(v_dist), 'radius_m', v_radius,
      'message', 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.');
  end if;

  v_id := private.shift_apply(p_shift, 'cover_arrived', 'app', now(), v_uid,
    'Llegó al sitio, a ' || round(v_dist) || ' m del punto.', null, cov.id, null, null, v_name, v_role, null, cov.id);
  if v_id is null then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  v_hm := to_char(now() at time zone private.photo_tz(), 'HH24:MI');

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
  values (v_site.company_id, v_uid, 'shift_cover_arrived', v_uid,
          v_site.name || ' · llegó a cubrir a las ' || v_hm || ' a ' || round(v_dist) || ' m');
  perform private.cover_notify(v_id, v_site.company_id, 'arrive',
    '✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name,
    'Llegó al sitio a las ' || v_hm || ' (a ' || round(v_dist) || ' m del punto). El puesto está cubierto.',
    v_site.id, p_shift, v_uid);
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $$;
revoke all on function public.shift_cover_arrive(uuid, double precision, double precision) from public, anon;
grant execute on function public.shift_cover_arrive(uuid, double precision, double precision) to authenticated;

-- Mis coberturas pendientes de marcar llegada (para la pantalla de quien cubre: supervisor, admin o guarda).
create or replace function public.my_cover_pending()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'shift_id', sh.id, 'site_id', sh.site_id, 'site_name', st.name,
           'for_name', case when sh.guard_id = e.covered_by then null else p.full_name end,
           'marked_at', e.happened_at, 'from', e.cover_from, 'ends_at', sh.ends_at,
           'deadline', greatest(e.happened_at, e.cover_from) + make_interval(mins => c.cover_arrival_minutes))
         order by e.happened_at), '[]'::jsonb)
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
    join public.sites st on st.id = sh.site_id
    join public.companies c on c.id = sh.company_id
    left join public.profiles p on p.id = sh.guard_id
   where e.event = 'covered' and e.needs_arrival and e.covered_by = (select auth.uid())
     and not exists (select 1 from public.shift_events e2 where e2.event = 'covered' and e2.shift_id = e.shift_id
                      and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
$$;
revoke all on function public.my_cover_pending() from public, anon;
grant execute on function public.my_cover_pending() to authenticated;

-- El guarda que cubre ve también si ya marcó llegada.
create or replace function private.guard_covering(p_guard uuid, p_site uuid default null)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('shift_id', sh.id, 'site_id', sh.site_id, 'site_name', st.name,
                            'for_name', case when sh.guard_id = e.covered_by then null else p.full_name end,
                            'since', e.cover_from, 'ends_at', sh.ends_at,
                            'needs_arrival', e.needs_arrival,
                            'arrived_at', (select a.happened_at from public.shift_events a
                                            where a.event = 'cover_arrived' and a.ref_id = e.id limit 1),
                            'deadline', greatest(e.happened_at, e.cover_from) + make_interval(mins => c.cover_arrival_minutes))
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false)
    join public.sites st on st.id = sh.site_id
    join public.companies c on c.id = sh.company_id
    left join public.profiles p on p.id = sh.guard_id
   where e.event = 'covered' and e.covered_by = p_guard
     and (p_site is null or sh.site_id = p_site)
     and sh.ends_at > now() and (e.needs_arrival or now() >= e.cover_from)
     and not exists (select 1 from public.shift_events e2
                      where e2.event = 'covered' and e2.shift_id = e.shift_id and e2.happened_at > e.happened_at)
   order by e.cover_from desc
   limit 1
$$;
revoke all on function private.guard_covering(uuid, uuid) from public, anon, authenticated;

-- ---------- "Dijo que cubría y no ha llegado": alerta roja que sube sola al administrador ----------
create or replace function private.cover_arrival_tick() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  v_id uuid;
  v_n int := 0;
  u uuid;
  v_body text;
  v_hm text;
begin
  for r in
    select e.id as ev, e.company_id, e.site_id, e.shift_id, e.covered_by, e.covered_by_name, e.happened_at,
           e.cover_from, c.cover_arrival_minutes as mins, st.name as site_name, g.full_name as gname,
           sh.guard_id as shift_guard
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
      join public.sites st on st.id = e.site_id
      join public.companies c on c.id = e.company_id
      left join public.profiles g on g.id = sh.guard_id
     where e.event = 'covered' and e.needs_arrival
       and greatest(e.happened_at, e.cover_from) + make_interval(mins => c.cover_arrival_minutes) <= now()
       and e.happened_at > now() - interval '24 hours'
       and not exists (select 1 from public.shift_events e2 where e2.event = 'covered' and e2.shift_id = e.shift_id
                        and e2.happened_at > e.happened_at)
       and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
     limit 50
  loop
    v_hm := to_char(r.happened_at at time zone private.photo_tz(), 'HH24:MI');
    v_body := coalesce(r.covered_by_name, 'La persona') || ' dijo a las ' || v_hm || ' que cubría ' || r.site_name ||
              case when r.shift_guard is distinct from r.covered_by then ' (turno de ' || coalesce(r.gname, '?') || ')' else '' end ||
              ' y no ha marcado "Llegué al sitio" en ' || r.mins || ' minutos. El puesto puede estar sin guarda.';
    v_id := null;
    insert into public.alerts (company_id, site_id, guard_id, related_guard_id, source, source_id, severity, title, detail,
                               shift_id, case_state, escalated_at, escalated_name, escalated_auto)
    values (r.company_id, r.site_id, r.covered_by, case when r.shift_guard is distinct from r.covered_by then r.shift_guard end,
            'other', md5('coverlate|' || r.ev::text)::uuid, 'red',
            'Dijo que cubría y no ha llegado', v_body, r.shift_id, 'escalated', now(), 'Sistema', true)
    on conflict (source, source_id) do nothing
    returning id into v_id;
    if v_id is not null then
      v_n := v_n + 1;
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (r.company_id, v_id, r.site_id, r.covered_by, 'auto_escalated', 'Sistema', 'system',
              'Pasó solo al administrador y a monitoreo: ' || r.mins || ' minutos sin marcar llegada.');
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (r.company_id, v_id, r.site_id, 'Sistema', 'system', 'escalated',
              'Pasó solo al administrador y a monitoreo: ' || r.mins || ' minutos sin marcar llegada.');
      perform private.cover_notify(r.ev, r.company_id, 'late',
        '🔴 Dijo que cubría y no ha llegado: ' || r.site_name, v_body, r.site_id, r.shift_id);
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.cover_arrival_tick() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('cover-arrival') where exists (select 1 from cron.job where jobname = 'cover-arrival');
    perform cron.schedule('cover-arrival', '* * * * *', 'select private.cover_arrival_tick()');
  end if;
end $$;

-- Minutos configurables por empresa (administrador).
create or replace function public.set_cover_arrival_minutes(p_minutes int)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_company uuid;
begin
  if p_minutes is null or p_minutes < 5 or p_minutes > 480 then
    raise exception 'entre 5 y 480 minutos' using errcode = '22023';
  end if;
  select p.company_id into v_company from public.profiles p where p.id = (select auth.uid());
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.companies set cover_arrival_minutes = p_minutes where id = v_company;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'cover_arrival_set', p_minutes::text || ' min');
end $$;
revoke all on function public.set_cover_arrival_minutes(int) from public, anon;
grant execute on function public.set_cover_arrival_minutes(int) to authenticated;

create or replace function public.cover_arrival_minutes()
returns int
language sql stable security definer set search_path = '' as $$
  select c.cover_arrival_minutes from public.companies c
   where c.id = (select p.company_id from public.profiles p where p.id = (select auth.uid()))
$$;
revoke all on function public.cover_arrival_minutes() from public, anon;
grant execute on function public.cover_arrival_minutes() to authenticated;

-- ============================================================ SUPERVISOR SIN ACTIVIDAD: UN HECHO = UN CASO
-- Antes el aviso se repetía cada día (la llave llevaba la fecha) y no decía el motivo. Ahora:
--  * mientras haya un caso abierto del mismo supervisor, las repeticiones se suman a su línea de tiempo
--    (alerts.repeat_count, una por cada "límite de inactividad" que pasa) y NO se abre un número nuevo;
--  * si el caso se cerró y el supervisor vuelve a quedarse inactivo después de haber estado activo, se abre uno nuevo;
--  * dice el motivo: la alerta que no atendió (con enlace al caso), el sitio y la persona reales.
create or replace function private.supervisor_idle_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_id uuid;
  v_open public.alerts%rowtype;
  v_n int := 0;
  v_last timestamptz;
  v_hm text;
  u uuid;
  ua record;
  v_site uuid;
  v_sites text;
  v_detail text;
  v_rc int;
begin
  for r in
    select p.id, p.full_name, p.company_id, c.supervisor_idle_minutes as lim
      from public.profiles p join public.companies c on c.id = p.company_id
     where p.role::text = 'supervisor' and p.active
  loop
    v_last := private.supervisor_last_activity(r.id);
    if private.supervisor_sites_on_duty(r.id) > 0
       and coalesce(v_last, '-infinity'::timestamptz) < now() - make_interval(mins => r.lim) then
      v_hm := case when v_last is null then null else to_char(v_last at time zone private.photo_tz(), 'HH24:MI') end;
      -- El motivo: el aviso más viejo de sus sitios que nadie atendió.
      select a.id, a.case_no, a.title, a.site_id, s.name as site_name into ua
        from public.alerts a
        left join public.sites s on s.id = a.site_id
       where a.company_id = r.company_id and a.case_state in ('open', 'escalated')
         and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
         and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
         and a.title not like 'Supervisor sin actividad%' and a.title <> 'Dijo que cubría y no ha llegado'
         and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = r.id and ss.site_id = a.site_id)
       order by a.created_at limit 1;
      select ss.site_id, string_agg(distinct st.name, ', ') into v_site, v_sites
        from public.supervisor_sites ss
        join public.sites st on st.id = ss.site_id and st.active
        join public.shifts sh on sh.site_id = ss.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now()
       where ss.supervisor_id = r.id
       group by ss.site_id order by min(sh.starts_at) limit 1;
      v_detail := coalesce(r.full_name, 'El supervisor') || ' no ha usado la app ' ||
                  case when v_hm is null then 'en todo el turno' else 'desde las ' || v_hm end ||
                  ' (límite ' || r.lim || ' min) y tiene guardas de turno' ||
                  case when v_sites is not null then ' en ' || v_sites else '' end || '.' ||
                  case when ua.id is not null
                       then ' No atendió la alerta #' || coalesce(ua.case_no::text, '?') || ' ' || ua.title ||
                            case when ua.site_name is not null then ' en ' || ua.site_name else '' end || '.'
                       else '' end;

      select * into v_open from public.alerts a
       where a.company_id = r.company_id and a.source = 'other' and a.related_guard_id = r.id
         and a.title like 'Supervisor sin actividad%' and a.reviewed_at is null and a.case_state <> 'closed'
       order by a.created_at limit 1;

      if v_open.id is not null then
        -- Mismo hecho: se suma a su línea de tiempo, no se abre otro número.
        update public.alerts
           set site_id = coalesce(site_id, ua.site_id, v_site),
               related_alert_id = coalesce(related_alert_id, ua.id),
               detail = case when related_alert_id is null and ua.id is not null then v_detail else detail end
         where id = v_open.id;
        update public.alerts
           set repeat_count = repeat_count + 1, last_repeat_at = now()
         where id = v_open.id and coalesce(last_repeat_at, created_at) <= now() - make_interval(mins => r.lim)
        returning repeat_count into v_rc;
        if v_rc is not null then
          insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
          values (r.company_id, v_open.id, coalesce(v_open.site_id, ua.site_id, v_site), 'Sistema', 'system', 'timeline',
                  'Se repitió (' || v_rc || ' ' || case when v_rc = 1 then 'vez' else 'veces' end || '): sigue sin actividad' ||
                  case when v_hm is null then '.' else ' desde las ' || v_hm || '.' end);
        end if;
      else
        v_id := null;
        insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, related_guard_id, related_alert_id)
        values (r.company_id, coalesce(ua.site_id, v_site), 'other',
                md5('supidle|' || r.id::text || '|' ||
                    coalesce(v_last::text, to_char(now() at time zone private.photo_tz(), 'YYYY-MM-DD')))::uuid,
                'orange', 'Supervisor sin actividad: ' || coalesce(r.full_name, 'supervisor'), v_detail, r.id, ua.id)
        on conflict (source, source_id) do nothing
        returning id into v_id;
        if v_id is not null then
          v_n := v_n + 1;
          begin
            for u in select m.id from public.profiles m
                      where m.company_id = r.company_id and m.active and m.role::text in ('monitoreo', 'company_admin') loop
              perform private.push_enqueue(u, r.company_id, 'alert',
                '😴 Supervisor sin actividad: ' || coalesce(r.full_name, ''), left(v_detail, 300),
                'sup_idle:' || v_id::text || ':' || u::text,
                jsonb_build_object('alert_id', v_id, 'site_id', coalesce(ua.site_id, v_site)), interval '6 hours');
            end loop;
          exception when others then
            raise warning 'supervisor_idle_tick push: %', sqlerrm;
          end;
        end if;
      end if;
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'El supervisor volvió a estar activo o ya no hay guardas de turno.'
       where company_id = r.company_id and source = 'other' and related_guard_id = r.id
         and title like 'Supervisor sin actividad%' and reviewed_at is null and case_state <> 'closed';
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.supervisor_idle_tick() from public, anon, authenticated;

-- Limpieza única: los casos repetidos de la prueba real (mismo supervisor, mismo hecho) se unen al más viejo.
-- Los números no se borran: el repetido queda cerrado con la nota "Duplicado del caso #N".
do $mig$
declare
  r record;
  k public.alerts%rowtype;
begin
  for r in
    select a.company_id, a.related_guard_id as sup
      from public.alerts a
     where a.source = 'other' and a.title like 'Supervisor sin actividad%' and a.reviewed_at is null
       and a.case_state <> 'closed' and a.related_guard_id is not null
     group by 1, 2 having count(*) > 1
  loop
    select * into k from public.alerts a
     where a.company_id = r.company_id and a.related_guard_id = r.sup and a.source = 'other'
       and a.title like 'Supervisor sin actividad%' and a.reviewed_at is null and a.case_state <> 'closed'
     order by a.created_at limit 1;
    update public.alerts d
       set reviewed_at = now(), review_outcome = 'justified',
           review_note = 'Duplicado del caso #' || coalesce(k.case_no::text, '?') || ': es el mismo hecho, se unió a ese caso.'
     where d.company_id = r.company_id and d.related_guard_id = r.sup and d.source = 'other'
       and d.title like 'Supervisor sin actividad%' and d.reviewed_at is null and d.case_state <> 'closed' and d.id <> k.id;
    update public.alerts set repeat_count = repeat_count + (
        select count(*) from public.alerts d where d.review_note like 'Duplicado del caso #' || coalesce(k.case_no::text, '?') || '%'
           and d.company_id = r.company_id and d.related_guard_id = r.sup)::int
     where id = k.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, k.id, k.site_id, 'Sistema', 'system', 'timeline',
            'Se repitió: se unieron al caso los avisos duplicados del mismo hecho.');
  end loop;
end $mig$;
