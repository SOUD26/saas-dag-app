-- "Voy a cubrir" desde la alerta (2026-12-04, pedido de Isaac).
-- Quien responde a "Puesto sin guarda" / "El guarda no ha iniciado su turno" con "Voy a cubrir" usa el mismo flujo de
-- cubrir (en camino -> "Llegué al sitio" con GPS) y dice en cuántos minutos llega. Al confirmar:
--  * la alerta baja de rojo a amarillo ("En camino") y NO se cierra; la tarjeta y el caso dicen quién va y a qué hora llega;
--  * administrador y monitoreo reciben aviso (cover_notify) y todo queda en la conversación y en la bitácora del sitio;
--  * si pasa la hora estimada (o el límite de la empresa, el menor) sin "Llegué al sitio", la MISMA alerta vuelve a rojo
--    y sube al administrador (no se abre otro caso);
--  * al llegar queda "Cubierto" (verde en pantalla). Cerrar el caso sigue siendo manual, con su resultado.
-- Vale para cualquier entrada que cubra (tarjeta del sitio, turnos, alerta): todas pasan por shift_cover / site_cover_open.
-- Si la misma persona ya iba en camino, solo se actualiza la hora estimada: no se duplica el cubrir.

alter table public.alerts
  add column if not exists cover_state text check (cover_state in ('en_camino', 'cubierto', 'tarde')),
  add column if not exists cover_event uuid,
  add column if not exists cover_shift uuid,
  add column if not exists cover_by uuid,
  add column if not exists cover_name text,
  add column if not exists cover_eta timestamptz,
  add column if not exists cover_since timestamptz;
create index if not exists alerts_cover_event_idx on public.alerts (cover_event) where cover_event is not null;

-- Hora estimada de llegada de cada cubrir (shift_events es solo-agregar, por eso va aparte).
create table if not exists public.shift_cover_eta (
  event_id uuid primary key references public.shift_events(id),
  eta timestamptz not null,
  set_at timestamptz not null default now()
);
alter table public.shift_cover_eta enable row level security;
revoke all on public.shift_cover_eta from anon, authenticated;

-- Hora límite para marcar llegada: la estimada o el límite de la empresa, la que llegue primero.
create or replace function private.cover_deadline(p_ev uuid, p_happened timestamptz, p_from timestamptz, p_mins int)
returns timestamptz
language sql stable security definer set search_path = ''
as $$
  select least(greatest(p_happened, p_from) + make_interval(mins => p_mins),
               coalesce((select t.eta from public.shift_cover_eta t where t.event_id = p_ev), 'infinity'::timestamptz))
$$;
revoke all on function private.cover_deadline(uuid, timestamptz, timestamptz, int) from public, anon, authenticated;

-- Liga a la cobertura las alertas abiertas de "puesto sin guarda" / "no inició turno" del sitio:
-- bajan a amarillo "En camino", quedan abiertas y anotan quién va y cuándo llega.
create or replace function private.cover_link(p_ev uuid, p_shift uuid, p_eta timestamptz, p_note text, p_same boolean)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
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
  v_hm := to_char(p_eta at time zone private.photo_tz(), 'HH24:MI');
  v_text := case when p_same then 'Cambió la hora estimada: ' || coalesce(ev.covered_by_name, 'quien cubre') || ' llega a las ' || coalesce(v_hm, '?') || '.'
                 else coalesce(ev.covered_by_name, 'Alguien') || ' va en camino a cubrir el puesto'
                      || case when v_hm is not null then ' · llega a las ' || v_hm else '' end || '.' end;
  for r in
    update public.alerts a
       set severity = 'yellow', cover_state = 'en_camino', cover_event = p_ev, cover_shift = p_shift,
           cover_by = ev.covered_by, cover_name = ev.covered_by_name, cover_eta = p_eta, cover_since = coalesce(ev.happened_at, now()),
           response_kind = 'on_way', response_by = v_uid, response_name = v_actor, response_note = null, response_at = now()
     where a.site_id = sh.site_id and a.resolved_at is null and a.case_state <> 'closed'
       and ((a.source = 'relief' and a.title = 'Puesto sin guarda')
            or (a.source = 'late_start' and a.guard_id is not distinct from sh.guard_id))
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
end $$;
revoke all on function private.cover_link(uuid, uuid, timestamptz, text, boolean) from public, anon, authenticated;

