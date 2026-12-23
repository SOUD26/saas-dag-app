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
  -- Con la hora real y no la del inicio de la petición (now()): quien esperó a que otra persona terminara de mandar a
  -- alguien (el candado de private.shift_cover_do) empezó ANTES de que naciera ese turno de cobertura, y lo veía "del futuro".
  if sh.starts_at > clock_timestamp() then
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

-- DUEÑA de "si mando a alguien a este puesto, ¿a quién le quito el lugar?".
-- 1. Un turno admite UNA cobertura: si por ese mismo turno [p_shift] ya va alguien, es a esa persona (mandar a otra por
--    ese turno es siempre un cambio, con confirmación y aviso). Para que vayan dos a un puesto de dos, cada uno va con su
--    turno (el de cada relevo que falta, o uno de cobertura del puesto).
-- 2. Si no, a nadie mientras quede cupo: el puesto pide [guards_on_duty] guardas a la vez (R6) y cuentan los que van en
--    camino y los que están en el puesto DENTRO de su horario (private.post_guards). El guarda que ya terminó y se quedó
--    esperando relevo no ocupa el lugar del relevo que falta: si faltan dos, se puede mandar a dos.
-- 3. Con el cupo lleno, a quien ya no llegó a su hora y, si todos van a tiempo, al último que mandaron.
create or replace function private.cover_to_replace(p_site uuid, p_post uuid, p_shift uuid default null)
returns table (event_id uuid, shift_id uuid, user_id uuid, name text, eta timestamptz, deadline timestamptz,
               sent_by uuid, sent_name text, sent_role text, late boolean)
language sql stable security definer set search_path = '' rows 1 as $$
  with w as materialized (select o.*, row_number() over () as n from private.post_on_way(p_site, p_post) o)
  select w.event_id, w.shift_id, w.user_id, w.name, w.eta, w.deadline, w.sent_by, w.sent_name, w.sent_role, w.late
    from w
   where w.shift_id = p_shift
      or (select count(*) from w)
         + (select count(*) from private.post_guards(p_post) g where g.counts and (g.ends_at is null or g.ends_at > now()))
         >= greatest(coalesce((select sp.guards_on_duty from public.site_posts sp where sp.id = p_post), 1), 1)
   order by (w.shift_id = p_shift) desc nulls last, w.n
   limit 1
