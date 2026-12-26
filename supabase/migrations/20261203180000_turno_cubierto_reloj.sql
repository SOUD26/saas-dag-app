-- Tanda 3 (2026-12-03): turno "Cubierto" + reloj del teléfono contra el reloj del servidor.
--
-- CUBIERTO: si el guarda asignado avisa que no llega, se enferma o se retira, el supervisor (o el admin) anota
--   quién cubre de verdad (otro guarda, o él mismo) y desde qué hora. Se puede desde: programado, esperando,
--   sin llegada, ausente, en el puesto, tarde y tarde visto. Queda en shift_events (quién cubrió, desde cuándo,
--   por qué) y es la base de la futura planilla. En pantalla nunca se dice "horas extra".
-- RELOJ: shift_events guarda la hora del teléfono (phone_at) y la del servidor (created_at). Si el teléfono
--   avisa que su reloj cambió, o si traía una hora del futuro, la llegada NO recibe puntualidad automática:
--   queda "Hora por revisar" hasta que un supervisor/admin decida (aceptar la hora del teléfono o usar la del servidor).

alter table public.shift_events drop constraint if exists shift_events_event_check;
alter table public.shift_events add constraint shift_events_event_check
  check (event in ('arrival', 'late_seen', 'absence_closed', 'delivered', 'covered', 'clock_flag', 'clock_review'));
alter table public.shift_events
  add column if not exists phone_at timestamptz,          -- hora que traía el teléfono
  add column if not exists clock_suspect boolean not null default false,
  add column if not exists ref_id uuid,                   -- la llegada a la que se refiere una marca/revisión de reloj
  add column if not exists decision text check (decision in ('accept', 'adjust')),
  add column if not exists covered_by uuid references public.profiles(id) on delete set null,
  add column if not exists covered_by_name text,
  add column if not exists cover_from timestamptz,
  add column if not exists cover_kind text check (cover_kind in ('guard', 'supervisor', 'admin'));
create index if not exists shift_events_ref_idx on public.shift_events (ref_id) where ref_id is not null;
update public.shift_events set phone_at = happened_at where phone_at is null;

-- ---------- EL ESTADO DEL TURNO (v2: + cubierto, + reloj_revisar) ----------
-- Estados: programado, esperando, en_puesto, tarde, tarde_visto, sin_llegada, ausente, falta, falta_justificada,
--          terminado, cancelado, cubierto, reloj_revisar.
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
    'state', case
      when coalesce(sh.cancelled, false) then 'cancelado'
      when cov.id is not null then 'cubierto'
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

