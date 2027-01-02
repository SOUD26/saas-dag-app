-- Turno doble y supervisor que cubre (contrato de turnos v1.7, R16 y R17; decisiones de Isaac del 2026-12-22).
--
-- 1) TURNO DOBLE. El guarda que encadena dos turnos en el mismo puesto ya está ahí: al empezar el segundo confirma con un toque
--    ("Sigo en el puesto" + foto de su cara). Es un inicio de turno normal (record_verification 'shift_start'). Hasta ahora no
--    tenía cómo iniciar el segundo y a los 30 min salía la roja. Causa: start_tick solo aceptaba como "llegó" a quien RECIBE el
--    puesto cerca de la hora, y él lo recibió 12 h antes.
-- 2) QUIEN CUBRE Y LLEGÓ CUENTA COMO EL GUARDA DEL PUESTO. Causa: "quién tiene el puesto" (private.post_guards) solo miraba
--    recepciones de guardas, y cada reloj decidía por su cuenta si había supervisor. Ahora private.post_cover es una fila más de
--    post_guards y todos los relojes la heredan. Cuando se va (toca "Me voy", sale del perímetro o su teléfono calla) sin que
--    haya llegado el relevo, a los 5 min sale "Puesto sin guarda".
-- 3) "Sin monitoreo" y "Sitio sin números de emergencia" son avisos de configuración: naranja, al administrador, una sola vez.

-- ===================== Dónde está quien cubre =====================
-- Sin coordenadas: solo si está dentro y a qué distancia. Una fila por persona; vive lo que dura la cobertura.
create table if not exists private.cover_presence (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  happened_at timestamptz not null,
  last_fix_at timestamptz not null,
  inside_site boolean not null,
  distance_m real,
  outside_since timestamptz,
  by_phone boolean not null default false
);
comment on table private.cover_presence is
  'Último reporte de quien cubre un puesto (supervisor o administrador). by_phone = en esta cobertura el teléfono (APK) ya se identificó con su llave, al llegar o en un latido: desde ahí su silencio cuenta, aunque después también abra la web.';
revoke all on private.cover_presence from public, anon, authenticated;

-- ¿Una ubicación prueba que está dentro? Falsa o con más de 100 m de error no prueba nada (null). Regla única de guardas y de quien cubre.
create or replace function private.fix_inside(p_dist real, p_radius integer, p_accuracy real, p_mocked boolean)
returns boolean language sql immutable set search_path to '' as $$
  select case when p_dist is null or coalesce(p_mocked, false) or coalesce(p_accuracy, 0) > 100 then null
              else p_dist <= coalesce(p_radius, 100) end
$$;

-- DUEÑO de "¿desde cuándo vale que un guarda llegue a este turno?": 2 h antes de que empiece. La misma ventana para el que inicia
-- y para el relevo que recibe. Quien cubre no la necesita: cubre un puesto que está solo AHORA (private.cover_allowed).
create or replace function private.arrival_from(p_start timestamptz)
returns timestamptz language sql immutable as $$ select p_start - interval '2 hours' $$;
revoke all on function private.arrival_from(timestamptz) from public, anon;
grant execute on function private.arrival_from(timestamptz) to authenticated;

-- ¿Sigue vigente este "Voy a cubrir"? En camino: hasta que alguien más lo tome o termine. Ya en el sitio: hasta que termine, y
-- solo termina por lo que pasa en el puesto: un guarda lo recibe (cover_release) o él se va (cover_leave).
create or replace function private.cover_open(p_event uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.shift_events e
     where e.id = p_event and e.event = 'covered'
       and not exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = e.id)
       and (exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
            or not exists (select 1 from public.shift_events n where n.event in ('covered', 'cover_ended') and n.shift_id = e.shift_id
                              and n.happened_at > e.happened_at)))
$$;

-- Lo que esta persona (supervisor o administrador) está cubriendo; arrived_at null = en camino. Si cancelan el turno: quien iba en
-- camino ya no tiene que ir; quien ya está en el puesto sigue ahí hasta que lo releven o se vaya.
create or replace function private.my_covers(p_user uuid)
returns table (event_id uuid, shift_id uuid, site_id uuid, post_id uuid, arrived_at timestamptz, ends_at timestamptz, notes text)
language sql stable security definer rows 2 set search_path to '' as $$
  -- materialized: primero las filas de esta persona, después las funciones. Si no, el planificador puede llamarlas por toda la tabla.
  with k as materialized (
    select e.id as event_id, sh.id as shift_id, sh.site_id, a.happened_at as arrived_at, sh.ends_at, sh.notes
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      left join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where e.event = 'covered' and e.covered_by = p_user and e.cover_kind in ('supervisor', 'admin')
       and (not sh.cancelled or a.id is not null))
  select k.event_id, k.shift_id, k.site_id, private.shift_post(k.shift_id), k.arrived_at, k.ends_at, k.notes
    from k where private.cover_open(k.event_id)
$$;

-- DUEÑO de "quién cubre este puesto y sigue ahí". Cuenta desde que llega (private.cover_arrive_do), aunque después cancelen ese turno. left_at = desde cuándo ya no está (null = está); gone_at = desde cuándo se le da por ido:
--   * fuera del perímetro: desde que salió;
--   * el teléfono que reporta solo (APK) calló, o no logra ubicarse: left_at es su última ubicación y se le da por ido al
--     cumplirse el tiempo rojo de "Sin señales" del sitio;
--   * terminó la hora que cubría y no reporta desde hace 5 min (igual que un guarda pasado de hora: 10 min después del fin);
--   * la cuenta fue desactivada.
-- Pasada su hora sigue contando mientras reporte desde el sitio: no se va hasta que llega el relevo.
create or replace function private.post_cover(p_post uuid)
returns table (event_id uuid, shift_id uuid, user_id uuid, since timestamptz, ends_at timestamptz, left_at timestamptz, gone_at timestamptz)
language sql stable security definer rows 2 set search_path to '' as $$
  -- materialized: primero las coberturas de este sitio, después las funciones (se llama en cada vuelta del reloj, por cada puesto).
  with k as materialized (
    select e.id as event_id, sh.id as shift_id, sh.site_id, e.covered_by as user_id, a.happened_at as since, sh.ends_at
      from public.site_posts sp
      join public.shifts sh on sh.site_id = sp.site_id and sh.ends_at > now() - interval '12 hours'
      join public.shift_events e on e.shift_id = sh.id and e.event = 'covered' and e.cover_kind in ('supervisor', 'admin')
      join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where sp.id = p_post)
  select k.event_id, k.shift_id, k.user_id, k.since, k.ends_at, g.left_at, g.gone_at
    from k
    join public.profiles p on p.id = k.user_id
    left join private.cover_presence f on f.user_id = k.user_id and f.site_id = k.site_id and f.last_fix_at >= k.since
    cross join lateral private.presence_rule('silent', k.site_id) l
    left join lateral (
      select v.left_at, v.gone_at from (values
        (1, not p.active, coalesce(f.last_fix_at, k.since), coalesce(f.last_fix_at, k.since)),
        (2, f.outside_since is not null, f.outside_since, f.outside_since),
        (3, f.by_phone and f.last_fix_at <= now() - make_interval(secs => l.red_s), f.last_fix_at, f.last_fix_at + make_interval(secs => l.red_s)),
        (4, k.ends_at <= now() and coalesce(f.last_fix_at, k.since) <= now() - interval '5 minutes',
            greatest(k.ends_at + interval '5 minutes', f.last_fix_at), greatest(k.ends_at, f.last_fix_at) + interval '5 minutes')
      ) v(ord, applies, left_at, gone_at) where v.applies order by v.ord limit 1) g on true
   where private.shift_post(k.shift_id) = p_post and private.cover_open(k.event_id)
$$;

-- ¿A qué turno pertenece lo que el guarda hizo a esta hora? El que empieza más cerca. Pero si está en un turno y el siguiente es
-- en el mismo puesto, es del que está corriendo: tocar algo a las 17:50 no confirma por adelantado el turno doble de las 18:00.
create or replace function private.shift_for(p_guard uuid, p_site uuid, p_at timestamptz, p_after interval default '00:00:00'::interval)
returns uuid language sql stable security definer set search_path to '' as $$
  select sh.id from public.shifts sh
   where sh.guard_id = p_guard and sh.site_id = p_site and not coalesce(sh.cancelled, false)
     and p_at between private.arrival_from(sh.starts_at) and sh.ends_at + p_after
     and not (sh.starts_at > p_at and exists (
           select 1 from public.shifts x
            where x.guard_id = p_guard and x.site_id = p_site and not coalesce(x.cancelled, false)
              and p_at >= x.starts_at and p_at < x.ends_at
              and coalesce(private.shift_post(x.id) = private.shift_post(sh.id), true)))
   order by abs(extract(epoch from (p_at - sh.starts_at))) limit 1
$$;

-- Qué alertas de puesto solo atiende quien va a cubrir este puesto (o el turno de este guarda que no llegó). Las pone "en camino"
-- cover_link, y son las que permiten cubrir. Sin puesto en la alerta solo se acepta si el sitio tiene uno o ninguno: no se adivina.
create or replace function private.cover_alerts(p_site uuid, p_post uuid, p_guard uuid)
returns setof uuid language sql stable security definer rows 2 set search_path to '' as $$
  select a.id from public.alerts a
   where a.site_id = p_site and a.source in ('relief', 'late_start') and a.resolved_at is null and a.case_state <> 'closed'
     and a.cover_state is distinct from 'cubierto'
     and (private.case_needs_guard(a)
            and (a.post_id = p_post
                 or a.post_id is null and (select count(*) from public.site_posts sp where sp.site_id = p_site and sp.active) <= 1)
          or a.source = 'late_start' and a.guard_id = p_guard and (a.post_id is null or a.post_id is not distinct from p_post))
$$;

-- DUEÑO de "¿se puede cubrir este puesto?" (R17, Isaac 22 dic): solo si una alerta dice que ahora mismo le falta gente, sea el
-- supervisor o el guarda que él manda. Cuenta también mientras lo sostiene alguien de paso por esa misma alerta: el guarda que se
-- quedó porque no llegó el relevo, o quien ya lo cubre y pide que lo releven. p_post null = la app no dijo cuál.
create or replace function private.cover_allowed(p_site uuid, p_post uuid, p_guard uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from private.cover_alerts(p_site, p_post, p_guard))
      or exists (select 1 from public.alerts a where a.site_id = p_site and a.source = 'relief' and private.relief_case_open(a)
                    and (a.post_id = p_post and a.title = 'Falta un guarda en el puesto' or p_post is null and private.case_needs_guard(a)))
      or exists (select 1 from public.shift_coverages c where c.post_id = p_post and c.ended_at is null)
      or exists (select 1 from private.post_cover(p_post))
$$;

