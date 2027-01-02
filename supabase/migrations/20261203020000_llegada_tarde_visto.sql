-- Llegada tarde: aviso que se cierra con "Visto" (Isaac, 2026-12-02).
-- Antes la tarjeta del sitio quedaba naranja ("Guarda llegó tarde") todo el turno y nadie podía quitarla.
-- Ahora el supervisor del sitio o el administrador la marcan "Visto": la tarjeta vuelve a verde, y la
-- llegada tarde queda guardada para siempre (quién la vio y cuándo). Monitoreo la ve pero no la cierra.
-- Aditivo e idempotente. El historial no se borra ni se edita.

create table if not exists public.late_arrival_seen (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  shift_id uuid not null unique,                 -- un solo "Visto" por turno (sin llave foránea: el historial sobrevive)
  guard_id uuid references public.profiles(id) on delete set null,
  guard_name text,
  scheduled_at timestamptz not null,             -- a qué hora le tocaba
  started_at timestamptz not null,               -- a qué hora inició de verdad
  late_min int not null,                         -- minutos tarde (sin contar la tolerancia)
  seen_by uuid references public.profiles(id) on delete set null,
  seen_name text,
  seen_role text,
  seen_at timestamptz not null default now()
);
create index if not exists late_arrival_seen_guard_idx on public.late_arrival_seen (guard_id, seen_at desc);
create index if not exists late_arrival_seen_site_idx on public.late_arrival_seen (site_id, seen_at desc);
alter table public.late_arrival_seen enable row level security;
revoke all on public.late_arrival_seen from anon;
revoke insert, update, delete, truncate, references, trigger on public.late_arrival_seen from authenticated;
drop policy if exists late_arrival_seen_select on public.late_arrival_seen;
create policy late_arrival_seen_select on public.late_arrival_seen for select to authenticated
  using (
    private.is_admin_of(company_id)
    or (private.user_role() = 'supervisor' and private.sees_site(site_id))
    or private.monitor_company() = company_id);

-- Lo que se registra no se cambia ni se borra.
drop trigger if exists trg_late_arrival_seen_fixed on public.late_arrival_seen;
create trigger trg_late_arrival_seen_fixed before update or delete on public.late_arrival_seen
  for each row execute function private.no_edit_log();

-- ---------- Llegada del guarda: una sola verdad ----------
-- Antes la app decía a la vez "en el puesto desde las 15:44" y "no ha iniciado turno". La llegada ahora sale de:
--   1) iniciar turno en la app (cara + GPS), o
--   2) recibir el puesto (relevo) en ese sitio: está ahí aunque no inició turno en la app, o
--   3) una marca manual de supervisor, administrador o monitoreo, con motivo (queda guardada).
-- Nunca se inventa un inicio de turno con cara: la marca manual es otra cosa y se ve como tal.
create table if not exists public.arrival_marks (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  shift_id uuid not null unique,
  guard_id uuid references public.profiles(id) on delete set null,
  guard_name text,
  arrived_at timestamptz not null default now(),
  reason text not null check (length(btrim(reason)) between 3 and 300),
  marked_by uuid references public.profiles(id) on delete set null,
  marked_name text,
  marked_role text
);
alter table public.arrival_marks enable row level security;
revoke all on public.arrival_marks from anon;
revoke insert, update, delete, truncate, references, trigger on public.arrival_marks from authenticated;
drop policy if exists arrival_marks_select on public.arrival_marks;
create policy arrival_marks_select on public.arrival_marks for select to authenticated
  using (
    private.is_admin_of(company_id)
    or (private.user_role() = 'supervisor' and private.sees_site(site_id))
    or private.monitor_company() = company_id);
drop trigger if exists trg_arrival_marks_fixed on public.arrival_marks;
create trigger trg_arrival_marks_fixed before update or delete on public.arrival_marks
  for each row execute function private.no_edit_log();