$$;
revoke all on function private.cover_to_replace(uuid, uuid, uuid) from public, anon, authenticated;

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
create or replace function private.post_on_way_json(p_site uuid, p_post uuid, p_shift uuid default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('user_id', o.user_id, 'name', o.name, 'eta', o.eta, 'sent_name', o.sent_name,
                            'mine', o.user_id = (select auth.uid()),
                            'can_replace', private.cover_can_replace(p_site, o.sent_by, o.sent_role))
    from private.cover_to_replace(p_site, p_post, p_shift) o
   where not o.late
$$;
revoke all on function private.post_on_way_json(uuid, uuid, uuid) from public, anon, authenticated;

-- EL CANDADO de "quién va en camino": todo lo que cambia quién va a un puesto de un sitio o lo que la alerta dice de
-- eso pasa de uno en uno por sitio: mandar, cambiar, la tarjeta de relevo, "No puedo llegar", la llegada de quien cubre
-- y el reloj. Todos toman las cosas en el MISMO ORDEN: primero el sitio, después los puestos del sitio, y solo entonces
-- alertas y eventos del turno. Así ninguno se queda esperando a otro ("deadlock").
-- Por qué los puestos: el guarda que RECIBE un puesto (private.submit_handover_do) toma primero la fila de ese puesto y
-- después libera a quien cubría (evento del turno y alertas). No toma este candado; al esperar aquí por la fila del
-- puesto, todo lo de cubrir queda antes o después de una recepción, nunca cruzado con ella.
-- Una persona espera su turno (p_wait). El reloj recorre varios sitios: no espera por el sitio; si alguien lo está
-- tocando en ese instante, lo deja para el minuto siguiente (devuelve false). Tampoco espera por la fila de un puesto:
-- una recepción lenta en un sitio detenía el reloj de todas las empresas. Si no consigue las dos cosas, no se queda con ninguna.
create or replace function private.cover_lock(p_site uuid, p_wait boolean default true) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_wait then
    perform pg_advisory_xact_lock(hashtextextended('cover:' || p_site::text, 0));
    perform 1 from public.site_posts sp where sp.site_id = p_site order by sp.id for key share;
    return true;
  end if;
  begin
    if not pg_try_advisory_xact_lock(hashtextextended('cover:' || p_site::text, 0)) then
      return false;
    end if;
    perform 1 from public.site_posts sp where sp.site_id = p_site order by sp.id for key share nowait;
    return true;
  exception when lock_not_available then
    return false;  -- al deshacer este bloque también se suelta el candado del sitio
  end;
end $$;
revoke all on function private.cover_lock(uuid, boolean) from public, anon, authenticated;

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
  v_at timestamptz;
  o record;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Todo lo que cambia quién va a un puesto de este sitio pasa de uno en uno (mandar, cambiar, "No puedo llegar", la
  -- tarjeta de relevo): si dos tocan casi a la vez, el segundo espera a que el primero termine y decide con lo que ve.
  -- La hora de la cobertura se toma DESPUÉS de esperar: now() es la hora en que empezó la petición y, si mientras esperaba
  -- entró un "No puedo llegar" o un cambio, la cobertura quedaría anotada antes que ellos y nacería anulada.
  perform private.cover_lock(v_site.id);
  v_at := clock_timestamp();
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
  v_from := coalesce(p_from, v_at);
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

  -- ¿Ya va alguien en camino a ese puesto? Sin [p_replace] no se le pasa por encima; el código CV001 le dice a la
  -- pantalla que pregunte "¿Quiere reemplazarlo?" (hint = 'replace') o que solo informe quién va (hint = 'no').
  if exists (select 1 from private.post_on_way(v_site.id, private.shift_post(p_shift)) w where w.user_id = v_who) then
    raise exception '% ya va en camino a ese puesto.', coalesce(v_who_name, 'Esa persona') using errcode = '22023';
  end if;
  -- A quién le quita el lugar: a quien ya va por este mismo turno (un turno, una cobertura) o, con el cupo del puesto
  -- lleno, a quien diga la dueña. Mientras quede cupo (R6) y este turno esté libre, a nadie: van los dos.
  select * into o from private.cover_to_replace(v_site.id, private.shift_post(p_shift), p_shift);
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
                                        'on_way', private.post_on_way_json(p_site, private.shift_post(sh.id), sh.id),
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

  -- Mismo candado y en el mismo orden que cubrir (private.shift_cover_do): primero el sitio, después la fila del tramo.
  -- Al revés, dos personas a la vez se quedaban esperándose una a la otra y la base cortaba a una con un error.
  perform private.cover_lock(v_site);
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
    -- camino y no queda cupo, se rechaza y dice quién va; con [p_replace], la reemplaza). Antes contestaba "listo" sin
    -- hacer nada. "Voy a cubrir yo" es la misma cobertura de siempre: va en camino, marca "Llegué al sitio" y desde ahí cuenta.
    if not exists (select 1 from private.my_covers(v_uid) k where k.post_id = p_post) then
      -- ¿Se cubre el turno del que no llegó o el puesto? Si ese turno se puede cubrir (lo dice su dueña) y nadie va ya
      -- por él, el turno. Si por ese turno ya va otra persona, va por el puesto: ahí la dueña del cupo decide si caben
      -- los dos (puesto de varios guardas) o si es un cambio que hay que confirmar.
      if v_open.missing_shift_id is not null and private.shift_cover_refusal(v_open.missing_shift_id) is null
         and not exists (select 1 from private.post_on_way(v_site, p_post) w where w.shift_id = v_open.missing_shift_id) then
        perform private.shift_cover_do(v_open.missing_shift_id, null, now(), coalesce(v_note, 'El relevo no llegó.'), false, null,
                                       p_replace);
      else
        perform public.site_cover_open(p_site => v_site, p_covered_by => null, p_until => now() + interval '8 hours',
                                       p_note => coalesce(v_note, 'El relevo no llegó.'), p_post => p_post,
                                       p_replace => p_replace);
      end if;
    end if;
    -- El tramo del puesto (uno abierto a la vez) pasa a quien va ahora, salvo que quien lo tenía SIGA en camino: en un
    -- puesto de varios guardas van los dos y el tramo se queda a nombre del primero (a nadie se le quita en silencio).
    if not (v_open.kind = 'supervisor'
            and exists (select 1 from private.post_on_way(v_site, p_post) w where w.user_id = v_open.covering_id)) then
      update public.shift_coverages set ended_at = greatest(now(), started_at), decided_by = v_uid, decided_at = now()
       where id = v_open.id;
      insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                          missing_guard_id, missing_shift_id, started_at, decided_by, decided_at, note)
      values (v_company, v_site, p_post, v_open.shift_id, v_uid, 'supervisor', v_open.missing_guard_id,
              v_open.missing_shift_id, now(), v_uid, now(), v_note);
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
-- on_way = a quién habría que cambiar para mandar a otro (nada si queda lugar); going = TODOS los que van, para mostrarlos.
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
        -- Todos los que van a este puesto, primero el que mandaron antes (Isaac, 23 dic: con dos yendo se ven los dos).
        'going', coalesce((select jsonb_agg(jsonb_build_object('name', o.name, 'late', o.late, 'eta', o.eta) order by e.happened_at, e.id)
                             from private.post_on_way(p_site, sp.id) o join public.shift_events e on e.id = o.event_id), '[]'::jsonb),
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
  perform private.cover_lock(p_site);
  select o.shift_id into v_id from private.cover_to_replace(p_site, v_post) o where o.user_id is distinct from v_who;
  if v_id is not null then
    perform private.shift_cover_do(v_id, p_covered_by, null, p_note, true, p_eta, p_replace);
    -- La hora "hasta" que se pidió vale también en un cambio: el turno de cobertura de quien iba se alarga hasta ahí.
    -- (Si quien iba cubría el turno de un guarda, la cobertura es de ese turno y termina con él: la lista lo dice antes
    -- de guardar, [covers_until], y si se acaba sin que nadie llegue la alerta vuelve a rojo, private.cover_alert_sync.)
    begin
      update public.shifts t set ends_at = v_until
       where t.id = v_id and coalesce(t.notes, '') like 'Cobertura:%' and t.ends_at < v_until;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno antes de esa hora. Elija una hora más temprana u otra persona.' using errcode = '22023';
    end;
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
      select jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'on_way', private.post_on_way_json(p_site, q.id),
                                          -- Si mandar a alguien cae en el turno de un guarda que otra persona ya iba a
                                          -- cubrir, la cobertura dura lo que ese turno: la ventana lo dice y no ofrece
                                          -- elegir otra hora.
                                          'covers_until', (select t.ends_at from private.cover_to_replace(p_site, q.id) o
                                                             join public.shifts t on t.id = o.shift_id
                                                            where coalesce(t.notes, '') not like 'Cobertura:%'))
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

