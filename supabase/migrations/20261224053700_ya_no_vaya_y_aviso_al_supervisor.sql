-- PR corto siguiente al 213 (contrato de turnos R17, v2.5; aprobado por Isaac el 23 dic 2026, 19:09Z).
-- 1) "Ya no vaya, el puesto ya tiene guarda": si a quien mandaron a cubrir es un guarda y el relevo recibe el puesto antes
--    de que llegue, se le avisa, queda libre y quien lo mandó lo ve en el caso. Antes private.cover_release solo liberaba
--    a supervisores y administradores.
-- 2) Cuando monitoreo o la administración manda a alguien, el supervisor del sitio recibe una notificación normal.
-- 3) Iniciar turno a la vez que llega quien cubre: el inicio de turno toma el orden único (private.cover_lock) antes de
--    escribir. Antes los dos se esperaban uno a otro (interbloqueo): a quien cubría le salía un error o, si el error caía
--    en el inicio de turno, el disparador se lo tragaba y la cobertura no terminaba.
-- Capa: SQL. No cambia tablas ni permisos.

-- ¿A quiénes de los que cubren o vienen a cubrir este puesto hay que liberar? Son DOS preguntas y cada una tiene su parte:
--
-- 1) ¿Quién ocupa lugar y no cabe? Ocupan lugar los que van en camino (private.post_on_way) y los que ya llegaron a cubrir y
--    siguen contando en el puesto sin haberlo recibido (lo dice private.post_guards; requiere la migración 20261223234500).
--    Quien ya recibió el puesto no es candidato: lo tiene él y se cuenta una sola vez, como presente. Presentes: los de
--    private.post_guards con su turno vigente (la misma cuenta de private.cover_to_replace). Salen primero quien no llegó a su
--    hora, después el último que mandaron y al final quien ya llegó. Mientras quede lugar, nadie.
-- 2) ¿Quién llegó a cubrir, ya no está y el puesto ya no lo necesita? Quien salió del sitio o calló no ocupa lugar (contarlo le
--    quitaba el lugar a quien sí hace falta), pero su cobertura sigue abierta. Cuando el puesto queda con toda su gente, esa
--    cobertura termina (R17: deja de contar "si un guarda recibe ESE puesto después de él"). Si no terminara, al volver contaría
--    como un guarda de más y taparía la roja cuando el relevo se va (revisión, 3.ª vuelta, V1). Mientras falte alguien, sigue
--    abierta: puede volver y hace falta.
-- Quien recibió el puesto con esa cobertura y ya lo entregó o rotó no entra en ninguna de las dos: ya cumplió.
create or replace function private.cover_excess(p_site uuid, p_post uuid)
returns table (event_id uuid, shift_id uuid, user_id uuid, name text, arrived_at timestamptz)
language sql stable security definer set search_path = '' as $$
  with g as materialized (
    select x.guard_id, x.reception_id, x.counts, x.ends_at from private.post_guards(p_post) x
  ), k as materialized (
    -- Los que llegaron a cubrir este puesto y no lo han recibido (private.post_cover), con su nombre y si siguen contando.
    select c.event_id, c.shift_id, c.user_id, e.covered_by_name as name, c.since,
           exists (select 1 from g where g.guard_id = c.user_id and g.reception_id is null and g.counts) as here
      from private.post_cover(p_post) c
      join public.shift_events e on e.id = c.event_id
  ), c as materialized (
    select o.event_id, o.shift_id, o.user_id, o.name, null::timestamptz as arrived_at, row_number() over () as n
      from private.post_on_way(p_site, p_post) o
    union all
    select k.event_id, k.shift_id, k.user_id, k.name, k.since, 100000 + row_number() over (order by k.since desc, k.event_id)
      from k where k.here
  ), w as materialized (
    select c.*, row_number() over (order by c.n) as k
      from c
     where not exists (select 1 from g where g.guard_id = c.user_id and g.reception_id is not null and g.counts)
  ), n as materialized (
    select (select count(distinct g.guard_id) from g where g.counts and (g.ends_at is null or g.ends_at > now())) as present,
           (select count(distinct g.guard_id) from g where g.counts and (g.ends_at is null or g.ends_at > now())
               and not exists (select 1 from w x where x.user_id = g.guard_id)) as others,
           greatest(coalesce((select sp.guards_on_duty from public.site_posts sp where sp.id = p_post), 1), 1) as seats
  )
  select r.event_id, r.shift_id, r.user_id, r.name, r.arrived_at
    from (
      -- 1) Ocupan lugar y no caben.
      select w.event_id, w.shift_id, w.user_id, w.name, w.arrived_at, w.k as ord
        from w, n where w.k <= (select count(*) from w) + n.others - n.seats
      union all
      -- 2) Llegaron, ya no están y el puesto quedó completo sin ellos.
      select k.event_id, k.shift_id, k.user_id, k.name, k.since, 1000000 + row_number() over (order by k.since desc, k.event_id)
        from k, n where not k.here and n.present >= n.seats
    ) r
   order by r.ord