-- ---------- Cubrir (con hora estimada) ----------
create or replace function private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamptz, p_note text, p_self_ok boolean, p_eta timestamptz default null)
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
  v_prev uuid;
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

  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  if sh.starts_at > now() then p_eta := null; end if;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_mins)) then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event = 'covered' and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if v_prev is not null then
    perform private.cover_link(v_prev, p_shift, p_eta, v_note, true);
    return;
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', now(), v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, false);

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

  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || to_char(v_from at time zone private.photo_tz(), 'HH24:MI');
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  perform private.cover_notify(v_ev, v_site.company_id, 'mark',
    '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
    coalesce(v_who_name, 'La persona') || ' va en camino a ' || v_site.name ||
      case when sh.guard_id = v_who then '' else ' (turno de ' || coalesce(v_gname, '?') || ')' end ||
      case when p_eta is not null
           then '. Llega a las ' || to_char(p_eta at time zone private.photo_tz(), 'HH24:MI') || ' y debe marcar "Llegué al sitio".'
           else '. Debe marcar "Llegué al sitio" dentro de ' || v_mins || ' min.' end,
    v_site.id, p_shift, v_uid,
    case when v_who is distinct from v_uid then v_who end);
end $$;
revoke all on function private.shift_cover_do(uuid, uuid, timestamptz, text, boolean, timestamptz) from public, anon, authenticated;

drop function if exists public.shift_cover(uuid, uuid, timestamptz, text);
create or replace function public.shift_cover(p_shift uuid, p_covered_by uuid, p_from timestamptz, p_note text,
                                              p_eta timestamptz default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform private.shift_cover_do(p_shift, p_covered_by, p_from, p_note, false, p_eta);
end $$;
revoke all on function public.shift_cover(uuid, uuid, timestamptz, text, timestamptz) from public, anon;
grant execute on function public.shift_cover(uuid, uuid, timestamptz, text, timestamptz) to authenticated;

drop function if exists public.site_cover_open(uuid, uuid, timestamptz, text);
create or replace function public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamptz, p_note text, p_eta timestamptz default null)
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
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true, p_eta);
  return v_id;
end $$;
revoke all on function public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz) from public, anon;
grant execute on function public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz) to authenticated;

drop function if exists private.shift_cover_do(uuid, uuid, timestamptz, text, boolean);

-- ---------- Pendientes, "cubriendo" y alerta con la hora límite nueva ----------
create or replace function public.my_cover_pending()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'shift_id', sh.id, 'site_id', sh.site_id, 'site_name', st.name,
           'for_name', case when sh.guard_id = e.covered_by then null else p.full_name end,
           'marked_at', e.happened_at, 'from', e.cover_from, 'ends_at', sh.ends_at,
           'deadline', private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes))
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
                            'deadline', private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes))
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

create or replace function private.cover_arrival_tick() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  v_id uuid;
  v_n int := 0;
  u uuid;
  v_body text;
  v_hm text;
  l record;
  v_linked int;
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
       and private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes) <= now()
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
    -- Si la cobertura nació de una alerta, esa misma alerta vuelve a rojo y sube al administrador: un hecho, un caso.
    if exists (select 1 from public.alerts x where x.cover_event = r.ev) then
      for l in
        update public.alerts a
           set severity = 'red', cover_state = 'tarde', case_state = 'escalated',
               escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
               escalated_auto = coalesce(a.escalated_auto, true)
         where a.cover_event = r.ev and a.cover_state = 'en_camino' and a.resolved_at is null and a.case_state <> 'closed'
        returning a.id, a.company_id, a.site_id, a.guard_id
      loop
        v_n := v_n + 1;
        insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
        values (l.company_id, l.id, l.site_id, l.guard_id, 'auto_escalated', 'Sistema', 'system',
                'Pasó solo al administrador y a monitoreo: ' || coalesce(r.covered_by_name, 'quien cubría') || ' no marcó "Llegué al sitio" a tiempo.');
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
                'Vuelve a rojo: ' || coalesce(r.covered_by_name, 'quien cubría') || ' dijo a las ' || v_hm
                || ' que iba a cubrir y no marcó "Llegué al sitio" a tiempo. El puesto puede estar sin guarda.');
        perform private.cover_notify(r.ev, r.company_id, 'late',
          '🔴 No ha llegado a cubrir: ' || r.site_name, v_body, r.site_id, r.shift_id);
      end loop;
      continue;
    end if;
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

