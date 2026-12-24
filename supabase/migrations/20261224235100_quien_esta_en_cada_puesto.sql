-- QUIÉN ESTÁ EN CADA PUESTO, guardado (contrato de turnos, "Quién tiene el puesto"; Isaac, 24 dic 2026).
-- Causa: nunca se guardaba. Se deducía cada vez de las actas, de sus correcciones (post_holder_ends) y de las coberturas, en funciones
-- distintas que no siempre contestaban lo mismo. Ahora se escribe una vez al entrar y se cierra una vez al salir, por una sola puerta:
-- private.post_enter y private.post_leave. Las actas (post_handovers) quedan para los implementos y el historial.
-- post_holder_ends queda como historial: nadie escribe ni decide ya con ella.
create temp table antes as
  select sp.id as post_id, g.guard_id from public.site_posts sp cross join lateral private.post_guards(sp.id) g where g.counts;

create table public.post_stays (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  post_id uuid not null references public.site_posts(id) on delete cascade,
  guard_id uuid not null references public.profiles(id) on delete cascade,
  since timestamptz not null,        -- desde cuándo lo tiene sin haberlo soltado
  entered_at timestamptz not null,   -- la hora en que lo tocó (private.entry_at); sin señal es anterior a since
  reception_id uuid not null unique references public.post_handovers(id) on delete cascade,  -- su última acta: recibir otra vez no abre otra
  received_at timestamptz not null,  -- la hora de esa acta
  ended_at timestamptz,
  reason text check (reason in ('delivered', 'moved', 'displaced', 'deactivated', 'abandoned', 'admin_closed')),
  by_handover_id uuid references public.post_handovers(id) on delete set null,
  by_guard_id uuid references public.profiles(id) on delete set null,
  note text,
  check ((ended_at is null) = (reason is null))
);
-- Una persona no tiene dos puestos a la vez: lo impide la base, no el código.
create unique index post_stays_one_per_guard on public.post_stays (guard_id) where ended_at is null;
create index post_stays_open_idx on public.post_stays (post_id, received_at desc) where ended_at is null;
create index post_stays_site_open_idx on public.post_stays (site_id) where ended_at is null;
create index post_stays_guard_idx on public.post_stays (guard_id, ended_at desc);
create index post_stays_post_idx on public.post_stays (post_id, ended_at desc);
create index post_stays_company_idx on public.post_stays (company_id);
create index post_stays_by_handover_idx on public.post_stays (by_handover_id) where by_handover_id is not null;
create index post_stays_by_guard_idx on public.post_stays (by_guard_id) where by_guard_id is not null;
alter table public.post_stays enable row level security;
revoke all on public.post_stays from public, anon, authenticated;

-- Lo que ya existe. Primero lo cerrado con motivo; después, quien tiene hoy un puesto en la mano (la última vez que se deduce).
insert into public.post_stays (company_id, site_id, post_id, guard_id, since, entered_at, reception_id, received_at, ended_at, reason, by_handover_id, by_guard_id, note)
select e.company_id, e.site_id, e.post_id, e.guard_id, h.created_at, coalesce(h.happened_at, h.created_at), e.reception_id, h.created_at,
       e.ended_at, e.reason, e.by_handover_id, e.by_guard_id, e.note
  from public.post_holder_ends e join public.post_handovers h on h.id = e.reception_id
 where e.guard_id is not null;
insert into public.post_stays (company_id, site_id, post_id, guard_id, since, entered_at, reception_id, received_at)
select distinct on (h.actor_id) h.company_id, h.site_id, h.post_id, h.actor_id, private.post_held_since(h.actor_id, h.post_id),
       coalesce(h.happened_at, h.created_at), h.id, h.created_at
  from public.site_posts sp cross join lateral private.post_occupants(sp.id) o join public.post_handovers h on h.id = o.reception_id
 order by h.actor_id, h.created_at desc, h.id desc;