-- ───────────── La llegada de quien cubre: una sola dueña, que también puede llamar el reloj ─────────────
-- Lo que le pasa a la alerta cuando quien cubre marca "Llegué" (queda "Cubierto, por decidir") vivía dentro del disparador
-- de la llegada y solo miraba a la persona anotada en la alerta EN ESE INSTANTE. Si justo entonces otra persona avisaba
-- "No puedo llegar" (puesto de dos guardas), la alerta pasaba a mostrar a quien ya había llegado y se quedaba "en camino"
-- para siempre. Mismo cuerpo que en 20261222223700, ahora en una función que recibe la llegada: la llama el disparador
-- y también private.cover_alert_sync cuando encuentra una alerta "en camino" cuya persona anotada ya llegó.
CREATE OR REPLACE FUNCTION private.cover_arrived_apply(p_arrival uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  n public.shift_events%rowtype;
  r record;
  sh public.shifts%rowtype;
  v_hm text;
  v_absent uuid;
  v_aname text;
  v_open uuid[];
  u uuid;
begin
  select * into n from public.shift_events e where e.id = p_arrival and e.event = 'cover_arrived';
  if n.id is null then return; end if;
  v_hm := private.hora(n.company_id, coalesce(n.happened_at, now()));
  select * into sh from public.shifts where id = n.shift_id;
  -- Un turno de cobertura creado al vuelo no tiene guarda ausente que juzgar.
  v_absent := case when sh.id is not null and coalesce(sh.notes, '') not like 'Cobertura:%'
                        and sh.guard_id is distinct from n.actor_id then sh.guard_id end;
  select full_name into v_aname from public.profiles where id = v_absent;
  v_open := array(select a.id from public.alerts a
                   where a.cover_event = n.ref_id and a.cover_state in ('en_camino', 'tarde')
                     and a.resolved_at is null and a.case_state = 'open');
  for r in
    update public.alerts a
       set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
           escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
           escalated_auto = coalesce(a.escalated_auto, true),
           guard_id = coalesce(v_absent, a.guard_id),
           suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
           review_pending = case when v_absent is not null then true else a.review_pending end
     where a.cover_event = n.ref_id and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
       and a.case_state <> 'closed'
    returning a.id, a.company_id, a.site_id, a.post_id, a.title, a.cover_name, a.guard_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
            'Cubierto: ' || coalesce(r.cover_name, 'quien cubría') || ' llegó al sitio a las ' || v_hm
            || case when n.via = 'qr' then ' (escaneó el QR de la entrada)' when n.via = 'manual' then ' (lo marcó en la app, sin GPS)' else ' (GPS dentro del sitio)' end || '. La emergencia está resuelta.');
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
  perform private.cover_fills_post(n.ref_id);
  return;
exception when others then
  raise warning 'cover_arrived_apply: %', sqlerrm;
  return;
end $function$
;
revoke all on function private.cover_arrived_apply(uuid) from public, anon, authenticated;

create or replace function private.cover_arrived_alerts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.cover_arrived_apply(new.id);
  return null;
end $$;

-- ───────────── La alerta del puesto se calcula de quienes van en camino (23 dic, 4.ª vuelta del revisor) ─────────────
-- Causa de las fallas de la 3.ª y la 4.ª vuelta: "quién va en camino" se guardaba en tres lugares que no contaban igual.
-- Un turno admite una cobertura, el puesto puede pedir dos guardas y la alerta recordaba a UNA persona (cover_event).
-- Cada función miraba el suyo: la alerta quedaba amarilla "en camino: Juan" con nadie yendo (su turno terminó, lo
-- cancelaron, el envío nació anulado) y un "No puedo llegar" de quien no era el anotado no sonaba ni quedaba en el caso.
-- Corrección: quién va lo dice SOLO private.post_on_way. La persona anotada en la alerta es un dato para mostrar, y la
-- pone al día una sola función, esta, que lee de ahí.

-- Las alertas de un puesto que dicen "alguien va a cubrir" (en camino o con la hora vencida) y siguen pidiendo guarda.
create or replace function private.cover_alert_rows(p_site uuid, p_post uuid) returns setof public.alerts
language sql stable security definer set search_path = '' as $$
  select a.* from public.alerts a
   where a.site_id = p_site and a.source in ('relief', 'late_start') and a.resolved_at is null and a.case_state <> 'closed'
     and a.cover_state in ('en_camino', 'tarde')
     -- Un sitio de un solo puesto: el turno o la alerta pueden no decir cuál (misma regla que private.cover_alerts).
     and (a.post_id is not distinct from p_post
          or (a.post_id is null or p_post is null)
             and (select count(*) from public.site_posts x where x.site_id = p_site and x.active) <= 1)
     and not private.alert_cause_over(a)
$$;
revoke all on function private.cover_alert_rows(uuid, uuid) from public, anon, authenticated;

-- Cuando deja de ir quien iba, qué se dice del puesto y qué hay que hacer. Esta regla NO decide quién está: lo lee de quien
-- ya lo sabe (private.post_guards = quién cuenta como presente; es lo mismo que mira private.post_empty del PR 216, y al
-- unirlos esta función puede preguntarle a ella). R19: el texto dice lo que pasó. Son tres hechos distintos:
--   · nadie en el puesto                                   → "El puesto sigue sin guarda";
--   · alguien sigue ahí con su turno ya terminado           → "… sigue en el puesto y su relevo no ha llegado";
--   · alguien está ahí en su propio turno (puesto de 2 o más, o quien llegó a cubrir) y el puesto pide más gente
--                                                           → "… está en el puesto y falta otro guarda".
-- Antes decía siempre "sin guarda", y después "su relevo no ha llegado" con que hubiera alguien: en un puesto de dos, del
-- guarda que está en su turno (termina en 5 horas) decía que esperaba a un relevo que no existe.
-- Cuántos pide el puesto: guards_on_duty (R6). Quien sigue ahí pasado de su hora no ocupa lugar: hay que relevarlo.
create or replace function private.cover_gap_text(p_post uuid) returns text
language sql stable security definer set search_path = '' as $$
  with g as (
    select coalesce(p.full_name, 'El guarda') as name, coalesce(x.ends_at <= now(), false) as stayed
      from private.post_guards(p_post) x left join public.profiles p on p.id = x.guard_id
     where x.counts
  ), q as (
    select string_agg(g.name, ', ' order by g.name) filter (where g.stayed) as stayed, count(*) filter (where g.stayed) as n_stayed,
           string_agg(g.name, ', ' order by g.name) filter (where not g.stayed) as here, count(*) filter (where not g.stayed) as n_here,
           greatest(coalesce((select sp.guards_on_duty from public.site_posts sp where sp.id = p_post), 1), 1) as need
      from g
  )
  select case
    when p_post is null then 'Falta quien cubra el puesto. Mande a otra persona.'
    when q.n_stayed > 0 then
      q.stayed || case when q.n_stayed > 1 then ' siguen en el puesto y su relevo no ha llegado' else ' sigue en el puesto y su relevo no ha llegado' end
      || coalesce('; ' || q.here || case when q.n_here > 1 then ' están en su turno' else ' está en su turno' end, '')
      || '. Mande a otra persona.'
    when q.n_here > 0 and q.n_here < q.need then
      q.here || case when q.n_here > 1 then ' están en el puesto y ' else ' está en el puesto y ' end
      || case when q.need - q.n_here > 1 then 'faltan ' || (q.need - q.n_here) || ' guardas' else 'falta otro guarda' end
      || '. Mande a otra persona.'
    when q.n_here > 0 then
      q.here || case when q.n_here > 1 then ' están en el puesto' else ' está en el puesto' end
      || '. Revise el caso antes de mandar a otra persona.'
    else 'El puesto sigue sin guarda. Mande a otra persona.' end
    from q