-- Quién tiene el puesto: guardas con recepción y, desde hoy, quien cubre y llegó.
CREATE OR REPLACE FUNCTION private.post_guards(p_post uuid)
 RETURNS TABLE(reception_id uuid, guard_id uuid, since timestamp with time zone, ends_at timestamp with time zone, scheduled boolean, stale boolean, gone_since timestamp with time zone, counts boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with o as (
    select oc.reception_id, oc.guard_id, oc.since, sp.site_id, coalesce(sp.shift_hours, 12) as shift_hours
      from private.post_occupants(p_post) oc
      join public.site_posts sp on sp.id = p_post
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
           exists (select 1 from public.guard_presence g where g.guard_id = o.guard_id and g.site_id = o.site_id) as has_presence
      from o
  ), f0 as (
    select e.reception_id, e.guard_id, e.since,
           case when e.in_shift then null
                when e.shift_end is not null then e.shift_end
                when e.shift_at_reception then null
                else e.since + make_interval(hours => e.shift_hours) end as ends_at,
           (not e.in_shift and e.shift_end is not null) as scheduled,
           private.reception_stale(e.guard_id, e.site_id, e.since, e.shift_hours) as stale,
           e.has_presence, e.away_since as away
      from e
  ), f as (
    select f0.*, case when f0.has_presence then f0.away when f0.stale then f0.since end as gone_since
      from f0
  )
  select f.reception_id, f.guard_id, f.since, f.ends_at, f.scheduled, f.stale, f.gone_since,
         not ((f.stale or (f.ends_at is not null and f.ends_at <= now()))
              and f.gone_since is not null and f.gone_since <= now() - interval '5 minutes')
    from f
  union all
  -- Quien cubre y ya llegó (supervisor o administrador) cuenta como un guarda más del puesto (private.post_cover).
  select null, c.user_id, c.since, null, false, false, c.left_at,
         c.left_at is null or c.left_at > now() - interval '5 minutes'
    from private.post_cover(p_post) c
   order by 3 desc, 1 desc nulls last
$function$;
-- Cuántas filas devuelven de verdad. Sin esto el planificador supone 1000 personas por puesto y elige planes para tablas enormes.
alter function private.post_occupants(uuid) rows 3;
alter function private.post_guards(uuid) rows 3;
alter function private.presence_rule(text, uuid) rows 1;

-- "Llegó el relevo": también lo es quien llegó a cubrir.
CREATE OR REPLACE FUNCTION private.is_relief_for(p_guard uuid, p_post uuid, p_start timestamp with time zone, p_cover_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(coalesce(private.post_held_since(p_guard, p_post),
                           (select min(c.since) from private.post_cover(p_post) c where c.user_id = p_guard))
                  >= greatest(private.arrival_from(p_start), p_cover_at), false)
$function$;

-- ===================== Al irse =====================
-- ÚNICA forma de terminar la cobertura porque quien cubría se fue. Si ya había salido, la hora es la de su salida.
create or replace function private.cover_leave(p_user uuid, p_post uuid, p_reason text)
returns integer language plpgsql security definer set search_path to '' as $$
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
           (select c.left_at from private.post_cover(k.post_id) c where c.event_id = k.event_id) as left_at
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
end $$;

-- ¿Lo último que pasó en este puesto es que se fue quien lo cubría, y sigue sin nadie? A los 5 min da la roja "Puesto sin
-- guarda", una por salida, sin guarda a quien culpar. Si no vuelve en los 30 min siguientes a darlo por ido, la cobertura termina
-- sola y su teléfono deja de reportar; mientras tanto, volver apaga la roja. Devuelve true mientras ese sea el caso (los demás avisos del puesto dirían algo viejo).
create or replace function private.cover_left_check(p_post uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  k record;
  p record;
begin
  perform private.cover_leave(c.user_id, p_post, 'No volvió al sitio.')
     from (select distinct x.user_id from private.post_cover(p_post) x where x.gone_at <= now() - interval '30 minutes') c;
  if exists (select 1 from private.post_guards(p_post) g where g.counts) then return false; end if;

  -- materialized: primero las salidas recientes de este sitio, después shift_post.
  with s as materialized (
    select e.id, e.covered_by, x.happened_at, sh.id as shift_id
      from public.site_posts sp join public.shift_events x on x.site_id = sp.site_id and x.event = 'cover_ended'
      join public.shift_events e on e.id = x.ref_id join public.shifts sh on sh.id = e.shift_id
     where sp.id = p_post and x.actor_id = e.covered_by and x.happened_at > now() - interval '12 hours')
  select q.* into k from (
    select c.event_id, c.user_id, c.left_at, c.shift_id from private.post_cover(p_post) c where c.left_at is not null
    union all
    -- actor = quien cubría: se fue. Si la cerró un guarda al llegar, hubo relevo y no es una salida.
    select s.id, s.covered_by, s.happened_at, s.shift_id from s where private.shift_post(s.shift_id) = p_post) q
   order by q.left_at desc limit 1;
  if not found then return false; end if;
  -- Después de irse el puesto se movió (alguien recibió o entregó, o cerraron un turno): manda eso.
  if exists (select 1 from public.post_handovers h where h.post_id = p_post and h.kind in ('reception', 'delivery') and h.created_at > k.left_at)
     or exists (select 1 from public.post_holder_ends n where n.post_id = p_post and n.ended_at > k.left_at) then
    return false;
  end if;
  -- Cuando se fue ya había un guarda en el puesto: no quedó solo. Lo que pase después es de ese guarda y tiene sus propios avisos.
  if exists (select 1 from private.post_guards(p_post) g where g.reception_id is not null and g.since <= k.left_at
                and (g.gone_since is null or g.gone_since > k.left_at)) then
    return false;
  end if;
  -- El turno que cubría pide guarda hasta que termina, salvo que la administración lo haya cancelado. (El de "Cobertura:" lo cancela
  -- el sistema al irse quien cubre: eso no dice que el puesto ya no necesite a nadie.)
  if not (private.post_needs_guard(p_post)
          or exists (select 1 from public.shifts sh where sh.id = k.shift_id and now() < sh.ends_at
                        and (not sh.cancelled or coalesce(sh.notes, '') like 'Cobertura:%'))) then
    return false;
  end if;
  -- Tocó "Me voy" hace menos de 5 min: todavía no suena, y nadie más debe decir otra cosa del puesto.
  if k.left_at > now() - interval '5 minutes' then return true; end if;

  select sp.name, sp.site_id, st.company_id, pr.full_name into p
    from public.site_posts sp join public.sites st on st.id = sp.site_id left join public.profiles pr on pr.id = k.user_id where sp.id = p_post;
  insert into public.alerts (company_id, site_id, post_id, source, source_id, severity, title, detail)
  values (p.company_id, p.site_id, p_post, 'relief', md5(k.event_id::text || '|left|' || extract(epoch from k.left_at)::text)::uuid, 'red',
          'Puesto sin guarda',
          p.name || ': ' || coalesce(p.full_name, 'quien cubría') || ' lo cubría y ya no está desde las '
          || private.hora(p.company_id, k.left_at) || '. No ha llegado el relevo.')
  on conflict (source, source_id) do nothing;
  return true;
end $$;

-- Un caso de puesto deja de ser urgente porque llegó alguien (guarda que recibe o persona que cubre): si hay una falta que juzgar
-- queda por decidir; si no, se resuelve.
create or replace function private.post_case_filled(a public.alerts, p_fault boolean, p_what text, p_note text, p_who text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if a.source = 'late_start' or a.review_pending or p_fault then
    perform private.fault_to_decide(a.id, p_what || ' Falta decidir si fue falta.', p_who);
  else
    update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = p_note where id = a.id;
  end if;
end $$;

-- Quien cubre está en el puesto: lo que el puesto tenía abierto por estar solo termina, igual que cuando un guarda lo recibe.
create or replace function private.cover_fills_post(p_event uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  a public.alerts%rowtype;
  c record;
begin
  select e.covered_by_name as who, private.shift_post(e.shift_id) as post into c
    from public.shift_events e where e.id = p_event and e.cover_kind in ('supervisor', 'admin');
  if c.post is null then return; end if;
  for a in
    select x.* from public.alerts x
     where x.post_id = c.post and x.source in ('relief', 'late_start') and private.relief_case_open(x)
       and x.cover_state is distinct from 'cubierto' and private.case_needs_guard(x)
     order by x.created_at, x.id for update of x
  loop
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      'Lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.',
      'Resuelta: lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.', c.who);
  end loop;
end $$;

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
                -- El anterior sigue en el puesto: el relevo es otra persona, no él mismo recibiendo otra vez.
                when new.kind = 'reception' and private.case_needs_guard(x) then coalesce(private.post_held_since(new.actor_id, new.post_id) >= new.created_at, true)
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
    elsif new.kind = 'reception' then
      perform private.post_case_filled(a, v_admin, 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda.', 'Resuelta: llegó el relevo.', v_who);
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

CREATE OR REPLACE FUNCTION private.cover_arrived_alerts()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  sh public.shifts%rowtype;
  v_hm text := private.hora(new.company_id, coalesce(new.happened_at, now()));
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
            || case when new.via = 'manual' then ' (lo marcó con el botón, sin GPS)' else ' (GPS dentro del sitio)' end || '. La emergencia está resuelta.');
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
  -- Lo que ese puesto tenía abierto sin estar ligado a esta cobertura (la roja nació después del aviso) también termina.
  perform private.cover_fills_post(new.ref_id);
  return null;
exception when others then
  raise warning 'cover_arrived_alerts: %', sqlerrm;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.relief_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  c record;
  l record;
  v_open public.shift_coverages%rowtype;
  v_late interval;
  v_name text;
  v_gname text;
  v_n int;
  v_alerts int := 0;
  v_cov int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
    where sp.active
  loop
    -- Se fue quien cubría y no llegó nadie: es lo último que pasó en el puesto, y lo que hay que decir.
    if private.cover_left_check(p.id) then continue; end if;
    select * into c from private.relief_check(p.id);
    if c.guard_id is not null then
      v_late := now() - c.ends_at;
      select full_name into v_name from public.profiles where id = c.next_guard_id;
      select full_name into v_gname from public.profiles where id = c.guard_id;
      if v_late > interval '15 minutes' then
        insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                            missing_guard_id, missing_shift_id, started_at)
        values (p.company_id, p.site_id, p.id, c.shift_id, c.guard_id, 'stayed',
                c.next_guard_id, c.next_shift_id, c.ends_at)
        on conflict (post_id) where ended_at is null do nothing;
        get diagnostics v_n = row_count;
        v_cov := v_cov + v_n;
        insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                                   severity, title, detail)
        values (p.company_id, p.site_id, p.id, c.guard_id, c.next_guard_id, 'relief',
                md5(c.shift_id::text || '|15')::uuid, 'orange', 'El relevo no llegó',
                p.name || ': ' || coalesce(v_name, 'nadie programado') || ' debía llegar a las ' ||
                private.hora(p.company_id, c.ends_at) || '. ' ||
                coalesce(v_gname, 'El guarda') || ' sigue en el puesto.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
      select * into v_open from public.shift_coverages where post_id = p.id and ended_at is null;
      if v_late > interval '60 minutes' and v_open.decided_by is null then
        insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                                   severity, title, detail)
        values (p.company_id, p.site_id, p.id, c.guard_id, c.next_guard_id, 'relief',
                md5(c.shift_id::text || '|60')::uuid, 'red', 'El relevo no llegó (1 hora sin decisión)',
                p.name || ': decida si sigue el mismo guarda o si el supervisor cubre.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
      continue;
    end if;

    select h.id, h.kind, h.actor_id, h.created_at into l
      from public.post_handovers h
     where h.post_id = p.id and h.kind in ('reception', 'delivery') and h.created_at > now() - interval '15 days'
     order by h.created_at desc, h.id desc limit 1;
    if found and l.kind = 'delivery' and l.created_at < now() - interval '5 minutes'
       and private.post_needs_guard(p.id)
       and not exists (select 1 from private.post_guards(p.id) pg where pg.counts) then
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (p.company_id, p.site_id, p.id, l.actor_id, 'relief', md5(l.id::text || '|empty')::uuid, 'red',
              'Puesto sin guarda',
              p.name || ': se entregó a las ' || private.hora(p.company_id, l.created_at)
              || ' y nadie lo ha recibido.')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_alerts := v_alerts + v_n;
    end if;
  end loop;
  return jsonb_build_object('relief_alerts', v_alerts, 'coverages_opened', v_cov);
end $function$;

-- ===================== El teléfono de quien cubre =====================
create or replace function private.cover_presence_set(p_user uuid, p_site uuid, p_at timestamptz, p_inside boolean, p_dist real, p_by_phone boolean)
returns void language sql security definer set search_path to '' as $$
  insert into private.cover_presence as f (user_id, site_id, happened_at, last_fix_at, inside_site, distance_m, outside_since, by_phone)
  values (p_user, p_site, p_at, p_at, p_inside, p_dist, case when not p_inside then p_at end, p_by_phone)
  on conflict (user_id) do update
     set site_id = excluded.site_id, happened_at = excluded.happened_at, last_fix_at = excluded.last_fix_at,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, by_phone = f.by_phone or excluded.by_phone,
         outside_since = case when not p_inside then coalesce(case when f.site_id = excluded.site_id then f.outside_since end, p_at) end
   where f.happened_at <= excluded.happened_at
$$;

-- Lo que esta persona (supervisor, administrador o guarda enviado) dijo que va a cubrir y todavía no ha llegado.
create or replace function private.cover_on_way(p_user uuid)
returns table (event_id uuid, shift_id uuid, site_id uuid, since timestamptz)
language sql stable security definer rows 2 set search_path to '' as $$
  with k as materialized (
    select e.id, sh.id as shift_id, sh.site_id, e.happened_at
      from public.shift_events e join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
     where e.event = 'covered' and e.needs_arrival and e.covered_by = p_user
       and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id))
  select k.id, k.shift_id, k.site_id, k.happened_at from k where private.cover_open(k.id)
$$;

-- DUEÑO de "llegó a cubrir": lo mismo si lo dice su teléfono al entrar al sitio (cover_auto_arrive) o el botón (shift_cover_arrive).
-- Quien llama ya comprobó que su GPS está dentro del sitio. null = ya estaba anotada.
-- ¿Es un sitio donde el GPS no se verifica (túnel, parqueo, metro)? Es el interruptor "Guarda sin ubicación" que ya existe en
-- Tiempos de alertas del sitio, apagado.
create or replace function private.site_without_gps(p_site uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select not l.enabled from private.presence_rule('gps', p_site) l
$$;

create or replace function private.cover_arrive_do(p_user uuid, p_shift uuid, p_event uuid, p_dist real, p_auto boolean, p_by_phone boolean)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_role text;
  v_id uuid;
  v_hm text;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  -- El teléfono reporta sin sesión: el rol sale de la persona (las mismas palabras de private.alert_actor_role).
  select x.full_name, case x.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end
    into v_name, v_role from public.profiles x where x.id = p_user;
  if v_role <> 'guard' then
    -- Una persona, un puesto: si seguía cubriendo otro, ese queda sin ella desde ahora.
    perform private.cover_leave(p_user, c.post_id, 'Pasó a cubrir otro puesto.')
      from (select distinct k.post_id from private.my_covers(p_user) k where k.post_id is distinct from private.shift_post(p_shift)) c;
    -- Empieza otra cobertura: lo que se sabía de la anterior (y si la reportaba el teléfono) ya no vale.
    delete from private.cover_presence where user_id = p_user;
    perform private.cover_presence_set(p_user, sh.site_id, now(), true, p_dist, p_by_phone);
  end if;

  v_id := private.shift_apply(p_shift, 'cover_arrived', case when p_dist is null then 'manual' else 'app' end, now(), p_user,
    case when p_dist is null then 'Llegó al sitio (sin GPS): lo marcó con el botón.' else 'Llegó al sitio, a ' || round(p_dist) || ' m del punto' || case when p_auto then ' (lo marcó su teléfono al entrar)' else '' end || '.' end, null, p_event, null, null, v_name, v_role, null, p_event);
  if v_id is null then
    return false;
  end if;
  v_hm := private.hora(v_site.company_id, now());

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
  values (v_site.company_id, p_user, 'shift_cover_arrived', p_user,
          v_site.name || ' · llegó a cubrir a las ' || v_hm || coalesce(' a ' || round(p_dist) || ' m', ' (sin GPS, con el botón)'));
  perform private.cover_notify(v_id, v_site.company_id, 'arrive',
    '✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name,
    'Llegó al sitio a las ' || v_hm || coalesce(' (a ' || round(p_dist) || ' m del punto)', ' (lo marcó con el botón, sin GPS)') || '. El puesto está cubierto.',
    v_site.id, p_shift, p_user);
  return true;
end $$;

-- Llegada automática (R14 #14 y #20, R17): el teléfono de quien va a cubrir entró al sitio. Una ubicación falsa, imprecisa o vieja
-- no prueba nada. Si dijo que cubría dos puestos del mismo sitio, va al último que dijo.
create or replace function private.cover_auto_arrive(p_user uuid, p_at timestamptz, p_lat double precision, p_lng double precision,
                                                     p_accuracy_m real, p_is_mocked boolean, p_by_phone boolean)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  k record;
begin
  if p_at is null or p_at < now() - interval '5 minutes' then return false; end if;
  for k in
    select distinct on (w.site_id) w.event_id, w.shift_id, w.since, private.photo_distance(p_lat, p_lng, s.lat, s.lng) as dist, s.radius_m
      from private.cover_on_way(p_user) w join public.sites s on s.id = w.site_id
     order by w.site_id, w.since desc
  loop
    if p_at >= k.since and private.fix_inside(k.dist, k.radius_m, p_accuracy_m, p_is_mocked) then
      perform private.cover_arrive_do(p_user, k.shift_id, k.event_id, k.dist, true, p_by_phone);
      return true;
    end if;
  end loop;
  return false;
end $$;

-- Latido del supervisor o administrador que cubre. En camino: solo se mira si ya entró al sitio, no se guarda dónde está. En el
-- sitio: se guarda si está dentro o fuera. Si no cubre nada, contesta "sin turno" y el teléfono se calla solo.
create or replace function private.cover_beat_store(p_user uuid, p_at timestamptz, p_lat double precision, p_lng double precision,
                                                    p_accuracy_m real, p_is_mocked boolean, p_by_phone boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_s public.sites%rowtype;
  v_at timestamptz := least(private.device_time(p_at), now());
  v_arrived boolean := p_at is not null and private.cover_auto_arrive(p_user, least(private.device_time(p_at), now()), p_lat, p_lng, p_accuracy_m, p_is_mocked, p_by_phone);
  v_dist real;
  v_inside boolean;
  k record;
begin
  select s.* into v_s from private.my_covers(p_user) c join public.sites s on s.id = c.site_id
   where c.arrived_at is not null order by c.arrived_at desc limit 1;
  if p_at is null or not found then
    -- stored = "este latido cuenta": al que va en camino el teléfono no debe callarlo.
    return case when p_at is not null and exists (select 1 from private.cover_on_way(p_user))
                then jsonb_build_object('ok', true, 'stored', true, 'on_post', true, 'on_way', true, 'missing', '[]'::jsonb)
                else jsonb_build_object('ok', true, 'stored', false, 'off_turn', true, 'on_post', false) end;
  end if;
  v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
  v_inside := private.fix_inside(v_dist, v_s.radius_m, p_accuracy_m, p_is_mocked);
  perform private.location_flag(v_s.company_id, v_s.id, p_user, 'supervisor', 'cubriendo', p_accuracy_m, p_is_mocked, v_at);
  if v_inside is false and not (select l.enabled from private.presence_rule('outside', v_s.id) l) then v_inside := null; end if;
  -- El teléfono se identificó, aunque no traiga ubicación: desde ahora su silencio cuenta.
  if p_by_phone then
    update private.cover_presence f set by_phone = true where f.user_id = p_user and f.site_id = v_s.id and not f.by_phone;
  end if;
  -- Sin una ubicación que pruebe algo no se guarda: el silencio se cuenta desde la última buena. En un sitio sin GPS la señal del
  -- teléfono es lo único que hay: mientras llegue, sigue ahí.
  if v_inside is null and private.site_without_gps(v_s.id) then
    update private.cover_presence f set last_fix_at = v_at, happened_at = v_at
     where f.user_id = p_user and f.site_id = v_s.id and f.happened_at <= v_at;
  elsif v_inside is not null then
    perform private.cover_presence_set(p_user, v_s.id, v_at, v_inside, v_dist, p_by_phone);
    if v_inside then
      -- Había salido y volvió: el puesto ya no está solo.
      for k in select c.event_id from private.my_covers(p_user) c where c.arrived_at is not null and c.site_id = v_s.id loop
        perform private.cover_fills_post(k.event_id);
      end loop;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'stored', true, 'on_post', true, 'inside', v_inside, 'arrived', v_arrived, 'missing', '[]'::jsonb);
end $$;

CREATE OR REPLACE FUNCTION private.guard_beat_store(p_uid uuid, p_id uuid, p_at timestamp with time zone, p_lat double precision, p_lng double precision, p_accuracy_m real, p_battery integer, p_charging boolean, p_perms jsonb, p_is_mocked boolean, p_phone_key uuid, p_app_build text, p_slept_from timestamp with time zone, p_phone_model text, p_android text, p_power jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
  v_site uuid;
  v_at timestamptz;
  v_s public.sites%rowtype;
  v_dist real;
  v_inside boolean;
  v_nogps boolean;
  v_phone text := 'ok';
  v_perms jsonb := private.perms_clean(p_perms);
  v_build text := nullif(left(trim(coalesce(p_app_build, '')), 40), '');
  v_model text := nullif(left(trim(coalesce(p_phone_model, '')), 60), '');
  v_android text := nullif(left(trim(coalesce(p_android, '')), 20), '');
  v_slept int;
  v_power jsonb;
begin
  select company_id into v_company from public.profiles where id = p_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  -- Un reloj adelantado no inventa un "visto" del futuro ni uno atrasado más de 2 h.
  v_at := least(private.device_time(p_at), now());

  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(p_uid, v_at);
  if v_site is null then return jsonb_build_object('ok', true, 'stored', false, 'off_turn', true); end if;
  select * into v_s from public.sites where id = v_site;

  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180 then
    v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
    v_inside := private.fix_inside(v_dist, v_s.radius_m, p_accuracy_m, p_is_mocked);
  end if;
  v_nogps := coalesce(v_perms ->> 'location', 'ok') <> 'ok' or coalesce((v_perms ->> 'gps_on')::boolean, true) = false;

  -- El puesto manda: el latido de un teléfono que no tiene el turno no cuenta como "el guarda está vivo".
  v_phone := private.duty_phone_check(p_uid, p_phone_key, v_inside);
  if v_phone = 'other_phone' then
    return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                              'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = p_uid));
  end if;

  -- Va a cubrir otro sitio: en cuanto entra, llegó.
  perform private.cover_auto_arrive(p_uid, v_at, p_lat, p_lng, p_accuracy_m, p_is_mocked, false);

  -- "Estuve dormido desde": solo vale si es anterior a este latido y de las últimas 24 h.
  if p_slept_from is not null and p_slept_from < v_at and p_slept_from > v_at - interval '24 hours' then
    v_slept := extract(epoch from (v_at - p_slept_from))::int;
  end if;

  -- Lo que el teléfono registró de su último corte. Se guarda ANTES de actualizar la presencia: el disparador de
  -- presencia (presence_check) ya lo encuentra cuando anota que la causa terminó.
  v_power := private.power_clean(p_power, v_at);

  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms,
                                  accuracy_m, is_mocked, phone_key, slept_s, app_build, phone_model, android, power)
  values (p_id, p_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms, p_accuracy_m, p_is_mocked, p_phone_key,
          v_slept, v_build, v_model, v_android, v_power);

  insert into public.guard_presence as gp (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m,
                                           inside_site, distance_m, battery_pct, charging, perms, no_gps_since, outside_since,
                                           app_build, phone_key, phone_model, android)
  values (p_uid, v_company, v_site, v_at, p_lat, p_lng, p_accuracy_m, v_inside, v_dist, p_battery, p_charging, v_perms,
          case when v_nogps then v_at end, case when v_inside is false then v_at end, v_build, p_phone_key, v_model, v_android)
  on conflict (guard_id) do update
     set company_id = excluded.company_id, site_id = excluded.site_id, happened_at = excluded.happened_at,
         last_beat_at = now(), lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
         charging = excluded.charging, perms = excluded.perms,
         app_build = coalesce(excluded.app_build, gp.app_build), phone_key = coalesce(excluded.phone_key, gp.phone_key),
         phone_model = coalesce(excluded.phone_model, gp.phone_model), android = coalesce(excluded.android, gp.android),
         no_gps_since = case when v_nogps then coalesce(case when gp.site_id = excluded.site_id then gp.no_gps_since end, excluded.happened_at) end,
         outside_since = case when v_inside is false then coalesce(case when gp.site_id = excluded.site_id then gp.outside_since end, excluded.happened_at)
                              when v_inside is true then null
                              else case when gp.site_id = excluded.site_id then gp.outside_since end end
   where gp.happened_at <= excluded.happened_at;

  -- La lista de teléfonos del administrador muestra cómo está preparado cada uno HOY, no solo el día del pedido.
  if p_phone_key is not null and v_perms <> '{}'::jsonb then
    update public.company_phones f set ready = v_perms, ready_at = now(), last_seen_at = now()
     where f.company_id = v_company and f.phone_key = p_phone_key;
  end if;

  perform private.location_flag(v_company, v_site, p_uid, 'guard', 'latido', p_accuracy_m, p_is_mocked, v_at);
  if v_slept is not null then
    perform private.phone_sleep_check(p_uid, v_company, v_site, v_at, v_slept, p_battery, v_perms);
  end if;
  -- 'missing': qué le falta al teléfono, para que la pantalla del guarda lo diga con las mismas palabras del tablero.
  -- 'on_post': ¿el guarda tiene un puesto recibido AHORA? (la misma regla del tablero, private.guard_duty_now). El
  -- servicio de turno del teléfono solo corre con un puesto recibido; si el puesto ya es de otro (relevo en otro
  -- teléfono, turno cerrado desde la web) y la app está cerrada, con esto se apaga solo: fuera del turno el
  -- teléfono no sigue leyendo ni mandando la ubicación. (El horario ±30 min sigue contando para guardar el latido.)
  return jsonb_build_object('ok', true, 'stored', true, 'taken_over', v_phone = 'taken_over',
                            'missing', to_jsonb(private.guard_perms_missing(v_perms)),
                            'on_post', private.guard_duty_now(p_uid) is not null or exists (select 1 from private.cover_on_way(p_uid)));
end $function$;

CREATE OR REPLACE FUNCTION public.guard_beat(p_id uuid, p_at timestamp with time zone, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_accuracy_m real DEFAULT NULL::real, p_battery integer DEFAULT NULL::integer, p_charging boolean DEFAULT NULL::boolean, p_perms jsonb DEFAULT '{}'::jsonb, p_is_mocked boolean DEFAULT NULL::boolean, p_phone_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when (select private.user_role()) in ('supervisor', 'company_admin')
              then private.cover_beat_store((select auth.uid()), p_at, p_lat, p_lng, p_accuracy_m, p_is_mocked, false)
              else private.guard_beat_store((select auth.uid()), p_id, p_at, p_lat, p_lng, p_accuracy_m, p_battery, p_charging,
                                            p_perms, p_is_mocked, p_phone_key, null, null, null, null, null) end
$function$;

CREATE OR REPLACE FUNCTION public.guard_beat_ticket(p_ticket text, p_id uuid, p_at timestamp with time zone, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_accuracy_m real DEFAULT NULL::real, p_battery integer DEFAULT NULL::integer, p_charging boolean DEFAULT NULL::boolean, p_perms jsonb DEFAULT '{}'::jsonb, p_is_mocked boolean DEFAULT NULL::boolean, p_phone_key uuid DEFAULT NULL::uuid, p_app_build text DEFAULT NULL::text, p_slept_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_phone_model text DEFAULT NULL::text, p_android text DEFAULT NULL::text, p_power jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  t private.panic_tickets%rowtype;
  v_role text;
begin
  if coalesce(p_ticket, '') = '' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into t from private.panic_tickets
   where token_hash = encode(extensions.digest(p_ticket, 'sha256'), 'hex') and issued_at > now() - interval '30 days';
  if found then
    select p.role::text into v_role from public.profiles p join public.companies c on c.id = p.company_id and c.active
     where p.id = t.guard_id and p.active;
  end if;
  if v_role in ('supervisor', 'company_admin') then
    return private.cover_beat_store(t.guard_id, p_at, p_lat, p_lng, p_accuracy_m, p_is_mocked, true);
  end if;
  if v_role is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.guard_beat_store(t.guard_id, p_id, p_at, p_lat, p_lng, p_accuracy_m, p_battery, p_charging,
                                  p_perms, p_is_mocked, t.phone_key, p_app_build, p_slept_from,
                                  p_phone_model, p_android, p_power);
end $function$;

CREATE OR REPLACE FUNCTION public.panic_ticket_issue(p_phone_key uuid DEFAULT NULL::uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  -- Al supervisor o administrador solo mientras cubre un puesto o va en camino: con ella su teléfono reporta que llegó y que sigue ahí. No le sirve
  -- para el pánico (private.panic_by_ticket exige guarda).
  if private.user_role() is distinct from 'guard'
     and not (coalesce(private.user_role()::text in ('supervisor', 'company_admin'), false)
              and (exists (select 1 from private.my_covers(v_uid) k where k.arrived_at is not null) or exists (select 1 from private.cover_on_way(v_uid)))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_company := private.user_company();
  insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key)
  values (encode(extensions.digest(v_token, 'sha256'), 'hex'), v_uid, v_company, p_phone_key);
  delete from private.panic_tickets t
   where t.guard_id = v_uid
     and t.token_hash not in (select x.token_hash from private.panic_tickets x where x.guard_id = v_uid
                               order by x.issued_at desc limit 3);
  return v_token;
end $function$;

drop function if exists public.shift_cover_arrive(uuid, double precision, double precision);
CREATE OR REPLACE FUNCTION public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision,
  p_accuracy_m real default null, p_is_mocked boolean default null, p_ticket text default null)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  cov public.shift_events%rowtype;
  v_name text;
  v_role text := private.alert_actor_role();
  v_dist real;
  v_radius int;
  v_inside boolean;
  -- La llave la tiene el servicio del teléfono, el que después dice si sigue ahí: con ella su silencio cuenta, y sin ella no se
  -- puede marcar sin ubicación (R17). El APK anterior no la manda (null): le vale solo con GPS adentro.
  v_no_gps boolean;
  v_app boolean := exists (select 1 from private.panic_tickets k where k.guard_id = v_uid and k.issued_at > now() - interval '30 days'
                              and k.token_hash = encode(extensions.digest(coalesce(p_ticket, ''), 'sha256'), 'hex'));
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select e.* into cov from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
  if cov.id is null or cov.covered_by is distinct from v_uid or exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id) then
    raise exception 'Usted no está cubriendo este turno.' using errcode = '42501';
  end if;
  if exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  if sh.cancelled then
    raise exception 'La administración canceló este turno: ya no hay que cubrirlo.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(v_site.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, v_site.lat, v_site.lng);

  v_inside := private.fix_inside(v_dist, v_radius, p_accuracy_m, p_is_mocked);

  -- Mandó una llave que ya no vale (venció o es de otra vez): si se aceptara, nadie notaría que el teléfono calló.
  if p_ticket is not null and not v_app then
    return jsonb_build_object('ok', false, 'need_key', true,
      'message', 'La llegada no se marcó: no se pudo comprobar este teléfono. Revise su conexión y toque otra vez.');
  end if;
  v_no_gps := private.site_without_gps(v_site.id);
  -- Sin GPS y con "Guarda fuera del puesto" también apagada, la ubicación no dice nada, igual que en el latido.
  if v_no_gps and v_inside is false and not (select l.enabled from private.presence_rule('outside', v_site.id) l) then v_inside := null; end if;

  if v_no_gps and v_app and v_inside is null and not coalesce(p_is_mocked, false) then
    v_dist := null;  -- marcó con el botón: no hay una ubicación que lo pruebe
  elsif v_inside is null then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada ' || case when p_is_mocked then 'con una ubicación falsa' when v_no_gps then 'fuera de la app del teléfono' else 'sin GPS' end || ': no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'message', case
      when p_is_mocked then 'Su teléfono está dando una ubicación falsa. Quite la app que la cambia e intente de nuevo.'
      when v_no_gps then 'Este sitio trabaja sin GPS: marque la llegada desde la app del teléfono.'
      else 'La llegada no se marcó: su teléfono no logra ubicarlo y este sitio exige GPS. Encienda la ubicación, salga a cielo abierto y toque otra vez. Si ya está en el puesto y sigue fallando, llame a la administración.' end);
  elsif not v_inside then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'distance_m', round(v_dist), 'radius_m', v_radius,
      'message', 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.');
  end if;

  if not private.cover_arrive_do(v_uid, p_shift, cov.id, v_dist, false, v_app) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $function$;

CREATE OR REPLACE FUNCTION public.my_cover_pending()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'shift_id', sh.id, 'site_id', sh.site_id, 'site_name', st.name,
           'for_name', case when sh.guard_id = e.covered_by then null else p.full_name end,
           'marked_at', e.happened_at, 'from', e.cover_from, 'ends_at', sh.ends_at,
           'deadline', private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes))
         order by e.happened_at), '[]'::jsonb)
    from private.cover_on_way((select auth.uid())) w
    join public.shift_events e on e.id = w.event_id
    join public.shifts sh on sh.id = w.shift_id
    join public.sites st on st.id = sh.site_id
    join public.companies c on c.id = sh.company_id
    left join public.profiles p on p.id = sh.guard_id