-- ---------- Nueva falta posible: ausencia (no llegó al puesto) ----------
do $mig$
declare
  r record;
  d text;
begin
  for r in select c.conrelid::regclass as t, c.conname, pg_get_constraintdef(c.oid) as def
             from pg_constraint c
            where c.contype = 'c' and c.connamespace = 'public'::regnamespace
              and pg_get_constraintdef(c.oid) like '%''off_site''::text%'
  loop
    execute format('alter table %s drop constraint %I', r.t, r.conname);
    execute format('alter table %s add constraint %I %s', r.t, r.conname,
                   replace(r.def, '''off_site''::text', '''off_site''::text, ''absent''::text'));
  end loop;
  for r in select p.oid from pg_proc p
            where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
              and p.prosrc like '%''off_site'', ''other'')%'
  loop
    d := pg_get_functiondef(r.oid);
    execute replace(d, '''off_site'', ''other'')', '''off_site'', ''absent'', ''other'')');
  end loop;
end $mig$;

-- ---------- Al llegar: la alerta queda "Cubierto" y el caso pasa al administrador ----------
-- La emergencia ya está resuelta: sale de "por atender" del supervisor (el caso queda en manos del administrador).
-- El caso NO se cierra solo: queda por decidir si la ausencia del guarda del turno fue falta o justificada.
create or replace function private.cover_arrived_alerts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  sh public.shifts%rowtype;
  v_hm text := to_char(coalesce(new.happened_at, now()) at time zone private.photo_tz(), 'HH24:MI');
  v_absent uuid;
  v_aname text;
  v_open uuid[];
  u uuid;
begin
  select * into sh from public.shifts where id = new.shift_id;
  -- Un turno de cobertura creado al vuelo no tiene guarda ausente que juzgar.
  v_absent := case when sh.id is not null and coalesce(sh.notes, '') not like 'Cobertura:%'
                        and sh.guard_id is distinct from new.actor_id then sh.guard_id end;
  select full_name into v_aname from public.profiles where id = v_absent;
  v_open := array(select a.id from public.alerts a
                   where a.cover_event = new.ref_id and a.cover_state in ('en_camino', 'tarde')
                     and a.resolved_at is null and a.case_state = 'open');
  for r in
    update public.alerts a
       set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
           escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
           escalated_auto = coalesce(a.escalated_auto, true),
           guard_id = coalesce(v_absent, a.guard_id),
           suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
           review_pending = case when v_absent is not null then true else a.review_pending end
     where a.cover_event = new.ref_id and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
       and a.case_state <> 'closed'
    returning a.id, a.company_id, a.site_id, a.post_id, a.title, a.cover_name, a.guard_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
            'Cubierto: ' || coalesce(r.cover_name, 'quien cubría') || ' llegó al sitio a las ' || v_hm
            || ' (GPS dentro del sitio). La emergencia está resuelta.');
    if r.id = any(v_open) then
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system',
              'Puesto cubierto: pasó al administrador para decidir.');
    end if;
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
  return null;
exception when others then
  raise warning 'cover_arrived_alerts: %', sqlerrm;
  return null;
end $$;
revoke all on function private.cover_arrived_alerts() from public, anon, authenticated;
drop trigger if exists trg_cover_arrived_alerts on public.shift_events;
create trigger trg_cover_arrived_alerts after insert on public.shift_events
  for each row when (new.event = 'cover_arrived') execute function private.cover_arrived_alerts();