$$;
revoke all on function private.cover_gap_text(uuid) from public, anon, authenticated;

-- DUEÑA de "qué dice la alerta del puesto sobre quién va en camino". Regla:
--   · va alguien a tiempo                      → amarilla "en camino", mostrando a esa persona;
--   · solo quedan quienes ya no llegaron a su hora → roja (si la anotada es esa persona, la sube private.cover_arrival_tick
--     con su aviso de siempre; si era otra, vuelve a rojo aquí);
--   · ya no va nadie y nadie llegó             → vuelve a rojo y suena: hay que mandar a otra persona;
--   · ya no va nadie y el puesto ya no pide guarda a esta hora (private.post_needs_guard, R19) → deja de decir "en
--     camino", sin sonar y con nota: queda para que una persona la cierre.
-- SIEMPRE bajo el candado del sitio (private.cover_lock) y releyendo cada alerta después de tenerla: mientras esperaba,
-- un guarda pudo recibir el puesto y dejarla en "Cubierto"; con la copia de antes, el reloj pisaba ese "Cubierto" con
-- una roja que nadie corregía.
-- [p_note] = lo que acaba de pasar ("Pedro avisó que no puede llegar: …"): queda escrito en el caso y suena aunque
-- otra persona siga en camino. La llaman "No puedo llegar" y el reloj de cada minuto (private.cover_alert_tick), que
-- alcanza lo que nadie toca: el turno que cubría terminó o lo cancelaron.
-- Devuelve a cuántas alertas les sonó.
create or replace function private.cover_alert_sync(p_site uuid, p_post uuid, p_note text default null, p_title text default null,
                                                    p_actor uuid default null, p_actor_name text default null,
                                                    p_actor_role text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  w record;
  v_n int := 0;
  v_red boolean;
  v_up boolean;
  v_text text;
  v_arr uuid;
  v_id uuid;
  v_post uuid;
begin
  perform private.cover_lock(p_site);
  for v_id in select x.id from private.cover_alert_rows(p_site, p_post) x order by x.created_at, x.id loop
    -- Tomarla y volver a leerla, en ese orden: lo que vale es cómo está AHORA.
    perform 1 from public.alerts z where z.id = v_id for update;
    select x.* into a from private.cover_alert_rows(p_site, p_post) x where x.id = v_id;
    continue when not found;
    v_post := coalesce(a.post_id, p_post, (select min(x.id::text)::uuid from public.site_posts x where x.site_id = p_site and x.active
                                            having count(*) = 1));
    -- Quien está anotado ya llegó y sigue cubriendo: esa alerta ya no es de "en camino". Normalmente la pasa a
    -- "Cubierto" su llegada; si la llegada y otro cambio se cruzaron, se le aplica aquí la misma regla de la llegada.
    select ar.id into v_arr from public.shift_events ar
     where ar.event = 'cover_arrived' and ar.ref_id = a.cover_event and private.cover_open(a.cover_event) limit 1;
    if v_arr is not null then
      perform private.cover_arrived_apply(v_arr);
      continue;
    end if;
    -- Quién va: primero quien va a tiempo; entre iguales, el último que mandaron.
    select q.* into w
      from (select o.*, row_number() over () as n from private.post_on_way(p_site, coalesce(a.post_id, p_post)) o) q
     order by q.late, q.n limit 1;
    if w.event_id is not null and not w.late then
      continue when p_note is null and a.cover_state = 'en_camino' and a.cover_event is not distinct from w.event_id;
      v_red := false;
      v_text := coalesce(p_note || '. ', '') || 'Sigue en camino ' || coalesce(w.name, 'otra persona') || '.';
    elsif w.event_id is not null then
      -- La anotada es justo quien no llegó a su hora: la sube el reloj de llegadas, con su aviso al administrador.
      continue when p_note is null and a.cover_event is not distinct from w.event_id;
      v_red := true;
      v_text := 'Vuelve a rojo: ' || coalesce(p_note, 'ya nadie va en camino a tiempo a cubrir este puesto') || '. '
                || coalesce(w.name, 'Quien iba') || ' tampoco ha llegado a su hora. Hay que mandar a otra persona.';
    elsif v_post is not null and not private.post_needs_guard(v_post) then
      -- R19: a esta hora el puesto ya no pide guarda. No hay a quién mandar: no vuelve a rojo ni suena.
      continue when a.cover_state = 'tarde' and p_note is null;
      update public.alerts z set cover_state = case when a.cover_state = 'en_camino' then null else z.cover_state end
       where z.id = a.id;
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, p_actor, coalesce(p_actor_name, 'Sistema'), coalesce(p_actor_role, 'system'), 'timeline',
              left(coalesce(p_note, 'La cobertura de ' || coalesce(a.cover_name, 'quien iba') || ' terminó sin que llegara')
                   || '. Ya nadie va en camino. A esta hora el puesto ya no pide guarda: no se manda a nadie más. Queda para que la administración la revise y la cierre.', 600));
      continue;
    else
      continue when p_note is null and a.cover_state = 'tarde';
      v_red := true;
      v_text := 'Vuelve a rojo: ' || coalesce(p_note, 'ya nadie va en camino a cubrir este puesto (la cobertura de '
                || coalesce(a.cover_name, 'quien iba') || ' terminó sin que llegara)')
                || '. ' || private.cover_gap_text(v_post);
    end if;
    -- A QUIÉN LE SUENA (Isaac, 23 dic, único lugar donde se decide): cuando alguien que iba deja de ir sin llegar
    -- —avisó "No puedo llegar", terminó o cancelaron el turno que cubría— suena de inmediato y a la vez a los
    -- supervisores del sitio, a monitoreo y a la administración: el caso pasa al administrador ahí mismo, igual que
    -- cuando no llega a su hora (private.cover_arrival_tick). También si otra persona sigue en camino. Sin esto, la roja
    -- se quedaba con los supervisores para siempre: ya tenía una primera respuesta ("va en camino") y la escalera de
    -- "nadie respondió" (private.case_escalate_tick) no la volvía a mirar.
    v_up := (v_red or p_note is not null) and a.case_state = 'open';
    update public.alerts z
       set severity = case when v_red then 'red' else 'yellow' end,
           cover_state = case when v_red then 'tarde' else 'en_camino' end,
           cover_event = coalesce(w.event_id, z.cover_event), cover_shift = coalesce(w.shift_id, z.cover_shift),
           cover_by = coalesce(w.user_id, z.cover_by), cover_name = coalesce(w.name, z.cover_name),
           cover_eta = case when w.event_id is not null then w.eta else z.cover_eta end,
           case_state = case when v_up then 'escalated' else z.case_state end,
           escalated_at = case when v_up then coalesce(z.escalated_at, now()) else z.escalated_at end,
           escalated_name = case when v_up then coalesce(z.escalated_name, 'Sistema') else z.escalated_name end,
           escalated_auto = case when v_up then coalesce(z.escalated_auto, true) else z.escalated_auto end
     where z.id = a.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, p_actor, coalesce(p_actor_name, 'Sistema'), coalesce(p_actor_role, 'system'),
            'timeline', left(v_text, 600));
    if v_up then
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system',
              left('Pasó solo al administrador y a monitoreo: ' || coalesce(p_note, 'ya nadie va en camino a cubrir el puesto') || '.', 600));
    end if;
    -- Solo se puso al día a quién se muestra (sigue yendo alguien y nadie avisó nada): no suena.
    continue when not v_red and p_note is null;
    perform private.alert_ring(a.id,
      coalesce(p_title, '🔴 Ya nadie va en camino a cubrir'),
      case when v_red then private.cover_gap_text(v_post)
           else 'Sigue en camino ' || coalesce(w.name, 'otra persona') || '. Si al puesto le falta otro guarda, mande a alguien más.' end);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.cover_alert_sync(uuid, uuid, text, text, uuid, text, text) from public, anon, authenticated;

