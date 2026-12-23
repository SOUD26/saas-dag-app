-- Una sola regla para "¿se puede cubrir ESTE TURNO ahora?" (contrato de turnos R17).
--
-- Falla (22 dic, fallas-pantalla-pr199-206, punto 6): el guarda termina, no llega el relevo, el supervisor abre la roja, toca
-- "Voy a cubrir", llena el motivo, toca "Guardar" y no pasa nada. Duraba la primera hora después del fin del turno.
-- Causa: la misma pregunta estaba escrita en seis lugares, con respuestas distintas:
--   1. private.shift_cover_do (quien guarda): el turno ya empezó y NO ha terminado, y a su puesto le falta gente.
--   2. public.site_cover_shifts (la lista de la alerta y de la ficha del sitio): terminado hace MENOS DE 1 HORA todavía vale.
--   3. private.site_punctuality.can_cover (el tablero del supervisor): no miraba la hora y tenía otra lista de estados.
--   4. private.shift_apply: su propia lista de estados que admiten "cubierto".
--   5. public.relief_decide ("Voy a cubrir yo" de la tarjeta de relevo): sus propias horas y otra lista de estados para
--      decidir si cubre el turno del que no llegó o el puesto.
--   6. La pantalla de contactos de la alerta (relief_contacts.dart) lo calculaba ella misma con la hora del teléfono.
-- La lista ofrecía un turno que quien guarda rechazaba ("Este turno ya terminó") y la app, con uno solo en la lista, lo elegía sola.
-- Corrección: una dueña, private.shift_cover_refusal, y los seis le preguntan. Un turno terminado no se cubre: lo que está
-- solo es el PUESTO, y ese ya se ofrece aparte (site_cover_options.posts, site_cover_open), que sí guarda.
-- No reaparece: supabase/tests/cubrir_un_turno_una_regla.sql comprueba que todo lo ofrecido guarda y que nada que guarda
-- queda sin ofrecer, y una_regla_un_dueno.sql (R8) falla si alguien vuelve a escribir la regla por su cuenta.

-- DUEÑA de "¿se puede cubrir este turno ahora?". Devuelve null si se puede; si no, la razón tal como se le dice a la persona.
-- Se cubre un turno que está corriendo (ya empezó y no ha terminado), cuyo estado lo admite y a cuyo puesto le falta gente
-- (private.cover_allowed, dueña de "¿se puede cubrir este puesto?").
-- Vale igual para quien ya va en camino y solo cambia su hora: la alerta que él puso en amarillo sigue pidiendo guarda.
create or replace function private.shift_cover_refusal(p_shift uuid)
returns text language plpgsql stable security definer set search_path to '' as $$
declare
  sh public.shifts%rowtype;
  v_state text;
begin
  select * into sh from public.shifts where id = p_shift;
  if sh.id is null then
    return 'Ese turno ya no existe.';
  end if;
  if coalesce(sh.cancelled, false) then
    return 'Ese turno fue cancelado: no hay nada que cubrir.';
  end if;
  -- Se cubre un puesto que está solo ahora, nunca un turno que no ha empezado (para eso se cambia el turno).
  if sh.starts_at > now() then
    return 'Ese turno todavía no empieza. Se cubre un puesto que está sin guarda ahora; para un turno que viene, cambie el turno.';
  end if;
  -- Terminado: ya no hay turno que cubrir. Si el puesto sigue solo, se cubre el puesto.
  if sh.ends_at <= now() then
    return 'Este turno ya terminó. Vuelva a tocar "Voy a cubrir": se cubre el puesto, que es lo que está sin guarda.';
  end if;
  v_state := private.shift_state(p_shift) ->> 'state';
  if v_state not in ('programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto', 'reloj_revisar', 'cubierto_camino') then
    return format('Este turno ya no se puede cubrir (estado: %s).', v_state);
  end if;
  if not private.cover_allowed(sh.site_id, private.shift_post(p_shift), sh.guard_id) then
    return 'Ahí no hay ninguna alerta de puesto sin guarda: no hay nada que cubrir.';
  end if;
  return null;
end $$;
revoke all on function private.shift_cover_refusal(uuid) from public, anon, authenticated;

-- Guardar "cubrir este turno": pregunta a la dueña.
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
  v_no text;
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
  -- ¿Se puede cubrir este turno? Lo dice su dueña, igual para una cobertura nueva que para quien cambia su hora.
  v_no := private.shift_cover_refusal(p_shift);
  if v_no is not null then
    raise exception '%', v_no using errcode = '22023';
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

