-- R15 del contrato de turnos: el administrador cierra desde la web el turno de un guarda que se fue sin entregar.
--
-- Causa: un puesto solo se soltaba si el guarda entregaba, si llegaba el relevo, si se vencía (14 h o más y teléfono mudo)
-- o desactivando la cuenta. El administrador que SABÍA que el guarda se fue no tenía cómo decirlo.
-- Corrección estructural (una regla, un lugar):
--   1. private.duty_end es la única función que saca a UN guarda de su puesto sin entrega por decisión de una persona:
--      historial del puesto, bitácora, fin del turno, tramo de relevo y alerta. La usan la baja de la cuenta (antes tenía
--      su propia copia) y el cierre del administrador. No se finge una entrega: el guarda no entregó.
--   2. "¿Queda otro guarda?" se le pregunta a private.post_guards (dueña). La baja usaba post_occupants, que cuenta a
--      un guarda que se fue hace días y tapaba la roja "Puesto sin guarda".
--   3. private.relief_check no conocía a los sacados del puesto: decía "sigue en el puesto" de alguien que ya no lo tiene.
-- La falta NO se registra sola: queda un caso abierto y la decide el administrador.
-- Orden de publicación: esta migración funciona con la web y el APK anteriores; la web y el APK nuevos toleran no tenerla.

alter table public.post_holder_ends drop constraint if exists post_holder_ends_reason_check;
alter table public.post_holder_ends add constraint post_holder_ends_reason_check
  check (reason in ('displaced', 'deactivated', 'abandoned', 'admin_closed'));

-- ───────────────────────── El caso de una llave del puesto ─────────────────────────
-- Un aviso del puesto vive en su propia alerta o en el caso al que alert_one_case lo juntó (public.alert_merged).
create or replace function private.relief_case(p_key uuid)
returns public.alerts
language sql stable security definer set search_path = '' as $$
  select a from public.alerts a
   where (a.source = 'relief' and a.source_id = p_key)
      or a.id = (select m.case_alert from public.alert_merged m where m.source = 'relief' and m.source_id = p_key)
   limit 1
$$;
revoke all on function private.relief_case(uuid) from public, anon, authenticated;

create or replace function private.relief_case_open(a public.alerts)
returns boolean
language sql immutable set search_path = '' as $$
  select a.case_state <> 'closed' and a.reviewed_at is null and a.resolved_at is null
$$;
revoke all on function private.relief_case_open(public.alerts) from public, anon, authenticated;

-- ¿Este caso cuenta que un puesto quedó sin nadie? (nació así o se le juntó ese aviso)
create or replace function private.case_vacancy(a public.alerts)
returns boolean
language sql stable security definer set search_path = '' as $$
  select a.title = 'Puesto sin guarda'
      or exists (select 1 from public.alert_merged g where g.case_alert = a.id and g.source = 'relief' and g.title = 'Puesto sin guarda')
$$;
revoke all on function private.case_vacancy(public.alerts) from public, anon, authenticated;

-- ¿Este caso lleva la falta de un guarda al que el administrador le cerró el turno? Devuelve esa recepción.
create or replace function private.case_admin_closed(p_alert uuid, p_source text, p_source_id uuid, p_guard uuid)
returns uuid
language sql stable security definer set search_path = '' as $$
  select e.reception_id
    from public.post_holder_ends e
    cross join lateral (values (md5(e.reception_id::text || '|noentrego')::uuid), (md5(e.reception_id::text || '|left')::uuid),
                               (md5(e.reception_id::text || '|left2')::uuid)) k(key)
   where e.guard_id = p_guard and e.reason = 'admin_closed'
     and ((p_source = 'relief' and p_source_id = k.key)
          or exists (select 1 from public.alert_merged g where g.case_alert = p_alert and g.source = 'relief' and g.source_id = k.key))
   order by e.ended_at desc limit 1
$$;
revoke all on function private.case_admin_closed(uuid, text, uuid, uuid) from public, anon, authenticated;