$function$;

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
     where a.id in (select private.cover_alerts(sh.site_id, private.shift_post(p_shift), sh.guard_id))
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

CREATE OR REPLACE FUNCTION private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone)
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
  -- Se cubre un puesto que está solo ahora, nunca un turno que no ha empezado (para eso se cambia el turno).
  if sh.starts_at > now() then
    raise exception 'Ese turno todavía no empieza. Se cubre un puesto que está sin guarda ahora; para un turno que viene, cambie el turno.' using errcode = '22023';
  end if;
  v_from := coalesce(p_from, now());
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
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_mins)) then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if v_prev is not null then
    perform private.cover_link(v_prev, p_shift, p_eta, v_note, true);
    return;
  end if;
  if not private.cover_allowed(sh.site_id, private.shift_post(p_shift), sh.guard_id) then
    raise exception 'Ahí no hay ninguna alerta de puesto sin guarda: no hay nada que cubrir.' using errcode = '22023';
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
            || private.hora(v_site.company_id, v_from);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  perform private.cover_notify(v_ev, v_site.company_id, 'mark',
    '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
    coalesce(v_who_name, 'La persona') || ' va en camino a ' || v_site.name ||
      case when sh.guard_id = v_who then '' else ' (turno de ' || coalesce(v_gname, '?') || ')' end ||
      case when p_eta is not null
           then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '. Su llegada se marca sola al entrar al sitio.'
           else '. Tiene ' || v_mins || ' min para llegar; su llegada se marca sola al entrar al sitio.' end,
    v_site.id, p_shift, v_uid,
    case when v_who is distinct from v_uid then v_who end);
