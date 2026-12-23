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


-- ───────────── Quién va en camino a un puesto (23 dic, pedido de Isaac) ─────────────
-- Antes ganaba el último que tocaba "Voy a cubrir": con Pedro ya en camino, otro supervisor podía mandar a Juan encima sin
-- enterarse, y a Pedro nadie le decía nada (su "Va a cubrir" seguía en pantalla y a su hora salía "Dijo que cubría y no ha
-- llegado"). Ahora, con alguien en camino, el puesto no se ofrece para cubrir: solo "Cambiar a quien va", con confirmación.

-- DUEÑA de "¿quiénes van en camino a este puesto?": las coberturas que siguen abiertas y sin llegada marcada. En un
-- puesto de varios guardas pueden ir varios (contrato de turnos, R6).
-- [late] = ya pasó su hora: no cierra el paso a nadie (la alerta volvió a rojo, private.cover_arrival_tick, y el puesto se
-- ofrece otra vez), pero sigue siendo a quien hay que avisarle "ya no vaya" si se manda a otra persona en su lugar.
-- Orden: primero el que ya no llegó a su hora y, entre iguales, el último que mandaron.
create or replace function private.post_on_way(p_site uuid, p_post uuid)
returns table (event_id uuid, shift_id uuid, user_id uuid, name text, eta timestamptz, deadline timestamptz,
               sent_by uuid, sent_name text, sent_role text, late boolean)
language sql stable security definer set search_path = '' rows 1 as $$
  with k as materialized (
    select e.id, sh.id as shift_id, sh.company_id, e.covered_by, e.covered_by_name, e.happened_at, e.cover_from,
           e.actor_id, e.actor_name, e.actor_role
      from public.shifts sh
      join public.shift_events e on e.shift_id = sh.id and e.event = 'covered' and e.needs_arrival
     where sh.site_id = p_site and not sh.cancelled and sh.ends_at > now()
       and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id))
  select k.id, k.shift_id, k.covered_by, k.covered_by_name,
         (select t.eta from public.shift_cover_eta t where t.event_id = k.id), d.deadline, k.actor_id, k.actor_name, k.actor_role,
         d.deadline <= now()
    from k
    join public.companies c on c.id = k.company_id
    cross join lateral (select private.cover_deadline(k.id, k.happened_at, k.cover_from, c.cover_arrival_minutes) as deadline) d
    cross join lateral (select private.shift_post(k.shift_id) as post) sp
   where private.cover_open(k.id)
     -- Un sitio de un solo puesto: el turno o la alerta pueden no decir cuál (misma regla que private.cover_alerts).
     and (sp.post is not distinct from p_post
          or (sp.post is null or p_post is null)
             and (select count(*) from public.site_posts x where x.site_id = p_site and x.active) <= 1)
   order by (d.deadline <= now()) desc, k.happened_at desc
$$;
revoke all on function private.post_on_way(uuid, uuid) from public, anon, authenticated;

-- DUEÑA de "si mando a alguien a este puesto, ¿a quién le quito el lugar?". A nadie mientras quede cupo: el puesto pide
-- [guards_on_duty] guardas a la vez (R6) y cuentan los que ya están (private.post_guards) y los que van en camino. Con el
-- cupo lleno, a quien ya no llegó a su hora y, si todos van a tiempo, al último que mandaron.
create or replace function private.cover_to_replace(p_site uuid, p_post uuid)
returns table (event_id uuid, shift_id uuid, user_id uuid, name text, eta timestamptz, deadline timestamptz,
               sent_by uuid, sent_name text, sent_role text, late boolean)
language sql stable security definer set search_path = '' rows 1 as $$
  with w as materialized (select o.*, row_number() over () as n from private.post_on_way(p_site, p_post) o)
  select w.event_id, w.shift_id, w.user_id, w.name, w.eta, w.deadline, w.sent_by, w.sent_name, w.sent_role, w.late
    from w
   where (select count(*) from w) + (select count(*) from private.post_guards(p_post) g where g.counts)
         >= greatest(coalesce((select sp.guards_on_duty from public.site_posts sp where sp.id = p_post), 1), 1)
   order by w.n
   limit 1
$$;
revoke all on function private.cover_to_replace(uuid, uuid) from public, anon, authenticated;