-- ───────────────────────── La falta de quien se fue, en su propio caso ─────────────────────────
-- Se usa cuando la roja no es suya (queda otro guarda, o el caso del puesto es de quien no llegó). No suena ni pide ir al
-- sitio: nace "por decidir" y solo una persona la cierra. Devuelve 'closed' si una persona ya la había decidido.
create or replace function private.duty_fault_case(p_reception uuid)
returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  h record;
  v_key uuid := md5(p_reception::text || '|noentrego')::uuid;
  v_detail text;
  c public.alerts%rowtype;
begin
  select e.company_id, e.site_id, e.post_id, e.guard_id, e.note, sp.name as post, coalesce(p.full_name, 'El guarda') as guard into h
    from public.post_holder_ends e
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
end $$;
revoke all on function private.duty_fault_case(uuid) from public, anon, authenticated;

-- Lo urgente terminó y queda una falta por decidir: deja de sonar, pero no se perdona sola.
--   caso abierto                 → resuelto y "por decidir" (igual que la llegada tarde de quien no inició turno);
--   ya había subido al administrador → sigue siendo suyo, "Cubierto", igual que cuando llega quien cubre. Marcarlo resuelto lo
--                                  sacaría de su bandeja (alert_status) y la falta se perdería.
create or replace function private.fault_to_decide(p_alert uuid, p_note text, p_by text)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare a public.alerts%rowtype;
begin
  update public.alerts x
     set suggested_fault = coalesce(x.suggested_fault, 'off_site'), review_pending = true,
         resolved_at = case when x.case_state = 'escalated' then null else now() end,
         resolved_name = case when x.case_state = 'escalated' then null else 'Sistema' end,
         resolved_note = case when x.case_state = 'escalated' then null else p_note end,
         cover_state = case when x.case_state = 'escalated' then 'cubierto' else x.cover_state end,
         cover_name = case when x.case_state = 'escalated' then coalesce(p_by, x.cover_name) else x.cover_name end,
         severity = case when x.case_state = 'escalated' then 'yellow' else x.severity end
   where x.id = p_alert and private.relief_case_open(x)
     and not (x.cover_state is not distinct from 'cubierto' and x.review_pending)
  returning * into a;
  if a.id is null then return; end if;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when a.case_state = 'escalated' then 'timeline' else 'resolved' end,
          case when a.case_state = 'escalated' then p_note else 'Caso resuelto · ' || p_note end);
end $$;
revoke all on function private.fault_to_decide(uuid, text, text) from public, anon, authenticated;

-- ───────────────────────── La dueña: sacar a un guarda del puesto sin entrega ─────────────────────────
-- p_note = texto completo con el motivo (administrador, supervisor, monitoreo). p_log = texto de la bitácora del sitio, que
-- también leen los demás guardas: el que llama decide si lleva el motivo.
-- Devuelve null si esa recepción ya no tenía el puesto (idempotente); si no, {'empty': ¿quedó sin nadie?}.
create or replace function private.duty_end(p_reception uuid, p_reason text, p_actor uuid, p_at timestamptz, p_note text, p_log text)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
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
  c := private.relief_case(v_key);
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
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(v_name || ': ' || p_note, 600)),
           (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || coalesce(c.detail, c.title), 600));
    update public.alerts set title = v_title, detail = v_detail, post_id = coalesce(post_id, h.post_id) where id = c.id;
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
end $$;
revoke all on function private.duty_end(uuid, text, uuid, timestamptz, text, text) from public, anon, authenticated;