-- El reloj de la regla: cada minuto pone al día las alertas que dicen "en camino" y le avisa a quien iba y dejó de
-- contar sin que nadie se lo dijera (el turno que cubría terminó o lo cancelaron antes de que marcara su llegada).
-- Cada sitio y cada aviso van en su propio bloque: si uno falla, se deshace solo ese, queda anotado
-- (private.server_error) y los demás siguen. Un fallo en un sitio no puede callar a todas las empresas.
create or replace function private.cover_alert_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select distinct a.site_id, a.post_id from public.alerts a
     where a.cover_state = 'en_camino' and a.source in ('relief', 'late_start') and a.resolved_at is null and a.case_state <> 'closed'
     order by a.site_id, a.post_id
  loop
    begin
      -- Alguien está tocando ese sitio ahora mismo: se mira en el minuto siguiente.
      continue when not private.cover_lock(r.site_id, false);
      v_n := v_n + private.cover_alert_sync(r.site_id, r.post_id);
    exception when others then
      perform private.server_error('cover_alert_tick', 'sitio ' || r.site_id::text || ': ' || sqlerrm);
    end;
  end loop;
  for r in
    select e.id, e.company_id, e.site_id, e.shift_id, e.covered_by, st.name as site_name
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and (sh.cancelled or sh.ends_at <= now())
      join public.sites st on st.id = e.site_id
     where e.event = 'covered' and e.needs_arrival and e.happened_at > now() - interval '24 hours'
       and not exists (select 1 from public.shift_events ar where ar.event = 'cover_arrived' and ar.ref_id = e.id)
       and private.cover_open(e.id)
  loop
    begin
      perform private.push_enqueue(r.covered_by, r.company_id, 'alert',
        '✋ Su ida a cubrir ' || r.site_name || ' ya no cuenta',
        'El turno que iba a cubrir terminó o fue cancelado antes de que marcara su llegada. Llame a su supervisor antes de seguir.',
        'cover_lapsed:' || r.id::text, jsonb_build_object('site_id', r.site_id, 'shift_id', r.shift_id), interval '12 hours');
    exception when others then
      perform private.server_error('cover_alert_tick', 'aviso de sitio ' || r.site_id::text || ': ' || sqlerrm);
    end;
  end loop;
  return v_n;
end $$;
revoke all on function private.cover_alert_tick() from public, anon, authenticated;

