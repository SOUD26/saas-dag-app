-- Un puesto vacío que necesita guarda siempre tiene alerta (contrato de turnos v2.1, R19 y H5; decidido por Isaac el 23 dic).
--
-- Falla (22 dic, diagnóstico puesto-vacio-sin-alerta-2026-12-22): el guarda se fue sin entregar, una persona cerró la roja con el
-- puesto todavía solo, el sistema lo liberó y nadie volvió a avisar en 9 horas.
-- Causa: "Puesto sin guarda" no salía de "¿está vacío?" sino de un hecho suelto (una recepción, una entrega o una salida), y una sola
-- vez por cada uno. Estaba escrita tres veces (shift_end_tick, relief_tick, cover_left_check): cerrarla la tapaba para siempre.
-- Corrección: private.post_empty dice si un puesto está vacío, desde cuándo y por qué; private.post_empty_check, la única que abre o
-- repite la roja. Cerrarla con el puesto vacío vale un plazo (30 min de fábrica, lo cambia el administrador por sitio).
-- Un caso dice que el puesto está solo si lo dice AHORA (private.case_post_empty mira su título, no su historial): si el guarda vuelve
-- y se va otra vez, el mismo caso vuelve a rojo. Quien cubre cuenta desde que llega, también el guarda que mandaron (private.post_cover).
-- No reaparece: puesto_vacio_siempre_tiene_alerta.sql recorre cada forma de quedar vacío; puesto_vacio_combinaciones.sql las mezcla
-- (salir, volver, apagar el teléfono, vencer el turno, cubrir, cerrar a mano) y exige siempre lo mismo; una_regla_un_dueno.sql (R11) falla si otra función vuelve a abrir la roja por su cuenta.

-- Lo que estas funciones reescritas ya no traen, a propósito (chequeo "barrera" del CI):
-- barrera: quita líneas de private.post_cover: ya no se limita a supervisor y administrador (cover_kind); el guarda enviado a cubrir también cuenta desde que llega (R17, aprobado por Isaac el 23 dic).
-- barrera: quita líneas de private.cover_fills_post: mismo motivo, quien llena el puesto puede ser también el guarda enviado.
-- barrera: quita líneas de private.shift_end_tick: ya no abre "Puesto sin guarda" por su cuenta (llave |left); la abre solo private.post_empty_check, a la que llama.
-- barrera: quita líneas de private.relief_tick: ya no abre "Puesto sin guarda" tras una entrega (llave |empty); la abre solo private.post_empty_check, a la que llama.
-- barrera: quita líneas de private.cover_left_check: ya no busca a quien cubría y se fue para abrir la roja; solo termina la cobertura de quien no volvió en 30 min. La roja es de private.post_empty_check.
-- barrera: quita líneas de private.alert_one_case: la condición de qué aviso se queda con el caso no se quitó, pasó a la variable v_takes y pregunta a private.case_post_empty en vez de comparar un título fijo.
-- barrera: quita líneas de private.post_release_tick: liberar el puesto ya no cierra ni resuelve la roja del puesto solo (antes filtraba por la llave |noentrego); solo le deja la nota (aprobado por Isaac el 23 dic, regla 3).
-- barrera: quita líneas de private.presence_check: "la cerró una persona" no se quitó, ahora lo contesta private.closed_by_person, una sola función para todas.

-- ═══ 1. Tiempos: los límites viven en una sola función; el administrador los cambia por sitio ═══
drop function private.presence_limits(text);
create function private.presence_limits(p_kind text)
returns table(title text, def_orange integer, def_red integer, min_orange integer, max_orange integer, min_red integer, max_red integer,
              min_gap integer, single boolean)
language sql immutable set search_path to '' as $$
  -- min_gap: lo mínimo entre la naranja y la roja. single: es un solo plazo (naranja = roja) y no se puede apagar.
  select v.t, v.d_o, v.d_r, v.mn_o, v.mx_o, v.mn_r, v.mx_r, v.gap, v.uno from (values
    -- "Sin ubicación" lo dice el propio teléfono en un latido: no depende de que falte uno.
    ('gps',     'Guarda sin ubicación',      30,  600,   30, 3600,  600, 7200, 300, false),
    -- Naranja a los 6 min, roja a los 10; 30 min como máximo (Isaac, 23 dic; alertas v2 §2). Entre una y otra cabe un latido.
    ('outside', 'Guarda fuera del puesto',  360,  600, 2 * private.beat_seconds(), 1800 - private.beat_seconds(),
                                                       3 * private.beat_seconds(), 1800, private.beat_seconds(), false),
    ('silent',  'Sin señales del guarda',   360, 1800, 2 * private.beat_seconds(), 3600, 2 * private.beat_seconds() + 300, 7200, 300, false),
    -- Cuánto vale cerrar una alerta que sigue pasando ("Puesto sin guarda" y las tres de arriba).
    ('reopen',  'Si cierran la alerta y sigue el problema', 1800, 1800, 2 * private.beat_seconds(), 3600, 2 * private.beat_seconds(), 3600, 0, true)
  ) v(k, t, d_o, d_r, mn_o, mx_o, mn_r, mx_r, gap, uno) where v.k = p_kind
$$;
revoke all on function private.presence_limits(text) from public, anon, authenticated;

-- La tabla ya no repite los límites (exigía 5 min fijos entre naranja y roja, y no dejaba guardar 6 y 10): los pone la función.
alter table public.site_presence_timing drop constraint site_presence_timing_check;
alter table public.site_presence_timing drop constraint site_presence_timing_kind_check;
alter table public.site_presence_timing add constraint site_presence_timing_check check (red_s >= orange_s);
alter table public.site_presence_timing add constraint site_presence_timing_kind_check check (kind in ('gps', 'outside', 'silent', 'reopen'));
-- Un sitio que ya tuviera "fuera del puesto" por encima del máximo nuevo baja a ese máximo, y queda en el historial.
with v as (
  select t.site_id, t.company_id, t.orange_s as o, t.red_s as r, t.enabled, t.note, least(t.orange_s, l.max_orange) as no, least(t.red_s, l.max_red) as nr
    from public.site_presence_timing t cross join lateral private.presence_limits('outside') l
   where t.kind = 'outside' and (t.orange_s > l.max_orange or t.red_s > l.max_red)
), u as (
  update public.site_presence_timing t set orange_s = v.no, red_s = v.nr, updated_at = now()
    from v where t.site_id = v.site_id and t.kind = 'outside'
)
insert into public.site_presence_timing_log (site_id, company_id, kind, old_orange_s, old_red_s, new_orange_s, new_red_s, old_enabled, new_enabled, note)
select v.site_id, v.company_id, 'outside', v.o, v.r, v.no, v.nr, v.enabled, v.enabled, coalesce(v.note, 'Ajustado al máximo de 30 min.') from v;

create function private.closed_alert_minutes(p_site uuid) returns integer
language sql stable security definer set search_path to '' as $$
  select ceil(r.red_s / 60.0)::int from private.presence_rule('reopen', p_site) r