-- LA SALIDA. Única que cierra una estadía. Devuelve falso si no hay nada abierto que cerrar.
create function private.post_leave(p_stay uuid, p_reason text, p_at timestamptz, p_by_handover uuid, p_by uuid, p_note text default null) returns boolean
language plpgsql security definer set search_path to '' as $$
begin
  update public.post_stays set ended_at = p_at, reason = p_reason, by_handover_id = p_by_handover, by_guard_id = p_by, note = p_note
   where id = p_stay and ended_at is null;
  return found;
end $$;
revoke execute on function private.post_leave(uuid, text, timestamptz, uuid, uuid, text) from public, anon, authenticated;

-- LA ENTRADA. Única que abre una estadía. La llama el acta de recepción, con la fila del puesto ya tomada (private.submit_handover_do).
create function private.post_enter(h public.post_handovers) returns void
language plpgsql security definer set search_path to '' as $$
declare
  s public.post_stays%rowtype;
  sp public.site_posts%rowtype;
  v_by text;
  v_hm text;
  o record;
begin
  select * into s from public.post_stays st where st.guard_id = h.actor_id and st.ended_at is null for update;
  if s.post_id = h.post_id then
    update public.post_stays set reception_id = h.id, received_at = h.created_at where id = s.id;
    return;
  end if;
  if s.id is not null then perform private.post_leave(s.id, 'moved', h.created_at, h.id, h.actor_id); end if;
  -- Lleno: sale quien lo recibió hace más tiempo.
  select * into sp from public.site_posts x where x.id = h.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = h.actor_id;
  v_hm := private.hora(h.company_id, coalesce(h.happened_at, h.created_at));
  for o in
    select st.id, st.reception_id, st.guard_id, pr.full_name as name
      from public.post_stays st left join public.profiles pr on pr.id = st.guard_id
     where st.post_id = h.post_id and st.ended_at is null
     order by st.received_at desc, st.reception_id desc
    offset greatest(sp.guards_on_duty - 1, 0)
  loop
    perform private.post_leave(o.id, 'displaced', h.created_at, h.id, h.actor_id);
    begin
      insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), h.company_id, h.site_id, h.post_id, null, 'Sistema', null, 'relevo',
              coalesce(v_by, 'Un guarda') || ' recibió ' || coalesce(sp.name, 'el puesto') || ' a las ' || v_hm
              || ' (puesto lleno). ' || coalesce(o.name, 'El guarda anterior') || ' quedó sin puesto sin haberlo entregado.',
              coalesce(h.happened_at, h.created_at));
      perform private.push_enqueue(o.guard_id, h.company_id, 'post_lost', 'Ya no tiene el puesto',
        coalesce(v_by, 'Otro guarda') || ' recibió ' || coalesce(sp.name, 'su puesto') || ' a las ' || v_hm
        || '. Abra la app para recibir otro puesto o llamar a su supervisor.',
        'post_lost:' || o.reception_id::text, jsonb_build_object('site_id', h.site_id), interval '2 hours');
    exception when others then
      raise warning 'post_enter aviso: %', sqlerrm;
    end;
  end loop;
  insert into public.post_stays (company_id, site_id, post_id, guard_id, since, entered_at, reception_id, received_at)
  values (h.company_id, h.site_id, h.post_id, h.actor_id, h.created_at, coalesce(h.happened_at, h.created_at), h.id, h.created_at);
end $$;
revoke execute on function private.post_enter(public.post_handovers) from public, anon, authenticated;

-- Un acta de recepción abre la estadía; una de entrega la cierra. Va primero ("a_"): los demás disparadores ya preguntan quién está.
create function private.post_stay_from_handover() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.actor_id is null then return null; end if;
  if new.kind = 'reception' then
    perform private.post_enter(new);
  elsif new.kind = 'delivery' then
    perform private.post_leave(st.id, 'delivered', new.created_at, new.id, new.actor_id)
       from public.post_stays st where st.guard_id = new.actor_id and st.site_id = new.site_id and st.ended_at is null;
  end if;
  return null;
end $$;
create trigger a_post_stay after insert on public.post_handovers for each row execute function private.post_stay_from_handover();