-- UN SOLO RELOJ para "quien iba a cubrir": el de siempre (tarea 'cover-arrival', cada minuto, private.cover_arrival_tick).
-- Primero mira quién no llegó a su hora y después llama a private.cover_alert_tick. No hay una tarea nueva: dos tareas
-- que arrancan en el mismo segundo y toman las mismas alertas en distinto orden se quedaban esperando una a la otra, y
-- cuando perdía esta, la roja "no ha llegado" de todas las empresas salía un minuto tarde.
-- Igual que private.cover_arrival_tick vigente (20261222011900) salvo tres cosas, marcadas con (PR 213):
--   · toma el candado del sitio antes de tocar sus alertas (el mismo de cubrir, cambiar y "No puedo llegar"), sin
--     esperar: si alguien está tocando ese sitio en ese instante, lo mira en el minuto siguiente;
--   · con el candado en la mano vuelve a mirar que esa persona siga yendo sin haber llegado;
--   · al final pone al día las alertas "en camino";
--   · cada cobertura va en su propio bloque, y las dos mitades (quién no llegó / poner al día) también: lo que falla se
--     deshace solo, queda anotado (private.server_error) y lo demás sigue. Con todo en un solo bloque, un error en un
--     sitio dejaba sin avisar "no ha llegado" a todas las empresas, cada minuto, mientras durara el error.
create or replace function private.cover_arrival_tick() returns int
language plpgsql security definer set search_path = '' as $$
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
  -- (PR 213) Primera mitad: quién no llegó a su hora.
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
         and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id
                          and e2.happened_at > e.happened_at)
         and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
       order by e.site_id, e.id  -- (PR 213)
       limit 50
    loop
      begin  -- (PR 213) esta cobertura, sola
        -- (PR 213) El candado del sitio y, ya con él, volver a mirar: entre la lectura y el candado pudo llegar o lo pudieron cambiar.
        continue when not private.cover_lock(r.site_id, false);
        continue when not private.cover_open(r.ev)
                   or exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = r.ev);
        v_hm := private.hora(r.company_id, r.happened_at);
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
               and not private.alert_cause_over(a)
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
      exception when others then
        perform private.server_error('cover_arrival_tick', 'sitio ' || r.site_id::text || ': ' || sqlerrm);
      end;
    end loop;
  exception when others then
    perform private.server_error('cover_arrival_tick', sqlerrm);
  end;
  -- (PR 213) Lo que nadie toca: el turno que alguien iba a cubrir terminó o lo cancelaron.
  begin
    v_n := v_n + private.cover_alert_tick();
  exception when others then
    perform private.server_error('cover_arrival_tick', 'poner al día: ' || sqlerrm);
  end;
  return v_n;
end $$;
revoke all on function private.cover_arrival_tick() from public, anon, authenticated;
-- La tarea 'cover-arrival' existe desde el 4 dic; aquí solo se asegura (una base nueva o de pruebas puede no tenerla).
select cron.schedule('cover-arrival', '* * * * *', 'select private.cover_arrival_tick()')
 where not exists (select 1 from cron.job where jobname = 'cover-arrival');

-- La llegada de quien cubre también cambia quién va: toma el mismo candado, primero, y decide con él en la mano. Idéntica
-- a la vigente (20261222223700, llegada con QR) salvo esas líneas, marcadas con (PR 213). Devuelve false si no marcó nada. Sin eso tomaba la alerta y después el turno,
-- al revés que un cambio o un "No puedo llegar", y cruzadas en el mismo instante una de las dos moría con "deadlock".
create or replace function private.cover_arrive_do(p_user uuid, p_shift uuid, p_event uuid, p_dist real, p_auto boolean, p_by_phone boolean, p_at timestamp with time zone DEFAULT now(), p_entry text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_role text;
  v_id uuid;
  v_hm text;
  -- Cómo se marcó, cuando no hay una ubicación que lo pruebe.
  v_how text := case p_entry when 'qr' then 'con el QR de la entrada' when 'no_qr' then 'sin leer el QR de la entrada' else 'con el botón, sin GPS' end;
  r record;
begin
  -- (PR 213) El candado del sitio, antes que nada, y ya con él volver a mirar que esa cobertura siga en pie: mientras
  -- esperaba, a esta persona la pudieron cambiar por otra o pudo avisar "No puedo llegar". Sin esto quedaba contada en
  -- el puesto junto a la nueva en camino, y el caso se cerraba solo.
  perform private.cover_lock((select s.site_id from public.shifts s where s.id = p_shift));
  if not private.cover_open(p_event) then
    return false;
  end if;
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

  v_id := private.shift_apply(p_shift, 'cover_arrived', case when p_dist is not null then 'app' when p_entry = 'qr' then 'qr' else 'manual' end, p_at, p_user,
    case when p_dist is null then 'Llegó al sitio (' || v_how || ').' else 'Llegó al sitio, a ' || round(p_dist) || ' m del punto' || case when p_auto then ' (lo marcó su teléfono al entrar)' else '' end || '.' end, null, p_event, null, null, v_name, v_role, null, p_event);
  if v_id is null then
    return false;
  end if;
  v_hm := private.hora(v_site.company_id, p_at);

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
          v_site.name || ' · llegó a cubrir a las ' || v_hm || coalesce(' a ' || round(p_dist) || ' m', ' (' || v_how || ')'));
  perform private.cover_notify(v_id, v_site.company_id, 'arrive',
    '✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name,
    'Llegó al sitio a las ' || v_hm || coalesce(' (a ' || round(p_dist) || ' m del punto)', ' (' || v_how || ')') || '. El puesto está cubierto.',
    v_site.id, p_shift, p_user);
  return true;
end $function$;