$$;
revoke all on function private.closed_alert_minutes(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.set_site_alert_timing(p_site uuid, p_kind text, p_orange_s integer, p_red_s integer, p_enabled boolean DEFAULT true, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_co uuid := private.timing_site_company(p_site);
  l record;
  t public.site_presence_timing%rowtype;
  o_old int; r_old int; e_old boolean;
  o_new int; r_new int; e_new boolean := coalesce(p_enabled, true);
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  select * into l from private.presence_limits(p_kind);
  if not found then
    raise exception 'tipo de alerta desconocido' using errcode = '22023';
  end if;
  select * into t from public.site_presence_timing where site_id = p_site and kind = p_kind;
  o_old := coalesce(t.orange_s, l.def_orange); r_old := coalesce(t.red_s, l.def_red); e_old := coalesce(t.enabled, true);

  if not e_new then
    if l.single then
      raise exception 'este plazo no se puede apagar: una alerta cerrada con el problema todavía pasando siempre vuelve' using errcode = '22023';
    end if;
    if v_note is null or length(v_note) < 5 then
      raise exception 'escriba el motivo para apagar esta alerta (por ejemplo: túnel sin señal)' using errcode = '22023';
    end if;
    o_new := o_old; r_new := r_old;
    insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s, enabled, note, updated_by, updated_at)
    values (p_site, p_kind, v_co, o_new, r_new, false, v_note, (select auth.uid()), now())
    on conflict (site_id, kind) do update
      set enabled = false, note = excluded.note, updated_by = excluded.updated_by, updated_at = now();
  elsif p_orange_s is null and p_red_s is null then
    delete from public.site_presence_timing where site_id = p_site and kind = p_kind;
    o_new := l.def_orange; r_new := l.def_red;
  else
    if p_orange_s is null or p_red_s is null then
      raise exception 'indique los dos tiempos' using errcode = '22023';
    end if;
    if l.single and (p_orange_s <> p_red_s or p_red_s not between l.min_red and l.max_red) then
      raise exception 'el plazo debe estar entre % y % minutos', round(l.min_red / 60.0), round(l.max_red / 60.0) using errcode = '22023';
    end if;
    if p_orange_s < l.min_orange or p_orange_s > l.max_orange then
      raise exception 'el aviso naranja debe estar entre % y % minutos',
        round(l.min_orange / 60.0, 1), round(l.max_orange / 60.0, 1) using errcode = '22023';
    end if;
    if p_red_s < l.min_red or p_red_s > l.max_red then
      raise exception 'el aviso rojo debe estar entre % y % minutos',
        round(l.min_red / 60.0, 1), round(l.max_red / 60.0, 1) using errcode = '22023';
    end if;
    if p_red_s < p_orange_s + l.min_gap then
      raise exception 'el rojo debe llegar al menos % minutos después del naranja', round(l.min_gap / 60.0) using errcode = '22023';
    end if;
    insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s, enabled, note, updated_by, updated_at)
    values (p_site, p_kind, v_co, p_orange_s, p_red_s, true, null, (select auth.uid()), now())
    on conflict (site_id, kind) do update
      set orange_s = excluded.orange_s, red_s = excluded.red_s, enabled = true, note = null,
          updated_by = excluded.updated_by, updated_at = now();
    o_new := p_orange_s; r_new := p_red_s;
  end if;

  insert into public.site_presence_timing_log (site_id, company_id, kind, old_orange_s, old_red_s, new_orange_s, new_red_s,
                                               old_enabled, new_enabled, note, actor)
  values (p_site, v_co, p_kind, o_old, r_old, o_new, r_new, e_old, e_new, v_note, (select auth.uid()));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_co, (select auth.uid()), 'site_alert_timing',
          p_kind || ' sitio ' || p_site::text || ': ' || case when e_old then '' else 'APAGADA ' end || o_old::text || '/' || r_old::text
          || ' -> ' || case when e_new then '' else 'APAGADA (' || v_note || ') ' end || o_new::text || '/' || r_new::text || ' s');
end $function$
;

drop function public.site_alert_timings(uuid);
CREATE OR REPLACE FUNCTION public.site_alert_timings(p_site uuid, p_all boolean DEFAULT false)
 RETURNS TABLE(kind text, title text, orange_s integer, red_s integer, def_orange integer, def_red integer, min_orange integer, max_orange integer, min_red integer, max_red integer, custom boolean, updated_at timestamp with time zone, updated_by_name text, enabled boolean, note text, min_gap integer, single boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform private.timing_site_company(p_site);
  return query
    select k.kind, l.title, coalesce(t.orange_s, l.def_orange), coalesce(t.red_s, l.def_red),
           l.def_orange, l.def_red, l.min_orange, l.max_orange, l.min_red, l.max_red,
           t.site_id is not null, t.updated_at, p.full_name, coalesce(t.enabled, true), t.note, l.min_gap, l.single
      from (values ('gps', 1), ('outside', 2), ('silent', 3), ('reopen', 4)) k(kind, ord)
      cross join lateral private.presence_limits(k.kind) l
      left join public.site_presence_timing t on t.site_id = p_site and t.kind = k.kind
      left join public.profiles p on p.id = t.updated_by
     -- Una app anterior no sabe dibujar un plazo único: solo lo recibe quien lo pide (p_all).
     where p_all or not l.single
     order by k.ord;
end $function$
;
revoke all on function public.site_alert_timings(uuid, boolean) from public, anon;
grant execute on function public.site_alert_timings(uuid, boolean) to authenticated, service_role;

-- ¿La cerró una persona (y no el sistema)? Vale para las alertas de presencia y para la del puesto.
create function private.closed_by_person(a public.alerts) returns boolean
language sql immutable set search_path to '' as $$
  select a.case_state = 'closed' and a.closed_by is not null and a.closed_role is distinct from 'system'
$$;
revoke all on function private.closed_by_person(public.alerts) from public, anon, authenticated;

-- ═══ 2. Quién cuenta como presente ═══
-- Un caso dice que el puesto está solo si lo dice AHORA (su título), no si alguna vez lo dijo: quien estaba puede volver e irse otra vez.
CREATE OR REPLACE FUNCTION private.case_post_empty(a alerts)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a.title = 'Puesto sin guarda' or a.title like 'El puesto sigue sin guarda%'
$function$

;
drop function private.case_vacancy(public.alerts);

-- Quien cubre y ya llegó cuenta igual, sea supervisor, administrador o el guarda que mandaron (R17).
drop function private.post_cover(uuid);
CREATE OR REPLACE FUNCTION private.post_cover(p_post uuid)
 RETURNS TABLE(event_id uuid, shift_id uuid, user_id uuid, since timestamp with time zone, ends_at timestamp with time zone, left_at timestamp with time zone, gone_at timestamp with time zone, inside_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 2
 SET search_path TO ''
AS $function$
  -- materialized: primero las coberturas de este sitio, después las funciones (se llama en cada vuelta del reloj, por cada puesto).
  with k as materialized (
    select e.id as event_id, sh.id as shift_id, sh.site_id, e.covered_by as user_id, a.happened_at as since, sh.ends_at, e.cover_kind = 'guard' as sent, e.happened_at as sent_at
      from public.site_posts sp
      join public.shifts sh on sh.site_id = sp.site_id and sh.ends_at > now() - interval '12 hours'
      join public.shift_events e on e.shift_id = sh.id and e.event = 'covered'
      join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where sp.id = p_post)
  select k.event_id, k.shift_id, k.user_id, k.since, k.ends_at, g.left_at, g.gone_at,
         coalesce(f.outside_since, f.last_fix_at)  -- la última vez que se supo que estaba adentro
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
   where private.shift_post(k.shift_id) = p_post and private.cover_open(k.event_id)
     -- El guarda enviado cuenta por su llegada hasta que recibe el puesto (desde ahí lo tiene él) o recibe otro.
     and not (k.sent and exists (select 1 from public.post_handovers h where h.actor_id = k.user_id
                                    and (h.post_id = p_post and h.created_at >= k.sent_at or h.kind = 'reception' and h.created_at >= k.since)))
$function$

;
revoke all on function private.post_cover(uuid) from public, anon, authenticated;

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
  select e.covered_by_name as who, e.covered_by as by_id, private.shift_post(e.shift_id) as post into c
    from public.shift_events e where e.id = p_event;
  if c.post is null then return; end if;
  for a in
    select x.* from public.alerts x
     where x.post_id = c.post and x.source in ('relief', 'late_start') and private.relief_case_open(x)
       and x.cover_state is distinct from 'cubierto' and private.case_needs_guard(x)
     order by x.created_at, x.id for update of x
  loop
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      'Lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.',
      'Resuelta: lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.', c.who, c.by_id);
  end loop;
end $function$

;

-- También deja de contar quien se fue a mitad de turno o recibió otro puesto.
drop function private.post_guards(uuid);
CREATE OR REPLACE FUNCTION private.post_guards(p_post uuid)
 RETURNS TABLE(reception_id uuid, guard_id uuid, since timestamp with time zone, ends_at timestamp with time zone, scheduled boolean, stale boolean, gone_since timestamp with time zone, counts boolean, outside boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 3
 SET search_path TO ''
AS $function$
  with o as (
    select oc.reception_id, oc.guard_id, oc.since, sp.site_id, coalesce(sp.shift_hours, 12) as shift_hours,
           -- Recibió otro puesto después: ya no tiene este (una persona, un puesto).
           exists (select 1 from public.post_handovers z where z.actor_id = oc.guard_id and z.kind = 'reception' and z.created_at > oc.since and z.post_id <> p_post) as moved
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
           e.has_presence, e.away_since as away, e.outside, e.walked_out, e.moved
      from e
  ), f as (
    select f0.*, case when f0.has_presence then f0.away when f0.stale then f0.since end as gone_since
      from f0
  )
  select f.reception_id, f.guard_id, f.since, f.ends_at, f.scheduled, f.stale, f.gone_since,
         not ((f.stale or (f.ends_at is not null and f.ends_at <= now()))
              and f.gone_since is not null and f.gone_since <= now() - interval '5 minutes')
         and not f.walked_out and not f.moved,
         f.outside
    from f
  union all
  -- Quien cubre y ya llegó (supervisor o administrador) cuenta como un guarda más del puesto (private.post_cover).
  select null, c.user_id, c.since, null, false, false, c.left_at,
         c.left_at is null or c.left_at > now() - interval '5 minutes', false
    from private.post_cover(p_post) c
   order by 3 desc, 1 desc nulls last
$function$
;
revoke all on function private.post_guards(uuid) from public, anon, authenticated;

-- "está fuera del sitio desde las…" si su teléfono lo reportaba afuera; "no reporta desde las…" solo si calló.
create function private.gone_text(p_company uuid, p_outside boolean, p_since timestamptz) returns text
language sql stable security definer set search_path to '' as $$
  select case when p_outside then 'está fuera del sitio' else 'no reporta' end || ' desde las ' || private.hora(p_company, p_since)
$$;
revoke all on function private.gone_text(uuid, boolean, timestamptz) from public, anon, authenticated;

create index post_holder_ends_post_idx on public.post_holder_ends (post_id, ended_at desc);
create index shift_events_site_cover_idx on public.shift_events (site_id, happened_at desc) where event in ('cover_arrived', 'cover_ended');
create index alerts_post_open_idx on public.alerts (post_id) where case_state <> 'closed' and reviewed_at is null and resolved_at is null;

-- ═══ 3. DUEÑA de "¿este puesto está vacío, desde cuándo y por qué?" ═══
-- Sin fila: no está vacío, no pide guarda ahora, o nunca ha entrado nadie. alert_at: desde cuándo le toca la roja.
-- Manda lo último que pasó en el puesto. Quién cuenta como presente lo dice private.post_guards.
create function private.post_empty(p_post uuid)
returns table(reason text, guard_id uuid, since timestamptz, alert_at timestamptz, key uuid, detail text)
language plpgsql stable security definer rows 1 set search_path to '' as $$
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
       from public.post_holder_ends n where n.post_id = p_post and n.reason <> 'displaced' order by n.ended_at desc limit 1)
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
    detail := p.name || ': ' || coalesce((select rtrim(n.note, '.') from public.post_holder_ends n where n.reception_id = x.ref),
                                         coalesce(v_who, 'el guarda') || ' ya no tiene el puesto') || '. Nadie tiene el puesto.';
  else
    alert_at := x.at;
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': nadie lo ha recibido desde las ' || private.hora(p.company_id, x.at) || '.';
  end if;
  return next;
end $$;
revoke all on function private.post_empty(uuid) from public, anon, authenticated;

-- El caso abierto que ya dice que el puesto está solo. 'cubierto' no cuenta: esa vez ya terminó y solo falta decidir la falta.
create function private.post_empty_case(p_post uuid) returns public.alerts
language sql stable security definer set search_path to '' as $$
  select a from public.alerts a
   where a.post_id = p_post and a.case_state <> 'closed' and a.reviewed_at is null and a.resolved_at is null
     and a.source in ('relief', 'late_start') and a.cover_state is distinct from 'cubierto' and private.case_post_empty(a)
   order by a.created_at, a.id limit 1
$$;
revoke all on function private.post_empty_case(uuid) from public, anon, authenticated;

-- "Guarda fuera del puesto" pasa al caso del puesto, para que sea uno solo. Si ya la tenía el administrador, queda para que decida la
-- falta, sin sonar.
create function private.outside_to_case(p_guard uuid, p_site uuid, p_case uuid, p_note text) returns void
language plpgsql security definer set search_path to '' as $$
declare a public.alerts%rowtype;
begin
  for a in select x.* from public.alerts x
            where x.source = 'presence' and x.guard_id = p_guard and x.site_id = p_site and private.alert_kind(x) = 'fuera_del_puesto' and private.relief_case_open(x)
              and not (x.review_pending and x.severity = 'yellow')
            for update of x
  loop
    if a.case_state = 'escalated' then
      perform private.fault_to_decide(a.id, p_note || ' Falta decidir si fue falta.', null);
    else
      update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = left(p_note, 300) where id = a.id;
    end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(a.title || ' · ' || coalesce(a.detail, ''), 600)
      from public.alerts c where c.id = p_case;
  end loop;
end $$;
revoke all on function private.outside_to_case(uuid, uuid, uuid, text) from public, anon, authenticated;

-- ¿Alguien estuvo en el puesto después de esa hora? Si nadie, es el mismo puesto vacío que una persona ya cerró.
-- Los latidos sueltos no cuentan como volver (3 dentro del sitio, igual que "Sin señales").
create function private.post_manned_since(p_post uuid, p_guard uuid, p_at timestamptz) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.post_handovers h where h.post_id = p_post and h.kind = 'reception' and h.created_at > p_at)
      or exists (select 1 from public.site_posts sp join public.shift_events e on e.site_id = sp.site_id and e.event = 'cover_arrived' and e.happened_at > p_at
                  where sp.id = p_post and private.shift_post(e.shift_id) = p_post)
      or exists (select 1 from public.site_posts sp join public.guard_presence g on g.site_id = sp.site_id
                  where sp.id = p_post and g.guard_id = p_guard and g.outside_since > p_at)
      -- Quien cubre también puede haber vuelto y salido otra vez.
      or exists (select 1 from private.post_cover(p_post) c where c.inside_at > p_at)
      or (select count(*) >= 3 from public.guard_beats b join public.site_posts sp on sp.id = p_post and sp.site_id = b.site_id
           where b.guard_id = p_guard and b.received_at > p_at and b.inside_site)