-- barrera: quita líneas de private.post_holders: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.post_holders(p_site uuid)
 RETURNS TABLE(post_id uuid, post_name text, guard_id uuid, since timestamp with time zone, stale boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select x.post_id, x.name, x.guard_id, x.received_at, private.reception_stale(x.guard_id, p_site, x.received_at, x.shift_hours)
    from (select st.post_id, sp.name, st.guard_id, st.received_at, sp.shift_hours, sp.guards_on_duty as cupo,
                 row_number() over (partition by st.post_id order by st.received_at desc, st.reception_id desc) as rn
            from public.post_stays st join public.site_posts sp on sp.id = st.post_id and sp.active
           where st.site_id = p_site and st.ended_at is null) x
   where x.rn <= x.cupo
$function$;

-- barrera: quita líneas de private.post_guards: quién está se lee de post_stays; una persona ya no puede tener dos
CREATE OR REPLACE FUNCTION private.post_guards(p_post uuid)
 RETURNS TABLE(reception_id uuid, guard_id uuid, since timestamp with time zone, ends_at timestamp with time zone, scheduled boolean, stale boolean, gone_since timestamp with time zone, counts boolean, outside boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 3
 SET search_path TO ''
AS $function$
  with o as (
    select st.reception_id, st.guard_id, st.received_at as since, sp.site_id, coalesce(sp.shift_hours, 12) as shift_hours
      from public.post_stays st join public.site_posts sp on sp.id = st.post_id
     where st.post_id = p_post and st.ended_at is null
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
           private.reception_stale(e.guard_id, e.site_id, e.since, e.shift_hours) as stale,
           e.has_presence, e.away_since as away, e.outside, e.walked_out
      from e
  ), f as (
    select f0.*, case when f0.has_presence then f0.away when f0.stale then f0.since end as gone_since
      from f0
  )
  select f.reception_id, f.guard_id, f.since, f.ends_at, f.scheduled, f.stale, f.gone_since,
         not ((f.stale or (f.ends_at is not null and f.ends_at <= now()))
              and f.gone_since is not null and f.gone_since <= now() - interval '5 minutes')
         and not f.walked_out,
         f.outside
    from f
  union all
  -- Quien cubre y ya llegó (supervisor o administrador) cuenta como un guarda más del puesto (private.post_cover).
  select null, c.user_id, c.since, null, false, false, c.left_at,
         c.left_at is null or c.left_at > now() - interval '5 minutes', false
    from private.post_cover(p_post) c
   order by 3 desc, 1 desc nulls last
$function$;

-- barrera: quita líneas de private.post_held_since: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.post_held_since(p_guard uuid, p_post uuid)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select st.since from public.post_stays st where st.guard_id = p_guard and st.post_id = p_post and st.ended_at is null
$function$;

-- barrera: quita líneas de private.guard_duty_posts: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.guard_duty_posts(p_guard uuid)
 RETURNS TABLE(company_id uuid, site_id uuid, site_name text, post_id uuid, post_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select st.company_id, st.site_id, s.name, st.post_id, sp.name
    from public.post_stays st
    join public.site_posts sp on sp.id = st.post_id and sp.active
    join public.sites s on s.id = st.site_id
   where st.guard_id = p_guard and st.ended_at is null
$function$;

-- barrera: quita líneas de private.photo_duty: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.photo_duty(p_site uuid)
 RETURNS TABLE(guard_id uuid, since timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select st.guard_id, st.received_at
    from public.post_stays st join public.site_posts sp on sp.id = st.post_id and sp.active
   where st.site_id = p_site and st.ended_at is null
   order by st.received_at desc limit 1
$function$;

-- barrera: quita líneas de private.guard_duty_lost: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.guard_duty_lost(p_guard uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('post_id', e.post_id, 'post', sp.name, 'site_id', e.site_id,
                            'by', pr.full_name, 'at', e.ended_at)
    from public.post_stays e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles pr on pr.id = e.by_guard_id
   where e.guard_id = p_guard and e.reason = 'displaced' and e.ended_at > now() - interval '14 hours'
     and not exists (select 1 from public.post_handovers h
                      where h.actor_id = p_guard and h.site_id = e.site_id and h.kind in ('reception', 'delivery')
                        and h.created_at > e.ended_at)
   order by e.ended_at desc
   limit 1
$function$;

-- barrera: quita líneas de private.case_admin_closed: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.case_admin_closed(p_alert uuid, p_source text, p_source_id uuid, p_guard uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select e.reception_id
    from public.post_stays e
    cross join lateral (values (md5(e.reception_id::text || '|noentrego')::uuid), (md5(e.reception_id::text || '|left')::uuid),
                               (md5(e.reception_id::text || '|left2')::uuid)) k(key)
   where e.guard_id = p_guard and e.reason = 'admin_closed'
     and ((p_source = 'relief' and p_source_id = k.key)
          or exists (select 1 from public.alert_merged g where g.case_alert = p_alert and g.source = 'relief' and g.source_id = k.key))
   order by e.ended_at desc limit 1
$function$;

-- barrera: quita líneas de private.duty_fault_case: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.duty_fault_case(p_reception uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h record;
  v_key uuid := md5(p_reception::text || '|noentrego')::uuid;
  v_detail text;
  c public.alerts%rowtype;
begin
  select e.company_id, e.site_id, e.post_id, e.guard_id, e.note, sp.name as post, coalesce(p.full_name, 'El guarda') as guard into h
    from public.post_stays e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles p on p.id = e.guard_id
   where e.reception_id = p_reception;
  if not found then return null; end if;
  v_detail := h.post || ': ' || h.guard || ' ya no tiene el puesto. ' || h.note || '. Decida si fue falta o justificada.';
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (h.company_id, h.site_id, h.post_id, h.guard_id, 'relief', v_key, 'yellow', 'No entregó el puesto', v_detail)
  on conflict (source, source_id) do nothing;
  c := private.relief_case(v_key);
  if c.id is null or not private.relief_case_open(c) then
    return case when c.case_state = 'closed' or c.reviewed_at is not null then 'closed' else 'open' end;
  end if;
  if c.detail is distinct from v_detail then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(h.guard || ': ' || h.note, 600)),
           (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || coalesce(c.detail, c.title), 600));
  end if;
  perform private.fault_to_decide(c.id, 'Ya no tiene el puesto. Falta decidir si fue falta.', null);
  update public.alerts set title = 'No entregó el puesto', detail = v_detail where id = c.id;
  return 'open';
end $function$;

-- barrera: quita líneas de private.shift_double: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.shift_double(p_shift uuid, p_arrived timestamp with time zone)
 RETURNS TABLE(prev_shift uuid, stayed boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 2
 SET search_path TO ''
AS $function$
  select v.id, coalesce(h.kind = 'reception' and h.created_at < v.ends_at and (sh.post_id is null or h.post_id = sh.post_id)
                        and not exists (select 1 from public.post_stays n where n.reception_id = h.id and n.ended_at <= p_arrived), false)
    from public.shifts sh
    join lateral (select x.id, x.ends_at from public.shifts x
                   where x.guard_id = sh.guard_id and x.site_id = sh.site_id and x.id <> sh.id and not x.cancelled
                     and x.ends_at between sh.starts_at - interval '2 hours' and sh.starts_at
                     and coalesce(private.shift_post(x.id) = private.shift_post(sh.id), true)
                     and exists (select 1 from public.shift_events a where a.event = 'arrival' and a.shift_id = x.id)
                   order by x.ends_at desc limit 1) v on true
    left join lateral (select o.id, o.kind, o.post_id, o.created_at from public.post_handovers o
                        where o.site_id = sh.site_id and o.actor_id = sh.guard_id and o.kind in ('reception', 'delivery') and o.created_at <= p_arrived
                        order by o.created_at desc, o.id desc limit 1) h on true
   where sh.id = p_shift
$function$;

-- barrera: quita líneas de public.guard_duty_ended: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION public.guard_duty_ended()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('reason', e.reason, 'post_id', e.post_id, 'post', sp.name, 'site_id', e.site_id, 'at', e.ended_at,
                            'by', case when e.reason = 'displaced' then pr.full_name end)
    from public.post_stays e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles pr on pr.id = e.by_guard_id
   where e.guard_id = (select auth.uid()) and private.user_role() = 'guard'
     and e.reason in ('admin_closed', 'displaced', 'abandoned') and e.ended_at > now() - interval '15 days'
     and not exists (select 1 from public.post_handovers h
                      where h.actor_id = e.guard_id and h.kind in ('reception', 'delivery') and h.created_at > e.ended_at)
   order by e.ended_at desc limit 1
$function$;

-- barrera: quita líneas de private.relief_check: quién está se lee de post_stays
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
  select h.id, h.kind, h.actor_id, h.created_at into l
    from public.post_handovers h
   where h.post_id = p_post and h.kind in ('reception', 'delivery') and h.created_at > now() - interval '15 days'
   order by h.created_at desc, h.id desc limit 1;
  if not found or l.kind <> 'reception' then return; end if;
  -- Recibió pero ya no tiene el puesto (lo cerró el administrador, cuenta desactivada, abandono): no "sigue en el puesto".
  if not exists (select 1 from public.post_stays st where st.reception_id = l.id and st.ended_at is null) then return; end if;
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

-- barrera: quita líneas de private.post_empty: quién está se lee de post_stays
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
  if not found or exists (select 1 from private.post_guards(p_post) g where g.counts) then return; end if;

  select q.* into x from (
    -- Se fue quien cubría. (Si la cobertura la terminó un guarda al llegar, hubo relevo y no es una salida: actor = quien cubría.)
    select 'cover'::text as why, c.user_id as who, c.left_at as at, c.event_id as ref, c.shift_id as shift, false as outside, null::timestamptz as ends, false as sched
      from private.post_cover(p_post) c where c.left_at is not null
    union all
    -- Sin límite de tiempo: en un puesto que solo ha tenido coberturas no hay otra cosa que diga que está solo.
    (select 'cover', s.covered_by, s.happened_at, s.id, s.shift_id, false, null, false
       from (select e.id, e.covered_by, n.happened_at, e.shift_id
               from public.shift_events n join public.shift_events e on e.id = n.ref_id join public.shifts sh on sh.id = e.shift_id
              where n.site_id = p.site_id and (n.event = 'cover_ended' and n.actor_id = e.covered_by
                                               -- Solo se va de un puesto quien llegó: "No puedo llegar" también termina la cobertura, y nunca estuvo.
                                               and exists (select 1 from public.shift_events ar where ar.event = 'cover_arrived' and ar.ref_id = e.id)
                                               -- El guarda enviado que nunca recibió: su cobertura no se cierra sola (private.post_cover la deja a las 12 h).
                                               or n.event = 'cover_arrived' and e.cover_kind = 'guard' and sh.ends_at <= now() - interval '12 hours')
              order by n.happened_at desc offset 0) s
      where private.shift_post(s.shift_id) = p_post limit 1)
    union all
    -- Entregó y se fue.
    (select 'delivered', h.actor_id, h.created_at, h.id, null, false, null, false
       from public.post_handovers h where h.post_id = p_post and h.kind = 'delivery' order by h.created_at desc, h.id desc limit 1)
    union all
    -- Lo tiene sin entregar, pero ya no está.
    select 'gone', g.guard_id, greatest(g.gone_since, g.since), g.reception_id, null, g.outside, g.ends_at, g.scheduled
      from private.post_guards(p_post) g where g.reception_id is not null
    union all
    -- Recibió otro puesto sin entregar este: una persona, un puesto.
    (select 'moved', h.actor_id, m.created_at, h.id, null, false, null, false
       from (select l.* from public.post_handovers l where l.post_id = p_post and l.kind = 'reception' order by l.created_at desc, l.id desc limit 1) h
       join lateral (select z.created_at from public.post_handovers z
                      where z.actor_id = h.actor_id and z.kind = 'reception' and z.post_id <> p_post and z.created_at > h.created_at
                      order by z.created_at limit 1) m on true
      where not exists (select 1 from public.post_handovers d where d.post_id = p_post and d.actor_id = h.actor_id and d.kind = 'delivery' and d.created_at > h.created_at))
    union all
    -- Se lo quitaron sin entrega: lo liberó el sistema, lo cerró la administración o le desactivaron la cuenta.
    (select 'ended', n.guard_id, n.ended_at, n.reception_id, null, false, null, false
       from public.post_stays n where n.post_id = p_post and n.reason in ('abandoned', 'admin_closed', 'deactivated') order by n.ended_at desc limit 1)
    union all
    -- Una recepción tan vieja que ya nadie la cuenta (más de 15 días).
    (select 'old', h.actor_id, h.created_at, h.id, null, false, null, false
       from public.post_handovers h where h.post_id = p_post and h.kind in ('reception', 'delivery') and h.created_at <= now() - interval '15 days'
      order by h.created_at desc, h.id desc limit 1)
  ) q order by q.at desc limit 1;
  if not found then
    -- Nunca ha entrado nadie (un puesto nuevo). Con un turno cargado que ya empezó, está vacío desde la hora de ese turno, igual que
    -- cualquier otro (R19): el primer día de un sitio no espera a los 30 min de "no inició turno". Sin turno cargado no hay a quién
    -- esperar: lo dice private.post_no_shift ("Puesto sin turno programado").
    select 'never'::text as why, null::uuid as who, sh.starts_at as at, sh.id as ref, sh.id as shift, false as outside, null::timestamptz as ends, true as sched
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
    detail := p.name || ': ' || coalesce((select rtrim(n.note, '.') from public.post_stays n where n.reception_id = x.ref),
                                         coalesce(v_who, 'el guarda') || ' ya no tiene el puesto') || '. Nadie tiene el puesto.';
  else
    alert_at := x.at;
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': nadie lo ha recibido desde las ' || private.hora(p.company_id, x.at) || '.';
  end if;
  return next;
end $function$;

-- barrera: quita líneas de private.duty_end: la salida la escribe private.post_leave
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
  v_key uuid;
  v_detail text;
  v_rings jsonb;
  v_new boolean := false;
  c public.alerts%rowtype;
begin
  select * into h from public.post_handovers where id = p_reception and kind = 'reception';
  if not found then return null; end if;
  -- El mismo candado que toma submit_handover: una entrega o un relevo al mismo tiempo pasa antes o después, no a la vez.
  select name into v_post from public.site_posts where id = h.post_id for update;
  -- Si ya entregó, cambió de puesto o volvió a recibir, esa estadía ya no está abierta con esta acta: no hay nada que cerrar.
  if not private.post_leave((select st.id from public.post_stays st where st.reception_id = h.id), p_reason, p_at, null, p_actor, p_note) then
    return null;
  end if;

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
  v_empty := not exists (select 1 from private.post_guards(h.post_id) g where g.counts);
  if not v_empty then
    if p_reason <> 'admin_closed' then return jsonb_build_object('empty', false); end if;
    return jsonb_build_object('empty', false, 'alert', private.duty_fault_case(h.id));
  end if;
  v_title := 'Puesto sin guarda';
  v_detail := v_post || ': ' || v_name || ' ya no tiene el puesto. ' || p_note || '. Nadie tiene el puesto. Confirme quién cubre.';
  -- Cuántas veces ha sonado cada caso del sitio: al final suena el que siga abierto, pero solo si nadie lo hizo sonar aquí.
  select coalesce(jsonb_object_agg(k.subject_id, k.ring_count), '{}'::jsonb) into v_rings
    from private.alarm_rings k join public.alerts a on a.id = k.subject_id where a.site_id = h.site_id;

  v_key := md5(h.id::text || '|left')::uuid;
  c := private.post_empty_case(h.post_id);
  if c.id is not null then
    -- El puesto ya tenía su roja (se fue antes de que lo cerraran): es ese caso, y se busca por la llave de siempre.
    insert into public.alert_merged (source, source_id, case_alert, title)
    select 'relief', v_key, c.id, v_title where not (c.source = 'relief' and c.source_id = v_key) on conflict do nothing;
  else
    c := private.relief_case(v_key);
  end if;
  if c.id is not null and not private.relief_case_open(c) then
    -- Una persona ya cerró ese caso. La falta ya se decidió, pero un puesto solo no se queda sin alerta: nace otra.
    v_key := md5(h.id::text || '|left2')::uuid;
    c := null;
  end if;
  if c.id is null then
    v_new := true;
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
    values (h.company_id, h.site_id, h.post_id, h.actor_id, 'relief', v_key, 'red', v_title, v_detail)
    on conflict (source, source_id) do nothing;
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
    -- El caso pudo haber bajado a naranja porque el guarda volvió: solo otra vez, es rojo, salvo que alguien vaya en camino.
    if coalesce(c.cover_state, 'tarde') = 'tarde' then c.severity := 'red'; end if;
    update public.alerts set title = v_title, detail = v_detail, severity = c.severity, post_id = coalesce(post_id, h.post_id) where id = c.id;
    -- El puesto quedó solo AHORA: vuelve a sonar, salvo que ya haya sonado en este mismo cierre, que ya dijera lo mismo, o
    -- que alguien vaya en camino (amarilla).
    if c.severity = 'red' and (v_new or c.title <> v_title)
       and coalesce((select k.ring_count from private.alarm_rings k where k.subject_id = c.id), 0) = coalesce((v_rings ->> c.id::text)::int, 0) then
      perform private.alert_ring(c.id, '🔴 ' || v_title, v_detail);
    end if;
    -- El caso era de OTRO guarda (el que no llegó): la falta de este se decide en el suyo, no a nombre del otro.
    if p_reason = 'admin_closed' and c.guard_id is distinct from h.actor_id then perform private.duty_fault_case(h.id); end if;
  end if;
  return jsonb_build_object('empty', true, 'alert', case when c.severity = 'red' then 'red' else 'open' end);
end $function$;

-- barrera: quita líneas de private.post_release_tick: la salida la escribe private.post_leave
CREATE OR REPLACE FUNCTION private.post_release_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  o record;
  v_name text;
  v_note text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active
  loop
    for o in select * from private.post_guards(p.id) pg
              where pg.stale and pg.gone_since is not null and pg.gone_since <= now() - interval '30 minutes'
                and coalesce(pg.ends_at, pg.since) <= now() - interval '30 minutes' loop
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_note := 'El sistema liberó el puesto: ' || coalesce(v_name, 'el guarda') || ' lo recibió a las '
                || private.hora(p.company_id, o.since) || ', nunca lo entregó y '
                || private.gone_text(p.company_id, o.outside, o.gone_since) || '.';
      continue when not private.post_leave((select st.id from public.post_stays st where st.reception_id = o.reception_id), 'abandoned', now(), null, null, v_note);
      v_n := v_n + 1;
      insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), p.company_id, p.site_id, p.id, null, 'Sistema', null, 'relevo', p.name || ': ' || v_note, now());
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_note
        from public.alerts a
       where a.source in ('relief', 'late_start') and a.site_id = p.site_id and a.post_id = p.id and private.relief_case_open(a)
         and (private.case_post_empty(a) or a.source = 'relief' and a.guard_id = o.guard_id);
      -- Ya no tiene el puesto: su "Guarda fuera del puesto" deja de sonar y, si la tenía el administrador, queda la falta por decidir.
      perform private.outside_to_case(o.guard_id, p.site_id, null, v_note);
    end loop;
  end loop;
  return v_n;
end $function$;

-- barrera: quita líneas de private.close_duty_on_deactivation: quién está se lee de post_stays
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
  for o in select st.reception_id as id from public.post_stays st where st.guard_id = p_guard and st.ended_at is null order by st.site_id
  loop
    if private.duty_end(o.id, 'deactivated', p_actor, p_at, v_reason, v_reason) is not null then n := n + 1; end if;
  end loop;
  return n;
end $function$;

-- barrera: quita líneas de private.submit_handover_do: quién está se lee de post_stays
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
  v_result text;
begin
  if p_kind is null or p_kind not in ('delivery', 'reception', 'inventory') then
    raise exception 'tipo de acta inválido' using errcode = '22023';
  end if;
  -- Un acta a la vez por puesto.
  select * into v_post from public.site_posts where id = p_post_id and active for update;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception 'guarda no asignado a este sitio' using errcode = '42501';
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
    if exists (select 1 from public.post_stays st where st.post_id = p_post_id and st.ended_at is null and st.guard_id = v_uid) then
      null;
    elsif (select count(*) from public.post_stays st where st.post_id = p_post_id and st.ended_at is null)
          >= v_post.guards_on_duty then
      v_no_delivery := true;
      select st.guard_id into v_related from public.post_stays st
       where st.post_id = p_post_id and st.ended_at is null order by st.received_at limit 1;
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
    v_title := case
      when v_license is false then 'Arma sin licencia vigente'
      when v_mismatch then 'El relevo no cuadra'
      when v_no_delivery then 'Relevo sin entrega'
      when p_kind = 'delivery' then 'Entrega con novedades'
      when p_kind = 'inventory' then 'Inventario con novedades'
      else 'Recepción con novedades' end;
    insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                               severity, title, detail)
    values (v_site.company_id, v_site.id, p_post_id, case when v_role = 'guard' then v_uid end, v_related,
            'handover', v_id, v_sev, v_title || ' · ' || v_post.name, array_to_string(v_lines, E'\n'));
  end if;

  perform set_config('app.in_handover', 'off', true);
  return query select v_id, v_result, v_sev, nullif(array_to_string(v_lines, E'\n'), '');
end $function$;

-- barrera: quita líneas de public.rotate_post: quién está se lee de post_stays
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
  perform 1 from public.site_posts sp where sp.id in (p_from_post, p_to_post) order by sp.id for update;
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
  if p_from_post is not null and exists (select 1 from public.post_stays st where st.post_id = p_from_post and st.ended_at is null and st.guard_id = v_uid) then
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

-- barrera: quita líneas de private.temp_assign_tick: quién está se lee de post_stays
CREATE OR REPLACE FUNCTION private.temp_assign_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  t record;
  v_n int := 0;
begin
  for t in select * from public.guard_temp_assignments a
            where a.ended_at is null and a.valid_until <= now()
  loop
    if exists (select 1 from public.post_stays st where st.site_id = t.site_id and st.guard_id = t.guard_id and st.ended_at is null) then
      continue;  -- sigue en el puesto: no se le quita la asignación a media guardia
    end if;
    perform set_config('app.temp_assign', 'on', true);
    update public.guard_sites set active = false
     where guard_id = t.guard_id and site_id = t.site_id and temp;
    perform set_config('app.temp_assign', 'off', true);
    update public.guard_temp_assignments set ended_at = now() where id = t.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

drop trigger trg_handover_displace on public.post_handovers;
drop function private.handover_displace();
drop function private.post_occupants(uuid);

-- ¿Quedó alguien fuera, o alguien de más? Si el puesto de una sola persona cambia con esta migración, se cancela entera.
do $$
declare d text;
begin
  select string_agg(coalesce(a.post_id, b.post_id) || ' antes=' || coalesce(a.quien, '-') || ' ahora=' || coalesce(b.quien, '-'), E'\n') into d
    from (select post_id, string_agg(guard_id::text, ',' order by guard_id) as quien from pg_temp.antes group by post_id) a
    full join (select sp.id as post_id, string_agg(g.guard_id::text, ',' order by g.guard_id) as quien
                 from public.site_posts sp cross join lateral private.post_guards(sp.id) g where g.counts group by sp.id) b using (post_id)
   where a.quien is distinct from b.quien;
  if d is not null then raise exception 'Quién está en cada puesto cambió con la migración: %', d; end if;
end $$;
drop table pg_temp.antes;