-- "Llegué al sitio" de la persona. Idéntica a la vigente (20261223041900) salvo el bloque marcado con (PR 213): toma el
-- candado del sitio antes de leer quién cubre. Antes leía, esperaba y decidía con lo leído: si en ese instante la
-- cambiaban por otra, su llegada se marcaba igual. Ahora un cruce se resuelve como si hubiera pasado en orden: o llegó
-- antes (y el cambio ya la encuentra en el puesto) o llegó después y lee "Usted no está cubriendo este turno." (o, si
-- escaneó el QR de la entrada, queda anotado para la administración, como siempre).
CREATE OR REPLACE FUNCTION public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision, p_accuracy_m real DEFAULT NULL::real, p_is_mocked boolean DEFAULT NULL::boolean, p_ticket text DEFAULT NULL::text, p_entry jsonb DEFAULT NULL::jsonb, p_clock jsonb DEFAULT NULL::jsonb)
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
  v_entry text;            -- cómo entró con el QR de la entrada (null = aquí no aplica)
  v_tap timestamptz := (p_entry ->> 'at')::timestamptz;
  v_at timestamptz;
  v_sure boolean;          -- ¿esa hora es de fiar? (private.entry_at)
  v_eid uuid := coalesce((p_entry ->> 'id')::uuid, gen_random_uuid());
  v_photo text;
  v_scanned boolean;       -- marcó en la entrada (con el QR o con "No puedo leer el QR"): ese hecho se guarda aunque ya no cuente
  v_late text;             -- por qué ya no cuenta
  v_first uuid;            -- su cobertura, si había llegado antes de que mandaran a otro
  v_ask boolean := coalesce((p_entry ->> 'ask')::boolean, false);  -- la app pregunta primero: ¿basta el GPS o hay que escanear?
  v_app boolean := exists (select 1 from private.panic_tickets k where k.guard_id = v_uid and k.issued_at > now() - interval '30 days'
                              and k.token_hash = encode(extensions.digest(coalesce(p_ticket, ''), 'sha256'), 'hex'));
  v_key_msg constant text := 'La llegada no se marcó: no se pudo comprobar este teléfono. Revise su conexión y toque otra vez.';
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- (PR 213) El candado del sitio ANTES de leer quién cubre: todo lo que se decide abajo (¿sigue yendo esta persona?, ¿la
  -- cambiaron?, ¿ya terminó?) se decide con él en la mano. Solo lo toma quien alguna vez fue mandado a este turno; a los
  -- demás se les rechaza abajo igual, sin hacer esperar a nadie.
  if exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
    perform private.cover_lock(sh.site_id);
  end if;
  select e.* into cov from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
  -- El mismo envío otra vez (se cortó la señal antes de la respuesta): ya está anotado, solo falta su foto.
  if exists (select 1 from private.site_entry_scans x where x.id = v_eid and x.user_id = v_uid) then
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', (select x.photo_path from private.site_entry_scans x where x.id = v_eid));
  end if;
  -- Mandó una llave que ya no vale (venció o es de otra vez): que pida otra, antes de decidir si su llegada cuenta. Sin llave nadie notaría que
  -- el teléfono calló, y por eso no puede ganarle a quien mandaron después (R18).
  if p_ticket is not null and not v_app and private.cover_arrival_due(v_uid, p_shift) then
    return jsonb_build_object('ok', false, 'need_key', true, 'message', v_key_msg);
  end if;
  select t.at, t.sure into v_at, v_sure
    from private.entry_at(v_tap, p_clock, (select max(e.happened_at) from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid)) t;
  v_scanned := p_entry is not null and not v_ask and not coalesce(p_is_mocked, false) and not coalesce((p_entry ->> 'mocked')::boolean, false)
               and private.entry_mode(v_site.id, p_entry, v_at) in ('qr', 'no_qr');
  v_photo := case when coalesce((p_entry ->> 'photo')::boolean, false) then v_site.company_id::text || '/' || v_site.id::text || '/' || v_eid::text || '.jpg' end;

  -- Sin la llave del teléfono nadie sabría si se va (R17), y con una hora que no se puede comprobar no se sabe quién llegó primero.
  if v_scanned and v_app and v_sure and cov.covered_by is distinct from v_uid then
    v_first := private.cover_was_first(v_uid, p_shift, v_at);
  end if;

  -- Escaneó sin internet y, antes de que entrara el aviso, mandaron a otro, la cobertura terminó o cancelaron el turno.
  if v_first is not null then
    null;  -- ya estaba ahí: sigue cubriendo
  elsif cov.covered_by is distinct from v_uid or exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id) then
    if not v_scanned or not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
      raise exception 'Usted no está cubriendo este turno.' using errcode = '42501';
    end if;
    v_late := case when sh.cancelled then 'el turno ya estaba cancelado'
                   when cov.covered_by <> v_uid and not exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id)
                     then 'ya cubría ' || coalesce(cov.covered_by_name, 'otra persona')
                   else 'la cobertura ya había terminado' end;
  elsif exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id) then
    -- El GPS lo marcó antes de que entrara el escaneo: la hora en que escaneó también se guarda.
    if v_scanned then
      perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure);
    end if;
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', case when v_scanned then v_photo end);
  elsif sh.cancelled then
    if not v_scanned then
      raise exception 'La administración canceló este turno: ya no hay que cubrirlo.' using errcode = '22023';
    end if;
    -- No cuenta aunque haya escaneado antes de la cancelación (Isaac, 22 dic): queda anotada con su hora.
    v_late := 'el turno ya estaba cancelado';
  elsif v_scanned and p_ticket is not null and not v_app then
    v_late := 'el turno había terminado hace más de un día';
  end if;
  if v_late is not null then
    select full_name into v_name from public.profiles where id = v_uid;
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure, v_late);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
           coalesce(v_name, 'Quien cubría') || ' marcó su llegada en la entrada a las ' || private.hora(v_site.company_id, v_at)
           || '. Su aviso entró a las ' || private.hora(v_site.company_id, now()) || ', cuando ' || v_late || '.'
      from public.alerts a
     where a.case_state <> 'closed' and (a.shift_id = p_shift and a.title = 'Dijo que cubría y no ha llegado'
           or a.cover_event in (select e.id from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift));
    return jsonb_build_object('ok', true, 'late', true, 'photo_path', v_photo,
      'message', 'Su llegada de las ' || private.hora(v_site.company_id, v_at) || ' quedó registrada para la administración, pero ' || v_late || ': usted no está cubriendo el puesto.');
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(v_site.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, v_site.lat, v_site.lng);

  -- El turno terminó hace más de un día: ya no se le da otra llave (arriba), y sin ella no se marca.
  if p_ticket is not null and not v_app then
    return jsonb_build_object('ok', false, 'message', v_key_msg);
  end if;
  v_no_gps := private.site_without_gps(v_site.id);
  v_inside := private.site_fix_inside(v_site.id, v_dist, p_accuracy_m, p_is_mocked);
  if v_inside is null and private.site_uses_entry_qr(v_site.id) then
    if v_ask and v_app and not coalesce(p_is_mocked, false) then
      return jsonb_build_object('ok', false, 'need_qr', true,
        'h', (select md5(q.code) from private.site_entry_qr q where q.site_id = v_site.id and q.replaced_at is null));
    end if;
    v_entry := private.entry_mode(v_site.id, p_entry, v_at);
    if v_entry = 'bad' then
      perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid, 'Escaneó un QR que no es el de la entrada: no se aceptó.',
        null, null, null, null, v_name, v_role, null, cov.id);
      return jsonb_build_object('ok', false, 'bad_qr', true, 'message', 'Este QR no es el de la entrada de este sitio.');
    end if;
  end if;

  if v_no_gps and v_app and v_inside is null and not coalesce(p_is_mocked, false) and not coalesce((p_entry ->> 'mocked')::boolean, false) then
    v_dist := null;  -- marcó con el QR o con el botón: no hay una ubicación que lo pruebe
  elsif v_inside is null then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada ' || case when p_is_mocked or (p_entry ->> 'mocked')::boolean then 'con una ubicación falsa' when v_no_gps then 'fuera de la app del teléfono' else 'sin GPS' end || ': no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'message', case
      when p_is_mocked or (p_entry ->> 'mocked')::boolean then 'Su teléfono está dando una ubicación falsa. Quite la app que la cambia e intente de nuevo.'
      when v_no_gps then 'Este sitio trabaja sin GPS: marque la llegada desde la app del teléfono.'
      else 'La llegada no se marcó: su teléfono no logra ubicarlo y este sitio exige GPS. Encienda la ubicación, salga a cielo abierto y toque otra vez. Si ya está en el puesto y sigue fallando, llame a la administración.' end);
  elsif not v_inside then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'distance_m', round(v_dist), 'radius_m', v_radius,
      'message', 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.');
  end if;

  if v_first is not null then
    -- Desde aquí la llegada ya vale: lo que se comprueba arriba (llave, ubicación, QR) es igual para todos.
    v_first := private.cover_keep(v_first, cov.id, v_at);
    select * into cov from public.shift_events where id = v_first;
    cov.happened_at := v_at;  -- esa fila nace ahora; la llegada es la del escaneo
  end if;
  if not private.cover_arrive_do(v_uid, p_shift, cov.id, v_dist, false, v_app,
                                 case when p_entry ? 'at' then greatest(v_at, cov.happened_at) else now() end, v_entry) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  if v_entry is not null then
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', v_entry, greatest(v_at, cov.happened_at), v_photo, p_entry, v_tap, v_sure);
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now(),
    'photo_path', case when v_entry is not null then v_photo end);