$$;
revoke all on function private.post_manned_since(uuid, uuid, timestamptz) from public, anon, authenticated;

-- La "Guarda fuera del puesto" de esta misma salida que una persona cerró sin que fuera falta (o nada).
create function private.outside_justified(p_guard uuid, p_post uuid, p_since timestamptz) returns public.alerts
language sql stable security definer set search_path to '' as $$
  select a from public.alerts a join public.site_posts sp on sp.id = p_post and sp.site_id = a.site_id
   where a.source = 'presence' and a.guard_id = p_guard and private.alert_kind(a) = 'fuera_del_puesto' and a.created_at >= p_since
     and a.case_outcome = 'justified' and private.closed_by_person(a)
   order by a.closed_at desc limit 1
$$;
revoke all on function private.outside_justified(uuid, uuid, timestamptz) from public, anon, authenticated;

-- ¿Todavía va alguien en camino a cubrir el puesto de esta alerta? Quién va lo dice solo private.post_on_way (R17): la persona
-- anotada en la alerta es un dato para mostrar.
create function private.cover_coming(a public.alerts) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from private.post_on_way(a.site_id, a.post_id))
$$;
revoke all on function private.cover_coming(public.alerts) from public, anon, authenticated;

-- Quien tenía o cubría el puesto volvió sin que nadie lo recibiera: la roja deja de sonar.
create function private.post_guard_back(p_post uuid, a public.alerts) returns void
language plpgsql security definer set search_path to '' as $$
declare
  g record;
  v_name text;
  v_post text;
  v_end timestamptz;  -- la hora a la que debía llegar el relevo
begin
  -- Alguien va en camino: no suena, y él sigue decidiendo.
  if a.cover_state = 'en_camino' and private.cover_coming(a) then return; end if;
  -- Volvió quien cubría.
  perform private.cover_fills_post(k.event_id) from private.post_cover(p_post) k where k.left_at is null;
  if found then return; end if;
  -- Dentro del sitio y reportando después de la alerta. Si había callado, con regularidad: un latido suelto no es volver.
  select x.guard_id, x.ends_at into g
    from private.post_guards(p_post) x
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
    update public.alerts x
       set (title, severity) = (select t.title, t.sev from (values
              (1, a.source = 'late_start' and v_end <= now() - interval '30 minutes', left('El relevo no llegó (30 min): ' || v_name || ' sigue en el puesto', 200), 'red'),
              (2, a.source = 'relief' and v_end <= now() - interval '60 minutes'
                  and exists (select 1 from public.shift_coverages k where k.post_id = p_post and k.ended_at is null and k.decided_by is null),
                  'El relevo no llegó (1 hora sin decisión)', 'red'),
              (3, true, 'El relevo no llegó', 'orange')) t(ord, applies, title, sev) where t.applies order by t.ord limit 1),
           detail = v_post || ': el relevo debía llegar a las ' || private.hora(a.company_id, v_end) || '. ' || v_name || ' volvió y sigue en el puesto.'
     where x.id = a.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_name || ' volvió al sitio. El relevo sigue sin llegar.');
  else
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      v_name || ' volvió al sitio: el puesto ya tiene guarda.', 'Resuelta: ' || v_name || ' volvió al sitio.', v_name, g.guard_id);
  end if;