end $function$;

-- Qué se puede cubrir en un sitio ahora: los puestos con alerta de que les falta gente y los turnos en curso de esos puestos.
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
       and sh.starts_at <= now() and private.cover_allowed(p_site, private.shift_post(sh.id), sh.guard_id) and sh.ends_at > now() - interval '1 hour'
       and st.state in ('programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto',
                        'reloj_revisar', 'cubierto_camino')),
    '[]'::jsonb);
end $function$;

create or replace function public.site_cover_options(p_site uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'shifts', public.site_cover_shifts(p_site),
    'posts', coalesce((
      select jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name) order by q.sort_order, q.name)
        from (select sp.id, sp.name, sp.sort_order from public.site_posts sp where sp.site_id = p_site and sp.active
              union all
              -- Un sitio sin puestos: el sitio es el puesto.
              select null, null, 0 where not exists (select 1 from public.site_posts sp where sp.site_id = p_site and sp.active)) q
       where private.cover_allowed(p_site, q.id, null)), '[]'::jsonb));
end $$;
revoke all on function public.site_cover_options(uuid) from public, anon;
grant execute on function public.site_cover_options(uuid) to authenticated;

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
    -- ¿Se ofrece "Cubrir turno"? Solo con una alerta de que a ese puesto le falta gente.
    'can_cover', x.st ->> 'state' in ('sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto', 'reloj_revisar')
                 and private.cover_allowed(p_site, private.shift_post(sh.id), sh.guard_id),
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
           and s0.starts_at <= now() and s0.starts_at > now() - interval '24 hours'
         order by s0.starts_at desc
         limit 1) sh
  left join public.profiles p on p.id = sh.guard_id
  -- "offset 0" evita que la base copie la llamada en cada columna que usa x.st (eran ~19 cálculos del estado por consulta).
  cross join lateral (select private.shift_state(sh.id) as st offset 0) x