$$;
revoke all on function private.cover_excess(uuid, uuid) from public, anon, authenticated;

-- ¿Que este guarda tenga el puesto (o haya iniciado turno, en un sitio sin puestos) releva a esta cobertura? Una sola respuesta
-- para supervisor, administrador y guarda enviado. Antes estaba escrita dentro de private.cover_release solo para los dos
-- primeros, y el aviso "Ya no vaya" al guarda no la preguntaba: quien seguía en el puesto esperando a su relevo y tocaba
-- "Recibir" otra vez cancelaba al que venía a relevarlo.
create or replace function private.cover_relieved_by(p_event uuid, p_guard uuid, p_post uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select (not coalesce(sh.cancelled, false) or ar.happened_at is not null)
           -- Ya está en el sitio: lo releva quien llega al puesto después que él, a la hora que sea.
           -- Va en camino: lo releva quien sirve de relevo para ese turno (private.is_relief_for), mientras no haya terminado.
       and (ar.happened_at is not null and (p_post is null or private.post_held_since(p_guard, p_post) >= ar.happened_at)
            or (ar.happened_at is not null or sh.ends_at > now())
               and case when p_post is null then private.arrival_from(coalesce(e.cover_from, e.happened_at)) <= now()
                        else private.is_relief_for(p_guard, p_post, coalesce(e.cover_from, e.happened_at), e.happened_at) end
            -- Turno doble: el dueño del turno ya tenía el puesto y lo confirma DESPUÉS del aviso. Si ya lo había confirmado
            -- antes, repetirlo no libera a nadie: cubren a alguien que ya estaba.
            or sh.guard_id = p_guard and sh.starts_at <= now() and not exists (select 1 from public.shift_events a
                 where a.event = 'arrival' and a.shift_id = e.shift_id and a.happened_at <= e.happened_at))
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.id = p_event and e.event = 'covered'), false)
$$;
revoke all on function private.cover_relieved_by(uuid, uuid, uuid) from public, anon, authenticated;

-- Recibir el puesto ES llegar: el guarda que mandaron a cubrir y recibe el puesto sin tocar "Llegué" quedaba "en camino" y,
-- a su hora, "no llegó", con el puesto en la mano. La llegada la sigue marcando su única dueña; solo cambia que, llamada desde
-- la recepción, no vuelve a pedir el candado del sitio (ver adentro).
drop function private.cover_arrive_do(uuid, uuid, uuid, real, boolean, boolean, timestamptz, text);
CREATE OR REPLACE FUNCTION private.cover_arrive_do(p_user uuid, p_shift uuid, p_event uuid, p_dist real, p_auto boolean, p_by_phone boolean, p_at timestamp with time zone DEFAULT now(), p_entry text DEFAULT NULL::text, p_holds_post boolean DEFAULT false)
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
  u uuid;
  -- Cómo se marcó, cuando no hay una ubicación que lo pruebe.
  v_how text := case p_entry when 'qr' then 'con el QR de la entrada' when 'no_qr' then 'sin leer el QR de la entrada' when 'post' then 'al recibir el puesto' else 'con el botón, sin GPS' end;
  r record;