end $$;
revoke all on function private.post_guard_back(uuid, public.alerts) from public, anon, authenticated;

-- ═══ 4. ÚNICA que abre o repite "Puesto sin guarda" por reloj ═══ (duty_end la abre al instante cuando cierra la administración)
-- Devuelve si abrió una (o puso en rojo el caso que ya había).
-- ¿Este caso abierto quedó sin nadie que lo lleve? Único lugar donde se decide (R19). El amarillo tiene dos dueños y ninguno es
-- private.post_empty_check: quien va a cubrir (private.cover_alert_sync, R17) y quien la atiende ("Entendido", "Lo llamo ahora",
-- "Voy en camino", "Llegué": alert_respond / alert_arrive, con private.attend_tick que la devuelve a rojo al vencer su plazo).
-- Sin dueño queda solo un caso: alguien iba a cubrir (cover_event), dejó de ir cuando el puesto ya no pedía guarda (R17 no lo
-- devuelve a rojo a esa hora y borra "en camino") y nadie lo lleva (private.attend_alive: ni atendida, o atendida y con el plazo
-- ya vencido, que es F11 de la 6.ª vuelta). OJO: si cambia cómo calla "Entendido" (PR "Evitar que
-- una alerta se calle gratis"), la condición de atención se cambia en private.attend_alive y en ningún otro lado.
--
-- ¿Alguien lleva esta alerta AHORA por haberla atendido? Único lugar que clasifica los estados de atención (alerts.attend_state):
--   vivos  (alguien la lleva): 'tomada' ("Entendido", "Lo llamo ahora"), 'en_camino' ("Voy en camino"), 'a_distancia', 'en_sitio' ("Llegué")
--   muertos (nadie la lleva):  null (nadie la atendió) y 'tarde' (quien la llevaba dejó vencer su plazo; private.attend_tick ya la
--                              devolvió a rojo una vez y no lo vuelve a hacer).
-- Un estado que no esté en la lista cuenta como muerto: ante la duda, la alerta suena. puesto_vacio_siempre_tiene_alerta.sql (V1)
-- falla si la tabla admite un estado que aquí no está clasificado.
create function private.attend_alive(a public.alerts) returns boolean
language sql immutable set search_path to '' as $$
  select case a.attend_state
           when 'tomada' then true when 'en_camino' then true when 'a_distancia' then true when 'en_sitio' then true
           when 'tarde' then false
           else false
         end
$$;
revoke all on function private.attend_alive(public.alerts) from public, anon, authenticated;

create function private.case_left_alone(a public.alerts) returns boolean
language sql immutable set search_path to '' as $$
  select a.severity <> 'red' and a.cover_state is null and a.cover_event is not null and not private.attend_alive(a)
$$;
revoke all on function private.case_left_alone(public.alerts) from public, anon, authenticated;

create function private.post_empty_check(p_post uuid) returns boolean
language plpgsql security definer set search_path to '' as $$
declare
  e record;
  c public.alerts%rowtype;
  v_prev public.alerts%rowtype;
  v_just public.alerts%rowtype;
  v_when timestamptz;
  v_rel uuid;
  v_key uuid;
  v_new boolean;
  v_quiet boolean := false;
  v_coming boolean;
  p record;
begin
  select * into e from private.post_empty(p_post);
  c := private.post_empty_case(p_post);
  if e.reason is null then
    if c.id is not null then perform private.post_guard_back(p_post, c); end if;
    return false;
  end if;
  if c.id is not null then
    perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
       from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
    -- Ya está en rojo: suena. O dice "en camino": si quien iba ya no va, o no llegó a su hora, vuelve a rojo, suena y sube por su
    -- dueña (private.cover_alert_sync, R17), en el reloj de las llegadas. Aquí no se toca.
    -- Amarillo porque alguien lo atiende: tiene su plazo y su reloj (private.attend_tick). Tampoco se toca.
    if not private.case_left_alone(c) then return false; end if;
    -- Abierto y sin dueño: quien iba dejó de ir cuando el puesto ya no pedía guarda, y ahora el puesto pide guarda otra vez y
    -- sigue vacío. Un caso abierto que nadie lleva no tapa la roja (R19): se decide abajo, como si no sonara.
    v_quiet := true;
  end if;
  if e.reason = 'gone' then v_just := private.outside_justified(e.guard_id, p_post, e.since); end if;
  if e.alert_at > now()
     -- El supervisor justificó esta misma salida ("hace una ronda por la calle"): vale el plazo del sitio, igual que si cerrara la roja.
     or e.reason = 'gone' and v_just.closed_at + make_interval(mins => private.closed_alert_minutes(v_just.site_id)) > now() then
    return false;
  end if;

  -- El candado de submit_handover y duty_end. Si alguien está recibiendo ahora mismo, se mira en la próxima vuelta.
  select sp.id, sp.site_id, st.company_id into p from public.site_posts sp join public.sites st on st.id = sp.site_id
   where sp.id = p_post for update of sp skip locked;
  if not found then return false; end if;
  select * into e from private.post_empty(p_post);
  if e.reason is null then return false; end if;

  -- ¿Alguien va en camino a este puesto, y a tiempo (R17)? Quién va lo dice solo private.post_on_way, no lo que diga una alerta.
  -- Si no llega a su hora, deja de contar aquí.
  v_coming := exists (select 1 from private.post_on_way(p.site_id, p_post) o where not o.late);

  -- Va a tiempo y otro aviso abierto de este puesto ya lo dice ("en camino"): no suena otra. Si no llega, ese aviso vuelve a rojo
  -- por su dueña (private.cover_alert_sync) y aquí deja de contar.
  if v_coming and exists (select 1 from public.alerts a where a.post_id = p_post and a.source in ('relief', 'late_start')
                             and a.case_state <> 'closed' and a.reviewed_at is null and a.resolved_at is null and a.cover_state = 'en_camino') then
    return false;
  end if;

  if v_quiet then
    select a.* into c from public.alerts a where a.id = c.id for update;
    if v_coming or not private.relief_case_open(c) or not private.case_left_alone(c) then return false; end if;
    update public.alerts set severity = 'red', detail = e.detail where id = c.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline',
            left('Vuelve a rojo: el puesto sigue sin guarda y ya nadie va en camino. Antes decía: ' || coalesce(c.detail, c.title), 600));
    perform private.alert_ring(c.id, '🔴 Puesto sin guarda', e.detail);
    -- Este caso ya tuvo una primera respuesta ("va en camino"): la escalera de "nadie respondió" no lo vuelve a mirar. Sube de una
    -- vez al administrador y a monitoreo, igual que cuando quien iba deja de ir en horario (R17).
    -- PUNTO ÚNICO DE SUBIDA de este caso (F7). Hoy sube de una vez al administrador y a monitoreo, igual que los demás compromisos
    -- caídos publicados (PR 213: "No puedo llegar", no llegó a su hora). La regla nueva de Isaac (24 dic: primero supervisores y
    -- monitoreo; al administrador si no lo resuelven, o de una vez la segunda vez) tiene dueña en el PR 226
    -- (private.alert_hold_failed): ese PR cambia ESTA llamada junto con las del 213. No escribir aquí otra versión de esa regla.
    perform private.alert_auto_escalate(c.id, 'El puesto sigue sin guarda y ya nadie va en camino. Pasó al administrador y a monitoreo.',
                                        '🔴 Nadie va en camino: ', 'El puesto sigue sin guarda. Mande a alguien.');
    return true;
  end if;

  select a.* into v_prev from public.alerts a
   where a.site_id = p.site_id and a.post_id = p_post and a.source in ('relief', 'late_start') and a.created_at > now() - interval '30 days'
     and private.case_post_empty(a)
   order by a.created_at desc, a.id desc limit 1;
  v_when := coalesce(v_prev.closed_at, v_prev.reviewed_at, v_prev.resolved_at);
  -- Una persona la cerró con el puesto vacío y nadie ha estado desde entonces: su cierre vale el plazo del sitio, no para siempre.
  if v_prev.id is not null and private.closed_by_person(v_prev) and v_prev.cover_state is distinct from 'cubierto'
     and not private.post_manned_since(p_post, e.guard_id, v_when) then
    if now() < v_when + make_interval(mins => private.closed_alert_minutes(p.site_id)) then return false; end if;
    -- Este mismo puesto vacío ya tuvo su roja, una persona la cerró y alguien va en camino a tiempo: no suena otra (R19). Distinto es
    -- el puesto que queda vacío sin haber tenido alerta (el guarda se fue antes de que llegara quien iba a cubrirlo): ese hecho es
    -- nuevo y suena, porque quien va cuenta al llegar, no al decir que va (R17).
    if v_coming then return false; end if;
    if v_when > now() - interval '12 hours' then v_rel := v_prev.id; end if;
  end if;
  v_rel := coalesce(v_rel, v_just.id);
  -- La misma ausencia ya tuvo su alerta y esa terminó, o el guarda volvió y se fue otra vez con el caso abierto: la siguiente lleva otra
  -- llave, una por cada vez. Con el caso abierto, alert_one_case la suma a él, lo pone en rojo y suena.
  v_key := e.key;
  loop
    c := private.relief_case(v_key);
    exit when c.id is null;
    v_key := md5(v_key::text || '|' || c.id::text || '|' || coalesce(extract(epoch from coalesce(c.closed_at, c.reviewed_at, c.resolved_at))::bigint::text, ''))::uuid;
  end loop;

  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, related_alert_id)
  values (p.company_id, p.site_id, p_post, case when e.reason <> 'cover' then e.guard_id end, 'relief', v_key, 'red', 'Puesto sin guarda',
          coalesce(private.closed_alert_note(v_rel), '') || e.detail, v_rel)
  on conflict (source, source_id) do nothing;
  v_new := found;
  c := private.relief_case(v_key);  -- la nueva, o el caso abierto del puesto al que se sumó (alert_one_case)
  if c.id is null then return false; end if;
  if not v_new and v_rel is not null then
    update public.alerts set related_alert_id = v_rel where id = c.id and id <> v_rel and related_alert_id is null;
  end if;
  perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
     from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
  return true;