-- DUEÑA de "¿quién puede mandar a cubrir en este sitio?": 'manager' = administración y supervisores ASIGNADOS al sitio
-- (pueden ir ellos o mandar a un guarda); 'monitor' = monitoreo de la empresa (no sale de su puesto: solo manda a un
-- guarda; Isaac, 23 dic). Nadie más (null).
create or replace function private.cover_sender(p_site uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case when private.photo_manages_site(p_site) then 'manager'
              when exists (select 1 from public.sites s
                            where s.id = p_site and s.company_id = private.monitor_company()
                              and private.module_on(s.company_id, 'monitoreo')) then 'monitor' end
$$;
revoke all on function private.cover_sender(uuid) from public, anon, authenticated;

-- ¿Quien pregunta puede cambiar a quien va? Administración y supervisores del sitio, siempre. Monitoreo, solo a quien
-- mandó monitoreo: quitar al que mandó el supervisor es decisión del supervisor o de la administración.
create or replace function private.cover_can_replace(p_site uuid, p_sent_by uuid, p_sent_role text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(private.cover_sender(p_site) = 'manager'
                  or private.cover_sender(p_site) = 'monitor' and (p_sent_role = 'monitor' or p_sent_by = (select auth.uid())), false)
$$;
revoke all on function private.cover_can_replace(uuid, uuid, text) from public, anon, authenticated;

-- Para las pantallas: a quién habría que cambiar para mandar a otra persona (nada si queda cupo o si ya no llegó a su
-- hora: ahí el puesto se ofrece como siempre), a qué hora dijo, quién lo mandó y si quien mira puede cambiarlo.
create or replace function private.post_on_way_json(p_site uuid, p_post uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('user_id', o.user_id, 'name', o.name, 'eta', o.eta, 'sent_name', o.sent_name,
                            'mine', o.user_id = (select auth.uid()),
                            'can_replace', private.cover_can_replace(p_site, o.sent_by, o.sent_role))
    from private.cover_to_replace(p_site, p_post) o
   where not o.late
$$;
revoke all on function private.post_on_way_json(uuid, uuid) from public, anon, authenticated;

-- Una cobertura EN CAMINO deja de contar (la reemplazaron o avisó que no puede llegar): queda terminada, su turno de
-- cobertura creado al vuelo se cancela y deja de salirle "Va a cubrir" a esa persona. Devuelve false si ya estaba terminada.
create or replace function private.cover_stand_down(p_event uuid, p_text text, p_via text, p_at timestamptz,
                                                    p_actor uuid, p_actor_name text, p_actor_role text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  e public.shift_events%rowtype;
  v_site text;
  v_id uuid;
begin
  select * into e from public.shift_events where id = p_event and event = 'covered';
  if e.id is null then return false; end if;
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                   actor_role, reason, ref_id, source_id)
  values (e.company_id, e.site_id, e.shift_id, e.guard_id, 'cover_ended', p_via, greatest(p_at, e.happened_at), p_actor,
          p_actor_name, p_actor_role, left(p_text, 500), e.id, e.id)
  on conflict do nothing
  returning id into v_id;
  if v_id is null then return false; end if;
  update public.shifts set cancelled = true where id = e.shift_id and coalesce(notes, '') like 'Cobertura:%';
  update public.shift_coverages set ended_at = greatest(now(), started_at)
   where site_id = e.site_id and covering_id = e.covered_by and kind = 'supervisor' and ended_at is null
     and post_id is not distinct from private.shift_post(e.shift_id);
  select name into v_site from public.sites where id = e.site_id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), e.company_id, e.site_id, private.shift_post(e.shift_id), p_actor, p_actor_name,
          private.alert_role_label(p_actor_role), 'relevo', left(p_text, 2000), now());
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, p_actor, 'shift_cover_stood_down', e.covered_by, coalesce(v_site, '?') || ' · ' || p_text);
  return true;
end $$;
revoke all on function private.cover_stand_down(uuid, text, text, timestamptz, uuid, text, text) from public, anon, authenticated;