$function$;

CREATE OR REPLACE FUNCTION public.relief_status(p_site uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
begin
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not coalesce(private.is_admin_of(v_company)
       or (private.user_role() = 'supervisor' and private.sees_site(p_site)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(x order by x->>'post_name') from (
      select jsonb_build_object(
        'post_id', sp.id, 'post_name', sp.name, 'can_cover', private.cover_allowed(p_site, sp.id, null),
        'guard_name', g.full_name, 'expected_at', c.ends_at, 'missing_name', n.full_name,
        'coverage', (select jsonb_build_object('kind', sc.kind, 'started_at', sc.started_at,
                                               'covering_name', cp.full_name, 'decided', sc.decided_by is not null,
                                               'acked_name', (select ap.full_name from public.profiles ap where ap.id = sc.acked_by))
                     from public.shift_coverages sc left join public.profiles cp on cp.id = sc.covering_id
                     where sc.post_id = sp.id and sc.ended_at is null)) as x
      from public.site_posts sp
      left join lateral private.relief_check(sp.id) c on true
      left join public.profiles g on g.id = c.guard_id
      left join public.profiles n on n.id = c.next_guard_id
      where sp.site_id = p_site and sp.active
        and (c.guard_id is not null
             or exists (select 1 from public.shift_coverages sc where sc.post_id = sp.id and sc.ended_at is null))
    ) q), '[]'::jsonb);
end $function$;

-- "Me voy": quien cubre deja el puesto. alone = no queda nadie; a los 5 min suena "Puesto sin guarda".
create or replace function public.shift_cover_leave(p_shift uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_post uuid := private.shift_post(p_shift);
begin
  if not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid
                    and e.cover_kind in ('supervisor', 'admin')) then
    raise exception 'Usted no está cubriendo este turno.' using errcode = '42501';
  end if;
  perform private.cover_leave(v_uid, v_post, 'Tocó "Me voy".');
  return jsonb_build_object('ok', true, 'alone', not exists (select 1 from private.post_guards(v_post) g where g.counts));
end $$;
revoke all on function public.shift_cover_leave(uuid) from public, anon;
grant execute on function public.shift_cover_leave(uuid) to authenticated;

-- Los puestos que estoy cubriendo y donde ya marqué llegada (franja "Está cubriendo…" con "Me voy").
create or replace function public.my_cover_active()
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('shift_id', c.shift_id, 'site_id', c.site_id, 'site_name', s.name, 'post_name', sp.name,
           'since', c.arrived_at, 'ends_at', c.ends_at, 'left_at', pc.left_at,
           -- Sitio con puestos y un turno que no dice cuál: no se adivina, así que no cuenta en ninguno y la franja lo dice.
           'post_missing', c.post_id is null and exists (select 1 from public.site_posts x where x.site_id = c.site_id and x.active),
           'alone', not exists (select 1 from private.post_guards(c.post_id) g where g.counts and g.guard_id <> (select auth.uid())))
         order by c.arrived_at), '[]'::jsonb)
    from (select distinct on (k.site_id, k.post_id) k.* from private.my_covers((select auth.uid())) k
           where k.arrived_at is not null order by k.site_id, k.post_id, k.arrived_at desc) c
    join public.sites s on s.id = c.site_id
    left join public.site_posts sp on sp.id = c.post_id
    left join lateral (select x.left_at from private.post_cover(c.post_id) x where x.event_id = c.event_id) pc on true
$$;
revoke all on function public.my_cover_active() from public, anon;
grant execute on function public.my_cover_active() to authenticated;

-- "Voy a cubrir yo" en la tarjeta de relevo callaba "Puesto sin guarda" sin que nadie hubiera llegado: pasa a ser la misma cobertura.
CREATE OR REPLACE FUNCTION public.relief_decide(p_post uuid, p_mode text, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_company uuid;
  c record;
  v_open public.shift_coverages%rowtype;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 500);
begin
  if p_mode is null or p_mode not in ('stay', 'supervisor') then
    raise exception 'decisión inválida' using errcode = '22023';
  end if;
  select sp.site_id, s.company_id into v_site, v_company
    from public.site_posts sp join public.sites s on s.id = sp.site_id where sp.id = p_post;
  if v_site is null or not coalesce(private.is_admin_of(v_company)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_mode = 'supervisor' and private.user_role() not in ('supervisor', 'company_admin') then
    raise exception 'solo un supervisor o administrador de la empresa puede cubrir' using errcode = '42501';
  end if;

  if p_mode = 'supervisor' and not private.cover_allowed(v_site, p_post, null) then
    raise exception 'Todavía no hay alerta en ese puesto: el guarda sigue ahí. Podrá cubrirlo si el relevo no llega.' using errcode = '22023';
  end if;

  select * into v_open from public.shift_coverages where post_id = p_post and ended_at is null for update;
  if not found then
    -- Aún no pasan los 15 min: se abre el tramo ya.
    select * into c from private.relief_check(p_post);
    if c.guard_id is null then
      raise exception 'no hay relevo pendiente en este puesto' using errcode = '22023';
    end if;
    insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                        missing_guard_id, missing_shift_id, started_at)
    values (v_company, v_site, p_post, c.shift_id, c.guard_id, 'stayed', c.next_guard_id, c.next_shift_id, c.ends_at)
    returning * into v_open;
  end if;

  if p_mode = 'stay' then
    update public.shift_coverages set decided_by = v_uid, decided_at = now(), note = coalesce(v_note, note)
     where id = v_open.id;
  elsif v_open.kind <> 'supervisor' then
    update public.shift_coverages set ended_at = greatest(now(), started_at), decided_by = v_uid, decided_at = now()
     where id = v_open.id;
    insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                        missing_guard_id, missing_shift_id, started_at, decided_by, decided_at, note)
    values (v_company, v_site, p_post, v_open.shift_id, v_uid, 'supervisor', v_open.missing_guard_id,
            v_open.missing_shift_id, now(), v_uid, now(), v_note);
    -- "Voy a cubrir yo" es la misma cobertura de siempre: va en camino, marca "Llegué al sitio" y desde ahí cuenta.
    if not exists (select 1 from private.my_covers(v_uid) k where k.post_id = p_post) then
      if exists (select 1 from public.shifts x where x.id = v_open.missing_shift_id and x.starts_at <= now() and x.ends_at > now())
         and private.shift_state(v_open.missing_shift_id) ->> 'state' in ('programado', 'esperando', 'sin_llegada') then
        perform private.shift_cover_do(v_open.missing_shift_id, null, now(), coalesce(v_note, 'El relevo no llegó.'), false, null);
      else
        perform public.site_cover_open(p_site => v_site, p_covered_by => null, p_until => now() + interval '8 hours',
                                       p_note => coalesce(v_note, 'El relevo no llegó.'), p_post => p_post);
      end if;
    end if;
  end if;

  update public.alerts set reviewed_by = v_uid, reviewed_at = now(), review_outcome = 'justified',
         review_note = case p_mode when 'stay' then 'Sigue el mismo guarda hasta que llegue el relevo.'
                                   else 'El supervisor cubre el puesto.' end
   where source = 'relief' and reviewed_at is null and post_id = p_post
     and source_id in (md5(v_open.shift_id::text || '|15')::uuid, md5(v_open.shift_id::text || '|60')::uuid);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, v_uid, 'relief_decided', v_open.covering_id, p_post::text || ' · ' || p_mode);
  -- Queda en la bitácora del sitio.
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
  values (gen_random_uuid(), v_company, v_site, p_post, v_uid, 'relevo',
          'Relevo no llegó · ' || coalesce((select full_name from public.profiles where id = v_uid), 'Supervisor') ||
          case p_mode when 'stay' then ' decidió: sigue ' ||
                 coalesce((select full_name from public.profiles where id = v_open.covering_id), 'el mismo guarda') ||
                 ' hasta que llegue el relevo.'
               else ' va a cubrir el puesto.' end ||
          coalesce(' Nota: ' || v_note, ''),
          now());
  return jsonb_build_object('mode', p_mode);