end $$;
revoke all on function private.post_empty_check(uuid) from public, anon, authenticated;

-- ═══ 5. Los relojes que tenían su propia copia ahora preguntan a la dueña ═══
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

    -- La roja "Puesto sin guarda" es un hecho del PUESTO: cuándo abrirla o repetirla lo dice su única dueña.
    if private.post_empty_check(p.id) then v_red := v_red + 1; end if;
  end loop;
  return jsonb_build_object('amarillas', v_yellow, 'rojas', v_red);
end $function$
;

CREATE OR REPLACE FUNCTION private.relief_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  c record;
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
    perform private.cover_left_check(p.id);
    if private.post_empty_check(p.id) then v_alerts := v_alerts + 1; end if;
    -- El puesto está solo: nadie debe decir que el anterior "sigue en el puesto".
    if exists (select 1 from private.post_empty(p.id)) then continue; end if;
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
    end if;
  end loop;
  return jsonb_build_object('relief_alerts', v_alerts, 'coverages_opened', v_cov);
end $function$
;

-- Quien cubría y no volvió en 30 min: su cobertura termina. (La roja del puesto ya no sale de aquí: private.post_empty_check.)
drop function private.cover_left_check(uuid);
create function private.cover_left_check(p_post uuid) returns integer
language plpgsql security definer set search_path to '' as $$
begin
  return coalesce((select sum(private.cover_leave(c.user_id, p_post, 'No volvió al sitio.'))::int
                     from (select distinct x.user_id from private.post_cover(p_post) x where x.gone_at <= now() - interval '30 minutes') c), 0);
end $$;
revoke all on function private.cover_left_check(uuid) from public, anon, authenticated;

-- Un caso que pasa a "Puesto sin guarda" dice por qué, no lo de antes.
CREATE OR REPLACE FUNCTION private.alert_one_case()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.alerts%rowtype;
  v_takes boolean;
begin
  if new.site_id is null or new.source not in ('late_start', 'relief')
     or new.title = 'Falta un guarda en el puesto' then
    return new;
  end if;
  if exists (select 1 from public.alert_merged x where x.source = new.source and x.source_id = new.source_id) then
    return null;                       -- ya agregada a su caso en una vuelta anterior
  end if;
  if exists (select 1 from public.alerts x where x.source = new.source and x.source_id = new.source_id) then
    return new;                        -- la misma alerta de siempre (el insert la ignora)
  end if;
  select * into m from public.alerts a
   where a.site_id = new.site_id and a.source in ('late_start', 'relief')
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '12 hours'
     and (a.post_id = new.post_id
          or ((a.post_id is null or new.post_id is null) and a.source = new.source and a.guard_id = new.guard_id))
     and a.cover_state is distinct from 'cubierto'
     and a.title <> 'Falta un guarda en el puesto'
     and ((new.title <> 'No entregó el puesto' and a.title <> 'No entregó el puesto')
          or a.guard_id is not distinct from new.guard_id)
   -- Lo que dice que el puesto está solo va al caso que ya lo dice: una sola roja por puesto. Lo demás, al caso de ese guarda.
   order by (private.case_post_empty(new) and private.case_post_empty(a)) desc, (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1;
  if not found then
    return new;
  end if;
  -- "Puesto sin guarda" manda sobre cualquier otra cosa que diga el caso: el título siempre dice lo que pasa ahora.
  v_takes := new.severity = 'red' and (m.severity <> 'red' or new.title = 'Puesto sin guarda' and not private.case_post_empty(m));
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            -- Si el caso toma el aviso nuevo, en su historial queda lo que decía antes; si no, queda el aviso nuevo.
            left(case when v_takes then 'Antes decía: ' || m.title || coalesce(' · ' || m.detail, '')
                      else new.title || coalesce(' · ' || new.detail, '') end, 600));
    if v_takes then
      update public.alerts set severity = 'red', title = new.title, detail = coalesce(new.detail, detail) where id = m.id;
      perform private.alert_ring(m.id, left('🔴 ' || new.title, 120), coalesce(new.detail, ''));
      perform private.alert_escalate_unreachable(m.id);
    end if;
  exception when others then
    perform private.server_error('alert_one_case', sqlerrm);
    return new;
  end;
  return null;
end $function$
;

-- Liberar el puesto no apaga nada: la nota va a la roja que siga abierta, y el texto dice si estaba fuera o si calló.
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
      insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at, note)
      values (p.company_id, p.site_id, p.id, o.reception_id, o.guard_id, 'abandoned', now(), v_note)
      on conflict (reception_id) do nothing;
      if not found then continue; end if;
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
end $function$
;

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
        select string_agg(pr.full_name || ' no lo entregó y ' || private.gone_text(p.company_id, pg.outside, pg.gone_since), '; ') into v_gone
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
                || coalesce(' ' || v_gone || '.', '') || coalesce(' ' || v_cover || '.', '')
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
end $function$
;