-- ---------- LA PUERTA ÚNICA (v2) ----------
drop function if exists private.shift_apply(uuid, text, text, timestamptz, uuid, text, text, uuid, uuid, uuid, text, text);
create or replace function private.shift_apply(
  p_shift uuid, p_event text, p_via text, p_at timestamptz, p_actor uuid default null,
  p_reason text default null, p_outcome text default null, p_source uuid default null,
  p_guard uuid default null, p_site uuid default null, p_actor_name text default null, p_actor_role text default null,
  p_decision text default null, p_ref uuid default null,
  p_covered_by uuid default null, p_covered_name text default null, p_cover_from timestamptz default null,
  p_cover_kind text default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  sh public.shifts%rowtype;
  v_guard uuid := p_guard;
  v_site uuid := p_site;
  v_company uuid;
  v_state text;
  v_name text := p_actor_name;
  v_role text := p_actor_role;
  v_id uuid;
  v_at timestamptz := coalesce(p_at, now());
  v_future boolean := false;
begin
  if p_shift is not null then
    select * into sh from public.shifts where id = p_shift;
    v_guard := coalesce(sh.guard_id, v_guard);
    v_site := coalesce(sh.site_id, v_site);
    v_company := sh.company_id;
  end if;
  if v_company is null and v_site is not null then
    select company_id into v_company from public.sites where id = v_site;
  end if;
  if v_company is null then
    raise exception 'turno sin sitio' using errcode = '22023';
  end if;

  -- Una hora del futuro no existe: se usa la del servidor y se marca para revisión.
  if p_event = 'arrival' and p_via in ('app', 'handover') and v_at > now() + interval '5 minutes' then
    v_future := true;
    v_at := now();
  end if;

  -- Transiciones que las personas piden a mano: la base las valida.
  if p_shift is not null and (p_via = 'manual' or p_event in ('late_seen', 'absence_closed', 'covered', 'clock_review')) then
    v_state := private.shift_state(p_shift) ->> 'state';
    if p_event = 'arrival' and p_via = 'manual' and v_state not in ('esperando', 'sin_llegada', 'ausente') then
      raise exception 'Este turno ya tiene llegada o no admite marcarla (estado: %).', v_state using errcode = '22023';
    end if;
    if p_event = 'late_seen' and v_state <> 'tarde' then
      raise exception 'Ese aviso ya no está activo.' using errcode = '22023';
    end if;
    if p_event = 'covered' and v_state not in
       ('programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto', 'reloj_revisar') then
      raise exception 'Este turno ya no se puede cubrir (estado: %).', v_state using errcode = '22023';
    end if;
    if p_event = 'clock_review' and v_state <> 'reloj_revisar' then
      raise exception 'Esa hora ya fue revisada.' using errcode = '22023';
    end if;
  end if;

  if v_name is null and p_actor is not null then
    select full_name, role::text into v_name, v_role from public.profiles where id = p_actor;
  end if;

  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at,
                                   actor_id, actor_name, actor_role, reason, outcome, source_id,
                                   phone_at, clock_suspect, ref_id, decision,
                                   covered_by, covered_by_name, cover_from, cover_kind)
  values (v_company, v_site, p_shift, v_guard, p_event, p_via, v_at,
          p_actor, v_name, v_role, p_reason, p_outcome, p_source,
          p_at, p_event = 'clock_flag', p_ref, p_decision,
          p_covered_by, p_covered_name, p_cover_from, p_cover_kind)
  on conflict (event, source_id) where source_id is not null do nothing
  returning id into v_id;

  if v_future and v_id is not null then
    insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, reason,
                                     source_id, phone_at, clock_suspect, ref_id)
    values (v_company, v_site, p_shift, v_guard, 'clock_flag', 'app', now(),
            'El teléfono traía una hora del futuro: se usó la del servidor.', v_id, p_at, true, v_id)
    on conflict (event, source_id) where source_id is not null do nothing;
  end if;
  return v_id;
end $$;
revoke all on function private.shift_apply(uuid, text, text, timestamptz, uuid, text, text, uuid, uuid, uuid, text, text,
  text, uuid, uuid, text, timestamptz, text) from public, anon, authenticated;

-- ---------- Quién puede cubrir un turno (lista para la pantalla) ----------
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
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name) order by p.full_name)
      from public.guard_sites gs
      join public.profiles p on p.id = gs.guard_id and p.active
     where gs.site_id = sh.site_id and gs.active and gs.guard_id <> coalesce(sh.guard_id, gs.guard_id)
  ), '[]'::jsonb);
end $$;
revoke all on function public.shift_cover_candidates(uuid) from public, anon;
grant execute on function public.shift_cover_candidates(uuid) to authenticated;

-- ---------- Cubrir un turno ----------
-- p_covered_by vacío = cubre quien está llamando (supervisor o admin). Con id = ese guarda del sitio.
create or replace function public.shift_cover(p_shift uuid, p_covered_by uuid, p_from timestamptz, p_note text)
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
  v_from timestamptz := coalesce(p_from, now());
  v_note text := left(btrim(coalesce(p_note, '')), 300);
  v_gname text;
  v_text text;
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
  if v_from < sh.starts_at - interval '1 hour' or v_from > sh.ends_at then
    raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
  end if;
  if v_from > now() + interval '15 minutes' then
    raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  select full_name into v_who_name from public.profiles where id = v_who;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id then
      raise exception 'Ese es el guarda del turno. Elija a quien lo cubre.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.guard_sites gs join public.profiles p on p.id = gs.guard_id and p.active
                    where gs.guard_id = p_covered_by and gs.site_id = v_site.id and gs.active) then
      raise exception 'Ese guarda no está asignado a este sitio.' using errcode = '22023';
    end if;
    v_kind := 'guard';
  end if;

  perform private.shift_apply(p_shift, 'covered', 'manual', now(), v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);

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
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · ' || v_note);
end $$;
revoke all on function public.shift_cover(uuid, uuid, timestamptz, text) from public, anon;
grant execute on function public.shift_cover(uuid, uuid, timestamptz, text) to authenticated;