end $function$;

-- ===================== Turno doble =====================
-- El guarda de este turno ya tiene el puesto desde antes y no lo ha confirmado. DUEÑO de "le toca Sigo en el puesto".
create or replace function private.shift_stay(p_shift uuid)
returns table (post_id uuid, since timestamptz, gone_since timestamptz)
language sql stable security definer rows 2 set search_path to '' as $$
  -- materialized: solo los puestos de este turno. Si no, el planificador puede preguntar por todos los puestos de todas las empresas.
  with k as materialized (
    select sh.id, sh.guard_id, sh.starts_at, sp.id as post_id
      from public.shifts sh join public.site_posts sp on sp.site_id = sh.site_id and sp.active and (sh.post_id is null or sp.id = sh.post_id)
     where sh.id = p_shift and not sh.cancelled)
  select k.post_id, g.since, g.gone_since
    from k cross join lateral private.post_guards(k.post_id) g
   where g.reception_id is not null and g.guard_id = k.guard_id and g.since < k.starts_at
     and private.shift_facts(k.id) ->> 'server_at' is null
   order by g.since desc limit 1
$$;

-- Turno doble: viene de otro turno suyo en el mismo puesto (hasta 2 h antes) y tiene llegada en los dos.
-- stayed = no soltó el puesto entre uno y otro: por eso su confirmación nunca es una llegada tarde.
create or replace function private.shift_double(p_shift uuid, p_arrived timestamptz)
returns table (prev_shift uuid, stayed boolean)
language sql stable security definer rows 2 set search_path to '' as $$
  select v.id, coalesce(h.kind = 'reception' and h.created_at < v.ends_at and (sh.post_id is null or h.post_id = sh.post_id)
                        and not exists (select 1 from public.post_holder_ends n where n.reception_id = h.id and n.ended_at <= p_arrived), false)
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
$$;
revoke all on function private.shift_double(uuid, timestamptz) from public, anon;
grant execute on function private.shift_double(uuid, timestamptz) to authenticated;

-- El hueco de un turno doble: el guarda terminó a p_end, tiene otro turno en el mismo puesto dentro de las 2 h siguientes y no hay
-- nadie más programado mientras tanto. Si sigue en el puesto no falta ningún relevo. Al empezar el segundo manda shift_stay.
create or replace function private.shift_double_gap(p_guard uuid, p_post uuid, p_end timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.site_posts sp join public.shifts n on n.site_id = sp.site_id and (n.post_id is null or n.post_id = sp.id)
     where sp.id = p_post and n.guard_id = p_guard and not n.cancelled
       and n.starts_at between p_end and p_end + interval '2 hours' and n.starts_at > now()
       and not exists (select 1 from public.shifts o
                        where o.site_id = sp.site_id and (o.post_id is null or o.post_id = sp.id) and o.guard_id <> p_guard and not o.cancelled
                          and o.starts_at < n.starts_at and o.ends_at > p_end))
$$;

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
  if exists (select 1 from public.post_holder_ends e where e.reception_id = l.id) then return; end if;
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

CREATE OR REPLACE FUNCTION private.shift_end_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  o record;
  v_name text;
  v_hm text;
  v_start timestamptz;
  v_yellow int := 0;
  v_red int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, coalesce(sp.shift_hours, 12) as shift_hours, st.company_id,
           private.shift_rule(st.company_id, 'strict_end') as strict_end
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active
  loop
    for o in select * from private.post_guards(p.id) pg
              where pg.ends_at is not null and pg.ends_at <= now() - interval '10 minutes' loop
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_hm := private.hora(p.company_id, o.ends_at);
      -- El aviso amarillo "No entregó el puesto" sí depende del interruptor de la empresa (strict_end).
      if p.strict_end and not private.shift_double_gap(o.guard_id, p.id, o.ends_at) then
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|noentrego')::uuid, 'yellow',
                'No entregó el puesto',
                p.name || ': ' || coalesce(v_name, 'El guarda')
                || case when o.scheduled
                     then ' debía terminar a las ' || v_hm
                     else ' recibió el puesto a las ' || private.hora(p.company_id, o.since) || ' y ya pasó las '
                          || p.shift_hours || ' horas del puesto (' || v_hm || ')' end
                || '. Sigue sin entregar el puesto y no llegó el relevo.')
        on conflict (source, source_id) do nothing;
        if found then v_yellow := v_yellow + 1; end if;
      end if;

    end loop;

    -- Roja "Puesto sin guarda": es un hecho del PUESTO, así que sale una sola, a nombre del último guarda que lo recibió.
    -- Condición: ya pasó su fin (10 min), no reporta (fuera del perímetro o sin latido 5 min) y no queda
    -- ningún guarda que cuente.
    if exists (select 1 from private.post_guards(p.id) o2 where o2.counts) then continue; end if;
    select * into o from private.post_guards(p.id) pg
     where pg.ends_at is not null and pg.ends_at <= now() - interval '10 minutes' and pg.gone_since is not null
     order by pg.since desc, pg.reception_id desc limit 1;
    if not found then continue; end if;
    v_start := greatest(o.ends_at, o.gone_since);
    if now() - v_start >= interval '5 minutes' then
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_hm := private.hora(p.company_id, o.ends_at);
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (p.company_id, p.site_id, p.id, o.guard_id, 'relief', md5(o.reception_id::text || '|left')::uuid, 'red',
              'Puesto sin guarda',
              p.name || ': ' || coalesce(v_name, 'el guarda')
              || case when o.scheduled then ' terminó su turno (' || v_hm || ')'
                      else ' pasó las ' || p.shift_hours || ' horas del puesto (' || v_hm || ')' end
              || ', no entregó y no reporta desde las ' || private.hora(p.company_id, o.gone_since)
              || '. Nadie tiene el puesto.')
      on conflict (source, source_id) do nothing;
      -- Si el aviso amarillo de ESTE guarda sigue abierto, alert_one_case no crea otra fila: sube ese caso a roja.
      if found then v_red := v_red + 1; end if;
    end if;
  end loop;
  return jsonb_build_object('amarillas', v_yellow, 'rojas', v_red);
end $function$;