-- ═══ 6. Alertas de presencia: el mismo plazo por sitio, y no compiten con la roja del puesto ═══
CREATE OR REPLACE FUNCTION private.presence_check(p_guard uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g record;
  k text;
  v_duty jsonb;
  v_since timestamptz;
  v_start timestamptz;
  v_rule record;
  v_sil record;
  v_sec numeric;
  v_sev text;
  v_id uuid;
  v_sname text;
  v_detail text;
  v_hm text;
  v_n int := 0;
  u uuid;
  v_on boolean;
  v_live boolean;
  v_prev record;
  v_sid uuid;
  v_skip boolean;
  v_open uuid;
  v_off boolean;
  v_rel uuid;
  v_al record;
  v_from timestamptz;
  v_back boolean;
  v_same boolean;
  v_ended boolean;
begin
  for g in
    select gp.*, pr.full_name
      from public.guard_presence gp
      join public.profiles pr on pr.id = gp.guard_id and pr.active
     where gp.guard_id = p_guard and gp.last_beat_at > now() - interval '12 hours'
  loop
    -- ¿Sigue de turno en ese sitio? (recibió el puesto y no lo entregó; una recepción vieja no cuenta)
    v_duty := private.guard_duty_now(g.guard_id);
    v_on := v_duty is not null and not coalesce((v_duty ->> 'stale')::boolean, false)
            and (v_duty ->> 'site_id')::uuid = g.site_id;
    v_since := case when v_on then (v_duty ->> 'since')::timestamptz end;
    -- Lo que se sabía antes de recibir el puesto no cuenta: se mide desde que entró de turno. GPS y perímetro
    -- solo valen mientras llegan latidos; cuando dejan de llegar lo dice "sin señales".
    select * into v_sil from private.presence_rule('silent', g.site_id);
    v_live := v_on and g.last_beat_at >= v_since
              and g.last_beat_at >= now() - make_interval(secs => least(600, v_sil.orange_s));

    select s.name into v_sname from public.sites s where s.id = g.site_id;

    -- Despertar: al 80 % del tiempo de "sin señales" del sitio (con 6 min, a los ~4,8; con 10 min, a los 8) el servidor manda
    -- un aviso de datos (alta prioridad, sin ruido) que obliga al teléfono a mandar un latido ya. Uno por silencio
    -- (la clave lleva la hora del último latido). Si responde, nunca hay alerta; si no, la alerta salta a su tiempo.
    -- Con menos de 4 minutos no hay despertar: no daría tiempo a que el teléfono responda antes de la alerta.
    if v_on and v_sil.enabled and v_sil.orange_s >= 240
       and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_sil.orange_s * 0.8) then
      begin
        perform private.push_enqueue(g.guard_id, g.company_id, 'wake', 'Despertar', '',
          'wake:' || g.guard_id::text || ':' || extract(epoch from greatest(g.last_beat_at, v_since))::bigint::text,
          jsonb_build_object('site_id', g.site_id), interval '5 minutes');
      exception when others then
        raise warning 'presence_check wake: %', sqlerrm;
      end;
    end if;
    foreach k in array array['gps', 'outside', 'silent'] loop
      select * into v_rule from private.presence_rule(k, g.site_id);
      v_start := case k
        when 'gps' then case when v_live and g.no_gps_since is not null then greatest(g.no_gps_since, v_since) end
        when 'outside' then case when v_live and g.outside_since is not null then greatest(g.outside_since, v_since) end
        else case when v_on and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_rule.orange_s)
                  then greatest(g.last_beat_at, v_since) end end;

      v_off := not v_rule.enabled;
      if v_off then v_start := null; end if; -- apagada para este sitio: se cierra la abierta y no se abre otra
      if v_start is null then
        if v_off or not v_on or (k <> 'silent' and not v_live) then
          -- Apagada para el sitio, el guarda ya no está de turno, o dejaron de llegar latidos (GPS y perímetro solo
          -- valen con latidos; lo que sigue lo dice "sin señales"). No es "la causa terminó": se cierra con su nota.
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = case when v_off then 'Esta alerta fue apagada para este sitio por el administrador.'
                                    when v_on then 'Dejaron de llegar reportes del teléfono: lo sigue la alerta de sin señales.'
                                    else 'La condición terminó o el guarda ya no está de turno.' end
           where source = 'presence' and guard_id = g.guard_id and title = v_rule.title
             and reviewed_at is null and resolved_at is null and case_state <> 'closed'
             -- Entregar el puesto no borra la pregunta sin contestar ni lo que quedó para que lo revise una persona.
             and (v_off or not private.alert_return_holds(id));
          continue;
        end if;
        -- La causa terminó con el guarda de turno (volvió la señal, reactivó la ubicación, regresó al perímetro).
        -- UNA dueña lo anota (private.alert_cause_end) y desde ahí la escalera queda congelada; qué sigue (preguntar
        -- al guarda, cerrar sola o pasar a caso) lo decide private.alert_return_settle.
        for v_al in
          select a.id, a.created_at from public.alerts a
           where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title
             and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
        loop
          v_from := case when k = 'silent'
            then greatest(coalesce((select max(b.received_at) from public.guard_beats b
                                     where b.guard_id = g.guard_id and b.received_at < v_al.created_at
                                       and b.received_at > v_al.created_at - interval '12 hours'), v_since), v_since)
            else v_al.created_at - make_interval(secs => v_rule.orange_s) end;
          perform private.alert_cause_end(v_al.id, v_from, case when k = 'silent' then g.last_beat_at else now() end);
          perform private.alert_return_settle(v_al.id);
        end loop;
        continue;
      end if;

      v_sec := extract(epoch from (now() - v_start));
      if v_sec < v_rule.orange_s then continue; end if;
      -- Su puesto ya cuenta como vacío: lo dice la roja "Puesto sin guarda" (R19), que es del puesto. Un solo caso, no dos.
      if k = 'outside' and (exists (select 1 from private.post_empty((v_duty ->> 'post_id')::uuid))
                            or (private.post_empty_case((v_duty ->> 'post_id')::uuid)).id is not null) then continue; end if;
      v_sev := case when v_sec >= v_rule.red_s then 'red' else 'orange' end;
      v_hm := private.hora(g.company_id, v_start);
      v_detail := coalesce(v_sname, 'Sitio') || ': ' || coalesce(g.full_name, 'El guarda') || case k
        when 'gps' then ' tiene el GPS apagado o quitó el permiso de ubicación desde las ' || v_hm || '.'
        when 'outside' then ' está fuera del perímetro del sitio desde las ' || v_hm || ' (a ' || coalesce(round(g.distance_m)::text, '?') || ' m).'
        else ' · sin reporte desde las ' || v_hm
             || coalesce(' · última batería ' || g.battery_pct::text || '%', '')
             || case when g.lat is not null and g.lng is not null
                     then ' · última ubicación guardada (ver ubicación en la alerta)'
                     else ' · sin ubicación conocida' end
             || '. No se sabe la causa: llame al guarda.' end;

      v_id := null;
      v_sid := md5('presence|' || k || '|' || g.guard_id::text || '|' || extract(epoch from v_start)::bigint::text)::uuid;
      v_skip := false;
      v_open := null;
      -- Lo último que pasó con esta condición en este turno. Una alerta CERRADA nunca tapa la condición para siempre:
      --  * la cerró una PERSONA (justificada o falta) mientras SEGUÍA pasando: vale private.closed_alert_minutes(sitio).
      --    Dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva, ligada, una vez por
      --    vencimiento. Los latidos sueltos no cuentan como volver; con una falta, reportar con regularidad sí.
      --  * la cerró una persona cuando la causa YA había terminado: fue sobre algo pasado. No tapa nada: lo que pase
      --    ahora es otra alerta y sale a su tiempo normal.
      --  * la cerró el sistema: no es una decisión de nadie; si la condición sigue o vuelve, sale otra.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.case_outcome, a.related_alert_id,
             coalesce(a.closed_at, a.reviewed_at, a.resolved_at) as closed_when,
             private.closed_by_person(a) as by_person into v_prev
        from public.alerts a
       where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title and a.created_at >= v_since
       order by a.created_at desc, (a.case_state <> 'closed') desc, coalesce(a.closed_at, a.reviewed_at) desc nulls first limit 1;
      if found then
        if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
          -- Sigue abierta: es esa (un episodio = una sola alerta, aunque lleguen latidos sueltos).
          v_sid := v_prev.source_id;
          v_open := v_prev.id;
          -- Un corte a mano que se supo después de cerrar también viene ligado, pero no nació por vencer un plazo.
          if not private.alert_cut_by_hand(v_open) then v_rel := v_prev.related_alert_id; end if;
        else
          -- Si al cerrarla la causa ya había terminado (el teléfono ya había vuelto), lo de ahora es otra cosa.
          v_ended := private.alert_cause_ended(v_prev.id);
          v_same := not v_ended
                    and (v_start <= v_prev.closed_when
                         or (k = 'silent' and (select count(*) from public.guard_beats b
                                                where b.guard_id = g.guard_id and b.received_at > v_prev.closed_when) < 3));
          if v_prev.by_person and not v_ended and (v_same or v_prev.case_outcome = 'justified') then
            if now() < v_prev.closed_when + make_interval(mins => private.closed_alert_minutes(g.site_id)) then
              v_skip := true;
            else
              v_rel := v_prev.id;
            end if;
          end if;
          -- Mismo inicio que la cerrada: sin esto la nueva chocaría con la vieja y no nacería.
          if v_same or v_rel is not null then
            v_sid := md5(v_sid::text || '|j|' || extract(epoch from v_prev.closed_when)::bigint::text)::uuid;
          end if;
        end if;
      end if;
      if v_rel is not null then v_detail := coalesce(private.closed_alert_note(v_rel), '') || v_detail; end if;
      if v_skip then
        continue;
      end if;
      if v_open is not null then
        -- La causa volvió con la alerta todavía abierta (las tres: sin señales, fuera del puesto y sin ubicación):
        -- se reactiva, la tenga quien la tenga (cuándo suena lo decide alert_cause_resume).
        v_back := private.alert_cause_resume(v_open);
        -- Misma alerta abierta: solo se actualiza el texto (no es una alerta nueva, no avisa). Fuera del puesto y sin
        -- ubicación, solo al volver a pasar: los metros cambian con cada latido.
        if v_back or k = 'silent' then
          update public.alerts a set detail = v_detail
           where a.id = v_open and a.detail is distinct from v_detail;
        end if;
      else
        insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, related_alert_id)
        values (g.company_id, g.site_id, g.guard_id, 'presence', v_sid, v_sev, v_rule.title, v_detail, v_rel)
        on conflict (source, source_id) do nothing
        returning id into v_id;
      end if;
      if v_id is not null then
        v_n := v_n + 1;
      elsif v_sev = 'red' then
        -- Misma alerta: sube de naranja a roja (una sola vez) y avisa de nuevo a quien la ve.
        update public.alerts a set severity = 'red', detail = v_detail
         where a.source = 'presence'
           and a.source_id = v_sid
           and a.severity = 'orange' and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
        returning a.id into v_id;
        if v_id is not null then
          begin
            for u in select * from private.alert_recipients(g.company_id, g.site_id) loop
              if u is distinct from g.guard_id then
                perform private.push_enqueue(u, g.company_id, 'alert', '🔴 ' || v_rule.title, left(v_detail, 300),
                  'presence_red:' || v_id::text || ':' || u::text,
                  jsonb_build_object('site_id', g.site_id, 'alert_id', v_id), interval '6 hours');
              end if;
            end loop;
          exception when others then
            raise warning 'presence_tick push: %', sqlerrm;
          end;
        end if;
      end if;
    end loop;
  end loop;
  return v_n;