-- La lista de turnos que se pueden cubrir en un sitio: los que la dueña acepta, ni uno más ni uno menos.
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
     -- Las horas aquí solo evitan preguntar por todo el historial del sitio: quien decide es la dueña.
     where sh.site_id = p_site and sh.starts_at <= now() and sh.ends_at > now()
       and private.shift_cover_refusal(sh.id) is null),
    '[]'::jsonb);
end $function$;

-- El tablero del supervisor: "Cubrir turno" sale si la dueña lo acepta.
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
           and s0.starts_at <= now() and s0.starts_at > now() - interval '24 hours'
         order by s0.starts_at desc
         limit 1) sh
  left join public.profiles p on p.id = sh.guard_id
  -- "offset 0" evita que la base copie la llamada en cada columna que usa x.st (eran ~19 cálculos del estado por consulta).
  cross join lateral (select private.shift_state(sh.id) as st offset 0) x
$function$;

-- Contactos de la alerta: cada guarda que debía llegar dice si su turno se puede cubrir (antes lo calculaba la pantalla).
CREATE OR REPLACE FUNCTION public.alert_contacts(p_alert_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
begin
  select * into a from public.alerts where id = p_alert_id;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'cover', case when a.cover_state is not null then (
      select jsonb_build_object('id', a.cover_by, 'name', coalesce(a.cover_name, p.full_name), 'phone', p.phone,
                                'state', a.cover_state, 'eta', a.cover_eta, 'since', a.cover_since,
                                'arrived_at', (select ar.happened_at from public.shift_events ar
                                                where ar.event = 'cover_arrived' and ar.ref_id = a.cover_event limit 1))
        from (select 1) x left join public.profiles p on p.id = a.cover_by) end,
    'guard', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone)
                from public.profiles p where p.id = a.guard_id),
    'due', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'shift_id', sh.id, 'starts_at', sh.starts_at, 'state', st.state,
                                          -- ¿Se ofrece "Cubrir turno" junto a este guarda? Lo dice la dueña, no la pantalla.
                                          'can_cover', private.shift_cover_refusal(sh.id) is null)
                       order by sh.starts_at)
        from public.shifts sh
        join public.profiles p on p.id = sh.guard_id and p.active
        cross join lateral (select private.shift_state(sh.id) ->> 'state' as state) st
       where sh.site_id = a.site_id and not sh.cancelled
         and sh.starts_at <= now() + interval '30 minutes' and sh.ends_at > now()
         and st.state in ('esperando', 'sin_llegada', 'ausente')), '[]'::jsonb),
    'supervisors', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'last_activity_at', private.supervisor_last_activity(p.id))
                       order by p.full_name)
        from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = a.site_id), '[]'::jsonb));
end $function$;

-- Anotar "cubierto": la base lo valida con la misma dueña (antes tenía su propia lista de estados).
CREATE OR REPLACE FUNCTION private.shift_apply(p_shift uuid, p_event text, p_via text, p_at timestamp with time zone, p_actor uuid DEFAULT NULL::uuid, p_reason text DEFAULT NULL::text, p_outcome text DEFAULT NULL::text, p_source uuid DEFAULT NULL::uuid, p_guard uuid DEFAULT NULL::uuid, p_site uuid DEFAULT NULL::uuid, p_actor_name text DEFAULT NULL::text, p_actor_role text DEFAULT NULL::text, p_decision text DEFAULT NULL::text, p_ref uuid DEFAULT NULL::uuid, p_covered_by uuid DEFAULT NULL::uuid, p_covered_name text DEFAULT NULL::text, p_cover_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_cover_kind text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    if p_event = 'covered' and private.shift_cover_refusal(p_shift) is not null then
      raise exception '%', private.shift_cover_refusal(p_shift) using errcode = '22023';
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
end $function$;

-- "Voy a cubrir yo" de la tarjeta de relevo: decidía con sus propias horas y estados si cubría el turno o el puesto.
-- Ahora le pregunta a la dueña. Lo demás queda igual.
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
      -- ¿Se cubre el turno del que no llegó o el puesto? Si ese turno se puede cubrir (lo dice su dueña), el turno.
      if v_open.missing_shift_id is not null and private.shift_cover_refusal(v_open.missing_shift_id) is null then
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