CREATE OR REPLACE FUNCTION private.post_short_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  s private.post_short%rowtype;
  v_have int;
  v_gone text;
  v_cover text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, sp.guards_on_duty as need, st.company_id, (sp.active and st.active) as vivo
      from public.site_posts sp join public.sites st on st.id = sp.site_id
     where (sp.active and st.active and sp.guards_on_duty >= 2)
        -- También los que tienen la cuenta abierta: si el puesto baja a 1 guarda o se apaga, su aviso se cierra aquí.
        or exists (select 1 from private.post_short x where x.post_id = sp.id)
  loop
    select count(*) into v_have from private.post_guards(p.id) pg where pg.counts;
    if p.vivo and v_have >= 1 and v_have < p.need and private.post_needs_guard(p.id) then
      insert into private.post_short (post_id, since, have, need) values (p.id, now(), v_have, p.need)
      on conflict (post_id) do update set have = excluded.have, need = excluded.need;
      select * into s from private.post_short where post_id = p.id;
      if s.since <= now() - interval '10 minutes' then
        select string_agg(pr.full_name, ', ') into v_gone
          from private.post_guards(p.id) pg join public.profiles pr on pr.id = pg.guard_id
         where not pg.counts and pg.reception_id is not null;
        select string_agg(pr.full_name || ' lo cubría y ya no está desde las ' || private.hora(p.company_id, pg.gone_since), '; ') into v_cover
          from private.post_guards(p.id) pg join public.profiles pr on pr.id = pg.guard_id
         where not pg.counts and pg.reception_id is null;
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id,
                (select pg.guard_id from private.post_guards(p.id) pg where not pg.counts and pg.reception_id is not null order by pg.since desc limit 1),
                'relief', md5(p.id::text || '|falta|' || s.since::text)::uuid, 'orange',
                'Falta un guarda en el puesto',
                p.name || ': hay ' || v_have || ' de ' || p.need || ' guardas desde las ' || private.hora(p.company_id, s.since) || '.'
                || coalesce(' No entregó y no reporta: ' || v_gone || '.', '') || coalesce(' ' || v_cover || '.', '')
                || case when v_gone is null and v_cover is null then ' Nadie más ha recibido el puesto.' else '' end)
        on conflict (source, source_id) do nothing;
        if found then v_n := v_n + 1; end if;
      end if;
    elsif exists (select 1 from private.post_short x where x.post_id = p.id) then
      delete from private.post_short where post_id = p.id;
      update public.alerts a
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = case when not p.vivo then 'El puesto o el sitio ya no está activo.'
                                when v_have >= p.need then 'Resuelta sola: el puesto ya tiene los guardas que pide a la vez (' || p.need || ').'
                                when v_have = 0 then 'El puesto quedó sin ningún guarda: sigue en "Puesto sin guarda".'
                                else 'El puesto ya no debe estar cubierto a esta hora.' end
       where a.source = 'relief' and a.post_id = p.id and a.title = 'Falta un guarda en el puesto' and a.reviewed_at is null;
    end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.shift_facts(p_shift uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', sh.starts_at, 'ends_at', sh.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', att.t, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'phone_at', arr.phone_at, 'server_at', arr.created_at,
    'clock_flag', clk.id is not null, 'clock_reviewed', rv.id is not null, 'clock_decision', rv.decision,
    'clock_note', clk.reason,
    'double_of', dbl.prev_shift, 'stayed', coalesce(dbl.stayed, false),
    'late_min', case when coalesce(dbl.stayed, false) then 0 when att.t is not null
                     then greatest(0, floor(extract(epoch from (att.t - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at,
    'covered_by', cov.covered_by, 'covered_by_name', cov.covered_by_name, 'covered_from', cov.cover_from,
    'cover_kind', cov.cover_kind, 'cover_note', cov.reason, 'cover_marked_by', cov.actor_name,
    'cover_event', cov.id, 'cover_at', cov.happened_at, 'cover_arrived_at', cva.happened_at,
    'cover_arrival_note', cva.reason, 'cover_no_gps', coalesce(cva.via = 'manual', false), 'cover_needs_arrival', coalesce(cov.needs_arrival, false))
  from public.shifts sh
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at))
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
  left join lateral private.shift_double(sh.id, att.t) dbl on att.t is not null
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = sh.id
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = sh.id
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.event in ('covered', 'cover_ended') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = 'covered') cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$function$;

CREATE OR REPLACE FUNCTION private.shift_state_name(p_facts jsonb, p_cancelled boolean, p_starts timestamp with time zone, p_ends timestamp with time zone, p_grace integer, p_now timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when coalesce(p_cancelled, false) then 'cancelado'
    when p_facts ->> 'cover_event' is not null then
      case when (p_facts ->> 'cover_needs_arrival')::boolean and p_facts ->> 'cover_arrived_at' is null
           then 'cubierto_camino' else 'cubierto' end
    when p_facts ->> 'server_at' is not null then
      case when (p_facts ->> 'clock_flag')::boolean and not (p_facts ->> 'clock_reviewed')::boolean then 'reloj_revisar'
           when not coalesce((p_facts ->> 'stayed')::boolean, false)
                and (p_facts ->> 'arrived_at')::timestamptz > p_starts + make_interval(mins => p_grace) then
             case when p_facts ->> 'seen_at' is not null or p_facts ->> 'via' = 'manual' then 'tarde_visto' else 'tarde' end
           when p_facts ->> 'delivered_at' is not null or p_now > p_ends then 'terminado'
           else 'en_puesto' end
    when p_facts ->> 'closed_at' is not null then
      case p_facts ->> 'closed_outcome' when 'fault' then 'falta' else 'falta_justificada' end
    when p_now < p_starts then 'programado'
    when p_now <= p_starts + make_interval(mins => p_grace) then 'esperando'
    when p_now <= p_ends then 'sin_llegada'
    else 'ausente' end
$function$;

create or replace view public.shift_log with (security_invoker = true) as
 SELECT s.id AS shift_id,
    s.company_id,
    s.site_id,
    s.guard_id,
    s.starts_at,
    s.ends_at,
    s.grace_minutes,
    s.cancelled,
    s.notes,
    (q.st ->> 'arrived_at'::text)::timestamp with time zone AS arrived_at,
        CASE
            WHEN (q.st ->> 'arrived_at'::text) IS NULL THEN NULL::integer
            WHEN COALESCE((q.st ->> 'stayed'::text)::boolean, false) THEN 0
            ELSE GREATEST(0::numeric, ceil(EXTRACT(epoch FROM ((q.st ->> 'arrived_at'::text)::timestamp with time zone) - s.starts_at) / 60::numeric))::integer
        END AS late_minutes,
    COALESCE(c.checks, 0::bigint) AS checks,
    GREATEST(COALESCE(c.flags, 0::bigint), COALESCE(c.alerts, 0::bigint)) AS flags,
        CASE private.shift_state_name(q.st, s.cancelled, s.starts_at, s.ends_at, s.grace_minutes, now())
            WHEN 'cancelado'::text THEN 'cancelado'::text
            WHEN 'programado'::text THEN 'programado'::text
            WHEN 'esperando'::text THEN 'por_iniciar'::text
            WHEN 'sin_llegada'::text THEN 'sin_llegada'::text
            WHEN 'ausente'::text THEN 'ausente'::text
            WHEN 'falta'::text THEN 'falta'::text
            WHEN 'falta_justificada'::text THEN 'falta_justificada'::text
            WHEN 'cubierto'::text THEN 'cubierto'::text
            WHEN 'cubierto_camino'::text THEN 'cubierto_camino'::text
            WHEN 'reloj_revisar'::text THEN 'reloj_revisar'::text
            WHEN 'tarde'::text THEN 'tarde'::text
            WHEN 'tarde_visto'::text THEN 'tarde'::text
            ELSE 'a_tiempo'::text
        END AS status,
    q.st ->> 'covered_by_name'::text AS covered_by_name,
    (q.st ->> 'covered_from'::text)::timestamp with time zone AS covered_from,
    q.st ->> 'cover_note'::text AS cover_note,
    (q.st ->> 'cover_arrived_at'::text)::timestamp with time zone AS cover_arrived_at,
    (q.st ->> 'double_of'::text) IS NOT NULL AS double_shift,
    COALESCE((q.st ->> 'cover_no_gps'::text)::boolean, false) AS cover_no_gps
   FROM shifts s
     LEFT JOIN private.shift_snapshots n ON n.shift_id = s.id
     CROSS JOIN LATERAL ( SELECT COALESCE(n.facts, private.shift_facts(s.id)) AS st
         OFFSET 0) q
     LEFT JOIN LATERAL private.shift_log_counts(s.guard_id, s.site_id, s.starts_at, s.ends_at) c(checks, flags, alerts) ON true;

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
       and x.starts_at > now() - interval '24 hours'
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
     order by x.company_id, x.id
  loop
    -- Cada turno va en su propio bloque: si lo matan por bloqueo se reintenta y no se pierde el aviso ni los demás.
    for v_try in 1..3 loop
      begin
        v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
        -- Turno doble: el guarda de este turno ya tiene el puesto desde el turno anterior.
        select s.* into v_stay from private.shift_stay(sh.id) s;
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (sh.company_id, sh.site_id, coalesce(v_stay.post_id, private.shift_post(sh.id)), sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
                'El guarda no ha iniciado su turno',
                sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                private.hora(sh.company_id, sh.starts_at) ||
                case when v_stay.post_id is not null
                     then '. Tenía el puesto desde su turno anterior y no ha tocado "Sigo en el puesto".'
                     else ' y no ha iniciado turno.' end)
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
        -- Está en su puesto y su teléfono reporta: falta su confirmación (la naranja), no un guarda. Sin roja.
        if v_stay.post_id is not null and (v_stay.gone_since is null or v_stay.gone_since > now() - interval '5 minutes') then exit; end if;
        select p.full_name, g.guard_id, g.since, private.is_relief_for(g.guard_id, private.shift_post(sh.id), sh.starts_at) as relief into v_here
          from private.post_guards(private.shift_post(sh.id)) g join public.profiles p on p.id = g.guard_id
         where g.counts order by 4 desc, g.since desc limit 1;
        if v_late >= 30 and not coalesce(v_here.relief, false) then
          insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
          values (sh.company_id, sh.site_id, coalesce(v_stay.post_id, private.shift_post(sh.id)), sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
                  case when v_here.since is null or v_here.guard_id = sh.guard_id then 'El puesto sigue sin guarda (30 min)'
                       else 'El relevo no llegó (30 min): ' || coalesce(v_here.full_name, 'el guarda anterior') || ' sigue en el puesto' end,
                  sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                  private.hora(sh.company_id, sh.starts_at) ||
                  -- Turno doble sin confirmar y sin señal: no hay otro a quien esperar, hay que saber si él sigue ahí.
                  case when v_stay.post_id is not null
                       then '. Venía de su turno anterior, no ha tocado "Sigo en el puesto" y su teléfono no reporta desde las '
                            || private.hora(sh.company_id, v_stay.gone_since) || '. Llámelo o mande a alguien.'
                       else '. Confirme si viene o mande a alguien.' end)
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

-- Una sola regla para "llegó un guarda, la cobertura termina": la decide cover_release. Los disparadores solo avisan del hecho.
create or replace function private.cover_release_from_verification()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.kind = 'shift_start' and new.method in ('face', 'password_fallback') then
    perform private.cover_release(new.guard_id, new.site_id, new.id);
  end if;
  return null;
exception when others then
  perform private.server_error('cover_release_from_verification', sqlerrm);
  return null;
end $$;
create or replace function private.cover_release_from_handover()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.kind = 'reception' and new.actor_id is not null then
    perform private.cover_release(new.actor_id, new.site_id, new.id);
  end if;
  return null;
exception when others then
  perform private.server_error('cover_release_from_handover', sqlerrm);
  return null;
end $$;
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
  -- El puesto que tiene: el que acaba de recibir (p_ref es la recepción) o el que ya tenía (p_ref es el inicio de turno).
  v_post uuid := coalesce((select h.post_id from public.post_handovers h where h.id = p_ref),
                          (select sp.id from public.site_posts sp cross join lateral private.post_guards(sp.id) g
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
      join public.sites st on st.id = e.site_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.event = 'covered' and e.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and (private.shift_post(e.shift_id) is null or private.shift_post(e.shift_id) = v_post)
       and private.cover_open(e.id)
       -- Ya está en el sitio: lo releva quien llega al puesto después que él, a la hora que sea.
       -- Va en camino: lo releva quien sirve de relevo para ese turno, mientras no haya terminado.
       and (not coalesce(sh.cancelled, false) or ar.happened_at is not null)
       and (ar.happened_at is not null and (v_post is null or private.post_held_since(p_guard, v_post) >= ar.happened_at)
            or (ar.happened_at is not null or sh.ends_at > now())
               and case when v_post is null then private.arrival_from(coalesce(e.cover_from, e.happened_at)) <= now()
                        else private.is_relief_for(p_guard, v_post, coalesce(e.cover_from, e.happened_at), e.happened_at) end
            -- Turno doble: el dueño del turno ya tenía el puesto y lo confirma DESPUÉS del aviso. Si ya lo había confirmado
            -- antes, repetirlo no libera a nadie: cubren a alguien que ya estaba.
            or sh.guard_id = p_guard and sh.starts_at <= now() and not exists (select 1 from public.shift_events a
                 where a.event = 'arrival' and a.shift_id = e.shift_id and a.happened_at <= e.happened_at))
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
             resolved_note = v_gname || v_did || v_hm
       where a.shift_id = r.shift_id and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
              'Caso resuelto · ' || v_gname || v_did || v_hm);
    end loop;

    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_guard, 'shift_cover_ended', r.covered_by,
            r.site_name || ' · la cobertura de ' || coalesce(r.covered_by_name, '?') || ' terminó: ' || v_gname || v_did || v_hm);

    perform private.cover_notify(v_ev, r.company_id, 'ended',
      '✅ ' || v_gname || ' ya está en ' || r.site_name,
      v_gname || v_did || v_hm || '. ' || coalesce(r.covered_by_name, 'Quien cubría') || ' queda libre.',
      p_site, r.shift_id, p_guard, r.covered_by);
  end loop;
  return v_n;
end $function$;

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
    'server_time', now(), 'duty', private.guard_duty_now(v_uid), 'duty_lost', private.guard_duty_lost(v_uid), 'covering', private.guard_covering(v_uid),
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

-- ===================== Avisos de configuración =====================
-- Algo por configurar, no una emergencia en el sitio: naranja, un solo aviso y solo al administrador. No sube ni se repite.
create or replace function private.alert_once(a public.alerts)
returns boolean language sql immutable set search_path to '' as $$
  select a.source = 'other' and a.title in ('Sin monitoreo', 'Sitio sin números de emergencia')
$$;

CREATE OR REPLACE FUNCTION private.alert_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.title not in ('Puesto sin guarda', 'Falta un guarda en el puesto'))
     -- Nace con la causa ya terminada (private.hand_cut_after_close): no está pasando nada en el sitio. Avisa quien la sube.
     or private.alert_cause_over(new) then
    return new;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = new.site_id;
    for u in select * from private.alert_recipients(new.company_id, case when not private.alert_once(new) then new.site_id end) loop
      if u is distinct from new.guard_id then
        perform private.push_enqueue(
          u, new.company_id, 'alert',
          case new.severity when 'red' then '🔴 ' else '🟠 ' end || new.title,
          coalesce(v_site || ' · ', '') || coalesce(left(case when v_site is not null and new.detail like v_site || ': %'
                                                       then substr(new.detail, length(v_site) + 3) else new.detail end, 300), ''),
          'alert:' || new.id::text || ':' || u::text,
          jsonb_build_object('site_id', new.site_id, 'alert_id', new.id, 'ring', 0, 'sev', new.severity,
                             'notice_key', 'alert:' || new.id::text),
          interval '6 hours');
      end if;
    end loop;
    perform private.ring_mark(new.id);
    if not private.alert_once(new) then perform private.alert_escalate_unreachable(new.id); end if;
  exception when others then
    perform private.server_error('alert_notify', sqlerrm);
  end;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION private.case_escalate_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select a.id,
           case when a.severity = 'red' then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                else c.alert_escalation_minutes end as mins,
           exists (select 1 from public.supervisor_sites ss
                    join public.profiles p on p.id = ss.supervisor_id and p.active
                   where ss.site_id = a.site_id) as has_sup
      from public.alerts a
      join public.companies c on c.id = a.company_id
     where a.case_state = 'open' and a.resolved_at is null and a.first_response_at is null
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.title not like 'Supervisor sin actividad%' and not private.alert_once(a)
       and not private.alert_cause_over(a) -- la causa terminó: la escalera está congelada
       and a.created_at > now() - interval '12 hours'
       and greatest(a.created_at, coalesce((select max(m.created_at) from public.alert_messages m
                                             where m.alert_id = a.id and m.author_role = 'guard'), a.created_at))
           <= now() - make_interval(mins => case when a.severity = 'red'
                                                 then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                                                 else c.alert_escalation_minutes end)
     order by a.created_at
     limit 100
     for update of a skip locked
  loop
    if private.alert_auto_escalate(r.id,
         case when r.has_sup
              then 'Supervisor sin responder: nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.'
              else 'Sin supervisor asignado a este sitio y nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.' end,
         '⏱ Supervisor sin responder (' || r.mins || ' min): ',
         case when r.has_sup then 'El supervisor no la atendió. Atiéndela tú.' else 'Sitio sin supervisor. Atiéndela tú.' end) then
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.monitor_gap_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c record;
  g public.monitor_gaps%rowtype;
  u uuid;
  n int := 0;
begin
  for c in select id, name from public.companies where active and monitoring_required and private.module_on(id, 'monitoreo') loop
    begin
      select * into g from public.monitor_gaps where company_id = c.id and ended_at is null;
      if exists (select 1 from private.monitor_on_duty(c.id)) then
        if found then
          update public.monitor_gaps set ended_at = now() where id = g.id;
          insert into public.monitor_events (company_id, kind, detail)
          values (c.id, 'gap_closed', round(extract(epoch from now() - g.started_at) / 60)::text || ' min');
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = 'Ya hay monitoreo de turno (estuvo ' || round(extract(epoch from now() - g.started_at) / 60) || ' min sin nadie).'
           where company_id = c.id and source = 'other' and source_id = g.id and reviewed_at is null and case_state <> 'closed';
        end if;
      else
        if not found then
          insert into public.monitor_gaps (company_id) values (c.id);
          insert into public.monitor_events (company_id, kind) values (c.id, 'gap_open');
          n := n + 1;
        else
          if g.warned_at is null and g.started_at < now() - interval '2 minutes' then
            update public.monitor_gaps set warned_at = now() where id = g.id;
            for u in select id from public.profiles
                      where company_id = c.id and role = 'monitoreo' and active loop
              perform private.push_enqueue(u, c.id, 'monitor_gap', '¿Sigue ahí, monitoreo?',
                'No hay nadie de turno en monitoreo. Inicie turno o confirme su presencia.',
                'gap_warn:' || g.id::text || ':' || u::text, jsonb_build_object('gap_id', g.id), interval '30 minutes');
            end loop;
          end if;
          if g.alerted_at is null and g.started_at < now() - interval '5 minutes' then
            update public.monitor_gaps set alerted_at = now() where id = g.id;
            -- Naranja y sin sitio: un solo aviso a los administradores (private.alert_once)
            insert into public.alerts (company_id, source, source_id, severity, title, detail)
            values (c.id, 'other', g.id, 'orange', 'Sin monitoreo',
                    'Nadie está de turno en monitoreo desde hace más de 5 minutos. Los pánicos van a supervisores y administración.');
          end if;
        end if;
      end if;
    exception when others then
      raise warning 'monitor_gap_tick %: %', c.id, sqlerrm;
    end;
  end loop;
  return n;
end $function$;

-- Qué sitios tienen hoy la falta de números ya avisada: el aviso es uno por falta, la cierre quien la cierre. Solo al completar los
-- números se olvida, y si vuelven a faltar es otra falta.
create table if not exists private.site_emergency_gap (
  site_id uuid primary key references public.sites(id) on delete cascade,
  since timestamptz not null default now()
);
revoke all on private.site_emergency_gap from public, anon, authenticated;
insert into private.site_emergency_gap (site_id, since)
select a.site_id, max(a.created_at) from public.alerts a
 where a.source = 'other' and a.title = 'Sitio sin números de emergencia' and a.site_id is not null
   and (select count(distinct n.kind) from public.site_emergency_numbers n where n.site_id = a.site_id and n.active and n.kind in ('police', 'fire')) < 2
 group by a.site_id
on conflict do nothing;

CREATE OR REPLACE FUNCTION private.emergency_gap_tick()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s record;
  v_missing text;
  v_detail text;
begin
  for s in
    select st.id, st.company_id, st.name,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'police') as has_police,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'fire') as has_fire
      from public.sites st
      join public.companies c on c.id = st.company_id
     where st.active and st.status = 'approved' and c.active
  loop
    v_missing := concat_ws(' y ', case when not s.has_police then 'Policía' end, case when not s.has_fire then 'Bomberos' end);
    begin
      if v_missing <> '' then
        v_detail := s.name || ': falta ' || v_missing || '. Si hay una emergencia el guarda no tendrá a quién llamar.';
        update public.alerts set detail = v_detail
         where site_id = s.id and source = 'other' and title = 'Sitio sin números de emergencia'
           and reviewed_at is null and detail is distinct from v_detail;
        -- Una por falta: si alguien cerró el aviso sin cargar los números, no nace otro.
        insert into private.site_emergency_gap (site_id) values (s.id) on conflict do nothing;
        if found then
          insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
          values (s.company_id, s.id, 'other', gen_random_uuid(), 'orange', 'Sitio sin números de emergencia', v_detail);
        end if;
      else
        delete from private.site_emergency_gap where site_id = s.id;
        update public.alerts
           set reviewed_at = now(), review_outcome = 'justified', review_note = 'Se cargaron los números de emergencia.'
         where site_id = s.id and source = 'other' and reviewed_at is null
           and title = 'Sitio sin números de emergencia';
      end if;
    exception when others then
      perform private.server_error('emergency_gap_tick', sqlerrm);
    end;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION private.emergency_numbers_changed()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site uuid := coalesce(new.site_id, old.site_id);