end $function$
;

CREATE OR REPLACE FUNCTION private.presence_just_track()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_since timestamptz;
  v_duty jsonb;
  v_n int;
  v_gname text;
  v_sname text;
  u uuid;
  v_id uuid;
begin
  if new.source <> 'presence' then return new; end if;
  -- (1) se justifica por una persona
  if new.case_state = 'closed' and new.case_outcome = 'justified' and new.closed_by is not null
     and new.closed_role is distinct from 'system'
     and (tg_op = 'INSERT' or old.case_state is distinct from 'closed' or old.case_outcome is distinct from 'justified') then
    v_since := null;
    if new.guard_id is not null then
      begin
        v_duty := private.guard_duty_now(new.guard_id);
        v_since := (v_duty ->> 'since')::timestamptz;
      exception when others then v_since := null;
      end;
    end if;
    v_since := coalesce(v_since, new.created_at);
    insert into public.presence_justifications (alert_id, company_id, site_id, guard_id, kind, turn_since, justified_by,
           justified_name, justified_role, note, justified_at, expires_at)
    values (new.id, new.company_id, new.site_id, new.guard_id, new.title, v_since, new.closed_by, new.closed_name,
            new.closed_role, coalesce(new.case_note, new.review_note), coalesce(new.closed_at, now()),
            coalesce(new.closed_at, now()) + make_interval(mins => private.closed_alert_minutes(new.site_id)))
    on conflict (alert_id) do nothing;
    select count(*) into v_n from public.presence_justifications
     where guard_id is not distinct from new.guard_id and kind = new.title and turn_since = v_since;
    if v_n > 3 then
      select full_name into v_gname from public.profiles where id = new.guard_id;
      select name into v_sname from public.sites where id = new.site_id;
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, related_guard_id)
      values (new.company_id, null, 'other',
              md5('just3|' || coalesce(new.guard_id::text, '') || '|' || new.title || '|' || extract(epoch from v_since)::bigint::text)::uuid,
              'orange', 'Justificaciones repetidas',
              coalesce(v_sname || ': ', '') || '«' || new.title || '» de ' || coalesce(v_gname, 'un guarda') || ' se ha justificado '
              || v_n || ' veces en este turno. Revísalas en Justificaciones: confírmalas o corrígelas.',
              new.guard_id)
      on conflict (source, source_id) do nothing;
    end if;
  end if;
  -- (2) el administrador cambió el resultado: queda marcada como rectificada
  if tg_op = 'UPDATE' and old.case_outcome = 'justified' and new.case_outcome is distinct from 'justified' then
    update public.presence_justifications
       set rectified_at = coalesce(rectified_at, now()), rectified_by = coalesce(rectified_by, (select auth.uid()))
     where alert_id = new.id;
  end if;
  -- (3) la alerta nueva que salió al vencer se enlaza con la justificación anterior
  if tg_op = 'INSERT' and new.related_alert_id is not null then
    update public.presence_justifications set reappeared_alert_id = new.id
     where alert_id = new.related_alert_id and reappeared_alert_id is null;
  end if;
  return new;
end $function$
;

drop function private.closed_alert_minutes();

