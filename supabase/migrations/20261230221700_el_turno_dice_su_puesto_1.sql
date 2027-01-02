-- El turno dice su puesto y dura lo que dure (reglas base 1, 3 y 6). Paso 1 de 2: solo agrega. Diseño: docs/disenos/el-turno-dice-su-puesto.md.
-- Nadie decide todavía con lo nuevo: si el paso 2 no entra, todo sigue como hoy.
-- Qué es una cobertura lo dice una columna, y solo la escribe el servidor: la app no tiene permiso sobre ella.
do $$
begin
  for i in 1..30 loop
    begin
      -- Sin formarse detrás de quien la esté usando: 2 segundos, y si no se puede, la suelta y vuelve a intentar.
      set local lock_timeout = '2s';
      alter table public.shifts add column is_cover boolean not null default false;
      set local lock_timeout = 0;
      return;
    exception when lock_not_available then perform pg_sleep(0.5); end;
  end loop;
  raise exception 'La tabla de turnos estuvo ocupada todo el tiempo: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
revoke insert, update on public.shifts from authenticated, anon;
grant insert (id, company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, cancelled),
      update (site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, cancelled, updated_at) on public.shifts to authenticated;
-- El horario del puesto entre dos horas (regla base 6). De aquí sale si pide guarda ahora y si un turno cabe.
create function private.post_hours(p_post uuid, p_from timestamptz, p_to timestamptz) returns tstzmultirange language plpgsql stable security definer set search_path to '' as $f$
declare p record; tz text := private.photo_tz();
begin
  -- "De 6:00 a 6:00" es todo el día, de medianoche a medianoche; el que cierra antes de lo que abre cierra al día siguiente.
  select s.days, case when s.cover_from = s.cover_to then time '00:00' else s.cover_from end as b,
         case when s.cover_from = s.cover_to then interval '1 day' when s.cover_to > s.cover_from then s.cover_to::interval else s.cover_to::interval + interval '1 day' end as e
    into p from public.site_posts s where s.id = p_post and s.guards_required > 0;  -- con 0 guardas no pide a nadie: no tiene horario
  return coalesce((select range_agg(tstzrange((g.d + p.b) at time zone tz, (g.d + p.e) at time zone tz))
                     from generate_series(((p_from at time zone tz)::date - 1)::timestamp, (p_to at time zone tz)::date::timestamp, interval '1 day') g(d)
                    where extract(isodow from g.d)::smallint = any (p.days)), '{}');
end $f$;
-- "lunes, martes y sábado".
create function private.day_list(p_days smallint[]) returns text language sql immutable set search_path to '' as $f$
  select case when count(*) = 1 then max(n) else string_agg(n, ', ' order by d) filter (where d < m) || ' y ' || max(n) filter (where d = m) end
    from (select d, max(d) over () as m, (array['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'])[d] as n from (select distinct unnest(p_days) as d) u) q $f$;
-- La llave del aviso de un turno que no empezó: 'late' el primero, '30' el de los 30 minutos.
create function private.late_key(p_shift uuid, p_step text) returns uuid language sql immutable set search_path to '' as $f$ select md5(p_shift::text || '|' || p_step)::uuid $f$;
-- Con qué turno choca uno que la base rechazó. Solo explica: quien decide es la restricción. Con los permisos de quien pregunta.
create function public.shift_clash(p_guard uuid, p_post uuid, p_from timestamptz, p_to timestamptz, p_not uuid default null)
returns table (same_post boolean, guard_name text, post_name text, starts_at timestamptz, ends_at timestamptz) language sql stable set search_path to '' as $f$
  select not sh.guard_id = p_guard, g.full_name, sp.name, sh.starts_at, sh.ends_at
    from public.shifts sh left join public.profiles g on g.id = sh.guard_id left join public.site_posts sp on sp.id = sh.post_id
   where not sh.cancelled and sh.id is distinct from p_not and tstzrange(sh.starts_at, sh.ends_at) && tstzrange(p_from, p_to)
     and (sh.guard_id = p_guard or sh.post_id = p_post and not sh.is_cover)
   order by sh.starts_at limit 1 $f$;
revoke all on function public.shift_clash(uuid, uuid, timestamptz, timestamptz, uuid) from public, anon;
grant execute on function public.shift_clash(uuid, uuid, timestamptz, timestamptz, uuid) to authenticated;
-- Mandar a cubrir un puesto sin turno: desde ahora queda marcado.
CREATE OR REPLACE FUNCTION public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamp with time zone, p_note text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_post uuid DEFAULT NULL::uuid, p_replace boolean DEFAULT false)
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
  if v_site.id is null or private.cover_sender(p_site) is null then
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
       and a.attend_state is distinct from 'cumplido' and private.case_needs_guard(a)
    having count(distinct a.post_id) = 1;
  end if;
  -- Si mandar a esta persona le quita el lugar a quien ya iba, la cobertura va en el turno de quien iba (no se abre otro):
  -- private.shift_cover_do pide ahí la confirmación y hace el cambio.
  perform private.cover_lock(p_site);
  -- También el turno para escribir turnos, antes de tocar alertas: aquí abajo se alarga o se crea uno.
  perform private.shift_write_lock(v_site.company_id);
  select o.shift_id into v_id from private.cover_to_replace(p_site, v_post) o where o.user_id is distinct from v_who;
  if v_id is not null then
    perform private.shift_cover_do(v_id, p_covered_by, null, p_note, true, p_eta, p_replace);
    -- La hora "hasta" que se pidió vale también en un cambio: el turno de cobertura de quien iba se alarga hasta ahí.
    -- (Si quien iba cubría el turno de un guarda, la cobertura es de ese turno y termina con él: la lista lo dice antes
    -- de guardar, [covers_until], y si se acaba sin que nadie llegue la alerta vuelve a sonar.)
    begin
      update public.shifts t set ends_at = v_until
       where t.id = v_id and t.is_cover and t.ends_at < v_until;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno antes de esa hora. Elija una hora más temprana u otra persona.' using errcode = '22023';
    end;
    return v_id;
  end if;
  begin
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, created_by, is_cover)
    values (v_site.company_id, p_site, v_post, v_who, now(), v_until, 10,
            'Cobertura: el sitio estaba sin guarda y sin turno cargado.', v_uid, true)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
  end;
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true, p_eta, p_replace);
  return v_id;
end $function$;
revoke all on function private.post_hours(uuid, timestamptz, timestamptz), private.day_list(smallint[]), private.late_key(uuid, text) from public, anon, authenticated;
-- La lista de turnos dice el puesto y si es una cobertura (tres columnas al final; lo demás, igual).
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
    COALESCE((q.st ->> 'cover_no_gps'::text)::boolean, false) AS cover_no_gps,
    s.post_id,
    sp.name AS post_name,
    s.is_cover
   FROM shifts s
     LEFT JOIN public.site_posts sp ON sp.id = s.post_id
     LEFT JOIN private.shift_snapshots n ON n.shift_id = s.id
     CROSS JOIN LATERAL ( SELECT COALESCE(n.facts, private.shift_facts(s.id)) AS st
         OFFSET 0) q
     LEFT JOIN LATERAL private.shift_log_counts(s.guard_id, s.site_id, s.starts_at, s.ends_at) c(checks, flags, alerts) ON true;