-- Guardar "cubrir este turno": pregunta a la dueña. Con alguien en camino a ese puesto, solo con [p_replace] y permiso.
drop function if exists private.shift_cover_do(uuid, uuid, timestamptz, text, boolean, timestamptz);
CREATE OR REPLACE FUNCTION private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_replace boolean DEFAULT false)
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
  v_sender text;
  v_at timestamptz := now();
  o record;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_sender = 'monitor' and (p_covered_by is null or p_covered_by = v_uid) then
    raise exception 'Monitoreo no cubre en persona: elija a un guarda.' using errcode = '22023';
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

  -- ¿Ya va alguien en camino a ese puesto? Se pregunta con el sitio tomado: si dos tocan casi a la vez, el segundo espera
  -- a que el primero termine y lo ve. Sin [p_replace] no se le pasa por encima; el código CV001 le dice a la pantalla que
  -- pregunte "¿Quiere reemplazarlo?" (hint = 'replace') o que solo informe quién va (hint = 'no').
  perform pg_advisory_xact_lock(hashtextextended('cover:' || v_site.id::text, 0));
  if exists (select 1 from private.post_on_way(v_site.id, private.shift_post(p_shift)) w where w.user_id = v_who) then
    raise exception '% ya va en camino a ese puesto.', coalesce(v_who_name, 'Esa persona') using errcode = '22023';
  end if;
  -- Mientras quede cupo en el puesto (R6) no se le quita el lugar a nadie: van los dos.
  select * into o from private.cover_to_replace(v_site.id, private.shift_post(p_shift));
  if o.event_id is not null then
    if not o.late and not private.cover_can_replace(v_site.id, o.sent_by, o.sent_role) then
      raise exception '% ya va en camino a cubrir este puesto%. Solo el supervisor del sitio o la administración pueden cambiarlo.',
        coalesce(o.name, 'Alguien'), coalesce(' (lo mandó ' || o.sent_name || ')', '')
        using errcode = 'CV001', hint = 'no';
    end if;
    if not o.late and not coalesce(p_replace, false) then
      raise exception '% ya va en camino a cubrir este puesto.', coalesce(o.name, 'Alguien')
        using errcode = 'CV001', hint = 'replace';
    end if;
    -- Reemplazo confirmado (o quien iba ya no llegó a su hora). Se hace SIEMPRE en el turno que cubría quien iba: ahí la
    -- cobertura nueva deja sin efecto a la anterior y quien llegó sin señal ANTES del cambio conserva el puesto
    -- (private.cover_was_first, R18).
    if o.shift_id <> p_shift then
      perform private.shift_cover_do(o.shift_id, p_covered_by, null, p_note, true, p_eta, true);
      return;
    end if;
    -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: pasa a quien va ahora.
    begin
      update public.shifts set guard_id = v_who
       where id = p_shift and coalesce(notes, '') like 'Cobertura:%' and guard_id is distinct from v_who;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
    end;
    v_text := coalesce(o.name, 'Quien iba') || ' ya no va a cubrir ' || v_site.name || ': ' || coalesce(v_actor, 'la administración')
              || ' mandó a ' || v_who_name || '. Motivo: ' || v_note;
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), v_site.company_id, v_site.id, private.shift_post(p_shift), v_uid, v_actor,
            private.alert_role_label(v_role), 'relevo', left(v_text, 2000), now());
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_site.company_id, v_uid, 'shift_cover_stood_down', o.user_id, v_site.name || ' · ' || v_text);
    -- Si había dicho "Voy a cubrir yo" en la tarjeta de relevo, ese tramo ya no es suyo.
    update public.shift_coverages set ended_at = greatest(now(), started_at)
     where site_id = v_site.id and covering_id = o.user_id and kind = 'supervisor' and ended_at is null
       and post_id is not distinct from private.shift_post(p_shift);
    perform private.push_enqueue(o.user_id, v_site.company_id, 'alert',
      '✋ Ya no vaya a ' || v_site.name,
      'Va ' || v_who_name || ' en su lugar. Lo cambió ' || coalesce(v_actor, 'la administración') || '.',
      'cover_off:' || o.event_id::text, jsonb_build_object('site_id', v_site.id, 'shift_id', o.shift_id), interval '12 hours');
    -- La cobertura nueva queda anotada DESPUÉS de la que reemplaza aunque las dos peticiones hayan empezado en el mismo
    -- instante (now() es la hora en que empezó la petición, y esta esperó el candado): el orden decide quién va.
    v_at := clock_timestamp();
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', v_at, v_uid, v_note, null, null, null, null, v_actor, v_role,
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

revoke all on function private.shift_cover_do(uuid, uuid, timestamptz, text, boolean, timestamptz, boolean) from public, anon, authenticated;