end $function$;

-- La llegada que marca solo el teléfono al entrar al sitio. Idéntica a la vigente (20261222193700) salvo lo marcado.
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
      -- (PR 213) Solo "llegó" si de verdad quedó marcado: si en ese instante lo cambiaron por otra persona, no llegó
      -- (private.cover_arrive_do lo decide con el candado) y el latido sigue como si nada.
      if private.cover_arrive_do(p_user, k.shift_id, k.event_id, k.dist, true, p_by_phone) then
        return true;
      end if;
    end if;
  end loop;
  return false;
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
  perform private.cover_lock(e.site_id);
  if not private.cover_stand_down(e.id, v_text, 'app', v_at, v_uid, v_name, v_role) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  -- Si por no llegar a su hora ya tenía su propio caso ("Dijo que cubría y no ha llegado"), el motivo queda ahí también.
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline', left(v_text, 600)
    from public.alerts a
   where a.source = 'other' and a.source_id = md5('coverlate|' || e.id::text)::uuid and a.case_state <> 'closed';
  -- La alerta del puesto la pone al día su dueña con quienes siguen en camino: si ya no va nadie, vuelve a rojo; si va
  -- otra persona (puesto de varios guardas), sigue con ella. En los dos casos el motivo queda en el caso y suena a
  -- quienes les suena ese sitio. No importa a quién tenía anotado la alerta: eso es solo lo que se muestra.
  v_rang := private.cover_alert_sync(e.site_id, private.shift_post(e.shift_id), v_text,
              '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar: ' || v_why, v_uid, v_name, v_role) > 0;
  -- Si otra persona ya llegó y el caso está "Cubierto, por decidir", no suena nada, pero el aviso queda escrito en el caso:
  -- la administración ve ahí cómo se resolvió.
  if not v_rang then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline', left(v_text, 600)
      from public.alerts a
     where a.site_id = e.site_id and a.source in ('relief', 'late_start') and a.cover_state = 'cubierto'
       and a.resolved_at is null and a.case_state <> 'closed'
       and a.post_id is not distinct from private.shift_post(e.shift_id);
  end if;
  -- Quien lo mandó se entera siempre, aunque esa alerta no le suene (monitoreo, administración) o ya esté cerrada.
  if e.actor_id is distinct from v_uid
     and not (v_rang and exists (select 1 from private.cover_alert_rows(e.site_id, private.shift_post(e.shift_id)) a
                                  cross join lateral private.alert_ring_audience(a.id) u where u = e.actor_id)) then
    perform private.push_enqueue(e.actor_id, e.company_id, 'alert',
      '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar a ' || v_site.name,
      v_why || '. Si al puesto le sigue faltando guarda, mande a otra persona.',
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
  -- Esto también cambia quién va: mismo candado y mismo orden que mandar a alguien.
  perform private.cover_lock(m.site_id);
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
