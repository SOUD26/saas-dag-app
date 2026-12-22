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
  --   puesto sin nadie     → roja "Puesto sin guarda" YA, con la llave del fin de turno ('|left'): no se duplica y el relevo la cierra;
  --   queda otro guarda    → amarilla "No entregó el puesto" (solo si lo cerró el administrador), con su llave de siempre.
  v_empty := not exists (select 1 from private.post_guards(h.post_id) g where g.counts);
  if not v_empty and p_reason <> 'admin_closed' then return jsonb_build_object('empty', false); end if;
  v_title := case when v_empty then 'Puesto sin guarda' else 'No entregó el puesto' end;
  v_detail := v_post || ': ' || v_name || ' ya no tiene el puesto. ' || p_note
              || case when v_empty then '. Nadie tiene el puesto. Confirme quién cubre.'
                      else '. Queda otro guarda en el puesto. Decida si fue falta o justificada.' end;
  -- Cuántas veces ha sonado cada caso del sitio: al final suena el que siga abierto, pero solo si nadie lo hizo sonar aquí.
  select coalesce(jsonb_object_agg(k.subject_id, k.ring_count), '{}'::jsonb) into v_rings
    from private.alarm_rings k join public.alerts a on a.id = k.subject_id where a.site_id = h.site_id;

  v_key := md5(h.id::text || case when v_empty then '|left' else '|noentrego' end)::uuid;
  c := private.relief_case(v_key);
  if c.id is not null and not private.relief_case_open(c) then
    -- Una persona ya cerró ese caso. La falta ya se decidió, pero un puesto solo no se queda sin alerta: nace otra.
    if not v_empty then return jsonb_build_object('empty', false, 'alert', 'closed'); end if;
    v_key := md5(h.id::text || '|left2')::uuid;
    c := null;
  end if;
  if c.id is null then
    v_new := true;
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
    values (h.company_id, h.site_id, h.post_id, h.actor_id, 'relief', v_key, case when v_empty then 'red' else 'yellow' end, v_title, v_detail)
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
    if v_empty and c.severity = 'red' and (v_new or c.title <> v_title)
       and coalesce((select k.ring_count from private.alarm_rings k where k.subject_id = c.id), 0) = coalesce((v_rings ->> c.id::text)::int, 0) then
      perform private.alert_ring(c.id, '🔴 ' || v_title, v_detail);
    end if;
    -- El caso era de OTRO guarda (el que no llegó): la falta de este se decide en el suyo, no a nombre del otro.
    if v_empty and p_reason = 'admin_closed' and c.guard_id is distinct from h.actor_id then
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (h.company_id, h.site_id, h.post_id, h.actor_id, 'relief', md5(h.id::text || '|noentrego')::uuid, 'yellow', 'No entregó el puesto',
              v_post || ': ' || v_name || ' ya no tiene el puesto. ' || p_note || '. Decida si fue falta o justificada.')
      on conflict (source, source_id) do nothing;
    end if;
  end if;
  return jsonb_build_object('empty', v_empty, 'alert', case when c.severity = 'red' then 'red' else 'open' end);
end $$;
revoke all on function private.duty_end(uuid, text, uuid, timestamptz, text, text) from public, anon, authenticated;

-- ───────────────────────── Llega el relevo: se cierra el caso, sea cual sea su origen ─────────────────────────
-- Antes solo miraba casos nacidos como 'relief'. Si "Puesto sin guarda" se juntó con el caso de quien no inició turno
-- (late_start), al recibir un tercero el puesto ya tenía guarda y la roja seguía sonando.
create or replace function private.shift_end_close()
returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  with k as (
    select md5(h.id::text || '|' || x.suf)::uuid as key
      from public.post_handovers h cross join (values ('noentrego'), ('left'), ('left2')) x(suf)
     where h.post_id = new.post_id and h.kind = 'reception' and h.created_at > now() - interval '15 days'
       and ((new.kind = 'delivery' and h.actor_id = new.actor_id)
            or (new.kind = 'reception' and h.actor_id is distinct from new.actor_id))
  )
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = case when new.kind = 'delivery' then 'Resuelta: el guarda entregó el puesto.' else 'Resuelta: llegó el relevo.' end
   where a.source = 'relief' and a.reviewed_at is null and a.post_id = new.post_id
     and a.title in ('No entregó el puesto', 'Puesto sin guarda')
     and (a.source_id in (select k.key from k)
          or (a.title = 'Puesto sin guarda'
              and exists (select 1 from public.alert_merged g
                           where g.case_alert = a.id and g.source = 'relief' and g.source_id in (select k.key from k))));
  if new.kind <> 'reception' then return null; end if;
  -- El caso de quien no inició turno: el puesto ya tiene guarda, así que se RESUELVE (deja de sonar), pero su falta no se
  -- perdona sola: si estaba por revisar, sigue por revisar (igual que cuando el guarda llega tarde, late_start_close).
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = 'Llegó el relevo: el puesto ya tiene guarda.'
     where a.source = 'late_start' and a.site_id = new.site_id and a.title = 'Puesto sin guarda' and private.relief_case_open(a)
       and exists (select 1 from public.alert_merged g
                    join public.post_handovers h on g.source_id in (md5(h.id::text || '|left')::uuid, md5(h.id::text || '|left2')::uuid)
                   where g.case_alert = a.id and g.source = 'relief' and h.post_id = new.post_id and h.kind = 'reception'
                     and h.created_at > now() - interval '15 days' and h.actor_id is distinct from new.actor_id)
    returning a.id, a.company_id, a.site_id, a.source_id, a.title
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'resolved', 'Caso resuelto · Llegó el relevo: el puesto ya tiene guarda.');
    -- El aviso de los 30 min de ese mismo turno ("El puesto sigue sin guarda") ya es parte de este caso: no abre otro.
    insert into public.alert_merged (source, source_id, case_alert, title)
    select 'late_start', md5(sh.id::text || '|30')::uuid, r.id, 'El puesto sigue sin guarda (30 min)'
      from public.shifts sh
     where sh.site_id = r.site_id and md5(sh.id::text || '|late')::uuid = r.source_id
    on conflict do nothing;
  end loop;
  return null;
end $$;
revoke all on function private.shift_end_close() from public, anon, authenticated;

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