-- La lista de turnos que se pueden cubrir en un sitio: los que la dueña acepta, ni uno más ni uno menos.
CREATE OR REPLACE FUNCTION public.site_cover_shifts(p_site uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if private.cover_sender(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('shift_id', sh.id, 'guard', p.full_name, 'starts_at', sh.starts_at,
                                        'ends_at', sh.ends_at, 'state', st.state,
                                        'on_way', private.post_on_way_json(p_site, private.shift_post(sh.id)),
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
-- Ahora le pregunta a la dueña. Con alguien ya en camino a ese puesto, solo con [p_replace] (lo valida shift_cover_do).
drop function if exists public.relief_decide(uuid, text, text);
CREATE OR REPLACE FUNCTION public.relief_decide(p_post uuid, p_mode text, p_note text DEFAULT NULL::text, p_replace boolean DEFAULT false)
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
  elsif v_open.kind <> 'supervisor' or v_open.covering_id is distinct from v_uid then
    -- También si otra persona ya había dicho "Voy a cubrir yo": pasa por la misma regla de siempre (si esa persona va en
    -- camino, se rechaza y dice quién va; con [p_replace], la reemplaza). Antes contestaba "listo" sin hacer nada.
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
        perform private.shift_cover_do(v_open.missing_shift_id, null, now(), coalesce(v_note, 'El relevo no llegó.'), false, null,
                                       p_replace);
      else
        perform public.site_cover_open(p_site => v_site, p_covered_by => null, p_until => now() + interval '8 hours',
                                       p_note => coalesce(v_note, 'El relevo no llegó.'), p_post => p_post,
                                       p_replace => p_replace);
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
revoke all on function public.relief_decide(uuid, text, text, boolean) from public, anon;
grant execute on function public.relief_decide(uuid, text, text, boolean) to authenticated, service_role;

-- La tarjeta de relevo dice quién va en camino al puesto (para no ofrecer "Voy a cubrir yo" encima de otra persona).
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
        'on_way', private.post_on_way_json(p_site, sp.id),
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

-- Cubrir un turno o un puesto desde la app: mismas reglas, con [p_replace] para "Cambiar a quien va".
drop function if exists public.shift_cover(uuid, uuid, timestamptz, text, timestamptz);
create or replace function public.shift_cover(p_shift uuid, p_covered_by uuid, p_from timestamptz, p_note text,
                                              p_eta timestamptz default null, p_replace boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.shift_cover_do(p_shift, p_covered_by, p_from, p_note, false, p_eta, p_replace);
end $$;
revoke all on function public.shift_cover(uuid, uuid, timestamptz, text, timestamptz, boolean) from public, anon;
grant execute on function public.shift_cover(uuid, uuid, timestamptz, text, timestamptz, boolean) to authenticated, service_role;

drop function if exists public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz, uuid);
create or replace function public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamptz, p_note text,
                                                  p_eta timestamptz default null, p_post uuid default null,
                                                  p_replace boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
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
       and a.cover_state is distinct from 'cubierto' and private.case_needs_guard(a)
    having count(distinct a.post_id) = 1;
  end if;
  -- Si mandar a esta persona le quita el lugar a quien ya iba, la cobertura va en el turno de quien iba (no se abre otro):
  -- private.shift_cover_do pide ahí la confirmación y hace el cambio.
  perform pg_advisory_xact_lock(hashtextextended('cover:' || p_site::text, 0));
  select o.shift_id into v_id from private.cover_to_replace(p_site, v_post) o where o.user_id is distinct from v_who;
  if v_id is not null then
    perform private.shift_cover_do(v_id, p_covered_by, null, p_note, true, p_eta, p_replace);
    return v_id;
  end if;
  begin
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, created_by)
    values (v_site.company_id, p_site, v_post, v_who, now(), v_until, 10,
            'Cobertura: el sitio estaba sin guarda y sin turno cargado.', v_uid)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
  end;
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true, p_eta, p_replace);
  return v_id;
end $$;
revoke all on function public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz, uuid, boolean) from public, anon;
grant execute on function public.site_cover_open(uuid, uuid, timestamptz, text, timestamptz, uuid, boolean) to authenticated, service_role;

-- Qué se puede cubrir en el sitio. Cada turno y cada puesto dice si ya va alguien en camino ([on_way]): entonces la
-- pantalla no ofrece cubrirlo, solo "Cambiar a quien va". También lo puede pedir monitoreo (private.cover_sender).
create or replace function public.site_cover_options(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.cover_sender(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'sender', private.cover_sender(p_site),
    'shifts', public.site_cover_shifts(p_site),
    'posts', coalesce((
      select jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'on_way', private.post_on_way_json(p_site, q.id))
                       order by q.sort_order, q.name)
        from (select sp.id, sp.name, sp.sort_order from public.site_posts sp where sp.site_id = p_site and sp.active
              union all
              -- Un sitio sin puestos: el sitio es el puesto.
              select null, null, 0 where not exists (select 1 from public.site_posts sp where sp.site_id = p_site and sp.active)) q
       where private.cover_allowed(p_site, q.id, null)), '[]'::jsonb));