CREATE OR REPLACE FUNCTION private.closed_alert_note(p_alert uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when a.source <> 'presence' then coalesce(a.closed_name, 'Una persona') || ' la cerró a las ' || private.hora(a.company_id, a.closed_at) || ' y el puesto sigue sin guarda. '
              when a.case_outcome = 'fault' then 'Se cerró como falta a las ' || private.hora(a.company_id, a.closed_at) || ' y la condición sigue. '
              else 'La justificación de las ' || private.hora(a.company_id, a.closed_at) || ' venció y la condición sigue. ' end
    from public.alerts a where a.id = p_alert
$function$
;

-- ═══ 7. Cómo termina la roja ═══
CREATE OR REPLACE FUNCTION private.fault_to_decide(p_alert uuid, p_note text, p_by text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.alerts%rowtype;
begin
  update public.alerts x
     set suggested_fault = coalesce(x.suggested_fault, 'off_site'), review_pending = true,
         resolved_at = case when x.case_state = 'escalated' then null else now() end,
         resolved_name = case when x.case_state = 'escalated' then null else 'Sistema' end,
         resolved_note = case when x.case_state = 'escalated' then null else p_note end,
         -- 'cubierto' es del puesto. Una alerta del guarda (fuera del puesto) solo deja de sonar: nadie lo cubrió a él.
         cover_state = case when x.case_state = 'escalated' and x.source <> 'presence' then 'cubierto' else x.cover_state end,
         cover_name = case when x.case_state = 'escalated' then coalesce(p_by, x.cover_name) else x.cover_name end,
         severity = case when x.case_state = 'escalated' then 'yellow' else x.severity end
   where x.id = p_alert and private.relief_case_open(x)
     and not (x.review_pending and (x.cover_state is not distinct from 'cubierto' or x.source = 'presence' and x.severity = 'yellow'))
  returning * into a;
  if a.id is null then return; end if;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when a.case_state = 'escalated' then 'timeline' else 'resolved' end,
          case when a.case_state = 'escalated' then p_note else 'Caso resuelto · ' || p_note end);
end $function$
;

-- ¿El caso lleva la falta de un guarda que debía llegar y no llegó? (p_by: quien acaba de recibir o cubrir). Se mira su origen y todo lo que
-- se le juntó: "El guarda no ha iniciado su turno" termina dentro de "Puesto sin guarda". Que otro reciba, aunque sea a tiempo, no la borra (R15).
create function private.case_missing_guard(a public.alerts, p_by uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.shifts sh
     where sh.site_id = a.site_id and not sh.cancelled and sh.guard_id is distinct from p_by
       and sh.starts_at between a.created_at - interval '24 hours' and now()
       and exists (select 1 from (select a.source, a.source_id
                                  union all select g.source, g.source_id from public.alert_merged g where g.case_alert = a.id) k
                    where k.source = 'late_start' and k.source_id in (md5(sh.id::text || '|late')::uuid, md5(sh.id::text || '|30')::uuid))
       and (select f ->> 'server_at' is null and f ->> 'closed_at' is null from private.shift_facts(sh.id) f))
$$;
revoke all on function private.case_missing_guard(public.alerts, uuid) from public, anon, authenticated;

drop function private.post_case_filled(public.alerts, boolean, text, text, text);

CREATE OR REPLACE FUNCTION private.post_case_filled(a alerts, p_fault boolean, p_what text, p_note text, p_who text, p_by uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Ya la tenía el administrador, o falta alguien que no llegó: deja de sonar, pero lo decide él (R15, R19). Si no, se cierra sola.
  if a.source = 'late_start' or a.review_pending or p_fault or a.case_state = 'escalated' or private.case_missing_guard(a, p_by) then
    perform private.fault_to_decide(a.id, p_what || ' Falta decidir si fue falta.', p_who);
  else
    update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = p_note where id = a.id;
  end if;
end $function$
;
revoke all on function private.post_case_filled(public.alerts, boolean, text, text, text, uuid) from public, anon, authenticated;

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
      perform private.post_case_filled(a, v_admin, 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda.', 'Resuelta: llegó el relevo.', v_who, new.actor_id);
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
end $function$
;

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
  -- ¿Sigue siendo su último movimiento en el sitio? Si ya entregó, cambió de puesto o volvió a recibir, no hay nada que cerrar.
  if exists (select 1 from public.post_handovers x
              where x.site_id = h.site_id and x.actor_id = h.actor_id and x.kind in ('reception', 'delivery')
                and (x.created_at, x.id) > (h.created_at, h.id)) then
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
end $function$
;

-- ═══ 8. "Puesto sin turno programado" ═══
CREATE OR REPLACE FUNCTION private.alert_kind(a alerts)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when a.source = 'panic' then 'panic'
    when a.source = 'relief' and a.title = 'Puesto sin guarda' then 'puesto_sin_guarda'
    when a.source = 'relief' and a.title = 'No entregó el puesto' then 'puesto_no_entregado'
    when a.source = 'relief' and a.title = 'Falta un guarda en el puesto' then 'puesto_incompleto'
    when a.source = 'relief' then 'relevo_no_llego'
    when a.source = 'late_start' and (a.title like 'El puesto sigue sin guarda%' or a.title like 'El relevo no llegó (30 min)%') then 'puesto_sigue_sin_guarda'
    when a.source = 'late_start' then 'no_inicio_turno'
    when a.source = 'presence' and a.title = 'Sin señales del guarda' then 'sin_senales'
    when a.source = 'presence' and a.title = 'Guarda fuera del puesto' then 'fuera_del_puesto'
    when a.source = 'presence' then 'sin_ubicacion'
    when a.source = 'handover' then 'relevo_sin_entrega'
    when a.source = 'photo' and a.title like 'Foto pedida%' then 'foto_pedida'
    when a.source = 'photo' then 'foto_no_tomada'
    when a.source = 'verification' then 'verificacion_inicio'
    when a.source = 'works' then 'permiso_obra'
    when a.title like 'Registro no aceptado%' or a.title like 'Teléfono no registrado:%' then 'registro_no_aceptado'
    when a.title like 'Incidente reportado%' or a.title like 'Parte del incidente%' then 'incidente'
    when a.title like 'Supervisor sin actividad%' then 'supervisor_sin_actividad'
    when a.title = 'Sin monitoreo' then 'sin_monitoreo'
    when a.title = 'Sitio sin números de emergencia' then 'sitio_sin_emergencia'
    when a.title = 'Puesto sin turno programado' then 'puesto_sin_turno'
    when a.title = 'Ubicación imprecisa' then 'ubicacion_imprecisa'
    when a.title like 'Teléfono sin permiso%' then 'telefono_no_molestar'
    else 'otro'
  end
$function$
;

CREATE OR REPLACE FUNCTION private.alert_once(a alerts)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select a.source = 'other' and a.title in ('Sin monitoreo', 'Sitio sin números de emergencia', 'Puesto sin turno programado') or private.entry_alert(a)
$function$
;

CREATE OR REPLACE FUNCTION private.alert_escalate_unreachable(p_alert uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_has_sup boolean;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null or a.case_state <> 'open' or a.resolved_at is not null or a.reviewed_at is not null
     or a.first_response_at is not null or a.severity not in ('red', 'orange') or a.source = 'panic'
     or a.title like 'Supervisor sin actividad%' or private.alert_cause_over(a) or private.alert_once(a) then
    return false;
  end if;
  if exists (select 1 from private.alert_recipients(a.company_id, a.site_id) u
              where u is distinct from a.guard_id and private.can_hear(u)) then
    return false;
  end if;
  v_has_sup := exists (select 1 from public.supervisor_sites ss
                         join public.profiles p on p.id = ss.supervisor_id and p.active
                        where ss.site_id = a.site_id);
  return private.alert_auto_escalate(a.id,
    case when v_has_sup
         then 'Ningún supervisor de este sitio tiene dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato al administrador y a monitoreo.'
         else 'Sitio sin supervisor y la administración no tiene dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato también a monitoreo.' end,
    '⏱ Sin supervisor que reciba el aviso: ',
    case when v_has_sup then 'El supervisor no tiene dónde recibirla. Atiéndela tú.'
         else 'Sitio sin supervisor. Atiéndela tú.' end);
end $function$
;

-- (Isaac, 23 dic) Un puesto que pide guarda, sin turno cargado y donde nunca ha entrado nadie: antes nadie avisaba, porque "El guarda no
-- ha iniciado su turno" nace de un turno y "Puesto sin guarda" de que alguien haya estado.
insert into public.alert_rules (kind, label, seen_by, born_after_min, level, sort)
values ('puesto_sin_turno', 'Puesto sin turno programado', array['admin'], 15, 'orange', 18) on conflict (kind) do nothing;
insert into public.alert_alarm_steps (kind, step, audience) values ('puesto_sin_turno', 1, 'admin') on conflict (kind, step) do nothing;

-- DUEÑA de "¿es un puesto sin turno donde nunca ha entrado nadie?" en ese momento. Lo de la hora va aparte (private.post_hours_now):
-- salir de su horario no arregla nada, mañana faltaría igual.
create function private.post_no_shift(p_post uuid, p_at timestamptz) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
                  where sp.id = p_post and sp.active and sp.guards_required > 0 and sp.created_at <= p_at
                    and not exists (select 1 from public.shifts sh where sh.site_id = sp.site_id and not sh.cancelled
                                       and (sh.post_id is null or sh.post_id = sp.id) and sh.starts_at <= p_at and sh.ends_at > p_at)
                    and not exists (select 1 from public.post_handovers h where h.post_id = sp.id and h.kind in ('reception', 'delivery'))
                    and not exists (select 1 from public.shift_events e where e.site_id = sp.site_id and e.event = 'cover_arrived'
                                       and private.shift_post(e.shift_id) = sp.id))
$$;
revoke all on function private.post_no_shift(uuid, timestamptz) from public, anon, authenticated;

-- Es un aviso de configuración, como "Sin monitoreo" (private.alert_once): solo al administrador, una vez, sin subir.
create function private.post_no_shift_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  p record;
  v_prev public.alerts%rowtype;
  v_n int := 0;
begin
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = 'Resuelta sola: alguien recibió el puesto, empezó un turno cargado o el puesto dejó de pedir guardas.'
   where a.source = 'other' and a.title = 'Puesto sin turno programado' and private.relief_case_open(a)
     and not private.post_no_shift(a.post_id, now());
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id, st.name as site_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active and st.status = 'approved'
      join public.companies c on c.id = st.company_id and c.active
     where sp.active and private.post_hours_now(sp.id) and private.post_hours_now(sp.id, now() - interval '15 minutes')
       and private.post_no_shift(sp.id, now()) and private.post_no_shift(sp.id, now() - interval '15 minutes')
       -- Ya tiene otro caso que lo dice (el turno que nadie inició).
       and not exists (select 1 from public.alerts a where a.post_id = sp.id and a.source in ('relief', 'late_start') and private.relief_case_open(a))
  loop
    select a.* into v_prev from public.alerts a
     where a.site_id = p.site_id and a.post_id = p.id and a.source = 'other' and a.title = 'Puesto sin turno programado'
     order by a.created_at desc, a.id desc limit 1;
    continue when v_prev.id is not null and (private.relief_case_open(v_prev)
                                             or private.closed_by_person(v_prev) and v_prev.closed_at > now() - interval '24 hours');
    insert into public.alerts (company_id, site_id, post_id, source, source_id, severity, title, detail, related_alert_id)
    values (p.company_id, p.site_id, p.id, 'other', md5(p.id::text || '|sinturno|' || coalesce(v_prev.id::text, ''))::uuid, 'orange',
            'Puesto sin turno programado',
            p.site_name || ': ' || p.name || ' necesita guarda a esta hora, no tiene ningún turno cargado y nunca ha entrado nadie. Cargue un turno, o cambie el horario del puesto.',
            v_prev.id)
    on conflict (source, source_id) do nothing;
    if found then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.post_no_shift_tick() from public, anon, authenticated;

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
  v_rel := private.post_release_tick();
  v_noshift := private.post_no_shift_tick();
  return jsonb_build_object('ubicacion', v_loc, 'temporales', v_tmp, 'fin_de_turno', v_end,
                            'falta_guarda', v_short, 'liberados', v_rel, 'sin_turno', v_noshift);
end $function$
;