-- ---------- El teléfono avisa que su reloj cambió ----------
-- p_since = la última hora en que el reloj del teléfono estaba bien. Toda llegada hecha desde entonces queda
-- marcada: no recibe puntualidad automática hasta que un supervisor/admin la revise.
create or replace function public.report_clock_jump(p_id uuid, p_since timestamptz, p_offset_s integer)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  r record;
  v_n int := 0;
  v_id uuid;
begin
  if v_uid is null or private.user_role() <> 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  for r in
    select e.id, e.shift_id, e.site_id from public.shift_events e
     where e.event = 'arrival' and e.guard_id = v_uid and e.via in ('app', 'handover')
       and coalesce(e.phone_at, e.happened_at) >= greatest(p_since, now() - interval '3 days') - interval '1 minute'
  loop
    v_id := private.shift_apply(r.shift_id, 'clock_flag', 'app', now(), v_uid,
                                'El reloj del teléfono cambió (' || coalesce(p_offset_s, 0) || ' s de diferencia con el servidor).',
                                null, r.id, v_uid, r.site_id, null, null, null, r.id);
    if v_id is not null then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $$;
revoke all on function public.report_clock_jump(uuid, timestamptz, integer) from public, anon;
grant execute on function public.report_clock_jump(uuid, timestamptz, integer) to authenticated;

-- ---------- Decidir qué hora vale ----------
create or replace function public.shift_clock_review(p_shift uuid, p_decision text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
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
         and e.happened_at between sh.starts_at - interval '2 hours' and sh.ends_at))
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
end $$;
revoke all on function public.shift_clock_review(uuid, text) from public, anon;
grant execute on function public.shift_clock_review(uuid, text) to authenticated;

-- ---------- Lecturas: puntualidad del sitio y lista de Turnos conocen los estados nuevos ----------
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
            when 'reloj_revisar' then 'reloj_revisar'
            when 'tarde' then 'tarde'
            when 'tarde_visto' then 'tarde'
            else 'a_tiempo'
        end as status,
    q.st ->> 'covered_by_name' as covered_by_name,
    (q.st ->> 'covered_from')::timestamptz as covered_from,
    q.st ->> 'cover_note' as cover_note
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

-- ---------- Quien cubre un turno aparece como "Cubriendo a X desde HH:MM" (nunca "sin turno cargado") ----------
create or replace function private.guard_covering(p_guard uuid, p_site uuid default null)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('shift_id', sh.id, 'site_id', sh.site_id, 'site_name', st.name,
                            'for_name', p.full_name, 'since', e.cover_from, 'ends_at', sh.ends_at)
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false)
    join public.sites st on st.id = sh.site_id
    left join public.profiles p on p.id = sh.guard_id
   where e.event = 'covered' and e.covered_by = p_guard
     and (p_site is null or sh.site_id = p_site)
     and now() between e.cover_from and sh.ends_at
     and not exists (select 1 from public.shift_events e2
                      where e2.event = 'covered' and e2.shift_id = e.shift_id and e2.happened_at > e.happened_at)
   order by e.cover_from desc
   limit 1
$$;
revoke all on function private.guard_covering(uuid, uuid) from public, anon, authenticated;

do $mig$
declare d text;
begin
  d := pg_get_functiondef('private.guard_duty(uuid,uuid,timestamptz)'::regprocedure);
  if position('guard_covering' in d) = 0 then
    if position('''on_post_since'', p_since,' in d) = 0 then raise exception 'guard_duty cambió: revisar a mano'; end if;
    d := replace(d, '''on_post_since'', p_since,', '''on_post_since'', p_since, ''covering'', private.guard_covering(p_guard, p_site),');
    execute d;
  end if;
  d := pg_get_functiondef('public.guard_context()'::regprocedure);
  if position('guard_covering' in d) = 0 then
    if position('''duty'', private.guard_duty_now(v_uid),' in d) = 0 then raise exception 'guard_context cambió: revisar a mano'; end if;
    d := replace(d, '''duty'', private.guard_duty_now(v_uid),', '''duty'', private.guard_duty_now(v_uid), ''covering'', private.guard_covering(v_uid),');
    execute d;
  end if;
end $mig$;