end $$;

-- La lista de a quién se puede mandar: la misma para quien puede mandar a cubrir en el sitio (también monitoreo).
create or replace function public.shift_cover_candidates(p_shift uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  sh public.shifts%rowtype;
begin
  select * into sh from public.shifts where id = p_shift;
  if sh.id is null or private.cover_sender(sh.site_id) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.cover_people(sh.site_id, sh.guard_id);
end $$;

create or replace function public.site_cover_candidates(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.cover_sender(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.cover_people(p_site, null);
end $$;

-- "No puedo llegar" (Isaac, 23 dic): quien va en camino avisa que no llega. Su cobertura termina ahí, la alerta del
-- puesto vuelve a rojo al instante (sin esperar a que venza su hora) y suena a quienes les suena ese sitio, con el motivo.
-- No es una falta automática: queda escrito en el caso para que la administración decida.
-- Repetirla no hace nada (sale del teléfono por la cola sin señal): la cobertura ya está terminada.
create or replace function public.cover_cant_arrive(p_shift uuid, p_reason text, p_note text default null,
                                                    p_happened_at timestamptz default null, p_clock jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  e public.shift_events%rowtype;
  v_name text;
  v_role text := private.alert_actor_role();
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 200);
  v_why text;
  v_site public.sites%rowtype;
  v_text text;
  v_at timestamptz;
  -- La hora del toque, con la única regla para la hora que manda un teléfono (private.entry_at: su reloj puede estar mal).
  -- Sin hora, es ahora mismo.
  v_tap timestamptz := case when p_happened_at is null then clock_timestamp()
                            else (select t.at from private.entry_at(p_happened_at, p_clock) t) end;
  l record;
  v_rang boolean := false;
begin
  -- ¿De cuál de sus envíos a este turno habla el aviso? Del que estaba vigente cuando lo tocó: un aviso guardado sin señal
  -- puede entrar después de que lo cambiaron y lo volvieron a mandar, y no debe tumbar ese envío nuevo. Si ninguno es
  -- anterior al toque, vale el primero.
  select x.* into e from public.shift_events x
   where x.event = 'covered' and x.shift_id = p_shift and x.covered_by = v_uid
   order by (x.happened_at <= v_tap) desc,
            case when x.happened_at <= v_tap then x.happened_at end desc, x.happened_at asc
   limit 1;
  if e.id is null then
    raise exception 'Usted no va en camino a cubrir este turno.' using errcode = '42501';
  end if;
  if exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then
    raise exception 'Usted ya marcó su llegada. Para dejar el puesto use "Me voy".' using errcode = '22023';
  end if;
  -- Ya no iba (lo dijo antes, o lo cambiaron por otra persona): no hay nada que avisar.
  if not private.cover_open(e.id) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  v_why := case p_reason when 'averia' then 'Accidente o avería' when 'emergencia' then 'Emergencia' when 'otro' then v_note end;
  if v_why is null or length(v_why) < 3 then
    raise exception 'Diga por qué no puede llegar (mínimo 3 letras).' using errcode = '22023';
  end if;
  if p_reason <> 'otro' and v_note is not null then v_why := v_why || ' · ' || v_note; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select * into v_site from public.sites where id = e.site_id;
  v_at := greatest(v_tap, e.happened_at);
  v_text := coalesce(v_name, 'Quien iba a cubrir') || ' avisó a las ' || private.hora(e.company_id, v_at)
            || ' que no puede llegar a cubrir ' || v_site.name || ': ' || v_why;
  -- Mismo candado que cubrir: si en ese instante lo están reemplazando, uno de los dos espera y ve lo que hizo el otro.
  perform pg_advisory_xact_lock(hashtextextended('cover:' || e.site_id::text, 0));
  if not private.cover_stand_down(e.id, v_text, 'app', v_at, v_uid, v_name, v_role) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  for l in
    update public.alerts a
       set severity = 'red', cover_state = 'tarde'
     -- También si su hora ya había vencido ('tarde'): es el caso de quien se accidenta sin señal. El motivo queda en el
     -- caso y la roja suena otra vez, ahora diciendo por qué.
     where a.cover_event = e.id and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null and a.case_state <> 'closed'
       and not private.alert_cause_over(a)
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (l.company_id, l.id, l.site_id, v_uid, v_name, v_role, 'timeline',
            left('Vuelve a rojo: ' || v_text || '. El puesto sigue sin guarda: hay que mandar a otra persona.', 600));
    perform private.alert_ring(l.id, '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar: ' || v_why,
                               'Iba a cubrir el puesto y avisó que no llega. Mande a otra persona.');
    v_rang := true;
  end loop;
  -- Quien lo mandó se entera siempre, aunque esa alerta no le suene (monitoreo, administración) o ya esté cerrada.
  if e.actor_id is distinct from v_uid
     and not exists (select 1 from public.alerts a cross join lateral private.alert_ring_audience(a.id) u
                      where a.cover_event = e.id and v_rang and u = e.actor_id) then
    perform private.push_enqueue(e.actor_id, e.company_id, 'alert',
      '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar a ' || v_site.name,
      v_why || '. El puesto sigue sin guarda: mande a otra persona.',
      'cover_cant:' || e.id::text, jsonb_build_object('site_id', e.site_id, 'shift_id', e.shift_id), interval '12 hours');
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.cover_cant_arrive(uuid, text, text, timestamptz, jsonb) from public, anon;
grant execute on function public.cover_cant_arrive(uuid, text, text, timestamptz, jsonb) to authenticated, service_role;

-- ───────────── Quien llegó sin señal antes de que lo cambiaran se queda (R18): el turno de cobertura vuelve a su nombre ─────────────
-- Igual que en 20261222223700, más la línea que devuelve el turno de cobertura a quien se queda.
CREATE OR REPLACE FUNCTION private.cover_keep(p_mine uuid, p_other uuid, p_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.shift_events%rowtype;
  o public.shift_events%rowtype;
  v_site text;
  v_text text;
  v_id uuid;
  u uuid;
begin
  select * into m from public.shift_events where id = p_mine;
  select * into o from public.shift_events where id = p_other;
  select name into v_site from public.sites where id = m.site_id;
  -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: si al cambiarlo pasó al otro, vuelve a quien se queda.
  -- Si mientras tanto le dieron otro turno a esa hora, el de cobertura queda como está: quién cubre lo dicen los eventos.
  update public.shifts t set guard_id = m.covered_by
   where t.id = m.shift_id and coalesce(t.notes, '') like 'Cobertura:%' and t.guard_id is distinct from m.covered_by
     and not exists (select 1 from public.shifts z where z.guard_id = m.covered_by and not z.cancelled and z.id <> t.id
                      and tstzrange(z.starts_at, z.ends_at) && tstzrange(t.starts_at, t.ends_at));
  v_text := coalesce(m.covered_by_name, 'Quien cubría') || ' ya estaba en el puesto desde las ' || private.hora(m.company_id, p_at)
            || ' (su aviso entró tarde por falta de señal): ' || coalesce(o.covered_by_name, 'quien iba en camino') || ' ya no tiene que ir.';
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason, ref_id, source_id)
  values (o.company_id, o.site_id, o.shift_id, o.guard_id, 'cover_ended', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500), o.id, o.id);
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason,
                                   covered_by, covered_by_name, cover_from, cover_kind)
  values (m.company_id, m.site_id, m.shift_id, m.guard_id, 'covered', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500),
          m.covered_by, m.covered_by_name, m.cover_from, m.cover_kind)
  returning id into v_id;
  with mine as (
    update public.alerts a set cover_event = v_id, cover_by = m.covered_by, cover_name = m.covered_by_name
     where a.cover_event = o.id and a.case_state <> 'closed' returning a.id, a.company_id, a.site_id)
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select k.company_id, k.id, k.site_id, 'Sistema', 'system', 'timeline', v_text from mine k;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (m.company_id, m.covered_by, 'shift_cover_ended', o.covered_by, v_site || ' · ' || v_text);
  -- A quien iba en camino y, si lo mandó otra persona, también a ella.
  for u in select distinct q from unnest(array[o.covered_by, o.actor_id]) q where q is not null and q <> m.covered_by loop
    perform private.push_enqueue(u, o.company_id, 'alert', '✅ ' || coalesce(m.covered_by_name, 'Quien cubría') || ' ya está en ' || v_site, v_text,
      'cover_kept:' || o.id::text || ':' || u::text, jsonb_build_object('site_id', o.site_id, 'shift_id', o.shift_id), interval '12 hours');
  end loop;
  return v_id;
end $function$;