begin
  -- (PR 213) El candado del sitio, antes que nada, y ya con él volver a mirar que esa cobertura siga en pie: mientras
  -- esperaba, a esta persona la pudieron cambiar por otra o pudo avisar "No puedo llegar". Sin esto quedaba contada en
  -- el puesto junto a la nueva en camino, y el caso se cerraba solo.
  -- (PR 221) Quien recibe el puesto ya tiene tomada la fila de ese puesto: ese es su lugar en el mismo orden (todo el que
  -- toma el candado del sitio pide después esa fila), así que no vuelve a pedir el candado; pedirlo ahí se interbloquea.
  if not p_holds_post then perform private.cover_lock((select s.site_id from public.shifts s where s.id = p_shift)); end if;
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
  -- "Ya está en…" le llega a monitoreo y a quien lo mandó, que son quienes esperan la noticia. A la administración ya no
  -- (Isaac, 24 dic 2026: "de tantos avisos terminará silenciando el teléfono"); lo ve en su panel y en el caso.
  for u in
    select p.id from public.profiles p
     where p.company_id = v_site.company_id and p.active and p.id is distinct from p_user
       and (p.role::text = 'monitoreo' or p.id = (select e.actor_id from public.shift_events e where e.id = p_event))
  loop
    perform private.push_enqueue(u, v_site.company_id, 'alert',
      left('✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name, 120),
      'Llegó al sitio a las ' || v_hm || coalesce(' (a ' || round(p_dist) || ' m del punto)', ' (' || v_how || ')') || '. El puesto está cubierto.',
      'cover_arrive:' || v_id::text || ':' || u::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
  end loop;
  return true;
end $function$;
revoke all on function private.cover_arrive_do(uuid, uuid, uuid, real, boolean, boolean, timestamptz, text, boolean) from public, anon, authenticated;

-- barrera: quita líneas de private.cover_release: la pregunta de si esta recepción releva a esta cobertura (is_relief_for, post_held_since, arrival_from y el turno doble) ya no va escrita aquí; se mudó entera a private.cover_relieved_by, que este mismo bucle llama. No se perdió ninguna condición.
CREATE OR REPLACE FUNCTION private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  l record;
  x record;
  v_site_name text;
  v_post_name text;
  v_gname text;
  -- La hora que se dice es la del hecho (la del toque), no la de cuando entró el aviso: una recepción sin señal entra tarde.
  v_at timestamptz := coalesce((select coalesce(h.happened_at, h.created_at) from public.post_handovers h where h.id = p_ref),
                               (select coalesce(v.happened_at, v.created_at) from public.shift_verifications v where v.id = p_ref),
                               now());
  v_hm text := private.hora((select s.company_id from public.sites s where s.id = p_site), v_at);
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
  -- Lo mandaron a cubrir este puesto y lo recibe sin haber tocado "Llegué": recibirlo es su llegada, a la hora del toque.
  if exists (select 1 from public.post_handovers h where h.id = p_ref and h.kind = 'reception') then
    perform private.cover_arrive_do(p_guard, o.shift_id, o.event_id, null, false, false, greatest(v_at, e.happened_at), 'post', true)
       from private.post_on_way(p_site, v_post) o join public.shift_events e on e.id = o.event_id where o.user_id = p_guard;
  end if;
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
       and private.cover_relieved_by(e.id, p_guard, v_post)
       -- Un puesto de dos pide dos: mientras falte alguien, quien cubre o viene a cubrir sigue haciendo falta (Isaac, 23 dic).
       -- En un sitio sin puestos no hay cupo que contar.
       and (v_post is null or exists (select 1 from private.cover_excess(p_site, v_post) o where o.event_id = e.id))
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

  -- Guardas que mandaron a cubrir este puesto: si esta recepción los releva (la misma pregunta que arriba) y ya no caben
  -- (private.cover_excess), quedan libres y se les avisa. Al que va en camino, "Ya no vaya"; al que ya llegó y no había
  -- recibido, "el puesto ya tiene guarda". Antes solo se liberaba a supervisores y administradores (Isaac, 23 dic 2026).
  if v_post is not null then
    select st.name, sp.name into v_site_name, v_post_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id where sp.id = v_post;
    for x in
      select o.event_id, o.shift_id, o.user_id, o.name, o.arrived_at, e.company_id
        from private.cover_excess(p_site, v_post) o
        join public.shift_events e on e.id = o.event_id
       where e.cover_kind = 'guard' and o.user_id is distinct from p_guard
         and private.cover_relieved_by(o.event_id, p_guard, v_post)
    loop
      v_text := case when x.arrived_at is null
                  then coalesce(x.name, 'Quien iba') || ' ya no va a cubrir ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || ', antes de que llegara. Se le avisó que ya no vaya y queda libre.'
                  else coalesce(x.name, 'Quien cubría') || ' ya no cubre ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || '. ' || coalesce(x.name, 'Quien cubría')
                       || ' había llegado a las ' || private.hora(x.company_id, x.arrived_at)
                       || ' y no había recibido el puesto. Se le avisó que queda libre.' end;
      continue when not private.cover_stand_down(x.event_id, v_text, 'app', clock_timestamp(), p_guard, v_gname, 'guard');
      v_n := v_n + 1;
      -- Quien lo mandó lo ve en el caso, esté abierto o ya cerrado.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
        from public.alerts a where a.cover_event = x.event_id;
      -- El color de la alerta no se decide aquí: si sigue abierta, la pone al día su dueña (private.cover_alert_sync, desde
      -- el reloj de cada minuto); si esta recepción la cierra, queda cerrada con esta nota en el caso.
      -- Si ya le había salido "no ha llegado", deja de aplicar: ya no tiene que ir.
      for l in
        update public.alerts a
           set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
               resolved_note = v_gname || ' recibió el puesto a las ' || v_hm
         where a.shift_id = x.shift_id and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
        returning a.id, a.company_id, a.site_id
      loop
        insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
        values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
                'Caso resuelto · ' || v_gname || ' recibió el puesto a las ' || v_hm);
      end loop;
      perform private.push_enqueue(x.user_id, x.company_id, 'alert',
        case when x.arrived_at is null then '✋ Ya no vaya a ' || v_site_name
             else '✋ ' || coalesce(v_post_name, v_site_name) || ' ya tiene guarda' end,
        case when x.arrived_at is null
             then 'El puesto ya tiene guarda: ' || v_gname || ' recibió ' || coalesce(v_post_name, 'el puesto') || ' a las ' || v_hm || '. Usted queda libre.'
             else v_gname || ' recibió ' || coalesce(v_post_name, 'el puesto') || ' a las ' || v_hm || '. Usted ya no cubre este puesto y queda libre.' end,
        'cover_off:' || x.event_id::text, jsonb_build_object('site_id', p_site, 'shift_id', x.shift_id), interval '12 hours');
    end loop;
  end if;
  return v_n;
end $function$;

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

  -- Cuando manda monitoreo o la administración, el supervisor del sitio se entera con una notificación normal, sin
  -- alarma: quién lo mandó, a quién, a qué puesto y a qué hora llega (Isaac, 23 dic 2026). Antes solo lo veía si abría
  -- la alerta. Los supervisores del sitio salen de private.alert_recipients (cada supervisor, sus sitios).
  if v_role is distinct from 'supervisor' then
    perform private.push_enqueue(u.id, v_site.company_id, 'alert',
      '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
      coalesce(v_actor, 'La administración') || ' (' || private.alert_role_label(v_role) || ') '
        || case when v_who = v_uid then 'va a cubrir ' else 'mandó a ' || coalesce(v_who_name, 'alguien') || ' a cubrir ' end
        || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || case when p_eta is not null then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '.'
                else '. Tiene ' || v_mins || ' min para llegar.' end,
      'cover_sent:' || v_ev::text || ':' || u.id::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours')
    from (select p.id from private.alert_recipients(v_site.company_id, v_site.id) q(id)
            join public.profiles p on p.id = q.id and p.role::text = 'supervisor'
           where p.id is distinct from v_uid and p.id is distinct from v_who) u;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION private.register_verification_do(p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real, p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text, p_photo_path text, p_proof text, p_client_id uuid, p_at timestamp with time zone, p_offline boolean)
 RETURNS TABLE(r_id uuid, r_within boolean, r_flagged boolean, r_reason text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_dist double precision;
  v_within boolean;
  v_reasons text[] := '{}';
  v_id uuid;
  v_face_required boolean;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site
  from public.sites s
  join public.guard_sites gs on gs.site_id = s.id
  where s.id = p_site_id and s.active and gs.guard_id = v_uid and gs.active;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  -- Iniciar turno puede terminar la cobertura de quien cubre el sitio (private.cover_release). Eso cambia quién va, así
  -- que pasa por el mismo orden que todo lo demás (private.cover_lock) y ANTES de escribir nada del turno. Sin esto, el
  -- inicio de turno y la llegada de quien cubre se esperaban uno a otro: a quien cubría le salía un error y, peor, el
  -- inicio se guardaba y la cobertura no terminaba, sin aviso a nadie.
  if p_kind = 'shift_start' then
    perform private.cover_lock(p_site_id);
  end if;
  if p_kind not in ('shift_start','random_check')
     or p_method not in ('face','password_fallback','face_rejected') then
    raise exception 'parámetros inválidos' using errcode = '22023';
  end if;
  if p_device_id is null then
    if exists (select 1 from public.devices d where d.site_id = p_site_id and d.active) then
      v_reasons := array_append(v_reasons, 'sin dispositivo registrado');
    end if;
  elsif not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = p_site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  if p_photo_path is not null and p_photo_path not like (v_site.company_id::text || '/%') then
    raise exception 'ruta de foto inválida' using errcode = '22023';
  end if;
  select c.face_required into v_face_required from public.companies c where c.id = v_site.company_id;

  if p_lat is not null and p_lng is not null then
    v_dist := 6371000 * 2 * asin(least(1, sqrt(
        power(sin(radians(p_lat - v_site.lat) / 2), 2)
        + cos(radians(v_site.lat)) * cos(radians(p_lat)) * power(sin(radians(p_lng - v_site.lng) / 2), 2))));
  end if;
  if p_proof = 'qr' then
    v_within := true;  -- llegó con el QR de la entrada (R18): ahí la ubicación no es la prueba
  elsif p_proof = 'selfie' or v_dist is null then
    v_within := false;
    v_reasons := array_append(v_reasons, 'sin GPS');
  else
    v_within := v_dist <= v_site.radius_m;
    if not v_within then
      v_reasons := array_append(v_reasons, 'fuera del perímetro (' || round(v_dist)::text || ' m)');
    end if;
  end if;

  if p_method = 'password_fallback' then
    if coalesce(v_face_required, false) then
      v_reasons := array_append(v_reasons, 'sin cara: ' || coalesce(nullif(trim(p_fallback_reason), ''), 'sin motivo'));
    end if;
  elsif p_method = 'face_rejected' then
    v_reasons := array_append(v_reasons, 'cara no reconocida (posible intruso)');
  elsif p_matched_guard_id is distinct from v_uid then
    v_reasons := array_append(v_reasons, 'la cara no coincide con el usuario');
  end if;

  insert into public.shift_verifications
    (company_id, guard_id, site_id, device_id, kind, method, face_score, matched_guard_id,
     lat, lng, distance_m, within_perimeter, flagged, flag_reason, photo_path,
     client_id, happened_at, offline, location_state)
  values
    (v_site.company_id, v_uid, p_site_id, p_device_id, p_kind, p_method, p_face_score, p_matched_guard_id,
     p_lat, p_lng, v_dist::real, v_within, cardinality(v_reasons) > 0, nullif(array_to_string(v_reasons, '; '), ''), p_photo_path,
     p_client_id, p_at, p_offline, case when p_proof = 'selfie' then 'pending' end)
  returning id into v_id;

  return query select v_id, v_within, cardinality(v_reasons) > 0, nullif(array_to_string(v_reasons, '; '), '');
end $function$;