-- Puntualidad del sitio: trae el id del turno, cómo se supo la llegada y, si ya se marcó "Visto", quién y cuándo.
-- El estado pasa de 'late' a 'late_seen' (los teléfonos con la versión vieja ya no lo ven naranja).
create or replace function private.site_punctuality(p_site uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $f$
  select jsonb_build_object(
    'shift_id', sh.id,
    'name', p.full_name,
    'scheduled', sh.starts_at,
    'grace', sh.grace_minutes,
    'started_at', v.started,
    'via', v.via,
    'arrival_reason', v.reason,
    'late_min', case when v.started is not null
                     then greatest(0, floor(extract(epoch from (v.started - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.seen_name, lc.closed_name, v.who),
    'seen_at', coalesce(seen.seen_at, lc.closed_at, case when v.via = 'manual' then v.started end),
    'status', case
      when v.started is null and now() > sh.starts_at + make_interval(mins => sh.grace_minutes) then 'missing'
      when v.started is null then 'waiting'
      when v.started > sh.starts_at + make_interval(mins => sh.grace_minutes) then
        -- Si alguien marcó la llegada a mano, ya la revisó: no hace falta otro "Visto".
        case when seen.id is not null or lc.closed_at is not null or v.via = 'manual' then 'late_seen' else 'late' end
      else 'on_time' end)
  from public.shifts sh
  left join public.profiles p on p.id = sh.guard_id
  left join lateral (
    select x.started, x.via, x.reason, x.who from (
      select min(coalesce(sv.happened_at, sv.created_at)) as started, 'app'::text as via, null::text as reason, null::text as who, 1 as pr
        from public.shift_verifications sv
       where sv.guard_id = sh.guard_id and sv.site_id = sh.site_id and sv.kind = 'shift_start'
         and coalesce(sv.happened_at, sv.created_at) between sh.starts_at - interval '2 hours' and sh.ends_at
      union all
      select min(coalesce(h.happened_at, h.created_at)), 'handover', null, null, 2
        from public.post_handovers h
       where h.actor_id = sh.guard_id and h.site_id = sh.site_id and h.kind = 'reception'
         and coalesce(h.happened_at, h.created_at) between sh.starts_at - interval '2 hours' and sh.ends_at
      union all
      select m.arrived_at, 'manual', m.reason, m.marked_name, 3 from public.arrival_marks m where m.shift_id = sh.id
    ) x where x.started is not null order by x.pr limit 1
  ) v on true
  left join public.late_arrival_seen seen on seen.shift_id = sh.id
  -- Si el caso "El guarda no ha iniciado su turno" ya se cerró (justificada o falta), el naranja también se apaga.
  left join lateral (
    select a.closed_name, a.closed_at from public.alerts a
     where a.source = 'late_start' and a.source_id = md5(sh.id::text || '|late')::uuid and a.case_state = 'closed'
       and a.closed_at is not null and a.closed_role is distinct from 'system'
     limit 1
  ) lc on true
  where sh.site_id = p_site and not coalesce(sh.cancelled, false)
    and sh.starts_at <= now() and sh.starts_at > now() - interval '24 hours'
  order by sh.starts_at desc
  limit 1
$f$;
revoke all on function private.site_punctuality(uuid) from public, anon, authenticated;

-- Cuando el guarda recibe el puesto, se cierran solos los avisos "no ha iniciado su turno" / "sigue sin guarda".
create or replace function private.arrival_close_on_handover() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.kind = 'reception' and new.actor_id is not null then
      perform private.late_start_close(new.actor_id, new.site_id, coalesce(new.happened_at, new.created_at));
    end if;
  exception when others then
    raise warning 'arrival_close_on_handover: %', sqlerrm;  -- nunca deshacer la recepción del puesto
  end;
  return null;
end $$;
revoke all on function private.arrival_close_on_handover() from public, anon, authenticated;
drop trigger if exists trg_arrival_close_on_handover on public.post_handovers;
create trigger trg_arrival_close_on_handover after insert on public.post_handovers
  for each row execute function private.arrival_close_on_handover();

-- Marcar la llegada a mano (supervisor del sitio, administrador o monitoreo): con motivo, queda guardado.
create or replace function public.mark_arrival(p_shift uuid, p_reason text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_gname text;
  v_reason text := left(btrim(coalesce(p_reason, '')), 300);
  v_role text := private.alert_actor_role();
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null
     or not (private.photo_manages_site(v_site.id) or private.monitor_company() = v_site.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if length(v_reason) < 3 then
    raise exception 'Escribe el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if exists (select 1 from public.arrival_marks where shift_id = p_shift) then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  insert into public.arrival_marks (company_id, site_id, shift_id, guard_id, guard_name, reason, marked_by, marked_name, marked_role)
  values (v_site.company_id, v_site.id, p_shift, sh.guard_id, v_gname, v_reason, v_uid, v_name, v_role)
  on conflict (shift_id) do nothing;
  perform private.late_start_close(sh.guard_id, sh.site_id, now());
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'arrival_marked', sh.guard_id,
          v_site.name || ' · ' || coalesce(v_gname, '') || ' · ' || v_reason);
end $$;
revoke all on function public.mark_arrival(uuid, text) from public, anon;
grant execute on function public.mark_arrival(uuid, text) to authenticated;

-- "Sigue sin guarda / no ha iniciado": ya no salta si el guarda recibió el puesto o alguien marcó su llegada.
create or replace function private.start_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  sh record;
  v_n int;
  v_alerts int := 0;
  v_late int;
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
       and not exists (
         select 1 from public.shift_verifications sv
          where sv.guard_id = x.guard_id and sv.site_id = x.site_id and sv.kind = 'shift_start'
            and coalesce(sv.happened_at, sv.created_at) between x.starts_at - interval '2 hours' and x.ends_at)
       and not exists (
         select 1 from public.post_handovers h
          where h.actor_id = x.guard_id and h.site_id = x.site_id and h.kind = 'reception'
            and coalesce(h.happened_at, h.created_at) between x.starts_at - interval '2 hours' and x.ends_at)
       and not exists (select 1 from public.arrival_marks m where m.shift_id = x.id)
  loop
    v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
            'El guarda no ha iniciado su turno',
            sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
            to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') || ' y no ha iniciado turno.')
    on conflict (source, source_id) do nothing;
    get diagnostics v_n = row_count;
    v_alerts := v_alerts + v_n;
    if v_late >= 30 then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
              'El puesto sigue sin guarda (30 min)',
              sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
              to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') ||
              '. Confirme si viene o mande a alguien.')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_alerts := v_alerts + v_n;
    end if;
  end loop;
  return jsonb_build_object('late_start_alerts', v_alerts);
end $$;
revoke execute on function private.start_tick() from public, anon, authenticated;

-- Ya abiertos: el guarda que ya recibió el puesto no debe seguir con "no ha iniciado".
select private.late_start_close(h.actor_id, h.site_id, coalesce(h.happened_at, h.created_at))
  from public.post_handovers h
 where h.kind = 'reception' and h.actor_id is not null and h.created_at > now() - interval '3 days'
   and exists (select 1 from public.alerts a
                where a.source = 'late_start' and a.guard_id = h.actor_id and a.site_id = h.site_id
                  and a.resolved_at is null);

-- "Visto": solo supervisor del sitio y administradores (monitoreo no cierra). Repetirlo no hace nada.
create or replace function public.mark_late_seen(p_shift uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_p jsonb;
  v_name text;
  v_role text := private.user_role()::text;
  v_guard uuid;
begin
  select s.* into v_site from public.shifts sh join public.sites s on s.id = sh.site_id where sh.id = p_shift;
  if v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if exists (select 1 from public.late_arrival_seen where shift_id = p_shift) then
    return;  -- ya estaba visto
  end if;
  v_p := private.site_punctuality(v_site.id);
  if v_p is null or v_p ->> 'shift_id' <> p_shift::text or v_p ->> 'status' <> 'late' then
    raise exception 'Ese aviso ya no está activo.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select guard_id into v_guard from public.shifts where id = p_shift;
  insert into public.late_arrival_seen
    (company_id, site_id, shift_id, guard_id, guard_name, scheduled_at, started_at, late_min, seen_by, seen_name, seen_role)
  values (v_site.company_id, v_site.id, p_shift, v_guard, v_p ->> 'name',
          (v_p ->> 'scheduled')::timestamptz, (v_p ->> 'started_at')::timestamptz,
          coalesce((v_p ->> 'late_min')::int, 0), v_uid, v_name,
          case when v_role = 'supervisor' then 'supervisor' else 'admin' end)
  on conflict (shift_id) do nothing;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'late_arrival_seen', v_guard,
          v_site.name || ' · ' || coalesce(v_p ->> 'name', '') || ' · ' || coalesce(v_p ->> 'late_min', '0') || ' min tarde');
end $$;
revoke all on function public.mark_late_seen(uuid) from public, anon;
grant execute on function public.mark_late_seen(uuid) to authenticated;

-- ---------- Visita u obrero que no salió: al registrar la salida, el aviso se cierra solo ----------
create or replace function private.entry_exit_close_alerts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.status = 'exited' and old.status is distinct from 'exited' then
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Salió a las ' || to_char(new.exited_at at time zone private.photo_tz(), 'HH24:MI')
       where source in ('overstay', 'curfew') and source_id = new.id and reviewed_at is null;
    end if;
  exception when others then
    raise warning 'entry_exit_close_alerts: %', sqlerrm;  -- nunca deshacer la salida
  end;
  return null;
end $$;
revoke all on function private.entry_exit_close_alerts() from public, anon, authenticated;
drop trigger if exists trg_entry_exit_close_alerts on public.access_entries;
create trigger trg_entry_exit_close_alerts after update of status on public.access_entries
  for each row execute function private.entry_exit_close_alerts();

-- Los que ya quedaron abiertos aunque la persona ya salió.
update public.alerts a
   set reviewed_at = now(), review_outcome = 'justified',
       review_note = 'Salió a las ' || to_char(e.exited_at at time zone private.photo_tz(), 'HH24:MI')
  from public.access_entries e
 where a.source in ('overstay', 'curfew') and a.source_id = e.id and a.reviewed_at is null and e.status = 'exited';

-- ---------- Un solo conteo de "pendientes" para supervisor y monitoreo ----------
-- Igual que la lista de alertas: lo que pasó al administrador ya no cuenta como pendiente de ellos.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.supervisor_overview()'::regprocedure);
  if position('a.case_state <> ''escalated''' in d) > 0 then return; end if;  -- ya aplicado
  if position('and a.response_kind is null and a.reviewed_at is null' in d) = 0 then
    raise exception 'supervisor_overview cambió: revisar a mano';
  end if;
  d := replace(d, 'and a.response_kind is null and a.reviewed_at is null',
    'and a.reviewed_at is null and a.case_state <> ''escalated''
           and (case when a.guard_id is not null then a.case_state = ''open'' and not (a.review_pending and a.resolved_at is not null)
                     else (a.response_kind is null or a.response_kind = ''text''
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)');
  execute d;
end $mig$;

-- ---------- Turnos: las alertas del turno cuentan, y la llegada es la misma que en el tablero ----------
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
    a.arrived_at,
        case
            when a.arrived_at is null then null::integer
            else greatest(0::numeric, ceil(extract(epoch from a.arrived_at - s.starts_at) / 60::numeric))::integer
        end as late_minutes,
    coalesce(v.checks, 0::bigint) as checks,
    greatest(coalesce(v.flags, 0::bigint), coalesce(al.n, 0::bigint)) as flags,
        case
            when s.cancelled then 'cancelado'::text
            when a.arrived_at is not null and a.arrived_at <= (s.starts_at + make_interval(mins => s.grace_minutes)) then 'a_tiempo'::text
            when a.arrived_at is not null then 'tarde'::text
            when now() < s.starts_at then 'programado'::text
            when now() <= (s.starts_at + make_interval(mins => s.grace_minutes)) then 'por_iniciar'::text
            when now() <= s.ends_at then 'sin_llegada'::text
            else 'ausente'::text
        end as status
   from public.shifts s
     left join lateral ( select min(coalesce(sv.happened_at, sv.created_at)) filter (where sv.kind = 'shift_start'::text) as arrived_at,
            count(*) as checks,
            count(*) filter (where sv.flagged) as flags
           from public.shift_verifications sv
          where sv.guard_id = s.guard_id and sv.site_id = s.site_id
            and coalesce(sv.happened_at, sv.created_at) >= (s.starts_at - '02:00:00'::interval)
            and coalesce(sv.happened_at, sv.created_at) <= s.ends_at) v on true
     left join lateral ( select count(*) as n from public.alerts x
          where x.guard_id = s.guard_id and x.site_id = s.site_id
            and x.created_at >= s.starts_at and x.created_at <= s.ends_at) al on true
     left join lateral ( select min(t) as arrived_at from (
            select v.arrived_at as t
            union all
            select min(coalesce(h.happened_at, h.created_at)) from public.post_handovers h
             where h.actor_id = s.guard_id and h.site_id = s.site_id and h.kind = 'reception'
               and coalesce(h.happened_at, h.created_at) between s.starts_at - interval '2 hours' and s.ends_at
            union all
            select m.arrived_at from public.arrival_marks m where m.shift_id = s.id) q) a on true;

-- ---------- Turno ausente: cerrar la falta (justificada o no) con nota; queda en el historial del guarda ----------
create or replace function public.close_shift_absence(p_shift uuid, p_outcome text, p_note text)
returns int
language plpgsql volatile security definer set search_path = ''
as $$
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
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
          'El guarda no ha iniciado su turno',
          v_site.name || ': ' || coalesce(v_gname, 'El guarda') || ' debía entrar a las ' ||
          to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') || ' y no inició turno.')
  on conflict (source, source_id) do nothing;
  for r in
    select a.id from public.alerts a
     where a.source = 'late_start' and a.source_id in (md5(sh.id::text || '|late')::uuid, md5(sh.id::text || '|30')::uuid)
       and a.case_state <> 'closed'
  loop
    perform public.case_close(r.id, p_outcome, case when p_outcome = 'fault' then 'late' end, p_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function public.close_shift_absence(uuid, text, text) from public, anon;
grant execute on function public.close_shift_absence(uuid, text, text) to authenticated;

-- ---------- Condómino: si rechazan su permiso de obra, se entera (con la nota) ----------
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.my_unit_activity(uuid)'::regprocedure);
  if position('''rejected'' and w.reviewed_at' in d) > 0 then return; end if;  -- ya aplicado
  if position('and w.status in (''pending'', ''approved'')' in d) = 0 then
    raise exception 'my_unit_activity cambió: revisar a mano';
  end if;
  d := replace(d, 'and w.status in (''pending'', ''approved'')',
    'and (w.status in (''pending'', ''approved'') or (w.status = ''rejected'' and w.reviewed_at > now() - interval ''14 days''))');
  d := replace(d, 'where w.unit_id = p_unit and w.ends_on >= private.gt_today()',
                  'where w.unit_id = p_unit and (w.ends_on >= private.gt_today() or w.status = ''rejected'')');
  execute d;
end $mig$;

create or replace function private.works_rejected_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.status = 'rejected' and old.status is distinct from 'rejected' and new.requested_by is not null then
      perform private.push_enqueue(new.requested_by, new.company_id, 'notice', 'Permiso de obra rechazado',
        left(new.description, 120) || coalesce(' · ' || nullif(new.review_note, ''), ''),
        'works_rejected:' || new.id::text, jsonb_build_object('permit_id', new.id), interval '24 hours');
    end if;
  exception when others then
    raise warning 'works_rejected_notify: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.works_rejected_notify() from public, anon, authenticated;
drop trigger if exists trg_works_rejected_notify on public.works_permits;
create trigger trg_works_rejected_notify after update of status on public.works_permits
  for each row execute function private.works_rejected_notify();

-- ---------- "El puesto sigue sin guarda (30 min)": al llegar el guarda, el sistema cierra el caso ----------
-- La falta del guarda ya queda en el aviso naranja ("no ha iniciado su turno"); el rojo era solo la alarma.
-- Antes quedaba rojo y "por atender" aunque el guarda ya estaba. Ahora cierra solo y deja constancia.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('private.alert_case_sync()'::regprocedure);
  if position('new.severity = ''orange'' then ''late''' in d) = 0 then
    if position('when new.source = ''late_start'' then ''late''' in d) = 0 then
      raise exception 'alert_case_sync cambió: revisar a mano';
    end if;
    d := replace(d, 'when new.source = ''late_start'' then ''late''',
                    'when new.source = ''late_start'' and new.severity = ''orange'' then ''late''');
    execute d;
  end if;
end $mig$;

-- Los rojos que ya estaban resueltos por el sistema y seguían abiertos.
update public.alerts
   set case_state = 'closed', case_outcome = 'justified', review_pending = false, suggested_fault = null,
       case_note = 'El guarda llegó; la llegada tarde queda en su aviso aparte',
       closed_at = coalesce(resolved_at, now()), closed_name = 'Sistema', closed_role = 'system',
       reviewed_at = coalesce(reviewed_at, resolved_at, now()), review_outcome = coalesce(review_outcome, 'justified')
 where source = 'late_start' and severity = 'red' and resolved_at is not null and case_state <> 'closed';