-- ───────────────────────── Alguien recibe o entrega ESTE puesto ─────────────────────────
-- Todo va por puesto (post_id): lo que pasa en el Portón nunca toca los casos de la Garita.
--   entrega          → se cierran los avisos de quien entrega (si el administrador ya le cerró el turno, solo se anota);
--   recepción        → el puesto tiene guarda: termina lo urgente de cualquier caso "Puesto sin guarda" de este puesto, sea cual
--                      sea su origen. Se cierra solo si no queda una falta por decidir (quien no llegó, o quien se fue y el
--                      administrador le cerró el turno): esa sigue esperando a una persona.
create or replace function private.shift_end_close()
returns trigger
language plpgsql security definer set search_path = '' as $$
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
       and case when new.kind = 'reception' and private.case_vacancy(x) then true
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
    elsif new.kind = 'reception' and (a.source = 'late_start' or a.review_pending or v_admin) then
      perform private.fault_to_decide(a.id, 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda. Falta decidir si fue falta.', v_who);
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = case when new.kind = 'delivery' then 'Resuelta: el guarda entregó el puesto.' else 'Resuelta: llegó el relevo.' end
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
end $$;
revoke all on function private.shift_end_close() from public, anon, authenticated;

-- ───────────────────────── Un caso por incidente y por PUESTO ─────────────────────────
-- El aviso de quien no inició turno nacía sin puesto, y sin puesto se juntaba con el caso de cualquier otro del sitio: al
-- llegar alguien a uno se apagaba la roja del otro. Ahora nace con su puesto.
-- Puesto de un turno: el del turno; si no lo dice, el que tiene asignado el guarda en ese sitio; si no, el único del sitio.
-- Null = no se sabe (varios puestos y nada dice cuál): no se adivina.
create or replace function private.shift_post(p_shift uuid)
returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(sh.post_id,
           (select sp.id from public.guard_sites gs join public.site_posts sp on sp.id = gs.post_id and sp.active and sp.site_id = sh.site_id
             where gs.guard_id = sh.guard_id and gs.site_id = sh.site_id and gs.active),
           (select (array_agg(sp.id))[1] from public.site_posts sp where sp.site_id = sh.site_id and sp.active having count(*) = 1))
    from public.shifts sh where sh.id = p_shift
$$;
revoke all on function private.shift_post(uuid) from public, anon, authenticated;

-- Idénticas a las vigentes salvo que el aviso lleva su puesto.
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
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
     order by x.company_id, x.id
  loop
    -- Cada turno va en su propio bloque: si lo matan por bloqueo se reintenta y no se pierde el aviso ni los demás.
    for v_try in 1..3 loop
      begin
        v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (sh.company_id, sh.site_id, private.shift_post(sh.id), sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
                'El guarda no ha iniciado su turno',
                sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                private.hora(sh.company_id, sh.starts_at) || ' y no ha iniciado turno.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
        if v_late >= 30 then
          insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
          values (sh.company_id, sh.site_id, private.shift_post(sh.id), sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
                  'El puesto sigue sin guarda (30 min)',
                  sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                  private.hora(sh.company_id, sh.starts_at) ||
                  '. Confirme si viene o mande a alguien.')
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
revoke all on function private.start_tick() from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.close_shift_absence(p_shift uuid, p_outcome text, p_note text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (sh.company_id, sh.site_id, private.shift_post(sh.id), sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
          'El guarda no ha iniciado su turno',
          v_site.name || ': ' || coalesce(v_gname, 'El guarda') || ' debía entrar a las ' ||
          private.hora(sh.company_id, sh.starts_at) || ' y no inició turno.')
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
end $function$;

-- Los que estén abiertos al publicar también reciben su puesto.
update public.alerts a set post_id = private.shift_post(sh.id)
  from public.shifts sh
 where a.source = 'late_start' and a.post_id is null and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
   and sh.site_id = a.site_id and sh.guard_id = a.guard_id
   and a.source_id in (md5(sh.id::text || '|late')::uuid, md5(sh.id::text || '|30')::uuid);

-- Idéntica a la vigente salvo a qué caso se junta: solo a uno del MISMO puesto. Si de uno de los dos no se sabe el puesto, solo
-- al del mismo guarda y origen (el "30 min" con su primer aviso): dos casos es mejor que apagar la alerta de otro puesto.
-- Y nunca a uno que ya está cubierto: lo suyo terminó; si el puesto se queda solo otra vez, es otro incidente.
CREATE OR REPLACE FUNCTION private.alert_one_case()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.alerts%rowtype;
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
   order by (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1;
  if not found then
    return new;
  end if;
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            left(new.title || coalesce(' · ' || new.detail, ''), 600));
    if new.severity = 'red' and m.severity <> 'red' then
      update public.alerts set severity = 'red', title = new.title where id = m.id;
      perform private.alert_ring(m.id, left('🔴 ' || new.title, 120), coalesce(new.detail, ''));
      perform private.alert_escalate_unreachable(m.id);
    end if;
  exception when others then
    perform private.server_error('alert_one_case', sqlerrm);
    return new;
  end;
  return null;
end $function$;

-- Quien no había iniciado llega: su aviso se resuelve, salvo que el caso también diga que su puesto quedó sin nadie y siga así
-- (inició turno pero no recibió, o recibió otro puesto). Se resolverá cuando alguien reciba ESE puesto (shift_end_close).
CREATE OR REPLACE FUNCTION private.late_start_close(p_guard uuid, p_site uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_n int := 0;
  v_note text := 'El guarda inició turno a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), p_at);
begin
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_note || '. Su puesto sigue sin nadie que lo haya recibido.'
    from public.alerts a
   where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site
     and a.resolved_at is null and a.case_state <> 'closed' and a.created_at > p_at - interval '24 hours' and a.created_at <= p_at
     and private.case_vacancy(a) and not exists (select 1 from private.post_guards(a.post_id) g where g.counts)
     and not exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.body like 'El guarda inició turno a las %');
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_note
     where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site
       and a.resolved_at is null and a.created_at > p_at - interval '24 hours' and a.created_at <= p_at
       and not (private.case_vacancy(a) and not exists (select 1 from private.post_guards(a.post_id) g where g.counts))
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

-- Idéntica a la vigente salvo que también espera a una persona la falta por decidir de un caso del puesto ('relief').
CREATE OR REPLACE FUNCTION private.alert_case_sync()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_close boolean := false;
begin
  if tg_op = 'INSERT' then
    if new.guard_id is not null and new.suggested_fault is null then
      new.suggested_fault := case
        when new.source = 'late_start' and new.severity = 'orange' then 'late'
        when new.source in ('photo', 'photo_gap') then 'photo_missing'
        when new.source = 'round' and new.title = 'Ronda escaneada fuera del sitio' then 'off_site'
        when new.source = 'round' and new.title = 'Escaneo de ronda sin ubicación' then null
        when new.source = 'round' then 'round_missed'
        else null end;
    end if;
    new.review_pending := new.suggested_fault is not null and new.reviewed_at is null and new.resolved_at is null;
    v_close := new.reviewed_at is not null and new.case_state <> 'closed';
  else
    if new.case_state <> 'closed' then
      -- Cierre por otro camino (la condición se corrigió, el relevo se decidió, etc.).
      if new.reviewed_at is not null and old.reviewed_at is null then
        v_close := true;
      elsif new.resolved_at is not null and old.resolved_at is null and new.resolved_by is null then
        -- "No ha iniciado su turno": el guarda llegó. La alerta ya no está activa, pero la llegada tarde
        -- queda "por revisar" hasta que el supervisor la confirme o la justifique.
        -- Igual la de quien se fue sin entregar y el administrador le cerró el turno: la decide una persona.
        v_close := not (new.source in ('late_start', 'relief') and new.review_pending);
      end if;
    end if;
  end if;
  if v_close then
    new.case_state := 'closed';
    new.case_outcome := 'justified';
    new.fault_type := null;
    new.case_note := left(coalesce(new.review_note, new.resolved_note, 'Cerrada automáticamente'), 300);
    new.closed_at := coalesce(new.reviewed_at, new.resolved_at, now());
    new.closed_by := new.reviewed_by;
    new.closed_name := case when new.reviewed_by is null then 'Sistema'
                            else (select p.full_name from public.profiles p where p.id = new.reviewed_by) end;
    new.closed_role := case when new.reviewed_by is null then 'system'
                            else coalesce((select case p.role::text when 'supervisor' then 'supervisor'
                                                                   when 'monitoreo' then 'monitor'
                                                                   when 'guard' then 'guard' else 'admin' end
                                             from public.profiles p where p.id = new.reviewed_by), 'admin') end;
    new.review_pending := false;
    new.resolved_at := coalesce(new.resolved_at, new.closed_at);
    if new.resolved_name is null then new.resolved_name := coalesce(new.closed_name, 'Sistema'); end if;
    new.reviewed_at := coalesce(new.reviewed_at, new.closed_at);
    new.review_outcome := coalesce(new.review_outcome, 'justified');
  end if;
  -- Regla única (2026-12-19): cerrado = cerrado en TODAS las columnas, también cuando alguien pone case_state = 'closed'
  -- directo (cierres de sistema). Antes quedaba resolved_at vacío y la app del guarda lo veía abierto.
  -- Solo al ENTRAR a cerrado (o nacer cerrado): los caminos que reabren limpiando fechas no se tocan aquí.
  if new.case_state = 'closed' and (tg_op = 'INSERT' or old.case_state is distinct from 'closed') then
    new.closed_at := coalesce(new.closed_at, now());
    new.resolved_at := coalesce(new.resolved_at, new.closed_at);
    if new.resolved_name is null then new.resolved_name := coalesce(new.closed_name, 'Sistema'); end if;
    if new.reviewed_at is null then
      new.reviewed_at := new.closed_at;
      new.review_outcome := coalesce(new.review_outcome, 'justified');
    end if;
    new.review_pending := false;
  end if;
  return new;
end $function$;

-- ───────────────────────── Un caso cubierto ya terminó: nada lo revive ─────────────────────────
-- Un caso que ya había subido al administrador queda "Cubierto" al llegar el relevo, abierto solo para decidir la falta. Ni el
-- plazo de quien lo tomó ni un "Voy a cubrir" de otro puesto lo devuelven a rojo. Si el puesto se queda solo otra vez, nace otro
-- caso (alert_one_case). Las dos son idénticas a las vigentes salvo esa condición.
CREATE OR REPLACE FUNCTION private.attend_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  u uuid;
  v_n int := 0;
  v_site text;
  v_body text;
  v_hm text;
  v_title text;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id, a.title, a.attend_state, a.attend_name, a.attend_eta,
           a.attend_since, a.attend_arrived_at, a.case_state
      from public.alerts a
     where a.attend_state in ('en_camino', 'tomada', 'en_sitio') and a.attend_eta <= now()
       and a.resolved_at is null and a.case_state <> 'closed'
       and a.cover_state is distinct from 'cubierto' -- el puesto ya tiene quien lo cubra: solo falta decidir
       and not private.alert_cause_over(a) -- la causa terminó: el plazo de quien la tomó no la sube
       and a.created_at > now() - interval '48 hours'
     order by a.attend_eta
     limit 100
     for update of a skip locked
  loop
    v_hm := private.hora(r.company_id, r.attend_eta);
    v_body := case r.attend_state
      when 'en_camino' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien iba') || ' dijo que llegaba a las ' || v_hm
                            || ' y no marcó "Llegué al sitio". Pasó al administrador y a monitoreo.'
      when 'en_sitio' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien llegó') || ' llegó al sitio y la alerta sigue sin resolverse a las '
                           || v_hm || '. Pasó al administrador y a monitoreo.'
      else 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien la tomó') || ' la tomó y nadie la resolvió antes de las '
           || v_hm || '. Pasó al administrador y a monitoreo.' end;
    update public.alerts
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null,
           case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true
     where id = r.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system', v_body);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated', v_body);
    if r.site_id is not null then
      insert into public.site_log (id, company_id, site_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), r.company_id, r.site_id, 'Sistema', 'Sistema', 'respuesta',
              left(r.title || ' · ' || v_body, 2000), now());
    end if;
    begin
      select s.name into v_site from public.sites s where s.id = r.site_id;
      v_title := '🔴 Vuelve a rojo: ' || left(r.title, 70);
      for u in select p.id from public.profiles p
                where p.company_id = r.company_id and p.active and p.role::text in ('company_admin', 'monitoreo') loop
        perform private.push_enqueue(u, r.company_id, 'alert', v_title,
          coalesce(v_site || ' · ', '') || v_body,
          'attend_late:' || r.id::text || ':' || u::text || ':' || extract(epoch from r.attend_since)::bigint::text,
          jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
      end loop;
    exception when others then
      raise warning 'attend_tick push: %', sqlerrm;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
revoke all on function private.attend_tick() from public, anon, authenticated;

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
     where a.site_id = sh.site_id and a.resolved_at is null and a.case_state <> 'closed'
       and a.cover_state is distinct from 'cubierto'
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
end $function$;
revoke all on function private.cover_link(uuid, uuid, timestamptz, text, boolean) from public, anon, authenticated;

-- ───────────────────────── Una falta por decidir no cambia de dueño ─────────────────────────
-- Al llegar quien cubre, el caso pasa a nombre del guarda ausente (cover_arrived_alerts, cover_release). Si ese caso llevaba la
-- falta de quien se fue, esa se queda en su propio caso.
create or replace function private.duty_fault_keep()
returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_reception uuid := private.case_admin_closed(new.id, new.source, new.source_id, old.guard_id);
begin
  if v_reception is not null then perform private.duty_fault_case(v_reception); end if;
  return null;
end $$;
revoke all on function private.duty_fault_keep() from public, anon, authenticated;
drop trigger if exists trg_duty_fault_keep on public.alerts;
create trigger trg_duty_fault_keep after update of guard_id on public.alerts
  for each row when (old.source = 'relief' and old.guard_id is distinct from new.guard_id and old.case_state <> 'closed')
  execute function private.duty_fault_keep();

-- ───────────────────────── La baja de la cuenta usa la dueña ─────────────────────────
create or replace function private.close_duty_on_deactivation(p_guard uuid, p_actor uuid, p_at timestamptz)
returns integer
language plpgsql volatile security definer set search_path = '' as $$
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
  for o in
    select l.id
      from (select distinct on (h.site_id) h.id, h.site_id, h.kind
              from public.post_handovers h
             where h.actor_id = p_guard and h.created_at > now() - interval '15 days' and h.kind in ('reception', 'delivery')
             order by h.site_id, h.created_at desc, h.id desc) l
     where l.kind = 'reception'
     order by l.site_id
  loop
    if private.duty_end(o.id, 'deactivated', p_actor, p_at, v_reason, v_reason) is not null then n := n + 1; end if;
  end loop;
  return n;
end $$;
revoke all on function private.close_duty_on_deactivation(uuid, uuid, timestamptz) from public, anon, authenticated;

-- ───────────────────────── El relevo ya no "ve" a quien fue sacado del puesto ─────────────────────────
-- Idéntica a la vigente salvo esa condición.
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
  select x.id, x.guard_id into n from public.shifts x
   where x.site_id = v_site and not x.cancelled and x.guard_id is distinct from l.actor_id
     and (x.post_id is null or x.post_id = p_post)
     and x.starts_at between s.ends_at - interval '3 hours' and s.ends_at + interval '3 hours'
   order by abs(extract(epoch from x.starts_at - s.ends_at)) limit 1;
  return query select l.actor_id, l.created_at, s.id, s.ends_at, n.guard_id, n.id;
end $function$;
revoke all on function private.relief_check(uuid) from public, anon, authenticated;

-- ───────────────────────── Lo que el administrador ve antes de confirmar ─────────────────────────
-- Null = ese guarda no tiene ningún puesto en ese sitio ahora.
create or replace function public.duty_close_preview(p_site uuid, p_guard uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_company uuid;
begin
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
             'reception_id', g.reception_id, 'post', sp.name, 'since', g.since,
             'last_beat_at', gp.last_beat_at, 'inside', gp.inside_site,
             'alone', not exists (select 1 from private.post_guards(sp.id) o where o.counts and o.guard_id <> g.guard_id))
      from public.site_posts sp
      cross join lateral private.post_guards(sp.id) g
      left join public.guard_presence gp on gp.guard_id = g.guard_id and gp.site_id = p_site and gp.last_beat_at >= g.since
     where sp.site_id = p_site and sp.active and g.guard_id = p_guard
     order by g.since desc limit 1);
end $$;
revoke all on function public.duty_close_preview(uuid, uuid) from public, anon;
grant execute on function public.duty_close_preview(uuid, uuid) to authenticated;

-- ───────────────────────── Cerrar ─────────────────────────
-- Se cierra ESA recepción (no "el guarda"): si mientras el administrador escribía el guarda entregó o volvió a recibir, no
-- se toca nada y se le dice. Repetir el toque no repite nada.
create or replace function public.duty_close_by_admin(p_reception uuid, p_reason text)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  h public.post_handovers%rowtype;
  v_uid uuid := (select auth.uid());
  v_why text := left(private.norm_text(p_reason), 300);
  v_at timestamptz := clock_timestamp();
  v_by text;
  v_last text;
  v_note text;
  v_res jsonb;
begin
  select * into h from public.post_handovers where id = p_reception and kind = 'reception';
  if not found or not private.is_admin_of(h.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_why is null or length(v_why) < 5 then
    raise exception 'Escriba el motivo del cierre.' using errcode = '22023';
  end if;
  select coalesce(full_name, 'Administración') into v_by from public.profiles where id = v_uid;
  -- Lo último que dijo su teléfono: el cierre dice a qué hora cerró el administrador, no a qué hora se fue el guarda.
  select ' Último reporte de su teléfono: ' || private.hora(h.company_id, gp.last_beat_at)
         || case when gp.inside_site is false then ', fuera del sitio' when gp.inside_site then ', dentro del sitio' else '' end
    into v_last
    from public.guard_presence gp
   where gp.guard_id = h.actor_id and gp.site_id = h.site_id and gp.last_beat_at >= h.created_at;
  v_note := 'Cerrado por admin: ' || v_why || ' (' || v_by || ', ' || private.hora(h.company_id, v_at) || ').'
            || coalesce(v_last, ' Su teléfono no reportó en este turno');
  v_res := private.duty_end(h.id, 'admin_closed', v_uid, v_at, v_note,
                            'la administración cerró su turno a las ' || private.hora(h.company_id, v_at) || ' sin entrega del puesto');
  if v_res is null then return jsonb_build_object('closed', false); end if;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  select h.company_id, v_uid, 'duty_closed_by_admin', h.actor_id, left(s.name || ' · ' || sp.name || ' · ' || v_why, 600)
    from public.sites s join public.site_posts sp on sp.id = h.post_id where s.id = h.site_id;
  -- Al guarda se le dice qué pasó y qué hacer; el motivo no va en una pantalla bloqueada.
  perform private.push_enqueue(h.actor_id, h.company_id, 'duty_closed', 'La administración cerró su turno',
    'Su turno se cerró a las ' || private.hora(h.company_id, v_at) || '. Si es un error, llame a su supervisor.',
    'duty_closed:' || h.id::text, jsonb_build_object('site_id', h.site_id), interval '12 hours');
  return v_res || jsonb_build_object('closed', true);
end $$;
revoke all on function public.duty_close_by_admin(uuid, text) from public, anon;
grant execute on function public.duty_close_by_admin(uuid, text) to authenticated;

-- ───────────────────────── Lo que lee el teléfono del guarda ─────────────────────────
-- "¿Por qué ya no tengo el puesto?": una sola respuesta con la razón (lo cerró la administración, otro guarda lo recibió, el
-- sistema lo liberó). Sin ella el teléfono decía "Su inicio de turno no quedó registrado", que es falso.
-- Vale hasta que vuelva a recibir o entregar: lo normal es que abra la app en su siguiente turno, más de 14 h después.
-- Va aparte de guard_context.duty_lost, que se queda para el APK anterior (solo entiende el reemplazo, y por 14 h).
create or replace function public.guard_duty_ended()
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('reason', e.reason, 'post_id', e.post_id, 'post', sp.name, 'site_id', e.site_id, 'at', e.ended_at,
                            'by', case when e.reason = 'displaced' then pr.full_name end)
    from public.post_holder_ends e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles pr on pr.id = e.by_guard_id
   where e.guard_id = (select auth.uid()) and private.user_role() = 'guard'
     and e.reason in ('admin_closed', 'displaced', 'abandoned') and e.ended_at > now() - interval '15 days'
     and not exists (select 1 from public.post_handovers h
                      where h.actor_id = e.guard_id and h.kind in ('reception', 'delivery') and h.created_at > e.ended_at)
   order by e.ended_at desc limit 1
$$;
revoke all on function public.guard_duty_ended() from public, anon;
grant execute on function public.guard_duty_ended() to authenticated;