begin
  begin
    if exists (select 1 from public.site_emergency_numbers n where n.site_id = v_site and n.active and n.kind = 'police')
       and exists (select 1 from public.site_emergency_numbers n where n.site_id = v_site and n.active and n.kind = 'fire') then
      delete from private.site_emergency_gap where site_id = v_site;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Se cargaron los números de emergencia.'
       where source = 'other' and site_id = v_site and reviewed_at is null
         and title = 'Sitio sin números de emergencia';
    end if;
  exception when others then
    perform private.server_error('emergency_numbers_changed', sqlerrm);
  end;
  return null;
end $function$;

update public.alert_rules set level = 'orange' where kind in ('sin_monitoreo', 'sitio_sin_emergencia');
-- Las que ya están abiertas en rojo dejan de sonar: bajan a naranja.
update public.alerts set severity = 'orange', attend_orig_sev = case when attend_orig_sev is not null then 'orange' end
 where source = 'other' and title in ('Sin monitoreo', 'Sitio sin números de emergencia') and severity = 'red'
   and reviewed_at is null and resolved_at is null and case_state <> 'closed';

-- La versión de tres datos (apps anteriores) queda cubierta por los valores por defecto de la nueva.
revoke all on function private.cover_alerts(uuid, uuid, uuid), private.cover_allowed(uuid, uuid, uuid), private.cover_on_way(uuid),
  private.cover_arrive_do(uuid, uuid, uuid, real, boolean, boolean), private.site_without_gps(uuid),
  private.cover_auto_arrive(uuid, timestamptz, double precision, double precision, real, boolean, boolean) from public, anon, authenticated;
revoke all on function public.shift_cover_arrive(uuid, double precision, double precision, real, boolean, text) from public, anon;
grant execute on function public.shift_cover_arrive(uuid, double precision, double precision, real, boolean, text) to authenticated;
revoke all on function private.fix_inside(real, integer, real, boolean), private.cover_open(uuid), private.my_covers(uuid),
  private.post_cover(uuid), private.cover_leave(uuid, uuid, text), private.cover_left_check(uuid),
  private.post_case_filled(public.alerts, boolean, text, text, text), private.cover_fills_post(uuid),
  private.cover_presence_set(uuid, uuid, timestamptz, boolean, real, boolean),
  private.cover_beat_store(uuid, timestamptz, double precision, double precision, real, boolean, boolean),
  private.shift_stay(uuid), private.shift_double_gap(uuid, uuid, timestamptz), private.alert_once(public.alerts) from public, anon, authenticated;
